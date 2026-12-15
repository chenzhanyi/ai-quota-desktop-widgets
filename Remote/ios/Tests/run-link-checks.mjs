// Run with Node.js 26 and the macOS command line tools.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { spawn, execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createRelayServer } from '../../server/relay.mjs';
import { b64uEncode, b64uDecode, generateX25519Keypair, deriveSharedKey,
         encryptEnvelope, decryptEnvelope } from '../../server/crypto-e2ee.mjs';

const dir = mkdtempSync(join(tmpdir(), 'aiquota-ios-link-'));
const bin = join(dir, 'link');
const adminKey = randomUUID();
const relay = createRelayServer({adminKey});
const redirect = createServer();
let mac, phone;
try {
  execFileSync('swiftc', ['-swift-version', '5', '-D', 'PHONE_CORE_TEST', '-D', 'PHONE_LINK_TEST',
    '../../../Sources/Capsule/CapsuleRemoteCrypto.swift', '../Core/PhoneLink.swift',
    '../Core/PhonePairing.swift', 'LinkChecks.swift', '-o', bin], {cwd: import.meta.dirname, stdio: 'inherit'});
  relay.on('upgrade', (request, socket) => {
    if (request.headers.authorization !== 'Bearer ' + active.mac_token) phone = socket;
  });
  relay.listen(0, '127.0.0.1');
  await once(relay, 'listening');
  const base = 'http://127.0.0.1:' + relay.address().port;
  const kp = generateX25519Keypair();
  const pub = b64uEncode(kp.publicKeyRaw);
  async function create() {
    const result = await fetch(base + '/v1/pair/create', {method:'POST',
      headers:{'X-Relay-Secret': adminKey, 'Content-Type':'application/json'},
      body:JSON.stringify({mac_pub: pub, mac_name:'Mac QA'})});
    assert.equal(result.status, 200);
    const pair = await result.json();
    return {...pair, url: base + '/app?' + new URLSearchParams({code:pair.pair_code, pub, pair:pair.pair_id})};
  }
  const active = await create(), waiting = await create();
  redirect.on('request', (_req, res) => {
    res.writeHead(307, {Location: base + '/v1/pair/claim'});
    res.end();
  });
  redirect.listen(0, '127.0.0.1');
  await once(redirect, 'listening');
  const redirected = active.url.replace(base, 'http://127.0.0.1:' + redirect.address().port);
  const headers = {Authorization: 'Bearer ' + active.mac_token};
  mac = new WebSocket(base.replace('http:', 'ws:') + '/v1/ws', {headers});
  let key, first, last = 0;
  mac.onmessage = ({data}) => {
    const frame = JSON.parse(data);
    if (frame.type === 'paired') {
      key = deriveSharedKey(kp.privateKeyRaw, b64uDecode(frame.phone_pub), active.pair_id);
    }
    if (frame.type !== 'envelope') return;
    assert.equal(frame.seq, ++last);
    assert.deepEqual(decryptEnvelope(key,active.pair_id,frame), {kind:'sync'});
    const seal = (seq, kind, exp) => encryptEnvelope(key, active.pair_id, 'mac', seq, {kind}, exp);
    const send = item => mac.send(JSON.stringify(item));
    if (last === 1) {
      first = seal(1, 'hello');
      send(first);
      send({...first, seq:100}); // invalid authentication must not advance the counter
      send(first);
      send(seal(2,'expired', 1));
      send(seal(3,'caps'));
    } else if (last === 2) {
      send(first);
      const old = phone;
      setTimeout(() => old.destroy(), 100);
    } else if (last === 3) {
      void fetch(base + '/v1/pair/revoke', {method:'POST', headers});
    }
  };
  await once(mac, 'open');
  const child = spawn(bin, [active.url,waiting.url,redirected], {stdio: 'inherit',timeout:45000});
  const [code,signal] = await once(child,'exit');
  assert.equal(code,0, signal);
  assert.equal(last,3);
  assert.equal((await (await fetch(base + '/healthz')).json()).pairs,0);
} finally {
  phone?.destroy();
  mac?.close();
  relay.close();
  redirect.close();
  rmSync(dir,{recursive:true, force:true});
}
