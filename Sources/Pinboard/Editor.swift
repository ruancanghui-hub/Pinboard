import AppKit

/// The card owns the background and toolbar. TextKit handles selection, IME, layout and undo.
final class CardEditor: NSView, NSTextViewDelegate {
    private let scroll = NSScrollView()
    private let body = CardTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 140))
    private var size: CGFloat = 16
    private var ink: NSColor = .labelColor
    private var isLoading = false
    private let history = UndoManager()

    var textView: NSTextView { body }
    var onChange: ((NSAttributedString) -> Void)?

    private var defaults: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size), .foregroundColor: ink]
    }

    init() {
        super.init(frame: body.frame)
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        body.editor = self
        body.delegate = self
        body.drawsBackground = false
        body.isEditable = true
        body.isSelectable = true
        body.isRichText = true
        body.importsGraphics = false
        body.allowsUndo = true
        body.usesFontPanel = false
        body.usesAdaptiveColorMappingForDarkAppearance = false
        body.isAutomaticQuoteSubstitutionEnabled = false
        body.isAutomaticDashSubstitutionEnabled = false
        body.isAutomaticLinkDetectionEnabled = true
        body.isAutomaticTextReplacementEnabled = false
        body.isAutomaticSpellingCorrectionEnabled = false
        body.isContinuousSpellCheckingEnabled = false
        body.usesFindPanel = true
        body.isHorizontallyResizable = false
        body.isVerticallyResizable = true
        body.minSize = .zero
        body.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        body.autoresizingMask = .width
        body.textContainerInset = NSSize(width: 12, height: 12)
        body.textContainer?.lineFragmentPadding = 0
        body.textContainer?.containerSize = NSSize(width: 216, height: CGFloat.greatestFiniteMagnitude)
        body.textContainer?.widthTracksTextView = true
        body.setAccessibilityLabel("卡片文字")
        body.typingAttributes = defaults
        scroll.documentView = body
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func load(_ text: NSAttributedString, fontSize: CGFloat, foreground: NSColor) {
        isLoading = true
        defer { isLoading = false }
        body.breakUndoCoalescing()
        history.removeAllActions()
        size = Self.clamp(fontSize)
        let copy = NSMutableAttributedString(attributedString: text)
        Self.resize(copy, to: size)
        Self.detectLinks(in: copy)
        body.textStorage?.setAttributedString(copy)
        body.setSelectedRange(NSRange(location: 0, length: 0))
        body.typingAttributes = defaults
        restyle(foreground: foreground)
        body.scrollToBeginningOfDocument(nil)
    }

    func focus() {
        window?.makeFirstResponder(body)
    }

    func restyle(foreground: NSColor) {
        ink = foreground
        body.insertionPointColor = ink
        body.linkTextAttributes = [
            .foregroundColor: ink,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        if let storage = body.textStorage {
            storage.addAttribute(.foregroundColor, value: ink, range: NSRange(location: 0, length: storage.length))
        }
        body.typingAttributes[.foregroundColor] = ink
        paintChecks()
    }

    // Apply completion feedback only on screen. The user's original inline
    // attributes survive toggling a task and copying it into another app.
    private func paintChecks() {
        guard let layout = body.layoutManager else { return }
        let raw = body.string as NSString
        let entire = NSRange(location: 0, length: raw.length)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: entire)
        layout.removeTemporaryAttribute(.strikethroughStyle, forCharacterRange: entire)
        guard raw.length > 0, raw.contains("☑") || raw.contains("☐") else { return }
        var i = 0
        while i < raw.length {
            var end = 0
            var contentEnd = 0
            raw.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: i, length: 0))
            if let marker = CardListMarker(raw.substring(with: NSRange(location: i, length: contentEnd - i))),
                marker.kind == .checklist
            {
                let checked = marker.symbol == "☑"
                let index = i + marker.leading.utf16.count
                layout.addTemporaryAttribute(
                    .foregroundColor, value: checked ? NSColor.systemGreen : ink.withAlphaComponent(0.46),
                    forCharacterRange: NSRange(location: index, length: 1))
                let start = i + marker.prefixLength
                if checked && contentEnd > start {
                    layout.addTemporaryAttributes(
                        [
                            .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                            .foregroundColor: ink.withAlphaComponent(0.44),
                        ],
                        forCharacterRange: NSRange(location: start, length: contentEnd - start))
                }
            }
            i = end
        }
    }

    func setFontSize(_ size: CGFloat) {
        self.size = Self.clamp(size)
        guard let storage = body.textStorage else { return }
        Self.resize(storage, to: self.size)
        let font = body.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: self.size)
        body.typingAttributes[.font] = NSFontManager.shared.convert(font, toSize: self.size)
        body.scrollRangeToVisible(body.selectedRange())
        publish()
    }

    func format(_ action: EditorAction) {
        guard body.isEditable else { return }
        focus()
        switch action {
        case .bold, .italic, .underline, .strike: toggle(action)
        case .bullet, .number, .checklist: toggleList(action)
        case .link: editLink()
        case .calculate:
            if !calculate(returnKey: false) { NSSound.beep() }
        }
    }

    func textDidChange(_ notification: Notification) {
        if !body.hasMarkedText() { paintChecks() }
        publish()
    }

    private func publish() {
        guard !isLoading, !body.hasMarkedText(), let storage = body.textStorage else { return }
        onChange?(NSAttributedString(attributedString: storage))
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(144, max(8, value)) : 16
    }

    private static func resize(_ text: NSMutableAttributedString, to size: CGFloat) {
        text.beginEditing()
        text.enumerateAttribute(
            .font, in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired
        ) { font, range, _ in
            let face =
                (font as? NSFont).map { NSFontManager.shared.convert($0, toSize: size) }
                ?? .systemFont(ofSize: size)
            text.addAttribute(.font, value: face, range: range)
        }
        text.endEditing()
    }

    // NSTextView's change notifications and undo machinery require bracketing programmatic edits.
    private func replace(
        _ range: NSRange, with text: NSAttributedString, select: NSRange? = nil,
        attributesOnly: Bool = false
    ) {
        guard let storage = body.textStorage, NSMaxRange(range) <= storage.length,
            body.shouldChangeText(in: range, replacementString: attributesOnly ? nil : text.string)
        else { return }
        storage.replaceCharacters(in: range, with: text)
        body.setSelectedRange(select ?? NSRange(location: range.location + text.length, length: 0))
        body.didChangeText()
        body.scrollRangeToVisible(body.selectedRange())
    }

    private func toggle(_ action: EditorAction) {
        guard let storage = body.textStorage else { return }
        let range = body.selectedRange()
        let original =
            range.length == 0 ? body.typingAttributes : storage.attributes(at: range.location, effectiveRange: nil)
        let manager = NSFontManager.shared
        let trait: NSFontTraitMask = action == .bold ? .boldFontMask : .italicFontMask
        let key: NSAttributedString.Key = action == .underline ? .underlineStyle : .strikethroughStyle
        let fallback = NSFont.systemFont(ofSize: size)
        let removeTrait = manager.traits(of: original[.font] as? NSFont ?? fallback).contains(trait)
        let removeLine = (original[key] as? Int ?? 0) != 0

        func toggled(_ original: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var attributes = original
            if action == .bold || action == .italic {
                let font = original[.font] as? NSFont ?? fallback
                attributes[.font] =
                    removeTrait
                    ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
            } else {
                attributes[key] = removeLine ? nil : NSUnderlineStyle.single.rawValue
            }
            return attributes
        }

        if range.length == 0 {
            body.typingAttributes = toggled(original)
        } else {
            let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            copy.enumerateAttributes(
                in: NSRange(location: 0, length: copy.length), options: .longestEffectiveRangeNotRequired
            ) { attributes, part, _ in
                copy.setAttributes(toggled(attributes), range: part)
            }
            replace(range, with: copy, select: range, attributesOnly: true)
        }
    }

    private func toggleList(_ action: EditorAction) {
        guard let storage = body.textStorage else { return }
        let source = body.string as NSString
        let selection = body.selectedRange()
        let lines = source.lineRange(for: selection)
        let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: lines))
        CardListMarker.apply(action, to: copy, attributes: defaults)
        let next: NSRange
        if selection.length > 0 {
            next = NSRange(location: lines.location, length: copy.length)
        } else {
            let prefix = CardListMarker(copy.string)?.prefixLength ?? 0
            let offset = max(prefix, selection.location - lines.location + copy.length - lines.length)
            next = NSRange(location: lines.location + min(offset, copy.length), length: 0)
        }
        replace(lines, with: copy, select: next)
    }

    fileprivate func checkBox(at point: NSPoint) -> Bool {
        guard let layout = body.layoutManager, let container = body.textContainer, let storage = body.textStorage
        else { return false }
        let origin = body.textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layout.glyphIndex(for: local, in: container)
        guard glyph < layout.numberOfGlyphs,
            layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local)
        else { return false }
        let range = NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 1)
        guard range.location < storage.length else { return false }
        let character = (body.string as NSString).character(at: range.location)
        guard character == 0x2610 || character == 0x2611 else { return false }
        let attributes = storage.attributes(at: range.location, effectiveRange: nil)
        let changed = NSAttributedString(string: character == 0x2610 ? "☑" : "☐", attributes: attributes)
        replace(range, with: changed, select: body.selectedRange())
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !body.hasMarkedText(),
            body.selectedRange().length == 0
        else { return false }
        let source = body.string as NSString
        let line = source.lineRange(for: body.selectedRange())
        guard let marker = CardListMarker(source.substring(with: line)) else {
            return calculate(returnKey: true)
        }
        guard body.selectedRange().location >= line.location + marker.prefixLength else { return false }
        let rest = NSRange(
            location: line.location + marker.prefixLength, length: line.length - marker.prefixLength)
        if source.substring(with: rest).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            replace(
                NSRange(location: line.location, length: marker.prefixLength), with: NSAttributedString(string: "")
            )
        } else {
            replace(
                body.selectedRange(),
                with: NSAttributedString(string: "\n" + marker.continuation, attributes: defaults))
        }
        return true
    }

    /// Explicit evaluation works on a selection or the current paragraph. Auto-evaluation only runs at EOL.
    fileprivate func calculate(returnKey: Bool, equalsKey: Bool = false) -> Bool {
        let source = body.string as NSString
        let selection = body.selectedRange()
        var start = 0
        var end = 0
        source.getLineStart(&start, end: nil, contentsEnd: &end, for: selection)
        if returnKey || equalsKey {
            guard selection.length == 0, selection.location == end else { return false }
        }
        if selection.length > 0 {
            start = selection.location
            end = NSMaxRange(selection)
        }
        let expression = source.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = returnKey ? CardCalculator.resultOnReturn(expression) : CardCalculator.result(expression)
        guard let answer else { return false }
        let prefix = expression.hasSuffix("=") || expression.hasSuffix("＝") ? " " : " = "
        let suffix = returnKey ? "\n" : ""
        var attributes = body.typingAttributes
        attributes[.link] = nil
        replace(
            NSRange(location: end, length: 0),
            with: NSAttributedString(string: prefix + answer + suffix, attributes: attributes))
        return true
    }
}

private final class CardTextView: NSTextView {
    weak var editor: CardEditor?

    // A drag into another app should never inherit the card's tint, size, or other local styling.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    override func mouseDown(with event: NSEvent) {
        if isEditable, event.clickCount == 1,
            editor?.checkBox(at: convert(event.locationInWindow, from: nil)) == true
        {
            window?.makeFirstResponder(self)
            return
        }
        super.mouseDown(with: event)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if let typed = string as? String, typed == "=" || typed == "＝", !hasMarkedText(),
            replacementRange.location == NSNotFound || replacementRange == selectedRange(),
            editor?.calculate(returnKey: false, equalsKey: true) == true
        {
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard window?.firstResponder === self, let editor,
            flags == .command || flags == [.shift, .command],
            let key = event.charactersIgnoringModifiers?.lowercased()
        else {
            return super.performKeyEquivalent(with: event)
        }

        if flags.contains(.shift) {
            switch key {
            case "z": undoManager?.redo()
            case "x": editor.format(.strike)
            case "7", "&": editor.format(.number)
            case "8", "*": editor.format(.bullet)
            case "9", "(": editor.format(.checklist)
            default: return super.performKeyEquivalent(with: event)
            }
        } else {
            switch key {
            case "a": selectAll(nil)
            case "x": cut(nil)
            case "c": copy(nil)
            case "v": paste(nil)
            case "z": undoManager?.undo()
            case "b": editor.format(.bold)
            case "i": editor.format(.italic)
            case "u": editor.format(.underline)
            case "k": editor.format(.link)
            case "\r", "\u{3}": editor.format(.calculate)
            default: return super.performKeyEquivalent(with: event)
            }
        }
        return true
    }
}

extension CardEditor {
    private static func safeURL(_ input: String) -> URL? {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.contains(where: { $0.isWhitespace }) else { return nil }
        if !raw.contains(":") {
            guard raw.contains(".") else { return nil }
            raw = raw.contains("@") ? "mailto:" + raw : "https://" + raw
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "mailto", url.path.contains("@") { return url }
        guard ["http", "https"].contains(scheme), url.host?.isEmpty == false else { return nil }
        return url
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func detectLinks(in text: NSMutableAttributedString) {
        guard text.length > 0 else { return }
        let links = linkDetector?.matches(in: text.string, range: NSRange(location: 0, length: text.length)) ?? []
        for match in links {
            guard let value = match.url?.absoluteString, let url = safeURL(value),
                text.attribute(.link, at: match.range.location, effectiveRange: nil) == nil
            else { continue }
            text.addAttribute(.link, value: url, range: match.range)
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = Self.safeURL(String(describing: link)) { NSWorkspace.shared.open(url) }
        return true
    }

    private func editLink() {
        guard let storage = body.textStorage else { return }
        var selected = body.selectedRange()
        var existing: String?
        if storage.length > 0 {
            var linkedRange = NSRange()
            let location = min(selected.location, storage.length - 1)
            if let value = storage.attribute(.link, at: location, effectiveRange: &linkedRange) {
                existing = String(describing: value)
                if selected.length == 0 { selected = linkedRange }
            }
        }
        let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selected))
        let alert = NSAlert()
        alert.messageText = existing == nil ? "添加链接" : "编辑链接"
        alert.informativeText = "输入网址或电子邮件地址。按住 ⌘ 点击链接即可打开。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 296, height: 24))
        field.placeholderString = "https://example.com"
        field.stringValue = existing ?? Self.safeURL(copy.string)?.absoluteString ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: "取消")
        if existing != nil { alert.addButton(withTitle: "移除链接") }
        alert.window.initialFirstResponder = field
        alert.window.level = .popUpMenu
        defer { focus() }
        while true {
            let choice = alert.runModal()
            guard choice == .alertFirstButtonReturn || choice == .alertThirdButtonReturn else { return }
            guard NSMaxRange(selected) <= storage.length,
                copy.string == storage.attributedSubstring(from: selected).string
            else { return }
            if choice == .alertThirdButtonReturn {
                copy.removeAttribute(.link, range: NSRange(location: 0, length: copy.length))
            } else {
                guard let url = Self.safeURL(field.stringValue) else {
                    alert.informativeText = "请输入有效的网页或电子邮件地址。"
                    continue
                }
                if copy.length == 0 {
                    copy.append(NSAttributedString(string: field.stringValue, attributes: defaults))
                }
                copy.addAttribute(.link, value: url, range: NSRange(location: 0, length: copy.length))
            }
            replace(selected, with: copy, attributesOnly: copy.length == selected.length)
            body.typingAttributes[.link] = nil
            return
        }
    }

    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        let formats = NSMenu(title: "卡片格式")
        let choices: [(EditorAction, String, String, String, Bool)] = [
            (.bold, "粗体", "bold", "b", false), (.italic, "斜体", "italic", "i", false),
            (.underline, "下划线", "underline", "u", false), (.strike, "删除线", "strikethrough", "x", true),
            (.bullet, "项目符号", "list.bullet", "8", true), (.number, "编号", "list.number", "7", true),
            (.checklist, "核对清单", "checklist", "9", true), (.link, "链接…", "link", "k", false),
            (.calculate, "计算选中内容或本行", "equal", "\r", false),
        ]
        for (action, title, symbol, key, shift) in choices {
            if action == .bullet || action == .link { formats.addItem(.separator()) }
            let item = formats.addItem(withTitle: title, action: #selector(chooseFormat(_:)), keyEquivalent: key)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : .command
            item.target = self
            item.representedObject = action
        }
        let item = NSMenuItem(title: "卡片格式", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "卡片格式")
        item.submenu = formats
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
        return menu
    }

    @objc private func chooseFormat(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? EditorAction { format(action) }
    }
}
