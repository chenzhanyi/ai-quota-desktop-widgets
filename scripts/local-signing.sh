# Sourced by build.sh only for an explicit --choose-signing request.

choose_local_identity() {
  if [[ -e "$SIGN_PIN" || -L "$SIGN_PIN" || -n "${AIQUOTA_SIGN_IDENTITY:-}" ]]; then
    echo "已指定本機簽章。請直接執行 bash build.sh，現有設定不會被覆寫。" >&2
    return 1
  fi

  # Include local self-signed identities as well as trusted ones. security
  # lists valid identities twice, so stop after the matching identities.
  local candidates=() line choice
  while IFS= read -r line; do
    candidates+=("$line")
  done < <(/usr/bin/security find-identity -p codesigning | /usr/bin/awk '
    /Valid identities only/ { exit }
    $1 ~ /^[0-9]+\)$/ && length($2) == 40 && $2 ~ /^[[:xdigit:]]+$/ &&
      (!/CSSMERR/ || /CSSMERR_TP_NOT_TRUSTED/) { sub(/^ *[0-9]+\) +/, ""); print }
  ')
  if [[ ${#candidates[@]} -eq 0 ]]; then
    echo "沒有可用的程式碼簽章憑證。可執行 bash build.sh 使用臨時簽章。" >&2
    return 1
  fi
  echo "請只選自己的憑證。本機只記住公開指紋，後續原始碼更新會沿用此身分。" >&2
  PS3="輸入編號，或按 Ctrl+C 取消："
  select choice in "${candidates[@]}"; do
    [[ -n "$choice" ]] || continue
    SIGN_IDENTITY="${choice%% *}"
    return 0
  done
  return 1
}

remember_local_identity() (
  # Called only after verification. The hard link fails if a pin appeared
  # while we were compiling, so concurrent builds cannot replace a pin.
  umask 077
  mkdir -p "$(dirname "$SIGN_PIN")"
  local temporary
  temporary="$(mktemp "$SIGN_PIN.XXXXXX")"
  trap 'unlink "$temporary"' EXIT
  printf '%s\n' "$SIGN_IDENTITY" > "$temporary"
  /bin/ln -h "$temporary" "$SIGN_PIN"
  echo "已記住本機簽章指紋：$SIGN_PIN"
)
