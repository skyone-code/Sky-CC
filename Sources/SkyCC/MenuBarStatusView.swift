import SwiftUI

/// 状态栏显示页（Next 版卡片语言）：
///   · 顶部「菜单栏预览」实时所见即所得；
///   · CPU / GPU 全宽卡，2 列等宽开关磁贴（图标 + 标题 + 采样来源 + 开关一体）；
///   · 内存与硬盘 / 网速 并排，等高对齐；
///   · 页头右侧显示当前已启用项数，切页后仍保持轻量。
struct MenuBarStatusView: View {
    @State private var enabledCount = MenuBarStatusView.enabledCountFromDefaults()

    private let tileColumns = [
        GridItem(.flexible(), spacing: 8, alignment: .topLeading),
        GridItem(.flexible(), spacing: 8, alignment: .topLeading)
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                previewCard
                cpuCard
                gpuCard
                EqualHeightHStack(spacing: 10) {
                    memDiskCard
                    netCard
                }
                footerNote
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "状态栏", sub: "监控项逐项开关 · 按盘显示", icon: "menubar.dock.rectangle") {
            StatusPill(text: "已启用 \(enabledCount) 项", color: Theme.green, dot: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: MenuBarMonitors.iconsChanged)) { _ in
            enabledCount = Self.enabledCountFromDefaults()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            enabledCount = Self.enabledCountFromDefaults()
        }
    }

    private static func enabledCountFromDefaults() -> Int {
        let d = UserDefaults.standard
        var count = 0
        for g in [SegmentGroup.cpu, .gpu, .mem, .net] {
            for seg in MenuBarMonitors.segments(in: g) {
                let on = d.object(forKey: seg.defaultsKey) == nil
                    ? seg.defaultEnabled
                    : d.bool(forKey: seg.defaultsKey)
                if on { count += 1 }
            }
        }
        for (k, v) in d.dictionaryRepresentation() where k.hasPrefix("menubar.disk.") {
            if (v as? NSNumber)?.boolValue ?? false { count += 1 }
        }
        return count
    }

    // MARK: 菜单栏预览

    private var previewCard: some View {
        Card(title: "菜单栏预览", icon: "menubar.rectangle", tint: Theme.blue, contentPadding: 12, trailing: {
            HStack(spacing: 5) {
                Circle().fill(Theme.green).frame(width: 5, height: 5)
                Text("实时同步")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
            }
        }) {
            VStack(alignment: .leading, spacing: 8) {
                MenuBarMonitorBarPreview()
                // 全局预设（2026-12-19）：一键统一全部监控项样式，逐项仍可在下方卡片里单独覆盖
                HStack(spacing: 5) {
                    Text("统一套用")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                    ForEach(MenuBarSegmentStyle.allCases) { st in
                        Button {
                            MenuBarMonitors.applyStyleToAll(st)
                            NotificationCenter.default.post(name: MenuBarMonitors.iconsChanged, object: nil)
                        } label: {
                            Text(st.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.txt)
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .help("全部监控项套用「\(st.note)」；无占比语义的项自动回退到底条")
                    }
                    Spacer(minLength: 0)
                }
                Text("实际渲染在菜单栏上（跟随系统深浅色），此处仅示意内容与顺序；窗口窄时预览自动换行，菜单栏里仍是一行拼接。下方每项启用后可单独选样式。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: CPU / GPU

    private var cpuCard: some View {
        let segs = MenuBarMonitors.segments(in: .cpu)
        return Card(title: "CPU 监控", icon: "cpu", tint: Theme.blue, contentPadding: 12, trailing: {
            Chip(text: "\(segs.count) 项", color: Theme.dim2)
        }) {
            LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 8) {
                ForEach(segs) { seg in
                    MenuBarToggleTile(icon: seg.symbol, title: seg.title, note: seg.source,
                                      key: seg.defaultsKey, defaultOn: seg.defaultEnabled,
                                      tint: Theme.blue, ref: .seg(seg))
                }
            }
        }
    }

    private var gpuCard: some View {
        let segs = MenuBarMonitors.segments(in: .gpu)
        return Card(title: "GPU 监控", icon: "bolt.horizontal.fill", tint: Theme.purple, contentPadding: 12, trailing: {
            Chip(text: "\(segs.count) 项", color: Theme.dim2)
        }) {
            LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 8) {
                ForEach(segs) { seg in
                    MenuBarToggleTile(icon: seg.symbol, title: seg.title, note: seg.source,
                                      key: seg.defaultsKey, defaultOn: seg.defaultEnabled,
                                      tint: Theme.purple, ref: .seg(seg))
                }
            }
        }
    }

    // MARK: 内存与硬盘 / 网速（并排等高）

    private var memDiskCard: some View {
        let mem = MenuBarMonitors.segments(in: .mem)
        return Card(title: "内存与硬盘", icon: "memorychip", tint: Theme.cyan, contentPadding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(mem) { seg in
                    MenuBarToggleTile(icon: seg.symbol, title: "内存\(seg.title)", note: seg.source,
                                      key: seg.defaultsKey, defaultOn: seg.defaultEnabled,
                                      tint: Theme.cyan, ref: .seg(seg))
                }
                MenuBarDiskSection()
            }
        }
    }

    private var netCard: some View {
        let segs = MenuBarMonitors.segments(in: .net)
        return Card(title: "网速", icon: "arrow.up.arrow.down", tint: Theme.amber, contentPadding: 12, trailing: {
            Chip(text: "\(segs.count) 项", color: Theme.dim2)
        }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(segs) { seg in
                    MenuBarToggleTile(icon: seg.symbol, title: seg.title, note: seg.source,
                                      key: seg.defaultsKey, defaultOn: seg.defaultEnabled,
                                      tint: Theme.amber, ref: .seg(seg))
                }
            }
        }
    }

    private var footerNote: some View {
        Text("状态栏监控项改动即时生效 · 实际拼接顺序：CPU → iGPU → dGPU → 内存 → 硬盘 → 网速")
            .font(.system(size: 10))
            .foregroundStyle(Theme.dim2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 状态栏开关磁贴：整块可点，图标、标题、采样来源与开关全部对齐。
/// 开关视觉与全局 SkyMSLookSwitchStyle 保持一致（蓝紫渐变 + 白色滑块）。
/// 2026-12-19：启用后在磁贴下方展开该项的样式选择器（逐项可选，非全局统一）。
struct MenuBarToggleTile: View {
    let icon: String
    let title: String
    let note: String
    let tint: Color
    var ref: SegmentRef? = nil
    @AppStorage private var on: Bool

    init(icon: String, title: String, note: String, key: String, defaultOn: Bool, tint: Color,
         ref: SegmentRef? = nil) {
        self.icon = icon
        self.title = title
        self.note = note
        self.tint = tint
        self.ref = ref
        _on = AppStorage(wrappedValue: defaultOn, key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { on.toggle() }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: MenuBarMonitors.iconsChanged, object: nil)
                }
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(on ? tint.opacity(0.20) : Color.primary.opacity(0.06))
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? tint : Theme.dim)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Text(note)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Spacer(minLength: 4)

                    ZStack(alignment: on ? .trailing : .leading) {
                        Capsule()
                            .fill(on ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.primary.opacity(0.22)))
                        Capsule()
                            .strokeBorder(on ? Color.white.opacity(0.26) : Color.primary.opacity(0.16), lineWidth: 0.8)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 16, height: 16)
                            .shadow(color: Color.black.opacity(0.20), radius: 2, x: 0, y: 1)
                            .padding(2)
                    }
                    .frame(width: 38, height: 20)
                    .animation(.easeOut(duration: 0.16), value: on)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(note)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(on ? "已开启" : "已关闭"))
            .accessibilityAddTraits(.isButton)

            if on, let ref {
                MenuBarStylePicker(ref: ref, tint: tint)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .overlay(RoundedRectangle(cornerRadius: Tile.panelRadius, style: .continuous)
            .strokeBorder(on ? tint.opacity(0.30) : .clear, lineWidth: 0.8))
    }
}

/// 逐项样式选择器（2026-12-19）：横向胶囊按钮，只列该项支持的样式（网速/频率等无占比项不显示「填充」）。
private struct MenuBarStylePicker: View {
    let ref: SegmentRef
    let tint: Color
    @State private var style: MenuBarSegmentStyle = .bar

    var body: some View {
        HStack(spacing: 4) {
            Text("样式")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.dim2)
                .padding(.trailing, 1)
            ForEach(ref.availableStyles) { st in
                Button {
                    MenuBarMonitors.setStyle(st, for: ref)
                    style = st
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: MenuBarMonitors.iconsChanged, object: nil)
                    }
                } label: {
                    Text(st.title)
                        .font(.system(size: 9.5, weight: st == style ? .semibold : .medium))
                        .foregroundStyle(st == style ? tint : Theme.dim)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Capsule().fill(st == style ? tint.opacity(0.20) : Color.primary.opacity(0.05)))
                        .overlay(Capsule().strokeBorder(st == style ? tint.opacity(0.45) : Color.clear, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help(st.note)
            }
            Spacer(minLength: 0)
        }
        .onAppear { style = MenuBarMonitors.style(for: ref) }
        .onReceive(NotificationCenter.default.publisher(for: MenuBarMonitors.iconsChanged)) { _ in
            style = MenuBarMonitors.style(for: ref)
        }
    }
}

/// 硬盘分组：只让这个小视图订阅监视快照，磁盘列表变化不会把整页磁贴一起重算。
private struct MenuBarDiskSection: View {
    private let store = MonitorStore.shared

    private struct DiskRow { let bsd: String; let model: String }

    private var rows: [DiskRow] {
        let list = (BackendService.array(store.overview, "smart") as? [[String: Any]]) ?? []
        return list.compactMap { d in
            let bsd = BackendService.string(d, "bsd") ?? ""
            guard !bsd.isEmpty else { return nil }
            return DiskRow(bsd: bsd, model: BackendService.string(d, "model") ?? "")
        }
    }

    var body: some View {
        let list = rows
        VStack(alignment: .leading, spacing: 8) {
            if list.isEmpty {
                Text("正在读取磁盘…")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim2)
                    .padding(.vertical, 6)
            } else {
                ForEach(list, id: \.bsd) { d in
                    MenuBarToggleTile(icon: "internaldrive",
                                      title: d.model.isEmpty ? d.bsd : "\(d.bsd) · \(d.model)",
                                      note: "SMART · 温度",
                                      key: MenuBarMonitors.diskKey(d.bsd),
                                      defaultOn: false,
                                      tint: Theme.cyan,
                                      ref: .disk(bsd: d.bsd, model: d.model))
                }
            }
        }
    }
}

/// 预览：与 MenuBarMonitorBar 完全同一段渲染（MonitorSegmentView），所见即所得。
/// 2026-11-16 修 bug：原来是一行 HStack + fixedSize，主窗口开到最小宽度时
/// 右侧的段直接看不见（用户实测）；改用 FlowLayout 自动换行，窄窗口也能看到全部勾选项。
/// 实际菜单栏里仍是一行拼接。
private struct MenuBarMonitorBarPreview: View {
    @ObservedObject private var hub = MetricsHub.shared
    @State private var revision = 0

    var body: some View {
        let _ = revision
        let refs = MenuBarMonitors.currentSegments(overview: hub.overview)
        FlowLayout(spacing: 8) {
            if refs.isEmpty {
                Text("（未勾选任何监控项）")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim2)
            }
            ForEach(refs) { ref in
                MonitorSegmentView(ref: ref,
                                   overview: hub.overview,
                                   live: hub.live,
                                   sensors: hub.sensors)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .onReceive(NotificationCenter.default.publisher(for: MenuBarMonitors.iconsChanged)) { _ in
            revision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            revision &+= 1
        }
    }
}

/// 简单流式布局：一行放不下就折到下一行（预览卡窄窗口用）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW.isFinite ? maxW : x, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > bounds.width {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            s.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                    anchor: .topLeading, proposal: .unspecified)
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
