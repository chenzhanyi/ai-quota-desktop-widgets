import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { request } from 'node:http';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import { clientAddress, rateLimit } from './web-auth.mjs';
import { createRelayServer } from './relay.mjs';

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
  assert.equal(await status('/v1/pair/create', { 'x-relay-secret': 'test' }, 'null'), 400);
  for (let i = 0; i < 10; i++) assert.equal(await status('/v1/pair/claim'), 400);
  assert.equal(await status('/v1/pair/claim'), 429);
  assert.equal(await status('/healthz', {}, ''), 200);
});
