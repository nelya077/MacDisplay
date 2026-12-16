#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "MacDisplay requires macOS on Apple Silicon." >&2
    exit 1
fi

mkdir -p build
stage=$(mktemp -d "${TMPDIR:-/tmp}/macdisplay.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/MacDisplay.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
make -C ddc
cp ddc/m1ddc "$app/MacOS/"
cp ddc/LICENSE "$app/Resources/m1ddc-LICENSE.txt"
cp Info.plist "$app/"
cp Icon.swift "$stage/"
(
    cd "$stage"
    swift Icon.swift
    iconutil -c icns MacDisplay.iconset -o "$app/Resources/MacDisplay.icns"
)
swiftc -O -file-prefix-map "$PWD"=. main.swift Keys.swift Login.swift Effects.swift Ambient.swift BuiltIn.swift DisplayModes.swift -o "$app/MacOS/MacDisplay"
codesign --force --sign - "$app/MacOS/m1ddc"
codesign --force --sign - "$stage/MacDisplay.app"
codesign --verify --deep --strict "$stage/MacDisplay.app"
ditto -c -k --norsrc --keepParent "$stage/MacDisplay.app" "$stage/MacDisplay.zip"
mv -f "$stage/MacDisplay.zip" build/MacDisplay.zip
echo "Built build/MacDisplay.zip"
