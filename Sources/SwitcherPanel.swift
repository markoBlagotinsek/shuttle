import AppKit

// MARK: - Card

@MainActor
final class CardView: NSView {
    static let thumbSize = NSSize(width: 220, height: 138)
    static let headerHeight: CGFloat = 30
    static let pad: CGFloat = 8
    static var size: NSSize { NSSize(width: thumbSize.width + pad * 2, height: thumbSize.height + headerHeight + pad) }
    /// Text and header controls never shrink below this, even when the cards do.
    static let minTextScale: CGFloat = 0.8

    let index: Int
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let thumbView = NSImageView()
    private let bigIconView = NSImageView()
    private let closeButton = NSButton()
    private var tracking: NSTrackingArea?
    private var hovered = false {
        didSet { closeButton.isHidden = !hovered; updateLook() }
    }

    var isSelected = false { didSet { updateLook() } }

    init(window: SwitchableWindow, index: Int, scale: CGFloat) {
        self.index = index
        let s = CardView.size
        super.init(frame: NSRect(x: 0, y: 0, width: s.width * scale, height: s.height * scale))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 2

        // Thumbnail area follows the card scale; the header (icon, title, close) keeps a readable size.
        let t = max(scale, CardView.minTextScale)
        let pad = CardView.pad * scale
        let header = CardView.headerHeight * t
        let w = bounds.width, h = bounds.height
        let iconSide = 20 * t

        iconView.image = window.icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.frame = NSRect(x: pad, y: h - header + (header - iconSide) / 2, width: iconSide, height: iconSide)
        iconView.setAccessibilityElement(false)
        addSubview(iconView)

        let title = CardView.displayTitle(window)
        // Windows that aren't on screen look slightly faded, like a paused preview.
        let offscreen = window.kind != .normal
        thumbView.alphaValue = offscreen ? 0.7 : 1
        bigIconView.alphaValue = offscreen ? 0.75 : 1
        titleLabel.stringValue = title
        titleLabel.textColor = .white
        let titleFont = NSFont.systemFont(ofSize: 12.5 * t, weight: .medium)
        titleLabel.font = titleFont
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.toolTip = "\(window.appName) — \(window.title)"
        titleLabel.setAccessibilityElement(false)
        let labelX = iconView.frame.maxX + 6 * t
        let labelH = ceil(titleFont.ascender - titleFont.descender + titleFont.leading) + 2
        titleLabel.frame = NSRect(x: labelX, y: iconView.frame.midY - labelH / 2,
                                  width: w - labelX - pad - iconSide - 2 * t, height: labelH)
        addSubview(titleLabel)

        let closeLabel = String(localized: "Close Window", comment: "Close button on a switcher card")
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: closeLabel)?
            .withSymbolConfiguration(.init(pointSize: 10 * t, weight: .bold))
        closeButton.imagePosition = .imageOnly
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.toolTip = closeLabel
        closeButton.setAccessibilityLabel(closeLabel)
        closeButton.frame = NSRect(x: w - pad - iconSide, y: iconView.frame.minY, width: iconSide, height: iconSide)
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 3
        closeButton.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.9).cgColor
        addSubview(closeButton)

        let thumbRect = NSRect(x: pad, y: pad, width: w - pad * 2, height: max(1, h - header - pad))
        thumbView.frame = thumbRect
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.imageAlignment = .alignCenter
        thumbView.setAccessibilityElement(false)
        addSubview(thumbView)

        bigIconView.image = window.icon
        bigIconView.imageScaling = .scaleProportionallyUpOrDown
        let bigSide = min(72 * scale, thumbRect.height * 0.7)
        bigIconView.frame = NSRect(x: thumbRect.midX - bigSide / 2, y: thumbRect.midY - bigSide / 2, width: bigSide, height: bigSide)
        bigIconView.setAccessibilityElement(false)
        addSubview(bigIconView)

        // VoiceOver: the whole card is one button named "App, Title".
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(window.appName == window.title ? title : "\(window.appName), \(title)")

        updateLook()
    }

    required init?(coder: NSCoder) { fatalError("CardView is created in code only") }

    /// Title with the window's state, e.g. "Notes (minimized)".
    static func displayTitle(_ window: SwitchableWindow) -> String {
        switch window.kind {
        case .normal: return window.title
        case .minimized: return String(localized: "\(window.title) (minimized)", comment: "Switcher card: minimized window")
        case .hidden: return String(localized: "\(window.title) (hidden)", comment: "Switcher card: window of a hidden app")
        case .elsewhere: return String(localized: "\(window.title) (windows elsewhere)", comment: "Switcher card: app whose windows are on another Space or left out of the list")
        case .appOnly: return String(localized: "\(window.title) (no windows)", comment: "Switcher card: running app with no windows")
        }
    }

    func setThumbnail(_ img: CGImage?) {
        guard let img else { return }
        thumbView.image = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        bigIconView.isHidden = true
    }

    private func updateLook() {
        layer?.borderColor = isSelected ? NSColor.white.withAlphaComponent(0.95).cgColor : NSColor.clear.cgColor
        layer?.backgroundColor = isSelected ? NSColor.white.withAlphaComponent(0.16).cgColor
                                            : (hovered ? NSColor.white.withAlphaComponent(0.07).cgColor : NSColor.clear.cgColor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseMoved(with event: NSEvent) { if !hovered { hovered = true }; onHover?(index) }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) { onClick?(index) }
    }
    override func mouseDown(with event: NSEvent) {}
    override func accessibilityPerformPress() -> Bool { onClick?(index); return true }

    @objc private func closeClicked() { onClose?(index) }
}

/// Top-down coordinates for the card grid, so it starts scrolled to the first row.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Panel

@MainActor
final class SwitcherPanel: NSPanel {
    private let blur = NSVisualEffectView()
    private let scrollView = NSScrollView()
    private let grid = FlippedView()
    private var cards: [CardView] = []
    private var selectedIndex = -1
    private(set) var columns = 1

    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?

    private static let outer: CGFloat = 16
    private static let gap: CGFloat = 6
    private static let minScale: CGFloat = 0.45

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)

        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 10
        blur.layer?.masksToBounds = true
        contentView = blur

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.autoresizingMask = [.width, .height]
        scrollView.documentView = grid
        blur.addSubview(scrollView)

        setAccessibilityLabel(String(localized: "Window switcher", comment: "VoiceOver name of the switcher panel"))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Lays out one card per window on the screen under the mouse. Returns false when there's no screen to use.
    @discardableResult
    func present(_ windows: [SwitchableWindow], selected: Int) -> Bool {
        cards.forEach { $0.removeFromSuperview() }
        cards.removeAll()
        selectedIndex = -1

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main ?? NSScreen.screens.first
        else { return false }
        let vis = screen.visibleFrame
        let outer = Self.outer, gap = Self.gap
        let base = CardView.size
        let maxHeight = vis.height * 0.9

        // Find a scale and column count that fits the screen (wraps into rows like Windows).
        let n = max(windows.count, 1)
        var scale: CGFloat = 1
        var cols = 1, rows = 1
        while true {
            let cw = base.width * scale, ch = base.height * scale
            cols = max(1, min(n, Int((vis.width * 0.92 - outer * 2 + gap) / (cw + gap))))
            rows = Int(ceil(Double(n) / Double(cols)))
            let totalH = CGFloat(rows) * ch + CGFloat(rows - 1) * gap + outer * 2
            if totalH <= maxHeight || scale <= Self.minScale { break }
            scale -= 0.05
        }
        columns = cols
        let cw = base.width * scale, ch = base.height * scale
        let width = CGFloat(cols) * cw + CGFloat(cols - 1) * gap + outer * 2
        let contentHeight = CGFloat(rows) * ch + CGFloat(rows - 1) * gap + outer * 2
        // Even the smallest cards don't fit: cap the panel and let the grid scroll.
        let height = min(contentHeight, maxHeight)

        grid.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
        for (i, w) in windows.enumerated() {
            let card = CardView(window: w, index: i, scale: scale)
            let row = i / cols, col = i % cols
            // Center a partially-filled last row.
            let inRow = row == rows - 1 ? n - row * cols : cols
            let rowWidth = CGFloat(inRow) * cw + CGFloat(inRow - 1) * gap
            let x0 = (width - rowWidth) / 2
            card.frame.origin = NSPoint(x: x0 + CGFloat(col) * (cw + gap), y: outer + CGFloat(row) * (ch + gap))
            card.setThumbnail(ThumbnailProvider.shared.cached(w.id))
            card.onHover = { [weak self] in self?.onHover?($0) }
            card.onClick = { [weak self] in self?.onClick?($0) }
            card.onClose = { [weak self] in self?.onClose?($0) }
            grid.addSubview(card)
            cards.append(card)
        }

        let frame = NSRect(x: vis.midX - width / 2, y: vis.midY - height / 2, width: width, height: height)
        setFrame(frame, display: false)
        scrollView.frame = blur.bounds
        grid.scroll(.zero)
        select(selected)
        return true
    }

    func select(_ index: Int) {
        // Hover calls this on every mouse move; only react to a real change.
        guard index != selectedIndex else { return }
        selectedIndex = index
        for (i, c) in cards.enumerated() { c.isSelected = i == index }
        guard cards.indices.contains(index) else { return }
        let card = cards[index]
        grid.scrollToVisible(card.frame.insetBy(dx: 0, dy: -Self.outer))
        // The panel never takes focus, so tell VoiceOver which window is selected.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: card.accessibilityLabel() ?? "",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func setThumbnail(at index: Int, _ img: CGImage) {
        guard cards.indices.contains(index) else { return }
        cards[index].setThumbnail(img)
    }
}
