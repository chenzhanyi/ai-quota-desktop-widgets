#!/usr/bin/env bash
# No real private keys, notarization requests, installs or trust changes.
set -euo pipefail
cd "$(dirname "$0")/.."
work="${1:?temporary directory required}/signing"
mkdir -p "$work/home"
export HOME="$work/home"
unset AIQUOTA_SIGN_IDENTITY AIQUOTA_DEVELOPER_ID_SHA1 AIQUOTA_NOTARY_PROFILE AIQUOTA_VARIANT
cp build.sh "$work"
cp -R scripts "$work"

expect_failure() {
  if "$@" >"$work/failure.log" 2>&1; then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
}

expect_failure bash "$work/build.sh" --release
grep -q 'Developer ID Application' "$work/failure.log"
expect_failure bash "$work/build.sh" --check-release
expect_failure bash "$work/build.sh" --release --install
expect_failure bash "$work/build.sh" --release --choose-signing
expect_failure env AIQUOTA_VARIANT=dev bash "$work/build.sh" --release
expect_failure env AIQUOTA_SIGN_IDENTITY=- bash "$work/build.sh" --release
expect_failure bash "$work/build.sh" --releas
[[ ! -e "$work/build" ]]

source scripts/local-signing.sh
source scripts/macos-release.sh
SIGN_PIN="$HOME/Library/Application Support/AIQuota/signing-identity.sha1"
local_pin="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
developer_pin="BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"
function /usr/bin/security() {
  echo "  1) $local_pin \"Local Signer\" (CSSMERR_TP_NOT_TRUSTED)"
  echo "  2) $developer_pin \"Developer ID Application: Example (SAMPLETEAM)\""
}
choose_local_identity <<<1 2>"$work/menu"
[[ "$SIGN_IDENTITY" == "$local_pin" && ! -e "$SIGN_PIN" ]]
remember_local_identity >/dev/null
[[ "$(cat "$SIGN_PIN")" == "$local_pin" && "$(stat -f %Lp "$SIGN_PIN")" == 600 ]]
expect_failure choose_local_identity </dev/null
expect_failure env AIQUOTA_SIGN_IDENTITY=- bash "$work/build.sh"
expect_failure bash "$work/build.sh"
grep -q '找不到已指定' "$work/failure.log"
[[ "$(cat "$SIGN_PIN")" == "$local_pin" && ! -e "$work/build" ]]

RELEASE_WORK="$work"
function /usr/bin/xcrun() {
  echo "$*" >> "$work/requests"
  if [[ "$1 $2" == "${reject_step:-}" ]]; then return 1; fi
  if [[ "$1 $2" == "notarytool submit" ]]; then
    printf '{"id":"sample","status":"%s"}\n' "$response"
    return "$rc_submit"
  fi
}
AIQUOTA_DEVELOPER_ID_SHA1="$local_pin"
expect_failure check_release_credentials
AIQUOTA_DEVELOPER_ID_SHA1="$developer_pin"
expect_failure check_release_credentials
[[ ! -e "$work/requests" ]]
AIQUOTA_NOTARY_PROFILE="Sample Profile"
reject_step="notarytool history" expect_failure check_release_credentials
check_release_credentials >/dev/null
/usr/bin/csreq -r "=$DEVELOPER_ID_REQUIREMENT"
response=Invalid
rc_submit=0
expect_failure notarize_and_staple submit.zip "AI 額度.app"
response=Accepted
rc_submit=1
expect_failure notarize_and_staple submit.zip "AI 額度.app"
if grep -q 'stapler staple' "$work/requests"; then exit 1; fi
rc_submit=0
reject_step="stapler staple" expect_failure notarize_and_staple failed.zip failed.app
if grep -q 'stapler validate failed.app' "$work/requests"; then exit 1; fi
reject_step="stapler validate" expect_failure notarize_and_staple failed.zip failed.app
notarize_and_staple submit.zip "AI 額度.app" >/dev/null
notarize_and_staple sample.dmg sample.dmg >/dev/null
grep -q 'stapler staple AI 額度.app' "$work/requests"
grep -q 'stapler validate sample.dmg' "$work/requests"
echo "   本機簽章選擇、指紋保護、發行條件與模擬公證檢查通過"
