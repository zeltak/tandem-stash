# Tandem Stash

A macOS menu bar helper for [Tandem](https://github.com/carnager/tandem-fm):
while files are dragged anywhere (Tandem, Finder, Mail, a browser), a small
panel appears at the edge of the screen, drawn in Tandem's current theme.
Its tiles, two by three:

| | |
|---|---|
| **1** shelf 1 | **2** shelf 2 |
| **3** shelf 3 | **4** shelf 4 |
| **5** AirDrop | **6** paste.xinu.at |

- **1–4:** dropping puts the files on that Tandem shelf with
  `tandem-fm --shelve --shelf N` (the files stay where they are), and an
  open Tandem shows them on its shelf bar at once. Each tile shows how many
  items its shelf holds, from `tandem-fm --shelves --counts` (Tandem's
  `state.toml` for an older Tandem).
- **5:** macOS's AirDrop sheet opens with the files, to pick a device.
- **6:** the files are uploaded to [paste.xinu.at](https://paste.xinu.at)
  (folders as a zip) and the links go on the clipboard. The API key is read
  from `XINU_APIKEY` in `~/.config/secrets.env`.

Not only files: text, web links and pictures dragged from any app, and the
files apps hand over while dragging (Mail, Photos, Drafts, a music app),
work too. They become files in `~/Downloads/Stash/<date>/` (text as `.txt`,
a link as `.webloc`, a picture as `.png`) and then go wherever they were
dropped. Settings can limit it to files again.

Like Yoink and Dropover, it notices drags by watching mouse drags and the
drag pasteboard, which needs no special permission.

## Use

- `./install.sh` builds the app and installs it, with its Tandem plugin,
  into `~/Library/Application Support/tandem-fm/plugins/stash`. In Tandem's
  command palette: "Stash: start", "Stash: stop", "Stash: show or hide",
  "Stash: settings" and "Stash: clear ▾" (all shelves, or one).
- Shown on purpose (its global shortcut, or `tandem-stash://toggle`), the
  stash stays up: ←/→ (↑/↓, 1–6) pick a tile, Return opens it (a shelf in
  `tandem-fm --pick --shelf N`, 5 the AirDrop window, 6 the site), x clears
  a shelf with `tandem-fm --clear-shelves N`, Esc closes it. Clicking works
  the same.
- URLs, for scripts and launchers: `tandem-stash://toggle`, `…://open`,
  `…://hide`, `…://settings` (`…://show` is the same as toggle).
- Settings (the menu bar icon › Settings…, or "Stash: settings"): screen
  edge and size, appear by the mouse when a drag starts, the global
  shortcut, what clicking a shelf does, open at login.
- Colours: the theme named in Tandem's `tandem-fm.toml` (with "system", its
  dark or light theme by the Mac's appearance), from Tandem's themes folder
  or from the shipped themes copied into the app at build time.
- Needs a Tandem with `tandem-fm --shelve`; `--pick --shelf` for opening a
  shelf, `--clear-shelves` for clearing, `--shelves --counts` for the counts
  (all in Tandem's main since December 2026).
- For testing, `TANDEM_CONFIG_DIR` points it (and the Tandem it runs) at
  another settings folder, and `defaults write org.zeltak.tandem-stash
  tandemBinary /path/to/tandem-fm` at another Tandem.

## Porting to Linux

Everything is in `Sources/main.swift` (AppKit, no dependencies). What talks
to Tandem is plain command lines and files, so it carries over as is:

| Piece | macOS here | Linux equivalent |
|---|---|---|
| Shelving | `tandem-fm --shelve --shelf N paths…` | the same |
| Open a shelf | `tandem-fm --pick --shelf N` | the same |
| Clear | `tandem-fm --clear-shelves [N]` | the same |
| Counts | `tandem-fm --shelves --counts` | the same |
| Theme | `[view] theme` in `tandem-fm.toml`, theme JSON | the same; or Tandem's own `Theme` code if it lives in Tandem |
| Noticing a drag anywhere | a global mouse-drag monitor plus the drag pasteboard's change count (`Watcher`) | the hard part: X11 can watch XDND selection ownership; Wayland gives other clients no global drag events, so there it may have to be shown by a key, a hot corner or a layer-shell edge strip that accepts drops |
| The panel | borderless non-activating `NSPanel` above other windows, accepts file drops | a frameless always-on-top Qt window (`Qt::Tool`, `Qt::WindowStaysOnTopHint`), or a layer-shell surface on Wayland |
| Global shortcut | Carbon `RegisterEventHotKey` | the desktop's shortcut settings running a command, or the XDG GlobalShortcuts portal |
| URLs (`tandem-stash://…`) | `CFBundleURLTypes` | a `.desktop` file with `MimeType=x-scheme-handler/tandem-stash`, or a small CLI / D-Bus call |
| AirDrop tile | `NSSharingService(.sendViaAirDrop)` | KDE Connect (`kdeconnect-cli --share`) or LocalSend |
| Paste tile | multipart POST to `/api/v2.1.0/file/upload` | the same (or the `fb` client) |
| Menu bar item, open at login | `NSStatusItem`, `SMAppService` | a tray icon (`QSystemTrayIcon`), an XDG autostart entry |

Built into Tandem rather than as a separate app, a Linux version could
reuse Tandem's shelves, theme and windows directly, and only the drag
detection would be new.
