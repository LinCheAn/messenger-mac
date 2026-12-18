#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
dmg=build/Messenger-arm64.dmg
mkdir build/dist
ditto build/Messenger.app build/dist/Messenger.app
ln -s /Applications build/dist/Applications
hdiutil create -volname Messenger -srcfolder build/dist -format UDZO "$dmg"
if [[ -n ${SIGN_IDENTITY:-} ]]; then
  codesign --timestamp --sign "$SIGN_IDENTITY" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "${NOTARY_PROFILE:?Missing NOTARY_PROFILE}" --wait
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
fi
hdiutil verify "$dmg"
