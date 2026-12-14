#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product FontFetchApp
swift build -c release --product fontfetch
bin=$(swift build -c release --show-bin-path)
app="dist/FontFetch.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" .build/FontFetch.iconset
swift Scripts/Icon.swift .build/FontFetch.iconset
iconutil -c icns .build/FontFetch.iconset -o "$resources/FontFetch.icns"
cp Scripts/Info.plist "$app/Contents/"
cp "$bin/FontFetchApp" "$app/Contents/MacOS/"
cp "$bin/FontFetch_FontCore.bundle/catalog.tsv" "$resources/"
install -m 644 .build/checkouts/ZIPFoundation/LICENSE "$resources/ZIPFoundation-LICENSE.txt"
install -m 644 "$resources/ZIPFoundation-LICENSE.txt" dist/
cp "$bin/fontfetch" dist/
cp -R "$bin/FontFetch_FontCore.bundle" dist/
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "构建完成  $app 和 dist/fontfetch"
