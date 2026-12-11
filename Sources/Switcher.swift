import AppKit

/// Switcher state machine: begin → step/step → commit or cancel.
@MainActor
final class Switcher {
    private let panel = SwitcherPanel()
    private var windows: [SwitchableWindow] = []
    private var index = 0
    private var showTimer: DispatchWorkItem?
    private(set) var isActive = false

    var includeMinimized: Bool { UserDefaults.standard.bool(forKey: "includeMinimized") }
    var includeWindowlessApps: Bool { UserDefaults.standard.bool(forKey: "includeWindowlessApps") }

    init() {
        panel.onHover = { [weak self] i in self?.setIndex(i) }
        panel.onClick = { [weak self] i in self?.setIndex(i); self?.commit() }
        panel.onClose = { [weak self] i in self?.closeWindow(at: i) }
    }

    func begin(reverse: Bool) {
        windows = WindowManager.currentWindows(includeMinimized: includeMinimized,
                                                 includeWindowlessApps: includeWindowlessApps)
        guard !windows.isEmpty else { return }
        isActive = true
        // Like Windows: the first press selects the previously used window.
        index = windows.count > 1 ? (reverse ? windows.count - 1 : 1) : 0

        ThumbnailProvider.shared.prune(keeping: Set(windows.map(\.id)))
        panel.present(windows, selected: index)

        // A quick tap-and-release just flips to the previous window without flashing the UI.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive else { return }
            self.panel.orderFrontRegardless()
        }
        showTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)

        // Minimized/hidden windows are attempted too; a blank result keeps the remembered preview.
        let ids = windows.filter { $0.kind != .appOnly }.map(\.id)
        let offscreen = Set(windows.filter { $0.kind == .minimized || $0.kind == .hidden }.map(\.id))
        ThumbnailProvider.shared.refresh(ids, offscreen: offscreen) { [weak self] id, img in
            guard let self, self.isActive, let i = self.windows.firstIndex(where: { $0.id == id }) else { return }
            self.panel.setThumbnail(at: i, img)
        }
    }

    func step(_ delta: Int) {
        guard isActive, !windows.isEmpty else { return }
        setIndex(((index + delta) % windows.count + windows.count) % windows.count)
    }

    func stepRow(_ dir: Int) {
        guard isActive else { return }
        let target = index + dir * panel.columns
        if windows.indices.contains(target) { setIndex(target) }
    }

    func commit() {
        guard isActive else { return }
        let target = windows.indices.contains(index) ? windows[index] : nil
        finish()
        if let target { WindowManager.focus(target) }
    }

    func cancel() {
        guard isActive else { return }
        finish()
    }

    func closeSelected() { closeWindow(at: index) }

    // MARK: private

    private func setIndex(_ i: Int) {
        guard windows.indices.contains(i) else { return }
        index = i
        panel.select(i)
    }

    private func closeWindow(at i: Int) {
        guard isActive, windows.indices.contains(i) else { return }
        WindowManager.close(windows[i])
        windows.remove(at: i)
        if windows.isEmpty { cancel(); return }
        index = min(i, windows.count - 1)
        panel.present(windows, selected: index)
    }

    private func finish() {
        isActive = false
        showTimer?.cancel()
        showTimer = nil
        panel.orderOut(nil)
    }
}
