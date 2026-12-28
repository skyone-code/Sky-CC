//
//  PageScrollView.swift
//  Sky CC
//
//  主页面统一滚动容器。
//
//  macOS 26 的 SwiftUI ScrollView 在滚动条出现/消失时，原生会直接跳宽度，
//  且在页签切换/内容展开时不一定立即更新，导致卡片边距生硬跳变或贴住滚动条。
//  这里保持 ScrollView 本身作为根视图（不套 GeometryReader，避免破坏
//  pageToolbarHeader 的 safeAreaBar 与原生滚动条），由自定义 Layout 固定
//  视口宽度，并只控制内容的可视宽度：
//    - 正常内容根宽度仍由 ScrollView 原生布局决定，滚动条槽位不影响滚动区域；
//    - 内容可视宽度 = 视口宽 - 当前槽位（有滚动条 17pt，无滚动条 0），
//      卡片始终以滚动条或窗口边框为基准保持原设计边距；
//    - 用 AnimatableModifier 逐帧插值槽位，确保切换/展开/拉伸时是平滑伸缩；
//    - 首帧布局先交给系统原生处理，稳定后再接管，避免启动闪动。
//  侧边栏与横向滚动页不走这套逻辑。
//

import SwiftUI
import AppKit

private final class PageMetrics {
    var viewportWidth: CGFloat = 0
    var containerHeight: CGFloat = 0
    var contentHeight: CGFloat = 0
}

/// 内容可视宽度容器：自身尺寸仍取 ScrollView 的原生提议宽度，只有子内容按
/// 目标可视宽度摆放。这样滚动条出现/消失时不会反过来改变滚动容器宽度，
/// 动画过程中内容短暂超出原生宽度时也能自然绘制到滚动条下方。
private struct PageGutterLayout: Layout {
    let visualWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let width = visualWidth > 1 ? visualWidth : (proposal.width ?? 0)
        let height = subview.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let width = visualWidth > 1 ? visualWidth : bounds.width
        subview.place(at: bounds.origin,
                      anchor: .topLeading,
                      proposal: ProposedViewSize(width: width, height: nil))
    }
}

private struct PageGutterBoard<Content: View>: View {
    let visualWidth: CGFloat
    let content: Content
    var body: some View {
        PageGutterLayout(visualWidth: visualWidth) { content }
    }
}

/// 逐帧插值槽位：ScrollView 内部普通 padding/frame 在 withAnimation 下可能
/// 被原生布局吞掉动画，这里显式实现 Animatable 保证中间帧可见。
private struct PageGutterAdjust: AnimatableModifier {
    var gutter: CGFloat
    var viewport: CGFloat
    var active: Bool

    var animatableData: CGFloat {
        get { gutter }
        set { gutter = newValue }
    }

    func body(content: Content) -> some View {
        PageGutterBoard(visualWidth: active && viewport > 1 ? viewport - gutter : 0,
                        content: content)
    }
}

/// 主页面 ScrollView：保留原生滚动条与页头滚动边缘模糊；滚动条出现/消失时
/// 自动调整内容宽度，缩伸带缓动；侧边栏不走这套逻辑。
struct PageScrollView<Content: View>: View {
    var axes: Axis.Set
    private let content: Content
    private let controlsWidth: Bool
    @State private var metrics = PageMetrics()
    @State private var didCaptureInitial = false
    @State private var pendingInitialCapture = false
    @State private var viewportWidth: CGFloat = 0
    @State private var reservedTrailing: CGFloat = 0
    @Environment(\.skyccSidebarCollapsed) private var sidebarCollapsed

    init(_ axes: Axis.Set = .vertical,
         compensateScrollbar: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.content = content()
        self.controlsWidth = compensateScrollbar
            && axes.contains(.vertical)
            && !axes.contains(.horizontal)
    }

    private var scrollbarSlot: CGFloat {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
    }

    @ViewBuilder
    var body: some View {
        Group {
            if controlsWidth {
                ScrollView(axes) {
                    content
                        .background(GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    metrics.contentHeight = geo.size.height
                                    evaluate()
                                }
                                .onChange(of: geo.size.height) { _, height in
                                    metrics.contentHeight = height
                                    evaluate()
                                }
                        })
                        .modifier(PageGutterAdjust(gutter: reservedTrailing,
                                                   viewport: viewportWidth,
                                                   active: didCaptureInitial))
                }
                .onScrollGeometryChange(for: CGSize.self) { geo in
                    geo.containerSize
                } action: { _, size in
                    if abs(metrics.viewportWidth - size.width) > 0.5 {
                        metrics.viewportWidth = size.width
                        viewportWidth = size.width
                    }
                    if abs(metrics.containerHeight - size.height) > 0.5 {
                        metrics.containerHeight = size.height
                    }
                    evaluate()
                }
            } else {
                ScrollView(axes) { content }
            }
        }
        // 原生侧栏收起时左侧让出 64pt 伪侧栏；页头仍由外层修饰器铺满整列。
        .padding(.leading, sidebarCollapsed ? 64 : 0)
        // 主页面内容让位跟随原生侧栏的 0.16s 动画节奏，避免硬跳。
        .animation(.easeInOut(duration: 0.16), value: sidebarCollapsed)
    }

    private func evaluate() {
        let width = metrics.viewportWidth
        let container = metrics.containerHeight
        let height = metrics.contentHeight
        guard width > 1, container > 1, height > 1 else { return }

        // 首帧布局内容会从无到有多次变化（含懒加载首屏），等稳定后再接管宽度；
        // 初始就有滚动条的页面直接对齐系统原生槽位，不额外双重缩进。
        if !didCaptureInitial {
            if !pendingInitialCapture {
                pendingInitialCapture = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    guard !didCaptureInitial else { return }
                    guard metrics.viewportWidth > 1,
                          metrics.containerHeight > 1,
                          metrics.contentHeight > 1 else {
                        pendingInitialCapture = false
                        DispatchQueue.main.async { evaluate() }
                        return
                    }
                    didCaptureInitial = true
                    let overflows = metrics.contentHeight > metrics.containerHeight + 0.5
                    reservedTrailing = overflows ? scrollbarSlot : 0
                }
            }
            return
        }

        let overflows = height > container + 0.5
        let target: CGFloat = overflows ? scrollbarSlot : 0
        if abs(reservedTrailing - target) > 0.5 {
            withAnimation(.easeInOut(duration: 0.18)) {
                reservedTrailing = target
            }
        }
    }
}