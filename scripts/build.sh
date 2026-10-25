#!/bin/bash
# Build build/RemoteMic.app: menu-bar app + root daemon (registered via SMAppService).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/RemoteMic.app
TARGET="$(uname -m)-apple-macosx13.0"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchDaemons"

swiftc -O -target "$TARGET" Shared/*.swift App/*.swift -o "$APP/Contents/MacOS/RemoteMic"
swiftc -O -target "$TARGET" Shared/*.swift Daemon/*.swift -o "$APP/Contents/MacOS/remotemicd"
cp Resources/dev.remotemic.daemon.plist "$APP/Contents/Library/LaunchDaemons/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>RemoteMic</string>
    <key>CFBundleIdentifier</key><string>dev.remotemic.RemoteMic</string>
    <key>CFBundleName</key><string>RemoteMic</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - --identifier dev.remotemic.daemon "$APP/Contents/MacOS/remotemicd"
codesign --force --sign - "$APP"
echo "built $APP"
