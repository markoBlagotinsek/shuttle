import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var switcher: Switcher!
    private var monitor: HotkeyMonitor!
    private var retryTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        guard AppMover.ensureInApplications() else { return }

        switcher = Switcher()
        monitor = HotkeyMonitor(switcher: switcher)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = AppIcon.menuBarImage()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Ask for permissions on first launch.
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

        startMonitor()
        ThumbnailProvider.shared.startBackgroundCapture()

        // Launch at login is on by default: register once on first run; the menu toggle can turn it off.
        if !UserDefaults.standard.bool(forKey: "didSetupLoginItem.Shuttle") {
            do {
                try? SMAppService.mainApp.unregister()
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "didSetupLoginItem.Shuttle")
            } catch {
                NSLog("Shuttle: couldn't register login item: \(error.localizedDescription)")
            }
        }
    }

    private func startMonitor() {
        if monitor.start() { retryTimer?.invalidate(); retryTimer = nil; return }
        // Accessibility not granted yet: keep trying until the user flips the switch.
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startMonitor() }
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let versionItem = NSMenuItem(title: "Shuttle \(version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        let status = NSMenuItem(title: monitor.isRunning ? "Shuttle is active" : "Waiting for Accessibility permission…",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let header = NSMenuItem(title: "Shortcut", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(item("⌘ Command or ⌥ Option + Tab", #selector(useBoth), on: monitor.trigger == .both))
        menu.addItem(item("⌥ Option + Tab only", #selector(useOption), on: monitor.trigger == .option))
        menu.addItem(item("⌘ Command + Tab only", #selector(useCommand), on: monitor.trigger == .command))
        menu.addItem(.separator())
        menu.addItem(item("Include minimized & hidden windows", #selector(toggleMinimized), on: switcher.includeMinimized))
        menu.addItem(item("Include running apps with no windows", #selector(toggleWindowless), on: switcher.includeWindowlessApps))
        menu.addItem(.separator())

        menu.addItem(item("Launch at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item("Grant Accessibility…", #selector(openAX), on: false))
        }
        let needsScreen = !ThumbnailProvider.hasScreenAccess
        if needsScreen {
            menu.addItem(item("Grant Screen Recording (for previews)…", #selector(openScreen), on: false))
        }
        if !AXIsProcessTrusted() || needsScreen {
            let hint = NSMenuItem(title: "Drag Shuttle from the Finder window into the list, then switch it on", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(item("Restart Shuttle (after granting permissions)", #selector(restart), on: false))
        menu.addItem(item("Quit Shuttle", #selector(quit), on: false, key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, on: Bool, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc private func useBoth() { UserDefaults.standard.set(TriggerKey.both.rawValue, forKey: "trigger") }
    @objc private func useOption() { UserDefaults.standard.set(TriggerKey.option.rawValue, forKey: "trigger") }
    @objc private func useCommand() { UserDefaults.standard.set(TriggerKey.command.rawValue, forKey: "trigger") }
    @objc private func toggleMinimized() {
        UserDefaults.standard.set(!switcher.includeMinimized, forKey: "includeMinimized")
    }
    @objc private func toggleWindowless() {
        UserDefaults.standard.set(!switcher.includeWindowlessApps, forKey: "includeWindowlessApps")
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't change login item"; a.informativeText = error.localizedDescription; a.runModal()
        }
    }
    @objc private func openAX() { openPrivacyPane("Privacy_Accessibility") }
    @objc private func openScreen() { openPrivacyPane("Privacy_ScreenCapture") }
    /// Opens a Privacy & Security page and, next to it, a Finder window with this app selected,
    /// so it can be dragged straight into the list (macOS won't always list a self-signed app on its own).
    private func openPrivacyPane(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }
    @objc private func restart() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

// Build-time helper: `Shuttle --render-icon <dir>` writes the PNGs for AppIcon.iconset.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon" {
    let dir = URL(fileURLWithPath: CommandLine.arguments[2])
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try? AppIcon.renderAppIcon(px: base * scale)?.write(to: dir.appendingPathComponent(name))
        }
    }
    exit(0)
}

// Maintenance helper: `Shuttle --unregister-login-item` removes this app's login item and exits.
if CommandLine.arguments.contains("--unregister-login-item") {
    do { try SMAppService.mainApp.unregister(); print("login item removed") }
    catch { print("unregister failed: \(error.localizedDescription)") }
    exit(0)
}

// Only one copy runs at a time (e.g. login item firing while one is already open).
if let me = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: me)
       .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    exit(0)
}

// Like Windows: minimized/hidden windows and windowless running apps are listed unless turned off.
UserDefaults.standard.register(defaults: ["includeMinimized": true, "includeWindowlessApps": true])

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
