//
//  UpdateScheduler.swift
//  Sky CC —— 全局 6 小时自动检查更新调度
//
//  统一时间口径：
//   · 手动点击刷新：同一来源 60 秒内直接返回本地缓存，不重复联网；
//   · 自动检查：App 启动后全局定时器每 6 小时检查一次（后台运行也生效），
//     包含驱动组件远程清单、全部驱动/组件/APP 卡片、SkyCC 自身更新、尝鲜体验；
//   · 自动检查时间持久化保存，重启或休眠唤醒后按时间戳补查，不会重复启动检查；
//   · 手动刷新不改变自动检查节奏。
//

import Foundation
import Dispatch

extension Notification.Name {
    /// 一轮自动检查完成后发出；已打开的驱动组件页收到后按缓存刷新行状态
    static let skyccAutoUpdateCheckFinished = Notification.Name("SkyCC.autoUpdateCheckFinished")
}

enum UpdateCadence {
    /// 手动刷新缓存窗口：60 秒内无论点多少次刷新都直接返回缓存
    static let manualCacheTTL: TimeInterval = 60
    /// 自动检查间隔：6 小时
    static let autoInterval: TimeInterval = 6 * 3600
}

final class UpdateScheduler {
    static let shared = UpdateScheduler()
    private init() {}

    private let defaults = UserDefaults.standard
    private let lastAutoCheckKey = "SkyCC.updater.lastAutoAllCheckAt"
    private let tickInterval: TimeInterval = 60

    private var timer: DispatchSourceTimer?
    private var launched = false
    private var running = false

    /// App 启动时调用一次：先按缓存刷新侧边栏徽标，再延迟 12 秒进入定时检查
    func start() {
        guard !launched else { return }
        launched = true
        DispatchQueue.main.async {
            UpdateBadgeCenter.shared.refreshFromCache()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            UpdateNotificationCenter.shared.requestAuthorizationIfNeeded()
        }
        Task {
            await GitHubProxy.refreshRemoteIfNeeded(force: false)
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 12, repeating: tickInterval, leeway: .seconds(15))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer?.cancel()
        self.timer = timer
        timer.resume()
    }

    private func tick() {
        let last = defaults.double(forKey: lastAutoCheckKey)
        let now = Date().timeIntervalSince1970
        if last > 0, now - last < UpdateCadence.autoInterval { return }
        runAutoCheck()
    }

    private func runAutoCheck() {
        guard !running else { return }
        running = true
        defaults.set(Date().timeIntervalSince1970, forKey: lastAutoCheckKey)

        Task { @MainActor in
            // 0) 刷新远程 GitHub 代理配置（6 小时一次，失败沿用缓存/内置默认）
            await GitHubProxy.refreshRemoteIfNeeded(force: false)

            // 1) 远程清单（1 分钟缓存窗口内直接返回缓存）
            await DriverComponentFeedStore.shared.fetch(force: true)

            // 2) 全部驱动 / 组件 / APP 卡片
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                UpdateBadgeCenter.shared.runAutoChecks {
                    continuation.resume()
                }
            }

            // 3) SkyCC 自身更新（静默，有更新才弹确认框）
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                AppUpdater.shared.check(silent: true) {
                    continuation.resume()
                }
            }

            // 4) 尝鲜体验（列表 + 公告）
            await TrialCenterStore.shared.autoCheck()

            UpdateBadgeCenter.shared.refreshFromCache()
            // 5) 系统通知：逐条说明哪个驱动 / 组件 / APP / SkyCC 有更新
            UpdateNotificationCenter.shared.notifyAvailableUpdates()
            NotificationCenter.default.post(name: .skyccAutoUpdateCheckFinished, object: nil)
            self.running = false
        }
    }
}
