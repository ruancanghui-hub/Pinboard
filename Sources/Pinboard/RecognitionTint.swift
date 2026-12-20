import AppKit

extension RecognitionService {
    /// Sample a small sRGB bitmap and vote by chroma. A white page with a blue
    /// accent yields a blue card, rather than an average indistinguishable gray.
    static func tint(_ image: NSImage) -> NSColor {
        let neutral = NSColor(srgbRed: 0.935, green: 0.943, blue: 0.958, alpha: 1)
        let side = 48
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let rgb = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: rgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { return neutral }
        ctx.interpolationQuality = .low
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Soft histogram bins straddle the wrap-around between red and pink.
        let count = 24
        var votes = [Double](repeating: 0, count: count)
        for index in stride(from: 0, to: side * side * 4, by: 4) where bytes[index + 3] > 64 {
            let r = Double(bytes[index])
            let g = Double(bytes[index + 1])
            let b = Double(bytes[index + 2])
            let high = max(r, g, b)
            let delta = high - min(r, g, b)
            guard delta > 14 else { continue }
            let hue: Double
            if high == r {
                hue = (g - b) / delta + 6
            } else if high == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            let position = hue * Double(count) / 6
            let fraction = position - floor(position)
            votes[Int(position) % count] += (1 - fraction) * delta
            votes[(Int(position) + 1) % count] += fraction * delta
        }
        guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[best] > 500 else {
            return neutral
        }
        let hue = CGFloat(best) / CGFloat(count)
        let strength = min(1, CGFloat(votes[best]) / 55_000)
        return NSColor(calibratedHue: hue, saturation: 0.12 + 0.085 * strength, brightness: 0.99, alpha: 1)
    }
}
