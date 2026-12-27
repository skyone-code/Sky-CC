//
//  SystemIdentity.swift
//  Sky CC —— 设备身份信息（原「概览」页拆出的公共组件）
//
//  3.0.3.7 合并（用户要求「概览和性能两页合成一页，去掉概览」）：
//   · 概览页 6 个 KPI 有 5 个与性能页重复（CPU 使用率/温度、内存、GPU 使用率/温度），
//     全部随页删除 —— 性能页的对应卡片更详细。
//   · hero 条精简成 MonitorHeroBar，挪到性能页顶部。
//   · 设备 / 本机 / 系统与启动参数三张身份卡挪到「设置」页顶部
//     （全部信息页在侧栏是隐藏的，放那里没人看得见）。
//
//  3.0.4.5（2026-11-14 用户要求）：恢复「概览」页 —— 身份卡 + 存储/电池/风扇
//  集中到 OverviewView；MonitorHeroBar 返回概览页顶部。
//  同日追加：设备 / 本机两张身份卡留在概览页；「系统与启动参数」抽成独立的
//  BootArgsCard，迁去「设置」页最下方（用户要求）。
//

import SwiftUI
import AppKit

// MARK: - 真实机型显示名（hero 条 / 机器卡 / 设置页版本卡共用）

/// 平台家族。识别依据是「ACPI 通道能力 + CPU/独显硬件签名」，不读 SMBIOS 的
/// `hw.model`（黑果上被 OpenCore 仿冒），也不拿 `0x0740` 项目号当唯一 ID：
/// QC71 的 GK7CPCS/GK5CQ7Z 和 X15 LAPKC71F 都会读出 0x08，两平台撞号。
enum DevicePlatform: Equatable {
    case lapqc71x          // Intel NUC 9 Extreme Laptop Kit（LAPQC71A/B/C/D）
    case nucX15KC          // Intel NUC X15 King County（LAPKC71F/E、LAPKC51E，NVIDIA）
    case nucX15Arc         // Intel NUC X15 Alder County（LAPAC71G/H，Arc，无 NVIDIA）
    case nucX15Unknown     // 确认走 INOU0000 但 CPU/独显组合未匹配
    case unknown
}

struct DeviceIdentity {
    let platform: DevicePlatform
    let modelCode: String?
    let transport: ECTransport   // kext 实例的 SkyCCTransport（INOU / WMI / ?）

    var isNucX15: Bool {
        switch platform {
        case .nucX15KC, .nucX15Arc, .nucX15Unknown: return true
        default: return false
        }
    }

    /// 名称与 Intel ARK 的 "Intel® NUC ... Laptop Kit - <SKU>" 对齐。
    var displayName: String {
        switch platform {
        case .lapqc71x:
            let base = "Intel® NUC 9 Extreme Laptop Kit"
            return "\(base) - \(modelCode ?? "LAPQC71x")"
        case .nucX15KC, .nucX15Arc:
            let base = "Intel® NUC X15 Laptop Kit"
            return modelCode.map { "\(base) - \($0)" } ?? base
        case .nucX15Unknown:
            return "Intel® NUC X15 Laptop Kit"
        case .unknown:
            return ""
        }
    }
}

enum RealModel {
    /// 真实机型优先：
    ///   · `SkyCCTransport == "INOU"` → NUC X15（INOU0000 + ECRR/ECRW）；
    ///   · `WMI` / 旧 `TongfangFanDriver` → 先按 CPU+独显排除 X15，再按 QC71。
    /// 检测不到 EC 平台（没装 kext、其他机器）再回退到 SMBIOS 市场名。
    /// @MainActor：BackendService.string 等取值助手是 MainActor 隔离的，
    /// 调用点全部在视图层（hero 条 / 机器卡 / 设置页版本卡），跟着隔离即可。
    @MainActor
    static func identity(overview: [String: Any]) -> DeviceIdentity {
        let transport = FanControl.ecTransport()
        let cpu = BackendService.string(BackendService.dict(overview, "cpu"), "brand") ?? ""
        let gpus = BackendService.array(overview, "gpus") as? [[String: Any]] ?? []

        // 1) X15 的主判据：kext 走 INOU0000（即便同时存在 WMI，也优先选中 INOU）。
        if transport == .inou {
            if let v = NucX15Variant.match(cpu: cpu, gpus: gpus) {
                return DeviceIdentity(platform: v.platform, modelCode: v.rawValue, transport: transport)
            }
            let c = cpu.lowercased()
            if c.contains("11800h") || c.contains("11400h") {
                return DeviceIdentity(platform: .nucX15KC, modelCode: "LAPKC71x", transport: transport)
            }
            if c.contains("12700h") {
                return DeviceIdentity(platform: .nucX15Arc, modelCode: "LAPAC71x", transport: transport)
            }
            return DeviceIdentity(platform: .nucX15Unknown, modelCode: nil, transport: transport)
        }

        // 2) WMI 通道：如果 CPU+独显明确是 X15 也认 X15（防止 INOU 实例缺失时误判 QC71），
        //    否则按现有 QC71 逻辑识别 A/B/C/D。
        if transport == .wmi {
            if let v = NucX15Variant.match(cpu: cpu, gpus: gpus) {
                return DeviceIdentity(platform: v.platform, modelCode: v.rawValue, transport: transport)
            }
            let dgpu = gpus.first { ($0["bus"] as? String ?? "") == "PCIe" } ?? [:]
            let name = dgpu["name"] as? String ?? ""
            let detail = dgpu["detail"] as? [String: Any] ?? [:]
            let devID = detail["Device ID"] as? String ?? ""
            let code = Lapqc71Variant.letter(dgpuName: name, dgpuDeviceID: devID)
                .map { "LAPQC71\($0)" } ?? "LAPQC71x"
            return DeviceIdentity(platform: .lapqc71x, modelCode: code, transport: transport)
        }

        // 3) 兼容没有 SkyCCTransport 属性的旧 kext（kextLoaded 为真但没有 INOU）。
        if FanControl.kextLoaded() {
            let dgpu = gpus.first { ($0["bus"] as? String ?? "") == "PCIe" } ?? [:]
            let name = dgpu["name"] as? String ?? ""
            let detail = dgpu["detail"] as? [String: Any] ?? [:]
            let devID = detail["Device ID"] as? String ?? ""
            let code = Lapqc71Variant.letter(dgpuName: name, dgpuDeviceID: devID)
                .map { "LAPQC71\($0)" } ?? "LAPQC71x"
            return DeviceIdentity(platform: .lapqc71x, modelCode: code, transport: transport)
        }

        return DeviceIdentity(platform: .unknown, modelCode: nil, transport: transport)
    }

    @MainActor
    static func displayName(overview: [String: Any]) -> String {
        let id = identity(overview: overview)
        if id.platform != .unknown { return id.displayName }
        let model = BackendService.string(overview, "model") ?? "未知机型"
        return MacModelInfo.marketingName(model) ?? model
    }
}

// MARK: - NUC X15 子型号识别

/// NUC X15 没有统一 CPU：King County（LAPKC71E/F、LAPKC51E）与 Alder County
/// （LAPAC71G/H）的 EC 能力也不同，所以用「CPU 型号 + 独显」判定 SKU：
///   LAPKC71F = i7-11800H + RTX 3070 Laptop（10DE:24DD / 249D）
///   LAPKC71E = i7-11800H + RTX 3060 Laptop（10DE:2520 / 2560）
///   LAPKC51E = i5-11400H + RTX 3060 Laptop（同上）
///   LAPAC71H = i7-12700H + Arc A730M（8086:5691，无 NVIDIA）
///   LAPAC71G = i7-12700H + Arc A550M（8086:5692，无 NVIDIA）
/// CPU 用 `machdep.cpu.brand_string`，显卡用 IORegistry 的 name/device-id；
/// 两者都不受 OpenCore SMBIOS 仿冒影响。GPU 卡名优先，device-id 兜底。
private enum NucX15Variant: String {
    case lapkc71f = "LAPKC71F"
    case lapkc71e = "LAPKC71E"
    case lapkc51e = "LAPKC51E"
    case lapac71h = "LAPAC71H"
    case lapac71g = "LAPAC71G"

    var platform: DevicePlatform {
        switch self {
        case .lapkc71f, .lapkc71e, .lapkc51e: return .nucX15KC
        case .lapac71h, .lapac71g: return .nucX15Arc
        }
    }

    static func match(cpu: String, gpus: [[String: Any]]) -> NucX15Variant? {
        let c = cpu.lowercased()
        let is11800H = c.contains("11800h")
        let is11400H = c.contains("11400h")
        let is12700H = c.contains("12700h")
        guard is11800H || is11400H || is12700H else { return nil }

        for g in gpus {
            let name = (g["name"] as? String ?? "").lowercased()
            let detail = g["detail"] as? [String: Any] ?? [:]
            let id = (detail["Device ID"] as? String ?? "").lowercased()
            let vendor = (g["vendor"] as? String ?? "").lowercased()

            let isNvidia = vendor.contains("nvidia")
                || ["0x24dd", "0x249d", "0x2520", "0x2560"].contains(id)
            if isNvidia {
                let is3070 = name.contains("3070") || id == "0x24dd" || id == "0x249d"
                let is3060 = name.contains("3060") || id == "0x2520" || id == "0x2560"
                if is11800H && is3070 { return .lapkc71f }
                if is11800H && is3060 { return .lapkc71e }
                if is11400H && is3060 { return .lapkc51e }
            }

            let isIntel = vendor.contains("intel") || ["0x5691", "0x5692"].contains(id)
            if isIntel && is12700H {
                if name.contains("a730m") || id == "0x5691" { return .lapac71h }
                if name.contains("a550m") || id == "0x5692" { return .lapac71g }
            }
        }
        return nil
    }
}

// MARK: - LAPQC71x 子型号识别（2026-11-18 用户要求）

/// Intel NUC 9 Extreme Laptop Kit 家族只有 LAPQC71A/B/C/D 四个型号（Intel ARK，
/// 无 E）。四个型号 CPU 全部相同（i7-9750H + HM370 + UHD 630，黑果 SMBIOS 又是
/// 仿冒的，都拿不到），**唯一出厂差异是独显**：
///   LAPQC71A = GeForce GTX 1660 Ti            （TU116, device-id 0x2182）
///   LAPQC71B = RTX 2070 with Max-Q            （TU106, device-id 0x1F11）
///   LAPQC71C = RTX 2060                       （TU106, device-id 0x1F51）
///   LAPQC71D = RTX 2070 Super with Max-Q      （TU104, device-id 0x1E34）
/// 判定顺序：卡名匹配优先（装好 NVIDIA 驱动后 IOKit model 是完整卡名），
/// device-id 兜底（驱动没装上、name 是 unknown 时仍能认出）；
/// 两样都对不上（纯核显 / 独显被卸载 / 换了非出厂卡）返回 nil → 显示 LAPQC71x。
private enum Lapqc71Variant {
    static func letter(dgpuName: String, dgpuDeviceID: String) -> String? {
        let n = dgpuName.lowercased()
        let id = dgpuDeviceID.lowercased()
        // 注意顺序：必须先比 "2070 super" 再比 "2070"，否则 D 会被当成 B
        if n.contains("2070 super") || id == "0x1e34" { return "D" }
        if n.contains("2070")        || id == "0x1f11" { return "B" }
        if n.contains("2060")        || id == "0x1f51" { return "C" }
        if n.contains("1660")        || id == "0x2182" { return "A" }
        return nil
    }
}

// MARK: - 性能页顶部的 hero 条（原概览页 hero 的精简版）

struct MonitorHeroBar: View {
    @Environment(MonitorStore.self) var store

    var body: some View {
        // 2026-12-18：hero 条始终单行（用户要求最窄宽度也不折成两行）。
        // 图标去掉底板、直接用原图放大；统计块压缩为紧凑 4 格；名称列可弹性收缩，
        // 保证最小窗口宽度下仍保持一行。
        HStack(alignment: .center, spacing: 11) {
            heroIcon
            nameColumn
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            statsRow
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
    }

    private var heroIcon: some View {
        Group {
            if let computer = NSImage(named: NSImage.Name("NSComputer")) {
                Image(nsImage: computer)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 68, height: 54)
            } else {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(SkyCCMTheme.accent)
                    .frame(width: 68, height: 54)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(machineName)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            HStack(spacing: 5) {
                heroChip(macOSFull, color: Theme.blue)
                heroChip(modelID, color: Theme.dim)
                heroChip(store.connected ? "后台服务在线" : "后台服务离线",
                         color: store.connected ? Theme.green : Theme.red,
                         filled: !store.connected)
            }
        }
    }

    private func heroChip(_ text: String, color: Color, filled: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(filled ? Color.white : color)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if filled {
                    Capsule().fill(color.skyHueGradient(startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    Capsule().fill(color.opacity(0.14))
                }
            }
            .overlay(Capsule().strokeBorder(filled ? Color.white.opacity(0.26) : color.opacity(0.30), lineWidth: 0.8))
    }

    private var statsRow: some View {
        HStack(spacing: 6) {
            heroStat("运行时间", compactUptime(BackendService.double(store.overview, "uptime") ?? 0), "clock")
            heroStat("进程", "\(BackendService.int(store.overview, "process_count") ?? 0)", "list.bullet")
            heroStat("热压", thermalText, "thermometer.medium")
            heroStat("电源", powerModeText, "bolt")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func heroStat(_ label: String, _ value: String, _ icon: String) -> some View {
        let tint: Color = {
            switch icon {
            case "clock": return Theme.blue
            case "list.bullet": return Theme.cyan
            case "thermometer.medium": return thermalText == "正常" ? Theme.green : Theme.amber
            case "bolt": return Theme.amber
            default: return Theme.dim2
            }
        }()
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label).font(.system(size: 9))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minWidth: 60, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7))
    }

    // MARK: 取值（与原概览页同源）

    private var machineName: String {
        RealModel.displayName(overview: store.overview)
    }

    private var modelID: String {
        BackendService.string(store.overview, "model") ?? "—"
    }

    /// macOS 市场名 + 版本号（"macOS Tahoe 26.7.1"）
    private var macOSFull: String {
        let os = BackendService.dict(store.overview, "os")
        let ver = BackendService.string(os, "version") ?? "—"
        let major = Int(ver.split(separator: ".").first ?? "") ?? 0
        let name = macOSNames[major].map { "macOS \($0)" } ?? "macOS"
        return "\(name) \(ver)"
    }

    private let macOSNames = [
        26: "Tahoe", 15: "Sequoia", 14: "Sonoma",
        13: "Ventura", 12: "Monterey", 11: "Big Sur",
    ]

    private var thermalText: String {
        switch BackendService.string(store.overview, "thermal_state") ?? "" {
        case "nominal": return "正常"
        case "fair": return "偏高"
        case "serious": return "严重"
        case "critical": return "临界"
        default: return "—"
        }
    }

    private var powerModeText: String {
        BackendService.bool(store.overview, "low_power_mode") == true ? "低电量模式" : "常规"
    }

    private func compactUptime(_ s: Double) -> String {
        let d = Int(s) / 86400, h = (Int(s) % 86400) / 3600, m = (Int(s) % 3600) / 60
        if d > 0 { return "\(d)天\(h)小时" }
        if h > 0 { return "\(h)小时\(m)分" }
        return "\(m)分钟"
    }
}

// MARK: - 设备身份两卡（概览页顶部）

struct SystemIdentitySection: View {
    @Environment(MonitorStore.self) var store

    /// system_profiler 一次性探测（序列号 / 内存条），nil = 还没读到
    @State private var serial: String?
    @State private var dimms: [[String: String]] = []

    /// 硬件在运行期不会变：整个进程只探测一次，切页/切回页面复用结果，
    /// 不再每次出现都拉起 system_profiler（SPHardwareDataType + SPMemoryDataType）。
    private static var probeDone = false
    private static var cachedSerial: String?
    private static var cachedDimms: [[String: String]] = []

    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            // 设备 / 系统双列身份卡：扁平 5 行，每行图标 + 标签 + 右对齐数值。
            GridRow(alignment: .top) {
                deviceCard.gridEqual()
                systemCard.gridEqual()
            }
        }
        .task { await probe() }
    }

    private var deviceCard: some View {
        Card(title: "设备") {
            VStack(spacing: 0) {
                SkyInfoRow(icon: "cpu", tint: Theme.blue,
                           label: "处理器", value: cpuBrandClean, sub: coreNote)
                SkyCardDivider()
                SkyInfoRow(icon: "display", tint: Theme.amber,
                           label: "图形", value: gpuShort, sub: gpuSub)
                SkyCardDivider()
                SkyInfoRow(icon: "memorychip", tint: Theme.purple,
                           label: "内存", value: memLine, sub: dimmSub)
                SkyCardDivider()
                SkyInfoRow(icon: "internaldrive.fill", tint: Theme.blue,
                           label: "启动卷", value: diskText, sub: diskSub)
                SkyCardDivider()
                SkyInfoRow(icon: "display", tint: Theme.cyan,
                           label: "显示器", value: displayText, sub: displaySub)
            }
        }
    }

    private var systemCard: some View {
        let os = BackendService.dict(store.overview, "os")
        let build = BackendService.string(os, "build") ?? "—"
        let osrel = BackendService.string(os, "osrelease")
        let uptime = BackendService.double(store.overview, "uptime") ?? 0
        let status = thermalText
        return Card(title: "系统") {
            VStack(spacing: 0) {
                SkyInfoRow(icon: "apple.logo", tint: Theme.blue,
                           label: "系统版本", value: macOSFull,
                           sub: osrel.map { "Darwin \($0)" })
                SkyCardDivider()
                SkyInfoRow(icon: "hammer.fill", tint: Theme.purple,
                           label: "构建版本", value: build,
                           sub: macOSFull)
                SkyCardDivider()
                SkyInfoRow(icon: "number", tint: Theme.cyan,
                           label: "序列号", value: serial ?? "读取中…",
                           sub: "设备 \(modelID)")
                SkyCardDivider()
                SkyInfoRow(icon: "clock.fill", tint: Theme.green,
                           label: "启动时间", value: compactUptime(uptime),
                           sub: bootDateText(uptime))
                SkyCardDivider()
                SkyInfoRow(icon: "checkmark.circle.fill",
                           tint: status == "正常" ? Theme.green : Theme.amber,
                           label: "系统状态", value: status,
                           sub: "热压 \(thermalText) · 电源 \(powerModeText)",
                           valueColor: status == "正常" ? Theme.green : Theme.amber)
            }
        }
    }

    private var thermalText: String {
        switch BackendService.string(store.overview, "thermal_state") ?? "" {
        case "nominal": return "正常"
        case "fair": return "偏高"
        case "serious": return "严重"
        case "critical": return "临界"
        default: return "—"
        }
    }

    private var powerModeText: String {
        BackendService.bool(store.overview, "low_power_mode") == true ? "低电量模式" : "常规"
    }

    private func bootDateText(_ uptime: Double) -> String {
        guard uptime > 0 else { return "" }
        let d = Date().addingTimeInterval(-uptime)
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return "自 \(f.string(from: d))"
    }

    /// 概览身份卡里用的短型号：UHD 630 / RTX 2070 Super Max-Q
    private var gpuShort: String {
        let raw = gpuNames
        guard raw != "—" else { return raw }
        return raw.components(separatedBy: " + ").map { part -> String in
            var t = part.trimmingCharacters(in: .whitespaces)
            for drop in ["NVIDIA ", "Intel ", "GeForce ", "AMD ", "Radeon Graphics "] {
                t = t.replacingOccurrences(of: drop, with: "")
            }
            t = t.replacingOccurrences(of: " with ", with: " ")
            t = t.replacingOccurrences(of: "Max-Q Design", with: "Max-Q")
            t = t.replacingOccurrences(of: "Graphics ", with: "")
            let known: [String: String] = [
                "UHD 630": "UHD 630",
                "Iris Plus 655": "Iris Plus 655",
            ]
            if let hit = known[t] { return hit }
            return t
        }.joined(separator: " + ")
    }

    // MARK: 取值

    private var machineName: String {
        RealModel.displayName(overview: store.overview)
    }

    private var modelID: String {
        BackendService.string(store.overview, "model") ?? "—"
    }

    private var macOSFull: String {
        let os = BackendService.dict(store.overview, "os")
        let ver = BackendService.string(os, "version") ?? "—"
        let major = Int(ver.split(separator: ".").first ?? "") ?? 0
        let name = macOSNames[major].map { "macOS \($0)" } ?? "macOS"
        return "\(name) \(ver)"
    }

    private let macOSNames = [
        26: "Tahoe", 15: "Sequoia", 14: "Sonoma",
        13: "Ventura", 12: "Monterey", 11: "Big Sur",
    ]

    private var cpuBrandClean: String {
        let raw = BackendService.string(store.cpu, "brand") ?? "—"
        return raw
            .replacingOccurrences(of: "Intel(R) Core(TM)", with: "Intel Core")
            .replacingOccurrences(of: " CPU", with: "")
            .replacingOccurrences(of: "@", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private var coreNote: String {
        let p = BackendService.int(store.cpu, "physical") ?? 0
        let l = BackendService.int(store.cpu, "logical") ?? 0
        return p > 0 ? "\(p) 核 / \(l) 线程" : "—"
    }

    /// 内存总量（优先内存条实测值，退回 sysctl）
    private var memLine: String {
        if !dimms.isEmpty {
            let totalGB = dimms.reduce(0.0) { acc, d in
                let n = Double((d["size"] ?? "").replacingOccurrences(of: " GB", with: "")) ?? 0
                return acc + n
            }
            var parts = ["\(fmtCount(totalGB)) GB"]
            if let sp = Set(dimms.compactMap { $0["speed"] }).first { parts.append(sp) }
            if let t = Set(dimms.compactMap { $0["type"] }).first { parts.append(t) }
            return parts.joined(separator: " ")
        }
        let total = BackendService.double(store.memory, "total") ?? 0
        let used = BackendService.double(store.memory, "used") ?? 0
        guard total > 0 else { return "—" }
        return "\(fmtCount(used / 1e9)) / \(fmtCount(total / 1e9)) GB"
    }

    private var dimmSub: String? {
        guard !dimms.isEmpty else { return nil }
        let used = BackendService.double(store.memory, "used") ?? 0
        return "\(dimms.count) 条 · 已用 \(fmtCount(used / 1e9)) GB"
    }

    private var gpuNames: String {
        let names = store.gpus.compactMap { BackendService.string($0, "name") }
        return names.isEmpty ? "—" : names.joined(separator: " + ")
    }

    private var gpuSub: String? {
        let vrams = store.gpus.compactMap { g -> String? in
            guard let detail = BackendService.dict(g, "detail") else { return nil }
            return detail["VRAM (Total)"] as? String
        }
        return vrams.isEmpty ? nil : vrams.joined(separator: " + ")
    }

    private var rootDisk: [String: Any]? {
        store.disks.first { (BackendService.string($0, "mount") ?? "") == "/" } ?? store.disks.first
    }

    private var diskText: String {
        guard let d = rootDisk else { return "—" }
        let mount = BackendService.string(d, "mount") ?? "磁盘"
        return "\(mount) (\(fmtCount((BackendService.double(d, "total") ?? 0) / 1e9)) GB)"
    }

    private var diskSub: String? {
        guard let d = rootDisk else { return nil }
        let used = BackendService.double(d, "used") ?? 0
        let pct = BackendService.int(d, "percent") ?? 0
        return "已用 \(fmtCount(used / 1e9)) GB · \(pct)%"
    }

    private var displayText: String {
        guard NSScreen.main != nil else { return "—" }
        let inches = hypot(CGDisplayScreenSize(CGMainDisplayID()).width,
                           CGDisplayScreenSize(CGMainDisplayID()).height) / 25.4
        return "内建显示器 (\(fmtInches(inches))\")"
    }

    private var displaySub: String? {
        guard let screen = NSScreen.main else { return nil }
        let scale = screen.backingScaleFactor
        let w = Int((screen.frame.width * scale).rounded())
        let h = Int((screen.frame.height * scale).rounded())
        var s = "\(w)x\(h)"
        let refresh = CGDisplayCopyDisplayMode(CGMainDisplayID())?.refreshRate ?? 0
        if refresh > 0 { s += ", \(Int(refresh.rounded()))Hz" }
        return s
    }

    // MARK: - 一次性探测（序列号 / 内存条）

    private func probe() async {
        if Self.probeDone {
            serial = Self.cachedSerial
            dimms = Self.cachedDimms
            return
        }
#if SKYCC_UI_PREVIEW
        switch UIPreview.variant {
        case .qc71:
            serial = "C02QC71PREVIEW"
            dimms = [
                ["size": "8 GB", "speed": "2667 MHz", "type": "DDR4", "slot": "BANK 0/ChannelA-DIMM0"],
                ["size": "8 GB", "speed": "2667 MHz", "type": "DDR4", "slot": "BANK 2/ChannelB-DIMM0"],
            ]
        case .x15KC:
            serial = "C02KC71PREVIEW"
            dimms = [
                ["size": "16 GB", "speed": "3200 MHz", "type": "DDR4", "slot": "BANK 0/ChannelA-DIMM0"],
                ["size": "16 GB", "speed": "3200 MHz", "type": "DDR4", "slot": "BANK 2/ChannelB-DIMM0"],
            ]
        case .x15Arc:
            serial = "C02AC71PREVIEW"
            dimms = [
                ["size": "8 GB", "speed": "3200 MHz", "type": "DDR4", "slot": "BANK 0/ChannelA-DIMM0"],
                ["size": "8 GB", "speed": "3200 MHz", "type": "DDR4", "slot": "BANK 2/ChannelB-DIMM0"],
            ]
        }
        return
#else
        let info = await Task.detached(priority: .utility) { () -> [String: Any] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPHardwareDataType", "SPMemoryDataType", "-json"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return [:] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }.value

        if let hw = info["SPHardwareDataType"] as? [[String: Any]], let first = hw.first,
           let s = first["serial_number"] as? String {
            serial = s
        }
        if let mem = info["SPMemoryDataType"] as? [[String: Any]] {
            var items: [[String: String]] = []
            for entry in mem {
                guard let sub = entry["_items"] as? [[String: Any]] else { continue }
                for d in sub {
                    items.append([
                        "size": (d["dimm_size"] as? String) ?? "",
                        "speed": (d["dimm_speed"] as? String) ?? "",
                        "type": (d["dimm_type"] as? String) ?? "",
                        "slot": (d["_name"] as? String) ?? "",
                    ])
                }
            }
            dimms = items
        }
        Self.cachedSerial = serial
        Self.cachedDimms = dimms
        Self.probeDone = true
#endif
    }

    // MARK: 小工具

    private func compactUptime(_ s: Double) -> String {
        let d = Int(s) / 86400, h = (Int(s) % 86400) / 3600, m = (Int(s) % 3600) / 60
        if d > 0 { return "\(d)天\(h)小时" }
        if h > 0 { return "\(h)小时\(m)分" }
        return "\(m)分钟"
    }

    private func fmtCount(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    private func fmtInches(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}

// MARK: - 系统与启动参数（原身份区第三卡，2026-11-14 用户要求迁去「设置」页底部）

struct BootArgsCard: View {
    @Environment(MonitorStore.self) var store

    var body: some View {
        Card(title: "系统与启动参数", icon: "terminal.fill", tint: Theme.cyan,
             contentPadding: 12) {
            let os = BackendService.dict(store.overview, "os")
            VStack(alignment: .leading, spacing: 12) {
                let fields: [(String, String, String, Color)] = [
                    ("系统", "\(BackendService.string(os, "name") ?? "macOS") \(BackendService.string(os, "version") ?? "")", "desktopcomputer", Theme.blue),
                    ("构建版本", BackendService.string(os, "build") ?? "—", "hammer.fill", Theme.purple),
                    ("架构", BackendService.string(BackendService.dict(store.overview, "cpu"), "arch") ?? "—", "cpu", Theme.cyan),
                    ("低电量模式", BackendService.bool(store.overview, "low_power_mode") == true ? "已开启" : "关闭", "battery.75percent", Theme.green),
                ]
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                          alignment: .leading, spacing: 8) {
                    ForEach(Array(fields.enumerated()), id: \.offset) { _, f in
                        HStack(spacing: 9) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(f.3.opacity(0.16))
                                Image(systemName: f.2)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(f.3)
                            }
                            .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.0).font(.system(size: 10)).foregroundStyle(Theme.dim2)
                                Text(f.1).font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.txt).lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                        .skyMSInnerPanel(radius: Tile.radius)
                    }
                }
            }
        }
    }
}

/// 机型 → 市场名 / 生产年份（mini 表，覆盖常见 Mac；查不到返回 nil，
/// 界面回退到 hw.model 原始标识符 / 「—」）。
/// 黑果机器的 hw.model 是 EFI 里仿冒的 Mac 标识，按它展示即可。
enum MacModelInfo {
    static let table: [String: (name: String, year: String)] = [
        // Apple Silicon 时代
        "MacBookPro18,1": ("MacBook Pro 16 英寸", "2021"),
        "MacBookPro18,2": ("MacBook Pro 16 英寸", "2021"),
        "MacBookPro18,3": ("MacBook Pro 14 英寸", "2021"),
        "MacBookPro18,4": ("MacBook Pro 14 英寸", "2021"),
        "MacBookPro17,1": ("MacBook Pro 13 英寸", "2020"),
        "MacBookAir10,1": ("MacBook Air 13 英寸", "2020"),
        // Intel 时代
        "MacBookPro16,4": ("MacBook Pro 16 英寸", "2019"),
        "MacBookPro16,1": ("MacBook Pro 16 英寸", "2019"),
        "MacBookPro16,2": ("MacBook Pro 13 英寸", "2020"),
        "MacBookPro16,3": ("MacBook Pro 13 英寸", "2020"),
        "MacBookPro15,4": ("MacBook Pro 13 英寸", "2019"),
        "MacBookPro15,1": ("MacBook Pro 15 英寸", "2018"),
        "MacBookPro15,2": ("MacBook Pro 15 英寸", "2018"),
        "MacBookPro15,3": ("MacBook Pro 15 英寸", "2018"),
        "MacBookPro14,3": ("MacBook Pro 13 英寸", "2017"),
        "MacBookPro14,2": ("MacBook Pro 13 英寸", "2017"),
        "MacBookPro14,1": ("MacBook Pro 13 英寸", "2017"),
        "MacBookPro13,3": ("MacBook Pro 15 英寸", "2016"),
        "MacBookPro13,2": ("MacBook Pro 15 英寸", "2016"),
        "MacBookPro13,1": ("MacBook Pro 13 英寸", "2016"),
        "MacBookAir9,1":  ("MacBook Air 13 英寸", "2020"),
        "MacBookAir8,2":  ("MacBook Air 13 英寸", "2019"),
        "MacBookAir8,1":  ("MacBook Air 13 英寸", "2018"),
        "MacBookAir7,2":  ("MacBook Air 13 英寸", "2015"),
        "MacBookAir7,1":  ("MacBook Air 11 英寸", "2015"),
        "iMac20,1":       ("iMac 27 英寸", "2020"),
        "iMac20,2":       ("iMac 27 英寸", "2020"),
        "iMac19,1":       ("iMac 27 英寸", "2019"),
        "iMac19,2":       ("iMac 21.5 英寸", "2019"),
        "iMac18,3":       ("iMac 27 英寸", "2017"),
        "iMac18,2":       ("iMac 21.5 英寸", "2017"),
        "iMac18,1":       ("iMac 27 英寸", "2017"),
        "iMacPro1,1":     ("iMac Pro", "2017"),
        "Macmini8,1":     ("Mac mini", "2018"),
        "Macmini7,1":     ("Mac mini", "2014"),
    ]
    static func marketingName(_ model: String) -> String? { table[model]?.name }
}

// MARK: - 平台能力 / X15 机型分流

/// 供 UI 做机型门控的轻量判断：
///   · X15 Arc（LAPAC）：没有 NVIDIA 独显，NVIDIA 驱动/设置/显卡路由/CUDA 组件隐藏；
///   · X15 KC（LAPKC）：NVIDIA 驱动通用，保留 NVIDIA 功能；CUDA 组件目前只适配 20 系，
///     30 系按只读置灰展示；
///   · QC71（LAPQC71x）：原有逻辑不变。
enum PlatformSupport {
    static var isX15: Bool { FanControl.ecTransport() == .inou }
    static var isX15NvidiaKC: Bool { isX15 && X15EC.isNvidiaKC }
    static var isX15Arc: Bool { isX15 && !X15EC.isNvidiaKC }

    /// 当前机型的 NVIDIA 独显名称（取自本机 PCI 枚举，不写死型号）。
    static var nvidiaGPUName: String? {
#if SKYCC_UI_PREVIEW
        return UIPreview.nvidiaGPUName
#else
        for g in NativeSystem.gpuInfo() {
            let vendor = (g["vendor"] as? String) ?? ""
            let detail = (g["detail"] as? [String: String]) ?? [:]
            let isNvidia = vendor.contains("NVIDIA")
                || (detail["Vendor"] ?? "").contains("NVIDIA")
                || vendor.lowercased().contains("10de")
            if isNvidia {
                let name = (g["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return name }
            }
        }
        return nil
#endif
    }

    /// 设备树里是否有 NVIDIA 显卡（按 PCI vendor-id / class-code，绝不按 model / 名称）。
    static var hasNvidiaGPU: Bool {
#if SKYCC_UI_PREVIEW
        return UIPreview.nvidiaGPUName != nil
#else
        return NativeSystem.hasNvidiaHardware()
#endif
    }

    /// X15 KC 的 RTX 30 系列（3060 / 3070）。当前 CUDA sm75 组件只适配 20 系。
    static var isNvidia30Series: Bool {
#if SKYCC_UI_PREVIEW
        return UIPreview.isNvidia30Series
#else
        let name = (nvidiaGPUName ?? "").lowercased()
        if name.contains("rtx 30") || name.contains("3070") || name.contains("3060") {
            return true
        }
        for g in NativeSystem.gpuInfo() {
            let detail = (g["detail"] as? [String: String]) ?? [:]
            let id = (detail["Device ID"] ?? "").lowercased()
            if ["0x24dd", "0x249d", "0x2520", "0x2560"].contains(id) { return true }
        }
        return false
#endif
    }
}

// MARK: - NVIDIA 功能门控（体检 / NVIDIA 设置 / 驱动组件）

/// NVIDIA 功能可用状态：
///   · ready：设备树有 N 卡，且已装自家驱动组件 3.4.8 及以上版本；
///   · driverUnsupported：设备树有 N 卡，但驱动未装、不是自家组件或低于 3.4.8；
///   · noHardware：设备树里根本没有 NVIDIA 显示设备。
enum NvidiaGateState: Equatable {
    case ready
    case driverUnsupported(installed: String?)
    case noHardware

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var isNoHardware: Bool {
        if case .noHardware = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .ready: return ""
        case .driverUnsupported: return "需要 NVIDIA 驱动 \(NvidiaGate.minimumDriverVersion) 或以上版本"
        case .noHardware: return "未在设备树里找到Nvidia显卡"
        }
    }

    var detail: String? {
        switch self {
        case .ready:
            return nil
        case .driverUnsupported(let installed):
            if let installed, !installed.isEmpty {
                return "当前驱动 \(installed)，请前往驱动组件安装 \(NvidiaGate.minimumDriverVersion) 或以上版本后重启。"
            }
            return "未检测到 Sky CC 驱动组件里的 NVIDIA 驱动，请前往驱动组件安装 \(NvidiaGate.minimumDriverVersion) 或以上版本后重启。"
        case .noHardware:
            return nil
        }
    }

    var statusText: String {
        switch self {
        case .ready: return ""
        case .driverUnsupported(let installed):
            return installed == nil ? "未安装驱动" : "驱动版本不足"
        case .noHardware: return "未找到 NVIDIA 显卡"
        }
    }

    var canOpenDrivers: Bool {
        if case .driverUnsupported = self { return true }
        return false
    }
}

enum NvidiaGate {
    static let minimumDriverVersion = "3.4.8"

    static func state() -> NvidiaGateState {
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive {
            guard UIPreview.nvidiaGPUName != nil else { return .noHardware }
            let v = UIPreview.nvidiaDriverVersion
            if let v, NvidiaUpdate.isVersionAtLeast(v, minimum: minimumDriverVersion) {
                return .ready
            }
            return .driverUnsupported(installed: v)
        }
#endif
        guard PlatformSupport.hasNvidiaGPU else { return .noHardware }
        let v = NvidiaUpdate.installedVersion()
        if let v, NvidiaUpdate.isVersionAtLeast(v, minimum: minimumDriverVersion) {
            return .ready
        }
        return .driverUnsupported(installed: v)
    }
}
