#!/usr/bin/env bash
# 任務膠囊的 Swift 檢查。只用合成資料、臨時目錄與靜音音訊輸出，不連接任何客戶端或真實會話。
# 用法：Tests/Capsule/run-capsule-tests.sh <輸出暫存資料夾> [已建置的 App 路徑]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT_DIR"
OUT_DIR="${1:?需要暫存資料夾}"
APP_PATH="${2:-}"
MOD_CACHE="/tmp/aiquota-swift-module-cache"
mkdir -p "$OUT_DIR" "$MOD_CACHE"
C="Sources/Capsule"
SHARED=(Sources/Models/*.swift Sources/Services/Localization.swift Sources/Services/Formatters.swift Sources/Services/AppIconLoader.swift)

ZSTD_SRC="$ROOT_DIR/ThirdParty/zstd/lib"
ZSTD_LIB="$OUT_DIR/zstd/libzstd.a"
if [[ ! -f "$ZSTD_LIB" ]]; then
  mkdir -p "$OUT_DIR/zstd"
  for unit in common/debug common/entropy_common common/error_private common/fse_decompress common/pool \
              common/threading common/xxhash common/zstd_common decompress/huf_decompress decompress/zstd_ddict \
              decompress/zstd_decompress decompress/zstd_decompress_block; do
    clang -c -O2 -arch arm64 -mmacosx-version-min=14.0 -fvisibility=hidden \
      -DZSTD_DISABLE_ASM=1 -DZSTD_LEGACY_SUPPORT=0 -DXXH_NAMESPACE=ZSTD_ \
      -I"$ZSTD_SRC" -I"$ZSTD_SRC/common" "$ZSTD_SRC/$unit.c" -o "$OUT_DIR/zstd/${unit//\//_}.o"
  done
  libtool -static -o "$ZSTD_LIB" "$OUT_DIR"/zstd/*.o 2>/dev/null
fi

compile() {
  local name="$1"; shift
  CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc -swift-version 5 -parse-as-library \
    -module-cache-path "$MOD_CACHE" -target arm64-apple-macosx14.0 \
    -I "$ROOT_DIR/Sources/Support/CZstd" -Xcc -I"$ZSTD_SRC" -lsqlite3 \
    "${SHARED[@]}" "$@" -o "$OUT_DIR/$name"
}

echo "  -> 膠囊介面、草稿、佇列與離屏繪製"
compile capsule-checks $C/Capsule{Model,Protocol,GrokTasks,NativeAttention,Motion,Panel,Views}.swift Tests/Capsule/IslandChecks.swift
"$OUT_DIR/capsule-checks" "$OUT_DIR"

echo "  -> 動畫：神奇效果、整窗取消、無瀏海 16pt 漸隱"
compile capsule-motion -O $C/Capsule{Model,Protocol,GrokTasks,Motion,Panel,Views}.swift Tests/Capsule/IslandMotionChecks.swift
"$OUT_DIR/capsule-motion"

echo "  -> 顯示器：跟隨滑鼠、固定螢幕、遠端桌面擷取設定"
compile capsule-display $C/Capsule{Model,Protocol,GrokTasks,Motion,Panel,Views}.swift Tests/Capsule/IslandDisplayChecks.swift
if [[ "${AIQUOTA_TEST_ARRIVAL:-0}" == 1 ]]; then
  "$OUT_DIR/capsule-display" --arrival
else
  "$OUT_DIR/capsule-display"
fi

echo "  -> Grok Bot 任務、原生問卷步驟"
compile capsule-grok $C/Capsule{Model,Protocol,GrokTasks,Grok,Motion,Panel,Views}.swift Tests/Capsule/IslandGrokChecks.swift
"$OUT_DIR/capsule-grok"
compile capsule-grok-form $C/Capsule{Model,Protocol,GrokTasks,Grok,GrokForm,Motion,Panel,Views}.swift Tests/Capsule/IslandGrokFormChecks.swift
"$OUT_DIR/capsule-grok-form"

echo "  -> 檔案通知（FSEvents）"
compile capsule-history $C/CapsuleHistorySignals.swift Tests/Capsule/IslandHistoryChecks.swift
"$OUT_DIR/capsule-history"

echo "  -> 遠程對話目錄、分頁讀取與安全指令檢查"
compile capsule-remote-chat Sources/Services/SubprocessRunner.swift -framework CryptoKit -framework Security $C/Capsule{Model,RemoteCrypto,RemoteBridge,RemoteSessions,HarnessChat}.swift Tests/Capsule/RemoteChatChecks.swift "$ZSTD_LIB"
"$OUT_DIR/capsule-remote-chat"

if command -v node >/dev/null && node -e 'process.exit(typeof WebSocket === "function" ? 0 : 1)'; then
  echo "  -> 跨端配對指紋、訊息加密與撤銷"
  compile capsule-remote-e2e -framework CryptoKit -framework Security $C/Capsule{Model,RemoteCrypto,RemoteBridge}.swift Tests/Capsule/CapsuleRemoteE2E.swift
  node Tests/Capsule/run-remote-e2e.mjs "$OUT_DIR/capsule-remote-e2e"
fi

echo "  -> 手機額度、授權與隱私"
compile capsule-remote-quota Sources/Services/UsageAnalytics.swift $C/Capsule{Model,RemoteCrypto,RemoteQuota}.swift Tests/Capsule/RemoteQuotaChecks.swift
"$OUT_DIR/capsule-remote-quota"

if [[ -n "$APP_PATH" ]]; then
  echo "  -> 提示音（封裝的 WAV、去重、優先順序、靜音記錄器）"
  compile capsule-sound $C/Capsule{Sounds,Model}.swift Tests/Capsule/IslandSoundChecks.swift
  "$OUT_DIR/capsule-sound" "$APP_PATH"

  echo "  -> 合併後執行檔端對端：接收器、Hook、MCP、拒絕、過期、重放、鎖"
  compile capsule-e2e -D ISLAND_TESTING $C/Capsule{Model,Protocol,Records,Tail,Transport,Connect,History,Receiver,Config,Motion,Panel,Views,GrokTasks,CodexForm,NativeForm}.swift \
    Tests/Capsule/CapsuleEndToEnd.swift "$ZSTD_LIB"
  "$OUT_DIR/capsule-e2e" "$APP_PATH/Contents/MacOS/AIQuota"
fi
