#!/bin/bash
# Builds "Tandem Stash.app" into build/.
#   SIGN_IDENTITY="Apple Development: Name (TEAMID)" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
app="build/Tandem Stash.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
# Tandem's shipped themes, so the stash can draw in any of them.
themes="${TANDEM_THEMES:-$HOME/dev/tandem-up/data/themes}"
if [ -d "$themes" ]; then
    mkdir -p "$app/Contents/Resources/themes"
    cp "$themes"/*.json "$app/Contents/Resources/themes/"
fi
swiftc -O -swift-version 5 -target arm64-apple-macos14 Sources/main.swift -o "$app/Contents/MacOS/tandem-stash"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
echo "$PWD/$app"
