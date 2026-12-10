//
//  ReleaseNotesView.swift
//  更新说明展示（2026-12-10 新增）
//
//  三个更新入口（App 自更新 / NVIDIA 驱动 / 网卡驱动）统一显示 release 的
//  发布说明（body）全文——用户拍板：不解析分类（不分新增/修复/更新）、
//  不另建说明文件，发 release 时写的 body 就是页内说明，直接拉取直接显示。
//
//  这里只做轻量清理：markdown 的 # 标题、**加粗**、[文字](链接)、行内代码
//  反引号在纯文本展示下会露出符号，去掉后按原行结构显示；- / * 列表项
//  换成「· 」保持观感。内容零加工——写什么显示什么。
//

import SwiftUI

enum ReleaseNotes {
    /// release body 轻量清理（去 markdown 符号，保行结构与内容）
    static func clean(_ markdown: String) -> String {
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var out: [String] = []
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            // 标题行：去掉井号
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            // 加粗 / 斜体星号、行内代码反引号
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "`", with: "")
            // [文字](链接) → 文字
            line = line.replacingOccurrences(
                of: "\\[([^\\]]*)\\]\\([^)]*\\)",
                with: "$1",
                options: .regularExpression)
            // 列表项：- / * 开头 → ·
            line = line.replacingOccurrences(
                of: "^[-*] ",
                with: "· ",
                options: .regularExpression)
            out.append(line)
        }
        // 连续空行压成一个（markdown 分段常带双空行，纯文本下太稀）
        var collapsed: [String] = []
        for line in out {
            if line.isEmpty, collapsed.last?.isEmpty == true { continue }
            collapsed.append(line)
        }
        while collapsed.first?.isEmpty == true { collapsed.removeFirst() }
        while collapsed.last?.isEmpty == true { collapsed.removeLast() }
        return collapsed.joined(separator: "\n")
    }
}

/// 更新说明展示块（三处共用同一样式：小字、暗色、可选中、随内容换行）
struct ReleaseNotesBlock: View {
    let markdown: String

    var body: some View {
        let text = ReleaseNotes.clean(markdown)
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.dim)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
    }
}
