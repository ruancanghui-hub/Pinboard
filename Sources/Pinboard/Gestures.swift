import AppKit

extension CGRect {
    var centerPoint: CGPoint { .init(x: midX, y: midY) }
    func inside(_ safe: CGRect) -> CGRect {
        let w = min(width, safe.width)
        let h = min(height, safe.height)
        return CGRect(
            x: min(max(minX, safe.minX), safe.maxX - w), y: min(max(minY, safe.minY), safe.maxY - h), width: w,
            height: h)
    }
    func sized(_ size: CGSize) -> CGRect {
        CGRect(x: midX - size.width / 2, y: midY - size.height / 2, width: size.width, height: size.height)
    }
    static func around(_ center: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(origin: center, size: .zero).sized(size)
    }
}
extension NSScreen {
    static func at(_ point: NSPoint) -> NSScreen {
        screens.first { $0.frame.contains(point) } ?? main ?? screens[0]
    }
}

struct MotionTrace {
    private var points: [(CGPoint, Double)] = []
    mutating func track(_ point: CGPoint, at t: Double) {
        points.removeAll { t - $0.1 > 0.56 }
        points.append((point, t))
    }
    var shaking: Bool {
        guard points.count > 3 else { return false }
        for axis in [\CGPoint.x, \CGPoint.y] {
            var tip = points[0].0[keyPath: axis]
            var direction: CGFloat = 0
            var turns = 0
            for (p, _) in points {
                let v = p[keyPath: axis]
                let distance = v - tip
                if distance * direction > 0 {
                    tip = v
                    continue
                }
                if abs(distance) >= 20 {
                    if direction != 0 { turns += 1 }
                    tip = v
                    direction = distance > 0 ? 1 : -1
                }
            }
            if turns >= 3 { return true }
        }
        return false
    }
    var velocity: CGVector {
        guard let end = points.last, let start = points.first(where: { end.1 - $0.1 <= 0.125 }) else {
            return .zero
        }
        let dt = max(0.025, end.1 - start.1)
        return .init(dx: (end.0.x - start.0.x) / dt, dy: (end.0.y - start.0.y) / dt)
    }
    static func edge(_ delta: CGVector, threshold: CGFloat) -> DockSide? {
        guard max(abs(delta.dx), abs(delta.dy)) >= threshold else { return nil }
        if abs(delta.dx) > abs(delta.dy) { return delta.dx > 0 ? .right : .left }
        return delta.dy > 0 ? .top : .bottom
    }
    static func drop(_ point: NSPoint, screen: NSRect) -> DockSide? {
        let edges: [(DockSide, CGFloat)] = [
            (.left, point.x - screen.minX), (.right, screen.maxX - point.x),
            (.top, screen.maxY - point.y), (.bottom, point.y - screen.minY),
        ]
        guard let e = edges.min(by: { $0.1 < $1.1 }), e.1 < 10 else { return nil }
        return e.0
    }
}

enum CardLayout {
    static func defaultImage(_ size: CGSize, in safe: CGRect) -> CGSize {
        let ratio = size.height / max(1, size.width)
        let w = min(safe.width * 0.78, max(140, min(size.width, 650)))
        let h = w * ratio
        if h > safe.height * 0.79 && ratio < 2.2 {
            let height = safe.height * 0.79
            return CGSize(width: max(140, height / ratio), height: height)
        }
        return CGSize(width: w, height: max(72, min(safe.height * 0.79, h)))
    }
    static func dockFrame(
        _ frame: CGRect, edge: DockSide, in safe: CGRect,
        slot: CGFloat, length: CGFloat, depth: CGFloat
    ) -> CGRect {
        if edge.vertical {
            return CGRect(
                x: edge == .left ? safe.minX : safe.maxX - depth,
                y: slot - length / 2, width: depth, height: length
            ).inside(safe)
        }
        return CGRect(
            x: slot - length / 2, y: edge == .top ? safe.maxY - depth : safe.minY,
            width: length, height: depth
        ).inside(safe)
    }
    /// Compress only when necessary. Project slots forward and then backward to
    /// keep the original order and make every handle reachable on a small display.
    static func slots(_ desired: [CGFloat], from a: CGFloat, to b: CGFloat) -> [(CGFloat, CGFloat)] {
        guard !desired.isEmpty else { return [] }
        let space = min(196, (b - a) / CGFloat(desired.count))
        let length = max(1, space - min(8, space * 0.18))
        var limit = a + space / 2
        var positions = desired.map { value -> CGFloat in
            let x = max(limit, value)
            limit = x + space
            return x
        }
        limit = b - space / 2
        for i in positions.indices.reversed() {
            positions[i] = min(positions[i], limit)
            limit = positions[i] - space
        }
        return positions.map { ($0.rounded(), length) }
    }
}

@MainActor
final class CardMotion {
    private var timer: Timer?
    func stop() {
        timer?.invalidate()
        timer = nil
    }
    func animate(
        _ panel: NSWindow, to target: NSRect, duration: Double = 0.29, bounce: Bool = true,
        then: @escaping () -> Void = {}
    ) {
        stop()
        let origin = panel.frame
        if origin == target || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(target, display: true)
            then()
            return
        }
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 90, repeats: true) { [weak panel, weak self] timer in
            MainActor.assumeIsolated {
                guard let panel, self != nil else {
                    timer.invalidate()
                    return
                }
                let t = min(1, (CACurrentMediaTime() - start) / duration)
                if t >= 1 {
                    timer.invalidate()
                    panel.setFrame(target, display: true)
                    then()
                    return
                }
                let fraction = bounce ? 1 - exp(-6.7 * t) * (cos(6 * t) + 0.88 * sin(6 * t)) : 1 - pow(1 - t, 3)
                func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * fraction }
                let rect = CGRect(
                    x: lerp(origin.minX, target.minX), y: lerp(origin.minY, target.minY),
                    width: max(1, lerp(origin.width, target.width)),
                    height: max(1, lerp(origin.height, target.height)))
                panel.setFrame(rect, display: true)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
