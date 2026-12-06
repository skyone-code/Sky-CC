//
//  InjectionEnv.swift
//  Sky CC —— DYLD_INSERT_LIBRARIES（gui 域）注入列表的统一管理
//
//  背景（2026-12-06）：连续互通相机解锁原方案是改 ContinuityCaptureAgent 的
//  LaunchAgent plist 写 EnvironmentVariables——实测本机 /System 是密封卷只读
//  （SIP Filesystem Protections 关了也没用，BaseSystem Verification 开着），
//  PlistBuddy 写入返回成功但实际被丢弃。实测可行的是 launchctl setenv
//  （用户域、无 root、立即对新拉起的进程生效）。
//
//  这个变量因此变成显卡路由（gpu-router.dylib）与连续互通相机解锁
//  （skycc-continuity.dylib）**共用的注入通道**：两个开关各自动态加/摘自己的
//  条目（冒号分隔），互不覆盖。两条 dylib 各自带进程名门卫（gpu-router 按
//  白名单过滤，continuity 只认 ContinuityCaptureAgent），插进不相关的进程
//  立即退出，无副作用。
//
//  注意：launchd 域级环境变量**不持久**——重启后清空。各开关把开/关状态
//  存进 UserDefaults，App 启动时按状态自动恢复（见 ContinuityCameraControl
//  的 reArmIfEnabled；显卡路由当前无启动恢复，行为与 3.2.8 一致）。
//
//  所有操作走 /bin/launchctl 子进程，用户域，无需 root；Shared 层无
//  AppKit/依赖，App、helper、mcutil 三处编译单元都能用。
//

import Foundation

enum InjectionEnv {

    static let gpuRouterPath  = "/Library/GPUBundles/gpu-router.dylib"
    static let legacyGpuPath  = "/usr/local/lib/gpu-router.dylib"
    static let continuityPath = "/Library/GPUBundles/skycc-continuity.dylib"

    // MARK: - 读

    /// 当前 gui 域里 DYLD_INSERT_LIBRARIES 的值（未设置返回 nil）
    static func currentValue() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["getenv", "DYLD_INSERT_LIBRARIES"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let s = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s?.isEmpty == true ? nil : s
    }

    /// 当前列表（冒号分隔 → 数组，过滤空段）
    static func currentList() -> [String] {
        guard let v = currentValue() else { return [] }
        return v.split(separator: ":").map(String.init).filter { !$0.isEmpty }
    }

    /// 软链规范化（/usr/local/lib 那份可能是指向 /Library/GPUBundles 的软链）
    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    static func contains(_ path: String) -> Bool {
        let want = canonical(path)
        return currentList().contains { canonical($0) == want }
    }

    // MARK: - 写

    /// 追加条目（已存在则幂等）。保留其余条目（显卡路由 / 连续互通互不覆盖）
    @discardableResult
    static func add(_ path: String) -> Bool {
        let want = canonical(path)
        var list = currentList().filter { canonical($0) != want }
        list.append(path)
        return setList(list)
    }

    /// 摘除条目（不存在则幂等）。摘空后 unsetenv，回到完全无注入状态
    @discardableResult
    static func remove(_ path: String) -> Bool {
        let want = canonical(path)
        let list = currentList().filter { canonical($0) != want }
        return setList(list)
    }

    /// 整写列表（空数组 = unsetenv）
    @discardableResult
    static func setList(_ paths: [String]) -> Bool {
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
}
