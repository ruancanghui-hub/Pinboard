import SwiftUI

struct RecentGrid: View {
    @ObservedObject var list: RecentList
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if list.searching {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索卡片和截图文字", text: $list.query)
                        .textFieldStyle(.plain)
                        .focused($typing)
                        .onAppear { typing = true }
                    Button {
                        list.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).help("结束搜索")
                } else {
                    Text(list.filter == .all ? "最近项目" : list.filter.rawValue)
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Menu {
                        Button("搜索…") { list.searching = true }
                            .keyboardShortcut("f")
                        Picker("显示", selection: $list.filter) {
                            ForEach(RecentFilter.allCases, id: \.self) { filter in
                                Text(filter.rawValue).tag(filter)
                            }
                        }.pickerStyle(.inline)
                        Divider()
                        Button("截图") { list.capture?() }
                        Button("新建文字卡片") { list.newCard?() }
                        Button("设置…") { list.settings?() }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                            .frame(width: 25, height: 25).contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("搜索和筛选")
                }
            }
            .frame(height: 47)
            .padding(.horizontal, 19)
            if list.days.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            Color.clear.frame(height: 0).id("history-start")
                            ForEach(list.days) { day in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(heading(day.id))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary).padding(.leading, 5)
                                    LazyVGrid(
                                        columns: Array(
                                            repeating: GridItem(.fixed(134), spacing: 8),
                                            count: 2), spacing: 8
                                    ) {
                                        ForEach(day.entries) { entry in
                                            RecentTile(
                                                entry: entry, selected: list.selection == entry.id,
                                                action: { list.action?(entry.id, $0) },
                                                drag: { list.drag?(entry, $0) }
                                            )
                                            .id(entry.id)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, -10)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 14)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: list.selection) { _, next in
                        if let next { proxy.scrollTo(next) }
                    }
                    .onChange(of: list.query) { proxy.scrollTo("history-start", anchor: .top) }
                    .onChange(of: list.filter) { proxy.scrollTo("history-start", anchor: .top) }
                }
                .id(list.session)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .tint(.orange)
    }

    private var empty: some View {
        let initial = list.query.isEmpty && list.filter == .all
        return VStack(spacing: 14) {
            Image(systemName: initial ? "square.on.square" : "magnifyingglass")
                .font(.system(size: 28)).foregroundStyle(.secondary)
            Text(initial ? "还没有卡片" : "没有匹配的卡片")
                .font(.system(size: 14, weight: .medium))
            HStack(spacing: 10) {
                if initial {
                    Button("截图") { list.capture?() }.buttonStyle(.borderedProminent)
                    Button("新建文字卡片") { list.newCard?() }
                } else {
                    Button("显示全部") { list.clear() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 28)
    }

    private func heading(_ date: Date) -> String {
        let cal = Calendar.autoupdatingCurrent
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        let parts = cal.dateComponents([.year, .month, .day], from: date)
        let year = cal.isDate(date, equalTo: Date(), toGranularity: .year) ? "" : "\(parts.year ?? 0)年"
        return "\(year)\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }
}

private struct RecentTile: View {
    let entry: RecentEntry
    let selected: Bool
    let action: (RecentAction) -> Void
    let drag: (Bool) -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .top) {
            RecentPreview(entry: entry)
                .contentShape(Rectangle())
                .onTapGesture { action(.open) }
                .gesture(
                    DragGesture(minimumDistance: 5, coordinateSpace: .global)
                        .onChanged { _ in drag(false) }
                        .onEnded { _ in drag(true) }
                )
                .accessibilityLabel(description)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action(.open) }
                .accessibilityAction(named: Text(entry.pinned ? "取消固定" : "固定")) { action(.pin) }
                .accessibilityAction(named: Text("删除")) { action(.delete) }
            HStack(spacing: 4) {
                if hovering {
                    tool("trash.fill", "删除", .delete, .red)
                    if entry.visible { tool("eye.slash.fill", "从桌面收起", .hide) }
                    if entry.locked { tool("lock.open.fill", "解锁", .unlock) }
                } else if entry.locked {
                    mark("lock.fill").allowsHitTesting(false)
                } else if entry.reminder != nil {
                    mark("bell.fill").allowsHitTesting(false)
                }
                Spacer(minLength: 0)
                if hovering || entry.pinned {
                    tool(
                        entry.pinned ? "pin.fill" : "pin", entry.pinned ? "取消固定" : "固定",
                        .pin, entry.pinned ? .orange : .black.opacity(0.62))
                }
            }.padding(7)
        }
        .frame(width: 134, height: 134)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 16).stroke(Color.orange, lineWidth: 2).padding(-2)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
        .contextMenu {
            Button("在桌面打开") { action(.open) }
            if entry.visible { Button("从桌面收起") { action(.hide) } }
            if entry.locked { Button("解锁") { action(.unlock) } }
            Button(entry.pinned ? "取消固定" : "固定") { action(.pin) }
            Divider()
            Button("复制") { action(.copy) }
            Button("导出…") { action(.export) }
            Divider()
            Button("删除…", role: .destructive) { action(.delete) }
        }
    }

    private var description: String {
        let kind = entry.isText ? "文字卡片" : "截图"
        return kind + "，" + entry.created.formatted() + "，" + String(entry.text.prefix(50))
    }

    private func mark(_ symbol: String, _ fill: Color = .black.opacity(0.62)) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(fill, in: Circle())
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
    }

    private func tool(
        _ symbol: String, _ label: String, _ command: RecentAction,
        _ fill: Color = .black.opacity(0.62)
    ) -> some View {
        Button {
            action(command)
        } label: {
            mark(symbol, fill).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
    }
}

struct RecentPreview: View {
    let entry: RecentEntry
    private var paper: Color { Color(nsColor: entry.tint) }

    var body: some View {
        Group {
            if !entry.isText, let preview = entry.thumbnail {
                Image(nsImage: preview)
                    .resizable().scaledToFill()
                    .frame(width: 134, height: 134)
                    .background(paper)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ZStack(alignment: .bottomTrailing) {
                    paper
                    Text(entry.text.isEmpty ? (entry.isText ? "空白卡片" : "图片不可用") : String(entry.text.prefix(300)))
                        .font(.system(size: 11.5)).lineSpacing(2)
                        .lineLimit(7)
                        .foregroundStyle(ink.opacity(entry.text.isEmpty ? 0.48 : 0.86))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(11)
                    Fold(corner: true).fill(
                        LinearGradient(
                            colors: [paper, .white.opacity(0.8), .black.opacity(0.24)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.25), radius: 3, x: -1, y: -1)
                }
                .frame(width: 134, height: 134)
                .clipShape(Fold(corner: false))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(width: 134, height: 134)
    }

    private var ink: Color {
        guard let rgb = entry.tint.usingColorSpace(.sRGB) else { return .black }
        let luminance = rgb.redComponent * 0.2126 + rgb.greenComponent * 0.7152 + rgb.blueComponent * 0.0722
        return luminance < 0.5 ? .white : .black
    }
}

private struct Fold: Shape {
    let corner: Bool
    func path(in rect: CGRect) -> Path {
        let x = rect.maxX - 24
        let y = rect.maxY - 24
        var path = Path()
        path.move(to: CGPoint(x: x, y: rect.maxY))
        if corner {
            path.addLine(to: CGPoint(x: x, y: y + 8))
            path.addQuadCurve(to: CGPoint(x: x + 8, y: y), control: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        path.closeSubpath()
        return path
    }
}
