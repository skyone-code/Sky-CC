//
//  ComponentUpdate.swift
//  「组件」数据层 + 安装器（2026-12-11 用户定案；2026-12-13 命名去 AI 化）
//
//  组件 = Hackintosh CUDA sm_75 可选包，装到 /Library/SkyOneCode 下。
//  2026-12-13 起组件扩成两个：
//  llama（llama.cpp CUDA backend）+ pytorch（PyTorch），同一套版式两张卡。
//
//  发版口径（2026-12-13 用户定案）：**三个独立 release**（GitHub + Gitee 双端
//  各发三个，同一对仓库）——
//    ① 基础驱动 v3.4.3（tag 打在 kext main，NvidiaUpdate 管这条线，不动）
//    ② llama：tag 形如 llama-b12921（打在 cuda-userland）
//    ③ pytorch：tag 形如 pytorch-v2.8.0（打在 cuda-userland）
//  组件**各自查自己的 release**：releases 列表按 tag 前缀过滤（llama- / pytorch-），
//  不再从驱动 release 里顺带匹配资产；更新说明也不再拆块（各 release 的 body
//  本来就是自己一块，全文直显）。
//
//  资产名形如 `Hackintosh-cuda-llama-b12921-sm75.zip`——按「-」切第 4 段就是
//  版本号（b12921 / v2.8.0），展示与比较时剥掉 v 前缀（保留 b 构建号前缀）。
//  资产匹配按「前缀-版本-sm75.zip」模式匹配（ReleaseFallback.componentAssetURL）。
//  旧名字 Hackintosh-cuda-v{tag}-sm75.zip 不回退。
//
//  安装需**管理员授权**（2026-12-11 用户定）：install.sh 校验 SHA256SUMS 后装到
//  /Library/SkyOneCode 下，装完重建内核缓存——复用 DriverInstaller 的
//  runWithAdminPrivileges 提权 + 日志轮询（与驱动/网卡安装同一套机制）。
//

import Foundation
import SwiftUI

/// 一个可选组件的全部身份信息（llama / pytorch 共用一套版式与安装器）
struct ComponentSpec {
    let id: String               // "llama" / "pytorch"（DriverInstallCenter 槽位选择用）
    let title: String            // 卡片标题
    let entryName: String        // 卡内组件条目名
    let entrySub: String         // 卡内组件条目副题
    let installRootPath: String  // 安装目录（install.sh 的固定落点）
    let assetPrefix: String      // 资产名前缀（匹配「前缀-版本-sm75.zip」）
    let tagPrefix: String        // 独立 release 的 tag 前缀（releases 列表过滤用）
    let logPath: String          // 安装/卸载日志（两个组件各一份，防并发互踩）

    var installRoot: URL { URL(fileURLWithPath: installRootPath) }
}

enum ComponentUpdate {

    // MARK: - 组件清单（加新可选包在这里扩一个实例 + 一个 DriverInstallCenter 槽位）

    static let llama = ComponentSpec(
        id: "llama",
        title: "Hackintosh-cuda-llama",
        entryName: "llama CUDA sm_75",
        entrySub: "N 卡 AI 环境 · llama.cpp CUDA backend（NVK 用户态 CUDA 兼容层）",
        installRootPath: "/Library/SkyOneCode/hackintosh-cuda-sm75",
        assetPrefix: "Hackintosh-cuda-llama",
        tagPrefix: "llama-",
        logPath: "/tmp/mc-llama-install.log")

    static let pytorch = ComponentSpec(
        id: "pytorch",
        title: "Hackintosh-cuda-pytorch",
        entryName: "pytorch CUDA sm_75",
        entrySub: "PyTorch 2.8 GPU 版（基于 CUDA 用户态在 sm_75 上全量构建）",
        // 2026-12-13 实测包内 install.sh：dest=/Library/SkyOneCode/pytorch-sm75
        installRootPath: "/Library/SkyOneCode/pytorch-sm75",
        assetPrefix: "Hackintosh-cuda-pytorch",
        tagPrefix: "pytorch-",
        logPath: "/tmp/mc-pytorch-install.log")

    static let userland = ComponentSpec(
        id: "userland",
        title: "Hackintosh-cuda-userland",
        entryName: "CUDA Userland sm_75",
        entrySub: "CUDA 用户态运行时 · 13 库 + sm_75 内核镜像 · llama / pytorch 依赖底座",
        // 2026-12-14 release body 明确：安装到 /Library/SkyOneCode/cuda-sm75
        installRootPath: "/Library/SkyOneCode/cuda-sm75",
        assetPrefix: "Hackintosh-cuda-userland",
        tagPrefix: "userland-",
        logPath: "/tmp/mc-userland-install.log")

    // MARK: - 版本与资产

    /// 从资产下载地址里抽版本号（资产名「前缀-版本-sm75.zip」的第 4 段，
    /// 如 …/Hackintosh-cuda-llama-b12921-sm75.zip → "b12921"），
    /// 剥掉 v 前缀（pytorch 资产 v2.8.0 → 2.8.0，与已装版本的 README 解析对齐）
    static func assetVersion(_ spec: ComponentSpec, assetURL: String) -> String? {
        let name = URL(string: assetURL)?.lastPathComponent ?? assetURL
        let head = "\(spec.assetPrefix)-"
        let tail = "-sm75.zip"
        guard name.hasPrefix(head), name.hasSuffix(tail),
              head.count + tail.count <= name.count else { return nil }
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

    /// 本机已装版本（2026-12-15 更新）：优先 Sky CC 自己记账（本 App 装的包，
    /// install.sh 成功后写入 UserDefaults、卸载清掉）；包外安装按包内 VERSION 文件
    /// 或 README 首行正则兜底（详见 installedVersion 内注释，三种形态都支持）。
    static func installedVersion(_ spec: ComponentSpec) -> String? {
        // 1) Sky CC 自己记的账（本 App 安装的包；卸载时清空）
        let d = UserDefaults.standard
        if let v = d.string(forKey: "aicomp.\(spec.id).installedVer"), !v.isEmpty {
            return v
        }
        // 2) 包内 VERSION 文件（2026-12-13 实测：pytorch 包自带，首行 "version: 2.8.0"）
        let verFile = spec.installRoot.appendingPathComponent("VERSION")
        if let text = try? String(contentsOf: verFile, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("version:") {
                    let v = t.dropFirst("version:".count).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { return v }
                }
            }
        }
        // 3) 兜底：包外安装（非本 App 装的）按 README 首行正则抽版本。
        //    三种形态（2026-12-15 实测 llama 新包首行是括号格式）：
        //    旧式 "# Hackintosh-cuda v3.4.2-sm75" → "3.4.2"；
        //    构建号式 "… b12921-sm75" → "b12921"；
        //    新式 "# Hackintosh-cuda llama (b12921) — …" → "b12921"（括号格式，无 -sm75 后缀）
        let readme = spec.installRoot.appendingPathComponent("README.md")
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

    /// 下载地址：只信组件自己 release 缓存里按「前缀-版本-sm75.zip」匹配到的
    /// 精确地址（版本在名字里，拼不出来）
    static func downloadURL(_ spec: ComponentSpec, tag: String) -> String? {
        guard let rel = ComponentReleaseStore.cachedRelease(spec),
              rel.tag == tag, !rel.assetURL.isEmpty else { return nil }
        return rel.assetURL
    }

    // MARK: - Python 3.13 预检（pytorch 卡专用）

    /// pytorch 包是 cp313 构建，必须 CPython 3.13。检查路径与包内 install.sh 的
    /// find_py313 完全一致（绝对路径优先，最后落到 invoking user 的 PATH）。
    /// 找到返回可执行文件路径，nil = 没有（install.sh 会静默下载并安装
    /// python.org 官方 3.13.16，Sky CC 在装之前弹窗征得用户同意）。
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
        // 用户 PATH 里的 python3.13 / python3（以当前用户身份解析）
        for name in ["python3.13", "python3"] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", "command -v \(name) 2>/dev/null"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { continue }
                let path = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !path.isEmpty, fm.isExecutableFile(atPath: path),
                      Self.verifyPython313(at: path) else { continue }
                return path
            } catch { continue }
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
}

// MARK: - 组件独立 release（2026-12-13 三独立发版定案）

/// 组件自己的 release 检查结果
struct ComponentRelease {
    var tag: String          // "llama-b12921" / "pytorch-v2.8.0"
    var version: String      // 资产名第 4 段（剥 v）：b12921 / 2.8.0
    var assetURL: String     // 「前缀-版本-sm75.zip」匹配到的精确下载地址
    var notes: String        // release body 全文（组件自己的块，不再拆分）
    var published: Date?
}

/// 组件 release 检查 + 缓存（与 NvidiaUpdate 同一套口径：60s 软节流，
/// 超窗重拉；GitHub 主源 → Gitee 备源；releases 列表按 tag 前缀过滤）
enum ComponentReleaseStore {

    private static let throttle: TimeInterval = 60

    // MARK: 缓存（UserDefaults，key 按组件 id 分）

    private static func key(_ spec: ComponentSpec, _ field: String) -> String {
        "aicomp.\(spec.id).\(field)"
    }

    static func cachedRelease(_ spec: ComponentSpec) -> ComponentRelease? {
        let d = UserDefaults.standard
        guard let tag = d.string(forKey: key(spec, "tag")), !tag.isEmpty else { return nil }
        var published: Date?
        if let s = d.string(forKey: key(spec, "published")), !s.isEmpty {
            published = ISO8601DateFormatter().date(from: s)
        }
        return ComponentRelease(tag: tag,
                                  version: d.string(forKey: key(spec, "version")) ?? "",
                                  assetURL: d.string(forKey: key(spec, "assetURL")) ?? "",
                                  notes: d.string(forKey: key(spec, "notes")) ?? "",
                                  published: published)
    }

    private static func save(_ spec: ComponentSpec, _ rel: ComponentRelease) {
        let d = UserDefaults.standard
        let iso = ISO8601DateFormatter()
        d.set(rel.tag, forKey: key(spec, "tag"))
        d.set(rel.version, forKey: key(spec, "version"))
        d.set(rel.assetURL, forKey: key(spec, "assetURL"))
        d.set(rel.notes, forKey: key(spec, "notes"))
        d.set(rel.published.map { iso.string(from: $0) } ?? "", forKey: key(spec, "published"))
    }

    static func lastChecked(_ spec: ComponentSpec) -> Date? {
        guard let s = UserDefaults.standard.string(forKey: key(spec, "checkedAt")) else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    private static func clearReleaseCache(_ spec: ComponentSpec) {
        let d = UserDefaults.standard
        for field in ["tag", "version", "assetURL", "notes", "published"] {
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
            case .failure:
                // GitHub 挂了换 Gitee（tag 与资产名双端一致）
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
            urlString = "https://api.github.com/repos/\(NvidiaUpdate.repo)/releases?per_page=20"
        case .gitee:
            // direction=desc 必须带：Gitee 列表默认按创建时间升序（最老在前），
            // 不带的话组件发第二个版本后会过滤到最老的 release（2026-12-13）
            urlString = "https://gitee.com/api/v5/repos/\(ReleaseFallback.giteeOwner)/\(NvidiaUpdate.giteeRepo)/releases?per_page=20&direction=desc"
        }
        guard let url = URL(string: urlString) else {
            completion(.failure(NSError(domain: "ComponentUpdate", code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: "无法构造请求地址"])))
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
                completion(.failure(NSError(domain: "ComponentUpdate", code: -2,
                                            userInfo: [NSLocalizedDescriptionKey: msg])))
                return
            }
            // 列表最新在前：第一个 tag 命中前缀的就是本组件最新 release
            for dict in list {
                guard let tag = dict["tag_name"] as? String,
                      tag.hasPrefix(spec.tagPrefix) else { continue }
                let assetURL = ReleaseFallback.componentAssetURL(in: dict, prefix: spec.assetPrefix) ?? ""
                let version = assetURL.isEmpty ? "" : (ComponentUpdate.assetVersion(spec, assetURL: assetURL) ?? "")
                var published: Date?
                if let s = (dict["published_at"] as? String) ?? (dict["created_at"] as? String) {
                    published = ISO8601DateFormatter().date(from: s)
                }
                let notes = ((dict["body"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                completion(.success(ComponentRelease(tag: tag,
                                                       version: version,
                                                       assetURL: assetURL,
                                                       notes: notes,
                                                       published: published)))
                return
            }
            completion(.success(nil))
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

            // 1) 下载组件资产（检查更新时按「前缀-版本-sm75.zip」模式匹配到的精确地址）
            guard let urlString = ComponentUpdate.downloadURL(spec, tag: tag),
                  let url = URL(string: urlString) else {
                emit(.failed("组件 release 缓存里没有 \(spec.assetPrefix) 组件包——先检查更新"))
                return
            }
            // 从资产名抽版本号（安装成功后记账用；新包 README 没有版本号，
            // Sky CC 必须自己记：aicomp.<id>.installedVer）
            let assetVer = ComponentUpdate.assetVersion(spec, assetURL: urlString)
            let archive = work.appendingPathComponent("component.zip")
            let group = DispatchGroup()
            var moveError: String?
            group.enter()
            let task = URLSession.shared.downloadTask(with: url) { tmpURL, response, err in
                defer { group.leave() }
                if let err {
                    moveError = err.localizedDescription
                    return
                }
                if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                    moveError = "下载失败（HTTP \(code)）：确认 release \(tag) 里有 \(spec.assetPrefix) 组件包"
                    return
                }
                guard let tmpURL else { moveError = "下载未返回文件"; return }
                do { try fm.moveItem(at: tmpURL, to: archive) }
                catch { moveError = error.localizedDescription }
            }
            let obs = task.progress.observe(\.fractionCompleted) { obj, _ in
                emit(.downloading(progress: obj.fractionCompleted))
            }
            task.resume()
            group.wait()
            _ = obs
            if let moveError { emit(.failed(moveError)); return }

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
                emitLog("安装完成 → \(spec.installRootPath)（如提示需重建内核缓存请按包内说明重启）")
                emit(.succeeded)
            } else {
                let logText = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
                emit(.failed("安装失败（详见日志 \(spec.logPath)）："
                             + (logText.split(separator: "\n").last.map(String.init) ?? "")))
            }
        }
    }

    /// 卸载：提权删除整个安装目录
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
            let root = spec.installRootPath
            guard fm.fileExists(atPath: root) else {
                emit(.failed("未发现已安装的组件（\(root) 不存在）")); return
            }

            emit(.authorizing)
            let work = fm.temporaryDirectory.appendingPathComponent("mc-comp-\(spec.id)-uninstall")
            try? fm.removeItem(at: work)
            guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else {
                emit(.failed("无法创建临时目录")); return
            }
            let runner = work.appendingPathComponent("mc-comp-uninstall.sh")
            let body = """
            #!/bin/bash
            export LOG=\(DriverInstaller.sh(spec.logPath))
            : > "$LOG"
            printf '== Sky CC：开始卸载组件 %s ==\\n' "$(date)" >> "$LOG"
            set -x
            rm -rf \(DriverInstaller.sh(root))
            printf 'UNINSTALL_DONE\\n' >> "$LOG"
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

            if result.timedOut {
                emit(.failed("卸载超过 5 分钟仍未结束，已中断等待（日志：\(spec.logPath)）"))
            } else if result.ok, !fm.fileExists(atPath: root) {
                // 清账：目录都删了，本 App 记的版本号也清掉
                UserDefaults.standard.removeObject(forKey: "aicomp.\(spec.id).installedVer")
                emitLog("卸载完成 → 已移除 \(root)")
                emit(.succeeded)
            } else {
                emit(.failed("卸载失败（详见日志 \(spec.logPath)）"))
            }
        }
    }

    /// 包内找安装脚本：根目录优先，其次一层子目录（解压带目录壳时）
    private static func findInstallScript(in dir: URL) -> URL? {
        let fm = FileManager.default
        for name in ["install.sh", "install.command"] {
            let p = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: p.path) { return p }
        }
        if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for child in children where child.hasDirectoryPath {
                for name in ["install.sh", "install.command"] {
                    let p = child.appendingPathComponent(name)
                    if fm.fileExists(atPath: p.path) { return p }
                }
            }
        }
        return nil
    }
}
