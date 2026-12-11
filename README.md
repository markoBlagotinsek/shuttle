# Shuttle

A Windows-style window switcher for macOS. Hold ⌘ or ⌥ and press Tab to see every window with a live preview, then let go to switch.

**[⬇ Download Shuttle for macOS](https://github.com/markoBlagotinsek/shuttle/releases/latest/download/Shuttle.dmg)** · Apple silicon, macOS 14 or later · [all releases](https://github.com/markoBlagotinsek/shuttle/releases) · [all three apps](https://markoblagotinsek.github.io/apps/)

- ⌘Tab, ⌥Tab or both (choose in the menu bar menu)
- Live previews, including minimized windows and hidden apps
- Arrow keys to move, ` to go back, Delete closes the selected window, Esc cancels
- Optional: apps with no open windows
- Starts at login

## Install

Download `Shuttle.dmg` from the [latest release](https://github.com/markoBlagotinsek/shuttle/releases/latest), open it and drag **Shuttle** onto the **Applications** folder in the window that appears, then open it from Applications. If you open it from anywhere else, Shuttle offers to move itself to Applications first, because macOS keeps its permissions only for that copy.

Shuttle is signed with a local, self-signed identity, not an Apple Developer ID, so macOS blocks its first launch on another Mac. Go to System Settings → Privacy & Security and click **Open Anyway** next to the message about Shuttle. It runs on Apple silicon Macs with macOS 14 or later.

## Build

Needs the Xcode Command Line Tools (no Xcode). macOS 14 or later, Apple silicon.

```bash
./build.sh            # builds build/Shuttle.app
./build.sh --install  # also copies it to /Applications and launches it
./build.sh --dmg      # also makes build/Shuttle.dmg, the drag-to-Applications installer
```

Grant **Accessibility** (for the shortcut) and **Screen & System Audio Recording** (for previews) in System Settings → Privacy & Security.

`build.sh` signs with a code-signing identity named "Local App Signing" if your keychain has one, so permissions survive rebuilds; otherwise it signs ad hoc and macOS asks again after each build. Set `SIGNING_NAME` to use another identity.
