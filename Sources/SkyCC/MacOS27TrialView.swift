//
//  MacOS27TrialView.swift
//  SkyCC
//
//  「macOS 27 尝鲜」持久弹窗。
//
//  设计约定（2026-12-27）：
//   · 不占侧边栏标签页；由设置页右上角「尝鲜」入口打开；
//   · 弹窗只允许右上角 × 关闭，点遮罩 / Esc 都不关闭；
//   · 页面结构与「驱动组件」一致：分组卡 + 一行一项 + 版本 / 状态 / 操作；
//   · 列表内容完全由 MacOS27TrialFeed 驱动，后续直接拉远端 JSON 即可；
//     本地不写死条目，只负责渲染与把动作交给安装层。
//

import SwiftUI
import AppKit

// MARK: - 远端列表模型

/// 远端 JSON 与本地兜底共用同一份结构，后续直接解码远端即可。
struct MacOS27TrialFeed: Codable, Equatable {
    var title: String
    var subtitle: String
    var sections: [MacOS27TrialSection]
    var summary: [MacOS27TrialSummary]
    var footerNote: String

    static let localTitle = "尝鲜体验"
    static let localSubtitle = "尝鲜各种新功能 · 提前体验未正式发布的功能"
    static let localSectionTitle = "App 尝鲜"

    static let empty = MacOS27TrialFeed(
        title: localTitle,
        subtitle: localSubtitle,
        sections: [],
        summary: [],
        footerNote: ""
    )

    static let fallback = MacOS27TrialFeed(
        title: localTitle,
        subtitle: localSubtitle,
        sections: [
            MacOS27TrialSection(
                title: localSectionTitle,
                icon: "sparkles",
                items: [
                    MacOS27TrialItem(
                        id: "skyms",
                        title: "SkyMS",
                        detail: "正在读取 Gitee 仓库…",
                        icon: "gearshape.2.fill",
                        tint: .blue,
                        repoURL: "https://gitee.com/skyone021396/SkyMS",
                        iconPath: "packaging/assets/AppIcon.iconset/icon_256x256.png"
                    )
                ]
            )
        ],
        summary: [],
        footerNote: ""
    )
}

struct MacOS27TrialSection: Codable, Equatable, Identifiable {
    var id: String { title }
    var title: String
    var icon: String
    var items: [MacOS27TrialItem]
}

struct MacOS27TrialItem: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var installedVersion: String
    var latestVersion: String
    var statusText: String
    var status: MacOS27TrialStatus
    var action: MacOS27TrialAction?
    var icon: String
    var tint: MacOS27TrialTint
    var iconURL: String? = nil
    // 远端仓库配置：JSON 里只配 repoURL（Gitee 仓库地址），其余信息运行时拉取。
    var repoURL: String? = nil
    var iconPath: String? = nil
    var downloadURL: String? = nil

    init(
        id: String,
        title: String = "",
        detail: String = "",
        installedVersion: String = "",
        latestVersion: String = "",
        statusText: String = "",
        status: MacOS27TrialStatus = .pending,
        action: MacOS27TrialAction? = .download,
        icon: String = "gearshape.2.fill",
        tint: MacOS27TrialTint = .purple,
        iconURL: String? = nil,
        repoURL: String? = nil,
        iconPath: String? = nil,
        downloadURL: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.statusText = statusText
        self.status = status
        self.action = action
        self.icon = icon
        self.tint = tint
        self.iconURL = iconURL
        self.repoURL = repoURL
        self.iconPath = iconPath
        self.downloadURL = downloadURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        installedVersion = try c.decodeIfPresent(String.self, forKey: .installedVersion) ?? ""
        latestVersion = try c.decodeIfPresent(String.self, forKey: .latestVersion) ?? ""
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText) ?? ""
        status = try c.decodeIfPresent(MacOS27TrialStatus.self, forKey: .status) ?? .pending
        action = try c.decodeIfPresent(MacOS27TrialAction.self, forKey: .action) ?? .download
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "gearshape.2.fill"
        tint = try c.decodeIfPresent(MacOS27TrialTint.self, forKey: .tint) ?? .purple
        iconURL = try c.decodeIfPresent(String.self, forKey: .iconURL)
        repoURL = try c.decodeIfPresent(String.self, forKey: .repoURL)
        iconPath = try c.decodeIfPresent(String.self, forKey: .iconPath)
        downloadURL = try c.decodeIfPresent(String.self, forKey: .downloadURL)
    }
}

enum MacOS27TrialStatus: String, Codable {
    case ready
    case pending
    case busy
}

enum MacOS27TrialAction: String, Codable {
    case download
    case install
    case open

    var title: String {
        switch self {
        case .download: return "立即下载"
        case .install:  return "安装"
        case .open:     return "打开"
        }
    }
}

enum MacOS27TrialTint: String, Codable {
    case purple, blue, green, amber

    var accent: Color {
        switch self {
        case .purple: return Color(red: 0.70, green: 0.57, blue: 1.0)
        case .blue:   return Color(red: 0.49, green: 0.67, blue: 1.0)
        case .green:  return Color(red: 0.37, green: 0.84, blue: 0.61)
        case .amber:  return Color(red: 0.94, green: 0.72, blue: 0.38)
        }
    }

    var iconBackground: Color {
        switch self {
        case .purple: return Color(red: 0.49, green: 0.39, blue: 1.0).opacity(0.28)
        case .blue:   return Color(red: 0.29, green: 0.56, blue: 1.0).opacity(0.26)
        case .green:  return Color(red: 0.19, green: 0.75, blue: 0.49).opacity(0.24)
        case .amber:  return Color(red: 0.90, green: 0.66, blue: 0.25).opacity(0.24)
        }
    }

    var iconBorder: Color { accent.opacity(0.25) }
}

struct MacOS27TrialSummary: Codable, Equatable, Identifiable {
    var id: String { label }
    let label: String
    let value: String
    let icon: String
    let tint: MacOS27TrialTint
}

// MARK: - 弹窗视图

struct MacOS27TrialView: View {
    let feed: MacOS27TrialFeed
    var onClose: () -> Void = {}
    var onCheckAll: () -> Void = {}
    var onAction: (MacOS27TrialItem) -> Void = { _ in }
    var downloadProgress: [String: Double] = [:]
    var downloadedIDs: Set<String> = []
    var lastCheckDate: Date? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var openMenuID: String?
    @State private var appeared = false
    @State private var isClosing = false

    private var isDark: Bool { colorScheme == .dark }
    private var txt: Color { isDark ? Color(red: 0.94, green: 0.95, blue: 0.98) : Color(red: 0.18, green: 0.20, blue: 0.24) }
    private var dim: Color { isDark ? Color(red: 0.58, green: 0.61, blue: 0.67) : Color(red: 0.45, green: 0.48, blue: 0.54) }
    private var dim2: Color { isDark ? Color(red: 0.48, green: 0.51, blue: 0.58) : Color(red: 0.55, green: 0.58, blue: 0.64) }
    private var cardFill: Color { isDark ? Color.white.opacity(0.045) : Color.black.opacity(0.035) }
    private var cardBorder: Color { Color.primary.opacity(isDark ? 0.085 : 0.075) }
    private var dividerColor: Color { Color.primary.opacity(isDark ? 0.065 : 0.075) }

    private var pendingCount: Int {
        feed.sections.flatMap(\.items).filter { $0.status == .pending }.count
    }

    var body: some View {
        ZStack {
            // 持久遮罩：点空白处不关闭，只能右上角 ×。
            Rectangle()
                .fill(Color.black.opacity(isDark ? 0.58 : 0.38))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { /* 故意不关闭 */ }
                .opacity(appeared ? 1 : 0)

            VStack(spacing: 0) {
                header
                Divider().overlay(dividerColor)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(feed.sections) { section in
                        sectionHeader(section)
                        sectionCard(section)
                    }
                    if !feed.summary.isEmpty {
                        summaryRow
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Divider().overlay(dividerColor)
                footerBar
            }
            .frame(width: 600, height: 430)
            .background(modalBackground)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.50), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.62), radius: 52, x: 0, y: 28)
            .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94)
            .offset(y: appeared ? 0 : 10)
        }
        .onAppear {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                appeared = true
            }
        }
    }

    private func closeAnimated() {
        guard !isClosing else { return }
        isClosing = true
        withAnimation(.easeIn(duration: 0.16)) {
            appeared = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            onClose()
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.35, green: 0.55, blue: 1.0),
                                                  Color(red: 0.64, green: 0.44, blue: 1.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Image(systemName: "sparkles")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .offset(x: 9, y: -9)
            }
            .frame(width: 44, height: 44)
            .shadow(color: Color(red: 0.34, green: 0.44, blue: 1.0).opacity(0.30), radius: 10, x: 0, y: 5)

            VStack(alignment: .leading, spacing: 4) {
                Text(MacOS27TrialFeed.localTitle)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(txt)
                Text(MacOS27TrialFeed.localSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(dim)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button(action: onCheckAll) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(txt.opacity(0.82))
                    .frame(width: 29, height: 29)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(isDark ? 0.065 : 0.055)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(isDark ? 0.11 : 0.10), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .help("检查全部")

            Button(action: closeAnimated) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(txt.opacity(0.84))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(isDark ? 0.075 : 0.065)))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.11 : 0.10), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle().fill(pendingCount == 0 ? Color(red: 0.40, green: 0.84, blue: 0.62) : Color(red: 0.47, green: 0.66, blue: 1.0))
                .frame(width: 5, height: 5)
            Text(pendingCount == 0 ? "全部已就绪" : "\(pendingCount) 项待处理")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(pendingCount == 0 ? Color(red: 0.40, green: 0.84, blue: 0.62) : Color(red: 0.53, green: 0.71, blue: 1.0))
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            Capsule().fill(pendingCount == 0
                ? Color(red: 0.21, green: 0.76, blue: 0.49).opacity(0.11)
                : Color(red: 0.31, green: 0.57, blue: 1.0).opacity(0.12))
        )
        .overlay(
            Capsule().strokeBorder(pendingCount == 0
                ? Color(red: 0.32, green: 0.83, blue: 0.59).opacity(0.18)
                : Color(red: 0.31, green: 0.57, blue: 1.0).opacity(0.22), lineWidth: 0.7)
        )
    }

    // MARK: 分组

    private func sectionHeader(_ section: MacOS27TrialSection) -> some View {
        HStack(spacing: 7) {
            Image(systemName: section.icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(dim.opacity(0.9))
            Text(section.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(dim.opacity(0.95))
            Text("\(section.items.count) 项")
                .font(.system(size: 9.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(dim2)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(isDark ? 0.045 : 0.05)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(isDark ? 0.075 : 0.08), lineWidth: 0.6))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func sectionCard(_ section: MacOS27TrialSection) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 {
                    Rectangle()
                        .fill(dividerColor)
                        .frame(height: 0.7)
                        .padding(.leading, 60)
                        .padding(.trailing, 14)
                }
                itemRow(item)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.8)
        )
        .padding(.bottom, 10)
    }

    private func itemRow(_ item: MacOS27TrialItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(item.tint.iconBackground)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(item.tint.iconBorder, lineWidth: 0.7)
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(item.tint.accent)

                if let s = item.iconURL, let url = URL(string: s) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                        case .failure, .empty:
                            EmptyView()
                        @unknown default:
                            EmptyView()
                        }
                    }
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(item.tint.iconBorder, lineWidth: 0.7)
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(txt)
                    .lineLimit(1)
                Text(item.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(dim2)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            versionColumn(item)

            if downloadedIDs.contains(item.id) {
                downloadedBadge()
            } else if let progress = downloadProgress[item.id] {
                downloadProgressBar(progress)
            } else if let action = item.action {
                actionButton(item, action: action)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 64)
    }

    private func versionColumn(_ item: MacOS27TrialItem) -> some View {
        Text("最新 \(item.latestVersion)")
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(dim2)
            .lineLimit(1)
    }

    private func statusPill(_ item: MacOS27TrialItem) -> some View {
        let color: Color = {
            switch item.status {
            case .ready: return Color(red: 0.40, green: 0.84, blue: 0.62)
            case .pending: return Color(red: 0.90, green: 0.71, blue: 0.42)
            case .busy: return Color(red: 0.53, green: 0.71, blue: 1.0)
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 4.5, height: 4.5)
            Text(item.statusText)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(Capsule().fill(color.opacity(0.11)))
        .overlay(Capsule().strokeBorder(color.opacity(0.17), lineWidth: 0.7))
    }

    private func downloadProgressBar(_ progress: Double) -> some View {
        let p = max(0, min(1, progress))
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(isDark ? 0.09 : 0.08))
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.48, blue: 0.95),
                                                  Color(red: 0.54, green: 0.44, blue: 0.96)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(2, geo.size.width * p), height: geo.size.height)
            }
            Text("\(Int((p * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
        }
        .frame(width: 88, height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7)
        )
        .animation(.easeOut(duration: 0.15), value: p)
    }

    private func downloadedBadge() -> some View {
        let green = Color(red: 0.40, green: 0.84, blue: 0.62)
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(green.opacity(0.18))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(green.opacity(0.45), lineWidth: 0.7)
            Image(systemName: "checkmark")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(green)
        }
        .frame(width: 88, height: 26)
    }

    private func actionButton(_ item: MacOS27TrialItem, action: MacOS27TrialAction) -> some View {
        Button {
            onAction(item)
        } label: {
            Text(action.title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: action == .download ? 88 : 64, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(action == .download
                              ? LinearGradient(colors: [Color(red: 0.36, green: 0.48, blue: 0.95),
                                                        Color(red: 0.54, green: 0.44, blue: 0.96)],
                                               startPoint: .leading, endPoint: .trailing)
                              : LinearGradient(colors: [Color.primary.opacity(isDark ? 0.07 : 0.05),
                                                        Color.primary.opacity(isDark ? 0.07 : 0.05)],
                                               startPoint: .leading, endPoint: .trailing))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(action == .download ? 0.22 : 0.10), lineWidth: 0.7)
                )
        }
        .buttonStyle(.plain)
    }

    private func menuButton(_ item: MacOS27TrialItem) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                openMenuID = (openMenuID == item.id) ? nil : item.id
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(txt.opacity(0.76))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(isDark ? 0.055 : 0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(isDark ? 0.085 : 0.075), lineWidth: 0.7))
            }
            .buttonStyle(.plain)

            if openMenuID == item.id {
                VStack(alignment: .leading, spacing: 1) {
                    menuRow("检查更新")
                    menuRow("重新下载")
                    menuRow("查看日志")
                }
                .padding(5)
                .frame(width: 116, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.8), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.40), radius: 14, x: 0, y: 8)
                .offset(y: 30)
            }
        }
    }

    private func menuRow(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5))
            .foregroundStyle(txt)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
    }

    // MARK: 底部摘要

    private var footerBar: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in
            HStack(spacing: 7) {
                Image(systemName: "clock")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(dim2)
                Text("检查时间：\(relativeCheckText(now: context.date))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(dim2)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }

    private func relativeCheckText(now: Date) -> String {
        guard let lastCheckDate else { return "尚未检查" }
        let seconds = max(0, Int(now.timeIntervalSince(lastCheckDate)))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86400 { return "\(seconds / 3600) 小时前" }
        return "\(seconds / 86400) 天前"
    }

    private var summaryRow: some View {
        HStack(spacing: 8) {
            ForEach(feed.summary) { item in
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(item.tint.iconBackground)
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(item.tint.accent)
                    }
                    .frame(width: 25, height: 25)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.label)
                            .font(.system(size: 9.5))
                            .foregroundStyle(dim2.opacity(0.90))
                        Text(item.value)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(txt.opacity(0.94))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.75))
            }
        }
    }

    private var modalBackground: some View {
        LinearGradient(
            colors: isDark
                ? [Color(red: 0.188, green: 0.204, blue: 0.243),
                   Color(red: 0.110, green: 0.122, blue: 0.149)]
                : [Color(red: 0.975, green: 0.978, blue: 0.985),
                   Color(red: 0.925, green: 0.932, blue: 0.945)],
            startPoint: .top, endPoint: .bottom
        )
    }
}

// MARK: - 下载完成弹窗

struct MacOS27TrialDownloadCompletion: Identifiable, Equatable {
    let id = UUID()
    let itemTitle: String
    let fileURL: URL
}

struct MacOS27TrialDownloadCompleteDialog: View {
    let completion: MacOS27TrialDownloadCompletion
    let onOpenFolder: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var isClosing = false
    private var isDark: Bool { colorScheme == .dark }
    private var txt: Color { isDark ? Color(red: 0.94, green: 0.95, blue: 0.98) : Color(red: 0.18, green: 0.20, blue: 0.24) }
    private var dim: Color { isDark ? Color(red: 0.58, green: 0.61, blue: 0.67) : Color(red: 0.45, green: 0.48, blue: 0.54) }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(isDark ? 0.55 : 0.38))
                .ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.40, green: 0.84, blue: 0.62).opacity(0.16))
                        .frame(width: 54, height: 54)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(Color(red: 0.40, green: 0.84, blue: 0.62))
                }
                .padding(.top, 22)

                Text("下载完成")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(txt)
                    .padding(.top, 12)

                Text("\(completion.itemTitle) 已下载到：")
                    .font(.system(size: 11.5))
                    .foregroundStyle(dim)
                    .padding(.top, 6)

                Text(completion.fileURL.path)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(txt)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(isDark ? 0.055 : 0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(isDark ? 0.085 : 0.075), lineWidth: 0.7))
                    .padding(.horizontal, 22)
                    .padding(.top, 10)

                HStack(spacing: 10) {
                    Button(action: { dismissAnimated(then: onDismiss) }) {
                        Text("确定")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(txt)
                            .frame(width: 76, height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(isDark ? 0.075 : 0.065)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)

                    Button(action: { dismissAnimated(then: onOpenFolder) }) {
                        Text("立即打开目录")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 130, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.48, blue: 0.95),
                                                                  Color(red: 0.54, green: 0.44, blue: 0.96)],
                                                         startPoint: .leading, endPoint: .trailing))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .frame(width: 400)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: isDark
                        ? [Color(red: 0.188, green: 0.204, blue: 0.243), Color(red: 0.110, green: 0.122, blue: 0.149)]
                        : [Color(red: 0.975, green: 0.978, blue: 0.985), Color(red: 0.925, green: 0.932, blue: 0.945)],
                        startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.50), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.5), radius: 30, x: 0, y: 14)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94)
            .offset(y: appeared ? 0 : 8)
        }
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                appeared = true
            }
        }
    }

    private func dismissAnimated(then action: @escaping () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        withAnimation(.easeIn(duration: 0.15)) {
            appeared = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            action()
        }
    }
}

// MARK: - 预览入口

#if DEBUG
struct MacOS27TrialView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.16),
                                    Color(red: 0.07, green: 0.08, blue: 0.11)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            MacOS27TrialView(feed: .fallback)
        }
        .frame(width: 1195, height: 732)
        .preferredColorScheme(.dark)
    }
}
#endif