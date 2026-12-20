import AppKit
import CoreImage
import CoreText
import CoreVideo
import XCTest

@testable import Pinboard

final class RecognitionTests: XCTestCase {
    private func canvas(height: Int = 240) throws -> CGContext {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 980, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx
    }

    func testBalancedStripesCoverEveryPixelExactlyOnce() {
        for height in [1, 2048, 2049, 32000] {
            let stripes = RecognitionPage.stripes(width: 700, height: height)
            XCTAssertEqual(stripes.flatMap { Array($0.rows) }, Array(0..<height))
            for stripe in stripes {
                XCTAssertEqual(stripe.convert(CGRect(x: 0, y: 0, width: 1, height: 1)), stripe.area)
                XCTAssertTrue(stripe.area.height <= 2432)
                XCTAssertTrue(stripe.area.maxY <= CGFloat(height))
            }
        }
    }

    func testPreservesRepeatedRowsAndDeduplicatesSamePosition() {
        func span(_ text: String, _ x: CGFloat, _ y: CGFloat, code: Bool = false) -> RecognitionPage.Span {
            .init(text: text, box: CGRect(x: x, y: y, width: 80, height: 30), isCode: code)
        }
        let samples = [
            span("Last", 20, 90), span("first", 10, 10), span("second", 100, 8),
            span("first", 11, 11), span("first", 10, 52), span("Last", 100, 150, code: true),
            span("https://example.org", 20, 260, code: true),
        ]
        XCTAssertEqual(RecognitionPage.compose(samples), "first second\nfirst\nLast\nhttps://example.org")
    }

    @MainActor
    func testTintRetainsAnAccentOnWhitePaper() throws {
        let ctx = try canvas()
        let white = NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: .zero)
        let neutral = try XCTUnwrap(RecognitionService.tint(white).usingColorSpace(.sRGB))
        XCTAssertLessThan(neutral.saturationComponent, 0.06)
        ctx.setFillColor(CGColor(red: 0.1, green: 0.25, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
        let tinted = NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: .zero)
        let tone = try XCTUnwrap(RecognitionService.tint(tinted).usingColorSpace(.sRGB))
        XCTAssertGreaterThan(tone.blueComponent, tone.redComponent + 0.09)
        XCTAssertGreaterThan(tone.redComponent, 0.72)
    }

    func testSeamDoesNotDropMisalignedObservations() {
        let stripes = RecognitionPage.stripes(width: 900, height: 2400)
        let first = CGRect(x: 20, y: 1190, width: 140, height: 24)
        let second = first.offsetBy(dx: 0, dy: -4)
        XCTAssertTrue(stripes[0].containsCenter(of: first))
        XCTAssertTrue(stripes[1].containsCenter(of: second))
        XCTAssertEqual(
            RecognitionPage.compose(
                [first, second].map {
                    .init(text: "文字识别", box: $0, isCode: false)
                }), "文字识别")
    }

    @MainActor
    func testServiceReportsUnsupportedLanguagesOnTheMainThread() async throws {
        let pixels = try XCTUnwrap(canvas().makeImage())
        let image = NSImage(cgImage: pixels, size: .zero)
        let result: Result<String, Error> = await withCheckedContinuation { continuation in
            RecognitionService().recognize(image, languages: ["unknown-language"]) { value in
                XCTAssertTrue(Thread.isMainThread)
                continuation.resume(returning: value)
            }
        }
        guard case .failure(RecognitionIssue.unsupportedLanguage) = result else {
            XCTFail("Unexpected response: \(result)")
            return
        }
    }

    /// Restricted, headless build hosts may lack access to IOSurface. Check
    /// the platform capability separately so Vision errors remain test failures.
    private func requireIOSurface() throws {
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary
        let status = CVPixelBufferCreate(
            nil, 980, 1392, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attrs, &buffer)
        try XCTSkipIf(
            status == kCVReturnAllocationFailed,
            "Cannot allocate an IOSurface pixel buffer on this test host (CVReturn -6662).")
        XCTAssertEqual(status, kCVReturnSuccess)
    }

    func testRealVisionWithEnglishChineseAndAnOverlappingStripe() throws {
        try requireIOSurface()
        let ctx = try canvas(height: 2400)
        func draw(_ string: String, top: Int) {
            let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 56, nil)
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(
                    string: string,
                    attributes: [
                        .init(kCTFontAttributeName as String): font,
                        .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
                    ]))
            ctx.textPosition = CGPoint(x: 70, y: ctx.height - top)
            CTLineDraw(line, ctx)
        }
        draw("Screen Memory", top: 140)
        draw("文字识别", top: 1220)
        draw("Summer Afternoon", top: 2240)
        let result = try RecognitionPage.read(try XCTUnwrap(ctx.makeImage()), languages: [], includeCodes: true)
        XCTAssertEqual(
            result.lowercased().replacingOccurrences(of: " ", with: ""), "screenmemory\n文字识别\nsummerafternoon")
    }

    func testRealVisionQRPayloadAsTextOnly() throws {
        try requireIOSurface()
        let payload = "https://example.org/test"
        let qr = try XCTUnwrap(
            CIFilter(
                name: "CIQRCodeGenerator",
                parameters: [
                    "inputMessage": Data(payload.utf8), "inputCorrectionLevel": "H",
                ])?.outputImage)
        let renderer = CIContext()
        let ctx = try canvas(height: 520)
        ctx.interpolationQuality = .none
        let dimension = Int(qr.extent.width) * 10
        ctx.draw(
            try XCTUnwrap(renderer.createCGImage(qr, from: qr.extent)),
            in: CGRect(x: 180, y: 50, width: dimension, height: dimension))
        let pixels = try XCTUnwrap(ctx.makeImage())
        let withCodes = try RecognitionPage.read(pixels, languages: ["en-US"], includeCodes: true)
        let withoutCodes = try RecognitionPage.read(pixels, languages: ["en-US"], includeCodes: false)
        XCTAssertTrue(withCodes.contains(payload))
        XCTAssertFalse(withoutCodes.contains(payload))
    }
}
