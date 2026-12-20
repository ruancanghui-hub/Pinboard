import Foundation

enum EditorAction: CaseIterable {
    case bold, italic, underline, strike, bullet, number, checklist, link, calculate
}

/// Marker lengths and locations use UTF-16 throughout, as required by NSTextView.
struct CardListMarker {
    let kind: EditorAction
    let leading: String
    let prefixLength: Int
    let symbol: String

    private static let pattern = try! NSRegularExpression(
        pattern: #"^([ \t]*)(☐|☑|•|[-+*]|[0-9]{1,7}\.)[ \t]+"#
    )

    init?(_ line: String) {
        let string = line as NSString
        guard let match = Self.pattern.firstMatch(in: line, range: NSRange(location: 0, length: string.length))
        else { return nil }
        leading = string.substring(with: match.range(at: 1))
        symbol = string.substring(with: match.range(at: 2))
        prefixLength = match.range.length
        if symbol == "☐" || symbol == "☑" {
            kind = .checklist
        } else if symbol.hasSuffix(".") {
            kind = .number
        } else {
            kind = .bullet
        }
    }

    var continuation: String {
        switch kind {
        case .number: return leading + "\((Int(symbol.dropLast()) ?? 0) + 1). "
        case .checklist: return leading + "☐ "
        default: return leading + symbol + " "
        }
    }

    /// Toggle the same style off for a uniform selection, or assign one style to all selected lines.
    /// Only the markers are replaced, preserving inline formatting and link destinations.
    static func apply(
        _ action: EditorAction, to text: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any]
    ) {
        let source = text.string as NSString
        var lines = [(start: Int, marker: CardListMarker?)]()
        var cursor = 0
        repeat {
            let range = source.lineRange(for: NSRange(location: cursor, length: 0))
            lines.append((cursor, CardListMarker(source.substring(with: range))))
            cursor = NSMaxRange(range)
        } while cursor < source.length
        let remove = lines.allSatisfy { $0.marker?.kind == action }
        for (offset, info) in lines.enumerated().reversed() {
            let prefix: String
            if remove {
                prefix = ""
            } else {
                switch action {
                case .number: prefix = "\(offset + 1). "
                case .bullet: prefix = "• "
                case .checklist: prefix = info.marker?.symbol == "☑" ? "☑ " : "☐ "
                default: return
                }
            }
            let leading = info.marker?.leading ?? ""
            let range = NSRange(location: info.start, length: info.marker?.prefixLength ?? 0)
            text.replaceCharacters(
                in: range, with: NSAttributedString(string: leading + prefix, attributes: attributes))
        }
    }
}
