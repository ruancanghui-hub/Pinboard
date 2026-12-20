import AppKit
import ImageIO
import UniformTypeIdentifiers

enum DockSide: String, Codable, CaseIterable {
    case left, right, top, bottom
    var vertical: Bool { self == .left || self == .right }
    var title: String {
        switch self {
        case .left: return "左侧"
        case .right: return "右侧"
        case .top: return "顶部"
        case .bottom: return "底部"
        }
    }
    var symbol: String { "arrow." + (self == .top ? "up" : self == .bottom ? "down" : rawValue) }
}

extension NSColor {
    convenience init(pinRGB value: Int) {
        self.init(
            srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    var pinRGB: Int {
        let c = usingColorSpace(.sRGB) ?? .white
        func channel(_ n: CGFloat) -> Int { Int((max(0, min(1, n)) * 255).rounded()) }
        return channel(c.redComponent) << 16 | channel(c.greenComponent) << 8 | channel(c.blueComponent)
    }
}

final class PinCard: Codable, Identifiable {
    let id: UUID
    let created: Date
    var modified: Date
    var plain = ""
    var originalOCR: String?
    var rich: Data?
    var hasImage = false
    var isText = true
    var pinned = false
    var locked = false
    var visible = true
    var opacity = 1.0
    var reminder: Date?
    var fontSize: CGFloat = 16
    var manualColor: Bool?
    var tintRGB = 0xfff3b7
    var frame: NSRect = .zero
    var imageSize: NSSize?
    var textSize: NSSize?
    var dock: DockSide?
    var notesLink: NotesLink?
    var syncError: String?
    var tint: NSColor { NSColor(pinRGB: tintRGB) }
    var ink: NSColor {
        let c = tint
        return c.redComponent * 0.299 + c.greenComponent * 0.587 + c.blueComponent * 0.114 < 0.51
            ? NSColor(pinRGB: 0xfafbff) : NSColor(pinRGB: 0x17181b)
    }
    var title: String {
        let line = plain.trimmingCharacters(in: .whitespacesAndNewlines).prefix(36).split(separator: "\n").first
        return line.map(String.init) ?? (isText ? "文字卡片" : "截图")
    }
    init(now: Date = Date()) {
        id = UUID()
        created = now
        modified = now
    }
    var attributed: NSAttributedString {
        if let rich,
            let result = try? NSAttributedString(
                data: rich, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
            result.string == plain
        {
            return result
        }
        return NSAttributedString(
            string: plain, attributes: [.foregroundColor: ink, .font: NSFont.systemFont(ofSize: fontSize)])
    }
    func setText(_ text: NSAttributedString) {
        plain = text.string
        rich = try? text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        modified = Date()
    }
    func expired(days: Int, now: Date) -> Bool {
        guard days > 0, !visible, !pinned, reminder == nil, notesLink == nil else { return false }
        return now.timeIntervalSince(modified) >= Double(days) * 86400
    }
}

enum CardError: LocalizedError {
    case noImage, missingImage, unreadable, deleted
    var errorDescription: String? {
        switch self {
        case .noImage: return "无法将图片编码为 PNG。"
        case .missingImage: return "找不到这张卡的截图文件。仍可查看或编辑卡片文字。"
        case .unreadable: return "无法打开此文件。请使用图片、纯文本或 RTF 文件。"
        case .deleted: return "卡片已移除。"
        }
    }
}

/// Immutable full-resolution PNGs and one replaceable document per card.
/// An interrupted edit or malformed document never invalidates the whole history.
final class CardStore {
    let root: URL
    private let fm = FileManager.default
    private let thumbs = NSCache<NSUUID, NSImage>()
    private(set) var cards: [UUID: PinCard] = [:]
    private(set) var skipped = 0
    var sorted: [PinCard] { cards.values.sorted { $0.created > $1.created } }

    static var standardURL: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent(
            "Pinboard", isDirectory: true)
    }
    init(root: URL) {
        self.root = root
        thumbs.totalCostLimit = 32 * 1024 * 1024
    }
    func folder(_ c: PinCard) -> URL { root.appendingPathComponent(c.id.uuidString, isDirectory: true) }
    private func json(_ c: PinCard) -> URL { folder(c).appendingPathComponent("card.json") }
    func url(_ c: PinCard) -> URL { folder(c).appendingPathComponent("Pinboard_\(c.id.uuidString).png") }
    func image(_ c: PinCard) -> NSImage? { c.hasImage ? NSImage(contentsOf: url(c)) : nil }
    func thumbnail(_ c: PinCard) -> NSImage? {
        guard c.hasImage else { return nil }
        if let known = thumbs.object(forKey: c.id as NSUUID) { return known }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 400,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url(c) as CFURL, nil),
            let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options)
        else { return nil }
        let output = NSImage(cgImage: cg, size: .zero)
        thumbs.setObject(output, forKey: c.id as NSUUID, cost: cg.bytesPerRow * cg.height)
        return output
    }
    func load() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let children = try fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)
        skipped = 0
        cards.removeAll()
        thumbs.removeAllObjects()
        for dir in children {
            guard let ident = UUID(uuidString: dir.lastPathComponent),
                (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
            else { continue }
            let file = dir.appendingPathComponent("card.json")
            guard let data = try? Data(contentsOf: file),
                let c = try? JSONDecoder().decode(PinCard.self, from: data), c.id == ident
            else {
                skipped += 1
                continue
            }
            cards[ident] = c
        }
    }
    func insert(_ c: PinCard, image: NSImage? = nil) throws {
        try fm.createDirectory(
            at: folder(c), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let image {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                let target = CGImageDestinationCreateWithURL(
                    url(c) as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CardError.noImage }
            CGImageDestinationAddImage(target, cg, nil)
            guard CGImageDestinationFinalize(target) else { throw CardError.noImage }
            c.hasImage = true
        }
        try JSONEncoder().encode(c).write(to: json(c), options: .atomic)
        cards[c.id] = c
    }
    func save(_ c: PinCard) throws {
        guard cards[c.id] === c else { throw CardError.deleted }
        try JSONEncoder().encode(c).write(to: json(c), options: .atomic)
    }
    func discard(_ c: PinCard) throws {
        guard cards[c.id] === c else { throw CardError.deleted }
        try fm.trashItem(at: folder(c), resultingItemURL: nil)
        cards.removeValue(forKey: c.id)
        thumbs.removeObject(forKey: c.id as NSUUID)
    }

    func write(_ c: PinCard, to dest: URL, rtf: Bool = false) throws {
        if c.isText {
            if rtf {
                let text = c.attributed
                let data = try text.data(
                    from: NSRange(location: 0, length: text.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                try data.write(to: dest, options: .atomic)
            } else {
                try Data(c.plain.utf8).write(to: dest, options: .atomic)
            }
        } else {
            let source = url(c)
            guard fm.fileExists(atPath: source.path) else { throw CardError.missingImage }
            if source.standardizedFileURL != dest.standardizedFileURL {
                try Data(contentsOf: source, options: .mappedIfSafe).write(to: dest, options: .atomic)
            }
        }
    }
    func dragURL(_ c: PinCard) throws -> URL {
        // Give drag destinations a disposable copy, never the original capture.
        let dir = fm.temporaryDirectory.appendingPathComponent(
            "Pinboard-Drag/\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dest = dir.appendingPathComponent(
            "Pinboard_\(c.id.uuidString.prefix(8))." + (c.isText ? "txt" : "png"))
        try write(c, to: dest)
        return dest
    }
}
