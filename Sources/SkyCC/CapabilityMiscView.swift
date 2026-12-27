import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

/// 设置页：外观与通用 / 版本 / 皮肤 / 系统调整 / 系统与启动参数
/// （2026-11-16 用户要求：卡片顺序调整为 外观+版本 → 皮肤 → 系统调整 → 系统与启动参数；
///   「菜单栏监控图标」整卡迁出本页 → 新侧边栏页「状态栏显示」（监测组，性能下面，
///   见 MenuBarStatusView.swift）。）
/// （2026-11-14 用户要求：
///   ① 删「后台服务」整卡；② 外观与通用挪到原后台服务的位置（左上）；
///   ③ 外观与通用里的「显卡路由」段迁入「系统调整」卡；
///   ④ 「系统与启动参数」从概览页迁来本页最下方。）
/// （2026-11-17 用户要求：「显卡路由」段从「系统调整」卡拆出，
///   独立成卡放到「设备控制」页、散热模式上方 —— 本页不再含显卡内容。）
struct MiscView: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store
    // 皮肤（2026-11-15）：页面背景更换（预设配色 / 自定义图片）
    @EnvironmentObject private var skin: SkinCenter
    @Environment(\.hideCardSubs) private var hideCardSubs
    // 开机自启（SMAppService，替代旧「Sky CC开机启动.app」独立 toggle）
    @State private var launchAtLogin = false
    @State private var launchNote: String?
    // 外观（v2.4.3：浅色 / 深色 / 随系统，UserDefaults 持久化）
    @State private var appearance: AppAppearance = AppAppearance.current
    // 自身检查更新（2026-11-15）：逻辑抽到 AppUpdater 全局单例（启动期要静默检查，
    // 那时设置页可能没打开，状态/弹窗都不能挂这里）。本视图只放触发按钮 + 展示状态。
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var trialCenter = TrialCenterStore.shared

    var body: some View {
        PageScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 两列布局，左右两列总高度对齐（EqualHeightHStack）：
                //   第一列：版本、外观与通用
                //   第二列：系统与启动参数、系统控制、自定义背景
                EqualHeightHStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 10) {
                        aboutCard
                            .fixedSize(horizontal: false, vertical: true)
                        generalCard
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        BootArgsCard()
                            .fixedSize(horizontal: false, vertical: true)
                        SystemTweakSection()
                            .fixedSize(horizontal: false, vertical: true)
                        customBgCard
                    }
                }
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "设置", sub: "外观与通用 · 系统控制 · 自定义背景 · 系统与启动参数", icon: "gearshape") {
            HStack(spacing: 8) {
                if trialCenter.unlocked {
                    Button {
                        trialCenter.openTrial()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("尝鲜体验")
                        }
                    }
                    .buttonStyle(SkyMSLookSecondaryButtonStyle())
                    .help("打开尝鲜体验")
                }
                Button(updater.checkingUpdate ? "检查中…" : "检查更新") {
                    updater.check(silent: false)
                }
                .buttonStyle(SkyMSLookPrimaryButtonStyle())
                .disabled(updater.checkingUpdate || updater.updatePhase != .idle)
            }
        }

        .toastOverlay()
        // 检查/下载/安装的 sheet 与两个 alert 都挂在根视图（SkyCCApp），
        // 启动期静默检查发现更新时设置页可能根本没打开
        .task {
            refreshLaunchState()
        }
    }

    /// 皮肤背景选图（2026-11-15）：本地选一张，拷贝进 App 支持目录持久化，整页立即生效
    private func pickSkinImage() {
        let panel = NSOpenPanel()
        panel.title = "选择背景图片"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if skin.setCustomImage(from: url) {
            ToastCenter.shared.show("背景图片已应用")
        } else {
            ToastCenter.shared.show("图片加载失败，请换一张试试")
        }
    }

    /// 侧边栏背景选图（2026-11-15）：不选时侧边栏跟随页面公共背景层
    private func pickSidebarImage() {
        let panel = NSOpenPanel()
        panel.title = "选择侧边栏背景图片"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if skin.setSidebarImage(from: url) {
            ToastCenter.shared.show("侧边栏背景已应用")
        } else {
            ToastCenter.shared.show("图片加载失败，请换一张试试")
        }
    }

    // MARK: - 版本信息（2026-10-19：版本号搬进系统页，方便核对装的是哪一版）
    // 2026-11-18（用户定稿）：横版 lockup + 右侧上下摆「版本 Build」/「检查更新」；
    // 「控制台版本」行与底部 GPL 小字去掉。AppVersion 已提到文件作用域（SkyCCApp.swift）
    private static var logoComboHorizontal: NSImage? {
        // 2026-12-27：版本卡 logo 行按实际预览收紧到 72pt 高（logo 54pt），
        // 让右列「自定义背景」卡片底部刚好贴合内容，不再多出一段空白。
        BrandAssets.prescaled("LogoComboHorizontal", targetPixelHeight: 108)
    }

    private func aboutInfoTile(label: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 9) {
            IconGlyph(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 10)).foregroundStyle(Theme.dim2)
                Text(value).font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .tileShell()
    }

    private func aboutMetaBlock(label: String, value: String, valueColor: Color = Theme.txt) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.dim2)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(valueColor)
        }
        .multilineTextAlignment(.trailing)
    }

    private var aboutCard: some View {
        Card(title: "版本", icon: "app.badge", tint: Theme.blue, contentPadding: 12, trailing: {
            StatusPill(text: "Build \(AppVersion.build)", color: Theme.dim2)
        }) {
            VStack(spacing: 10) {
                // 头部：logo 左对齐，右侧放开源许可与项目仓库（版本号信息由卡片右上角 Build 胶囊承担）
                HStack(alignment: .center, spacing: 12) {
                    if let logo = Self.logoComboHorizontal {
                        Image(nsImage: logo)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(height: 54)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 6) {
                        aboutMetaBlock(label: "开源许可", value: "GPL-2.0")
                        Link(destination: URL(string: "https://github.com/skyone-code/Sky-CC")!) {
                            aboutMetaBlock(label: "项目仓库", value: "Sky-CC", valueColor: Theme.blue)
                        }
                        .buttonStyle(.plain)
                        .help("打开 GitHub 项目仓库")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity)
                .skyMSInnerPanel(radius: Tile.panelRadius)

                aboutInfoTile(label: "硬件后端", value: "SkyCC/1.0 · \(AppVersion.backend)",
                              icon: "shippingbox.fill", tint: Theme.blue)
                aboutInfoTile(label: "机型", value: RealModel.displayName(overview: store.overview),
                              icon: "laptopcomputer", tint: Theme.purple)
            }
        }
    }

    // MARK: - 菜单栏监控图标卡已于 2026-11-16 迁出到 MenuBarStatusView.swift

    // MARK: - 自定义背景卡（2026-11-18 用户要求：皮肤卡拆分后剩余的图片两项独立成卡）
    // 2026-11-15 第三轮：图片行加框（panel2 底圆角，样式同核心温度块）
    private var customBgCard: some View {
        Card(title: "自定义背景", icon: "photo.on.rectangle.angled", tint: Theme.cyan,
             contentPadding: 12, trailing: {
            Chip(text: (skin.isCustomImage || skin.hasSidebarImage) ? "已设置" : "默认背景",
                 color: (skin.isCustomImage || skin.hasSidebarImage) ? Theme.cyan : Theme.dim2)
        }) {
            VStack(alignment: .leading, spacing: 12) {
                skinImageRow(label: "自定义背景",
                             hasImage: skin.isCustomImage,
                             imageName: currentImageName(forKey: SkinCenter.imagePathKey, present: skin.isCustomImage),
                             pick: { pickSkinImage() },
                             clear: { skin.clearCustomImage() })
                skinImageRow(label: "侧边栏背景",
                             hasImage: skin.hasSidebarImage,
                             imageName: currentImageName(forKey: SkinCenter.sidebarImagePathKey, present: skin.hasSidebarImage),
                             pick: { pickSidebarImage() },
                             clear: { skin.clearSidebarImage() })
            }
        }
    }

    /// 读当前已选图片的文件名（present=false 或没记录时返回 nil）
    private func currentImageName(forKey key: String, present: Bool) -> String? {
        guard present, let path = UserDefaults.standard.string(forKey: key) else { return nil }
        return (path as NSString).lastPathComponent
    }

    /// 背景图片 / 侧边栏背景 行：panel2 底 + 11pt 圆角框（样式与性能页核心温度块一致）
    private func skinImageRow(label: String, hasImage: Bool, imageName: String?,
                              pick: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.txt)
            if hasImage, let name = imageName {
                Text("当前：\(name)")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 10)
            Button("选择图片") { pick() }
                .buttonStyle(SkyMSLookSecondaryButtonStyle())
            if hasImage {
                Button("恢复默认") { clear() }
                    .buttonStyle(SkyMSLookSecondaryButtonStyle())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .skyMSInnerPanel(radius: Tile.radius)
    }

    // 2026-10-17：从「Sky CC开机启动.app」（AppleScript toggle + autostart.sh
    // 的 LaunchAgent）迁移到 app 内设置。SMAppService 注册的登录项与
    // 系统设置 → 通用 → 登录项 是同一份数据，只是管理入口挪到了 app 里。
    /// 玻璃效果：按钮收进标题栏右侧（纯图标、无文字），开启态用品牌渐变。
    private var glassHeaderButton: some View {
        Button { skin.setGlassEffect(!skin.glassOn) } label: {
            Image(systemName: skin.glassOn ? "sparkles" : "sparkles")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(skin.glassOn ? Color.white : Color.primary.opacity(0.72))
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(skin.glassOn
                              ? AnyShapeStyle(SkyCCMTheme.accentGradient)
                              : AnyShapeStyle(Color.primary.opacity(0.055)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(skin.glassOn
                                      ? Color.white.opacity(0.28)
                                      : Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .help(skin.glassOn ? "玻璃效果已开启 · 点击关闭" : "玻璃效果已关闭 · 点击开启")
    }

    private func appearanceTile(title: String, icon: String, tint: Color,
                                selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                IconGlyph(icon: icon, tint: tint, size: 28, strength: 0.20, inactive: !selected)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.txt : Theme.dim)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .skyMSInnerPanel(radius: Tile.radius)
            .overlay(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
                .strokeBorder(selected ? tint.opacity(0.55) : .clear, lineWidth: 0.8))
            .contentShape(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var generalCard: some View {
        Card(title: "外观与通用", icon: "slider.horizontal.3", tint: Theme.purple,
             contentPadding: 12, trailing: { glassHeaderButton }) {
            VStack(alignment: .leading, spacing: 12) {
                // 外观（2.7.5 从独立卡并入）。2026-11-14（用户要求）：
                // 顺序改为 随系统/浅色/深色；再改：按钮缩到与「状态栏主图标」
                // 一致（168 宽 small），右对齐，同行左侧加「外观」文字。
                // （不用 allCases —— 枚举声明序是 light/dark/system，那是存储顺序不动）
                VStack(alignment: .leading, spacing: 7) {
                    Text("外观").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.dim2)
                    HStack(spacing: 8) {
                        appearanceTile(title: "随系统", icon: "circle.lefthalf.filled",
                                       tint: Theme.blue, selected: appearance == AppAppearance.system) {
                            appearance = AppAppearance.system
                        }
                        appearanceTile(title: "浅色", icon: "sun.max.fill",
                                       tint: Theme.amber, selected: appearance == AppAppearance.light) {
                            appearance = AppAppearance.light
                        }
                        appearanceTile(title: "深色", icon: "moon.fill",
                                       tint: Theme.purple, selected: appearance == AppAppearance.dark) {
                            appearance = AppAppearance.dark
                        }
                    }
                }
                .onChange(of: appearance) { _, new in
                    new.apply()
                    UserDefaults.standard.set(new.rawValue, forKey: AppAppearance.defaultsKey)
                }

                // 2026-11-18（用户三版定稿）：预设全删，配色 = 色板自选颜色
                //（浅/深外观各记一色，选的是当前外观那一档）+ 玻璃独立开关。
                // 色板管颜色、玻璃管材质，正交可叠加。
                // 2026-12-14（用户要求）：配色行不再上下夹横线——本卡下半的
                // 行间都没有分隔线，夹线反而像被切出来的孤段，整卡一个整体。

                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.blue.opacity(0.16))
                        Image(systemName: "paintpalette.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.blue)
                    }
                    .frame(width: 28, height: 28)
                    Text("配色").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.txt)
                    Spacer(minLength: 8)
                    SkyPalettePicker(color: Binding(
                        get: { skin.pickerColor },
                        set: { skin.setColor($0) }),
                        helpText: "页面底色（浅色/深色外观各记一色）")
                    // 2026-11-18（用户要求）：色板一键回默认（浅/深两档都恢复，玻璃开关不动）
                    Button("恢复默认") { skin.resetColor() }
                        .buttonStyle(SkyMSLookSecondaryButtonStyle())
                        .help("把浅色/深色两档底色都恢复为默认值")
                }
                .padding(8)
                .skyMSInnerPanel(radius: Tile.radius)

                if #available(macOS 13.0, *) {
                    // 2026-11-14（用户要求）：开关右对齐，不再跟在文字后面
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Theme.green.opacity(0.16))
                            Image(systemName: "power")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.green)
                        }
                        .frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开机自动启动").font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.txt)
                            if !hideCardSubs {
                                Text("登录时静默常驻菜单栏").font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                            }
                        }
                        Spacer(minLength: 4)
                        // 2026-11-18 用户反馈：onChange 会在进页刷新时误触发提示，
                        // 所以只在用户拨动开关时 applyAutostart()。
                        Toggle("", isOn: Binding(
                            get: { launchAtLogin },
                            set: { on in launchAtLogin = on; applyAutostart() }
                        ))
                        .toggleStyle(SkyMSLookSwitchStyle())
                        .labelsHidden()
                    }
                    .padding(10)
                    .skyMSInnerPanel(radius: Tile.panelRadius)

                    if let note = launchNote {
                        Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("与系统设置 → 通用 → 登录项 中的「Sky CC」同步。")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                        .cardNote()
                    // 2026-11-23（用户定案）：静默启动恒定生效、不做设置项——
                    // 登录项拉起不弹窗、显式打开照常亮窗，这里只留「开机自动启动」。
                } else {
                    Text("开机自动启动需要 macOS 13 或更高版本。")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }

                // 2026-11-14（用户要求）：显卡路由段从本卡迁入「系统调整」卡尾部。
            }
        }
    }

    @available(macOS 13.0, *)
    private func refreshLaunchState() {
        let mainOn = SMAppService.mainApp.status == .enabled
        launchAtLogin = mainOn
    }

    /// 开机自启只走 mainApp 一条登录项（静默启动已删除，2.8.15）。
    private func applyAutostart() {
        guard #available(macOS 13.0, *) else { return }
        do {
            removeLegacyAutostart()
            let main = SMAppService.mainApp
            if launchAtLogin {
                if main.status != .enabled { try main.register() }
            } else {
                if main.status == .enabled { try main.unregister() }
            }
            launchNote = nil
            ToastCenter.shared.show(launchAtLogin ? "已开启 · 开机自启" : "已关闭 · 开机自启")
        } catch {
            launchNote = "设置失败：\(error.localizedDescription)"
            refreshLaunchState()  // 回滚开关到真实状态
        }
    }

    /// 旧版开机自启的一次性迁移：autostart.sh 写的
    /// ~/Library/LaunchAgents/com.skycc.autostart.plist。
    /// 留着它会和 SMAppService 形成双重自启（登录时打开两个实例）。
    private func removeLegacyAutostart() {
        let plist = NSString(string: "~/Library/LaunchAgents/com.skycc.autostart.plist")
            .expandingTildeInPath
        guard FileManager.default.fileExists(atPath: plist) else { return }
        let label = "com.skycc.autostart"
        _ = try? Process.run(URL(fileURLWithPath: "/bin/launchctl"),
                             arguments: ["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(atPath: plist)
    }
}
