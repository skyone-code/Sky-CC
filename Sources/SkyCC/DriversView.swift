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

/// 远程条目图标（iconURL）：从仓库链接下载后缓存，加载前/失败时兜底 SF Symbol。
/// 本地 App 包不再内置品牌图标资源。
private final class RemoteIconCache {
    static let shared = RemoteIconCache()
    private var images: [String: NSImage] = [:]
    func get(_ key: String) -> NSImage? { images[key] }
    func set(_ key: String, _ image: NSImage) { images[key] = image }
}

private struct RemoteIconImage: View {
    let urlString: String
    let template: Bool
    let fallbackSymbol: String
    let fallbackTint: Color
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol.isEmpty ? "puzzlepiece.extension" : fallbackSymbol)
                    .font(.system(size: size > 30 ? 20 : 18, weight: .medium))
                    .foregroundStyle(fallbackTint)
            }
        }
        .frame(width: size, height: size)
        .task(id: urlString) {
            if let cached = RemoteIconCache.shared.get(urlString) { image = cached; return }
            guard let url = URL(string: urlString) else { return }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let img = NSImage(data: data) else { return }
                img.isTemplate = template
                RemoteIconCache.shared.set(urlString, img)
                image = img
            } catch { }
        }
    }
}

struct DriversView: View {
    /// 安装进度放窗口级单例（2026-11-22 用户报 bug：切页后视图销毁，进度回到 .idle，
    /// 看起来像下载断了，其实后台还在跑；回来只剩「安装」按钮）
    @ObservedObject private var center = DriverInstallCenter.shared
    /// 远程发布的额外组件条目（driver-components.json）
    @ObservedObject private var componentFeed = DriverComponentFeedStore.shared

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
    @State private var showTritonPythonBlocked = false
    // 2026-12-13：pytorch 安装前 Python 3.13 预检——缺就弹窗征得同意再装
    // （包内 install.sh 会静默下载 python.org 官方 3.13.16 pkg）
    @State private var showPythonInstallConfirm = false
    @State private var pendingInstallTag: String = ""

    @State private var nvidiaGate: NvidiaGateState = .ready

    // 网卡侧状态
    @State private var networkState: NetworkUpdateState = .unknown
    @State private var networkRelease: NetworkUpdate.NetworkRelease?

    // 远程组件/通用驱动条目的状态（按 id 存；页面上的卡片全部由远程清单决定）
    @State private var componentStates: [String: NetworkUpdateState] = [:]
    /// 远程条目卸载确认
    @State private var pendingRemoteUninstall: ComponentSpec?

    /// 远程 gate 判断：当前机型 + 本机是否有 N 卡
    private var hasNvidiaHardware: Bool { !nvidiaGate.isNoHardware }
    private func gateState(_ spec: ComponentSpec) -> ComponentGateState {
        spec.gateState(platform: ComponentGateEnvironment.currentPlatform,
                       hasNvidia: hasNvidiaHardware)
    }
    private var displayedDriverSpecs: [ComponentSpec] {
        componentFeed.driverSpecs.filter { !gateState($0).isHidden }
    }
    private var displayedComponentSpecs: [ComponentSpec] {
        componentFeed.componentSpecs.filter { !gateState($0).isHidden }
    }
    private var displayedAppSpecs: [ComponentSpec] {
        componentFeed.appSpecs.filter { !gateState($0).isHidden }
    }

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
        componentStates[spec.id] = st
    }

    /// spec → 槽位通道（所有远程条目统一走动态槽位，避免和本地旧槽位串状态）
    private func componentKind(_ spec: ComponentSpec) -> DriverInstallCenter.Kind {
        .component(spec.id)
    }

    var body: some View {
PageScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 2026-12-19 改版（分组列表，方案 A）：每段一张玻璃卡（与 Card 同一套
                // GlassCardSurface 底板），一项一行、行间内缩细线；版本对照 / 状态 / 操作
                // 全部收进这一行，页头右上角只留「检查全部 + 整体状态胶囊」。
                if displayedDriverSpecs.isEmpty
                    && displayedComponentSpecs.isEmpty
                    && displayedAppSpecs.isEmpty {
                    // 整页没有任何条目（含被远程 gate 隐藏的）时，不显示空栏目
                    DriverGroupCard { remoteEmptyRow("暂无条目") }
                } else {
                    if !displayedDriverSpecs.isEmpty {
                        driverSectionHeader("驱动", icon: "shippingbox.fill",
                                            count: displayedDriverSpecs.count)
                        DriverGroupCard {
                            ForEach(displayedDriverSpecs.indices, id: \.self) { idx in
                                let spec = displayedDriverSpecs[idx]
                                if idx > 0 { DriverRowDivider() }
                                gatedRow(for: spec) { driverRow(for: spec) }
                            }
                        }
                    }
                    if !displayedComponentSpecs.isEmpty {
                        driverSectionHeader("组件", icon: "square.stack.3d.up.fill",
                                            count: displayedComponentSpecs.count)
                            .padding(.top, 6)
                        DriverGroupCard {
                            componentRows
                        }
                    }
                    if !displayedAppSpecs.isEmpty {
                        driverSectionHeader("APP", icon: "arrow.down.app.fill",
                                            count: displayedAppSpecs.count)
                            .padding(.top, 6)
                        DriverGroupCard {
                            appRows
                        }
                    }
                }
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "驱动组件", sub: "驱动 / 组件 / APP · 版本对照 · 一键安装更新", icon: "wrench.and.screwdriver") {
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
            Task { await componentFeed.fetch() }
        }
        .onChange(of: componentFeed.allRemoteSpecs.map { "\($0.id):\($0.handler.rawValue)" }) { _, _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .skyccAutoUpdateCheckFinished)) { _ in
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
        .onChange(of: center.dynamicComponents) { old, new in
            // 远程组件装完 / 卸完后只在该槽位刚进入 succeeded 时刷新一次，进度刷新不触发读盘
            let finishedIDs = new.compactMap { id, slot -> String? in
                guard case .succeeded = slot.phase else { return nil }
                if let oldPhase = old[id]?.phase, case .succeeded = oldPhase { return nil }
                return id
            }
            guard !finishedIDs.isEmpty else { return }
            refreshRemoteComponents(finishedIDs)
            UpdateBadgeCenter.shared.refreshComponents()
        }
        .confirmationDialog("确认卸载 NVIDIA 驱动？", isPresented: $showUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载驱动（重启后生效）", role: .destructive) { runUninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将以管理员权限执行 /Library/NullMoth/uninstall.sh：卸载四个驱动组件并删除 /Library/NullMoth。卸载后独显不再可用（回到纯核显），需要重启一次。")
        }
        .modifier(ComponentDialogsModifier(
            showPythonInstall: $showPythonInstallConfirm,
            showTritonPythonBlocked: $showTritonPythonBlocked,
            installTorch: {
                if let spec = componentFeed.allRemoteSpecs.first(where: { $0.id == "pytorch" }) {
                    runComponentInstall(spec, tag: pendingInstallTag)
                }
            }))
        .confirmationDialog(
            "确认卸载 \(pendingRemoteUninstall?.title ?? "组件")？",
            isPresented: Binding(get: { pendingRemoteUninstall != nil },
                                 set: { if !$0 { pendingRemoteUninstall = nil } }),
            presenting: pendingRemoteUninstall
        ) { spec in
            Button(spec.isDriver ? "卸载驱动（需管理员授权）" : "卸载组件（需管理员授权）", role: .destructive) {
                pendingRemoteUninstall = nil
                runComponentUninstall(spec)
            }
            Button("取消", role: .cancel) { pendingRemoteUninstall = nil }
        } message: { spec in
            Text("将以管理员权限移除 \(spec.title)。\(componentUninstallExplanation(spec))")
        }
    }

    private func componentUninstallExplanation(_ spec: ComponentSpec) -> String {
        if let runtime = spec.pythonRuntimeDir {
            return "将运行 Python 3.13 site-packages/\(runtime)/uninstall.sh 并移除安装项。卸载后相关计算环境不可用，需要时重新安装即可恢复。"
        }
        if spec.installRootPath.isEmpty {
            return spec.isDriver ? "将移除驱动安装项并要求重启生效。" : "将移除已安装的组件。"
        }
        return "将删除 \(spec.installRootPath) 整个目录。卸载后相关环境不可用，需要时重新安装即可恢复。"
    }

    private func refresh() {
        // 2026-12-19 性能：stateFromCache 会读磁盘上的 Info.plist / 版本文件 / 发布
        // 缓存，NVIDIA 在未装驱动时还会兜底跑 `kmutil showloaded`（数百 ms）。
        // 全部挪到后台线程一次读完，再整批回主线程赋值 —— 切到驱动页时主线程
        // 第一帧不再被同步 IO 卡住。
        let scriptSpecs = componentFeed.releaseSpecs
        Task.detached(priority: .userInitiated) {
            let nv = NvidiaUpdate.stateFromCache()
            let nvRel = NvidiaUpdate.cachedRelease
            let net = NetworkUpdate.stateFromCache()
            let netRel = NetworkUpdate.cachedRelease()
            var states: [String: NetworkUpdateState] = [:]
            for spec in scriptSpecs {
                states[spec.id] = ComponentUpdate.stateFromCache(spec)
            }
            await MainActor.run {
                DriversView.lastNvidiaState = nv
                DriversView.lastNvidiaRelease = nvRel
                nvidiaState = nv
                nvidiaRelease = nvRel
                networkState = net
                networkRelease = netRel
                componentStates = states
            }
        }
        // 2026-11-14（用户要求）：去掉每 6 小时自动检查更新机制 ——
        // 只保留手动「检查更新」按钮，进页不再自动发请求。
    }

    private func refreshRemoteComponents(_ ids: [String]) {
        let wanted = componentFeed.releaseSpecs.filter { ids.contains($0.id) }
        guard !wanted.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            var states: [String: NetworkUpdateState] = [:]
            for spec in wanted {
                states[spec.id] = ComponentUpdate.stateFromCache(spec)
            }
            await MainActor.run {
                for (id, st) in states { componentStates[id] = st }
            }
        }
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

    private func specHasUpdate(_ spec: ComponentSpec) -> Bool {
        switch spec.handler {
        case .nvidia: return nvidiaState.hasUpdate
        case .network: return networkState.hasUpdate
        case .script, .app: return componentState(for: spec).hasUpdate
        }
    }

    private func specIsChecking(_ spec: ComponentSpec) -> Bool {
        switch spec.handler {
        case .nvidia: return nvidiaState.isChecking
        case .network: return networkState.isChecking
        case .script, .app: return componentState(for: spec).isChecking
        }
    }

    private var activeDisplayedSpecs: [ComponentSpec] {
        (displayedDriverSpecs + displayedComponentSpecs + displayedAppSpecs)
            .filter { gateState($0).isVisible }
    }

    private var updateCount: Int {
        activeDisplayedSpecs.filter { specHasUpdate($0) }.count
    }

    private var anyChecking: Bool {
        activeDisplayedSpecs.contains { specIsChecking($0) }
    }

    private func componentState(for spec: ComponentSpec) -> NetworkUpdateState {
        componentStates[spec.id] ?? .unknown
    }

    /// 页头刷新按钮：先刷新远程清单（60 秒缓存窗口），再按清单里的卡片各查各的
    /// （驱动 / 组件独立 release，互不联动）
    private func checkAllNow() {
        Task { @MainActor in
            await componentFeed.fetch(force: true)
            performCheckAllNow()
        }
    }

    private func performCheckAllNow() {
        for spec in activeDisplayedSpecs {
            switch spec.handler {
            case .nvidia:
                if !nvidiaState.isChecking { checkNvidiaNow() }
            case .network:
                if !networkState.isChecking { checkNetworkNow() }
            case .script, .app:
                if !componentState(for: spec).isChecking { checkComponentNow(spec) }
            }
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

    // MARK: - 驱动段 / 组件段（卡片全部来自远程清单）

    /// 远程清单为空时的占位行：不退回本地卡片，只居中显示提示，不放按钮
    private func remoteEmptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 14)
            .padding(.vertical, 24)
    }

    @ViewBuilder
    private func driverRow(for spec: ComponentSpec) -> some View {
        switch spec.handler {
        case .nvidia:
            nvidiaRow(spec: spec)
        case .network:
            networkRow(spec: spec)
        case .script, .app:
            let slot = center.slot(componentKind(spec))
            componentRow(for: spec,
                         state: componentState(for: spec),
                         phase: slot.phase,
                         log: slot.log)
        }
    }

    /// 远程 gate 显示状态：隐藏不渲染；置灰禁用整行并覆盖远程提示文案。
    @ViewBuilder
    private func gatedRow<Content: View>(for spec: ComponentSpec,
                                         @ViewBuilder content: () -> Content) -> some View {
        switch gateState(spec) {
        case .hidden:
            EmptyView()
        case .visible:
            content()
        case .disabled(let message):
            ZStack {
                content()
                    .disabled(true)
                    .opacity(0.38)
                ComponentGateOverlay(message: message)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
        }
    }

    /// 组件段全部行：按远程 components 数组顺序渲染
    @ViewBuilder
    private var componentRows: some View {
        ForEach(displayedComponentSpecs.indices, id: \.self) { idx in
            let spec = displayedComponentSpecs[idx]
            if idx > 0 { DriverRowDivider() }
            let slot = center.slot(componentKind(spec))
            gatedRow(for: spec) {
                componentRow(for: spec,
                             state: componentState(for: spec),
                             phase: slot.phase,
                             log: slot.log)
            }
        }
    }

    /// APP 组全部行：按远程 apps 数组顺序渲染
    @ViewBuilder
    private var appRows: some View {
        ForEach(displayedAppSpecs.indices, id: \.self) { idx in
            let spec = displayedAppSpecs[idx]
            if idx > 0 { DriverRowDivider() }
            let slot = center.slot(componentKind(spec))
            gatedRow(for: spec) {
                componentRow(for: spec,
                             state: componentState(for: spec),
                             phase: slot.phase,
                             log: slot.log)
            }
        }
    }

    private func nvidiaRow(spec: ComponentSpec) -> some View {
        let installed = uninstallDone ? "已卸载" : (nvidiaState.installedVersion ?? "—")
        let latest = nvidiaState.latestVersion ?? nvidiaRelease?.tag ?? "—"
        let isInstalled = nvidiaState.installedVersion != nil && !uninstallDone
        let notes = nvidiaRelease?.notes
        return DriverRowView(
            title: spec.title,
            desc: spec.entrySub,
            installed: installed,
            latest: latest,
            latestColor: uninstallDone ? Theme.amber
                : latestColor(installed: isInstalled, hasUpdate: nvidiaState.hasUpdate),
            notes: (notes?.isEmpty == false) ? notes : nil,
            icon: { nvidiaIcon(for: spec) },
            trailing: { nvidiaTrailing },
            detail: { nvidiaDetail }
        )
    }

    @ViewBuilder
    private func nvidiaIcon(for spec: ComponentSpec) -> some View {
        if let url = spec.iconURL, !url.isEmpty {
            RemoteIconImage(urlString: url, template: spec.iconTemplate,
                            fallbackSymbol: spec.iconSymbol.isEmpty ? "cpu" : spec.iconSymbol,
                            fallbackTint: spec.tint.color, size: 30)
        } else {
            IconGlyph(icon: spec.iconSymbol.isEmpty ? "cpu" : spec.iconSymbol, tint: spec.tint.color, size: 34, corner: 9)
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

    private func networkRow(spec: ComponentSpec) -> some View {
        let rel = networkRelease
        let installed = networkState.installedVersion ?? NetworkUpdate.installedTag
        let latest = networkState.latestVersion ?? rel?.tag
        let notes = rel?.notes
        return DriverRowView(
            title: spec.title,
            desc: spec.entrySub,
            installed: installed ?? "—",
            latest: latest ?? "—",
            latestColor: latestColor(installed: installed != nil, hasUpdate: networkState.hasUpdate),
            notes: (notes?.isEmpty == false) ? notes : nil,
            icon: { networkIcon(for: spec) },
            trailing: { networkTrailing },
            detail: { networkDetail }
        )
    }

    @ViewBuilder
    private func networkIcon(for spec: ComponentSpec) -> some View {
        if let url = spec.iconURL, !url.isEmpty {
            RemoteIconImage(urlString: url, template: spec.iconTemplate,
                            fallbackSymbol: spec.iconSymbol.isEmpty ? "wifi" : spec.iconSymbol,
                            fallbackTint: spec.tint.color, size: 32)
        } else {
            Image(systemName: spec.iconSymbol.isEmpty ? "wifi" : spec.iconSymbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(spec.tint.color)
                .frame(width: 34, height: 34)
        }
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
        if spec.handler == .app {
            runAppInstall(spec, tag: tag)
            return
        }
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

    private func runAppInstall(_ spec: ComponentSpec, tag: String) {
        let kind = componentKind(spec)
        center.begin(kind, fresh: DriverInstallCenter.fresh(phase: .downloading(progress: 0)))
        AppInstaller.downloadAndOpen(spec, tag: tag) { p in
            center.update(kind, phase: p)
        } onLog: { line in
            center.update(kind, log: line)
        }
    }

    /// App 的安装 / 更新 / 重新下载统一入口：没有 release 缓存时先查一次再下载
    private func beginAppDownload(_ spec: ComponentSpec) {
        let kind = componentKind(spec)
        guard !center.slot(kind).phase.isBusy else { return }
        if let rel = ComponentReleaseStore.cachedRelease(spec), !rel.assetURL.isEmpty {
            runAppInstall(spec, tag: rel.tag)
            return
        }
        setComponentState(spec, .checking)
        ComponentReleaseStore.fetchLatest(spec) { result in
            switch result {
            case .success(let rel?):
                if !rel.assetURL.isEmpty {
                    self.refreshComponent(spec)
                    self.runAppInstall(spec, tag: rel.tag)
                } else {
                    self.setComponentState(spec, .failed(
                        installed: ComponentUpdate.installedAppVersion(spec) ?? "—",
                        message: "release 里没有找到 App 安装包"))
                }
            case .success(nil):
                self.setComponentState(spec, .failed(
                    installed: ComponentUpdate.installedAppVersion(spec) ?? "—",
                    message: "还没有发布该 App 的 release"))
            case .failure(let error):
                self.setComponentState(spec, .failed(
                    installed: ComponentUpdate.installedAppVersion(spec) ?? "—",
                    message: error.localizedDescription))
            }
            UpdateBadgeCenter.shared.refreshComponents()
        }
    }

    private func runComponentUninstall(_ spec: ComponentSpec) {
        let kind = componentKind(spec)
        center.begin(kind, fresh: DriverInstallCenter.fresh(phase: .authorizing, isUninstall: true))
        // NVIDIA 驱动包卸载仍走包内自带的 /Library/NullMoth/uninstall.sh；其他驱动/组件走通用卸载
        if spec.isDriver && spec.id == "nvidia" && spec.handler == .script {
            DriverInstaller.uninstall { p in
                center.update(kind, phase: p)
            } onLog: { line in
                center.update(kind, log: line)
            }
            return
        }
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
        if spec.handler == .app {
            appTrailing(for: spec, state: state, phase: phase)
        } else {
            componentScriptTrailing(for: spec, state: state, phase: phase)
        }
    }

    /// App 卡片操作区：未安装 → 立即安装；版本不一致 → 更新到 x；一致 → 已是最新
    /// 三个点菜单保留「检查更新」和「重新下载」。
    @ViewBuilder
    private func appTrailing(for spec: ComponentSpec,
                             state: NetworkUpdateState,
                             phase: DriverInstallPhase) -> some View {
        let installed = ComponentUpdate.installedAppVersion(spec)
        if state.isChecking {
            checkingIndicator
        } else if installed == nil {
            Button {
                beginAppDownload(spec)
            } label: {
                Text(phase.isBusy ? phase.shortLabel : (phase.isFailed ? "重试" : "立即安装"))
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(phase.isBusy)
        } else if state.hasUpdate {
            Button {
                beginAppDownload(spec)
            } label: {
                Text(phase.isBusy
                     ? phase.shortLabel
                     : (phase.isFailed
                        ? "重试"
                        : "更新到 \(state.latestVersion ?? "")"))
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
            Divider()
            Button("重新下载") { beginAppDownload(spec) }
                .disabled(phase.isBusy)
        }
    }

    @ViewBuilder
    private func componentScriptTrailing(for spec: ComponentSpec,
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
                Button(spec.isDriver ? "卸载驱动…" : "卸载组件…", role: .destructive) {
                    pendingRemoteUninstall = spec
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
                    Text(spec.handler == .app
                         ? "下载到「下载」文件夹后会直接调起 dmg / pkg。"
                         : "安装由包内 install.sh 执行（校验 SHA256SUMS 后装到 \(ComponentUpdate.installTargetLabel(spec))），日志：\(spec.logPath)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 11)
        }
    }

    /// 组件图标：优先远程 iconURL 图片（本地不内置品牌图标），没有或加载失败时兜底 SF Symbol
    @ViewBuilder
    private func componentIcon(for spec: ComponentSpec) -> some View {
        if let url = spec.iconURL, !url.isEmpty {
            RemoteIconImage(urlString: url, template: spec.iconTemplate,
                            fallbackSymbol: spec.iconSymbol.isEmpty ? "puzzlepiece.extension" : spec.iconSymbol,
                            fallbackTint: spec.tint.color, size: 32)
                .frame(width: 34, height: 34)
        } else {
            Image(systemName: spec.iconSymbol.isEmpty ? "puzzlepiece.extension" : spec.iconSymbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(spec.tint.color)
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
    @Binding var showPythonInstall: Bool
    @Binding var showTritonPythonBlocked: Bool
    let installTorch: () -> Void

    func body(content: Content) -> some View {
        content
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
