import assert from 'node:assert/strict';
import { request } from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRelayServer } from './relay.mjs';
import {
  b64uEncode,
  b64uDecode,
  generateX25519Keypair,
  deriveSharedKey,
  encryptEnvelope,
  decryptEnvelope,
} from './crypto-e2ee.mjs';

// Native clients send Authorization without browser Fetch Metadata headers.
function nativeRequest(url, { method, headers, body } = {}) {
  return new Promise((resolve, reject) => {
    request(url, { method, headers }, res => {
      const parts = [];
      res.on('data', part => parts.push(part));
      res.on('end', () => resolve({ status: res.statusCode, json: () => JSON.parse(Buffer.concat(parts)) }));
    }).on('error', reject).end(body);
  });
}

function waitWSOpen(ws) {
  return new Promise((resolve, reject) => {
    ws.addEventListener('open', () => resolve(), { once: true });
    ws.addEventListener('error', (e) => reject(e), { once: true });
  });
}

function nextWSJSON(ws, predicate = () => true, timeoutMs = 4000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('WS message timeout')), timeoutMs);
    const handler = (ev) => {
      const data = JSON.parse(ev.data);
      if (predicate(data)) {
        clearTimeout(timer);
        ws.removeEventListener('message', handler);
        resolve(data);
      }
    };
    ws.addEventListener('message', handler);
  });
}

async function run() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'aiquota-relay-test-'));
  const dataFile = path.join(tmpDir, 'state.json');
  const server = createRelayServer({ dataFile, adminKey: 'test-secret' });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const base = `http://127.0.0.1:${port}`;

  try {
    // 1. Health check
    const health = await (await nativeRequest(`${base}/healthz`)).json();
    assert.equal(health.ok, true);

    // 2. Mac creates single-use pair code
    const macKP = generateX25519Keypair();
    const phoneKP = generateX25519Keypair();

    const createRes = await nativeRequest(`${base}/v1/pair/create`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-relay-secret': 'test-secret' },
      body: JSON.stringify({ mac_pub: b64uEncode(macKP.publicKeyRaw), mac_name: 'Studio Mac' }),
    });
    assert.equal(createRes.status, 200);
    const created = await createRes.json();
    assert.ok(created.pair_code && created.mac_token && created.pair_id);

    // 3. Phone claims pair code (single-use)
    const claimRes = await nativeRequest(`${base}/v1/pair/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        pair_code: created.pair_code,
        phone_pub: b64uEncode(phoneKP.publicKeyRaw),
        phone_name: 'vivo OriginOS 6',
      }),
    });
    assert.equal(claimRes.status, 200);
    const claimed = await claimRes.json();
    assert.equal(claimed.pair_id, created.pair_id);
    assert.equal(claimed.mac_pub, b64uEncode(macKP.publicKeyRaw));

    // Reusing pair code must fail
    const reuseRes = await nativeRequest(`${base}/v1/pair/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        pair_code: created.pair_code,
        phone_pub: b64uEncode(phoneKP.publicKeyRaw),
        phone_name: 'Attacker',
      }),
    });
    assert.equal(reuseRes.status, 404);

    // 4. Derive symmetric E2EE keys on both sides and verify match
    const macKey = deriveSharedKey(macKP.privateKeyRaw, phoneKP.publicKeyRaw, created.pair_id);
    const phoneKey = deriveSharedKey(phoneKP.privateKeyRaw, b64uDecode(claimed.mac_pub), created.pair_id);
    assert.deepEqual(macKey, phoneKey);

    // 5. Mac connects while Phone is offline, sends an encrypted ask envelope -> queued
    const macWS = new WebSocket(`ws://127.0.0.1:${port}/v1/ws`, { headers: { Authorization: `Bearer ${created.mac_token}` } });
    await waitWSOpen(macWS);
    const askEnv = encryptEnvelope(
      macKey,
      created.pair_id,
      'mac',
      1,
      { kind: 'show', task: { id: 't1', provider: 'claude', kind: 'ask', questions: [{ id: 'q1', question: 'Deploy?' }] } },
      Math.floor(Date.now() / 1000) + 300
    );
    // Invalid metadata must never reach the phone or enter the offline queue.
    for (const fields of [{ seq: -1 }, { seq: 0 }, { seq: 2 ** 31 }, { id: 'x'.repeat(129) }]) {
      macWS.send(JSON.stringify({ ...askEnv, ...fields }));
    }
    macWS.send(JSON.stringify(askEnv));

    // 6. Phone connects -> receives buffered encrypted ask envelope & decrypts cleanly
    const phoneWS = new WebSocket(`ws://127.0.0.1:${port}/v1/ws`, { headers: { Authorization: `Bearer ${claimed.phone_token}` } });
    const receivedEnvPromise = nextWSJSON(phoneWS, (m) => m.type === 'envelope');
    await waitWSOpen(phoneWS);
    const receivedEnv = await receivedEnvPromise;
    assert.equal(receivedEnv.from, 'mac');
    assert.equal(receivedEnv.id, askEnv.id);
    const decryptedAsk = decryptEnvelope(phoneKey, created.pair_id, receivedEnv);
    assert.equal(decryptedAsk.task.id, 't1');
    assert.equal(decryptedAsk.task.questions[0].question, 'Deploy?');

    // Tampered sequence number must fail GCM authentication
    assert.throws(() => decryptEnvelope(phoneKey, created.pair_id, { ...receivedEnv, seq: 999 }));

    // 7. Phone sends encrypted answer back -> Mac receives & decrypts
    const macReplyPromise = nextWSJSON(macWS, (m) => m.type === 'envelope');
    const replyEnv = encryptEnvelope(phoneKey, created.pair_id, 'phone', 1, {
      kind: 'submit',
      taskId: 't1',
      answers: [{ id: 'q1', selected: [0], other: '' }],
    });
    phoneWS.send(JSON.stringify(replyEnv));
    const macReceived = await macReplyPromise;
    const decryptedReply = decryptEnvelope(macKey, created.pair_id, macReceived);
    assert.equal(decryptedReply.kind, 'submit');
    assert.equal(decryptedReply.taskId, 't1');

    // 8. Revoke pairing -> both tokens invalidated immediately
    const revokeRes = await nativeRequest(`${base}/v1/pair/revoke`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${created.mac_token}` },
    });
    assert.equal(revokeRes.status, 200);
    const statusAfter = await nativeRequest(`${base}/v1/pair/status`, {
      headers: { Authorization: `Bearer ${claimed.phone_token}` },
    });
    assert.equal(statusAfter.status, 401);

    macWS.close();
    phoneWS.close();
    console.log('AIQuota Relay E2EE Tests PASSED');
  } finally {
    server.close();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
