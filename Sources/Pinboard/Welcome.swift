import AppKit
import SwiftUI

@MainActor
final class WelcomeController {
    var onShortcut: ((PinShortcut) -> Void)?
    var onSettings: (() -> Void)?
    private var window: NSWindow?

    func show(_ prefs: PreferencesController) {
        if window == nil {
            let panel = WelcomeWindow(
                contentRect: NSRect(x: 0, y: 0, width: 456, height: 454),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false)
            panel.title = "欢迎使用贴屏"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.center()
            window = panel
        }

        let view = WelcomePage(prefs: prefs) { [weak self] shortcut in
            self?.hide()
            if let shortcut { self?.onShortcut?(shortcut) } else { self?.onSettings?() }
        }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window?.contentView = host
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }
}

private final class WelcomeWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

private struct WelcomePage: View {
    @ObservedObject var prefs: PreferencesController
    let perform: (PinShortcut?) -> Void
    private var capture: String { prefs.shortcutLabel(.capture) }
    private var unlock: String { prefs.shortcutLabel(.unlock) }

    var body: some View {
        VStack(spacing: 0) {
            WelcomeArtwork()
                .frame(height: 133)
                .accessibilityHidden(true)
            HStack(spacing: 7) {
                if let icon = NSImage(named: NSImage.applicationIconName) {
                    Image(nsImage: icon).resizable().frame(width: 31, height: 31).accessibilityHidden(true)
                }
                Text("欢迎使用贴屏").font(.system(size: 24, weight: .bold))
            }
            Text("贴屏常驻菜单栏，把截图变成置顶卡片。")
                .foregroundStyle(.secondary)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 0) {
                tip("text.viewfinder", "截取内容") {
                    if capture.isEmpty {
                        Text("点「立即截图」框选，按")
                    } else {
                        key(capture)
                        Text("框选截图，按")
                    }
                    key("T")
                    Text("切换为文字卡片")
                }
                tip("hand.draw", "移动停靠") {
                    Text(prefs.gestureDocking ? "拖动顶部移动，双指轻扫停靠到屏幕边缘" : "在卡片右上角的「…」菜单选择停靠位置")
                }
                tip("doc.on.doc", "拖出文件") {
                    Text(prefs.shakeToDrag ? "按住顶部来回轻晃，再拖到访达或邮件" : "在设置中开启轻晃拖出，或直接导出卡片")
                }
                tip("lock.open", "点击穿透") {
                    if unlock.isEmpty {
                        Text("锁定后可点击下层窗口，从菜单栏解锁")
                    } else {
                        Text("锁定后可点击下层窗口，按")
                        key(unlock)
                        Text("解锁")
                    }
                }
            }
            .padding(.top, 19)

            Spacer(minLength: 8)
            Divider()
            HStack(spacing: 12) {
                Button {
                    perform(nil)
                } label: {
                    Image(systemName: "gearshape").font(.system(size: 17))
                        .foregroundStyle(.secondary).frame(width: 26, height: 30)
                }
                .buttonStyle(.plain)
                .help("设置")
                .accessibilityLabel("打开贴屏设置")
                Spacer()
                Button {
                    perform(.blank)
                } label: {
                    Text("新建空白卡片").frame(minWidth: 94)
                }
                .buttonStyle(.bordered)
                Button {
                    perform(.capture)
                } label: {
                    Label("立即截图", systemImage: "viewfinder").frame(minWidth: 96)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(.blue)
            }
            .controlSize(.large)
            .padding(.top, 19)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(
                colors: [Color.blue.opacity(0.13), .clear],
                center: .init(x: 0.48, y: 0.12), startRadius: 15, endRadius: 215)
        }
        .ignoresSafeArea()
    }

    private func tip<Content: View>(_ symbol: String, _ title: String, @ViewBuilder details: () -> Content)
        -> some View
    {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.blue)
                .frame(width: 24).accessibilityHidden(true)
            Text(title).fontWeight(.semibold)
            HStack(spacing: 4, content: details)
                .foregroundStyle(.secondary).font(.system(size: 13))
                .lineLimit(1).minimumScaleFactor(0.87)
        }
        .font(.system(size: 13))
        .frame(height: 35)
        .accessibilityElement(children: .combine)
    }

    private func key(_ label: String) -> some View {
        Text(label).font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 19)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25), lineWidth: 0.75))
    }
}

private struct WelcomeArtwork: View {
    private let indigo = Color(red: 0.23, green: 0.29, blue: 0.84)
    private let sky = Color(red: 0.12, green: 0.48, blue: 1)

    var body: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 4, y: 58))
                p.addCurve(to: .init(x: 109, y: 57), control1: .init(x: 46, y: 115), control2: .init(x: 37, y: 19))
                p.move(to: .init(x: 214, y: 53))
                p.addCurve(to: .init(x: 303, y: 32), control1: .init(x: 261, y: 6), control2: .init(x: 272, y: 89))
            }
            .stroke(sky.opacity(0.48), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 5]))

            RoundedRectangle(cornerRadius: 13)
                .fill(
                    LinearGradient(
                        colors: [sky, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 112, height: 78)
                .rotationEffect(.degrees(4))
                .offset(x: 4, y: -6)
            landscape
                .rotationEffect(.degrees(-11)).offset(x: -37)
            checklist
                .rotationEffect(.degrees(9)).offset(x: 48, y: 5)
            Image(systemName: "cursorarrow")
                .symbolRenderingMode(.palette)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(.white, indigo)
                .shadow(color: indigo.opacity(0.65), radius: 2, y: 1)
                .offset(x: 95, y: 36)
        }
        .frame(width: 308, height: 106).offset(y: 7)
    }

    private var landscape: some View {
        ZStack {
            LinearGradient(
                colors: [sky, Color(red: 0.52, green: 0.84, blue: 1), .white],
                startPoint: .top, endPoint: .bottom)
            Circle().fill(.white).frame(width: 18, height: 18).offset(x: -31, y: -15)
            Path { p in
                p.move(to: .init(x: 0, y: 46))
                p.addCurve(to: .init(x: 119, y: 32), control1: .init(x: 43, y: 89), control2: .init(x: 64, y: 3))
                p.addLine(to: .init(x: 119, y: 80))
                p.addLine(to: .init(x: 0, y: 80))
            }.fill(LinearGradient(colors: [.white, sky], startPoint: .top, endPoint: .bottomTrailing))
            Path { p in
                p.move(to: .init(x: 0, y: 63))
                p.addCurve(to: .init(x: 119, y: 42), control1: .init(x: 36, y: 29), control2: .init(x: 85, y: 93))
                p.addLine(to: .init(x: 119, y: 80))
                p.addLine(to: .init(x: 0, y: 80))
            }.fill(LinearGradient(colors: [sky, indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .frame(width: 119, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .padding(4)
        .background(.white, in: RoundedRectangle(cornerRadius: 13))
        .shadow(color: indigo.opacity(0.27), radius: 7, y: 5)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(indigo).frame(width: 45, height: 6).padding(.bottom, 2)
            ForEach(0..<3) { row in
                HStack(spacing: 6) {
                    Image(systemName: row == 2 ? "circle" : "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(row == 2 ? indigo.opacity(0.30) : sky)
                    Capsule().fill(indigo.opacity(0.26)).frame(width: [52, 39, 46][row], height: 4)
                }
            }
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [.white, Color(red: 0.89, green: 0.92, blue: 1)],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 11)
        )
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white))
        .shadow(color: indigo.opacity(0.31), radius: 8, x: -1, y: 4)
    }
}
