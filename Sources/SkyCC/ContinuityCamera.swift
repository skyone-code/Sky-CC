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
//  注入方式（用户拍板：**钉死单进程，不走全局注入**）：
//  直接往 /System/Library/LaunchAgents/com.apple.cmio.ContinuityCaptureAgent.plist
//  写 EnvironmentVariables.DYLD_INSERT_LIBRARIES —— 只有 ContinuityCaptureAgent
//  一个进程带这个变量。与显卡路由的全局注入（NativeGPU 的 launchctl setenv，
//  影响之后启动的所有 GUI 进程）**相互独立、互不干扰**，可同时开启；即使两个
//  同时开，Agent 里多带一个 gpu-router 也无害（它自己按白名单过滤）。
//
//  为什么在 App 侧做、不进 helper 的 NativeAPI：
//  ① 改 /System 下的 plist 需要 root，沿用驱动安装那套 osascript 提权；
//  ② helper 的 XPC mcPost 是单连接串行队列，提权弹窗等用户输密码可能几十秒，
//     卡在 XPC 里会把监控轮询（每 2 秒一次）全部堵死 —— DriverInstaller /
//     NetworkInstaller 的先例就是 App 侧直接跑 osascript，本处对齐同一模式。
//     动作是秒级的（PlistBuddy 增删键 + bootout/bootstrap 重拉 Agent）。
//
//  前提：SIP 的 Filesystem Protections 必须关闭（本机自定义 SIP 配置已关），
//  否则 root 也写不了 /System/Library/LaunchAgents —— 脚本会失败并把原因
//  写进日志，UI 如实显示。
//

import Foundation

enum ContinuityCameraControl {

    static let agentLabel = "com.apple.cmio.ContinuityCaptureAgent"
    static let agentName  = "ContinuityCaptureAgent"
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

    /// plist 里 EnvironmentVariables.DYLD_INSERT_LIBRARIES 的当前值（未设置返回 nil）
    static func plistInjectedValue() -> String? {
        let (out, ok) = NativeProc.runCapture("/usr/libexec/PlistBuddy",
            ["-c", "Print :EnvironmentVariables:DYLD_INSERT_LIBRARIES", plistURL.path])
        guard ok else { return nil }
        let s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    static func isInjected() -> Bool {
        guard let v = plistInjectedValue() else { return false }
        // 光比字符串会把软链误判，两边规范化后再比
        let want = URL(fileURLWithPath: systemDylib.path).resolvingSymlinksInPath().path
        for seg in v.split(separator: ":") {
            let p = String(seg)
            if p == systemDylib.path
                || URL(fileURLWithPath: p).resolvingSymlinksInPath().path == want {
                return true
            }
        }
        return false
    }

    static func agentRunning() -> Bool {
        let (_, ok) = NativeProc.runCapture("/usr/bin/pgrep", ["-x", agentName])
        return ok
    }

    /// UI 一次性读全量状态
    static func state() -> [String: Any] {
        let inj = plistInjectedValue()
        var out: [String: Any] = [
            "ok": true,
            "injected": isInjected(),
            "injectedValue": inj ?? "",
            "dylibPresent": dylibURL != nil,
            "dylib": dylibURL?.path ?? "",
            "agentRunning": agentRunning(),
            "plistPath": plistURL.path,
        ]
        // 说明性字段，UI 直接展示
        out["effective"] = (inj != nil)
            ? "已钉死注入 ContinuityCaptureAgent（重启 Agent 后生效）"
            : "未注入（系统原厂判定）"
        return out
    }

    // MARK: - 开关（osascript 提权，App 侧执行）

    /// 生成并提权执行 enable/disable 脚本。
    /// 脚本落盘 ~/Library/Application Support/SkyCC/bin/（保留备查），动作幂等可重复跑。
    static func setMode(on: Bool) async -> [String: Any] {
        guard dylibURL != nil else {
            return ["ok": false,
                    "error": "找不到 skycc-continuity.dylib（应随 app 打包在 Contents/Resources）"]
        }
        // 交给脚本的拷贝来源：优先包内副本（保证新版覆盖旧版）；
        // 只有系统路径一份时传自身（脚本里 cp -f 自己无害）
        let source = bundledURL?.path ?? systemDylib.path

        let binDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyCC/bin", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: binDir,
                                                    withIntermediateDirectories: true)
        } catch {
            return ["ok": false, "error": "建脚本目录失败：\(error.localizedDescription)"]
        }
        let scriptURL = binDir.appendingPathComponent(on ? "continuity-enable.sh"
                                                        : "continuity-disable.sh")
        let logURL = binDir.appendingPathComponent("continuity-\(on ? "enable" : "disable")-last.log")
        do {
            try scriptText(on: on, dylibSource: source, dylibTarget: systemDylib.path)
                .write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: scriptURL.path)
        } catch {
            return ["ok": false, "error": "写脚本失败：\(error.localizedDescription)"]
        }

        // 提权执行（同步等待完成；动作秒级，主要延迟是用户输密码）
        let result: (ok: Bool, timedOut: Bool, output: String) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = DriverInstaller.runWithAdminPrivileges(
                    executable: scriptURL.path,
                    logURL: logURL,
                    deadline: 120) { _, _ in }
                cont.resume(returning: r)
            }
        }

        if result.timedOut {
            return ["ok": false,
                    "error": "提权执行超时（120 秒）——多半是密码弹窗一直没输入或 /System 卡住"]
        }
        guard result.ok else {
            let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return ["ok": false,
                    "error": out.isEmpty ? "提权执行失败（用户取消或授权拒绝）" : out]
        }

        // 执行后回读真值确认（脚本输出说 DONE 不算数，plist 才是权威）
        let injected = isInjected()
        if on && !injected {
            return ["ok": false,
                    "error": "脚本执行完但 plist 里没有注入变量——多半是 /System 不可写（SIP Filesystem Protections 未关）"]
        }
        if !on && injected {
            return ["ok": false, "error": "脚本执行完但 plist 里仍有注入变量"]
        }
        return ["ok": true,
                "note": on ? "已钉死注入 ContinuityCaptureAgent，Agent 已重启，无需再操作"
                           : "已移除注入，Agent 已恢复系统原厂判定",
                "injected": injected]
    }

    // MARK: - 脚本

    private static func scriptText(on: Bool, dylibSource: String, dylibTarget: String) -> String {
        let sh = DriverInstaller.sh
        // 按方向直接生成对应分支体：提权执行（do shell script）不带参数，
        // 不能靠 $1 在脚本内部分流 —— enable/disable 两份文本各自只含自己的动作
        let body: String
        if on {
            body = """
                    echo "-- 校验/安装注入库"
                    # 包内副本优先（保证 dylib 与 app 版本一致）；系统路径已有且包内缺失则沿用
                    if [ -f "$SRC" ]; then
                        /bin/cp -f "$SRC" "$DYLIB" \\
                            && /usr/sbin/chown root:wheel "$DYLIB" \\
                            && /bin/chmod 644 "$DYLIB" \\
                            || { echo "STOP: 拷贝注入库失败（$DYLIB）"; exit 1; }
                    fi
                    [ -f "$DYLIB" ] || { echo "STOP: 注入库缺失（$DYLIB）"; exit 1; }

                    echo "-- 写入 plist 环境变量（只有 Agent 一个进程会带上它）"
                    "$PB" -c "Delete :EnvironmentVariables" "$PLIST" 2>/dev/null || true
                    "$PB" -c "Add :EnvironmentVariables dict" "$PLIST" \\
                        || { echo "STOP: plist 写入失败（多半 /System 不可写，SIP 未关）"; exit 1; }
                    "$PB" -c "Add :EnvironmentVariables:DYLD_INSERT_LIBRARIES string $DYLIB" "$PLIST" \\
                        || { echo "STOP: 写入 DYLD_INSERT_LIBRARIES 失败"; exit 1; }
            """
        } else {
            body = """
                    echo "-- 删除 plist 环境变量"
                    "$PB" -c "Delete :EnvironmentVariables" "$PLIST" 2>/dev/null \\
                        || echo "   （原本就没有，跳过）"
            """
        }
        return """
        #!/bin/sh
        # ------------------------------------------------------------------
        # Sky CC 无线连续互通相机解锁 —— \(on ? "启用" : "停用")
        # \(on ? "往 \(plistURL.path) 写入 EnvironmentVariables.DYLD_INSERT_LIBRARIES" : "从 plist 删除 EnvironmentVariables 键")
        # 只影响 ContinuityCaptureAgent 一个进程（钉死单进程注入，用户拍板）。
        # 幂等：重复执行结果一致。全程写 stdout 供 App 侧回显。
        # ------------------------------------------------------------------
        set -u
        PLIST=\(sh(plistURL.path))
        DYLIB=\(sh(dylibTarget))
        SRC=\(sh(dylibSource))
        LABEL=\(sh(agentLabel))
        PB=/usr/libexec/PlistBuddy
        UID_N=$(/usr/bin/stat -f %u /dev/console)

        restart_agent() {
            echo "-- 重启 \(agentName)"
            /bin/launchctl bootout "gui/$UID_N/$LABEL" 2>/dev/null || true
            sleep 1
            # bootout 后 launchd 可能已按标准目录自动重新 bootstrap，此时再
            # bootstrap 会报 already bootstrapped —— 报错就退回 kickstart 强制重启
            /bin/launchctl bootstrap "gui/$UID_N" "$PLIST" 2>/dev/null \\
              || /bin/launchctl kickstart -k "gui/$UID_N/$LABEL" 2>/dev/null || true
        }

        echo "== Sky CC 连续互通相机解锁 \(on ? "启用" : "停用") $(date '+%F %T') =="

        \(body)

        restart_agent
        echo "-- 当前 plist 注入值："
        "$PB" -c "Print :EnvironmentVariables:DYLD_INSERT_LIBRARIES" "$PLIST" 2>/dev/null || echo "   （无）"
        echo "DONE"
        """
    }
}
