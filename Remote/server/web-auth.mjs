import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';

const scrypt = promisify(crypto.scrypt);
const cookieName = '__Host-aiquota';
const lifetime = 12 * 60 * 60;
const derive = (password, salt) => scrypt(password, salt, 32, { N: 32768, r: 8, p: 3, maxmem: 64 << 20 });
const token = () => crypto.randomBytes(32).toString('base64url');

// Pair credentials belong to a device. This additional, short-lived login belongs to a browser.
export function webAuth({ dataFile, adminKey, readBody, sendJSON }) {
  const file = dataFile && path.join(path.dirname(dataFile), 'web-auth.json');
  let record = file && fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : null;
  const logins = new Map();
  const attempts = new Map();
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
    attempts.clear();
  }

  function limited(req) {
    const ip = req.socket.remoteAddress;
    const key = (ip === '127.0.0.1' || ip === '::1') && req.headers['x-real-ip'] || ip;
    const now = Date.now();
    for (const [k, v] of attempts) if (v.until <= now) attempts.delete(k);
    if (!attempts.has(key)) {
      if (attempts.size >= 2048) return true;
      attempts.set(key, { n: 0, until: now + 60000 });
    }
    return ++attempts.get(key).n > 10;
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
    if (setting && req.headers['x-relay-secret'] !== adminKey) return fail(403, 'invalid_relay_secret');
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
