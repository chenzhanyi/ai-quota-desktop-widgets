import crypto from 'node:crypto';
import fs from 'node:fs';
import { BlockList, isIP } from 'node:net';
import path from 'node:path';
import { promisify } from 'node:util';

const scrypt = promisify(crypto.scrypt);
const cookieName = '__Host-aiquota';
const lifetime = 12 * 60 * 60;
const derive = (password, salt) => scrypt(password, salt, 32, { N: 32768, r: 8, p: 3, maxmem: 64 << 20 });
const token = () => crypto.randomBytes(32).toString('base64url');

export function validAdmin(req, key) {
  const digest = value => crypto.createHash('sha256').update(value).digest();
  return Boolean(key) && crypto.timingSafeEqual(digest(req.headers['x-relay-secret'] || ''), digest(key));
}

// Trust exactly the configured reverse proxies, which must overwrite X-Real-IP.
export function clientAddress(trusted) {
  const proxies = new BlockList();
  const family = ip => isIP(ip) === 6 ? 'ipv6' : 'ipv4';
  for (const entry of trusted.split(',').map(s => s.trim()).filter(Boolean)) {
    const [ip, prefix, ...extra] = entry.split('/');
    if (!isIP(ip) || extra.length || (prefix !== undefined && !/^\d+$/.test(prefix))) {
      throw new Error('Invalid AIQUOTA_TRUSTED_PROXIES');
    }
    if (prefix === undefined) proxies.addAddress(ip, family(ip));
    else proxies.addSubnet(ip, Number(prefix), family(ip));
  }
  return req => {
    const peer = req.socket.remoteAddress;
    const forwarded = req.headers['x-real-ip'];
    if (isIP(peer) && isIP(forwarded) && proxies.check(peer, family(peer))) return forwarded;
    return peer;
  };
}

export function rateLimit(address) {
  const attempts = new Map();
  function limited(req) {
    const key = address(req);
    const now = Date.now();
    // Entries are ordered by creation with a fixed window. Evict oldest first.
    for (const [k, v] of attempts) {
      if (v.until > now) break;
      attempts.delete(k);
    }
    if (!attempts.has(key)) {
      if (attempts.size >= 2048) attempts.delete(attempts.keys().next().value);
      attempts.set(key, { n: 0, until: now + 60000 });
    }
    return ++attempts.get(key).n > 10;
  }
  limited.reset = () => attempts.clear();
  return limited;
}

// Pair credentials belong to a device. This additional, short-lived login belongs to a browser.
export function webAuth({ dataFile, adminKey, readBody, sendJSON, address }) {
  const file = dataFile && path.join(path.dirname(dataFile), 'web-auth.json');
  let record = file && fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : null;
  const logins = new Map();
  const limited = rateLimit(address);
  let busy = 0;

  function clear(id) {
    const entry = logins.get(id);
    if (!entry) return;
    logins.delete(id);
    clearTimeout(entry.timer);
    for (const ws of entry.sockets) ws.close(4003);
  }

  function session(req) {
    const id = req.headers.cookie?.split(/;\s*/).find(v => v.startsWith(cookieName + '='))?.slice(cookieName.length + 1);
    const entry = logins.get(id);
    if (entry && entry.until <= Date.now()) { clear(id); return; }
    return entry;
  }

  function cookie(res, id) {
    res.setHeader('Set-Cookie', cookieName + '=' + id + '; Path=/; Max-Age=' + (id ? lifetime : 0) + '; Secure; HttpOnly; SameSite=Strict');
  }

  function save(next) {
    if (file) {
      fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
      const tmp = file + '.' + token();
      try {
        fs.writeFileSync(tmp, JSON.stringify(next), { flag: 'wx', mode: 0o600 });
        fs.renameSync(tmp, file);
      } finally { fs.rmSync(tmp, { force: true }); }
    }
    record = next;
    for (const id of logins.keys()) clear(id);
    limited.reset();
  }

  async function handle(req, res, route) {
    const fail = (status, error) => sendJSON(res, status, { error });
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET' && route === '/v1/web/session') {
      res.writeHead(session(req) ? 204 : 401);
      return res.end();
    }
    if (req.method !== 'POST') return fail(404, 'not_found');
    if (['cross-site', 'same-site'].includes(req.headers['sec-fetch-site'])) return fail(403, 'origin');
    if (route === '/v1/web/logout') {
      clear(session(req)?.id);
      cookie(res, '');
      res.writeHead(204);
      return res.end();
    }
    const setting = route === '/v1/web/password';
    if (!setting && route !== '/v1/web/login') return fail(404, 'not_found');
    if (!adminKey || (!setting && !record)) return fail(503, 'setup_required');
    if (setting && !validAdmin(req, adminKey)) return fail(403, 'invalid_relay_secret');
    if (req.headers['content-type']?.split(';')[0].trim() !== 'application/json') return fail(400, 'json_required');
    if (!setting && limited(req)) return fail(429, 'try_later');
    let password;
    try { ({ password } = await readBody(req)); } catch { return fail(400, 'invalid_json'); }
    if (typeof password !== 'string' || Buffer.byteLength(password) > 256 ||
        (setting && (!password.trim() || [...password].length < 12))) return fail(400, 'invalid_password');
    if (busy >= 2) return fail(429, 'try_later');
    busy++;
    try {
      const current = record;
      const salt = setting ? token() : current.salt;
      const key = await derive(password, salt);
      if (current !== record) return fail(409, 'password_changed');
      if (setting) {
        save({ salt, hash: key.toString('base64url') });
      } else {
        if (!crypto.timingSafeEqual(key, Buffer.from(current.hash, 'base64url'))) return fail(401, 'invalid_password');
        if (logins.size >= 128) clear(logins.keys().next().value);
        clear(session(req)?.id);
        const id = token();
        const timer = setTimeout(() => clear(id), lifetime * 1000).unref();
        logins.set(id, { id, timer, until: Date.now() + lifetime * 1000, sockets: new Set() });
        cookie(res, id);
      }
      sendJSON(res, 200, { ok: true });
    } catch { fail(500, 'web_auth_failed'); }
    finally { busy--; }
  }

  return {
    handle, session,
    get configured() { return Boolean(adminKey && record); },
    close() { for (const id of logins.keys()) clear(id); },
  };
}
