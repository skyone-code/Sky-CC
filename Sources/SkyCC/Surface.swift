//
//  Surface.swift
//  Sky CC
//
//  玻璃 / 背景 / 材质外观层（2026-12-18 从 Theme.swift 原样搬出，无逻辑改动）
//  BackdropBlur · PageBackground · GlassWindowStyle · 玻璃底座 · 侧栏薄膜 · 卡片玻璃面
//

import SwiftUI
import AppKit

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
/// 卡片与侧边栏共用的半透底色 / 柔光参数：
/// · 深色模式柔光用黑色压暗（白色会抬底吃文字对比度），浅色模式仍用白色；
/// · 自定义背景图时适当加深，但不过度压黑，保留背景图可读的透影。

enum SurfaceFilmTone {
    // 2026-12-18 最终定案：自定义背景与默认背景共用同一套参数，不再按 hasImage 分支；
    // 侧栏与卡片也复用同一组数值（预览壳纯色底采样已对齐到完全同像素）。
    static func baseOpacity(isDark: Bool, hasImage: Bool = false) -> Double {
        isDark ? 0.38 : 0.66
    }
    static func glowOpacity(isDark: Bool, hasImage: Bool = false) -> Double {
        isDark ? 0.06 : 0.16
    }
    static func cardBaseOpacity(isDark: Bool, hasImage: Bool = false) -> Double {
        baseOpacity(isDark: isDark)
    }
    static func cardGlowOpacity(isDark: Bool, hasImage: Bool = false) -> Double {
        glowOpacity(isDark: isDark)
    }
    /// 2026-12-18 用户要求：不再用定时器反复清侧栏 CABackdropLayer（有性能开销），
    /// 侧栏保留 macOS 26 系统底板；卡片底板加一层同色提亮，与侧栏亮度对齐。
    static func cardLiftOpacity(isDark: Bool) -> Double {
        isDark ? 0.065 : 0.04
    }
}

struct SidebarBackgroundModifier: ViewModifier {
    @EnvironmentObject private var skin: SkinCenter
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let hasImage = skin.isCustomImage || skin.sidebarImage != nil
        content.background {
            ZStack {
                if let img = skin.sidebarImage {
                    GeometryReader { geo in
                        Image(nsImage: skin.isGlassActive ? img : BackdropBlur.lowBlur(img, radius: 4))
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    // 与页面背景同一层的蒙色，避免专属图比公共背景亮一档
                    skin.bgColor.opacity(isDark ? 0.72 : 0.52)
                }
                // 与卡片同一套半透底色 + 柔光（深色黑柔光 / 浅色白柔光）
                skin.bgColor.opacity(SurfaceFilmTone.baseOpacity(isDark: isDark, hasImage: hasImage))
                (isDark ? Color.black : Color.white)
                    .opacity(SurfaceFilmTone.glowOpacity(isDark: isDark, hasImage: hasImage))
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
            let hasImage = skin.isCustomImage || skin.sidebarImage != nil
            // 2026-12-18 用户定案：卡片沿用自绘侧栏的圆角模糊面板样式——
            // 很淡的本色 + 白色柔光 + 细描边；底下的页面背景走 4pt 预模糊。
            // 自定义背景图时底色明显更花，卡片本体必须加深，否则文字对比度被图吃掉；
            // 素色默认底仍保持轻薄半透。
            content
                .background {
                    ZStack {
                        shape.fill(skin.bgColor.opacity(
                            SurfaceFilmTone.cardBaseOpacity(isDark: isDark, hasImage: hasImage)
                        ))
                        // 深色模式用黑色柔光压暗底面而不是铺白（白蒙层会抬亮底、吃掉文字对比度）；
                        // 浅色模式继续用白色柔光。
                        shape.fill((isDark ? Color.black : Color.white).opacity(
                            SurfaceFilmTone.cardGlowOpacity(isDark: isDark, hasImage: hasImage)
                        ))
                        // 2026-12-18：与侧栏系统底板亮度对齐的统一提亮层（同一个 Shape 内，
                        // 无额外阴影/模糊，性能开销极低）。
                        shape.fill(Color.white.opacity(
                            SurfaceFilmTone.cardLiftOpacity(isDark: isDark)
                        ))
                    }
                }
                .overlay(
                    shape.stroke(
                        Color.white.opacity(isDark ? 0.20 : 0.68),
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
        private var applyGeneration = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleApply()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleApply()
        }

        func scheduleApply() {
            // 不能按固定时间跳过：SwiftUI 布局更新或系统重建玻璃层可能发生在
            // 上一轮清理后 0.5 秒内，跳掉就会漏清新的 NSBlurryAlleywayView /
            // NSContainerConcentricGlassEffectView。
            //
            // 这里按调用代际去抖：连续 updateNSView 只让最后一代生效，最终在布局
            // 稳定后的 0.08s 清一次，再在 0.45s 补一次（系统可能在上层布局完成后
            // 重建玻璃层），不会重复遍历早期中间态，也不会漏掉最新一层。
            applyGeneration &+= 1
            let gen = applyGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, self.applyGeneration == gen else { return }
                self.applyNow()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, self.applyGeneration == gen else { return }
                self.applyNow()
            }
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
                    // 只保留一次性的去玻璃/去染色：不再反复扫描销毁 CABackdropLayer，
                    // 侧栏天然亮度由卡片底板统一提亮参数对齐（见 SurfaceFilmTone.cardLiftOpacity）。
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
