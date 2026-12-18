//
//  Layout.swift
//  Sky CC
//
//  自定义 Layout（2026-12-18 从 Theme.swift 原样搬出）
//  EqualHeightHStack：行内等高；RGBRowLayout：灯光页左右分栏
//

import SwiftUI
import AppKit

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
    /// 2026-12-18：原来右列写死 340pt，窗口拉宽后右列不变、左右卡宽越差越大；
    /// 改成按比例分配（默认左右等宽），卡片宽度随页面宽度自适应。
    var trailingFraction: CGFloat = 0.5
    var spacing: CGFloat = 10
    /// 2026-12-19 用户反馈：收起态左右两列底边要对齐（取两列较大高度同时提给两列），
    /// 展开灯效列表时则各列保持自然高度，避免把右列（海岸灯 / AP 心跳）一起撑高。
    var alignBottoms: Bool = true

    private func widths(for total: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let usable = max(0, total - spacing)
        let right = usable * trailingFraction
        return (usable - right, right)
    }

    private func rowHeight(_ subviews: Subviews, leftW: CGFloat, rightW: CGFloat) -> CGFloat {
        guard subviews.count == 2 else { return 0 }
        let leftH = subviews[0].sizeThatFits(
            ProposedViewSize(width: leftW, height: nil)).height
        let rightH = subviews[1].sizeThatFits(
            ProposedViewSize(width: rightW, height: nil)).height
        return max(leftH, rightH)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let natural = subviews[0].sizeThatFits(.unspecified).width
            + spacing
            + subviews[1].sizeThatFits(.unspecified).width
        let w = proposal.width ?? natural
        let split = widths(for: w)
        return CGSize(width: w, height: rowHeight(subviews, leftW: split.left, rightW: split.right))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let split = widths(for: bounds.width)
        // 2026-12-19：收起态两列取公共最大高度（底边对齐）；展开态各列只拿自己的
        // 自然高度，左列变高不再把右列卡片一起撑开。
        let leftH = subviews[0].sizeThatFits(
            ProposedViewSize(width: split.left, height: nil)).height
        let rightH = subviews[1].sizeThatFits(
            ProposedViewSize(width: split.right, height: nil)).height
        let hL = alignBottoms ? max(leftH, rightH) : leftH
        let hR = alignBottoms ? max(leftH, rightH) : rightH
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY),
                          proposal: ProposedViewSize(width: split.left, height: hL))
        subviews[1].place(at: CGPoint(x: bounds.maxX - split.right, y: bounds.minY),
                          proposal: ProposedViewSize(width: split.right, height: hR))
    }
}
