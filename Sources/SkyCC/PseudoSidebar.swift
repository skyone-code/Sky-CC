//
//  PseudoSidebar.swift
//  Sky CC
//
//  原生侧边栏收起后的 64pt 伪侧栏（对齐 SkyVF 方案）：
//  静止只显示裸图标；悬停时向右展开毛玻璃胶囊显示图标 + 文字；
//  胶囊是固定尺寸覆盖层，不参与列宽布局，也不抢滚动/点击。
//

import SwiftUI
import AppKit

struct SkyCCPseudoSidebarView: View {
    let selection: RootView.Page
    let onRoute: (RootView.Page) -> Void

    /// macOS 26 页头是 safeAreaBar 自绘条（高 68pt），伪侧栏从内容区顶部开始；
    /// <26 页头仍在系统工具栏里，内容天然从标题栏下方开始。
    static var topBarClearance: CGFloat {
        if #available(macOS 26.0, *) { return 68 }
        return 0
    }

    var body: some View {
        VStack(spacing: 0) {
            brandTile
                .padding(.top, 10)
                .padding(.bottom, 8)

            VStack(spacing: 10) {
                ForEach(RootView.Page.groups, id: \.self) { group in
                    groupItems(group)
                }
            }

            Spacer(minLength: 0)

            PseudoSidebarStatusItem()
                .padding(.bottom, 10)
        }
        .frame(width: 64)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func groupItems(_ group: String) -> some View {
        let items = RootView.Page.inGroup(group)
        if !items.isEmpty {
            VStack(spacing: 2) {
                ForEach(items) { page in
                    PseudoSidebarButton(
                        page: page,
                        selected: page == selection
                    ) {
                        onRoute(page)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var brandTile: some View {
        PseudoSidebarHoverItem(title: "Sky CC", selected: false) {
            if let icon = NSApplication.shared.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(SkyCCMTheme.tileGradient)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "laptopcomputer")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    )
            }
        }
    }
}

private struct PseudoSidebarButton: View {
    let page: RootView.Page
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PseudoSidebarHoverItem(title: page.title, selected: selected) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: page.icon)
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? SkyCCMTheme.accent : Theme.txt.opacity(0.68))
                        .frame(width: 32, height: 32)
                    if page == .drivers || UpdateBadgeKind(page) != nil {
                        PseudoSidebarBadge(page: page)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .help(page.subtitle)
        .accessibilityLabel(Text(page.title))
        .accessibilityHint(Text(page.subtitle))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 收起态小徽标：驱动在装/更新时优先进度圈，否则有更新时显示琥珀点。
private struct PseudoSidebarBadge: View {
    let page: RootView.Page
    @ObservedObject private var updates = UpdateBadgeCenter.shared
    @ObservedObject private var installs = DriverInstallCenter.shared

    private var driverKinds: [DriverInstallCenter.Kind] {
        guard page == .drivers else { return [] }
        return [.nvidia, .network, .userland, .llama, .pytorch]
    }

    private var driverBusy: Bool {
        driverKinds.contains { installs.slot($0).phase.isBusy }
    }

    var body: some View {
        Group {
            if driverBusy {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.5)
                    .offset(x: 5, y: -3)
            } else if let kind = UpdateBadgeKind(page), updates.hasUpdate(kind) {
                Circle()
                    .fill(Theme.amber)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
                    .offset(x: 3, y: -2)
            }
        }
    }
}

/// 底部核心服务状态：静止只显示状态点，悬停展开文字。
private struct PseudoSidebarStatusItem: View {
    @ObservedObject private var conn = ConnectionFlag.shared

    private var color: Color { conn.connected ? Theme.green : Theme.red }
    private var title: String { conn.connected ? "核心服务 运行正常" : "核心服务 连接中断" }

    var body: some View {
        PseudoSidebarHoverItem(title: title, selected: false) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.65), radius: 3)
                .frame(width: 32, height: 32)
        }
        .help(conn.connected ? "SkyCC 后台服务已连接" : "SkyCC 后台服务未连接")
        .accessibilityLabel(title)
    }
}

/// 静止占 32×36 图标位；悬停展开毛玻璃胶囊，固定内容尺寸，不挤占布局。
private struct PseudoSidebarHoverItem<Icon: View>: View {
    let title: String
    let selected: Bool
    let icon: Icon
    @State private var hovering = false

    init(title: String, selected: Bool, @ViewBuilder icon: () -> Icon) {
        self.title = title
        self.selected = selected
        self.icon = icon()
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
                .frame(width: 32, height: 36)

            icon
                .frame(width: 32, height: 32)
                .allowsHitTesting(false)

            HStack(spacing: 7) {
                icon
                    .frame(width: 32, height: 32)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.trailing, 12)
            .frame(height: 34)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Theme.panel.opacity(0.55))
                    )
            }
            .overlay(
                Capsule(style: .continuous)
                    .fill(selected ? SkyCCMTheme.accent.opacity(0.12) : Color.clear)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        selected ? SkyCCMTheme.accent.opacity(0.34) : Color.primary.opacity(0.14),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
            .fixedSize(horizontal: true, vertical: false)
            .opacity(hovering ? 1 : 0)
            .offset(x: hovering ? 0 : -8)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.16), value: hovering)
        }
        .frame(width: 32, height: 36, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { h in hovering = h }
        .accessibilityLabel(title)
    }
}
