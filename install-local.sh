#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=/Applications/Messenger.app
src=build.noindex/Messenger.app
if [[ ! -d "$src" ]]; then echo "找不到 $src，請先執行 ./build.sh"; exit 1; fi
for bundle in "$src" "$app"; do
  [[ ! -L "$bundle" && "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" == local.linchean.messenger-mac ]]
done
version() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist"; }
if (( $(version "$src") < $(version "$app") )); then
  echo "中止：建置版 $(version "$src") 比已安裝的 $(version "$app") 舊，請先執行 ./build.sh"
  exit 1
fi
codesign --verify --strict "$src"
stage=$(mktemp -d /Applications/.Messenger-update.XXXXXX)
ditto "$src" "$stage/new.app"
codesign --verify --strict "$stage/new.app"
running() { pgrep -fx '/Applications/Messenger[.]app/Contents/MacOS/Messenger( .*)?' >/dev/null; }
if running; then
  osascript -e 'tell application id "local.linchean.messenger-mac" to quit'
  for i in {1..50}; do running || break; sleep 0.2; done
  if running; then echo "Messenger is still running"; exit 1; fi
fi
# macOS can refuse to open the app for a moment after the old copy quits.
launch() {
  for i in {1..20}; do
    if open "$app" 2>/dev/null; then return 0; fi
    sleep 0.5
  done
  echo "無法啟動 $app"
  return 1
}
mv "$app" "$stage/old"
if ! mv "$stage/new.app" "$app" || ! launch; then
  if [[ -d "$app" ]]; then mv "$app" "$stage/failed"; fi
  mv "$stage/old" "$app"
  rm -rf "$stage"
  launch || true
  echo "安裝失敗，已還原原本的版本"
  exit 1
fi
sleep 3
running
cmp "$src/Contents/MacOS/Messenger" "$app/Contents/MacOS/Messenger"
codesign --verify --strict "$app"
rm -r "$stage/old"
rmdir "$stage"
# Leave /Applications as the only copy that macOS knows about.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$lsregister" -u "$PWD/$src" >/dev/null 2>&1 || true
rm -r "$src"
echo "Messenger updated and running: $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") · $(plutil -extract BuildSource raw "$app/Contents/Info.plist")"
