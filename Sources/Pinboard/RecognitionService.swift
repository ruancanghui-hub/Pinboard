import AppKit
import Vision

/// Convert NSImage while it still belongs to the UI thread. Vision processes
/// immutable snapshots serially, keeping the peak memory of long captures low.
@MainActor
final class RecognitionService {
    private let work = DispatchQueue(label: "pinboard.vision", qos: .userInitiated)
    var recognizesCodes = true

    func recognize(_ image: NSImage, languages: [String], completion: @escaping (Result<String, Error>) -> Void) {
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            DispatchQueue.main.async { completion(.failure(RecognitionIssue.invalidImage)) }
            return
        }
        let includeCodes = recognizesCodes
        work.async {
            let result = Result {
                try RecognitionPage.read(pixels, languages: languages, includeCodes: includeCodes)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

enum RecognitionIssue: LocalizedError {
    case invalidImage, unsupportedLanguage
    var errorDescription: String? {
        switch self {
        case .invalidImage: return "无法读取这张图片，请重新截图或导入图片。"
        case .unsupportedLanguage: return "当前 macOS 不支持所选的识别语言，请改用自动识别。"
        }
    }
}

enum RecognitionPage {
    struct Span {
        let text: String
        /// Pixel coordinates in the original image, measured from the top left.
        let box: CGRect
        let isCode: Bool
    }

    /// Balance the last stripe with its neighbors rather than leave a thin strip.
    /// Include a narrow tolerance around each interval. Keeping both
    /// observations until compose() avoids losing a line at a seam when the
    /// two estimates of its center fall on opposite sides of the cut.
    struct Stripe {
        let area: CGRect
        let rows: Range<Int>

        func convert(_ rect: CGRect) -> CGRect {
            CGRect(
                x: rect.minX * area.width, y: area.minY + (1 - rect.maxY) * area.height,
                width: rect.width * area.width, height: rect.height * area.height)
        }

        func containsCenter(of box: CGRect) -> Bool {
            let tolerance = min(40, box.height * 0.5)
            return box.midY >= CGFloat(rows.lowerBound) - tolerance
                && box.midY < CGFloat(rows.upperBound) + tolerance
        }
    }

    static func stripes(width: Int, height: Int) -> [Stripe] {
        let count = max(1, (height + 2047) / 2048)
        return (0..<count).map { i in
            let start = height * i / count
            let end = height * (i + 1) / count
            let low = max(0, start - 192)
            let high = min(height, end + 192)
            return Stripe(area: CGRect(x: 0, y: low, width: width, height: high - low), rows: start..<end)
        }
    }

    static func read(_ image: CGImage, languages: [String], includeCodes: Bool) throws -> String {
        let supported = try VNRecognizeTextRequest().supportedRecognitionLanguages()
        let preferred = languages.isEmpty ? ["zh-Hans", "zh-Hant", "en-US"] : languages
        let selected = preferred.compactMap { language in
            supported.first { $0.caseInsensitiveCompare(language) == .orderedSame }
                ?? supported.first { $0.hasPrefix(language + "-") }
        }
        guard !selected.isEmpty else { throw RecognitionIssue.unsupportedLanguage }
        var spans: [Span] = []
        for stripe in stripes(width: image.width, height: image.height) {
            try autoreleasepool {
                guard let crop = image.cropping(to: stripe.area) else { throw RecognitionIssue.invalidImage }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = languages.isEmpty
                request.recognitionLanguages = selected
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: crop)
                try handler.perform([request])
                func add(_ raw: String?, in rect: CGRect, isCode: Bool) {
                    let box = stripe.convert(rect)
                    guard stripe.containsCenter(of: box),
                        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
                    else { return }
                    spans.append(Span(text: text, box: box, isCode: isCode))
                }
                for observation in request.results ?? [] {
                    add(observation.topCandidates(1).first?.string, in: observation.boundingBox, isCode: false)
                }
                // Never visit a decoded URL. A barcode failure shouldn't discard
                // a successful text recognition pass.
                if includeCodes {
                    let codes = VNDetectBarcodesRequest()
                    try? handler.perform([codes])
                    for code in codes.results ?? [] {
                        add(code.payloadStringValue, in: code.boundingBox, isCode: true)
                    }
                }
            }
        }
        return compose(spans)
    }

    static func compose(_ spans: [Span]) -> String {
        let sorted = spans.sorted { $0.box.midY < $1.box.midY }
        var lines: [[Span]] = []
        for span in sorted where !span.isCode {
            if let first = lines.last?.first,
                abs(first.box.midY - span.box.midY) <= 0.45 * min(first.box.height, span.box.height)
            {
                // Rounding of two OCR boxes on opposite sides of a seam can
                // put the same printed line in both neighboring stripes.
                if lines[lines.count - 1].contains(where: {
                    $0.box.intersection(span.box).width > min($0.box.width, span.box.width) * 0.65
                }) {
                    continue
                }
                lines[lines.count - 1].append(span)
            } else {
                lines.append([span])
            }
        }
        var output = lines.map { line in
            line.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
        var seen = Set(output)
        for code in sorted where code.isCode && seen.insert(code.text).inserted {
            output.append(code.text)
        }
        return output.joined(separator: "\n")
    }
}
