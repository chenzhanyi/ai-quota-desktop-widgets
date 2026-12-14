<div align="center">

# AI 額度 · AIQuota

**原生 macOS 桌面小工具 — 一眼看清 AI 額度、帳戶餘額、eSIM 流量與本機 Token 統計**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple&logoColor=white)
![SwiftUI + AppKit](https://img.shields.io/badge/SwiftUI%20%2B%20AppKit-免%20Xcode%20編譯-F05138?style=flat-square&logo=swift&logoColor=white)
![Version](https://img.shields.io/badge/version-v1.6.8-4D6BFE?style=flat-square)
![Languages](https://img.shields.io/badge/i18n-%E7%B9%81%E9%AB%94%20%7C%20%E7%AE%80%E4%BD%93%20%7C%20English-10A37F?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-10A37F?style=flat-square)

**繁體中文** · [简体中文](README.zh-CN.md) · [English](README.en.md)

<a href="https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.6.8/AIQuota-v1.6.8-macOS-arm64.dmg"><img src="https://img.shields.io/badge/%E7%AB%8B%E5%8D%B3%E4%B8%8B%E8%BC%89-v1.6.8%20%C2%B7%20DMG-4D6BFE?style=for-the-badge&logo=apple&logoColor=white" alt="立即下載" /></a>

[歷年版本](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases) · [功能總覽](#支援項目一覽) · [效果截圖](#效果截圖) · [快速安裝](#安裝方式) · [隱私與資料來源](#資料來源與隱私原則) · [更新日誌](CHANGELOG.md)

<br/>

<img src="docs/images/overview-desktop.png" alt="AI 額度桌面總覽" width="92%" />

</div>

---

## ✦ 任務膠囊：AI 幹完活，從瀏海彈給你看

<p align="center">
  <img src="docs/images/capsule/capsule-demo.gif" alt="任務膠囊動效：完成提醒、膠囊作答、單次拒絕" width="720" />
</p>

<p align="center"><sub>以上動畫由 App 自己的 SwiftUI 視圖離屏逐幀渲染，全是合成示範資料，沒有錄到任何真實對話或桌面。</sub></p>

同時開著 Claude、Codex、DeepSeek、Antigravity、Grok 跑任務？不用再一個個切視窗盯進度。任務膠囊住在瀏海下方，哪個 AI 有動靜就從螢幕頂端「吸」出來：

- **⚡ 完成即彈**：任務完成時黑色膠囊從瀏海滑出、配一聲提示音，約 3.5 秒後像被吸回瀏海一樣收走。不搶焦點、不打斷你打字。開啟「監聽所有對話」後，Codex 每輪只在主對話送出最終回覆時提醒一次。子代理和背景審查結束時不會提示完成。
- **📝 膠囊裡直接作答**：AI 問你問題（單選、複選、自由輸入），膠囊展開成問卷卡，點完提交（或按 `⌘↩`），結果送回原對話；完整支援三語切換，推薦選項只標示不預選，臨近逾時自動顯示倒數。
- **🛡 權限只拒不放**：遇到命令審批，膠囊只給「拒絕本次操作」或回到原程式，**永遠不會自動核准**。鎖屏、逾時、重放或桌面已經處理過，一律停止提交。
- **🎬 精修動效**：彈出、展開、提交收合、取消吸回，每段都是逐幀調過的「精靈」動畫，60 fps 不掉幀；系統開啟「減少動態效果」時自動改為淡入淡出。
- **🔊 四種提示音**：完成、需要審核、等待作答、已提交，可分別開關、試聽、調音量，不動系統音量。
- **🔒 純本機**：只走同一使用者的本機 Unix socket，不用官方 Remote Control、不上雲、不讀憑據、不上傳對話。

一切設定集中在「偏好設定 → 任務膠囊」，詳細用法見下方[任務膠囊](#任務膠囊v168)。

---

## 核心亮點

- **原生桌面體驗**：純 SwiftUI + AppKit 打造，直接貼附在 macOS 桌面圖示層之上、常駐頂部選單列（無 Dock 圖示），支援雙螢幕指定放置、跨螢幕自由拖曳與 `16pt` 磁吸對齊（觸控板震動回饋）。
- **液態玻璃＋分段方格美學**：預設採用原生 `.behindWindow` 深色毛玻璃（亮色桌布不染色、單一微光細框），亦可一鍵切換為純黑深色；全套卡片統一使用分段 LED 方格進度條（亦支援連續條），達 **85% 以上**自動轉警示紅。
- **隱私優先、預設唯讀**：多數資料皆由本機紀錄與快取直接唯讀解析；DeepSeek API Key 加密存於 macOS 鑰匙圈；Claude 桌面版關閉即刻停止一切讀取並凍結變暗。
- **三語即時切換（繁體中文／简体中文／English）**：內建完整多語言引擎，可於「偏好設定 → 介面語言」選擇跟隨系統或手動切換，全套小工具、彈窗、匯總、選單列與日期倒數即時生效免重啟。
- **免 Xcode 編譯＆內建線上更新**：可下載 DMG 直接拖曳安裝，亦可用系統 `swiftc` 一鍵編譯，並內建 GitHub 版本比對與背景熱更新。

---

## 支援項目一覽

| 卡片 | 監控重點 | 資料方式 |
|---|---|---|
| **Antigravity（反重力）** | **Gemini / Claude & GPT** 四項每週與 5 小時剩餘額度、重置時間，以及本機近 7 天／今日 Token、活躍會話與模型分布 | 本機日誌 + 官方 `agy usage --json` |
| **Claude** | **5 小時限額**、**每週限額**與模型專屬週限額（Opus / Sonnet / Fable）、重置倒數、消耗速度推估與近 7 天 Token。<br>**安全規矩**：Claude 桌面版一關閉即停止一切讀取並凍結變暗，重開自動恢復 | 本機紀錄 + 可選官方 OAuth 同步 |
| **Claude Ready** | **本地網路安全體檢（不依賴第三方檢測站）**：0–100 安全評分、出口地區合規、住宅／機房 ASN 辨識、Cloudflare 盾預檢、Web/API 分流一致性、本機 IPv6/DNS 防洩漏、出口漂移哨兵與 `NWPathMonitor` 切網自動自檢 | 直測 `claude.ai` + 標準 DNS (Team Cymru / DNSBL) / RDAP + 本機系統診斷 |
| **Codex** | **依方案自動切換版面**：Plus 顯示 **5 小時＋每週**雙列限額（與 Claude 一致）；Pro 單列每週限額時自動補齊近 7 天迷你趨勢圖與三段式底欄 | 本機 `~/.codex/sessions` + 可選官方同步 |
| **DeepSeek** | 依幣別顯示可用餘額及花費（`CNY ¥` / `USD $`），舊帳本會自動遷移、**充值／贈送雙色分段水位**、自訂低餘額警示，並於本機自動記錄每日餘額差值繪製**近 30 天花費趨勢圖**（大號可點擊單日明細）；同時收錄 **DeepSeek Harness** 本機會話與 Token | Keychain 金鑰查官方 `/user/balance` + 本機帳本與 Harness 日誌 |
| **Grok Bot** | 顯示與 Cursor 共用的 **Premium 每週限額**、重置倒數、消耗速度推估，以及**近 7 天每日互動趨勢與活躍 Bot 排行**；**加贈試用餘額自動偵測**（有有效餘額時顯示進度與到期日，過期／用完／無加贈時自動切回常態指標） | **純本機免聯網**唯讀解析 `sand-client-persistence` |
| **流量使用（eSIM）** | 貼上自訂查詢網址即自動監控（原生支援 BillionConnect / Trip 格式如 `flow-consumer-center.billionconnect.com/usageq/trip/...`，相容一般 JSON／網頁 GB 數值），顯示已用／總量上限、剩餘效期與地區每日明細 | 僅查詢使用者自填網址 |
| **Token 用量總覽** | 彙總 Antigravity、Claude、Codex 與 DeepSeek Harness 近 7 天 Token、多色占比與圓環圖；點左上角圖示開啟完整 **Agent HUD 用量匯總視窗** | 純本機彙總 |

---

## 效果截圖

### Claude Ready 網路安全體檢（本地標準協議・免第三方檢測站）

直測 `claude.ai/cdn-cgi/trace` 與 Cloudflare 盾標頭，結合標準 DNS（Team Cymru ASN / DNSBL）、本機 `getifaddrs` IPv6/TUN、系統 DNS 與歷史出口漂移基準，提供三檔安全分級（安全／謹慎／高危）與切網自動巡檢。

<p align="center">
  <img src="docs/images/claude-ready-sizes.png" alt="Claude Ready 三尺寸實樣" width="88%" />
</p>

### DeepSeek 餘額與 30 天花費趨勢

小號呈現可用餘額與警示門檻；中號整合 30 天花費柱狀圖與雙色水位條（初次綁定尚無扣費紀錄時自動切換為精簡構成版面）；大號列出今日／7 天／30 天花費並支援點擊任一天柱子檢視單日花費與結餘。

<p align="center">
  <img src="docs/images/deepseek-sizes.png" alt="DeepSeek 餘額三尺寸實樣" width="88%" />
</p>

### Grok Bot 共用週額度與互動趨勢（純本機免聯網）

純本機讀取 Grok Bot 快取，自動呈現每週共用限額、重置倒數與近 7 天互動排行；若帳戶當下有未過期的加贈試用餘額，小／中／大號皆會自動切換顯示加贈餘額與到期日，過期或用完後自動收合回常態版面。

<p align="center">
  <img src="docs/images/grokbot-sizes.png" alt="Grok Bot 三尺寸實樣" width="88%" />
</p>

### 全系列小工具三尺寸總覽（小 `164×164` · 中 `344×164` · 大 `344×自適應`）

<details>
<summary>展開查看 8 款小工具 × 3 種尺寸完整實樣</summary>
<br/>
<p align="center">
  <img src="docs/images/all-sizes.png" alt="全尺寸小工具實樣" width="92%" />
</p>
</details>

### 添加小工具、編輯模式與用量匯總視窗

| 添加小工具（多螢幕指定放置） | 桌面編輯模式（磁吸對齊＋尺寸切換） |
| :---: | :---: |
| <img src="docs/images/gallery.png" alt="添加小工具視窗" width="100%" /> | <img src="docs/images/edit-mode.png" alt="桌面編輯模式" width="100%" /> |

| 用量匯總（年度熱力圖＋堆疊柱狀圖） | 會話檢視與 Token 拆解 |
| :---: | :---: |
| <img src="docs/images/summary-usage.png" alt="用量匯總頁" width="100%" /> | <img src="docs/images/summary-sessions.png" alt="會話檢視與 Token 拆解" width="100%" /> |

### 偏好設定與 GitHub 線上熱更新

設定視窗切換分頁時會依內容高度平滑伸縮；切入「版本與更新」時會先比對本機 `GitCommitSHA` 與遠端 `main` 分支，確認有新 Commit 才觸發增量拉取、背景編譯與原子替換重啟。

<p align="center">
  <img src="docs/images/settings-update.png" alt="版本與更新設定頁" width="76%" />
</p>

---

## 任務膠囊（v1.6.8）

到 **偏好設定 → 任務膠囊** 設定監聽、接入助手、顯示與提示音。**授權中心** 集中處理輔助使用、系統通知、額度查詢和鑰匙圈。選單列只在有待辦時顯示「顯示待處理膠囊」。黑色膠囊會在目前螢幕上緣中央彈出，不搶焦點。完成提醒約 3.5 秒後收起，問卷與裁定則保持置頂，直到處理、取消或過期。支援單題、多題、單選、複選、自由輸入與「其他」。推薦選項不會預選。收合時保留草稿，可在「待處理與示範」切換任務。

- 開啟 **全平台監聽 → 監聽所有對話** 即涵蓋 Codex、Claude Code、DeepSeek Harness、Antigravity 和 Grok Bot 的新事件，不用指定對話。初次啟動時監聽預設關閉。開啟後會記住監聽、Grok 任務提醒與原生問卷選擇。在「任務膠囊 → 截圖與遠端桌面」開放擷取後會保留選擇，錄影和分享畫面也可能顯示草稿。Codex 原對話、原生問卷、Grok 及審批視窗辨識需要輔助使用。
- 本機工具 `aq_ask`、Claude 問卷 Hook、Grok Bot，以及 [Codex Desktop](docs/images/capsule/codex-native.png)、DeepSeek Harness 和 Antigravity 的原生問卷都可在膠囊提交答案。DeepSeek 與 Antigravity 提交前會用原卡片的上一題／下一題逐頁核對每一題，畫面上只有一張問卷卡時才填寫。Codex 需能在單一視窗核對唯一側欄會話和原生題目。Claude 和 Codex 的審批 Hook 可拒絕本次操作，Codex 需要先檢閱信任狀態。其他提示提供開啟原程式或對應視窗的入口。膠囊不核准任何操作。詳見[使用說明](Resources/Capsule/CapsuleGuide.md)。
- **[接入助手](docs/images/capsule/setup.png)**　在「任務膠囊 → 接入助手」勾選客戶端並按「安裝所選」，也可以複製指令或復原。設定套用到該平台的所有專案，寫入後請重新載入客戶端。Grok Bot 使用原生問卷。若要自行合併，請在同一張卡片點「匯出手動範本」。
- **命令列**　執行 `"/Applications/AI 額度.app/Contents/MacOS/AIQuota" --setup install all` 預覽，加上 `--yes` 才會套用。腳本可以透過 `--call codex aq_done` 和 `--call codex aq_ask` 直接呼叫本機膠囊。詳見[平台差異與命令列範例](Resources/Capsule/CapsuleGuide.md)。
- **安全**：本機 Unix socket 限同一使用者（資料夾 0700、socket 0600），請求綁定裝置、平台、會話、回合、請求與有效期；鎖屏、重放、逾時或桌面已處理都會停止提交。不使用官方 Remote Control 或雲端硬碟，不讀取憑據、不上傳對話。
- **提示音**：任務完成、需要審核、等待作答、已提交四種音效，可個別開關、調整音量與試聽，不改系統音量。

開發驗收版可與正式版並存：

```bash
AIQUOTA_VARIANT=dev ./build.sh
open "build/AI 額度 Dev.app"
```

---

## 安裝方式

### 方式一：DMG 直接安裝（推薦）

1. 前往 [Releases 發行頁](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest) 下載最新的 `AIQuota-v1.6.8-macOS-arm64.dmg`（支援 Apple Silicon M 系列、macOS 14+）。
2. 打開 DMG，將 **`AI 額度.app`** 拖曳至「應用程式」資料夾後啟動即可（升級前請先從頂部選單列結束舊版）。

### 方式二：從原始碼一鍵編譯（免 Xcode）

需要 macOS 14+（Apple Silicon）與 Command Line Tools（系統內建 `swiftc` 與 `git`）：

```bash
git clone https://github.com/chenzhanyi/ai-quota-desktop-widgets.git
cd ai-quota-desktop-widgets
chmod +x build.sh

# 編譯並自動安裝至 /Applications/AI 額度.app 後啟動
./build.sh --install
```

如需讓自行編譯的正式版沿用本機簽章，可將登入鑰匙圈內程式碼簽章憑證的 40 位十六進位 SHA-1 指紋存至 `~/Library/Application Support/AIQuota/signing-identity.sha1`。此檔只放公開指紋。身分缺失或不符時會停止安裝。未設定時仍可用 `AIQUOTA_SIGN_IDENTITY` 指定簽章，否則使用臨時簽章。內建更新會核對現有憑證身分。詳見[簽章與實機覆驗](docs/AI額度-1.6.4-簽章與原生問卷驗收.md)。

---

## 常用設定與操作

- **桌面互動**：無須進入編輯模式即可直接拖曳小工具；靠近其他小工具或螢幕邊緣會自動磁吸（按住 `⌥` 暫時取消）；在任意卡片按右鍵可切換尺寸、移至另一螢幕、切換「分段方格／連續條」或「液態玻璃／純黑深色」。
- **官方額度授權（可選）**：點選單列 → **「偏好設定 → 授權中心」** 開啟官方額度查詢（預設關閉，嚴格唯讀不保存憑證、不自動續登）。
  - **Claude** 在「官方額度與鑰匙圈」選擇「自動」後，背景優先讀取目前組織的 Desktop 紀錄。5 小時與每週額度都齊全且未滿 20 分鐘時，會略過 Claude Code 查詢。紀錄過期、缺值或早於已確認的週重置時間時，才會自動補查。Claude Code 查詢成功後 15 分鐘內，定時刷新不會重複查詢。點 Claude 卡片的 `↻` 可手動查詢。限流期間只重讀本機，詳情會顯示限制到何時。「僅 Desktop」不讀 Claude Code 鑰匙圈，也不查詢線上額度。Desktop 寫入可能延遲，可在 Claude「設定 → 使用量」核對。
  - **Antigravity**：安裝並登入官方 CLI（`curl -fsSL https://antigravity.google/cli/install.sh | bash && agy`）即可自動顯示四項模型剩餘額度。
- **鑰匙圈授權** 啟動和背景查詢不彈出驗證框。可在授權中心個別檢查，或按「一起檢查兩項」。會先靜默沿用授權。若 macOS 需要確認，核對 App 和項目名稱後可選「永遠允許」（Always Allow）。Claude Code 和 DeepSeek 分開授權。臨時簽章的新版可能需要重新授權。
- **DeepSeek 金鑰**：到 **「偏好設定 → DeepSeek」** 貼上 `sk-...`（安全存於 macOS 鑰匙圈），可選填滿格基準金額與低餘額警示門檻。
- **流量連結**：到 **「偏好設定 → 流量連結」** 貼上 eSIM／漫遊查詢網址，並可選填套餐總量（GB）。
- **語言切換**：於「偏好設定 → 一般 → 介面語言」選擇 **跟隨系統 / 简体中文 / 繁體中文 / English**，立即生效免重啟。
- **線上自動更新**：選單列 → **「檢查線上更新…」**，自動比對 GitHub `main` 最新 Commit，有新版時一鍵背景編譯並重啟（亦支援自訂 Fork 倉庫網址）。

---

## 資料來源與隱私原則

App 內建 **「偏好設定 → 資料從哪來」** 完整列出每項來源與網路行為：

- **Antigravity**：唯讀 `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl`、`conversation_summaries.db`；開啟授權且已裝 `agy` 時呼叫 `agy usage --json`。
- **Claude** 唯讀 `~/.claude/projects/**/*.jsonl`，並依 Claude 桌面版 `config.json` 內的組織讀取 `plan-usage-history.json`。僅在啟用官方同步、選擇自動模式且桌面版執行時查詢 OAuth 用量，並讀取 `~/.claude.json` 的組織 ID。若官方回應未附組織 ID，會用這項本機資料核對來源。關閉桌面版即停止讀取。
- **Claude Ready**：本機系統檢查公網 IPv6、DNS、代理／TUN、終端變數與時區，歷史基準僅存於 `~/Library/Application Support/AIQuota/claude-ready-history.json`；網路層不依賴第三方商業檢測站，僅直測 `claude.ai`／`api.anthropic.com`／`1.1.1.1`／`status.anthropic.com` 與標準 DNS／RIR RDAP。
- **Codex**：唯讀 `~/.codex/sessions/**/*.jsonl`（含 Token 與 `rate_limits`）；開啟授權時唯讀同步官方介面。
- **DeepSeek**：會話與 Token 唯讀自 `~/.dsh/sessions/`（支援 `DSH_HOME`）；API Key 存於系統鑰匙圈（`com.local.aiquota.deepseek`），僅查 `GET https://api.deepseek.com/user/balance`；本機每日差值帳本存於 `~/Library/Application Support/AIQuota/deepseek-ledger.json`。
- **Grok Bot**：純本機唯讀 `~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob`（週額度快取、Bot 名冊與對話副本）；**完全不聯網、不讀憑證或 Cookie**。
- **流量使用**：連結僅存於 `~/Library/Application Support/AIQuota/settings.json`，僅向使用者自填網址發出唯讀查詢。

---

## 開發者測試與截圖自檢

```bash
# 一鍵執行全部單元與回歸測試（含 build.sh 語法檢查、Claude Ready、Grok Bot、DeepSeek Harness、回歸套件與任務膠囊）
./test.sh

# 重新產生 README 的任務膠囊動畫（離屏逐幀渲染合成卡片，需要 ffmpeg）
# 見 Tests/Capsule/CapsuleDemoReel.swift 檔頭

# 在已解鎖的桌面上追加內建與外接螢幕的透明面板進出場量測
AIQUOTA_TEST_ARRIVAL=1 ./test.sh

# 離屏截圖自檢（支援 lang=zh-Hant|zh-Hans|en，不影響真實桌面與個人設定）
BIN="build/AI 額度.app/Contents/MacOS/AIQuota"
QUOTA_SHOT="out_desktop.png demo" "$BIN"
QUOTA_SHOT="out_sizes.png demo sizes=all lang=en" "$BIN"
QUOTA_SHOT="out_gallery.png demo gallery lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_summary.png demo summary=usage:30d" "$BIN"

# 情境模擬：DeepSeek 低餘額無扣費 / Codex Plus / Codex Pro / Grok Bot 常態無加贈
QUOTA_SHOT="out_ds_low.png demo sizes=deepseek do=lowdeepseek" "$BIN"
QUOTA_SHOT="out_codex_plus.png demo sizes=codex do=codexplus" "$BIN"
QUOTA_SHOT="out_codex_pro.png demo sizes=codex do=codex1win" "$BIN"
QUOTA_SHOT="out_grokbot_regular.png demo sizes=grokbot do=grokbotregular" "$BIN"
```

## License

MIT
