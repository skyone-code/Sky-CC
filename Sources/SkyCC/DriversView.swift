//
//  DriversView.swift
//  「驱动组件」页：NVIDIA 驱动 + 网卡驱动合并页（2026-12-11 用户要求两页合一）
//
//  合并前结构：
//    · NvidiaView.swift「NVIDIA 驱动」：版本对照 hero 卡 + 更新说明 + 驱动组件卡
//    · NetworkView.swift「网卡驱动」：二合一包更新卡 + 驱动组件卡
//  合并后本页只保留两张「更新卡」（NVIDIA hero + 网卡二合一包）；
//  两页的「驱动组件」状态卡移入体检中心（HealthCheckView 底部，2026-12-11 用户要求）。
//  数据层不变：NvidiaUpdate.swift / NetworkUpdate.swift；安装进度共用 DriverInstallCenter。
//

import SwiftUI
import AppKit

/// NVIDIA 品牌 logo（用户提供的 24×24 绿眼 SVG，打包在 Contents/Resources/）。
/// NSImage 从 macOS 11 起原生支持 SVG，无需转位图。
/// （原定义在 NvidiaView.swift；2026-12-11 两驱动页合并后随迁至本文件）
enum NvidiaBrandIcon {
    /// 2026-11-17（性能自查）：原来是 computed property —— 侧边栏每次 body 求值
    /// （含 MonitorStore 每拍触发的全局重算）都会从磁盘重新读一遍 SVG。
    /// 品牌图是常量，首次读取后缓存。
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "NvidiaLogo", withExtension: "svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        return img
    }()
}

struct DriversView: View {
    /// 安装进度放窗口级单例（2026-11-22 用户报 bug：切页后视图销毁，进度回到 .idle，
    /// 看起来像下载断了，其实后台还在跑；回来只剩「安装」按钮）
    @ObservedObject private var center = DriverInstallCenter.shared

    // NVIDIA 侧状态
    @State private var nvidiaState: NvidiaUpdateState = NvidiaUpdate.stateFromCache()
    @State private var nvidiaRelease: NvidiaRelease? = NvidiaUpdate.cachedRelease
    @State private var showUninstallConfirm = false
    @State private var showAIUninstallConfirm = false

    // 网卡侧状态
    @State private var networkState: NetworkUpdateState = .unknown
    @State private var networkRelease: NetworkUpdate.NetworkRelease?

    // AI 组件侧状态（随 N 卡驱动同 release 发版；状态枚举与网卡同形）
    @State private var aiState: NetworkUpdateState = .unknown

    private var installPhase: DriverInstallPhase { center.nvidia.phase }
    private var installLog: String { center.nvidia.log }
    private var isUninstall: Bool { center.nvidia.isUninstall }
    private var uninstallDone: Bool { center.nvidia.uninstallDone }

    private var networkPhase: DriverInstallPhase { center.network.phase }
    private var networkLog: String { center.network.log }

    private var aiPhase: DriverInstallPhase { center.ai.phase }
    private var aiLog: String { center.ai.log }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "驱动组件", sub: "NVIDIA / 网卡 / AI 组件 · 版本对照 · 一键安装更新")
                // 驱动编组：NVIDIA + 网卡两张更新卡
                GroupTitle(text: "驱动")
                // NVIDIA：版本对照 + 安装/卸载（更新说明并卡，与网卡卡同款）
                nvidiaHeroCard
                // 网卡：二合一包更新
                networkUpdateCard
                // 组件编组：AI 组件（随 N 卡驱动同 release 发版）
                GroupTitle(text: "组件")
                aiCard
            }
            .padding(22)
        }
        .onAppear(perform: refresh)
        // 装完在同一页收尾；如果当时人在别的页面，回来时 onAppear 会重新读盘，一样能对上
        .onChange(of: installPhase) { _, new in
            guard case .succeeded = new else { return }
            nvidiaState = NvidiaUpdate.stateFromCache()   // 卸载干净时它自己会给 .notInstalled
            aiState = AIComponentUpdate.stateFromCache()  // release 缓存可能已刷新
        }
        .onChange(of: networkPhase) { _, new in
            if case .succeeded = new { refreshNetwork() }
        }
        .onChange(of: aiPhase) { _, new in
            if case .succeeded = new { aiState = AIComponentUpdate.stateFromCache() }
        }
        .confirmationDialog("确认卸载 NVIDIA 驱动？", isPresented: $showUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载驱动（重启后生效）", role: .destructive) { runUninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限执行 /Library/NullMoth/uninstall.sh：卸载四个驱动组件并删除 /Library/NullMoth。卸载后独显不再可用（回到纯核显），需要重启一次。")
        }
        .confirmationDialog("确认卸载 Hackintosh-cuda 组件？", isPresented: $showAIUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载组件（需管理员授权）", role: .destructive) { runAIUninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限删除 /Library/SkyOneCode/hackintosh-cuda-sm75 整个目录。卸载后 CUDA 计算环境不可用，需要时重新安装即可恢复。")
        }
    }

    private func refresh() {
        refreshNvidia()
        refreshNetwork()
        aiState = AIComponentUpdate.stateFromCache()
        // 2026-11-14（用户要求）：去掉每 6 小时自动检查更新机制 ——
        // 只保留手动「检查更新」按钮，进页不再自动发请求。
    }

    private func refreshNvidia() {
        nvidiaState = NvidiaUpdate.stateFromCache()
        nvidiaRelease = NvidiaUpdate.cachedRelease
    }

    private func refreshNetwork() {
        networkState = NetworkUpdate.stateFromCache()
        networkRelease = NetworkUpdate.cachedRelease()
    }

    // MARK: - NVIDIA 检查/安装/卸载

    private func checkNvidiaNow() {
        nvidiaState = .checking
        NvidiaUpdate.fetchLatest { result in
            switch result {
            case .success(let rel):
                nvidiaRelease = rel
                nvidiaState = NvidiaUpdate.stateFromCache()
                // AI 组件随同一 release 发版：release 缓存刷新后状态联动
                aiState = AIComponentUpdate.stateFromCache()
            case .failure(let error):
                nvidiaState = .failed(installed: NvidiaUpdate.installedVersion() ?? "—",
                                      message: error.localizedDescription)
            }
            // 手动检查完刷新侧边栏「有更新」胶囊（成败都刷新）
            UpdateBadgeCenter.shared.refreshNvidia()
        } onEnrich: { rel in
            nvidiaRelease = rel
            nvidiaState = NvidiaUpdate.stateFromCache()
            aiState = AIComponentUpdate.stateFromCache()
            UpdateBadgeCenter.shared.refreshNvidia()
        }
    }

    private func beginNvidiaInstall() {
        guard !installPhase.isBusy else { return }
        if let tag = nvidiaRelease?.tag {
            runNvidiaInstall(tag: tag)
        } else {
            center.nvidia = DriverInstallCenter.fresh()   // 先占住「忙」，连点不会跑两份
            NvidiaUpdate.fetchLatest { result in
                switch result {
                case .success(let rel):
                    nvidiaRelease = rel
                    nvidiaState = NvidiaUpdate.stateFromCache()
                    runNvidiaInstall(tag: rel.tag)
                case .failure(let error):
                    center.nvidia.phase = .failed("获取最新版本号失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func runNvidiaInstall(tag: String) {
        // 起始就是 0%，既让按钮立刻不可点，也如实反映「马上下离线包」
        center.nvidia = DriverInstallCenter.fresh(phase: .downloading(progress: 0))
        DriverInstaller.install(tag: tag) { phase in
            center.nvidia.phase = phase
        } onLog: { line in
            center.nvidia.log = line
        }
    }

    private func runUninstall() {
        center.nvidia = DriverInstallCenter.fresh(phase: .authorizing, isUninstall: true)
        DriverInstaller.uninstall { phase in
            center.nvidia.phase = phase
            if case .succeeded = phase {
                center.nvidia.uninstallDone = true
            }
        } onLog: { line in
            center.nvidia.log = line
        }
    }

    // MARK: - 网卡检查/安装

    private func checkNetworkNow() {
        networkState = .checking
        NetworkUpdate.fetchLatest { result in
            switch result {
            case .success(let rel):
                networkRelease = rel
                networkState = NetworkUpdate.stateFromCache()
            case .failure(let error):
                networkState = .failed(installed: NetworkUpdate.installedTag ?? "未记录",
                                       message: error.localizedDescription)
            }
            UpdateBadgeCenter.shared.refreshNetwork()
        } onEnrich: { rel in
            // 缓存 1 分钟过期：同 tag 后台补拉的详情到了要刷新 UI（资产地址可能变了）
            networkRelease = rel
            networkState = NetworkUpdate.stateFromCache()
        }
    }

    private func beginNetworkInstall() {
        guard !networkPhase.isBusy else { return }
        if let tag = networkState.latestVersion ?? networkRelease?.tag {
            runNetworkInstall(tag: tag)
            return
        }
        networkState = .checking
        center.network = DriverInstallCenter.fresh()   // 先占住「忙」，连点不会跑两份
        NetworkUpdate.fetchLatest { result in
            switch result {
            case .success(let rel):
                networkRelease = rel
                networkState = NetworkUpdate.stateFromCache()
                runNetworkInstall(tag: rel.tag)
            case .failure(let error):
                center.network.phase = .idle
                networkState = .failed(installed: NetworkUpdate.installedTag ?? "未记录",
                                       message: error.localizedDescription)
            }
            UpdateBadgeCenter.shared.refreshNetwork()
        }
    }

    private func runNetworkInstall(tag: String) {
        center.network = DriverInstallCenter.fresh(phase: .downloading(progress: 0))
        NetworkInstaller.install(tag: tag) { p in
            center.network.phase = p
        } onLog: { line in
            center.network.log = line
        }
    }

    // MARK: - NVIDIA 版本对照（hero 卡）

    private var nvidiaHeroCard: some View {
        Card(title: uninstallDone ? "NVIDIA 驱动 · 已卸载，重启后生效"
             : (nvidiaState.hasUpdate ? "NVIDIA 驱动 · 有新版本 \(nvidiaState.latestVersion ?? "")" : "NVIDIA 驱动"),
             trailing: {
                // 状态胶囊挪到卡片标题行右上角（2026-12-12 用户改版）
                HStack(spacing: 7) {
                    Chip(text: uninstallDone ? "已卸载" : nvidiaState.statusLabel,
                         color: uninstallDone ? Theme.amber : nvidiaState.statusColor,
                         filled: nvidiaState.hasUpdate)
                    // 刷新图标：检查更新收到右上角胶囊旁（2026-12-12 用户改版）
                    Button {
                        checkNvidiaNow()
                    } label: {
                        Group {
                            if nvidiaState.isChecking {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .disabled(nvidiaState.isChecking || installPhase.isBusy)
                    .help("检查更新")
                }
            }) {
            VStack(alignment: .leading, spacing: 12) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中（2026-12-12 用户改版）
                HStack(alignment: .center, spacing: 20) {
                    // NVIDIA 绿眼 logo（用户要求，原页面没有图标）
                    if let logo = NvidiaBrandIcon.image {
                        Image(nsImage: logo)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 46, height: 46)
                            .padding(.top, 2)
                    }
                    versionBlock(title: "已安装",
                                 version: uninstallDone ? "已卸载"
                                          : (nvidiaState.installedVersion ?? "—"),
                                 sub: uninstallDone ? "重启后生效"
                                      : (nvidiaState.installedVersion == nil ? "未检测到驱动" : ""),
                                 color: uninstallDone ? Theme.amber : Theme.txt)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .padding(.top, 14)

                    versionBlock(                                 title: "最新",
                                 version: nvidiaState.latestVersion ?? nvidiaRelease?.tag ?? "—",
                                 color: nvidiaState.hasUpdate ? Theme.amber : Theme.txt)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    nvidiaButtons
                }

                if case .failed(_, let message) = nvidiaState, !uninstallDone {
                    Text("检查失败：\(message)。版本号取自本地，不影响驱动本身。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 更新说明并卡（2026-12-11 用户要求：与网卡卡一致，不再单独一张卡）。
                // 同 release 里「CUDA 组件」小节归组件卡显示，这里只显驱动部分
                if let notes = nvidiaRelease?.notes, !notes.isEmpty {
                    let driverPart = ReleaseNotesSplitter.split(notes).driver
                    if !driverPart.isEmpty {
                        Divider().opacity(0.5)
                        CollapsibleNotes(title: "更新说明", markdown: driverPart)
                    }
                }

                if installPhase != .idle {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if installPhase.isBusy { ProgressView().controlSize(.small) }
                            Text(phaseText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(installPhase.isFailed ? Theme.red : Theme.dim)
                        }
                        // 下载进度条（212 MB 离线包 / 首次安装 550 MB 固件包）
                        if let p = installPhase.progress {
                            ProgressView(value: p)
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        } else if installPhase.isDownloading {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        }
                        if case .downloadingFirmware = installPhase {
                            Text("首次安装要从 NVIDIA 官方驱动包里取 GPU 固件（约 550 MB），下完逐个文件校验 SHA-256，只保留 4 个固件文件；已装过的固件会直接复用，不再下载。")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !installLog.isEmpty {
                            Text(installLog)
                                .font(.system(size: 9.5).monospaced())
                                .foregroundStyle(Theme.dim2)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if case .installing = installPhase {
                            Text(isUninstall
                                 ? "卸载过程会移除驱动组件并重建内核缓存，可能需要几分钟，期间请勿关机。日志：/tmp/mc-nvidia-uninstall.log"
                                 : "安装过程会替换 /Library/Extensions 驱动并重建内核缓存，可能需要几分钟，期间请勿关机。日志：\(DriverInstaller.logPath)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    /// NVIDIA 卡操作按钮组：右对齐、与版本对照行垂直居中（2026-12-12 改版）
    @ViewBuilder
    private var nvidiaButtons: some View {
        if uninstallDone {
            Text("卸载完成，重启后独显将回到纯核显状态")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.amber)
        } else if nvidiaState.hasUpdate || nvidiaState.installedVersion == nil {
            // 2026-11-22（用户报 bug）：全新机器（没装过驱动、又没检测到新版本）
            // 界面上不能只剩「检查更新」——未安装时主按钮就是「安装」。
            // 2026-12-12 改版：检查更新收进右上角刷新图标，按钮组只留安装/重装/卸载
            Button {
                beginNvidiaInstall()
            } label: {
                // 失败后就地变成「重试」：安装流程已停住、系统一个字节都没改
                Text(installPhase.isBusy && !isUninstall
                     ? installPhase.shortLabel
                     : (installPhase.isFailed && !isUninstall
                        ? "重试"
                        : (nvidiaState.hasUpdate
                           ? "下载并安装 \(nvidiaState.latestVersion ?? "")"
                           : (nvidiaState.latestVersion.map { "安装驱动 \($0)" } ?? "安装驱动"))))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.amber)
            .disabled(installPhase.isBusy)
        }

        // 重新安装 / 卸载：本机装过驱动（installedVersion 有记录）才出现，
        // 合并为一个带下拉小三角的菜单按钮（2026-12-12 用户要求）
        if nvidiaState.installedVersion != nil, !installPhase.isBusy {
            Menu {
                Button("重新安装") {
                    beginNvidiaInstall()
                }
                .disabled(nvidiaState.isChecking)
                Divider()
                Button("卸载驱动…", role: .destructive) {
                    showUninstallConfirm = true
                }
            } label: {
                Text("重新安装")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
        }
    }

    /// 卸载流程复用 DriverInstallPhase，把「安装」字样的文案替换掉
    private var phaseText: String {
        let raw = installPhase.label
        guard isUninstall else { return raw }
        return raw
            .replacingOccurrences(of: "安装中", with: "卸载中")
            .replacingOccurrences(of: "安装完成，请重启一次", with: "卸载完成，请重启一次")
            .replacingOccurrences(of: "失败：安装", with: "失败：卸载")
    }

    // MARK: - 网卡更新卡（单张，二合一包）

    private var networkUpdateCard: some View {
        let rel = networkRelease

        return Card(title: NetworkPackage.title,
                    trailing: {
                        // 状态胶囊挪到卡片标题行右上角（2026-12-12 用户改版）
                        HStack(spacing: 7) {
                            Chip(text: networkState.statusLabel,
                                 color: networkState.statusColor,
                                 filled: networkState.hasUpdate)
                            // 刷新图标：检查更新收到右上角胶囊旁（2026-12-12 用户改版）
                            Button {
                                checkNetworkNow()
                            } label: {
                                Group {
                                    if networkState.isChecking {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                }
                                .frame(width: 20, height: 18)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .disabled(networkState.isChecking || networkPhase.isBusy)
                            .help("检查更新")
                        }
                    }) {
            VStack(alignment: .leading, spacing: 12) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中（2026-12-12 用户改版）
                HStack(alignment: .center, spacing: 20) {
                    Image(systemName: "wifi")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Theme.cyan)
                        .frame(width: 46, height: 46)
                        .padding(.top, 2)

                    versionBlock(title: "已装包版本",
                                 version: networkState.installedVersion ?? NetworkUpdate.installedTag ?? "—",
                                 sub: NetworkUpdate.installedTag == nil ? "未通过 App 安装过（未记录）" : "")

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .padding(.top, 14)

                    versionBlock(                                 title: "最新",
                                 version: networkState.latestVersion ?? rel?.tag ?? "—",
                                 color: networkState.hasUpdate ? Theme.amber : Theme.txt)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    networkButtons
                }

                if case .failed(_, let message) = networkState {
                    Text("检查失败：\(message)。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 更新说明（release body 全文直接显示；老 release 没 body 不显示）
                if let notes = rel?.notes, !notes.isEmpty {
                    Divider().opacity(0.5)
                    CollapsibleNotes(title: "更新说明", markdown: notes)
                }

                if networkPhase != .idle {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if networkPhase.isBusy { ProgressView().controlSize(.small) }
                            Text(networkPhase.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(isFailed(networkPhase) ? Theme.red : Theme.dim)
                        }
                        if let p = networkPhase.progress {
                            ProgressView(value: p)
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        } else if networkPhase.isDownloading {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        }
                        if !networkLog.isEmpty {
                            Text(networkLog)
                                .font(.system(size: 9.5).monospaced())
                                .foregroundStyle(Theme.dim2)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if case .installing = networkPhase {
                            Text("安装由包内脚本执行（备份 / 替换 / 校验均由脚本负责），完成后需要重启生效。日志：\(NetworkInstaller.logPath)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - AI 组件卡（Hackintosh CUDA sm_75，随 N 卡驱动同 release 发版）

    /// AI 卡的状态签文案（复用 NetworkUpdateState，但「未加载」在这里应是「未安装」）
    private func aiStatus(_ s: NetworkUpdateState) -> (String, Color) {
        switch s {
        case .notInstalled: return ("未安装", Theme.dim2)
        default: return (s.statusLabel, s.statusColor)
        }
    }

    private func runAIInstall(tag: String) {
        center.ai = DriverInstallCenter.fresh(phase: .downloading(progress: 0))
        AIComponentInstaller.install(tag: tag) { p in
            center.ai.phase = p
        } onLog: { line in
            center.ai.log = line
        }
    }

    private func runAIUninstall() {
        center.ai = DriverInstallCenter.fresh(phase: .authorizing, isUninstall: true)
        AIComponentInstaller.uninstall { p in
            center.ai.phase = p
        } onLog: { line in
            center.ai.log = line
        }
    }

    /// 网卡卡操作按钮组：右对齐、与版本对照行垂直居中（2026-12-12 改版）
    @ViewBuilder
    private var networkButtons: some View {
        if networkState.hasUpdate || NetworkUpdate.installedTag == nil {
            // 2026-11-22（用户报 bug）：未记录安装时主按钮就是「安装驱动」
            // 2026-12-12 改版：检查更新收进右上角刷新图标，按钮组只留安装/重装
            Button {
                beginNetworkInstall()
            } label: {
                Text(networkPhase.isBusy
                     ? networkPhase.shortLabel
                     : (networkPhase.isFailed
                        ? "重试"
                        : (networkState.hasUpdate
                           ? "下载并安装 \(networkState.latestVersion ?? "")"
                           : (networkState.latestVersion.map { "安装驱动 \($0)" } ?? "安装驱动"))))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.amber)
            .disabled(networkPhase.isBusy)
        }

        // 重新安装：只有通过 App 装过一次（installedTag 有记录）才出现
        if NetworkUpdate.installedTag != nil, !networkPhase.isBusy {
            Button("重新安装") {
                if let tag = networkState.latestVersion ?? networkRelease?.tag {
                    runNetworkInstall(tag: tag)
                } else {
                    checkNetworkNow()
                }
            }
            .buttonStyle(.bordered)
            .disabled(networkPhase.isBusy)
        }
    }

    private var aiCard: some View {
        let rel = nvidiaRelease
        let aiStatusPair = aiStatus(aiState)
        // 组件只认资产：当前 release 没带 Hackintosh-cuda 资产就没有可装/可更的包
        let hasCudaAsset = !(rel?.cudaAssetURL ?? "").isEmpty

        return Card(title: AIComponentUpdate.title,
                    trailing: {
                        // 状态胶囊挪到卡片标题行右上角（2026-12-12 用户改版）
                        HStack(spacing: 7) {
                            Chip(text: aiStatusPair.0,
                                 color: aiStatusPair.1,
                                 filled: aiState.hasUpdate)
                            // 刷新图标：检查更新收到右上角胶囊旁（AI 与 N 卡同 release，联动刷新）
                            Button {
                                checkNvidiaNow()
                            } label: {
                                Group {
                                    if nvidiaState.isChecking {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                }
                                .frame(width: 20, height: 18)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .disabled(nvidiaState.isChecking || aiPhase.isBusy)
                            .help("检查更新")
                        }
                    }) {
            VStack(alignment: .leading, spacing: 12) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中（2026-12-12 用户改版）
                HStack(alignment: .center, spacing: 20) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 46, height: 46)
                        .padding(.top, 2)

                    versionBlock(title: "已装版本",
                                 version: aiState.installedVersion ?? AIComponentUpdate.installedVersion() ?? "—",
                                 sub: AIComponentUpdate.installedVersion() == nil
                                      ? "未安装（/Library/SkyOneCode 下未检测到）" : "")

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .padding(.top, 14)

                    versionBlock(                                 title: "最新",
                                 version: aiState.latestVersion ?? rel?.tag ?? "—",
                                 color: aiState.hasUpdate ? Theme.amber : Theme.txt)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    aiButtons
                }

                // 组件条目身份（卡片可容纳多个条目，当前是 Hackintosh-cuda-llama-ai 包）
                VStack(alignment: .leading, spacing: 2) {
                    Text(AIComponentUpdate.entryName)
                        .font(.system(size: 12, weight: .medium).monospaced())
                        .textSelection(.enabled)
                    Text(AIComponentUpdate.entrySub)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                }

                // 更新说明 · 组件小节（2026-12-11 用户定：同一 release 只有一份 body，
                // 发版时用「CUDA 组件」小节标题拆分，驱动卡显其余部分、这里显本节；
                // 没写该小节 = 本次不含组件变更）
                if let notes = rel?.notes, !notes.isEmpty {
                    let cudaPart = ReleaseNotesSplitter.split(notes).cuda
                    if let cudaPart, !cudaPart.isEmpty {
                        Divider().opacity(0.5)
                        CollapsibleNotes(title: "更新说明 · 组件", markdown: cudaPart)
                    } else {
                        Text("本次更新不含组件变更")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                    }
                }

                if case .failed(_, let message) = aiState {
                    // aiState 的 failed 只会来自 AIComponentUpdate.stateFromCache（无缓存 /
                    // release 未附带组件资产），不是检查网络失败——用中性提示而非红色报错
                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.amber.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if aiPhase != .idle {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if aiPhase.isBusy { ProgressView().controlSize(.small) }
                            Text(aiPhase.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(isFailed(aiPhase) ? Theme.red : Theme.dim)
                        }
                        if let p = aiPhase.progress {
                            ProgressView(value: p)
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        } else if aiPhase.isDownloading {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        }
                        if !aiLog.isEmpty {
                            Text(aiLog)
                                .font(.system(size: 9.5).monospaced())
                                .foregroundStyle(Theme.dim2)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if case .installing = aiPhase {
                            Text("安装由包内 install.sh 执行（校验 SHA256SUMS 后装到 /Library/SkyOneCode），日志：\(AIComponentUpdate.logPath)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - 通用

    /// 组件卡操作按钮组：右对齐、与版本对照行垂直居中（2026-12-12 改版）
    @ViewBuilder
    private var aiButtons: some View {
        let rel = nvidiaRelease
        // 组件只认资产：当前 release 没带 Hackintosh-cuda 资产就没有可装/可更的包
        let hasCudaAsset = !(rel?.cudaAssetURL ?? "").isEmpty

        if hasCudaAsset, aiState.hasUpdate || AIComponentUpdate.installedVersion() == nil {
            // 2026-12-12 改版：检查更新收进右上角刷新图标，按钮组只留安装/重装/卸载
            Button {
                if let tag = aiState.latestVersion ?? rel?.tag {
                    runAIInstall(tag: tag)
                } else {
                    checkNvidiaNow()   // 没有版本缓存就先查一次（AI 与 N 卡同 release）
                }
            } label: {
                Text(aiPhase.isBusy
                     ? aiPhase.shortLabel
                     : (aiPhase.isFailed
                        ? "重试"
                        : (aiState.hasUpdate
                           ? "下载并安装 \(aiState.latestVersion ?? "")"
                           : "安装 AI 组件")))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.amber)
            .disabled(aiPhase.isBusy)
        }

        // 重新安装 / 卸载组件：本机装过才出现，合并为一个带下拉小三角的菜单按钮
        if AIComponentUpdate.installedVersion() != nil, !aiPhase.isBusy {
            Menu {
                Button("重新安装") {
                    if let tag = aiState.latestVersion ?? rel?.tag {
                        runAIInstall(tag: tag)
                    } else {
                        checkNvidiaNow()
                    }
                }
                .disabled(nvidiaState.isChecking)
                Divider()
                Button("卸载组件…", role: .destructive) {
                    showAIUninstallConfirm = true
                }
            } label: {
                Text("重新安装")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
        }
    }

    private func isFailed(_ phase: DriverInstallPhase) -> Bool {
        if case .failed = phase { return true }
        return false
    }

    private func versionBlock(title: String, version: String, sub: String = "",
                              color: Color = Theme.txt) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim2)
            Text(version)
                .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .textSelection(.enabled)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 112, alignment: .leading)
    }
}
