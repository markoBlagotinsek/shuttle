import AppKit
import ScreenCaptureKit
import os

private let log = Logger(subsystem: "local.Shuttle", category: "thumbnails")

/// Window previews via ScreenCaptureKit.
///
/// macOS can't render a minimized (or hidden) window, so a live capture of one is usually blank.
/// To still show a preview for those, the provider keeps a "last seen" image of every window:
///  - it refreshes the frontmost app's windows when apps switch, and every 20 s while the screen
///    is awake, so a window you minimize already has a recent picture;
///  - it saves those pictures to ~/Library/Caches/Shuttle/previews, so they survive restarts.
/// All disk reads and writes happen off the main thread.
@MainActor
final class ThumbnailProvider {
    static let shared = ThumbnailProvider()

    static let maxPixel: CGFloat = CardView.thumbSize.width * 1.2

    private var cache: [CGWindowID: CGImage] = [:]
    private var timer: Timer?
    private var lastCapture: (pid: pid_t, at: Date)?
    /// Above this many remembered previews, ones for windows that no longer exist are dropped.
    private static let cacheLimit = 60
    private nonisolated static let diskDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Shuttle/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private nonisolated static let ioQueue = DispatchQueue(label: "Shuttle.thumbnails.io", qos: .utility)

    /// Memory only: the disk cache is loaded in the background at launch (`preloadFromDisk`).
    func cached(_ id: CGWindowID) -> CGImage? { cache[id] }

    /// Reads the previews saved by earlier runs, without touching the main thread.
    private func preloadFromDisk() {
        Self.ioQueue.async {
            let files = (try? FileManager.default.contentsOfDirectory(at: Self.diskDir, includingPropertiesForKeys: nil)) ?? []
            var loaded: [(CGWindowID, CGImage)] = []
            for f in files {
                guard let id = CGWindowID(f.deletingPathExtension().lastPathComponent),
                      let src = CGImageSourceCreateWithURL(f as CFURL, nil),
                      // Decode now, on this queue, rather than lazily on the main thread at first draw.
                      let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                else { continue }
                loaded.append((id, img))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let provider = ThumbnailProvider.shared
                    // A fresh capture made meanwhile wins over the saved one.
                    for (id, img) in loaded where provider.cache[id] == nil { provider.cache[id] = img }
                }
            }
        }
    }

    // MARK: background "last seen" capturing

    func startBackgroundCapture() {
        preloadFromDisk()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ThumbnailProvider.shared.captureFrontmostApp(after: 0.4) }
        }
        // Stop the periodic refresh while the screen is asleep or locked, and the user is away.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ThumbnailProvider.shared.stopTimer() }
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ThumbnailProvider.shared.startTimer() }
            }
        }
        startTimer()
        captureFrontmostApp(after: 1)
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 20, repeats: true) { _ in
            MainActor.assumeIsolated { ThumbnailProvider.shared.captureFrontmostApp(after: 0, periodic: true) }
        }
        t.tolerance = 5 // lets macOS batch the wake-up with others
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func captureFrontmostApp(after delay: TimeInterval, periodic: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  pid != ProcessInfo.processInfo.processIdentifier else { return }
            // The periodic refresh skips an app that was just captured on switching to it.
            if periodic, let last = self.lastCapture, last.pid == pid, Date().timeIntervalSince(last.at) < 15 { return }
            let ids = WindowManager.onScreenWindowIDs(pid: pid)
            guard !ids.isEmpty else { return }
            self.lastCapture = (pid, Date())
            self.refresh(ids, offscreen: []) { _, _ in }
            self.trimCacheIfNeeded()
        }
    }

    /// The switcher prunes on every open; between opens the background capture keeps adding
    /// windows, so drop previews of windows that are gone once there are too many.
    private func trimCacheIfNeeded() {
        guard cache.count > Self.cacheLimit else { return }
        Self.ioQueue.async {
            let alive = Set(WindowManager.allWindowIDs())
            guard !alive.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let provider = ThumbnailProvider.shared
                    provider.cache = provider.cache.filter { alive.contains($0.key) }
                }
            }
        }
    }

    // MARK: capture

    /// Whether Screen Recording is granted, checked live and without ever prompting.
    /// `CGPreflightScreenCaptureAccess()` keeps its first answer for the whole process, so after the
    /// user grants access we also look at other apps' window titles, which macOS only reveals then.
    private nonisolated(unsafe) static var screenAccessGranted = false

    static var hasScreenAccess: Bool {
        // Permission can't be revoked without relaunching the app, so a yes is remembered.
        if screenAccessGranted { return true }
        if CGPreflightScreenCaptureAccess() { screenAccessGranted = true; return true }
        let me = getpid()
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                       as? [[String: Any]]) ?? []
        let granted = windows.contains { w in
            (w[kCGWindowOwnerPID as String] as? pid_t) != me
                && (w[kCGWindowLayer as String] as? Int) == 0
                && !((w[kCGWindowName as String] as? String) ?? "").isEmpty
        }
        if granted { screenAccessGranted = true }
        return granted
    }

    /// Capture fresh images. Windows in `offscreen` (minimized/hidden) are attempted too, but a
    /// blank result is discarded so the remembered preview stays. `onImage` runs on the main actor.
    func refresh(_ ids: [CGWindowID], offscreen: Set<CGWindowID>,
                 onImage: @escaping @MainActor (CGWindowID, CGImage) -> Void) {
        let wanted = Set(ids)
        guard !wanted.isEmpty else { return }
        // Never touch ScreenCaptureKit without permission: each call would make macOS show its
        // Screen Recording pop-up again (the background capture runs every few seconds).
        guard Self.hasScreenAccess else { return }
        let maxPixel = Self.maxPixel
        let pixelScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        // Listing only on-screen windows is much cheaper; off-screen ones are needed only when asked for.
        let onScreenOnly = offscreen.isEmpty
        // Detached: decoding, the blank check and the JPEG write stay off the main thread.
        Task.detached {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
            else { return }
            let targets = content.windows.filter { wanted.contains($0.windowID) }
            await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
                for w in targets {
                    group.addTask {
                        let filter = SCContentFilter(desktopIndependentWindow: w)
                        let cfg = SCStreamConfiguration()
                        let scale = min(1, maxPixel / max(w.frame.width, w.frame.height, 1)) * pixelScale
                        cfg.width = max(1, Int(w.frame.width * scale))
                        cfg.height = max(1, Int(w.frame.height * scale))
                        cfg.showsCursor = false
                        cfg.ignoreShadowsSingleWindow = true
                        let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                        return (w.windowID, img)
                    }
                }
                for await (id, img) in group {
                    guard let img else { continue }
                    let wasOffscreen = offscreen.contains(id)
                    if wasOffscreen && Self.isBlank(img) {
                        log.info("window \(id) offscreen capture blank; keeping remembered preview")
                        continue
                    }
                    if wasOffscreen { log.info("window \(id) offscreen capture OK") }
                    Self.saveToDisk(img, id: id)
                    await MainActor.run {
                        self.cache[id] = img
                        onImage(id, img)
                    }
                }
            }
        }
    }

    /// Drop memory + disk previews of windows that no longer exist.
    func prune(keeping ids: Set<CGWindowID>) {
        cache = cache.filter { ids.contains($0.key) }
        Self.ioQueue.async {
            let alive = Set(WindowManager.allWindowIDs())
            guard !alive.isEmpty,
                  let files = try? FileManager.default.contentsOfDirectory(at: Self.diskDir, includingPropertiesForKeys: nil)
            else { return }
            for f in files {
                if let id = CGWindowID(f.deletingPathExtension().lastPathComponent), !alive.contains(id) {
                    try? FileManager.default.removeItem(at: f)
                }
            }
        }
    }

    /// Writes on the serial I/O queue so a prune and a save never race on the same file.
    nonisolated private static func saveToDisk(_ img: CGImage, id: CGWindowID) {
        let url = diskDir.appendingPathComponent("\(id).jpg")
        ioQueue.async {
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
    }

    /// True when nearly every sampled pixel is transparent or black (what a non-rendered window gives).
    nonisolated private static func isBlank(_ img: CGImage) -> Bool {
        let w = 32, h = 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var lit = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 25 && (Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])) > 30 {
            lit += 1
        }
        return lit < (w * h) / 20
    }
}
