//
//  UpdateBadges.swift
//  Sky CC —— 侧边栏「有更新」胶囊 + 三个更新源的每日静默检查
//
//  2026-12-06（用户要求）：NVIDIA 驱动 / 网卡驱动 / 设置 三个标签页后面，
//  当前不是最新版本时显示「有更新」胶囊；三个更新源**每天只自动检查一次**。
//
//  为什么需要独立的每日检查：驱动页的进页自动检查 2026-11-14 已按用户要求
//  删除（只留手动按钮），不打开页面就永远不会有检查结果；App 自更新已有
//  24 小时节流的启动静默检查（AppUpdater.launchSilentCheck）。本中心补上
//  两个驱动的每日自动检查，并统一持有三个徽标的状态。
//
//  节流口径与 AppUpdater 一致：24 小时内不联网；失败（断网/超时）2 小时后
//  允许重试，避免一次失败整天不查。手动「检查更新」不受影响——驱动页 /
//  更新弹窗检查完成后会回调本中心刷新徽标。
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

    // MARK: - 每日检查节流（口径对齐 AppUpdater：24h 一次，失败 2h 后重试）

    private enum ThrottleKeys {
        static let lastDailyCheck = "SkyCC.badges.lastDailyCheckAt"
    }
    private static let dailyInterval: TimeInterval = 24 * 3600
    private static let retryAfterFailure: TimeInterval = 2 * 3600

    private static func due(now: Date = Date()) -> Bool {
        let last = UserDefaults.standard.double(forKey: ThrottleKeys.lastDailyCheck)
        guard last > 0 else { return true }
        return now.timeIntervalSince1970 - last >= dailyInterval
    }

    private static func mark(failed: Bool, now: Date = Date()) {
        let stamp = failed ? now.timeIntervalSince1970 - (dailyInterval - retryAfterFailure)
                           : now.timeIntervalSince1970
        UserDefaults.standard.set(stamp, forKey: ThrottleKeys.lastDailyCheck)
    }

    private var launched = false

    /// App 启动时调用一次（RootUpdateOverlays 的 .task）：先按缓存把三个徽标
    /// 摆正（零网络），到节流窗口了再延迟 12 秒联网查两个驱动——错开 App 自更新
    /// 那一枪（5 秒）与启动期的后端连接。
    func launchDailyChecks() {
        guard !launched else { return }
        launched = true
        refreshFromCache()
        guard Self.due() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            self?.runNetworkChecks()
        }
    }

    /// 联网检查两个驱动（app 自身的检查由 AppUpdater 自己跑，完成后回调刷新）
    private func runNetworkChecks() {
        final class FailureFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func mark() { lock.lock(); value = true; lock.unlock() }
            var failed: Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let failures = FailureFlag()
        let group = DispatchGroup()

        if !PlatformSupport.isX15Arc {
            group.enter()
            NvidiaUpdate.fetchLatest { result in
                if case .failure = result { failures.mark() }
                DispatchQueue.main.async { self.refreshNvidia() }
                group.leave()
            }
        }
        group.enter()
        NetworkUpdate.fetchLatest { result in
            if case .failure = result { failures.mark() }
            DispatchQueue.main.async { self.refreshNetwork() }
            group.leave()
        } onEnrich: { _ in
            // 缓存 1 分钟过期：同 tag 补拉的详情到了，徽标状态跟着刷新
            DispatchQueue.main.async { self.refreshNetwork() }
        }
        // 四个组件各自独立 release：各查各的，任一有更新都亮「驱动组件」徽标
        // X15 Arc 无 NVIDIA 独显、X15 KC 30 系组件目前置灰，都不再检查组件更新。
        if !PlatformSupport.isX15Arc && !PlatformSupport.isNvidia30Series {
            for spec in [ComponentUpdate.userland, ComponentUpdate.llama, ComponentUpdate.pytorch, ComponentUpdate.triton] {
                group.enter()
                ComponentReleaseStore.fetchLatest(spec) { result in
                    if case .failure = result { failures.mark() }
                    DispatchQueue.main.async { self.refreshComponents() }
                    group.leave()
                }
            }
        }
        // 直接强引用 self：本中心是单例，闭包又是一次性的，不存在循环引用
        group.notify(queue: .main) {
            Self.mark(failed: failures.failed)
        }
    }

    // MARK: - 徽标刷新（不发网络请求，用缓存 + 本地版本算）

    /// NVIDIA：available 才亮；notInstalled / unknown（没查过）不亮
    func refreshNvidia() {
        if PlatformSupport.isX15Arc {
            nvidiaHasUpdate = false
            return
        }
        nvidiaHasUpdate = NvidiaUpdate.stateFromCache().hasUpdate
    }

    /// 网卡：available 才亮。本机没有包版本记录（「未记录」）时不亮 ——
    /// 那是「还没装过」，不是「不是最新」（用户口径：不是最新版本才显示）
    func refreshNetwork() {
        if NetworkUpdate.installedTag == nil {
            networkHasUpdate = false
            return
        }
        if case .available = NetworkUpdate.stateFromCache() {
            networkHasUpdate = true
        } else {
            networkHasUpdate = false
        }
    }

    /// 组件（Hackintosh-cuda-userland / llama / Cuda-torch / Cuda-triton）：任一组件 available 才亮；
    /// 没装 / 没查过不亮（口径与网卡一致：不是最新版本才提示）
    func refreshComponents() {
        if PlatformSupport.isX15Arc || PlatformSupport.isNvidia30Series {
            componentsHaveUpdate = false
            return
        }
        let specs = [ComponentUpdate.userland, ComponentUpdate.llama, ComponentUpdate.pytorch, ComponentUpdate.triton]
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
                .help("有可用的新版本 · 每天自动检查一次")
        }
    }
}
