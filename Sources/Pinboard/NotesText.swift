import AppKit

/// Notes and AppKit use different rich text formats. Keep the card's own size
/// and color out of sync comparisons, even when an editor normalizes every run.
enum NotesText {
    private struct Style: Equatable {
        var traits: NSFontDescriptor.SymbolicTraits = []
        var underline = false
        var strike = false
        var link: URL?

        init() {}

        init(_ attributes: [NSAttributedString.Key: Any]) {
            if let font = attributes[.font] as? NSFont {
                traits = font.fontDescriptor.symbolicTraits.intersection([.bold, .italic])
            }
            underline = (attributes[.underlineStyle] as? NSNumber)?.intValue ?? 0 != 0
            strike = (attributes[.strikethroughStyle] as? NSNumber)?.intValue ?? 0 != 0
            if let value = attributes[.link] as? URL { link = NotesText.safeLink(value.absoluteString) }
            if let value = attributes[.link] as? String { link = NotesText.safeLink(value) }
        }

        func wrap(_ value: String) -> String {
            var result = value
            if traits.contains(.bold) { result = "<b>\(result)</b>" }
            if traits.contains(.italic) { result = "<i>\(result)</i>" }
            if underline { result = "<u>\(result)</u>" }
            if strike { result = "<strike>\(result)</strike>" }
            if let link { result = "<a href=\"\(NotesText.escape(link.absoluteString))\">\(result)</a>" }
            return result
        }

        func attributes() -> [NSAttributedString.Key: Any] {
            let base = NSFont.systemFont(ofSize: 15)
            let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
            var result: [NSAttributedString.Key: Any] = [.font: NSFont(descriptor: descriptor, size: 15) ?? base]
            if underline { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if strike { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link { result[.link] = link }
            return result
        }

        func adding(_ tag: String, _ element: XMLElement) -> Style {
            var result = self
            let face = element.attribute(forName: "face")?.stringValue?.lowercased() ?? ""
            let css =
                element.attribute(forName: "style")?.stringValue?.lowercased()
                .replacingOccurrences(of: " ", with: "") ?? ""
            if ["b", "strong", "h1", "h2", "h3"].contains(tag) || face.contains("bold")
                || css.contains("font-weight:bold") || css.contains("font-weight:700")
            {
                result.traits.insert(.bold)
            }
            if ["i", "em"].contains(tag) || face.contains("italic") || css.contains("font-style:italic") {
                result.traits.insert(.italic)
            }
            if tag == "u" || css.contains("underline") { result.underline = true }
            if ["strike", "s", "del"].contains(tag) || css.contains("line-through") { result.strike = true }
            if tag == "a", let href = element.attribute(forName: "href")?.stringValue {
                result.link = NotesText.safeLink(href)
            }
            return result
        }
    }

    private static func safeLink(_ value: String) -> URL? {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
            ["https", "http", "mailto", "tel"].contains(scheme)
        else { return nil }
        return url
    }

    private static func escape(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Also used as a canonical representation of a card, so run boundaries
    /// caused solely by size / tint / paragraph attributes are coalesced.
    static func html(_ text: NSAttributedString) -> String {
        let string = text.string as NSString
        var html = "<div>"
        var style = Style()
        var run = ""
        var empty = true
        func flush() {
            let lines = run.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                if index > 0 {
                    html += empty ? "<br></div><div>" : "</div><div>"
                    empty = true
                }
                if !line.isEmpty {
                    // Preserve indentation and repeated spaces in HTML.
                    let escaped = escape(line).replacingOccurrences(of: "\t", with: "&#9;")
                        .replacingOccurrences(of: #"^ | (?= |$)"#, with: "&nbsp;", options: .regularExpression)
                    html += style.wrap(escaped)
                    empty = false
                }
            }
            run = ""
        }
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let next = Style(attributes)
            if next != style {
                flush()
                style = next
            }
            run += string.substring(with: range)
        }
        flush()
        return html + (empty ? "<br></div>" : "</div>")
    }

    /// No WebView or HTML importer. Remote markup cannot resolve resources,
    /// fetch tracking URLs, turn into file attachments or run scripts.
    static func attributed(_ html: String) throws -> NSAttributedString {
        guard !html.isEmpty else { return NSAttributedString(string: "") }
        guard html.range(of: #"(?i)<!(?:DOCTYPE|ENTITY)\b"#, options: .regularExpression) == nil else {
            throw NotesIssue.unsupported
        }
        let cleaned = html.replacingOccurrences(
            of: #"(?i)<img\b[^>]*>"#, with: "", options: .regularExpression
        )
        let wrapped = "<html><head><meta charset=\"UTF-8\"></head><body>\(cleaned)</body></html>"
        let document = try XMLDocument(
            xmlString: wrapped, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        guard let body = document.rootElement()?.elements(forName: "body").first else {
            throw NotesIssue.unsupported
        }

        let text = NSMutableAttributedString()
        var listCounters = [Int]()
        var pendingLine = false
        func append(_ string: String, _ style: Style) {
            guard !string.isEmpty else { return }
            text.append(
                NSAttributedString(string: (pendingLine ? "\n" : "") + string, attributes: style.attributes()))
            pendingLine = false
        }
        func visit(_ node: XMLNode, _ parent: Style, depth: Int) throws {
            guard depth <= 100 else { throw NotesIssue.unsupported }
            if node.kind == .text {
                // Tidy inserts newlines at the ends of blocks.
                let value = (node.stringValue ?? "").replacingOccurrences(of: "\n", with: "")
                    .replacingOccurrences(of: "\u{00a0}", with: " ")
                append(value, parent)
                return
            }
            guard let element = node as? XMLElement, let tag = element.name?.lowercased() else { return }
            if ["head", "style", "script", "img", "iframe", "embed", "noscript"].contains(tag) { return }
            if ["table", "object", "audio", "video", "input", "canvas"].contains(tag) {
                throw NotesIssue.unsupported
            }
            let style = parent.adding(tag, element)
            let block = ["div", "p", "h1", "h2", "h3", "li", "blockquote", "pre"].contains(tag)
            if tag == "br" {
                append("\n", style)
                return
            }
            if tag == "ol" || tag == "ul" { listCounters.append(tag == "ol" ? 1 : 0) }
            if block && text.length > 0 { pendingLine = true }
            if tag == "li", let index = listCounters.last {
                append(index == 0 ? "• " : "\(index). ", style)
                if index > 0 { listCounters[listCounters.count - 1] += 1 }
            }
            let children = element.children ?? []
            if block && children.count == 1 && children[0].name?.lowercased() == "br" {
                // A solitary <br> represents one empty line.
                if pendingLine {
                    pendingLine = false
                    append("\n", style)
                }
            } else {
                for child in children { try visit(child, style, depth: depth + 1) }
            }
            if tag == "ol" || tag == "ul" { listCounters.removeLast() }
            if block && (children.count <= 1 || children.last?.name?.lowercased() != "br") {
                pendingLine = true
            }
        }
        try visit(body, Style(), depth: 0)
        return text
    }
}
