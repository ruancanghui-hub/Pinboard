import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppHost: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let prefs = PreferencesController()
    let welcome = WelcomeController()
    let recents = RecentsController()
    let capture = CaptureController()
    let recognition = RecognitionService()
    let notes = NotesBridge()
    let store: CardStore
    let smoke: Bool
    var status: NSStatusItem?
    var windows: [UUID: PinPanel] = [:]
    var suppressed = false
    var reading = Set<UUID>()
    var syncing = Set<UUID>()
    var timer: Timer?
    var lastSync = Date.distantPast
    var lastCleanup = Date.distantPast
    private var warnedSave = false
    private var queuedURLs: [URL] = []
    private var didStart = false
    private var terminationSource: DispatchSourceSignal?

    override init() {
        smoke =
            CommandLine.arguments.contains("--pinboard-smoke")
            || Bundle.main.bundleIdentifier == "app.nightelf.Pinboard.SelfCheck"
        let testDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "CardTest-\(UUID().uuidString)")
        store = CardStore(root: smoke ? testDir : CardStore.standardURL)
        super.init()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if !smoke, let bundle = Bundle.main.bundleIdentifier,
            let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                .first(where: {
                    $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
                })
        {
            other.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
            return
        }
        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termination.setEventHandler { NSApp.terminate(nil) }
        termination.resume()
        terminationSource = termination
        configureMenu()
        prefs.onShortcut = { [weak self] in self?.handle($0) }
        prefs.onChange = { [weak self] in self?.lastCleanup = .distantPast }
        prefs.onRevealFolder = { [weak self] in if let self { NSWorkspace.shared.open(self.store.root) } }
        welcome.onShortcut = prefs.onShortcut
        welcome.onSettings = { [weak self] in self?.prefs.show() }
        recents.onAction = { [weak self] in self?.recent($0, $1) }
        recents.onCapture = { [weak self] in self?.handle(.capture) }
        recents.onNew = { [weak self] in self?.handle(.blank) }
        recents.onSettings = welcome.onSettings
        recents.onDrop = { [weak self] id, pt in
            guard let self, let c = self.store.cards[id] else { return }
            self.present(c, at: pt)
        }
        do { try store.load() } catch {
            alert("无法打开卡片目录", store.root.path + "\n" + error.localizedDescription)
        }
        didStart = true
        if smoke {
            runSmoke()
            return
        }
        prefs.startShortcuts()
        for c in store.sorted.reversed() where c.visible {
            if !prefs.openOnLaunch {
                c.visible = false
                c.dock = nil
                c.locked = false
                c.modified = Date()
                changed(c)
                continue
            }
            if c.hasImage && c.originalOCR == nil && c.plain.isEmpty, let image = store.image(c) {
                readText(c, image: image)
            }
            open(c, focus: false)
        }
        layoutDocks(animate: false)
        if store.skipped > 0 { alert("有 \(store.skipped) 张卡片无法读取", "原文件已保留在 \(store.root.path) 中。") }
        if !queuedURLs.isEmpty {
            queuedURLs.forEach(importFile)
            queuedURLs = []
        } else if !UserDefaults.standard.bool(forKey: "welcomed.v1") {
            welcome.show(prefs)
            UserDefaults.standard.set(true, forKey: "welcomed.v1")
        } else if !prefs.conflicts.isEmpty {
            alert("部分快捷键已被占用", prefs.conflicts.map(\.title).joined(separator: "、") + "。请在菜单栏的「贴屏 → 设置 → 快捷键」中更换。")
        }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if didStart { urls.forEach(importFile) } else { queuedURLs += urls }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if store.cards.isEmpty { welcome.show(prefs) } else { handle(.recents) }
        return false
    }
    func applicationWillTerminate(_ note: Notification) {
        timer?.invalidate()
        capture.cancel()
        for window in windows.values { window.commitEdits() }
        if smoke { try? FileManager.default.removeItem(at: store.root) }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard !NSScreen.screens.isEmpty else { return }
        for p in windows.values {
            let next = p.c.frame.inside(NSScreen.at(p.c.frame.centerPoint).visibleFrame)
            if next != p.c.frame {
                p.c.frame = next
                p.motion.stop()
                if p.c.dock == nil { p.setFrame(next, display: true) }
                changed(p.c)
            }
        }
        layoutDocks(animate: false)
    }
    func alert(_ title: String, _ detail: String) {
        if smoke {
            NSLog("%@ %@", title, detail)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        alert.window.level = .modalPanel
        alert.runModal()
    }
    func confirm(_ title: String, _ detail: String, yes: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.addButton(withTitle: yes)
        a.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        a.window.level = .modalPanel
        return a.runModal() == .alertFirstButtonReturn
    }
    func handle(_ key: PinShortcut) {
        welcome.hide()
        if key != .recents { recents.hide() }
        if capture.isActive {
            capture.cancel()
            if [.capture, .text, .scroll].contains(key) { return }
        }
        switch key {
        case .capture, .text, .scroll:
            capture.textMode = key == .text
            capture.start(scroll: key == .scroll) { [weak self] image, rect in
                guard let self else { return }
                self.make(image: image, asText: self.capture.textMode, source: rect)
            }
        case .blank: make()
        case .paste: paste()
        case .recents:
            if recents.isVisible {
                recents.hide()
            } else {
                windows.values.forEach { $0.commitEdits() }
                recents.show(entries())
            }
        case .visibility: setSuppressed(!suppressed)
        case .unlock:
            setSuppressed(false)
            for p in windows.values where p.c.locked { unlock(p.c) }
        }
    }
    func setSuppressed(_ hide: Bool) {
        guard suppressed != hide else { return }
        suppressed = hide
        for panel in windows.values {
            if hide { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
        }
    }

    @discardableResult
    func make(
        image: NSImage? = nil, asText: Bool = true, source: NSRect? = nil,
        value: NSAttributedString? = nil, at point: NSPoint? = nil, runOCR: Bool = true
    ) -> PinCard? {
        let c = PinCard()
        c.fontSize = prefs.fontSize
        if let value { c.setText(value) }
        c.isText = asText || image == nil
        let cursor = point ?? source?.centerPoint ?? NSEvent.mouseLocation
        let safe = NSScreen.at(cursor).visibleFrame.insetBy(dx: 8, dy: 8)
        let offset = CGFloat(windows.count % 7) * 18
        let pos = point ?? source?.centerPoint ?? CGPoint(x: safe.midX + offset, y: safe.midY - offset)
        c.textSize = NSSize(width: 316, height: 316)
        if let image {
            c.imageSize = CardLayout.defaultImage(image.size, in: safe)
            if prefs.autoTint { c.tintRGB = RecognitionService.tint(image).pinRGB }
            if !runOCR { c.originalOCR = c.plain }
        }
        let size = c.isText ? c.textSize! : c.imageSize!
        c.frame = .around(pos, size).inside(safe).integral
        do { try store.insert(c, image: image) } catch {
            alert("卡片未保存", error.localizedDescription)
            return nil
        }
        if let image, runOCR { readText(c, image: image) }
        setSuppressed(false)
        open(c, focus: true, image: image, from: source)
        updateHistory()
        return c
    }
    func readText(_ c: PinCard, image: NSImage) {
        guard reading.insert(c.id).inserted else { return }
        let baseline = c.modified
        recognition.recognizesCodes = prefs.recognizesCodes
        recognition.recognize(image, languages: prefs.ocrLanguages) { [weak self] result in
            guard let self else { return }
            self.reading.remove(c.id)
            guard self.store.cards[c.id] === c else { return }
            let p = self.windows[c.id]
            p?.commitEdits()
            switch result {
            case .success(let text):
                c.originalOCR = text
                if c.modified == baseline && c.plain.isEmpty && p?.surface.editor.textView.hasMarkedText() != true
                {
                    c.plain = text
                    p?.surface.refresh(reload: true)
                    if text.isEmpty && c.isText { p?.surface.notify("未识别到文字，可直接输入") }
                } else {
                    p?.surface.refresh()
                    if !text.isEmpty { p?.surface.notify("识别完成，可从「…」复制原文") }
                }
                self.changed(c)
            case .failure(let error):
                p?.surface.refresh()
                p?.surface.notify(error.localizedDescription, seconds: 4)
            }
        }
    }
    func open(_ c: PinCard, focus: Bool, image: NSImage? = nil, from source: NSRect? = nil) {
        let photo = image ?? windows[c.id]?.photo ?? store.image(c)
        if c.hasImage && photo == nil { c.isText = true }
        c.frame = c.frame.inside(NSScreen.at(c.frame.centerPoint).visibleFrame)
        let p = windows[c.id] ?? PinPanel(card: c, host: self, image: photo)
        windows[c.id] = p
        if c.dock == nil {
            p.showCard(focus: focus, from: source)
            if c.hasImage && photo == nil { p.surface.notify("缺少截图文件，已打开文字", seconds: 4) }
        }
    }
    func present(_ c: PinCard, at point: NSPoint? = nil) {
        setSuppressed(false)
        c.visible = true
        c.locked = false
        c.dock = nil
        if let point { c.frame = .around(point, c.frame.size).inside(NSScreen.at(point).visibleFrame) }
        if c.opacity < 0.15 { c.opacity = 0.8 }
        open(c, focus: true)
        changed(c)
        layoutDocks(animate: true)
    }
    func hide(_ c: PinCard) {
        let p = windows.removeValue(forKey: c.id)
        p?.motion.stop()
        p?.commitEdits()
        p?.orderOut(nil)
        c.visible = false
        c.dock = nil
        c.locked = false
        c.modified = Date()
        changed(c)
        layoutDocks(animate: true)
    }
    func unlock(_ c: PinCard) {
        c.locked = false
        if c.opacity < 0.15 { c.opacity = 0.8 }
        windows[c.id]?.applyLock()
        changed(c)
    }
    func changed(_ c: PinCard) {
        guard store.cards[c.id] === c else { return }
        do {
            try store.save(c)
            warnedSave = false
        } catch {
            if !warnedSave {
                warnedSave = true
                alert("无法保存这次修改", error.localizedDescription)
            }
        }
        updateHistory()
    }
    func layoutDocks(animate: Bool) {
        for screen in NSScreen.screens {
            let safe = screen.visibleFrame
            for side in DockSide.allCases {
                func axis(_ p: PinPanel) -> CGFloat { side.vertical ? p.c.frame.midY : p.c.frame.midX }
                let group = windows.values.filter {
                    $0.c.dock == side && NSScreen.at($0.c.frame.centerPoint) == screen
                }
                .sorted { axis($0) == axis($1) ? $0.c.created < $1.c.created : axis($0) < axis($1) }
                let slots = CardLayout.slots(
                    group.map(axis), from: (side.vertical ? safe.minY : safe.minX) + 16,
                    to: (side.vertical ? safe.maxY : safe.maxX) - 16)
                for (p, (center, length)) in zip(group, slots) {
                    let r = CardLayout.dockFrame(
                        p.c.frame, edge: side, in: safe, slot: center, length: length, depth: 12)
                    p.showTab(r, animated: animate)
                }
            }
        }
    }
    func entries() -> [RecentEntry] {
        store.sorted.map { c in
            var content = c.plain
            if !c.isText, let original = c.originalOCR, original != c.plain { content += "\n" + original }
            return RecentEntry(
                id: c.id, created: c.created, text: content, thumbnail: c.isText ? nil : store.thumbnail(c),
                tint: c.tint, isText: c.isText, pinned: c.pinned, visible: c.visible, locked: c.locked,
                reminder: c.reminder)
        }
    }
    func updateHistory() { if recents.isVisible { recents.update(entries()) } }
    func recent(_ id: UUID, _ action: RecentAction) {
        guard let c = store.cards[id] else { return }
        windows[id]?.commitEdits()
        switch action {
        case .open: present(c)
        case .hide: hide(c)
        case .pin:
            c.pinned.toggle()
            windows[id]?.surface.refresh()
            changed(c)
        case .copy: copyCard(c)
        case .export: export(c)
        case .delete: delete(c)
        case .unlock: unlock(c)
        }
    }
    func delete(_ c: PinCard) {
        guard !syncing.contains(c.id) else {
            alert("备忘录正在同步", "同步完成后再移除这张卡片。")
            return
        }
        guard confirm("将卡片移到废纸篓？", "卡片、原图和文字会一起移到废纸篓，已同步的 Apple 备忘录不会删除。", yes: "移到废纸篓") else { return }
        do {
            try store.discard(c)
            let p = windows.removeValue(forKey: c.id)
            p?.motion.stop()
            p?.orderOut(nil)
            updateHistory()
            layoutDocks(animate: true)
        } catch { alert("无法移除卡片", error.localizedDescription) }
    }
}
