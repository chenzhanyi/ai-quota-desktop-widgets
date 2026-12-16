# AI 額度 · AIQuota

在 Mac 桌面查看 AI 額度、Token 用量與剩餘流量。離開電腦時，可以用 Android 桌面掛件看額度，在手機上接收完成提醒、回答問卷，或繼續 Mac 上的開發對話。

**繁體中文** · [简体中文](README.zh-CN.md) · [English](README.en.md)　｜　[更新日誌](CHANGELOG.md) · [歷史版本](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases)

## 下載 · Mac v1.8.2

| 平台 | 下載 | 使用條件 |
| --- | --- | --- |
| **Mac** | [v1.8.2 原始碼 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/AIQuota-v1.8.2-macOS-source.zip) · [安裝指南](docs/macos-signing.md) | Apple Silicon、macOS 14 以上，需 Apple Command Line Tools。 |
| **Android v1.8.1** | [正式版 APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-android.apk) | Android 10 以上，需配對 Mac。 |
| **服務端 v1.8.1** | [中繼服務與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-server.zip) | 自架 HTTPS 中繼。支援 Docker Compose 或 Ubuntu 搭配 systemd。 |

[Mac 原始碼 SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/SHA256SUMS-v1.8.2.txt) · [Android 與服務端 SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/SHA256SUMS-v1.8.1.txt) · [部署、配對與疑難排解](Remote/README.md) · [Mac 任務膠囊指南](Resources/Capsule/CapsuleGuide.md)

**Mac v1.8.2 只提供原始碼。** 這次暫停提供預先編譯的 DMG 和 App ZIP，等 Developer ID 簽章和 Apple 公證完成後再恢復。請保留 Gatekeeper 的安全檢查。

**在自己的 Mac 安裝**　解壓縮後，在「終端機」進入原始碼資料夾，確認來源可信後執行 `bash build.sh`。無須付費開發者帳號。若已有自己的程式碼簽章憑證，第一次可改用 `bash build.sh --choose-signing`。結束舊版後，把 `build/AI 額度.app` 拖到「應用程式」。從舊安裝檔換版時，macOS 可能要求重新確認權限。

**手機與中繼**　Android 和服務端維持 v1.8.1。已使用這兩個版本的使用者無須重裝或重新配對。

![Mac 桌面上的 AI 額度小工具](docs/images/overview-desktop.png)

## 手機遠端膠囊

Mac 保持開機並執行「AI 額度」。手機可以在其他 App 上方顯示膠囊，點一下開啟對應問題，上滑收起。沒有安裝 Android App 時，可用瀏覽器登入處理提醒和問卷。

<p align="center">
  <img src="docs/images/remote/sessions-light.png" width="23%" alt="依平台或專案找對話" />
  <img src="docs/images/remote/tasks-dark.png" width="23%" alt="待處理問卷與完成提醒" />
  <img src="docs/images/remote/chat-light.png" width="23%" alt="接續現有對話" />
  <img src="docs/images/remote/settings-dark.png" width="23%" alt="通知、懸浮與背景權限快捷設定" />
</p>

### Android 適配機型

| 機型與系統 | 實機驗證範圍 |
| --- | --- |
| **vivo X300 Pro**（V2502A，Android 17，OriginOS 7） | v1.8.1 已實測背景問卷、主對話只提醒一次、Mac 鎖屏時收取問卷、Codex 傳送、Claude 列表捲動及八款掛件預覽。前版已驗證配對、額度同步、撤權、重連和掛件縮放。若背景提醒延遲，請檢查[兩處電池設定](Remote/README.md#android-app)。 |
| **小米 10S**（M2102J2SC，Android 13，HyperOS 1.0.4.0） | v1.7.0 已驗證配對、對話讀取與回覆、背景膠囊、問卷、完成提醒、斷線重連及解除配對。本次未在此機型複測，桌面掛件仍待實機驗證。 |

其他 Android 10 以上機型（含 OPPO）尚未完成同等實機驗證。背景膠囊由 App 繪製，需要懸浮窗權限。

### 手機額度與 Android 桌面掛件

打開手機的「額度」可查看 Codex、Claude、Antigravity、DeepSeek、eSIM 流量、Grok Bot 和 Token 總覽。讀數和工具圖示來自 Mac。若顯示權限不足，請在 Mac 授權，無須在手機填寫各平台的 API 金鑰。

長按桌面空白處，在小工具清單找到「AI 額度膠囊」。選擇總覽或七張獨立卡片之一。深色掛件以 4×2 和 2×2 為主，拉高卡片可查看更多趨勢。點一下即可開啟完整額度頁。桌面上的讀數會直接顯示，請留意旁人可見的內容。

<p align="center">
  <img src="docs/images/remote/widget-antigravity.png" width="49%" alt="Antigravity 4×2" />
  <img src="docs/images/remote/widget-esim.png" width="22%" alt="eSIM 2×2" />
  <img src="docs/images/remote/widget-tokens.png" width="22%" alt="Token 2×2" />
  <br/><em>桌面掛件示例，使用測試資料</em>
</p>

**OriginOS 7**　長按桌面空白處，選「添加 → 原子组件」，滑至最底的「应用挂件」，找到「AI 額度膠囊」。要隱藏卡片下方的 App 名稱，在手機選「額度 → 桌面掛件 → 開啟桌面設定」，關閉「优化三方组件显示效果」。此設定可能改變其他第三方掛件的大小和間距，重新開啟即可恢復。

### 第一次配對

1. **服務端**　依照[部署指南](Remote/README.md)設定網域、HTTPS 和 WebSocket。準備好中繼網址與管理密鑰。
2. **Mac**　在「偏好設定 → 任務膠囊」啟用膠囊及「手機遠端膠囊 → 啟用遠端同步」。填入中繼網址和管理密鑰，按「產生配對 QR Code」。
3. **Android**　掃碼或輸入兩分鐘內有效的 8 碼，確認裝置名稱。從「設定 → 權限快捷設定」開啟通知、懸浮膠囊與必要的背景權限。
4. **驗收**　手機回到桌面，在 Mac「待處理與示範」按「單題」。點手機膠囊作答，確認兩端的待處理項目都消失。

**改用網頁**　在 Mac「手機遠端膠囊 → 網頁訪問密碼」設定至少 12 個字元的密碼，瀏覽器登入後再配對。未設定前，公開網址只會顯示鎖定頁。登入有效 12 小時，改密碼會登出所有網頁並保留配對。網頁需要保持開啟。

一台 Mac 同時配對一個用戶端。**產生新配對碼會取代舊配對**。Android v1.7.0 和 v1.8.0 正式版可直接覆蓋安裝。只有套件名稱相同而簽章不同的測試版，才需先送出草稿、解除配對並移除測試版。移除 App 會清除其本機資料。Mac 正式版和 Dev 的設定各自獨立。

<details>
<summary>查看網頁配對與深色問卷</summary>
<p align="center">
  <img src="docs/images/remote/web-pair.png" width="35%" alt="網頁配對" />
  <img src="docs/images/remote/web-task-dark.png" width="35%" alt="網頁問卷" />
</p>
</details>

### 哪些工具可以在手機上接續

| 工具 | Android 對話與操作 |
| --- | --- |
| Codex、Claude Code | 查找現有對話、載入更早訊息。開啟文字指令後可透過對應 CLI 接續。 |
| Antigravity | 可讀取本機對話。接續需要 `agy` 能識別該會話，桌面版獨有的紀錄可能只能查看。 |
| DeepSeek Harness | 讀取本機會話。傳送時需要已登入的 Harness 位於前景、同一對話、空白輸入框、Mac 解鎖與輔助使用權限。接續對話無需額外的 API 金鑰。 |
| Grok Bot | 接收任務提醒，處理可辨識問卷。私人聊天與 Bot 對話不列入遠端對話清單。 |

「允許手機傳送文字指令」預設關閉。啟用後，指令可能修改 Mac 上的檔案。鎖屏回覆開關僅控制符合條件的 MCP 與 Hook 任務，無法限制對話讀取或 CLI 指令。請只配對信任的裝置。詳見[指令條件與通訊協議](Remote/PROTOCOL-chat.md)。

## Mac 任務膠囊

![任務膠囊提醒與作答示範](docs/images/capsule/capsule-demo.gif)

- **只看最終結果**　開啟「偏好設定 → 任務膠囊 → 監聽所有對話」後，Codex 每輪只在主對話送出最終回覆時提醒一次。子代理、背景審查、中止和空回覆都會略過。
- **直接作答**　問卷支援單選、複選和自由輸入。收合會保留草稿，按 `⌘↩` 送出。權限請求只能拒絕本次操作，需要允許時請回到原程式。
- **設定來源**　「接入助手」可預覽與安裝 Hook 或 MCP 設定。需要讀取原生問卷時，在「授權中心」給予輔助使用權限。詳見[平台差異與命令列範例](Resources/Capsule/CapsuleGuide.md)。

## 桌面小工具與資料來源

在選單列加入小工具，再用編輯模式移動、調整尺寸或指定螢幕。點 Token 用量總覽可按日期、平台及會話查看消耗。更多細節請見「偏好設定 → 資料來源」。

| 小工具 | 顯示內容與來源 |
| --- | --- |
| Claude | 5 小時、每週和模型限額。優先使用 Desktop 快取，可選擇官方同步。 |
| Codex | 依方案顯示 5 小時與每週限額、重置時間及近期 Token。讀取本機工作階段，可選擇官方同步。 |
| Antigravity | 額度、重置時間、模型與 Token 分布。使用本機紀錄及 `agy usage --json`。 |
| DeepSeek | 餘額、低額度警示與 30 天花費。餘額查詢使用鑰匙圈內的 API 金鑰，Harness 用量取自本機紀錄。 |
| Grok Bot | 共用週額度、重置時間、加贈餘額與互動趨勢。唯讀解析本機快取。 |
| Claude Ready | 檢查網路出口、DNS、IPv6 與代理狀態。會向相關服務及網路查詢端點發出請求。 |
| eSIM 流量 | 使用自行提供的查詢網址顯示用量、剩餘效期及地區明細。 |
| Token 用量總覽 | 彙整 Claude、Codex、Antigravity 和 DeepSeek Harness 的本機用量。 |

<details>
<summary>查看三種尺寸、桌面編輯與用量統計</summary>

![八款小工具的三種尺寸](docs/images/all-sizes.png)

| 桌面編輯 | 用量匯總 | 會話明細 |
| --- | --- | --- |
| ![桌面編輯](docs/images/edit-mode.png) | ![用量匯總](docs/images/summary-usage.png) | ![會話明細](docs/images/summary-sessions.png) |

</details>

## 隱私與更新

手機遠端同步預設關閉。啟用後，Mac 與手機使用 X25519、HKDF-SHA256 和 AES-256-GCM 加密傳送額度、工具圖示、任務與對話內容。中繼可見裝置名稱、公鑰、配對與連線資訊，會短暫緩存密文。瀏覽器在本機保存配對憑證，公用裝置用完請先解除配對再登出。

原始碼版的「偏好設定 → 版本更新」會比對 GitHub `main`。確認後會執行所選倉庫的建置腳本，請只使用信任的來源。若已選用本機憑證，更新會核對原有身分。[本機簽章與發行說明](docs/macos-signing.md)

## 從原始碼建置

Mac 需要 Command Line Tools。在專案根目錄執行以下指令。

```bash
bash build.sh
open "build/AI 額度.app"
bash test.sh
```

使用 `AIQUOTA_VARIANT=dev bash build.sh` 可建立獨立的開發版。Android 需要 JDK 17、Gradle 8.11.1 以上相容版本及 Android SDK 36。中繼測試使用 Node.js 26。

```bash
(cd Remote/android && gradle testDebugUnitTest assembleDebug)
node --test Remote/server/*.test.mjs
```

## License

MIT
