# AI 額度更新日誌

## v1.8.5-dev.8（2026-12-24，本機開發記錄）

**保護流量查詢與鑰匙圈狀態，處理極端數值**

- （M11）BillionConnect 限用 HTTPS，遇到重新導向時停止傳送表單。
- （M14、M15）檢查整數範圍與非有限值，避免 Token 統計相加溢位或分段條轉型失敗。
- （L15）修正最小整數的格式化。鑰匙圈讀取失敗時保留原金鑰與餘額基準，無法核對遠端版本時停止一般更新。
- 同步收緊設定檔與本機通訊端權限，補測網頁草稿、跨端配對、接收器啟動時序及舊版 SDK 相容性。詳見[逐項修正與驗證範圍](docs/code-audit-v1.8.4.md)。

---

## v1.8.5-dev.7（2026-12-24，本機開發記錄）

**限制日誌解壓和單行大小並隔離建置快取**

- （M12、L13）DeepSeek 日誌改用內附 Zstandard 串流解壓，限制時間、輸入、輸出和視窗大小。分塊讀取 JSON，跳過超過 16 MiB 的單行。
- （M16）建置與測試各用獨立 Swift 模組快取，原始碼套件包含共用的解壓器建置腳本。
- （L12、L14）保留截斷的 UTF-8 輸出，額度數字排除布林值。多幀、損毀檔案及回歸測試通過。

---

## v1.8.5-dev.6（2026-12-24，本機開發記錄）

**隔離子行程並保護遠端對話的工作目錄**

- （H1、M2、M13）改由同一執行流程管理兩條管線及獨立行程群組。逾時先結束整組再回收 PID，無法確認工作目錄時停止。
- （M1、L9）在主執行緒查詢 Harness，限制輔助使用節點數量，優先寫入完整草稿，鍵盤備援保留 UTF-16 字元。排除相對路徑與同名目錄。
- 遠端對話及回歸測試通過，涵蓋啟動失敗、逾時後代行程、殘留管線及長文字分段。

---

## v1.8.5-dev.5（2026-12-24，本機開發記錄）

**限制原始碼更新來源並加強本機安裝驗證**

- （H6、H7）只接受 GitHub 的 HTTPS 倉庫網址，統一解析擁有者和倉庫名稱。Git 限用 HTTPS 並停用重新導向。
- （H8）臨時簽章或自訂來源需在執行建置腳本前明確確認倉庫與提交。憑證簽章仍核對原身分。
- （M9、M10）安裝時使用隨機私有目錄，舊程式結束後再次驗證，系統工具優先。更新器回歸測試通過。

---

## v1.8.5-dev.4（2026-12-24，本機開發記錄）

**新配對需在 Mac 核對兩端指紋**

- （H2）已配對裝置沿用原金鑰。新配對必須核對配對 ID、有效期限和雙方公鑰指紋，經 Mac 使用者確認才能同步或發送操作。
- （L7、L8）回收網路工作階段，舊請求完成時保留新配對的忙碌狀態。
- （L10、L11）統一轉義 SQLite 路徑並限制為唯讀，限制趨勢陣列寫入長度。
- Swift 與 Node 跨端配對、錯誤指紋拒絕、加密問卷和撤銷測試通過。Android 單元測試和 Debug 建置通過。

---

## v1.8.5-dev.3（2026-12-24，本機開發記錄）

**保留網頁回覆並處理 Android 配對失敗**

- （H3、M8）瀏覽器依序驗證 Mac 訊息並保存已接收的序號。更新鎖定狀態或其他卡片時保留正在輸入的欄位。
- （M6、L5、L6）安全儲存區異常時可重試或重設。金鑰無效時停止連線，釋放網路資源，提示撤銷失敗，配對前顯示中繼網域。
- Node 驗證重放與驗證失敗案例，Chrome 測試確認焦點和選取範圍保持不變。

---

## v1.8.5-dev.2（2026-12-24，本機開發記錄）

**檢查 WebSocket 訊框並縮減部署權限**

- （M7、L3）拒絕錯序分幀、無效序號與超長訊息 ID，限制半開連線。瀏覽器請求須驗證登入及來源。
- （L1、L2）容器以 node 執行。Ubuntu 安裝程式核對金鑰檔後交由 APT 驗證套件。已補上舊資料夾權限設定。
- （L4）Web 分塊轉換 Base64。Node 測試及安裝腳本語法檢查通過。

---

## v1.8.5-dev.1（2026-12-24，本機開發記錄）

**保護中繼請求與配對入口**

- （H4、H5）無效 URL 回傳 400。登入限流只採信指定代理覆寫的來源 IP，並淘汰最舊記錄。
- （M3、M4、M5）啟動時要求管理密鑰，固定長度比對。清理過期未認領的配對和索引，獨立限制認領頻率。
- Node 測試通過。升級前請核對 Remote/README.md 的代理設定。

---

## v1.8.4（2026-12-23）

**手機可在 Mac 鎖屏時提交原生問卷，Codex 對話被占用時可將訊息排入原對話。**

[Mac 原始碼 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-macOS-source.zip) · [Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-android.apk) · [中繼服務與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-server.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/SHA256SUMS-v1.8.4.txt)

- 在「偏好設定 → 任務膠囊 → 手機遠端膠囊」開啟「Mac 鎖屏時允許提交原生問卷」。預設關閉，只適用於目前配對。請保持 Mac 喚醒並授予輔助使用權限。MCP 和 Hook 回覆另有開關。
- Mac 會在背景核對原生問卷。無法核對時會停止，手機保留尚未送出的答案。若未能確認結果，請先查看原問卷，避免重送。沒有待答問題時，提醒頁不再顯示問卷警告。
- 只有 Codex 明確拒絕接續同一段對話、且尚未開始回合時，才會在支援排隊的 CLI 上嘗試排入一次。Android 會區分排隊與執行狀態。逾時或其他錯誤不會自動重送。
- 請更新 Mac 並在 Android 覆蓋安裝，無須重新配對。Android 可沿用原中繼。瀏覽器用戶請一併更新網頁。[安裝指南](docs/macos-signing.md) · [手機端說明](Remote/README.md)

---

## v1.8.3（2026-12-17）

**修正 Mac 任務膠囊提交 Codex 問卷時找不到原對話的問題。**

[Mac 原始碼 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.3/AIQuota-v1.8.3-macOS-source.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.3/SHA256SUMS-v1.8.3.txt) · [安裝指南](docs/macos-signing.md)

- 尚未收錄在標題索引的對話，可以透過本機會話編號核對唯一的名稱或專案路徑。同一對話同時出現在專案和最近清單時，也能辨識原對話。輔助對話框不再被計為第二個主視窗。
- 選「其他」時會捲到輸入框。核對失敗時，按鈕上方會提示如何處理，已填入膠囊的答案會保留。
- 若有多個主視窗、同名對話或原問卷已有作答內容，膠囊仍會停止填答。[Codex 問卷使用說明](Resources/Capsule/CapsuleGuide.md#codex-桌面問卷)

Mac 延續原始碼發行方式。Android 和服務端維持 v1.8.1，無須重新配對。

---

## v1.8.2（2026-12-16）

**Mac 改為從原始碼安裝。** 這次只提供原始碼 ZIP，沒有預先編譯的 App 或 DMG。待 Developer ID 簽章、Apple 公證和票證驗證完成後，再恢復提供 Mac 安裝檔。請保留 Gatekeeper 的安全檢查。

[Mac 原始碼 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/AIQuota-v1.8.2-macOS-source.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/SHA256SUMS-v1.8.2.txt) · [安裝與簽章指南](docs/macos-signing.md)

- Apple Silicon、macOS 14 以上。安裝 Apple Command Line Tools，確認下載來源可信後，在解壓縮的資料夾執行 `bash build.sh`。本機建置無須付費的開發者帳號。
- 若鑰匙圈已有自己的程式碼簽章憑證及私鑰，第一次可改用 `bash build.sh --choose-signing`。驗證成功後會保存公開指紋，後續建置沿用同一身分。
- 從舊版 DMG 或 App ZIP 轉用自己的簽章時，先結束舊版，手動將 `build/AI 額度.app` 拖入「應用程式」。macOS 可能要求再次確認權限。
- 原始碼更新保留 macOS 隔離標記，編譯等待上限由 3 分鐘延長至 15 分鐘。未來的 Developer ID 發行版會檢查 GitHub Releases，不會執行遠端建置腳本。

Android 和服務端維持 v1.8.1，已配對的裝置可以繼續使用。[Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-android.apk) · [服務端與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-server.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/SHA256SUMS-v1.8.1.txt)

---

## v1.8.1（2026-12-15）

Mac 鎖定但仍保持喚醒時，已配對的手機可以收到會話紀錄中的原生問卷。你可以先在手機選好答案，解鎖 Mac 後再送出。

[Mac DMG](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-macOS-arm64.dmg) · [Mac ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-macOS-arm64.zip) · [Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-android.apk) · [服務端與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-server.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/SHA256SUMS-v1.8.1.txt)

### 遠端問卷與對話

- 在 Mac 開啟「監聽所有對話」與「啟用遠端同步」。鎖屏期間仍能收到紀錄中的問題和完成提醒。只在視窗中顯示的問題須解鎖後讀取。Mac 睡眠或離線時無法即時推送。
- Android 與網頁會依 Mac 的鎖定狀態及回覆權限啟用送出按鈕。只有開啟鎖屏回覆選項後，才能在鎖屏時直接處理支援的 MCP 或 Hook 任務。
- 修正 Android 捲到 Claude 列表底部時可能閃退的問題。同一對話若出現在多個專案目錄，Mac 會選最近更新的紀錄。不同對話即使同名也會保留。
- 從手機接續 Codex 對話失敗時，優先顯示實際錯誤摘要，略過外掛圖示路徑警告。若傳送逾時，請先核對 Mac 上的對話，避免重複傳送。

### Android 桌面與背景提醒

- 八款桌面掛件在選擇器中顯示卡片預覽。預覽使用示例資料，加入桌面後才顯示配對 Mac 的讀數。
- **vivo X300 Pro**（V2502A，Android 17，OriginOS 7）已實測懸浮窗與自啟動入口分開、背景問卷、鎖屏收題、Codex 傳送、Claude 捲動及八款掛件預覽。測試中，子任務結束沒有觸發完成提醒，同一筆主對話完成紀錄重送後只提醒一次。
- 若 vivo 背景提醒延遲，請在「背景執行」點「允許後台使用」這行文字，選「無限制」。再從「後台耗電管理」開啟系統電池頁，捲到底部，在同名選單為「AI 額度膠囊」選「允許後台耗電」。放寬限制可能增加耗電。
- **小米 10S** 的基礎遠端功能在 v1.7.0 已實測，本版未複測。其他 Android 10 以上機型（含 OPPO）尚未完成同等驗證。

### 升級方式

更新 Mac 和 Android 即可保留有效配對，正式 APK 可覆蓋安裝。使用 Android 可沿用現有中繼。使用網頁請一併升級服務端並重新載入頁面，保留原有設定與資料目錄。

Mac 版適用於 Apple Silicon、macOS 14 以上，採用本機簽章，未經 Apple 公證。

[安裝、配對與電池設定](Remote/README.md)

---

## v1.8.0（2026-12-15）

在 Android 手機查看 Mac 已授權的額度，直接從桌面掌握用量。需同時更新 Mac 與 Android，可沿用 v1.7.0 中繼和有效配對。原正式 APK 可直接覆蓋安裝。

[Mac DMG](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.0/AIQuota-v1.8.0-macOS-arm64.dmg) · [Mac ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.0/AIQuota-v1.8.0-macOS-arm64.zip) · [Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.0/AIQuota-v1.8.0-android.apk) · [服務端與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.0/AIQuota-v1.8.0-server.zip) · [SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.0/SHA256SUMS-v1.8.0.txt)

### 手機額度與桌面掛件

- Mac 透過既有加密連線同步 Codex、Claude、Antigravity、DeepSeek、Grok Bot、eSIM 與 Token 總覽。手機使用 Mac 的工具圖示，不需另外輸入供應商金鑰。
- Android 新增一張總覽和七張獨立掛件。提供 4×2、2×2 深色版面，放大後可依來源顯示七天趨勢及模型分布。點卡片進入「額度」頁。
- 偵測到離線時顯示狀態，重新連線收到撤權資訊後移除對應讀數。權限不足時請在 Mac 授權。解除配對會清除快取。
- vivo 可在「額度 → 桌面掛件 → 開啟桌面設定」關閉「优化三方组件显示效果」隱藏卡片下方的名稱。此選項會影響整個桌面的第三方掛件，重新開啟即可恢復。

### 實機適配與限制

| 機型與系統 | 實機驗證範圍 |
| --- | --- |
| **vivo X300 Pro**（V2502A，Android 17，OriginOS 7） | 已用測試資料驗證配對、加密對話與回覆、問卷、背景膠囊、重連、額度同步與撤權。已測試 4×2、2×2 和放大卡片。長時間在背景偶爾斷線，若更新延遲請檢查「背景執行」和「自啟動」。 |
| **小米 10S**（M2102J2SC，Android 13，HyperOS 1.0.4.0） | v1.7.0 已驗證配對、對話讀取與回覆、背景膠囊、問卷、完成提醒、斷線重連及解除配對。v1.8.0 的桌面掛件尚未在此機型實測。 |

其他 Android 10 以上機型（含 OPPO）尚未完成同等實機驗證。背景膠囊由 App 繪製，需要懸浮窗權限。

Mac 版適用於 Apple Silicon、macOS 14 以上，採用本機簽章，未經 Apple 公證。

[安裝與配對指南](Remote/README.md)

---

## v1.7.0（2026-12-15）

**手機遠端膠囊正式推出。** 在 Mac 上執行任務，離開桌面後用 Android 接收提醒、回答問卷或接續對話。只需要桌面小工具時，照常安裝 Mac 版即可，手機同步預設關閉。

[Mac DMG](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-macOS-arm64.dmg) · [Mac ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-macOS-arm64.zip) · [Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-android.apk) · [服務端與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-server.zip) · [部署與升級指南](Remote/README.md)

### Mac

- 「偏好設定 → 任務膠囊」新增手機遠端同步。可產生兩分鐘有效的配對碼、設定網頁訪問密碼，以及分別控制鎖屏作答與文字指令權限。
- 同步 Codex、Claude Code、Antigravity 和 DeepSeek Harness 的近期對話。Harness 透過已登入的前景視窗接續，不需要另外提供 API 金鑰。Grok Bot 支援任務提醒和可辨識問卷。
- 保留 v1.6.8 的 Codex 主對話完成判定。改善 Antigravity CLI 結束時的完成提醒，略過子任務、錯誤及重複回覆。

### Android

- 新增對話、提醒與設定分頁，跟隨系統深淺色。可搜尋專案、篩選平台、載入更早訊息，並在 Mac 授權後接續現有對話。
- App 在背景時也能顯示懸浮膠囊。完成通知不會蓋掉待答問卷，鎖屏時隱藏懸浮內容。首次配對後可從同一頁前往系統通知、懸浮與背景執行設定。
- **已全量適配小米 10S**（M2102J2SC，Android 13，HyperOS 1.0.4.0）。實機驗證涵蓋配對、對話讀取與回覆、背景膠囊、問卷、完成提醒、重連和解除配對。其餘 Android 10 以上機型使用通用實作，OPPO、vivo 等尚未完成同等實機驗收。

### 服務端與網頁

- 提供自架中繼、Docker Compose 與 Ubuntu 安裝腳本。任務與對話內容以端對端加密傳送。管理密鑰用於建立配對碼及變更網頁密碼。
- 重新設計登入、配對與提醒頁，支援手機、桌面及深淺色。未設定密碼前網頁保持鎖定。改密碼會登出所有瀏覽器並保留裝置配對。
- 修正網頁重整後第二次作答無法送達，以及打開新配對連結時仍反覆重連舊裝置的問題。

### 升級前請留意

- 自架用戶先備份服務端資料及環境檔，更新中繼後再更新用戶端。Mac 正式版和 Dev 使用獨立設定，從 Dev 切換時需重新配置管理密鑰與配對。
- Android 正式版使用獨立簽章。安裝過測試版的用戶，請先送出需要保留的草稿、解除配對，再移除測試版並安裝正式 APK。移除測試版會清除該 App 的本機資料。
- 每台 Mac 同時配對一個用戶端。產生新碼會取代原配對，單獨修改網頁密碼不需要重新配對。

---

## v1.6.8（2026-12-15）

- 開啟「監聽所有對話」後，任務膠囊只在 Codex 主對話每輪送出最終回覆時提醒一次。子代理、背景審查與內部步驟結束時不再提示完成，中止或空回覆也不會觸發完成提醒。
- 同時使用 Stop Hook 和本機紀錄監聽時，以最終完成紀錄為準，避免提前或重複提醒。關閉監聽後仍可單獨使用 Stop Hook。
- 問卷和權限請求仍會即時顯示。子代理結束時只會收起自己的待答問卷，主對話的問卷會保留。

---

## v1.6.7（2026-12-14）

- **任務膠囊三語化與作答細節**：任務膠囊本體（彈出膠囊、展開問卷卡、題型標籤、按鈕與提示文案）全面接入繁體中文／简体中文／English 即時切換；展開問卷支援 `⌘↩` 快速提交，並於距離逾時 60 秒內在頂部顯示剩餘倒數提示。
- **偏好設定版面與控制項精修**：
  - 視窗寬度微調至 `760pt`（維持動態高度平滑伸縮），讓 7 個分頁與右側動作按鈕在三語環境下皆保有充裕間距。
  - 「一般」分頁頂部的授權引導升級為狀態卡片，即時顯示「輔助使用」與「官方同步」狀態。
  - 「任務膠囊」分頁的「顯示在」與「音量」改為右側基準線對齊，`接入助手…` 補上品牌主色，底部「隱私與安全說明」收合為可展開卡片並補齊 DeepSeek／Antigravity 原生問卷說明。
  - 「授權中心」更新輔助使用說明並統一 `Claude Ready` 列的開關控制項樣式。

---

## v1.6.6（2026-12-13）

- DeepSeek Harness 與 Antigravity 的原生問卷可在膠囊直接作答，與 Codex、Claude 一致。提交前先用原卡片的上一題／下一題逐頁核對每一題與選項，畫面上必須只有一張問卷卡；任何不符即停止，不會改動答案。需要「輔助使用」授權。DeepSeek 與 Antigravity 均已實機驗證。最後一題提交後，原生問卷卡從畫面消失即顯示「已提交」，不必等原程式紀錄寫完。
- Antigravity 提醒更快：16 MB 以下的對話紀錄改為即時讀取私有副本，較大的紀錄等待寫入穩定的間隔由 2 秒縮短為 1 秒。
- 開發版可用本機憑證簽章，重新建置後保留輔助使用授權；新增僅開發版可用的結構診斷（不輸出對話文字）。

---

## v1.6.5（2026-12-13）

- 「偏好設定 → 任務膠囊」統一管理膠囊開關、接入助手、全平台監聽、Grok、截圖與遠端桌面。接入助手移到頁首，待處理清單與示範放在一起。授權中心保留系統與帳號授權。
- 選單列移除重複的 DeepSeek 金鑰和流量連結捷徑、盾牌與膠囊圖示。沒有待辦時隱藏膠囊項目，有待辦時可直接叫回膠囊。Claude Ready 的狀態與檢測合併為一行。[新版設定頁與驗收](docs/AI額度-1.6.5-選單與偏好設定驗收.md)

---

## v1.6.4（2026-12-13）

- Codex Desktop 新的原生非同步問卷支援膠囊作答。回原對話時核對唯一側欄項目與視窗，不再使用可能開出新對話的連結。收到同一請求的逐題回執後才顯示「已提交」。
- 修正開啟畫面擷取後，完成、整窗取消與提交提示收回時向下跳動的問題。「截圖與遠端桌面」預設關閉，開啟後會保留選擇，分享畫面也可能顯示問題與作答草稿。
- Claude Code 和 DeepSeek API 手動查詢時先檢查已有的鑰匙圈授權，缺少權限才請 macOS 詢問。加入「一起檢查兩項」及查詢成功後的「重新查詢」。詳見[本機驗收](docs/AI額度-1.6.4-簽章與原生問卷驗收.md)。

## v1.6.3（2026-12-13）

- 支援沿用登入鑰匙圈裡的本機簽章。已使用憑證的程式更新時，核對新版與暫存副本的簽章身分，避免靜默換回臨時簽章。
- 修正膠囊彈出時偏移。授權中心改用目前程式的輔助使用狀態，移除額外的系統授權彈窗。用「視窗提醒暫停」及影響範圍取代「部分可用」。

---

## v1.6.2（2026-12-13）

- 「授權中心」和「任務膠囊」新增[接入助手](docs/AI額度-1.6.2-接入助手驗收.md)。可勾選 Codex、Claude Code、DeepSeek Harness 和 Antigravity，先看檔案再安裝，或復原助手新增的項目。Grok Bot 沿用輔助使用和原生問卷。
- `--setup` 支援預覽、安裝、狀態與復原。寫入前檢查衝突和檔案變更，復原記錄不包含原始設定值。保留 `--config` 供手動匯出。
- `--call <平台> aq_done` 和 `--call <平台> aq_ask` 可供本機腳本直接發送通知和問卷。沒有自動核准、授予系統權限或修改客戶端信任的功能。

---

## v1.6.1（2026-12-13）

- 選單列和偏好設定新增「授權中心」，集中管理輔助使用、系統通知、官方額度查詢與鑰匙圈。Claude Code 和 DeepSeek API 的「授權並查詢」會在密碼框關閉後嘗試返回原設定視窗。
- 「監聽所有對話」涵蓋五個平台可觀測的事件，重啟後保留監聽偏好。膠囊優先顯示對應的應用程式圖示。遠端桌面擷取仍須每次啟動後自行開啟。
- 修正待處理數量未刷新、後續任務提示被蓋過和 Antigravity 作答後誤報取消。補上 DeepSeek Harness 審批狀態與 Codex 問卷回覆辨識。直接作答與拒絕能力依平台接入方式而定。
- 本機紀錄優先只讀取有變化的檔案，並定期完整核對。安裝時只結束指定路徑的正式版，避免中斷其他 Hook 或 MCP 程序。
- [驗收結果、已知限制與效能數據](docs/AI額度-1.6.1-正式版驗收與效能.md)

---

## v1.6.0（2026-12-13）

- 新增「任務膠囊」：AIQuota Island 建置 12 的功能改以原生模組併入主程式，與用量小工具共用同一個選單列圖示、偏好設定、平台品牌色與生命週期，不再需要另外開啟獨立程式，也沒有 Python 常駐程序。
- 偏好設定新增「任務膠囊」分頁，集中總開關、接收器狀態與自檢、唯讀監看與來源狀態、Grok Bot、遠端桌面擷取與顯示螢幕、提示音（逐項、音量、試聽）、待處理清單、接入設定片段、使用說明與合成示範。選單列「任務膠囊」只保留狀態、待處理項目與「任務膠囊設定…」入口。
- 命令列模式 `--hook`、`--mcp`、`--config`、`--check-receiver`、`--check-grok-access` 在建立任何介面前分流，協議、逾時與退出碼沿用建置 12。`--config` 會依最終安裝路徑產生九份片段，並唯讀列出仍指向舊版 Island 的設定檔，附遷移與回退說明，不會修改任何客戶端設定。
- 本機通道沿用 `~/Library/Caches/AIQuota-Island`，舊版 Hook 片段可繼續連線；單一接收器鎖確保不會搶占仍在執行的舊版膠囊，選單會顯示「通道正由另一個膠囊使用」。
- 內附 Zstandard 1.5.7 解碼器原始碼（BSD），建置時離線編譯，用於 DeepSeek Harness v4 壓縮紀錄增量解碼。
- `AIQUOTA_VARIANT=dev ./build.sh` 產生可與正式版並存的「AI 額度 Dev」：獨立 Bundle ID、設定資料夾與膠囊通道，不執行線上更新，也不能 `--install`。
- `./test.sh` 新增第 6 組膠囊檢查（介面、動畫、Grok、檔案通知、提示音與合併後執行檔端對端）。

---

## v1.5.7 (2026-12-13)

- Desktop 紀錄過期時，定時刷新不再每次都查 Claude Code。查詢成功後 15 分鐘內不重複查詢；期間若有額度時段已重置，會立即重查。點 Claude 卡片的 ↻ 仍可隨時手動查詢。
- 已確認的每週重置時間在重啟後會保留，避免重置前的 Desktop 紀錄被當成目前用量。本機只保存重置時間和組織 ID 的雜湊值，不保存組織 ID 本身。
- 第一次收到 HTTP 429 時，依服務回傳的 Retry-After 等待。連續被限流時，等待時間至少逐次增加到 10、20、30 分鐘。
- 不是今天的舊紀錄會在時間前顯示日期，例如「舊紀錄 12/12 22:22:06」。

---

## v1.5.6 (2026-12-13)

- Claude「自動」模式優先讀取目前組織的 Desktop 紀錄。5 小時與每週兩項用量都齊全，且紀錄未滿 20 分鐘時，背景刷新不讀 Claude Code 鑰匙圈，也不發出額度查詢。
- 紀錄滿 20 分鐘、缺少額度或早於同組織已確認的週重置時間時，會自動補查 Claude Code。點 Claude 卡片的 ↻ 仍可手動查詢。限流期間只重讀本機，期限到時會先檢查 Desktop 有沒有新紀錄。
- 缺少組織或有效時間的 Desktop 紀錄不再被當成最新額度。卡片和詳情一致標示舊值。若 Desktop 已有完整新紀錄，CLI 限流時間可在詳情或 ↻ 提示中查看。

---

## v1.5.5 (2026-12-13)

- 啟動、背景更新與全部刷新只會嘗試免提示讀取鑰匙圈。需要授權時，點 Claude 或 DeepSeek 卡片上的 ↻ 就能單獨授權該項目。DeepSeek 不再連帶刷新其他服務。
- Claude 新增「自動」與「僅 Desktop」兩種來源。自動模式核對組織並選用較新的讀數。Desktop 寫入新紀錄後，卡片會自動更新，超過 20 分鐘的歷史值會標為「上次」。
- Claude Code 查詢遇到 HTTP 429 時，依服務回傳的 Retry-After 暫停請求。未指定時間時，重試間隔從 5 分鐘逐步增至 30 分鐘。重啟會保留等待時間，期間仍可讀取 Desktop。
- 自行編譯可透過 `AIQUOTA_SIGN_IDENTITY` 指定既有的程式碼簽章身分。預設仍為臨時簽章，升級後 macOS 可能需要重新授權。

---

## v1.5.4 (2026-12-13)

- Claude 卡片、詳情和右鍵選單可單獨刷新 Claude。卡片會顯示查詢進度，失敗時可在詳情查看原因和上次額度紀錄時間。
- 開啟官方同步後，若官方回應省略組織 ID，會用本機 Claude Code 的組織 ID 與桌面版核對。兩者相符時，卡片可直接顯示新一週的官方讀數。無法核對時，保留桌面版紀錄並在詳情分列 CLI 額度。
- 已知每週重置時間時，Claude 桌面版開啟且官方同步啟用期間會在重置後自動查詢。已過期的百分比顯示「—」，收到有效的零用量才顯示「0%」。

---

## v1.5.3

- Antigravity、Claude 和 Codex 改為逐行讀取日誌。再次刷新會重用已讀檔案，只解析新增內容。日誌被替換、截斷或移至歸檔時會重新核對。
- 用量匯總與桌面小工具共用背景計算的統計。切換快取讀取、搜尋會話和點選熱力圖能直接使用對應區間，近 24 小時依事件時間更新。
- DeepSeek 依帳號和幣別保存餘額與花費，自動遷移舊帳本。首次查詢失敗會顯示原因，有舊讀數則顯示上次成功時間。Harness 分開計算嘗試所用的 Token 與完成回應的時間。
- Claude Desktop 與 Claude Code 分別保存額度，只有可核對組織時才共用官方讀數。eSIM 依已用量欄位讀取，套餐明細不完整時保留上次成功的數值。
- 切換更新倉庫會取消舊的更新查詢。安裝後如 macOS 仍指向已結束的程序，會重新啟動新版。截圖模式會保留正式 App 的更新錯誤紀錄。慢速刷新期間會合併手動請求，Claude Ready 在切網後會重新檢測再寫入歷史。

---

## v1.5.2 (2026-12-12)

### v1.5.1 複查缺口收尾與深化修復
- **安裝退出逾時保護（#01）**：`build.sh --install` 等待舊版程序結束時新增逾時中止判定，避免舊進程尚未退出就搬移 `/Applications/AI 額度.app`。
- **DeepSeek 帳本原子寫入、換鑰基準與即時狀態（#07 / #22）**：`recordAndComputeLedger` 將序號有效檢查移入 `ledgerLock` 臨界區內確保原子性；同一設定項目改綁為另一把 API Key 時僅重置 `lastBalance` 基準（保留既有每日花費歷史），避免跨帳號首查產生虛假差額；刷新介面回傳 `.applied`／`.superseded` 結果，杜絕設定頁顯示他次刷新狀態或殘留載入轉圈。
- **Claude 組織切換全路徑隔離（#10）**：無論官方額度同步是否開啟，偵測到 `lastActiveOrgUuid` 切換至尚無紀錄的新組織時即立刻清除舊組織快照，且 `.unavailable`／`.authExpired` 回退僅允許沿用相同組織 ID 的快取。
- **跨日會話四家全覆蓋與跨源 ID 隔離（#13）**：`SessionRangeAggregator` 統一剝除 `agy-`、`claude-`、`codex-`、`dsh-` 四組前綴並以 `(provider, rawSessionId)` 複合鍵比對，讓四家供應商的跨日會話都能完整保留原標題／工作區／起始時間，且跨供應商同名 ID 不會誤合併。
- **子程序管線共享逾時與更新檢查競態（#14 / #15）**：`SubprocessRunner` 改以共享 `deadline` 等待 stdout/stderr EOF，杜絕背景子孫進程占用管線 FD 拖慢逾時；`AppUpdater` 新增檢查序號，切換倉庫網址時立刻作廢進行中的檢查並於更新進行中鎖定倉庫輸入框。
- **流量連結草稿隔離與錯誤 JSON 防護（#17 / #21）**：流量設定頁新增 `draftLinkId` 綁定核對，刪除或切換連結時自動重置草稿並防止舊草稿誤覆寫下一筆；通用 JSON 解析器在讀數前先攔截顯式錯誤鍵（`error`/`ok:false`/`success:false`/`status:failed`），即使附帶 `used_gb: 0` 也不再誤報成功。
- **卡片細節與高精度小數保留（#11 / #18 / #19）**：Claude／Codex 小號卡片改為逐窗獨立判斷重置過期（單窗過期不誤亮紅燈也不誤傷另一有效視窗）；Claude Ready 中號簡稱改為「出口比對／Egress」與實際語意一致；`Formatters.editableDecimal` 改採 POSIX `NumberFormatter` 最高 12 位小數無損還原（如 `1.23456`、`0.00004`）。
- **統一測試入口（#23）**：新增根目錄 `./test.sh` 一鍵執行 Shell 語法檢查與全部 4 套 Swift 單元／回歸測試，並同步更新三語 README 與擴充 `Tests/CodeReviewRegressionTests.swift`。

---

## v1.5.1 (2026-12-12)

### 程式碼審查全面加固（20 項 P1–P3 修復）
- **安全更新與原子安裝（#01 / #14）**：線上更新與 `build.sh --install` 全面改為「同磁碟暫存 → 嚴格 `codesign --verify`（移除 `|| true`）→ 確認舊程序退出 → 備份舊版並原子替換 → 啟動失敗自動回復舊版」；更新按鈕綁定目標倉庫與確認過的完整 Commit SHA，切換倉庫立即失效舊檢查。
- **並發刷新與 Claude 凍結嚴格防護（#02 / #03 / #10）**：`refreshAll()` 改為單飛合併刷新，掃描快取加鎖保護；為 Claude 掃描與查詢建立可取消代號，Claude 桌面版退出或關閉授權時於逐檔讀檔前、讀鑰匙圈前、發請求前及回寫前即時中止；嚴格依 `lastActiveOrgUuid` 隔離 Claude 桌面版組織紀錄。
- **DeepSeek 鑰匙圈、草稿與帳本保護（#04 / #05 / #06 / #07 / #16）**：鑰匙圈改用 `SecItemUpdate` 就地更新（絕不先刪舊金鑰），寫入失敗保留原設定並回報錯誤；切換／刪除帳號時自動清空待存金鑰防誤覆寫；嚴格區分明確 `0` 餘額與缺失／空回應（絕不寫入虛假花費）；帳本讀改寫加鎖與序號防晚到覆蓋；儲存不再重複查詢兩次；修正極大警示值 `Int(...)` 溢位崩潰。
- **Grok Bot、流量、Claude Ready 與子程序（#08 / #09 / #11 / #12 / #15 / #17 / #18）**：
  - Grok Bot 先嚴格依作用中帳號篩選再依時間排序，杜絕新帳號顯示舊帳號額度與名冊。
  - 流量查詢加入序號與設定比對防止切換／刪除後舊回應覆寫；自訂 JSON 要求有效非負用量欄位（錯誤 JSON 不再顯示 0 MB 成功）。
  - Claude Ready 區分「API 可達」與「網頁／通用出口比對」（缺值不誤報一致），並明確區分檢測失敗與尚未檢測狀態；新增 DoH 優先查詢與跨國骨幹 ASN 精準分類。
  - 新增零死鎖 `SubprocessRunner` 並行消費 stdout/stderr 並帶強制逾時回收，杜絕大輸出管線互等。
  - Codex／限額視窗獨立判定重置過期狀態，過期視窗標示「已過重置 · 等待新資料」並停用過時耗盡估算。
- **跨日會話、小數精度與雙螢幕還原（#13 / #19 / #20）**：用量頁與會話清單改用統一 `SessionRangeAggregator` 依事件區間彙總跨日會話；設定編輯欄位保留原有小數精度（如 `1.6` / `0.4`）；雙螢幕重啟以實際小工具尺寸交集面積還原目標螢幕。
- 新增完整回歸測試套件 `Tests/CodeReviewRegressionTests.swift` 並擴充 `GrokBotScannerTests.swift` 與 `ClaudeReadyTests.swift`。

---

## v1.5.0 (2026-12-12)

### 新增功能
- **全新第 8 款獨立桌面小工具「Claude Ready」（小／中／大三尺寸 + 詳情彈窗，不依賴第三方檢測網站）**：
  - **純標準協議＋本機系統診斷**：直接探測 `claude.ai/cdn-cgi/trace`（實測 Claude 分流後真實出口）、`claude.ai/`（檢驗 `cf-mitigated` Cloudflare 驗證盾）、`api.anthropic.com`、`1.1.1.1/cdn-cgi/trace`（分流一致性對比）、`status.anthropic.com`（官方服務狀態），並透過標準 DNS（Team Cymru `origin.asn.cymru.com` + Spamhaus/DroneBL DNSBL，自動過濾 `127.255.255.*` 解析器錯誤碼防誤報）與官方 RIR RDAP 辨識 ASN 與機房／住宅屬性。
  - **100% 本機系統檢查**：透過原生 `getifaddrs()`、`CFNetworkCopySystemProxySettings()`、`scutil --dns` 與 `TimeZone` 檢查公網 IPv6 洩漏、國內直連 DNS、系統代理／TUN／終端代理變數一致性與系統時區。
  - **出口漂移哨兵＆安全基準鎖定**：本機記錄最近 30 筆出口歷史（`claude-ready-history.json`），支援一鍵「設為安全基準」，偵測跨國漂移、高頻跳轉或住宅降級至機房。
  - **`NWPathMonitor` 切網自動巡檢＋高危系統通知**：切換 Wi-Fi 或代理節點後自動輕量體檢，落入受限地區、觸發 Cloudflare 盾或跨國漂移時第一時間透過 macOS 通知提醒（可於偏好設定開關）。
  - 內建三語即時渲染與完整單元測試（`Tests/ClaudeReadyTests.swift`），`QUOTA_SHOT` 新增 `sizes=claudeready` 與 `do=claudereadyrisk`／`claudereadycaution` 情境模擬。

---

## v1.4.1 (2026-12-12)

### 新增功能
- **完整多語言支援（繁體中文／简体中文／English，即時切換免重啟）**：
  - 新增「偏好設定 → 一般與授權 → 介面語言」分段選擇器，支援 **跟隨系統 / 简体中文 / 繁體中文 / English**。
  - 覆蓋全套 7 款桌面小工具（小／中／大三尺寸）、詳細彈窗、添加小工具、用量匯總（用量＋會話）、偏好設定全部 5 個分頁、視窗標題、選單列、右鍵選單、編輯模式提示列、時間／重置倒數／耗盡速度格式化，以及所有服務層狀態與錯誤訊息。
  - 切換語言時同步即時轉換已快取的額度視窗名稱、eSIM 狀態、資料來源備註與耗盡推估，無須重啟或重新整理。
  - `QUOTA_SHOT` 新增 `lang=en|zh-Hans|zh-Hant` 參數，方便多語離屏視覺驗收。

### 前端 UI 全面篩查與精修
- 針對三語逐頁截圖檢查並精修：**偏好設定**全部開關（Toggle）與分段選擇器（Segmented Picker）全面對齊右側基準線；調整英文小號卡片精簡字樣避免截斷；修正 DeepSeek 英文說明斷行位置。

---

## v1.4.0 (2026-12-12)

### 新增功能
- **Grok Bot 桌面小工具（小／中／大三種尺寸，純本機免聯網）**：
  - 純本機唯讀解析 `~/Library/Application Support/Grok Bot/sand-client-persistence/` 內的 Base32 編碼 JSON 快取（`weekly-usage.cache`、`roster.last-roster` 與 `transcript.replicas.*`），完全不發送網路請求也不碰登入憑證。
  - 顯示與 Cursor 共用的 **Premium 每週限額百分比、重置日期／倒數、消耗速度推估**、**近 7 天每日互動趨勢柱狀圖**與**活躍 Bot 排行**。
  - **加贈試用餘額自適應**：僅在加贈額度仍有剩餘且尚未過期時顯示加贈進度與到期日，過期／用完／無加贈時自動隱藏並切回常態互動指標（今日互動／活躍 Bot）。
  - 新增點擊圖示詳細彈窗、「資料從哪來」透明說明與單元測試（`Tests/GrokBotScannerTests.swift`）。

### 介面與對齊精修
- 修正「添加小工具」視窗中小號卡片的 `+ 放置` 膠囊換行導致小／中號頂部未齊平的問題。
- 修正「Token 總覽」包含 4 家（含 DeepSeek Harness）時小號截斷與大號圖例換行的問題，並統一全系列 6 款小號卡片的四區垂直基準線。
- 重構「偏好設定 → 資料來源」為左右分欄緊湊版面（左側可捲動清單附模式標籤、右側等寬路徑與隱私保障卡），支援軟體再多也能保持恆定視窗高度。
- 重整並美化 `README.md` 視覺結構與截圖展示。

---

## v1.3.0 (2026-12-12)

- 用量匯總支援 DeepSeek Harness 本機會話，包含工作區、模型、輸入與輸出 Token，以及快取建立和讀取用量。DeepSeek 同時納入 Token 圖表與模型排行。
- 已設定金鑰的 DeepSeek 帳戶會在「用量」分頁顯示可用餘額、充值與贈送餘額、近 30 天估算花費。
- 匯總的堆疊用量圖會跟隨時間範圍或熱力圖選取的日期。
- 修正從「純黑深色」切回「液態玻璃」後，桌面小工具背景未恢復的問題。
- 提供首個可拖曳安裝的 DMG，支援 Apple Silicon 與 macOS 14 以上。

---

## v1.2.1 (2026-12-11)

### 顯示與排版精修
- **亮色桌布不再染色**：毛玻璃底層改用 `.popover` 材質＋中性深炭調合層與單一 0.65pt 微光邊框，亮黃／亮白桌布下卡片不再變芥末黃，也不會出現外圈黑框。
- **DeepSeek 卡片**：
  - 小號改用精簡徽章（`偏低`／`耗盡`／`CNY`），標題「DeepSeek」不再被截成「Deep…」。
  - 修正狀態矛盾：低餘額時底欄改顯示「建議充值」／「餘額偏低 · 建議充值」，不會再同時出現「餘額充足」或「狀態正常」。
  - 未設定滿格基準時不再顯示硬湊的「水位 9.7%」，改顯示「警示 ≤¥10」。
  - 首次綁定、尚無扣費紀錄時，中號改為簡潔的雙欄帳戶構成版面，大號以提示條取代空白圖表，不再出現一排空點與重複的 ¥0.00。
- **Codex 單一限額中號**：改為與 Claude／Antigravity 一致的「標題 → 中段 → 底欄」三段式節奏。
- **Claude／Codex 限額列**：0% 且尚未開始計時的視窗會顯示「未計時」提示；三列模式垂直置中。
- **Antigravity 中號**：2×2 網格行距與 Claude 雙列對齊，重置時間提示對比度提高。
- **Codex 方案自適應**：Plus（5 小時＋每週）採 Claude 式雙列版面，Pro（僅每週）維持單列加趨勢圖；新增 `codexplus`／`codex1win`／`lowdeepseek` 截圖模擬情境。

---

## v1.2.0 (2026-12-11)

### 新增功能
- **DeepSeek 帳戶餘額與消費趨勢小工具（小／中／大三種尺寸）**：
  - 對接 DeepSeek 官方 `GET https://api.deepseek.com/user/balance` 介面，自動辨識 `CNY (¥)` / `USD ($)` 幣別，精細呈現**可用總餘額、充值餘額（品牌靛藍 `#4D6BFE`）與贈送餘額（天青 `#38BDF8`）雙色分段水位條**。
  - **本機每日消費帳本（`deepseek-ledger.json`）**：無須瀏覽器 Cookie，自動依每次餘額扣減差值累積**今日、近 7 天、近 30 天花費**（自動忽略充值增加），繪製**近 30 天每日花費柱狀圖**（大號卡片支援點擊任一天柱子檢視當日花費與結餘）並推估剩餘可用天數。
  - **macOS 系統鑰匙圈加密儲存**：API Key 直接存入系統 Keychain（`com.local.aiquota.deepseek`），支援多組金鑰帳號切換、自訂滿格基準與低餘額紅色警示門檻。

---

## v1.1.0 (2026-12-11)

### 新增功能
- **線上倉庫一鍵自動更新（In-App GitHub Updater）**：
  - 編譯時自動將當前 `GitCommitSHA` 寫入 `Info.plist`，開啟「版本與更新」分頁或啟動時（可選）自動與 GitHub `main` 分支最新 Commit 比對。
  - **先比對、有新版才更新**：若本機與遠端 Commit 一致，直接顯示綠勾「目前已是最新版本」，不白跑下載與編譯；僅在偵測到遠端有新 Commit 時出現「立即更新並重啟」主按鈕（另保留低調的「強制重新拉取編譯」選項）。
  - 背景增量拉取（`git fetch --depth=1`）＋ 系統 `swiftc` 安全編譯（失敗自動中止不破壞現有程式）＋ 獨立子程序原子替換 `.app` 並自動重啟。
  - 支援 GitHub REST API 與 `git ls-remote` 雙通道檢查，不受匿名 API 限流影響；支援自訂 Fork 倉庫網址。
- **偏好設定視窗動態高度與過渡動畫**：
  - 切換上方分頁時，視窗依各頁內容自然高度平滑伸縮（鎖定視窗上緣不跳動），搭配頂部滑動選取膠囊與左右方向性淡入過渡效果。

### 介面與視覺精修
- **原生毛玻璃（Liquid Glass）材質**：AppKit 視窗底層常駐 `.behindWindow` + `.active` 毛玻璃即時透出桌布色彩光影，搭配 `CALayer` 最外緣 `0.5pt` 微光玻璃框線，消除雙層框與外圈黑縫（支援一鍵切換回純黑深色）。
- **全套分段方格視覺統一**：統一 Antigravity、Claude、Codex、流量使用與 Token 總覽的分段 LED 方格語言，並像素級對齊並排小號卡片的四區水平基準線；單列限額卡片（如 Codex）自動補齊近 7 天迷你柱狀趨勢圖。

---

## v1.0.0 (2026-12-11)

- 初版發布：支援 **Antigravity（反重力）**（含 `agy usage --json` 四項模型剩餘額度）、**Claude**（5h／每週／各模型週限額＋桌面版關閉即刻凍結變暗安全規矩）、**Codex**（本機 `rate_limits` ＋可選官方同步）、**流量使用**（BillionConnect / Trip eSIM 與自訂查詢連結）及 **Token 用量總覽**。
- 支援小（`164×164`）、中（`344×164`）、大（`344×自適應`）三種尺寸、雙螢幕指定放置與跨螢幕自由拖曳、磁吸對齊與觸控板震動回饋、編輯模式、Agent HUD 風格年度熱力圖與會話拆解視窗，以及 `QUOTA_SHOT` 離屏截圖自檢模式。
