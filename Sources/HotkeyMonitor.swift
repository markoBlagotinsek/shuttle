import AppKit

enum TriggerKey: String {
    case option, command, both

    /// Modifiers that can start the switcher in this mode.
    var flags: [CGEventFlags] {
        switch self {
        case .option: return [.maskAlternate]
        case .command: return [.maskCommand]
        case .both: return [.maskCommand, .maskAlternate]
        }
    }

    /// Modifiers that must NOT be held alongside `flag` (so ⌘⌥Tab, ⌃⌥Tab etc. pass through).
    static func others(for flag: CGEventFlags) -> CGEventFlags {
        flag == .maskAlternate ? [.maskCommand, .maskControl] : [.maskAlternate, .maskControl]
    }
}

/// Global keyboard hook (needs Accessibility permission). Swallows the trigger chord so
/// the focused app never sees it, and drives the Switcher while it's open.
@MainActor
final class HotkeyMonitor {
    private let switcher: Switcher
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// The modifier that opened the current switcher session; releasing it commits.
    private var activeFlag: CGEventFlags = .maskAlternate

    /// Read on every key event, so kept in a stored property and refreshed when settings change.
    private(set) var trigger: TriggerKey = HotkeyMonitor.readTrigger()

    private static func readTrigger() -> TriggerKey {
        TriggerKey(rawValue: UserDefaults.standard.string(forKey: "trigger") ?? "") ?? .both
    }

    init(switcher: Switcher) {
        self.switcher = switcher
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trigger = HotkeyMonitor.readTrigger() }
        }
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: tapCallback, userInfo: ref)
        else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let flags = event.flags
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let heldTrigger = trigger.flags.first { flags.contains($0) && flags.intersection(TriggerKey.others(for: $0)).isEmpty }
        let chordHeld = heldTrigger != nil
        let shift = flags.contains(.maskShift)

        switch type {
        case .keyDown:
            if key == 48 /* Tab */ && chordHeld {
                if switcher.isActive {
                    switcher.step(shift ? -1 : 1)
                } else {
                    activeFlag = heldTrigger!
                    switcher.begin(reverse: shift)
                }
                return nil
            }
            guard switcher.isActive else { break }
            // The trigger isn't held any more: either its release was missed, or the switch is about to
            // happen. Keys typed now belong to the app, not to the switcher.
            guard flags.contains(activeFlag) else { switcher.triggerReleased(); break }
            switch key {
            case 53: switcher.cancel()                      // Esc
            case 36, 76, 49: switcher.commit()              // Return, Enter, Space
            case 123: switcher.step(-1)                     // ←
            case 124: switcher.step(1)                      // →
            case 126: switcher.stepRow(-1)                  // ↑
            case 125: switcher.stepRow(1)                   // ↓
            case 51, 117: switcher.closeSelected()          // Delete closes window (like Windows)
            case 50: switcher.step(shift ? 1 : -1)          // ` = go back
            default: break
            }
            return nil
        case .keyUp:
            if (switcher.isActive && flags.contains(activeFlag)) || (key == 48 && chordHeld) { return nil }
        case .flagsChanged:
            if switcher.isActive && !flags.contains(activeFlag) { switcher.commit() }
        default: break
        }
        return Unmanaged.passUnretained(event)
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return MainActor.assumeIsolated { monitor.handle(type, event) }
}
