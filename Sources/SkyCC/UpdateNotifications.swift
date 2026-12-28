//
//  UpdateNotifications.swift
//  Sky CC —— 系统更新通知（UserNotifications）
//
//  自动检查结束后，把「哪个分组 / 哪个条目 / 已装版本 → 最新版本」逐条推成
//  系统通知。按「条目标识 + 最新版本」去重：同一个最新版本只通知一次，
//  出了新版本才再通知；更新装好后记录清理，下次再出现可更新仍会通知。
//

import Foundation
import AppKit
import UserNotifications

final class UpdateNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateNotificationCenter()

    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private let notifiedKey = "SkyCC.notify.notifiedUpdateVersions.v1"
    private let lock = NSLock()
    private var notified: [String: String] = [:]

    private override init() {
        super.init()
        if let saved = defaults.dictionary(forKey: notifiedKey) as? [String: String] {
            notified = saved
        }
        center.delegate = self
    }

    /// 首次启动时请求系统通知权限；已决定过则系统不会重复弹窗
    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            self?.center.requestAuthorization(options: [.alert, .sound]) { _, error in
                if let error {
                    print("[UpdateNotifications] 请求通知权限失败：\(error.localizedDescription)")
                }
            }
        }
    }

    struct Item {
        let key: String       // 稳定条目标识，例如 driver:nvidia / component:pytorch / app:skyms / app:self
        let groupLabel: String // 驱动更新 / 组件更新 / APP 更新 / SkyCC 更新
        let title: String
        let installed: String
        let latest: String
        let route: RootView.Page
    }

    /// 自动检查完成后调用：收集所有「已安装且远程有更新」的条目并发系统通知
    func notifyAvailableUpdates() {
        var items: [Item] = []
        let feed = DriverComponentFeedStore.shared

        func append(_ spec: ComponentSpec, groupLabel: String, keyPrefix: String) {
            let state = ComponentUpdate.stateFromCache(spec)
            guard state.hasUpdate,
                  let latest = state.latestVersion, !latest.isEmpty else { return }
            let installed = state.installedVersion ?? "—"
            items.append(Item(key: "\(keyPrefix):\(spec.id)",
                              groupLabel: groupLabel,
                              title: spec.title,
                              installed: installed,
                              latest: latest,
                              route: .drivers))
        }

        for spec in feed.driverSpecs { append(spec, groupLabel: "驱动更新", keyPrefix: "driver") }
        for spec in feed.componentSpecs { append(spec, groupLabel: "组件更新", keyPrefix: "component") }
        for spec in feed.appSpecs { append(spec, groupLabel: "APP 更新", keyPrefix: "app") }

        if let info = AppUpdater.shared.updateInfo {
            items.append(Item(key: "app:self",
                              groupLabel: "SkyCC 更新",
                              title: "Sky CC",
                              installed: "Build \(AppVersion.build)",
                              latest: info.tag,
                              route: .settings))
        }

        post(items)
    }

    private func post(_ items: [Item]) {
        let activeKeys = Set(items.map(\.key))
        lock.lock()
        let snapshot = notified
        lock.unlock()

        var toSend: [Item] = []
        for item in items {
            if snapshot[item.key] == item.latest { continue }
            toSend.append(item)
        }

        // 已经没有更新/已装好的条目清理通知记录，后续再出现可更新可以重新通知
        var removals: [String] = []
        for key in snapshot.keys where !activeKeys.contains(key) { removals.append(key) }

        if toSend.isEmpty {
            if !removals.isEmpty { apply(removed: removals, sent: []) }
            return
        }

        final class ResultBox: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [(String, String)] = []
            func add(_ key: String, _ version: String) {
                lock.lock(); values.append((key, version)); lock.unlock()
            }
            func snapshot() -> [(String, String)] {
                lock.lock(); defer { lock.unlock() }; return values
            }
        }
        let box = ResultBox()
        let group = DispatchGroup()
        for item in toSend {
            let content = UNMutableNotificationContent()
            content.title = "\(item.title) 有新版本"
            content.subtitle = item.groupLabel
            content.body = "已安装 \(item.installed) → 最新 \(item.latest)，点击打开 Sky CC 查看"
            content.sound = .default
            content.userInfo = ["route": item.route.rawValue, "key": item.key]
            let request = UNNotificationRequest(identifier: "skycc.update.\(item.key)",
                                                content: content,
                                                trigger: nil)
            group.enter()
            center.add(request) { error in
                if error == nil {
                    box.add(item.key, item.latest)
                } else {
                    print("[UpdateNotifications] 推送失败 \(item.key)：\(error?.localizedDescription ?? "未知错误")")
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.apply(removed: removals, sent: box.snapshot())
        }
    }

    private func apply(removed: [String], sent: [(String, String)]) {
        lock.lock()
        for key in removed { notified.removeValue(forKey: key) }
        for (key, version) in sent { notified[key] = version }
        let snapshot = notified
        lock.unlock()
        defaults.set(snapshot, forKey: notifiedKey)
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// 即使 Sky CC 在前台，也正常显示横幅和提示音
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// 点击通知：打开主窗口并跳到对应页面（更新条目去「驱动组件」，SkyCC 自身去「设置」）
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let route = response.notification.request.content.userInfo["route"] as? String
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: .skyCCShowMain, object: nil)
            if let route {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NotificationCenter.default.post(name: .mcGotoPage, object: route)
                }
            }
        }
        completionHandler()
    }
}
