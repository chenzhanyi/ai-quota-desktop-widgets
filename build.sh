#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="AI 額度"
EXEC_NAME="AIQuota"
BUNDLE_ID="com.local.aiquota"
APP_VERSION="1.8.4"
BUILD_NUMBER=30
# AIQUOTA_VARIANT=dev 產生可與正式版並存的開發驗收版：獨立 Bundle ID、設定資料夾與任務膠囊通道，
# 不執行線上更新，也不支援 --install（避免替換 /Applications 內使用中的正式版）。
VARIANT="${AIQUOTA_VARIANT:-}"
if [[ "$VARIANT" == "dev" ]]; then
  APP_NAME="AI 額度 Dev"
  BUNDLE_ID="com.local.aiquota.dev"
elif [[ -n "$VARIANT" ]]; then
  echo "❌ 未知的 AIQUOTA_VARIANT：${VARIANT}（僅支援 dev）" >&2
  exit 1
fi
DEFAULT_REPO_URL="https://github.com/chenzhanyi/ai-quota-desktop-widgets.git"
GIT_SHA_FULL=""
if [[ -e "$ROOT_DIR/.git" ]]; then
  GIT_SHA_FULL="$(git -C "$ROOT_DIR" rev-parse HEAD 2>/dev/null || true)"
elif [[ -f "$ROOT_DIR/SOURCE_REVISION" ]]; then
  GIT_SHA_FULL="$(cat "$ROOT_DIR/SOURCE_REVISION")"
  [[ "$GIT_SHA_FULL" =~ ^[[:xdigit:]]{40}$ ]] || { echo "無效的 SOURCE_REVISION" >&2; exit 1; }
fi
BUILD_DIR="$ROOT_DIR/build"

INSTALL=0
CHOOSE_SIGNING=0
RELEASE_MODE=""
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --choose-signing) CHOOSE_SIGNING=1 ;;
    --release|--check-release) RELEASE_MODE="$arg" ;;
    *) echo "用法：bash build.sh [--choose-signing] [--install] | --check-release | --release" >&2; exit 2 ;;
  esac
done
if [[ "$VARIANT" == dev && ( "$INSTALL" == 1 || "$CHOOSE_SIGNING" == 1 || -n "$RELEASE_MODE" ) ]]; then
  echo "❌ 開發驗收版僅供本機測試，請直接開啟 build 內的 App。" >&2
  exit 1
fi

RELEASE_WORK=""
ZSTD_OBJ=""
INSTALL_DIR=""
cleanup_build() {
  if [[ -n "$INSTALL_DIR" ]]; then
    rm -rf "$INSTALL_DIR/staged.app"
    rmdir "$INSTALL_DIR" 2>/dev/null || true
  fi
  if [[ -n "$ZSTD_OBJ" ]]; then rm -rf "$ZSTD_OBJ"; fi
  if [[ -n "$RELEASE_WORK" ]]; then rm -rf "$RELEASE_WORK"; fi
}
trap cleanup_build EXIT

# Optional per-Mac certificate pin. The private key never leaves the user's
# Keychain. A missing identity must fail a pinned build, never fall back to ad hoc.
SIGN_IDENTITY="${AIQUOTA_SIGN_IDENTITY:--}"
SIGN_PIN="$HOME/Library/Application Support/AIQuota/signing-identity.sha1"
VERIFY_SIGNING=()
if [[ -n "$RELEASE_MODE" ]]; then
  if [[ "$#" -ne 1 || -n "${AIQUOTA_SIGN_IDENTITY:-}" ]]; then
    echo "❌ 發行建置不能混用本機簽章、安裝或其他選項。" >&2
    exit 2
  fi
  source "$ROOT_DIR/scripts/macos-release.sh"
  check_release_credentials
  if [[ "$RELEASE_MODE" == --check-release ]]; then exit 0; fi
  VARIANT="distribution"
  mkdir -p "$BUILD_DIR/releases"
  RELEASE_DEST="$BUILD_DIR/releases/v$APP_VERSION"
  if [[ -e "$RELEASE_DEST" || -L "$RELEASE_DEST" ]]; then
    echo "❌ 已有發行目錄，請先核對並移走舊檔：$RELEASE_DEST" >&2
    exit 1
  fi
  RELEASE_WORK="$(mktemp -d "$BUILD_DIR/.release.XXXXXX")"
  BUILD_DIR="$RELEASE_WORK"
  SIGN_IDENTITY="$AIQUOTA_DEVELOPER_ID_SHA1"
  VERIFY_SIGNING+=("-R=identifier \"$BUNDLE_ID\" and $DEVELOPER_ID_REQUIREMENT")
elif [[ "$CHOOSE_SIGNING" == 1 ]]; then
  source "$ROOT_DIR/scripts/local-signing.sh"
  choose_local_identity
  VERIFY_SIGNING+=("-R=identifier \"$BUNDLE_ID\" and certificate leaf = H\"$SIGN_IDENTITY\"")
elif [[ "$VARIANT" != dev && ( -e "$SIGN_PIN" || -L "$SIGN_PIN" ) ]]; then
  if [[ ! -f "$SIGN_PIN" || -L "$SIGN_PIN" || ! -O "$SIGN_PIN" ]]; then
    echo "❌ 請檢查 AI 額度的本機簽章設定檔與擁有者。" >&2
    exit 1
  fi
  PIN="$(cat "$SIGN_PIN")"
  if [[ ! "$PIN" =~ ^[[:xdigit:]]{40}$ || ( -n "${AIQUOTA_SIGN_IDENTITY:-}" && "$PIN" != "$AIQUOTA_SIGN_IDENTITY" ) ]]; then
    echo "❌ 本機簽章設定無效或與指定身分不符，已停止建置。" >&2
    exit 1
  fi
  if ! /usr/bin/security find-identity -p codesigning | /usr/bin/awk -v pin="$PIN" \
        'toupper($2)==toupper(pin) {found=1} END {exit !found}'; then
    echo "❌ 找不到已指定的程式碼簽章身分。請檢查登入鑰匙圈，已停止建置。" >&2
    exit 1
  fi
  SIGN_IDENTITY="$PIN"
  VERIFY_SIGNING+=("-R=identifier \"$BUNDLE_ID\" and certificate leaf = H\"$PIN\"")
fi

APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"

# On a direct installation preserve any existing certificate requirement even
# if the user removed the pin file. A first transition from ad hoc is allowed.
if [[ "$INSTALL" -eq 1 && -d "/Applications/$APP_NAME.app" ]]; then
  EXISTING_REQ="$(/usr/bin/codesign -d -r- "/Applications/$APP_NAME.app" 2>&1 | /usr/bin/sed -n 's/^designated => //p')"
  if [[ -n "$EXISTING_REQ" && "$EXISTING_REQ" != cdhash\ * ]]; then
    VERIFY_SIGNING+=("-R=$EXISTING_REQ")
  fi
fi

verify_bundle() {
  /usr/bin/codesign --verify --deep --strict "$1" || return 1
  local requirement
  for requirement in ${VERIFY_SIGNING[@]+"${VERIFY_SIGNING[@]}"}; do
    /usr/bin/codesign --verify --strict "$requirement" "$1" || return 1
  done
}

echo "==> 清理並建立 App Bundle 結構..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "==> 收集 Swift 原始檔..."
SWIFT_FILES=()
while IFS= read -r file; do
  SWIFT_FILES+=("$file")
done < <(find "$ROOT_DIR/Sources" -name '*.swift' | sort)

MOD_CACHE="/tmp/aiquota-swift-module-cache"
if [[ -n "$RELEASE_WORK" ]]; then MOD_CACHE="$RELEASE_WORK/module-cache"; fi
mkdir -p "$MOD_CACHE"

echo "==> 編譯內附 Zstandard 1.5.7 解碼器（僅解壓功能，BSD 授權）..."
ZSTD_SRC="$ROOT_DIR/ThirdParty/zstd/lib"
ZSTD_OBJ="$(mktemp -d "${TMPDIR:-/tmp}/aiquota-zstd.XXXXXX")"
for unit in common/debug common/entropy_common common/error_private common/fse_decompress common/pool \
            common/threading common/xxhash common/zstd_common decompress/huf_decompress decompress/zstd_ddict \
            decompress/zstd_decompress decompress/zstd_decompress_block; do
  clang -c -O2 -arch arm64 -mmacosx-version-min=14.0 -fvisibility=hidden \
    -DZSTD_DISABLE_ASM=1 -DZSTD_LEGACY_SUPPORT=0 -DXXH_NAMESPACE=ZSTD_ \
    -I"$ZSTD_SRC" -I"$ZSTD_SRC/common" "$ZSTD_SRC/$unit.c" -o "$ZSTD_OBJ/${unit//\//_}.o"
done
libtool -static -o "$ZSTD_OBJ/libzstd.a" "$ZSTD_OBJ"/*.o 2>/dev/null

echo "==> 使用系統 Swift 編譯 (${#SWIFT_FILES[@]} 個檔案)..."
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swiftc \
  -O \
  -parse-as-library \
  -import-objc-header "$ROOT_DIR/Sources/Support/KeychainInteraction.h" \
  -I "$ROOT_DIR/Sources/Support/CZstd" \
  -Xcc -I"$ZSTD_SRC" \
  -module-cache-path "$MOD_CACHE" \
  -target arm64-apple-macosx14.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework CryptoKit \
  -framework Network \
  -framework Security \
  -lsqlite3 \
  "${SWIFT_FILES[@]}" \
  "$ZSTD_OBJ/libzstd.a" \
  -o "$MACOS_DIR/$EXEC_NAME"

echo "==> 複製任務膠囊資源（提示音、使用說明、第三方授權）..."
mkdir -p "$RES_DIR/Capsule"
cp "$ROOT_DIR"/Resources/Capsule/*.wav "$ROOT_DIR/Resources/Capsule/CapsuleGuide.md" "$RES_DIR/Capsule/"
cp "$ROOT_DIR/ThirdParty/zstd/LICENSE" "$RES_DIR/Capsule/Zstandard-LICENSE.txt"

echo "==> 生成 Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_TW</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXEC_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>GitCommitSHA</key>
    <string>${GIT_SHA_FULL}</string>
    <key>GitRepoURL</key>
    <string>${DEFAULT_REPO_URL}</string>
    <key>AIQuotaVariant</key>
    <string>${VARIANT}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "==> 產生應用程式圖示 (AppIcon.icns)..."
CLANG_MODULE_CACHE_PATH="$MOD_CACHE" swift -module-cache-path "$MOD_CACHE" - "$RES_DIR/AppIcon.icns" <<'SWIFT_ICON'
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outFile = CommandLine.arguments[1]
let entries: [(String, Int)] = [
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic13", 256),
    ("ic09", 512),
    ("ic14", 512),
    ("ic10", 1024),
]

let cs = CGColorSpaceCreateDeviceRGB()

func renderPNG(px: Int) -> Data {
    let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let w = CGFloat(px)
    let inset = w * 0.08
    let card = CGRect(x: inset, y: inset, width: w - inset * 2, height: w - inset * 2)
    let radius = w * 0.22

    let bgPath = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.setFillColor(red: 0.086, green: 0.086, blue: 0.102, alpha: 1.0)
    ctx.addPath(bgPath)
    ctx.fillPath()

    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.14)
    ctx.setLineWidth(max(1, w * 0.015))
    ctx.addPath(bgPath)
    ctx.strokePath()

    let colors: [(CGFloat, CGFloat, CGFloat)] = [
        (0.259, 0.522, 0.957),
        (0.851, 0.467, 0.341),
        (0.063, 0.639, 0.498),
        (0.024, 0.714, 0.831),
    ]
    let ratios: [CGFloat] = [0.76, 0.58, 0.88, 0.44]
    let padX = card.minX + card.width * 0.15
    let fullW = card.width * 0.70
    let barH = card.height * 0.095
    let gap = card.height * 0.085
    let startY = card.maxY - card.height * 0.27

    for i in 0..<4 {
        let y = startY - CGFloat(i) * (barH + gap)
        let r = barH / 2
        let trackPath = CGPath(roundedRect: CGRect(x: padX, y: y, width: fullW, height: barH), cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.10)
        ctx.addPath(trackPath)
        ctx.fillPath()

        let fillPath = CGPath(roundedRect: CGRect(x: padX, y: y, width: fullW * ratios[i], height: barH), cornerWidth: r, cornerHeight: r, transform: nil)
        let c = colors[i]
        ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1.0)
        ctx.addPath(fillPath)
        ctx.fillPath()
    }

    let cgImg = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImg, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

var body = Data()
var pngCache: [Int: Data] = [:]
for (tag, px) in entries {
    let png = pngCache[px] ?? renderPNG(px: px)
    pngCache[px] = png
    body.append(tag.data(using: .ascii)!)
    var len = UInt32(8 + png.count).bigEndian
    body.append(Data(bytes: &len, count: 4))
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)
try! icns.write(to: URL(fileURLWithPath: outFile))
SWIFT_ICON

echo "==> 簽章與驗證..."
if [[ "$RELEASE_MODE" == --release ]]; then
  /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$APP_BUNDLE"
else
  /usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi
if ! verify_bundle "$APP_BUNDLE"; then
  echo "❌ App 簽章或身分不符，已停止。若從舊安裝檔轉為自行建置，請參閱 Mac 簽章指南。" >&2
  exit 1
fi

if [[ "$RELEASE_MODE" == --release ]]; then
  package_macos_release
  exit 0
fi
if [[ "$CHOOSE_SIGNING" == 1 ]]; then remember_local_identity; fi
echo "✅ 本機編譯完成（未經 Apple 公證，僅供自用）：$APP_BUNDLE"

if [[ "$INSTALL" -eq 1 ]]; then
  TARGET="/Applications/${APP_NAME}.app"
  INSTALL_DIR="$(mktemp -d /Applications/.aiquota.XXXXXXXX)"
  STAGING="$INSTALL_DIR/staged.app"
  BACKUP="$INSTALL_DIR/previous.app"
  echo "==> 安全暫存並安裝至 $TARGET ..."
  if ! cp -R "$APP_BUNDLE" "$STAGING"; then
    rm -rf "$STAGING"
    echo "❌ 複製新版至暫存目錄失敗，已保留現有版本：$TARGET" >&2
    exit 1
  fi
  if [[ ! -x "$STAGING/Contents/MacOS/$EXEC_NAME" ]] || ! verify_bundle "$STAGING" >/dev/null 2>&1; then
    rm -rf "$STAGING"
    echo "❌ 新版執行檔或簽章驗證失敗，已保留現有版本：$TARGET" >&2
    exit 1
  fi
  # The menu application, Dev, Hook and MCP clients share an executable name.
  # Ask only the running GUI at the exact installation path to quit gracefully.
  EXITED=0
  if /usr/bin/swift - "$TARGET" "$BUNDLE_ID" <<'SWIFT_QUIT'
import AppKit
let expected = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath().path
let candidates = NSRunningApplication.runningApplications(withBundleIdentifier:CommandLine.arguments[2]).filter {
    $0.activationPolicy != .prohibited && $0.bundleURL?.resolvingSymlinksInPath().path == expected
}
guard candidates.count <= 1 else { exit(1) }
if let app = candidates.first {
    guard app.terminate() || app.isTerminated else { exit(1) }
    let end = Date().addingTimeInterval(6)
    while !app.isTerminated && Date() < end { RunLoop.main.run(until:Date().addingTimeInterval(0.1)) }
    guard app.isTerminated else { exit(1) }
}
SWIFT_QUIT
  then
    EXITED=1
  fi
  if [[ "$EXITED" -ne 1 ]]; then
    rm -rf "$STAGING"
    echo "❌ 等待舊版程序結束逾時，已中止安裝並保留現有版本：$TARGET" >&2
    exit 1
  fi
  # LaunchServices can still refer to the exited process immediately after the swap (-600).
  launch_replacement() {
    /usr/bin/open "$TARGET" || /usr/bin/open -n "$TARGET"
  }
  if [[ -d "$TARGET" ]]; then
    mv "$TARGET" "$BACKUP"
  fi
  if ! verify_bundle "$STAGING" || ! mv "$STAGING" "$TARGET"; then
    echo "❌ 替換失敗，正在回復舊版..." >&2
    rm -rf "$STAGING"
    [[ -d "$BACKUP" ]] && mv "$BACKUP" "$TARGET"
    [[ -d "$TARGET" ]] && launch_replacement >/dev/null 2>&1 || true
    exit 1
  fi
  echo "==> 重新啟動「${APP_NAME}」..."
  if ! launch_replacement; then
    echo "❌ 新版啟動失敗，正在自動回復舊版..." >&2
    rm -rf "$TARGET"
    [[ -d "$BACKUP" ]] && mv "$BACKUP" "$TARGET" && launch_replacement >/dev/null 2>&1 || true
    exit 1
  fi
  rm -rf "$BACKUP"
  echo "✅ 已安裝並啟動：$TARGET"
fi
