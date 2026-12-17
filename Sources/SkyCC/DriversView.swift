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

/// PyTorch 官方火焰 logo（Wikimedia 的 PyTorch_logo_icon.svg，打包在
/// Contents/Resources/；2026-12-13 组件卡 pytorch 用）。同样缓存一次读取。
enum PyTorchBrandIcon {
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "PyTorchLogo", withExtension: "svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        return img
    }()
}

/// llama.cpp 官方图标（ggml-org/llama.brand 的 logo/svg/icon，打包在
/// Contents/Resources/；2026-12-13 组件卡 llama 用）。纯色填充形状，设 template
/// 后系统按浅/深外观自动取标签色，正好等同官方 icon-light / icon-dark 两变体。
enum LlamaBrandIcon {
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "LlamaLogo", withExtension: "svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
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
    @State private var showLlamaUninstallConfirm = false
    @State private var showTorchUninstallConfirm = false
    @State private var showUserlandUninstallConfirm = false
    // 2026-12-13：pytorch 安装前 Python 3.13 预检——缺就弹窗征得同意再装
    // （包内 install.sh 会静默下载 python.org 官方 3.13.16 pkg）
    @State private var showPythonInstallConfirm = false
    @State private var pendingInstallTag: String = ""

    // 网卡侧状态
    @State private var networkState: NetworkUpdateState = .unknown
    @State private var networkRelease: NetworkUpdate.NetworkRelease?

    // 组件侧状态（userland / llama / pytorch 三张卡，各自独立 release；状态枚举与网卡同形）
    @State private var llamaState: NetworkUpdateState = .unknown
    @State private var torchState: NetworkUpdateState = .unknown
    @State private var userlandState: NetworkUpdateState = .unknown

    private var installPhase: DriverInstallPhase { center.nvidia.phase }
    private var installLog: String { center.nvidia.log }
    private var isUninstall: Bool { center.nvidia.isUninstall }
    private var uninstallDone: Bool { center.nvidia.uninstallDone }

    private var networkPhase: DriverInstallPhase { center.network.phase }
    private var networkLog: String { center.network.log }

    private var llamaPhase: DriverInstallPhase { center.llama.phase }
    private var llamaLog: String { center.llama.log }
    private var torchPhase: DriverInstallPhase { center.pytorch.phase }
    private var torchLog: String { center.pytorch.log }
    private var userlandPhase: DriverInstallPhase { center.userland.phase }
    private var userlandLog: String { center.userland.log }

    // MARK: 组件卡通用分派（2026-12-14 加组件卡三时收敛：原来 llama/pytorch 各一套
    // if-else，三张卡起改走 spec.id → 状态辅助方法 + InstallCenter 槽位方法，
    // 以后加第四张组件卡只需扩 ComponentSpec + Kind 映射 + 这里两个 switch）

    /// spec → 组件卡状态（读）
    private func componentState(_ spec: ComponentSpec) -> NetworkUpdateState {
        switch spec.id {
        case "userland": return userlandState
        case "pytorch":  return torchState
        default:         return llamaState   // llama 兜底
        }
    }

    /// spec → 组件卡状态（写）
    private func setComponentState(_ spec: ComponentSpec, _ st: NetworkUpdateState) {
        switch spec.id {
        case "userland": userlandState = st
        case "pytorch":  torchState = st
        default:         llamaState = st
        }
    }

    /// spec → 槽位通道（组件 id 必须都在 Kind 的组件映射里）
    private func componentKind(_ spec: ComponentSpec) -> DriverInstallCenter.Kind {
        DriverInstallCenter.Kind.from(componentId: spec.id) ?? .llama
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 驱动编组：NVIDIA + 网卡两张更新卡
                GroupTitle(text: "驱动")
                // NVIDIA：版本对照 + 安装/卸载（更新说明并卡，与网卡卡同款）
                nvidiaHeroCard
                // 网卡：二合一包更新
                networkUpdateCard
                // 组件编组：三张组件卡（各自独立 release 发版）；
                // userland 是 CUDA 底座（llama/pytorch 链接它），排第一（2026-12-14 用户定）
                GroupTitle(text: "组件")
                componentCard(for: ComponentUpdate.userland, state: userlandState,
                       phase: userlandPhase, log: userlandLog)
                componentCard(for: ComponentUpdate.llama, state: llamaState,
                       phase: llamaPhase, log: llamaLog)
                componentCard(for: ComponentUpdate.pytorch, state: torchState,
                       phase: torchPhase, log: torchLog)
            }
            .padding(22)
        }
        .pageToolbarHeader(title: "驱动组件", sub: "NVIDIA / 网卡 / 组件 · 版本对照 · 一键安装更新", icon: "wrench.and.screwdriver")
        .onAppear(perform: refresh)
        // 装完在同一页收尾；如果当时人在别的页面，回来时 onAppear 会重新读盘，一样能对上
        .onChange(of: installPhase) { _, new in
            guard case .succeeded = new else { return }
            nvidiaState = NvidiaUpdate.stateFromCache()   // 卸载干净时它自己会给 .notInstalled
            userlandState = ComponentUpdate.stateFromCache(ComponentUpdate.userland)
            llamaState = ComponentUpdate.stateFromCache(ComponentUpdate.llama)
            torchState = ComponentUpdate.stateFromCache(ComponentUpdate.pytorch)
        }
        .onChange(of: networkPhase) { _, new in
            if case .succeeded = new { refreshNetwork() }
        }
        .onChange(of: userlandPhase) { _, new in
            if case .succeeded = new { userlandState = ComponentUpdate.stateFromCache(ComponentUpdate.userland) }
        }
        .onChange(of: llamaPhase) { _, new in
            if case .succeeded = new { llamaState = ComponentUpdate.stateFromCache(ComponentUpdate.llama) }
        }
        .onChange(of: torchPhase) { _, new in
            if case .succeeded = new { torchState = ComponentUpdate.stateFromCache(ComponentUpdate.pytorch) }
        }
        .confirmationDialog("确认卸载 NVIDIA 驱动？", isPresented: $showUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载驱动（重启后生效）", role: .destructive) { runUninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限执行 /Library/NullMoth/uninstall.sh：卸载四个驱动组件并删除 /Library/NullMoth。卸载后独显不再可用（回到纯核显），需要重启一次。")
        }
        .confirmationDialog("确认卸载 \(ComponentUpdate.llama.title) 组件？", isPresented: $showLlamaUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载组件（需管理员授权）", role: .destructive) { runComponentUninstall(ComponentUpdate.llama) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限删除 \(ComponentUpdate.llama.installRootPath) 整个目录。卸载后 CUDA 计算环境不可用，需要时重新安装即可恢复。")
        }
        .confirmationDialog("确认卸载 \(ComponentUpdate.pytorch.title) 组件？", isPresented: $showTorchUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载组件（需管理员授权）", role: .destructive) { runComponentUninstall(ComponentUpdate.pytorch) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限删除 \(ComponentUpdate.pytorch.installRootPath) 整个目录。卸载后 PyTorch 计算环境不可用，需要时重新安装即可恢复。")
        }
        .confirmationDialog("确认卸载 \(ComponentUpdate.userland.title) 组件？", isPresented: $showUserlandUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载组件（需管理员授权）", role: .destructive) { runComponentUninstall(ComponentUpdate.userland) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("userland 是 CUDA 底座：将以管理员权限删除 \(ComponentUpdate.userland.installRootPath) 整个目录，已安装的 llama / pytorch 链接的 CUDA 库会一并失效，AI 计算环境不可用；重新安装 userland（必要时连同 llama / pytorch 重装）即可恢复。")
        }
        // 2026-12-13：pytorch 包是 cp313 构建，本机没有 Python 3.13 时包内安装器
        // 会静默下载 python.org 官方 3.13.16（约 67MB）装进系统——先弹窗征得同意
        .confirmationDialog("未检测到 Python 3.13", isPresented: $showPythonInstallConfirm,
                            titleVisibility: .visible) {
            Button("下载并安装 Python，继续装组件") { runComponentInstall(ComponentUpdate.pytorch, tag: pendingInstallTag) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("PyTorch 组件需要 Python 3.13。安装过程将自动下载并静默安装 python.org 官方 Python 3.13.16（约 67MB），随后继续安装组件；装完首次使用还会联网下载 NVRTC 缓存（约 106MB）。全程需管理员授权。")
        }
    }

    private func refresh() {
        refreshNvidia()
        refreshNetwork()
        userlandState = ComponentUpdate.stateFromCache(ComponentUpdate.userland)
        llamaState = ComponentUpdate.stateFromCache(ComponentUpdate.llama)
        torchState = ComponentUpdate.stateFromCache(ComponentUpdate.pytorch)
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
                // 2026-12-13 三独立 release：组件各查各的，驱动检查不再联动组件状态
            case .failure(let error):
                nvidiaState = .failed(installed: NvidiaUpdate.installedVersion() ?? "—",
                                      message: error.localizedDescription)
            }
            // 手动检查完刷新侧边栏「有更新」胶囊（成败都刷新）
            UpdateBadgeCenter.shared.refreshNvidia()
        } onEnrich: { rel in
            nvidiaRelease = rel
            nvidiaState = NvidiaUpdate.stateFromCache()
            UpdateBadgeCenter.shared.refreshNvidia()
        }
    }

    /// 组件独立检查更新（2026-12-13 三独立发版定案）：查组件自己的 release，
    /// 与驱动检查互不联动
    private func checkComponentNow(_ spec: ComponentSpec) {
        setComponentState(spec, .checking)
        ComponentReleaseStore.fetchLatest(spec) { result in
            switch result {
            case .success:
                self.setComponentState(spec, ComponentUpdate.stateFromCache(spec))
            case .failure(let error):
                self.setComponentState(spec, .failed(
                    installed: ComponentUpdate.installedVersion(spec) ?? "—",
                    message: error.localizedDescription))
            }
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
                    .buttonStyle(SkyMSLookHeaderButtonStyle())
                    .disabled(nvidiaState.isChecking || installPhase.isBusy)
                    .help("检查更新")
                }
            }) {
            VStack(alignment: .leading, spacing: 8) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中；紧凑卡片行
                HStack(alignment: .center, spacing: 14) {
                    // NVIDIA 绿眼 logo（用户要求，原页面没有图标）
                    if let logo = NvidiaBrandIcon.image {
                        Image(nsImage: logo)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 32, height: 32)
                    }
                    HStack(alignment: .center, spacing: 10) {
                        versionBlock(title: "已安装",
                                     version: uninstallDone ? "已卸载"
                                              : (nvidiaState.installedVersion ?? "—"),
                                     sub: uninstallDone ? "重启后生效"
                                          : (nvidiaState.installedVersion == nil ? "未检测到驱动" : ""),
                                     color: uninstallDone ? Theme.amber : Theme.txt)

                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .frame(width: 16)

                        versionBlock(title: "最新",
                                     version: nvidiaState.latestVersion ?? nvidiaRelease?.tag ?? "—",
                                     color: nvidiaState.hasUpdate ? Theme.amber : Theme.txt)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .skyMSInnerPanel(radius: 10)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    nvidiaButtons
                }

                identityLine("官方独显驱动", "NVRM / NVAccel / NVMTLDriver.bundle")

                if case .failed(_, let message) = nvidiaState, !uninstallDone {
                    Text("检查失败：\(message)。版本号取自本地，不影响驱动本身。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 更新说明并卡（2026-12-11 用户要求：与网卡卡一致，不再单独一张卡）。
                // 2026-12-13 三独立 release 后不再拆块——驱动 release 的 body 本来
                // 就是驱动一块，全文直显
                if let notes = nvidiaRelease?.notes, !notes.isEmpty {
                    CollapsibleNotes(title: "更新说明", markdown: notes)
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
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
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
                            .buttonStyle(SkyMSLookHeaderButtonStyle())
                            .disabled(networkState.isChecking || networkPhase.isBusy)
                            .help("检查更新")
                        }
                    }) {
            VStack(alignment: .leading, spacing: 8) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中；紧凑卡片行
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "wifi")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.cyan)
                        .frame(width: 32, height: 32)

                    HStack(alignment: .center, spacing: 10) {
                        versionBlock(title: "已装包版本",
                                     version: networkState.installedVersion ?? NetworkUpdate.installedTag ?? "—",
                                     sub: NetworkUpdate.installedTag == nil ? "未通过 App 安装过（未记录）" : "")

                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .frame(width: 16)

                        versionBlock(title: "最新",
                                     version: networkState.latestVersion ?? rel?.tag ?? "—",
                                     color: networkState.hasUpdate ? Theme.amber : Theme.txt)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .skyMSInnerPanel(radius: 10)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    networkButtons
                }

                identityLine("Wi-Fi + 蓝牙二合一驱动包", "AirportItlwm + BlueToolFixup")

                if case .failed(_, let message) = networkState {
                    Text("检查失败：\(message)。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 更新说明（release body 全文直接显示；老 release 没 body 不显示）
                if let notes = rel?.notes, !notes.isEmpty {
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

    // MARK: - 组件卡（Hackintosh CUDA sm_75 可选包，各自独立 release 发版）

    /// AI 卡的状态签文案（复用 NetworkUpdateState，但「未加载」在这里应是「未安装」）
    private func componentStatus(_ s: NetworkUpdateState) -> (String, Color) {
        switch s {
        case .notInstalled: return ("未安装", Theme.dim2)
        default: return (s.statusLabel, s.statusColor)
        }
    }

    /// 安装入口拦截：pytorch 需要 CPython 3.13（cp313 构建），本机没有时
    /// 包内 install.sh 会静默下载 python.org 官方 3.13.16 pkg——先弹窗征得同意。
    /// llama 无此依赖，直接装。
    private func requestComponentInstall(_ spec: ComponentSpec, tag: String) {
        if spec.id == "pytorch", ComponentUpdate.python313Path() == nil {
            pendingInstallTag = tag
            showPythonInstallConfirm = true
        } else {
            runComponentInstall(spec, tag: tag)
        }
    }

    private func runComponentInstall(_ spec: ComponentSpec, tag: String) {
        let kind = componentKind(spec)
        center.begin(kind, fresh: DriverInstallCenter.fresh(phase: .downloading(progress: 0)))
        ComponentInstaller.install(spec, tag: tag) { p in
            center.update(kind, phase: p)
        } onLog: { line in
            center.update(kind, log: line)
        }
    }

    private func runComponentUninstall(_ spec: ComponentSpec) {
        let kind = componentKind(spec)
        center.begin(kind, fresh: DriverInstallCenter.fresh(phase: .authorizing, isUninstall: true))
        ComponentInstaller.uninstall(spec) { p in
            center.update(kind, phase: p)
        } onLog: { line in
            center.update(kind, log: line)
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
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .tint(Theme.amber)
            .disabled(networkPhase.isBusy)
        }

        // 重新安装 / 卸载：只有通过 App 装过一次（installedTag 有记录）才出现；
        // 网卡二合一包不支持单独卸载，菜单项置灰保持与 NVIDIA/组件菜单一致
        if NetworkUpdate.installedTag != nil, !networkPhase.isBusy {
            Menu {
                Button("重新安装") {
                    if let tag = networkState.latestVersion ?? networkRelease?.tag {
                        runNetworkInstall(tag: tag)
                    } else {
                        checkNetworkNow()
                    }
                }
                Divider()
                Button("卸载驱动…", role: .destructive) {}
                    .disabled(true)
            } label: {
                Text("重新安装")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
        }
    }

    private func componentCard(for spec: ComponentSpec,
                        state: NetworkUpdateState,
                        phase: DriverInstallPhase,
                        log: String) -> some View {
        let componentStatusPair = componentStatus(state)
        // 组件独立 release（2026-12-13 三独立发版定案）：组件查自己的 tag
        let compRel = ComponentReleaseStore.cachedRelease(spec)
        let hasAsset = !(compRel?.assetURL ?? "").isEmpty
        // 「最新」显示的是资产名里的组件版本（如 b12921 / 2.8.0），不是 release tag
        let latestDisplay = state.latestVersion ?? compRel?.version ?? "—"

        return Card(title: spec.title,
                    trailing: {
                        // 状态胶囊挪到卡片标题行右上角（2026-12-12 用户改版）
                        HStack(spacing: 7) {
                            Chip(text: componentStatusPair.0,
                                 color: componentStatusPair.1,
                                 filled: state.hasUpdate)
                            // 刷新图标：检查更新收进右上角胶囊旁（组件独立 release，各查各的）
                            Button {
                                checkComponentNow(spec)
                            } label: {
                                Group {
                                    if state.isChecking {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                }
                                .frame(width: 20, height: 18)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SkyMSLookHeaderButtonStyle())
                            .disabled(state.isChecking || phase.isBusy)
                            .help("检查更新")
                        }
                    }) {
            VStack(alignment: .leading, spacing: 8) {
                // 版本对照与操作按钮同一行，按钮右对齐、行内垂直居中；紧凑卡片行
                HStack(alignment: .center, spacing: 14) {
                    componentIcon(for: spec)

                    HStack(alignment: .center, spacing: 10) {
                        versionBlock(title: "已装版本",
                                     version: state.installedVersion ?? ComponentUpdate.installedVersion(spec) ?? "—",
                                     sub: ComponentUpdate.installedVersion(spec) == nil
                                          ? "未安装（/Library/SkyOneCode 下未检测到）" : "")

                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .frame(width: 16)

                        versionBlock(title: "最新",
                                     version: latestDisplay,
                                     color: state.hasUpdate ? Theme.amber : Theme.txt)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .skyMSInnerPanel(radius: 10)

                    Spacer(minLength: 12)

                    // 操作按钮组：右对齐（2026-12-12 用户改版）
                    componentButtons(for: spec, state: state, phase: phase, hasAsset: hasAsset)
                }

                // 组件条目身份：收成一行辅助说明，避免把卡片撑高
                HStack(spacing: 6) {
                    Text(spec.entryName)
                        .font(.system(size: 10.5, weight: .medium).monospaced())
                        .foregroundStyle(Theme.dim)
                        .textSelection(.enabled)
                    Text("·").font(.system(size: 10)).foregroundStyle(Theme.dim2)
                    Text(spec.entrySub)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }

                // 更新说明（2026-12-13 三独立 release：组件 release 的 body 全文直显，
                // 不再拆块；没查过 = 不显示）
                if let notes = compRel?.notes, !notes.isEmpty {
                    CollapsibleNotes(title: "更新说明", markdown: notes)
                }

                if case .failed(_, let message) = state {
                    // failed 现在只会来自「尚无版本缓存」（2026-12-13 起
                    // release 未附带组件资产不再走 failed，直接按无更新处理）
                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.amber.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if phase != .idle {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if phase.isBusy { ProgressView().controlSize(.small) }
                            Text(phase.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(isFailed(phase) ? Theme.red : Theme.dim)
                        }
                        if let p = phase.progress {
                            ProgressView(value: p)
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        } else if phase.isDownloading {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(Theme.blue)
                        }
                        if !log.isEmpty {
                            Text(log)
                                .font(.system(size: 9.5).monospaced())
                                .foregroundStyle(Theme.dim2)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if case .installing = phase {
                            Text("安装由包内 install.sh 执行（校验 SHA256SUMS 后装到 /Library/SkyOneCode），日志：\(spec.logPath)")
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

    /// 组件卡图标：llama / pytorch / userland 各用品牌 logo，未知组件走通用符号（2026-12-13 用户定）
    @ViewBuilder
    private func componentIcon(for spec: ComponentSpec) -> some View {
        if spec.id == "pytorch", let logo = PyTorchBrandIcon.image {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        } else if spec.id == "llama", let logo = LlamaBrandIcon.image {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        } else if spec.id == "userland", let logo = NvidiaBrandIcon.image {
            // CUDA 用户态底座（2026-12-14 用户定）：用库里的 NVIDIA 图标
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        } else {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.purple)
                .frame(width: 32, height: 32)
        }
    }

    // MARK: - 通用

    /// 组件卡操作按钮组：右对齐、与版本对照行垂直居中（2026-12-12 改版）
    @ViewBuilder
    private func componentButtons(for spec: ComponentSpec,
                           state: NetworkUpdateState,
                           phase: DriverInstallPhase,
                           hasAsset: Bool) -> some View {
        let compRel = ComponentReleaseStore.cachedRelease(spec)
        let installed = ComponentUpdate.installedVersion(spec)

        if hasAsset, state.hasUpdate || installed == nil {
            // 2026-12-12 改版：检查更新收进右上角刷新图标，按钮组只留安装/重装/卸载
            Button {
                if let tag = compRel?.tag {
                    requestComponentInstall(spec, tag: tag)
                } else {
                    checkComponentNow(spec)   // 没有版本缓存就先查一次（组件独立 release）
                }
            } label: {
                Text(phase.isBusy
                     ? phase.shortLabel
                     : (phase.isFailed
                        ? "重试"
                        : (state.hasUpdate
                           ? "下载并安装 \(state.latestVersion ?? "")"
                           : "立即安装")))
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .tint(Theme.amber)
            .disabled(phase.isBusy)
        }

        // 重新安装 / 卸载组件：本机装过才出现，合并为一个带下拉小三角的菜单按钮
        if installed != nil, !phase.isBusy {
            Menu {
                Button("重新安装") {
                    if let tag = compRel?.tag {
                        requestComponentInstall(spec, tag: tag)
                    } else {
                        checkComponentNow(spec)
                    }
                }
                .disabled(state.isChecking)
                Divider()
                Button("卸载组件…", role: .destructive) {
                    switch spec.id {
                    case "pytorch":  showTorchUninstallConfirm = true
                    case "userland": showUserlandUninstallConfirm = true
                    default:         showLlamaUninstallConfirm = true
                    }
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
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
            Text(version)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .textSelection(.enabled)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
        }
        .frame(alignment: .leading)
    }

    /// 驱动卡第二行身份说明（和组件卡的「条目名 · 说明」同节奏，填补空旷感）。
    private func identityLine(_ primary: String, _ secondary: String) -> some View {
        HStack(spacing: 6) {
            Text(primary)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
            Text("·").font(.system(size: 10)).foregroundStyle(Theme.dim2)
            Text(secondary)
                .font(.system(size: 10))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
        }
    }
}
