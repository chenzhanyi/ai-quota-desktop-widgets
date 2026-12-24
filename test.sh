#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

OUT_DIR="$(mktemp -d "/tmp/aiquota-tests.XXXXXX")"
MOD_CACHE="$OUT_DIR/module-cache"
export AIQUOTA_TEST_MODULE_CACHE="$MOD_CACHE"
mkdir -p "$MOD_CACHE" "$OUT_DIR"
trap 'rm -rf "$OUT_DIR"' EXIT
mkdir -p "$OUT_DIR/home"
export CFFIXED_USER_HOME="$OUT_DIR/home" DSH_HOME="$OUT_DIR/home/.dsh" GROKBOT_PERSISTENCE_DIR="$OUT_DIR/home/grok"

echo "==> [1/6] Shell 語法檢查 (build.sh & test.sh)..."
bash -n "$ROOT_DIR/build.sh"
bash -n "$ROOT_DIR/test.sh"
for script in scripts/*.sh; do bash -n "$script"; done
bash Tests/MacSigningTests.sh "$OUT_DIR"
bash -n "$ROOT_DIR/Tests/Capsule/run-capsule-tests.sh"

echo "==> [2/6] ClaudeReadyTests..."
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc \
  -parse-as-library \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.0 \
  -framework Network \
  Sources/Models/*.swift \
  Sources/Services/ClaudeReadyService.swift \
  Sources/Services/SubprocessRunner.swift \
  Sources/Services/Formatters.swift \
  Sources/Services/Localization.swift \
  Tests/ClaudeReadyTests.swift \
  -o "$OUT_DIR/check-claudeready"
"$OUT_DIR/check-claudeready"

echo "==> [3/6] GrokBotScannerTests..."
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc \
  -parse-as-library \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.0 \
  Sources/Models/*.swift \
  Sources/Services/GrokBotScanner.swift \
  Sources/Services/Formatters.swift \
  Sources/Services/Localization.swift \
  Tests/GrokBotScannerTests.swift \
  -o "$OUT_DIR/check-grokbot"
"$OUT_DIR/check-grokbot"

echo "==> [4/6] DeepSeekHarnessScannerTests..."
bash "$ROOT_DIR/scripts/build-zstd.sh" "$OUT_DIR/capsule/zstd"
ZSTD_FLAGS=(-I "$ROOT_DIR/Sources/Support/CZstd" -Xcc -I"$ROOT_DIR/ThirdParty/zstd/lib" "$OUT_DIR/capsule/zstd/libzstd.a")
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc \
  -parse-as-library \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.0 \
  -lsqlite3 "${ZSTD_FLAGS[@]}" \
  Sources/Models/*.swift \
  Sources/Services/DeepSeekHarnessScanner.swift \
  Sources/Services/GrokBotScanner.swift \
  Sources/Services/IncrementalJSONLog.swift \
  Sources/Services/LocalLogScanner.swift \
  Sources/Services/Formatters.swift \
  Sources/Services/Localization.swift \
  Tests/DeepSeekHarnessScannerTests.swift \
  -o "$OUT_DIR/check-harness"
"$OUT_DIR/check-harness"

echo "==> [5/6] CodeReviewRegressionTests..."
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc \
  -swift-version 5 -strict-concurrency=complete -warnings-as-errors \
  -parse-as-library \
  -import-objc-header "$ROOT_DIR/Sources/Support/KeychainInteraction.h" \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework Network \
  -framework Security \
  -lsqlite3 "${ZSTD_FLAGS[@]}" \
  Sources/Models/*.swift \
  Sources/Services/*.swift \
  Sources/Views/*.swift \
  Sources/Windows/*.swift \
  Tests/AuditRepairTests.swift \
  Tests/CodeReviewRegressionTests.swift \
  -o "$OUT_DIR/check-regressions"
"$OUT_DIR/check-regressions"

swiftc -parse-as-library -swift-version 5 -strict-concurrency=complete -warnings-as-errors \
  -module-cache-path "$MOD_CACHE" -target arm64-apple-macosx14.0 \
  Sources/Models/{AppVariant,CapsuleSetupModels}.swift \
  Sources/Services/{CapsuleSetup,CapsuleConfigPatch}.swift Tests/CapsuleSetupTests.swift \
  -o "$OUT_DIR/check-setup"
"$OUT_DIR/check-setup"

echo "==> [6/6] 任務膠囊（介面、動畫、Grok、檔案通知、提示音與合併後執行檔端對端）..."
# 指定 AIQUOTA_TEST_APP 可對已建置的 App 執行提示音與端對端檢查；未指定時自動找 build 內的 App。
TEST_APP="${AIQUOTA_TEST_APP:-}"
if [[ -z "$TEST_APP" ]]; then
  target="AI 額度"
  if [[ "${AIQUOTA_VARIANT:-}" == "dev" ]]; then target="AI 額度 Dev"; fi
  TEST_APP="$ROOT_DIR/build/$target.app"
  if [[ ! -x "$TEST_APP/Contents/MacOS/AIQuota" || ! -d "$TEST_APP/Contents/Resources/Capsule" ]]; then
    bash "$ROOT_DIR/build.sh"
  fi
fi
if [[ ! -x "$TEST_APP/Contents/MacOS/AIQuota" || ! -d "$TEST_APP/Contents/Resources/Capsule" ]]; then
  echo "❌ 找不到指定版本的 App。請先執行 ./build.sh 或設定 AIQUOTA_TEST_APP。" >&2
  exit 1
fi
echo "   測試 App $TEST_APP"
if ! "$ROOT_DIR/Tests/Capsule/run-capsule-tests.sh" "$OUT_DIR/capsule" "$TEST_APP" > "$OUT_DIR/capsule.log" 2>&1; then
  cat "$OUT_DIR/capsule.log"
  echo "❌ 任務膠囊檢查失敗" >&2
  exit 1
fi
grep -vE "^PASS |^gap " "$OUT_DIR/capsule.log" || true
echo "   任務膠囊檢查通過 $(grep -c '^PASS ' "$OUT_DIR/capsule.log") 項"

echo "✅ 全部 6 項測試檢查皆通過！"
