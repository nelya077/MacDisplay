#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d "${TMPDIR:-/tmp}/macdisplay-tests.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
ditto -x -k build/MacDisplay.zip "$stage"
app="$stage/MacDisplay.app"
codesign --verify --deep --strict "$app"
plutil -lint "$app/Contents/Info.plist"
"$app/Contents/MacOS/MacDisplay" --test-routing
"$app/Contents/MacOS/MacDisplay" --test-modes
"$app/Contents/MacOS/MacDisplay" --test-light
cat Keys.swift KeyTests.swift > "$stage/KeysTest.swift"
swift "$stage/KeysTest.swift"
