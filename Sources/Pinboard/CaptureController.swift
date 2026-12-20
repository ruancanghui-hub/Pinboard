import AppKit
import ScreenCaptureKit

/// Coordinates are always global AppKit points until the final CGImage crop.
struct CaptureDisplay {
    let frame: CGRect
    let pixels: CGImage
    var scale: CGFloat { CGFloat(pixels.width) / frame.width }

    func source(_ rect: CGRect) -> CGRect {
        CGRect(
            x: (rect.minX - frame.minX) * scale, y: (frame.maxY - rect.maxY) * scale,
            width: rect.width * scale, height: rect.height * scale
        ).integral
    }

    static func composite(_ rect: CGRect, screens: [CaptureDisplay]) -> CGImage? {
        let sources = screens.filter { $0.frame.intersects(rect) }
        guard let first = sources.first, let scale = sources.map(\.scale).max() else { return nil }
        if sources.count == 1, first.frame == rect { return first.pixels }
        // Detach the selected pixels. A CGImage subimage may keep the whole
        // desktop buffer alive for as long as the user keeps a small card open.
        let profile = sources.count == 1 ? first.pixels.colorSpace : nil
        let rgb = profile?.model == .rgb ? profile : CGColorSpace(name: CGColorSpace.sRGB)
        let w = Int(rect.width * scale)
        let h = Int(rect.height * scale)
        guard w > 0, h > 0, w * h <= 56_000_000,
            let cs = rgb,
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        for screen in sources {
            let piece = screen.frame.intersection(rect)
            guard let crop = screen.pixels.cropping(to: screen.source(piece)) else { return nil }
            ctx.draw(
                crop,
                in: CGRect(
                    x: (piece.minX - rect.minX) * scale, y: (piece.minY - rect.minY) * scale,
                    width: piece.width * scale, height: piece.height * scale))
        }
        return ctx.makeImage()
    }
}

@MainActor
final class CaptureController {
    private struct Surface {
        let screen: NSScreen
        let snapshot: CaptureDisplay
        let canvas: CaptureCanvas
        let panel: CapturePanel
        let guide: CapturePanel
    }

    private var action: ((NSImage, NSRect) -> Void)?
    private var surfaces: [Surface] = []
    private var windows: [(rect: CGRect, window: SCWindow)] = []
    private var mode = CaptureMode.region
    private var anchor: NSPoint?
    private var work: Task<Void, Never>?
    private var keyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var hud: CapturePanel?
    private var border: CapturePanel?
    private var paused = false
    private var undo = false
    private var finish = false
    private var height = 0
    private var canUndo = false
    private var wheel = CGFloat.zero

    // The caller reads this after delivery, including any switch made mid-capture.
    var textMode = false {
        didSet {
            for surface in surfaces {
                surface.canvas.textMode = textMode
                (surface.guide.contentView as? CaptureShelf)?.setText(textMode)
            }
        }
    }

    var isActive: Bool { action != nil }

    func start(scroll: Bool, completion: @escaping (NSImage, NSRect) -> Void) {
        cancel()
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            showPermission()
            return
        }
        action = completion
        mode = scroll ? .scroll : .region
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
        work = Task { [weak self] in
            guard let self else { return }
            do { try await self.freeze() } catch { if !Task.isCancelled { self.fail(error.localizedDescription) } }
        }
    }

    func cancel() {
        work?.cancel()
        work = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        keyMonitor = nil
        screenObserver = nil
        dismissSelection()
        hud?.orderOut(nil)
        border?.orderOut(nil)
        hud = nil
        border = nil
        action = nil
        paused = false
        undo = false
        finish = false
        height = 0
        canUndo = false
        wheel = 0
    }

    private func dismissSelection() {
        surfaces.forEach {
            $0.panel.orderOut(nil)
            $0.guide.orderOut(nil)
        }
        surfaces.removeAll()
        windows.removeAll()
        anchor = nil
    }

    private func freeze() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let screens = NSScreen.screens
        guard let main = screens.first else { return fail("没有可用的显示器。") }
        let order =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let ids = order.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        let own = ProcessInfo.processInfo.processIdentifier
        windows = content.windows.filter {
            $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.processID != own && $0.frame.width >= 24
                && $0.frame.height >= 24
        }.sorted {
            (ids.firstIndex(of: $0.windowID) ?? .max) < (ids.firstIndex(of: $1.windowID) ?? .max)
        }.map {
            let f = $0.frame
            return (CGRect(x: f.minX, y: main.frame.maxY - f.maxY, width: f.width, height: f.height), $0)
        }
        for screen in screens {
            guard let filter = filter(for: screen, content: content) else { continue }
            let frame = screen.frame
            let config = config(size: frame.size, scale: screen.backingScaleFactor)
            let pixels = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            let snapshot = CaptureDisplay(frame: frame, pixels: pixels)
            let canvas = CaptureCanvas(frame: NSRect(origin: .zero, size: frame.size))
            canvas.still = NSImage(cgImage: pixels, size: frame.size)
            canvas.input = { [weak self] in self?.mouse($0) }
            let panel = CapturePanel(rect: frame, content: canvas)
            let guide = shelf(on: screen, for: nil)
            surfaces.append(
                Surface(screen: screen, snapshot: snapshot, canvas: canvas, panel: panel, guide: guide))
        }
        guard !surfaces.isEmpty else { return fail("找不到可截取的显示器。") }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self, self.isActive else { return event }
            if event.type == .scrollWheel {
                guard self.hud == nil, !self.surfaces.isEmpty else { return event }
                if self.anchor == nil { self.switchWithWheel(event) }
                return nil
            }
            switch event.keyCode {
            case 53: self.cancel()
            case 17, 48:
                guard self.hud == nil, !self.surfaces.isEmpty,
                    event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                else { return event }
                if !event.isARepeat { self.textMode.toggle() }
            case 49:
                if self.hud != nil {
                    self.perform(.pause)
                } else {
                    self.change(self.mode == .window ? .region : .window)
                }
            case 1 where self.hud == nil: self.change(self.mode == .scroll ? .region : .scroll)
            case 36, 76: self.perform(.finish)
            case 6 where event.modifierFlags.contains(.command): self.perform(.undo)
            default: return event
            }
            return nil
        }
        for s in surfaces {
            s.panel.orderFrontRegardless()
            s.panel.makeFirstResponder(s.canvas)
        }
        (surfaces.first { $0.screen.frame.contains(NSEvent.mouseLocation) } ?? surfaces[0]).panel
            .makeKeyAndOrderFront(nil)
        change(mode)
    }

    private func switchWithWheel(_ event: NSEvent) {
        guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return }
        let delta = event.scrollingDeltaY
        if event.phase == .began || delta.sign != wheel.sign { wheel = 0 }
        wheel += delta
        guard !event.hasPreciseScrollingDeltas || abs(wheel) >= 3 else { return }
        let text = wheel > 0
        if textMode != text { textMode = text }
        wheel = 0
    }

    private func filter(for screen: NSScreen, content: SCShareableContent) -> SCContentFilter? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            let display = content.displays.first(where: { $0.displayID == number.uint32Value })
        else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = content.applications.filter { $0.processID == own }
        return SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
    }

    private func config(size: CGSize, scale: CGFloat) -> SCStreamConfiguration {
        let result = SCStreamConfiguration()
        result.width = max(1, Int((size.width * scale).rounded()))
        result.height = max(1, Int((size.height * scale).rounded()))
        result.showsCursor = false
        result.captureResolution = .best
        return result
    }

    private func shelf(on screen: NSScreen, for selection: CGRect?) -> CapturePanel {
        let view = CaptureShelf(recording: selection != nil)
        view.action = { [weak self] in self?.perform($0) }
        let safe = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        var rect = view.bounds
        let center = selection?.midX ?? safe.midX
        rect.origin.x = min(max(safe.minX, center - rect.width / 2), safe.maxX - rect.width)
        rect.origin.y = safe.minY + 36
        if let r = selection {
            let below = r.minY - rect.height - 12
            rect.origin.y = below >= safe.minY ? below : min(safe.maxY - rect.height, r.maxY + 12)
        }
        return CapturePanel(rect: rect.integral, content: view, floating: true)
    }

    private func perform(_ action: CaptureShelf.Action) {
        switch action {
        case .close: cancel()
        case .window: change(.window)
        case .region: change(.region)
        case .scroll: change(.scroll)
        case .text: textMode = true
        case .image: textMode = false
        case .undo:
            if canUndo && !finish {
                paused = true
                undo = true
            }
        case .pause:
            if height > 0 && !finish {
                paused.toggle()
                update(paused ? "已暂停" : "请缓慢向下滚动")
            }
        case .finish:
            if height > 0 {
                finish = true
                update("正在合成…")
            }
        }
    }

    private func change(_ next: CaptureMode, hint: String? = nil) {
        mode = next
        anchor = nil
        for s in surfaces {
            s.guide.orderFrontRegardless()
            (s.guide.contentView as? CaptureShelf)?.select(next, hint: hint)
            (s.guide.contentView as? CaptureShelf)?.setText(textMode)
            s.canvas.selection = nil
            s.canvas.textMode = textMode
            s.canvas.windowMode = next == .window
        }
        moveMarker(NSEvent.mouseLocation)
        if next == .window { highlightWindow(at: NSEvent.mouseLocation) }
    }

    private func moveMarker(_ point: CGPoint) {
        for s in surfaces {
            let visible = anchor == nil && !s.guide.frame.contains(point)
            s.canvas.follow(visible ? s.panel.convertPoint(fromScreen: point) : nil)
        }
    }

    private func mouse(_ event: NSEvent) {
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        switch event.type {
        case .rightMouseDown: cancel()
        case .mouseMoved:
            moveMarker(point)
            if mode == .window { highlightWindow(at: point) }
        case .leftMouseDown:
            if mode == .window {
                guard let hit = windows.first(where: { $0.rect.contains(point) }) else { return }
                takeWindow(hit.window, rect: hit.rect)
            } else {
                anchor = point
                for surface in surfaces {
                    surface.guide.orderOut(nil)
                    surface.canvas.follow(nil)
                }
                NSCursor.crosshair.set()
            }
        case .leftMouseDragged, .leftMouseUp:
            guard let start = anchor else { return }
            let rect = CGRect(
                x: min(start.x, point.x), y: min(start.y, point.y),
                width: abs(start.x - point.x), height: abs(start.y - point.y)
            ).integral
            if event.type == .leftMouseDragged {
                let scale =
                    surfaces.filter { $0.screen.frame.intersects(rect) }.map { $0.snapshot.scale }.max() ?? 1
                paint(rect, title: "\(Int(rect.width*scale)) × \(Int(rect.height*scale)) px")
                return
            }
            guard rect.width >= 2, rect.height >= 2 else { return change(mode) }
            if mode == .scroll {
                guard rect.width >= 40, rect.height >= 100 else {
                    return change(mode, hint: "请框选更大的区域")
                }
                guard let screen = surfaces.first(where: { $0.screen.frame.contains(rect) })?.screen else {
                    return change(mode, hint: "请在一块屏幕内框选")
                }
                beginScrolling(screen, rect: rect)
            } else if let image = CaptureDisplay.composite(rect, screens: surfaces.map(\.snapshot)) {
                deliver(image, rect)
            } else {
                fail("区域过大或不在屏幕内，请缩小范围后重试。")
            }
        default: break
        }
    }

    private func highlightWindow(at point: CGPoint) {
        let hit = windows.first { $0.rect.contains(point) }
        paint(hit?.rect, title: hit?.window.owningApplication?.applicationName ?? "")
    }

    private func paint(_ rect: NSRect?, title: String) {
        for surface in surfaces {
            surface.canvas.selection = rect.map { surface.panel.convertFromScreen($0) }
            surface.canvas.badge = title
        }
    }

    private func takeWindow(_ window: SCWindow, rect: NSRect) {
        dismissSelection()
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = config(size: rect.size, scale: max(CGFloat(filter.pointPixelScale), 1))
        config.ignoreShadowsSingleWindow = true
        work = Task { [weak self] in
            do {
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter, configuration: config)
                if !Task.isCancelled { self?.deliver(image, rect) }
            } catch { if !Task.isCancelled { self?.fail(error.localizedDescription) } }
        }
    }

    private func beginScrolling(_ screen: NSScreen, rect: CGRect) {
        dismissSelection()
        let canvas = CaptureCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
        canvas.isScrolling = true
        canvas.textMode = textMode
        canvas.selection = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        border = CapturePanel(rect: screen.frame, content: canvas)
        border?.ignoresMouseEvents = true
        border?.orderFrontRegardless()
        hud = shelf(on: screen, for: rect)
        hud?.makeKeyAndOrderFront(nil)
        update("正在准备滚动截图…")
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard let filter = self.filter(for: screen, content: content) else { return self.fail("显示器已断开。") }
                let config = self.config(size: rect.size, scale: screen.backingScaleFactor)
                config.sourceRect = CGRect(
                    x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                    width: rect.width, height: rect.height)
                try await self.record(rect, filter: filter, config: config)
            } catch { if !Task.isCancelled { self.fail(error.localizedDescription) } }
        }
    }

    private func record(_ rect: NSRect, filter: SCContentFilter, config: SCStreamConfiguration) async throws {
        let stitcher = CaptureStitcher()
        while !Task.isCancelled {
            if undo {
                undo = false
                let progress = await stitcher.removeLast()
                try Task.checkCancellation()
                height = progress.height
                canUndo = progress.canUndo
                update("已撤销 · 暂停中")
            }
            let ending = finish
            if !paused {
                do {
                    let image = try await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: config)
                    try Task.checkCancellation()
                    let progress = await stitcher.add(image)
                    try Task.checkCancellation()
                    height = progress.height
                    canUndo = progress.canUndo
                    switch progress.change {
                    case .noOverlap: update("请稍向上回滚")
                    case .atLimit:
                        paused = true
                        update("已到上限，请完成")
                    case .failed:
                        if height == 0 { return fail("无法读取该区域，请重新框选。") }
                        paused = true
                        update("读取中断，已暂停")
                    default: update(paused ? "已暂停" : "缓慢向下滚动")
                    }
                } catch {
                    if Task.isCancelled || height == 0 { throw error }
                    paused = true
                    update("读取中断，已暂停")
                }
            }
            if ending {
                let image = await stitcher.finish()
                try Task.checkCancellation()
                if let image { deliver(image, rect) } else { fail("长截图合成失败，请缩小区域重试。") }
                return
            }
            try await Task.sleep(nanoseconds: 140_000_000)
        }
    }

    private func update(_ status: String) {
        let suffix = height > 0 && !finish ? " · \(height) px" : ""
        (hud?.contentView as? CaptureShelf)?.update(
            status + suffix, paused: paused,
            canUndo: canUndo && !finish, ready: height > 0 && !finish)
    }

    private func deliver(_ pixels: CGImage, _ rect: NSRect) {
        let callback = action
        let size = NSSize(width: rect.width, height: rect.width * CGFloat(pixels.height) / CGFloat(pixels.width))
        let image = NSImage(cgImage: pixels, size: size)
        cancel()
        callback?(image, rect)
    }

    private func showPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "请允许截取屏幕"
        alert.informativeText = "请在系统设置的「隐私与安全性」中允许本应用录制屏幕，按系统提示重新打开应用后再截图。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
    }

    private func fail(_ detail: String) {
        cancel()
        guard CGPreflightScreenCaptureAccess() else { return showPermission() }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "未能完成截图"
        alert.informativeText = detail
        alert.runModal()
    }
}
