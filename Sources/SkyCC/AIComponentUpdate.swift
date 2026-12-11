//
//  AIComponentUpdate.swift
//  「AI 组件」数据层 + 安装器（2026-12-11 用户定案）
//
//  AI 组件 = Hackintosh CUDA sm_75 包（N 卡 AI 环境：llama.cpp CUDA backend，
//  跑在 NVK 用户态 CUDA 兼容层上），装到 /Library/SkyOneCode/hackintosh-cuda-sm75。
//
//  发版口径（用户定案）：**随 N 卡驱动同一个 release 发**（同仓同 tag），
//  资产只认 `Hackintosh-cuda-v{tag}-sm75.zip` 这一个名字格式；N 卡驱动自己的
//  资产也只认 LAPQC71-NVIDIA-{tag}-fork.zip，两边互不匹配。
//
//  安装需**管理员授权**（2026-12-11 用户定）：install.sh 校验 SHA256SUMS 后装到
//  /Library/SkyOneCode/hackintosh-cuda-sm75，装完重建内核缓存——复用 DriverInstaller 的
//  runWithAdminPrivileges 提权 + 日志轮询（与驱动/网卡安装同一套机制）。
//

import Foundation
import SwiftUI

enum AIComponentUpdate {

    /// 安装根目录（install.sh 的固定落点；2026-12-12 用户定：包改装到
    /// 系统目录 /Library/SkyOneCode 下，README 同款路径）
    static let installRoot = URL(fileURLWithPath: "/Library/SkyOneCode/hackintosh-cuda-sm75")

    static let title = "Hackintosh-cuda-llama-ai"
    /// 当前包内唯一的组件条目（以后加新可选包时在这里扩一个条目即可）
    static let entryName = "Hackintosh CUDA sm_75"
    static let entrySub = "N 卡 AI 环境 · llama.cpp CUDA backend（NVK 用户态 CUDA 兼容层）"
    static let logPath = "/tmp/mc-ai-install.log"

    /// release 资产名：只认这个名字格式（tag 不带 v 前缀 → v3.4.2 自动补）
    static func assetName(tag: String) -> String { "Hackintosh-cuda-v\(tag)-sm75.zip" }

    /// 下载地址：检查更新时 API 按资产名精确匹配到的地址优先（哪个源通的就用哪个），
    /// 没拿到就按名字格式拼（GitHub 主源 / Gitee 镜像跟 N 卡驱动同一仓库）
    static func downloadURL(tag: String) -> String {
        if let r = NvidiaUpdate.cachedRelease, r.tag == tag,
           let u = r.cudaAssetURL, !u.isEmpty { return u }
        if NvidiaUpdate.lastSource == .gitee {
            return "https://gitee.com/\(ReleaseFallback.giteeOwner)/\(NvidiaUpdate.giteeRepo)/releases/download/\(tag)/\(assetName(tag: tag))"
        }
        return "https://github.com/\(NvidiaUpdate.repo)/releases/download/v\(tag)/\(assetName(tag: tag))"
    }

    // MARK: - 本机已装版本

    /// 从安装目录 README 首行读版本（"# Hackintosh-cuda v3.4.2-sm75" → "3.4.2"）。
    /// install.sh 装什么就显示什么，不写死。
    static func installedVersion() -> String? {
        let readme = installRoot.appendingPathComponent("README.md")
        guard let text = try? String(contentsOf: readme, encoding: .utf8) else { return nil }
        let first = text.split(separator: "\n").first.map(String.init) ?? text
        guard let r = first.range(of: #"v?(\d+(?:\.\d+)+)-sm75"#, options: .regularExpression),
              let vr = first.range(of: #"\d+(?:\.\d+)+"#, options: .regularExpression,
                                   range: r)
        else { return nil }
        return String(first[vr])
    }

    /// 用缓存 release + 本机版本算状态（不发网络请求；与 NetworkUpdateState 同形复用）。
    /// 口径（2026-12-11 用户定）：组件更新**只认资产**——缓存 release 里有没有
    /// Hackintosh-cuda 资产（fetch 时按资产名精确匹配，命中才有 cudaAssetURL）才是
    /// 判据，不无脑跟基础驱动的 tag：release 没带组件包就谈不上「有更新」。
    static func stateFromCache() -> NetworkUpdateState {
        let installed = installedVersion()
        guard let rel = NvidiaUpdate.cachedRelease else {
            return installed == nil ? .unknown : .failed(installed: installed ?? "—",
                                                         message: "尚无版本缓存（先检查更新）")
        }
        guard let cudaURL = rel.cudaAssetURL, !cudaURL.isEmpty else {
            return .failed(installed: installed ?? "—",
                           message: "release v\(rel.tag) 未附带 Hackintosh-cuda 资产（本次发版不含组件包）")
        }
        guard let installed else { return .notInstalled }
        return NvidiaUpdate.isNewer(rel.tag, than: installed)
            ? .available(installed: installed, latest: rel.tag)
            // 本机可能比缓存 tag 还新（如装了 3.4.2 而缓存还停在旧 tag）——已最新，
            // latest 显示取两者较新的，避免「已装 3.4.2 · 最新 3.2.1」的倒退文案
            : .upToDate(installed: installed,
                        latest: NvidiaUpdate.isNewer(installed, than: rel.tag) ? installed : rel.tag)
    }
}

// MARK: - 安装器（管理员授权执行，复用 DriverInstaller 提权机制）

struct AIComponentInstaller {
    static func install(tag: String,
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
            let work = fm.temporaryDirectory.appendingPathComponent("mc-ai-\(tag)")
            try? fm.removeItem(at: work)
            guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else {
                emit(.failed("无法创建临时目录")); return
            }

            // 1) 下载 AI 组件资产（只认 Hackintosh-cuda-v{tag}-sm75.zip）
            guard let url = URL(string: AIComponentUpdate.downloadURL(tag: tag)) else {
                emit(.failed("无法构造下载地址")); return
            }
            let archive = work.appendingPathComponent("ai.zip")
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
                    moveError = "下载失败（HTTP \(code)）：确认 release v\(tag) 里有 \(AIComponentUpdate.assetName(tag: tag))"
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

            // 3) 找包内 install.sh（根目录或一层子目录；解压目录名是 Hackintosh-cuda-vX.Y.Z-sm75）
            guard let script = findInstallScript(in: work) else {
                emit(.failed("包里没有安装脚本（install.sh）")); return
            }
            let payload = script.deletingLastPathComponent()
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

            // 4) 管理员授权执行（2026-12-11 用户定：要提权——install.sh 装完要重建内核缓存）
            emit(.authorizing)
            let logURL = URL(fileURLWithPath: AIComponentUpdate.logPath)

            // runner 脚本：进 payload 目录、清日志、跑 install.sh，输出全部重定向到日志文件
            // （提权执行期间 DriverInstaller.runWithAdminPrivileges 轮询该日志回传 UI）
            let runner = work.appendingPathComponent("mc-ai-runner.sh")
            let runnerBody = """
            #!/bin/bash
            export LOG=\(DriverInstaller.sh(logURL.path))
            cd \(DriverInstaller.sh(payload.path)) || {
              printf '   STOP: 无法进入安装目录\\n' > "$LOG"
              exit 2
            }
            : > "$LOG"
            printf '== Sky CC：开始安装 AI 组件 %s ==\\n' "$(date)" >> "$LOG"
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
                emit(.failed("安装超过 20 分钟仍未结束，已中断等待（日志：\(AIComponentUpdate.logPath)）"))
                return
            }
            if result.ok {
                emitLog("安装完成 → \(AIComponentUpdate.installRoot.path)（如提示需重建内核缓存请按包内说明重启）")
                emit(.succeeded)
            } else {
                let logText = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
                emit(.failed("安装失败（详见日志 \(AIComponentUpdate.logPath)）："
                             + (logText.split(separator: "\n").last.map(String.init) ?? "")))
            }
        }
    }

    /// 卸载：提权删除整个安装目录 /Library/SkyOneCode/hackintosh-cuda-sm75
    /// （2026-12-12 用户要求：组件卡也要有卸载，与重新安装合并进下拉菜单）
    static func uninstall(onPhase: @escaping (DriverInstallPhase) -> Void,
                          onLog: @escaping (String) -> Void = { _ in }) {
        let emit: (DriverInstallPhase) -> Void = { p in
            DispatchQueue.main.async { onPhase(p) }
        }
        let emitLog: (String) -> Void = { line in
            DispatchQueue.main.async { onLog(line) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let root = AIComponentUpdate.installRoot.path
            guard fm.fileExists(atPath: root) else {
                emit(.failed("未发现已安装的组件（\(root) 不存在）")); return
            }

            emit(.authorizing)
            let work = fm.temporaryDirectory.appendingPathComponent("mc-ai-uninstall")
            try? fm.removeItem(at: work)
            guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else {
                emit(.failed("无法创建临时目录")); return
            }
            let runner = work.appendingPathComponent("mc-ai-uninstall.sh")
            let body = """
            #!/bin/bash
            export LOG=\(DriverInstaller.sh(AIComponentUpdate.logPath))
            : > "$LOG"
            printf '== Sky CC：开始卸载 AI 组件 %s ==\\n' "$(date)" >> "$LOG"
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
            let logURL = URL(fileURLWithPath: AIComponentUpdate.logPath)
            let result = DriverInstaller.runWithAdminPrivileges(executable: runner.path,
                                                                logURL: logURL,
                                                                deadline: 5 * 60) { elapsed, line in
                emit(.installing(elapsed: elapsed))
                if let line { emitLog(line) }
            }

            if result.timedOut {
                emit(.failed("卸载超过 5 分钟仍未结束，已中断等待（日志：\(AIComponentUpdate.logPath)）"))
            } else if result.ok, !fm.fileExists(atPath: root) {
                emitLog("卸载完成 → 已移除 \(root)")
                emit(.succeeded)
            } else {
                emit(.failed("卸载失败（详见日志 \(AIComponentUpdate.logPath)）"))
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
