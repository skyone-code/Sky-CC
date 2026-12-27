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

/// Triton 官方 logo（triton-lang.org，打包在 Contents/Resources/；组件卡 triton 用）。
enum TritonBrandIcon {
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "TritonLogo", withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        return img
    }()
}

struct DriversView: View {
    /// 安装进度放窗口级单例（2026-11-22 用户报 bug：切页后视图销毁，进度回到 .idle，
    /// 看起来像下载断了，其实后台还在跑；回来只剩「安装」按钮）
    @ObservedObject private var center = DriverInstallCenter.shared

    // NVIDIA 侧状态
    // 2026-12-19 性能：初始值取「上次读到的快照」（静态只算一次），避免每次
    // View struct 重建都去读盘；进入页面后 refresh() 在后台重读并回填。
    // NvidiaUpdate.installedVersion 的兜底 kmutil 已改为只用缓存，静态初始化
    // 本身也不会再起子进程。
    private static var lastNvidiaState: NvidiaUpdateState = NvidiaUpdate.stateFromCache()
    private static var lastNvidiaRelease: NvidiaRelease? = NvidiaUpdate.cachedRelease
    @State private var nvidiaState: NvidiaUpdateState = DriversView.lastNvidiaState
    @State private var nvidiaRelease: NvidiaRelease? = DriversView.lastNvidiaRelease
    @State private var showUninstallConfirm = false
    @State private var showLlamaUninstallConfirm = false
    @State private var showTorchUninstallConfirm = false
    @State private var showUserlandUninstallConfirm = false
    @State private var showTritonUninstallConfirm = false
    @State private var showTritonPythonBlocked = false
    // 2026-12-13：pytorch 安装前 Python 3.13 预检——缺就弹窗征得同意再装
    // （包内 install.sh 会静默下载 python.org 官方 3.13.16 pkg）
    @State private var showPythonInstallConfirm = false
    @State private var pendingInstallTag: String = ""

    @State private var nvidiaGate: NvidiaGateState = .ready

    // 网卡侧状态
    @State private var networkState: NetworkUpdateState = .unknown
    @State private var networkRelease: NetworkUpdate.NetworkRelease?

    // 组件侧状态（userland / llama / pytorch / triton 四张卡，各自独立 release；状态枚举与网卡同形）
    @State private var llamaState: NetworkUpdateState = .unknown
    @State private var torchState: NetworkUpdateState = .unknown
    @State private var userlandState: NetworkUpdateState = .unknown
    @State private var tritonState: NetworkUpdateState = .unknown

    /// 设备树里没有 NVIDIA 显卡时整组置灰并提示；有显卡但驱动不足时 NVIDIA/CUDA 保持可安装。
    private var nvidiaHardwarePresent: Bool { !PlatformSupport.isX15Arc && !nvidiaGate.isNoHardware }
    /// X15 KC 30 系：驱动通用保留，CUDA sm75 组件置灰并提示只适配 20 系。
    private var cudaComponentsRestricted: Bool { PlatformSupport.isNvidia30Series }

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
    private var tritonPhase: DriverInstallPhase { center.triton.phase }
    private var tritonLog: String { center.triton.log }

    // MARK: 组件卡通用分派（2026-12-14 加组件卡三时收敛：原来 llama/pytorch 各一套
    // if-else，三张卡起改走 spec.id → 状态辅助方法 + InstallCenter 槽位方法，
    // 以后加第四张组件卡只需扩 ComponentSpec + Kind 映射 + 这里两个 switch）



    /// spec → 组件卡状态（写）
    private func setComponentState(_ spec: ComponentSpec, _ st: NetworkUpdateState) {
        switch spec.id {
        case "userland": userlandState = st
        case "pytorch":  torchState = st
        case "triton":   tritonState = st
        default:         llamaState = st
        }
    }

    /// spec → 槽位通道（组件 id 必须都在 Kind 的组件映射里）
    private func componentKind(_ spec: ComponentSpec) -> DriverInstallCenter.Kind {
        DriverInstallCenter.Kind.from(componentId: spec.id) ?? .llama
    }

    var body: some View {
PageScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 2026-12-19 改版（分组列表，方案 A）：每段一张玻璃卡（与 Card 同一套
                // GlassCardSurface 底板），一项一行、行间内缩细线；版本对照 / 状态 / 操作
                // 全部收进这一行，页头右上角只留「检查全部 + 整体状态胶囊」。
                if PlatformSupport.isX15Arc {
                    // X15 Arc 不显示 NVIDIA 相关内容，后期做 Arc 适配时再补 Arc 分支。
                    driverSectionHeader("驱动", icon: "shippingbox.fill", count: 1)
                    DriverGroupCard {
                        networkRow
                    }
                } else {
                    driverSectionHeader("驱动", icon: "shippingbox.fill", count: 2)
                    DriverGroupCard {
                        if nvidiaGate.isNoHardware {
                            nvidiaRowGated
                        } else {
                            nvidiaRow
                        }
                        DriverRowDivider()
                        networkRow
                    }
                    // 组件编组：四张组件卡（各自独立 release 发版）；
                    // userland 是 CUDA 底座（llama/pytorch 链接它），排第一（2026-12-14 用户定）
                    driverSectionHeader("组件", icon: "square.stack.3d.up.fill", count: 4)
                        .padding(.top, 6)
                    DriverGroupCard {
                        if nvidiaGate.isNoHardware {
                            cudaRowsGated
                        } else {
                            componentRow(for: ComponentUpdate.userland,
                                         state: userlandState, phase: userlandPhase, log: userlandLog)
                            DriverRowDivider()
                            componentRow(for: ComponentUpdate.llama,
                                         state: llamaState, phase: llamaPhase, log: llamaLog)
                            DriverRowDivider()
                            componentRow(for: ComponentUpdate.pytorch,
                                         state: torchState, phase: torchPhase, log: torchLog)
                            DriverRowDivider()
                            componentRow(for: ComponentUpdate.triton,
                                         state: tritonState, phase: tritonPhase, log: tritonLog)
                        }
                    }
                }
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "驱动组件", sub: PlatformSupport.isX15Arc ? "网卡 · 版本对照 · 一键更新" : "NVIDIA / 网卡 / 组件 · 版本对照 · 一键安装更新", icon: "wrench.and.screwdriver") {
            HStack(spacing: 8) {
                Button {
                    checkAllNow()
                } label: {
                    Group {
                        if anyChecking {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .frame(width: 20, height: 18)
                }
                .buttonStyle(SkyMSLookHeaderButtonStyle())
                .disabled(anyChecking)
                .help("检查全部更新")

                StatusPill(text: updateCount > 0 ? "\(updateCount) 项可更新" : "全部最新",
                           color: updateCount > 0 ? Theme.blue : Theme.green,
                           dot: true)
            }
        }
        .onAppear {
            nvidiaGate = NvidiaGate.state()
            refresh()
        }
        // 装完在同一页收尾；如果当时人在别的页面，回来时 onAppear 会重新读盘，一样能对上
        .onChange(of: installPhase) { _, new in
            guard case .succeeded = new else { return }
            refresh()   // 后台重读状态（卸载干净时 stateFromCache 自己会给 .notInstalled）
            UpdateBadgeCenter.shared.refreshNvidia()
            UpdateBadgeCenter.shared.refreshComponents()
        }
        .onChange(of: networkPhase) { _, new in
            if case .succeeded = new {
                refreshNetwork()
                UpdateBadgeCenter.shared.refreshNetwork()
            }
        }
        .onChange(of: userlandPhase) { _, new in
            if case .succeeded = new {
                refreshComponent(ComponentUpdate.userland)
                UpdateBadgeCenter.shared.refreshComponents()
            }
        }
        .onChange(of: llamaPhase) { _, new in
            if case .succeeded = new {
                refreshComponent(ComponentUpdate.llama)
                UpdateBadgeCenter.shared.refreshComponents()
            }
        }
        .onChange(of: torchPhase) { _, new in
            if case .succeeded = new {
                refreshComponent(ComponentUpdate.pytorch)
                UpdateBadgeCenter.shared.refreshComponents()
            }
        }
        .onChange(of: tritonPhase) { _, new in
            if case .succeeded = new {
                refreshComponent(ComponentUpdate.triton)
                UpdateBadgeCenter.shared.refreshComponents()
            }
        }
        .confirmationDialog("确认卸载 NVIDIA 驱动？", isPresented: $showUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载驱动（重启后生效）", role: .destructive) { runUninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限执行 /Library/NullMoth/uninstall.sh：卸载四个驱动组件并删除 /Library/NullMoth。卸载后独显不再可用（回到纯核显），需要重启一次。")
        }
        .modifier(ComponentDialogsModifier(
            showLlamaUninstall: $showLlamaUninstallConfirm,
            showTorchUninstall: $showTorchUninstallConfirm,
            showTritonUninstall: $showTritonUninstallConfirm,
            showUserlandUninstall: $showUserlandUninstallConfirm,
            showPythonInstall: $showPythonInstallConfirm,
            showTritonPythonBlocked: $showTritonPythonBlocked,
            uninstall: { runComponentUninstall($0) },
            installTorch: { runComponentInstall(ComponentUpdate.pytorch, tag: pendingInstallTag) }))
    }

    private func refresh() {
        // 2026-12-19 性能：stateFromCache 会读磁盘上的 Info.plist / 版本文件 / 发布
        // 缓存，NVIDIA 在未装驱动时还会兜底跑 `kmutil showloaded`（数百 ms）。
        // 全部挪到后台线程一次读完，再整批回主线程赋值 —— 切到驱动页时主线程
        // 第一帧不再被同步 IO 卡住。
        Task.detached(priority: .userInitiated) {
            let nv = NvidiaUpdate.stateFromCache()
            let nvRel = NvidiaUpdate.cachedRelease
            let net = NetworkUpdate.stateFromCache()
            let netRel = NetworkUpdate.cachedRelease()
            let ul = ComponentUpdate.stateFromCache(ComponentUpdate.userland)
            let ll = ComponentUpdate.stateFromCache(ComponentUpdate.llama)
            let pt = ComponentUpdate.stateFromCache(ComponentUpdate.pytorch)
            let tr = ComponentUpdate.stateFromCache(ComponentUpdate.triton)
            await MainActor.run {
                DriversView.lastNvidiaState = nv
                DriversView.lastNvidiaRelease = nvRel
                nvidiaState = nv
                nvidiaRelease = nvRel
                networkState = net
                networkRelease = netRel
                userlandState = ul
                llamaState = ll
                torchState = pt
                tritonState = tr
            }
        }
        // 2026-11-14（用户要求）：去掉每 6 小时自动检查更新机制 ——
        // 只保留手动「检查更新」按钮，进页不再自动发请求。
    }

    private func refreshNvidia() {
        Task.detached(priority: .userInitiated) {
            let st = NvidiaUpdate.stateFromCache()
            let rel = NvidiaUpdate.cachedRelease
            await MainActor.run {
                nvidiaState = st
                nvidiaRelease = rel
            }
        }
    }

    private func refreshNetwork() {
        Task.detached(priority: .userInitiated) {
            let st = NetworkUpdate.stateFromCache()
            let rel = NetworkUpdate.cachedRelease()
            await MainActor.run {
                networkState = st
                networkRelease = rel
            }
        }
    }

    private func refreshComponent(_ spec: ComponentSpec) {
        Task.detached(priority: .userInitiated) {
            let st = ComponentUpdate.stateFromCache(spec)
            await MainActor.run { setComponentState(spec, st) }
        }
    }

    // MARK: - NVIDIA 检查/安装/卸载

    private func checkNvidiaNow() {
        nvidiaState = .checking
        NvidiaUpdate.fetchLatest { result in
            switch result {
            case .success(let rel):
                nvidiaRelease = rel
                refreshNvidia()
                // 2026-12-13 三独立 release：组件各查各的，驱动检查不再联动组件状态
            case .failure(let error):
                nvidiaState = .failed(installed: NvidiaUpdate.installedVersion() ?? "—",
                                      message: error.localizedDescription)
            }
            // 手动检查完刷新侧边栏「有更新」胶囊（成败都刷新）
            UpdateBadgeCenter.shared.refreshNvidia()
        } onEnrich: { rel in
            nvidiaRelease = rel
            refreshNvidia()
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
                self.refreshComponent(spec)
            case .failure(let error):
                self.setComponentState(spec, .failed(
                    installed: ComponentUpdate.installedVersion(spec) ?? "—",
                    message: error.localizedDescription))
            }
            // 手动检查完刷新侧边栏「有更新」胶囊（成败都刷新）
            UpdateBadgeCenter.shared.refreshComponents()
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
                    refreshNvidia()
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
                refreshNetwork()
            case .failure(let error):
                networkState = .failed(installed: NetworkUpdate.installedTag ?? "未记录",
                                       message: error.localizedDescription)
            }
            UpdateBadgeCenter.shared.refreshNetwork()
        } onEnrich: { rel in
            // 缓存 1 分钟过期：同 tag 后台补拉的详情到了要刷新 UI（资产地址可能变了）
            networkRelease = rel
            refreshNetwork()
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
                refreshNetwork()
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

    private func driverSectionHeader(_ title: String, icon: String, count: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Text("\(count) 项")
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.dim2)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

// MARK: - 页头状态（分组列表改版，2026-12-19 方案 A）

    /// 六个条目里处于「有更新」状态的个数（页头胶囊用）
    private var updateCount: Int {
        var n = 0
        if nvidiaHardwarePresent && nvidiaState.hasUpdate { n += 1 }
        if networkState.hasUpdate { n += 1 }
        if nvidiaHardwarePresent && !cudaComponentsRestricted {
            if userlandState.hasUpdate { n += 1 }
            if llamaState.hasUpdate { n += 1 }
            if torchState.hasUpdate { n += 1 }
            if tritonState.hasUpdate { n += 1 }
        }
        return n
    }

    private var anyChecking: Bool {
        (nvidiaHardwarePresent && nvidiaState.isChecking) || networkState.isChecking
            || (nvidiaHardwarePresent && !cudaComponentsRestricted
                && (userlandState.isChecking || llamaState.isChecking
                    || torchState.isChecking || tritonState.isChecking))
    }

    private func componentState(for spec: ComponentSpec) -> NetworkUpdateState {
        switch spec.id {
        case "userland": return userlandState
        case "pytorch":  return torchState
        case "triton":   return tritonState
        default:         return llamaState
        }
    }

    /// 页头刷新按钮：六个条目各查各的（驱动 / 组件独立 release，互不联动）
    private func checkAllNow() {
        if nvidiaHardwarePresent, !nvidiaState.isChecking { checkNvidiaNow() }
        if !networkState.isChecking { checkNetworkNow() }
        guard nvidiaHardwarePresent, !cudaComponentsRestricted else { return }
        for spec in [ComponentUpdate.userland, ComponentUpdate.llama, ComponentUpdate.pytorch, ComponentUpdate.triton] {
            if !componentState(for: spec).isChecking { checkComponentNow(spec) }
        }
    }

    /// 版本列颜色：有更新 → 琥珀；已装且最新 → 绿；其余（未安装 / 未检查）→ 灰
    private func latestColor(installed: Bool, hasUpdate: Bool) -> Color {
        if hasUpdate { return Theme.amber }
        return installed ? Theme.green : Theme.dim2
    }

    /// 检查中的小指示（版本列右边，替换状态胶囊）
    private var checkingIndicator: some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.mini)
            Text("检查中…")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim)
        }
    }

    /// 行尾「⋯」菜单（低频操作：检查更新 / 重新安装 / 卸载），外观对齐卡片标题栏图标按钮
    @ViewBuilder
    private func rowMenu<M: View>(@ViewBuilder content: () -> M) -> some View {
        Menu {
            content()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.72))
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// 行下方的说明 / 报错小字（带底边距，与进度块同节距）
    private func detailText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
    }

    // MARK: - 驱动段：NVIDIA 行 + 网卡行

    /// 设备树没有 NVIDIA 显卡：整行置灰并覆盖提示。
    private var nvidiaRowGated: some View {
        ZStack {
            nvidiaRow
                .disabled(true)
                .opacity(0.38)
            NvidiaGateOverlay(state: nvidiaGate, compact: true)
                .frame(maxWidth: 340)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
    }

    /// 设备树没有 NVIDIA 显卡：四个 CUDA 组件整组置灰并覆盖提示。
    private var cudaRowsGated: some View {
        ZStack {
            VStack(spacing: 0) {
                componentRow(for: ComponentUpdate.userland,
                             state: userlandState, phase: userlandPhase, log: userlandLog)
                DriverRowDivider()
                componentRow(for: ComponentUpdate.llama,
                             state: llamaState, phase: llamaPhase, log: llamaLog)
                DriverRowDivider()
                componentRow(for: ComponentUpdate.pytorch,
                             state: torchState, phase: torchPhase, log: torchLog)
                DriverRowDivider()
                componentRow(for: ComponentUpdate.triton,
                             state: tritonState, phase: tritonPhase, log: tritonLog)
            }
            .disabled(true)
            .opacity(0.38)

            NvidiaGateOverlay(state: nvidiaGate, compact: true)
                .frame(maxWidth: 340)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
    }

    private var nvidiaRow: some View {
        let installed = uninstallDone ? "已卸载" : (nvidiaState.installedVersion ?? "—")
        let latest = nvidiaState.latestVersion ?? nvidiaRelease?.tag ?? "—"
        let isInstalled = nvidiaState.installedVersion != nil && !uninstallDone
        let notes = nvidiaRelease?.notes
        return DriverRowView(
            title: "NVIDIA 驱动",
            desc: "NullMoth 第三方驱动 fork 修改版 · NVRM / NVAccel / NVMTLDriver",
            installed: installed,
            latest: latest,
            latestColor: uninstallDone ? Theme.amber
                : latestColor(installed: isInstalled, hasUpdate: nvidiaState.hasUpdate),
            notes: (notes?.isEmpty == false) ? notes : nil,
            icon: { nvidiaIcon },
            trailing: { nvidiaTrailing },
            detail: { nvidiaDetail }
        )
    }

    @ViewBuilder
    private var nvidiaIcon: some View {
        if let logo = NvidiaBrandIcon.image {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 30, height: 30)
        } else {
            IconGlyph(icon: "cpu", tint: Theme.purple, size: 34, corner: 9)
        }
    }

    @ViewBuilder
    private var nvidiaTrailing: some View {
        if nvidiaState.isChecking {
            checkingIndicator
        } else if uninstallDone {
            StatusPill(text: "已卸载 · 重启生效", color: Theme.amber, dot: true)
        } else if nvidiaState.hasUpdate || nvidiaState.installedVersion == nil {
            // 2026-11-22（用户报 bug）：全新机器（没装过驱动、又没检测到新版本）
            // 界面上不能只剩「检查更新」——未安装时主按钮就是「安装」。
            // 失败后就地变成「重试」：安装流程已停住、系统一个字节都没改
            Button {
                beginNvidiaInstall()
            } label: {
                Text(installPhase.isBusy && !isUninstall
                     ? installPhase.shortLabel
                     : (installPhase.isFailed && !isUninstall
                        ? "重试"
                        : (nvidiaState.hasUpdate
                           ? "更新到 \(nvidiaState.latestVersion ?? "")"
                           : (nvidiaState.latestVersion.map { "安装驱动 \($0)" } ?? "安装驱动"))))
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(installPhase.isBusy)
        } else {
            StatusPill(text: nvidiaState.statusLabel, color: nvidiaState.statusColor, dot: true)
        }
        rowMenu {
            Button("检查更新") { checkNvidiaNow() }
                .disabled(nvidiaState.isChecking || installPhase.isBusy)
            if nvidiaState.installedVersion != nil, !installPhase.isBusy, !uninstallDone {
                Divider()
                Button("重新安装") { beginNvidiaInstall() }
                    .disabled(nvidiaState.isChecking)
                Button("卸载驱动…", role: .destructive) { showUninstallConfirm = true }
            }
        }
    }

    @ViewBuilder
    private var nvidiaDetail: some View {
        if case .failed(_, let message) = nvidiaState, !uninstallDone {
            detailText("检查失败：\(message)。版本号取自本地，不影响驱动本身。",
                       color: Theme.red.opacity(0.9))
        }
        nvidiaInstallProgress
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

    /// NVIDIA 安装/卸载进度块（行内联展开，不推高整行）
    @ViewBuilder
    private var nvidiaInstallProgress: some View {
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
            .padding(.horizontal, 14)
            .padding(.bottom, 11)
        }
    }

    private var networkRow: some View {
        let rel = networkRelease
        let installed = networkState.installedVersion ?? NetworkUpdate.installedTag
        let latest = networkState.latestVersion ?? rel?.tag
        let notes = rel?.notes
        return DriverRowView(
            title: NetworkPackage.title,
            desc: "Wi-Fi + 蓝牙二合一驱动包 · AirportItlwm + BlueToolFixup",
            installed: installed ?? "—",
            latest: latest ?? "—",
            latestColor: latestColor(installed: installed != nil, hasUpdate: networkState.hasUpdate),
            notes: (notes?.isEmpty == false) ? notes : nil,
            icon: { networkIcon },
            trailing: { networkTrailing },
            detail: { networkDetail }
        )
    }

    private var networkIcon: some View {
        Image(systemName: "wifi")
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(Theme.cyan)
            .frame(width: 34, height: 34)
    }

    @ViewBuilder
    private var networkTrailing: some View {
        if networkState.isChecking {
            checkingIndicator
        } else if networkState.hasUpdate || NetworkUpdate.installedTag == nil {
            // 2026-11-22（用户报 bug）：未记录安装时主按钮就是「安装驱动」
            Button {
                beginNetworkInstall()
            } label: {
                Text(networkPhase.isBusy
                     ? networkPhase.shortLabel
                     : (networkPhase.isFailed
                        ? "重试"
                        : (networkState.hasUpdate
                           ? "更新到 \(networkState.latestVersion ?? "")"
                           : (networkState.latestVersion.map { "安装驱动 \($0)" } ?? "安装驱动"))))
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(networkPhase.isBusy)
        } else {
            StatusPill(text: networkState.statusLabel, color: networkState.statusColor, dot: true)
        }
        rowMenu {
            Button("检查更新") { checkNetworkNow() }
                .disabled(networkState.isChecking || networkPhase.isBusy)
            // 重新安装 / 卸载：只有通过 App 装过一次（installedTag 有记录）才出现；
            // 网卡二合一包不支持单独卸载，菜单项置灰保持与 NVIDIA/组件菜单一致
            if NetworkUpdate.installedTag != nil, !networkPhase.isBusy {
                Divider()
                Button("重新安装") {
                    if let tag = networkState.latestVersion ?? networkRelease?.tag {
                        runNetworkInstall(tag: tag)
                    } else {
                        checkNetworkNow()
                    }
                }
                Button("卸载驱动…", role: .destructive) {}
                    .disabled(true)
            }
        }
    }

    @ViewBuilder
    private var networkDetail: some View {
        if case .failed(_, let message) = networkState {
            detailText("检查失败：\(message)。", color: Theme.red.opacity(0.9))
        }
        networkInstallProgress
    }

    /// 网卡安装进度块（行内联）
    @ViewBuilder
    private var networkInstallProgress: some View {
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
            .padding(.horizontal, 14)
            .padding(.bottom, 11)
        }
    }

    // MARK: - 组件段（Hackintosh CUDA sm_75 可选包，各自独立 release 发版）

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
        if spec.id == "triton" {
            guard ComponentUpdate.python313Path() != nil else {
                showTritonPythonBlocked = true
                return
            }
            runComponentInstall(spec, tag: tag)
        } else if spec.id == "pytorch", ComponentUpdate.python313Path() == nil {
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

    private func componentRow(for spec: ComponentSpec,
                              state: NetworkUpdateState,
                              phase: DriverInstallPhase,
                              log: String) -> some View {
        // 组件独立 release（2026-12-13 三独立发版定案）：组件查自己的 tag
        let compRel = ComponentReleaseStore.cachedRelease(spec)
        let installed = state.installedVersion ?? ComponentUpdate.installedVersion(spec)
        // 「最新」显示的是资产名里的组件版本（如 b12921 / 2.8.0），不是 release tag
        let latest = state.latestVersion ?? compRel?.version
        let notes = compRel?.notes
        if cudaComponentsRestricted {
            // 30 系列：CUDA 组件（sm75）目前只适配 20 系。整行置灰，不提供检查/安装/卸载。
            return AnyView(
                DriverRowView(
                    title: spec.title,
                    desc: "\(spec.entrySub) · 目前只适配 20 系列",
                    installed: installed ?? "—",
                    latest: latest ?? "—",
                    latestColor: Theme.dim2,
                    notes: nil,
                    icon: { componentIcon(for: spec).frame(width: 34, height: 34) },
                    trailing: {
                        StatusPill(text: "仅适配 20 系列", color: Theme.dim2, dot: true)
                    },
                    detail: {
                        Text("当前为 30 系列显卡，CUDA 组件目前只适配 20 系列（RTX 20 / GTX 16），暂不提供安装。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.dim2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                    }
                )
                .opacity(0.55)
                .allowsHitTesting(false)
            )
        }
        return AnyView(DriverRowView(
            title: spec.title,
            desc: spec.entrySub,
            installed: installed ?? "—",
            latest: latest ?? "—",
            latestColor: latestColor(installed: installed != nil, hasUpdate: state.hasUpdate),
            notes: (notes?.isEmpty == false) ? notes : nil,
            icon: { componentIcon(for: spec).frame(width: 34, height: 34) },
            trailing: { componentTrailing(for: spec, state: state, phase: phase) },
            detail: { componentDetail(for: spec, state: state, phase: phase, log: log) }
        ))
    }

    @ViewBuilder
    private func componentTrailing(for spec: ComponentSpec,
                                   state: NetworkUpdateState,
                                   phase: DriverInstallPhase) -> some View {
        let compRel = ComponentReleaseStore.cachedRelease(spec)
        let hasAsset = !(compRel?.assetURL ?? "").isEmpty
        let installed = ComponentUpdate.installedVersion(spec)

        if state.isChecking {
            checkingIndicator
        } else if hasAsset, state.hasUpdate || installed == nil {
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
                           ? "更新到 \(state.latestVersion ?? "")"
                           : "立即安装")))
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(phase.isBusy)
        } else {
            let pair = componentStatus(state)
            StatusPill(text: pair.0, color: pair.1, dot: true)
        }

        rowMenu {
            Button("检查更新") { checkComponentNow(spec) }
                .disabled(state.isChecking || phase.isBusy)
            if installed != nil, !phase.isBusy {
                Divider()
                Button("重新安装") {
                    if let tag = compRel?.tag {
                        requestComponentInstall(spec, tag: tag)
                    } else {
                        checkComponentNow(spec)
                    }
                }
                .disabled(state.isChecking)
                Button("卸载组件…", role: .destructive) {
                    switch spec.id {
                    case "pytorch":  showTorchUninstallConfirm = true
                    case "userland": showUserlandUninstallConfirm = true
                    case "triton":   showTritonUninstallConfirm = true
                    default:         showLlamaUninstallConfirm = true
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func componentDetail(for spec: ComponentSpec,
                                 state: NetworkUpdateState,
                                 phase: DriverInstallPhase,
                                 log: String) -> some View {
        if case .failed(_, let message) = state {
            // failed 现在只会来自「尚无版本缓存」（2026-12-13 起
            // release 未附带组件资产不再走 failed，直接按无更新处理）
            detailText(message, color: Theme.amber.opacity(0.9))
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
                    Text("安装由包内 install.sh 执行（校验 SHA256SUMS 后装到 \(ComponentUpdate.installTargetLabel(spec))），日志：\(spec.logPath)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 11)
        }
    }

    /// 组件图标：llama / pytorch / userland 各用品牌 logo，未知组件走通用符号（2026-12-13 用户定）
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
        } else if spec.id == "triton", let logo = TritonBrandIcon.image {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 32, height: 32)
        } else {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.purple)
                .frame(width: 32, height: 32)
        }
    }

    private func isFailed(_ phase: DriverInstallPhase) -> Bool {
        if case .failed = phase { return true }
        return false
    }
}

// MARK: - 组件卡确认对话框（从主页面拆出，降低 SwiftUI 大表达式类型检查负担）

private struct ComponentDialogsModifier: ViewModifier {
    @Binding var showLlamaUninstall: Bool
    @Binding var showTorchUninstall: Bool
    @Binding var showTritonUninstall: Bool
    @Binding var showUserlandUninstall: Bool
    @Binding var showPythonInstall: Bool
    @Binding var showTritonPythonBlocked: Bool
    let uninstall: (ComponentSpec) -> Void
    let installTorch: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("确认卸载 \(ComponentUpdate.llama.title) 组件？", isPresented: $showLlamaUninstall,
                                titleVisibility: .visible) {
                Button("卸载组件（需管理员授权）", role: .destructive) { uninstall(ComponentUpdate.llama) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将以管理员权限删除 \(ComponentUpdate.llama.installRootPath) 整个目录。卸载后 CUDA 计算环境不可用，需要时重新安装即可恢复。")
            }
            .confirmationDialog("确认卸载 \(ComponentUpdate.pytorch.title) 组件？", isPresented: $showTorchUninstall,
                                titleVisibility: .visible) {
                Button("卸载组件（需管理员授权）", role: .destructive) { uninstall(ComponentUpdate.pytorch) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将以管理员权限运行 Python 3.13 site-packages/cuda_torch_runtime/uninstall.sh，移除 Torch-cuda-macos-x86_64 安装项；如果存在旧版 /Library/SkyOneCode/pytorch-sm75，也会一并移除。卸载后 Torch 计算环境不可用，需要时重新安装即可恢复。")
            }
            .confirmationDialog("确认卸载 \(ComponentUpdate.triton.title) 组件？", isPresented: $showTritonUninstall,
                                titleVisibility: .visible) {
                Button("卸载组件（需管理员授权）", role: .destructive) { uninstall(ComponentUpdate.triton) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将以管理员权限运行 Python 3.13 site-packages/cuda_triton_runtime/uninstall.sh，移除 Triton-cuda-macos-x86_64 安装项。卸载后 Triton 编译环境不可用，需要时重新安装即可恢复。")
            }
            .confirmationDialog("确认卸载 \(ComponentUpdate.userland.title) 组件？", isPresented: $showUserlandUninstall,
                                titleVisibility: .visible) {
                Button("卸载组件（需管理员授权）", role: .destructive) { uninstall(ComponentUpdate.userland) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("userland 是 CUDA 底座：将以管理员权限删除 \(ComponentUpdate.userland.installRootPath) 整个目录，已安装的 llama / Torch 链接的 CUDA 库会一并失效，AI 计算环境不可用；重新安装 userland（必要时连同 llama / Torch 重装）即可恢复。")
            }
            // 2026-12-13：pytorch 包是 cp313 构建，本机没有 Python 3.13 时包内安装器
            // 会静默下载 python.org 官方 3.13.16（约 67MB）装进系统——先弹窗征得同意
            .confirmationDialog("未检测到 Python 3.13", isPresented: $showPythonInstall,
                                titleVisibility: .visible) {
                Button("下载并安装 Python，继续装组件") { installTorch() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("Torch-cuda-macos-x86_64 组件需要 Python 3.13。安装过程将自动下载并静默安装 python.org 官方 Python 3.13.16（约 67MB），随后继续安装组件；装完首次使用还会联网下载 NVRTC 缓存（约 106MB）。全程需管理员授权。")
            }
            .confirmationDialog("需要 Python 3.13", isPresented: $showTritonPythonBlocked,
                                titleVisibility: .visible) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("Triton-cuda-macos-x86_64 需要本机已有 Python 3.13，但组件包不会自动下载安装 Python。请先安装 Python 3.13（或先安装 Torch-cuda-macos-x86_64 组件）后再安装 Triton-cuda-macos-x86_64。")
            }
    }
}

// MARK: - 分组列表基元（2026-12-19 驱动页方案 A）

/// 分组卡：与 Card 同一套玻璃底板（GlassCardSurface / 圆角 22），内容行自带内边距，
/// 行间用 DriverRowDivider 内缩细线分隔。
private struct DriverGroupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous),
                                   tint: SkyCCMTheme.accent))
    }
}

/// 行间分隔线：从标题文字起始处（14 内距 + 34 图标 + 12 间距）开始，不顶到图标下面
private struct DriverRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 0.7)
            .padding(.leading, 60)
            .padding(.trailing, 14)
    }
}

/// 分组列表的一行：图标 ｜ 名称 + 一行说明 ｜ 等宽版本列（已装 → 最新）｜ 更新说明胶囊 ｜ 操作区
/// 更新说明点开后在行下方内联展开（行内不常驻占高）；detail 也内联在行下方（进度 / 报错）。
private struct DriverRowView<Icon: View, Trailing: View, Detail: View>: View {
    let title: String
    let desc: String
    let installed: String
    let latest: String
    let latestColor: Color
    let notes: String?
    let icon: Icon
    let trailing: Trailing
    let detail: Detail

    @State private var showNotes = false
    @State private var hovering = false

    init(title: String, desc: String, installed: String, latest: String, latestColor: Color,
         notes: String? = nil,
         @ViewBuilder icon: () -> Icon,
         @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder detail: () -> Detail) {
        self.title = title
        self.desc = desc
        self.installed = installed
        self.latest = latest
        self.latestColor = latestColor
        self.notes = notes
        self.icon = icon()
        self.trailing = trailing()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                icon
                    .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                    Text(desc)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                // 版本列：等宽字右对齐，五行纵向对齐
                HStack(spacing: 6) {
                    Text(installed)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.txt)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                    Text(latest)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(latestColor)
                }
                .frame(width: 148, alignment: .trailing)
                .textSelection(.enabled)

                if let notes {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showNotes.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("更新说明")
                            Image(systemName: showNotes ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                    }
                    .buttonStyle(SkyMSLookCompactButtonStyle())
                    .help(notes.isEmpty ? "" : "展开 / 收起更新说明")
                }

                trailing
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hovering ? Color.primary.opacity(0.035) : Color.clear)
            .onHover { hovering = $0 }

            if showNotes, let notes {
                ReleaseNotesBlock(markdown: notes)
                    .padding(.leading, 60)
                    .padding(.trailing, 14)
                    .padding(.bottom, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            detail
        }
    }
}
