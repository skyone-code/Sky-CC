import SwiftUI
import AppKit
import CoreImage

/// 全局视觉主题。
/// v2.4.3（2026-10-19）：全面支持深色模式——底色/文字/描边/强调色全部改为
/// 动态色（NSColor dynamicProvider，按当前 appearance 解析浅/深两套值）。
/// 之前只有侧边栏会随系统变色、内容区不变，就是这里全部写死浅色的缘故。
/// 用户可在「系统 → 外观」强制浅色/深色/随系统（UserDefaults "appearance"）。
/// 注意：键盘灯效页有「白色」颜色选项，所有色块/色板必须带描边，白底上才看得见。
// MARK: - 卡片说明文字的全局开关（2.8.9）
//
// 用户要求：除「实验性」页以外，所有页面的**卡片标题后缀、分组说明、开关副标题、
// 底部小字注释**一律隐藏（代码保留，不删）。
// 默认 true = 隐藏；实验性页已删除（2026-11-14），需要显示副标题的页面自行覆写。
private struct HideCardSubsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var hideCardSubs: Bool {
        get { self[HideCardSubsKey.self] }
        set { self[HideCardSubsKey.self] = newValue }
    }
}

/// 卡片说明文字的通用开关：`hideCardSubs = true`（默认）时整段不渲染。
/// 用法：`Text("…").font(…).foregroundStyle(Theme.dim2).cardNote()`
private struct CardNoteModifier: ViewModifier {
    @Environment(\.hideCardSubs) private var hideCardSubs

    @ViewBuilder
    func body(content: Content) -> some View {
        if hideCardSubs { EmptyView() } else { content }
    }
}

extension View {
    /// 2.8.9：把一段「说明文字」接到全局隐藏开关上（代码保留，只是不显示）
    func cardNote() -> some View { modifier(CardNoteModifier()) }
}

/// 默认模式的低强度背景模糊（非 Liquid Glass）：只在加载皮肤图时算一次，
/// 页面/侧栏/卡片共用同一张预模糊图，运行期零额外滤镜开销。

enum Theme {
    // 底色系（浅色 / 深色）
    // 2.8.11（用户要求）：深色下页面底太黑，按系统设置（macOS 深色）的观感整体提亮：
    //   页面底 ≈ 系统 windowBackground，卡片比底色略亮一档，控件再亮一档。
    //   原来是 0x17191d / 0x22252a / 0x2c3037，确实压得太死。
    static let bg = Theme.dyn(light: 0xf6f7f9, dark: 0x1e1f21)        // 页面底
    // 毛玻璃蒙色（2026-12-14 定稿 C35 原型）：macOS 26 默认底 = 透桌面模糊 + 本色 0.35 蒙层
    //（深色档与 bg 深色同值；浅色 0xf2f3f5 比 bg 浅色略暖半档，原型实测定稿）
    static let mistTint = Theme.dyn(light: 0xf2f3f5, dark: 0x1e1f21)

    // 表面色（卡片 / 控件 / 进度条底）—— 皮肤 + 外观双感知（2026-11-15 用户定案）：
    // 默认皮肤（ink 且无图片）= 原值实色，观感与历史版本完全一致；
    // 非默认预设配色 / 自定义图片时按透明度返色，背景从下面透出来。
    // 深色透明度基准 = hero 条的 panel 0.72（2026-11-15 用户定：「都做成 hero 那种」）；
    // **浅色外观整体再多透 10%**（panel 0.62 / panel2 0.28 / barBg 0.35）——
    // 用户反馈浅色下卡片、胶囊、侧边栏透明度不够。
    // panel2 / barBg 是**叠在卡片内**的二级表面：必须比卡片那层更透，否则叠成实色。
    // 用 computed var + 外观动态提供器：所有 fill/background(Theme.panel*) 调用点一次性生效。
    //
    // 2026-11-18（极限优化）：这三个是全工程最高频的颜色访问（每张卡 body 每拍
    // 都要读，一页 6~8 张卡 × 每秒），原先 computed var 每次访问都新建 NSColor
    // + dynamicProvider 闭包。按「皮肤态」（预设 + 是否自定义图）缓存实例，
    // 皮肤不变时零分配；玻璃态是前两者的派生值，键已覆盖。
    private static var surfaceCache: [String: Color] = [:]
    static var panel: Color { surfaceSkin("panel", light: 0xffffff, dark: 0x2a2b2e, alphaLight: 0.62, alphaDark: 0.72) } // 卡片
    static var panel2: Color { surfaceSkin("panel2", light: 0xeef0f4, dark: 0x34353a, alphaLight: 0.28, alphaDark: 0.38, glassScale: false) } // 卡片内磁贴 / 控件底
    static var barBg: Color { surfaceSkin("barBg", light: 0xe6e9ee, dark: 0x3a3b40, alphaLight: 0.35, alphaDark: 0.45, glassScale: false) }  // 进度条底 / 环描边
    static let line = Theme.dyn(light: 0xe0e3e9, dark: 0x3e3f44)      // 描边

    /// 表面色的皮肤 + 外观开关（带缓存，见上面 panel 注释）。
    /// glassScale：玻璃态下是否再降透明度 —— 只降卡片本体（panel）；
    /// panel2 / barBg 这类叠在卡片内的二级表面**不降**：卡片已经降过了，
    /// 再叠一层降过的二级表面会被双重稀释（2026-11-18 用户实测：浅色玻璃下
    /// 风扇环描边 barBg 0.35×0.72=0.25 直接隐身）。
    private static func surfaceSkin(_ id: String, light: UInt32, dark: UInt32,
                                    alphaLight: Double, alphaDark: Double,
                                    glassScale: Bool = true) -> Color {
        let skin = SkinCenter.shared
        // 缓存键：玻璃开关 + 是否自定义图（色值不影响表面色，不进键）
        let key = "\(id)|\(skin.isCustomImage)|\(skin.glassOn)"
        if let c = surfaceCache[key] { return c }
        let aL: Double, aD: Double
        if skin.isGlassActive && glassScale {
            // 2026-11-18（用户实测定案）：浅色 ×0.30（0.62→0.19）；深色最终定
            // ×0.44（0.72→0.32）—— 0.40 用户仍嫌厚，0.32 是用户给的准数。
            aL = alphaLight * 0.30
            aD = alphaDark * 0.44
        } else {
            aL = alphaLight; aD = alphaDark
        }
        let color = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
                .withAlphaComponent(isDark ? aD : aL)
        }))
        surfaceCache[key] = color
        return color
    }

    // 文字系（灰阶；深色下整体提亮，不用纯白）
    // txt 浅色 0x2a2f37 → 0x4d545e（2026-11-15 用户反馈：浅色下黑字太扎眼，改灰；
    // 但必须比小提示的灰（dim 0x626b78）更深，不能撞色 —— 0x4d545e 介于两者之间）
    static let txt = Theme.dyn(light: 0x4d545e, dark: 0xe8eaef)       // 主文字
    static let dim = Theme.dyn(light: 0x626b78, dark: 0xa6aeb9)       // 次文字
    static let dim2 = Theme.dyn(light: 0x8b94a1, dark: 0x7b8290)      // 弱文字

    // 强调色（浅色下是白底可读的低饱和版；深色下换成提亮版，深底上也清晰）
    static let blue = Theme.dyn(light: 0x2f6fd6, dark: 0x5b9bf0)
    static let cyan = Theme.dyn(light: 0x0e8fa8, dark: 0x2bb8d4)
    static let green = Theme.dyn(light: 0x1f9d55, dark: 0x3cc47a)
    static let amber = Theme.dyn(light: 0xb97a0a, dark: 0xe0a83c)
    static let red = Theme.dyn(light: 0xcf3a3e, dark: 0xef5a5e)
    static let purple = Theme.dyn(light: 0x7355d6, dark: 0x9b82e8)

    static let accentGradient = LinearGradient(
        colors: [SkyCCMTheme.accent, SkyCCMTheme.accentAlt],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// 动态色：按当前 appearance 在浅/深两套之间切换。
    /// 用 NSColor dynamicProvider 而不是 Asset Catalog——本工程 swiftc 直编，
    /// 没有 xcassets 资源编译阶段；bestMatch 能正确处理 vibrant / 高对比变体。
    static func dyn(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            // bestMatch 返回 NSAppearance.Name?，能正确处理 vibrant / 高对比变体
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(hex: dark) : NSColor(hex: light)
        }))
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    /// 同色系渐变：保持色相不变，只沿明度/饱和度变化（亮一档 → 浓郁一档），
    /// 不靠透明度衰减到背景灰。状态色条、Chip 填充、电池液柱都用这一套。
    func skyHueGradient(startPoint: UnitPoint = .leading,
                        endPoint: UnitPoint = .trailing) -> LinearGradient {
        guard let ns = NSColor(self).usingColorSpace(.sRGB) else {
            return LinearGradient(colors: [self, self.opacity(0.72)],
                                  startPoint: startPoint, endPoint: endPoint)
        }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.06 {
            // 中性色（白/灰/黑）：保持无彩色，只做明暗层次
            let light = Color(nsColor: NSColor(hue: h, saturation: 0,
                                               brightness: min(1, b * 1.08 + 0.06), alpha: 1))
            let deep = Color(nsColor: NSColor(hue: h, saturation: 0,
                                              brightness: max(0.22, b * 0.82), alpha: 1))
            return LinearGradient(colors: [light, deep], startPoint: startPoint, endPoint: endPoint)
        }
        let light = Color(nsColor: NSColor(hue: h,
                                           saturation: min(1, max(0.18, s * 0.78)),
                                           brightness: min(1, b * 1.06 + 0.08),
                                           alpha: 1))
        let deep = Color(nsColor: NSColor(hue: h,
                                          saturation: min(1, s * 1.06 + 0.04),
                                          brightness: max(0.32, b * 0.86),
                                          alpha: 1))
        return LinearGradient(colors: [light, deep], startPoint: startPoint, endPoint: endPoint)
    }
}

extension NSColor {
    /// 0xRRGGBB → NSColor（sRGB，供 Theme.dyn 的 dynamicProvider 用）
    /// （拆成本地变量：NSColor(sRGBRed:) 重载多，整行位运算会让类型检查器超时）
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

/// 外观模式（v2.4.3）：浅色 / 深色 / 随系统。
/// 持久化在 UserDefaults "appearance"，切换时立即写 NSApp.appearance 并全界面生效。

enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "随系统"
        }
    }
    var symbol: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        case .system: return "laptopcomputer"
        }
    }
    static let defaultsKey = "appearance"
    /// 当前选择（没存过 = 随系统）
    static var current: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .system
    }
    /// 应用到 NSApp：light/dark 写死外观；system 置 nil，跟随 macOS 自动切换
    func apply() {
        switch self {
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        case .system: NSApplication.shared.appearance = nil
        }
    }
}

/// 卡片/分组标题的样式化。
///
/// 原本一律 `uppercased()`，但 dGPU / iGPU 这类标识符有语义大小写，
/// 转成全大写就成了 DGPU，读起来像缩写而不是「d + GPU」。
/// 规则：含小写字母的原样保留（中文没有大小写，不受影响），其余仍转大写 ——
/// 所以 CPU / 内存 / 风扇这些老标题的显示效果一点没变。

func styledLabel(_ t: String) -> String {
    t.contains(where: { $0.isLowercase }) ? t : t.uppercased()
}

/// 玻璃皮肤卡片底（2026-12-16 C39 原型定稿）：玻璃皮肤开 + macOS 26 =
/// Liquid Glass 卡片（glassEffect 糊窗口内身后内容，零蒙色——卡片后面是什么
/// 就糊什么：玻璃底座透桌面 / 壁纸图）；其余状态 = Theme.panel 半透底。
/// shape 由调用方传（各卡圆角不同）。仅**内容大卡**使用——磁贴(panel2)、
/// 胶囊徽标仍走 panel 半透底，玻璃不叠玻璃。

enum SkyCardGlyph {
    static func spec(for title: String) -> (symbol: String, tint: Color)? {
        let t = title.lowercased()
        if t.contains("cpu") || t.contains("处理器") { return ("cpu", Theme.blue) }
        if t.contains("gpu") || t.contains("显卡") || t.contains("图形") { return ("display", Theme.amber) }
        if t.contains("内存") || t.contains("memory") { return ("memorychip", Theme.purple) }
        if t.contains("网络") || t.contains("网速") { return ("network", Theme.cyan) }
        if t.contains("电池") { return ("battery.75", Theme.green) }
        if t.contains("风扇") { return ("fanblades.fill", Theme.cyan) }
        if t.contains("存储") { return ("internaldrive.fill", Theme.blue) }
        if t.contains("本机") { return ("laptopcomputer", SkyCCMTheme.accentAlt) }
        if t.contains("设备") { return ("desktopcomputer", Theme.blue) }
        if t.contains("驱动") { return ("shippingbox.fill", Theme.blue) }
        if t.contains("灯") { return ("keyboard.fill", Theme.purple) }
        if t.contains("状态栏") || t.contains("预览") { return ("menubar.rectangle", Theme.cyan) }
        if t.contains("版本") { return ("tag.fill", Theme.blue) }
        if t.contains("外观") || t.contains("通用") { return ("paintbrush.fill", Theme.purple) }
        if t.contains("背景") { return ("photo.fill", Theme.blue) }
        if t.contains("系统") || t.contains("启动参数") { return ("gearshape.fill", Theme.dim) }
        if t.contains("相机") { return ("video.fill", Theme.cyan) }
        if t.contains("健康") || t.contains("体检") { return ("heart.text.square.fill", Theme.green) }
        if t.contains("服务") { return ("bolt.horizontal.circle.fill", Theme.green) }
        return nil
    }
}

/// 圆角卡片容器。
///
/// 2026-11-18（极限优化）：badge / trailing 由 `(() -> AnyView)?` 改为泛型
/// View（缺省 EmptyView）—— AnyView 擦除类型后 SwiftUI 无法做结构化 diff，
/// 热路径（性能页每秒重算）每张卡最多 2 个 AnyView 全部退化成反射比较。
/// 调用点只需去掉 AnyView(...) 包装，不传 badge/trailing 的调用完全不变。

struct Card<Badge: View, Trailing: View, Content: View>: View {
    var title: String? = nil
    /// 可选标题图标；不传时按标题关键词自动匹配（SkyCardGlyph）。
    var icon: String? = nil
    var tint: Color = SkyCCMTheme.accent
    /// 标题文字**紧跟其后**的一个小徽标（2026-11-08 新增，给 GPU 卡的降频提示用）。
    /// 与 `trailing` 的区别：badge 贴着标题排、跟着标题走；trailing 靠右对齐。
    var badge: Badge
    var trailing: Trailing
    /// 卡片四边内边距（默认 18；性能页按设计稿用 16）
    var contentPadding: CGFloat = 14
    @ViewBuilder var content: Content

    init(title: String? = nil,
         icon: String? = nil,
         tint: Color = SkyCCMTheme.accent,
         contentPadding: CGFloat = 14,
         @ViewBuilder badge: () -> Badge = { EmptyView() },
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.contentPadding = contentPadding
        self.badge = badge()
        self.trailing = trailing()
        self.content = content()
    }

    /// 2.8.9：卡片标题里 " · " 之后都是我写给排障用的寄存器说明（如
    /// 「散热模式 · EC 0X0751 / 0X07AB」）。默认整段隐藏，只留主标题；
    /// 实验性页把环境值设成 false 就连后缀一起显示。
    @Environment(\.hideCardSubs) private var hideCardSubs

    private var displayTitle: String? {
        guard let title else { return nil }
        guard hideCardSubs else { return title }
        let head = title.components(separatedBy: " · ").first ?? title
        return head.trimmingCharacters(in: .whitespaces)
    }

    private func cardGlyph(_ title: String) -> (symbol: String, tint: Color)? {
        if let icon { return (icon, tint) }
        return SkyCardGlyph.spec(for: title)
    }

    /// 标题样式化。原本一律 `uppercased()`，但 dGPU / iGPU 这类标识符有语义大小写，
    /// 转成全大写就成了 DGPU，读起来像缩写而不是「d + GPU」。
    /// 规则见文件级 `styledLabel`。

    /// 卡片底色随皮肤（2026-11-15 用户反馈：皮肤应用后卡片仍是不透明实色，背景看不到）：
    ///   · 全部用 Theme.panel 半透明填充（0.72，与 hero 条同款）——2026-11-15 用户定案：
    ///     **不要磨砂**，图片模式下 ultraThinMaterial 的毛玻璃模糊不要，只要普通半透明；
    ///   · 默认皮肤 → panel 原值实色（观感与历史版本完全一致）。
    /// 直接引用 SkinCenter.shared（不走 environmentObject）：Card 用在菜单栏弹窗等
    /// 没注入皮肤环境的地方也不会崩，Published 变更照样触发重绘。
    @ObservedObject private var skin = SkinCenter.shared

    var body: some View {
        let cardTint = cardGlyph(displayTitle ?? "")?.tint ?? SkyCCMTheme.accent
        VStack(alignment: .leading, spacing: 9) {
            if let t = displayTitle {
                let glyph = cardGlyph(t)
                HStack(spacing: 9) {
                    if let g = glyph {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            g.tint.opacity(0.28),
                                            g.tint.opacity(0.11)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(0.28),
                                            g.tint.opacity(0.18)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.8
                                )
                            Image(systemName: g.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(g.tint)
                        }
                        .frame(width: 26, height: 26)
                    } else {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(SkyCCMTheme.accentGradient)
                            .frame(width: 3, height: 16)
                    }
                    Text(styledLabel(t))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    badge
                    Spacer(minLength: 4)
                    trailing
                }
            }
            content
        }
        // 四边统一内边距（默认 18），标题与正文间距 13；圆角 18 更贴近新版 macOS 卡片观感。
        // 不再在末尾放 Spacer：VStack(spacing:) 会在它前面额外叠加 13pt 间距，
        // 导致所有卡片底部比设定内边距多出一截（固定底边距由 contentPadding 决定）。
        .padding(contentPadding)
        // 2026-12-18：行内等高恢复——Card 接收行布局提案的高度，保证同一行左右卡片底边齐平；
        // 在普通 ScrollView 纵向提案为 nil 时仍按内容自然高度。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: cardTint))
    }
}

/// 键值行

struct KVRow: View {
    var key: String
    var value: String
    var valueColor: Color = Theme.dim   // 值比键浅一截（2026-11-15 用户定案）
    /// 行尾附加视图（2026-11-15：设置页版本行加「检查更新」按钮用；nil = 不加，所有旧调用不变）
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            // 2026-11-15 用户定案（第三轮）：键 = 标题颜色（Theme.txt，与侧边栏标题同灰），
            // 值比键浅一截（Theme.dim）。KVRow 全工程只有版本卡在用。
            Text(key).font(.system(size: 12.5)).foregroundStyle(Theme.dim)
            Spacer(minLength: 12)
            Text(value).font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
            if let t = trailing { t.padding(.leading, 8) }
        }
        .frame(minHeight: 28)
        .padding(.vertical, 3)
    }
}

/// 分段选择器（模式切换用；选中即生效，由调用方接 onChange）

struct SegmentedPicker<T: Equatable>: View {
    var options: [(T, String)]
    @Binding var selection: T
    var compact: Bool = false
    var body: some View {
        HStack(spacing: compact ? 2 : 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let selected = opt.0 == selection
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { selection = opt.0 }
                } label: {
                    Text(opt.1)
                        .font(.system(size: compact ? 11.5 : 12.5, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Theme.dim)
                        // 长标签缩放而不是换行——否则该分段被撑高，三块大小不一致
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        // 2026-11-07：高度钉成 30（compact 时 24，适配设置页紧凑行）
                        .frame(height: compact ? 24 : 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.clear))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(compact ? 3 : 4)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))
    }
}

/// 次按钮（用于一次性动作：关闭键盘灯、标定、恢复记忆等）

struct SecondaryButton: View {
    var title: String
    var icon: String? = nil
    var tint: Color = Theme.blue
    var isActive = false
    /// 可选固定宽度：宽度加在背景之前，保证按钮底色/描边随宽度撑满、视觉右对齐。
    var width: CGFloat? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(isActive ? Color.white : Theme.txt)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(width: width)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.055)))
            )
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isActive ? Color.white.opacity(0.22) : Color.primary.opacity(0.08), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

/// 页面标题区
/// 页头（标题 + 副标题 + 右侧附加视图）。
/// 2026-11-18（极限优化）：trailing 由 AnyView? 改泛型（缺省 EmptyView），
/// 理由同 Card —— 性能页页头每秒重算，AnyView 白白丢掉结构化 diff。

extension View {
    /// 未加载时整块禁用 + 置灰
    func kextGated(_ ok: Bool) -> some View {
        self
            .disabled(!ok)
            .opacity(ok ? 1 : 0.42)
    }
}

/// 「这一项需要 kext」提示条（带一键安装）

struct KextRequiredHint: View {
    @EnvironmentObject var backend: BackendService
    /// 自定义说明（默认泛指这一块）
    var text: String = "需要 SkyCCEC.kext 才能调整"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 10.5))
            Text(text).font(.system(size: 11.5))
            Spacer(minLength: 6)
            if backend.kextInstalling {
                ProgressView().scaleEffect(0.55).frame(width: 14, height: 14)
                Text("安装中…").font(.system(size: 11))
            } else {
                KextInstallButton()
            }
        }
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.amber.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Theme.amber.opacity(0.32), lineWidth: 1))
    }
}

/// 远程 gate 置灰时压在行上的提示面板（文案来自远程配置 message）。
struct ComponentGateOverlay: View {
    let message: String

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(message)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 2)
    }
}

/// NVIDIA 功能不可用时压在置灰表面上的引导面板。
/// · driverUnsupported：提示安装/升级到 3.4.8+，带「前往驱动组件」按钮；
/// · noHardware：提示设备树里没有 NVIDIA 显卡，不带安装入口。
struct NvidiaGateOverlay: View {
    let state: NvidiaGateState
    var compact: Bool = false

    private var icon: String {
        switch state {
        case .noHardware: return "display.slash"
        case .driverUnsupported: return "arrow.down.circle.fill"
        case .ready: return "checkmark.circle"
        }
    }

    var body: some View {
        VStack(spacing: compact ? 6 : 9) {
            Image(systemName: icon)
                .font(.system(size: compact ? 16 : 20, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text(state.title)
                .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = state.detail {
                Text(detail)
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.canOpenDrivers {
                Button {
                    NotificationCenter.default.post(
                        name: .mcGotoPage,
                        object: RootView.Page.drivers.rawValue)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("前往驱动组件")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, compact ? 5 : 6)
                    .background(SkyCCMTheme.accentGradient, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, compact ? 12 : 20)
        .padding(.vertical, compact ? 10 : 18)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 2)
    }
}

/// 当前机型不在适配范围（非 NUC X15 / LAPQC71）时压在置灰功能上的提示。
struct PlatformUnsupportedOverlay: View {
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 6 : 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: compact ? 16 : 20, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Text("当前机型暂未适配")
                .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .multilineTextAlignment(.center)
            Text("仅适配 NUC X15 / LAPQC71 系列")
                .font(.system(size: compact ? 10 : 11))
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, compact ? 12 : 20)
        .padding(.vertical, compact ? 10 : 18)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 2)
    }
}

extension View {
    /// 非适配机型：保留原控件置灰并覆盖「暂未适配」提示。
    @ViewBuilder
    func platformScoped(compact: Bool = true) -> some View {
        if PlatformSupport.isSupported {
            self
        } else {
            ZStack {
                self.disabled(true).opacity(0.42)
                PlatformUnsupportedOverlay(compact: compact)
                    .frame(maxWidth: 300)
                    .padding(10)
            }
        }
    }
}

/// 通用「立即安装」按钮（kext 已内嵌在 app bundle，点了弹系统密码框）

struct KextInstallButton: View {
    @EnvironmentObject var backend: BackendService

    var body: some View {
        Button {
            Task { await backend.installKextIfNeeded() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 10.5, weight: .semibold))
                Text("立即安装").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(Theme.amber, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(backend.kextInstalling)
        .help("把 app 自带的 SkyCCEC.kext 装进 /Library/Extensions 并加载（需要管理员密码）")
    }
}

/// kext 未装横幅

struct KextBanner: View {
    @EnvironmentObject var backend: BackendService
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.amber)
                .font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text("散热内核扩展未加载")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text(backend.kextInstalling
                     ? "正在安装 SkyCCEC.kext（请在系统弹窗里输入管理员密码）…"
                     : "风扇、散热模式、功耗档、充电阈值、海岸灯等硬件功能暂不可用。kext 已内嵌在本 app 里，点右侧按钮一键安装。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if let e = backend.lastError, !e.isEmpty, !backend.kextInstalling {
                    Text("上次安装：\(e)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if backend.kextInstalling {
                ProgressView().scaleEffect(0.8)
            } else {
                KextInstallButton()
            }
        }
        .padding(14)
        .background(Theme.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Theme.amber.opacity(0.4), lineWidth: 1))
    }
}

// MARK: - 行内等高水平布局（2026-11-18，设置页两行两列用）
//
// 以行内自然高度最高的子视图为准，给每个子视图都提这个高度：
// Card 内部的尾部 Spacer 会吸收差值，底边自然对齐。
// 比「探针 + PreferenceKey + frame(height:)」少一套状态机，宽度按等分分配。
