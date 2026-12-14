#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Notch Player.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/SoundCloud.js "$APP/Contents/Resources/"
swiftc -module-cache-path "${TMPDIR:-/tmp}/notch-player-module-cache" -swift-version 5 -O -target arm64-apple-macosx12.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/NotchPlayer" \
  -framework AppKit -framework SwiftUI
codesign --force --sign - "$APP"
echo "Готово: $APP"
