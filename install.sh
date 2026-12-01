#!/bin/bash
# Builds the app and installs it, with the Tandem plugin around it, into
# Tandem's plugin folder; then starts it.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh >/dev/null
dest="$HOME/Library/Application Support/tandem-fm/plugins/dropzone"
osascript -e 'quit app id "org.zeltak.tandem-dropzone"' 2>/dev/null || true
sleep 0.5
mkdir -p "$dest"
cp plugin/plugin.json plugin/start.sh plugin/stop.sh "$dest/"
chmod +x "$dest/start.sh" "$dest/stop.sh"
rm -rf "$dest/Tandem Drop Zone.app"
ditto "build/Tandem Drop Zone.app" "$dest/Tandem Drop Zone.app"
open -g "$dest/Tandem Drop Zone.app"
echo "installed in $dest"
