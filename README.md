# Shuttle

A Windows-style window switcher for macOS. Hold ⌘ or ⌥ and press Tab to see every window with a live preview, then let go to switch.

- ⌘Tab, ⌥Tab or both (choose in the menu bar menu)
- Live previews, including minimized windows and hidden apps
- Arrow keys to move, ` to go back, Delete closes the selected window, Esc cancels
- Optional: apps with no open windows
- Starts at login

## Build

Needs the Xcode Command Line Tools (no Xcode). macOS 14 or later, Apple silicon.

```bash
./build.sh            # builds build/Shuttle.app
./build.sh --install  # also copies it to /Applications and launches it
```

Grant **Accessibility** (for the shortcut) and **Screen & System Audio Recording** (for previews) in System Settings → Privacy & Security.

`build.sh` signs with a code-signing identity named "Servitor Local Signing" if your keychain has one, so permissions survive rebuilds; otherwise it signs ad hoc and macOS asks again after each build. Set `SIGNING_NAME` to use another identity.
