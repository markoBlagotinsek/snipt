# Snipt

Region screenshots for the macOS menu bar, saved the moment you let go.

**[⬇ Download Snipt for macOS](https://github.com/markoBlagotinsek/snipt/releases/latest/download/Snipt.dmg)** · Apple silicon, macOS 14 or later · [all releases](https://github.com/markoBlagotinsek/snipt/releases) · [all three apps](https://markoblagotinsek.github.io/apps/)

- Press **⌘⇧S** (or pick **Capture Region** from the menu bar icon). The screen freezes and dims.
- Drag a rectangle; a crosshair and a live pixel-size readout follow the pointer. **Esc** or right-click cancels.
- On mouse-up the region is saved as a PNG and copied to the clipboard. No Save button, no extra click.
- A small preview appears in the corner for a few seconds; click it to show the file in Finder.
- Works on every display, Retina and non-Retina mixed. Captures are full native resolution (Retina files are tagged 144 dpi, like macOS's own screenshots).

## Settings (menu bar icon)

- **Shortcut:** ⌘⇧S, ⌘⇧2, ⌥⇧S or ⌃⇧4, or **Record Custom Shortcut…** and press any combination (⌘, ⌥ or ⌃ with a key, or a function key on its own).
- **Save to:** by default the same folder as macOS's own screenshots (⌘⇧5 → Options → Save to), read at each capture, or `~/Pictures/Screenshots` if macOS has none set. The folder is created if missing. You can also choose any folder.
- **File Name:** a few date-and-time presets or your own pattern (`'Shot' yyyy-MM-dd HH.mm.ss`).
- **Copy to Clipboard**, **Show Confirmation**, **Launch at Login** (on by default).

## Install

Download `Snipt.dmg` from the [latest release](https://github.com/markoBlagotinsek/snipt/releases/latest), open it and drag **Snipt** onto the **Applications** folder in the window that appears, then open it from Applications. If you open it from anywhere else, Snipt offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

Snipt is signed with a local, self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on another Mac. Go to System Settings → Privacy & Security and click **Open Anyway** next to the message about Snipt. It runs on Apple silicon Macs with macOS 14 or later.

Or build it from source with `./build.sh --install` (see below).

## Build

Needs the Xcode Command Line Tools (no Xcode). macOS 14 or later, Apple silicon.

```bash
./build.sh            # builds build/Snipt.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Snipt.dmg, the drag-to-Applications installer
```

Grant **Screen Recording** in System Settings → Privacy & Security, then choose **Restart Snipt** from the menu. If Snipt isn't in the list, **Grant Screen Recording…** in the menu opens the settings page and a Finder window with the app selected, so you can drag it in. The shortcut itself needs no Accessibility permission.

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds; otherwise it signs ad hoc and macOS asks again after each build. Set `SIGNING_NAME` to use another identity.

## Credits

Menu bar and app icons from [Lucide](https://lucide.dev) "crop" (ISC license).
