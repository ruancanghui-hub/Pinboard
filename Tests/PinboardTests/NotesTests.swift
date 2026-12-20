import AppKit
import XCTest

@testable import Pinboard

final class NotesTests: XCTestCase {
    // Never launch, inspect or modify a user's real Notes data in tests.
    private final class FakeStore: NotesStore {
        var note: NotesRecord?
        var writes = 0
        var simulateRace = false
        var rejectAttachment = false
        var lastImage: URL?
        var fastPolls = 0

        func replace(_ html: String, attachments: [String] = []) {
            let revision = (note?.modified ?? Date(timeIntervalSince1970: 1)).addingTimeInterval(1)
            note = NotesRecord(id: "note-1", html: html, modified: revision, attachments: attachments)
        }

        func read(id: String, unchangedSince: Date?) throws -> NotesRecord? {
            guard let note, id == note.id else { throw NotesIssue.unavailable }
            if note.modified == unchangedSince {
                fastPolls += 1
                return nil
            }
            return note
        }

        func create(html: String, image: URL?) throws -> NotesRecord {
            writes += 1
            lastImage = image
            let attach = image != nil && !rejectAttachment
            // Simulate Notes' normalization of tags and append an attachment.
            let value = html.replacingOccurrences(of: "<b>", with: "<strong>")
                .replacingOccurrences(of: "</b>", with: "</strong>")
            replace(value + (attach ? "<img src=\"data:local\">" : ""), attachments: attach ? ["a-1"] : [])
            return try XCTUnwrap(note)
        }

        func update(expected: NotesRecord, html: String, image: URL?) throws -> NotesRecord {
            if simulateRace { replace("<div>external edit</div>") }
            guard note?.fingerprint == expected.fingerprint else { throw NotesIssue.changed }
            return try create(html: html, image: image)
        }
    }

    private let store = FakeStore()
    private var sync: NotesSync { NotesSync(store: store) }
    private let first = "<div><b>first</b></div>"
    private let second = "<div>second</div>"

    func testRichTextRoundTrip() throws {
        let string = "☐  中英 🚲\n\n<&'\" >\nhttps://swift.org/\n"
        let text = NSMutableAttributedString(string: string)
        let range = NSRange(location: 0, length: 6)
        let descriptor = NSFont.systemFont(ofSize: 20).fontDescriptor.withSymbolicTraits([.italic, .bold])
        text.addAttributes(
            [
                .font: try XCTUnwrap(NSFont(descriptor: descriptor, size: 20)),
                .underlineStyle: 1, .strikethroughStyle: 1,
            ], range: range)
        let link = "https://swift.org/"
        text.addAttribute(
            .link, value: try XCTUnwrap(URL(string: link)), range: (string as NSString).range(of: link))
        let html = NotesText.html(text)
        XCTAssertTrue(html.contains("<b>"))
        XCTAssertTrue(html.contains("<i>"))
        XCTAssertTrue(html.contains("&lt;&amp;"))
        let decoded = try NotesText.attributed(html)
        XCTAssertEqual(decoded.string, string)
        XCTAssertEqual(NotesText.html(decoded), html)
    }

    func testCardTintAndFontSizeDoNotChangeFingerprint() {
        let value = NSMutableAttributedString(string: "hello world")
        let before = NotesText.html(value)
        value.addAttributes(
            [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.systemRed],
            range: .init(location: 2, length: 2))
        XCTAssertEqual(NotesText.html(value), before)
    }

    func testImportSafeLinksAndLists() throws {
        let rich = try NotesText.attributed(
            """
            <div><a href="javascript:alert(1)">safe</a><script>alert(1)</script></div>
            <ol><li>one</li><li>two</li></ol><div><img src="https://example.org/a.png"></div>
            """)
        XCTAssertNil(rich.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(rich.string, "safe\n1. one\n2. two")
        XCTAssertThrowsError(try NotesText.attributed("<!DOCTYPE x><div>hello</div>"))
        XCTAssertThrowsError(try NotesText.attributed("<table><tr><td>x</td></tr></table>"))
    }

    func testSerializedLinkAndRoundTripAvoidEcho() throws {
        let original = try sync.sync(link: nil, html: first)
        let link = try JSONDecoder().decode(NotesLink.self, from: JSONEncoder().encode(original.link))
        XCTAssertEqual(link, original.link)
        let poll = try sync.sync(link: link, html: first)
        XCTAssertNil(poll.importedText)
        XCTAssertEqual(store.fastPolls, 1)
        let edit = try sync.sync(link: link, html: second)
        XCTAssertEqual(store.note?.html, second)
        store.replace("<div>remote</div><div><b>bold</b></div>")
        let incoming = try sync.sync(link: edit.link, html: second)
        XCTAssertFalse(incoming.conflict)
        let imported = try XCTUnwrap(incoming.importedText)
        XCTAssertEqual(imported.string, "remote\nbold")
        let repeatSync = try sync.sync(link: incoming.link, html: NotesText.html(imported))
        XCTAssertNil(repeatSync.importedText)
        XCTAssertEqual(store.writes, 2)
    }

    func testConcurrentEditsPreserveBothVersions() throws {
        let initial = try sync.sync(link: nil, html: first)
        store.replace("<div>remote</div>")
        let result = try sync.sync(link: initial.link, html: second)
        XCTAssertTrue(result.conflict)
        XCTAssertEqual(result.importedText?.string, "remote")
        XCTAssertEqual(store.note?.html, "<div>remote</div>")
        XCTAssertEqual(store.writes, 1)
        let remote = try XCTUnwrap(result.importedText)
        let poll = try sync.sync(link: result.link, html: NotesText.html(remote))
        XCTAssertNil(poll.importedText)
        XCTAssertEqual(store.writes, 1)
    }

    func testRaceBetweenReadAndWriteAborts() throws {
        let initial = try sync.sync(link: nil, html: first)
        store.simulateRace = true
        XCTAssertThrowsError(try sync.sync(link: initial.link, html: second)) {
            XCTAssertEqual($0 as? NotesIssue, .changed)
        }
        XCTAssertEqual(store.note?.html, "<div>external edit</div>")
        XCTAssertEqual(store.writes, 1)
    }

    func testDeletedNoteIsNotRecreated() throws {
        let initial = try sync.sync(link: nil, html: first)
        store.note = nil
        XCTAssertThrowsError(try sync.sync(link: initial.link, html: second))
        XCTAssertEqual(store.writes, 1)
    }

    func testNeverOverwriteUserAttachments() throws {
        let initial = try sync.sync(link: nil, html: first)
        store.replace("<div>external edit</div>", attachments: ["scan"])
        let imported = try sync.sync(link: initial.link, html: first)
        XCTAssertThrowsError(try sync.sync(link: imported.link, html: second)) {
            XCTAssertEqual($0 as? NotesIssue, .attachment)
        }
        XCTAssertEqual(store.writes, 1)
    }

    func testManagedScreenshotAndAttachmentFailure() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("screenshot".utf8).write(to: url)
        let initial = try sync.sync(link: nil, html: first, imageURL: url)
        XCTAssertNil(initial.warning)
        XCTAssertEqual(store.lastImage, url)
        let edit = try sync.sync(link: initial.link, html: second, imageURL: url)
        XCTAssertNil(edit.warning)
        XCTAssertEqual(store.lastImage, url)
        try Data("other".utf8).write(to: url)
        XCTAssertThrowsError(try sync.sync(link: edit.link, html: first, imageURL: url))
        store.rejectAttachment = true
        let failure = try sync.sync(link: nil, html: second, imageURL: url)
        XCTAssertNotNil(failure.warning)
        XCTAssertEqual(store.note?.html, second)
    }
}
