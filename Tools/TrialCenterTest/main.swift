import SwiftUI
import AppKit
import Foundation

// ============================================================================
//  尝鲜体验测试程序（独立 App，不修改 SkyCC 主工程）
//
//  流程：
//   启动 → 拉 Gitee notice.json
//        → 有未处理公告则弹原生 alert
//        → 点「确定」：记录已读、解锁「尝鲜体验」按钮、直接打开尝鲜体验弹窗
//        → 点「暂不」：记录已读，不解锁、不重复弹
//        → 之后可点设置页右上角「尝鲜体验」再次打开弹窗
//
//  远端文件：
//   https://gitee.com/skyone021396/Sky-CC/raw/main/config/notice.json
//   https://gitee.com/skyone021396/Sky-CC/raw/main/config/trial-center.json
// ============================================================================

private let kNoticeURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/notice.json"
private let kTrialFeedURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/trial-center.json"

private struct AnnouncementFile: Decodable {
    let version: Int?
    let announcements: [Announcement]
}

private struct TrialCenterAppsConfig: Decodable {
    let apps: [MacOS27TrialItem]
}

private struct Announcement: Decodable, Identifiable {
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

private struct GiteeRepoMeta {
    let name: String
    let description: String?
    let defaultBranch: String
}

private struct GiteeReleaseAssetInfo: Decodable {
    let name: String?
    let cli_download_url: String?
}

private struct GiteeReleasePage: Decodable {
    struct Payload: Decodable {
        let tag: Tag
        let release: ReleaseData
    }
    struct Tag: Decodable {
        let name: String
    }
    struct ReleaseData: Decodable {
        let is_prerelease: Bool?
        let attach_files: [GiteeReleaseAssetInfo]?
    }
    let release: Payload
}

private struct ResolvedRelease {
    let tag: String
    let isPrerelease: Bool
    let assets: [GiteeReleaseAssetInfo]
}

private struct CachedRepoResolution: Codable {
    let cachedAt: Date
    let title: String
    let detail: String
    let iconURL: String?
    let latestVersion: String
    let downloadURL: String?
    let action: MacOS27TrialAction?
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
        req.setValue("SkyCC-TrialCenterTest/1.0", forHTTPHeaderField: "User-Agent")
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

private struct DownloadCompletion: Identifiable, Equatable {
    let id = UUID()
    let itemTitle: String
    let fileURL: URL
}

@MainActor
private final class TrialTestModel: ObservableObject {
    @Published var unlocked: Bool
    @Published var showTrial = false
    @Published var showAnnouncementAlert = false
    @Published var currentAnnouncement: Announcement?
    @Published var feed: MacOS27TrialFeed = .fallback
    @Published var noticeStatus = "尚未检查"
    @Published var feedStatus = "使用内置示例列表"
    @Published var lastAction = "—"
    @Published var logLines: [String] = []
    @Published var downloadProgress: [String: Double] = [:]
    @Published var downloadedIDs: Set<String> = []
    @Published var downloadCompletion: DownloadCompletion?
    @Published var lastCheckDate: Date?
    private var downloaders: [String: TrialDownloader] = [:]

    private let defaults = UserDefaults.standard
    private let seenKey = "skycc.trial.test.seenAnnouncementIDs"
    private let unlockKey = "skycc.trial.test.unlocked.macos27_trial"
    private let repoCacheKey = "skycc.trial.test.repoCache.v1"
    private let repoCacheTTL: TimeInterval = 15 * 60
    private let refreshCacheTTL: TimeInterval = 5 * 60
    private let appVersion = "4.0.4"

    init() {
        if CommandLine.arguments.contains("--reset") {
            defaults.removeObject(forKey: seenKey)
            defaults.removeObject(forKey: unlockKey)
        }
        unlocked = defaults.bool(forKey: unlockKey)
    }

    func start() async {
        log("启动：拉取 Gitee 公告")
        await fetchAnnouncement()
        await fetchFeed()
    }

    func fetchAnnouncement() async {
        noticeStatus = "正在拉取 Gitee 公告…"
        do {
            let data = try await get(kNoticeURL)
            let file = try JSONDecoder().decode(AnnouncementFile.self, from: data)
            let now = Date()
            let eligible = file.announcements
                .filter { $0.isActive(at: now) && versionOK($0.min_version) }
                .sorted { ($0.priority ?? 0) > ($1.priority ?? 0) }
            guard let ann = eligible.first else {
                currentAnnouncement = nil
                noticeStatus = "Gitee 公告已拉取：没有生效中的条目"
                log("没有生效中的公告")
                return
            }
            currentAnnouncement = ann
            noticeStatus = "已拉取公告：\(ann.id)"
            log("命中公告 \(ann.id)，feature=\(ann.feature)")
            if seenIDs().contains(ann.id) {
                log("公告已处理过，不重复弹出")
            } else {
                showAnnouncementAlert = true
            }
        } catch {
            noticeStatus = "拉取失败：\(error.localizedDescription)"
            log("公告拉取失败：\(error.localizedDescription)")
        }
    }

    func confirmAnnouncement() {
        guard let ann = currentAnnouncement else { return }
        markSeen(ann.id)
        unlocked = true
        defaults.set(true, forKey: unlockKey)
        log("已确认 \(ann.id)：解锁并打开尝鲜体验")
        showAnnouncementAlert = false
        // 等系统 alert 退场后再盖持久弹窗，动画更顺
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.showTrial = true
        }
    }

    func cancelAnnouncement() {
        guard let ann = currentAnnouncement else { return }
        markSeen(ann.id)
        showAnnouncementAlert = false
        log("已暂不 \(ann.id)：不解锁，后续不再弹")
    }

    func resetTestState() {
        defaults.removeObject(forKey: seenKey)
        defaults.removeObject(forKey: unlockKey)
        defaults.removeObject(forKey: repoCacheKey)
        unlocked = false
        showTrial = false
        showAnnouncementAlert = false
        currentAnnouncement = nil
        noticeStatus = "已重置，准备重新拉取…"
        log("已清除公告已读记录与解锁状态")
        Task { await fetchAnnouncement() }
    }

    func openTrial() {
        showTrial = true
        log("点击「尝鲜体验」打开弹窗")
        Task { await fetchFeed() }
    }

    func closeTrial() {
        showTrial = false
        downloadedIDs.removeAll()
        downloadCompletion = nil
        log("点击 × 关闭尝鲜体验弹窗")
    }

    func dismissDownloadCompletion() {
        downloadCompletion = nil
    }

    func openDownloadFolderAndDismiss() {
        guard let completion = downloadCompletion else { return }
        NSWorkspace.shared.activateFileViewerSelecting([completion.fileURL])
        log("打开下载目录：\(completion.fileURL.deletingLastPathComponent().path)")
        downloadCompletion = nil
    }

    func checkAll() {
        lastAction = "已刷新尝鲜列表"
        log("尝鲜体验：刷新远程列表")
        Task { await fetchFeed(force: true) }
    }

    func perform(_ item: MacOS27TrialItem) {
        let title = "\(item.action?.title ?? "操作") · \(item.title)"
        if downloadedIDs.contains(item.id) {
            log("尝鲜体验：\(item.title) 已下载完成")
            return
        }
        if downloadProgress[item.id] != nil {
            log("尝鲜体验：\(item.title) 正在下载中")
            return
        }
        guard let urlString = item.downloadURL, let url = URL(string: urlString) else {
            lastAction = title
            log("尝鲜体验：\(title)（未解析到下载资产）")
            return
        }
        lastAction = "下载中 · \(item.title)"
        log("开始下载：\(item.title) → 下载目录")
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
                    self.lastAction = "已下载 · \(item.title) → \(dest.path)"
                    self.log("下载完成：\(dest.path)")
                    self.downloadCompletion = DownloadCompletion(itemTitle: item.title, fileURL: dest)
                case .failure(let error):
                    self.lastAction = "下载失败 · \(item.title)"
                    self.log("下载失败：\(item.title) · \(error.localizedDescription)")
                }
            }
        })
    }

    func fetchFeed(force: Bool = false) async {
        do {
            let data = try await get(kTrialFeedURL)
            // 远程只配置 App 条目；标题、副标题和分组文案写在本机。
            let items: [MacOS27TrialItem]
            if let config = try? JSONDecoder().decode(TrialCenterAppsConfig.self, from: data) {
                items = config.apps
            } else {
                // 兼容旧格式（sections），防止 Gitee raw 缓存切换期间短暂解析失败。
                let legacy = try JSONDecoder().decode(MacOS27TrialFeed.self, from: data)
                items = legacy.sections.flatMap(\.items)
            }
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
            feed = decoded
            lastCheckDate = Date()
            feedStatus = "Gitee 列表已加载 · \(decoded.sections.flatMap(\.items).count) 项"
            log("尝鲜列表已更新（\(force ? "手动刷新" : "缓存优先")）")
        } catch {
            // 拉取失败时保留当前已解析的列表，不覆盖成空白/示例。
            feedStatus = "列表拉取失败（保留当前列表）：\(error.localizedDescription)"
            log("尝鲜列表拉取失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Gitee 仓库解析（本地缓存 + 非 API 页面数据，避免触发限流）

    private func resolveRepo(_ input: MacOS27TrialItem, force: Bool) async -> MacOS27TrialItem {
        var item = input
        guard let raw = item.repoURL, let (owner, repo) = giteeRepoPath(raw) else {
            log("条目 \(item.id)：JSON 未配置有效的 Gitee 仓库地址")
            return item
        }
        let cacheKey = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasJSONTitle = !input.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasJSONDetail = !input.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var cache = loadRepoCache()
        let old = cache[cacheKey]

        // 普通拉取缓存 15 分钟；手动刷新 5 分钟内也直接返回缓存，避免频繁请求。
        let ttl = force ? refreshCacheTTL : repoCacheTTL
        if let old, Date().timeIntervalSince(old.cachedAt) < ttl {
            applyCached(old, to: &item, hasJSONTitle: hasJSONTitle, hasJSONDetail: hasJSONDetail)
            let reason = force ? "5 分钟内刷新，返回缓存" : "使用本地缓存"
            log("\(reason)：\(owner)/\(repo) · \(item.latestVersion)")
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
            log("仓库信息：\(owner)/\(repo) → \(item.title) / \(item.detail)")
        } catch {
            if let old {
                if !hasJSONTitle { item.title = old.title }
                if !hasJSONDetail { item.detail = old.detail }
                if item.iconURL == nil { item.iconURL = old.iconURL }
                log("仓库信息刷新失败，沿用缓存：\(owner)/\(repo)")
            } else {
                if !hasJSONDetail { item.detail = "仓库信息拉取失败（仓库可能未公开）" }
                log("仓库信息拉取失败：\(owner)/\(repo)：\(error.localizedDescription)")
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
                let kind = chosen.isPrerelease ? "预发布" : "正式版"
                log("\(kind)：\(chosen.tag) · 资产：\(asset.name ?? "未命名")")
            } else {
                item.latestVersion = chosen.tag
                item.downloadURL = nil
                item.action = nil
                let kind = chosen.isPrerelease ? "预发布" : "正式版"
                log("\(kind)：\(chosen.tag)，但没有可下载资产")
            }
            releaseOK = true
        } catch {
            if let old {
                item.latestVersion = old.latestVersion
                item.downloadURL = old.downloadURL
                item.action = old.action
                log("发行版刷新失败，沿用缓存：\(owner)/\(repo) · \(old.latestVersion)")
            } else {
                item.latestVersion = "暂无版本"
                item.downloadURL = nil
                item.action = nil
                log("发行版拉取失败：\(owner)/\(repo)：\(error.localizedDescription)")
            }
        }

        if repoOK || releaseOK {
            cache[cacheKey] = CachedRepoResolution(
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

    private func fetchReleasePage(_ url: String) async throws -> ResolvedRelease {
        let data = try await get(url)
        let page = try JSONDecoder().decode(GiteeReleasePage.self, from: data)
        return ResolvedRelease(
            tag: page.release.tag.name,
            isPrerelease: page.release.release.is_prerelease ?? false,
            assets: page.release.release.attach_files ?? []
        )
    }

    private func findLatestStableRelease(owner: String, repo: String) async -> ResolvedRelease? {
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

    private func parseRepoMeta(_ text: String, fallbackName: String) -> GiteeRepoMeta {
        var name = fallbackName
        var description: String?
        var branch = "master"
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let v = markdownField(line, "Project Name") { name = v }
            if let v = markdownField(line, "Description") { description = v }
            if let v = markdownField(line, "Default Branch") { branch = v }
        }
        return GiteeRepoMeta(name: name, description: description, defaultBranch: branch)
    }

    private func markdownField(_ line: String, _ label: String) -> String? {
        let prefix = "- **\(label)**:"
        guard line.hasPrefix(prefix) else { return nil }
        let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if value.isEmpty || value == "None" { return nil }
        return value
    }

    private func pickAsset(_ assets: [GiteeReleaseAssetInfo]) -> GiteeReleaseAssetInfo? {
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
        _ cached: CachedRepoResolution,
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

    private func loadRepoCache() -> [String: CachedRepoResolution] {
        guard let data = defaults.data(forKey: repoCacheKey),
              let cache = try? JSONDecoder().decode([String: CachedRepoResolution].self, from: data) else {
            return [:]
        }
        return cache
    }

    private func saveRepoCache(_ cache: [String: CachedRepoResolution]) {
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

    private func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let line = "\(f.string(from: Date()))  \(s)"
        logLines.insert(line, at: 0)
        if logLines.count > 8 { logLines.removeLast(logLines.count - 8) }
    }

    private func get(_ base: String) async throws -> Data {
        var comps = URLComponents(string: base)!
        comps.queryItems = [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("SkyCC-TrialCenterTest/1.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: - 设置页（测试壳）

private enum TestTheme {
    static let txt = Color(red: 0.94, green: 0.95, blue: 0.98)
    static let dim = Color(red: 0.58, green: 0.61, blue: 0.67)
    static let dim2 = Color(red: 0.48, green: 0.51, blue: 0.58)
    static let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
    static let accentAlt = Color(red: 0.64, green: 0.44, blue: 1.0)
    static let card = Color.white.opacity(0.055)
    static let cardBorder = Color.white.opacity(0.075)
    static let line = Color.white.opacity(0.065)
}

private struct TestSettingsPage: View {
    @ObservedObject var model: TrialTestModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                header
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 10) {
                            remoteCard
                            trialCard
                        }
                        stepsCard
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                LinearGradient(colors: [Color(red: 0.095, green: 0.105, blue: 0.135),
                                        Color(red: 0.070, green: 0.078, blue: 0.100)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .environment(\.colorScheme, .dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 11, height: 11)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 42)

            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.92))
                    Image(systemName: "s.square.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color(red: 0.34, green: 0.56, blue: 1.0),
                                                                  Color(red: 0.58, green: 0.42, blue: 1.0)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .frame(width: 48, height: 48)
                Text("Sky CC")
                    .font(.system(size: 25, weight: .heavy))
                    .foregroundStyle(TestTheme.txt)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 5) {
                groupLabel("监测")
                nav("设备概览", "circle")
                nav("性能监测", "waveform.path.ecg")
                nav("体检中心", "heart")
                nav("状态栏", "menubar.rectangle")
                groupLabel("硬件")
                nav("设备控制", "slider.horizontal.3")
                nav("灯光矩阵", "keyboard")
                groupLabel("驱动")
                nav("驱动组件", "wrench.and.screwdriver")
                nav("NVIDIA 设置", "display")
                groupLabel("系统")
                nav("设置", "gearshape", active: true)
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 0)

            HStack(spacing: 9) {
                Circle().fill(Color(red: 0.27, green: 0.83, blue: 0.54)).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text("测试程序").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.42))
                    Text("运行正常").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.88))
                }
                Spacer()
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.045)))
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .overlay(alignment: .top) {
                Rectangle().fill(TestTheme.line).frame(height: 1)
            }
        }
        .frame(width: 220)
        .background(
            LinearGradient(colors: [Color(red: 0.135, green: 0.148, blue: 0.18),
                                    Color(red: 0.095, green: 0.106, blue: 0.13)],
                           startPoint: .top, endPoint: .bottom)
        )
        .overlay(alignment: .trailing) {
            Rectangle().fill(TestTheme.line).frame(width: 1)
        }
    }

    private func groupLabel(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.40))
            .padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 4)
    }

    private func nav(_ title: String, _ icon: String, active: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.65))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.white.opacity(0.15) : Color.white.opacity(0.075)))
            Text(title)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.86))
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 39)
    }

    private var header: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: [Color(red: 0.40, green: 0.49, blue: 1.0),
                                                  Color(red: 0.60, green: 0.47, blue: 1.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text("设置").font(.system(size: 21, weight: .bold)).foregroundStyle(TestTheme.txt)
                Text("外观与通用 · 系统控制 · 自定义背景 · 系统与启动参数")
                    .font(.system(size: 11.5)).foregroundStyle(TestTheme.dim)
            }

            Spacer()

            HStack(spacing: 8) {
                if model.unlocked {
                    Button {
                        model.openTrial()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
                            Text("尝鲜体验").font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(TestTheme.txt)
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.075)))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                }

                Button {
                    model.checkAll()
                } label: {
                    Text("检查更新")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(LinearGradient(colors: [Color(red: 0.43, green: 0.38, blue: 0.96),
                                                              Color(red: 0.55, green: 0.47, blue: 1.0)],
                                                     startPoint: .leading, endPoint: .trailing))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.18), value: model.unlocked)
    }

    private var remoteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("远程公告", icon: "antenna.radiowaves.left.and.right", tint: Color(red: 0.51, green: 0.72, blue: 1.0))
            infoRow("公告源", "Gitee · notice.json")
            infoRow("拉取状态", model.noticeStatus, color: model.noticeStatus.contains("失败") ? Color(red: 0.94, green: 0.57, blue: 0.59) : TestTheme.txt)
            infoRow("当前公告", model.currentAnnouncement?.id ?? "—")
            infoRow("尝鲜体验", model.unlocked ? "已解锁" : "未解锁",
                    color: model.unlocked ? Color(red: 0.40, green: 0.84, blue: 0.62) : Color(red: 0.90, green: 0.71, blue: 0.42))
            HStack(spacing: 8) {
                smallButton("重新拉取公告", icon: "arrow.clockwise") {
                    Task { await model.fetchAnnouncement() }
                }
                smallButton("重置测试状态", icon: "trash") {
                    model.resetTestState()
                }
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 15).fill(TestTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(TestTheme.cardBorder, lineWidth: 0.8))
    }

    private var trialCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("尝鲜体验", icon: "sparkles", tint: Color(red: 0.72, green: 0.62, blue: 1.0))
            infoRow("列表来源", model.feedStatus)
            infoRow("弹窗状态", model.showTrial ? "已打开" : "未打开")
            infoRow("上次动作", model.lastAction)
            Text("解锁后按钮出现在设置页右上角、检查更新左侧；点击直接弹出原生尝鲜体验窗口，只能点右上角 × 关闭。")
                .font(.system(size: 10.5))
                .foregroundStyle(TestTheme.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 194, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 15).fill(TestTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(TestTheme.cardBorder, lineWidth: 0.8))
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            cardTitle("测试流程", icon: "list.number", tint: Color(red: 0.39, green: 0.84, blue: 0.60))
            HStack(alignment: .top, spacing: 16) {
                step("1", "启动后自动拉取 Gitee 公告")
                step("2", "弹窗里点「确定」解锁并直接打开")
                step("3", "关闭弹窗后看右上角「尝鲜体验」按钮")
                step("4", "点按钮可再次打开，点「重置」可重测")
            }
            Divider().overlay(TestTheme.line).padding(.vertical, 2)
            Text("运行日志")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(TestTheme.dim)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(model.logLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(TestTheme.dim2)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 15).fill(TestTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(TestTheme.cardBorder, lineWidth: 0.8))
    }

    private func cardTitle(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.16)))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TestTheme.txt)
            Spacer()
        }
    }

    private func infoRow(_ label: String, _ value: String, color: Color = TestTheme.txt) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(TestTheme.dim2)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(TestTheme.txt)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.065)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(n)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(Circle().fill(TestTheme.accent.opacity(0.65)))
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(TestTheme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DownloadCompleteDialog: View {
    let completion: DownloadCompletion
    let onOpenFolder: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.48))
                .ignoresSafeArea()
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.40, green: 0.84, blue: 0.62).opacity(0.16))
                        .frame(width: 54, height: 54)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(Color(red: 0.40, green: 0.84, blue: 0.62))
                }
                .padding(.top, 22)

                Text("下载完成")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(TestTheme.txt)
                    .padding(.top, 12)

                Text("\(completion.itemTitle) 已下载到：")
                    .font(.system(size: 11.5))
                    .foregroundStyle(TestTheme.dim)
                    .padding(.top, 6)

                Text(completion.fileURL.path)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TestTheme.txt)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.055)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
                    .padding(.horizontal, 22)
                    .padding(.top, 10)

                HStack(spacing: 10) {
                    Button(action: onDismiss) {
                        Text("确定")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TestTheme.txt)
                            .frame(width: 76, height: 32)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.075)))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenFolder) {
                        Text("立即打开目录")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 130, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 9)
                                    .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.48, blue: 0.95),
                                                                  Color(red: 0.54, green: 0.44, blue: 0.96)],
                                                         startPoint: .leading, endPoint: .trailing))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .frame(width: 400)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.175, blue: 0.215),
                                                  Color(red: 0.11, green: 0.12, blue: 0.15)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.5), radius: 30, x: 0, y: 14)
        }
    }
}

private struct TrialTestRootView: View {
    @StateObject private var model = TrialTestModel()

    var body: some View {
        ZStack {
            TestSettingsPage(model: model)
            if model.showTrial {
                MacOS27TrialView(
                    feed: model.feed,
                    onClose: { model.closeTrial() },
                    onCheckAll: { model.checkAll() },
                    onAction: { item in model.perform(item) },
                    downloadProgress: model.downloadProgress,
                    downloadedIDs: model.downloadedIDs,
                    lastCheckDate: model.lastCheckDate
                )
                .transition(.opacity)
                .zIndex(10)
            }
            if let completion = model.downloadCompletion {
                DownloadCompleteDialog(
                    completion: completion,
                    onOpenFolder: { model.openDownloadFolderAndDismiss() },
                    onDismiss: { model.dismissDownloadCompletion() }
                )
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .frame(width: 1195, height: 732)
        .background(Color(red: 0.07, green: 0.078, blue: 0.10))
        .environment(\.colorScheme, .dark)
        .task { await model.start() }
        .alert(
            model.currentAnnouncement?.title ?? "公告",
            isPresented: $model.showAnnouncementAlert,
            presenting: model.currentAnnouncement
        ) { ann in
            Button(ann.confirm ?? "确定") { model.confirmAnnouncement() }
                .keyboardShortcut(.defaultAction)
            Button(ann.cancel ?? "暂不", role: .cancel) { model.cancelAnnouncement() }
        } message: { ann in
            Text(ann.message)
        }
    }
}

@main
struct TrialCenterTestApp: App {
    var body: some Scene {
        WindowGroup("尝鲜体验测试") {
            TrialTestRootView()
        }
        .windowResizability(.contentSize)
    }
}