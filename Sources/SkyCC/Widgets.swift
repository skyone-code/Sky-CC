import SwiftUI

// MARK: - 2.7.0 新界面的通用组件
//
// 设计取向：卡片更轻（去重阴影、圆角 14）、数字更大更等宽、状态用胶囊、
// 每张指标卡自带 90 秒迷你曲线 —— 视觉密度接近 Stats，但信息量按本机
// 实际能采到的字段铺满（不再只有几个指标）。

/// 统一的小图标方块：渐变色底 + 细描边 + 着色图标，卡片头和内容行共用。
struct SkyIconTile: View {
    var icon: String
    var tint: Color
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.26), tint.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), tint.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            Image(systemName: icon)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

/// 概览身份卡的一行：图标 + 标签 + 右对齐主值/副值。
struct SkyInfoRow: View {
    var icon: String
    var tint: Color
    var label: String
    var value: String
    var sub: String? = nil
    var valueColor: Color = Theme.txt

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            SkyIconTile(icon: icon, tint: tint, size: 28)
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let sub, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 10)
    }
}

/// 圆形仪表：风扇转速 / 占比等（SkyMS 风格，中心显示主值与单位）。
struct SkyRingGauge: View {
    var progress: Double
    var color: Color
    var value: String
    var unit: String = "RPM"
    var size: CGFloat = 74

    var body: some View {
        let p = min(max(progress, 0), 1)
        let strokeW = max(3.4, size * 0.095)
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.075), lineWidth: strokeW)
            Circle()
                .trim(from: 0, to: p)
                .stroke(color, style: StrokeStyle(lineWidth: strokeW, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text(value)
                    .font(.system(size: size * 0.235, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.system(size: max(6.5, size * 0.095), weight: .medium))
                    .foregroundStyle(Theme.dim2)
            }
        }
        .frame(width: size, height: size)
    }
}

/// 胶囊外壳（2026-12-18 Next：8/3 内距 + 4% 底 + 10% 描边），页头状态与业务标签共用一套外观
struct PillShell: ViewModifier {
    var horizontal: CGFloat = 8
    var vertical: CGFloat = 3

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .background(Color.primary.opacity(0.04), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
    }
}

extension View {
    func pillShell(horizontal: CGFloat = 8, vertical: CGFloat = 3) -> some View {
        modifier(PillShell(horizontal: horizontal, vertical: vertical))
    }
}

/// 磁贴几何令牌：二级面板统一圆角 / 内距，新增磁贴只用这一处数值
enum Tile {
    /// 磁贴（卡片内的二级面板）
    static let radius: CGFloat = 10
    /// 嵌套面板（磁贴里再嵌一层，如明细块）
    static let innerRadius: CGFloat = 8
    /// 卡片内的大面板（成组容器 / 明细区）
    static let panelRadius: CGFloat = 12
    static let padH: CGFloat = 10
    static let padV: CGFloat = 8
}

/// 磁贴底板：全宽左对齐 + 统一内距 + 二级面板
struct TileShell: ViewModifier {
    var radius: CGFloat = Tile.radius
    var h: CGFloat = Tile.padH
    var v: CGFloat = Tile.padV

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, h)
            .padding(.vertical, v)
            .skyMSInnerPanel(radius: radius)
    }
}

extension View {
    func tileShell(radius: CGFloat = Tile.radius, h: CGFloat = Tile.padH, v: CGFloat = Tile.padV) -> some View {
        modifier(TileShell(radius: radius, h: h, v: v))
    }
}

/// 磁贴图标块：26pt 圆角方块 + 图标，全站磁贴共用（选中/开启用 20% 着色，关闭用 6% 中性底）
struct IconGlyph: View {
    var icon: String
    var tint: Color
    var size: CGFloat = 26
    var corner: CGFloat = 8
    /// 着色深度：常态 0.16、选中/开启 0.20
    var strength: Double = 0.16
    /// 关闭/未选中：中性灰底 + 灰图标
    var inactive = false
    var stroked = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(inactive ? Color.primary.opacity(0.06) : tint.opacity(strength))
            if stroked && !inactive {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(tint.opacity(0.26), lineWidth: 0.7)
            }
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(inactive ? Theme.dim : tint)
        }
        .frame(width: size, height: size)
    }
}

/// 胶囊标签（照 Vela-X Pill：填充 12% + 描边 40% 的双层胶囊）
struct Chip: View {
    var text: String
    var color: Color = Theme.blue
    var filled = false
    var body: some View {
        HStack(spacing: 5) {
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(filled ? Color.white : color)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
                if filled {
                    Capsule().fill(
                        color.skyHueGradient(startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                } else {
                    Capsule().fill(color.opacity(0.14))
                }
            }
            .overlay(Capsule().strokeBorder(filled ? Color.white.opacity(0.26) : color.opacity(0.30), lineWidth: 0.8))
    }
}

/// 页头右上角统一状态胶囊（以概览页 LiveBadge 为基准的胶囊外观）
struct StatusPill: View {
    var text: String
    var color: Color = Theme.dim
    var dot = false

    var body: some View {
        HStack(spacing: 5) {
            if dot {
                ZStack {
                    Circle().fill(color.opacity(0.16)).frame(width: 12, height: 12)
                    Circle().fill(color).frame(width: 5.5, height: 5.5)
                }
            }
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .pillShell()
    }
}

/// 页头右侧的「实时状态」胶囊：连接点 + 组包耗时 + 最后更新时间
///
/// 组包耗时是这一版特意露出来的：1 秒轮询下它稳定在 40–60ms，
/// 一旦哪天涨到几百毫秒，一眼就能看出是后端退化了而不是界面卡。
/// 页头右上角「实时 · N ms · HH:mm」胶囊。
/// 2026-12-19 性能：自己从环境读 MonitorStore（@Observable 逐属性追踪），
/// 调用方 body 不再读 connected/updatedAt/snapshotMs —— 每拍更新时
/// 只有这颗胶囊重算，整页 body 不跟着重建。
struct LiveBadge: View {
    @Environment(MonitorStore.self) private var store

    private var connected: Bool { store.connected }
    private var updatedAt: Date? { store.updatedAt }
    private var ms: Int { store.snapshotMs }

    private var dotColor: Color { connected ? Theme.green : Theme.red }

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().fill(dotColor.opacity(0.16)).frame(width: 12, height: 12)
                Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            }
            Text(connected ? "实时" : "未连接")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(connected ? Theme.dim : Theme.red)
            if ms > 0 {
                Text("·").font(.system(size: 10)).foregroundStyle(Theme.dim2.opacity(0.7))
                Text("\(ms) ms")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
            }
            if let updatedAt {
                Text("·").font(.system(size: 10)).foregroundStyle(Theme.dim2.opacity(0.7))
                Text(updatedAt, style: .time)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
            }
        }
        .pillShell()
    }
}

/// 迷你折线（90 秒历史）
///
/// 2026-11-18（极限优化）：原实现每帧把 90 个点扫**两遍**（折线一遍、填充一遍）
/// 且每条曲线每帧新建一个 LinearGradient。现在单趟算好坐标两路共用，
/// 渐变按颜色缓存（渐变只依赖 color，与数据/尺寸无关）。
struct Sparkline: View {
    var points: [Double]
    var color: Color
    var maxValue: Double? = nil
    var minValue: Double? = nil
    var fill = true

    /// 填充渐变缓存：全页 4 条曲线 × 每秒一帧，不缓存就是每秒 4 个新渐变
    private static var gradientCache: [Color: LinearGradient] = [:]
    private static func fillGradient(_ color: Color) -> LinearGradient {
        if let g = gradientCache[color] { return g }
        let g = LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)],
                               startPoint: .top, endPoint: .bottom)
        gradientCache[color] = g
        return g
    }

    /// 单趟把坐标算好（ViewBuilder 闭包里不能放副作用循环，抽到静态方法）
    private static func coords(for vals: [Double], lo: Double, span: Double,
                               step: CGFloat, height: CGFloat) -> [CGPoint] {
        var out = [CGPoint](repeating: .zero, count: vals.count)
        for (i, v) in vals.enumerated() {
            let ratio = CGFloat(min(max((v - lo) / span, 0), 1))
            out[i] = CGPoint(x: CGFloat(i) * step, y: height * (1 - ratio))
        }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            let vals = points.count > 1 ? points : [0, 0]
            let hiRaw = maxValue ?? (vals.max() ?? 1)
            let loRaw = minValue ?? (vals.min() ?? 0)
            let hi = max(hiRaw, loRaw + 0.0001)
            let lo = loRaw
            let span = max(hi - lo, 0.0001)
            let step = vals.count > 1 ? geo.size.width / CGFloat(vals.count - 1) : geo.size.width

            let coords = Self.coords(for: vals, lo: lo, span: span,
                                     step: step, height: geo.size.height)

            let line = Path { p in
                for (i, pt) in coords.enumerated() {
                    if i == 0 { p.move(to: pt) }
                    else { p.addLine(to: pt) }
                }
            }
            if fill {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: geo.size.height))
                    for pt in coords { p.addLine(to: pt) }
                    p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                    p.closeSubpath()
                }
                .fill(Self.fillGradient(color))
            }
            line.stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }
}

/// 细进度条（0...1）
struct MiniBar: View {
    var value: Double
    var color: Color = Theme.blue
    var height: CGFloat = 6
    /// 填充是否使用色系渐变（亮 → 柔）；存储卷容量条等需要更有层次的地方打开。
    var gradient: Bool = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(Theme.barBg)
                Group {
                    if gradient {
                        RoundedRectangle(cornerRadius: height / 2)
                            .fill(color.skyHueGradient(startPoint: .leading, endPoint: .trailing))
                    } else {
                        RoundedRectangle(cornerRadius: height / 2).fill(color)
                    }
                }
                .frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
    }
}

/// 内存那种多段堆叠条
struct StackedBar: View {
    var segments: [(String, Double, Color)]
    var height: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let total = max(segments.reduce(0) { $0 + $1.1 }, 0.0001)
            HStack(spacing: 1.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(seg.2.skyHueGradient(startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(1, geo.size.width * CGFloat(seg.1 / total) - 1.5))
                }
            }
        }
        .frame(height: height)
    }
}

/// 卡片内的轻分隔线：中间实、两端渐隐，替代生硬的系统 Divider。
struct SkyCardDivider: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color.primary.opacity(0.02),
                Color.primary.opacity(0.12),
                Color.primary.opacity(0.02)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 1)
        .allowsHitTesting(false)
    }
}

/// 页面内的分组标题
struct GroupTitle: View {
    var text: String
    var sub: String? = nil
    /// 2.8.9：分组说明默认隐藏（实验性页放行）
    @Environment(\.hideCardSubs) private var hideCardSubs

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.dim)
            if let sub, !hideCardSubs {
                Text(sub).font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
            }
            Spacer()
        }
        .padding(.top, 2)
    }
}

/// 圆环仪表（已删除 —— 2.8.15 优化时确认无调用点，见 MonitorView.fanBig 自绘圆环）

// MARK: - 数值格式化（全界面共用一套，避免各页口径不一）

// MARK: - 惰性 tooltip（2026-11-18 极限优化）
//
// `.help(长字符串)` 的参数是普通求值参数 —— 哪怕用户从不悬停，每次 body 重算
// 都会把多行大字符串拼一遍（字典链 + 拼接）。悬停是低频事件，拼接不该是高频的。
// 用法：`.lazyHelp { dgpuDetailHelp }`（闭包捕获，悬停那一刻才求值）。
struct LazyHelp: ViewModifier {
    let make: () -> String
    @State private var text = ""
    func body(content: Content) -> some View {
        content.help(text)
            .onHover { hovering in
                if hovering { text = make() }
            }
    }
}

extension View {
    /// 悬停时才构建 tooltip 文案（替代高频路径上的 `.help(计算属性)`）
    func lazyHelp(_ make: @escaping () -> String) -> some View {
        modifier(LazyHelp(make: make))
    }
}

enum Fmt {
    static func celsius(_ v: Double?) -> String {
        guard let v, v > 0 else { return "—" }
        return String(format: "%.0f", v)
    }
    static func bytes(_ b: Double?) -> String {
        guard let b, b > 0 else { return "0 B" }
        if b >= 1e12 { return String(format: "%.2f TB", b / 1e12) }
        if b >= 1e9 { return String(format: "%.1f GB", b / 1e9) }
        if b >= 1e6 { return String(format: "%.0f MB", b / 1e6) }
        if b >= 1e3 { return String(format: "%.0f KB", b) }
        return String(format: "%.0f B", b)
    }
    static func rate(_ kbs: Double?) -> String {
        guard let kbs else { return "—" }
        // 2026-11-20（用户反馈「单位不会自己换算」）：补 GB/s 档，
        // 大值不再卡在 MB 档显示成「4096.00 MB/s」这种。
        if kbs >= 1_048_576 { return String(format: "%.2f GB/s", kbs / 1_048_576) }
        if kbs >= 1024 { return String(format: "%.2f MB/s", kbs / 1024) }
        return String(format: "%.0f KB/s", kbs)
    }
    static func watts(_ w: Double?) -> String {
        guard let w else { return "—" }
        return String(format: "%.1f W", w)
    }
    static func minutes(_ m: Int?) -> String {
        guard let m, m > 0 else { return "—" }
        let h = m / 60, mm = m % 60
        return h > 0 ? "\(h) 小时 \(mm) 分" : "\(mm) 分"
    }
    static func tridiagonal(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: "%.0f", v)
    }
}
