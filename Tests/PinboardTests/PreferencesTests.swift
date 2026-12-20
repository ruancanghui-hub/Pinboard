import AppKit
import XCTest

@testable import Pinboard

@MainActor private final class TestKeyRegistry: PinKeyRegistering {
    var action: ((PinShortcut) -> Void)?
    var blocked: PinKey?
    var registered: [PinShortcut: PinKey] = [:]

    func register(_ key: PinKey, for shortcut: PinShortcut) -> Bool {
        guard key != blocked, !registered.values.contains(key) else { return false }
        registered[shortcut] = key
        return true
    }

    func clear() { registered.removeAll() }
}

final class PreferencesTests: XCTestCase {
    func testDefaultsAvoidTypingShortcuts() {
        XCTAssertEqual(PinShortcut.capture.preset.label, "⌥Tab")
        XCTAssertEqual(PinShortcut.text.preset.label, "⇧⌥Tab")
        XCTAssertEqual(Set(PinShortcut.defaults.values).count, PinShortcut.allCases.count)
        XCTAssertTrue(PinShortcut.defaults.values.allSatisfy(\.isValid))
        XCTAssertFalse(PinKey(9, []).isValid)
        XCTAssertFalse(PinKey(9, .shift).isValid)
        XCTAssertFalse(PinKey(9, .command).isValid)
        XCTAssertFalse(PinKey(256, .option).isValid)
        XCTAssertEqual(PinKey(9, [.option, .capsLock]), PinKey(9, .option))
    }

    @MainActor func testDetectionAndRollbackForOccupiedCombination() async throws {
        let domain = "test.keys." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { preferences.removePersistentDomain(forName: domain) }
        let registry = TestKeyRegistry()
        let controller = PreferencesController(defaults: preferences, registry: registry)
        registry.blocked = PinShortcut.capture.preset
        controller.startShortcuts()
        XCTAssertEqual(controller.alternatives[.capture], PinKey(21, [.control, .option]))
        XCTAssertEqual(controller.shortcutLabel(.capture), "⌃⌥4")
        XCTAssertTrue(controller.conflicts.isEmpty)
        XCTAssertEqual(controller.settings.shortcuts["capture"], PinShortcut.capture.preset)
        XCTAssertEqual(registry.registered.count, 8)
        controller.setShortcut(.text, to: PinShortcut.blank.preset)
        XCTAssertTrue(controller.warning?.contains(PinShortcut.blank.title) == true)
        XCTAssertEqual(registry.registered[.text], PinShortcut.text.preset)
        registry.blocked = PinKey(13, .option)
        controller.setShortcut(.text, to: registry.blocked)
        XCTAssertNotNil(controller.warning)
        XCTAssertEqual(registry.registered[.text], PinShortcut.text.preset)
        XCTAssertTrue(controller.conflicts.isEmpty)
        XCTAssertEqual(registry.registered.count, 8)

        var invoked: PinShortcut?
        controller.onShortcut = { invoked = $0 }
        registry.action?(.scroll)
        XCTAssertEqual(invoked, .scroll)
    }

    @MainActor func testPersistCustomizationsWithoutRegisteringSystemHotkeys() async throws {
        let domain = "test.prefs." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { preferences.removePersistentDomain(forName: domain) }
        let c = PreferencesController(defaults: preferences, registry: TestKeyRegistry())
        XCTAssertTrue(c.ocrLanguages.isEmpty)
        XCTAssertEqual(c.retentionDays, 7)
        XCTAssertTrue(c.openOnLaunch)
        XCTAssertEqual(c.fontSize, 16)
        var events = 0
        c.onChange = { events += 1 }
        c.settings.days = 0
        c.settings.size = 21
        c.settings.language = .traditional
        c.settings.restoreCards = false
        c.setShortcut(.scroll, to: nil)
        c.setShortcut(.unlock, to: PinKey(26, [.control, .shift]))
        XCTAssertEqual(events, 6)
        let next = PreferencesController(defaults: preferences, registry: TestKeyRegistry())
        XCTAssertEqual(next.retentionDays, 0)
        XCTAssertEqual(next.fontSize, 21)
        XCTAssertEqual(next.ocrLanguages, ["zh-Hant", "en-US"])
        XCTAssertFalse(next.openOnLaunch)
        XCTAssertEqual(next.shortcutLabel(.scroll), "")
        XCTAssertEqual(next.shortcutLabel(.unlock), "⌃⇧7")
        next.resetShortcuts()
        XCTAssertEqual(next.shortcutLabel(.scroll), "⌃⌥S")
        XCTAssertEqual(next.ocrLanguages, ["zh-Hant", "en-US"])
    }
}
