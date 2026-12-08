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
//  注入方式（2026-12-08 实测定型：用户域 LaunchAgent 覆盖，单进程钉死、零提权）：
//  把系统 Agent 的 LaunchAgent plist 原样拷一份到 App 数据目录，在副本里加
//  EnvironmentVariables.DYLD_INSERT_LIBRARIES 指向注入库，然后
//  bootout 系统任务 → bootstrap 副本任务。launchd 从此按副本的定义拉起
//  ContinuityCaptureAgent——**只有这一个任务**带着注入变量，gui 域全局的
//  launchctl getenv 保持为空，其他任何进程不受影响。
//
//  历史方案与教训（勿走回头路）：
//  · 改 /System/Library/LaunchAgents/…plist——密封卷只读，PlistBuddy 写入返回
//    成功但实际被丢弃（本机 SIP Filesystem Protections 关闭也不够）。
//  · launchctl setenv 全局挂变量——变量是整个 gui 域的，无签名 dylib 会把
//    所有新开的 GUI 进程（包括 SecurityAgent）在注入失败时击杀，弹窗风暴；
//    签名版也只能做到"进程名门卫兜底"，全局面太大。已废弃。
//  · 副本不能放 ~/Library/LaunchAgents/——那是 launchd 的自动加载目录，
//    等于变相开机启动项。副本放 App 数据目录（launchd 不自动加载该路径），
//    只在 bootstrap 时显式喂给 launchd。
//
//  持久性（用户拍板 2026-12-08）：**没有持久性**。副本 plist 不在任何自动
//  加载路径，重启后 launchd 回到系统原版任务，注入自然归零。App 不做 reArm、
//  不做开机恢复；下次要开就在 App 里再点一次。开关位置仍记在
//  UIControlPrefs.K.continuityCamera，仅作 UI 首帧记忆，不是恢复依据。
//
//  为什么在 App 侧做、不进 helper 的 NativeAPI：动作全程用户域、秒级、无
//  弹窗、无 XPC 阻塞风险，App 直接跑最简单。
//

import Foundation

enum ContinuityCameraControl {

    static let agentLabel = "com.apple.cmio.ContinuityCaptureAgent"
    static let agentName  = "ContinuityCaptureAgent"
    /// 系统原版 LaunchAgent plist（密封卷只读，永远只读不写）
    static let plistURL   = URL(fileURLWithPath:
        "/System/Library/LaunchAgents/\(agentLabel).plist")
    /// 覆盖副本——放 App 数据目录（launchd 不自动加载这里，不构成启动项），
    /// 只在 bootstrap 时显式喂给 launchd。重启后没人加载它 = 注入自然归零。
    static let overridePlist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SkyCC/continuity-agent.plist")
    /// 注入库的系统落点（pkg 安装；独立目录，与显卡路由的 GPUBundles 解耦）
    static let systemDylib = URL(fileURLWithPath:
        "/Library/Application Support/SkyCC/Continuity/skycc-continuity.dylib")
    /// 副本里挂的注入变量值
    static var insertValue: String { systemDylib.path }

    // MARK: - 状态（无需 root，App 直接读）

    /// 权威判据：launchctl print 看当前加载的任务定义里有没有我们的注入变量。
    /// 副本文件在 ≠ 注入生效（没人 bootstrap 它），所以只认任务本身的输出。
    static func isInjected() -> Bool {
        let uid = getuid()
        let (out, ok) = NativeProc.runCapture("/bin/launchctl",
            ["print", "gui/\(uid)/\(agentLabel)"])
        guard ok else { return false }
        // print 输出里 environment 块会列出 DYLD_INSERT_LIBRARIES = ...skycc-continuity...
        return out.contains("DYLD_INSERT_LIBRARIES") && out.contains("skycc-continuity")
    }

    static func agentRunning() -> Bool {
        let (_, ok) = NativeProc.runCapture("/usr/bin/pgrep", ["-x", agentName])
        return ok
    }

    /// 签名保险（2026-12-08 事故教训）：无签名 dylib 进系统 Agent 会被
    /// OS_REASON_CODESIGNING 击杀，launchd 反复拉起形成杀循环。
    /// 挂载前必须确认落点 dylib 签名有效；无效时拒绝挂载并报错。
    static func dylibSignatureValid() -> Bool {
        let path = systemDylib.path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let (_, ok) = NativeProc.runCapture("/usr/bin/codesign", ["-v", path])
        return ok
    }

    /// UI 一次性读全量状态
    static func state() -> [String: Any] {
        let inj = isInjected()
        var out: [String: Any] = [
            "ok": true,
            "injected": inj,
            "dylibPresent": FileManager.default.fileExists(atPath: systemDylib.path),
            "dylib": systemDylib.path,
            "agentRunning": agentRunning(),
            "overridePlist": overridePlist.path,
            "plistPath": plistURL.path,
        ]
        out["effective"] = inj
            ? "已注入 ContinuityCaptureAgent（任务级覆盖），hook 生效中"
            : "未注入（系统原厂判定）"
        return out
    }

    // MARK: - launchd 任务装载（用户域，无 root）

    @discardableResult
    static func bootoutAgent() -> Bool {
        let uid = getuid()
        let (_, ok) = NativeProc.runCapture("/bin/launchctl",
            ["bootout", "gui/\(uid)/\(agentLabel)"])
        return ok
    }

    /// bootstrap 指定 plist（系统原版或覆盖副本）
    @discardableResult
    static func bootstrapAgent(_ plist: URL) -> Bool {
        let uid = getuid()
        let (_, ok) = NativeProc.runCapture("/bin/launchctl",
            ["bootstrap", "gui/\(uid)", plist.path])
        return ok
    }

    /// kickstart -k：让当前加载的任务立即重启（内存里的 hook 卸载全靠重启）
    @discardableResult
    static func kickstartAgent() -> Bool {
        let uid = getuid()
        let (_, ok) = NativeProc.runCapture("/bin/launchctl",
            ["kickstart", "-k", "gui/\(uid)/\(agentLabel)"])
        return ok
    }

    // MARK: - 覆盖副本

    /// 读系统原版 plist → 加 EnvironmentVariables → 写副本。
    /// 副本与原版逐字段一致，只多一个注入变量——任务行为完全不变。
    static func writeOverridePlist() -> String? {
        guard let data = FileManager.default.contents(atPath: plistURL.path),
              var plist = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [String: Any]
        else {
            return "读不了系统 LaunchAgent plist：\(plistURL.path)"
        }
        var env = (plist["EnvironmentVariables"] as? [String: Any]) ?? [:]
        env["DYLD_INSERT_LIBRARIES"] = insertValue
        plist["EnvironmentVariables"] = env
        do {
            let dir = overridePlist.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir,
                                                    withIntermediateDirectories: true)
            let out = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            try out.write(to: overridePlist, options: .atomic)
        } catch {
            return "写覆盖副本失败：\(error.localizedDescription)"
        }
        return nil
    }

    static func removeOverridePlist() {
        try? FileManager.default.removeItem(at: overridePlist)
    }

    // MARK: - hook 落点清理与判据（skycc-hook-清理流程-20261208.md）

    /// 删光 /tmp/skycc-continuity-* 落点。App 侧无需 root——这些文件
    /// 由用户域的 Agent 进程创建，属主是当前用户。删除的目的不是卸载本身
    /// （卸载靠重启 Agent），而是防止上一轮残留的 getter-called=called 之类
    /// 骗过本轮判据——每一轮的 marker 必须是本轮写入的。
    /// ⚠️ 误删过自己的构建产物（/tmp 即 /private/tmp），测试件一律放仓库 build/。
    @discardableResult
    static func clearMarkers() -> Bool {
        let tmp = URL(fileURLWithPath: "/private/tmp")
        var allOK = true
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: nil)) ?? []
        for e in entries where e.lastPathComponent.hasPrefix("skycc-continuity-") {
            do { try FileManager.default.removeItem(at: e) } catch { allOK = false }
        }
        return allOK
    }

    /// 真判据（清理文档 §二）：Agent 进程地址空间里 skycc dylib 的映射条数。
    /// 只查环境变量会误判——变量空了，旧进程里 dylib 还挂着。
    /// 返回 -1 = Agent 没在跑或查询失败（无进程即无映射，语义上等同干净）。
    static func agentSkyccMaps() -> Int {
        let (pidOut, ok) = NativeProc.runCapture("/usr/bin/pgrep", ["-x", agentName])
        guard ok,
              let pid = pidOut.trimmingCharacters(in: .whitespacesAndNewlines)
                  .split(separator: "\n").first,
              Int(pid) != nil else { return -1 }
        let (lsofOut, ok2) = NativeProc.runCapture("/usr/sbin/lsof", ["-p", String(pid)])
        guard ok2 else { return -1 }
        return lsofOut.components(separatedBy: .newlines)
            .filter { $0.contains("skycc") }.count
    }

    /// Agent 重启后等它落定再取判据（kickstart 立即拉起，进程建立需要一两秒）
    private static func agentSkyccMapsAfterSettle() -> Int {
        for _ in 0..<10 {
            usleep(500_000)
            let maps = agentSkyccMaps()
            if maps >= 0 { return maps }
        }
        return -1
    }

    // MARK: - 开关

    /// 开 = 建覆盖副本 + bootout 系统任务 + bootstrap 副本 + kickstart；
    /// 关 = bootout 当前任务 + bootstrap 系统原版 + 删副本。
    /// 全程用户域、零提权、零弹窗。关闭流程（清理文档）顺序不能反：
    /// 先撤源头再删落点再重启 Agent，顺序反了新进程又会把 dylib 装回去。
    static func setMode(on: Bool) async -> [String: Any] {
        clearMarkers()

        if on {
            // dylib 必须已在系统落点（pkg 安装）；缺失不再走提权补拷——
            // 最终方案全程零提权，缺件就让用户重装
            guard FileManager.default.fileExists(atPath: systemDylib.path) else {
                return ["ok": false,
                        "error": "缺少 \(systemDylib.path) —— 重装 Sky CC 恢复注入库"]
            }
            // 签名保险：无签名 dylib 绝不挂载（12-08 事故教训）
            guard dylibSignatureValid() else {
                return ["ok": false,
                        "error": "注入库签名校验失败——拒绝挂载（无签名库会击杀系统进程）。重装 Sky CC 恢复正确签名的副本"]
            }
            if let err = writeOverridePlist() {
                return ["ok": false, "error": err]
            }
            // 换任务：bootout 系统原版（在跑就停掉），bootstrap 副本
            bootoutAgent()
            guard bootstrapAgent(overridePlist) else {
                // bootstrap 失败必须回滚到系统原版任务，不能让 Agent 无人加载
                _ = bootstrapAgent(plistURL)
                removeOverridePlist()
                return ["ok": false,
                        "error": "bootstrap 覆盖副本失败——已回滚系统原版任务，Agent 保持原生"]
            }
            kickstartAgent()

            // 判据：进程内 skycc 映射 > 0 才算真挂上了
            let maps = agentSkyccMapsAfterSettle()
            if maps <= 0 {
                if isInjected() {
                    return ["ok": false,
                            "error": "注入变量已挂上任务但 Agent 进程里查不到 dylib 映射（maps=\(maps)）——Agent 可能未启动，等相机栈拉起后再确认"]
                }
                return ["ok": false,
                        "error": "开启后任务里查不到注入变量（launchctl 异常）——已回滚系统原版任务"]
            }
            UIControlPrefs.set(UIControlPrefs.K.continuityCamera, true)
            return ["ok": true, "note":
                "已注入 ContinuityCaptureAgent 并重启生效（进程内 dylib 映射 \(maps) 条，判据通过）；无持久性，重启电脑后归零"]

        } else {
            // 关闭：摘源头（bootout 副本任务）→ 还原系统原版任务 → 删副本
            bootoutAgent()
            _ = bootstrapAgent(plistURL)   // 任务本就没加载时失败是正常的
            kickstartAgent()               // 重启清掉内存里残留的 hook
            removeOverridePlist()

            let maps = agentSkyccMapsAfterSettle()
            if maps > 0 {
                return ["ok": false,
                        "error": "覆盖已撤但 Agent 进程里仍挂着 skycc dylib（maps=\(maps)）——重启失败，请手动 kickstart 或注销重登"]
            }
            UIControlPrefs.set(UIControlPrefs.K.continuityCamera, false)
            return ["ok": true, "note":
                maps == 0
                    ? "已按清理流程执行：撤覆盖任务 + 还原系统原版 + 删副本 + 重启 Agent，lsof 判据 skycc_maps=0（真清了）"
                    : "已撤覆盖任务 + 还原系统原版 + 删副本；Agent 当前未运行，无残留映射"]
        }
    }
}
