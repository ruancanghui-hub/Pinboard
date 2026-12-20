import AppKit
import SwiftUI

struct RecentEntry: Identifiable {
    let id: UUID
    let created: Date
    let text: String
    let thumbnail: NSImage?
    let tint: NSColor
    let isText: Bool
    let pinned: Bool
    let visible: Bool
    let locked: Bool
    let reminder: Date?
}

enum RecentAction { case open, hide, pin, copy, export, delete, unlock }

enum RecentFilter: String, CaseIterable {
    case all = "全部"
    case pinned = "已固定"
    case images = "图片"
    case text = "文字"

    func includes(_ entry: RecentEntry) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return entry.pinned
        case .images: return !entry.isText
        case .text: return entry.isText
        }
    }
}

struct RecentDay: Identifiable {
    let id: Date
    var entries: [RecentEntry]
}

@MainActor
final class RecentList: ObservableObject {
    @Published var days: [RecentDay] = []
    @Published var selection: UUID?
    @Published var filter: RecentFilter = .all { didSet { rebuild(reset: true) } }
    @Published var query = "" { didSet { rebuild(reset: true) } }
    var entries: [RecentEntry] = [] { didSet { rebuild(reset: false) } }
    let columns = 2
    private(set) var results: [RecentEntry] = []
    var action: ((UUID, RecentAction) -> Void)?
    var capture: (() -> Void)?
    var newCard: (() -> Void)?
    @Published var searching = false
    @Published var session = UUID()
    var settings: (() -> Void)?
    var drag: ((RecentEntry, Bool) -> Void)?

    func clear() {
        searching = false
        query = ""
        filter = .all
    }

    private func rebuild(reset: Bool) {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        results = entries.filter { entry in
            filter.includes(entry) && words.allSatisfy { entry.text.localizedStandardContains($0) }
        }.sorted { $0.created > $1.created }
        let calendar = Calendar.autoupdatingCurrent
        var groups: [RecentDay] = []
        for record in results {
            let date = calendar.startOfDay(for: record.created)
            if groups.last?.id != date { groups.append(RecentDay(id: date, entries: [])) }
            groups[groups.count - 1].entries.append(record)
        }
        days = groups
        if reset || !results.contains(where: { $0.id == selection }) { selection = nil }
    }

    func move(dx: Int, dy: Int) {
        guard !results.isEmpty else { return }
        guard let index = results.firstIndex(where: { $0.id == selection }) else {
            selection = (dx < 0 || dy < 0) ? results.last?.id : results.first?.id
            return
        }
        if dy == 0 {
            selection = results[min(max(index + dx, 0), results.count - 1)].id
            return
        }
        // The last row of a day can be shorter than the row above and below.
        var rows: [ArraySlice<RecentEntry>] = []
        for group in days {
            let cards = group.entries
            for start in stride(from: 0, to: cards.count, by: columns) {
                rows.append(cards[start..<min(start + columns, cards.count)])
            }
        }
        for (row, cards) in rows.enumerated() {
            guard let i = cards.firstIndex(where: { $0.id == selection }), rows.indices.contains(row + dy) else {
                continue
            }
            let target = rows[row + dy]
            selection = target[target.startIndex + min(i - cards.startIndex, target.count - 1)].id
            return
        }
    }
}

private final class RecentWindow: NSPanel {
    var handle: ((NSEvent) -> Bool)?
    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func resignKey() {
        super.resignKey()
        dismiss?()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), handle?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !event.modifierFlags.contains(.command), handle?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class RecentsController {
    var onAction: ((UUID, RecentAction) -> Void)?
    var onNew: (() -> Void)?
    var onCapture: (() -> Void)?
    var onSettings: (() -> Void)?
    var onDrop: ((UUID, NSPoint) -> Void)?
    var isVisible: Bool { window?.isVisible == true }

    private let list = RecentList()
    private var window: RecentWindow?
    private var ghost: NSPanel?

    func update(_ entries: [RecentEntry]) { list.entries = entries }

    func show(_ entries: [RecentEntry]) {
        if window == nil { configure() }
        guard let panel = window,
            let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main
        else { return }
        if !isVisible {
            list.clear()
            list.session = UUID()
        }
        update(entries)
        let area = screen.visibleFrame
        let rows = list.days.reduce(0) { $0 + ($1.entries.count + 1) / 2 }
        let natural = 64 + min(4, CGFloat(rows)) * 142 + CGFloat(list.days.count) * 31
        let height = min(area.height - 24, max(270, min(560, natural)))
        let rect = NSRect(x: area.maxX - 316, y: area.maxY - height - 8, width: 304, height: height)
        panel.setFrame(rect, display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        ghost?.orderOut(nil)
        ghost = nil
        window?.orderOut(nil)
    }

    private func configure() {
        let panel = RecentWindow(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = "最近项目"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.handle = { [weak self] event in self?.handle(event) == true }
        panel.dismiss = { [weak self] in
            DispatchQueue.main.async {
                guard let self, let panel = self.window, !panel.isKeyWindow, panel.isVisible else { return }
                self.hide()
            }
        }
        list.action = { [weak self] id, action in
            guard let self else { return }
            self.window?.makeFirstResponder(nil)
            if action == .open { self.hide() }
            self.onAction?(id, action)
        }
        list.drag = { [weak self] card, finished in self?.drag(card, finished: finished) }
        list.capture = { [weak self] in
            self?.hide()
            self?.onCapture?()
        }
        list.newCard = { [weak self] in
            self?.hide()
            self?.onNew?()
        }
        list.settings = { [weak self] in
            self?.hide()
            self?.onSettings?()
        }

        let glass = NSVisualEffectView(frame: panel.contentLayoutRect)
        glass.material = .hudWindow
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerCurve = .continuous
        glass.layer?.cornerRadius = 22
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 0.7
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.23).cgColor
        let host = NSHostingView(rootView: RecentGrid(list: list))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        panel.contentView = glass
        window = panel
    }

    private func drag(_ card: RecentEntry, finished: Bool) {
        guard let panel = window, panel.isVisible else { return }
        let point = NSEvent.mouseLocation
        if finished {
            ghost?.orderOut(nil)
            ghost = nil
            guard !panel.frame.contains(point) else { return }
            hide()
            if let onDrop { onDrop(card.id, point) } else { onAction?(card.id, .open) }
            return
        }
        if ghost == nil {
            let preview = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 134, height: 134),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            preview.backgroundColor = .clear
            preview.isOpaque = false
            preview.ignoresMouseEvents = true
            preview.isReleasedWhenClosed = false
            preview.level = .popUpMenu
            preview.hidesOnDeactivate = false
            preview.alphaValue = 0.87
            preview.hasShadow = true
            preview.contentView = NSHostingView(rootView: RecentPreview(entry: card))
            ghost = preview
        }
        ghost?.setFrameOrigin(NSPoint(x: point.x - 67, y: point.y - 67))
        ghost?.orderFrontRegardless()
    }

    private func handle(_ event: NSEvent) -> Bool {
        let editor = window?.firstResponder as? NSTextView
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let selected = list.results.first(where: { $0.id == list.selection })
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f": list.searching = true
            case "w": hide()
            case "n": list.newCard?()
            case ",": list.settings?()
            default:
                guard editor == nil, let selected else { return false }
                switch event.keyCode {
                case 8: onAction?(selected.id, .copy)
                case 1: onAction?(selected.id, .export)
                case 35: onAction?(selected.id, .pin)
                case 51 where !event.isARepeat: onAction?(selected.id, .delete)
                default: return false
                }
            }
            return true
        }
        guard flags.isEmpty, editor?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 53:
            if list.searching || list.filter != .all { list.clear() } else { hide() }
        case 36, 76:
            if let entry = selected ?? list.results.first { list.action?(entry.id, .open) }
        case 125:
            if editor != nil { window?.makeFirstResponder(nil) }
            list.move(dx: 0, dy: 1)
        case 126 where editor == nil: list.move(dx: 0, dy: -1)
        case 123 where editor == nil: list.move(dx: -1, dy: 0)
        case 124 where editor == nil: list.move(dx: 1, dy: 0)
        case 49 where editor == nil:
            guard let selected, !event.isARepeat else { return false }
            list.action?(selected.id, selected.visible ? .hide : .open)
        default: return false
        }
        return true
    }
}
