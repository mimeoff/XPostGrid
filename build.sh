#!/bin/zsh
# Builds the native SwiftUI app (macOS 26, Liquid Glass) into build/XPostGrid.app.
set -eu
# ./build.sh --debug-probe adds Debug/DebugProbe.swift's terminal inspection hook.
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
    Sources/XPostGrid/**/*.swift \
    -o "$app/Contents/MacOS/XPostGrid"

# The script and styles injected into X's page.
cp Resources/Page/* "$app/Contents/Resources/"

cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "Built $app"
