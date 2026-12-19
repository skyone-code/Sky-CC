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

    // MARK: - 设备发现与目标白名单（2026-12-09 指定设备翻 1）

    /// dylib 发现通道：Agent 里 -initWithDevice: 把每台见到的设备 dump 成
    /// 「标识 \t 名字 \t 类名」（按标识去重）。App 读它出设备列表。
    static let devicesURL = URL(fileURLWithPath: "/private/tmp/skycc-continuity-devices")
    /// dylib 白名单：每行一个标识；空/不存在 = 纯透传不翻（用户拍板：不选就不翻）
    static let targetURL  = URL(fileURLWithPath: "/private/tmp/skycc-continuity-target")

    struct DiscoveredDevice: Identifiable, Equatable {
        let id: String     // 设备标识（UUID 字符串）
        let name: String
    }

    static func discoveredDevices() -> [DiscoveredDevice] {
        guard let s = try? String(contentsOf: devicesURL, encoding: .utf8) else { return [] }
        var out: [DiscoveredDevice] = []
        var seen = Set<String>()
        for line in s.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map(String.init)
            guard cols.count >= 2, !cols[0].isEmpty, seen.insert(cols[0]).inserted else { continue }
            out.append(DiscoveredDevice(id: cols[0], name: cols[1]))
        }
        return out
    }

    static func selectedTargets() -> [String] {
        guard let s = try? String(contentsOf: targetURL, encoding: .utf8) else { return [] }
        return s.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 写白名单并重启 Agent 生效。空数组 = 清空选择（dylib 纯透传）。
    @discardableResult
    static func setSelectedTargets(_ ids: [String]) -> Bool {
        do {
            let dir = targetURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try ids.joined(separator: "\n").write(to: targetURL, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        // 注入没开时不用重启——下次开启自然带新名单
        return isInjected() ? kickstartAgent() : true
    }

    // MARK: - 状态（无需 root，App 直接读）

    /// 权威判据：launchctl print 看当前加载的任务定义里有没有我们的注入变量。
    /// 副本文件在 ≠ 注入生效（没人 bootstrap 它），所以只认任务本身的输出。
    /// 注意逐行比值：显卡路由的全局变量（gpu-router 路径）也会在 print 输出里
    /// 现形一行 DYLD_INSERT_LIBRARIES，两个开关彻底剥离的边界就在这里——
    /// 只有值为 skycc-continuity 的那一行才算本功能的注入。
    static func isInjected() -> Bool {
        let uid = getuid()
        let (out, ok) = NativeProc.runCapture("/bin/launchctl",
            ["print", "gui/\(uid)/\(agentLabel)"])
        guard ok else { return false }
        for line in out.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("DYLD_INSERT_LIBRARIES") && l.contains("skycc-continuity") {
                return true
            }
        }
        return false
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
        let (_, ok) = NativeProc.runCapture("/usr/bin/codesign",
                                            ["--verify", "--strict", path])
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
            "devices": discoveredDevices().map { ["id": $0.id, "name": $0.name] },
            "targets": selectedTargets(),
        ]
        out["effective"] = inj
            ? (selectedTargets().isEmpty
               ? "已注入但未选择设备——magic 不干预（原厂判定）"
               : "已注入，白名单 \(selectedTargets().count) 台设备的 magic 强真")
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

    /// 摘除 gui 域全局 DYLD_INSERT_LIBRARIES 里自己的条目（其余条目原样保留）。
    /// 2026-12-10 晚实测 bug：全局变量（launchctl setenv / inherited environment，
    /// 对 gui 域所有任务生效）里挂着 skycc-continuity 条目，本功能是任务级
    /// 注入管不到它——关闭流程 bootstrap 回系统原版后，新任务照样继承这个
    /// 变量，注入原样复活，重试几轮都没用（表现为"关不掉"）。所以开/关
    /// 都要先摘全局里的自己条目；别的来源的条目（显卡路由等）不动。
    @discardableResult
    private static func stripGlobalOwnEntry() -> Bool {
        let (out, ok) = NativeProc.runCapture("/bin/launchctl",
            ["getenv", "DYLD_INSERT_LIBRARIES"])
        guard ok else { return false }
        let raw = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return true }
        let entries = raw.split(separator: ":").map(String.init).filter { !$0.isEmpty }
        let rest = entries.filter {
            $0.range(of: "skycc-continuity", options: .caseInsensitive) == nil
        }
        if rest.count == entries.count { return true }   // 没自己的条目，不动
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        if rest.isEmpty {
            p.arguments = ["unsetenv", "DYLD_INSERT_LIBRARIES"]
        } else {
            p.arguments = ["setenv", "DYLD_INSERT_LIBRARIES",
                           rest.joined(separator: ":")]
        }
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run(); p.waitUntilExit() } catch { return false }
        return p.terminationStatus == 0
    }

    /// 等 launchd 把当前任务的注入变量真正撤掉（bootout 是异步的：SIGTERM 发出
    /// 即返回，任务卸载还要一点时间；立刻 bootstrap 会撞上旧任务还在而失败，
    /// 之后 kickstart 重启的就是没撤干净的旧任务——注入原样复活，表现为"关不掉"）。
    /// 两种"干净"都算：任务被卸载（print 失败）或换成了不带变量的系统原版。
    /// bootout 偶发静默失败或 teardown 停滞（实测发生过）——轮询期间重发 bootout，
    /// 已卸载/已换系统原版后再发只会得到无害的报错
    @discardableResult
    private static func waitAgentClean(attempts: Int = 10) -> Bool {
        for _ in 0..<attempts {
            usleep(300_000)
            if !isInjected() { return true }
            bootoutAgent()
        }
        return false
    }

    /// 重启相机枚举进程（卡片按钮：枚举失败时重试一次）。
    /// 注入状态无关——开着就原样重启（注入保持），关着就把系统原版任务拉起来重启。
    @discardableResult
    static func restartAgent() -> Bool {
        if isInjected() {
            return kickstartAgent()   // 覆盖任务在跑，-k 重启注入保持
        }
        bootoutAgent()                // 清掉可能的残留加载状态（失败无所谓）
        _ = bootstrapAgent(plistURL)
        return kickstartAgent()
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

    /// 关闭判据专用的稳健轮询：kickstart 后旧进程消亡与新进程建立有竞态，
    /// 第一读可能捕到垂死的旧进程（maps>0）造成「关不掉」的误报。
    /// 轮询整个窗口，读到 0 立即通过；超时后返回最后一次读数（>0 才判失败）
    private static func waitForMapsClear(attempts: Int = 10) -> Int {
        var last = -1
        for _ in 0..<attempts {
            usleep(500_000)
            let maps = agentSkyccMaps()
            if maps == 0 { return 0 }
            if maps > 0 { last = maps }
        }
        return last
    }

    // MARK: - 开关

    /// 开 = 建覆盖副本 + bootout 系统任务 + bootstrap 副本 + kickstart；
    /// 关 = bootout 当前任务 + bootstrap 系统原版 + 删副本。
    /// 全程用户域、零提权、零弹窗。关闭流程（清理文档）顺序不能反：
    /// 先撤源头再删落点再重启 Agent，顺序反了新进程又会把 dylib 装回去。
    static func setMode(on: Bool) async -> [String: Any] {
        clearMarkers()
        // 全局变量里若被挂了本功能的条目（inherited environment，任务级
        // 机制管不到），先摘掉——不清的话关闭后 bootstrap 回的系统原版
        // 任务照样继承变量、注入复活，开也是同理（开启只走任务级）
        stripGlobalOwnEntry()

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
            // 换任务：bootout 系统原版（在跑就停掉），等旧任务真卸载再 bootstrap 副本
            bootoutAgent()
            _ = waitAgentClean()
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
            // 关闭：摘源头（bootout 副本任务）→ 还原系统原版任务 → 删副本。
            // bootout 异步、bootstrap 可能撞上旧任务未卸载而失败——那种情况下
            // kickstart 重启的是没撤干净的副本任务，注入原样复活。所以整轮
            // （bootout → 等干净 → bootstrap 原版 → kickstart → 查映射）最多重试 3 次
            var maps = -1
            for _ in 0..<3 {
                stripGlobalOwnEntry()          // 重试轮再摘一次，防外部写回
                bootoutAgent()
                _ = waitAgentClean()
                _ = bootstrapAgent(plistURL)   // 已被系统原版顶上时失败是正常的
                kickstartAgent()               // 重启清掉内存里残留的 hook
                maps = waitForMapsClear()
                if maps <= 0 { break }
            }
            removeOverridePlist()

            if maps > 0 {
                return ["ok": false,
                        "error": "覆盖已撤但 Agent 进程里仍挂着 skycc dylib（maps=\(maps)）——重试 3 轮未果，请注销重登"]
            }
            UIControlPrefs.set(UIControlPrefs.K.continuityCamera, false)
            return ["ok": true, "note":
                maps == 0
                    ? "已按清理流程执行：撤覆盖任务 + 还原系统原版 + 删副本 + 重启 Agent，lsof 判据 skycc_maps=0（真清了）"
                    : "已撤覆盖任务 + 还原系统原版 + 删副本；Agent 当前未运行，无残留映射"]
        }
    }
}
