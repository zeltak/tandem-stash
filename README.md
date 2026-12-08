# Tandem Stash

A macOS menu bar helper for [Tandem](https://github.com/carnager/tandem-fm):
while files are dragged anywhere (Tandem, Finder, Mail, a browser), a
translucent square appears at the edge of the screen. Its four tiles are
Tandem's shelves 1–4; dropping on one puts the files there with
`tandem-fm --shelve`, and an open Tandem shows them on its shelf bar at once.

Like Yoink and Dropover, it notices drags by watching mouse drags and the
drag pasteboard, which needs no special permission.

- `./install.sh` builds the app and installs it, with its Tandem plugin,
  into `~/Library/Application Support/tandem-fm/plugins/stash`. In Tandem's
  command palette: "Stash: start", "Stash: stop", "Stash: show or hide" and
  "Stash: settings".
- Settings (the menu bar icon › Settings…, or "Stash: settings"):
  - which screen edge, and its size;
  - appear by the mouse when a drag starts, then slide back to the edge
    after the drop;
  - a global shortcut that shows the stash from any app, to drop onto at
    leisure; the shortcut again or Esc closes it;
  - clicking a shelf there opens `tandem-fm --pick --shelf N`: the pick
    window with that shelf's files on top;
  - Open at login.
- "Stash: clear all shelves" and "Stash: clear shelf 1" to "4" take the
  files off the shelves again (the files stay), with
  `tandem-fm --clear-shelves`.
- `open tandem-stash://show` and `open tandem-stash://settings` do the same
  from scripts.
- Needs a Tandem with `tandem-fm --shelve` (and `--pick --shelf` for
  clicking a shelf, `--clear-shelves` for clearing).
- For testing, `TANDEM_CONFIG_DIR` points it (and the Tandem it runs) at
  another settings folder, and `defaults write org.zeltak.tandem-stash
  tandemBinary /path/to/tandem-fm` at another Tandem.
