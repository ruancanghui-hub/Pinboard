import AppKit
import XCTest

@testable import Pinboard

final class WorkflowTests: XCTestCase {
    @MainActor func testSearchFilteringAndCrossDayKeyboardSelection() async throws {
        let monday = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        func item(_ content: String, dayOffset: Int, pinned: Bool, text: Bool) -> RecentEntry {
            RecentEntry(
                id: UUID(), created: monday.addingTimeInterval(86400 * Double(dayOffset) + 5),
                text: content, thumbnail: nil, tint: .white, isText: text, pinned: pinned, visible: false,
                locked: false, reminder: nil)
        }
        let model = RecentList()
        let old = item("第一周 Meeting", dayOffset: 0, pinned: false, text: true)
        let new = item("第二周 Meeting", dayOffset: 1, pinned: true, text: false)
        model.entries = [old, new]
        XCTAssertEqual(model.days.count, 2)
        XCTAssertEqual(model.days.first?.entries.first?.id, new.id)
        model.move(dx: 0, dy: 1)
        XCTAssertEqual(model.selection, new.id)
        model.move(dx: 0, dy: 1)
        XCTAssertEqual(model.selection, old.id)
        model.query = "Meeting 第二"
        XCTAssertEqual(model.results.map(\.id), [new.id])
        model.filter = .text
        XCTAssertTrue(model.results.isEmpty)
        model.query = ""
        XCTAssertEqual(model.results.map(\.id), [old.id])
        model.filter = .pinned
        XCTAssertEqual(model.results.map(\.id), [new.id])
    }

    @MainActor func testCheckedTaskFeedbackDoesNotModifyExportedText() async throws {
        let editor = CardEditor()
        let sample = "☑ 到场\n☐ 准备"
        editor.load(NSAttributedString(string: sample), fontSize: 18, foreground: .black)
        let text = editor.textView
        let layout = try XCTUnwrap(text.layoutManager)
        XCTAssertNotNil(layout.temporaryAttribute(.strikethroughStyle, atCharacterIndex: 2, effectiveRange: nil))
        XCTAssertNil(layout.temporaryAttribute(.strikethroughStyle, atCharacterIndex: 7, effectiveRange: nil))
        XCTAssertNil(text.attributedString().attribute(.strikethroughStyle, at: 2, effectiveRange: nil))
        XCTAssertEqual(text.string, sample)
    }

    func testPlainRecognitionCanExportAsRTF() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CardStore(root: root)
        try store.load()
        let c = PinCard()
        c.plain = "识别结果 👍"
        try store.insert(c)
        let out = root.appendingPathComponent("verified.rtf")
        try store.write(c, to: out, rtf: true)
        let reopened = try NSAttributedString(
            url: out, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertEqual(reopened.string, c.plain)
    }
}
