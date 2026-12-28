//
//  PageHeader.swift
//  Sky CC
//
//  页头组件 + 页头搬进系统真标题栏（2026-12-18 从 Theme.swift 原样搬出）
//

import SwiftUI
import AppKit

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

// MARK: - 侧栏收起态环境值

/// 原生侧边栏收起、左侧显示 64pt 伪侧栏时为 true。
/// 页头用它避让红绿灯/原生侧栏开关与伪侧栏，页面滚动容器用它预留左侧栏宽。
private struct SkyCCSidebarCollapsedKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var skyccSidebarCollapsed: Bool {
        get { self[SkyCCSidebarCollapsedKey.self] }
        set { self[SkyCCSidebarCollapsedKey.self] = newValue }
    }
}

/// macOS 26 自绘页头条：读取侧栏收起环境值，左侧避让宽度与 SkyVF 对齐。
private struct PageHeaderSafeBar<Trailing: View>: View {
    let title: String
    let sub: String
    let icon: String
    let trailing: Trailing
    @Environment(\.skyccSidebarCollapsed) private var sidebarCollapsed

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 13) {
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
            Spacer(minLength: 12)
            trailing.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, sidebarCollapsed ? 158 : 22)
        .padding(.trailing, 30)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .center)
        .animation(.easeInOut(duration: 0.16), value: sidebarCollapsed)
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
            self
                .safeAreaBar(edge: .top) {
                    PageHeaderSafeBar(title: title, sub: sub, icon: icon, trailing: trailingView)
                }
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
