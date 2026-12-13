# AI 額度 · 遠程任務膠囊（Ubuntu 中繼 ＋ OPPO ColorOS 17 / vivo OriginOS 6 手機端）

零第三方雲端、零知識端對端加密（`X25519` + `HKDF-SHA256` + `AES-256-GCM`），讓你的 Mac 任務膠囊無縫延伸到手機上：完成提醒、五平台問卷作答、權限單次拒絕（永遠只拒不放）。

---

## 一、在你的 Ubuntu 伺服器部署中繼服務端（5 分鐘）

### 方式 A：Docker Compose + Caddy 自動 HTTPS（推薦，需有網域）

```bash
# 1. 上傳或 clone 本倉庫到 Ubuntu 伺服器，進入中繼目錄
cd Remote/server

# 2. 修改 Caddyfile 裡的網域為你的真實網域（DNS A 記錄指向伺服器 IP）
sed -i 's/relay.example.com/你的網域.com/' Caddyfile

# 3. 啟動中繼與自動 HTTPS
docker compose up -d

# 4. 驗證健康檢查
curl https://你的網域.com/healthz
```

### 方式 B：純 Ubuntu 22.04 / 24.04 裸機安裝（`systemd`，零 npm 依賴）

```bash
cd Remote/server
sudo bash install-ubuntu.sh
# 預設監聽 127.0.0.1:8787，在前面掛 Caddy 或 Nginx 反代即可（記得開啟 WebSocket Upgrade）。
```

> 可選安全鎖：在環境變數設定 `AIQUOTA_RELAY_SECRET="一串長隨機密碼"`，即可防止未授權者向你的伺服器建立新配對。

---

## 二、Mac 端配對（AI 額度 `v1.7.0+`）

1. 開啟 **「偏好設定 → 任務膠囊 → 手機遠程膠囊（OPPO / vivo）」**。
2. 開啟 **「啟用自建中繼遠程同步」**，填入你的伺服器網址（例如 `https://relay.yourdomain.com`）。
3. 點擊 **「產生配對 QR Code」**，畫面上會立刻顯示一次性 8 碼配對碼與 QR Code（有效 2 分鐘）。

---

## 三、手機端使用（OPPO ColorOS 17 / vivo OriginOS 6）

### 方式 1：原生 Android App（支援流體雲／原子島＋頂部挖孔懸浮膠囊）
- 程式碼位於 `Remote/android/`，推送至 GitHub 後 **GitHub Actions（`Build Android Remote APK`）** 會自動編譯並產出 `AIQuota-Remote-android.apk`，直接下載安裝到你的 OPPO / vivo 手機即可（無須本機裝 Android Studio）。
- **首次打開建議權限**：
  1. 允許通知（Android 16/17 自動啟用 `Notification.ProgressStyle` 原生即時更新，直接進入 **OPPO ColorOS 17 流體雲** 與 **vivo OriginOS 6 原子島**）。
  2. 點頁底「開啟懸浮膠囊」授予懸浮窗，獲得與 Mac 1:1 相同的頂部挖孔黑色膠囊動效。
  3. 點「允許後台保活」並在系統電池設定允許後台高耗電／自啟動，確保息屏長連線不斷線。
- 點擊「掃描 Mac 配對 QR Code」掃一下 Mac 畫面，立刻完成端對端加密配對！

### 方式 2：免安裝手機網頁端（立即可測）
- 直接用手機瀏覽器打開 Mac 產生的配對連結（`https://你的網域.com/app?code=...`），即可在瀏覽器內使用同樣的 `X25519 + AES-256-GCM` 端對端加密問卷介面。
