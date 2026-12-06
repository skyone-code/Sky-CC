//
//  ContinuityCamera.swift
//  Sky CC —— 无线连续互通相机解锁（App 侧控制）
//
//  需求来源（2026-12-06）：用户用桌面调试版 llw_magic_only.dylib 实测 hook 可用
//  （marker 文件流程全部命中）后，要求做成控制页功能。原理见
//  Sources/ContinuityCamera/continuity-camera.m：把 CMContinuityCaptureCore 的
//  magic / usable / nearby 判定强真，黑苹果没有 Apple 无线芯片的 proximity
//  配对链路，原厂判定过不了，附近 iPhone 因此当不了无线连续互通相机。
//
//  注入方式（2026-12-06 实测定型，全程用户域、无需 root）：
//  ① launchctl setenv DYLD_INSERT_LIBRARIES 挂到 gui 域（与显卡路由共用同一个
//     变量，条目合并/摘除见 InjectionEnv——两条 dylib 各自带进程名门卫，
//     插进不相关进程立即退出，无副作用）；
//  ② 重启 ContinuityCaptureAgent：kickstart -k（任务不在域里时先 bootstrap
//     再 kickstart）。新进程继承域级变量，dylib 加载、swizzle 命中。
//  实测 marker 全命中（loaded / hooked / monitor-hooked / device-hooked /
//  getter-called），用户确认生效。
//
//  历史教训：最初的方案是往 /System/Library/LaunchAgents/…plist 写
//  EnvironmentVariables——本机 /System 是密封卷只读（SIP Filesystem Protections
//  关闭也不够，BaseSystem Verification 开着），PlistBuddy 写入返回成功但实际
//  被丢弃，注入从未生效。勿再走改系统 plist 的路。
//
//  为什么在 App 侧做、不进 helper 的 NativeAPI：动作本身秒级，走 helper XPC
//  也可以；但保留 App 侧的原因是 dylib 缺失时的补拷贝要走 osascript 提权
//  （几十秒密码弹窗），进 XPC 会堵死监控轮询——与 DriverInstaller /
//  NetworkInstaller 的先例对齐。正常开关路径无 root、无弹窗、无 XPC。
//
//  持久性：launchd 域级变量重启清空。开关状态存
//  UIControlPrefs.K.continuityCamera，App 启动时 reArmIfEnabled() 自动恢复
//  （App 常驻菜单栏，每次开机都会跑一次）。
//

import Foundation

enum ContinuityCameraControl {

    static let agentLabel = "com.apple.cmio.ContinuityCaptureAgent"
    static let agentName  = "ContinuityCaptureAgent"
    /// Agent 的 LaunchAgent plist——只在 bootstrap 任务时用到（只读），从不改写
    static let plistURL   = URL(fileURLWithPath:
        "/System/Library/LaunchAgents/\(agentLabel).plist")
    /// 注入库的系统落点（pkg 安装时随 gpu-router 一起进 /Library/GPUBundles）
    static let systemDylib = URL(fileURLWithPath:
        "/Library/GPUBundles/skycc-continuity.dylib")

    // MARK: - dylib 位置

    /// 包内副本（构建脚本打进 Contents/Resources，与 gpu-router.dylib 同目录）
    static var bundledURL: URL? {
        var v: [URL] = []
        if let r = Bundle.main.resourceURL {
            v.append(r.appendingPathComponent("skycc-continuity.dylib"))
        }
        v.append(URL(fileURLWithPath: Bundle.main.bundlePath)
            .appendingPathComponent("Contents/Resources/skycc-continuity.dylib"))
        return v.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var dylibURL: URL? {
        if FileManager.default.fileExists(atPath: systemDylib.path) { return systemDylib }
        return bundledURL
    }

    // MARK: - 状态（无需 root，App 直接读）

    static func isInjected() -> Bool {
        InjectionEnv.contains(systemDylib.path)
    }

    static func agentRunning() -> Bool {
        let (_, ok) = NativeProc.runCapture("/usr/bin/pgrep", ["-x", agentName])
        return ok
    }

    /// UI 一次性读全量状态
    static func state() -> [String: Any] {
        let inj = isInjected()
        var out: [String: Any] = [
            "ok": true,
            "injected": inj,
            "injectedValue": InjectionEnv.currentValue() ?? "",
            "dylibPresent": dylibURL != nil,
            "dylib": dylibURL?.path ?? "",
            "agentRunning": agentRunning(),
            "plistPath": plistURL.path,
        ]
        out["effective"] = inj
            ? "已注入 ContinuityCaptureAgent，hook 生效中"
            : "未注入（系统原厂判定）"
        return out
    }

    // MARK: - Agent 重启（用户域，无 root）

    /// kickstart 优先；任务不在 gui 域里（被 bootout 过 / 登录后未加载）时
    /// 先 bootstrap 再 kickstart。bootstrap 读的是系统原版 plist（只读不写）。
    @discardableResult
    static func restartAgent() -> Bool {
        let uid = getuid()
        let ( _, ok) = NativeProc.runCapture("/bin/launchctl",
            ["kickstart", "-k", "gui/\(uid)/\(agentLabel)"])
        if ok { return true }
        _ = NativeProc.runCapture("/bin/launchctl",
            ["bootstrap", "gui/\(uid)", plistURL.path])
        let (_, ok2) = NativeProc.runCapture("/bin/launchctl",
            ["kickstart", "-k", "gui/\(uid)/\(agentLabel)"])
        return ok2
    }

    // MARK: - 开关

    /// 开/关。正常路径全程用户域（setenv + 重启 Agent），秒级完成、无弹窗；
    /// 只有 dylib 不在系统路径时才走一次 osascript 提权补拷贝。
    static func setMode(on: Bool) async -> [String: Any] {
        guard dylibURL != nil else {
            return ["ok": false,
                    "error": "找不到 skycc-continuity.dylib（应随 app 打包在 Contents/Resources）"]
        }

        // 1) dylib 就位：pkg 安装时已进 /Library/GPUBundles；缺失才提权补拷
        if !FileManager.default.fileExists(atPath: systemDylib.path) {
            if let err = await privilegedCopyDylib() {
                return ["ok": false, "error": err]
            }
        }

        // 2) 注入列表加/摘条目（与显卡路由共存，互不覆盖）
        if on {
            guard InjectionEnv.add(systemDylib.path) else {
                return ["ok": false, "error": "launchctl setenv 失败"]
            }
        } else {
            guard InjectionEnv.remove(systemDylib.path) else {
                return ["ok": false, "error": "launchctl 摘除条目失败"]
            }
        }

        // 3) 重启 Agent，新进程带着注入变量起来
        let agentOK = restartAgent()

        // 4) 回读真值确认
        let injected = isInjected()
        if on != injected {
            return ["ok": false,
                    "error": on ? "环境变量已设但回读不到条目（launchctl 异常）"
                                : "摘除条目后回读仍存在（launchctl 异常）"]
        }
        if on && !agentRunning() && !agentOK {
            return ["ok": false,
                    "error": "注入已挂上但 Agent 重启失败——下次它被相机栈拉起时同样生效，或重启电脑后由 Sky CC 恢复"]
        }

        UIControlPrefs.set(UIControlPrefs.K.continuityCamera, on)
        return ["ok": true,
                "note": on ? "已注入 ContinuityCaptureAgent 并重启生效；重启电脑后打开 Sky CC 会自动恢复"
                           : "已摘除注入条目，Agent 已恢复系统原厂判定",
                "injected": injected]
    }

    /// 重启电脑后 launchd 域级变量清空——App 启动时按上次开关状态恢复注入。
    /// App 常驻菜单栏，每次开机都会跑到。幂等：已注入 / 开关记录为关 / dylib
    /// 缺失时直接返回。
    static func reArmIfEnabled() async {
        await Task.detached(priority: .utility) {
            guard UIControlPrefs.bool(UIControlPrefs.K.continuityCamera) == true,
                  FileManager.default.fileExists(atPath: systemDylib.path),
                  !isInjected() else { return }
            guard InjectionEnv.add(systemDylib.path) else { return }
            restartAgent()
        }.value
    }

    // MARK: - dylib 缺失时的提权补拷贝（罕见路径：手动删了 /Library/GPUBundles 里的文件）

    /// 成功返回 nil，失败返回错误文案
    private static func privilegedCopyDylib() async -> String? {
        guard let source = bundledURL ?? dylibURL else {
            return "包内也没有注入库副本，无法补拷"
        }
        let binDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyCC/bin", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: binDir,
                                                    withIntermediateDirectories: true)
        } catch {
            return "建脚本目录失败：\(error.localizedDescription)"
        }
        let scriptURL = binDir.appendingPathComponent("continuity-dylib-copy.sh")
        let logURL = binDir.appendingPathComponent("continuity-dylib-copy-last.log")
        let sh = DriverInstaller.sh
        let script = """
        #!/bin/sh
        # Sky CC 连续互通注入库补拷贝（用户手动删除 /Library/GPUBundles 里的文件时兜底）
        set -u
        /bin/cp -f \(sh(source.path)) \(sh(systemDylib.path)) \\
            || { echo "STOP: 拷贝失败"; exit 1; }
        /usr/sbin/chown root:wheel \(sh(systemDylib.path))
        /bin/chmod 644 \(sh(systemDylib.path))
        echo "DONE"
        """
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: scriptURL.path)
        } catch {
            return "写补拷脚本失败：\(error.localizedDescription)"
        }
        let result: (ok: Bool, timedOut: Bool, output: String) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = DriverInstaller.runWithAdminPrivileges(
                    executable: scriptURL.path,
                    logURL: logURL,
                    deadline: 120) { _, _ in }
                cont.resume(returning: r)
            }
        }
        if result.timedOut { return "提权补拷超时（120 秒）" }
        guard result.ok,
              FileManager.default.fileExists(atPath: systemDylib.path) else {
            let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return out.isEmpty ? "补拷注入库失败（用户取消或授权拒绝）" : out
        }
        return nil
    }
}
