# 在自己的 Mac 建置 AI 額度

**v1.8.4 只提供 Mac 原始碼。** 壓縮檔裡沒有可直接執行的 App 或 DMG。你可以使用 Mac 上的編譯工具建置，不需要付費的 Apple 開發者帳號。若希望直接下載經 Apple 公證的 App，請等後續發行版。遇到安全警告時請停止，不要停用 Gatekeeper 或移除隔離標記。

## 第一次安裝

1. 使用 Apple Silicon Mac，macOS 14 以上。若尚未安裝 Apple Command Line Tools，在「終端機」執行 `xcode-select --install`，完成後再繼續。
2. 在 [v1.8.4 發行頁](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/tag/v1.8.4) 下載 `AIQuota-v1.8.4-macOS-source.zip` 和 `SHA256SUMS-v1.8.4.txt`。如果兩個檔案都在「下載項目」，可用以下指令核對，結果應顯示 `OK`。校驗碼只能檢查檔案是否一致，請先確認下載來源可信。

   ```bash
   cd ~/Downloads
   grep -F '  AIQuota-v1.8.4-macOS-source.zip' SHA256SUMS-v1.8.4.txt | shasum -a 256 -c -
   ```

3. 在 Finder 解壓縮。進入原始碼資料夾，確認信任其中的程式和建置腳本後再執行。

   ```bash
   cd ~/Downloads/AIQuota-v1.8.4-macOS-source
   bash build.sh
   ```

4. 編譯可能需要幾分鐘。看到「本機編譯完成」後，執行 `open build`。先從選單列結束舊版，將 `AI 額度.app` 拖到「應用程式」，再從那裡開啟。若系統要求重新確認輔助使用或鑰匙圈權限，請核對 App 路徑與要求存取的項目，只授權需要的功能。

**從舊版 DMG 或 App ZIP 換過來**　第一次請照上面步驟手動替換。舊版可能綁定打包者的本機憑證，內建更新與 `--install` 會拒絕不同簽章。可先在其他位置保留舊 App 作為備份。無須清除偏好設定、配對資料或鑰匙圈。

## 選用自己的簽章憑證

一般使用者執行 `bash build.sh` 即可。沒有指定憑證時會使用臨時簽章，每次重新編譯後，macOS 可能要求再次授權。本機簽章僅供自己使用，無法驗證原始碼的發佈者，也不代表 Apple 已公證。

若鑰匙圈已有自己管理的程式碼簽章憑證和對應私鑰，可在第 3 步改用以下指令。沒有可用憑證時，請用上面的普通建置指令。

```bash
bash build.sh --choose-signing
```

- 選擇認得的身分編號。通過簽章驗證後，腳本才把公開指紋寫入 `~/Library/Application Support/AIQuota/signing-identity.sha1`。不匯出私鑰，不變更系統信任，也不需要將憑證傳給其他人。
- 往後直接執行 `bash build.sh` 或使用「偏好設定 → 版本更新」。若既有指紋與憑證不符或憑證已遺失，建置會停止。先檢查登入鑰匙圈。若確定要換證，先備份原指紋檔並移到別處，再重新選擇及手動安裝。
- 原始碼版的內建更新只接受 `https://github.com/擁有者/倉庫`，並比對 `main`。使用臨時簽章或自訂倉庫時，程式會在執行 `build.sh` 前顯示來源及提交編號。請先確認可信再繼續。若只想使用已標記的版本，請從發行頁下載對應原始碼自行建置。

## Build on your Mac

The v1.8.4 Mac download contains source code only. On an Apple Silicon Mac running macOS 14 or later, install Apple Command Line Tools with `xcode-select --install` if needed. Download the Mac source ZIP and checksum file from the [release page](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/tag/v1.8.4). In Downloads, run `grep -F '  AIQuota-v1.8.4-macOS-source.zip' SHA256SUMS-v1.8.4.txt | shasum -a 256 -c -` and check for `OK`.

Unzip the archive, review the source and run `bash build.sh` in its folder. No paid developer account is needed. If you already have a code signing identity in Keychain, you can instead run `bash build.sh --choose-signing` once. The script saves only the public fingerprint for later builds. Your private key stays in Keychain.

Quit the previous version, then drag `build/AI 額度.app` into Applications. Do this manually the first time you switch from an older prebuilt app because the signing identity changes. Review any new permission prompts. Local builds are for your own use and have no Apple notarization ticket. Leave Gatekeeper enabled. Source updates run the selected repository’s build script, so only use code you trust.

## 維護者的公開發行流程

只有製作供其他人下載的 Mac 安裝檔時才需要以下設定。[加入 Apple Developer Program](https://developer.apple.com/programs/enroll/) 後，依照 [Apple 的憑證申請說明](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) 取得 **Developer ID Application**，在建置機的鑰匙圈確認有對應私鑰。

在終端機執行以下指令。第一行會列出有效的程式碼簽章身分。第二行會互動式設定 Apple 公證認證，依提示在本機輸入，請勿把密碼或私鑰寫入腳本、版本庫或聊天。

```bash
security find-identity -v -p codesigning
xcrun notarytool store-credentials AIQuota-Notary
```

把下方指紋換成第一行列出的 Developer ID Application 的 40 位十六進位值。先執行預檢。預檢會連線核對公證服務的存取權，不上傳 App。

```bash
export AIQUOTA_DEVELOPER_ID_SHA1="填入公開指紋"
export AIQUOTA_NOTARY_PROFILE="AIQuota-Notary"
bash build.sh --check-release
```

確認要提交 Apple 公證時，從要發行的版本執行 `bash build.sh --release`。公開建置與本機指紋設定各自獨立，不能搭配 `--install`、`--choose-signing`、`AIQUOTA_SIGN_IDENTITY` 或 Dev 版。腳本不會自行上傳 GitHub。

1. 以指定的 Developer ID Application 簽署 App，啟用 Hardened Runtime 與安全時間戳，核對 Apple 憑證鏈、用途、指紋和 Bundle ID。[Apple 公證要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)
2. 透過暫存 ZIP 提交 App，確認 Apple 回傳 `Accepted`，附加並驗證公證票證。再將 App 封裝成下載用 ZIP，重新解壓驗證。ZIP 本身無法附加票證。[Apple 公證流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
3. 將同一份 App 封裝成唯讀 DMG，使用獨立識別碼簽署映像，再次提交公證並附加票證。檢查 DMG、掛載後的 App 及 ZIP 內的 App，通過後才將檔案與 SHA-256 校驗碼放入 `build/releases/v版本號/`。[Apple 封裝指南](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)
4. 檢視兩次公證的紀錄與警告，在另一台 Mac 實測下載與離線首次啟動，再發佈。發行版只檢查 GitHub Releases 的 Mac 安裝檔，使用者自行下載更新。

若只發原始碼，在 Git 專案根目錄執行 `bash scripts/package-macos-source.sh`。腳本只讀取目前的 Git 提交，將 Mac 原始碼和校驗碼放入 `build/source/v版本號/`。發行前請從解壓後的資料夾重新建置並執行 `bash test.sh`。
