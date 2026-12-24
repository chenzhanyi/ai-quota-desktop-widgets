#!/usr/bin/env node
/**
 * AIQuota Remote Zero-Knowledge E2EE Relay Server (Zero external dependencies, Node.js 20+)
 *
 * Security model:
 * - Routes opaque AES-256-GCM envelopes between a paired Mac and mobile clients.
 * - Never inspects, logs, or persists plaintext questions, answers, or session details.
 * - Pairing codes are single-use and expire after 120 seconds.
 * - Optional short-lived offline buffer only holds encrypted envelopes up to their `expires` TTL (max 1800s).
 */

import { isUtf8 } from 'node:buffer';
import crypto from 'node:crypto';
import { webAuth, clientAddress, rateLimit, validAdmin } from './web-auth.mjs';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const MAX_HTTP_BODY = 32 * 1024;
const MAX_WS_PAYLOAD = 128 * 1024;
const PAIR_CODE_TTL_MS = 120 * 1000;
const MAX_QUEUE_PER_PAIR = 32;
const MAX_ENVELOPE_TTL_S = 1800;

function randomToken(bytes = 32) {
  return crypto.randomBytes(bytes).toString('base64url');
}

function randomPairCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const buf = crypto.randomBytes(8);
  let out = '';
  for (let i = 0; i < 8; i++) {
    out += alphabet[buf[i] % alphabet.length];
  }
  return `${out.slice(0, 4)}-${out.slice(4)}`;
}

function tokenHash(raw) {
  return crypto.createHash('sha256').update(String(raw)).digest('hex');
}

function isValidBase64Url32(str) {
  if (typeof str !== 'string' || str.length < 40 || str.length > 50) return false;
  try {
    return Buffer.from(str, 'base64url').length === 32;
  } catch {
    return false;
  }
}

function sanitizeLabel(str, max = 64) {
  if (typeof str !== 'string') return '';
  return str.replace(/[\u0000-\u001F\u007F]/g, '').trim().slice(0, max);
}

/**
 * Minimal RFC 6455 WebSocket wrapper over raw net.Socket (zero external dependencies).
 */
export class MinimalWebSocket {
  constructor(socket) {
    this.socket = socket;
    this.closed = false;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.fragmentSize = 0;
    this.fragmentOpcode = 0;
    this.onMessage = () => {};
    this.onClose = () => {};
    this.lastPong = Date.now();

    socket.on('data', (chunk) => this._onData(chunk));
    socket.on('error', () => socket.destroy());
    socket.on('close', () => {
      if (!this.closed) {
        this.closed = true;
        this.onClose();
      }
    });
  }

  _onData(chunk) {
    if (this.closed) return;
    if (this.buffer.length + chunk.length > MAX_WS_PAYLOAD * 2) {
      this.close(1009);
      return;
    }
    this.buffer = Buffer.concat([this.buffer, chunk]);

    while (!this.closed && this.buffer.length >= 2) {
      const b0 = this.buffer[0];
      const b1 = this.buffer[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if ((b0 & 0x70) || (opcode >= 8 && (!fin || payloadLen > 125)) ||
          ![0, 1, 2, 8, 9, 10].includes(opcode)) return this.close(1002);
      if (!masked) {
        // RFC 6455 section 5.1: client-to-server frames MUST be masked
        this.close(1002);
        return;
      }

      if (payloadLen === 126) {
        if (this.buffer.length < 4) return;
        payloadLen = this.buffer.readUInt16BE(2);
        if (payloadLen < 126) return this.close(1002);
        offset = 4;
      } else if (payloadLen === 127) {
        if (this.buffer.length < 10) return;
        const hi = this.buffer.readUInt32BE(2);
        const lo = this.buffer.readUInt32BE(6);
        if (hi > 0 || lo > MAX_WS_PAYLOAD) {
          this.close(1009);
          return;
        }
        if (lo < 65536) return this.close(1002);
        payloadLen = lo;
        offset = 10;
      }

      if (payloadLen > MAX_WS_PAYLOAD) {
        this.close(1009);
        return;
      }

      const frameSize = offset + 4 + payloadLen;
      if (this.buffer.length < frameSize) return;

      const maskKey = this.buffer.subarray(offset, offset + 4);
      const payload = Buffer.allocUnsafe(payloadLen);
      for (let i = 0; i < payloadLen; i++) {
        payload[i] = this.buffer[offset + 4 + i] ^ maskKey[i & 3];
      }
      this.buffer = this.buffer.subarray(frameSize);

      if (opcode === 0x8) {
        if (payload.length === 1) return this.close(1002);
        if (payload.length >= 2) {
          const code = payload.readUInt16BE(0);
          if (code < 1000 || code >= 5000 || [1004,1005,1006].includes(code) ||
              (code >= 1015 && code < 3000)) return this.close(1002);
          if (!isUtf8(payload.subarray(2))) return this.close(1007);
        }
        this.close(1000);
        return;
      } else if (opcode === 0x9) {
        // Ping -> Pong
        this._sendFrame(0xA, payload);
      } else if (opcode === 0xA) {
        // Pong
        this.lastPong = Date.now();
      } else {
        if ((opcode === 0) !== Boolean(this.fragmentOpcode)) return this.close(1002);
        if (opcode === 2) return this.close(1003);
        this.fragmentOpcode = 1;
        this.fragmentSize += payload.length;
        if (this.fragmentSize > MAX_WS_PAYLOAD) return this.close(1009);
        if (payload.length) this.fragments.push(payload);
        if (fin) {
          const full = Buffer.concat(this.fragments, this.fragmentSize);
          this.fragments = [];
          this.fragmentSize = this.fragmentOpcode = 0;
          if (!isUtf8(full)) return this.close(1007);
          this.onMessage(full.toString('utf8'));
        }
      }
    }
  }

  _sendFrame(opcode, payloadBuf) {
    if (this.closed || this.socket.destroyed) return;
    const len = payloadBuf.length;
    let header;
    if (len < 126) {
      header = Buffer.allocUnsafe(2);
      header[0] = 0x80 | opcode;
      header[1] = len;
    } else if (len < 65536) {
      header = Buffer.allocUnsafe(4);
      header[0] = 0x80 | opcode;
      header[1] = 126;
      header.writeUInt16BE(len, 2);
    } else {
      header = Buffer.allocUnsafe(10);
      header[0] = 0x80 | opcode;
      header[1] = 127;
      header.writeUInt32BE(0, 2);
      header.writeUInt32BE(len, 6);
    }
    try {
      this.socket.write(Buffer.concat([header, payloadBuf]));
    } catch {
      this.socket.destroy();
    }
  }

  sendJSON(obj) {
    this._sendFrame(0x1, Buffer.from(JSON.stringify(obj), 'utf8'));
  }

  ping() {
    this._sendFrame(0x9, Buffer.alloc(0));
  }

  close(code = 1000) {
    if (this.closed) return;
    this.closed = true;
    try {
      const buf = Buffer.allocUnsafe(2);
      buf.writeUInt16BE(code, 0);
      if (!this.socket.destroyed) {
        this.socket.write(Buffer.concat([Buffer.from([0x88, 0x02]), buf]));
        this.socket.end();
        const timer = setTimeout(() => this.socket.destroy(), 1500).unref();
        this.socket.once('close', () => clearTimeout(timer));
      }
    } catch {
      this.socket.destroy();
    }
    this.onClose();
  }
}

export function createRelayServer(options = {}) {
  const dataFile = options.dataFile || null;
  const adminKey = options.adminKey ?? process.env.AIQUOTA_RELAY_SECRET ?? '';
  if (!adminKey.trim()) throw new Error('Set AIQUOTA_RELAY_SECRET before starting the relay');
  const address = clientAddress(options.trustedProxies ?? process.env.AIQUOTA_TRUSTED_PROXIES ?? '');
  const claimLimited = rateLimit(address);
  const web = webAuth({ dataFile, adminKey, sendJSON, readBody, address });

  /** @type {Map<string, {pairId:string, macPub:string, macName:string, macTokenHash:string, phonePub:string|null, phoneName:string|null, phoneTokenHash:string|null, createdAt:number}>} */
  const pairs = new Map();
  /** @type {Map<string, {pairId:string, role:'mac'|'phone'}>} */
  const tokenIndex = new Map();
  /** @type {Map<string, {pairId:string, expiresAt:number}>} */
  const pendingCodes = new Map();
  /** @type {Map<string, {mac: MinimalWebSocket|null, phone: MinimalWebSocket|null, queueForPhone: Array<{env:object, expiresAt:number}>, queueForMac: Array<{env:object, expiresAt:number}>}>} */
  const sessions = new Map();

  function getSession(pairId) {
    let s = sessions.get(pairId);
    if (!s) {
      s = { mac: null, phone: null, queueForPhone: [], queueForMac: [] };
      sessions.set(pairId, s);
    }
    return s;
  }

  function persistState() {
    if (!dataFile) return;
    try {
      fs.mkdirSync(path.dirname(dataFile), { recursive: true });
      const arr = Array.from(pairs.values());
      const tmp = `${dataFile}.tmp`;
      fs.writeFileSync(tmp, JSON.stringify({ version: 1, pairs: arr }, null, 2), { mode: 0o600 });
      fs.renameSync(tmp, dataFile);
    } catch (err) {
      console.error('[relay] persist error:', err.message);
    }
  }

  function loadState() {
    if (!dataFile || !fs.existsSync(dataFile)) return;
    try {
      const parsed = JSON.parse(fs.readFileSync(dataFile, 'utf8'));
      for (const p of parsed.pairs || []) {
        if (!p.pairId || !p.macTokenHash) continue;
        pairs.set(p.pairId, p);
        tokenIndex.set(p.macTokenHash, { pairId: p.pairId, role: 'mac' });
        if (p.phoneTokenHash) {
          tokenIndex.set(p.phoneTokenHash, { pairId: p.pairId, role: 'phone' });
        }
      }
    } catch (err) {
      console.error('[relay] load error:', err.message);
    }
  }

  function prunePending(now) {
    for (const [code, info] of pendingCodes) {
      if (info.expiresAt <= now) pendingCodes.delete(code);
    }
    // Also sweep unclaimed records restored from disk or disconnected after expiry.
    let changed = false;
    for (const [id, pair] of pairs) {
      if (pair.phonePub || pair.createdAt + PAIR_CODE_TTL_MS > now || sessions.get(id)?.mac) continue;
      tokenIndex.delete(pair.macTokenHash);
      pairs.delete(id);
      sessions.delete(id);
      changed = true;
    }
    if (changed) persistState();
  }

  loadState();
  prunePending(Date.now());

  function sendJSON(res, status, body) {
    const data = Buffer.from(JSON.stringify(body), 'utf8');
    res.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': data.length,
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    });
    res.end(data);
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let total = 0;
      req.on('data', (c) => {
        total += c.length;
        if (total > MAX_HTTP_BODY) {
          reject(new Error('Body too large'));
          req.destroy();
          return;
        }
        chunks.push(c);
      });
      req.on('end', () => {
        try {
          const text = Buffer.concat(chunks).toString('utf8');
          const body = text ? JSON.parse(text) : {};
          if (!body || typeof body !== 'object' || Array.isArray(body)) throw new Error();
          resolve(body);
        } catch {
          reject(new Error('Invalid JSON'));
        }
      });
      req.on('error', reject);
    });
  }

  function authenticateHeader(req, browserToken) {
    const auth = req.headers.authorization || '';
    const token = browserToken || (auth.startsWith('Bearer ') ? auth.slice(7).trim() : '');
    if (!token) return null;
    const entry = tokenIndex.get(tokenHash(token));
    if (!entry) return null;
    const pair = pairs.get(entry.pairId);
    if (!pair) return null;
    return { pair, role: entry.role };
  }

  function pruneExpiredQueues(session) {
    const now = Date.now();
    session.queueForPhone = session.queueForPhone.filter((q) => q.expiresAt > now);
    session.queueForMac = session.queueForMac.filter((q) => q.expiresAt > now);
  }

  function notifyPeerPresence(pairId) {
    const s = sessions.get(pairId);
    const p = pairs.get(pairId);
    if (!s || !p) return;
    if (s.mac) {
      s.mac.sendJSON({
        type: 'presence',
        pair_id: pairId,
        peerOnline: Boolean(s.phone),
        phonePaired: Boolean(p.phonePub),
        phoneName: p.phoneName || '',
        phonePub: p.phonePub || '',
      });
    }
    if (s.phone) {
      s.phone.sendJSON({
        type: 'presence',
        pair_id: pairId,
        peerOnline: Boolean(s.mac),
        macName: p.macName || 'Mac',
      });
    }
  }

  function requestPath(req) {
    if (!req.url?.startsWith('/') || req.url.startsWith('//') || req.url.includes('\\')) return null;
    try { return new URL(req.url, 'http://localhost').pathname; }
    catch { return null; }
  }

  function sameOrigin(req) {
    const { origin, host } = req.headers;
    if (!host || !origin) return false;
    return origin === 'https://' + host ||
      (/^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/i.test(host) && origin === 'http://' + host);
  }

  const server = http.createServer(async (req, res) => {
    const pathname = requestPath(req);
    if (!pathname) return sendJSON(res, 400, { error: 'invalid_url' });

    // Health check
    if (req.method === 'GET' && pathname === '/healthz') {
      return sendJSON(res, 200, {
        ok: true,
        service: 'aiquota-relay',
        version: '1.8.4',
        pairs: pairs.size,
      });
    }

    if (pathname.startsWith('/v1/web/')) return web.handle(req, res, pathname);

    if (req.method === 'GET' && (pathname === '/' || pathname === '/app')) {
      const page = web.session(req) ? 'index.html' : 'login.html';
      let html;
      try { html = fs.readFileSync(path.join(__dirname, 'web', page), 'utf8'); }
      catch { return sendJSON(res, 503, { error: 'page_unavailable' }); }
      if (!web.configured) html = html.replace('<html ', '<html data-setup ');
      res.writeHead(200, {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
        'Referrer-Policy': 'no-referrer',
        'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self' wss:; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
      });
      return res.end(html);
    }

    // Browser requests need both the website login and the regular pairing protocol.
    if (pathname.startsWith('/v1/pair/') && (req.headers['sec-fetch-mode'] || req.headers.origin) &&
        (!web.session(req) || (req.headers.origin && !sameOrigin(req)) || req.headers['sec-fetch-site'] === 'cross-site')) {
      return sendJSON(res, 401, { error: 'web_login_required' });
    }

    // 1. Mac creates a single-use pairing code
    if (req.method === 'POST' && pathname === '/v1/pair/create') {
      if (!validAdmin(req, adminKey)) {
        return sendJSON(res, 403, { error: 'invalid_relay_secret' });
      }
      let body;
      try {
        body = await readBody(req);
      } catch (e) {
        return sendJSON(res, 400, { error: e.message });
      }
      const macPub = body.mac_pub;
      const macName = sanitizeLabel(body.mac_name || 'Mac', 64) || 'Mac';
      if (!isValidBase64Url32(macPub)) {
        return sendJSON(res, 400, { error: 'invalid_mac_pub' });
      }

      const pairId = crypto.randomUUID();
      const macToken = randomToken(32);
      const pairCode = randomPairCode();
      const expiresAt = Date.now() + PAIR_CODE_TTL_MS;

      const record = {
        pairId,
        macPub,
        macName,
        macTokenHash: tokenHash(macToken),
        phonePub: null,
        phoneName: null,
        phoneTokenHash: null,
        createdAt: Date.now(),
      };
      pairs.set(pairId, record);
      tokenIndex.set(record.macTokenHash, { pairId, role: 'mac' });
      pendingCodes.set(pairCode, { pairId, expiresAt });
      persistState();

      return sendJSON(res, 200, {
        pair_id: pairId,
        pair_code: pairCode,
        mac_token: macToken,
        expires_at: Math.floor(expiresAt / 1000),
      });
    }

    // 2. Phone claims pairing code with its X25519 public key
    if (req.method === 'POST' && pathname === '/v1/pair/claim') {
      if (claimLimited(req)) return sendJSON(res, 429, { error: 'try_later' });
      let body;
      try {
        body = await readBody(req);
      } catch (e) {
        return sendJSON(res, 400, { error: e.message });
      }
      const rawCode = (typeof body.pair_code === 'string' ? body.pair_code : '').trim().toUpperCase();
      const phonePub = body.phone_pub;
      const phoneName = sanitizeLabel(body.phone_name || 'Android', 64) || 'Android';

      if (!isValidBase64Url32(phonePub)) {
        return sendJSON(res, 400, { error: 'invalid_phone_pub' });
      }
      const pending = pendingCodes.get(rawCode);
      if (!pending || pending.expiresAt <= Date.now()) {
        pendingCodes.delete(rawCode);
        return sendJSON(res, 404, { error: 'pair_code_expired_or_invalid' });
      }
      const pair = pairs.get(pending.pairId);
      if (!pair || pair.phonePub) {
        pendingCodes.delete(rawCode);
        return sendJSON(res, 409, { error: 'already_paired' });
      }

      pendingCodes.delete(rawCode);
      const phoneToken = randomToken(32);
      pair.phonePub = phonePub;
      pair.phoneName = phoneName;
      pair.phoneTokenHash = tokenHash(phoneToken);
      tokenIndex.set(pair.phoneTokenHash, { pairId: pair.pairId, role: 'phone' });
      persistState();

      // Immediately notify connected Mac of the new paired phone public key
      const s = sessions.get(pair.pairId);
      if (s?.mac) {
        s.mac.sendJSON({
          type: 'paired',
          pair_id: pair.pairId,
          phone_pub: phonePub,
          phone_name: phoneName,
        });
      }

      return sendJSON(res, 200, {
        pair_id: pair.pairId,
        phone_token: phoneToken,
        mac_pub: pair.macPub,
        mac_name: pair.macName,
      });
    }

    // 3. Authenticated status check (Mac polls if not yet connected over WS)
    if (req.method === 'GET' && pathname === '/v1/pair/status') {
      const auth = authenticateHeader(req);
      if (!auth) return sendJSON(res, 401, { error: 'unauthorized' });
      const s = sessions.get(auth.pair.pairId);
      return sendJSON(res, 200, {
        pair_id: auth.pair.pairId,
        mac_name: auth.pair.macName,
        phone_paired: Boolean(auth.pair.phonePub),
        phone_name: auth.pair.phoneName || '',
        phone_pub: auth.pair.phonePub || '',
        mac_online: Boolean(s?.mac),
        phone_online: Boolean(s?.phone),
      });
    }

    // 4. Revoke pairing (either Mac or Phone can revoke immediately)
    if (req.method === 'POST' && pathname === '/v1/pair/revoke') {
      const auth = authenticateHeader(req);
      if (!auth) return sendJSON(res, 401, { error: 'unauthorized' });
      const pair = auth.pair;
      tokenIndex.delete(pair.macTokenHash);
      if (pair.phoneTokenHash) tokenIndex.delete(pair.phoneTokenHash);
      pairs.delete(pair.pairId);
      for (const [code, info] of pendingCodes.entries()) {
        if (info.pairId === pair.pairId) pendingCodes.delete(code);
      }
      const s = sessions.get(pair.pairId);
      if (s) {
        s.mac?.sendJSON({ type: 'revoked' });
        s.phone?.sendJSON({ type: 'revoked' });
        s.mac?.close(4001);
        s.phone?.close(4001);
        sessions.delete(pair.pairId);
      }
      persistState();
      return sendJSON(res, 200, { ok: true, revoked: true });
    }

    sendJSON(res, 404, { error: 'not_found' });
  });

  // WebSocket Upgrade for /v1/ws
  server.on('upgrade', (req, socket, head) => {
    const pathname = requestPath(req);
    if (!pathname) return socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
    if (pathname !== '/v1/ws') {
      socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
      socket.destroy();
      return;
    }
    // Browsers cannot set Authorization in the WebSocket API. Never put a token in a URL.
    const protocols = (req.headers['sec-websocket-protocol'] || '').split(/,\s*/);
    const browser = protocols[0] === 'aiquota-v1';
    const login = browser && sameOrigin(req) && web.session(req);
    const browserToken = browser && protocols[1]?.startsWith('bearer.') ? protocols[1].slice(7) : '';
    const auth = authenticateHeader(req, browserToken);
    if (!auth || (!browser && req.headers.origin) || (browser && (!browserToken || !login || auth.role !== 'phone'))) {
      socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
      socket.destroy();
      return;
    }
    const wsKey = req.headers['sec-websocket-key'];
    if (!wsKey || typeof wsKey !== 'string') {
      socket.write('HTTP/1.1 400 Bad Request\r\n\r\n');
      socket.destroy();
      return;
    }

    const accept = crypto.createHash('sha1').update(wsKey + WS_GUID).digest('base64');
    socket.write(
      'HTTP/1.1 101 Switching Protocols\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        (browser ? 'Sec-WebSocket-Protocol: aiquota-v1\r\n' : '') +
        `Sec-WebSocket-Accept: ${accept}\r\n\r\n`
    );

    const ws = new MinimalWebSocket(socket);
    if (login) login.sockets.add(ws);
    const { pair, role } = auth;
    const session = getSession(pair.pairId);

    // Replace stale connection of the same role cleanly
    if (session[role] && session[role] !== ws) {
      session[role].close(4000);
    }
    session[role] = ws;

    ws.onMessage = (rawText) => {
      let msg;
      try {
        msg = JSON.parse(rawText);
      } catch {
        return;
      }
      if (!msg || typeof msg !== 'object') return;
      if (msg.type === 'ping') {
        ws.sendJSON({ type: 'pong', ts: Date.now() });
        return;
      }
      if (msg.type !== 'envelope') return;

      // Enforce sender role and minimal envelope schema; never inspect ciphertext
      if (typeof msg.nonce !== 'string' || typeof msg.ct !== 'string' || !Number.isSafeInteger(msg.seq) ||
          msg.seq <= 0 || msg.seq > 0x7fffffff ||
          (msg.id !== undefined && (typeof msg.id !== 'string' || msg.id.length > 128))) {
        return;
      }
      const forward = {
        type: 'envelope',
        id: typeof msg.id === 'string' ? msg.id : crypto.randomUUID(),
        from: role,
        seq: msg.seq,
        ...(typeof msg.expires === 'number' ? { expires: msg.expires } : {}),
        nonce: msg.nonce,
        ct: msg.ct,
      };

      const targetRole = role === 'mac' ? 'phone' : 'mac';
      const targetWS = session[targetRole];
      if (targetWS && !targetWS.closed) {
        targetWS.sendJSON(forward);
      } else {
        // Buffer encrypted envelope briefly if it carries a valid future expiry
        pruneExpiredQueues(session);
        const nowS = Math.floor(Date.now() / 1000);
        const expS =
          typeof forward.expires === 'number'
            ? Math.min(forward.expires, nowS + MAX_ENVELOPE_TTL_S)
            : nowS + 120;
        if (expS > nowS) {
          const q = targetRole === 'phone' ? session.queueForPhone : session.queueForMac;
          q.push({ env: forward, expiresAt: expS * 1000 });
          if (q.length > MAX_QUEUE_PER_PAIR) q.shift();
        }
      }
    };

    ws.onClose = () => {
      if (login) login.sockets.delete(ws);
      if (session[role] === ws) {
        session[role] = null;
        notifyPeerPresence(pair.pairId);
      }
    };

    // Send initial presence + flush any buffered unexpired encrypted envelopes
    notifyPeerPresence(pair.pairId);
    pruneExpiredQueues(session);
    const pendingQ = role === 'phone' ? session.queueForPhone : session.queueForMac;
    while (pendingQ.length > 0 && !ws.closed) {
      const next = pendingQ.shift();
      ws.sendJSON(next.env);
    }
    if (head?.length) ws._onData(head);
  });

  // Periodic heartbeat & expired pairing code cleanup
  const heartbeatTimer = setInterval(() => {
    const now = Date.now();
    prunePending(now);
    for (const s of sessions.values()) {
      for (const role of ['mac', 'phone']) {
        const ws = s[role];
        if (!ws) continue;
        if (now - ws.lastPong > 75_000) {
          ws.close(1001);
        } else {
          ws.ping();
        }
      }
    }
  }, 25_000);
  heartbeatTimer.unref?.();

  server.on('close', () => {
    clearInterval(heartbeatTimer);
    web.close();
    for (const s of sessions.values()) {
      s.mac?.close(1001);
      s.phone?.close(1001);
    }
  });

  return server;
}

// Run standalone when invoked directly
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const host = process.env.HOST || '127.0.0.1';
  const port = Number(process.env.PORT || 8787);
  const dataFile = process.env.DATA_FILE || path.join(__dirname, 'data', 'relay-state.json');
  const srv = createRelayServer({ dataFile });
  srv.listen(port, host, () => {
    console.log(`[aiquota-relay] listening on http://${host}:${port} (data: ${dataFile})`);
  });
}
