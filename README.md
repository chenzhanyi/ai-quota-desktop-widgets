# AI 額度 · Mac 桌面小工具 (AIQuota)

把 **Antigravity（反重力）**、**Claude**、**Codex**、**DeepSeek（帳戶餘額）**、**Grok Bot（共用週額度）**、**流量使用（eSIM／漫遊自訂查詢連結）** 與 **Token 用量總覽** 做成原生 macOS 桌面小工具，直接貼在桌面圖示層之上，一眼看清剩餘額度、帳戶餘額、重置時間與近 7 天消耗。

Apple Silicon（M 系列）與 macOS 14 以上可直接透過 DMG 安裝。[下載最新版](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest)

- **免 Xcode 編譯**：純 SwiftUI + AppKit，使用系統內建 `swiftc` 即可一鍵編譯並安裝至「應用程式」。
- **內建 GitHub 線上自動更新**：自動比對本機與線上倉庫 Commit 版本，發現更新時一鍵增量拉取、背景編譯並熱替換重啟。
- **兩種背景材質**：預設為與 macOS 桌面小工具一致的**深色毛玻璃（即時透出桌布色彩光影＋單一像素微光邊框）**，亦可隨時切換為純黑深色。
- **統一分段方格風格**：全套卡片統一採用分段 LED 方格進度條（亦支援切換連續條），額度使用達 **85% 以上**自動轉警示紅。

![桌面總覽效果](docs/images/overview-desktop.png)

---

## 功能特色

| 項目 | 顯示內容與特色 |
|---|---|
| **Antigravity（反重力）** | 透過官方 `agy usage --json` 顯示 **Gemini（每週／5 小時剩餘）** 與 **Claude & GPT（每週／5 小時剩餘）** 四項限額與重置時間；同時於本機統計近 7 天／今日 Token、活躍會話與模型分布 |
| **Claude** | 顯示 **5 小時限額**、**每週限額** 及模型專屬週限額（如 Opus／Sonnet／Fable）、重置倒數、消耗速度推估與近 7 天 Token；支援本機 `plan-usage-history.json` 免聯網備援。<br>**特別安全規矩**：Claude 桌面版一關閉即刻停止一切 Claude 檔案與網路讀取，凍結數值並變暗，重開自動恢復 |
| **Codex** | 免聯網即可從本機 `~/.codex/sessions` 讀取最近會話的限額、重置倒數與消耗速度推估，並可選用同步官方即時額度。**依方案自動切換版面**：Plus 會同時回傳 **5 小時＋每週**兩個限額，採與 Claude 相同的雙列排版；Pro 僅回傳每週限額時，自動補上近 7 天迷你趨勢柱狀圖，中號維持統一的「標題 → 中段 → 底欄」三段式節奏 |
| **DeepSeek（餘額監控）** | 顯示 API 帳戶的可用總餘額（CNY／USD），以雙色水位條區分充值與贈送餘額。可自訂低餘額警示，並依近 7 天的平均每日花費推估剩餘可用天數。[查看三種卡片尺寸](#deepseek-餘額卡片) |
| **Grok Bot（共用週額度）** | **純本機免聯網唯讀**解析 `sand-client-persistence` 快取，顯示與 Cursor 共用的 **Premium 每週限額百分比、重置日期、加贈試用餘額與到期日**，以及**近 7 天每日互動趨勢與活躍 Bot 排行**（不碰憑證、零風險） |
| **流量使用（eSIM / 自訂連結）** | 在設定中貼上查詢網址即可監控流量（原生解析 BillionConnect / Trip 格式如 `flow-consumer-center.billionconnect.com/usageq/trip/...`，亦相容一般 JSON／網頁 GB 數值）；支援自訂名稱、可選套餐總量上限（GB）、剩餘效期與地區每日明細 |
| **Token 用量總覽** | 彙總反重力、Claude、Codex 與 DeepSeek Harness 近 7 天的 Token。點左上角圖示開啟用量匯總，可查看各家占比、模型排行與會話明細。 |

---

## 效果截圖

### DeepSeek 餘額卡片

小號顯示可用餘額，中號加上近 30 天的花費趨勢。大號列出今日、近 7 天與近 30 天的花費，點選柱子可查看當天的花費與當日最後一次查到的結餘。

![DeepSeek 餘額卡片，小號在左上、中號在左下，大號在右側](docs/images/deepseek-sizes.png)

首次查詢會記下目前餘額。之後每次查詢若發現餘額減少，小工具會把差額計入查詢當天的估算花費。尚無扣費紀錄時，中號顯示餘額構成，大號顯示「尚無扣費紀錄」提示。

### Grok Bot 週額度卡片（純本機免聯網）

直接唯讀解析 Grok Bot 本機快取（與 Cursor 共用的 Premium 帳號週額度），顯示每週限額百分比、重置倒數、加贈試用餘額與近 7 天互動趨勢及活躍 Bot 排行。

![Grok Bot 週額度卡片三尺寸實樣](docs/images/grokbot-sizes.png)

### 全尺寸實樣（小 `164×164` · 中 `344×164` · 大 `344×自適應`）

![全尺寸小工具實樣](docs/images/all-sizes.png)

### 添加小工具與雙螢幕指定放置

支援左側選廠商、右側即時實樣點擊放置，多螢幕環境可在右上角指定目標螢幕並跨螢幕自由拖曳。

![添加小工具視窗](docs/images/gallery.png)

### 桌面編輯模式

所有小工具浮至最前，左上角「−」移除、底部切換「小 中 大」，拖曳時自動磁吸對齊（留 `16pt` 縫隙）並輕震觸控板，按住 `⌥` 可暫時取消磁吸，按 `Esc` 或「完成」退出。

![桌面編輯模式](docs/images/edit-mode.png)

### 用量匯總視窗（熱力圖 · 堆疊圖 · 會話拆解）

點擊「Token 總覽」左上角圖示開啟，支援 `24 小時 / 7 天 / 30 天 / 90 天` 與 `含 / 不含快取讀取` 切換，點選熱力圖任一天可單獨篩選當日數據。

![用量匯總頁](docs/images/summary-usage.png)

在「會話」選擇 **DeepSeek**，即可查看這台 Mac 上 Harness 的會話、模型與 Token 拆解。設定 DeepSeek 餘額金鑰後，「用量」也會顯示帳戶餘額和近 30 天估算花費。

![會話檢視與 Token 拆解](docs/images/summary-sessions.png)

### 偏好設定與線上倉庫自動更新

設定視窗切換分頁時會自動依內容平滑伸縮視窗高度，並內建 GitHub 倉庫版本比對與一鍵熱更新。

![版本與更新設定頁](docs/images/settings-update.png)

---

## 安裝

### 使用 DMG 安裝

從發行頁下載 `AIQuota-*-macOS-arm64.dmg`，打開後將「AI 額度.app」拖到「應用程式」，再從「應用程式」開啟。升級時先從選單列結束正在執行的「AI 額度」，再拖曳取代舊版。首次開啟的 macOS 提示與更新說明見發行頁。[查看最新發行版](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest)

### 從原始碼編譯（免 Xcode）

Apple Silicon（M 系列）、macOS 14 以上與 Command Line Tools（`swiftc` 和 `git`）。

```bash
git clone https://github.com/chenzhanyi/ai-quota-desktop-widgets.git
cd ai-quota-desktop-widgets
chmod +x build.sh

# 僅編譯，產出 build/AI 額度.app
./build.sh

# 編譯並安裝到「應用程式」後自動啟動
./build.sh --install
```

> 帶選單列圖示的 App 建議安裝至 `/Applications/AI 額度.app` 執行，無 Dock 圖示、常駐頂部選單列。

---

## 線上自動更新說明（In-App Updater）

安裝了 Command Line Tools 的 Mac 可以在 App 內從 GitHub 拉取並編譯更新。也可以從發行頁下載新版 DMG 手動升級。[查看最新發行版](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest)

1. **開啟方式**：點選頂部選單列圖示 → **「檢查線上更新…」**（或 **「偏好設定 → 版本與更新」**）。
2. **先比對、有新版才更新**：
   - `build.sh` 打包時會將當前 `GitCommitSHA` 寫入 `Info.plist`。
   - 切入「版本與更新」分頁時會自動透過 GitHub REST API（與 `git ls-remote` 雙重備援）比對本機與遠端 `main` 分支最新 Commit。
   - 若版本相同，直接顯示綠勾 **`目前已是最新版本`**，不浪費時間重新下載或編譯；僅在偵測到新 Commit 時才會顯示 **`立即更新至 Commit xxxxxxx 並重啟`** 主按鈕（右側另保留「強制重新拉取編譯」小字供需要時手動重編）。
3. **安全編譯與熱替換**：
   - 更新時會在 `~/Library/Application Support/AIQuota/updater-repo` 增量拉取最新程式碼並執行 `build.sh` 編譯簽章。
   - 若編譯失敗會安全中止並顯示錯誤訊息，絕不破壞正在執行的現有版本；編譯成功後由獨立子程序原子替換 `.app` 並自動重啟。
   - 若你 Fork 了自己的倉庫，也可直接在「線上 Git 倉庫位址」欄位改為你的倉庫網址。

完整版本演進請見 [CHANGELOG.md](CHANGELOG.md)。

---

## 使用與設定指南

1. **開啟官方額度查詢（可選）**：
   - 點擊上方選單列圖示 → **「偏好設定與資料來源…」** → 開啟 **「允許連線官方伺服器查詢 Claude / Codex 額度」**（預設關閉，嚴格唯讀不保存、不外傳憑證，也不自動續登）。
2. **取得 Claude 精確恢復時間**：
   - 保持 Claude 桌面版開啟時，即使 CLI 短期憑證過期也會自動讀取本機 `plan-usage-history.json` 顯示 5 小時與每週百分比。
   - 若要同時顯示精確恢復倒數（如 `33 分鐘後重置`）與模型專屬週限額，在終端執行一次 `claude`（或 `claude auth login`）讓本機憑證有效，再點小工具右上角 `↻` 即可。
3. **取得 Antigravity 四項模型剩餘額度**：
   - 本機 Token 與會話開箱即用；若要顯示 Gemini 與 Claude／GPT 四項剩餘額度與重置時間，安裝官方 Antigravity CLI 並登入一次即可自動讀取 `agy usage --json`：
     ```bash
     curl -fsSL https://antigravity.google/cli/install.sh | bash
     agy
     ```
4. **將 DeepSeek 餘額卡片加入桌面**
   - 從選單列開啟「設定 DeepSeek 餘額金鑰…」，貼上 API Key，按「儲存至鑰匙圈並查詢餘額」。[前往 DeepSeek 開放平台取得 API Key](https://platform.deepseek.com/api_keys)
   - 從選單列開啟「添加小工具…」，在左側選擇 DeepSeek，點選想放到桌面的卡片尺寸。之後也可點卡片左上角圖示更新金鑰。
   - 在「偏好設定 → DeepSeek」可切換已儲存的帳號，並為每個帳號自訂滿格基準與警示金額（預設 10，以帳戶幣別計）。餘額 ≤ 警示金額或水位 ≤ 15% 時，卡片會以紅色標示餘額。
5. **設定流量查詢連結**：
   - 點選單列 → **「設定流量查詢連結…」**，或直接點擊「流量使用」小工具左上角圖示，貼上查詢網址並可選填套餐總量（GB）。
6. **外觀與桌面互動**：
   - **直接拖曳與磁吸**：不進編輯模式也能直接按住拖曳；靠近其他小工具或螢幕邊緣會自動磁吸並輕震觸控板（按住 `⌥` 不吸）。
   - **右鍵選單**：可快速切換尺寸、移至另一螢幕、切換「分段方格／連續條」、切換「液態玻璃／純黑深色」、進入編輯模式或移除。

---

## 資料來源與隱私原則

App 內建 **「偏好設定 → 資料從哪來」** 分頁，逐項列明所有資料路徑與網路行為：

- **Antigravity**：本機 `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl`、`conversation_summaries.db`（唯讀）；安裝官方 `agy` 且開啟授權時執行 `agy usage --json`。
- **Claude**：本機 `~/.claude/projects/**/*.jsonl` 與 `~/Library/Application Support/Claude/plan-usage-history.json`；開啟授權且 Claude 桌面版執行中時唯讀使用鑰匙圈憑證查詢官方 OAuth 用量介面。**Claude 桌面版關閉時立即停止一切讀取**。
- **Codex**：本機 `~/.codex/sessions/**/*.jsonl`（含 Token 與最新 `rate_limits`）；開啟授權時唯讀同步官方介面。
- **DeepSeek** 的會話與 Token 來自本機 Harness 的 `~/.dsh/sessions/`（可透過 `DSH_HOME` 指定資料目錄），以每次模型回應記錄的時間和用量統計。API Key 存於 macOS 系統鑰匙圈（`com.local.aiquota.deepseek`），僅用於向官方 `GET https://api.deepseek.com/user/balance` 查詢餘額。各帳號的每日估算花費與結餘儲存在本機 `~/Library/Application Support/AIQuota/deepseek-ledger.json`。
- **Grok Bot**：純本機唯讀解析 `~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob`（每週額度快取、Bot 名冊與對話副本）；完全不聯網、不觸碰憑證或 Cookie。
- **流量使用**：連結僅儲存在本機 `~/Library/Application Support/AIQuota/settings.json`，僅向使用者自行填寫的查詢連結發送唯讀查詢。

---

## 開發者截圖自檢（`QUOTA_SHOT`）

無須動到真實桌面與個人設定，離屏渲染高解析度 PNG 後自動退出：

```bash
BIN="build/AI 額度.app/Contents/MacOS/AIQuota"

QUOTA_SHOT="out_desktop.png demo" "$BIN"
QUOTA_SHOT="out_sizes.png demo sizes=all" "$BIN"
QUOTA_SHOT="out_gallery.png demo gallery" "$BIN"
QUOTA_SHOT="out_edit.png demo edit" "$BIN"
QUOTA_SHOT="out_summary.png demo summary=usage:30d" "$BIN"
QUOTA_SHOT="out_sessions.png demo summary=sessions:7d" "$BIN"
QUOTA_SHOT="out_update.png demo settings=update" "$BIN"
QUOTA_SHOT="out_action.png demo do=add:claude:large;click:3" "$BIN"

# DeepSeek 三種尺寸，以及低餘額且尚無扣費紀錄的畫面
QUOTA_SHOT="out_ds_sizes.png demo sizes=deepseek" "$BIN"
QUOTA_SHOT="out_ds_low.png demo sizes=deepseek do=lowdeepseek" "$BIN"

# Codex Plus（5h＋每週）、Codex Pro（僅每週）、Grok Bot（三尺寸）
QUOTA_SHOT="out_codex_plus.png demo sizes=codex do=codexplus" "$BIN"
QUOTA_SHOT="out_codex_pro.png demo sizes=codex do=codex1win" "$BIN"
QUOTA_SHOT="out_grokbot.png demo sizes=grokbot" "$BIN"
```

## License

MIT
