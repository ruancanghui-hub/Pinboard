import AppKit
import CryptoKit

/// Each link addresses one note by its stable Notes identifier. No title
/// searches and no persisted copy of a note's contents are needed.
struct NotesLink: Codable, Equatable {
    let id: String
    fileprivate let cardHash: String
    fileprivate let noteHash: String
    fileprivate let modified: Date
    fileprivate let verified: Date
    fileprivate let ownedImage: String?
    fileprivate let sourceImage: String?
}

struct NotesResult {
    let link: NotesLink
    let importedText: NSAttributedString?
    /// Keep the original card offline and give the link to a new copy of the
    /// remote text. The bridge does not write either version on a conflict.
    let conflict: Bool
    let warning: String?
}

@MainActor
final class NotesBridge {
    // Apple events can wait for macOS authorization. Serialize every event and
    // report only once on the main queue, keeping the card fully interactive.
    private static let queue = DispatchQueue(label: "pinboard.notes", qos: .utility)

    func sync(
        link: NotesLink?, title: String, text: NSAttributedString, imageURL: URL?,
        completion: @escaping (Result<NotesResult, Error>) -> Void
    ) {
        let html = NotesText.html(text)
        let emptyTitle = text.length == 0 && link == nil ? title : nil
        Self.queue.async {
            let result = Result {
                try NotesSync(store: AppleNotesStore()).sync(
                    link: link, html: html,
                    emptyTitle: emptyTitle, imageURL: imageURL)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

enum NotesIssue: LocalizedError, Equatable {
    case unavailable, protectedNote, unsupported, changed, attachment, permission, timeout
    case event(Int)

    var errorDescription: String? {
        switch self {
        case .permission: return "请在「系统设置 → 隐私与安全性 → 自动化」中允许此应用控制「备忘录」。"
        case .unavailable: return "找不到备忘录或默认账户。请确认备忘录仍在原账户中，或重新开启同步。"
        case .protectedNote: return "这条备忘录已锁定或共享。为保护隐私，已暂停同步。"
        case .unsupported: return "备忘录中有卡片无法保留的格式。为保留原文，已暂停同步。"
        case .changed: return "写入前检测到备忘录已更改，未覆盖对方内容。请稍后重试。"
        case .attachment: return "备忘录附件已更改或原截图不可用。为保留附件，已暂停写入。"
        case .timeout: return "备忘录响应超时，请先检查系统备忘录再重试。"
        case .event(let code): return "无法与系统备忘录通信（\(code)），请打开备忘录后重试。"
        }
    }
}

private func notesDigest(_ value: String) -> String {
    Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
}

struct NotesRecord {
    let id: String
    let html: String
    let modified: Date
    let attachments: [String]
    var attachmentFailed = false

    var fingerprint: String {
        notesDigest(html + "\u{0}" + attachments.joined(separator: "\u{0}"))
    }

    /// Only replace an image if it is still the unmodified screenshot we
    /// attached. Notes replaces *all* attachments on a body assignment.
    var imageFingerprint: String? {
        let matches = html.matches(of: NotesRecord.imageTag)
        guard !attachments.isEmpty || !matches.isEmpty else { return nil }
        return notesDigest(
            attachments.joined(separator: "\u{0}") + "\u{0}" + matches.map { String($0.output) }.joined())
    }

    private static let imageTag = try! Regex<Substring>(#"(?i)<img\b[^>]*>"#)
}

protocol NotesStore {
    /// A nil record means the modification date matches. Missing notes throw.
    func read(id: String, unchangedSince: Date?) throws -> NotesRecord?
    func create(html: String, image: URL?) throws -> NotesRecord
    func update(expected: NotesRecord, html: String, image: URL?) throws -> NotesRecord
}

struct NotesSync {
    let store: NotesStore

    func sync(link: NotesLink?, html: String, emptyTitle: String? = nil, imageURL: URL? = nil) throws
        -> NotesResult
    {
        let cardHash = notesDigest(html)
        var body = html
        if let title = emptyTitle, !title.isEmpty {
            body = NotesText.html(NSAttributedString(string: title))
        }
        guard let link else {
            let source = imageURL.flatMap(imageDigest)
            let record = try store.create(html: body, image: source == nil ? nil : imageURL)
            return sent(record, hash: cardHash, source: source, requestedImage: imageURL != nil)
        }

        let localChange = link.cardHash != cardHash
        // Skip the potentially multi-megabyte HTML body while nothing has
        // changed. Periodically verify it anyway, since dates can be rounded.
        let elapsed = Date().timeIntervalSince(link.verified)
        let canSkip =
            !localChange && (0..<90).contains(elapsed)
            && link.verified.timeIntervalSince(link.modified) > 1
        guard let remote = try store.read(id: link.id, unchangedSince: canSkip ? link.modified : nil) else {
            return NotesResult(link: link, importedText: nil, conflict: false, warning: nil)
        }
        guard remote.id == link.id else { throw NotesIssue.unavailable }
        let noteHash = remote.fingerprint
        if noteHash != link.noteHash {
            let imported = try NotesText.attributed(remote.html)
            let importedHash = notesDigest(NotesText.html(imported))
            let sameText = importedHash == cardHash
            let next = NotesLink(
                id: remote.id, cardHash: importedHash, noteHash: noteHash,
                modified: remote.modified, verified: Date(),
                ownedImage: link.ownedImage, sourceImage: link.sourceImage)
            return NotesResult(
                link: next, importedText: sameText ? nil : imported,
                conflict: localChange && !sameText, warning: nil)
        }
        if !localChange {
            let next = NotesLink(
                id: remote.id, cardHash: cardHash, noteHash: noteHash, modified: remote.modified,
                verified: Date(), ownedImage: link.ownedImage, sourceImage: link.sourceImage)
            return NotesResult(link: next, importedText: nil, conflict: false, warning: nil)
        }

        // Native checklists and complex embeds do not round-trip through
        // Notes' scripting dictionary. Never flatten them on a local edit.
        guard
            remote.html.range(
                of: #"(?i)<(?:ul|table|object|audio|video|iframe|embed|canvas|input)\b"#,
                options: .regularExpression) == nil
        else { throw NotesIssue.unsupported }
        var image: URL?
        if let fingerprint = remote.imageFingerprint {
            guard fingerprint == link.ownedImage, let source = link.sourceImage, let imageURL,
                source == imageDigest(imageURL)
            else { throw NotesIssue.attachment }
            image = imageURL
        }
        let record = try store.update(expected: remote, html: body, image: image)
        return sent(
            record, hash: cardHash, source: image == nil ? nil : link.sourceImage, requestedImage: image != nil)
    }

    private func imageDigest(_ url: URL) -> String? {
        guard url.isFileURL, ["png", "jpg", "jpeg", "heic", "tiff"].contains(url.pathExtension.lowercased()),
            let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty
        else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    private func sent(_ record: NotesRecord, hash: String, source: String?, requestedImage: Bool) -> NotesResult {
        // Notes normalizes the HTML, so track the *read-back* and the original
        // card separately. They need not have identical serialization.
        let attached = !record.attachmentFailed && source != nil && Set(record.attachments).count == 1
        let link = NotesLink(
            id: record.id, cardHash: hash, noteHash: record.fingerprint, modified: record.modified,
            verified: Date(), ownedImage: attached ? record.imageFingerprint : nil,
            sourceImage: attached ? source : nil)
        let warning = requestedImage && !attached ? "文字已同步，但未能确认截图附件，请检查系统备忘录。" : nil
        return NotesResult(link: link, importedText: nil, conflict: false, warning: warning)
    }
}
