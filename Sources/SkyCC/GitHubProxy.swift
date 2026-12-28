//
//  GitHubProxy.swift
//  Sky CC —— GitHub 直连失败时的代理回退候选
//
//  代理地址优先从远程配置读取：
//  https://gitee.com/skyone021396/Sky-CC/raw/main/config/github-proxies.json
//  远程文件不可用时回退到内置默认列表。
//  原地址 https://api.github.com/...  → https://gh-proxy.com/https://api.github.com/...
//  原地址 https://github.com/...      → https://gh-proxy.com/https://github.com/...
// 成功过的代理会记到 UserDefaults，下次优先尝试；代理本身失效时会继续试下一个。
//

import Foundation

enum GitHubProxy {
    /// 远程配置拉取失败时的保底列表
    private static let defaults = [
        "https://gh-proxy.com/",
        "https://ghfast.top/",
        "https://ghproxy.net/"
    ]
    private static let remoteConfigURL = "https://gitee.com/skyone021396/Sky-CC/raw/main/config/github-proxies.json"
    private static let prefixesKey = "SkyCC.githubProxy.remotePrefixes.v1"
    private static let lastFetchKey = "SkyCC.githubProxy.lastRemoteFetchAt.v1"
    private static let lastWorkingKey = "SkyCC.githubProxy.lastWorking"
    private static let remoteTTL: TimeInterval = 6 * 3600

    struct Candidate {
        let url: String
        let prefix: String?
    }

    private static func shouldProxy(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "github.com"
            || host == "api.github.com"
            || host == "raw.githubusercontent.com"
            || host == "objects.githubusercontent.com"
    }

    private static func sanitize(_ raw: [String]) -> [String] {
        var out: [String] = []
        for item in raw {
            var s = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { continue }
            if !s.hasSuffix("/") { s += "/" }
            guard let u = URL(string: s),
                  let scheme = u.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  let host = u.host, !host.isEmpty else { continue }
            if !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// 当前生效的代理顺序：远程配置 > 内置默认
    static func currentPrefixes() -> [String] {
        if let saved = UserDefaults.standard.array(forKey: prefixesKey) as? [String] {
            let clean = sanitize(saved)
            if !clean.isEmpty { return clean }
        }
        return defaults
    }

    /// 拉取远程 github-proxies.json；失败保留已有配置/内置默认，不报错
    static func refreshRemoteIfNeeded(force: Bool = false) async {
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: lastFetchKey)
        if !force, last > 0, now - last < remoteTTL { return }
        guard let url = URL(string: remoteConfigURL) else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("SkyCC/3.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else { return }
            let obj = try JSONSerialization.jsonObject(with: data)
            let raw: [String]
            if let arr = obj as? [String] {
                raw = arr
            } else if let dict = obj as? [String: Any], let arr = dict["proxies"] as? [String] {
                raw = arr
            } else {
                return
            }
            let clean = sanitize(raw)
            guard !clean.isEmpty else { return }
            UserDefaults.standard.set(clean, forKey: prefixesKey)
            UserDefaults.standard.set(now, forKey: lastFetchKey)
        } catch {
            // 远程配置拿不到就继续用上次缓存或内置默认
        }
    }

    /// 返回 [直连, 代理1, 代理2, ...]；非 GitHub 地址只返回直连。
    static func candidates(for urlString: String) -> [Candidate] {
        guard let url = URL(string: urlString), shouldProxy(url) else {
            return [Candidate(url: urlString, prefix: nil)]
        }
        var prefixes = currentPrefixes()
        if let saved = UserDefaults.standard.string(forKey: lastWorkingKey),
           let idx = prefixes.firstIndex(of: saved) {
            prefixes.remove(at: idx)
            prefixes.insert(saved, at: 0)
        }
        return [Candidate(url: urlString, prefix: nil)]
            + prefixes.map { Candidate(url: $0 + urlString, prefix: $0) }
    }

    /// 记下可用的代理，后续优先使用
    static func markWorking(_ prefix: String) {
        guard currentPrefixes().contains(prefix) else { return }
        UserDefaults.standard.set(prefix, forKey: lastWorkingKey)
    }
}
