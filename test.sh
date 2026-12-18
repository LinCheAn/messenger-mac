#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/tests"; rmdir "$tmp"' EXIT
swiftc Sources/Policy.swift Sources/Scripts.swift Tests/main.swift -o "$tmp/tests"
"$tmp/tests"
