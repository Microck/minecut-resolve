#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="dist/Install minecut.app"
rm -rf "$app"
mkdir -p "$app/Contents/Helpers" "$app/Contents/MacOS" "$app/Contents/Resources"
resources="$app/Contents/Resources"
cp assets/minecut.icns installer/mac.sh "$resources/"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ort=onnxruntime-osx-x86_64-1.23.2
curl -fsSL "https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/$ort.tgz" -o "$stage/ort.tgz"
echo "d10359e16347b57d9959f7e80a225a5b4a66ed7d7e007274a15cae86836485a6  $stage/ort.tgz" | shasum -a 256 -c -
tar -xzf "$stage/ort.tgz" -C "$stage"
cp "$stage/$ort/lib/libonnxruntime.1.23.2.dylib" "$app/Contents/Helpers/libonnxruntime.dylib"
mkdir "$resources/onnxruntime"
cp "$stage/$ort/"{LICENSE,ThirdPartyNotices.txt} "$resources/onnxruntime/"
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  mkdir "$stage/$target"
  tar -xzf "dist/minecut-desktop-$target.tar.gz" -C "$stage/$target"
  mv "$stage/$target/minecut" "$app/Contents/Helpers/minecut-$target"
  ditto -c -k --keepParent "$stage/$target/minecut.app" "$resources/$target.zip"
done
tar -xzf dist/minecut-resolve-aarch64-apple-darwin.tar.gz -C "$resources" panel
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Install minecut</string>
<key>CFBundleIdentifier</key><string>dev.micr.minecut.setup</string>
<key>CFBundleVersion</key><string>4</string>
<key>CFBundleShortVersionString</key><string>0.4.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Setup</string>
<key>CFBundleIconFile</key><string>minecut.icns</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" installer/link.swift -o "dist/link-$arch"
  swiftc -O -parse-as-library -target "$arch-apple-macos13.0" installer/setup.swift -o "dist/setup-$arch"
done
lipo -create dist/link-arm64 dist/link-x86_64 -output "$app/Contents/Helpers/minecut link"
lipo -create dist/setup-arm64 dist/setup-x86_64 -output "$app/Contents/MacOS/Setup"
bash app/sign.sh "$app"
ditto -c -k --keepParent "$app" dist/minecut-mac.zip
