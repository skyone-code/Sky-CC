//
//  ComponentUpdate.swift
//  「组件」数据层 + 安装器（2026-12-11 用户定案；2026-12-13 命名去 AI 化）
//
//  组件 = Hackintosh CUDA sm_75 可选包：llama / userland 装到 /Library/SkyOneCode；
//  Cuda-torch / Cuda-triton 装进 Python 3.13 site-packages 的 cuda_*_runtime 辅助目录。
//
//  发版口径（2026-12-13 用户定案）：**三个独立 release**（GitHub + Gitee 双端
//  各发三个，同一对仓库）——
//    ① 基础驱动 v3.4.3（tag 打在 kext main，NvidiaUpdate 管这条线，不动）
//    ② llama：tag 形如 llama-b12921（打在 cuda-userland）
//    ③ pytorch：tag 形如 pytorch-v2.8.0（打在 cuda-userland）
//  组件**各自查自己的独立仓库 release**（2026-12-24 更新）：
//    · llama：skyone-code/llama.cpp，tag 形如 llama-b12921
//    · pytorch：skyone-code/pytorch，tag 形如 cuda-torch-v2.8.0
//    · userland：仍查驱动仓库（NvidiaUpdate.repo），tag 形如 userland-...
//    · triton：skyone-code/triton，tag 形如 cuda-triton-v3.9.0
//  Gitee 备源：llama 使用同名仓库 llama.cpp；Cuda-torch / Cuda-triton 超附件大小限制，只走 GitHub。
//  releases 列表优先取 tag 前缀命中的 release，找不到再按资产名兜底匹配；
//  更新说明不再拆块（各 release 的 body 本来就是自己一块，全文直显）。
//
//  资产名格式（由 ComponentSpec.assetPrefix / assetSuffix 描述）：
//    · llama：Hackintosh-cuda-llama-b12921-sm75.zip
//    · pytorch：cuda-torch-v2.8.0-x86_64.zip
//    · userland：Hackintosh-cuda-userland-v1.0.0-sm75.zip
//    · triton：cuda-triton-v3.9.0-x86_64.zip
//  版本号从资产名「前缀 + 后缀」之间抽取，剥掉 v 前缀（保留 b 构建号前缀）。
//  旧名字 Hackintosh-cuda-v{tag}-sm75.zip 不回退。
//
//  安装需**管理员授权**（2026-12-11 用户定）：install.sh 校验 SHA256SUMS 后装到
//  对应落点；卸载改为优先调用包内 uninstall.sh——复用 DriverInstaller 的
//  runWithAdminPrivileges 提权 + 日志轮询（与驱动/网卡安装同一套机制）。
//

import Foundation
import SwiftUI
import AppKit

/// 组件图标色调（远程条目用；内置组件走各自品牌图标，不读取这个值）
enum ComponentTint: String {
    case purple, blue, green, amber

    var color: Color {
        switch self {
        case .purple: return Theme.purple
        case .blue:   return Theme.blue
        case .green:  return Theme.green
        case .amber:  return Theme.amber
        }
    }
}

/// 远程条目的安装后端：script = zip + install.sh；nvidia / network 复用现有专用驱动流程
enum DriverCardHandler: String, Hashable {
    case script
    case nvidia
    case network
    case app
}

/// 一个可选组件（Cuda-torch / Cuda-triton 走 Python 3.13 site-packages，其余走固定目录）
/// 远程清单里的机型 / 硬件门控配置（可选；不填表示不限制）
struct ComponentGate: Equatable {
    enum Action: Equatable { case hide, disable }
    /// 允许显示的机型 key：qc71 / x15kc / x15arc / unknown；nil 表示全部机型
    let platforms: [String]?
    /// 是否要求设备树里存在 NVIDIA 显卡
    let requireNvidia: Bool
    /// 机型不在 platforms 内时的处理
    let whenUnsupported: Action
    /// requireNvidia 为 true 但本机无 N 卡时的处理
    let whenMissingHardware: Action
    /// 置灰时显示的提示文案
    let message: String?

    static func from(platforms: [String]?,
                     requireNvidia: Bool?,
                     whenUnsupported: String?,
                     whenMissingHardware: String?,
                     message: String?) -> ComponentGate? {
        let cleanPlatforms: [String]? = {
            guard let platforms else { return nil }
            var out: [String] = []
            for raw in platforms {
                let v = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !v.isEmpty && !out.contains(v) { out.append(v) }
            }
            return out.isEmpty ? nil : out
        }()
        let cleanMessage = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAny = cleanPlatforms != nil || (requireNvidia ?? false)
            || whenUnsupported != nil || whenMissingHardware != nil || !cleanMessage.isEmpty
        guard hasAny else { return nil }
        let unsupported: Action = (whenUnsupported ?? "").lowercased() == "disable" ? .disable : .hide
        let missing: Action = (whenMissingHardware ?? "").lowercased() == "hide" ? .hide : .disable
        return ComponentGate(platforms: cleanPlatforms,
                             requireNvidia: requireNvidia ?? false,
                             whenUnsupported: unsupported,
                             whenMissingHardware: missing,
                             message: cleanMessage.isEmpty ? nil : cleanMessage)
    }
}

enum ComponentGateEnvironment {
    /// 当前机型 key，与远程 gate.platforms 对齐
    static var currentPlatform: String {
#if SKYCC_UI_PREVIEW
        switch UIPreview.variant {
        case .qc71: return "qc71"
        case .x15KC: return "x15kc"
        case .x15Arc: return "x15arc"
        }
#else
        if PlatformSupport.isX15Arc { return "x15arc" }
        if PlatformSupport.isX15 { return "x15kc" }
        if PlatformSupport.isQC71 { return "qc71" }
        return "unknown"
#endif
    }

    static var hasNvidiaGPU: Bool { PlatformSupport.hasNvidiaGPU }
}

enum ComponentGateState: Equatable {
    case visible
    case hidden
    case disabled(String)

    var isVisible: Bool {
        if case .visible = self { return true }
        return false
    }
    var isHidden: Bool {
        if case .hidden = self { return true }
        return false
    }
    var isDisabled: Bool {
        if case .disabled = self { return true }
        return false
    }
}

extension ComponentSpec {
    /// 按远程 gate 判断当前条目该怎么显示；无 gate 或不限制时返回 .visible
    func gateState(platform: String = ComponentGateEnvironment.currentPlatform,
                   hasNvidia: Bool = ComponentGateEnvironment.hasNvidiaGPU) -> ComponentGateState {
        guard let gate else { return .visible }
        if let platforms = gate.platforms, !platforms.isEmpty,
           !platforms.contains(platform) {
            switch gate.whenUnsupported {
            case .hide: return .hidden
            case .disable: return .disabled(gate.message ?? "当前机型暂未适配")
            }
        }
        if gate.requireNvidia && !hasNvidia {
            switch gate.whenMissingHardware {
            case .hide: return .hidden
            case .disable: return .disabled(gate.message ?? "未在设备树里找到Nvidia显卡")
            }
        }
        return .visible
    }
}

struct ComponentSpec {
    let id: String               // "llama" / "pytorch" / "userland" / "triton"（远程条目也可以用自定义 id）
    let title: String            // 卡片标题
    let entryName: String        // 卡内组件条目名
    let entrySub: String         // 卡内组件条目副题
    let installRootPath: String  // 旧式固定安装目录（Python runtime 组件为空）
    let pythonRuntimeDir: String? // Python 3.13 site-packages 下的 runtime 目录名
    let legacyInstallRootPath: String? // 旧版固定目录（仅 Cuda-torch 2.8 兼容识别/卸载）
    let githubRepo: String       // GitHub 仓库（owner/repo），组件各自独立
    let giteeRepo: String?       // Gitee 镜像仓库名；nil = 仅 GitHub 源
    let assetPrefix: String      // 资产名前缀（含版本前的连接符/字母）
    let assetSuffix: String      // 资产名后缀（含连接符和扩展名）
    let tagPrefix: String        // 独立 release 的 tag 前缀（优先匹配用）
    let logPath: String          // 安装/卸载日志（各组件一份，防并发互踩）
    var iconSymbol: String = "puzzlepiece.extension"  // 远程条目图标（SF Symbol）
    var iconURL: String? = nil                        // 远程条目图标图片地址（可选，优先于 SF Symbol）
    var iconTemplate: Bool = false                     // 远程条目图标是否按模板渲染（纯色 logo 跟随浅/深色）
    var tint: ComponentTint = .purple                 // 远程条目图标色调
    var handler: DriverCardHandler = .script          // 安装后端（远程条目用）
    var appName: String? = nil                        // App 条目：/Applications 下的 .app 名称（不填用 title）
    var bundleId: String? = nil                       // App 条目：可选的 CFBundleIdentifier，用于匹配已安装 App
    var isDriver: Bool = false                        // 驱动组条目（菜单显示「卸载驱动」而非「卸载组件」）
    var gate: ComponentGate? = nil                    // 远程机型 / 硬件门控配置（nil = 不限制）
}

enum ComponentUpdate {

    // MARK: - 版本与资产

    /// 从资产下载地址里抽版本号（资产名「前缀 + 版本 + 后缀」中间那段，
    /// 如 …/Hackintosh-cuda-llama-b12921-sm75.zip → "b12921"、
    /// …/cuda-torch-v2.8.0-x86_64.zip → "2.8.0"），
    /// 剥掉 v 前缀（与已装版本的 README 解析对齐）
    static func assetVersion(_ spec: ComponentSpec, assetURL: String) -> String? {
        let name = URL(string: assetURL)?.lastPathComponent ?? assetURL
        let head = spec.assetPrefix
        let tail = spec.assetSuffix
        guard name.hasPrefix(head), name.hasSuffix(tail),
              head.count + tail.count < name.count else { return nil }
        var v = String(name.dropFirst(head.count).dropLast(tail.count))
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v.isEmpty ? nil : v
    }

    /// 组件版本比较（2026-12-13）：版本是构建号（b12921）或 semver（2.8.0）。
    /// 两侧都是 b 构建号 → 按数字比；其余退回逐段 semver；都解析不了 → 不等即新。
    static func isNewer(_ latest: String, than installed: String) -> Bool {
        func normalize(_ s: String) -> String {
            var x = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if x.hasPrefix("v") || x.hasPrefix("V") { x.removeFirst() }
            return x
        }
        let l = normalize(latest), i = normalize(installed)
        if l == i { return false }
        let buildNum = { (s: String) -> Int? in
            guard s.count > 1, s.first == "b", let n = Int(s.dropFirst()) else { return nil }
            return n
        }
        if let a = buildNum(l), let b = buildNum(i) { return a > b }
        if let a = Int(l), let b = Int(i) { return a > b }
        func segments(_ s: String) -> [Int]? {
            let parts = s.split(separator: ".", omittingEmptySubsequences: false)
            guard !parts.isEmpty else { return nil }
            var out: [Int] = []
            for p in parts {
                guard let n = Int(p) else { return nil }
                out.append(n)
            }
            return out
        }
        if let a = segments(l), let b = segments(i) {
            for k in 0..<max(a.count, b.count) {
                let x = k < a.count ? a[k] : 0
                let y = k < b.count ? b[k] : 0
                if x != y { return x > y }
            }
            return false
        }
        // 都解析不了（非纯数字/构建号格式）：保守沿用“不相等即新”
        return true
    }

    /// 本机已装版本：
    /// · Python runtime 组件（Cuda-torch / Cuda-triton）优先读 site-packages 下
    ///   `cuda_*_runtime/VERSION`，再兼容旧版固定目录，最后才兜底 App 记账；
    ///   （旧版 Cuda-torch 2.8 的 UserDefaults 记录不能盖过新版 site-packages 安装）
    /// · 固定目录组件（llama / userland）沿用 App 记账优先，再 VERSION / README。
    static func installedVersion(_ spec: ComponentSpec) -> String? {
        let d = UserDefaults.standard
        if spec.handler == .app {
            return installedAppVersion(spec)
        }
        // 驱动组：读本机实际安装 / 已加载版本，而不是只看 App 点击安装记录
        if spec.handler == .script && spec.id == "nvidia" {
            if let v = NvidiaUpdate.installedVersion() { return v }
        }
        if spec.handler == .script && spec.id == "network" {
            if let v = NetworkUpdate.loadedVersion(bundleID: "com.zxystd.AirportItlwm")
                ?? NetworkUpdate.loadedVersion(bundleID: "com.zxystd.itlwm") { return v }
            if let v = NetworkUpdate.espVersion(NetworkUpdate.spec("wifi")) { return v }
            if let v = NetworkUpdate.installedTag, !v.isEmpty { return v }
        }
        let recorded = d.string(forKey: "aicomp.\(spec.id).installedVer")

        if spec.pythonRuntimeDir != nil {
            // 1) 新版 Python 3.13 site-packages 安装
            if let runtime = runtimeDirURL(spec), let v = versionFromVersionFile(runtime) {
                return v
            }
            // 2) 旧版固定目录兼容（Cuda-torch 2.8 的 /Library/SkyOneCode/pytorch-sm75）
            if let legacy = legacyInstallRootURL(spec) {
                if let v = versionFromVersionFile(legacy) { return v }
                if let v = versionFromReadme(legacy) { return v }
            }
            // 3) App 记账兜底
            if let recorded, !recorded.isEmpty { return recorded }
            return nil
        }

        // 1) Sky CC 自己记的账（本 App 安装的包；卸载时清空）
        if let recorded, !recorded.isEmpty { return recorded }
        // 2) 固定目录里的 VERSION / README
        if let root = legacyInstallRootURL(spec) {
            if let v = versionFromVersionFile(root) { return v }
            if let v = versionFromReadme(root) { return v }
        }
        // 3) 驱动未配置 installRootPath 时，按标准路径 /Library/SkyOneCode/<id>/VERSION 兜底
        if spec.isDriver {
            let standard = URL(fileURLWithPath: "/Library/SkyOneCode/\(spec.id)")
            if let v = versionFromVersionFile(standard) { return v }
            if let v = versionFromReadme(standard) { return v }
        }
        return nil
    }

    /// App 条目：检查 /Applications（及 ~/Applications）里是否已安装，读 Info.plist 版本
    static func installedAppVersion(_ spec: ComponentSpec) -> String? {
        let fm = FileManager.default
        let dirs = ["/Applications", NSHomeDirectory() + "/Applications"]
        let wantName: String = {
            let raw = (spec.appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let base = raw.isEmpty ? spec.title : raw
            return base.lowercased().hasSuffix(".app") ? base : base + ".app"
        }()
        let wantBundleID = (spec.bundleId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        func versionOf(_ appURL: URL) -> String? {
            let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
            guard let dict = NSDictionary(contentsOf: infoURL) as? [String: Any] else { return nil }
            if let v = dict["CFBundleShortVersionString"] as? String,
               !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let v = dict["CFBundleVersion"] as? String,
               !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }

        for dir in dirs {
            let dirURL = URL(fileURLWithPath: dir)
            if !wantBundleID.isEmpty,
               let children = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) {
                for child in children where child.pathExtension.lowercased() == "app" {
                    let infoURL = child.appendingPathComponent("Contents/Info.plist")
                    if let dict = NSDictionary(contentsOf: infoURL) as? [String: Any],
                       let bid = dict["CFBundleIdentifier"] as? String,
                       bid == wantBundleID,
                       let v = versionOf(child) {
                        return v
                    }
                }
            }
            let direct = dirURL.appendingPathComponent(wantName)
            if fm.fileExists(atPath: direct.path), let v = versionOf(direct) {
                return v
            }
        }
        return nil
    }

    /// 读取包内 VERSION 的 `version: x.y.z` 行
    private static func versionFromVersionFile(_ dir: URL) -> String? {
        let verFile = dir.appendingPathComponent("VERSION")
        guard let text = try? String(contentsOf: verFile, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("version:") {
                let v = t.dropFirst("version:".count).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    /// 兜底：包外安装（非本 App 装的）按 README 首行正则抽版本。
    /// 三种形态（2026-12-15 实测 llama 新包首行是括号格式）：
    /// 旧式 "# Hackintosh-cuda v3.4.2-sm75" → "3.4.2"；
    /// 构建号式 "… b12921-sm75" → "b12921"；
    /// 新式 "# Hackintosh-cuda llama (b12921) — …" → "b12921"（括号格式，无 -sm75 后缀）
    private static func versionFromReadme(_ dir: URL) -> String? {
        let readme = dir.appendingPathComponent("README.md")
        guard let text = try? String(contentsOf: readme, encoding: .utf8) else { return nil }
        let first = text.split(separator: "\n").first.map(String.init) ?? text
        // 新式：括号格式 "(b12921)" / "(1.0.0)"——b/B 并入（构建号），v 剥掉
        if let r = first.range(of: #"\((b|B|v)?[0-9]+(?:\.[0-9]+)*\)"#,
                               options: .regularExpression) {
            var token = String(first[r])
            token = String(token.dropFirst().dropLast())   // 剥括号
            if token.hasPrefix("v") || token.hasPrefix("V") {
                token = String(token.dropFirst())          // v 前缀不展示
            }
            return token
        }
        // 旧式："-sm75" 后缀格式
        guard let r = first.range(of: #"[0-9]+(?:\.[0-9]+)*-sm75"#,
                                  options: .regularExpression) else { return nil }
        var range = r
        // b 前缀并入版本号（b12921-sm75 → b12921）；v 前缀不并（2.8.0 展示无 v）
        if range.lowerBound > first.startIndex {
            let prev = first[first.index(before: range.lowerBound)]
            if prev == "b" || prev == "B" { range = first.index(before: range.lowerBound)..<range.upperBound }
        }
        let token = String(first[range])
        guard let cut = token.range(of: "-sm75") else { return nil }
        return String(token[..<cut.lowerBound])
    }

    /// Python runtime 组件在 site-packages 下的辅助目录（cuda_torch_runtime / cuda_triton_runtime）
    static func runtimeDirURL(_ spec: ComponentSpec) -> URL? {
        guard let name = spec.pythonRuntimeDir,
              let sp = python313SitePackages() else { return nil }
        return URL(fileURLWithPath: sp).appendingPathComponent(name)
    }

    /// 旧式固定安装目录；Python runtime 组件只返回它的旧版兼容目录（Cuda-torch 2.8）
    static func legacyInstallRootURL(_ spec: ComponentSpec) -> URL? {
        let path = spec.installRootPath.isEmpty
            ? (spec.legacyInstallRootPath ?? "")
            : spec.installRootPath
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// 安装完成 / 安装进度里展示的落点文案
    static func installTargetLabel(_ spec: ComponentSpec) -> String {
        if spec.pythonRuntimeDir != nil {
            return "Python 3.13 site-packages（\(spec.pythonRuntimeDir ?? "")）"
        }
        if spec.installRootPath.isEmpty {
            return spec.isDriver ? "驱动包安装脚本" : "组件安装脚本"
        }
        return spec.installRootPath
    }

    /// 下载地址：只信组件自己 release 缓存里按「前缀-版本-sm75.zip」匹配到的
    /// 精确地址（版本在名字里，拼不出来）
    static func downloadURL(_ spec: ComponentSpec, tag: String) -> String? {
        guard let rel = ComponentReleaseStore.cachedRelease(spec),
              rel.tag == tag, !rel.assetURL.isEmpty else { return nil }
        return rel.assetURL
    }

    /// GitHub 地址的下载候选：[直连, GitHub 代理...]；Gitee 地址只返回原始地址
    static func downloadCandidates(_ spec: ComponentSpec, tag: String) -> [GitHubProxy.Candidate] {
        guard let primary = downloadURL(spec, tag: tag) else { return [] }
        return GitHubProxy.candidates(for: primary)
    }

    /// 同步从 Gitee 镜像仓解析同 tag 的组件资产地址（GitHub 直连 + 代理都失败时才调用）
    static func giteeAssetURL(_ spec: ComponentSpec, tag: String) -> String? {
        guard let repo = spec.giteeRepo, !repo.isEmpty else { return nil }
        let urlString = "https://gitee.com/api/v5/repos/\(ReleaseFallback.giteeOwner)/\(repo)/releases?per_page=100&direction=desc"
        guard let url = URL(string: urlString) else { return nil }
        let sem = DispatchSemaphore(value: 0)
        var result: String?
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("SkyCC/\(AppVersion.short)", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            guard err == nil,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
            func trimV(_ s: String) -> String { s.hasPrefix("v") ? String(s.dropFirst()) : s }
            let want = trimV(tag)
            var fallback: String?
            for dict in list {
                guard let asset = ReleaseFallback.componentAssetURL(
                    in: dict, prefix: spec.assetPrefix, suffix: spec.assetSuffix) else { continue }
                if let t = dict["tag_name"] as? String, trimV(t) == want {
                    result = asset
                    return
                }
                if fallback == nil { fallback = asset }
            }
            result = fallback
        }
        task.resume()
        if sem.wait(timeout: .now() + 10) == .timedOut { task.cancel(); return nil }
        return result
    }

    /// 统一下载：优先 GitHub 直连 → GitHub 代理 → Gitee 镜像仓兜底。
    /// 返回 nil 表示已成功写入 destination，否则返回最后一条错误信息。
    static func downloadFile(spec: ComponentSpec,
                             tag: String,
                             to destination: URL,
                             progress: @escaping (Double) -> Void) -> String? {
        guard let primary = downloadURL(spec, tag: tag) else {
            return "release 缓存里没有 \(spec.title) 安装包——先检查更新"
        }
        let fm = FileManager.default
        let isGitee = URL(string: primary)?.host?.lowercased().contains("gitee.com") == true
        var lastError: String?

        func attempt(_ candidates: [GitHubProxy.Candidate]) -> Bool {
            for candidate in candidates {
                guard let url = URL(string: candidate.url) else {
                    lastError = "无法构造下载地址"
                    continue
                }
                try? fm.removeItem(at: destination)
                let group = DispatchGroup()
                var moveError: String?
                group.enter()
                var req = URLRequest(url: url)
                req.timeoutInterval = 60
                let task = URLSession.shared.downloadTask(with: req) { tmpURL, response, err in
                    defer { group.leave() }
                    if let err {
                        moveError = err.localizedDescription
                        return
                    }
                    if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                        moveError = "下载失败（HTTP \(code)）：\(url.absoluteString)"
                        return
                    }
                    guard let tmpURL else { moveError = "下载未返回文件"; return }
                    do { try fm.moveItem(at: tmpURL, to: destination) }
                    catch { moveError = error.localizedDescription }
                }
                let obs = task.progress.observe(\.fractionCompleted) { obj, _ in
                    progress(obj.fractionCompleted)
                }
                task.resume()
                group.wait()
                obs.invalidate()
                if let moveError {
                    lastError = moveError
                    continue
                }
                if let prefix = candidate.prefix { GitHubProxy.markWorking(prefix) }
                return true
            }
            return false
        }

        if attempt(GitHubProxy.candidates(for: primary)) { return nil }
        // GitHub 直连和全部代理都失败，最后用 Gitee 镜像仓兜底
        if !isGitee, let gitee = giteeAssetURL(spec, tag: tag), gitee != primary {
            if attempt(GitHubProxy.candidates(for: gitee)) { return nil }
        }
        return lastError ?? "下载失败：GitHub 直连、代理和 Gitee 均不可用"
    }

    // MARK: - Python 3.13 预检（Cuda-torch / Cuda-triton 共用）

    /// Cuda-torch / Cuda-triton 都是 cp313 构建，必须 CPython 3.13。
    /// 检查路径与包内 install.sh 的 find_py313 一致（绝对路径优先，最后落到 PATH）。
    /// 找到返回可执行文件路径，nil = 没有（旧版 Cuda-torch 的 install.sh 会静默下载并
    /// 安装 python.org 官方 3.13.16；Cuda-triton 不会，Sky CC 在装之前直接提示）。
    static func python313Path() -> String? {
        let fm = FileManager.default
        // 与 install.sh 一致的绝对路径清单（sudo secure_path 没有 /usr/local/bin）
        let candidates = [
            "/usr/local/bin/python3.13",
            "/opt/homebrew/bin/python3.13",
            "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13",
        ]
        for c in candidates {
            guard fm.isExecutableFile(atPath: c) else { continue }
            if Self.verifyPython313(at: c) { return c }
        }
        // 用户 PATH 里的 python3.13：只找 3.13 专用可执行文件，直接遍历 PATH，
        // 不经过 shell，也不碰 /usr/bin/python3（macOS 的 python3 是开发者工具桩，
        // 启动它会弹「安装命令行开发者工具」下载窗）。
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        for dir in pathDirs {
            let path = (dir as NSString).appendingPathComponent("python3.13")
            guard path != "/usr/bin/python3.13",
                  fm.isExecutableFile(atPath: path),
                  Self.verifyPython313(at: path) else { continue }
            return path
        }
        return nil
    }

    private static let sitePackagesLock = NSLock()
    private static var cachedPython313SitePackages: String?

    /// Python 3.13 官方 site-packages 路径。只检查固定目录，用于启动期和页面
    /// 刷新时判断组件安装位置——绝不能在这里探测或启动 Python 进程，否则没有
    /// Python 3.13 的机器会被 PATH 里的 /usr/bin/python3 触发系统开发者工具下载弹窗。
    static func python313SitePackages() -> String? {
        sitePackagesLock.lock()
        let cached = cachedPython313SitePackages
        sitePackagesLock.unlock()
        if let cached { return cached }

        let fm = FileManager.default
        let known = [
            "/Library/Frameworks/Python.framework/Versions/3.13/lib/python3.13/site-packages",
            "/opt/homebrew/lib/python3.13/site-packages",
            "/usr/local/lib/python3.13/site-packages",
        ]
        for p in known where fm.fileExists(atPath: p) {
            sitePackagesLock.lock()
            cachedPython313SitePackages = p
            sitePackagesLock.unlock()
            return p
        }
        return nil
    }

    /// 确认是 3.13.x（与 install.sh 口径一致：主版本号必须正好 3.13）
    private static func verifyPython313(at path: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["-c", "import sys; assert sys.version_info[:2] == (3, 13), sys.version"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// 用组件 release 缓存 + 本机版本算状态（不发网络请求；与 NetworkUpdateState 同形复用）。
    /// 口径：release 没附带组件资产 = 没有可更的包，**不给任何提示**（2026-12-13 用户定），
    /// 直接按「无更新」走；没查过且没装 = unknown。
    static func stateFromCache(_ spec: ComponentSpec) -> NetworkUpdateState {
        if spec.handler == .app { return appStateFromCache(spec) }
        let installed = installedVersion(spec)
        guard let rel = ComponentReleaseStore.cachedRelease(spec) else {
            // 还没查过：装了就安安静静显示已装（组件线可能还没发过独立 release）
            guard let installed else { return .unknown }
            return .upToDate(installed: installed, latest: installed)
        }
        guard !rel.assetURL.isEmpty, !rel.version.isEmpty else {
            guard let installed else { return .notInstalled }
            return .upToDate(installed: installed, latest: installed)
        }
        guard let installed else { return .notInstalled }
        if isNewer(rel.version, than: installed) { return .available(installed: installed, latest: rel.version) }
        // 本机可能比线上还新——已最新，latest 显示取两者较新的，避免倒退文案
        return .upToDate(installed: installed,
                         latest: isNewer(installed, than: rel.version) ? installed : rel.version)
    }

    /// App 条目状态：本机 /Applications 版本与远程版本一致 = 已是最新；不一致 = 可更新
    static func appStateFromCache(_ spec: ComponentSpec) -> NetworkUpdateState {
        let installed = installedAppVersion(spec)
        guard let rel = ComponentReleaseStore.cachedRelease(spec),
              !rel.assetURL.isEmpty, !rel.version.isEmpty else {
            if let installed {
                return .upToDate(installed: installed, latest: installed)
            }
            return .notInstalled
        }
        guard let installed else { return .notInstalled }
        let a = installed.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        let b = rel.version.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        if a == b || !isNewer(rel.version, than: installed) {
            let latest = isNewer(installed, than: rel.version) ? installed : rel.version
            return .upToDate(installed: installed, latest: latest)
        }
        return .available(installed: installed, latest: rel.version)
    }
}

// MARK: - 组件独立 release（2026-12-13 三独立发版定案）

/// 组件自己的 release 检查结果
struct ComponentRelease {
    var tag: String          // "llama-b12921" / "cuda-torch-v2.8.0"
    var version: String      // 资产名里抽出的版本（剥 v）：b12921 / 2.8.0
    var assetURL: String     // 按「前缀 + 版本 + 后缀」匹配到的精确下载地址
    var notes: String        // release body 全文（组件自己的块，不再拆分）
    var published: Date?
    var sourceRepo: String = ""   // 该缓存来自哪个 GitHub 仓库（换仓后旧缓存自动失效）
}

/// 组件 release 检查 + 缓存（与 NvidiaUpdate 同一套口径：60s 软节流，
/// 超窗重拉；GitHub 主源 → Gitee 备源（仅配置了 giteeRepo 的组件）；按 tag/资产匹配）
enum ComponentReleaseStore {

    private static let throttle: TimeInterval = 60

    // MARK: 缓存（UserDefaults，key 按组件 id 分）

    private static func key(_ spec: ComponentSpec, _ field: String) -> String {
        "aicomp.\(spec.id).\(field)"
    }

    static func cachedRelease(_ spec: ComponentSpec) -> ComponentRelease? {
        let d = UserDefaults.standard
        guard let tag = d.string(forKey: key(spec, "tag")), !tag.isEmpty,
              d.string(forKey: key(spec, "repo")) == spec.githubRepo else { return nil }
        var published: Date?
        if let s = d.string(forKey: key(spec, "published")), !s.isEmpty {
            published = ISO8601DateFormatter().date(from: s)
        }
        return ComponentRelease(tag: tag,
                                  version: d.string(forKey: key(spec, "version")) ?? "",
                                  assetURL: d.string(forKey: key(spec, "assetURL")) ?? "",
                                  notes: d.string(forKey: key(spec, "notes")) ?? "",
                                  published: published,
                                  sourceRepo: d.string(forKey: key(spec, "repo")) ?? "")
    }

    private static func save(_ spec: ComponentSpec, _ rel: ComponentRelease) {
        let d = UserDefaults.standard
        let iso = ISO8601DateFormatter()
        d.set(rel.tag, forKey: key(spec, "tag"))
        d.set(rel.version, forKey: key(spec, "version"))
        d.set(rel.assetURL, forKey: key(spec, "assetURL"))
        d.set(rel.notes, forKey: key(spec, "notes"))
        d.set(rel.published.map { iso.string(from: $0) } ?? "", forKey: key(spec, "published"))
        d.set(rel.sourceRepo, forKey: key(spec, "repo"))
    }

    static func lastChecked(_ spec: ComponentSpec) -> Date? {
        guard let s = UserDefaults.standard.string(forKey: key(spec, "checkedAt")) else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    private static func clearReleaseCache(_ spec: ComponentSpec) {
        let d = UserDefaults.standard
        for field in ["tag", "version", "assetURL", "notes", "published", "repo"] {
            d.removeObject(forKey: key(spec, field))
        }
    }

    private static func markChecked(_ spec: ComponentSpec) {
        UserDefaults.standard.set(ISO8601DateFormatter().string(from: Date()),
                                  forKey: key(spec, "checkedAt"))
    }

    // MARK: 检查更新

    /// 异步查组件最新 release。completion 在主线程：
    /// .success(nil) = 查通了但还没有本组件的独立 release；.failure = 双源都拉不到。
    /// 60 秒软节流内直接回缓存；超窗（同 tag 也）重拉——同版本资产补传/变更能看到。
    static func fetchLatest(_ spec: ComponentSpec,
                            completion: @escaping (Result<ComponentRelease?, Error>) -> Void) {
        if let last = lastChecked(spec), Date().timeIntervalSince(last) < throttle,
           let cached = cachedRelease(spec) {
            DispatchQueue.main.async { completion(.success(cached)) }
            return
        }
        fetchFrom(.github, spec) { ghResult in
            switch ghResult {
            case .success(let rel):
                if let rel { save(spec, rel) } else { clearReleaseCache(spec) }
                markChecked(spec)
                DispatchQueue.main.async { completion(.success(rel)) }
            case .failure(let ghError):
                // 配有 Gitee 镜像仓的组件走备源（llama / pytorch 同名仓尚未创建，失败后报错）
                guard spec.giteeRepo != nil else {
                    markChecked(spec)
                    DispatchQueue.main.async { completion(.failure(ghError)) }
                    return
                }
                fetchFrom(.gitee, spec) { geResult in
                    if case .success(let rel) = geResult {
                        if let rel { save(spec, rel) } else { clearReleaseCache(spec) }
                    }
                    markChecked(spec)
                    DispatchQueue.main.async { completion(geResult) }
                }
            }
        }
    }

    private enum Source { case github, gitee }

    /// 拉 releases 列表，按 tag 前缀找第一个（最新）命中，解析出 ComponentRelease。
    /// 没有命中前缀的 release → success(nil)。
    private static func fetchFrom(_ source: Source, _ spec: ComponentSpec,
                                  completion: @escaping (Result<ComponentRelease?, Error>) -> Void) {
        let urlString: String
        switch source {
        case .github:
            urlString = "https://api.github.com/repos/\(spec.githubRepo)/releases?per_page=100"
        case .gitee:
            guard let giteeRepo = spec.giteeRepo else {
                completion(.failure(NSError(domain: "ComponentUpdate", code: -1,
                                            userInfo: [NSLocalizedDescriptionKey: "该组件未配置 Gitee 镜像仓"])))
                return
            }
            // direction=desc 必须带：Gitee 列表默认按创建时间升序（最老在前），
            // 不带的话组件发第二个版本后会过滤到最老的 release（2026-12-13）
            urlString = "https://gitee.com/api/v5/repos/\(ReleaseFallback.giteeOwner)/\(giteeRepo)/releases?per_page=100&direction=desc"
        }
        guard URL(string: urlString) != nil else {
            completion(.failure(NSError(domain: "ComponentUpdate", code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: "无法构造请求地址"])))
            return
        }
        // GitHub 直连失败时自动按顺序尝试代理；Gitee 走自身直连
        let candidates = source == .github
            ? GitHubProxy.candidates(for: urlString)
            : [GitHubProxy.Candidate(url: urlString, prefix: nil)]
        fetchReleaseList(candidates: candidates, index: 0, spec: spec, completion: completion)
    }

    /// 依次尝试 [直连, 代理...] 拉 releases 列表
    private static func fetchReleaseList(candidates: [GitHubProxy.Candidate],
                                         index: Int,
                                         spec: ComponentSpec,
                                         completion: @escaping (Result<ComponentRelease?, Error>) -> Void) {
        guard index < candidates.count else {
            completion(.failure(NSError(domain: "ComponentUpdate", code: -2,
                                        userInfo: [NSLocalizedDescriptionKey: "GitHub 直连与代理均不可用"])))
            return
        }
        let candidate = candidates[index]
        guard let url = URL(string: candidate.url) else {
            fetchReleaseList(candidates: candidates, index: index + 1, spec: spec, completion: completion)
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("SkyCC/3.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, error in
            guard error == nil,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                let msg = error?.localizedDescription
                    ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)"
                if index + 1 < candidates.count {
                    fetchReleaseList(candidates: candidates, index: index + 1, spec: spec, completion: completion)
                } else {
                    completion(.failure(NSError(domain: "ComponentUpdate", code: -2,
                                                userInfo: [NSLocalizedDescriptionKey: msg])))
                }
                return
            }
            if let prefix = candidate.prefix { GitHubProxy.markWorking(prefix) }
            // 列表最新在前：优先找 tag 前缀命中且带本组件资产的 release；
            // 若独立仓库的 tag 命名有变化，再按资产名兜底匹配（资产前缀已按组件区分）。
            func matchRelease(requireTagPrefix: Bool) -> (dict: [String: Any], tag: String, assetURL: String)? {
                for dict in list {
                    guard let tag = dict["tag_name"] as? String, !tag.isEmpty else { continue }
                    if requireTagPrefix, !tag.hasPrefix(spec.tagPrefix) { continue }
                    guard let assetURL = ReleaseFallback.componentAssetURL(
                        in: dict, prefix: spec.assetPrefix, suffix: spec.assetSuffix) else { continue }
                    return (dict, tag, assetURL)
                }
                return nil
            }
            guard let hit = matchRelease(requireTagPrefix: true) ?? matchRelease(requireTagPrefix: false) else {
                completion(.success(nil))
                return
            }
            let dict = hit.dict, tag = hit.tag, assetURL = hit.assetURL
            let version = ComponentUpdate.assetVersion(spec, assetURL: assetURL) ?? ""
            let notes = ((dict["body"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var published: Date?
            if let s = (dict["published_at"] as? String) ?? (dict["created_at"] as? String) {
                published = ISO8601DateFormatter().date(from: s)
            }
            completion(.success(ComponentRelease(tag: tag,
                                                   version: version,
                                                   assetURL: assetURL,
                                                   notes: notes,
                                                   published: published,
                                                   sourceRepo: spec.githubRepo)))
        }.resume()
    }
}

// MARK: - 安装器（管理员授权执行，复用 DriverInstaller 提权机制）

struct ComponentInstaller {
    static func install(_ spec: ComponentSpec,
                        tag: String,
                        onPhase: @escaping (DriverInstallPhase) -> Void,
                        onLog: @escaping (String) -> Void = { _ in }) {
        let emit: (DriverInstallPhase) -> Void = { p in
            DispatchQueue.main.async { onPhase(p) }
        }
        let emitLog: (String) -> Void = { line in
            DispatchQueue.main.async { onLog(line) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let work = fm.temporaryDirectory.appendingPathComponent("mc-comp-\(spec.id)-\(tag)")
            try? fm.removeItem(at: work)
            guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else {
                emit(.failed("无法创建临时目录")); return
            }

            // 1) 下载组件资产：优先 GitHub 直连 → 代理 → Gitee 兜底
            guard let primaryURL = ComponentUpdate.downloadURL(spec, tag: tag) else {
                emit(.failed("组件 release 缓存里没有 \(spec.title) 组件包——先检查更新"))
                return
            }
            // 从资产名抽版本号（安装成功后记账用；新包 README 没有版本号，
            // Sky CC 必须自己记：aicomp.<id>.installedVer）
            let assetVer = ComponentUpdate.assetVersion(spec, assetURL: primaryURL)
            let archive = work.appendingPathComponent("component.zip")
            if let err = ComponentUpdate.downloadFile(spec: spec, tag: tag, to: archive,
                                                      progress: { emit(.downloading(progress: $0)) }) {
                emit(.failed(err)); return
            }

            // 2) 解压
            emit(.extracting)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", archive.path, work.path]
            do {
                try unzip.run(); unzip.waitUntilExit()
                if unzip.terminationStatus != 0 {
                    emit(.failed("解压失败（退出码 \(unzip.terminationStatus)）")); return
                }
            } catch {
                emit(.failed("解压出错：\(error.localizedDescription)")); return
            }
            try? fm.removeItem(at: archive)

            // 3) 找包内 install.sh（根目录或一层子目录都找，包内目录名随包自带）
            guard let script = findInstallScript(in: work) else {
                emit(.failed("包里没有安装脚本（install.sh）")); return
            }
            let payload = script.deletingLastPathComponent()
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

            // 4) 管理员授权执行（2026-12-11 用户定：要提权——install.sh 装完要重建内核缓存）
            emit(.authorizing)
            let logURL = URL(fileURLWithPath: spec.logPath)

            // runner 脚本：进 payload 目录、清日志、跑 install.sh，输出全部重定向到日志文件
            // （提权执行期间 DriverInstaller.runWithAdminPrivileges 轮询该日志回传 UI）
            let runner = work.appendingPathComponent("mc-comp-runner.sh")
            let runnerBody = """
            #!/bin/bash
            export LOG=\(DriverInstaller.sh(logURL.path))
            cd \(DriverInstaller.sh(payload.path)) || {
              printf '   STOP: 无法进入安装目录\\n' > "$LOG"
              exit 2
            }
            : > "$LOG"
            printf '== Sky CC：开始安装组件 %s ==\\n' "$(date)" >> "$LOG"
            exec /bin/bash \(DriverInstaller.sh(script.lastPathComponent)) >> "$LOG" 2>&1
            """
            do {
                try runnerBody.write(to: runner, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runner.path)
            } catch {
                emit(.failed("无法写入提权执行脚本：\(error.localizedDescription)")); return
            }

            let result = DriverInstaller.runWithAdminPrivileges(executable: runner.path,
                                                                logURL: logURL,
                                                                deadline: 20 * 60) { elapsed, line in
                emit(.installing(elapsed: elapsed))
                if let line { emitLog(line) }
            }

            if result.timedOut {
                emit(.failed("安装超过 20 分钟仍未结束，已中断等待（日志：\(spec.logPath)）"))
                return
            }
            if result.ok {
                // 记账：装的是哪个版本（README 没有版本号，靠这里）
                if let assetVer {
                    UserDefaults.standard.set(assetVer, forKey: "aicomp.\(spec.id).installedVer")
                }
                emitLog("安装完成 → \(ComponentUpdate.installTargetLabel(spec))（如提示需重建内核缓存请按包内说明重启）")
                emit(.succeeded)
            } else {
                let logText = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
                emit(.failed("安装失败（详见日志 \(spec.logPath)）："
                             + (logText.split(separator: "\n").last.map(String.init) ?? "")))
            }
        }
    }

    /// 卸载：
    /// · Cuda-torch / Cuda-triton：执行 site-packages 下各自 runtime 目录里的 uninstall.sh；
    ///   Cuda-torch 若还残留旧版 /Library/SkyOneCode/pytorch-sm75，也一并清掉。
    /// · llama / userland：保持提权删除固定安装目录。
    /// （2026-12-12 用户要求：组件卡也要有卸载，与重新安装合并进下拉菜单）
    static func uninstall(_ spec: ComponentSpec,
                          onPhase: @escaping (DriverInstallPhase) -> Void,
                          onLog: @escaping (String) -> Void = { _ in }) {
        let emit: (DriverInstallPhase) -> Void = { p in
            DispatchQueue.main.async { onPhase(p) }
        }
        let emitLog: (String) -> Void = { line in
            DispatchQueue.main.async { onLog(line) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let runtimeDir = spec.pythonRuntimeDir != nil ? ComponentUpdate.runtimeDirURL(spec) : nil
            var fixedRoot = spec.pythonRuntimeDir == nil ? ComponentUpdate.legacyInstallRootURL(spec) : nil
            if fixedRoot == nil, spec.isDriver {
                fixedRoot = URL(fileURLWithPath: "/Library/SkyOneCode/\(spec.id)")
            }
            let legacyRoot = spec.pythonRuntimeDir != nil ? ComponentUpdate.legacyInstallRootURL(spec) : nil

            let hasRuntime = runtimeDir.map { fm.fileExists(atPath: $0.path) } ?? false
            let hasFixed = fixedRoot.map { fm.fileExists(atPath: $0.path) } ?? false
            let hasLegacy = legacyRoot.map { fm.fileExists(atPath: $0.path) } ?? false
            guard hasRuntime || hasFixed || hasLegacy else {
                let target = runtimeDir?.path ?? fixedRoot?.path ?? legacyRoot?.path ?? spec.title
                emit(.failed("未发现已安装的组件（\(target) 不存在）")); return
            }

            enum Step {
                case runScript(URL)
                case removeDir(URL)
            }
            var steps: [Step] = []
            var targets: [String] = []

            if hasRuntime, let runtimeDir {
                let script = runtimeDir.appendingPathComponent("uninstall.sh")
                guard fm.fileExists(atPath: script.path) else {
                    emit(.failed("未找到卸载脚本：\(script.path)")); return
                }
                steps.append(.runScript(script))
                targets.append(runtimeDir.path)
            }
            if hasFixed, let fixedRoot {
                steps.append(.removeDir(fixedRoot))
                targets.append(fixedRoot.path)
            }
            if hasLegacy, let legacyRoot {
                let script = legacyRoot.appendingPathComponent("uninstall.sh")
                if fm.fileExists(atPath: script.path) {
                    steps.append(.runScript(script))
                } else {
                    steps.append(.removeDir(legacyRoot))
                }
                targets.append(legacyRoot.path)
            }

            emit(.authorizing)
            let work = fm.temporaryDirectory.appendingPathComponent("mc-comp-\(spec.id)-uninstall")
            try? fm.removeItem(at: work)
            guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else {
                emit(.failed("无法创建临时目录")); return
            }
            let runner = work.appendingPathComponent("mc-comp-uninstall.sh")
            let commandLines = steps.map { step -> String in
                switch step {
                case .runScript(let script):
                    return """
                    printf '\\n-- 运行 %s --\\n' \(DriverInstaller.sh(script.path)) >> "$LOG"
                    /bin/bash \(DriverInstaller.sh(script.path)) >> "$LOG" 2>&1 || status=$?
                    """
                case .removeDir(let dir):
                    return """
                    printf '\\n-- 删除 %s --\\n' \(DriverInstaller.sh(dir.path)) >> "$LOG"
                    rm -rf \(DriverInstaller.sh(dir.path)) >> "$LOG" 2>&1 || status=$?
                    """
                }
            }.joined(separator: "\n")
            let body = """
            #!/bin/bash
            export LOG=\(DriverInstaller.sh(spec.logPath))
            : > "$LOG"
            printf '== Sky CC：开始卸载组件 %s ==\\n' "$(date)" >> "$LOG"
            status=0
            \(commandLines)
            printf 'UNINSTALL_DONE\\n' >> "$LOG"
            exit "$status"
            """
            do {
                try body.write(to: runner, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runner.path)
            } catch {
                emit(.failed("无法写入卸载脚本：\(error.localizedDescription)")); return
            }

            emit(.installing(elapsed: 0))
            let logURL = URL(fileURLWithPath: spec.logPath)
            let result = DriverInstaller.runWithAdminPrivileges(executable: runner.path,
                                                                logURL: logURL,
                                                                deadline: 5 * 60) { elapsed, line in
                emit(.installing(elapsed: elapsed))
                if let line { emitLog(line) }
            }

            let stillThere = (hasRuntime && runtimeDir.map { fm.fileExists(atPath: $0.path) } == true)
                || (hasFixed && fixedRoot.map { fm.fileExists(atPath: $0.path) } == true)
                || (hasLegacy && legacyRoot.map { fm.fileExists(atPath: $0.path) } == true)
            if result.timedOut {
                emit(.failed("卸载超过 5 分钟仍未结束，已中断等待（日志：\(spec.logPath)）"))
            } else if result.ok, !stillThere {
                // 清账：安装项都移除了，本 App 记的版本号也清掉
                UserDefaults.standard.removeObject(forKey: "aicomp.\(spec.id).installedVer")
                emitLog("卸载完成 → 已移除 \(targets.joined(separator: "、"))")
                emit(.succeeded)
            } else {
                emit(.failed("卸载失败（详见日志 \(spec.logPath)）"))
            }
        }
    }

    /// 包内找安装脚本：当前目录 install.command 优先、install.sh 兜底，找不到再递归子目录
    /// （与 DriverInstaller / NetworkInstaller 同一套查找口径，支持多层目录壳的驱动包）
    private static func findInstallScript(in dir: URL) -> URL? {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        for name in ["install.command", "install.sh"] {
            if let hit = children.first(where: { !$0.hasDirectoryPath && $0.lastPathComponent == name }) {
                return hit
            }
        }
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard child.hasDirectoryPath, !child.lastPathComponent.hasPrefix(".") else { continue }
            if let found = findInstallScript(in: child) { return found }
        }
        return nil
    }
}

// MARK: - App 条目安装器（下载到「下载」文件夹后调起 dmg / pkg）

struct AppInstaller {
    static func downloadAndOpen(_ spec: ComponentSpec,
                                tag: String,
                                onPhase: @escaping (DriverInstallPhase) -> Void,
                                onLog: @escaping (String) -> Void = { _ in }) {
        let emit: (DriverInstallPhase) -> Void = { p in
            DispatchQueue.main.async { onPhase(p) }
        }
        let emitLog: (String) -> Void = { line in
            DispatchQueue.main.async { onLog(line) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let urlString = ComponentUpdate.downloadURL(spec, tag: tag),
                  let url = URL(string: urlString) else {
                emit(.failed("App release 缓存里没有 \(spec.title) 安装包——先检查更新"))
                return
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "dmg" || ext == "pkg" else {
                emit(.failed("App 安装包只支持 dmg / pkg，当前资产是 .\(ext)"))
                return
            }
            let fm = FileManager.default
            let downloads: URL
            do {
                downloads = try fm.url(for: .downloadsDirectory,
                                       in: .userDomainMask,
                                       appropriateFor: nil,
                                       create: true)
            } catch {
                emit(.failed("无法访问「下载」文件夹：\(error.localizedDescription)"))
                return
            }
            let rawName = url.lastPathComponent.isEmpty ? "\(spec.id).\(ext)" : url.lastPathComponent
            let dest = Self.uniqueDestination(downloads.appendingPathComponent(rawName))
            let tmp = fm.temporaryDirectory.appendingPathComponent("mc-app-\(spec.id)-\(UUID().uuidString).download")

            // 优先 GitHub 直连 → 代理 → Gitee 兜底
            if let err = ComponentUpdate.downloadFile(spec: spec, tag: tag, to: tmp,
                                                      progress: { emit(.downloading(progress: $0)) }) {
                try? fm.removeItem(at: tmp)
                emit(.failed(err))
                return
            }
            do {
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: tmp, to: dest)
            } catch {
                try? fm.removeItem(at: tmp)
                emit(.failed("移动到「下载」文件夹失败：\(error.localizedDescription)"))
                return
            }

            emitLog("已下载到 \(dest.path)")
            let opened = DispatchQueue.main.sync { NSWorkspace.shared.open(dest) }
            if opened {
                emitLog("已调起 \(dest.lastPathComponent)")
                emit(.succeeded)
            } else {
                emit(.failed("已下载到 \(dest.path)，但系统无法打开该文件"))
            }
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
