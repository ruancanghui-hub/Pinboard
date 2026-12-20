import AppKit

@MainActor private final class CommandItem: NSMenuItem {
    let body: () -> Void
    init(_ title: String, _ icon: String, _ block: @escaping () -> Void) {
        body = block
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        if !icon.isEmpty {
            image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: 14, weight: .regular))
        }
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { body() }
}
@MainActor extension NSMenu {
    @discardableResult
    fileprivate func option(_ title: String, _ icon: String = "", _ action: @escaping () -> Void) -> NSMenuItem {
        let item = CommandItem(title, icon, action)
        addItem(item)
        return item
    }
    fileprivate func separator() { addItem(.separator()) }
    fileprivate func nested(_ title: String, _ icon: String, _ menu: NSMenu) {
        let item = option(title, icon) {}
        item.submenu = menu
    }
}

extension AppHost {
    func configureMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        let icon = NSImage(systemSymbolName: "note", accessibilityDescription: "贴屏")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "贴屏"
        item.button?.setAccessibilityLabel("贴屏")
        item.menu = NSMenu(title: "贴屏")
        item.menu?.delegate = self
        let main = NSMenu(title: "")
        let edit = NSMenu(title: "编辑")
        for (name, action, key) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let appMenu = NSMenu()
        appMenu.option("设置…") { [weak self] in self?.prefs.show() }.keyEquivalent = ","
        appMenu.addItem(withTitle: "退出贴屏", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.nested("贴屏", "", appMenu)
        main.nested("编辑", "", edit)
        NSApp.mainMenu = main
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func entry(_ key: PinShortcut, _ title: String? = nil) {
            let label = title ?? key.title
            let item = menu.option(label, key.symbol) { [weak self] in self?.handle(key) }
            let keys = prefs.conflicts.contains(key) ? "已占用" : prefs.shortcutLabel(key)
            guard !keys.isEmpty else { return }
            let style = NSMutableParagraphStyle()
            style.tabStops = [NSTextTab(textAlignment: .right, location: 202)]
            let text = NSMutableAttributedString(
                string: label + "\t" + keys,
                attributes: [.font: NSFont.menuFont(ofSize: 13), .paragraphStyle: style])
            text.addAttributes(
                [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)],
                range: NSRange(location: label.utf16.count + 1, length: keys.utf16.count))
            item.attributedTitle = text
        }
        entry(.capture)
        entry(.text)
        entry(.scroll)
        menu.separator()
        entry(.blank)
        entry(.paste)
        menu.option("从文件新建…", "folder") { [weak self] in self?.chooseFile() }
        menu.separator()
        entry(.recents, "最近项目")
        entry(.visibility, suppressed ? "显示全部卡片" : "暂时隐藏卡片")
        if windows.values.contains(where: { $0.c.locked }) { entry(.unlock) }
        let active = store.sorted.filter { $0.visible || $0.reminder != nil }
        if !active.isEmpty {
            let list = NSMenu()
            for c in active {
                let symbol =
                    c.locked
                    ? "lock.fill"
                    : c.reminder != nil ? "alarm" : c.dock?.symbol ?? (c.isText ? "text.alignleft" : "photo")
                list.option(c.title, symbol) { [weak self] in self?.present(c) }
            }
            menu.nested("找回卡片（\(active.count)）", "rectangle.on.rectangle", list)
        }
        menu.separator()
        menu.option("使用指南", "questionmark.circle") { [weak self] in if let self { self.welcome.show(self.prefs) } }
        menu.option("设置…", "gearshape") { [weak self] in self?.prefs.show() }.keyEquivalent = ","
        menu.option("退出贴屏", "power") { NSApp.terminate(nil) }.keyEquivalent = "q"
    }
}

extension PinPanel {
    private func formats() -> NSMenu {
        let menu = NSMenu()
        let items: [(EditorAction, String, String)] = [
            (.bold, "粗体", "bold"), (.italic, "斜体", "italic"), (.underline, "下划线", "underline"),
            (.strike, "删除线", "strikethrough"), (.link, "添加链接…", "link"),
            (.bullet, "项目列表", "list.bullet"), (.number, "编号列表", "list.number"), (.checklist, "核对清单", "checklist"),
            (.calculate, "计算所选算式或当前行", "equal.square"),
        ]
        for (action, title, icon) in items {
            if action == .bullet || action == .calculate { menu.separator() }
            menu.option(title, icon) { [weak self] in self?.surface.editor.format(action) }
        }
        menu.separator()
        menu.option("放大文字", "plus.magnifyingglass") { [weak self] in self?.changeSize(2) }
        menu.option("缩小文字", "minus.magnifyingglass") { [weak self] in self?.changeSize(-2) }
        return menu
    }
    func showFormat() {
        formats().popUp(positioning: nil, at: NSPoint(x: surface.bounds.width - 90, y: 29), in: surface)
    }
    func showMenu(point: NSPoint? = nil) {
        commitEdits()
        let menu = NSMenu(title: "卡片")
        let custom = NSMenuItem()
        custom.view = CardOptionsView(
            tint: c.tint, opacity: c.opacity, hasImage: photo != nil,
            onColor: { [weak self] value in
                guard let self else { return }
                let tint = value ?? self.photo.map(RecognitionService.tint) ?? self.c.tint
                self.c.tintRGB = tint.pinRGB
                self.c.manualColor = value != nil
                self.surface.editor.restyle(foreground: self.c.ink)
                self.surface.refresh()
                self.host.changed(self.c)
            },
            onOpacity: { [weak self] value in
                guard let self else { return }
                self.c.opacity = value
                self.alphaValue = value
                self.host.changed(self.c)
            })
        menu.addItem(custom)
        menu.separator()
        menu.option(c.pinned ? "取消固定" : "固定并永久保留", c.pinned ? "pin.slash" : "pin") { [weak self] in self?.pin() }
        menu.option("锁定并允许点击穿透", "lock") { [weak self] in
            guard let self else { return }
            self.commitEdits()
            self.c.locked = true
            self.applyLock()
            self.host.changed(self.c)
        }
        let sides = NSMenu()
        for side in DockSide.allCases { sides.option(side.title, side.symbol) { [weak self] in self?.dock(side) } }
        menu.nested("停靠到屏幕边缘", "rectangle.inset.filled", sides)
        if let reminder = c.reminder {
            menu.option("取消提醒 · " + reminder.formatted(date: .abbreviated, time: .shortened), "alarm") {
                [weak self] in
                guard let self else { return }
                self.c.reminder = nil
                self.host.changed(self.c)
            }
        }
        menu.option(c.reminder == nil ? "稍后提醒我…" : "更改提醒时间…", "clock.badge") { [weak self] in
            guard let self, let date = ReminderPicker.choose(current: self.c.reminder) else { return }
            self.c.reminder = date
            self.hideCard()
        }
        menu.separator()
        menu.option(c.isText ? "复制文字" : "复制截图", "doc.on.doc") { [weak self] in
            if let self { self.host.copyCard(self.c) }
        }
        if c.isText { menu.nested("文字格式与计算", "textformat", formats()) }
        if photo != nil {
            menu.option(c.isText ? "查看原图" : "编辑卡片文字", c.isText ? "photo" : "text.viewfinder") { [weak self] in
                self?.flip()
            }
            if let text = c.originalOCR, !text.isEmpty {
                menu.option("复制识别原文", "text.quote") { [weak self] in
                    if let self { self.host.copyCard(self.c, original: true) }
                }
            }
            if !host.reading.contains(c.id) {
                menu.option("重新识别为新卡片", "viewfinder") { [weak self] in
                    if let self {
                        self.host.make(
                            image: self.photo, asText: true,
                            at: self.frame.centerPoint.applying(.init(translationX: 25, y: -25)))
                    }
                }
            }
        }
        menu.option(c.isText ? "导出纯文本…" : "导出 PNG…", "square.and.arrow.up") { [weak self] in
            if let self { self.host.export(self.c) }
        }
        if c.isText {
            menu.option("导出富文本…", "doc.richtext") { [weak self] in
                if let self { self.host.export(self.c, rtf: true) }
            }
        }
        menu.separator()
        if let error = c.syncError {
            menu.option("查看同步问题", "exclamationmark.triangle") { [weak self] in self?.host.alert("同步暂停", error) }
        }
        let title = c.notesLink == nil ? "同步到 Apple 备忘录…" : "立即同步备忘录"
        menu.option(host.syncing.contains(c.id) ? "正在同步…" : title, "note.text") { [weak self] in
            if let self { self.host.sync(self.c, requested: true) }
        }
        if c.notesLink != nil && !host.syncing.contains(c.id) {
            menu.option("停止同步并保留两边内容", "link.badge.plus") { [weak self] in
                guard let self, !self.host.syncing.contains(self.c.id) else { return }
                self.c.notesLink = nil
                self.c.syncError = nil
                self.host.changed(self.c)
            }
        }
        menu.separator()
        menu.option("收起到最近项目", "xmark") { [weak self] in self?.hideCard() }
        menu.option("移到废纸篓…", "trash") { [weak self] in if let self { self.host.delete(self.c) } }
        menu.popUp(positioning: nil, at: point ?? NSPoint(x: surface.bounds.width - 26, y: 29), in: surface)
    }
}
