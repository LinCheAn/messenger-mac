#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
dmg=build.noindex/Messenger-arm64.dmg
mkdir build.noindex/dist
ditto build.noindex/Messenger.app build.noindex/dist/Messenger.app
ln -s /Applications build.noindex/dist/Applications
hdiutil create -volname Messenger -srcfolder build.noindex/dist -format UDZO "$dmg"
if [[ -n ${SIGN_IDENTITY:-} ]]; then
  codesign --timestamp --sign "$SIGN_IDENTITY" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "${NOTARY_PROFILE:?Missing NOTARY_PROFILE}" --wait
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
fi
hdiutil verify "$dmg"
rm -r build.noindex/dist
