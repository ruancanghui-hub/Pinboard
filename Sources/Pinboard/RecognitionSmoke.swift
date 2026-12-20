import AppKit
import CoreImage
import CoreText

/// A deterministic in-memory exercise of the app's normal OCR pipeline. No
/// clipboard, display capture, documents, contacts or permissions are touched.
enum RecognitionSmoke {
    @MainActor
    static func smoke(completion: @escaping (Bool, String) -> Void) {
        let width = 980
        let height = 2400
        guard
            let canvas = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            completion(false, "无法创建测试画布")
            return
        }

        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): CTFontCreateWithName(
                "PingFangSC-Semibold" as CFString, 68, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        for (index, content) in ["Screen Memory", "文字识别", "Summer Afternoon"].enumerated() {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: content, attributes: attributes))
            canvas.textPosition = CGPoint(x: 72, y: height - [140, 1220, 2240][index])
            CTLineDraw(line, canvas)
        }
        guard let pixels = canvas.makeImage() else {
            completion(false, "无法生成测试图像")
            return
        }
        let image = NSImage(cgImage: pixels, size: NSSize(width: width, height: height))
        RecognitionService().recognize(image, languages: []) { result in
            switch result {
            case .failure(let error):
                completion(false, "Vision 识别失败 · " + error.localizedDescription)
            case .success(let text):
                let normalized = text.lowercased().filter { !$0.isWhitespace }
                let matched = ["screenmemory文字识别summerafternoon", "screenmemory文字識別summerafternoon"].contains(
                    normalized)
                let summary =
                    text.isEmpty ? "未识别到文字" : text.components(separatedBy: .newlines).joined(separator: " / ")
                DispatchQueue.global(qos: .userInitiated).async {
                    let codes = (try? Self.verifyBarcode()) == true
                    DispatchQueue.main.async {
                        completion(matched && codes, "Vision · " + summary + " QR on/off: " + String(codes))
                    }
                }
            }
        }
    }

    static func verifyBarcode() throws -> Bool {
        let payload = "https://example.org/test"
        guard
            let qr = CIFilter(
                name: "CIQRCodeGenerator",
                parameters: [
                    "inputMessage": Data(payload.utf8), "inputCorrectionLevel": "H",
                ])?.outputImage,
            let canvas = CGContext(
                data: nil, width: 980, height: 520, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let code = CIContext().createCGImage(qr, from: qr.extent)
        else { return false }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 980, height: 520))
        canvas.interpolationQuality = .none
        let side = qr.extent.width * 10
        canvas.draw(code, in: CGRect(x: 180, y: 50, width: side, height: side))
        guard let pixels = canvas.makeImage() else { return false }
        let yes = try RecognitionPage.read(pixels, languages: ["en-US"], includeCodes: true)
        let no = try RecognitionPage.read(pixels, languages: ["en-US"], includeCodes: false)
        return yes.contains(payload) && !no.contains(payload)
    }
}
