#!/bin/bash
# Builds "Tandem Drop Zone.app" into build/.
#   SIGN_IDENTITY="Apple Development: Name (TEAMID)" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
app="build/Tandem Drop Zone.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
swiftc -O -swift-version 5 -target arm64-apple-macos14 Sources/main.swift -o "$app/Contents/MacOS/tandem-dropzone"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
echo "$PWD/$app"
