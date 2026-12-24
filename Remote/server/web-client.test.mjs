import assert from 'node:assert/strict';
import { readFileSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { encryptEnvelope } from './crypto-e2ee.mjs';

const source = readFileSync(new URL('./web/index.html', import.meta.url), 'utf8');
const script = source.split('<script>')[1].split('</script>')[0];
new Function(script); // Parse the complete script, including event handlers.

test('browser authenticates Mac messages before persisting the receive counter', async () => {
  const storage = new Map();
  const localStorage = {
    getItem: key => storage.get(key) ?? null,
    setItem: (key, value) => storage.set(key, value),
    removeItem: key => storage.delete(key),
  };
  const open = new Function('localStorage', 'navigator', script.split('function updatePill')[0] +
    'return { state, receiveEnvelope, clearPair, STORE_KEY };');
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const aesKey = await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['decrypt']);
  const pair = { pairId: 'browser-test' };
  const ws = {};
  const page = () => {
    const api = open(localStorage, {});
    Object.assign(api.state, { pair, aesKey, ws });
    localStorage.setItem(api.STORE_KEY, JSON.stringify(pair));
    return api;
  };
  const first = page();
  const msg = seq => encryptEnvelope(bytes, pair.pairId, 'mac', seq, { kind: 'hello' });
  for (const seq of [0, -1, 0.1, '3', 2 ** 32]) {
    assert.equal(await first.receiveEnvelope({ ...msg(1), seq }, ws), undefined);
  }
  const phone = encryptEnvelope(bytes, pair.pairId, 'phone', 9, { kind: 'hello' });
  assert.equal(await first.receiveEnvelope(phone, ws), undefined);
  await assert.rejects(first.receiveEnvelope({ ...msg(1), seq: 99 }, ws));
  assert.equal((await first.receiveEnvelope(msg(3), ws)).kind, 'hello');
  const resumed = page();
  assert.equal(await resumed.receiveEnvelope(msg(3), ws), undefined);
  assert.equal(await resumed.receiveEnvelope(msg(1), ws), undefined);
  assert.equal(await resumed.receiveEnvelope(msg(4), {}), undefined);
  assert.equal((await resumed.receiveEnvelope(msg(4), ws)).kind, 'hello');
  resumed.clearPair();
  assert.equal(storage.size, 0);
});

test('browser shows the same fingerprint as native clients', async () => {
  const el = { hidden: true };
  const show = new Function('document', script.split('function updatePill')[0] + 'return showFingerprint;')({
    getElementById: () => el,
  });
  await show({ pairId: 'pair', macPub: 'mac', privJwk: { x: 'phone' } });
  assert.equal(el.hidden, false);
  assert.match(el.textContent, /3CA2 7A42 403B 60E7 D316$/);
});

test('focused reply survives lock changes, incoming tasks and reorder', { skip: !process.env.CHROME_BIN }, t => {
  const dir = mkdtempSync(join(tmpdir(), 'aiquota-web-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, 'test.html');
  writeFileSync(path, source.replace('</body>', `<script>
    state.pair = {pairId: 'test'};
    const q = { id: 'a', kind: 'ask', questions: [{ question: 'Reply', mode: 'text' }] };
    const other = {...q, id: 'b'};
    state.tasks = [q];
    renderTasks();
    const ta = document.querySelector('textarea');
    ta.focus();
    ta.dispatchEvent(new CompositionEvent('compositionstart'));
    ta.value = '注音測試';
    ta.dispatchEvent(new Event('input'));
    ta.setSelectionRange(1, 3);
    state.macLocked = true;
    state.tasks = [other, q];
    renderTasks();
    const blocked = ta.closest('article').querySelector('[data-act=submit]').disabled;
    state.macLocked = false;
    // A repeated snapshot can serialize the same question in another key order.
    const refreshed = {...q, providerTitle: 'Updated', questions: [{ mode: 'text', question: 'Reply' }]};
    state.tasks = [refreshed, other];
    renderTasks();
    state.tasks = [refreshed];
    renderTasks();
    const preserved = blocked && !document.querySelector('[data-act=submit]').disabled &&
        document.activeElement === ta && ta.selectionStart === 1 && ta.selectionEnd === 3 &&
        document.querySelector('.origin strong').textContent === 'Updated' && ta.value === '注音測試';
    state.tasks = [{...q, questions: [{mode: 'text', question: 'Different question'}]}];
    renderTasks();
    if (preserved && document.querySelector('textarea').value === '' &&
        document.querySelector('[data-act=submit]').disabled) document.title = 'OK';
  </script></body>`));
  const dom = execFileSync(process.env.CHROME_BIN, ['--headless', '--disable-gpu', '--no-first-run',
    '--user-data-dir=' + dir, '--dump-dom', pathToFileURL(path).href], { timeout: 20000, encoding: 'utf8', stdio: ['ignore','pipe','pipe'] });
  assert.ok(dom.includes('<title>OK</title>'));
});
