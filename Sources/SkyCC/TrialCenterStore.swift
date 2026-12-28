import SwiftUI
import AppKit
import Foundation

// ============================================================================
//  尝鲜体验（SkyCC 主工程版）
//
//  远端文件：
//   https://gitee.com/skyone021396/Sky-CC/raw/main/config/notice.json
//   https://gitee.com/skyone021396/Sky-CC/raw/main/config/trial-center.json
//
//  远程只负责公告与 App 列表配置；标题、副标题、分组文案写在 App 本地。
//  Gitee 仅使用页面数据（不走 /api/v5），并做本地缓存，避免匿名 API 限流。
// ============================================================================

private let kTrialNoticeURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/notice.json"
private let kTrialFeedURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/trial-center.json"

private struct TrialAnnouncementFile: Decodable {
    let version: Int?
    let announcements: [TrialAnnouncement]
}

private struct TrialCenterAppsConfig: Codable {
    let apps: [MacOS27TrialItem]
}

struct TrialAnnouncement: Codable, Identifiable {
    let id: String
    let type: String
    let feature: String
    let title: String
    let message: String
    let confirm: String?
    let cancel: String?
    let enabled: Bool?
    let min_version: String?
    let start_at: String?
    let end_at: String?
    let priority: Int?

    func isActive(at date: Date) -> Bool {
        guard (enabled ?? true) else { return false }
        guard type == "feature_unlock", feature == "macos27_trial" else { return false }
        let iso = ISO8601DateFormatter()
        if let s = start_at, let d = iso.date(from: s), date < d { return false }
        if let s = end_at, let d = iso.date(from: s), date > d { return false }
        return true
    }
}

private struct TrialGiteeRepoMeta {
    let name: String
    let description: String?
    let defaultBranch: String
}

private struct TrialGiteeReleaseAssetInfo: Decodable {
    let name: String?
    let cli_download_url: String?
}

private struct TrialGiteeReleasePage: Decodable {
    struct Payload: Decodable {
        let tag: Tag
        let release: ReleaseData
    }
    struct Tag: Decodable {
        let name: String
    }
    struct ReleaseData: Decodable {
        let is_prerelease: Bool?
        let attach_files: [TrialGiteeReleaseAssetInfo]?
    }
    let release: Payload
}

private struct TrialResolvedRelease {
    let tag: String
    let isPrerelease: Bool
    let assets: [TrialGiteeReleaseAssetInfo]
}

private struct TrialCachedRepoResolution: Codable {
    let cachedAt: Date
    let title: String
    let detail: String
    let iconURL: String?
    let latestVersion: String
    let downloadURL: String?
    let action: MacOS27TrialAction?
}

private struct TrialNoticeCache: Codable {
    let fetchedAt: Date
    let announcement: TrialAnnouncement?
}

private struct TrialFeedCache: Codable {
    let fetchedAt: Date
    let items: [MacOS27TrialItem]
}

private final class TrialDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var onProgress: ((Double) -> Void)?
    private var onFinish: ((Result<URL, Error>) -> Void)?
    private var finished = false

    func start(
        url: URL,
        onProgress: @escaping (Double) -> Void,
        onFinish: @escaping (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onFinish = onFinish
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        var req = URLRequest(url: url)
        req.setValue("SkyCC/\(AppVersion.short)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.task = task
        task.resume()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let progress: Double
        if totalBytesExpectedToWrite > 0 {
            progress = max(0.02, min(0.99, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            progress = 0.05
        }
        DispatchQueue.main.async { [weak self] in
            self?.onProgress?(progress)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            let downloads = try FileManager.default.url(
                for: .downloadsDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let rawName = downloadTask.response?.suggestedFilename
                ?? downloadTask.originalRequest?.url?.lastPathComponent
                ?? "download"
            let dest = Self.uniqueDestination(downloads.appendingPathComponent(rawName))
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(dest))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.finished else { return }
            self.finished = true
            self.task = nil
            self.session?.finishTasksAndInvalidate()
            self.session = nil
            self.onFinish?(result)
        }
    }

    private static func uniqueDestination(_ base: URL) -> URL {
        let fm = FileManager.default
        var url = base
        let name = base.deletingPathExtension().lastPathComponent
        let ext = base.pathExtension
        var i = 1
        while fm.fileExists(atPath: url.path) {
            let suffix = ext.isEmpty ? "" : ".\(ext)"
            url = base.deletingLastPathComponent().appendingPathComponent("\(name) (\(i))\(suffix)")
            i += 1
        }
        return url
    }
}

@MainActor
final class TrialCenterStore: ObservableObject {
    static let shared = TrialCenterStore()

    @Published var unlocked: Bool
    @Published var showTrial = false
    @Published var showAnnouncementAlert = false
    @Published var currentAnnouncement: TrialAnnouncement?
    @Published var feed: MacOS27TrialFeed = .empty
    @Published var downloadProgress: [String: Double] = [:]
    @Published var downloadedIDs: Set<String> = []
    @Published var downloadCompletion: MacOS27TrialDownloadCompletion?
    @Published var lastCheckDate: Date?

    private var downloaders: [String: TrialDownloader] = [:]
    private var didStart = false

    private let defaults = UserDefaults.standard
    private let seenKey = "skycc.trial.seenAnnouncementIDs"
    private let unlockKey = "skycc.trial.unlocked.macos27_trial"
    private let repoCacheKey = "skycc.trial.repoCache.v1"
    private let noticeCacheKey = "skycc.trial.noticeCache.v1"
    private let noticeAttemptKey = "skycc.trial.noticeLastAttempt.v1"
    private let feedCacheKey = "skycc.trial.feedCache.v1"
    private let repoCacheTTL: TimeInterval = 15 * 60
    private let refreshCacheTTL: TimeInterval = UpdateCadence.manualCacheTTL
    private let feedCacheTTL: TimeInterval = 15 * 60
    private let noticeCacheTTL: TimeInterval = 6 * 60 * 60
    private let noticeRetryCooldown: TimeInterval = 15 * 60
    private var appVersion: String { AppVersion.short }

    private init() {
        unlocked = defaults.bool(forKey: unlockKey)
    }

    /// 启动检查：只有主窗口真正可见时才拉公告/列表；登录项静默启动不检测。
    /// 整个 App 进程只跑一次。
    func startIfMainWindowVisible() {
        guard !didStart else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, !self.didStart else { return }
            guard NSApp.windows.contains(where: AppPolicy.isMainWindow) else { return }
            Task { await self.start() }
        }
    }

    private func start() async {
        guard !didStart else { return }
        guard NSApp.windows.contains(where: AppPolicy.isMainWindow) else { return }
        didStart = true
        await fetchAnnouncement()
        await fetchFeed()
    }

    /// 公告缓存：普通拉取 6 小时；手动刷新 / 自动检查走 60 秒缓存窗口；
    /// 失败后普通拉取 15 分钟内不连续重试。
    func fetchAnnouncement(force: Bool = false) async {
        let now = Date()
        let cache = loadNoticeCache()
        let ttl = force ? refreshCacheTTL : noticeCacheTTL
        if let cache, now.timeIntervalSince(cache.fetchedAt) < ttl {
            applyAnnouncement(cache.announcement)
            return
        }
        if !force, let lastAttempt = defaults.object(forKey: noticeAttemptKey) as? Date,
           now.timeIntervalSince(lastAttempt) < noticeRetryCooldown {
            applyAnnouncement(cache?.announcement)
            return
        }
        defaults.set(now, forKey: noticeAttemptKey)
        do {
            let data = try await get(kTrialNoticeURL)
            let file = try JSONDecoder().decode(TrialAnnouncementFile.self, from: data)
            let eligible = file.announcements
                .filter { $0.isActive(at: now) && versionOK($0.min_version) }
                .sorted { ($0.priority ?? 0) > ($1.priority ?? 0) }
            let ann = eligible.first
            saveNoticeCache(TrialNoticeCache(fetchedAt: Date(), announcement: ann))
            applyAnnouncement(ann)
        } catch {
            applyAnnouncement(cache?.announcement)
            print("[TrialCenter] 公告拉取失败：\(error.localizedDescription)")
        }
    }

    private func applyAnnouncement(_ ann: TrialAnnouncement?) {
        guard let ann, ann.isActive(at: Date()), versionOK(ann.min_version) else {
            currentAnnouncement = nil
            return
        }
        currentAnnouncement = ann
        if !seenIDs().contains(ann.id) {
            showAnnouncementAlert = true
        }
    }

    func confirmAnnouncement() {
        guard let ann = currentAnnouncement else { return }
        markSeen(ann.id)
        unlockTrial()
        showAnnouncementAlert = false
        // 等系统 alert 退场后再盖持久弹窗，动画更顺
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.showTrial = true
        }
    }

    func cancelAnnouncement() {
        guard let ann = currentAnnouncement else { return }
        markSeen(ann.id)
        // 无论点确定、暂不还是直接关闭公告，都解锁「尝鲜体验」入口；关闭不自动打开弹窗。
        unlockTrial()
        showAnnouncementAlert = false
    }

    /// 系统 alert 被叉号 / Esc 直接关掉时，也按「已处理」解锁入口，之后不再重复弹同一条公告。
    func dismissAnnouncementByClose() {
        guard showAnnouncementAlert else { return }
        if let ann = currentAnnouncement { markSeen(ann.id) }
        unlockTrial()
        showAnnouncementAlert = false
    }

    private func unlockTrial() {
        if !unlocked {
            unlocked = true
            defaults.set(true, forKey: unlockKey)
        }
    }

    func openTrial() {
        showTrial = true
        Task { await fetchFeed() }
    }

    func closeTrial() {
        showTrial = false
        downloadedIDs.removeAll()
        downloadCompletion = nil
    }

    func dismissDownloadCompletion() {
        downloadCompletion = nil
    }

    func openDownloadFolderAndDismiss() {
        guard let completion = downloadCompletion else { return }
        NSWorkspace.shared.activateFileViewerSelecting([completion.fileURL])
        downloadCompletion = nil
    }

    /// 手动刷新按钮：60 秒内重复点击直接返回缓存（列表 + 仓库解析 + 公告同一窗口）
    func checkAll() {
        Task {
            await fetchAnnouncement(force: true)
            await fetchFeed(force: true)
        }
    }

    /// 全局 6 小时自动检查调用：刷新尝鲜体验列表与公告
    func autoCheck() async {
        await fetchAnnouncement(force: true)
        await fetchFeed(force: true)
    }

    func perform(_ item: MacOS27TrialItem) {
        if downloadedIDs.contains(item.id) { return }
        if downloadProgress[item.id] != nil { return }
        guard let urlString = item.downloadURL, let url = URL(string: urlString) else {
            print("[TrialCenter] \(item.title) 未解析到下载资产")
            return
        }
        downloadProgress[item.id] = 0
        let downloader = TrialDownloader()
        downloaders[item.id] = downloader
        downloader.start(url: url, onProgress: { [weak self] progress in
            Task { @MainActor in
                self?.downloadProgress[item.id] = progress
            }
        }, onFinish: { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.downloaders.removeValue(forKey: item.id)
                self.downloadProgress.removeValue(forKey: item.id)
                switch result {
                case .success(let dest):
                    self.downloadedIDs.insert(item.id)
                    self.downloadCompletion = MacOS27TrialDownloadCompletion(itemTitle: item.title, fileURL: dest)
                case .failure(let error):
                    print("[TrialCenter] 下载失败：\(item.title) · \(error.localizedDescription)")
                }
            }
        })
    }

    /// 列表配置缓存 15 分钟；手动刷新 / 自动检查按 60 秒缓存窗口执行，避免重复请求 Gitee。
    func fetchFeed(force: Bool = false) async {
        let ttl = force ? refreshCacheTTL : feedCacheTTL
        if let cache = loadFeedCache(), Date().timeIntervalSince(cache.fetchedAt) < ttl {
            feed = await buildFeed(from: cache.items, force: force)
            lastCheckDate = cache.fetchedAt
            return
        }
        do {
            let data = try await get(kTrialFeedURL)
            let items: [MacOS27TrialItem]
            if let config = try? JSONDecoder().decode(TrialCenterAppsConfig.self, from: data) {
                items = config.apps
            } else {
                // 兼容旧格式（sections），防止 Gitee raw 缓存切换期间短暂解析失败。
                let legacy = try JSONDecoder().decode(MacOS27TrialFeed.self, from: data)
                items = legacy.sections.flatMap(\.items)
            }
            let now = Date()
            saveFeedCache(TrialFeedCache(fetchedAt: now, items: items))
            feed = await buildFeed(from: items, force: force)
            lastCheckDate = now
        } catch {
            // 拉取失败时沿用本地缓存/当前列表，不覆盖成空白；同时不再连续请求仓库信息。
            print("[TrialCenter] 列表拉取失败：\(error.localizedDescription)")
            if let cache = loadFeedCache() {
                feed = await buildFeed(from: cache.items, force: false)
                lastCheckDate = cache.fetchedAt
            }
        }
    }

    private func buildFeed(from items: [MacOS27TrialItem], force: Bool) async -> MacOS27TrialFeed {
        var decoded = MacOS27TrialFeed(
            title: MacOS27TrialFeed.localTitle,
            subtitle: MacOS27TrialFeed.localSubtitle,
            sections: [
                MacOS27TrialSection(
                    title: MacOS27TrialFeed.localSectionTitle,
                    icon: "sparkles",
                    items: items
                )
            ],
            summary: [],
            footerNote: ""
        )
        for sIdx in decoded.sections.indices {
            for iIdx in decoded.sections[sIdx].items.indices {
                decoded.sections[sIdx].items[iIdx] = await resolveRepo(
                    decoded.sections[sIdx].items[iIdx],
                    force: force
                )
            }
        }
        return decoded
    }

    // MARK: - Gitee 仓库解析（本地缓存 + 非 API 页面数据，避免触发限流）

    private func resolveRepo(_ input: MacOS27TrialItem, force: Bool) async -> MacOS27TrialItem {
        var item = input
        guard let raw = item.repoURL, let (owner, repo) = giteeRepoPath(raw) else { return item }
        let cacheKey = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasJSONTitle = !input.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasJSONDetail = !input.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var cache = loadRepoCache()
        let old = cache[cacheKey]

        // 普通拉取缓存 15 分钟；手动刷新 / 自动检查按 60 秒缓存窗口执行。
        let ttl = force ? refreshCacheTTL : repoCacheTTL
        if let old, Date().timeIntervalSince(old.cachedAt) < ttl {
            applyCached(old, to: &item, hasJSONTitle: hasJSONTitle, hasJSONDetail: hasJSONDetail)
            return item
        }

        if item.title.isEmpty { item.title = repo }
        if item.detail.isEmpty { item.detail = "正在读取 Gitee 仓库…" }

        var repoOK = false
        var defaultBranch = "master"
        do {
            // Gitee 仓库页面返回纯文本基本信息，不走 /api/v5，不会触发匿名 API 限流。
            let data = try await get("https://gitee.com/\(owner)/\(repo)")
            let text = String(data: data, encoding: .utf8) ?? ""
            let meta = parseRepoMeta(text, fallbackName: repo)
            defaultBranch = meta.defaultBranch
            if !hasJSONTitle { item.title = meta.name }
            if !hasJSONDetail {
                if let desc = meta.description, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    item.detail = desc
                } else {
                    item.detail = "该仓库暂无说明"
                }
            }
            if let path = item.iconPath, !path.isEmpty {
                let encoded = path.split(separator: "/").map {
                    String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
                }.joined(separator: "/")
                item.iconURL = "https://gitee.com/\(owner)/\(repo)/raw/\(defaultBranch)/\(encoded)"
            }
            repoOK = true
        } catch {
            if let old {
                if !hasJSONTitle { item.title = old.title }
                if !hasJSONDetail { item.detail = old.detail }
                if item.iconURL == nil { item.iconURL = old.iconURL }
            } else if !hasJSONDetail {
                item.detail = "仓库信息拉取失败（仓库可能未公开）"
            }
        }

        var releaseOK = false
        do {
            // releases/latest 页面接口直接返回 JSON，含 tag、is_prerelease 与附件。
            var chosen = try await fetchReleasePage("https://gitee.com/\(owner)/\(repo)/releases/latest")
            // 有正式 Release 优先正式版；只有没有正式版时才用预发布。
            if chosen.isPrerelease {
                if let stable = await findLatestStableRelease(owner: owner, repo: repo) {
                    chosen = stable
                }
            }
            if let asset = pickAsset(chosen.assets) {
                item.latestVersion = chosen.tag
                item.downloadURL = asset.cli_download_url
                item.action = .download
            } else {
                item.latestVersion = chosen.tag
                item.downloadURL = nil
                item.action = nil
            }
            releaseOK = true
        } catch {
            if let old {
                item.latestVersion = old.latestVersion
                item.downloadURL = old.downloadURL
                item.action = old.action
            } else {
                item.latestVersion = "暂无版本"
                item.downloadURL = nil
                item.action = nil
            }
        }

        if repoOK || releaseOK {
            cache[cacheKey] = TrialCachedRepoResolution(
                cachedAt: Date(),
                title: item.title,
                detail: item.detail,
                iconURL: item.iconURL,
                latestVersion: item.latestVersion,
                downloadURL: item.downloadURL,
                action: item.action
            )
            saveRepoCache(cache)
        }
        return item
    }

    private func fetchReleasePage(_ url: String) async throws -> TrialResolvedRelease {
        let data = try await get(url)
        let page = try JSONDecoder().decode(TrialGiteeReleasePage.self, from: data)
        return TrialResolvedRelease(
            tag: page.release.tag.name,
            isPrerelease: page.release.release.is_prerelease ?? false,
            assets: page.release.release.attach_files ?? []
        )
    }

    private func findLatestStableRelease(owner: String, repo: String) async -> TrialResolvedRelease? {
        // 从发行版列表页提取标签顺序，逐个检查，找到最新的正式 Release 就返回。
        do {
            let data = try await get("https://gitee.com/\(owner)/\(repo)/releases")
            let html = String(data: data, encoding: .utf8) ?? ""
            let tags = extractReleaseTags(from: html)
            for tag in tags {
                let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
                if let rel = try? await fetchReleasePage("https://gitee.com/\(owner)/\(repo)/releases/tag/\(encoded)"),
                   !rel.isPrerelease {
                    return rel
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private func extractReleaseTags(from html: String) -> [String] {
        var tags: [String] = []
        let pattern = "data-tag=['\"]([^'\"]+)['\"]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return tags }
        let ns = html as NSString
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.numberOfRanges > 1 {
                let tag = ns.substring(with: m.range(at: 1))
                if !tags.contains(tag) { tags.append(tag) }
            }
        }
        return tags
    }

    private func parseRepoMeta(_ text: String, fallbackName: String) -> TrialGiteeRepoMeta {
        var name = fallbackName
        var description: String?
        var branch = "master"
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let v = markdownField(line, "Project Name") { name = v }
            if let v = markdownField(line, "Description") { description = v }
            if let v = markdownField(line, "Default Branch") { branch = v }
        }
        return TrialGiteeRepoMeta(name: name, description: description, defaultBranch: branch)
    }

    private func markdownField(_ line: String, _ label: String) -> String? {
        let prefix = "- **\(label)**:"
        guard line.hasPrefix(prefix) else { return nil }
        let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if value.isEmpty || value == "None" { return nil }
        return value
    }

    private func pickAsset(_ assets: [TrialGiteeReleaseAssetInfo]) -> TrialGiteeReleaseAssetInfo? {
        let usable = assets.filter { !($0.cli_download_url ?? "").isEmpty }
        guard !usable.isEmpty else { return nil }
        for ext in [".dmg", ".pkg", ".zip"] {
            if let hit = usable.first(where: { ($0.name ?? "").lowercased().hasSuffix(ext) }) {
                return hit
            }
        }
        return usable.first
    }

    private func applyCached(
        _ cached: TrialCachedRepoResolution,
        to item: inout MacOS27TrialItem,
        hasJSONTitle: Bool,
        hasJSONDetail: Bool
    ) {
        if !hasJSONTitle { item.title = cached.title }
        if !hasJSONDetail { item.detail = cached.detail }
        item.iconURL = cached.iconURL ?? item.iconURL
        item.latestVersion = cached.latestVersion
        item.downloadURL = cached.downloadURL
        item.action = cached.action
    }

    private func loadNoticeCache() -> TrialNoticeCache? {
        guard let data = defaults.data(forKey: noticeCacheKey) else { return nil }
        return try? JSONDecoder().decode(TrialNoticeCache.self, from: data)
    }

    private func saveNoticeCache(_ cache: TrialNoticeCache) {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: noticeCacheKey)
        }
    }

    private func loadFeedCache() -> TrialFeedCache? {
        guard let data = defaults.data(forKey: feedCacheKey) else { return nil }
        return try? JSONDecoder().decode(TrialFeedCache.self, from: data)
    }

    private func saveFeedCache(_ cache: TrialFeedCache) {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: feedCacheKey)
        }
    }

    private func loadRepoCache() -> [String: TrialCachedRepoResolution] {
        guard let data = defaults.data(forKey: repoCacheKey),
              let cache = try? JSONDecoder().decode([String: TrialCachedRepoResolution].self, from: data) else {
            return [:]
        }
        return cache
    }

    private func saveRepoCache(_ cache: [String: TrialCachedRepoResolution]) {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: repoCacheKey)
        }
    }

    private func giteeRepoPath(_ raw: String) -> (owner: String, repo: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) ?? URL(string: "https://\(trimmed)") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return nil }
        var repo = parts[1]
        if repo.hasSuffix(".git") { repo.removeLast(4) }
        guard !parts[0].isEmpty, !repo.isEmpty else { return nil }
        return (parts[0], repo)
    }

    // MARK: - 本地状态

    private func seenIDs() -> [String] {
        defaults.stringArray(forKey: seenKey) ?? []
    }

    private func markSeen(_ id: String) {
        var ids = seenIDs()
        if !ids.contains(id) { ids.append(id) }
        defaults.set(ids, forKey: seenKey)
    }

    private func versionOK(_ minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else { return true }
        let lhs = appVersion.split(separator: ".").compactMap { Int($0) }
        let rhs = minimum.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(lhs.count, rhs.count) {
            let l = i < lhs.count ? lhs[i] : 0
            let r = i < rhs.count ? rhs[i] : 0
            if l != r { return l > r }
        }
        return true
    }

    private func get(_ base: String) async throws -> Data {
        var comps = URLComponents(string: base)!
        comps.queryItems = [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("SkyCC/\(AppVersion.short)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: - 根视图挂载（公告 alert + 尝鲜体验弹窗 + 下载完成弹窗）

struct TrialCenterRootOverlay: ViewModifier {
    @ObservedObject private var store = TrialCenterStore.shared

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if store.showTrial {
                        MacOS27TrialView(
                            feed: store.feed,
                            onClose: { store.closeTrial() },
                            onCheckAll: { store.checkAll() },
                            onAction: { store.perform($0) },
                            downloadProgress: store.downloadProgress,
                            downloadedIDs: store.downloadedIDs,
                            lastCheckDate: store.lastCheckDate
                        )
                        .transition(.opacity)
                        .zIndex(10)
                    }
                    if let completion = store.downloadCompletion {
                        MacOS27TrialDownloadCompleteDialog(
                            completion: completion,
                            onOpenFolder: { store.openDownloadFolderAndDismiss() },
                            onDismiss: { store.dismissDownloadCompletion() }
                        )
                        .transition(.opacity)
                        .zIndex(20)
                    }
                }
            }
            .alert(
                store.currentAnnouncement?.title ?? "尝鲜体验",
                isPresented: Binding(
                    get: { store.showAnnouncementAlert },
                    set: { if !$0 { store.dismissAnnouncementByClose() } }
                ),
                presenting: store.currentAnnouncement
            ) { ann in
                Button(ann.confirm ?? "确定") { store.confirmAnnouncement() }
                Button(ann.cancel ?? "暂不", role: .cancel) { store.cancelAnnouncement() }
            } message: { ann in
                Text(ann.message)
            }
            .onAppear {
                store.startIfMainWindowVisible()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { _ in
                store.startIfMainWindowVisible()
            }
    }
}
