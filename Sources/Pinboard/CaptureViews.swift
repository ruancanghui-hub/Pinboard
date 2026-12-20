import AppKit

enum CaptureMode {
    case region, window, scroll
}

private func captureInk(_ text: Bool) -> NSColor {
    text
        ? NSColor(srgbRed: 0.035, green: 0.53, blue: 1, alpha: 1)
        : NSColor(srgbRed: 1, green: 0.48, blue: 0.09, alpha: 1)
}

@MainActor
final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(rect: NSRect, content: NSView, floating: Bool = false) {
        super.init(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = floating
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + (floating ? 1 : 0))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isMovableByWindowBackground = floating
        contentView = content
    }
}

/// A lightweight layer-backed companion to the crosshair, never a hit target.
@MainActor
private final class CaptureMarker: NSView {
    var textMode = false { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let ink = captureInk(textMode)
        let track = NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 8), xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 5
        shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.shadowColor = .black.withAlphaComponent(0.28)
        shadow.set()
        ink.setFill()
        track.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.34).setStroke()
        track.lineWidth = 0.7
        track.stroke()
        for text in [true, false] {
            let active = text == textMode
            let button = NSRect(x: 9.5, y: text ? 33 : 9.5, width: 17, height: 21.5)
            if active {
                NSColor.white.withAlphaComponent(0.98).setFill()
                NSBezierPath(roundedRect: button, xRadius: 8.5, yRadius: 8.5).fill()
            }
            let color = active ? ink : NSColor.white.withAlphaComponent(0.87)
            if text {
                let letter = NSAttributedString(
                    string: "T",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: color,
                    ])
                letter.draw(
                    at: CGPoint(
                        x: button.midX - letter.size().width / 2, y: button.midY - letter.size().height / 2))
            } else {
                let style = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                    .applying(.init(paletteColors: [color]))
                if let icon = NSImage(systemSymbolName: "photo", accessibilityDescription: "图片")?
                    .withSymbolConfiguration(style)
                {
                    icon.draw(in: CGRect(x: button.midX - 6.5, y: button.midY - 5.5, width: 13, height: 11))
                }
            }
        }
    }
}

@MainActor
final class CaptureCanvas: NSView {
    var still: NSImage?
    var selection: NSRect? { didSet { needsDisplay = true } }
    var badge = "" { didSet { needsDisplay = true } }
    var isScrolling = false
    var windowMode = false { didSet { window?.invalidateCursorRects(for: self) } }
    var input: ((NSEvent) -> Void)?
    private let marker = CaptureMarker(frame: NSRect(x: 0, y: 0, width: 36, height: 64))
    var textMode = false {
        didSet {
            marker.textMode = textMode
            if selection != nil { needsDisplay = true }
        }
    }
    func follow(_ point: NSPoint?) {
        guard let point, bounds.contains(point) else {
            marker.isHidden = true
            return
        }
        if marker.superview == nil {
            marker.wantsLayer = true
            addSubview(marker)
        }
        let x = point.x + 44 <= bounds.maxX ? point.x + 8 : point.x - 44
        let y = min(bounds.maxY - 64, max(0, point.y - 32))
        marker.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        marker.isHidden = false
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { input?(event) }
    override func mouseDown(with event: NSEvent) { input?(event) }
    override func mouseDragged(with event: NSEvent) { input?(event) }
    override func mouseUp(with event: NSEvent) { input?(event) }
    override func rightMouseDown(with event: NSEvent) { input?(event) }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: windowMode ? .pointingHand : .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        still?.draw(
            in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.none.rawValue])
        guard let r = selection, r.width > 1, r.height > 1, r.intersects(bounds) else { return }

        let accent = captureInk(textMode)
        let edge = NSBezierPath(rect: r.insetBy(dx: -0.75, dy: -0.75))
        edge.lineWidth = 1.5
        if isScrolling { edge.setLineDash([7, 4], count: 2, phase: 0) }
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowBlurRadius = 5
        glow.shadowOffset = .zero
        glow.shadowColor = accent.withAlphaComponent(0.85)
        glow.set()
        accent.setStroke()
        edge.stroke()
        NSGraphicsContext.restoreGraphicsState()
        if isScrolling { return }

        if windowMode {
            accent.withAlphaComponent(0.07).setFill()
            r.fill()
        }

        guard !badge.isEmpty else { return }
        let tag = NSAttributedString(
            string: badge,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white,
            ])
        let labelSize = tag.size()
        let width = labelSize.width + 24
        let x = min(max(10, r.intersection(bounds).midX - width / 2), bounds.width - width - 10)
        let y = r.minY > 48 ? r.minY - 40 : min(r.maxY + 10, bounds.maxY - 40)
        let pill = NSRect(x: x, y: y, width: width, height: 28).integral
        NSColor(white: 0.08, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
        tag.draw(at: NSPoint(x: pill.minX + 12, y: pill.midY - labelSize.height / 2))
    }
}

@MainActor
final class CaptureShelf: NSVisualEffectView {
    enum Action {
        case region, window, scroll, text, image, close, undo, pause, finish
    }

    var action: ((Action) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var buttons: [Action: NSButton] = [:]
    private let tint = NSColor(srgbRed: 0.65, green: 0.86, blue: 1, alpha: 1)

    init(recording: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: recording ? 450 : 548, height: 52))
        appearance = NSAppearance(named: .darkAqua)
        material = .hudWindow
        state = .active
        blendingMode = .behindWindow
        wantsLayer = true
        layer?.cornerRadius = 17
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.63).cgColor

        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        if recording {
            label.frame = NSRect(x: 18, y: 17, width: 188, height: 18)
            label.stringValue = "正在准备滚动截图…"
            button(.undo, 206, 34, "arrow.uturn.backward", "", "撤销上一段  ⌘Z")
            button(.pause, 244, 70, "pause.fill", "暂停", "暂停或继续  空格")
            button(.finish, 320, 78, "checkmark", "完成", "完成  ↩")
            button(.close, 406, 34, "xmark", "", "取消  Esc")
            highlight(.finish)
            buttons[.undo]?.isEnabled = false
        } else {
            button(.region, 9, 75, "viewfinder", "区域", "拖动选取区域")
            button(.window, 89, 75, "macwindow", "窗口", "切换窗口模式  空格")
            button(.scroll, 169, 75, "arrow.up.and.down", "滚动", "切换滚动模式  S")
            let divider = NSBox(frame: NSRect(x: 255, y: 15, width: 1, height: 22))
            divider.boxType = .separator
            addSubview(divider)
            button(.text, 267, 34, "textformat", "", "文字卡 · T / Tab 或滚轮向上")
            button(.image, 305, 34, "photo", "", "图片卡 · T / Tab 或滚轮向下")
            label.frame = NSRect(x: 351, y: 17, width: 155, height: 18)
            label.textColor = NSColor.white.withAlphaComponent(0.8)
            button(.close, 505, 34, "xmark", "", "取消  Esc")
        }
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    func setText(_ text: Bool) {
        let ink = captureInk(text)
        for id in [Action.text, .image] {
            let active = (id == .text) == text
            buttons[id]?.layer?.backgroundColor = (active ? ink : NSColor.clear).cgColor
            buttons[id]?.contentTintColor = .white
            buttons[id]?.setAccessibilityValue(active ? 1 : 0)
        }
    }

    func select(_ mode: CaptureMode, hint: String? = nil) {
        switch mode {
        case .region:
            highlight(.region)
            label.stringValue = hint ?? "拖动框选 · 空格选窗口"
        case .window:
            highlight(.window)
            label.stringValue = hint ?? "单击窗口 · 空格框选"
        case .scroll:
            highlight(.scroll)
            label.stringValue = hint ?? "框选可滚动内容区域"
        }
    }

    func update(_ message: String, paused: Bool, canUndo: Bool, ready: Bool) {
        label.stringValue = message
        buttons[.undo]?.isEnabled = canUndo
        buttons[.pause]?.isEnabled = ready
        buttons[.pause]?.title = paused ? " 继续" : " 暂停"
        buttons[.pause]?.image = symbol(paused ? "play.fill" : "pause.fill")
        buttons[.finish]?.isEnabled = ready
    }

    private func button(
        _ action: Action, _ x: CGFloat, _ width: CGFloat,
        _ image: String, _ title: String, _ help: String
    ) {
        let b = NSButton(title: title.isEmpty ? "" : " " + title, target: self, action: #selector(clicked(_:)))
        b.frame = NSRect(x: x, y: 9, width: width, height: 34)
        b.font = .systemFont(ofSize: 13, weight: .medium)
        b.image = symbol(image)
        b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        b.contentTintColor = .white
        b.toolTip = help
        b.setAccessibilityLabel(help)
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = 10
        b.layer?.cornerCurve = .continuous
        buttons[action] = b
        addSubview(b)
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    }

    private func highlight(_ action: Action) {
        for (key, b) in buttons where key != .text && key != .image {
            b.layer?.backgroundColor = (key == action ? tint.withAlphaComponent(0.22) : NSColor.clear).cgColor
            b.contentTintColor = key == action ? tint : .white
        }
    }

    @objc private func clicked(_ sender: NSButton) {
        if let id = buttons.first(where: { $0.value === sender })?.key { action?(id) }
    }
}
