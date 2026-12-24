# 手機遠端膠囊

在 Mac 執行「AI 額度」，透過自架中繼把任務傳到手機。Android App 可以在背景顯示膠囊、回答問卷及接續對話。只需處理提醒和問卷時，也可以使用中繼內附的網頁。

鎖屏提交原生問卷和 Codex 排隊提示需要 v1.8.4 的 Mac 與 Android App。請直接覆蓋安裝 APK，沿用既有中繼和配對。瀏覽器作答需一併[更新中繼與網頁](#升級既有中繼)。

| 已發行版本 | 使用條件 |
| --- | --- |
| [Mac v1.8.4 原始碼 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-macOS-source.zip) · [安裝指南](../docs/macos-signing.md) | Apple Silicon、macOS 14 以上。安裝 Apple Command Line Tools 後，在解壓縮資料夾執行 `bash build.sh`。 |
| [Android APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-android.apk) | Android 10 以上。安裝後開啟「AI 額度膠囊」。 |
| [中繼服務與網頁 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/AIQuota-v1.8.4-server.zip) | 準備可連上網際網路的主機、自己的網域與 HTTPS。已有中繼可直接進行 Mac 設定。 |
| [各平台 SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.4/SHA256SUMS-v1.8.4.txt) | 可用 `shasum -a 256 檔名` 核對下載內容。 |

## Android 適配機型

| 機型與系統 | 實機驗證範圍 |
| --- | --- |
| **vivo X300 Pro**（V2502A，Android 17，OriginOS 7） | v1.8.1 已實測背景問卷、主對話只提醒一次、Mac 鎖屏時收取問卷、Codex 傳送、Claude 列表捲動及八款掛件預覽。前版已驗證配對、額度同步、撤權、重連和掛件縮放。若背景提醒延遲，請檢查[兩處電池設定](#android-app)。 |
| **小米 10S**（M2102J2SC，Android 13，HyperOS 1.0.4.0） | v1.7.0 已驗證配對、對話讀取與回覆、背景膠囊、問卷、完成提醒、斷線重連及解除配對。本次未在此機型複測，桌面掛件仍待實機驗證。 |

其他 Android 10 以上機型（含 OPPO）尚未完成同等實機驗證。背景膠囊由 App 繪製，需要懸浮窗權限。

**從舊版升級**　v1.7.0 和 v1.8.0 正式 APK 可直接覆蓋安裝。僅當測試版的套件名稱與正式版相同、簽章不同時，才需先送出要保留的草稿、解除配對並移除測試版。移除 App 會清除其本機資料。

**一台 Mac 同時配對一個用戶端。** 請先選用 Android App 或瀏覽器。Mac 成功產生新碼就會取代舊配對，即使新裝置尚未確認。只想改網頁密碼時，直接儲存新密碼即可。

## 手機額度與桌面掛件

1. 在 Mac 小工具完成資料來源授權，確認卡片已有讀數。配對手機後開啟「額度」，即可查看 Codex、Claude、Antigravity、DeepSeek、eSIM、Grok Bot 和 Token 總覽。手機不需要開發工具的帳密或 API 金鑰。
2. 在 Android 主畫面長按空白處，在小工具清單找到「AI 額度膠囊」。可選「AI 額度」總覽或任一張獨立卡片。點一下卡片可開啟完整額度頁。桌面會直接顯示用量，請留意旁人可見的內容。
3. 看到「權限不足，請前往 Mac 取得權限」時，在 Mac 完成該來源的授權並更新讀數。手機的重新整理只同步 Mac 現有資料。偵測到斷線時，Android 卡片會標示「離線」並保留最後一次加密快取。重新連線收到撤權狀態後，App 和卡片會移除對應數值，Token 總覽也會重新計算。解除配對會清除快取。

| 桌面小工具 | 預設大小 | 調整尺寸 |
| --- | --- | --- |
| AI 額度 | 4×2 | 拉高可顯示更多來源。 |
| Codex、Claude、Antigravity | 4×2 | 拉高可依空間和資料量展開七天趨勢、今日用量、會話數及前四個可辨識模型。 |
| DeepSeek | 4×2 | 顯示餘額、花費和近期趨勢。 |
| eSIM、Grok Bot、Token 總覽 | 2×2 | 拉寬或拉高可查看趨勢。 |

桌面卡片固定使用深色背景，App 內頁跟隨系統主題。Android 12 以上的卡片底圖採用[系統小工具圓角](https://developer.android.com/about/versions/12/features/widgets)，實際格數及可調整範圍依桌面啟動器而異。工具圖示從 Mac 上安裝的應用程式讀取，隨加密連線傳送。找不到原圖示時沿用通用圖示。

在 vivo X300 Pro 的 OriginOS 7 上，長按桌面空白處，依序選「添加」→「原子组件」→ 捲至最下方的「应用挂件」→「AI 額度膠囊」。長按卡片可拖曳調整大小。這裡使用 Android 標準掛件，未接入需[另行審核的原子組件平台](https://dev.vivo.com.cn/documentCenter/doc/850)。

**隱藏卡片下方的 App 名稱**　配對後，在 vivo 手機選「額度」→「桌面掛件」→「開啟桌面設定」，關閉「优化三方组件显示效果」。也可長按桌面空白處，選「桌面设置」→「桌面组件」找到同一開關。這是全桌面設定，可能改變其他第三方掛件的尺寸和間距。重新開啟即可恢復。以下為同一台手機 4×7 桌面的實測內容區，其他桌面配置可能不同。

| 優化三方組件顯示效果 | 4×2 | 2×2 |
| --- | --- | --- |
| 開啟，顯示名稱 | 1034×466 px | 467×466 px |
| 關閉，隱藏名稱 | 1095×574 px | 527×574 px |

## 1. 部署自己的中繼

下列兩種方式擇一。解壓服務端 ZIP 後進入 `AIQuota-v1.8.4-server/server/`。若使用原始碼，對應目錄是 `Remote/server/`。把以下範例的 `relay.example.com` 換成自己的網域。

服務啟動時必須設定非空的 `AIQUOTA_RELAY_SECRET`。登入與認領配對碼分開計算，每個來源 IP 每分鐘各限 10 次。預設以直接連線的 IP 計算。反向代理須覆寫 `X-Real-IP`，並將代理的實際 IP 或 CIDR 填入服務環境變數 `AIQUOTA_TRUSTED_PROXIES`（多筆用逗號分隔）。只填受控代理，請勿信任所有來源。

### Docker Compose 與 Caddy

範例已固定 Caddy 位址。舊部署請把 `header_up X-Real-IP {remote_host}` 加進 `reverse_proxy` 區塊，並套用新的 Compose 網路設定。若網段衝突，同步調整 subnet、Caddy 位址及受信任代理。裸機代理若連到 127.0.0.1，請先設定覆寫標頭，再在環境檔加入 `AIQUOTA_TRUSTED_PROXIES=127.0.0.1`。

1. 將網域解析到主機，開放 TCP 80、443，確認兩個連接埠可供 Caddy 使用。主機需有 Docker Compose、OpenSSL 和 curl。
2. 修改 `Caddyfile` 裡的網域。首次部署時在上述目錄執行下列指令，產生管理密鑰並啟動服務。

```bash
if [ ! -e .env ]; then
  (umask 077 && printf 'AIQUOTA_RELAY_SECRET=%s\n' "$(openssl rand -hex 32)" > .env)
fi
# Linux 主機上，容器以 node（UID/GID 1000）執行。升級時先備份原有 data。
sudo install -d -m 700 -o 1000 -g 1000 ./data
for file in ./data/relay-state.json ./data/web-auth.json; do
  if sudo test -f "$file"; then sudo chown 1000:1000 "$file"; fi
done
docker compose up -d --build
curl -fsS https://relay.example.com/healthz
```

3. 等待憑證簽發。檢查結果包含 `"ok":true` 後，打開 `https://relay.example.com/` 應看到設定網頁密碼的提示。若已存在 `.env`，請確認其中有非空的 `AIQUOTA_RELAY_SECRET`。

### Ubuntu 與 systemd

在 Ubuntu 22.04 或 24.04 執行 `sudo bash install-ubuntu.sh`。安裝程式會將服務放入 `/opt/aiquota-relay`，首次安裝產生 `/etc/aiquota-relay.env`。用 `systemctl status aiquota-relay` 檢查服務。另設 HTTPS 反向代理至 `127.0.0.1:8787`，保留原始 Host、支援 WebSocket 升級，再檢查公開網址的 `/healthz`。

### 升級既有中繼

先備份 `data/`、環境檔和反向代理設定。配對保存在 `data/relay-state.json`，網頁密碼的鹽值和雜湊保存在 `data/web-auth.json`。請勿把這些檔案、密鑰或配對連結放入公開倉庫。

- **Docker Compose** 先按上面的步驟確認 data 目錄與現有 JSON 檔的擁有者，在原有部署目錄更新程式、Dockerfile、Compose 設定及 `web/`，保留 `data/`、`.env` 和自己的 `Caddyfile`。若舊版未設密鑰，先在環境檔補上長隨機值，再執行 `docker compose up -d --build`。直接換目錄會改變掛載的資料路徑。
- **systemd** 若原本使用內附安裝程式，保留 `/etc/aiquota-relay.env` 和 `/opt/aiquota-relay/data/`，從新解壓的目錄重新執行安裝程式。它會重寫服務單元，若有自訂連接埠或啟動參數，請先核對。
- 確認 `/healthz` 回傳的 `version` 是 `1.8.4`，更新 Mac 和手機端，再重新載入網頁。新版已移除在網址傳遞裝置權杖的連線方式。服務重啟會短暫斷線，瀏覽器需重新登入。原配對仍有效時無須產生新碼。

## 2. 在 Mac 開啟遠端同步

1. 開啟 **AI 額度 → 偏好設定 → 任務膠囊**，打開「啟用任務膠囊」。要接收本機新事件，可開啟「監聽所有對話」。部分原生問卷需要 macOS 輔助使用權限。
2. 在「手機遠端膠囊」開啟「啟用遠端同步」。填入中繼網址，例如 `https://relay.example.com`，不要附加 `/app`。
3. 將伺服器環境檔內 `AIQUOTA_RELAY_SECRET=` 後面的值填到「管理密鑰」。只在受信任的 Mac 使用，建立配對碼和儲存網頁密碼都需要它。產生配對碼或成功儲存密碼後，此欄位會清空。

若經常使用同一中繼，可在目前使用者的 `~/Library/Application Support/AIQuota/relay-admin.json` 存放下列設定，換成實際網址和密鑰，將檔案權限設為 `0600`。重新開啟偏好設定，看到本機密鑰提示後可將「管理密鑰」留空。自動讀取僅適用於完全相符的 HTTPS 網址。

```json
{"relayURL":"https://relay.example.com","secret":"請換成伺服器的管理密鑰"}
```

**曾使用 AI 額度 Dev**　正式版與 Dev 的設定、配對憑證及任務膠囊通道各自獨立。Dev 使用 `AIQuota-Dev` 目錄。切換時先解除 Dev 的舊配對，在正式版設定密鑰並重新配對。伺服器上已設定的網頁密碼可沿用。

## 3. 選擇手機端

### Android App

1. 在 Mac 按「產生配對 QR Code」。一次性 8 碼有效 2 分鐘。
2. 在手機按「掃描 QR Code」。也能選「手動輸入配對碼」，貼上完整配對連結，或分開輸入網址和 8 碼。掃碼或完整連結會額外核對配對識別碼與 Mac 公鑰。手動輸入不需要相機權限。
3. 核對中繼網址、配對碼和手機名稱，按「確認配對」。兩端上線後會顯示「已加密連線」。
4. 首次配對會進入 **設定 → 權限快捷設定**。點各項可前往系統對應頁面，實際選單名稱依系統版本而異。

| 快捷設定 | 建議 |
| --- | --- |
| 系統通知 | 允許接收問題和完成提醒，確認任務通知類別未被關閉。 |
| 懸浮膠囊 | 允許顯示在其他應用程式上層。小米請到「其他權限 → 顯示懸浮窗」。vivo 請在「懸浮窗」中開啟「AI 額度膠囊」。若舊版跳到「自啟動」，請在系統設定搜尋「懸浮窗」。 |
| 背景執行 | 若離開 App 後常斷線，小米可選「無限制」。vivo X300 Pro 請依下方兩個步驟調整。放寬限制可能增加耗電。 |
| 自啟動 | 需要讓 App 在背景重新啟動時才開啟。小米會進入應用資訊，vivo 會進入自啟動權限頁。 |
| 即時更新 | 在支援此功能的 Android 16 以上裝置顯示。未開懸浮權限時，手機主動送出的指令在 Mac 確認啟動後會嘗試顯示系統進度。實際位置由系統決定。 |

**vivo X300 Pro（OriginOS 7）**　若回到桌面後收不到提醒，請檢查兩處電池設定。只調整第一處，系統仍可能凍結 App。

1. 點「背景執行」進入 App 的電池設定。即使開關已開啟，也要點「允许后台使用」這行文字，選「无限制」。
2. 在手機系統「电池」頁捲至底部，選「后台耗电管理 → AI 額度膠囊 → 允许后台耗电」。也可從 App 的「權限快捷設定 → 後台耗電管理」開啟系統電池頁。

先按「測試提醒」檢查手機顯示。再把手機切回桌面，保持螢幕解鎖，在 Mac「待處理與示範」按「單題」，點手機膠囊作答，確認兩端同步移除。上滑可收起膠囊。完成膠囊約 3.5 秒後自動收起，待答問題優先。手機鎖定時會隱藏懸浮膠囊，解鎖後恢復仍待回答的問題。通知預覽可能包含題目或操作細節，可在系統隱藏鎖屏內容。

### 瀏覽器

1. 在 Mac「手機遠端膠囊 → 網頁訪問密碼」輸入並確認自訂密碼，按「儲存密碼」。至少 12 個字元，最多 256 個 UTF-8 位元組，不能全是空白。網頁在設定前保持鎖定。Android App 可獨立使用。
2. 在 Mac 產生配對碼。用支援 Web Crypto 與 X25519 的瀏覽器開啟配對連結，輸入網頁密碼後按「建立加密配對」。也可直接開啟網域，登入後再輸入 8 碼。請勿把管理密鑰當作網頁密碼。
3. 保持頁面開啟以接收提醒、回答問卷及拒絕單次操作。瀏覽器沒有對話頁。登入有效 12 小時。修改密碼會讓所有網頁重新登入，原配對保留。瀏覽器會保存配對憑證，離開共用裝置前先解除配對，再登出。

## 4. 對話和操作範圍

- **對話** 可搜尋已載入的標題、專案或平台，使用空格組合關鍵字。開啟後自動同步，可往上載入更早訊息，右上角能手動重新整理。
- **提醒** 可處理問卷，權限請求只能拒絕本次操作。如要允許，請回 Mac 原程式。Grok Bot 支援任務提醒和可辨識的問卷，原生問卷需先在 Mac 開啟，後續換頁會同步到手機。私人聊天及 Bot 對話未匯入清單。
- **鎖屏收取問卷** 在 Mac 開啟「監聽所有對話」及「啟用遠端同步」並完成配對後，鎖屏期間仍會推送會話紀錄中可讀的問卷。Mac 睡眠或離線期間無法即時推送。
- **鎖屏提交原生問卷** 在 Mac「偏好設定 → 任務膠囊 → 手機遠端膠囊」開啟「Mac 鎖屏時允許提交原生問卷」。預設關閉，僅對目前配對生效。請保持 Mac 喚醒並授予「AI 額度」輔助使用權限。手機按「送出回答」後，Mac 會立即在背景核對並操作原問卷。未開啟時可先選答案，解鎖後再送出。
  - Codex Desktop 請保留單一未最小化的主視窗，讓對話出現在側欄。DeepSeek Harness、Antigravity 需能辨識唯一的原問卷。Grok Bot 需先在解鎖時將原問卷載入膠囊。
  - 若 Mac 或原程式無法提供背景控制項、已有草稿或題目不符，操作會停止。若已開始填寫但無法確認結果，請先在原程式核對，避免重複提交。
- **MCP 與 Hook** 另有「Mac 鎖屏時允許回覆 MCP / Hook 任務」開關，預設關閉。開啟後可直接回覆相容的問卷或拒絕本次操作。兩個鎖屏開關均不授予批准權限，也不限制對話讀取或 CLI 指令。
- **文字指令** 預設關閉。只在信任手機時開啟 Mac 的「允許手機傳送文字指令」。接續現有對話可能修改 Mac 上的檔案。Codex、Claude Code 和 Antigravity 使用對應的 CLI。新版 agy 與桌面版分開存放對話時，桌面版獨有的對話只能查看。
- **DeepSeek Harness** 使用 Mac 上已登入的桌面程式，無須另填 API 金鑰。傳送時請允許「AI 額度」使用輔助使用功能，解鎖 Mac，把同一條 Harness 對話留在前景並保持輸入框空白。選錯對話、已有草稿或無法辨識介面時會停止傳送。變更權限後，可讓手機重新連線更新狀態。

配對後的內容使用 X25519、HKDF-SHA256 及 AES-256-GCM 加密。中繼仍可見裝置名稱、公鑰、配對及連線資訊，並會短暫緩存密文。只使用信任的 HTTPS 中繼。詳見[對話協議與限制](PROTOCOL-chat.md)。

## 5. 常見問題

| 狀況 | 處理方式 |
| --- | --- |
| 無法建立配對碼或儲存密碼 | 核對 HTTPS 網址和管理密鑰。手動輸入者需在下一次操作前重新填入。 |
| 連不上中繼 | App 會自動重連，也可按「立即重連」或「設定 → 重試」。檢查網路、HTTPS 憑證、`/healthz` 和 WebSocket 反向代理。 |
| 等待 Mac 上線 | 喚醒 Mac，確認「AI 額度」正在執行且兩個開關都已開啟。離線時只能查看已載入的內容。 |
| 沒收到提醒 | 在「設定」檢查系統通知、背景執行和「查看通知診斷」，再用 Mac 的「單題」示範測試同步。vivo X300 Pro 可核對[兩處電池設定](#android-app)，回到桌面等兩分鐘後再測一次。若在系統強制停止 App，需重新開啟才會恢復收訊。 |
| 送出後未收到確認 | 先在 Mac 核對任務或重新整理對話。手機不會自動重送文字指令，逾時後原指令仍可能執行。 |
| 已排入 Codex 佇列 | 原對話已由另一個 Codex 程序開啟。等候它接收訊息即可，無需再送一次。若一直未接收，請在 Mac 查看原對話的佇列。 |
| 配對過期、驗證失敗或換手機 | 核對網址。若舊配對仍在，連線時由手機「設定」或 Mac「手機遠端膠囊」按「解除配對」，再產生新碼。手機解除後會清除本機配對及對話快取。關閉遠端同步只會暫停連線。 |

## 從原始碼測試

- **Mac** 安裝 Command Line Tools 後，在專案根目錄執行 `AIQUOTA_VARIANT=dev bash build.sh`，開啟 `build/AI 額度 Dev.app`。Dev 不支援 `--install`，接入助手僅供預覽。Dev 仍會讀取 Mac 的真實對話紀錄。
- **Android** 準備 JDK 17、Gradle 8.11.1、Android SDK 36。在 `Remote/android/` 執行 `gradle testDebugUnitTest assembleDebug`。測試 APK 位於 `app/build/outputs/apk/debug/app-debug.apk`，請使用獨立的測試裝置或模擬器。
