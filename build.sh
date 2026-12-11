#!/bin/zsh
set -eu

cd -- "${0:A:h}"
app="$PWD/build/X Reader.app"
mkdir -p "$app/Contents/MacOS" "$PWD/build/module-cache"
swiftc -parse-as-library -module-cache-path "$PWD/build/module-cache" Sources/XReader.swift \
    -o "$app/Contents/MacOS/XReader"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.xreader.prototype</string>
    <key>CFBundleName</key><string>X 阅读器</string>
    <key>CFBundleExecutable</key><string>XReader</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
