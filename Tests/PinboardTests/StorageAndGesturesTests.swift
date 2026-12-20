import AppKit
import ImageIO
import XCTest

@testable import Pinboard

final class StorageAndGesturesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func temporaryStore() throws -> CardStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinboardTests-\(UUID().uuidString)", isDirectory: true)
        let store = CardStore(root: root)
        try store.load()
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return store
    }

    private func screenshot() throws -> NSImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 960, height: 480, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.25, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 480))
        // Retina image: the stored PNG must preserve pixels, not logical points.
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 480, height: 240))
    }

    func testSaveAndReopenFormattedScreenCard() throws {
        let store = try temporaryStore()
        let card = PinCard(now: start)
        let text = NSMutableAttributedString(string: "标题 🚲\n☐ 修改过的识别文字")
        text.addAttributes(
            [
                .font: NSFont.boldSystemFont(ofSize: 17),
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ],
            range: NSRange(location: 0, length: 2))
        card.setText(text)
        card.originalOCR = "未编辑文字"
        card.isText = false
        card.frame = CGRect(x: -930, y: 20, width: 450, height: 225)
        card.textSize = CGSize(width: 330, height: 300)
        card.imageSize = card.frame.size
        card.dock = .right
        card.tintRGB = 0x2f83ce
        card.pinned = true
        card.opacity = 0.7
        try store.insert(card, image: screenshot())
        let beforeEdit = try Data(contentsOf: store.url(card))
        card.reminder = start.addingTimeInterval(24 * 3600)
        try store.save(card)
        let reloaded = CardStore(root: store.root)
        try reloaded.load()
        let saved = try XCTUnwrap(reloaded.cards[card.id])
        XCTAssertEqual(saved.created, start)
        XCTAssertEqual(saved.title, "标题 🚲")
        XCTAssertEqual(saved.originalOCR, "未编辑文字")
        XCTAssertEqual(saved.plain, text.string)
        XCTAssertEqual(saved.rich, card.rich)
        XCTAssertEqual(saved.attributed.string, text.string)
        XCTAssertEqual(saved.attributed.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
        XCTAssertEqual(saved.frame, card.frame)
        XCTAssertEqual(saved.imageSize, card.imageSize)
        XCTAssertEqual(saved.textSize, card.textSize)
        XCTAssertEqual(saved.dock, .right)
        XCTAssertEqual(saved.tint.pinRGB, 0x2f83ce)
        XCTAssertEqual(saved.opacity, 0.7)
        XCTAssertEqual(saved.reminder, card.reminder)
        XCTAssertTrue(saved.pinned)
        XCTAssertFalse(saved.isText)
        XCTAssertTrue(saved.hasImage)
        XCTAssertEqual(try Data(contentsOf: reloaded.url(saved)), beforeEdit)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(reloaded.url(saved) as CFURL, nil))
        let png = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(png.width, 960)
        XCTAssertEqual(png.height, 480)
        let thumbnail = try XCTUnwrap(reloaded.thumbnail(saved))
        XCTAssertLessThanOrEqual(thumbnail.size.width, 400)
        XCTAssertEqual(thumbnail.size.width / thumbnail.size.height, 2, accuracy: 0.01)
    }

    func testExportActiveSideAndHandleMissingOriginal() throws {
        let store = try temporaryStore()
        let card = PinCard(now: start)
        card.setText(NSAttributedString(string: "第一行\n第二行 🧊"))
        try store.insert(card, image: screenshot())
        let plain = store.root.appendingPathComponent("copy.txt")
        let rtf = store.root.appendingPathComponent("copy.rtf")
        let image = store.root.appendingPathComponent("copy.png")
        try store.write(card, to: plain)
        try store.write(card, to: rtf, rtf: true)
        XCTAssertEqual(try String(contentsOf: plain, encoding: .utf8), card.plain)
        let decoded = try NSAttributedString(
            data: Data(contentsOf: rtf),
            options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertEqual(decoded.string, card.plain)
        card.isText = false
        try store.write(card, to: image)
        XCTAssertEqual(try Data(contentsOf: image), try Data(contentsOf: store.url(card)))
        try FileManager.default.removeItem(at: store.url(card))
        XCTAssertNil(store.image(card))
        XCTAssertThrowsError(try store.write(card, to: image)) {
            XCTAssertEqual($0 as? CardError, .missingImage)
        }
        card.isText = true
        try store.write(card, to: plain)
        XCTAssertEqual(try String(contentsOf: plain, encoding: .utf8), card.plain)
    }

    func testStaleRichTextCannotReplaceCurrentPlainText() {
        let card = PinCard(now: start)
        card.setText(NSAttributedString(string: "旧文"))
        XCTAssertNotNil(card.rich)
        card.plain = "新文"
        card.fontSize = 23
        XCTAssertEqual(card.attributed.string, "新文")
        XCTAssertEqual((card.attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 23)
    }

    func testLoadIsolatesMalformedAndMismatchedDocuments() throws {
        let store = try temporaryStore()
        let older = PinCard(now: start)
        let newer = PinCard(now: start.addingTimeInterval(1))
        try store.insert(newer)
        try store.insert(older)
        for content in [Data("{".utf8), try JSONEncoder().encode(newer)] {
            let directory = store.root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try content.write(to: directory.appendingPathComponent("card.json"))
        }
        let link = store.root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: store.folder(older))
        let reloaded = CardStore(root: store.root)
        try reloaded.load()
        XCTAssertEqual(reloaded.sorted.map(\.id), [newer.id, older.id])
        XCTAssertEqual(reloaded.skipped, 2)
        // A stale instance with a matching UUID cannot overwrite the live card.
        newer.plain = "不应写入"
        XCTAssertThrowsError(try reloaded.save(newer)) { XCTAssertEqual($0 as? CardError, .deleted) }
        let check = CardStore(root: store.root)
        try check.load()
        XCTAssertEqual(check.cards[newer.id]?.plain, "")
    }

    func testExpirationUsesLastEditAndProtectsCardsInUse() throws {
        let card = PinCard(now: start)
        let day: TimeInterval = 86400
        card.modified = start.addingTimeInterval(day)
        let boundary = start.addingTimeInterval(day * 4)
        XCTAssertFalse(card.expired(days: 3, now: boundary))  // Still visible.
        card.visible = false
        XCTAssertFalse(card.expired(days: 3, now: boundary.addingTimeInterval(-1)))
        XCTAssertTrue(card.expired(days: 3, now: boundary))
        XCTAssertFalse(card.expired(days: 0, now: boundary))
        card.pinned = true
        XCTAssertFalse(card.expired(days: 3, now: boundary))
        card.pinned = false
        card.reminder = boundary.addingTimeInterval(-1)
        XCTAssertFalse(card.expired(days: 3, now: boundary))  // Pending even when overdue.
        card.reminder = nil
        card.notesLink = try NotesSync(store: OfflineNotes()).sync(link: nil, html: "<div>test</div>").link
        XCTAssertFalse(card.expired(days: 3, now: boundary))
    }

    private struct OfflineNotes: NotesStore {
        func create(html: String, image: URL?) throws -> NotesRecord {
            NotesRecord(id: "offline", html: html, modified: .distantPast, attachments: [])
        }
        func read(id: String, unchangedSince: Date?) throws -> NotesRecord? { throw NotesIssue.unavailable }
        func update(expected: NotesRecord, html: String, image: URL?) throws -> NotesRecord {
            throw NotesIssue.unavailable
        }
    }

    func testSwipeUsesDominantAxisAndThreshold() {
        XCTAssertNil(MotionTrace.edge(.init(dx: 64, dy: 64), threshold: 65))
        XCTAssertEqual(MotionTrace.edge(.init(dx: -65, dy: 64), threshold: 65), .left)
        XCTAssertEqual(MotionTrace.edge(.init(dx: 90, dy: -71), threshold: 65), .right)
        XCTAssertEqual(MotionTrace.edge(.init(dx: -70, dy: 120), threshold: 65), .top)
        XCTAssertEqual(MotionTrace.edge(.init(dx: 70, dy: -120), threshold: 65), .bottom)
    }

    func testDropUsesNearestEdgeOnOffsetDisplay() {
        let safe = CGRect(x: -1400, y: -240, width: 1200, height: 850)
        XCTAssertNil(MotionTrace.drop(safe.centerPoint, screen: safe))
        XCTAssertNil(MotionTrace.drop(.init(x: -1390, y: 100), screen: safe))
        XCTAssertEqual(MotionTrace.drop(.init(x: -1391, y: 100), screen: safe), .left)
        XCTAssertEqual(MotionTrace.drop(.init(x: -202, y: 602), screen: safe), .right)
        XCTAssertEqual(MotionTrace.drop(.init(x: -206, y: 609), screen: safe), .top)
        XCTAssertEqual(MotionTrace.drop(.init(x: -400, y: -240), screen: safe), .bottom)
    }

    func testDockSlotsPreserveOrderAvoidOverlapAndStayOnScreen() {
        let safe = CGRect(x: -1180, y: -250, width: 1180, height: 740)
        XCTAssertTrue(CardLayout.slots([], from: -50, to: 40).isEmpty)
        for edge in DockSide.allCases {
            let lo = (edge.vertical ? safe.minY : safe.minX) + 16
            let hi = (edge.vertical ? safe.maxY : safe.maxX) - 16
            for count in [1, 2, 3, 9, 41] {
                for desiredCenter in [lo - 100, (lo + hi) / 2, hi + 100] {
                    let slots = CardLayout.slots(Array(repeating: desiredCenter, count: count), from: lo, to: hi)
                    XCTAssertEqual(slots.count, count)
                    var previousEnd = lo
                    for (center, length) in slots {
                        XCTAssertGreaterThan(length, 0)
                        XCTAssertGreaterThanOrEqual(center - length / 2, previousEnd)
                        XCTAssertLessThanOrEqual(center + length / 2, hi)
                        let frame = CardLayout.dockFrame(
                            .zero, edge: edge, in: safe, slot: center, length: length, depth: 12)
                        XCTAssertTrue(safe.contains(frame))
                        switch edge {
                        case .left: XCTAssertEqual(frame.minX, safe.minX)
                        case .right: XCTAssertEqual(frame.maxX, safe.maxX)
                        case .top: XCTAssertEqual(frame.maxY, safe.maxY)
                        case .bottom: XCTAssertEqual(frame.minY, safe.minY)
                        }
                        previousEnd = center + length / 2
                    }
                }
            }
        }
    }

    func testImageFittingAndMovingToSmallerDisplay() {
        let screen = CGRect(x: -1000, y: -100, width: 1000, height: 800)
        let landscape = CardLayout.defaultImage(CGSize(width: 1600, height: 900), in: screen)
        XCTAssertEqual(landscape.width / landscape.height, 16.0 / 9, accuracy: 0.001)
        let strip = CardLayout.defaultImage(CGSize(width: 310, height: 6000), in: screen)
        XCTAssertEqual(strip.width, 310)
        XCTAssertLessThan(strip.height, screen.height)
        let card = CGRect.around(CGPoint(x: 100, y: -1000), CGSize(width: 1600, height: 260))
        XCTAssertEqual(card.inside(screen), CGRect(x: -1000, y: -100, width: 1000, height: 260))
        XCTAssertEqual(card.sized(strip).centerPoint, card.centerPoint)
    }

    func testShakeRequiresFastLargeRepeatedReversals() {
        func shaking(_ values: [CGFloat], step: Double = 0.08, vertical: Bool = false) -> Bool {
            var motion = MotionTrace()
            for (i, v) in values.enumerated() {
                let point = vertical ? CGPoint(x: 0, y: v) : CGPoint(x: v, y: 0)
                motion.track(point, at: Double(i) * step)
            }
            return motion.shaking
        }
        let deliberate: [CGFloat] = [0, 35, -20, 30, -15]
        XCTAssertTrue(shaking(deliberate))
        XCTAssertTrue(shaking(deliberate, vertical: true))
        XCTAssertFalse(shaking(deliberate, step: 0.25))
        XCTAssertFalse(shaking([0, 9, -8, 9, -8, 9, -8]))
        XCTAssertFalse(shaking([0, 25, 60, 125, 130, 180]))
        XCTAssertFalse(shaking([0, 50, -50, 50]))
    }

    func testVelocityIgnoresOldSamplesAndRejectsStaleShake() {
        var trace = MotionTrace()
        XCTAssertEqual(trace.velocity, .zero)
        for (i, x) in [0, 35, -20, 30, -15].enumerated() {
            trace.track(CGPoint(x: x, y: 0), at: Double(i) * 0.06)
        }
        XCTAssertTrue(trace.shaking)
        trace.track(CGPoint(x: 10, y: 100), at: 1)
        XCTAssertFalse(trace.shaking)
        XCTAssertEqual(trace.velocity, .zero)
        trace.track(CGPoint(x: 30, y: 90), at: 1.1)
        XCTAssertEqual(trace.velocity.dx, 200, accuracy: 0.001)
        XCTAssertEqual(trace.velocity.dy, -100, accuracy: 0.001)
    }
}
