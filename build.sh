#!/bin/bash
# Builds build/Messenger.app — needs Xcode Command Line Tools (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Messenger.app"
ARCH=arm64

bash sparkle.sh
sdk=.sparkle/2.11.0
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

framework="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$sdk/Sparkle.framework" "$framework"
cp "$sdk/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE"
if [[ -n ${SIGN_IDENTITY:-} ]]; then
  base="$framework/Versions/B"
  for component in "$base"/XPCServices/*.xpc "$base/Autoupdate" "$base/Updater.app" "$framework"; do
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$SIGN_IDENTITY" "$component"
  done
fi

echo "▸ 編譯中…"
swiftc -O -target "${ARCH}-apple-macos14.0" \
  -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$APP/Contents/MacOS/Messenger" Sources/*.swift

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

if [[ -n ${RELEASE_VERSION:-} ]]; then
  plutil -replace CFBundleShortVersionString -string "$RELEASE_VERSION" "$APP/Contents/Info.plist"
  # Derive a monotonic build number from the tag, independent of workflow resets.
  [[ "$RELEASE_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || exit 1
  major=$((10#${BASH_REMATCH[1]}))
  minor=$((10#${BASH_REMATCH[2]}))
  patch=$((10#${BASH_REMATCH[3]}))
  (( minor < 1000 && patch < 1000 )) || exit 1
  plutil -replace CFBundleVersion -string "$((major * 1000000 + minor * 1000 + patch))" "$APP/Contents/Info.plist"
fi
if [[ -n ${SIGN_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "✓ 完成：$APP"
