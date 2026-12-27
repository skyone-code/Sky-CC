//
//  InstallerApp.swift —— 「Sky CC 安装器」自研安装器（Next 视觉改版 2026-12-19）
//
//  为什么自己写：macOS 自带 Installer（pkg）的窗口布局是死的——侧栏和
//  文字卡直接压在自定义背景图上，没法做出完整的品牌视觉（2026-11-18 实测
//  两张截图都是文字卡盖住品牌面板）。改成自研 app：
//
//    · DMG 里放「Sky CC 安装器.app」（内嵌完整的 Sky CC.app）
//    · 点「开始安装」→ osascript 一次性提权跑 templates/installer-install.sh
//    · 脚本按约定往 /tmp/skycc-install.log 写「STEP n/6 标题」标记，
//      本 app 0.4s 轮询日志驱动进度条
//    · 完成 / 需重启 / 失败三种结果页；失败可直接打开日志
//
//  视觉（Next 改版）：与主程序同一套设计语言——
//    · 蓝紫渐变强调色（accent → accentAlt）、圆角 18 玻璃卡片 + 内侧面板圆角 10
//    · 主按钮蓝紫渐变圆角 10、状态胶囊、渐变进度条
//    · 深浅色自适应（动态色 + 背景双色 radiance 晕染）
//
//  编译注意：文件名不能叫 main.swift（要用 @main），编译加 -parse-as-library。
//  不复用主程序的 Theme.swift —— 安装器必须自包含，避免把整套 UI 依赖拖进来。
//

import SwiftUI
import AppKit

// ---------------------------------------------------------------- 主题配色
// 与主程序同一套设计 Token（docs/SkyCC-UI设计规范.md），独立实现。

private func dyn(_ light: UInt32, _ dark: UInt32,
                 _ aLight: CGFloat = 1, _ aDark: CGFloat = 1) -> Color {
    Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        let darkMode = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let hex = darkMode ? dark : light
        return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                       green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                       blue: CGFloat(hex & 0xFF) / 255.0,
                       alpha: darkMode ? aDark : aLight)
    }))
}

private enum T {
    // 背景（Next：上浅下深的薄渐变 + 蓝紫晕染）
    static let bgTop = dyn(0xF4F6FB, 0x212226)
    static let bgBottom = dyn(0xE8ECF4, 0x141517)
    static let accent = Color(red: 0.31, green: 0.54, blue: 1.0)      // #4F8AFF
    static let accentAlt = Color(red: 0.52, green: 0.38, blue: 1.0)   // #8561FF
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentAlt],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // 表面
    static let cardFill = dyn(0xFFFFFF, 0xFFFFFF, 0.78, 0.060)
    static let cardStroke = dyn(0x000000, 0xFFFFFF, 0.075, 0.11)
    static let cardShadow = dyn(0x000000, 0x000000, 0.09, 0.38)
    static let innerFill = dyn(0x000000, 0xFFFFFF, 0.035, 0.045)
    static let innerStroke = dyn(0x000000, 0xFFFFFF, 0.065, 0.08)

    // 文字
    static let title = dyn(0x1B2027, 0xF4F6FA)
    static let txt = dyn(0x3E4651, 0xE8EAEF)
    static let dim = dyn(0x626B78, 0xA6AEB9)
    static let dim2 = dyn(0x8B94A1, 0x7B8290)

    // 语义色
    static let green = dyn(0x1F9D55, 0x3CC47A)
    static let amber = dyn(0xB97A0A, 0xE0A83C)
    static let red = dyn(0xCF3A3E, 0xEF5A5E)
    static let cyan = dyn(0x0E8FA8, 0x2BB8D4)
    static let pink = dyn(0xC2418B, 0xE27AB4)
}

// ---------------------------------------------------------------- 状态机

enum InstallPhase: Equatable {
    case idle
    case installing(stepTitle: String, stepIndex: Int)
    case done(needsReboot: Bool)
    case failed(message: String, cancelled: Bool)
}

// ---------------------------------------------------------------- 主程序

@main
struct InstallerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var phase: InstallPhase = .idle
    @State private var logTail: String = ""
    @State private var pollTimer: Timer?

    var body: some Scene {
        WindowGroup {
            ContentView(phase: $phase, logTail: $logTail, start: startInstall)
                .frame(width: 680)
        }
        .windowResizability(.contentSize)
    }

    // ---------------------------------------------------------- 安装流程

    /// idle 与 failed（重试）都可以发起；installing / done 不允许重复点
    private func startInstall() {
        if case .installing = phase { return }
        if case .done = phase { return }

        let script = Bundle.main.resourceURL?
            .appendingPathComponent("install.sh").path
        let embedded = Bundle.main.resourceURL?
            .appendingPathComponent("Sky CC.app").path
        guard let script, FileManager.default.fileExists(atPath: script),
              let embedded, FileManager.default.fileExists(atPath: embedded) else {
            phase = .failed(message: "安装器资源缺失（install.sh 或内嵌主程序）", cancelled: false)
            return
        }

        phase = .installing(stepTitle: "等待管理员授权", stepIndex: 0)
        logTail = ""

        DispatchQueue.global(qos: .userInitiated).async {
            let run = Process()
            run.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            run.arguments = ["-e",
                "do shell script \"zsh '\(script)'\" with administrator privileges"]
            let errPipe = Pipe()
            run.standardError = errPipe
            run.standardOutput = Pipe()

            do { try run.run() } catch {
                DispatchQueue.main.async {
                    phase = .failed(message: "无法启动提权流程：\(error.localizedDescription)",
                                    cancelled: false)
                }
                return
            }

            // 提权已到手、脚本开跑 —— 立刻开始轮询日志驱动进度条
            DispatchQueue.main.async { startPolling() }
            run.waitUntilExit()

            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            let rc = run.terminationStatus

            DispatchQueue.main.async {
                stopPolling()
                if rc == 0 {
                    phase = .done(needsReboot: Self.logContains("重启后生效"))
                } else if errText.contains("canceled") || errText.contains("取消") {
                    phase = .failed(message: "已取消管理员授权，未做任何修改。", cancelled: true)
                } else {
                    let tail = Self.logTailText()
                    phase = .failed(
                        message: tail.isEmpty ? "安装失败（退出码 \(rc)）" : tail,
                        cancelled: false)
                }
            }
        }
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
            let text = Self.logTailText()
            logTail = text
            if case .installing = phase {
                // 解析当前这次运行日志里最后一个「STEP n/6 标题」（不限于界面显示的尾部 60 行）
                for line in Self.logStepLines().reversed() {
                    guard let r = line.range(of: "STEP ") else { continue }
                    let rest = line[r.upperBound...]
                    let parts = rest.split(separator: " ", maxSplits: 2)
                    guard parts.count >= 2,
                          let slash = parts[0].firstIndex(of: "/"),
                          let idx = Int(parts[0][..<slash]), (1...6).contains(idx) else { continue }
                    let title = parts.dropFirst().joined(separator: " ")
                    if !title.isEmpty {
                        phase = .installing(stepTitle: title, stepIndex: idx)
                    }
                    break
                }
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // ---------------------------------------------------------- 日志工具

    static let logPath = "/tmp/skycc-install.log"

    static func logContains(_ needle: String) -> Bool {
        (try? String(contentsOfFile: logPath, encoding: .utf8))?.contains(needle) ?? false
    }

    static func logCurrentRunLines() -> [String] {
        let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        var lines = text.split(separator: "\n").map(String.init)
        // 只留本次运行（最后一次 ===== 横幅起），不显示历史安装的日志
        if let start = lines.lastIndex(where: { $0.hasPrefix("===== Sky CC 安装") }) {
            lines = Array(lines[start...])
        }
        return lines
    }

    static func logTailText() -> String {
        logCurrentRunLines().suffix(60).joined(separator: "\n")
    }

    static func logStepLines() -> [String] {
        Array(logCurrentRunLines().suffix(300))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.windows.first?.center()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

// ---------------------------------------------------------------- 基础样式

private extension View {
    /// 玻璃卡片（Next Card）：圆角 18 + 轻描边 + 柔和阴影
    func skyCard(padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(T.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(T.cardStroke, lineWidth: 0.8)
            )
            .shadow(color: T.cardShadow, radius: 14, x: 0, y: 6)
    }

    /// 卡片内嵌面板（圆角 10 / 12 的淡底 + 细描边，无阴影）
    func innerPanel(radius: CGFloat = 12, fill: Color = T.innerFill,
                    stroke: Color = T.innerStroke) -> some View {
        self.background(
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.7)
            )
    }
}

/// 页头胶囊：渐变版（版本号）与中性玻璃版
private struct Pill: View {
    enum Kind { case gradient, neutral, tinted(Color) }
    let text: String
    var kind: Kind = .neutral
    var dot: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if dot {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(bg)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.7))
    }

    private var dotColor: Color {
        switch kind {
        case .tinted(let c): return c
        default: return T.accent
        }
    }
    private var fg: Color {
        switch kind {
        case .gradient: return .white
        case .neutral: return T.dim
        case .tinted(let c): return c
        }
    }
    @ViewBuilder private var bg: some View {
        switch kind {
        case .gradient: T.accentGradient
        case .neutral: Color.clear
        case .tinted(let c): c.opacity(0.14)
        }
    }
    private var stroke: Color {
        switch kind {
        case .gradient: return Color.white.opacity(0.26)
        case .neutral: return T.innerStroke
        case .tinted(let c): return c.opacity(0.30)
        }
    }
}

/// 蓝紫渐变主按钮（Next 主按钮：圆角 10、白字、内高光 + 轻投影）
private struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var width: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(T.accentGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
            )
            .shadow(color: T.accent.opacity(configuration.isPressed ? 0.15 : 0.32),
                    radius: configuration.isPressed ? 4 : 10, x: 0, y: configuration.isPressed ? 2 : 4)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 中性次按钮（5.5% 底 + 描边，圆角 10）
private struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var width: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(T.txt)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(T.inputFill.opacity(configuration.isPressed ? 1.5 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(T.cardStroke, lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private extension T {
    static let inputFill = dyn(0x000000, 0xFFFFFF, 0.055, 0.075)
}

// ---------------------------------------------------------------- 背景

private struct InstallerBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [T.bgTop, T.bgBottom],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { geo in
                ZStack {
                    RadialGradient(colors: [T.accent.opacity(0.20), T.accent.opacity(0)],
                                   center: .center, startRadius: 0, endRadius: 300)
                        .frame(width: 600, height: 600)
                        .position(x: geo.size.width * 0.08, y: -60)
                    RadialGradient(colors: [T.accentAlt.opacity(0.17), T.accentAlt.opacity(0)],
                                   center: .center, startRadius: 0, endRadius: 330)
                        .frame(width: 660, height: 660)
                        .position(x: geo.size.width * 0.96, y: geo.size.height + 40)
                }
            }
        }
        .ignoresSafeArea()
    }
}

// ---------------------------------------------------------------- 内容视图

struct ContentView: View {
    @Binding var phase: InstallPhase
    @Binding var logTail: String
    let start: () -> Void

    /// 安装脚本 6 步的兜底标题（运行时会被日志里的 STEP 标题覆盖）
    private static let defaultSteps = [
        "停止旧版进程", "清理旧版本残留", "安装主程序到 /Applications",
        "配置 GPU 路由库", "安装内核扩展（SkyCCEC.kext）", "收尾",
    ]
    @State private var stepTitles: [String] = ContentView.defaultSteps

    var body: some View {
        ZStack {
            InstallerBackground()
            VStack(spacing: 18) {
                header
                    .padding(.horizontal, 34)
                switch phase {
                case .idle: idleBody
                case .installing(let title, let idx): installingBody(title: title, index: idx)
                case .done(let reboot): doneBody(needsReboot: reboot)
                case .failed(let msg, _): failedBody(msg)
                }
                footer
            }
            .padding(.top, 24)
            .padding(.bottom, 14)
        }
        .onChange(of: logTail) { _, text in
            ingestSteps(text)
        }
        .onChange(of: phase) { _, new in
            if case .installing(_, let idx) = new, idx == 0 {
                stepTitles = Self.defaultSteps
            }
        }
    }

    // ---------------------------------------------------------- 头部

    private var header: some View {
        HStack(spacing: 14) {
            appIconView
                .frame(width: 62, height: 62)
                .shadow(color: T.accent.opacity(0.30), radius: 12, x: 0, y: 5)
                .shadow(color: T.cardShadow, radius: 6, x: 0, y: 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Sky CC 安装器")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(T.title)
                HStack(spacing: 6) {
                    if let v = Self.embeddedVersion {
                        Pill(text: "版本 \(v)", kind: .gradient)
                    }
                    Pill(text: "Intel® NUC 9 Extreme Laptop Kit", kind: .neutral)
                }
            }
            Spacer(minLength: 8)
            headerStatus
        }
    }

    @ViewBuilder private var headerStatus: some View {
        switch phase {
        case .idle:
            Pill(text: "准备就绪", kind: .tinted(T.green), dot: true)
        case .installing:
            Pill(text: "正在安装", kind: .tinted(T.accent), dot: true)
        case .done(let reboot):
            Pill(text: reboot ? "已安装 · 待重启" : "安装完成",
                 kind: .tinted(reboot ? T.amber : T.green), dot: true)
        case .failed:
            Pill(text: "安装未完成", kind: .tinted(T.red), dot: true)
        }
    }

    private var appIconView: some View {
        let img: NSImage = NSApp?.applicationIconImage ?? NSImage()
        return Image(nsImage: img)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
            )
    }

    // ---------------------------------------------------------- 首页

    private var idleBody: some View {
        VStack(spacing: 12) {
            featuresCard
            if let notes = Self.releaseNotes {
                releaseNotesCard(notes)
            }
            Button {
                start()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.to.line.compact")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("开始安装")
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 42, width: 232))
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
        }
        .padding(.horizontal, 34)
    }

    private struct Feature: Identifiable {
        let id = UUID()
        let icon: String
        let tint: Color
        let title: String
        let desc: String
    }

    private var features: [Feature] {
        [
            Feature(icon: "shippingbox.fill", tint: T.accent,
                    title: "一键安装",
                    desc: "安装到「应用程序」，含后台组件与 GPU 路由库"),
            Feature(icon: "trash.slash.fill", tint: T.accentAlt,
                    title: "自动清理旧版",
                    desc: "旧内核扩展、守护与登录项自动移除，无需先卸载"),
            Feature(icon: "slider.horizontal.3", tint: T.cyan,
                    title: "保留个人设置",
                    desc: "风扇曲线 / 灯效档等配置原样保留"),
            Feature(icon: "lock.shield.fill", tint: T.green,
                    title: "管理员授权",
                    desc: "安装过程需要输入一次管理员密码"),
        ]
    }

    private var featuresCard: some View {
        LazyVGrid(columns: [
            GridItem(.flexible(), spacing: 16, alignment: .top),
            GridItem(.flexible(), spacing: 16, alignment: .top),
        ], alignment: .leading, spacing: 14) {
            ForEach(features) { f in
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(f.tint.opacity(0.16))
                        Image(systemName: f.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(f.tint)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(T.txt)
                        Text(f.desc)
                            .font(.system(size: 10.5))
                            .foregroundStyle(T.dim2)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .skyCard(padding: 16)
    }

    private func releaseNotesCard(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(T.accentGradient)
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 24, height: 24)
                Text("本次更新")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(T.txt)
                Spacer()
                if let v = Self.embeddedVersion {
                    Pill(text: "v\(v)", kind: .tinted(T.accent))
                }
            }
            ScrollView {
                Text(notes)
                    .font(.system(size: 11.5))
                    .foregroundStyle(T.dim)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.never)
            .frame(height: 116)
            .padding(12)
            .innerPanel(radius: 10)
        }
        .skyCard(padding: 16)
    }

    // ---------------------------------------------------------- 安装中

    private func installingBody(title: String, index: Int) -> some View {
        VStack(spacing: 12) {
            // 进度卡
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Text(index > 0 ? title : "等待管理员授权…")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(T.title)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(String(format: "%d / 6", max(index, 0)))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(T.dim)
                }
                progressBar(fraction: Double(max(index, 0)) / 6.0)

                VStack(spacing: 2) {
                    ForEach(0..<6, id: \.self) { i in
                        stepRow(number: i + 1, current: index)
                    }
                }
            }
            .skyCard(padding: 16)

            // 日志卡
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(T.dim2)
                    Text("安装日志")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(T.dim2)
                    Spacer()
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(logTail.isEmpty ? "正在等待管理员授权…" : logTail)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(T.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id("logEnd")
                    }
                    .scrollIndicators(.never)
                    .frame(height: 96)
                    .padding(11)
                    .innerPanel(radius: 10)
                    .onChange(of: logTail) { _, _ in
                        proxy.scrollTo("logEnd", anchor: .bottom)
                    }
                }
            }
            .skyCard(padding: 14)
        }
        .padding(.horizontal, 34)
    }

    private func progressBar(fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(T.innerFill)
                Capsule()
                    .fill(T.accentGradient)
                    .frame(width: max(10, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
                    .shadow(color: T.accent.opacity(0.35), radius: 4, x: 0, y: 1)
            }
        }
        .frame(height: 8)
        .animation(.easeInOut(duration: 0.30), value: fraction)
    }

    private func stepRow(number: Int, current: Int) -> some View {
        let done = current > 0 && number < current
        let isCurrent = current > 0 && number == current
        let title = number - 1 < stepTitles.count ? stepTitles[number - 1] : ""
        return HStack(spacing: 10) {
            ZStack {
                if done {
                    Circle().fill(T.green.opacity(0.18))
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(T.green)
                } else if isCurrent {
                    Circle().fill(T.accentGradient)
                    Text("\(number)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                } else {
                    Circle().fill(T.innerFill)
                    Text("\(number)")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(T.dim2)
                }
            }
            .frame(width: 19, height: 19)
            .overlay(Circle().strokeBorder(isCurrent ? Color.clear : T.innerStroke, lineWidth: 0.7))

            Text(title)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(done ? T.dim : (isCurrent ? T.title : T.dim2))
                .lineLimit(1)
            Spacer(minLength: 0)
            if isCurrent {
                Pill(text: "进行中", kind: .tinted(T.accent))
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? T.accent.opacity(0.08) : Color.clear)
        )
    }

    /// 从日志里抓「STEP n/6 标题」补全步骤名（标题与 install.sh 保持同步）
    private func ingestSteps(_ text: String) {
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard let r = s.range(of: "STEP ") else { continue }
            let rest = s[r.upperBound...]
            let parts = rest.split(separator: " ", maxSplits: 2)
            guard parts.count >= 2, let slash = parts[0].firstIndex(of: "/"),
                  let n = Int(parts[0][..<slash]), n >= 1, n <= 6 else { continue }
            let title = parts.dropFirst().joined(separator: " ")
            if n - 1 < stepTitles.count, !title.isEmpty, stepTitles[n - 1] != title {
                stepTitles[n - 1] = title
            }
        }
    }

    // ---------------------------------------------------------- 完成

    private func doneBody(needsReboot: Bool) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((needsReboot ? T.amber : T.green).opacity(0.15))
                Circle()
                    .strokeBorder((needsReboot ? T.amber : T.green).opacity(0.30), lineWidth: 1)
                Image(systemName: needsReboot ? "arrow.triangle.2.circlepath"
                                              : "checkmark")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(needsReboot ? T.amber : T.green)
            }
            .frame(width: 64, height: 64)

            VStack(spacing: 5) {
                Text(needsReboot ? "安装完成，需要重启一次" : "安装完成")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(T.title)
                Text(needsReboot
                     ? "内核扩展已装入系统，重启后自动生效。"
                     : "Sky CC 已就绪，马上为你打开。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(T.dim)
                    .multilineTextAlignment(.center)
            }

            if needsReboot {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(T.amber)
                        .padding(.top, 1)
                    Text("macOS 不支持热加载内核扩展；重启后风扇控制与 CPU 实时频率会一起生效。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(T.txt)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(11)
                .innerPanel(radius: 10, fill: T.amber.opacity(0.10),
                            stroke: T.amber.opacity(0.26))
            }

            Button {
                Self.openInstalledApp()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.forward.app.fill")
                        .font(.system(size: 12))
                    Text("打开 Sky CC")
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 38, width: 190))
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .skyCard(padding: 22)
        .padding(.horizontal, 34)
        .onAppear {
            if !needsReboot {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    Self.openInstalledApp()
                }
            }
        }
    }

    // ---------------------------------------------------------- 失败

    private func failedBody(_ msg: String) -> some View {
        VStack(spacing: 13) {
            ZStack {
                Circle().fill(T.red.opacity(0.14))
                Circle().strokeBorder(T.red.opacity(0.28), lineWidth: 1)
                Image(systemName: "xmark")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(T.red)
            }
            .frame(width: 58, height: 58)

            Text("安装未完成")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(T.title)

            ScrollView {
                Text(msg)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(T.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.never)
            .frame(height: 96)
            .padding(11)
            .innerPanel(radius: 10)

            HStack(spacing: 10) {
                Button("查看日志") { Self.openLog() }
                    .buttonStyle(SecondaryButtonStyle(height: 36, width: 110))
                Button("重试") { start() }
                    .buttonStyle(PrimaryButtonStyle(height: 36, width: 110))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .skyCard(padding: 22)
        .padding(.horizontal, 34)
    }

    // ---------------------------------------------------------- 底部

    private var footer: some View {
        Text("Sky CC · 仅限配套机型使用 · SkyCCEC.kext 协议基于 TongfangEnhancer（GPL-2.0），源码随附")
            .font(.system(size: 10))
            .foregroundStyle(T.dim2.opacity(0.9))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30)
    }

    // ---------------------------------------------------------- 资源

    /// 内嵌 Sky CC.app 的 CFBundleShortVersionString（构建时打进 Resources）
    static var embeddedVersion: String? {
        guard let plist = Bundle.main.resourceURL?
            .appendingPathComponent("Sky CC.app/Contents/Info.plist"),
              let dict = NSDictionary(contentsOfFile: plist.path) as? [String: Any]
        else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    /// 构建时注入的更新说明（独立发布 body：templates/release-notes.txt，ReleaseNotes.txt）
    static var releaseNotes: String? {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func openInstalledApp() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/Applications/Sky CC.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }

    static func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: InstallerApp.logPath))
    }
}