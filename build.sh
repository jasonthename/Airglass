#!/bin/bash
set -eu
cd "$(dirname "$0")"
build=${1:-build}
dest="$build/Airglass.app/Contents"
mkdir -p "$dest/MacOS" "$dest/Resources" "$build/Airglass.iconset"
swiftc -module-cache-path "$build/cache" -target "$(uname -m)-apple-macos14.0" -parse-as-library *.swift -o "$dest/MacOS/Airglass"
swiftc -module-cache-path "$build/cache" Tools/Icon.swift -o "$build/icon"
"$build/icon" "$build/Airglass.iconset"
iconutil -c icns "$build/Airglass.iconset" -o "$dest/Resources/Airglass.icns"
cp Info.plist "$dest/Info.plist"
codesign --force --sign - "$build/Airglass.app"
codesign --verify --strict --verbose "$build/Airglass.app"
