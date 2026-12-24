import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createRelayServer } from './relay.mjs';

// Never fall back to an operator's environment secret in the no-admin case.
delete process.env.AIQUOTA_RELAY_SECRET;

test('web login, logout, password rotation and restart', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'aiquota-web-auth-'));
  const dataFile = join(dir, 'state.json');
  const secret = randomUUID();
  const password = '🫐'.repeat(12);
  const replacement = '🔑'.repeat(64); // exactly 256 UTF-8 bytes
  let server;
  let base;

  async function stop() {
    if (server?.listening) await new Promise((resolve) => server.close(resolve));
  }
  t.after(async () => {
    await stop();
    rmSync(dir, { recursive: true, force: true });
  });
  async function start(adminKey) {
    await stop();
    server = createRelayServer({ dataFile, adminKey });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    base = `http://127.0.0.1:${server.address().port}`;
  }

  async function request(path, status, { password, admin, cookie } = {}) {
    const headers = {};
    if (admin) headers['X-Relay-Secret'] = admin;
    if (cookie) headers.Cookie = cookie;
    if (password !== undefined) headers['Content-Type'] = 'application/json';
    const res = await fetch(base + path, {
      method: password !== undefined || path === '/v1/web/logout' ? 'POST' : 'GET',
      headers, redirect: 'error',
      body: password === undefined ? undefined : JSON.stringify({ password }),
    });
    const text = await res.text();
    assert.equal(res.status, status, path);
    assert.equal(res.headers.get('cache-control'), 'no-store');
    return { text, setCookie: res.headers.get('set-cookie') };
  }
  const setPassword = (password, status, admin = secret) =>
    request('/v1/web/password', status, { password, admin });
  const login = (password, status) => request('/v1/web/login', status, { password });

  assert.throws(() => createRelayServer({ adminKey: '' }), /AIQUOTA_RELAY_SECRET/);
  await start(secret);
  for (const path of ['/', '/app']) {
    const { text } = await request(path, 200);
    assert.match(text, /type=["']password["']/i);
    assert.doesNotMatch(text, /codeInput/);
  }
  await request('/v1/web/session', 401);
  await login(password, 503);
  await setPassword(password, 403, 'wrong-secret');
  for (const invalid of ['🫐'.repeat(11), ' '.repeat(12), '中'.repeat(86)]) {
    await setPassword(invalid, 400);
  }
  await setPassword(password, 200);
  const file = join(dir, 'web-auth.json');
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.deepEqual(Object.keys(JSON.parse(readFileSync(file))).sort(), ['hash', 'salt']);
  await login(replacement, 401);
  const { setCookie } = await login(password, 200);
  assert.ok(setCookie);
  for (const flag of ['HttpOnly', 'Secure', 'SameSite=Strict', 'Max-Age=43200']) {
    assert.ok(setCookie.split(/;\s*/).some((part) => part.toLowerCase() === flag.toLowerCase()), flag);
  }
  const cookie = setCookie.split(';')[0];
  await request('/v1/web/session', 204, { cookie });
  assert.match((await request('/app', 200, { cookie })).text, /codeInput/);
  const logout = await request('/v1/web/logout', 204, { cookie });
  assert.match(logout.setCookie, /Max-Age=0\b|Expires=.*1970/i);
  await request('/v1/web/session', 401, { cookie });
  assert.doesNotMatch((await request('/app', 200, { cookie })).text, /codeInput/);

  const active = (await login(password, 200)).setCookie.split(';')[0];
  await setPassword(replacement, 200);
  await request('/v1/web/session', 401, { cookie: active });
  await start(secret);
  await login(password, 401);
  await login(replacement, 200);
  for (let i = 0; i < 8; i++) await login('x'.repeat(257), 400);
  await login(replacement, 429);
});
