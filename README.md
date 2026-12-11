<div align="center">

<img src="assets/icon.png" width="128" height="128" alt="Snipt icon">

# Snipt

**Region screenshots that save themselves.**<br>
Press <kbd>⌘</kbd><kbd>⇧</kbd><kbd>S</kbd>, drag a rectangle, let go. It's saved and on your clipboard, with no Save button.

[![Download Snipt](https://img.shields.io/badge/Download-Snipt.dmg-1d1d1f?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/markoBlagotinsek/snipt/releases/latest/download/Snipt.dmg)

[![Latest release](https://img.shields.io/github/v/release/markoBlagotinsek/snipt?label=release&color=4c8bf5)](https://github.com/markoBlagotinsek/snipt/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-555)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-555)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)

</div>

## How it works

1. Press <kbd>⌘</kbd><kbd>⇧</kbd><kbd>S</kbd>, or choose **Capture Region** from the menu bar icon. The screen freezes and dims.
2. Drag a rectangle. A crosshair and a live pixel-size readout follow the pointer. <kbd>Esc</kbd> or right-click cancels.
3. Let go. The region is saved as a PNG and copied to the clipboard.
4. A small preview appears in the corner for a few seconds. Click it to show the file in Finder.

Works on every display, Retina and non-Retina mixed. Captures are full native resolution, and Retina files are tagged 144 dpi like macOS's own screenshots.

## Settings

All in the menu bar icon.

| Setting | Options |
| --- | --- |
| **Shortcut** | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>S</kbd>, <kbd>⌘</kbd><kbd>⇧</kbd><kbd>2</kbd>, <kbd>⌥</kbd><kbd>⇧</kbd><kbd>S</kbd>, <kbd>⌃</kbd><kbd>⇧</kbd><kbd>4</kbd>, or **Record Custom Shortcut…** for any combination (⌘, ⌥ or ⌃ with a key, or a function key on its own) |
| **Save to** | The same folder as macOS's own screenshots (⌘⇧5 → Options → Save to), or `~/Pictures/Screenshots` if macOS has none set. Or any folder you choose; it's created if missing. |
| **File name** | Date-and-time presets, or your own pattern such as `'Shot' yyyy-MM-dd HH.mm.ss` |
| **Toggles** | Copy to Clipboard, Show Confirmation, Launch at Login (on by default) |

## Install

1. [Download **Snipt.dmg**](https://github.com/markoBlagotinsek/snipt/releases/latest/download/Snipt.dmg) and open it.
2. Drag **Snipt** onto **Applications**, then open it from Applications.
3. From the menu bar icon, choose **Grant Screen Recording…**, drag Snipt into the list and switch it on, then choose **Restart Snipt**. The shortcut itself needs no Accessibility permission.

> [!NOTE]
> Snipt is signed with a self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on a new Mac. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to the message about Snipt.

> [!TIP]
> Opened Snipt from the disk image or a download folder? It offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

## Build from source

Needs the Xcode Command Line Tools (Xcode itself isn't required).

```bash
./build.sh            # builds build/Snipt.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Snipt.dmg, the drag-to-Applications installer
```

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds. Otherwise it signs ad hoc, and macOS asks for permissions again after each build. Set `SIGNING_NAME` to use another identity, and `VERSION` to change the version number.

## Credits

Menu bar and app icons from [Lucide](https://lucide.dev) "crop" (ISC license).
