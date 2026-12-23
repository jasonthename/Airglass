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
d="$dest/Helpers/Airglass Direct.app/Contents"
mkdir -p "$d/MacOS" "$d/Resources"
f="$(brew --prefix ffmpeg)"
clang -O2 -fobjc-arc -I"$f/include" -L"$f/lib" -lavformat -lavcodec -lavutil -lswscale -framework AppKit -framework QuartzCore Receiver/Instant.m -o "$d/MacOS/Direct"
cp "$dest/Resources/Airglass.icns" "$d/Resources/"
cat > "$d/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Airglass Direct</string>
<key>CFBundleIdentifier</key><string>local.airglass.DirectPreview</string>
<key>CFBundleExecutable</key><string>Direct</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Airglass.icns</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
</dict></plist>
PLIST
codesign -f -s - "$d/.."

if [[ -n "${MEDIAMTX_DIR:-}" ]]; then
    mtx="$MEDIAMTX_DIR"
else
    mtx="$build/mediamtx-1.23.0"
    if [[ "$(uname -m)" != arm64 ]]; then
        echo "Provide MEDIAMTX_DIR containing the appropriate mediamtx binary and LICENSE." >&2
        exit 1
    fi
    mkdir -p "$mtx"
    if [[ ! -f "$mtx/archive.tgz" ]]; then
        curl -fsSL https://github.com/bluenviron/mediamtx/releases/download/v1.23.0/mediamtx_v1.23.0_darwin_arm64.tar.gz -o "$mtx/archive.tgz"
    fi
    echo "b1de2d7b13fa7c902c1bbd484f8ac90ff2b53cade58b1b893192aa734914b80a  $mtx/archive.tgz" | shasum -a 256 -c -
    tar -xzf "$mtx/archive.tgz" -C "$mtx"
fi
cp "$mtx/mediamtx" "$dest/MacOS/"
cp "$mtx/LICENSE" "$dest/Resources/MediaMTX-LICENSE"
cp Receiver/template.yml "$dest/Resources/"
if [[ -f android/build/Airglass.apk ]]; then
    cp android/build/Airglass.apk "$dest/Resources/"
fi
codesign --force --sign - "$dest/MacOS/mediamtx"
codesign --force --sign - "$build/Airglass.app"
codesign --verify --strict --verbose "$build/Airglass.app"
