#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=.sparkle/2.11.0/bin
version=$(plutil -extract CFBundleShortVersionString raw build.noindex/Messenger.app/Contents/Info.plist)
feed=build.noindex/feed
mkdir "$feed"
cp build.noindex/Messenger-arm64.dmg "$feed/"
python3 -c 'import html,sys;print("<pre style=\"white-space:pre-wrap\">"+html.escape(sys.stdin.read())+"</pre>")' < build.noindex/notes.txt > "$feed/Messenger-arm64.html"
args=(--embed-release-notes --download-url-prefix "https://github.com/LinCheAn/messenger-mac/releases/download/v$version/" "$feed")
if [[ -n ${GITHUB_ACTIONS:-} ]]; then
  : "${SPARKLE_PRIVATE_KEY:?Missing Sparkle signing key}"
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sdk/generate_appcast" --ed-key-file - "${args[@]}"
else
  "$sdk/generate_appcast" --account local.linchean.messenger-mac "${args[@]}"
fi
grep -q 'sparkle:edSignature=' "$feed/appcast.xml"
grep -q '<description' "$feed/appcast.xml"
swift Tests/VerifyUpdate.swift
