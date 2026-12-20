#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest=.sparkle/2.11.0
[[ -d "$dest" ]] && exit 0
mkdir -p .sparkle
tmp=$(mktemp -d .sparkle/tmp.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o "$tmp/archive"
echo "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  $tmp/archive" | shasum -a 256 -c -
mkdir "$tmp/sdk"
tar -xf "$tmp/archive" -C "$tmp/sdk"
mv "$tmp/sdk" "$dest"
