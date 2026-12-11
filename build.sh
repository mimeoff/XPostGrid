#!/bin/zsh
# Builds the native SwiftUI app (macOS 26, Liquid Glass) into build/XPostGrid.app.
set -eu
# ./build.sh --debug-probe adds DebugProbe.swift's terminal inspection hook.
flags=()
[[ "${1:-}" == "--debug-probe" ]] && flags=(-D DEBUG_PROBE)

cd -- "${0:A:h}"
app="$PWD/build/XPostGrid.app"
arch="$(uname -m)"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$PWD/build/module-cache"

swiftc -parse-as-library -O \
    -swift-version 5 \
    -target "$arch-apple-macos26.0" \
    -module-cache-path "$PWD/build/module-cache" \
    "${flags[@]}" \
    Sources/XPostGrid/*.swift \
    -o "$app/Contents/MacOS/XPostGrid"

# The page script and styles are shared with the Electron version.
cp chromium/timeline-preload.js chromium/timeline.css chromium/embedded-content.css "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.xpostgrid.native</string>
    <key>CFBundleName</key><string>XPostGrid</string>
    <key>CFBundleDisplayName</key><string>XPostGrid</string>
    <key>CFBundleExecutable</key><string>XPostGrid</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.3.0</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.social-networking</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "Built $app"
