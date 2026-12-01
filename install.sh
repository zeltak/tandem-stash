#!/bin/bash
# Builds the app and installs it, with the Tandem plugin around it, into
# Tandem's plugin folder; then starts it.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh >/dev/null
dest="$HOME/Library/Application Support/tandem-fm/plugins/stash"
osascript -e 'quit app id "org.zeltak.tandem-stash"' 2>/dev/null || true
sleep 0.5
mkdir -p "$dest"
cp plugin/plugin.json plugin/start.sh plugin/stop.sh "$dest/"
chmod +x "$dest/start.sh" "$dest/stop.sh"
rm -rf "$dest/Tandem Stash.app"
ditto "build/Tandem Stash.app" "$dest/Tandem Stash.app"
open -g "$dest/Tandem Stash.app"
echo "installed in $dest"
