//
//  HealthCheckEngine.swift
//  体检中心数据层：三线体检（NativeVT / NVDEC / CUDA）的检测执行器。
//
//  方案依据 docs/体检中心方案.md（2026-12-11 摸底定稿，所有检测手段均已本机实测）：
//    · NativeVT 卡 —— 系统默认选路：VTIsHardwareDecodeSupported 能力探测 +
//      强制硬件编码会话（UsingHardwareAcceleratedVideoEncoder 真值回读）
//    · NVDEC 卡 —— 强制 org.nvenc.videodecoder.* 插件建会话，无选路歧义；
//      前提 = MTLCopyAllDevices 里有 isLowPower==false 且名含 "NVMTL over NVK" 的设备
//    · CUDA 卡 —— 四层短路：L1 环境对账（SHA256SUMS）→ L2 设备探针（vector_add --probe）
//      → L3 库冒烟（四个工具各计 PASS）→ L4 驱动状态（NVRM 版本 + rmmsgctl GET）
//
//  语义（定死，见方案 §4）：
//    ✅ pass        实测通过
//    ❌ fail        应该好但坏了（需要用户行动）
//    ⚪ notEnabled  能力存在但当前没开（VP9 / 没装 CUDA 包），给指引——不计入红
//    ➖ notApplicable 硬件本来就不支持（ProRes 硬解 / Turing 无 AV1），不算分
//  体检中心不制造假警报。
//
//  全部检测用户域零提权；子进程带独立超时与 terminate；报告可导出为纯文本。
//  v1 范围：能力/会话级检测；实解往返（样片硬编→逐帧硬解）与 llama-bench 深测在 v2。
//

import Foundation
import SwiftUI
import VideoToolbox
import CoreMedia
import Metal

// MARK: - 数据模型（Codable：上次报告缓存进 UserDefaults）

enum CheckState: String, Codable {
    case pending, running
    case pass, fail
    case notEnabled       // ⚪ 未启用：能力存在但当前没开，给一行指引
    case notApplicable    // ➖ 不适用：硬件本来就不支持，不算分
    case info             // 信息行：只展示不计分（如链路参数、已连设备数）
    case skipped          // 上层短路没跑到的项（不计分不显示异常）

    var scored: Bool { self == .pass || self == .fail }
}

struct CheckItem: Identifiable, Codable {
    var id: String
    var name: String
    var state: CheckState
    var detail: String = ""
    /// 该项耗时（秒），nil = 未计时/未跑
    var elapsed: Double?
}

struct CheckCard: Identifiable, Codable {
    var id: String            // nativevt / nvdec / cuda
    var title: String
    var subtitle: String
    var items: [CheckItem]
    /// 突出显示的设备身份条（如 CUDA 探针回读的 GPU 全名），nil 不显示
    var deviceInfo: String?
    var ranAt: Date?

    /// 卡片聚合态：有 fail → fail；有 notEnabled → notEnabled；否则全 pass
    var aggregate: CheckState {
        let st = items.map(\.state)
        if st.contains(.fail) { return .fail }
        if st.contains(.notEnabled) { return .notEnabled }
        return .pass
    }
}

// MARK: - 引擎（单例：体检在后台继续跑，切页回来结果还在——同 DriverInstallCenter 模式）

@MainActor
final class HealthCheckEngine: ObservableObject {
    static let shared = HealthCheckEngine()

    // v3：新增无线生态卡（v2 缓存只有三卡，直接作废）
    // v5：NVDEC 卡改子进程探针口径（NVENC 注册+噪声帧往返、VP9 会话探针，见 NVProbeMain.swift）
    // v6：明细文案全面用户化 + 删蓝牙已连设备 + CUDA 路径 /Library/SkyOneCode（v5 缓存含旧文案，作废）
    // v7：CUDA 体检与组件解耦（驱动自带用户态首选）+ 缓存含旧口径文案，作废
    // v8：核显卡 VP9 改 RequireHW 会话探针（VTIsHardwareDecodeSupported 把软解误报 true，缓存翻绿假象，作废）
    // v9：CUDA 卡口径改组件化（userland 组件来源 + 未安装直接提示 + L1 附版本，缓存含旧文案，作废）
    static let cacheKey = "healthcheck.last.v10"

    @Published private(set) var cards: [CheckCard] = []
    @Published private(set) var running = false
    @Published private(set) var lastRun: Date?

    private init() {
        // 进页面先给模板骨架（全部 pending），再叠加上次缓存
        cards = Self.platformCards(Self.blankCards())
        if let d = UserDefaults.standard.data(forKey: Self.cacheKey),
           let saved = try? JSONDecoder().decode(Self.Cache.self, from: d) {
            cards = Self.platformCards(saved.cards)
            lastRun = saved.ranAt
        }
    }

    struct Cache: Codable {
        var cards: [CheckCard]
        var ranAt: Date
    }

    // MARK: 启动一轮体检

    func startRun() {
        guard !running else { return }
        running = true
        lastRun = Date()
        cards = Self.blankCards()
        let nvidiaReady = !PlatformSupport.isX15Arc && NvidiaGate.state().isReady

        Task.detached(priority: .userInitiated) { [weak self] in
            let vt = await HealthChecks.nativeVTCard()
            await self?.publish(vt)
            if nvidiaReady {
                let nv = await HealthChecks.nvdecCard()
                await self?.publish(nv)
                let cu = await HealthChecks.cudaCard()
                await self?.publish(cu)
            }
            let wf = await HealthChecks.wirelessCard()
            await self?.publish(wf)
            await self?.finish()
        }
    }

    private func publish(_ c: CheckCard) {
        if let i = cards.firstIndex(where: { $0.id == c.id }) { cards[i] = c }
    }

    private func finish() {
        running = false
        let ranAt = lastRun ?? Date()
        let cache = Cache(cards: cards, ranAt: ranAt)
        if let d = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(d, forKey: Self.cacheKey)
        }
    }

    // MARK: 模板骨架（跑之前先画出行，running 态给转圈）

    /// X15 Arc 无 NVIDIA 独显：隐藏 NVDEC / CUDA；
    /// 其余机型无 N 卡或驱动版本不足时保留占位，由界面置灰并覆盖引导提示。
    nonisolated static func platformCards(_ cards: [CheckCard]) -> [CheckCard] {
        guard PlatformSupport.isX15Arc else { return cards }
        return cards.filter { $0.id != "nvdec" && $0.id != "cuda" }
    }

    nonisolated static func blankCards() -> [CheckCard] {
        let cards = [
            CheckCard(id: "nativevt", title: "NativeVT · 核显 VideoToolbox", subtitle: "系统默认选路 · 能力探测 + 强制硬件编码会话",
                      items: nativeVTTemplate(), deviceInfo: HealthChecks.intelMetalDevice(), ranAt: nil),
            CheckCard(id: "nvdec", title: "NVDEC · N 卡硬解", subtitle: "真实码流往返 · 编码归因实测",
                      items: nvdecTemplate(), deviceInfo: nil, ranAt: nil),
            CheckCard(id: "cuda", title: "CUDA · NVK 计算栈", subtitle: "四层短路检测 · CUDA 用户态",
                      items: cudaTemplate(), deviceInfo: nil, ranAt: nil),
            CheckCard(id: "wireless", title: "无线生态 · Wi-Fi / 蓝牙 / AWDL", subtitle: "驱动在位 · 链路 · 隔空投送与连续互通前提",
                      items: wirelessTemplate(), deviceInfo: nil, ranAt: nil),
        ]
        return platformCards(cards)
    }

    private nonisolated static func template(_ pairs: [(String, String)]) -> [CheckItem] {
        pairs.map { CheckItem(id: $0.0, name: $0.1, state: .pending, elapsed: nil) }
    }

    nonisolated static func nativeVTTemplate() -> [CheckItem] {
        template([("vt.h264.dec", "H.264 硬解"), ("vt.hevc.dec", "HEVC 硬解"),
                  ("vt.vp9.dec", "VP9 硬解"), ("vt.prores.dec", "ProRes 硬解"),
                  ("vt.h264.enc", "H.264 硬编"), ("vt.hevc.enc", "HEVC 硬编")])
    }

    nonisolated static func nvdecTemplate() -> [CheckItem] {
        template([("nvdec.gpu", "GPU 前提"),
                  ("nvdec.h264.enc", "NVENC 硬编 H.264"), ("nvdec.hevc.enc", "NVENC 硬编 HEVC"),
                  ("nvdec.h264.dec", "H.264 硬解"), ("nvdec.hevc.dec", "HEVC 硬解"),
                  ("nvdec.vp9", "VP9 硬解"), ("nvdec.extra", "扩展格式（VP8 / MPEG2 / VC1）"),
                  ("nvdec.av1", "AV1")])
    }

    nonisolated static func cudaTemplate() -> [CheckItem] {
        template([("cuda.l1", "环境对账"), ("cuda.l2", "设备探针"),
                  ("cuda.l3", "库冒烟"), ("cuda.l4", "驱动状态")])
    }

    nonisolated static func wirelessTemplate() -> [CheckItem] {
        template([("wf.driver", "Wi-Fi 驱动在位"), ("wf.link", "Wi-Fi 链路"),
                  ("bt.fw", "蓝牙固件加载"), ("wf.awdl", "AWDL 接口"),
                  ("wf.airdrop", "隔空投送"), ("handoff.preq", "接力/连续互通前提")])
    }
}

// MARK: - 检测实现（纯函数，后台线程调用）

enum HealthChecks {

    // MARK: VT / NVDEC 底层探针

    /// 系统级硬解能力探测（毫秒级）
    static func vtDecodeSupported(_ codec: CMVideoCodecType) -> Bool {
        VTIsHardwareDecodeSupported(codec)
    }

    /// 强制硬件解码会话探针（仅 Apple Silicon 分支使用，见 vt.vp9.dec 处理处）。
    /// 历史：2026-12-13 用户报 VTIsHardwareDecodeSupported(VP9) 把软解也报 true；
    /// v8 改 RequireHW 建会话口径——但 2026-12-14 用户实测推翻：macOS 在 Intel
    /// 平台上 RequireHW 会话照样建得起来（0.1s 翻绿），实际解码仍走软解，
    /// 「建会话成功」在 Intel 上不构成硬件证据。Intel 已直接判软解，本探针
    /// 只保留给 AS 分支（AS 有硬件 VP9，会话成立即真硬件）。
    static func vtDecodeRequireHWCheck(_ codec: CMVideoCodecType) -> (ok: Bool, status: OSStatus) {
        var fmt: CMVideoFormatDescription?
        let fs = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault,
            codecType: codec, width: 1920, height: 1080,
            extensions: nil, formatDescriptionOut: &fmt)
        guard fs == noErr, let f = fmt else { return (false, fs) }
        let spec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true,
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true,
        ]
        var cb = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: nil, decompressionOutputRefCon: nil)
        var sess: VTDecompressionSession?
        let s = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault,
            formatDescription: f, decoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, outputCallback: &cb, decompressionSessionOut: &sess)
        if s == noErr, let sess { VTDecompressionSessionInvalidate(sess) }
        return (s == noErr, s)
    }

    /// 强制硬件编码：建会话 + 回读 UsingHardwareAcceleratedVideoEncoder 真值
    static func vtEncodeCheck(_ codec: CMVideoCodecType) -> (ok: Bool, usingHW: Bool, status: OSStatus) {
        var session: VTCompressionSession?
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
        ]
        let st = VTCompressionSessionCreate(allocator: nil, width: 1280, height: 720,
                                            codecType: codec,
                                            encoderSpecification: spec as CFDictionary,
                                            imageBufferAttributes: nil,
                                            compressedDataAllocator: nil,
                                            outputCallback: nil, refcon: nil,
                                            compressionSessionOut: &session)
        guard st == noErr, let s = session else { return (false, false, st) }
        var usingHW: Unmanaged<CFBoolean>?
        VTSessionCopyProperty(s, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                              allocator: nil, valueOut: &usingHW)
        let hw = usingHW.map { CFBooleanGetValue($0.takeRetainedValue()) } ?? false
        return (true, hw, noErr)
    }

    /// N 卡 Metal 设备：isLowPower == false 且名含 "NVMTL over NVK"（方案 §2.3 实测口径）
    static func nvidiaMetalDevice() -> (name: String, registryID: UInt64)? {
        for d in MTLCopyAllDevices() where !d.isLowPower {
            if d.name.contains("NVMTL over") {
                return (d.name, d.registryID)
            }
        }
        return nil
    }

    /// Intel 核显 Metal 设备（isLowPower == true）——VT 硬解/硬编实际跑在核显上。
    /// 名字形如 "Intel(R) UHD Graphics 630"，剥掉 "(R)" 给 UI 展示。
    static func intelMetalDevice() -> String? {
        for d in MTLCopyAllDevices() where d.isLowPower {
            let n = d.name
            if n.contains("Intel") || n.contains("UHD") || n.contains("Iris") {
                return n.replacingOccurrences(of: "(R)", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Metal 设备真名清洗：N 卡真名是「A (NVMTL over A (NVK …))」双层嵌套，
    /// 直接展示会整串重复；剥出内层干净名（"NVIDIA … (NVK TU104-A)"）。
    static func cleanGPUName(_ raw: String) -> String {
        if let r = raw.range(of: "(NVMTL over ") {
            var inner = String(raw[r.upperBound...])
            if inner.hasSuffix(")") { inner.removeLast() }
            return inner.trimmingCharacters(in: .whitespaces)
        }
        return raw
    }

    /// 展示用 N 卡名称：去掉 NVK 后缀；带 Max-Q 的型号截到「Max-Q」为止
    /// （"NVIDIA GeForce RTX 2070 Super with Max-Q Design (NVK TU104-A)" →
    ///  "NVIDIA GeForce RTX 2070 Super with Max-Q"）。
    static func normalizedGPUName(_ raw: String) -> String {
        var s = cleanGPUName(raw)
        if let r = s.range(of: "(NVK", options: [.caseInsensitive]) {
            s = String(s[..<r.lowerBound])
        }
        if let r = s.range(of: "Max-Q", options: [.caseInsensitive]) {
            s = String(s[..<r.upperBound])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从系统报告（system_profiler SPDisplaysDataType -json）取 NVIDIA 显卡真实名称；
    /// 取不到再回退到 Metal 设备名。系统报告里的名字不带 NVK 后缀。
    static func systemReportNvidiaName() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPDisplaysDataType", "-json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["SPDisplaysDataType"] as? [[String: Any]] else { return nil }
        for item in list {
            let name = (item["_name"] as? String) ?? (item["sppci_model"] as? String) ?? ""
            let model = (item["sppci_model"] as? String) ?? ""
            let vendor = (item["spdisplays_vendor"] as? String) ?? ""
            let probe = "\(name) \(model) \(vendor)".lowercased()
            guard probe.contains("nvidia") else { continue }
            let clean = normalizedGPUName(model.isEmpty ? name : model)
            if !clean.isEmpty { return clean }
        }
        return nil
    }

    /// 统一对外：优先系统报告名称，回退 Metal 名称，再做 NVK/ Max-Q 规范化。
    static func nvidiaDisplayName(fallback: String) -> String {
        let clean = normalizedGPUName(fallback)
        if let sys = systemReportNvidiaName(), !sys.isEmpty { return sys }
        return clean
    }

    /// NV 编解码探针结果（KEY=VALUE 行解析；探针实现在 NVProbeMain.swift，
    /// 口径 = 《N卡编解码测试流程》文档 + 2026-12-11 真机复测定稿）。
    /// 历史口径演变（勿回退）：
    ///   · 进程内"编解往返"（渐变帧+默认选路）——实为核显在编（VTCopyVideoEncoderList
    ///     无 NVIDIA 编码器），已废弃；
    ///   · NVENC 现在**能测了**：dlopen libnvencvt + NVEncVT_Register(1100) 强制注册
    ///     （TU10x 默认 decoders-only）+ 高熵噪声帧（低熵帧压到几十字节会误判）；
    ///   · 探针必须独立子进程：注册写进程级编码器表（无反注册），放主进程会污染全局选路；
    ///   · 引导顺序照 vp9probe4.m：MTLCopyAllDevices().last（NVIDIA；default device 是
    ///     Intel）→ RTLD_LAZY dlopen plugin → 3s runloop；Swift 噪声帧必须
    ///     UInt8(truncatingIfNeeded:)（直接 UInt8() 溢出 SIGILL，实测踩过）；
    ///   · VP9/VP8/MPEG2/VC1 用裸格式描述+RequireHW 会话探针（CREATED=链路通）；
    ///     H.264/HEVC 解码器注册在 VTDecoderXPCService 侧，进程内探针测不到——
    ///     用真实码流往返（NVENC 产流→解，全 N 卡链路）。
    struct NVProbeResult {
        var gpu: String = ""
        var pluginOk = false
        var nvencReg: String = "none"           // ok / none / fail
        var nvencIDs: [String] = []
        var enc: [String: [String: String]] = [:]   // H264/HEVC → ENC 行字段
        var dec: [String: [String: String]] = [:]   // H264/HEVC → DEC 行字段
        var decProbe: [String: String] = [:]        // VP9/VP8/MPEG2/VC1 → CREATED / FAILED(-12906)
    }

    /// 拉起子进程探针并解析 stdout（超时 90s：3s runloop + 4 次往返余量）
    static func nvProbeRun() -> NVProbeResult? {
        guard let exe = Bundle.main.executableURL?.path else { return nil }
        let r = runTool(exe, args: ["--nvprobe"], env: [:], timeout: 90)
        guard !r.timedOut else { return nil }
        var res = NVProbeResult()
        for raw in r.out.split(separator: "\n") {
            let kv = raw.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let (k, v) = (kv[0], kv[1])
            switch k {
            case "GPU":
                res.gpu = v
            case "PLUGIN":
                res.pluginOk = (v == "ok")
            case "NVENC_REG":
                res.nvencReg = v.hasPrefix("ok") ? "ok" : (v.hasPrefix("none") ? "none" : "fail")
                if let rng = v.range(of: "ids=") {
                    let ids = String(v[rng.upperBound...])
                    if ids != "-" { res.nvencIDs = ids.split(separator: ",").map(String.init) }
                }
            default:
                guard k.hasSuffix("_ENC") || k.hasSuffix("_DEC") else { continue }
                let codec = String(k.dropLast(4))
                var dict: [String: String] = [:]
                let parts = v.split(separator: " ").map(String.init)
                if let st = parts.first { dict["status"] = st }
                for p in parts.dropFirst() {
                    let pp = p.split(separator: "=", maxSplits: 1).map(String.init)
                    if pp.count == 2 { dict[pp[0]] = pp[1] }
                }
                if k.hasSuffix("_ENC") { res.enc[codec] = dict } else {
                    if dict["status"] == nil && !v.isEmpty { dict["status"] = v }
                    res.dec[codec] = dict
                    res.decProbe[codec] = dict["status"] ?? v
                }
            }
        }
        return res.gpu.isEmpty ? nil : res
    }

    /// 状态码转人话（常见的给名字，其余给十进制）
    static func osstatusText(_ st: OSStatus) -> String {
        switch st {
        case noErr: return "noErr"
        case kVTVideoDecoderMalfunctionErr: return "-12908 解码器故障"
        case -12909: return "-12909 数据不支持"
        case kVTParameterErr: return "-12700 参数错误"
        case kVTInvalidSessionErr: return "-12704 会话无效"
        default: return "\(st)"
        }
    }

    /// 超时包裹：op 超时返回 nil（用于 VT 会话类检测的兜底，防驱动异常态挂死）
    static func withTimeout<T: Sendable>(seconds: Double,
                                         _ op: @escaping @Sendable () -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { Optional(op()) }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let r = await group.next() ?? nil
            group.cancelAll()
            return r
        }
    }

    // MARK: 子进程（CUDA 冒烟）——带超时 kill，不阻塞调用线程

    struct ToolResult {
        var code: Int32
        var out: String
        var timedOut: Bool
        var elapsed: Double
    }

    static func runTool(_ path: String, args: [String], env: [String: String],
                        cwd: String? = nil, timeout: TimeInterval) -> ToolResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var e = ProcessInfo.processInfo.environment
        for (k, v) in env { e[k] = v }
        p.environment = e
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        var buf = Data()
        let lock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            lock.lock(); buf.append(d); lock.unlock()
        }
        let t0 = Date()
        do { try p.run() } catch {
            return ToolResult(code: -1, out: "\(error)", timedOut: false, elapsed: 0)
        }
        var timedOut = false
        let sev = DispatchSemaphore(value: 0)
        // 超时看门狗：到点 terminate（不 SIGKILL，给驱动一点收尾余地）
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if p.isRunning { timedOut = true; p.terminate() }
        }
        p.terminationHandler = { _ in sev.signal() }
        _ = sev.wait(timeout: .distantFuture)
        pipe.fileHandleForReading.readabilityHandler = nil
        let rest = pipe.fileHandleForReading.readDataToEndOfFile()
        lock.lock(); buf.append(rest); lock.unlock()
        return ToolResult(code: p.terminationStatus,
                          out: String(decoding: buf, as: UTF8.self),
                          timedOut: timedOut, elapsed: Date().timeIntervalSince(t0))
    }

    // MARK: 三张卡

    static func nativeVTCard() async -> CheckCard {
        var items = HealthCheckEngine.nativeVTTemplate()

        // 解码能力（5s 超时兜底）。VP9 特殊（2026-12-14 用户定案「直接判软解」）：
        //   · Intel 平台：macOS 不开放 VP9 硬件通路（真 Intel Mac 亦然，仅 AS 有），
        //     且 RequireHW 会话探针在此平台上会假绿（会话建得起、解码仍走软解）——
        //     不再探测，直接判软解 ⚪；
        //   · Apple Silicon：硬件 VP9 真实存在，RequireHW 会话探针有效，正常跑。
        let dec: [(String, String, CMVideoCodecType, CheckState?)] = [
            ("vt.h264.dec", "H.264 硬解", kCMVideoCodecType_H264, nil),
            ("vt.hevc.dec", "HEVC 硬解", kCMVideoCodecType_HEVC, nil),
            ("vt.vp9.dec", "VP9 硬解", kCMVideoCodecType_VP9, .notEnabled),   // Intel 判软解 / AS RequireHW 探针
            ("vt.prores.dec", "ProRes 硬解", kCMVideoCodecType_AppleProRes422, .notApplicable), // AS 专属
        ]
        for (id, _, codec, forced) in dec {
            let s = Date()
            let i = items.firstIndex { $0.id == id }!
            if id == "vt.vp9.dec" {
                #if arch(arm64)
                let r = await withTimeout(seconds: 5) { Self.vtDecodeRequireHWCheck(codec) }
                if let r, r.ok {
                    items[i].state = .pass
                    items[i].detail = "RequireHW 解码会话建立成功——Apple Silicon 硬件 VP9 通路可用"
                } else {
                    let statusText = r.map { "osstatus \(Self.osstatusText($0.status))" } ?? "检测超时（5s）"
                    items[i].state = .fail
                    items[i].detail = "强制硬件的 VP9 解码会话建立失败（\(statusText)）"
                }
                #else
                // Intel：直接判软解（2026-12-14 用户定案）。会话级探针在此平台
                // 无法区分真硬件（RequireHW 建得起但解码走软解），不作假证据。
                items[i].state = forced ?? .notEnabled
                items[i].detail = "软解。macOS 不为 Intel 平台开放 VP9 硬件解码通路"
                    + "（真 Intel Mac 亦然，仅 Apple Silicon 有硬件 VP9）——播放 VP9 视频由 CPU 软解，属预期，不是故障"
                #endif
                items[i].elapsed = Date().timeIntervalSince(s)
                continue
            }
            let ok = await withTimeout(seconds: 5) { Self.vtDecodeSupported(codec) }
            if let forced {
                items[i].state = ok == true ? .pass : forced
                items[i].detail = ok == true
                    ? "VTIsHardwareDecodeSupported = true"
                    : "VTIsHardwareDecodeSupported = false"
                    + (forced == .notApplicable ? " · Apple Silicon 专属，本机不适用" : "")
                    + (forced == .notEnabled ? " · UHD630 硬件本身支持 VP9，但 macOS 的 Intel 驱动不开放此通路（真 Intel Mac 亦然，仅 Apple Silicon 有）——保持未启用属预期，不会翻绿" : "")
            } else {
                items[i].state = ok == true ? .pass : .fail
                items[i].detail = ok == true ? "VTIsHardwareDecodeSupported = true"
                    : (ok == nil ? "检测超时（5s）" : "VTIsHardwareDecodeSupported = false")
            }
            items[i].elapsed = Date().timeIntervalSince(s)
        }

        // 强制硬件编码
        let enc: [(String, String, CMVideoCodecType)] = [
            ("vt.h264.enc", "H.264 硬编", kCMVideoCodecType_H264),
            ("vt.hevc.enc", "HEVC 硬编", kCMVideoCodecType_HEVC),
        ]
        for (id, _, codec) in enc {
            let s = Date()
            let r = await withTimeout(seconds: 5) { Self.vtEncodeCheck(codec) }
            let i = items.firstIndex { $0.id == id }!
            if let r {
                if r.ok && r.usingHW {
                    items[i].state = .pass
                    items[i].detail = "会话建立 · UsingHardwareAcceleratedVideoEncoder = true"
                } else if r.ok {
                    items[i].state = .fail
                    items[i].detail = "会话能建立但未走硬件（usingHW = false）——检查驱动/固件"
                } else {
                    items[i].state = .fail
                    items[i].detail = "会话建立失败 · osstatus \(Self.osstatusText(r.status))"
                }
            } else {
                items[i].state = .fail
                items[i].detail = "检测超时（5s）"
            }
            items[i].elapsed = Date().timeIntervalSince(s)
        }

        return CheckCard(id: "nativevt", title: "NativeVT · 核显 VideoToolbox",
                         subtitle: "系统默认选路 · 能力探测 + 强制硬件编码会话",
                         items: items, deviceInfo: Self.intelMetalDevice(), ranAt: Date())
    }

    static func nvdecCard() async -> CheckCard {
        var items = HealthCheckEngine.nvdecTemplate()
        var deviceInfo: String?
        let cardTitle = "NVENC / NVDEC · N 卡编解码"
        let cardSub = "子进程探针 · 注册 + 真实往返 · 测试流程文档口径"

        // GPU 前提：NVMTL over 设备在位（2026-12-11 实测真名：
        // "…(NVMTL over NVIDIA GeForce …(NVK TU104-A))"，匹配子串用 "NVMTL over"）
        let gpu = await withTimeout(seconds: 5) { Self.nvidiaMetalDevice() }.flatMap { $0 }
        let gi = items.firstIndex { $0.id == "nvdec.gpu" }!
        guard let gpu else {
            items[gi].state = .notEnabled
            items[gi].detail = "未检测到 NVIDIA 独显设备——驱动未加载或未安装，本卡检测未启用"
            for i in items.indices where items[i].id != "nvdec.gpu" {
                items[i].state = .skipped
                items[i].detail = "GPU 前提未满足，未执行"
            }
            return CheckCard(id: "nvdec", title: cardTitle, subtitle: cardSub,
                             items: items, deviceInfo: nil, ranAt: Date())
        }
        items[gi].state = .pass
        deviceInfo = HealthChecks.nvidiaDisplayName(fallback: gpu.name)

        // 插件清单并入 GPU 前提 detail（不计分）
        do {
            let mac = "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS"
            let fm = FileManager.default
            let own = ["libnvdec_h264.dylib", "libnvdec_hevc.dylib", "libnvencvt.dylib"]
            let present = own.filter { fm.fileExists(atPath: mac + "/" + $0) }
            items[gi].detail = "\(HealthChecks.nvidiaDisplayName(fallback: gpu.name))\n驱动编解码组件在位：\(present.isEmpty ? "无" : present.joined(separator: " · "))"
        }

        // 子进程探针（--nvprobe → NVProbeMain.run）：注册/往返/会话探针一次跑完，
        // 注册动作进程级不可逆，隔离在子进程避免污染 app 全局编码器表
        let probe = await withTimeout(seconds: 100) { Self.nvProbeRun() }.flatMap { $0 }
        guard let p = probe else {
            for i in items.indices where i != gi {
                items[i].state = .fail
                items[i].detail = "检测超时或未响应——显卡驱动可能卡死，建议重启后重试"
            }
            return CheckCard(id: "nvdec", title: cardTitle, subtitle: cardSub,
                             items: items, deviceInfo: deviceInfo, ranAt: Date())
        }
        items[gi].detail += "\n驱动插件加载正常，NVIDIA 编码器已注册（\(p.nvencIDs.isEmpty ? "标准编解码组件" : p.nvencIDs.joined(separator: " · "))）"

        // NVENC 硬编 H.264 / HEVC（注册 + 噪声帧编码往返的 ENC 段）
        for (id, codec) in [("nvdec.h264.enc", "H264"), ("nvdec.hevc.enc", "HEVC")] {
            let i = items.firstIndex { $0.id == id }!
            guard let e = p.enc[codec] else {
                items[i].state = .fail
                items[i].detail = "未取得编码实测结果（编码器注册失败）"
                continue
            }
            if e["status"] == "pass" {
                items[i].state = .pass
                items[i].detail = "实测编码 1920×1080 测试帧 ×\(Int(e["frames"] ?? "0") ?? 0)，产出 \(e["bytes"] ?? "0") 字节——确认由 NVIDIA 独显硬件编码完成（非核显代劳）"
            } else {
                items[i].state = .fail
                items[i].detail = "编码实测未通过：\(e["reason"] ?? "帧数/大小不达标")"
            }
        }

        // H.264 / HEVC 硬解：NVENC 产出的真实码流 → 系统选路解码（全 N 卡链路）
        for (id, codec) in [("nvdec.h264.dec", "H264"), ("nvdec.hevc.dec", "HEVC")] {
            let i = items.firstIndex { $0.id == id }!
            let disp = codec == "H264" ? "H.264" : "HEVC"
            guard let d = p.dec[codec], d["status"] != nil else {
                items[i].state = .fail
                items[i].detail = "未取得解码实测结果（编码段失败，无码流可测）"
                continue
            }
            if d["status"] == "pass" {
                items[i].state = .pass
                items[i].detail = "实测解码 NVIDIA 硬件编码生成的真实 \(disp) 码流：送入 \(d["encoded"] ?? "?") 段、成功解出 \(d["decoded"] ?? "?") 帧，全程硬件解码"
            } else {
                items[i].state = .fail
                items[i].detail = "解码实测未通过：送入 \(d["encoded"] ?? "?") 段、解出 \(d["decoded"] ?? "?") 帧（硬件标志 \(d["usingHW"] ?? "?")）"
            }
        }

        // VP9 硬解：会话探针（2026-12-11 Turing 补齐后可用）
        do {
            let i = items.firstIndex { $0.id == "nvdec.vp9" }!
            let r = p.decProbe["VP9"] ?? "FAILED(未返回)"
            if r == "CREATED" {
                items[i].state = .pass
                items[i].detail = "已成功创建 NVIDIA 硬件 VP9 解码会话——网页和视频里的 VP9 内容可硬件解码"
            } else {
                items[i].state = .notEnabled
                items[i].detail = "未能创建 VP9 硬件解码会话——驱动未提供 VP9 解码器，播放 VP9 视频将由 CPU 软解"
            }
        }

        // 扩展格式：VP8 / MPEG2 / VC1（逐格式实测）
        do {
            let i = items.firstIndex { $0.id == "nvdec.extra" }!
            var ok: [String] = [], missing: [String] = []
            for codec in ["VP8", "MPEG2", "VC1"] {
                if p.decProbe[codec] == "CREATED" { ok.append(codec) } else { missing.append(codec) }
            }
            items[i].state = missing.isEmpty ? .pass : .notEnabled
            if missing.isEmpty {
                items[i].detail = "VP8 / MPEG2 / VC1 三种格式均可硬件解码"
            } else {
                items[i].detail = "可硬件解码：\(ok.isEmpty ? "无" : ok.joined(separator: " / "))\n"
                    + "驱动未提供：\(missing.joined(separator: " / "))——播放该类编码的视频会由 CPU 软解"
            }
        }

        do {
            let i = items.firstIndex { $0.id == "nvdec.av1" }!
            items[i].state = .notApplicable
            items[i].detail = "当前 NVK 编解码组件未提供 AV1 解码——不计入体检"
        }

        return CheckCard(id: "nvdec", title: cardTitle, subtitle: cardSub,
                         items: items, deviceInfo: deviceInfo, ranAt: Date())
    }

    // MARK: CUDA 四层

    /// CUDA 用户态根目录探测（2026-12-15 更新：CUDA 已从驱动剥离，独立组件
    /// Hackintosh-cuda-userland 装到 /Library/SkyOneCode/cuda-sm75，是体检唯一正式来源）：
    ///   ① /Library/SkyOneCode/cuda-sm75 —— userland 组件安装目录（正式）
    ///   ② /Library/SkyOneCode/hackintosh-cuda-sm75 —— 旧 llama 组件自带的遗留形态（兜底），
    ///      新 llama 包已不再自带 CUDA；须目录里确有探针工具才算数，避免拿残缺根误报
    /// 都没有 = nil（整卡显示未安装）。pytorch 包只带高层运行时（lib/），没有
    /// 测试工具与 kernels，不能作为此体检的用户态来源。
    static func cudaRootProbe() -> (root: URL, source: String)? {
        let fm = FileManager.default
        let userland = URL(fileURLWithPath: "/Library/SkyOneCode/cuda-sm75")
        if fm.fileExists(atPath: userland.appendingPathComponent("bin/vector_add").path) {
            return (userland, "Hackintosh-cuda-userland 组件")
        }
        let legacy = URL(fileURLWithPath: "/Library/SkyOneCode/hackintosh-cuda-sm75")
        if fm.fileExists(atPath: legacy.appendingPathComponent("bin/vector_add").path) {
            return (legacy, "Hackintosh-cuda-llama 组件（旧版自带）")
        }
        return nil
    }

    /// userland 安装目录的 VERSION 文件里抽版本（首行 "version: 1.0.0"），没有返回 nil
    static func cudaUserlandVersion(root: URL) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent("VERSION"),
                                     encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("version:") {
                let v = t.dropFirst("version:".count).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    /// 子进程环境（照 verify.sh / env.sh 抄，不自己发明）
    static func cudaEnv(root: URL) -> [String: String] {
        var env: [String: String] = [
            "DYLD_LIBRARY_PATH": root.appendingPathComponent("lib").path
                + ":" + root.appendingPathComponent("bin").path,
            "NVK_CUDA_ROOT": root.path,
            "GGML_CUDA_PDL": "0",            // sm_75 上 PDL 探测必报错，必须关
            "LLAMA_ARG_DEVICE": "CUDA0",     // 多后端注册时显式指定（env.sh 注释）
        ]
        // nvJitLink：env.sh 里写死 12.9.86；这里按目录里实际存在的版本取，容错版本升级
        let jitDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/GeekAudio/NVK-CUDA")
        if let subs = try? FileManager.default.contentsOfDirectory(at: jitDir, includingPropertiesForKeys: nil) {
            for sub in subs {
                let p = sub.appendingPathComponent("libnvJitLink.so.12")
                if FileManager.default.fileExists(atPath: p.path) {
                    env["NVK_CUDA_NVJITLINK"] = p.path
                    break
                }
            }
        }
        return env
    }

    static func cubinsAll(root: URL) -> [URL] {
        let kernels = root.appendingPathComponent("share/nvk-cuda/kernels")
        var out: [URL] = []
        if let en = FileManager.default.enumerator(at: kernels, includingPropertiesForKeys: nil) {
            for case let u as URL in en where u.pathExtension == "cubin" { out.append(u) }
        }
        return out
    }

    static func cudaCard() async -> CheckCard {
        var items = HealthCheckEngine.cudaTemplate()
        var deviceInfo: String?

        // CUDA 用户态探测（2026-12-15 用户定：检测到安装了才检测；没装直接提示未安装）
        guard let cuda = cudaRootProbe() else {
            let i = items.firstIndex { $0.id == "cuda.l1" }!
            items[i].state = .notEnabled
            items[i].detail = "未安装 CUDA——从驱动页「组件」编组安装 Hackintosh-cuda-userland 后重试"
            for j in items.indices where items[j].id != "cuda.l1" {
                items[j].state = .skipped
                items[j].detail = "上层未通过，未执行"
            }
            return CheckCard(id: "cuda", title: "CUDA · NVK 计算栈",
                             subtitle: "四层短路检测 · CUDA 用户态",
                             items: items, deviceInfo: nil, ranAt: Date())
        }
        let cudaRoot = cuda.root
        let verNote = cudaUserlandVersion(root: cudaRoot).map { "· userland \($0)" } ?? ""

        // L1 环境对账
        do {
            let s = Date()
            let i = items.firstIndex { $0.id == "cuda.l1" }!
            defer { items[i].elapsed = Date().timeIntervalSince(s) }
            let fm = FileManager.default
            let need = ["env.sh", "bin/vector_add", "bin/cublaslt_matmul", "bin/gemm_ex",
                        "bin/cublas_gemm_batched_ex"]
            let missing = need.filter { !fm.fileExists(atPath: cudaRoot.appendingPathComponent($0).path) }
            if !missing.isEmpty {
                items[i].state = .fail
                items[i].detail = "安装不完整，缺：\(missing.joined(separator: "、"))"
            } else {
                // cubin 点名 + SHA256SUMS 对账（包根，有就对账，没有按存在性通过——方案 §6）
                let cubins = cubinsAll(root: cudaRoot)
                let sums = cudaRoot.appendingPathComponent("SHA256SUMS")
                if fm.fileExists(atPath: sums.path) {
                    let r = runTool("/usr/bin/shasum", args: ["-a", "256", "-c", "SHA256SUMS"],
                                    env: [:], cwd: cudaRoot.path, timeout: 180)
                    let lines = r.out.split(separator: "\n")
                    let ok = lines.filter { $0.hasSuffix(": OK") }.count
                    if r.timedOut {
                        items[i].state = .fail
                        items[i].detail = "完整性校验超时，请重新体检"
                    } else if r.code == 0 {
                        items[i].state = .pass
                        items[i].detail = "\(cubins.count) 个计算内核文件全部校验通过（\(ok)/\(lines.count)）\(verNote) · 用户态来源：\(cuda.source)"
                    } else {
                        items[i].state = .fail
                        items[i].detail = "完整性校验未通过（\(ok)/\(lines.count)）· 有文件缺失或损坏，建议重装组件包（用户态来源：\(cuda.source)）"
                    }
                } else {
                    items[i].state = .pass
                    items[i].detail = "\(cubins.count) 个计算内核文件齐备（本版本未附带校验清单，按文件存在性确认）\(verNote) · 用户态来源：\(cuda.source)"
                }
            }
        }

        // L1 失败/未装 → 整卡短路
        if let l1 = items.first(where: { $0.id == "cuda.l1" }), l1.state != .pass {
            for i in items.indices where items[i].id != "cuda.l1" {
                items[i].state = .skipped
                items[i].detail = "上层未通过，未执行"
            }
            return CheckCard(id: "cuda", title: "CUDA · NVK 计算栈",
                             subtitle: "四层短路检测 · CUDA 用户态",
                             items: items, deviceInfo: nil, ranAt: Date())
        }

        // L2 设备探针：vector_add --probe（真实回读设备身份）
        do {
            let s = Date()
            let i = items.firstIndex { $0.id == "cuda.l2" }!
            defer { items[i].elapsed = Date().timeIntervalSince(s) }
            let r = runTool(cudaRoot.appendingPathComponent("bin/vector_add").path,
                            args: ["--probe"], env: cudaEnv(root: cudaRoot), timeout: 30)
            let lines = r.out.split(separator: "\n").map(String.init)
            let gpuLine = lines.first { $0.hasPrefix("GPU: ") }
            let memLine = lines.first { $0.contains("Device-local memory:") }
            let ccLine = lines.first { $0.contains("Compute capability:") }
            if r.timedOut {
                items[i].state = .fail
                items[i].detail = "设备检测超时（30s）——显卡驱动可能卡死，建议重启后重试"
            } else if r.code == 0, let gpuLine, let ccLine {
                items[i].state = .pass
                // 用户摘要：只取设备身份关键信息（内核态日志不给用户看）
                let gpu = HealthChecks.nvidiaDisplayName(
                    fallback: String(gpuLine.dropFirst("GPU: ".count)))
                // "Device-local memory: 8448 MiB; maximum threads per block: 1024" → 只留显存数
                let mem = memLine.map { l -> String in
                    let v = l.split(separator: ":", maxSplits: 1).last?
                        .split(separator: ";").first?
                        .trimmingCharacters(in: .whitespaces) ?? ""
                    return v.isEmpty ? "—" : v
                } ?? "—"
                let cc = ccLine.split(separator: ":", maxSplits: 1).last
                    .map { $0.trimmingCharacters(in: .whitespaces) } ?? "—"
                items[i].detail = "在显卡上实际运行向量加法计算，正常完成\n设备：\(gpu)\n独立显存 \(mem) · 算力 \(cc)"
                deviceInfo = "\(gpu) · 独立显存 \(mem)"
            } else {
                items[i].state = .fail
                items[i].detail = "探针退出码 \(r.code)\n" + lines.suffix(6).joined(separator: "\n")
            }
        }

        // L2 失败 → 短路
        if let l2 = items.first(where: { $0.id == "cuda.l2" }), l2.state != .pass {
            for i in items.indices where ["cuda.l3", "cuda.l4"].contains(items[i].id) {
                items[i].state = .skipped
                items[i].detail = "上层未通过，未执行"
            }
            return CheckCard(id: "cuda", title: "CUDA · NVK 计算栈",
                             subtitle: "四层短路检测 · CUDA 用户态",
                             items: items, deviceInfo: deviceInfo, ranAt: Date())
        }

        // L3 库冒烟：四个工具各计 PASS（照 verify.sh 口径）
        do {
            let s = Date()
            let i = items.firstIndex { $0.id == "cuda.l3" }!
            defer { items[i].elapsed = Date().timeIntervalSince(s) }
            // vector_add 按 verify.sh 口径要带 kernel cubin 参数。
            // 判定口径照 verify.sh：数 PASS / 看 FAIL，**不看退出码**——gemm_ex 全 PASS
            // 也退出码 1（2026-12-11 实测），verify.sh 的管道正是把它吃掉的。
            let vadd = cubinsAll(root: cudaRoot).first { $0.lastPathComponent.contains("vector_add") }
            var parts: [String] = []
            var passed = 0
            let total = 4
            if let vadd {
                let r = runTool(cudaRoot.appendingPathComponent("bin/vector_add").path,
                                args: [vadd.path], env: cudaEnv(root: cudaRoot), cwd: "/tmp", timeout: 60)
                let n = r.out.split(separator: "\n").filter { $0.contains("PASS") }.count
                let f = r.out.split(separator: "\n").filter { $0.contains("FAIL") }.count
                let ok = !r.timedOut && n > 0 && f == 0
                if ok { passed += 1 }
                parts.append("vector_add: \(r.timedOut ? "超时" : "\(n) PASS\(f > 0 ? " · \(f) FAIL" : "")\(ok ? "" : "（退出码 \(r.code)）")")")
            } else {
                parts.append("vector_add: 未找到 kernel cubin，跳过")
            }
            for t in ["cublaslt_matmul", "gemm_ex", "cublas_gemm_batched_ex"] {
                let r = runTool(cudaRoot.appendingPathComponent("bin/\(t)").path,
                                args: [], env: cudaEnv(root: cudaRoot), cwd: "/tmp", timeout: 60)
                let n = r.out.split(separator: "\n").filter { $0.contains("PASS") }.count
                let f = r.out.split(separator: "\n").filter { $0.contains("FAIL") }.count
                let ok = !r.timedOut && n > 0 && f == 0
                if ok { passed += 1 }
                parts.append("\(t): \(r.timedOut ? "超时" : "\(n) PASS\(f > 0 ? " · \(f) FAIL" : "")\(ok ? "" : "（退出码 \(r.code)）")")")
            }
            let cubinNote = ""
            _ = cubinNote
            items[i].state = passed == total ? .pass : .fail
            items[i].detail = "冒烟通过 \(passed)/\(total)\n" + parts.joined(separator: "\n")
        }

        // L4 驱动状态：NVRM 版本 + rmmsgctl GET（复用 NvidiaUpdate 口径）
        do {
            let s = Date()
            let i = items.firstIndex { $0.id == "cuda.l4" }!
            defer { items[i].elapsed = Date().timeIntervalSince(s) }
            var lines: [String] = []
            var l4Failed = false
            // CUDA 用户态独立发版后，内核驱动仍是它的运行依赖（NVK 用户态要靠
            // NullMoth 驱动把计算派给 N 卡）——本层只核对依赖驱动装没装、有无异常
            let ver = NvidiaUpdate.installedVersion()
            lines.append("依赖驱动 NVRM 版本：\(ver ?? "未检出（驱动未装或版本文件缺失）")")
            let rm = "/Library/NullMoth/rmmsgctl"
            if FileManager.default.fileExists(atPath: rm) {
                let r = runTool(rm, args: ["GET"], env: [:], timeout: 5)
                // 输出形如 RmMsg = "..."：空串 = 无异常记录
                let msg = r.out.split(separator: "\n")
                    .first { $0.contains("RmMsg") }
                    .map { $0.replacingOccurrences(of: "RmMsg", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " =")) }
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) } ?? ""
                if r.timedOut {
                    l4Failed = true
                    lines.append("rmmsgctl GET 超时（5s）")
                } else if msg.isEmpty {
                    lines.append("RM 状态：无异常记录（rmmsgctl GET 为空）")
                } else {
                    lines.append("RM 记录：\(msg)")
                }
            } else {
                lines.append("rmmsgctl 不存在（/Library/NullMoth/rmmsgctl）——该项不判失败")
            }
            items[i].state = l4Failed ? .fail : ((ver != nil) ? .pass : .notEnabled)
            items[i].detail = lines.joined(separator: "\n")
        }

        return CheckCard(id: "cuda", title: "CUDA · NVK 计算栈",
                         subtitle: "四层短路检测 · CUDA 用户态",
                         items: items, deviceInfo: deviceInfo, ranAt: Date())
    }

    // MARK: 无线生态（Wi-Fi / 蓝牙 / AWDL）

    /// Intel Wi-Fi PCI 设备 ID → 型号（覆盖 AX 系列 / Wi-Fi 7 / 老 AC 系列）。
    /// 只做「系统报的 ID → 型号名」的解析：ID 来自系统 ioreg，解析不到就退回系统 Card Type 原文。
    static let wifiModelTable: [String: String] = [
        "2723": "Intel Wi-Fi 6 AX200",
        "a0f0": "Intel Wi-Fi 6 AX201", "02f0": "Intel Wi-Fi 6 AX201",
        "06f0": "Intel Wi-Fi 6 AX201", "34f0": "Intel Wi-Fi 6 AX201",
        "3df0": "Intel Wi-Fi 6 AX201", "4df0": "Intel Wi-Fi 6 AX201",
        "43f0": "Intel Wi-Fi 6 AX201",
        "9df0": "Intel Wireless-AC 9560", "a370": "Intel Wireless-AC 9260",
        "2725": "Intel Wi-Fi 6E AX210",
        "51f0": "Intel Wi-Fi 6E AX211", "51f1": "Intel Wi-Fi 6E AX211",
        "54f0": "Intel Wi-Fi 6E AX211", "54f1": "Intel Wi-Fi 6E AX211",
        "7a70": "Intel Wi-Fi 6E AX211", "7af0": "Intel Wi-Fi 6E AX211",
        "7f70": "Intel Wi-Fi 6E AX211", "7e40": "Intel Wi-Fi 6E AX211",
        "2726": "Intel Wi-Fi 6E AX411/AX221",
        "272b": "Intel Wi-Fi 7 AX230/BE200",
        "2727": "Intel Wi-Fi 7 AX231", "a840": "Intel Wi-Fi 7 AX231",
        "24fd": "Intel Wireless-AC 8265", "24f3": "Intel Wireless-AC 8260",
        "095a": "Intel Wireless-AC 7265",
    ]

    /// 从 ioreg 的 PCI 网络控制器（class 028000）compatible 里取设备 ID 并解析型号。
    /// compatible 形如 "pci8086,84","pci8086,2723","pciclass,028000"——
    /// 首个是子系统 ID，紧挨 pciclass 前的那个才是设备 ID。
    static func wifiModelName() -> (model: String?, pciID: String?) {
        let r = runTool("/usr/sbin/ioreg", args: ["-b", "-r", "-c", "IOPCIDevice", "-l"], env: [:], timeout: 25)
        guard !r.timedOut,
              let range = r.out.range(of: #"pci8086,([0-9a-fA-F]{2,6})"\s*,\s*"pciclass,028000"#,
                                      options: .regularExpression)
        else { return (nil, nil) }
        let token = String(r.out[range])
        // 注意：不能再用裸 hex 正则取 ID——会先命中 "pci8086" 里的 8086。
        // 直接剥掉 "pci8086," 前缀取后面的十六进制段。
        let after = token.dropFirst("pci8086,".count)
        let id = String(after.prefix { $0.isHexDigit }).lowercased()
        guard !id.isEmpty else { return (nil, nil) }
        let padded = id.count < 4 ? String(repeating: "0", count: 4 - id.count) + id : id
        return (wifiModelTable[padded] ?? wifiModelTable[id], "8086:\(padded)")
    }

    /// 设备名一律取系统显示原文（system_profiler Card Type / Metal 真名 / 探针回读），不写死型号。
    static func wirelessCard() async -> CheckCard {
        var items = HealthCheckEngine.wirelessTemplate()
        var deviceInfo: String?

        // 一次拿齐系统信息（全部用户域，各带超时兜底）
        let kexts = NvidiaUpdate.kextList
        let air = runTool("/usr/sbin/system_profiler", args: ["SPAirPortDataType"], env: [:], timeout: 25)
        let airOut = air.timedOut ? "" : air.out
        let bt = runTool("/usr/sbin/system_profiler", args: ["SPBluetoothDataType"], env: [:], timeout: 25)
        let btOut = bt.timedOut ? "" : bt.out
        let ifcfg = runTool("/sbin/ifconfig", args: ["-l"], env: [:], timeout: 5)
        let lines = { (s: String) -> [String] in s.split(separator: "\n").map(String.init) }

        // Wi-Fi 驱动在位：AirportItlwm / itlwm 已加载（版本取 kext 实际加载值）
        let di = items.firstIndex { $0.id == "wf.driver" }!
        let itlwmLine = lines(kexts).first { $0.contains("com.zxystd.AirportItlwm") || $0.contains("com.zxystd.itlwm") }
        guard let itlwmLine else {
            items[di].state = .notEnabled
            items[di].detail = "未检测到 AirportItlwm/itlwm 已加载——到「网卡驱动」页安装驱动包后重启"
            for i in items.indices where items[i].id != "wf.driver" {
                items[i].state = .skipped
                items[i].detail = "Wi-Fi 驱动未在位，未执行"
            }
            return CheckCard(id: "wireless", title: "无线生态 · Wi-Fi / 蓝牙 / AWDL",
                             subtitle: "驱动在位 · 链路 · 隔空投送与连续互通前提",
                             items: items, deviceInfo: nil, ranAt: Date())
        }
        let kextVer = itlwmLine.range(of: #"\((\d+(\.\d+)+)\)"#, options: .regularExpression)
            .map { String(itlwmLine[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "()")) } ?? "?"
        let kextName = itlwmLine.contains("AirportItlwm") ? "AirportItlwm" : "itlwm"
        let fwLine = lines(airOut).first { $0.contains("Firmware Version:") }?
            .replacingOccurrences(of: "Firmware Version:", with: "").trimmingCharacters(in: .whitespaces)
        items[di].state = .pass
        items[di].detail = "\(kextName) \(kextVer) 已加载\n\(fwLine ?? "固件版本未检出")"
        // 网卡型号：系统 Card Type 只报 PCI ID（看不出型号），读 PCI 设备 ID 查表解析；
        // 表里没有的 ID 退回系统 Card Type 原文，换卡/升级驱动后自动跟着变。
        let sysCard = lines(airOut).first { $0.contains("Card Type:") }?
            .replacingOccurrences(of: "Card Type:", with: "").trimmingCharacters(in: .whitespaces)
        let resolved = wifiModelName()
        deviceInfo = resolved.model ?? sysCard
        items[di].detail += "\n系统标识：\(sysCard ?? "-")" + (resolved.pciID.map { " · PCI \($0)" } ?? "")

        // Wi-Fi 链路（信息行，不计分）：状态 / PHY / 信道 / 速率
        do {
            let i = items.firstIndex { $0.id == "wf.link" }!
            var parts: [String] = []
            if let st = lines(airOut).first(where: { $0.contains("Status:") }) {
                parts.append(st.trimmingCharacters(in: .whitespaces))
            }
            if let cur = airOut.range(of: "Current Network Information:") {
                let block = String(airOut[cur.upperBound...])
                for key in ["PHY Mode:", "Channel:", "Transmit Rate:"] {
                    if let line = lines(block).first(where: { $0.contains(key) }) {
                        parts.append(line.trimmingCharacters(in: .whitespaces))
                    }
                }
            }
            items[i].state = .info
            items[i].detail = parts.isEmpty ? "无 Wi-Fi 状态信息（超时或接口缺失）" : parts.joined(separator: " · ")
        }

        // 蓝牙固件加载：IntelBluetoothFirmware 已加载 + 控制器 On
        do {
            let i = items.firstIndex { $0.id == "bt.fw" }!
            let ibtLoaded = kexts.contains("com.zxystd.IntelBluetoothFirmware")
            let btOn = btOut.contains("State: On")
            let btFw = lines(btOut).first { $0.contains("Firmware Version:") }?
                .replacingOccurrences(of: "Firmware Version:", with: "").trimmingCharacters(in: .whitespaces)
            if !ibtLoaded {
                items[i].state = .notEnabled
                items[i].detail = "IntelBluetoothFirmware 未加载——到「网卡驱动」页安装驱动包"
            } else if btOn {
                items[i].state = .pass
                items[i].detail = "IntelBluetoothFirmware 已加载 · 蓝牙 On" + (btFw.map { " · \($0)" } ?? "")
            } else {
                items[i].state = .fail
                items[i].detail = "固件 kext 已加载但蓝牙未开启——检查系统蓝牙开关"
            }
        }

        // AWDL 接口：Apple 无线直连链路，隔空投送/接力的传输层
        let awdlUp = !ifcfg.timedOut && ifcfg.out.split(separator: " ").contains("awdl0")
        do {
            let i = items.firstIndex { $0.id == "wf.awdl" }!
            items[i].state = awdlUp ? .pass : .notEnabled
            items[i].detail = awdlUp
                ? "awdl0 接口在位（Apple 无线直连链路）"
                : "awdl0 不存在——本机驱动版本不含 AWDL 或未生效\n到「网卡驱动」页升级 AirportItlwm 驱动包（新版含 Airdrop），重启生效"
        }

        // 隔空投送：双前提 = 系统报 AirDrop: Supported + awdl0 在位
        do {
            let i = items.firstIndex { $0.id == "wf.airdrop" }!
            let supported = airOut.contains("AirDrop: Supported")
            if awdlUp && supported {
                items[i].state = .pass
                items[i].detail = "AirDrop: Supported · awdl0 up\nAWDL 传输 + BLE 发现双前提齐备，可向附近 Apple 设备投送"
            } else {
                items[i].state = .notEnabled
                items[i].detail = "AirDrop: \(supported ? "Supported" : "未报支持") · awdl0 \(awdlUp ? "up" : "缺失")\n缺 AWDL → 到「网卡驱动」页升级 AirportItlwm 驱动包，重启生效"
            }
        }

        // 接力/连续互通前提：AWDL + 蓝牙 On + sharingd（真接力还需对端设备在场，无法自动验证）
        do {
            let i = items.firstIndex { $0.id == "handoff.preq" }!
            let sharing = runTool("/usr/bin/pgrep", args: ["-x", "sharingd"], env: [:], timeout: 5)
            let sharingUp = !sharing.timedOut && sharing.code == 0
            let conds = [("AWDL", awdlUp), ("蓝牙 On", btOut.contains("State: On")), ("sharingd", sharingUp)]
            if conds.allSatisfy({ $0.1 }) {
                items[i].state = .pass
                items[i].detail = "AWDL + 蓝牙 On + sharingd 三前提齐备\n真·接力还需另一台登录同 iCloud 的设备在场（自动化无法验证）"
            } else {
                let missing = conds.filter { !$0.1 }.map { $0.0 }.joined(separator: "、")
                items[i].state = .notEnabled
                items[i].detail = "缺：\(missing)\n接力/通用剪贴板/蜂窝通话等连续互通功能依赖 AWDL 与蓝牙低功耗广播"
            }
        }

        return CheckCard(id: "wireless", title: "无线生态 · Wi-Fi / 蓝牙 / AWDL",
                         subtitle: "驱动在位 · 链路 · 隔空投送与连续互通前提",
                         items: items, deviceInfo: deviceInfo, ranAt: Date())
    }

    // MARK: 报告导出（纯文本，方便贴群求助）

    static func reportText(cards: [CheckCard], ranAt: Date?) -> String {
        var s = "Sky CC 体检报告\n"
        s += "时间：\(ranAt.map { Self.fmt.string(from: $0) } ?? "-")\n"
        s += "主机：\(Host.current().localizedName ?? ProcessInfo.processInfo.hostName)  ·  \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        s += String(repeating: "─", count: 46) + "\n"
        for c in cards {
            s += "\n【\(c.title)】 \(c.aggregate.badgeText)\n"
            if let d = c.deviceInfo { s += "设备：\(d)\n" }
            for it in c.items where it.state != .skipped {
                s += "  \(it.state.badgeText) \(it.name)"
                if let e = it.elapsed { s += String(format: "（%.2fs）", e) }
                s += "\n"
                if !it.detail.isEmpty {
                    for l in it.detail.split(separator: "\n") { s += "      \(l)\n" }
                }
            }
        }
        s += "\n（全部检测用户域零提权 · v1 能力/会话级）\n"
        return s
    }

    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}

// MARK: - 展示语义（方案 §4 定死）

extension CheckState {
    var badgeText: String {
        switch self {
        case .pass: return "✅ 通过"
        case .fail: return "❌ 失败"
        case .notEnabled: return "⚪ 未启用"
        case .notApplicable: return "➖ 不适用"
        case .running: return "⏳ 检测中"
        case .pending: return "· 待检"
        case .info: return "· 信息"
        case .skipped: return "– 跳过"
        }
    }
}
