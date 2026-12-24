# 遠端對話協議 · Android 與 Mac

以下說明適用於本機開發版。下載、部署、升級及配對見[使用說明](README.md)。網頁版可接收提醒、回答問卷和拒絕單次操作，對話清單及文字指令由原生 App 提供。

## 連線與封包

Mac 以 `X-Relay-Secret` 授權 `POST /v1/pair/create` 及 `POST /v1/web/password`。產生配對碼會取代舊配對，更新網頁密碼會保留配對。新碼有效 120 秒，Android 或已登入的瀏覽器可透過 `POST /v1/pair/claim` 兌換一次。

原生端連線 `/v1/ws` 使用 `Authorization: Bearer <token>`。瀏覽器先透過 `POST /v1/web/login` 取得有效 12 小時的 HttpOnly 登入 Cookie，握手時另傳 `aiquota-v1` 與 `bearer.<token>` 兩個子協議，伺服器選取前者。網址不帶裝置權杖。瀏覽器登出或密碼變更時，中繼會以 `4003` 關閉失效的網頁連線。瀏覽器登出僅撤銷目前工作階段。修改密碼會使所有瀏覽器工作階段失效。

新配對時，Mac 收到 paired 或 presence 只暫存候選公鑰，核對 pair_id 與本次配對期限。指紋取以下 UTF-8 字串的 SHA-256 前 10 位元組，以大寫十六進位分五組顯示。兩個公鑰皆使用無填充的 Base64URL，順序固定。

```text
AIQuota-verify-v1|<pair_id>|<mac_pub>|<phone_pub>
```

使用者在 Mac 確認指紋一致後才儲存手機公鑰並啟用同步。取消或逾時需重新配對。網站程式由中繼提供，請只在可信任的主機使用網頁版。

配對後，Android 連上 `/v1/ws` 時傳送 `sync`。Mac 在收到同步要求或手機上線時傳送 `hello` 任務快照，接著傳送 `caps`。Mac 變更「允許手機傳送文字指令」時也會更新 `caps`。手機斷線或 Mac 離線時清除傳送能力，重連後重新確認。

下表列出加密前的 UTF-8 JSON。欄位採 camelCase，`?` 代表選填，兩端忽略未知欄位。每個請求使用獨立 `reqId`，Android 產生 UUID，Mac 原樣帶回。時間皆為 Unix 秒。

| Android → Mac 的 `kind` | 欄位 | 用途 |
| --- | --- | --- |
| `sessions.list` | `reqId`, `provider?`, `limit?` | 不指定平台時合併各平台。每平台預設 30 筆，上限 100 筆。 |
| `session.open` | `reqId`, `provider`, `sessionId`, `before?`, `limit?`, `knownTotal?` | 省略 `before` 讀取最新一頁。預設 30 則，上限 60 則。 |
| `session.send` | `reqId`, `provider`, `sessionId`, `text` | 接續現有對話。去除首尾空白後須有內容，最多 4,000 字。 |

| Mac → Android 的 `kind` | 欄位 |
| --- | --- |
| `caps` | `commandsEnabled`, `providers: [{id, title, canSend}]`, `icons?` |
| `quota` | `quota: {updatedAt, cards}` |
| `sessions` | `reqId`, `sessions: [{provider, id, title, workspace, updatedAt, running, readOnly?}]` |
| `messages` | `reqId`, `provider`, `sessionId`, `title`, `items: [{i, role, text, ts?}]`, `from`, `total`, `hasMore`, `unchanged?`, `running`, `error?` |
| `sendResult` | `reqId`, `provider`, `sessionId`, `state`, `queued?`, `error?` |
| `submitError` | `taskId`, `error`，核對失敗時保留問卷與草稿 |

## 鎖屏作答

`hello` 和 `lockState` 分別以 `allowLockedNativeForms` 與 `allowLockedReplies` 傳送原生問卷及 MCP／Hook 的授權。缺少任一欄位時，對應能力預設關閉。鎖屏時還需要任務的 `canReplyWhileLocked` 為真。原生操作只接受 `kind=ask`、`isNativeForm=true` 的題目，Mac 重新檢查本機路徑、主控台、輔助使用權限及答案。原生問卷不走文字指令。未確認提交結果時回傳 `close` 和 `state=uncertain`。

## 工具圖示和額度

沿用端對端加密通道。支援此功能的 Mac 在 `caps` 附上選填的 `icons`，以 `codex`、`claude`、`antigravity`、`deepseek`、`grok` 為鍵，值為每張不超過 12,000 字元的 64×64 PNG 標準 Base64。圖示由 Mac 從對應 App 取得，手機驗證格式和尺寸後才使用。

Mac 在同步與讀數變更時送出 `kind=quota`，`quota` 包含 `updatedAt` 與 `cards`。每張卡包含 `id`、`title`、`badge`、`updatedAt?`、`status`、`rows`、`footnote`、`trend`，可附加 `stats` 和 `models`。每列以 `label`、`value`、`percent?`、`detail` 表示。百分比範圍 0 到 100，標籤會說明已用或剩餘。手機的同步要求不會額外查詢供應商。

每次收到額度時整批取代，拒絕授權的來源僅保留識別碼、名稱及「權限不足，請前往 Mac 取得權限」。同一批若有重複識別碼，以拒絕狀態優先。Mac 匯出前會排除未授權來源的統計、原始錯誤、帳號識別碼、金鑰及查詢網址。

## 對話與分頁

- Mac 讀取 `codex`、`claude`、`antigravity`、`deepseek` 的本機紀錄。Codex 依開頭的工作階段資料排除可辨識的子代理與背景審查。Grok Bot 僅接收任務提醒與問卷，另走 `show` 與 `close`。
- 不同專案目錄若保留同一個 Claude 會話 ID，Mac 只列出最近更新的檔案。打開及接續對話時也採用同一規則。Android 依平台和會話 ID 去重。
- Antigravity 合併桌面和 CLI 目錄，排除摘要中有父對話的紀錄，ID 相同時優先讀取 CLI。手機和 Mac 都會拒絕傳送至 `readOnly: true` 的對話。
- DeepSeek Harness 讀取 v4 JSONL 或 Zstandard 壓縮紀錄，排除繼承、派生和背景任務，僅顯示使用者問題和回合成功結束時的最終回答。
- Mac 按最近更新排序，`workspace` 僅傳目錄短名。Android 將 `running` 的對話置頂。此旗標只追蹤遠端功能啟動的指令。搜尋只比對已載入的標題、專案和平台。
- `i` 從 0 開始，依序遞增。`from` 是本頁起點，`total` 是可顯示訊息總數，`hasMore` 等同 `from > 0`。讀取上一頁時令 `before` 等於目前最早的 `i`，回傳內容不含該筆。超過 80 MiB 的一般紀錄只解析尾端範圍內的完整行。Harness 則由開頭解碼，輸入及輸出各限制為 80 MiB。
- `role` 目前有 `user`、`assistant`、`tool`。傳送文字及單行工具摘要，略過推理區塊與工具輸出。摘要可能含命令或路徑。每則正文最多 4,000 個字元或 24,000 個 UTF-8 位元組，超限附加 `…（已截斷）`。列表和訊息頁以 48 KiB 明文為預算，實際筆數可能更少。
- Android 在前景開啟對話時約每 8 秒同步一次，傳送或執行中約每 3 秒一次。省略 `before` 且 `knownTotal` 等於現有總數時，Mac 回傳 `unchanged: true` 和空的 `items`。保留既有內容與分頁起點。若訊息內容變更但數量相同，可手動重新載入，略過 `knownTotal`。
- 列表、最新頁、較早頁及傳送各自核對 `reqId`。忽略過期或不相符的讀取回覆。較早頁只補入相鄰歷史，保留最新狀態。總數縮減或新舊範圍中斷時，以最新頁重建。找不到對話時 `messages.error` 為 `session not found`。

## 傳送與回執

Mac 的文字指令開關預設關閉，獨立於鎖屏回覆設定。Android 要求兩端在線、`commandsEnabled` 和該平台 `canSend` 皆為真，且對話非唯讀、沒有正在傳送或執行的指令。Mac 再檢查開關、內容、對話和對應工具。識別碼限 1 至 128 個 ASCII 英數字、底線或連字號，首字不可是連字號。

| 平台 | Mac 執行方式 |
| --- | --- |
| Codex | `codex exec resume --json`，沿用 CLI 的權限設定。僅在接續前被相同 UUID 的既有寫入程序拒絕且未收到任何事件時，使用同一個 CLI 的 `codex queue --thread` 排入原對話一次。逾時或其他失敗不重送。 |
| Claude Code | `claude` 搭配 `--resume` 和 `--permission-mode acceptEdits`。 |
| Antigravity | `agy` 搭配 `--conversation` 和 `--mode accept-edits`。新版 CLI 的獨立紀錄存於 `~/.gemini/antigravity-cli`。 |
| DeepSeek Harness | 使用輔助使用功能定位已登入的前景視窗，核對唯一的對話 ID、輸入框、空白草稿和送出按鈕。只向該程式送入文字，再次核對全文和對話後點送出，不使用剪貼簿。鎖屏時停用。 |

指令可能修改本機檔案。每個平台與對話組合一次只執行一個遠端指令，CLI 逾 10 分鐘後要求終止。Harness 最多等候 10 分鐘，逾時會停止追蹤，程式中的工作仍可能繼續。標準輸出不直接傳送，手機重新讀取對話紀錄。

- `started` 表示 Mac 已接受啟動要求。CLI 正常結束，或 Harness 紀錄出現相符問題和已完成的回答時，回傳 `done`。啟動或執行失敗回傳 `failed`，可能附有錯誤摘要。`disabled` 表示 Mac 未開啟指令，`busy` 表示同一對話已有指令在執行。
- WebSocket 接受排入佇列後，Android 暫時顯示待確認文字。看到送出後新增的同內容使用者訊息，或收到相符的 `done`，即清除暫存文字。若 `done` 附有 `queued: true`，表示 Codex CLI 已將訊息排入佇列，原對話可能尚未接收。手機顯示排隊提示，直到讀到新增的使用者訊息或送出下一則。`sendResult` 與任務完成提醒分開。
- 列表、讀頁和未確認的傳送約 14 秒逾時。執行中的傳送等候上限約 630 秒。失敗或逾時時，尚未確認的文字可回填空白草稿。Android 不自動重送。**逾時不會取消 Mac 上的指令**，請先核對對話。新請求取代舊請求後，舊回執不再影響新請求。

## 傳輸限制

X25519 與 HKDF-SHA256 產生配對金鑰，再以 AES-256-GCM 加密。附加驗證資料為 `pairId|from|seq`。Mac、Android 與網頁按配對保存序號，只接受來自對端且序號遞增的有效密文。序號從 1 開始，上限為 2147483647，驗證成功後才推進已接收的序號。重連或重啟後序號可跳號。

中繼的 WebSocket 訊息上限為 128 KiB。離線時每個配對、每個方向最多暫存 32 個加密封包，超限移除最舊項目。Mac 對話回覆及 `caps` 設 30 秒有效期。未帶 `expires` 的封包預設保留 120 秒，最長 1,800 秒。暫存不保證送達，也不會將 `reqId` 當作防止重複執行的憑據。
