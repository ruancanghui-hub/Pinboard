import AppKit

@MainActor
final class CardButton: NSButton {
    var invoke: (() -> Void)?
    private var track: NSTrackingArea?
    var isClose = false
    var ink = NSColor.black
    init(_ icon: String, _ hint: String, _ body: @escaping () -> Void) {
        super.init(frame: .init(x: 0, y: 0, width: 26, height: 26))
        isBordered = false
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 7
        setButtonType(.momentaryChange)
        imagePosition = .imageOnly
        setIcon(icon, hint)
        invoke = body
        action = #selector(call)
        target = self
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func call() { invoke?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func setIcon(_ icon: String, _ hint: String) {
        image = NSImage(systemSymbolName: icon, accessibilityDescription: hint)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: icon == "t.square" ? .heavy : .semibold))
        toolTip = hint
        setAccessibilityLabel(hint)
    }
    override func updateTrackingAreas() {
        if let track { removeTrackingArea(track) }
        let t = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        track = t
        addTrackingArea(t)
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) {
        if isClose {
            setIcon("xmark.circle.fill", "收起到最近项目")
            contentTintColor = .systemRed
        } else {
            layer?.backgroundColor = ink.withAlphaComponent(0.11).cgColor
            contentTintColor = ink
        }
    }
    override func mouseExited(with event: NSEvent) { normal() }
    func normal() {
        if isClose { setIcon("circle.fill", "收起到最近项目") }
        layer?.backgroundColor = .clear
        contentTintColor = ink.withAlphaComponent(isClose ? 0.31 : 0.67)
    }
}

@MainActor
final class CardSurface: NSView, NSDraggingSource {
    weak var panel: PinPanel?
    let editor = CardEditor()
    let placeholder = NSTextField(labelWithString: "写点什么…")
    private let toast = NSTextField(labelWithString: "")
    private var toastID = 0
    private var track: NSTrackingArea?
    private var tools: [CardButton] = []
    private var hover = false
    private var resizing = false
    private var start: (NSPoint, NSRect)?
    private var trace = MotionTrace()
    private var hoveredResize = false
    private var dragPath: URL?
    private var scroll: CGFloat = 0
    private let gradient = CAGradientLayer()
    var longImage: Bool {
        guard let p = panel, !p.c.isText, let size = p.photo?.size else { return false }
        return size.height / max(1, size.width) * bounds.width > bounds.height + 3
    }
    var isDragging: Bool { start != nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(_ p: PinPanel) {
        super.init(frame: .init(origin: .zero, size: p.c.frame.size))
        panel = p
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 14
        layer?.borderColor = NSColor.black.withAlphaComponent(0.095).cgColor
        layer?.borderWidth = 0.65
        addSubview(editor)
        editor.onChange = { [weak self] value in
            guard let self, let panel = self.panel else { return }
            self.placeholder.isHidden = value.length > 0
            panel.edited(value)
        }
        placeholder.isEditable = false
        placeholder.isSelectable = false
        addSubview(placeholder)
        gradient.colors = [NSColor.black.withAlphaComponent(0.35).cgColor, NSColor.clear.cgColor]
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(gradient)
        let close = CardButton("circle.fill", "收起到最近项目") { [weak p] in p?.hideCard() }
        close.isClose = true
        tools = [
            close,
            CardButton("ellipsis", "更多操作") { [weak p] in p?.showMenu() },
            CardButton("t.square", "识别并编辑文字") { [weak p] in p?.flip() },
            CardButton("checklist", "核对清单") { [weak p] in p?.surface.editor.format(.checklist) },
            CardButton("textformat", "文字格式与计算") { [weak p] in p?.showFormat() },
            CardButton("pin.fill", "取消固定") { [weak p] in p?.pin() },
        ]
        for button in tools { addSubview(button) }
        toast.alignment = .center
        toast.font = .systemFont(ofSize: 12, weight: .medium)
        toast.textColor = .white
        toast.wantsLayer = true
        toast.layer?.cornerRadius = 10
        toast.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.76).cgColor
        toast.isHidden = true
        toast.lineBreakMode = .byTruncatingTail
        addSubview(toast)
    }
    required init?(coder: NSCoder) { fatalError() }
    func refresh(reload: Bool = false) {
        guard let panel else { return }
        let c = panel.c
        editor.isHidden = !c.isText
        if c.isText && reload { editor.load(c.attributed, fontSize: c.fontSize, foreground: c.ink) }
        placeholder.isHidden = !c.isText || !c.plain.isEmpty
        placeholder.textColor = c.ink.withAlphaComponent(0.34)
        placeholder.font = .systemFont(ofSize: c.fontSize)
        placeholder.stringValue = panel.host.reading.contains(c.id) ? "正在识别文字…" : "写点什么…"
        tools[2].setIcon(c.isText ? "photo" : "t.square", c.isText ? "查看原图" : "识别并编辑文字")
        for button in tools {
            button.ink = c.isText ? c.ink : .white
            button.normal()
        }
        updateToolbar()
        needsDisplay = true
        needsLayout = true
    }
    func notify(_ text: String, seconds: Double = 1.7) {
        toast.stringValue = text
        toastID += 1
        let id = toastID
        toast.isHidden = false
        needsLayout = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.toastID == id { self?.toast.isHidden = true }
        }
    }
    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        editor.frame = NSRect(x: 6, y: 23, width: max(1, w - 12), height: max(1, h - 30))
        placeholder.frame = NSRect(
            x: 18, y: 35, width: max(1, w - 36), height: ceil(placeholder.font!.pointSize * 1.42))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = CGRect(x: 0, y: 0, width: w, height: 44)
        CATransaction.commit()
        let tw = min(w - 12, toast.intrinsicContentSize.width + 22)
        toast.frame = .init(x: (w - tw) / 2, y: h - 38, width: tw, height: 26)
        positionTools()
    }
    private func positionTools() {
        guard let c = panel?.c else { return }
        var x = bounds.width - 30
        for (i, b) in tools.enumerated() {
            let active = [true, true, c.hasImage, c.isText, c.isText, c.pinned][i]
            b.isHidden = !active || (i > 1 && x < 32)
            if !b.isHidden {
                b.frame.origin = CGPoint(x: i == 0 ? 3 : x, y: 3)
                if i != 0 { x -= 29 }
            }
        }
    }
    override func updateTrackingAreas() {
        if let track { removeTrackingArea(track) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self
        )
        track = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) {
        if !hover {
            hover = true
            updateToolbar()
        }
        let hit = atResize(event)
        if hoveredResize != hit {
            hoveredResize = hit
            needsDisplay = true
        }
    }
    override func mouseEntered(with event: NSEvent) {
        hover = true
        updateToolbar()
    }
    override func mouseExited(with event: NSEvent) {
        hoveredResize = false
        hover = false
        updateToolbar()
    }
    func updateToolbar() {
        guard let panel else { return }
        let show = !panel.c.locked && (hover || panel.isKeyWindow || start != nil)
        positionTools()
        for b in tools { b.alphaValue = show ? 1 : 0 }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        gradient.opacity = show && !panel.c.isText ? 1 : 0
        CATransaction.commit()
        needsDisplay = true
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if local.x > bounds.width - 17 && local.y > bounds.height - 17 { return self }
        let hit = super.hitTest(point)
        return hit === placeholder ? editor.textView : hit
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let p = panel else { return }
        p.c.tint.setFill()
        bounds.fill()
        if !p.c.isText, let img = p.photo {
            let size = img.size
            let ratio = size.height / max(1, size.width)
            let targetH = bounds.width * ratio
            let rect = CGRect(
                x: 0,
                y: targetH > bounds.height ? -scroll * (targetH - bounds.height) : (bounds.height - targetH) / 2,
                width: bounds.width, height: targetH)
            img.draw(
                in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue])
            if longImage && hover {
                let h = max(18, (bounds.height - 16) * bounds.height / targetH)
                NSColor.black.withAlphaComponent(0.42).setFill()
                NSBezierPath(
                    roundedRect: CGRect(
                        x: bounds.maxX - 6, y: 8 + (bounds.height - 16 - h) * scroll, width: 3, height: h),
                    xRadius: 1.5, yRadius: 1.5
                ).fill()
            }
        }
        if !p.c.isText && p.c.manualColor == true {
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12)
            border.lineWidth = 4
            p.c.tint.setStroke()
            border.stroke()
        }
        if hover && !p.c.locked {
            let path = NSBezierPath()
            for d in [9.0, 13.0] {
                path.move(to: CGPoint(x: bounds.maxX - d, y: bounds.maxY - 5))
                path.line(to: CGPoint(x: bounds.maxX - 5, y: bounds.maxY - d))
            }
            path.lineWidth = 1.6
            path.lineCapStyle = .round
            p.c.ink.withAlphaComponent(hoveredResize ? 0.85 : 0.25).setStroke()
            path.stroke()
        }
    }
    func scrollPhoto(_ delta: CGFloat) {
        guard let photo = panel?.photo else { return }
        let diff = photo.size.height / max(1, photo.size.width) * bounds.width - bounds.height
        scroll = max(0, min(1, scroll - delta / max(1, diff)))
        needsDisplay = true
    }
    private func atResize(_ event: NSEvent) -> Bool {
        let pt = convert(event.locationInWindow, from: nil)
        return pt.x > bounds.width - 18 && pt.y > bounds.height - 18
    }
    override func rightMouseDown(with event: NSEvent) {
        panel?.showMenu(point: convert(event.locationInWindow, from: nil))
    }
    override func mouseDown(with event: NSEvent) {
        guard let panel else { return }
        panel.motion.stop()
        panel.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 && !atResize(event) {
            if panel.c.hasImage { panel.flip() } else { editor.focus() }
            return
        }
        trace = MotionTrace()
        let pt = NSEvent.mouseLocation
        trace.track(pt, at: event.timestamp)
        resizing = atResize(event)
        start = (pt, panel.frame)
        updateToolbar()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let p = panel, let (origin, frame) = start else { return }
        let pt = NSEvent.mouseLocation
        let dx = pt.x - origin.x
        let dy = pt.y - origin.y
        if resizing {
            p.resize(frame, dx: dx, dy: dy)
            return
        }
        trace.track(pt, at: event.timestamp)
        if event.modifierFlags.contains(.option) || (p.host.prefs.shakeToDrag && trace.shaking) {
            start = nil
            p.setFrame(p.c.frame, display: true)
            beginFileDrag(event, panel: p)
            return
        }
        p.setFrameOrigin(.init(x: frame.origin.x + dx, y: frame.origin.y + dy))
    }
    override func mouseUp(with event: NSEvent) {
        guard let start, let p = panel else { return }
        self.start = nil
        let pt = NSEvent.mouseLocation
        trace.track(pt, at: event.timestamp)
        let changed = hypot(pt.x - start.0.x, pt.y - start.0.y) > 5
        if !resizing, changed, p.host.prefs.gestureDocking,
            let edge = MotionTrace.drop(pt, screen: NSScreen.at(pt).visibleFrame)
                ?? MotionTrace.edge(trace.velocity, threshold: 1250)
        {
            p.dock(edge, at: pt)
        } else {
            p.commitFrame()
        }
        resizing = false
        updateToolbar()
    }
    private func beginFileDrag(_ event: NSEvent, panel: PinPanel) {
        do {
            let url = try panel.host.store.dragURL(panel.c)
            dragPath = url
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let image =
                panel.c.isText ? NSWorkspace.shared.icon(forFile: url.path) : panel.host.store.thumbnail(panel.c)
            let size = image?.size ?? NSSize(width: 64, height: 64)
            let scale = 72 / max(1, max(size.width, size.height))
            item.setDraggingFrame(
                .around(
                    convert(event.locationInWindow, from: nil),
                    NSSize(width: size.width * scale, height: size.height * scale)), contents: image)
            panel.alphaValue = 0.15
            beginDraggingSession(with: [item], event: event, source: self)
        } catch { panel.host.alert("无法拖出卡片", error.localizedDescription) }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let panel else { return }
        panel.alphaValue = panel.c.opacity
        if !operation.isEmpty { panel.hideCard() }
        if let url = dragPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
        }
        dragPath = nil
    }
}
