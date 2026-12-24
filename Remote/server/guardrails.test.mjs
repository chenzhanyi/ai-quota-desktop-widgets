import assert from 'node:assert/strict';
import { once, EventEmitter } from 'node:events';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { request } from 'node:http';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import { clientAddress, rateLimit } from './web-auth.mjs';
import { createRelayServer, MinimalWebSocket } from './relay.mjs';

test('rate limits use trusted proxies only, evict oldest and isolate endpoints', () => {
  const address = clientAddress('172.29.224.2,192.0.2.0/24');
  const req = (ip, x) => ({ socket: { remoteAddress: ip }, headers: { 'x-real-ip': x } });
  assert.equal(address(req('127.0.0.1', '1.2.3.4')), '127.0.0.1');
  assert.equal(address(req('192.0.2.17', '1.2.3.4')), '1.2.3.4');
  assert.equal(address(req('172.29.224.2', 'bad')), '172.29.224.2');
  const login = rateLimit(address), claim = rateLimit(address);
  const a = req('172.29.224.2', '1.2.3.4');
  for (let i = 0; i < 10; i++) assert.equal(login(a), false);
  assert.equal(login(a), true);
  assert.equal(claim(a), false);
  for (let i = 0; i <= 2048; i++) assert.equal(login(req('172.29.224.2', '2001:db8::' + i)), false);
});

test('HTTP and upgrade validation, admin key, expiry and claim limits', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'aiquota-relay-'));
  const dataFile = join(dir, 'state.json');
  const expired = { pairId: '1', macTokenHash: 'h', createdAt: 1 };
  const bound = { ...expired, pairId: '2', macTokenHash: 'm', phonePub: 'p' };
  writeFileSync(dataFile, JSON.stringify({ pairs: [expired, bound] }));
  const server = createRelayServer({ dataFile, adminKey: 'test', trustedProxies: '' });
  t.after(() => {
    server.close();
    rmSync(dir, { recursive: true, force: true });
  });
  assert.deepEqual(JSON.parse(readFileSync(dataFile)).pairs, [bound]);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const status = (path, headers = {}, body = '{}') => new Promise((resolve, reject) => {
    request({ host: '127.0.0.1', port: server.address().port, method: body ? 'POST' : 'GET', path, headers }, res => {
      res.resume();
      resolve(res.statusCode);
    }).on('error', reject).end(body);
  });
  assert.equal(await status('//[', {}, ''), 400);
  assert.equal(await status('//[', { Connection: 'upgrade', Upgrade: 'websocket' }, ''), 400);
  assert.equal(await status('/v1/pair/create'), 403);
  assert.equal(await status('/v1/pair/create', { 'sec-fetch-mode': 'cors', 'x-relay-secret': 'test' }), 401);
  assert.equal(await status('/v1/pair/create', { 'x-relay-secret': 'test' }, 'null'), 400);
  for (let i = 0; i < 10; i++) assert.equal(await status('/v1/pair/claim'), 400);
  assert.equal(await status('/v1/pair/claim'), 429);
  assert.equal(await status('/healthz', {}, ''), 200);
});

test('fragment ordering, ping interleave, and large web base64 inputs', () => {
  function simulate(...frames) {
    const socket = new EventEmitter();
    const output = [];
    socket.write = frame => output.push(frame.readUInt16BE(2) || 'pong');
    socket.end = () => {};
    const ws = new MinimalWebSocket(socket);
    ws.onMessage = text => output.push(text);
    for (const op of frames) socket.emit('data', Buffer.from([op, 130, 0, 0, 0, 0, 0, 0]));
    socket.emit('close');
    return output;
  }
  assert.deepEqual(simulate(0x01, 0x81), [1002]);
  assert.deepEqual(simulate(0x80), [1002]);
  assert.deepEqual(simulate(0x01, 0x89, 0x80, 0x80), ['pong', '\0\0\0\0', 1002]);
  const source = readFileSync(new URL('./web/index.html', import.meta.url), 'utf8');
  const encode = Function(source.slice(source.indexOf('function b64uEnc'), source.indexOf('const b64uDec')) + 'return b64uEnc')();
  const large = Buffer.alloc(300000, 255);
  assert.equal(encode(large), large.toString('base64url'));
});

test('browser credentials require an active login even when GET omits Origin', async t => {
  const server = createRelayServer({ adminKey: 'fixture-only' });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  const port = server.address().port;
  const base = 'http://127.0.0.1:' + port;
  const setup = { 'content-type': 'application/json', 'x-relay-secret': 'fixture-only' };
  const password = JSON.stringify({ password: 'sample-password' });
  assert.equal((await fetch(base + '/v1/web/password', { method: 'POST', headers: setup, body: password })).status, 200);
  const login = await fetch(base + '/v1/web/login', { method: 'POST', headers: setup, body: password });
  const cookie = login.headers.get('set-cookie').split(';')[0];
  const created = await new Promise((resolve, reject) => {
    request(base + '/v1/pair/create', { method: 'POST', headers: setup }, res => {
      const parts = [];
      res.on('data', d => parts.push(d));
      res.on('end', () => resolve(JSON.parse(Buffer.concat(parts))));
    }).on('error', reject).end(JSON.stringify({ mac_pub: Buffer.alloc(32, 1).toString('base64url') }));
  });
  assert.ok(created.mac_token);
  const status = headers => new Promise((resolve, reject) => {
    request(base + '/v1/pair/status', { headers: {
      Host: 'relay.example', Authorization: 'Bearer ' + created.mac_token, 'sec-fetch-mode': 'cors', ...headers,
    } }, res => {
      res.resume();
      resolve(res.statusCode);
    }).on('error', reject).end();
  });
  assert.equal(await status({}), 401);
  assert.equal(await status({ cookie }), 200);
  assert.equal(await status({ cookie, Origin: 'http://relay.example' }), 401);
  assert.equal(await status({ cookie, Origin: 'https://relay.example' }), 200);
  assert.equal(await status({ cookie, Origin: 'https://elsewhere.example' }), 401);
  assert.equal(await status({ cookie, Host: '127.0.0.1:' + port, Origin: base }), 200);
});
