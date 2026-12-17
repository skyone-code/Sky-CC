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
enum BackdropBlur {
    private static let ctx = CIContext(options: [.useSoftwareRenderer: false])
    private static var cache: [ObjectIdentifier: NSImage] = [:]

    static func lowBlur(_ img: NSImage, radius: CGFloat = 4) -> NSImage {
        let key = ObjectIdentifier(img)
        if let hit = cache[key] { return hit }
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let ci = CIImage(cgImage: cg)
        let scale = img.size.width > 0 ? ci.extent.width / img.size.width : 1
        guard let f = CIFilter(name: "CIGaussianBlur") else { return img }
        f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(radius * max(scale, 1), forKey: kCIInputRadiusKey)
        guard let out = f.outputImage?.cropped(to: ci.extent),
              let outCG = ctx.createCGImage(out, from: ci.extent) else { return img }
        let res = NSImage(cgImage: outCG, size: img.size)
        cache[key] = res
        return res
    }
}

// MARK: - 页面背景（2026-11-15 皮肤功能）
//
// 各页原来的 `.background(Theme.bg)` 统一换成 `.pageBackground()`：
//   · 无自定义图片 → 铺 SkinCenter 当前预设底色（动态浅/深）；
//   · 有自定义图片 → 整页铺图（scaledToFill + 裁边）再压一层底色蒙层
//     （不透明度 0.72，卡片文字可读性优先），卡片本身依旧是不透明 panel。
// 订阅 SkinCenter：设置页换皮肤 / 换图后，所有挂了本修饰器的页面立即重绘。
struct PageBackgroundModifier: ViewModifier {
    @EnvironmentObject private var skin: SkinCenter
    @Environment(\.colorScheme) private var colorScheme

    /// 图片蒙层不透明度：2026-11-15 用户定案 —— 浅色外观下背景图太淡，
    /// 多给 20% 显示（0.72 → 0.52）；深色维持 0.72。
    private var maskOpacity: Double { colorScheme == .light ? 0.52 : 0.72 }

    func body(content: Content) -> some View {
        ZStack {
            if let img = skin.customImage {
                GeometryReader { geo in
                    Image(nsImage: skin.isGlassActive ? img : BackdropBlur.lowBlur(img, radius: 4))
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .ignoresSafeArea()
                }
                .ignoresSafeArea()
                skin.bgColor.opacity(maskOpacity).ignoresSafeArea()
            } else if skin.isGlassActive {
                // 玻璃材质（2026-11-18 三版）：
                //   底层 = NSVisualEffectView（behindWindow 模糊，透出窗口后面的桌面，
                //   配合 applyGlassWindowTransparency 把窗口改成透明）。
                GlassVibrancyView().ignoresSafeArea()
                // C39（2026-12-16 原型定稿）：macOS 26 上玻璃皮肤**零蒙色**——底座
                // 裸真玻璃，玻璃感由侧边栏 / 卡片的 glassEffect 承担（玻璃态唯一
                // 允许的半透明层）；<26 无 glassEffect，保持旧的染色玻璃。
                if #available(macOS 26.0, *) {
                    // 裸透，无染色层
                } else {
                    // 染色透明度（2026-11-18 用户三轮反馈）：浅色 0.38→0.18；
                    // 深色 0.48→0.32→0.24（「还能再透一些」）。磨砂主导、染色只给色调倾向。
                    skin.bgColor.opacity(colorScheme == .light ? 0.18 : 0.24).ignoresSafeArea()
                }
            } else if #available(macOS 26.0, *), skin.usesDefaultBase {
                // 2026-12-14 定稿（C35 原型）：macOS 26 默认底 = 毛玻璃透桌面。
                // 底层复用玻璃皮肤那颗 underWindowBackground 磨砂（OcclusionAware
                // 遮挡感知：窗口被盖住时不烧 GPU），上层本色蒙层 0.35 定浓度——
                // 用户自选预设色 / 自定义图片时不走这分支，仍是原样。
                GlassVibrancyView().ignoresSafeArea()
                Theme.mistTint.opacity(0.35).ignoresSafeArea()
                // SkyMS 标准：两团很轻的静态光晕，让毛玻璃底下有一点层次（不使用动态模糊）
                RadialGradient(
                    colors: [Color(red: 0.28, green: 0.56, blue: 1.0).opacity(colorScheme == .dark ? 0.16 : 0.10), Color.clear],
                    center: .topTrailing, startRadius: 0, endRadius: 620
                ).ignoresSafeArea()
                RadialGradient(
                    colors: [Color(red: 0.55, green: 0.36, blue: 1.0).opacity(colorScheme == .dark ? 0.11 : 0.07), Color.clear],
                    center: .bottomLeading, startRadius: 0, endRadius: 560
                ).ignoresSafeArea()
            } else {
                skin.bgColor.ignoresSafeArea()
            }
            content
        }
        // 窗口透明度随皮肤切换（玻璃需要窗口本体透明，见下）
        // 注：customImage 是 NSImage（非 Equatable），onChange 用 isCustomImage 这个
        // Bool 标志代替 —— skin 是 @EnvironmentObject，任何变更都会触发 body 重算。
        // 玻璃开 + 自定义图共存（2026-12-16）：底座是图，窗口不必透（<26 省一次
        // 透明合成）；26 上窗口恒透明不受此影响。只有玻璃底座（无图）才需要透窗。
        .onAppear { applyGlassWindowTransparency(skin) }
        .onChange(of: skin.glassOn) { _, _ in applyGlassWindowTransparency(skin) }
        .onChange(of: skin.isCustomImage) { _, _ in applyGlassWindowTransparency(skin) }
    }

    /// 窗口标题栏模式（2026-12-14 用户定案「真标题栏」，与系统设置同机制）。
    /// 终案（标题栏重写 + 原型逐轮校准）：
    ///   · fullSizeContentView 保留——内容可从标题栏下方滚过、被标题栏材质虚化
    ///     （系统设置行为：内容滚过工具栏时模糊但不盖住标题）；
    ///   · titlebarAppearsTransparent = false + toolbarStyle = .unified——
    ///     标题栏由系统绘制（材质底 + 红绿灯）；
    ///   · titleVisibility = .hidden——窗口标题文字不显示，页名/副标题由各页
    ///     pageToolbarHeader 的 ToolbarItem(.navigation) 渲染（原型定稿样式）；
    ///   · 玻璃只切「窗口本体透明与否」，标题栏结构恒定。
    /// 匹配谓词与 AppPolicy.isMainWindow 同款（2026-11-18 修玻璃不生效：
    /// SwiftUI 的 Window(id: "main") **不会**把 id 写进 NSWindow.identifier，
    /// 旧谓词靠 identifier / 宽度 ≥1020 都不可靠 —— 用户缩窗后彻底失效）。
    private func applyGlassWindowTransparency(_ skin: SkinCenter) {
        // 共存模式（2026-12-16）：自定义图铺底时底座不是玻璃，透窗无意义——
        // 只有「玻璃开 + 无自定义图」的玻璃底座分支（GlassVibrancyView 透桌面）
        // 才需要窗口透明。26 上 apply() 恒透窗，不受此布尔影响。
        GlassWindowStyle.syncAll(skin.isGlassActive && skin.customImage == nil)
    }
}

// MARK: - 玻璃窗口样式（标题栏恒定为系统真标题栏，见 applyGlassWindowTransparency 注释）
enum GlassWindowStyle {
    private static func isTarget(_ w: NSWindow) -> Bool {
        !(w is NSPanel) && w.styleMask.contains(.titled)
            && w.frame.width > 400 && w.identifier != .init("skycc.about")
    }

    /// 单窗配置：标题栏模式恒定，只按玻璃态切窗口本体透明度。
    static func apply(_ glassOn: Bool, to window: NSWindow) {
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        if #available(macOS 26.0, *) {
            // 2026-12-14 定稿（C35 原型）：页头改 safeAreaBar 自绘（macOS 26 滚动
            // 边缘效果家族），系统标题栏材质退场（titlebarAppearsTransparent=true）；
            // 默认底 = 毛玻璃透桌面，窗口恒透明。玻璃皮肤在这底子上再叠真玻璃
            //（PageBackgroundModifier 玻璃分支），玻璃态处理后续另行定稿。
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
        } else if glassOn {
            window.titlebarAppearsTransparent = false
            window.isOpaque = false
            window.backgroundColor = .clear
        } else {
            window.titlebarAppearsTransparent = false
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        }
    }

    static func syncAll(_ glassOn: Bool, attempt: Int = 0) {
        var matched = false
        for w in NSApp.windows where isTarget(w) {
            apply(glassOn, to: w)
            matched = true
        }
        // 启动竞态兜底（2026-11-18 用户反馈「玻璃开着重启 app，标题栏没被盖住」）：
        // onAppear 那一拍 SwiftUI Window 可能还没进 NSApp.windows，匹配不到且
        // 之后没有 onChange 就再也不补。有限次重试（0.1s × 20 = 2s 上限），
        // 命中即停；apply 幂等，重复涂无副作用。
        if !matched && attempt < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                syncAll(glassOn, attempt: attempt + 1)
            }
        }
    }
}

extension View {
    /// 页面背景：预设纯色或自定义图片 + 蒙层（皮肤功能入口，见 PageBackgroundModifier）
    func pageBackground() -> some View { modifier(PageBackgroundModifier()) }
}

// MARK: - 玻璃底座（2026-11-18 玻璃皮肤）
//
// NSVisualEffectView（material = underWindowBackground, blending = behindWindow）：
// 模糊的是**窗口后面**的桌面 / 其他窗口 —— 真玻璃。前提是窗口本体透明
// （PageBackgroundModifier.applyGlassWindowTransparency 负责开/关）。
struct GlassVibrancyView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = OcclusionAwareVibrancy()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// 遮挡感知的磨砂层（2026-11-21 性能优化）。
///
/// behindWindow 模糊是全窗最贵的一层（Intel 核显上尤其明显）：窗口内容每变一次，
/// 这层就要重算一次窗口后面的模糊。窗口被完全遮挡 / 最小化 / app 隐藏时，
/// 屏幕上根本看不到它，却仍在参与合成。这里直接把这些状态下的磨砂层 `isHidden`，
/// 可见性恢复时自动变回来 —— **不改变任何观感**（看不见的时候才关）。
///
/// 注：这里不用 `.followsWindowActiveState`，那会让窗口失焦时玻璃变淡，
/// 与用户定案的观感不符。
final class OcclusionAwareVibrancy: NSVisualEffectView {
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        uninstallObservers()
        guard let w = window else { return }

        let nc = NotificationCenter.default
        // occlusionState 只关心「有没有一个像素真正露在屏幕上」：完全被盖住、
        // 切到别的 Space、最小化都算不可见。
        let refresh: (Notification) -> Void = { [weak self, weak w] _ in
            guard let self, let w else { return }
            let visible = w.occlusionState.contains(.visible) && !w.isMiniaturized
            let shouldHide = !visible
            if self.isHidden != shouldHide { self.isHidden = shouldHide }
        }
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                       object: w, queue: .main, using: refresh))
        observers.append(nc.addObserver(forName: NSWindow.didMiniaturizeNotification,
                                       object: w, queue: .main, using: refresh))
        observers.append(nc.addObserver(forName: NSWindow.didDeminiaturizeNotification,
                                       object: w, queue: .main, using: refresh))
        observers.append(nc.addObserver(forName: NSApplication.didHideNotification,
                                       object: nil, queue: .main, using: refresh))
        observers.append(nc.addObserver(forName: NSApplication.didUnhideNotification,
                                       object: nil, queue: .main, using: refresh))
        // 不在挂载时主动判一次可见性：刚上窗口时视图还没布局完，occlusionState
        // 往往是空的，此时若判「不可见」会把玻璃层直接藏掉（首启无磨砂）。
        // 只由系统通知驱动 —— 多等一次通知的代价是白跑一拍，安全得多。
    }

    private func uninstallObservers() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
    }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }
}

// MARK: - 侧边栏背景（2026-11-15）
//
// 公共背景层在根视图（RootView 整个 NavigationSplitView 外面铺一次），
// 侧边栏 List 只铺半透明 panel 透下去。本修饰器处理「侧边栏专属图片」：
// 选了侧边栏背景图时，在 panel 下面铺图 + 蒙层（遮住公共层）；没选则不铺、
// 直接透到公共背景层 —— 不再有独立的第二层背景。
struct SidebarBackgroundModifier: ViewModifier {
    @EnvironmentObject private var skin: SkinCenter
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            if let img = skin.sidebarImage {
                GeometryReader { geo in
                    ZStack {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        skin.bgColor.opacity(colorScheme == .light ? 0.52 : 0.72)
                    }
                }
            } else if !skin.isGlassActive {
                // 复刻系统侧栏玻璃的圆角内嵌面板观感，但不用 Liquid Glass：
                // 很淡的本色 + 白色柔光 + 细描边，底下透出预模糊的页面背景。
                let dark = colorScheme == .dark
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(skin.bgColor.opacity(dark ? 0.20 : 0.24))
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(dark ? 0.13 : 0.32))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(dark ? 0.18 : 0.68), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(dark ? 0.16 : 0.10), radius: 9, x: 0, y: 2)
                .padding(.leading, 9)
                .padding(.trailing, 3)
                .padding(.vertical, 8)
            }
        }
    }
}

extension View {
    /// 侧边栏背景：选了专属图就铺图+蒙层，否则透明透到公共背景层
    func sidebarBackground() -> some View { modifier(SidebarBackgroundModifier()) }

    /// 侧边栏上探（2026-12-14 定稿 C35 原型）：macOS 26 上 List 忽略顶部容器
    /// 安全区，内容延伸进标题栏区域、红绿灯落在侧边栏里（原生 Finder 同形态）。
    /// <26 有系统真标题栏占位，保持原样。部署目标 15.0，必须走可用性分支。
    @ViewBuilder
    func sidebarTopExtend() -> some View {
        if #available(macOS 26.0, *) {
            self.ignoresSafeArea(.container, edges: .top)
        } else {
            self
        }
    }

    /// 玻璃皮肤侧边栏板（2026-12-16 C39 定稿 + 共存定稿）：玻璃皮肤开 + macOS 26 =
    /// 整列 Liquid Glass 玻璃板（红绿灯区、logo、导航全在玻璃里，原型同款）。
    /// 有侧边栏专属图时也挂——挂载顺序见 SkyCCApp.sidebar（图垫底、玻璃糊图）。
    /// 其余状态裸透公共背景层。
    @ViewBuilder
    func sidebarGlassPanel() -> some View {
        if #available(macOS 26.0, *) {
            self.modifier(SidebarGlassPanelModifier())
        } else {
            self
        }
    }

    /// 侧边栏折叠按钮移除只在 <26 保留（2026-12-14）：26 上页头改 safeAreaBar
    /// 自绘、窗口无 NSToolbar，无按钮可移；toolbar(removing:) 在无 toolbar 的窗口上
    /// 可能凭空实例化空 toolbar 产生 toolbar 安全区，干扰侧边栏上探。
    @ViewBuilder
    func legacySidebarToggleRemoval() -> some View {
        if #available(macOS 26.0, *) {
            self
        } else {
            self.toolbar(removing: .sidebarToggle)
        }
    }
}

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
struct GlassCardSurface<S: Shape>: ViewModifier {
    var shape: S
    var tint: Color = SkyCCMTheme.accent
    @ObservedObject private var skin = SkinCenter.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), skin.isGlassActive {
            content.glassEffect(.clear, in: shape)
        } else {
            // 半透明卡片底（2026-12-18 性能优化）：保留单层半透底 + 轻描边，
            // 去掉多层渐变叠加与大面积阴影——每秒刷新时重绘成本明显降低，
            // 且恢复原本对页面背景图/底色的半透明透视。
            let isDark = colorScheme == .dark
            // 与侧边栏同一套透明逻辑（2026-12-18）：不再用接近实色的
            // controlBackgroundColor，只用很轻的 skin.bgColor 覆盖在页面底层上，
            // 自定义背景图/默认模糊半透底都能像侧栏一样透出来。
            content
                .background(
                    shape.fill(
                        skin.bgColor.opacity(isDark ? 0.22 : 0.26)
                    )
                )
                .overlay(
                    shape.stroke(
                        Color.white.opacity(isDark ? 0.14 : 0.66),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                )
        }
    }
}

/// 玻璃皮肤侧边栏板（C39）：玻璃皮肤开 + macOS 26 = 整列全高玻璃板。
/// 2026-12-16 共存定稿：有侧边栏专属图时也挂玻璃——挂载顺序在 sidebarBackground()
/// **之前**（见 SkyCCApp.sidebar），专属图垫在最底、玻璃居中、内容在最上，
/// 玻璃糊的就是那张图。挂在侧边栏 VStack 上（sidebarGlassPanel() 封装见 View 扩展）。
struct SidebarGlassPanelModifier: ViewModifier {
    @ObservedObject private var skin = SkinCenter.shared

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), skin.isGlassActive {
            content.glassEffect(.clear, in: Rectangle())
        } else {
            content
        }
    }
}

/// macOS 26 上 NavigationSplitView 会给侧边栏自动套一层系统 Liquid Glass 容器
/// （NSContainerConcentricGlassEffectView）和 NSBlurryAlleywayView 背板，既挡住
/// 页面背景图又很吃 GPU。这里只清掉**系统壳**，不影响应用自己的玻璃皮肤开关：
///   · 隐藏 NSBlurryAlleywayView（系统背板）
///   · 把系统侧栏玻璃容器改成 .clear 且取消染色
struct SidebarSystemChromeClearer: NSViewRepresentable {
    func makeNSView(context: Context) -> ProbeView {
        let v = ProbeView()
        return v
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.scheduleApply()
    }

    final class ProbeView: NSView {
        private var applyWork: DispatchWorkItem?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleApply()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleApply()
        }

        func scheduleApply() {
            applyWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.applyNow() }
            applyWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }

        private func applyNow() {
            guard let root = window?.contentView else { return }
            func walk(_ v: NSView) {
                let name = String(describing: type(of: v))
                if name == "NSBlurryAlleywayView" {
                    v.isHidden = true
                }
                if #available(macOS 26.0, *), name == "NSContainerConcentricGlassEffectView",
                   let g = v as? NSGlassEffectView {
                    g.style = .clear
                    g.tintColor = .clear
                }
                for sub in v.subviews { walk(sub) }
            }
            walk(root)
        }
    }
}

extension View {
    /// 去掉 macOS 26 系统自动加在侧栏上的附加玻璃/背板（不触碰应用自己的玻璃模式）。
    func sidebarClearSystemChrome() -> some View {
        background(SidebarSystemChromeClearer().allowsHitTesting(false))
    }
}

/// 卡片标题左侧的小图标（自动按标题关键词匹配；未识别的标题只保留渐变竖条）。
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
    var contentPadding: CGFloat = 18
    @ViewBuilder var content: Content

    init(title: String? = nil,
         icon: String? = nil,
         tint: Color = SkyCCMTheme.accent,
         contentPadding: CGFloat = 18,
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
        VStack(alignment: .leading, spacing: 13) {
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
                        .frame(width: 28, height: 28)
                    } else {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(SkyCCMTheme.accentGradient)
                            .frame(width: 3, height: 16)
                    }
                    Text(styledLabel(t))
                        .font(.system(size: 14.5, weight: .semibold))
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: cardTint))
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
struct PageHeader<Trailing: View>: View {
    var title: String
    var sub: String
    var trailing: Trailing

    init(title: String, sub: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.sub = sub
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text(sub).font(.system(size: 11.5)).foregroundStyle(Theme.dim2)
            }
            Spacer()
            trailing
        }
        .padding(.bottom, 6)
    }
}

// MARK: - 页头 → 系统真标题栏（2026-12-14 用户定案）
//
// 演进史：B 方案把自定义视图塞 NSToolbar ToolbarItem —— macOS 26 给每个
// ToolbarItem 套玻璃胶囊底、行高装不下 21pt+副标题（8 页截图实测否决）；
// 改 safeAreaInset 自绘 —— 离窗口顶太远、看着像「钉死的 PageHeader」；
// 再负 padding 上拉 —— 用户否决「假标题栏」。
//
// 终案（2026-12-14 原型定稿，参数经用户逐轮校准）：页头走系统工具栏三件套——
//   · 标题栈 ToolbarItem(.navigation)：20pt semibold + 11pt 副标题，
//     左 18 / 上 8（2026-12-14 二次校准：16pt 用户嫌小，从旧版 21pt 回调到 20pt）；
//     .sharedBackgroundVisibility(.hidden) 让非交互标题项不上玻璃（WWDC25 规范）——
//     没有胶囊底、没有裁切；
//   · ToolbarSpacer(.flexible)（macOS 26 新 API）把 trailing 推到最右；
//   · trailing 挂 ToolbarItem(.primaryAction)，同样关共享玻璃底
//    （app 的 trailing 全是自绘样式：LiveBadge / 状态胶囊 / 徽标 / 按钮），
//     右内边距 30 与卡片右缘对齐（原型 6/18/20/21/24/36 轮实测，30 定稿）。
// 窗口侧：titlebarAppearsTransparent = false + toolbarStyle = .unified +
// titleVisibility = .hidden（见 GlassWindowStyle），内容滚过标题栏被虚化。
extension View {
    /// 页头：参数与旧 PageHeader 一致（title / sub / trailing），
    /// 各页在 ScrollView 上挂一个，8 个页面调用点零改动。
    @ViewBuilder
    func pageToolbarHeader<Trailing: View>(title: String, sub: String, icon: String = "sparkles",
                                           @ViewBuilder trailing: () -> Trailing) -> some View {
        let trailingView = trailing()
        // SkyMS 标准页头：44×44 渐变图标块 + 22pt bold 标题 + 11.5pt 副标题。
        let titleStack = HStack(alignment: .center, spacing: 13) {
            SkyCCMPageHeaderIcon(icon: icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        if #available(macOS 26.0, *) {
            let trailingStyled = trailingView
                .fixedSize(horizontal: true, vertical: false)
            let bar = HStack(alignment: .center, spacing: 12) {
                titleStack
                Spacer(minLength: 12)
                trailingStyled
            }
            .padding(.leading, 22)
            .padding(.trailing, 30)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .center)
            self
                .safeAreaBar(edge: .top) { bar }
                .ignoresSafeArea(.container, edges: .top)
        } else {
            let trailingStyled = trailingView
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 30)
            toolbar {
                ToolbarItem(placement: .navigation) { titleStack.padding(.top, 8) }
                ToolbarItem(placement: .primaryAction) { trailingStyled }
            }
        }
    }

    /// 无 trailing 控件的便捷版（驱动组件 / 状态栏显示 / 设置）。
    /// EmptyView 占位：保证窗口始终挂着 NSToolbar（切页时标题栏高度不跳变）。
    func pageToolbarHeader(title: String, sub: String, icon: String = "sparkles") -> some View {
        pageToolbarHeader(title: title, sub: sub, icon: icon) { EmptyView() }
    }
}

// MARK: - kext 门控（2.8.12）
//
// 用户要求：所有「需要 SkyCCEC.kext 才能调」的项，在没检测到 kext 时必须
// **禁用置灰**，而不是整块消失或显示一行「需要 kext」把控件顶掉。
// 做法：保留原控件（布局不跳），`.disabled(!ok)` 让 SwiftUI 环境里 isEnabled=false，
// 子控件全部不吃点击，再压一层透明度当视觉提示；卡片里另配一行
// `KextRequiredHint()`，把「为什么灰着」和「立即安装」一起说清楚。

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
struct EqualHeightHStack: Layout {
    var spacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        let h = natural.map(\.height).max() ?? 0
        let w = natural.map(\.width).reduce(0, +)
            + spacing * CGFloat(max(subviews.count - 1, 0))
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let h = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        let count = max(subviews.count, 1)
        let cw = (bounds.width - spacing * CGFloat(subviews.count - 1)) / CGFloat(count)
        var x = bounds.minX
        for s in subviews {
            s.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: cw, height: h))
            x += cw + spacing
        }
    }
}

// MARK: - 键盘灯效页左右行布局（2026-11-18）
//
// 左（键盘灯效卡）与右列（海岸灯 + AP 心跳）底边对齐：
//   行高 = 两侧自然高度的较大者；
//   左列提案行高（Card 内部尾部 Spacer 吸收差值，底边对齐）；
//   右列提案高度 unspecified（永远按内容自然高，左列展开灯效列表变高时不跟随）。
//   宽度：右列固定 trailingWidth，左列占余下全部。
//
// 2026-11-18（二次修正）：量高度不能再用 .unspecified 宽度提案 —— 左列的灯效
// 网格是 LazyVGrid(自适应列数)，无宽度提案时按「一列竖排」量出离谱的高值：
// 展开灯效列表后行高被顶到几百 pt，卡片真实内容远没有这么高，Card 底部
// Spacer 把余量全吃掉 → 卡内下方一大片空白（收起时被 frame(maxHeight:34)
// 钳住所以看不出来）。现在统一按两侧实际摆放宽度测量，无状态、无回路。
struct RGBRowLayout: Layout {
    var trailingWidth: CGFloat = 360
    var spacing: CGFloat = 14

    /// 行高：两侧各按自己实际会占用的宽度量自然高，取较大者
    private func rowHeight(_ subviews: Subviews, leftW: CGFloat) -> CGFloat {
        guard subviews.count == 2 else { return 0 }
        let leftH = subviews[0].sizeThatFits(
            ProposedViewSize(width: leftW, height: nil)).height
        let rightH = subviews[1].sizeThatFits(
            ProposedViewSize(width: trailingWidth, height: nil)).height
        return max(leftH, rightH)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let w = proposal.width
            ?? subviews[0].sizeThatFits(.unspecified).width + trailingWidth + spacing
        let leftW = max(0, w - trailingWidth - spacing)
        return CGSize(width: w, height: rowHeight(subviews, leftW: leftW))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let leftW = bounds.width - trailingWidth - spacing
        let h = rowHeight(subviews, leftW: leftW)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY),
                          proposal: ProposedViewSize(width: leftW, height: h))
        subviews[1].place(at: CGPoint(x: bounds.maxX - trailingWidth, y: bounds.minY),
                          proposal: ProposedViewSize(width: trailingWidth, height: nil))
    }
}
