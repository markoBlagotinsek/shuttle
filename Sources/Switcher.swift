import AppKit

/// Switcher state machine: begin → step/step → commit or cancel.
///
/// `begin` returns at once: the window list (which asks every app over Accessibility and can be slow)
/// is built on a background queue, so the event-tap callback never waits on it. Keys pressed before
/// the list arrives are remembered and applied when it does.
@MainActor
final class Switcher {
    private let panel = SwitcherPanel()
    private var windows: [SwitchableWindow] = []
    private var index = 0
    private var showTimer: DispatchWorkItem?
    private(set) var isActive = false

    // Loading state between `begin` and the window list arriving.
    private var loaded = false
    private var generation = 0
    private var reverseStart = false
    private var pendingDelta = 0
    private var commitWhenLoaded = false
    private var beganAt = Date()

    /// Delay before the panel appears, so a quick tap-and-release flips windows without flashing the UI.
    private static let showDelay: TimeInterval = 0.12

    var includeMinimized: Bool { UserDefaults.standard.bool(forKey: "includeMinimized") }
    var includeWindowlessApps: Bool { UserDefaults.standard.bool(forKey: "includeWindowlessApps") }

    init() {
        panel.onHover = { [weak self] i in self?.setIndex(i) }
        panel.onClick = { [weak self] i in self?.setIndex(i); self?.commit() }
        panel.onClose = { [weak self] i in self?.closeWindow(at: i) }
    }

    func begin(reverse: Bool) {
        isActive = true
        loaded = false
        reverseStart = reverse
        pendingDelta = 0
        commitWhenLoaded = false
        beganAt = Date()
        generation += 1
        let gen = generation
        let includeMinimized = includeMinimized, includeWindowlessApps = includeWindowlessApps
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let list = WindowManager.currentWindows(includeMinimized: includeMinimized,
                                                    includeWindowlessApps: includeWindowlessApps)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.didLoad(list, generation: gen) }
            }
        }
    }

    func step(_ delta: Int) {
        guard isActive else { return }
        guard loaded else { pendingDelta += delta; return }
        guard !windows.isEmpty else { return }
        setIndex(wrap(index + delta))
    }

    func stepRow(_ dir: Int) {
        guard isActive, loaded else { return }
        let target = index + dir * panel.columns
        if windows.indices.contains(target) { setIndex(target) }
    }

    func commit() {
        guard isActive else { return }
        guard loaded else { commitWhenLoaded = true; return }
        let target = windows.indices.contains(index) ? windows[index] : nil
        finish()
        // Focusing talks to the target app over Accessibility; a hung app must not stall the key tap.
        if let target {
            DispatchQueue.global(qos: .userInteractive).async { WindowManager.focus(target) }
        }
    }

    /// A key arrived without the trigger held. An open panel closes; a switch still loading goes ahead.
    func triggerReleased() {
        if loaded { cancel() } else { commit() }
    }

    func cancel() {
        guard isActive else { return }
        finish()
    }

    func closeSelected() {
        guard loaded else { return }
        closeWindow(at: index)
    }

    // MARK: private

    private func didLoad(_ list: [SwitchableWindow], generation gen: Int) {
        guard gen == generation, isActive, !loaded else { return }
        windows = list
        guard !windows.isEmpty else { finish(); return }
        loaded = true
        // Like Windows: the first press selects the previously used window.
        let start = windows.count > 1 ? (reverseStart ? windows.count - 1 : 1) : 0
        index = wrap(start + pendingDelta)
        if commitWhenLoaded { commit(); return }

        ThumbnailProvider.shared.prune(keeping: Set(windows.map(\.id)))
        guard panel.present(windows, selected: index) else { finish(); return }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive else { return }
            self.panel.orderFrontRegardless()
        }
        showTimer = work
        let remaining = max(0, Self.showDelay - Date().timeIntervalSince(beganAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)

        // Minimized/hidden windows are attempted too; a blank result keeps the remembered preview.
        let ids = windows.filter { $0.kind != .appOnly && $0.kind != .elsewhere }.map(\.id)
        let offscreen = Set(windows.filter { $0.kind == .minimized || $0.kind == .hidden }.map(\.id))
        ThumbnailProvider.shared.refresh(ids, offscreen: offscreen) { [weak self] id, img in
            guard let self, self.isActive, let i = self.windows.firstIndex(where: { $0.id == id }) else { return }
            self.panel.setThumbnail(at: i, img)
        }
    }

    private func wrap(_ i: Int) -> Int {
        let n = max(windows.count, 1)
        return ((i % n) + n) % n
    }

    private func setIndex(_ i: Int) {
        guard windows.indices.contains(i) else { return }
        index = i
        panel.select(i)
    }

    private func closeWindow(at i: Int) {
        guard isActive, loaded, windows.indices.contains(i) else { return }
        // Its windows are open on another Space and can't be closed from here (and it must not quit).
        guard windows[i].kind != .elsewhere else { NSSound.beep(); return }
        WindowManager.close(windows[i])
        windows.remove(at: i)
        if windows.isEmpty { cancel(); return }
        index = min(i, windows.count - 1)
        if !panel.present(windows, selected: index) { cancel() }
    }

    private func finish() {
        isActive = false
        loaded = false
        showTimer?.cancel()
        showTimer = nil
        panel.orderOut(nil)
    }
}
