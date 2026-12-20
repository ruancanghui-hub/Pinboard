import CoreGraphics
import Foundation

/// Vertical document stitching. Match the moving center, and always keep the first
/// header and the last footer. This avoids repeating sticky bars in every segment.
actor CaptureStitcher {
    enum Change: Equatable {
        case started
        case appended(Int)
        case stationary, noOverlap, atLimit, undone, failed
    }

    struct Progress {
        let change: Change
        let height: Int
        let canUndo: Bool
    }

    private struct Frame {
        let image: CGImage
        let luma: [UInt8]
    }

    // Only the last two steps retain a full screen. The remaining strips are
    // detached copies, as CGImage.cropping can retain the entire source surface.
    private var undo: [Frame] = []
    private var last: Frame?
    private var strips: [CGImage] = []
    private var height = 0
    private let columns = 56

    private func status(_ change: Change) -> Progress {
        Progress(change: change, height: height, canUndo: !undo.isEmpty)
    }

    func add(_ image: CGImage) -> Progress {
        let w = image.width
        let h = image.height
        guard h >= 64, w >= 16, let luma = scan(image) else { return status(.failed) }
        let frame = Frame(image: image, luma: luma)
        guard let previous = last else {
            guard let prefix = strip(image, start: 0, count: h - h / 6) else { return status(.failed) }
            strips = [prefix]
            height = h
            last = frame
            return status(.started)
        }
        guard previous.image.width == w, previous.image.height == h else { return status(.failed) }
        guard let dy = match(previous.luma, luma, h) else { return status(.noOverlap) }
        if dy == 0 { return status(.stationary) }
        guard height + dy <= 32_000, w * (height + dy) <= 52_000_000 else { return status(.atLimit) }
        guard let part = strip(image, start: h - h / 6 - dy, count: dy) else { return status(.failed) }
        strips.append(part)
        if undo.count == 2 { undo.removeFirst() }
        undo.append(previous)
        last = frame
        height += dy
        return status(.appended(dy))
    }

    func removeLast() -> Progress {
        guard let previous = undo.popLast() else { return status(.stationary) }
        height -= strips.removeLast().height
        last = previous
        return status(.undone)
    }

    func finish() -> CGImage? {
        guard let image = last?.image else { return nil }
        guard strips.count > 1 else { return image }
        guard let ctx = bitmap(image.width, height) else { return nil }
        // Quartz draws from the bottom, while CGImage.cropping starts at the top.
        var y = height
        for part in strips {
            y -= part.height
            ctx.draw(part, in: CGRect(x: 0, y: y, width: part.width, height: part.height))
        }
        guard let footer = image.cropping(to: CGRect(x: 0, y: image.height - y, width: image.width, height: y))
        else { return nil }
        ctx.draw(footer, in: CGRect(x: 0, y: 0, width: image.width, height: y))
        return ctx.makeImage()
    }

    private func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func strip(_ image: CGImage, start: Int, count: Int) -> CGImage? {
        guard let ctx = bitmap(image.width, count),
            let slice = image.cropping(to: CGRect(x: 0, y: start, width: image.width, height: count))
        else { return nil }
        ctx.draw(slice, in: CGRect(x: 0, y: 0, width: image.width, height: count))
        return ctx.makeImage()
    }

    private func scan(_ image: CGImage) -> [UInt8]? {
        let h = image.height
        guard
            let ctx = CGContext(
                data: nil, width: columns, height: h, bitsPerComponent: 8, bytesPerRow: columns,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let raw = ctx.data
        else { return nil }
        // Preserve single-pixel vertical shifts, sampling fewer columns instead.
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: h))
        return Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: columns * h))
    }

    private func match(_ old: [UInt8], _ current: [UInt8], _ h: Int) -> Int? {
        let top = h / 8
        let bottom = h - h / 6
        let rowStride = max(1, h / 100)
        let n = columns
        var movement = [Int](repeating: 0, count: h)
        var total = 0
        for y in top..<bottom {
            for x in 3..<(n - 3) {
                let i = y * n + x
                movement[y] += min(48, abs(Int(old[i]) - Int(current[i])))
            }
            total += movement[y]
        }
        if total < (bottom - top) * 8 { return 0 }

        // Choosing the most informative scanline in each bucket prevents the
        // stride from accidentally landing between every line of a text page.
        let samples = stride(from: top, to: bottom, by: rowStride).map { first in
            var best = first
            for y in first..<min(first + rowStride, bottom) where movement[y] > movement[best] {
                best = y
            }
            return best
        }

        // Rank shifts by residual error relative to *observed* movement in the
        // overlap. An all-white overlap must not beat a genuine textured match.
        var best = 0
        var score = 0.38
        let ceiling = min(h * 2 / 3, bottom - top - max(12, h / 12))
        for dy in 1...ceiling {
            var error = 0
            var variation = 0
            for y in samples {
                if y + dy >= bottom { break }
                variation += movement[y]
                if movement[y] == 0 && movement[y + dy] == 0 { continue }
                let i = y * n
                let j = (y + dy) * n
                for x in 3..<(n - 3) {
                    error += min(48, abs(Int(old[j + x]) - Int(current[i + x])))
                }
            }
            guard variation > 100 else { continue }
            let ratio = Double(error) / Double(variation)
            if ratio < score {
                score = ratio
                best = dy
                if error == 0 { break }
            }
        }
        guard best > 0 else { return nil }
        // Recheck the winner at full vertical resolution, including blank rows.
        var error = 0
        var variation = 0
        for y in top..<(bottom - best) {
            variation += movement[y]
            for x in 3..<(n - 3) {
                error += min(48, abs(Int(old[(y + best) * n + x]) - Int(current[y * n + x])))
            }
        }
        return variation > max(100, total / 22) && Double(error) < Double(variation) * 0.4 ? best : nil
    }
}
