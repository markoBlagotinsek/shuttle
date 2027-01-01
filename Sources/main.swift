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
        // Default Accessibility timeout is about 6 s; one hung app must never stall Shuttle that long.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)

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
        let status = NSMenuItem(title: monitor.isRunning
                                    ? String(localized: "Shuttle is active", comment: "Menu status line")
                                    : String(localized: "Waiting for Accessibility permission…", comment: "Menu status line"),
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(.sectionHeader(title: String(localized: "Shortcut", comment: "Menu section header")))
        menu.addItem(item(String(localized: "⌘ Command or ⌥ Option + Tab", comment: "Shortcut choice"),
                          #selector(useBoth), on: monitor.trigger == .both))
        menu.addItem(item(String(localized: "⌥ Option + Tab only", comment: "Shortcut choice"),
                          #selector(useOption), on: monitor.trigger == .option))
        menu.addItem(item(String(localized: "⌘ Command + Tab only", comment: "Shortcut choice"),
                          #selector(useCommand), on: monitor.trigger == .command))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Include minimized & hidden windows", comment: "Menu toggle"),
                          #selector(toggleMinimized), on: switcher.includeMinimized))
        menu.addItem(item(String(localized: "Include running apps with no windows", comment: "Menu toggle"),
                          #selector(toggleWindowless), on: switcher.includeWindowlessApps))
        menu.addItem(.separator())

        let loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval {
            // Registered, but the user has to allow it in System Settings: say so instead of showing "off".
            let login = item(String(localized: "Launch at login: allow in System Settings…", comment: "Menu item when the login item needs approval"),
                             #selector(toggleLogin), on: false)
            login.state = .mixed
            menu.addItem(login)
        } else {
            menu.addItem(item(String(localized: "Launch at login", comment: "Menu toggle"),
                              #selector(toggleLogin), on: loginStatus == .enabled))
        }
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item(String(localized: "Grant Accessibility…", comment: "Menu item"), #selector(openAX), on: false))
        }
        let needsScreen = !ThumbnailProvider.hasScreenAccess
        if needsScreen {
            menu.addItem(item(String(localized: "Grant Screen Recording (for previews)…", comment: "Menu item"),
                              #selector(openScreen), on: false))
        }
        if !AXIsProcessTrusted() || needsScreen {
            let hint = NSMenuItem(title: String(localized: "Drag Shuttle from the Finder window into the list, then switch it on", comment: "Menu hint"),
                                  action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(item(String(localized: "Restart Shuttle (after granting permissions)", comment: "Menu item"),
                          #selector(restart), on: false))
        menu.addItem(item(String(localized: "Quit Shuttle", comment: "Menu item"), #selector(quit), on: false, key: "q"))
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
        let service = SMAppService.mainApp
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("Shuttle: login item change failed: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = String(localized: "Couldn't change Launch at Login", comment: "Alert title")
            alert.informativeText = String(localized: "macOS didn't let Shuttle change this setting. You can turn Shuttle on or off in System Settings → General → Login Items.",
                                           comment: "Alert text when the login item can't be changed")
            alert.addButton(withTitle: String(localized: "Open Login Items", comment: "Alert button"))
            alert.addButton(withTitle: String(localized: "Cancel", comment: "Alert button"))
            NSApp.activate()   // accessory app: otherwise the alert can open behind other windows
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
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

// Only one copy runs at a time (e.g. login item firing while one is already open). A copy opened from
// elsewhere (a new version on a disk image) carries on, so AppMover can offer to replace the running one.
if MainActor.assumeIsolated({ AppMover.isInstalled }), let me = Bundle.main.bundleIdentifier,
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
