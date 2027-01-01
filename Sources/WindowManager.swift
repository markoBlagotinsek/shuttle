import AppKit
import ApplicationServices

/// One entry in the switcher: a window, or a running app that has no window to show
/// (`appOnly`: it has none; `elsewhere`: they're on another Space or left out by the settings).
struct SwitchableWindow {
    enum Kind { case normal, minimized, hidden, elsewhere, appOnly }

    let id: CGWindowID          // for .elsewhere and .appOnly a synthetic id that never clashes with a real window
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage
    let frame: CGRect
    var kind: Kind = .normal

}

// MARK: - Private APIs (resolved at runtime so a missing symbol never crashes the app)

private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
private typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
private typealias SetFrontProcessFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
private typealias PostEventRecordFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError

private typealias MainConnectionFn = @convention(c) () -> Int32
private typealias SpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

private enum Private {
    static let hi = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
    static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    static func sym<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as: T.Type) -> T? {
        let h = handle ?? UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    static let axGetWindow = sym(hi, "_AXUIElementGetWindow", as: AXGetWindowFn.self)
    static let getProcessForPID = sym(hi, "GetProcessForPID", as: GetProcessForPIDFn.self)
    static let setFrontProcess = sym(sky, "_SLPSSetFrontProcessWithOptions", as: SetFrontProcessFn.self)
    static let mainConnection = sym(sky, "CGSMainConnectionID", as: MainConnectionFn.self)
    static let spacesForWindows = sym(sky, "CGSCopySpacesForWindows", as: SpacesForWindowsFn.self)
    static let postEventRecord = sym(sky, "SLPSPostEventRecordTo", as: PostEventRecordFn.self)
}

enum WindowManager {

    /// Visible windows first, in front-to-back (≈ most-recently-used) order like Windows' Alt+Tab,
    /// then minimized windows and windows of hidden apps, then running apps with no windows.
    static func currentWindows(includeMinimized: Bool, includeWindowlessApps: Bool) -> [SwitchableWindow] {
        let myPid = ProcessInfo.processInfo.processIdentifier
        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != myPid {
            apps[app.processIdentifier] = app
        }

        var result: [SwitchableWindow] = []
        var seen = Set<CGWindowID>()
        var pidsWithWindows = Set<pid_t>()

        // 1. On-screen windows, front to back.
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]]) ?? []
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let app = apps[pid],
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: bDict),
                  bounds.width > 60, bounds.height > 40
            else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            let appName = app.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
            var title = (info[kCGWindowName as String] as? String) ?? ""
            if title.isEmpty { title = appName }
            result.append(SwitchableWindow(id: id, pid: pid, title: title, appName: appName,
                                           icon: app.icon ?? NSImage(), frame: bounds))
            seen.insert(id)
            pidsWithWindows.insert(pid)
        }

        // Apps in recently-used order: those with visible windows first (by z-order), then the rest.
        let orderedApps = result.map(\.pid).reduce(into: [pid_t]()) { if !$0.contains($1) { $0.append($1) } }
            + apps.keys.filter { !pidsWithWindows.contains($0) }.sorted()

        // 2. Minimized windows and windows of hidden apps (not on screen, so only Accessibility sees them).
        if includeMinimized, AXIsProcessTrusted() {
            for pid in orderedApps {
                guard let app = apps[pid] else { continue }
                let axApp = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(axApp, 0.15) // never let a hung app stall the switcher
                for w in axWindows(axApp) {
                    guard let id = windowID(w), !seen.contains(id) else { continue }
                    let minimized = boolAttr(w, kAXMinimizedAttribute)
                    guard minimized || app.isHidden else { continue }
                    // Skip panels, sheets, palettes: only real document/app windows.
                    if let sub = stringAttr(w, kAXSubroleAttribute), sub != (kAXStandardWindowSubrole as String) { continue }
                    let appName = app.localizedName ?? "App"
                    var title = stringAttr(w, kAXTitleAttribute) ?? ""
                    if title.isEmpty { title = appName }
                    result.append(SwitchableWindow(id: id, pid: pid, title: title, appName: appName,
                                                   icon: app.icon ?? NSImage(), frame: .zero,
                                                   kind: minimized ? .minimized : .hidden))
                    seen.insert(id)
                    pidsWithWindows.insert(pid)
                }
            }
        }

        // 3. Running apps with no window listed: none at all, or only on other Spaces.
        if includeWindowlessApps {
            let elsewhere = pidsWithWindowsElsewhere(anySpace: !includeMinimized)
            for pid in orderedApps where !pidsWithWindows.contains(pid) {
                guard let app = apps[pid] else { continue }
                let appName = app.localizedName ?? "App"
                result.append(SwitchableWindow(id: CGWindowID.max - CGWindowID(UInt32(bitPattern: pid)),
                                               pid: pid, title: appName, appName: appName,
                                               icon: app.icon ?? NSImage(), frame: .zero,
                                               kind: elsewhere.contains(pid) ? .elsewhere : .appOnly))
            }
        }
        return result
    }

    /// Apps that own a real window on another Space, or on any Space when minimized windows are left out
    /// of the list. (A window that is off screen but on the current Space is closed or minimized.)
    /// Without the private call every window of a plausible size counts, so nothing is quit by mistake.
    private static func pidsWithWindowsElsewhere(anySpace: Bool) -> Set<pid_t> {
        let list = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]]) ?? []
        var pids = Set<pid_t>()
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, !pids.contains(pid),
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict), bounds.width > 60, bounds.height > 40
            else { continue }
            if let connection = Private.mainConnection, let spaces = Private.spacesForWindows {
                let found = spaces(connection(), anySpace ? 7 : 6 /* all : other Spaces */, [id] as CFArray)?.takeRetainedValue() as? [Any]
                guard found?.isEmpty == false else { continue }
            }
            pids.insert(pid)
        }
        return pids
    }

    /// Normal-layer, on-screen windows of one app (for background preview capture).
    static func onScreenWindowIDs(pid: pid_t) -> [CGWindowID] {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]]) ?? []
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) == pid else { return nil }
            return info[kCGWindowNumber as String] as? CGWindowID
        }
    }

    /// Every window that currently exists (on screen, minimized, hidden or on other Spaces).
    static func allWindowIDs() -> [CGWindowID] {
        let list = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
    }

    /// Bring exactly this window to the front and give it focus (un-hiding / un-minimizing as needed).
    static func focus(_ win: SwitchableWindow) {
        let app = NSRunningApplication(processIdentifier: win.pid)

        if win.kind == .appOnly || win.kind == .elsewhere {
            // Re-open the app the way clicking its Dock icon does (most apps then open a window,
            // and macOS moves to the Space their windows are on).
            if let url = app?.bundleURL {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            } else {
                app?.activate()
            }
            return
        }

        if app?.isHidden == true { app?.unhide() }

        let axApp = AXUIElementCreateApplication(win.pid)
        let axWin = axWindows(axApp).first { windowID($0) == win.id }

        if let axWin, boolAttr(axWin, kAXMinimizedAttribute) {
            AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        var psn = ProcessSerialNumber()
        if let getPSN = Private.getProcessForPID, getPSN(win.pid, &psn) == noErr,
           let setFront = Private.setFrontProcess {
            _ = setFront(&psn, win.id, 0x200) // kCPSUserGenerated
            makeKeyWindow(&psn, win.id)
        } else {
            app?.activate()
        }

        if let axWin {
            AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
        }
    }

    static func close(_ win: SwitchableWindow) {
        if win.kind == .appOnly {
            NSRunningApplication(processIdentifier: win.pid)?.terminate()
            return
        }
        let axApp = AXUIElementCreateApplication(win.pid)
        guard let axWin = axWindows(axApp).first(where: { windowID($0) == win.id }) else { return }
        var btn: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWin, kAXCloseButtonAttribute as CFString, &btn) == .success, let btn {
            AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString)
        }
    }

    // MARK: helpers

    private static func makeKeyWindow(_ psn: inout ProcessSerialNumber, _ wid: CGWindowID) {
        guard let post = Private.postEventRecord else { return }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        var w = wid
        withUnsafeBytes(of: &w) { raw in
            for i in 0..<4 { bytes[0x3c + i] = raw[i] }
        }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01
        _ = bytes.withUnsafeMutableBufferPointer { post(&psn, $0.baseAddress!) }
        bytes[0x08] = 0x02
        _ = bytes.withUnsafeMutableBufferPointer { post(&psn, $0.baseAddress!) }
    }

    private static func axWindows(_ app: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    static func windowID(_ el: AXUIElement) -> CGWindowID? {
        guard let fn = Private.axGetWindow else { return nil }
        var id: CGWindowID = 0
        return fn(el, &id) == .success ? id : nil
    }

    private static func boolAttr(_ el: AXUIElement, _ attr: String) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
        return (v as? Bool) ?? false
    }

    private static func stringAttr(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }
}
