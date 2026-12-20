import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum PinLanguage: String, CaseIterable, Codable {
    case automatic = "自动识别中英文"
    case simplified = "简体中文和英语"
    case traditional = "繁体中文和英语"
    case english = "英语"
    case japanese = "日语和英语"
    case korean = "韩语和英语"

    var codes: [String] {
        switch self {
        case .automatic: return []
        case .simplified: return ["zh-Hans", "en-US"]
        case .traditional: return ["zh-Hant", "en-US"]
        case .english: return ["en-US"]
        case .japanese: return ["ja-JP", "en-US"]
        case .korean: return ["ko-KR", "en-US"]
        }
    }
}

struct PinPreferences: Codable {
    static let retentionOptions = [3, 7, 14, 30, 0]
    var days = 7
    var language = PinLanguage.automatic
    var recognizeCodes = true
    var autoTint = true
    var restoreCards = true
    var dock = true
    var shake = true
    var size = 16
    var shortcuts = PinShortcut.defaults
}

enum PinPreferencePane: String, CaseIterable {
    case general, hotkeys, permissions

    var title: String {
        switch self {
        case .general: return "通用"
        case .hotkeys: return "快捷键"
        case .permissions: return "权限"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .hotkeys: return "keyboard"
        case .permissions: return "hand.raised"
        }
    }

    var id: NSToolbarItem.Identifier { .init(rawValue) }
    @MainActor var height: CGFloat {
        let desired: CGFloat = self == .permissions ? 360 : (self == .general ? 632 : 574)
        return min(desired, max(380, (NSScreen.main?.visibleFrame.height ?? 900) - 125))
    }
}

@MainActor
final class PreferencesController: NSObject, ObservableObject, NSWindowDelegate, NSToolbarDelegate {
    var onShortcut: ((PinShortcut) -> Void)?
    var onChange: (() -> Void)?
    var onRevealFolder: (() -> Void)?

    var retentionDays: Int { settings.days }
    var ocrLanguages: [String] { settings.language.codes }
    var recognizesCodes: Bool { settings.recognizeCodes }
    var autoTint: Bool { settings.autoTint }
    var openOnLaunch: Bool { settings.restoreCards }
    var gestureDocking: Bool { settings.dock }
    var shakeToDrag: Bool { settings.shake }
    var fontSize: CGFloat { CGFloat(settings.size) }

    @Published var settings: PinPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.settingsKey) }
            onChange?()
        }
    }
    @Published private(set) var pane = PinPreferencePane.general
    @Published private(set) var conflicts = Set<PinShortcut>()
    @Published private(set) var alternatives = [PinShortcut: PinKey]()
    @Published private(set) var recording: PinShortcut?
    @Published private(set) var warning: String?
    @Published private(set) var canCapture = false
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var loginError: String?

    private static let settingsKey = "Pinboard.preferences.v1"
    private let defaults: UserDefaults
    private let registry: PinKeyRegistering
    private var window: NSWindow?
    private var started = false
    private var monitor: Any?
    private var localKeys: Any?
    private var lastFired: (PinShortcut, TimeInterval)?
    private func trigger(_ key: PinShortcut) {
        guard recording == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastFired, lastFired.0 == key, now - lastFired.1 < 0.12 { return }
        lastFired = (key, now)
        onShortcut?(key)
    }

    override convenience init() {
        self.init(defaults: .standard, registry: PinKeyRegistry())
    }

    init(defaults: UserDefaults, registry: PinKeyRegistering) {
        self.defaults = defaults
        self.registry = registry
        var loaded =
            defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(PinPreferences.self, from: $0) } ?? PinPreferences()
        if !PinPreferences.retentionOptions.contains(loaded.days) { loaded.days = 7 }
        loaded.size = min(36, max(12, loaded.size))
        loaded.shortcuts = loaded.shortcuts.filter { PinShortcut(rawValue: $0.key) != nil && $0.value.isValid }
        settings = loaded
        super.init()
        registry.action = { [weak self] key in
            guard let self, self.recording == nil else { return }
            self.trigger(key)
        }
    }

    func shortcutLabel(_ shortcut: PinShortcut) -> String {
        conflicts.contains(shortcut)
            ? "" : (alternatives[shortcut] ?? settings.shortcuts[shortcut.rawValue])?.label ?? ""
    }

    func startShortcuts() {
        started = true
        refreshKeys(settings.shortcuts)
        // Some nonactivating panels receive a local keyDown instead of a
        // Carbon event. Never monitor events addressed to another process.
        if localKeys == nil, registry is PinKeyRegistry {
            localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.recording == nil else { return event }
                let pressed = PinKey(Int(event.keyCode), event.modifierFlags)
                guard
                    let key = PinShortcut.allCases.first(where: {
                        !self.conflicts.contains($0)
                            && (self.alternatives[$0] ?? self.settings.shortcuts[$0.rawValue]) == pressed
                    })
                else { return event }
                if !event.isARepeat { self.trigger(key) }
                return nil
            }
        }
    }

    private func refreshKeys(_ bindings: [String: PinKey]) {
        guard started else { return }
        registry.clear()
        var failures = Set<PinShortcut>()
        for shortcut in PinShortcut.allCases {
            if let key = bindings[shortcut.rawValue], !registry.register(key, for: shortcut) {
                failures.insert(shortcut)
            }
        }
        // Do not replace a user's custom combination or steal any key reserved
        // by another app. Only substitute blocked, unmodified factory bindings.
        var chosen: [PinShortcut: PinKey] = [:]
        let keys = [
            kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_6, kVK_ANSI_0, kVK_ANSI_3,
        ]
        for (shortcut, code) in zip(PinShortcut.allCases, keys)
        where failures.contains(shortcut)
            && bindings[shortcut.rawValue] == shortcut.preset
        {
            let candidates = [PinKey(code, [.control, .option]), PinKey(code, [.control, .option, .shift])]
            for candidate in candidates where !bindings.values.contains(candidate) {
                if registry.register(candidate, for: shortcut) {
                    chosen[shortcut] = candidate
                    failures.remove(shortcut)
                    break
                }
            }
        }
        alternatives = chosen
        conflicts = failures
    }

    func resetShortcuts() {
        stopRecording()
        refreshKeys(PinShortcut.defaults)
        settings.shortcuts = PinShortcut.defaults
    }

    func setShortcut(_ shortcut: PinShortcut, to key: PinKey?) {
        if let key {
            guard key.isValid else {
                warning = "请同时按住 ⌃、⌥ 或 ⇧⌘，再按字母、数字或功能键。"
                return
            }
            if let other = PinShortcut.allCases.first(where: {
                $0 != shortcut && settings.shortcuts[$0.rawValue] == key
            }) {
                warning = "「\(other.title)」已使用 \(key.label)，请换一个组合。"
                return
            }
        }
        stopRecording()
        var next = settings.shortcuts
        next[shortcut.rawValue] = key
        refreshKeys(next)
        if conflicts.contains(shortcut) || alternatives[shortcut] != nil {
            refreshKeys(settings.shortcuts)
            warning = "无法注册 \(key?.label ?? "")，请检查是否已被其他应用占用。"
        } else {
            settings.shortcuts = next
        }
    }

    func toggleRecording(_ shortcut: PinShortcut) {
        if recording == shortcut {
            cancelRecording()
            return
        }
        stopRecording()
        registry.clear()
        recording = shortcut
        // The monitor is local and exists only while the settings window has focus.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true, let active = self.recording else { return event }
            if !event.isARepeat {
                switch Int(event.keyCode) {
                case kVK_Escape: self.cancelRecording()
                case kVK_Delete, kVK_ForwardDelete: self.setShortcut(active, to: nil)
                default: self.setShortcut(active, to: PinKey(Int(event.keyCode), event.modifierFlags))
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        warning = nil
    }

    private func cancelRecording() {
        let wasRecording = recording != nil
        stopRecording()
        if wasRecording { refreshKeys(settings.shortcuts) }
    }

    func refreshPermissions() {
        loginStatus = SMAppService.mainApp.status
        if pane == .permissions { canCapture = CGPreflightScreenCaptureAccess() }
    }

    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "未能更改登录项。请将贴屏移至「应用程序」后重试。"
        }
        refreshPermissions()
    }

    func show() {
        if window == nil {
            let size = NSSize(width: 502, height: pane.height)
            let panel = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.title = pane.title
            panel.delegate = self
            let toolbar = NSToolbar(identifier: "Pinboard.Preferences")
            toolbar.delegate = self
            toolbar.displayMode = .iconAndLabel
            toolbar.allowsUserCustomization = false
            panel.toolbarStyle = .preference
            panel.toolbar = toolbar
            toolbar.selectedItemIdentifier = pane.id
            let host = NSHostingView(rootView: PinPreferencesView(controller: self))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(size)
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshPermissions() }
    func windowDidResignKey(_ notification: Notification) { cancelRecording() }
    func windowWillClose(_ notification: Notification) {
        cancelRecording()
        window = nil
    }

    private var paneIDs: [NSToolbarItem.Identifier] { PinPreferencePane.allCases.map(\.id) }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { paneIDs }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { paneIDs }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { paneIDs }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = PinPreferencePane(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(chooseTab(_:))
        return item
    }

    @objc private func chooseTab(_ item: NSToolbarItem) {
        guard let window, let next = PinPreferencePane(rawValue: item.itemIdentifier.rawValue) else { return }
        cancelRecording()
        pane = next
        window.toolbar?.selectedItemIdentifier = next.id
        refreshPermissions()
        window.title = next.title
        var frame = window.frame
        let delta = next.height - window.contentLayoutRect.height
        frame.origin.y -= delta
        frame.size.height += delta
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true, animate: true)
    }
}
