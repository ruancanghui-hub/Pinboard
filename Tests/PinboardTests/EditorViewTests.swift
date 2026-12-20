import AppKit
import XCTest

@testable import Pinboard

/// Exercises the actual AppKit editor in memory, without opening any windows.
final class EditorViewTests: XCTestCase {
    @MainActor func testEquationInsertionPublishesAndContinuesEditing() async {
        let editor = CardEditor()
        let view = editor.textView
        var observed = [String]()
        editor.onChange = { observed.append($0.string) }
        editor.load(NSAttributedString(string: "5*10"), fontSize: 20, foreground: .red)
        XCTAssertTrue(observed.isEmpty)
        view.setSelectedRange(NSRange(location: 4, length: 0))
        view.insertText("=", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "5*10 = 50")
        XCTAssertEqual(observed.last, "5*10 = 50")
        XCTAssertEqual(view.selectedRange().location, view.string.utf16.count)
        XCTAssertEqual(view.writablePasteboardTypes, [.string])

        editor.load(NSAttributedString(string: "金额 56÷7 元"), fontSize: 20, foreground: .black)
        view.setSelectedRange((view.string as NSString).range(of: "56÷7"))
        editor.format(.calculate)
        XCTAssertEqual(view.string, "金额 56÷7 = 8 元")
    }

    @MainActor func testInlineStylesSurviveSizingAndTintChanges() async throws {
        let editor = CardEditor()
        let view = editor.textView
        editor.load(NSAttributedString(string: "一个任务\n另一个任务"), fontSize: 16, foreground: .blue)
        view.selectAll(nil)
        editor.format(.checklist)
        XCTAssertEqual(view.string, "☐ 一个任务\n☐ 另一个任务")
        view.setSelectedRange(NSRange(location: 2, length: 4))
        editor.format(.bold)
        editor.format(.underline)
        editor.format(.strike)
        editor.setFontSize(28)
        editor.restyle(foreground: .red)
        let attributes = view.attributedString().attributes(at: 2, effectiveRange: nil)
        let font = try XCTUnwrap(attributes[.font] as? NSFont)
        XCTAssertEqual(font.pointSize, 28)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        XCTAssertEqual(attributes[.foregroundColor] as? NSColor, .red)
        XCTAssertEqual(attributes[.underlineStyle] as? Int, 1)
        XCTAssertEqual(attributes[.strikethroughStyle] as? Int, 1)
        XCTAssertNil(view.attributedString().attribute(.underlineStyle, at: 0, effectiveRange: nil))

        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        XCTAssertTrue(editor.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(view.string, "☐ 一个任务\n☐ 另一个任务\n☐ ")
        XCTAssertTrue(editor.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(view.string, "☐ 一个任务\n☐ 另一个任务\n")
        editor.load(NSAttributedString(string: "https://example.com"), fontSize: 16, foreground: .black)
        XCTAssertNotNil(view.attributedString().attribute(.link, at: 0, effectiveRange: nil))
    }
}
