import AppKit

// MARK: - Card

@MainActor
final class CardView: NSView {
    static let thumbSize = NSSize(width: 220, height: 138)
    static let headerHeight: CGFloat = 30
    static let pad: CGFloat = 8
    static var size: NSSize { NSSize(width: thumbSize.width + pad * 2, height: thumbSize.height + headerHeight + pad) }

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
    private var hovered = false { didSet { closeButton.isHidden = !hovered } }

    var isSelected = false { didSet { updateLook() } }

    init(window: SwitchableWindow, index: Int, scale: CGFloat) {
        self.index = index
        let s = CardView.size
        super.init(frame: NSRect(x: 0, y: 0, width: s.width * scale, height: s.height * scale))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 2

        let pad = CardView.pad * scale
        let header = CardView.headerHeight * scale
        let w = bounds.width, h = bounds.height

        iconView.image = window.icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.frame = NSRect(x: pad, y: h - header + (header - 20 * scale) / 2, width: 20 * scale, height: 20 * scale)
        addSubview(iconView)

        switch window.kind {
        case .normal: titleLabel.stringValue = window.title
        case .minimized: titleLabel.stringValue = "\(window.title) (minimized)"
        case .hidden: titleLabel.stringValue = "\(window.title) (hidden)"
        case .appOnly: titleLabel.stringValue = "\(window.title) (no windows)"
        }
        // Windows that aren't on screen look slightly faded, like a paused preview.
        let offscreen = window.kind != .normal
        thumbView.alphaValue = offscreen ? 0.7 : 1
        bigIconView.alphaValue = offscreen ? 0.75 : 1
        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 12.5 * max(scale, 0.8), weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.toolTip = "\(window.appName) — \(window.title)"
        let labelX = iconView.frame.maxX + 6 * scale
        titleLabel.frame = NSRect(x: labelX, y: iconView.frame.minY + 1, width: w - labelX - pad - 22 * scale, height: 18 * scale)
        addSubview(titleLabel)

        closeButton.title = "✕"
        closeButton.isBordered = false
        closeButton.font = .systemFont(ofSize: 12 * max(scale, 0.8), weight: .bold)
        closeButton.contentTintColor = .white
        closeButton.frame = NSRect(x: w - pad - 20 * scale, y: iconView.frame.minY, width: 20 * scale, height: 20 * scale)
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 3
        closeButton.layer?.backgroundColor = NSColor(calibratedRed: 0.85, green: 0.15, blue: 0.15, alpha: 0.9).cgColor
        addSubview(closeButton)

        let thumbRect = NSRect(x: pad, y: pad, width: w - pad * 2, height: h - header - pad)
        thumbView.frame = thumbRect
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.imageAlignment = .alignCenter
        addSubview(thumbView)

        bigIconView.image = window.icon
        bigIconView.imageScaling = .scaleProportionallyUpOrDown
        let iconSide = min(72 * scale, thumbRect.height * 0.7)
        bigIconView.frame = NSRect(x: thumbRect.midX - iconSide / 2, y: thumbRect.midY - iconSide / 2, width: iconSide, height: iconSide)
        addSubview(bigIconView)

        updateLook()
    }

    required init?(coder: NSCoder) { fatalError() }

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
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateLook() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateLook() }
    override func mouseMoved(with event: NSEvent) { if !hovered { hovered = true }; onHover?(index) }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) { onClick?(index) }
    }
    override func mouseDown(with event: NSEvent) {}

    @objc private func closeClicked() { onClose?(index) }
}

// MARK: - Panel

@MainActor
final class SwitcherPanel: NSPanel {
    private let blur = NSVisualEffectView()
    private var cards: [CardView] = []
    private(set) var columns = 1

    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?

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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present(_ windows: [SwitchableWindow], selected: Int) {
        cards.forEach { $0.removeFromSuperview() }
        cards.removeAll()

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let vis = screen.visibleFrame
        let outer: CGFloat = 16, gap: CGFloat = 6
        let base = CardView.size

        // Find a scale and column count that fits the screen (wraps into rows like Windows).
        let n = max(windows.count, 1)
        var scale: CGFloat = 1
        var cols = 1, rows = 1
        while true {
            let cw = base.width * scale, ch = base.height * scale
            cols = max(1, min(n, Int((vis.width * 0.92 - outer * 2 + gap) / (cw + gap))))
            rows = Int(ceil(Double(n) / Double(cols)))
            let totalH = CGFloat(rows) * ch + CGFloat(rows - 1) * gap + outer * 2
            if totalH <= vis.height * 0.9 || scale <= 0.45 { break }
            scale -= 0.05
        }
        columns = cols
        let cw = base.width * scale, ch = base.height * scale
        let width = CGFloat(cols) * cw + CGFloat(cols - 1) * gap + outer * 2
        let height = CGFloat(rows) * ch + CGFloat(rows - 1) * gap + outer * 2

        for (i, w) in windows.enumerated() {
            let card = CardView(window: w, index: i, scale: scale)
            let row = i / cols, col = i % cols
            // Center a partially-filled last row.
            let inRow = row == rows - 1 ? n - row * cols : cols
            let rowWidth = CGFloat(inRow) * cw + CGFloat(inRow - 1) * gap
            let x0 = (width - rowWidth) / 2
            card.frame.origin = NSPoint(x: x0 + CGFloat(col) * (cw + gap),
                                        y: height - outer - ch - CGFloat(row) * (ch + gap))
            card.setThumbnail(ThumbnailProvider.shared.cached(w.id))
            card.onHover = { [weak self] in self?.onHover?($0) }
            card.onClick = { [weak self] in self?.onClick?($0) }
            card.onClose = { [weak self] in self?.onClose?($0) }
            blur.addSubview(card)
            cards.append(card)
        }

        let frame = NSRect(x: vis.midX - width / 2, y: vis.midY - height / 2, width: width, height: height)
        setFrame(frame, display: false)
        select(selected)
    }

    func select(_ index: Int) {
        for (i, c) in cards.enumerated() { c.isSelected = i == index }
    }

    func setThumbnail(at index: Int, _ img: CGImage) {
        guard cards.indices.contains(index) else { return }
        cards[index].setThumbnail(img)
    }
}
