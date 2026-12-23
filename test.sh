#!/bin/bash
set -eu
cd "$(dirname "$0")"
build=${1:-build}
mkdir -p "$build"
swiftc -module-cache-path "$build/cache" -target "$(uname -m)-apple-macos14.0" -D TESTING -parse-as-library *.swift Tools/Tests.swift Tools/RecordingTests.swift Tools/ReconnectTests.swift -o "$build/Tests"
"$build/Tests"
