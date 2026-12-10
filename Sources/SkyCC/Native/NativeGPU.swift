//
//  NativeGPU.swift
//  Sky CC —— GPU 路由开关（默认使用哪块 GPU）
//
//  需求来源（用户原话）：「让 app 能跑在独显上，优先独显或者核显给一个开关就可以
//  （变相的独显直连）」。
//
//  2026-11-24（用户拍板）白名单化：开关只管「注不注入」，策略只有
//  mode=whitelist + include 名单 —— 名单内的 app 默认拿独显，其余一律跟随系统。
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

    /// 当前选中的注入路径是否沙箱 app 可读（决定 QQ / 微信能否被注入）
    static var sandboxVisible: Bool {
        FileManager.default.fileExists(atPath: sandboxSafeURL.path)
    }

    /// 把包内 dylib 装到系统路径：优先 /Library/GPUBundles（root 权限，通常由安装器完成），
    /// 退而写 /usr/local/lib（admin 组可写）。两处内容过期都会覆盖。
    static func ensureSystemDylib() -> String? {
        let fm = FileManager.default
        guard let src = bundledURL else {
            // 没有包内副本：系统上只要有一份能用的就算成功
            if systemURLs.contains(where: { fm.fileExists(atPath: $0.path) }) { return nil }
            return "找不到 gpu-router.dylib（系统路径与 app 包内都没有）"
        }
        let srcData = try? Data(contentsOf: src)
        var installed: [String] = []
        var failures: [String] = []
        for dst in systemURLs {
            let dir = dst.deletingLastPathComponent()
            if let d = try? Data(contentsOf: dst), let s = srcData, d == s {
                installed.append(dst.path)          // 已是最新
                continue
            }
            // 目录不可写就别硬试：/Library/GPUBundles 是 root:wheel 755
            guard fm.isWritableFile(atPath: dir.path) else {
                if fm.fileExists(atPath: dst.path) { installed.append(dst.path) }
                failures.append("\(dir.path) 需要 root 权限")
                continue
            }
            do {
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst.path)
                installed.append(dst.path)
            } catch {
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
            return ["ok": true, "mode": "off",
                    "note": "显卡路由已关闭，名单内 app 不再被接管"]
        }

        guard mode == "dgpu" else { return ["ok": false, "error": "未知模式: \(mode)"] }

        // dylib 要落在系统路径：/Library/GPUBundles（沙箱 app 可读，需 root）
        // 或 /usr/local/lib（旧路径，沙箱 app 读不到）。缺失/过期就从包内拷贝过去
        if let err = ensureSystemDylib() {
            return ["ok": false, "error": err]
        }
        guard let dylib = dylibURL else {
            return ["ok": false,
                    "error": "找不到 gpu-router.dylib（应随 app 打包在 Contents/Resources）"]
        }

        // 策略先落盘，再注入：反过来的话，先启动的 app 会读到旧策略。
        // 2026-11-24 白名单化：注入开启 ≠ 全局独显，只有 include 名单里的 app 被接管
        var p = readPolicy()
        p["mode"] = "whitelist"
        _ = writePolicy(p)

        // 只替换自己的旧条目，其余（用户手工加的等）原样保留，追加选中路径
        var list = entriesWithoutOwn(currentEntries())
        list.append(dylib.path)
        guard setEnv(list) else {
            return ["ok": false, "error": "launchctl setenv 失败"]
        }
        var note = "注入已启用：白名单内的 app 默认使用独显，其余跟随系统；已在运行的 app 需重启才生效"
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
        guard !id.hasPrefix("com.apple.") else {
            return ["ok": false, "error": "系统 app 本来就不会被接管，无需加入"]
        }
        var p = readPolicy()
        var inc = (p["include"] as? [String]) ?? []
        if on {
            if !inc.contains(id) { inc.append(id) }
        } else {
            inc.removeAll { $0 == id }
        }
        p["include"] = inc.sorted()
        guard writePolicy(p) else { return ["ok": false, "error": "写入策略文件失败"] }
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
                ? "白名单路由生效（\((p["include"] as? [String] ?? []).count) 个 app）"
                : "未注入（系统默认）",
        ]
        if let f = frontAppBundleID() { out["frontApp"] = f }
        out["ok"] = true
        return out
    }
}
