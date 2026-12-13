# AI 額度 1.6.2 · 接入助手驗收

2026 年 12 月 13 日 · 建置 18 · Apple M1 · macOS 26.7.2

## 使用入口

**1.6.5 起**　請在「偏好設定 → 任務膠囊」啟用膠囊。頁首有「接入助手…」和「匯出手動範本…」。[新版設定頁與驗收](AI額度-1.6.5-選單與偏好設定驗收.md)

**1.6.2 驗收時**　在選單列選「AI 額度 → 授權中心」，啟用任務膠囊，按「接入助手…」。確認平台、檔案和適用範圍後按「安裝所選」。要查看來自本機紀錄的提醒，另開啟「監聽所有對話」。範本匯出保留在「更多」，單純匯出不會接入。詳見[使用說明與腳本範例](../Resources/Capsule/CapsuleGuide.md)。

![接入助手原生離屏預覽，使用合成狀態](images/capsule/setup.png)

## 接入與驗證

| 平台 | 驗收方式 | 結果及限制 |
|---|---|---|
| Codex | ChatGPT.app 內的 Codex CLI、實際 app-server、隔離家目錄與本機模擬模型 | 安裝後 mcp get 可讀取命令、參數與 615 秒工具期限。app-server 找到 aq_ask 和 aq_done，直接呼叫前者回傳單選、兩項複選及自訂文字，三項均符合。新增的 Hook 未代為信任，未測正式會話的拒絕。 |
| Claude Code | 合成使用者設定、原生 Hook 格式檢查、合成事件及接收器 | 寫入 AskUserQuestion、Stop 和 PermissionRequest。模擬問卷和拒絕回執通過。本輪未觸發真實 Claude Desktop 問卷。沒有改動帳戶檔或安裝 Claude MCP。 |
| DeepSeek Harness | 內附 dsh 的 web 和 headless 設定合成器、隔離本機模型 | 使用者層 cordis.patch.yml 載入一個 MCP 客戶端。模型請求裡確實包含兩項工具。兩個新會話在不同程序恢復後，各自只保留自己的合成文字。未在正式桌面對話提交。 |
| Antigravity | 本機 agy mcp list、獨立目錄、合成 Stop | 已列為啟用的 stdio 服務，執行檔及參數正確。尚未證明真實桌面每一回合都會發出 Stop。 |
| Grok Bot | 路徑檢查及原生控制項模擬 | 免寫設定，接入助手提供輔助使用與原生問卷入口。本輪未改動 Bot 或傳送訊息。 |

## 正式版與資料保護

- **真實 Mac**　已更新 /Applications/AI 額度.app，驗證簽章、識別碼、執行檔、通道與重啟後偏好。唯讀預檢為四個可安裝平台及 Grok 原生路徑。開啟設定頁不會安裝。未在真實使用者目錄執行接入安裝或復原，未更改任何系統授權。
- **隔離通過**　test.sh 六組通過，含 296 項膠囊檢查，另有接入專項測試。無 --yes 的命令列安裝預覽不寫入。測過不存在的檔案、現有設定、重複安裝、保留其他 Hook 與大整數、復原內容逐位元相符、移動執行檔、拒絕同名衝突和符號連結、阻擋預覽與寫入之間的變更。正式安裝路徑另以臨時家目錄重跑四平台安裝與復原。
- **直接呼叫**　隔離接收器完成 aq_done 回執，aq_ask 三題輸出與 MCP 一致。未知操作拒絕。這些命令使用自己的請求通道，平台代號不會選取或接管該平台的任何工作對話。
- **復原範圍**　只新增必要內容，保留原檔其餘位元組。以每個平台為單位建立復原記錄，記下檔案摘要、增量位置和長度。未保留整份設定。遇到安裝後有其他變更、無法辨識的格式或自訂路徑時，請核對提示並視情況手動合併。系統授權、特殊檔案屬性和用戶端的信任選擇不在復原範圍內。
- **未驗證**　未以自動化控制真實設定按鈕寫入客戶端。介面採繁中、簡中及英文離屏檢查。未重做鎖屏或遠端桌面驗證。沒有使用官方遠端服務或雲端硬碟。

## 格式參考

Codex 的套用位置與信任流程見 [MCP 設定](https://developers.openai.com/codex/mcp/) 和 [Hook 檢閱](https://developers.openai.com/codex/hooks/)。Claude Code 的接入範圍見 [Hook 設定](https://code.claude.com/docs/en/hooks)。DeepSeek 採用本機版本附帶的 [MCP 客戶端格式](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/mcp/mcp-client/README.md)。Antigravity 採用全域 [MCP](https://antigravity.google/docs/mcp) 和 [Hook](https://antigravity.google/docs/hooks/) 設定。Grok 的標準命令可能在雲端執行，見 [Grok Bot 連接器](https://docs.grok.com/grok-bot/mcp)。
