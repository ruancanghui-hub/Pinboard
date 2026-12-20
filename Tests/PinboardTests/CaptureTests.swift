import CoreGraphics
import XCTest

@testable import Pinboard

final class CaptureTests: XCTestCase {
    private let width = 240
    private let rows = 360

    // Striped text-like content between two sticky bars. The CGImage data starts
    // at the top-left, matching the ScreenCaptureKit buffer orientation.
    private func document(start: Int, count: Int = 360, solid: UInt8? = nil) throws -> CGImage {
        let pitch = width * 4
        var pixels = [UInt8](repeating: 255, count: pitch * count)
        for y in 0..<count {
            for x in 0..<width {
                let row = y + start
                let v: UInt8
                if let solid {
                    v = solid
                } else if y < 35 {
                    v = 75
                } else if y >= count - 40 {
                    v = 12
                } else if row % 18 < 7 || x % 12 < 4 {
                    v = 255
                } else {
                    v = UInt8((x * 17 + row * row + row * 7 + (x * row / 15)) % 173)
                }
                let offset = y * pitch + x * 4
                pixels[offset] = v
                pixels[offset + 1] = v
                pixels[offset + 2] = v
            }
        }
        return try XCTUnwrap(
            CGImage(
                width: width, height: count, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: pitch, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(pixels) as CFData)!,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func bytes(_ image: CGImage) throws -> Data {
        let pitch = image.width * 4
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: pitch, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(ctx.data), count: pitch * image.height)
    }

    func testScrollingAndUndoPreserveAllRowsAndBothStickyBars() async throws {
        let stitcher = CaptureStitcher()
        let first = try document(start: 0)
        let started = await stitcher.add(first)
        XCTAssertEqual(started.change, .started)
        let same = await stitcher.add(first)
        XCTAssertEqual(same.change, .stationary)
        var offset = 0
        for delta in [1, 64, 145, 33, 207, 93] {
            offset += delta
            let next = await stitcher.add(try document(start: offset))
            XCTAssertEqual(next.change, .appended(delta))
            XCTAssertEqual(next.height, rows + offset)
        }
        let merged = await stitcher.finish()
        XCTAssertEqual(try bytes(XCTUnwrap(merged)), try bytes(document(start: 0, count: rows + offset)))
        for dy in [93, 207] {
            offset -= dy
            let back = await stitcher.removeLast()
            XCTAssertEqual(back.height, rows + offset)
            let revised = await stitcher.finish()
            XCTAssertEqual(try bytes(XCTUnwrap(revised)), try bytes(document(start: 0, count: rows + offset)))
        }
        let limit = await stitcher.removeLast()
        XCTAssertFalse(limit.canUndo)
        XCTAssertEqual(limit.height, rows + offset)
    }

    func testUnmatchedScrollAndReverseDirectionDoNotCorruptOutput() async throws {
        let stitcher = CaptureStitcher()
        let frame = try document(start: 50)
        _ = await stitcher.add(frame)
        for start in [0, 866] {
            let missed = await stitcher.add(try document(start: start))
            XCTAssertEqual(missed.change, .noOverlap)
            XCTAssertEqual(missed.height, rows)
        }
        let result = await stitcher.finish()
        XCTAssertEqual(try bytes(XCTUnwrap(result)), try bytes(frame))
    }

    func testCrossDisplaySelectionHonorsNegativeOriginsAndRetinaScale() throws {
        let left = CaptureDisplay(
            frame: CGRect(x: -240, y: 50, width: 240, height: 360),
            pixels: try document(start: 0, solid: 32))
        let retina = CaptureDisplay(
            frame: CGRect(x: 0, y: 0, width: 120, height: 180),
            pixels: try document(start: 0, solid: 156))
        let region = CGRect(x: -25, y: 60, width: 50, height: 110)
        let output = try XCTUnwrap(CaptureDisplay.composite(region, screens: [left, retina]))
        XCTAssertEqual(output.width, 100)
        XCTAssertEqual(output.height, 220)
        XCTAssertEqual(
            retina.source(region.intersection(retina.frame)), CGRect(x: 0, y: 20, width: 50, height: 220))
        let raster = try bytes(output)
        XCTAssertEqual(raster[49 * 4], 32)
        XCTAssertEqual(raster[50 * 4], 156)
    }
}
