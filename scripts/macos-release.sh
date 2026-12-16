# Sourced by build.sh --check-release / --release. All intermediate files
# stay in the private staging directory until both downloads pass validation.

check_release_credentials() {
  local fingerprint="${AIQUOTA_DEVELOPER_ID_SHA1:-}"
  if [[ ! "$fingerprint" =~ ^[[:xdigit:]]{40}$ ]] ||
     ! /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk -v pin="$fingerprint" '
       toupper($2) == toupper(pin) && /"Developer ID Application: / { found=1 }
       END { exit !found }'; then
    echo "找不到有效的 Developer ID Application 簽章身分。請設定 AIQUOTA_DEVELOPER_ID_SHA1，詳見 Mac 簽章指南。" >&2
    return 1
  fi
  # Apple TN3127. Check the actual signature as well as the Keychain listing.
  DEVELOPER_ID_REQUIREMENT="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf = H\"$fingerprint\""
  if [[ -z "${AIQUOTA_NOTARY_PROFILE:-}" ]]; then
    echo "請以 AIQUOTA_NOTARY_PROFILE 指定 notarytool 的鑰匙圈設定名稱。" >&2
    return 1
  fi
  /usr/bin/xcrun --find stapler >/dev/null || return 1
  /usr/bin/xcrun notarytool history --keychain-profile "$AIQUOTA_NOTARY_PROFILE" >/dev/null || return 1
  echo "已確認 Developer ID Application 身分與 Apple 公證服務連線。"
}

notarize_and_staple() {
  local archive="$1" target="$2" result="$RELEASE_WORK/submission.plist"
  local id status rc=0
  echo "==> 提交 Apple 公證：$(basename "$archive")"
  /usr/bin/xcrun notarytool submit "$archive" --keychain-profile "$AIQUOTA_NOTARY_PROFILE" \
    --wait --output-format plist >"$result" || rc=$?
  id="$(/usr/bin/plutil -extract id raw -o - "$result")" || {
    echo "無法取得 Apple 公證提交編號，已停止發行。" >&2
    return 1
  }
  echo "Apple 公證提交編號 $id"
  /usr/bin/xcrun notarytool log "$id" --keychain-profile "$AIQUOTA_NOTARY_PROFILE" || return 1
  status="$(/usr/bin/plutil -extract status raw -o - "$result")" || return 1
  if [[ "$rc" -ne 0 || "$status" != Accepted ]]; then
    echo "Apple 公證未通過（${status}），已停止發行。" >&2
    return 1
  fi
  /usr/bin/xcrun stapler staple "$target" || return 1
  /usr/bin/xcrun stapler validate "$target"
}

verify_packaged_app() {
  verify_bundle "$1"
  /usr/bin/cmp "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME" "$1/Contents/MacOS/$EXEC_NAME"
  /usr/bin/xcrun stapler validate "$1"
  /usr/bin/syspolicy_check distribution "$1"
}

package_macos_release() {
  local output="$RELEASE_WORK/output" image_root="$RELEASE_WORK/image"
  local name="AIQuota-v$APP_VERSION-macOS-arm64"
  local dmg="$output/$name.dmg" zip="$output/$name.zip"
  local dmg_id="$BUNDLE_ID.dmg"
  mkdir "$output" "$image_root"

  # A ZIP cannot itself be stapled. Submit a temporary archive, staple the
  # app, then create both downloads from that same stapled bundle.
  /usr/bin/ditto -c -k --keepParent "$APP_BUNDLE" "$RELEASE_WORK/submit.zip"
  notarize_and_staple "$RELEASE_WORK/submit.zip" "$APP_BUNDLE"
  /usr/bin/ditto -c -k --keepParent "$APP_BUNDLE" "$zip"
  /usr/bin/ditto -x -k "$zip" "$RELEASE_WORK/unpacked"
  verify_packaged_app "$RELEASE_WORK/unpacked/$APP_NAME.app"

  /usr/bin/ditto "$APP_BUNDLE" "$image_root/$APP_NAME.app"
  /bin/ln -s /Applications "$image_root/Applications"
  /usr/bin/hdiutil create -quiet -volname "$APP_NAME" -fs HFS+ -format UDZO -srcfolder "$image_root" "$dmg"
  /usr/bin/codesign --sign "$SIGN_IDENTITY" --timestamp --identifier "$dmg_id" "$dmg"
  local requirement="-R=identifier \"$dmg_id\" and $DEVELOPER_ID_REQUIREMENT"
  /usr/bin/codesign --verify --strict "$requirement" "$dmg"
  notarize_and_staple "$dmg" "$dmg"
  /usr/bin/codesign --verify --strict "$requirement" "$dmg"
  /usr/bin/hdiutil verify -quiet "$dmg"
  /usr/sbin/spctl --assess --type open --context context:primary-signature --verbose "$dmg"
  (
    mountpoint="$RELEASE_WORK/mounted"
    /usr/bin/hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mountpoint" "$dmg"
    trap '/usr/bin/hdiutil detach -quiet "$mountpoint"' EXIT
    verify_packaged_app "$mountpoint/$APP_NAME.app"
  )

  (cd "$output" && /usr/bin/shasum -a 256 "$name.dmg" "$name.zip" >"SHA256SUMS-v$APP_VERSION.txt")
  /bin/mv "$output" "$RELEASE_DEST"
  echo "✅ Mac 發行檔已通過驗證：$RELEASE_DEST"
}
