import AppKit
import Carbon.HIToolbox

enum PinShortcut: String, CaseIterable {
    case capture, text, scroll, blank, paste, recents, visibility, unlock

    var title: String {
        switch self {
        case .capture: return "区域或窗口截图"
        case .text: return "截取文字"
        case .scroll: return "滚动截图"
        case .blank: return "新建文字卡片"
        case .paste: return "从剪贴板新建"
        case .recents: return "最近的卡片"
        case .visibility: return "显示或隐藏卡片"
        case .unlock: return "解锁全部卡片"
        }
    }

    var symbol: String {
        switch self {
        case .capture: return "viewfinder"
        case .text: return "text.viewfinder"
        case .scroll: return "arrow.up.and.down.square"
        case .blank: return "square.and.pencil"
        case .paste: return "doc.on.clipboard"
        case .recents: return "clock"
        case .visibility: return "eye"
        case .unlock: return "lock.open"
        }
    }

    var preset: PinKey {
        switch self {
        case .capture: return PinKey(kVK_Tab, .option)
        case .text: return PinKey(kVK_Tab, [.shift, .option])
        case .scroll: return PinKey(kVK_ANSI_S, [.control, .option])
        case .blank: return PinKey(kVK_ANSI_N, [.control, .option])
        case .paste: return PinKey(kVK_ANSI_V, [.control, .option])
        case .recents: return PinKey(kVK_ANSI_R, [.control, .option])
        case .visibility: return PinKey(kVK_ANSI_H, [.control, .option])
        case .unlock: return PinKey(kVK_ANSI_U, [.control, .option])
        }
    }

    static var defaults: [String: PinKey] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.preset) })
    }
}

/// Persist physical keys so the same shortcut works with Chinese and Latin input methods.
struct PinKey: Codable, Hashable {
    let code: UInt32
    let modifiers: UInt32

    private static let flags: [(NSEvent.ModifierFlags, Int, String)] = [
        (.control, controlKey, "⌃"), (.shift, shiftKey, "⇧"),
        (.option, optionKey, "⌥"), (.command, cmdKey, "⌘"),
    ]
    private static let labels: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "–", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L", 38: "J", 39: "’", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "空格", 50: "`",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    init(_ code: Int, _ flags: NSEvent.ModifierFlags) {
        self.code = UInt32(code)
        modifiers = Self.flags.reduce(0) { result, flag in
            result | (flags.contains(flag.0) ? UInt32(flag.1) : 0)
        }
    }

    var isValid: Bool {
        let supported = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let commandShift = UInt32(cmdKey | shiftKey)
        return Self.labels[code] != nil && modifiers & ~supported == 0
            && (modifiers & UInt32(controlKey | optionKey) != 0 || modifiers == commandShift)
    }

    var label: String {
        let prefix = Self.flags.compactMap { (modifiers & UInt32($0.1)) != 0 ? $0.2 : nil }.joined()
        return prefix + (Self.labels[code] ?? "?")
    }
}

@MainActor
protocol PinKeyRegistering: AnyObject {
    var action: ((PinShortcut) -> Void)? { get set }
    func register(_ key: PinKey, for shortcut: PinShortcut) -> Bool
    func clear()
}

/// Carbon registers individual system shortcuts without listening to other applications' keystrokes.
@MainActor
final class PinKeyRegistry: PinKeyRegistering {
    var action: ((PinShortcut) -> Void)?
    private var handler: EventHandlerRef?
    private var keys = [EventHotKeyRef]()
    private static let signature: OSType = 0x5053_4244  // PSBD

    private func install() -> Bool {
        if handler != nil { return true }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, raw in
                var hotkey = EventHotKeyID()
                guard let raw, let event,
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey) == noErr,
                    hotkey.signature == PinKeyRegistry.signature,
                    PinShortcut.allCases.indices.contains(Int(hotkey.id))
                else { return OSStatus(eventNotHandledErr) }
                let registry = Unmanaged<PinKeyRegistry>.fromOpaque(raw).takeUnretainedValue()
                let shortcut = PinShortcut.allCases[Int(hotkey.id)]
                DispatchQueue.main.async { [weak registry] in registry?.action?(shortcut) }
                return noErr
            }, 1, &event, context, &handler) == noErr
    }

    func register(_ key: PinKey, for shortcut: PinShortcut) -> Bool {
        guard key.isValid, install(), let index = PinShortcut.allCases.firstIndex(of: shortcut) else {
            return false
        }
        let identifier = EventHotKeyID(signature: Self.signature, id: UInt32(index))
        var ref: EventHotKeyRef?
        guard
            RegisterEventHotKey(
                key.code, key.modifiers, identifier, GetApplicationEventTarget(),
                OptionBits(kEventHotKeyExclusive), &ref) == noErr, let ref
        else { return false }
        keys.append(ref)
        return true
    }

    func clear() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
    }

    deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
