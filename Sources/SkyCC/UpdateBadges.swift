//
//  UpdateBadges.swift
//  Sky CC —— 侧边栏「有更新」胶囊 + 全局自动检查后的徽标状态
//
//  2026-12-06（用户要求）：NVIDIA 驱动 / 网卡驱动 / 设置 三个标签页后面，
//  当前不是最新版本时显示「有更新」胶囊。
//  2026-12-29 起由 UpdateScheduler 统一每 6 小时检查一次全部更新，本中心
//  负责执行远程条目检查并在检查完成后刷新徽标状态。
//
//  性能（2026-11-17 性能自查的既训）：RootView / navRow **不订阅**本中心，
//  胶囊抽成独立视图自己订阅 @ObservedObject —— 徽标状态一天最多变几次，
//  不让 RootView 的 body 为它重算。
//

import Foundation
import SwiftUI

/// 三个更新源
enum UpdateBadgeKind {
    case nvidia      // NVIDIA 驱动：NullMoth 驱动包有新版本
    case network     // 网卡驱动：Wi-Fi/BT 驱动包有新版本
    case app         // 设置页：Sky CC 自身有新版本
    case drivers     // 「驱动组件」合并页（2026-12-11）：任一驱动有更新就亮

    /// 侧边栏页 → 徽标种类（其余页无徽标）
    init?(_ page: RootView.Page) {
        switch page {
        case .drivers:  self = .drivers
        case .settings: self = .app
        default:        return nil
        }
    }
}

final class UpdateBadgeCenter: ObservableObject {
    static let shared = UpdateBadgeCenter()
    private init() {}

    @Published private(set) var nvidiaHasUpdate = false
    @Published private(set) var networkHasUpdate = false
    /// 三个独立组件（userland / llama / pytorch，2026-12-13 三独立发版）任一有更新
    @Published private(set) var componentsHaveUpdate = false
    @Published private(set) var appHasUpdate = false

    func hasUpdate(_ kind: UpdateBadgeKind) -> Bool {
        switch kind {
        case .nvidia:   return nvidiaHasUpdate
        case .network:  return networkHasUpdate
        case .drivers:  return nvidiaHasUpdate || networkHasUpdate || componentsHaveUpdate
        case .app:      return appHasUpdate
        }
    }

    // MARK: - 6 小时自动检查（由 UpdateScheduler 触发；手动刷新不改变这个节奏）

    /// 自动检查全部远程条目（App 自身检查由 UpdateScheduler 调 AppUpdater，完成后回调刷新徽标）。
    /// completion 在主线程调用。
    func runAutoChecks(completion: @escaping () -> Void) {
        refreshFromCache()
        let group = DispatchGroup()

        let feed = DriverComponentFeedStore.shared
        // 兼容旧配置：仍使用专用后端的 nvidia / network 条目（按远程 gate 判断当前机型是否启用）
        if let spec = feed.nvidiaSpec, spec.gateState().isVisible {
            group.enter()
            NvidiaUpdate.fetchLatest { _ in
                DispatchQueue.main.async { self.refreshNvidia() }
                group.leave()
            }
        }
        if let spec = feed.networkSpec, spec.gateState().isVisible {
            group.enter()
            NetworkUpdate.fetchLatest { _ in
                DispatchQueue.main.async { self.refreshNetwork() }
                group.leave()
            } onEnrich: { _ in
                DispatchQueue.main.async { self.refreshNetwork() }
            }
        }
        // 远程清单里的驱动 / 组件 / APP 各自独立 release：只检查当前机型可见且未置灰的条目
        let specs = feed.releaseSpecs.filter { $0.gateState().isVisible }
        for spec in specs {
            group.enter()
            ComponentReleaseStore.fetchLatest(spec) { _ in
                DispatchQueue.main.async { self.refreshComponents() }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.refreshFromCache()
            completion()
        }
    }

    // MARK: - 徽标刷新（不发网络请求，用缓存 + 本地版本算）

    /// NVIDIA：available 才亮；notInstalled / unknown（没查过）不亮
    func refreshNvidia() {
        guard let spec = DriverComponentFeedStore.shared.nvidiaSpec,
              spec.gateState().isVisible else {
            nvidiaHasUpdate = false
            return
        }
        nvidiaHasUpdate = NvidiaUpdate.stateFromCache().hasUpdate
    }

    /// 网卡：available 才亮。本机没有包版本记录（「未记录」）时不亮 ——
    /// 那是「还没装过」，不是「不是最新」（用户口径：不是最新版本才显示）
    func refreshNetwork() {
        guard let spec = DriverComponentFeedStore.shared.networkSpec,
              spec.gateState().isVisible,
              NetworkUpdate.installedTag != nil else {
            networkHasUpdate = false
            return
        }
        if case .available = NetworkUpdate.stateFromCache() {
            networkHasUpdate = true
        } else {
            networkHasUpdate = false
        }
    }

    /// 组件（内置 userland / llama / Cuda-torch / Cuda-triton + 远程追加组件）：任一 available 才亮；
    /// 没装 / 没查过不亮（口径与网卡一致：不是最新版本才提示）
    func refreshComponents() {
        let specs = DriverComponentFeedStore.shared.releaseSpecs.filter { $0.gateState().isVisible }
        componentsHaveUpdate = specs.contains { ComponentUpdate.stateFromCache($0).hasUpdate }
    }

    /// App 自更新：AppUpdater 拿到新版本信息后亮（手动/静默检查完成都会回调这里）
    func refreshApp() {
        appHasUpdate = AppUpdater.shared.updateInfo != nil
    }

    /// 全部按本地缓存刷新（启动时先摆一次）
    func refreshFromCache() {
        refreshNvidia()
        refreshNetwork()
        refreshComponents()
        refreshApp()
    }
}

/// 侧边栏「有更新」胶囊：独立视图自己订阅徽标中心，RootView 零负担。
/// 选中行的胶囊文字反白（蓝色高亮底），未选中用琥珀色。
struct SidebarUpdateBadge: View {
    @ObservedObject private var center = UpdateBadgeCenter.shared
    let kind: UpdateBadgeKind
    let selected: Bool

    var body: some View {
        if center.hasUpdate(kind) {
            Text("有更新")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(selected ? Color.white : Theme.amber)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(Theme.amber.opacity(selected ? 0.45 : 0.16),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(
                    selected ? Color.white.opacity(0.5) : Theme.amber.opacity(0.4),
                    lineWidth: 0.8))
                .help("有可用的新版本 · 每 6 小时自动检查一次")
        }
    }
}
