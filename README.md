<div align="center">

<img src="assets/icon.png" width="128" height="128" alt="Shuttle icon">

# Shuttle

**A Windows-style window switcher for macOS.**<br>
Hold <kbd>⌘</kbd> or <kbd>⌥</kbd> and press <kbd>Tab</kbd> to see every window with a live preview, then let go to switch.

[![Download Shuttle](https://img.shields.io/badge/Download-Shuttle.dmg-1d1d1f?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/markoBlagotinsek/shuttle/releases/latest/download/Shuttle.dmg)

[![Latest release](https://img.shields.io/github/v/release/markoBlagotinsek/shuttle?label=release&color=4c8bf5)](https://github.com/markoBlagotinsek/shuttle/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-555)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-555)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)

</div>

## Features

- **Every window, not just every app.** Each window gets its own live preview, including minimized windows and hidden apps.
- **Your choice of shortcut.** <kbd>⌘</kbd><kbd>Tab</kbd>, <kbd>⌥</kbd><kbd>Tab</kbd> or both, set from the menu bar.
- **Apps with no windows** can be listed too (optional).
- **Lives in the menu bar** and starts at login.

## Keys in the switcher

| Key | Action |
| --- | --- |
| <kbd>Tab</kbd> or <kbd>→</kbd> | Next window |
| <kbd>`</kbd> or <kbd>←</kbd> | Previous window |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move between rows |
| <kbd>Delete</kbd> | Close the selected window |
| <kbd>Esc</kbd> | Cancel |
| Release <kbd>⌘</kbd> or <kbd>⌥</kbd> | Switch to the selected window |

## Install

1. [Download **Shuttle.dmg**](https://github.com/markoBlagotinsek/shuttle/releases/latest/download/Shuttle.dmg) and open it.
2. Drag **Shuttle** onto **Applications**, then open it from Applications.
3. From the menu bar icon, grant the two permissions below: choose **Grant …**, drag Shuttle into the list and switch it on.

| Permission | Why |
| --- | --- |
| Accessibility | To catch the shortcut and switch windows |
| Screen & System Audio Recording | To show live previews |

> [!NOTE]
> Shuttle is signed with a self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on a new Mac. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to the message about Shuttle.

> [!TIP]
> Opened Shuttle from the disk image or a download folder? It offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

## Build from source

Needs the Xcode Command Line Tools (Xcode itself isn't required).

```bash
./build.sh            # builds build/Shuttle.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Shuttle.dmg, the drag-to-Applications installer
```

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds. Otherwise it signs ad hoc, and macOS asks for permissions again after each build. Set `SIGNING_NAME` to use another identity, and `VERSION` to change the version number.

## Credits

App icon from [Lucide](https://lucide.dev) (ISC license).
