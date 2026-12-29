//
//  DriverComponentFeed.swift
//  Sky CC —— 「驱动组件」页远程条目
//
//  沿用尝鲜体验的远程发布模式：
//   · 远端 driver-components.json 是页面的唯一卡片数据源，分 drivers / components / apps 三组；
//   · drivers 渲染到「驱动」分组，components 渲染到「组件」分组，apps 渲染到「APP」分组；
//   · installer 字段决定安装后端：script（默认，zip + install.sh）/ app（dmg/pkg 下载后打开）/ nvidia / network；
//   · 配置缓存 15 分钟，手动刷新 / 强制刷新按 60 秒缓存窗口，避免频繁请求 Gitee。
//

import Foundation

private let kDriverComponentFeedURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/driver-components.json"

struct DriverComponentGateItem: Codable {
    let platforms: [String]?
    let requireNvidia: Bool?
    let whenUnsupported: String?
    let whenMissingHardware: String?
    let message: String?
}

struct DriverComponentFeedItem: Codable {
    let id: String
    let installer: String?
    let title: String?
    let detail: String?
    let githubRepo: String?
    let giteeRepo: String?
    let assetPrefix: String?
    let assetSuffix: String?
    let tagPrefix: String?
    let installRootPath: String?
    let pythonRuntimeDir: String?
    let legacyInstallRootPath: String?
    let icon: String?
    let iconURL: String?
    let iconTemplate: Bool?
    let tint: String?
    let appName: String?
    let bundleId: String?
    let enabled: Bool?
    let gate: DriverComponentGateItem?
}

private struct DriverComponentFeedFile: Codable {
    let drivers: [DriverComponentFeedItem]?
    let components: [DriverComponentFeedItem]?
    let apps: [DriverComponentFeedItem]?
}

private struct DriverComponentFeedCache: Codable {
    let fetchedAt: Date
    let driverItems: [DriverComponentFeedItem]
    let componentItems: [DriverComponentFeedItem]
    let appItems: [DriverComponentFeedItem]
}

private enum FeedGroup {
    case drivers
    case components
    case apps
}

final class DriverComponentFeedStore: ObservableObject {
    static let shared = DriverComponentFeedStore()

    /// 驱动组卡片（按 JSON 顺序，由远程文件决定）
    @Published private(set) var driverSpecs: [ComponentSpec] = []
    /// 组件组卡片（按 JSON 顺序，由远程文件决定）
    @Published private(set) var componentSpecs: [ComponentSpec] = []
    /// APP 组卡片（按 JSON 顺序，由远程文件决定）
    @Published private(set) var appSpecs: [ComponentSpec] = []

    var allRemoteSpecs: [ComponentSpec] { driverSpecs + componentSpecs + appSpecs }
    /// 需要走 release 版本检查的条目（script / app）；nvidia / network 复用原有版本源
    var releaseSpecs: [ComponentSpec] { allRemoteSpecs.filter { $0.handler == .script || $0.handler == .app } }
    var nvidiaSpec: ComponentSpec? { driverSpecs.first { $0.handler == .nvidia } }
    var networkSpec: ComponentSpec? { driverSpecs.first { $0.handler == .network } }

    private let defaults = UserDefaults.standard
    private let cacheKey = "skycc.driverComponents.feedCache.v3"
    private let cacheTTL: TimeInterval = 15 * 60
    private let refreshCacheTTL: TimeInterval = UpdateCadence.manualCacheTTL
    private var fetching = false

    private init() {
        if let cache = loadCache() {
            let built = Self.buildGrouped(drivers: cache.driverItems,
                                          components: cache.componentItems,
                                          apps: cache.appItems)
            driverSpecs = built.drivers
            componentSpecs = built.components
            appSpecs = built.apps
        }
    }

    func fetch(force: Bool = false) async {
        if fetching { return }
        let ttl = force ? refreshCacheTTL : cacheTTL
        if let cache = loadCache(), Date().timeIntervalSince(cache.fetchedAt) < ttl {
            let built = Self.buildGrouped(drivers: cache.driverItems,
                                          components: cache.componentItems,
                                          apps: cache.appItems)
            await MainActor.run { applySpecs(built) }
            return
        }
        fetching = true
        defer { fetching = false }
        do {
            await GitHubProxy.refreshRemoteIfNeeded(force: force)
            guard let url = URL(string: kDriverComponentFeedURL) else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.setValue("SkyCC/\(AppVersion.short)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let file = try JSONDecoder().decode(DriverComponentFeedFile.self, from: data)
            let driverItems = file.drivers ?? []
            let componentItems = file.components ?? []
            let appItems = file.apps ?? []
            let now = Date()
            saveCache(DriverComponentFeedCache(fetchedAt: now,
                                               driverItems: driverItems,
                                               componentItems: componentItems,
                                               appItems: appItems))
            let built = Self.buildGrouped(drivers: driverItems,
                                          components: componentItems,
                                          apps: appItems)
            await MainActor.run { applySpecs(built) }
        } catch {
            // 拉取失败沿用当前缓存/列表，不覆盖成空白
            print("[DriverComponents] 远程条目拉取失败：\(error.localizedDescription)")
        }
    }

    func refreshFromCache() {
        guard let cache = loadCache() else { return }
        let built = Self.buildGrouped(drivers: cache.driverItems,
                                      components: cache.componentItems,
                                      apps: cache.appItems)
        applySpecs(built)
    }

    private func applySpecs(_ built: (drivers: [ComponentSpec], components: [ComponentSpec], apps: [ComponentSpec])) {
        driverSpecs = built.drivers
        componentSpecs = built.components
        appSpecs = built.apps
    }

    // MARK: - 校验与构建

    private static func cleanup(_ s: String?) -> String {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func valid(_ s: String, pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    private static func safeInstallRoot(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        guard raw.hasPrefix("/Library/SkyOneCode/"),
              raw.count > "/Library/SkyOneCode/".count,
              !raw.contains(".."),
              !raw.contains("\n"),
              !raw.contains("\r") else { return nil }
        return raw
    }

    /// 把远端 drivers / components / apps 三组分别转成 ComponentSpec。
    /// 三组共用 id 命名空间；nvidia / network 只允许出现在 drivers 组且各取第一条。
    static func buildGrouped(drivers: [DriverComponentFeedItem],
                             components: [DriverComponentFeedItem],
                             apps: [DriverComponentFeedItem]) -> (drivers: [ComponentSpec], components: [ComponentSpec], apps: [ComponentSpec]) {
        var seenIDs = Set<String>()
        var seenHandlers = Set<DriverCardHandler>()
        var driverOut: [ComponentSpec] = []
        for item in drivers {
            guard item.enabled ?? true else { continue }
            guard let spec = makeSpec(item, group: .drivers),
                  !seenIDs.contains(spec.id) else { continue }
            if spec.handler == .nvidia || spec.handler == .network {
                guard !seenHandlers.contains(spec.handler) else { continue }
                seenHandlers.insert(spec.handler)
            }
            seenIDs.insert(spec.id)
            driverOut.append(spec)
        }
        var componentOut: [ComponentSpec] = []
        for item in components {
            guard item.enabled ?? true else { continue }
            guard let spec = makeSpec(item, group: .components),
                  spec.handler == .script,
                  !seenIDs.contains(spec.id) else { continue }
            seenIDs.insert(spec.id)
            componentOut.append(spec)
        }
        var appOut: [ComponentSpec] = []
        for item in apps {
            guard item.enabled ?? true else { continue }
            guard let spec = makeSpec(item, group: .apps),
                  spec.handler == .app,
                  !seenIDs.contains(spec.id) else { continue }
            seenIDs.insert(spec.id)
            appOut.append(spec)
        }
        return (driverOut, componentOut, appOut)
    }

    private static func makeSpec(_ item: DriverComponentFeedItem, group: FeedGroup) -> ComponentSpec? {
        let id = cleanup(item.id)
        guard valid(id, pattern: "^[A-Za-z0-9._-]{1,40}$") else { return nil }

        let handlerRaw = cleanup(item.installer).lowercased()
        let handler: DriverCardHandler
        switch group {
        case .drivers:
            if handlerRaw.isEmpty {
                handler = .script
            } else if let parsed = DriverCardHandler(rawValue: handlerRaw),
                      parsed == .script || parsed == .nvidia || parsed == .network {
                handler = parsed
            } else {
                return nil
            }
        case .components:
            if handlerRaw.isEmpty || handlerRaw == "script" {
                handler = .script
            } else {
                return nil
            }
        case .apps:
            if handlerRaw.isEmpty || handlerRaw == "app" {
                handler = .app
            } else {
                return nil
            }
        }

        let title = cleanup(item.title).isEmpty ? id : cleanup(item.title)
        let detail = cleanup(item.detail).isEmpty
            ? (handler == .script ? "远程发布的驱动组件" : title)
            : cleanup(item.detail)
        let iconSymbol = cleanup(item.icon).isEmpty
            ? (handler == .network ? "wifi" : (handler == .app ? "arrow.down.app" : "shippingbox.fill"))
            : cleanup(item.icon)

        var iconURL: String?
        let rawIconURL = cleanup(item.iconURL)
        if !rawIconURL.isEmpty, let u = URL(string: rawIconURL),
           let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            iconURL = rawIconURL
        }
        let iconTemplate = item.iconTemplate ?? false
        let tint = ComponentTint(rawValue: cleanup(item.tint).lowercased())
            ?? (handler == .network ? .blue : .purple)
        let gate = ComponentGate.from(platforms: item.gate?.platforms,
                                      requireNvidia: item.gate?.requireNvidia,
                                      whenUnsupported: item.gate?.whenUnsupported,
                                      whenMissingHardware: item.gate?.whenMissingHardware,
                                      message: item.gate?.message)

        // 专用安装后端：只负责卡片元数据，仓库与安装逻辑由 App 内现有 NVIDIA / 网卡流程提供
        if handler == .nvidia || handler == .network {
            let repo = handler == .nvidia ? NvidiaUpdate.repo : NetworkPackage.repo
            let gitee = handler == .nvidia ? NvidiaUpdate.giteeRepo : NetworkPackage.giteeRepo
            return ComponentSpec(
                id: id,
                title: title,
                entryName: title,
                entrySub: detail,
                installRootPath: "",
                pythonRuntimeDir: nil,
                legacyInstallRootPath: nil,
                githubRepo: repo,
                giteeRepo: gitee,
                assetPrefix: "",
                assetSuffix: "",
                tagPrefix: "",
                logPath: "/tmp/mc-\(id)-install.log",
                iconSymbol: iconSymbol,
                iconURL: iconURL,
                iconTemplate: iconTemplate,
                tint: tint,
                handler: handler,
                isDriver: true,
                gate: gate)
        }

        let githubRepo = cleanup(item.githubRepo)
        guard valid(githubRepo, pattern: "^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$") else { return nil }

        let giteeRaw = cleanup(item.giteeRepo)
        let giteeRepo: String?
        if giteeRaw.isEmpty {
            giteeRepo = nil
        } else if valid(giteeRaw, pattern: "^[A-Za-z0-9._-]+$") {
            giteeRepo = giteeRaw
        } else {
            return nil
        }

        let assetPrefix = cleanup(item.assetPrefix)
        let assetSuffix = cleanup(item.assetSuffix)
        guard !assetPrefix.isEmpty, !assetSuffix.isEmpty,
              !assetPrefix.contains("/"), !assetSuffix.contains("/"),
              !assetPrefix.contains("\n"), !assetSuffix.contains("\n") else { return nil }
        let tagPrefix = cleanup(item.tagPrefix)

        if handler == .app {
            let suffixLower = assetSuffix.lowercased()
            guard suffixLower.hasSuffix(".dmg") || suffixLower.hasSuffix(".pkg") else { return nil }
            let rawAppName = cleanup(item.appName)
            let appName: String? = rawAppName.isEmpty ? nil : rawAppName
            let rawBundleId = cleanup(item.bundleId)
            let bundleId: String? = rawBundleId.isEmpty ? nil : rawBundleId
            return ComponentSpec(
                id: id,
                title: title,
                entryName: title,
                entrySub: detail,
                installRootPath: "",
                pythonRuntimeDir: nil,
                legacyInstallRootPath: nil,
                githubRepo: githubRepo,
                giteeRepo: giteeRepo,
                assetPrefix: assetPrefix,
                assetSuffix: assetSuffix,
                tagPrefix: tagPrefix,
                logPath: "/tmp/mc-\(id)-app.log",
                iconSymbol: iconSymbol,
                iconURL: iconURL,
                iconTemplate: iconTemplate,
                tint: tint,
                handler: .app,
                appName: appName,
                bundleId: bundleId,
                gate: gate)
        }

        let installRootRaw = cleanup(item.installRootPath)
        let runtimeDir = cleanup(item.pythonRuntimeDir)
        // 组件仍必须二选一；驱动安装落点由驱动包脚本决定，允许都不填
        if group != .drivers {
            guard installRootRaw.isEmpty != runtimeDir.isEmpty else { return nil }
        }
        var installRoot = ""
        var pythonRuntimeDir: String?
        if !runtimeDir.isEmpty {
            guard valid(runtimeDir, pattern: "^[A-Za-z0-9._-]{1,80}$"),
                  runtimeDir != ".", runtimeDir != ".." else { return nil }
            pythonRuntimeDir = runtimeDir
        } else if group == .drivers && installRootRaw.isEmpty {
            // 驱动安装落点由包内脚本决定；未配置 installRootPath 时保持为空，
            // 版本检测 / 卸载由 ComponentUpdate 走 /Library/SkyOneCode/<id> 兜底。
            installRoot = ""
        } else {
            guard let root = safeInstallRoot(installRootRaw) else { return nil }
            installRoot = root
        }

        let legacyRaw = cleanup(item.legacyInstallRootPath)
        var legacyRoot: String?
        if !legacyRaw.isEmpty {
            guard let root = safeInstallRoot(legacyRaw) else { return nil }
            legacyRoot = root
        }

        return ComponentSpec(
            id: id,
            title: title,
            entryName: title,
            entrySub: detail,
            installRootPath: installRoot,
            pythonRuntimeDir: pythonRuntimeDir,
            legacyInstallRootPath: legacyRoot,
            githubRepo: githubRepo,
            giteeRepo: giteeRepo,
            assetPrefix: assetPrefix,
            assetSuffix: assetSuffix,
            tagPrefix: tagPrefix,
            logPath: "/tmp/mc-\(id)-install.log",
            iconSymbol: iconSymbol,
            iconURL: iconURL,
            iconTemplate: iconTemplate,
            tint: tint,
            handler: handler,
            isDriver: group == .drivers,
            gate: gate)
    }

    // MARK: - 本地缓存

    private func loadCache() -> DriverComponentFeedCache? {
        guard let data = defaults.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(DriverComponentFeedCache.self, from: data)
    }

    private func saveCache(_ cache: DriverComponentFeedCache) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: cacheKey)
    }
}
