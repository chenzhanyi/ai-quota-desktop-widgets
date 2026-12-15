// Simulator-only fixture. Use the production relay and crypto with a synthetic Mac.
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import { createRelayServer } from '../../server/relay.mjs';
import { b64uEncode, b64uDecode, generateX25519Keypair, deriveSharedKey,
         encryptEnvelope, decryptEnvelope } from '../../server/crypto-e2ee.mjs';

const adminKey = randomUUID();
const icons = process.env.TEST_ICON ? {codex: readFileSync(process.env.TEST_ICON, 'base64')} : {};
const relay = createRelayServer({ adminKey });
const base = 'http://127.0.0.1:18709';
relay.listen(18709, '127.0.0.1');
await once(relay, 'listening');

async function invite() {
  const keys = generateX25519Keypair();
  const pub = b64uEncode(keys.publicKeyRaw);
  const response = await fetch(base + '/v1/pair/create', {
    method: 'POST', headers: { 'X-Relay-Secret': adminKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ mac_name: 'Studio Mac', mac_pub: pub })
  });
  if (!response.ok) throw new Error('Could not create test pairing');
  const { pair_id: pair, pair_code: code, mac_token: token } = await response.json();
  const mac = new WebSocket('ws://127.0.0.1:18709/v1/ws', {
    headers: { Authorization: 'Bearer ' + token }
  });
  let key, sent = 0, received = 0;
  const now = Math.floor(Date.now() / 1000);
  const sessionId = 'reminders';
  const providers = ['codex', 'claude', 'antigravity', 'deepseek'].map((id, i) =>
    ({ id, title: ['Codex', 'Claude Code', 'Antigravity', 'DeepSeek'][i], canSend: i === 0 }));
  const sessions = providers.map(({ id: provider }, i) => ({
    id: i === 0 ? sessionId : provider, provider, running: i === 1, readOnly: i === 2,
    title: ['檢查手機提醒', '整理行事曆週檢視', '改善離線同步', '更新旅遊筆記'][i],
    workspace: ['AI 額度', '行事曆', '備忘錄', '旅行手帳'][i], updatedAt: now - (i + 1) * 180
  }));
  let pending = [{
    id: 'task', provider: 'codex', providerTitle: 'Codex', kind: 'ask', source: 'MCP',
    session: sessions[0].title, detail: '', isNativeForm: false, canReplyWhileLocked: true,
    questions: [{ id: 'notice', header: '提醒設定', question: '收到新問題時，想先看到什麼？',
      mode: 'single', allowOther: false, options: [
        { label: '立即顯示提醒', description: '點一下就能開啟問卷。', recommended: true },
        { label: '只保留在提醒清單', description: '有空再回來查看。', recommended: false }
      ]
    }]
  }];
  const items = [
    { i: 0, role: 'user', text: '幫我確認手機上的提醒流程。' },
    { i: 1, role: 'assistant', text: '有問題需要你決定時，可以從提醒分頁直接作答。' }
  ];
  function send(payload) {
    mac.send(JSON.stringify(encryptEnvelope(key, pair, 'mac', ++sent, payload)));
  }
  mac.onmessage = ({ data }) => {
    const frame = JSON.parse(data);
    if (frame.type === 'paired') {
      key = deriveSharedKey(keys.privateKeyRaw, b64uDecode(frame.phone_pub), pair);
    }
    if (!key || frame.type !== 'envelope' || frame.from !== 'phone' || frame.seq <= received) return;
    const request = decryptEnvelope(key, pair, frame);
    received = frame.seq;
    const { kind, reqId, provider } = request;
    if (kind === 'sync') {
      send({ kind: 'hello', macLocked: false, allowLockedReplies: false, pending });
      send({ kind: 'caps', commandsEnabled: true, providers, icons });
      send({ kind: 'quota', quota: { updatedAt: now, cards: [
        { id: 'codex', title: 'Codex', badge: 'Pro', updatedAt: now, status: '', rows: [
          { label: '每週已用', value: '26%', percent: 26, detail: '週一重置' }
        ], footnote: '近 7 天 126M Token', trend: [] },
        { id: 'claude', title: 'Claude', badge: 'Desktop', updatedAt: now, status: '', rows: [
          { label: '5 小時已用', value: '12%', percent: 12, detail: '' },
          { label: '每週已用', value: '58%', percent: 58, detail: '' }
        ], footnote: '', trend: [] },
        { id: 'deepseek', title: 'DeepSeek', badge: '', status: '', rows: [
          { label: '已撤銷', value: 'USD 987.65', detail: '' }
        ], footnote: '', trend: [] },
        { id: 'deepseek', title: 'DeepSeek', badge: '', status: '權限不足，請前往 Mac 取得權限',
          rows: [], footnote: '', trend: [] }
      ] } });
    } else if (kind === 'sessions.list') {
      send({ kind: 'sessions', reqId, sessions });
    } else if (provider === 'codex' && request.sessionId === sessionId) {
      const reply = { reqId, provider, sessionId };
      if (kind === 'session.open') {
        const unchanged = request.knownTotal === items.length;
        send({ ...reply, kind: 'messages', items: unchanged ? [] : items, unchanged,
          total: items.length, from: unchanged ? items.length : 0, hasMore: false, running: false });
      } else if (kind === 'session.send' && request.text === 'Status' && items.length === 2) {
        send({ ...reply, kind: 'sendResult', state: 'started' });
        items.push({ i: 2, role: 'user', text: request.text },
                   { i: 3, role: 'assistant', text: '同步正常，這支 iPhone 已收到更新。' });
        send({ ...reply, kind: 'sendResult', state: 'done' });
      }
    } else if (kind === 'submit' && request.taskId === 'task' && request.answers?.length === 1) {
      const answer = request.answers[0];
      if (answer.id === 'notice' && answer.selected?.length === 1 && answer.selected[0] === 0) {
        pending = [];
        send({ kind: 'close', taskId: 'task', state: 'accepted' });
      }
    }
  };
  await once(mac, 'open');
  return base + '/app?' + new URLSearchParams({ code, pair, pub });
}

createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  if (req.url === '/healthz') return res.end('ready');
  if (req.method !== 'GET' || !['/', '/invite'].includes(req.url)) return res.writeHead(404).end();
  try {
    res.setHeader('Content-Type', 'text/plain; charset=utf-8');
    res.end(await invite());
  } catch {
    res.writeHead(500).end();
  }
}).listen(18710, '127.0.0.1', () => console.log('iOS UI relay ready'));
