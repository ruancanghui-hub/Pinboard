import ServiceManagement
import SwiftUI

struct PinPreferencesView: View {
    @ObservedObject var controller: PreferencesController

    var body: some View {
        Group {
            switch controller.pane {
            case .general: general
            case .hotkeys: hotkeys
            case .permissions: permissions
            }
        }
        .formStyle(.grouped)
        .tint(Color(red: 0.92, green: 0.53, blue: 0.08))
    }

    private var general: some View {
        Form {
            Section {
                Toggle(
                    "登录时启动贴屏",
                    isOn: Binding(
                        get: {
                            controller.loginStatus == .enabled || controller.loginStatus == .requiresApproval
                        }, set: controller.setLogin))
                if controller.loginStatus == .requiresApproval || controller.loginError != nil {
                    HStack {
                        Text(controller.loginError ?? "请在系统的登录项中允许贴屏。")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("查看登录项") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle("启动时恢复上次打开的卡片", isOn: $controller.settings.restoreCards)
            }

            Section("卡片") {
                Toggle("从截图中提取卡片颜色", isOn: $controller.settings.autoTint)
                Toggle("双指轻扫停靠到屏幕边缘", isOn: $controller.settings.dock)
                Toggle("拖动时轻晃卡片以拖出文件", isOn: $controller.settings.shake)
                LabeledContent("新卡片字号") {
                    Stepper(value: $controller.settings.size, in: 12...36) {
                        Text("\(controller.fontSize, specifier: "%.0f") pt").monospacedDigit()
                    }
                }
            }

            Section("文字识别") {
                Picker("识别语言", selection: $controller.settings.language) {
                    ForEach(PinLanguage.allCases, id: \.self) { language in
                        Text(language.rawValue).tag(language)
                    }
                }
                Toggle("同时识别二维码和条形码", isOn: $controller.settings.recognizeCodes)
            }

            Section {
                Picker("自动清理", selection: $controller.settings.days) {
                    ForEach(PinPreferences.retentionOptions, id: \.self) { value in
                        Text(value == 0 ? "永不" : "\(value) 天后").tag(value)
                    }
                }
                LabeledContent("本地存储") {
                    Button("在访达中显示") { controller.onRevealFolder?() }
                }
            } header: {
                Text("最近的卡片")
            } footer: {
                Text("已固定或正在使用的卡片会一直保留。")
            }
        }
        .toggleStyle(.switch)
    }

    private var hotkeys: some View {
        Form {
            Section {
                ForEach(PinShortcut.allCases, id: \.self) { shortcut in
                    shortcutRow(shortcut)
                }
            } header: {
                Text("全局快捷键")
            } footer: {
                if let warning = controller.warning {
                    Text(warning).foregroundStyle(.orange)
                } else if controller.recording != nil {
                    Text("按下组合键录入，Esc 取消，Delete 停用。")
                } else if !controller.conflicts.isEmpty {
                    Text("标记的组合键无法注册，可能已被其他应用占用。").foregroundStyle(.orange)
                } else if !controller.alternatives.isEmpty {
                    Text("带箭头的默认键已被占用，当前使用右侧备用键。可重新注册或自行修改。")
                } else {
                    Text("点击组合键即可修改。可用 ⌃、⌥ 或 ⇧⌘ 搭配其他按键。")
                }
            }
            HStack {
                if (!controller.conflicts.isEmpty || !controller.alternatives.isEmpty)
                    && controller.recording == nil
                {
                    Button("重新注册") { controller.startShortcuts() }
                }
                Spacer()
                Button("恢复默认快捷键") { controller.resetShortcuts() }
            }
        }
    }

    private func shortcutRow(_ shortcut: PinShortcut) -> some View {
        let current = controller.alternatives[shortcut] ?? controller.settings.shortcuts[shortcut.rawValue]
        let active = controller.recording == shortcut
        let conflict = controller.conflicts.contains(shortcut)
        return HStack(spacing: 10) {
            Image(systemName: shortcut.symbol).foregroundStyle(.secondary).frame(width: 19)
            Text(shortcut.title)
            Spacer()
            if controller.alternatives[shortcut] != nil {
                Image(systemName: "arrow.triangle.swap")
                    .foregroundStyle(.secondary)
                    .help("默认键 \(shortcut.preset.label) 不可用，已使用备用键")
            }
            if conflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("快捷键不可用，请改用其他组合。")
            }
            Button {
                controller.toggleRecording(shortcut)
            } label: {
                Text(active ? "请按组合键…" : current?.label ?? "未设置")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(active || current == nil ? .secondary : .primary)
                    .frame(width: 104, height: 26)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(
                                active ? Color.orange : Color.secondary.opacity(0.20),
                                lineWidth: active ? 2 : 0.7)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("修改\(shortcut.title)的快捷键")
            Button {
                controller.setShortcut(shortcut, to: nil)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(current == nil && !active)
            .help("停用\(shortcut.title)的快捷键")
            .accessibilityLabel("停用\(shortcut.title)的快捷键")
        }
    }

    private var permissions: some View {
        Form {
            Section {
                LabeledContent {
                    Button(controller.canCapture ? "查看设置" : "打开设置") {
                        openPrivacy("ScreenCapture")
                    }
                } label: {
                    Label("屏幕录制", systemImage: "macwindow")
                    Text(controller.canCapture ? "已允许" : "尚未授权")
                }
            } footer: {
                Text("截取屏幕时需要此权限。授权后如系统提示，请退出并重新打开贴屏。")
            }

            Section {
                LabeledContent {
                    Button("打开设置") { openPrivacy("Automation") }
                } label: {
                    Label("备忘录自动化", systemImage: "note.text")
                    Text("仅在打开卡片同步时使用")
                }
            } footer: {
                Text("同步的内容会保存到“备忘录”的默认账户，可能通过 iCloud 同步到其他设备。")
            }

            HStack {
                Image(systemName: "lock.shield").foregroundStyle(.secondary)
                Text("截图和文字识别均在本机完成。").foregroundStyle(.secondary)
                Spacer()
                Button("刷新状态") { controller.refreshPermissions() }
            }
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
