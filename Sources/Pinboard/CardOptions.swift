import AppKit

@MainActor
final class CardOptionsView: NSView {
    private let onColor: (NSColor?) -> Void
    private let onOpacity: (Double) -> Void
    private let percentage = NSTextField(labelWithString: "")
    private var buttons: [CardTintButton] = []

    init(
        tint: NSColor, opacity: Double, hasImage: Bool,
        onColor: @escaping (NSColor?) -> Void, onOpacity: @escaping (Double) -> Void
    ) {
        self.onColor = onColor
        self.onOpacity = onOpacity
        super.init(frame: NSRect(x: 0, y: 0, width: 236, height: 64))

        let swatches: [(String, Int)] = [
            ("白色", 0xffffff), ("奶黄", 0xfff3b7), ("杏橙", 0xffdbb4),
            ("浅粉", 0xffccd6), ("淡紫", 0xded6ff), ("天蓝", 0xc9e7ff),
            ("薄荷绿", 0xc9f1d7), ("石墨黑", 0x303237),
        ]
        let rgb = tint.usingColorSpace(.sRGB) ?? .white
        let count = swatches.count + (hasImage ? 1 : 0)
        let step = (bounds.width - 44) / CGFloat(count - 1)
        for (label, value) in swatches {
            let color = NSColor(
                srgbRed: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
            let button = CardTintButton(name: label, color: color)
            button.chosen =
                abs(color.redComponent - rgb.redComponent) < 0.002
                && abs(color.greenComponent - rgb.greenComponent) < 0.002
                && abs(color.blueComponent - rgb.blueComponent) < 0.002
            buttons.append(button)
        }
        if hasImage {
            let auto = CardTintButton(name: "从截图取色", color: nil)
            auto.chosen = !buttons.contains(where: { $0.chosen })
            buttons.append(auto)
        }
        for (i, button) in buttons.enumerated() {
            button.frame = NSRect(x: (10 + CGFloat(i) * step).rounded(), y: 33, width: 24, height: 24)
            button.target = self
            button.action = #selector(chooseColor)
            addSubview(button)
        }

        let icon = NSImageView(frame: NSRect(x: 13, y: 9, width: 17, height: 17))
        icon.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "不透明度")
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)

        let value = min(1.0, max(0.05, opacity))
        let slider = NSSlider(value: value, minValue: 0.05, maxValue: 1, target: self, action: #selector(fade))
        slider.frame = NSRect(x: 36, y: 6, width: 146, height: 23)
        slider.isContinuous = true
        slider.altIncrementValue = 0.05
        slider.trackFillColor = .systemOrange
        slider.toolTip = "卡片不透明度"
        slider.setAccessibilityLabel("卡片不透明度")
        addSubview(slider)

        percentage.frame = NSRect(x: 183, y: 10, width: 41, height: 15)
        percentage.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        percentage.alignment = .right
        percentage.textColor = .secondaryLabelColor
        percentage.stringValue = "\(Int((value * 100).rounded()))%"
        addSubview(percentage)
    }

    required init?(coder: NSCoder) { fatalError("Use init(tint:opacity:hasImage:onColor:onOpacity:)") }

    @objc private func chooseColor(_ sender: CardTintButton) {
        for button in buttons { button.chosen = button === sender }
        onColor(sender.color)
    }

    @objc private func fade(_ slider: NSSlider) {
        let percent = Int((slider.doubleValue * 100).rounded())
        percentage.stringValue = "\(percent)%"
        onOpacity(Double(percent) / 100)
    }
}

@MainActor
private final class CardTintButton: NSButton {
    let color: NSColor?
    var chosen = false {
        didSet {
            setAccessibilityValue(chosen ? "已选中" : "未选中")
            needsDisplay = true
        }
    }

    init(name: String, color: NSColor?) {
        self.color = color
        super.init(frame: .zero)
        setButtonType(.momentaryChange)
        isBordered = false
        title = ""
        toolTip = name
        setAccessibilityLabel(name)
        if color == nil {
            imagePosition = .imageOnly
            image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: name)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(name:color:)") }
    override var allowsVibrancy: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        if chosen {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.2, dy: 1.2))
            ring.lineWidth = 1.5
            NSColor.labelColor.withAlphaComponent(0.76).setStroke()
            ring.stroke()
        }
        guard let color else {
            super.draw(dirtyRect)
            return
        }
        let inset: CGFloat = isHighlighted ? 4.5 : 3
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        color.setFill()
        dot.fill()
        NSColor.labelColor.withAlphaComponent(0.2).setStroke()
        dot.lineWidth = 0.8
        dot.stroke()
        if chosen {
            let check = NSBezierPath()
            check.move(to: NSPoint(x: 8.5, y: 12))
            check.line(to: NSPoint(x: 11, y: 14.5))
            check.line(to: NSPoint(x: 15.5, y: 9.5))
            check.lineWidth = 1.65
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            (color.greenComponent > 0.5 ? NSColor.black : .white).withAlphaComponent(0.8).setStroke()
            check.stroke()
        }
    }
}

enum ReminderPicker {
    @MainActor static func choose(current: Date?) -> Date? {
        let alert = NSAlert()
        alert.messageText = current == nil ? "设置提醒" : "修改提醒"
        alert.informativeText = "到时这张卡片会重新出现在桌面上。"
        let controls = ReminderControls(current: current)
        alert.accessoryView = controls
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            alert.window.makeFirstResponder(nil)
            let result = controls.picker.dateValue
            if result > Date() { return result }
            alert.informativeText = "所选时间已过，请选择未来的日期和时间。"
        }
        return nil
    }
}

@MainActor
private final class ReminderControls: NSView {
    let picker = NSDatePicker()
    init(current: Date?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 75))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerMode = .single
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.presentsCalendarOverlay = true
        picker.setAccessibilityLabel("提醒日期和时间")
        picker.frame = NSRect(x: 0, y: 42, width: bounds.width, height: 28)
        addSubview(picker)
        if let current, current > Date() {
            picker.dateValue = current
        } else {
            picker.dateValue = Date().addingTimeInterval(3600)
        }

        let presets = NSSegmentedControl(
            labels: ["10 分钟后", "1 小时后", "明早 9:00"],
            trackingMode: .momentary, target: self, action: #selector(apply))
        presets.segmentDistribution = .fillEqually
        presets.frame = NSRect(x: 0, y: 2, width: bounds.width, height: 28)
        addSubview(presets)
    }

    required init?(coder: NSCoder) { fatalError("Use init(current:)") }

    @objc private func apply(_ sender: NSSegmentedControl) {
        window?.makeFirstResponder(nil)
        let now = Date()
        switch sender.selectedSegment {
        case 0: picker.dateValue = now.addingTimeInterval(600)
        case 1: picker.dateValue = now.addingTimeInterval(3600)
        case 2:
            let calendar = Calendar.autoupdatingCurrent
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
                let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
            {
                picker.dateValue = morning
            }
        default: break
        }
    }
}
