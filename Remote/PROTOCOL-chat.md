# Remote Chat Protocol (phone ⇄ Mac, inside the E2EE envelope)

Everything below is the **plaintext JSON payload** that gets AES-256-GCM encrypted
by the existing envelope layer (`CapsuleRemoteCrypto` / `RemoteCrypto.kt`). The relay
never sees it. Field names are camelCase. Unknown fields must be ignored by both sides.
All new fields are optional so old builds keep working.

Limits (relay): WS frame ≤ 128 KB, 32 queued envelopes / pair, TTL ≤ 1800 s.
→ every Mac→phone chat payload must stay **≤ 48 KB plaintext**, and chat replies are
sent with `expires` = now + 30 s so they never crowd out task alerts in the offline queue.

## Phone → Mac (`kind`)

| kind | fields | meaning |
|---|---|---|
| `sessions.list` | `reqId`, `provider?` (`antigravity`\|`claude`\|`codex`\|`deepseek`), `limit?` (default 30 per provider) | list recent sessions |
| `session.open` | `reqId`, `provider`, `sessionId`, `before?` (absolute message index, exclusive; omit = newest page), `limit?` (default 30, max 60), `knownTotal?` | load a page of messages |
| `session.send` | `reqId`, `provider`, `sessionId`, `text` (≤ 4000 chars) | run a text command in that session on the Mac |

`session.open` with `knownTotal == current total` and no `before` → reply `messages` with `unchanged: true` and empty `items` (used for cheap polling).

## Mac → Phone (`kind`)

| kind | fields |
|---|---|
| `caps` | `commandsEnabled: Bool`, `providers: [{id, title, canSend: Bool}]` — sent right after `hello` and whenever the toggle changes |
| `sessions` | `reqId`, `sessions: [{provider, id, title, workspace, updatedAt (unix sec), running: Bool}]` newest first |
| `messages` | `reqId`, `provider`, `sessionId`, `title`, `items: [{i, role, text, ts?}]` (ascending by `i`), `from` (index of first item), `total`, `hasMore` (= `from > 0`), `unchanged?`, `running` |
| `sendResult` | `reqId`, `provider`, `sessionId`, `state`: `started` \| `done` \| `failed` \| `disabled` \| `busy`, `error?` |

`role`: `user` · `assistant` · `tool` (one-line summary such as `Bash · ls -la`) · `system`.
Text is plain text / light Markdown, each item truncated to 4000 chars with `…（已截斷）`.
Thinking / encrypted reasoning / huge tool outputs are never sent.

## Safety

* `session.send` is **off by default** on the Mac (setting 「允許手機傳送文字指令」). While off, reply `sendResult{state:"disabled"}`.
* Only sessions that exist in the Mac's local transcripts can be addressed; `sessionId` is validated against `[A-Za-z0-9_-]{1,128}`.
* One command at a time per session (`busy`), 10-minute hard timeout, output is discarded (the phone reloads the transcript afterwards).
* Execution mode is the CLI's *accept edits* level — never "bypass all permissions".
