#!/bin/bash
# Builds build/Messenger.app — needs Xcode Command Line Tools (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Messenger.app"
ARCH="$(uname -m)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ 編譯中…"
swiftc -O -target "${ARCH}-apple-macos14.0" \
  -o "$APP/Contents/MacOS/Messenger" Sources/main.swift

cp Info.plist "$APP/Contents/Info.plist"

if [ -f icon.png ]; then
  echo "▸ 產生圖示…"
  ICONSET="build/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

echo "▸ 簽署（本機 ad-hoc）…"
codesign --force --sign - "$APP"

echo "✓ 完成：$APP"
echo "  安裝：rm -rf /Applications/Messenger.app && cp -R \"$APP\" /Applications/"
