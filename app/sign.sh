#!/usr/bin/env bash
# Sign nested Electron code from the inside out. The keychain exists only for this run.
set -euo pipefail
app=$1
tmp=$(mktemp -d)
chain=$tmp/signing.keychain-db
cleanup() {
  security delete-keychain "$chain" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
password=$(openssl rand -hex 24)
security create-keychain -p "$password" "$chain"
security unlock-keychain -p "$password" "$chain"
printf '%s' "$MACOS_CERTIFICATE" | base64 -D > "$tmp/developer.p12"
security import "$tmp/developer.p12" -k "$chain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$chain" >/dev/null
identity=$(security find-identity -v -p codesigning "$chain" | awk '/Developer ID Application/ {print $2; exit}')
test -n "$identity"
sign() { codesign --force --timestamp --options runtime --keychain "$chain" --sign "$identity" "$@"; }
frameworks="$app/Contents/Frameworks"
if [[ -d "$frameworks" ]]; then
while IFS= read -r -d '' bin; do
  sign "$bin"
done < <(find "$frameworks" -type f \( -name '*.dylib' -o -path '*/Helpers/*' -o -name ShipIt \) -print0)
for framework in "$frameworks"/*.framework; do sign "$framework"; done
# V8 needs JIT memory in the main and renderer processes.
cat > "$tmp/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>
PLIST
for bundle in "$frameworks"/*.app "$app"; do sign --entitlements "$tmp/entitlements.plist" "$bundle"; done
else
  for helper in "$app/Contents/Helpers/"*; do sign "$helper"; done
  sign "$app"
fi
codesign --verify --deep --strict "$app"
security delete-keychain "$chain"
printf '%s' "$APPLE_API_KEY" > "$tmp/key.p8"
ditto -c -k --keepParent "$app" "$tmp/minecut.zip"
xcrun notarytool submit "$tmp/minecut.zip" --wait --output-format json \
  --key "$tmp/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER" > "$app.notary.json"
cat "$app.notary.json"
test "$(plutil -extract status raw "$app.notary.json")" = Accepted
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
