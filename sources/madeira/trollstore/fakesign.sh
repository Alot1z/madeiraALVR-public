#!/usr/bin/env bash
# Fakesign an already-built .app and wrap it in an IPA.
# TrollStore can install a plain IPA by itself; this helper is for inspection or
# for installers that want a fakesigned bundle.
#
#   ./trollstore/fakesign.sh Madeira.app [Madeira-TrollStore.ipa]
#
# Preserves the app's existing entitlements. It does NOT add get-task-allow.
set -euo pipefail

APP="${1:-}"
OUT="${2:-}"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "usage: $0 <path/to/App.app> [out.ipa]" >&2
  exit 2
fi
APP="${APP%/}"
NAME="$(basename "$APP")"
OUT="${OUT:-${NAME%.app}-TrollStore.ipa}"
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"

echo "note: check MinimumOSVersion >= 26.0; run verify-ipa.sh on the result" >&2

if command -v ldid >/dev/null 2>&1; then
  SIGN=(ldid -S)
elif command -v codesign >/dev/null 2>&1; then
  SIGN=(codesign --force --sign - --timestamp=none)
else
  echo "fakesign: need ldid or codesign on PATH" >&2
  exit 2
fi

# Sign nested code first (extensions/frameworks), then the app, the order
# codesign requires.
while IFS= read -r -d '' nested; do
  "${SIGN[@]}" "$nested"
done < <(find "$APP" -mindepth 2 \( -name '*.appex' -o -name '*.framework' -o -name '*.dylib' \) -print0)
"${SIGN[@]}" "$APP"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/madeira-fakesign.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Payload"
cp -R "$APP" "$TMP/Payload/"
rm -f "$OUT_ABS"
( cd "$TMP" && zip -qry "$OUT_ABS" Payload )
echo "wrote $OUT_ABS"
