//
//  NativeGPU.swift
//  Sky CC —— GPU 路由开关（默认使用哪块 GPU）
//
//  需求来源（用户原话）：「让 app 能跑在独显上，优先独显或者核显给一个开关就可以
//  （变相的独显直连）」。
//
//  2026-11-24（用户拍板）白名单化：开关只管「注不注入」，策略只有
//  mode=whitelist + include 名单 —— 名单内的 app 默认拿独显，其余一律跟随系统。
//  2026-12-19：白名单进程同时接管 Metal 设备枚举与 VideoToolbox NVDEC/NVENC；
//  系统关键进程仍由 dylib 内置保护，Apple GUI 应用可由用户显式加入名单。
//  动机：全局模式下 /Applications 里每个 app 都被注入且都付 ~390ms Mesa 带起，
//  而真正需要独显的就那几个；白名单把注入的崩溃/兼容面收敛到用户主动选择的范围。
//
//  为什么不是改驱动：默认 Metal 设备由 SkyLight/WindowServer 按「显示拥有者」决定，
//  内屏挂在 Intel 上，客户端没有 API 能改。唯一可行的用户态入口是 dyld interpose，
//  所以这里控制的是「往之后启动的进程里注入 gpu-router.dylib」+ 一份策略文件。
//
//  已验证（2026-11-05）：
//   · launchctl setenv 设置的变量确实被子进程继承（最小 app bundle 实测 166 个环境变量）
//   · 注入系统 app 会被 library validation 挡住但不崩溃（TextEdit 存活）
//   · 注入第三方 app 生效，并传播到它派生的 nvram / kmutil 子进程
//
//  **只影响之后启动的 app**：已经在跑的进程，环境变量在它启动时就固定了。
//

import Foundation

enum NativeGPU {

    /// 策略与排除名单的落盘位置（dylib 读同一个文件）
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        return base.appendingPathComponent("SkyCC", isDirectory: true)
    }
    static var policyURL: URL { supportDir.appendingPathComponent("gpu-policy.json") }

    /// 注入用的 dylib 落点，按优先级排列。
    ///
    /// · `/Library/GPUBundles`：**App Sandbox 可读**。系统 profile
    ///   `/System/Library/Sandbox/Profiles/application.sb:80` 是
    ///   `(allow file-read* process-exec (subpath "/Library"))`，只排除
    ///   Preferences / Logs / Caches / Managed Preferences / AppStore* 六个子目录。
    ///   NVMTLDriver.bundle 也在这个位置，WindowServer 这类沙箱进程能正常加载它即为实证。
    /// · `/usr/local/lib`：非沙箱 app 可用（旧路径）。沙箱 app 打开它会被拒，
    ///   崩溃报告原文是 `file system sandbox blocked open()`，dyld 随即 SIGABRT。
    /// · 包内副本：只作拷贝来源。macOS 26 起 LS 启动的进程读不了别的 app 的 bundle 内容。
    ///
    /// 注意：沙箱可读只是第一道闸门。库校验（library validation）是第二道，取决于目标进程的
    /// entitlement，本项目无法控制。2026-11-11 实测：QQ 主程序在 /Library 路径下注入成功、
    /// 不再崩溃（`gpu-router: injected into QQ (com.tencent.qq)`），所以第二道闸门没有拦。
    /// 但别的沙箱 app 未必同样宽松，真遇到 `code signature invalid` 就只能加进 exclude 名单。
    static let sandboxSafeURL = URL(fileURLWithPath: "/Library/GPUBundles/gpu-router.dylib")
    static let legacySystemURL = URL(fileURLWithPath: "/usr/local/lib/gpu-router.dylib")

    /// 系统级落点，前面的优先
    static var systemURLs: [URL] { [sandboxSafeURL, legacySystemURL] }

    /// 包内副本（只作拷贝来源，不作为注入路径）
    static var bundledURL: URL? {
        var v: [URL] = []
        if let r = Bundle.main.resourceURL {
            v.append(r.appendingPathComponent("gpu-router.dylib"))
        }
        // helper 以 Contents/MacOS 里的可执行文件运行，Bundle.main 有时解析到 Contents 本身
        v.append(URL(fileURLWithPath: Bundle.main.bundlePath)
            .appendingPathComponent("Contents/Resources/gpu-router.dylib"))
        return v.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var dylibCandidates: [URL] {
        systemURLs + [bundledURL].compactMap { $0 }
    }

    static var dylibURL: URL? {
        dylibCandidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 注入时只能选系统落点里「签名有效且（有包内副本时）内容一致」的那一份。
    /// 不能直接用 dylibURL：优先路径可能是残留的旧/未签名文件，而实际可用副本在回退路径。
    private static func installedSystemDylibURL() -> URL? {
        let srcData = bundledURL.flatMap { try? Data(contentsOf: $0) }
        for dst in systemURLs {
            guard signatureValid(at: dst) else { continue }
            if let s = srcData, let d = try? Data(contentsOf: dst), d != s { continue }
            return dst
        }
        return nil
    }

    /// 当前选中的注入路径是否沙箱 app 可读（决定 QQ / 微信能否被注入）
    static var sandboxVisible: Bool {
        FileManager.default.fileExists(atPath: sandboxSafeURL.path)
    }

    /// 对目标 dylib 做一次本地重签并校验；写入新文件后必须通过这一步才允许使用。
    private static func signAndVerifyDylib(at url: URL) -> Bool {
        let path = url.path
        let (_, signed) = NativeProc.runCapture("/usr/bin/codesign",
                                                ["--force", "--sign", "-", path])
        guard signed else { return false }
        let (_, verified) = NativeProc.runCapture("/usr/bin/codesign",
                                                  ["--verify", "--strict", path])
        return verified
    }

    private static func signatureValid(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return NativeProc.runCapture("/usr/bin/codesign",
                                     ["--verify", "--strict", url.path]).ok
    }

    /// 把包内 dylib 装到系统路径：优先 /Library/GPUBundles（root 权限，通常由安装器完成），
    /// 退而写 /usr/local/lib（admin 组可写）。两处内容过期或签名失效都会覆盖/重签。
    static func ensureSystemDylib() -> String? {
        let fm = FileManager.default
        guard let src = bundledURL else {
            // 没有包内副本：系统上只要有一份签名有效的就算成功
            if systemURLs.contains(where: { signatureValid(at: $0) }) { return nil }
            return "找不到可用的 gpu-router.dylib（系统路径与 app 包内都没有）"
        }
        let srcData = try? Data(contentsOf: src)
        var installed: [String] = []
        var failures: [String] = []
        for dst in systemURLs {
            let dir = dst.deletingLastPathComponent()
            let sameData: Bool = {
                guard let d = try? Data(contentsOf: dst), let s = srcData else { return false }
                return d == s
            }()
            if sameData && signatureValid(at: dst) {
                installed.append(dst.path)          // 内容与签名都正常
                continue
            }
            // 目录不可写就别硬试：/Library/GPUBundles 是 root:wheel 755
            guard fm.isWritableFile(atPath: dir.path) else {
                if fm.fileExists(atPath: dst.path) {
                    failures.append(sameData
                        ? "\(dst.path) 签名校验失败且 \(dir.path) 需要 root 权限"
                        : "\(dst.path) 内容过期且 \(dir.path) 需要 root 权限")
                } else {
                    failures.append("\(dir.path) 需要 root 权限")
                }
                continue
            }
            // 先写同目录临时文件、签名并校验，再原子换入；失败不毁掉旧副本。
            let tmp = dir.appendingPathComponent(".gpu-router.dylib.new-\(ProcessInfo.processInfo.processIdentifier)")
            do {
                try? fm.removeItem(at: tmp)
                try fm.copyItem(at: src, to: tmp)
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tmp.path)
                guard signAndVerifyDylib(at: tmp) else {
                    try? fm.removeItem(at: tmp)
                    failures.append("\(dst.path): 代码签名或校验失败")
                    continue
                }
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.moveItem(at: tmp, to: dst)
                installed.append(dst.path)
            } catch {
                try? fm.removeItem(at: tmp)
                failures.append("\(dst.path): \(error.localizedDescription)")
            }
        }
        guard !installed.isEmpty else {
            return "安装 dylib 失败：" + failures.joined(separator: "；")
        }
        return nil
    }

    // MARK: - 策略文件

    static func readPolicy() -> [String: Any] {
        guard let d = try? Data(contentsOf: policyURL),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else { return ["mode": "whitelist", "include": [String]()] }
        var out = j
        // 2026-11-24 白名单化：旧版字段（mode=dgpu/igpu + exclude）一律废弃，
        // 读到就归一化成新格式（include 空 = 全部跟随系统），等 UI 下次写盘自然覆盖
        if (out["mode"] as? String) != "whitelist" { out["mode"] = "whitelist" }
        if out["include"] as? [String] == nil { out["include"] = [String]() }
        return out
    }

    /// 沙箱 app 读不到 ~/Library/Application Support/SkyCC/gpu-policy.json，
    /// 因此同一份策略还要写进 launchd 环境变量，让注入的 gpu-router 直接继承读取。
    static let policyEnvKey = "SKYCC_GPU_ROUTER_POLICY"

    /// 文件写入与变量同步分开返回，调用方可区分「策略文件写入失败」和
    /// 「launchd 环境变量同步失败」两类原因。
    @discardableResult
    static func syncPolicyEnv(_ p: [String: Any]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        guard let d = try? JSONSerialization.data(withJSONObject: p, options: [.sortedKeys]),
              let json = String(data: d, encoding: .utf8) else { return false }
        proc.arguments = ["setenv", policyEnvKey, json]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do { try proc.run(); proc.waitUntilExit() } catch { return false }
        return proc.terminationStatus == 0
    }

    static func clearPolicyEnv() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["unsetenv", policyEnvKey]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    @discardableResult
    static func writePolicy(_ p: [String: Any]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: supportDir,
                                                    withIntermediateDirectories: true)
            let d = try JSONSerialization.data(withJSONObject: p,
                                               options: [.prettyPrinted, .sortedKeys])
            try d.write(to: policyURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func includeList() -> [String] {
        (readPolicy()["include"] as? [String]) ?? []
    }

    // MARK: - launchd 环境变量

    /// 读当前 GUI 域里 DYLD_INSERT_LIBRARIES 的值。
    /// 走 `/bin/launchctl getenv` 子进程而不是私有 API：helper 是 LaunchAgent，
    /// 子和父同域，读写的是同一个 gui/<uid> domain。
    static func injectedValue() -> String? {
        let (out, ok) = NativeProc.runCapture("/bin/launchctl", ["getenv", "DYLD_INSERT_LIBRARIES"])
        guard ok else { return nil }
        let s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// 解析符号链接后的真实路径。
    /// /usr/local/lib 那份可能是指向 /Library/GPUBundles 的软链（2026-11-11 起），
    /// 光比字符串会把这种情况误判成「未注入」，所以两边都规范化后再比。
    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    // MARK: - 注入通道（2026-12-10 彻底剥离：显卡路由只认自己的条目）

    // 连续互通相机解锁走 LaunchAgent 覆盖副本（任务级变量，见
    // ContinuityCamera.swift），与这里互不相干。本开关对连续互通零感知：
    // 开/关只在变量里增删 gpu-router 自己的候选路径条目，
    // 其余条目（用户手工加的等）一律原样保留、不检查不清洗。

    /// 当前变量值里的全部条目
    private static func currentEntries() -> [String] {
        guard let v = injectedValue() else { return [] }
        return v.split(separator: ":").map(String.init).filter { !$0.isEmpty }
    }

    /// 剥掉 gpu-router 自己的候选路径条目，其余原样保留
    private static func entriesWithoutOwn(_ entries: [String]) -> [String] {
        entries.filter { entry in
            !systemURLs.contains(where: { canonical($0.path) == canonical(entry) })
        }
    }

    /// 写整条变量（空数组 = unsetenv）
    @discardableResult
    private static func setEnv(_ paths: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        if paths.isEmpty {
            p.arguments = ["unsetenv", "DYLD_INSERT_LIBRARIES"]
        } else {
            p.arguments = ["setenv", "DYLD_INSERT_LIBRARIES",
                           paths.joined(separator: ":")]
        }
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run(); p.waitUntilExit() } catch { return false }
        return p.terminationStatus == 0
    }

    static func isInjected() -> Bool {
        let want = systemURLs.map { canonical($0.path) }
        for entry in currentEntries() where want.contains(canonical(entry)) {
            return true
        }
        return false
    }

    // MARK: - 开关

    /// mode: "dgpu" 开启（注入 + 白名单模式；名单外不接管）/ "off" 关闭（摘自己的条目）
    /// 2026-12-10 彻底剥离：只增删 gpu-router 候选路径条目，对连续互通零感知
    static func setMode(_ mode: String) -> [String: Any] {
        if mode == "off" {
            // 只摘自己的条目；之前只剥 continuity 不剥自己——自己的条目
            // 原样写回，回读恒为 true，开关永远关不掉
            guard setEnv(entriesWithoutOwn(currentEntries())) else {
                return ["ok": false, "error": "launchctl 摘除注入条目失败"]
            }
            // 以回读为准：还有 gpu-router 候选路径残留就是失败
            if isInjected() {
                return ["ok": false, "error": "launchctl 摘除注入条目失败"]
            }
            clearPolicyEnv()
            return ["ok": true, "mode": "off",
                    "note": "显卡路由已关闭，名单内 app 不再被接管"]
        }

        guard mode == "dgpu" else { return ["ok": false, "error": "未知模式: \(mode)"] }

        // dylib 要落在系统路径：/Library/GPUBundles（沙箱 app 可读，需 root）
        // 或 /usr/local/lib（旧路径，沙箱 app 读不到）。缺失/过期就从包内拷贝过去
        if let err = ensureSystemDylib() {
            return ["ok": false, "error": err]
        }
        guard let dylib = installedSystemDylibURL() else {
            return ["ok": false,
                    "error": "找不到可用的 gpu-router.dylib（系统落点均缺失或签名无效）"]
        }

        // 策略先落盘，再注入：反过来的话，先启动的 app 会读到旧策略。
        // 2026-11-24 白名单化：注入开启 ≠ 全局独显，只有 include 名单里的 app 被接管
        let oldPolicy = readPolicy()
        var p = oldPolicy
        p["mode"] = "whitelist"
        guard writePolicy(p) else { return ["ok": false, "error": "写入策略文件失败"] }
        guard syncPolicyEnv(p) else {
            _ = writePolicy(oldPolicy)
            return ["ok": false, "error": "同步策略到 launchd 环境变量失败"]
        }

        // 只替换自己的旧条目，其余（用户手工加的等）原样保留，追加选中路径
        var list = entriesWithoutOwn(currentEntries())
        list.append(dylib.path)
        guard setEnv(list) else {
            return ["ok": false, "error": "launchctl setenv 失败"]
        }
        var note = "注入已启用：白名单内的 app 会把 Metal 与 VideoToolbox 硬件编解码路由到独显，其余跟随系统；已在运行的 app 需重启才生效"
        if includeList().isEmpty {
            note += "；当前白名单为空，暂时不会有 app 被接管"
        }
        if !sandboxVisible {
            note += "；注入路径 \(dylib.path) 对沙箱 app 不可读（会 dyld 崩溃），"
                + "把 dylib 放到 \(sandboxSafeURL.path) 才对沙箱 app 可见"
        }
        return ["ok": true, "mode": "dgpu", "dylib": dylib.path,
                "sandboxVisible": sandboxVisible, "note": note]
    }

    /// 加/删白名单（名单里的 app 默认走独显，其余保持系统默认）
    static func setInclude(_ bundleID: String, on: Bool) -> [String: Any] {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return ["ok": false, "error": "bundle id 为空"] }
        // Apple GUI app 可以显式加入；WindowServer/后台 daemon 等关键进程由
        // dylib 内置保护名单跳过。带 library validation 的 app 仍可能拒绝注入。
        let oldPolicy = readPolicy()
        var p = oldPolicy
        var inc = (p["include"] as? [String]) ?? []
        if on {
            if !inc.contains(id) { inc.append(id) }
        } else {
            inc.removeAll { $0 == id }
        }
        p["include"] = inc.sorted()
        guard writePolicy(p) else { return ["ok": false, "error": "写入策略文件失败"] }
        guard syncPolicyEnv(p) else {
            _ = writePolicy(oldPolicy)   // 环境同步失败则回滚文件，避免 UI 与注入策略不一致
            return ["ok": false, "error": "同步策略到 launchd 环境变量失败"]
        }
        return ["ok": true, "include": p["include"] as? [String] ?? []]
    }

    /// 当前前台 GUI app 的 bundle id（方便一键加入例外）
    static func frontAppBundleID() -> String? {
        let script = "tell application \"System Events\" to get bundle identifier of first "
            + "application process whose frontmost is true"
        let (out, ok) = NativeProc.runCapture("/usr/bin/osascript", ["-e", script])
        guard ok else { return nil }
        let s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    // MARK: - 状态

    static func state() -> [String: Any] {
        let p = readPolicy()
        let inj = injectedValue()
        // injected 的真值必须与 setMode("off") 的判据一致：只认 gpu-router 候选路径。
        // 之前用 inj != nil——变量里残留任何陌生条目（如 hook 测试遗留）都会让
        // 开关显示「开」且永远关不掉（关闭只摘自己的条目，陌生条目按设计保留）
        let on = isInjected()
        let dylib = dylibURL
        var out: [String: Any] = [
            "mode": p["mode"] as? String ?? "whitelist",
            "injected": on,
            "injectedValue": inj ?? "",
            "dylib": dylib?.path ?? "",
            "dylibPresent": dylib != nil,
            // 沙箱 app（QQ/微信这类）能否读到注入的 dylib：只有 /Library 下的副本可以
            "sandboxVisible": sandboxVisible,
            "sandboxSafePath": sandboxSafeURL.path,
            "include": p["include"] as? [String] ?? [],
            "policyPath": policyURL.path,
            // 说明性字段，UI 直接展示，避免前端再拼字符串
            "effective": on
                ? "白名单路由生效（Metal + VideoToolbox；\((p["include"] as? [String] ?? []).count) 个 app）"
                : "未注入（系统默认）",
        ]
        if let f = frontAppBundleID() { out["frontApp"] = f }
        out["ok"] = true
        return out
    }
}
