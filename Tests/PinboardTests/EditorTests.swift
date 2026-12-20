import XCTest

@testable import Pinboard

final class EditorTests: XCTestCase {
    func testArithmeticAndPrecision() {
        let cases = [
            "（２＋３）×4.5＝": "22.5", "3 + 4 * 2 / (1 - 5)^2": "3.5",
            "1+2−.5": "2.5", "-2^2": "-4", "2^3^2": "512", "2^-3": "0.125",
            "80 + 10%": "88", "80×10%": "8", "100-20%": "80", "25%": "0.25",
            "0.1 + 0.2": "0.3", "4÷(1+1)": "2", "90 x 15": "1350",
            "√(16) + 5": "9", "1.25e3 * 2": "2500", "3.1-3.1": "0",
        ]
        for (input, output) in cases {
            XCTAssertEqual(CardCalculator.result(input), output, input)
        }
    }

    func testIncompleteAndNonMathInputsStayIntact() {
        for line in [
            "", "  ", "3", "-63", "+86", "2++", "1/0", "2 + 3 = 5", "√-1",
            "(1+2", "2.1.3", "1 + 2 cats", "1e999 + 1", "a = 4", "12 3 + 4",
            String(repeating: "(", count: 100) + "2*3" + String(repeating: ")", count: 100),
            String(repeating: "1+", count: 1100) + "1",
        ] {
            XCTAssertNil(CardCalculator.result(line), String(line.prefix(32)))
        }
        XCTAssertNil(CardCalculator.resultOnReturn("2026-12-20"))
        XCTAssertNil(CardCalculator.resultOnReturn("2026/12/20"))
        XCTAssertNil(CardCalculator.resultOnReturn("010-12345678"))
        XCTAssertNil(CardCalculator.resultOnReturn("2²+4"))
        XCTAssertEqual(CardCalculator.resultOnReturn("9-3="), "6")
        XCTAssertEqual(CardCalculator.resultOnReturn("5×2"), "10")
        XCTAssertEqual(CardCalculator.resultOnReturn("24/8"), "3")
        XCTAssertEqual(CardCalculator.resultOnReturn("７－５"), "2")
    }

    func testListContinuationAndIndentation() {
        XCTAssertEqual(CardListMarker("☑ 已完成")?.continuation, "☐ ")
        XCTAssertEqual(CardListMarker("  99. 查阅资料")?.continuation, "  100. ")
        XCTAssertEqual(CardListMarker("- item")?.continuation, "- ")
        XCTAssertNil(CardListMarker("3.14"))
        XCTAssertNil(CardListMarker("任务 ☐ 未完成"))
    }

    func testListFormattingPreservesRichTextAndUnicode() {
        let key = NSAttributedString.Key("custom")
        let string = NSMutableAttributedString(string: "试验🧑‍🔬\n回看\n", attributes: [key: "keep"])
        CardListMarker.apply(.number, to: string, attributes: [:])
        XCTAssertEqual(string.string, "1. 试验🧑‍🔬\n2. 回看\n")
        CardListMarker.apply(.checklist, to: string, attributes: [:])
        XCTAssertEqual(string.string, "☐ 试验🧑‍🔬\n☐ 回看\n")
        CardListMarker.apply(.checklist, to: string, attributes: [:])
        XCTAssertEqual(string.string, "试验🧑‍🔬\n回看\n")
        XCTAssertEqual(string.attribute(key, at: string.length - 2, effectiveRange: nil) as? String, "keep")
        CardListMarker.apply(.bullet, to: string, attributes: [:])
        XCTAssertEqual(string.string, "• 试验🧑‍🔬\n• 回看\n")
    }

    func testEmptyAndMixedLists() {
        let string = NSMutableAttributedString(string: "")
        CardListMarker.apply(.checklist, to: string, attributes: [:])
        XCTAssertEqual(string.string, "☐ ")
        let mixed = NSMutableAttributedString(string: "☑ 完成\n\n- 新项目")
        CardListMarker.apply(.checklist, to: mixed, attributes: [:])
        XCTAssertEqual(mixed.string, "☑ 完成\n☐ \n☐ 新项目")
    }
}
