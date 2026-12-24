#!/usr/bin/env node
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { request } from 'node:http';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import { createRelayServer } from '../../Remote/server/relay.mjs';
import {
  b64uEncode,
  b64uDecode,
  generateX25519Keypair,
  deriveSharedKey,
  encryptEnvelope,
  decryptEnvelope,
} from '../../Remote/server/crypto-e2ee.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const swiftBin = process.argv[2];
if (!swiftBin) {
  console.error('Usage: node run-remote-e2e.mjs <compiled-swift-bin>');
  process.exit(2);
}

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'aiquota-xlang-'));
const relay = createRelayServer({ adminKey: 'test-only', dataFile: path.join(tmpDir, 'relay.json') });
await new Promise((r) => relay.listen(0, '127.0.0.1', r));
const { port } = relay.address();
const relayURL = `http://127.0.0.1:${port}`;

let phoneWS, macProc;
try {
  macProc = spawn(swiftBin, [relayURL], { stdio: ['pipe', 'pipe', 'pipe'] });
  const macExit = new Promise(resolve => macProc.once('close', resolve));
  macProc.stderr.on('data', (d) => process.stderr.write(d));

  const rl = readline.createInterface({ input: macProc.stdout });
  const events = [];
  let resolvers = [];
  rl.on('line', (line) => {
    try {
      const obj = JSON.parse(line);
      if (resolvers.length > 0) resolvers.shift()(obj);
      else events.push(obj);
    } catch {
      // ignore non-json
    }
  });
  const nextEvent = () =>
    events.length > 0
      ? Promise.resolve(events.shift())
      : new Promise((resolve, reject) => {
          const t = setTimeout(() => reject(new Error('Mac event timeout')), 8000);
          resolvers.push((v) => {
            clearTimeout(t);
            resolve(v);
          });
        });

  // 1. Wait for Swift Mac Bridge to create pairing code on Relay
  const ready = await nextEvent();
  assert.equal(ready.event, 'pair_ready');

  // 2. Phone claims pairing code with Node X25519 keypair
  const phoneKP = generateX25519Keypair();
  const claimRes = await new Promise((resolve, reject) => {
    const req = request(`${relayURL}/v1/pair/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
    }, res => {
      const data = [];
      res.on('data', chunk => data.push(chunk));
      res.on('end', () => resolve({ status: res.statusCode, json: () => JSON.parse(Buffer.concat(data)) }));
    }).on('error', reject);
    req.end(JSON.stringify({
      pair_code: ready.pairCode,
      phone_pub: b64uEncode(phoneKP.publicKeyRaw),
      phone_name: 'OPPO ColorOS 17',
    }));
  });
  assert.equal(claimRes.status, 200);
  const claimed = await claimRes.json();
  assert.equal(claimed.pair_id, ready.pairId);
  assert.equal(claimed.mac_pub, ready.macPub);

  const transcript = ['AIQuota-verify-v1', ready.pairId, ready.macPub, b64uEncode(phoneKP.publicKeyRaw)].join('|');
  const fingerprint = createHash('sha256').update(transcript).digest('hex').slice(0, 20).toUpperCase().match(/.{4}/g).join(' ');
  assert.deepEqual(await nextEvent(), { event: 'verify', fingerprint });
  macProc.stdin.end(fingerprint + '\n');
  const phoneKey = deriveSharedKey(phoneKP.privateKeyRaw, b64uDecode(claimed.mac_pub), claimed.pair_id);

  // 3. Phone opens WebSocket and receives Swift-encrypted ask + approval events
  phoneWS = new WebSocket(`ws://127.0.0.1:${port}/v1/ws`, { headers: { Authorization: `Bearer ${claimed.phone_token}` } });
  const received = [];
  let seq = 1;
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('WS timeout')), 8000);
    phoneWS.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.type === 'envelope') {
        const inner = decryptEnvelope(phoneKey, claimed.pair_id, msg);
        received.push(inner);
        if (received.length === 3) {
          clearTimeout(timer);
          resolve();
        }
      }
    });
  });

  const askMsg = received.find((m) => m.kind === 'show' && m.task.id === 'task-ask-1');
  const denyMsg = received.find((m) => m.kind === 'show' && m.task.id === 'task-deny-1');
  assert.ok(askMsg && denyMsg, 'Both Swift CryptoKit encrypted tasks decrypted cleanly by Node Phone');
  assert.equal(askMsg.task.questions[0].question, 'Which phone?');
  assert.equal(askMsg.task.questions[0].options[1].recommended, true);
  assert.equal(denyMsg.task.detail, 'Bash · test123456');
  const hello = received.find(m => m.kind === 'hello');
  assert.equal(hello.macLocked, true);
  assert.equal(hello.allowLockedNativeForms, true);
  assert.equal(hello.allowLockedReplies, false);
  assert.equal(hello.pending[0].isNativeForm, true);
  assert.equal(hello.pending[0].canReplyWhileLocked, true);
  assert.equal(hello.pending[0].codexThread, undefined);
  phoneWS.send(JSON.stringify(encryptEnvelope(phoneKey, claimed.pair_id, 'phone', seq++, {
    kind: 'submit', taskId: 'native-1', answers: [{ id: 'q1', selected: [1] }],
  })));

  // 4. Phone sends disallowed "allow" (must be ignored), then valid "submit" and "decline"
  phoneWS.send(JSON.stringify(encryptEnvelope(phoneKey, claimed.pair_id, 'phone', seq++, { kind: 'allow', taskId: 'task-deny-1' })));
  // Send 3-question batch where q1/q2 intentionally omit "other" (regression test for Android default-omission bug)
  phoneWS.send(
    JSON.stringify(
      encryptEnvelope(phoneKey, claimed.pair_id, 'phone', seq++, {
        kind: 'submit',
        taskId: 'task-ask-1',
        answers: [
          { id: 'q1', selected: [1] },
          { id: 'q2', selected: [0, 1] },
          { id: 'q3', selected: [], other: 'OPPO+vivo' },
        ],
      })
    )
  );
  phoneWS.send(
    JSON.stringify(
      encryptEnvelope(phoneKey, claimed.pair_id, 'phone', seq++, {
        kind: 'decline',
        taskId: 'task-deny-1',
      })
    )
  );

  // 5. Wait for Swift Mac Bridge to confirm all decrypted actions & clean exit
  let verified = false;
  while (!verified) {
    const ev = await nextEvent();
    if (ev.event === 'verified_all') verified = true;
  }

  const exitCode = await macExit;
  assert.equal(exitCode, 0, 'Swift Mac Bridge exited cleanly after revoke');
  assert.ok(received.some(m => m.kind === 'submitError' && m.taskId === 'native-1' && m.error === 'fixture mismatch'));
  console.log('Cross-Language Swift(CryptoKit) <-> Node(Relay) <-> Phone E2EE PASSED');
} finally {
  // A failed assertion may leave the Mac fixture waiting for the fingerprint on stdin.
  if (macProc?.exitCode === null && macProc.signalCode === null) macProc.kill();
  phoneWS?.close();
  relay.close();
  fs.rmSync(tmpDir, { recursive: true, force: true });
}
