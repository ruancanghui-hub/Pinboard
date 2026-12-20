import AppKit

final class PinPanel: NSPanel {
    unowned let host: AppHost
    let c: PinCard
    let photo: NSImage?
    let motion = CardMotion()
    lazy var surface = CardSurface(self)
    lazy var dockHandle = DockHandle(self)
    var restingTab = NSRect.zero
    private var swipe = CGVector.zero
    private var gestureIsScrolling = false
    private var scaleStart: NSRect?
    var dirtyText: NSAttributedString?
    private var work: DispatchWorkItem?

    override var canBecomeKey: Bool { !c.locked && c.dock == nil }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
    override func becomeKey() {
        super.becomeKey()
        surface.updateToolbar()
    }
    override func resignKey() {
        super.resignKey()
        surface.updateToolbar()
        commitEdits()
    }
    override func performClose(_ sender: Any?) { hideCard() }

    init(card: PinCard, host: AppHost, image: NSImage?) {
        self.c = card
        self.host = host
        photo = image
        super.init(
            contentRect: card.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        title = card.title
        isFloatingPanel = true
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isMovable = false
        contentView = surface
        surface.refresh(reload: true)
        applyLock()
    }
    func edited(_ text: NSAttributedString) {
        dirtyText = text
        work?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.commitEdits() }
        work = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
    }
    func commitEdits() {
        work?.cancel()
        work = nil
        if let text = dirtyText {
            dirtyText = nil
            c.setText(text)
            title = c.title
            host.changed(c)
        }
    }
    func hideCard() {
        commitEdits()
        host.hide(c)
    }
    func pin() {
        c.pinned.toggle()
        surface.refresh()
        host.changed(c)
    }
    func applyLock() {
        if c.locked {
            makeFirstResponder(nil)
            resignKey()
        }
        ignoresMouseEvents = c.locked
        alphaValue = max(0.05, min(1, c.opacity))
        surface.updateToolbar()
    }
    func flip() {
        guard c.hasImage, photo != nil, c.dock == nil else { return }
        commitEdits()
        if c.isText { c.textSize = frame.size } else { c.imageSize = frame.size }
        c.isText.toggle()
        let target = c.isText ? c.textSize ?? NSSize(width: 316, height: 316) : c.imageSize ?? frame.size
        c.frame = frame.sized(target).inside(NSScreen.at(frame.centerPoint).visibleFrame).integral
        surface.refresh(reload: true)
        motion.animate(self, to: c.frame, duration: 0.22)
        if c.isText { surface.editor.focus() } else { makeFirstResponder(surface) }
        host.changed(c)
    }
    func showCard(focus: Bool, from source: NSRect? = nil) {
        motion.stop()
        contentView = surface
        hasShadow = true
        let dest = c.frame
        if let source {
            setFrame(source, display: false)
            motion.animate(self, to: dest)
        } else {
            setFrame(dest, display: true)
        }
        applyLock()
        if focus && !c.locked {
            makeKeyAndOrderFront(nil)
            if c.isText { surface.editor.focus() } else { makeFirstResponder(surface) }
        } else {
            orderFrontRegardless()
        }
        if c.isText && host.reading.contains(c.id) { surface.refresh() }
    }
    func commitFrame() {
        let screen = NSScreen.at(frame.centerPoint)
        c.frame = frame.inside(screen.visibleFrame).integral
        if c.isText { c.textSize = c.frame.size } else { c.imageSize = c.frame.size }
        if frame != c.frame { motion.animate(self, to: c.frame, duration: 0.19) }
        host.changed(c)
    }
    func resize(_ start: CGRect, dx: CGFloat, dy: CGFloat) {
        let safe = NSScreen.at(start.centerPoint).visibleFrame
        var w = max(c.isText ? 185 : 126, min(start.width + dx, safe.width))
        var h = max(c.isText ? 114 : 66, min(start.height - dy, safe.height))
        if !c.isText {
            let ratio = start.height / max(start.width, 1)
            if abs(dx) < abs(dy) { w = max(126, min(safe.width, h / ratio)) }
            w = min(w, safe.height / ratio)
            h = max(66, w * ratio)
        }
        setFrame(
            CGRect(x: start.minX, y: start.maxY - h, width: w, height: h).inside(safe).integral, display: true)
    }
    private func magnify(_ event: NSEvent) {
        if event.phase == .began || scaleStart == nil {
            motion.stop()
            scaleStart = frame
        }
        let safe = NSScreen.at(frame.centerPoint).visibleFrame
        let high = min(safe.width / frame.width, safe.height / frame.height)
        let low = max((c.isText ? 185 : 126) / frame.width, (c.isText ? 114 : 66) / frame.height)
        let factor = min(high, max(1 + event.magnification, low))
        let size = NSSize(width: frame.width * factor, height: frame.height * factor)
        let next = frame.sized(size).inside(safe)
        setFrame(next.integral, display: true)
        if event.phase == .ended || event.phase == .cancelled || event.phase.isEmpty {
            scaleStart = nil
            commitFrame()
        }
    }
    func dock(_ side: DockSide, at pt: NSPoint? = nil) {
        guard !c.locked else { return }
        commitEdits()
        motion.stop()
        let center = pt ?? frame.centerPoint
        let safe = NSScreen.at(center).visibleFrame
        c.frame = frame.inside(safe)
        c.dock = side
        makeFirstResponder(nil)
        host.changed(c)
        host.layoutDocks(animate: true)
    }
    func showTab(_ rect: NSRect, animated: Bool) {
        let wasTab = contentView === dockHandle
        if wasTab && rect == restingTab && isVisible { return }
        restingTab = rect
        dockHandle.preview = false
        if !wasTab { contentView = dockHandle }
        dockHandle.needsDisplay = true
        if !isVisible && !host.suppressed { orderFrontRegardless() }
        if animated && isVisible {
            motion.animate(self, to: rect, duration: 0.25, bounce: false)
        } else {
            motion.stop()
            setFrame(rect, display: true)
        }
    }
    func undock(to point: NSPoint? = nil) {
        guard c.dock != nil else { return }
        c.dock = nil
        let origin = frame
        if let point { c.frame = .around(point, c.frame.size).inside(NSScreen.at(point).visibleFrame) }
        showCard(focus: true, from: origin)
        host.changed(c)
        host.layoutDocks(animate: true)
    }
    override func sendEvent(_ event: NSEvent) {
        guard c.dock == nil, !c.locked else {
            super.sendEvent(event)
            return
        }
        switch event.type {
        case .magnify:
            magnify(event)
            return
        case .swipe where host.prefs.gestureDocking:
            if let side = MotionTrace.edge(CGVector(dx: -event.deltaX, dy: event.deltaY), threshold: 0.1) {
                dock(side)
                return
            }
        case .scrollWheel:
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if event.phase == .began || event.phase == .mayBegin {
                swipe = .zero
                gestureIsScrolling = false
            }
            let header = event.locationInWindow.y > frame.height - 30
            let scrolling = (c.isText || surface.longImage) && !header
            if !event.hasPreciseScrollingDeltas || event.phase.isEmpty || !host.prefs.gestureDocking
                || !event.momentumPhase.isEmpty
            {
                if surface.longImage {
                    surface.scrollPhoto(dy * (event.hasPreciseScrollingDeltas ? 1 : 14))
                    return
                }
                break
            }
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            swipe.dx += dx * sign
            swipe.dy += dy * sign
            if scrolling && abs(swipe.dy) > 6 && abs(swipe.dy) > abs(swipe.dx) { gestureIsScrolling = true }
            if gestureIsScrolling {
                if surface.longImage {
                    surface.scrollPhoto(dy)
                    return
                }
                break
            }
            if let side = MotionTrace.edge(swipe, threshold: 65) {
                swipe = .zero
                dock(side)
                return
            }
            if !scrolling { return }
        case .keyDown:
            if event.keyCode == 53 && !surface.editor.textView.hasMarkedText() {
                hideCard()
                return
            }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "w":
                    hideCard()
                    return
                case "s":
                    commitEdits()
                    host.export(c)
                    return
                case "p":
                    pin()
                    return
                case "c" where !c.isText:
                    host.copyCard(c)
                    return
                case "t":
                    flip()
                    return
                case "=", "+":
                    changeSize(1)
                    return
                case "-":
                    changeSize(-1)
                    return
                default: break
                }
            }
        default: break
        }
        super.sendEvent(event)
    }
    func changeSize(_ step: CGFloat) {
        if !c.isText {
            let factor = step > 0 ? 1.12 : 1 / 1.12
            resize(frame, dx: frame.width * (factor - 1), dy: 0)
            commitFrame()
            return
        }
        c.fontSize = min(72, max(10, c.fontSize + step))
        surface.editor.setFontSize(c.fontSize)
        surface.refresh()
        commitEdits()
        surface.notify("\(Int(c.fontSize)) pt", seconds: 0.8)
    }
}

final class DockHandle: NSView {
    weak var panel: PinPanel?
    var preview = false
    private var area: NSTrackingArea?
    private var pressed: NSPoint?
    private var moved = false
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(_ panel: PinPanel) {
        self.panel = panel
        super.init(frame: panel.frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.cornerRadius = 11
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        if let area { removeTrackingArea(area) }
        let t = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self)
        area = t
        addTrackingArea(t)
        super.updateTrackingAreas()
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let p = panel, let side = p.c.dock else { return }
        let c = p.c
        c.tint.setFill()
        bounds.fill()
        let w =
            side.vertical
            ? max(bounds.width, p.restingTab.height * c.frame.width / max(1, c.frame.height)) : bounds.width
        let h =
            !side.vertical
            ? max(bounds.height, p.restingTab.width * c.frame.height / max(1, c.frame.width)) : bounds.height
        let area = CGRect(
            x: side == .left ? bounds.width - w : 0, y: side == .top ? bounds.height - h : 0, width: w, height: h)
        if !c.isText, let thumb = p.host.store.thumbnail(c) {
            let factor = max(w / max(thumb.size.width, 1), h / max(thumb.size.height, 1))
            let rect = area.sized(NSSize(width: thumb.size.width * factor, height: thumb.size.height * factor))
            thumb.draw(
                in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            (c.plain as NSString).draw(
                in: area.insetBy(dx: 10, dy: 10),
                withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: c.ink])
            let grip = NSBezierPath(
                roundedRect: .around(
                    bounds.centerPoint, side.vertical ? .init(width: 3, height: 22) : .init(width: 22, height: 3)),
                xRadius: 1.5, yRadius: 1.5)
            c.ink.withAlphaComponent(0.22).setFill()
            grip.fill()
        }
    }
    private func peek(_ flag: Bool) {
        guard let p = panel, let side = p.c.dock, pressed == nil, preview != flag else { return }
        preview = flag
        var r = p.restingTab
        if flag {
            if side.vertical { r.size.width += 30 } else { r.size.height += 30 }
            if side == .right { r.origin.x -= 30 }
            if side == .top { r.origin.y -= 30 }
            p.orderFrontRegardless()
            toolTip = p.c.title
        }
        p.motion.animate(p, to: r, duration: 0.18)
    }
    override func mouseEntered(with event: NSEvent) { peek(true) }
    override func mouseExited(with event: NSEvent) { peek(false) }
    override func mouseDown(with event: NSEvent) {
        pressed = NSEvent.mouseLocation
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let p = panel, let a = pressed else { return }
        let pt = NSEvent.mouseLocation
        if !moved && hypot(pt.x - a.x, pt.y - a.y) < 4 { return }
        moved = true
        p.motion.stop()
        let ratio = min(1, 0.32 + hypot(pt.x - a.x, pt.y - a.y) / 290)
        p.setFrame(
            .around(pt, NSSize(width: p.c.frame.width * ratio, height: p.c.frame.height * ratio)), display: true)
    }
    override func mouseUp(with event: NSEvent) {
        pressed = nil
        panel?.undock(to: moved ? NSEvent.mouseLocation : nil)
    }
    override func rightMouseDown(with event: NSEvent) { panel?.undock() }
}
