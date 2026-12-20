// Rebuild from the repository root with: swift script/Brand.swift
import AppKit

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
private let point = { (x: CGFloat, y: CGFloat) in CGPoint(x: x, y: y) }

private func color(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
    let channels = [16, 8, 0].map { CGFloat((rgb >> $0) & 0xff) / 255 }
    return CGColor(colorSpace: sRGB, components: channels + [alpha])!
}

// Coordinates are in a 1024-point, top-left-origin design space. All contours are
// rasterized at their destination scale, including the small Finder list icons.
private struct Mark {
    let context: CGContext
    let scale: CGFloat

    func fill(_ path: CGPath, _ stops: [(CGFloat, Int)], from a: CGPoint, to b: CGPoint) {
        let gradient = CGGradient(colorsSpace: sRGB, colors: stops.map { color($0.1) } as CFArray,
                                  locations: stops.map { $0.0 })!
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: a, end: b,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func shadow(_ path: CGPath, dx: CGFloat = 0, dy: CGFloat, blur: CGFloat, alpha: CGFloat) {
        context.saveGState()
        // Quartz shadow geometry is in untransformed bitmap coordinates.
        context.setShadow(offset: CGSize(width: dx * scale, height: -dy * scale),
                          blur: blur * scale, color: color(0x071741, alpha: alpha))
        context.addPath(path)
        context.setFillColor(color(0x203875))
        context.fillPath()
        context.restoreGState()
    }

    func highlight(_ path: CGPath, alpha: CGFloat) {
        guard scale >= 0.0625 else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.addPath(path)
        context.setLineWidth(6)
        context.setStrokeColor(color(0xffffff, alpha: alpha))
        context.strokePath()
        context.restoreGState()
    }

    func sheet(x: CGFloat, y: CGFloat, stops: [(CGFloat, Int)], rear: Bool = false) {
        let path = CGPath(roundedRect: CGRect(x: x, y: y, width: 712, height: 712),
                          cornerWidth: 152, cornerHeight: 152, transform: nil)
        if rear { shadow(path, dy: 16, blur: 32, alpha: 0.24) }
        else { shadow(path, dx: 6, dy: -6, blur: 20, alpha: 0.29) }
        fill(path, stops, from: point(x + 110, y - 40), to: point(x + 713, y + 540))
        highlight(path, alpha: 0.46)
    }

    func draw() {
        sheet(x: 230, y: 82, stops: [(0, 0x135fff), (0.42, 0x297bff), (0.75, 0x1539ce), (1, 0x071c74)], rear: true)
        sheet(x: 181, y: 131, stops: [(0, 0x9cbeff), (0.48, 0x7266ff), (1, 0x4321cc)])
        sheet(x: 131, y: 181, stops: [(0, 0xa3eeff), (0.45, 0x579eff), (0.85, 0x476cff), (1, 0x6776ff)])

        // The same arc bounds the paper and the raised edge of its curled corner.
        func curlEdge(_ path: CGMutablePath) {
            path.addCurve(to: point(519, 275), control1: point(456, 230), control2: point(490, 245))
            path.addLine(to: point(749, 504))
            path.addCurve(to: point(794, 614), control1: point(779, 534), control2: point(794, 568))
        }

        let paper = CGMutablePath()
        paper.move(to: point(235, 230))
        paper.addLine(to: point(410, 230))
        curlEdge(paper)
        paper.addLine(to: point(794, 789))
        paper.addCurve(to: point(641, 942), control1: point(794, 891), control2: point(743, 942))
        paper.addLine(to: point(235, 942))
        paper.addCurve(to: point(82, 789), control1: point(133, 942), control2: point(82, 891))
        paper.addLine(to: point(82, 383))
        paper.addCurve(to: point(235, 230), control1: point(82, 281), control2: point(133, 230))
        paper.closeSubpath()
        shadow(paper, dy: 16, blur: 34, alpha: 0.30)
        shadow(paper, dx: 12, dy: -9, blur: 22, alpha: 0.28)
        fill(paper, [(0, 0xffffff), (0.44, 0xfdfdff), (0.88, 0xe3eaff), (0.98, 0xdee6fc), (1, 0xb8c8e9)],
             from: point(380, 230), to: point(380, 942))
        highlight(paper, alpha: 0.84)

        let flap = CGMutablePath()
        flap.move(to: point(410, 230))
        curlEdge(flap)
        flap.addCurve(to: point(625, 561), control1: point(783, 548), control2: point(700, 560))
        flap.addCurve(to: point(463, 399), control1: point(492, 563), control2: point(461, 532))
        flap.addCurve(to: point(410, 230), control1: point(464, 324), control2: point(476, 241))
        flap.closeSubpath()
        context.saveGState()
        context.addPath(paper)
        context.clip()
        shadow(flap, dx: -20, dy: 26, blur: 46, alpha: 0.28)
        shadow(flap, dx: -4, dy: 8, blur: 13, alpha: 0.22)
        fill(flap, [(0, 0xd8e3ff), (0.18, 0xffffff), (0.44, 0xf4f7ff), (0.66, 0xc0d2f9),
                    (0.83, 0xedf6ff), (0.94, 0xffffff), (1, 0xbacdf3)],
             from: point(465, 559), to: point(640, 384))
        highlight(flap, alpha: 0.72)
        context.restoreGState()

        // Two recessed strokes stay readable down to the 16-point icon.
        let weight: CGFloat = scale < 0.0625 ? 67 : 56
        for (y, width): (CGFloat, CGFloat) in [(635, 444), (748, 279)] {
            let line = CGPath(roundedRect: CGRect(x: 209, y: y, width: width, height: weight),
                              cornerWidth: weight / 2, cornerHeight: weight / 2, transform: nil)
            context.saveGState()
            context.translateBy(x: 0, y: 5)
            context.setFillColor(color(0xffffff, alpha: 0.95))
            context.addPath(line)
            context.fillPath()
            context.restoreGState()
            fill(line, [(0, 0x061657), (0.25, 0x102e89), (1, 0x204bb2)],
                 from: point(209, y), to: point(209, y + weight))
        }
    }

    static func render(pixels: Int) throws -> Data {
        let scale = CGFloat(pixels) / 1024
        guard let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: sRGB,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        canvas.translateBy(x: 0, y: CGFloat(pixels))
        canvas.scaleBy(x: scale, y: -scale)
        Mark(context: canvas, scale: scale).draw()
        guard let image = canvas.makeImage(),
              let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return bytes
    }
}

// An ICNS file contains individually tagged image and mask representations.
// Write the container directly so regeneration also works without IconServices.
private func chunk(_ type: String, payload: Data) -> Data {
    precondition(type.utf8.count == 4)
    var bytes = Data(type.utf8)
    var length = UInt32(payload.count + 8).bigEndian
    withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
    bytes.append(payload)
    return bytes
}

// Older Finder / IconServices readers expect a separate mask for 16 and 32 pt entries.
private func smallIcon(_ size: Int) throws -> Data {
    let data = try Mark.render(pixels: size)
    guard let source = NSBitmapImageRep(data: data) else { throw CocoaError(.fileReadCorruptFile) }
    var pixels = Data(), mask = Data()
    for y in 0..<size {
        for x in 0..<size {
            guard let c = source.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw CocoaError(.fileReadCorruptFile) }
            func byte(_ channel: CGFloat) -> UInt8 { UInt8(clamping: Int((channel * 255).rounded())) }
            pixels.append(contentsOf: [0, byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent)])
            mask.append(byte(c.alphaComponent))
        }
    }
    return chunk(size == 16 ? "is32" : "il32", payload: pixels) + chunk(size == 16 ? "s8mk" : "l8mk", payload: mask)
}

private func buildIcon() throws {
    let slots = [(16, "is32", "ic11"), (32, "il32", "ic12"), (128, "ic07", "ic13"),
                 (256, "ic08", "ic14"), (512, "ic09", "ic10")]
    var payload = Data()
    for (size, normal, retina) in slots {
        if size <= 32 {
            payload.append(try smallIcon(size))
        } else {
            payload.append(chunk(normal, payload: try Mark.render(pixels: size)))
        }
        payload.append(chunk(retina, payload: try Mark.render(pixels: size * 2)))
    }
    let data = chunk("icns", payload: payload)
    guard let decoded = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(decoded) == slots.count * 2 else { throw CocoaError(.fileReadCorruptFile) }
    let actual = (0..<CGImageSourceGetCount(decoded)).compactMap { i -> Int? in
        guard let image = CGImageSourceCreateImageAtIndex(decoded, i, nil),
              image.width == image.height else { return nil }
        return image.width
    }
    guard actual.sorted() == slots.flatMap({ [$0.0, $0.0 * 2] }).sorted() else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let destination = URL(fileURLWithPath: "Resources/Pinboard.icns")
    try data.write(to: destination, options: .atomic)
    print("Built \(destination.path) (\(actual.count) variants)")
}

do {
    try buildIcon()
} catch {
    FileHandle.standardError.write(Data("Could not build the app icon: \(error)\n".utf8))
    exit(1)
}
