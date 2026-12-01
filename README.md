# Tandem Drop Zone

A macOS menu bar helper for [Tandem](https://github.com/carnager/tandem-fm):
while files are dragged anywhere (Tandem, Finder, Mail, a browser), a
translucent square appears at the edge of the screen. Its four tiles are
Tandem's shelves 1–4; dropping on one puts the files there with
`tandem-fm --shelve`, and an open Tandem shows them on its shelf bar at once.

Like Yoink and Dropover, it notices drags by watching mouse drags and the
drag pasteboard, which needs no special permission.

- `./install.sh` builds the app and installs it, with its Tandem plugin
  (start/stop commands), into `~/Library/Application Support/tandem-fm/plugins/dropzone`.
- The menu bar icon: on/off, left or right edge, a preview, Open at Login.
- Needs a Tandem with `tandem-fm --shelve`.
- For testing, `TANDEM_CONFIG_DIR` points it (and the Tandem it runs) at
  another settings folder, and `defaults write org.zeltak.tandem-dropzone
  tandemBinary /path/to/tandem-fm` at another Tandem.
