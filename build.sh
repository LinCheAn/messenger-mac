#!/bin/bash
# Builds build.noindex/Messenger.app (.noindex keeps it out of Spotlight) — needs Xcode Command Line Tools (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build.noindex/Messenger.app"
ARCH=arm64

bash sparkle.sh
sdk=.sparkle/2.11.0
rm -rf build.noindex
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
# Shown in Settings, so builds that share a version number can be told apart.
kind=本機建置
if [[ -n ${RELEASE_VERSION:-} ]]; then kind=正式版; fi
commit=$(git rev-parse --short HEAD 2>/dev/null || echo 未知來源)
if [[ -n $(git status --porcelain -- Sources Info.plist build.sh icon.png 2>/dev/null) ]]; then commit+="（含未提交修改）"; fi
plutil -insert BuildSource -string "$kind · $commit · $(date '+%Y-%m-%d %H:%M')" "$APP/Contents/Info.plist"

if [ -f icon.png ]; then
  echo "▸ 產生圖示…"
  ICONSET="build.noindex/AppIcon.iconset"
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
