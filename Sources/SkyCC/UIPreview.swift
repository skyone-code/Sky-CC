import Foundation
import SwiftUI

/// 纯界面预览变体：QC71 / X15 KC（LAPKC71F，RTX 3070）/ X15 Arc（LAPAC71H）。
/// 只在 `-DSKYCC_UI_PREVIEW` 编译的预览包里生效；正式包所有预览分支都被编译剔除。
enum UIPreviewVariant: String {
    case qc71
    case x15KC
    case x15Arc

    var isX15: Bool { self != .qc71 }
    var displayTag: String {
        switch self {
        case .qc71: return "QC71"
        case .x15KC: return "X15 KC"
        case .x15Arc: return "X15 Arc"
        }
    }
}

enum UIPreview {
#if SKYCC_UI_PREVIEW
    static let isActive = true
    static let variant: UIPreviewVariant = {
        if let env = ProcessInfo.processInfo.environment["SKYCC_PREVIEW_VARIANT"],
           let v = parse(env) { return v }
        let bid = (Bundle.main.bundleIdentifier ?? "").lowercased()
        if bid.contains("qc71") { return .qc71 }
        if bid.contains("arc") { return .x15Arc }
        if bid.contains("kc") { return .x15KC }
        return .qc71
    }()

    private static func parse(_ s: String) -> UIPreviewVariant? {
        switch s.lowercased() {
        case "qc71", "qc": return .qc71
        case "kc", "kc71", "x15kc", "x15-kc": return .x15KC
        case "arc", "apac", "x15arc", "x15-arc": return .x15Arc
        default: return nil
        }
    }

    static var transport: ECTransport { variant.isX15 ? .inou : .wmi }
    static var nvidiaGPUName: String? {
        switch variant {
        case .qc71: return "NVIDIA GeForce RTX 2070 Super with Max-Q Design"
        case .x15KC: return "NVIDIA GeForce RTX 3070 Laptop GPU"
        case .x15Arc: return nil
        }
    }
    static var nvidiaDriverVersion: String? {
        switch variant {
        case .qc71, .x15KC: return "3.4.8"
        case .x15Arc: return nil
        }
    }
    static var isNvidia30Series: Bool { variant == .x15KC }
    static var isNvidiaKC: Bool { variant == .x15KC }

    static var initialPageRaw: String {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--page"), i + 1 < args.count { return args[i + 1] }
        return "overview"
    }
#else
    static let isActive = false
    static let variant: UIPreviewVariant = .qc71
    static var transport: ECTransport { .unknown }
    static var nvidiaGPUName: String? { nil }
    static var nvidiaDriverVersion: String? { nil }
    static var isNvidia30Series: Bool { false }
    static var isNvidiaKC: Bool { false }
    static var initialPageRaw: String { "overview" }
#endif
}

#if SKYCC_UI_PREVIEW
@MainActor
final class UIPreviewStore {
    static let shared = UIPreviewStore()

    var variant: UIPreviewVariant { UIPreview.variant }

    // 设备控制
    var thermal = 2          // 1 性能 / 2 标准或平衡 / 3 安静或节能
    var powerLevel = 2       // 1 性能 / 2 平衡 / 3 节能
    var benchmark = false
    var fanMode = "normal"
    var fanLevel = 3
    var charge = 80
    var apPresent = true
    var winLock = false
    var fnLock = false
    var passiveCoolingDisabled = false
    var acAutoBoot = false
    var numPadLock = false
    // 设备开关（只改内存，不碰 IOKit / CoreAudio）
    var awdlLiveOff = false
    var awdlBootOff = false
    var audioOn = false

    // 灯光
    var rgbOn = true
    var rgbEffect = "rainbow"
    var rgbSpeed = 5.0
    var rgbBright = 72.0
    var rgbDirection = 1.0
    var lightbarMode = "cycle"
    var lightbarHex = "4C8DFF"
    var lightbarBreathing = true
    var x15Kbd: [String: Any] = [
        "available": true, "enabled": true, "brightness": 3,
        "rainbow": true, "hex": "4C8DFF",
    ]

    // 触控板锁（只改内存，不碰 HID）
    var trackpadLocked = false

    // 显卡路由
    var gpuInjected = false
    var gpuInclude: [String] = ["com.apple.FinalCut"]

    private var model: VariantModel {
        switch variant {
        case .qc71:
            return VariantModel(
                cpuBrand: "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz",
                physical: 6, logical: 12,
                gpus: [
                    ["name": "NVIDIA GeForce RTX 2070 Super with Max-Q Design",
                     "vendor": "NVIDIA", "bus": "PCIe",
                     "detail": ["Device ID": "0x1e34", "VRAM (Total)": "8 GB"]],
                    ["name": "Intel UHD Graphics 630",
                     "vendor": "Intel", "bus": "Built-In", "detail": ["Device ID": "0x3e9b"]],
                ],
                memoryGB: 16, diskGB: 1024)
        case .x15KC:
            return VariantModel(
                cpuBrand: "11th Gen Intel(R) Core(TM) i7-11800H @ 2.30GHz",
                physical: 8, logical: 16,
                gpus: [
                    ["name": "NVIDIA GeForce RTX 3070 Laptop GPU",
                     "vendor": "NVIDIA", "bus": "PCIe",
                     "detail": ["Device ID": "0x24dd", "VRAM (Total)": "8 GB"]],
                    ["name": "Intel UHD Graphics",
                     "vendor": "Intel", "bus": "Built-In", "detail": ["Device ID": "0x9a60"]],
                ],
                memoryGB: 32, diskGB: 1024)
        case .x15Arc:
            return VariantModel(
                cpuBrand: "12th Gen Intel(R) Core(TM) i7-12700H @ 2.30GHz",
                physical: 14, logical: 20,
                gpus: [
                    ["name": "Intel Arc A730M Graphics",
                     "vendor": "Intel", "bus": "PCIe",
                     "detail": ["Device ID": "0x5691", "VRAM (Total)": "6 GB"]],
                    ["name": "Intel Iris Xe Graphics",
                     "vendor": "Intel", "bus": "Built-In", "detail": ["Device ID": "0x46a6"]],
                ],
                memoryGB: 16, diskGB: 1024)
        }
    }

    struct VariantModel {
        let cpuBrand: String
        let physical: Int
        let logical: Int
        let gpus: [[String: Any]]
        let memoryGB: Int
        let diskGB: Int
    }

    // MARK: - 状态组装

    private var misc: [String: Any] {
        ["win_lock": winLock, "osd": false, "passive_cooling_disabled": passiveCoolingDisabled,
         "fn_lock": fnLock, "ac_auto_boot": acAutoBoot, "num_pad_lock": numPadLock,
         "ap_present": apPresent, "touchpad_toggle_disabled": false]
    }

    private var live: [String: Any] {
        let gpuTemp = variant == .x15Arc ? 0 : (variant == .x15KC ? 46 : 44)
        return [
            "rpm_cpu": 2460, "rpm_gpu": 2320,
            "temp_cpu": 53, "temp_gpu": gpuTemp, "temp_gpu_edge": gpuTemp == 0 ? 0 : gpuTemp + 2,
            "fan1_pwm": 118, "fan2_pwm": 112,
        ]
    }

    private var fanCtrl: Int {
        if benchmark { return 0x40 }
        return thermal == 1 ? 0x10 : 0x00
    }

    func fanStatus() -> [String: Any] {
        var out: [String: Any] = [
            "fan_ctrl": fanCtrl,
            "ctrl_1": 0x21,
            "_read_ok": true,
            "manual": fanMode == "custom",
            "benchmark": benchmark,
            "fan_abnormal": false,
            "actual": fanMode == "normal" ? "normal" : fanMode,
            "actual_level": fanLevel,
            "profile": 0,
            "thermal_level": benchmark ? 0 : thermal,
            "power_level": benchmark ? 0 : powerLevel,
            "charge": charge,
            "charge_reached": false,
            "misc": misc,
            "mode": fanMode == "normal" ? (benchmark ? "BOOST" : "AUTO") : fanMode.uppercased(),
            "live": live,
            "ap_present": apPresent,
            "fresh": true,
            "read_only": false,
        ]
        if variant.isX15 {
            let p = X15EC.profile(level: powerLevel) ?? X15EC.balanced
            let fp = X15EC.profile(level: thermal) ?? X15EC.balanced
            out["modeindex"] = benchmark ? 0 : p.modeIndex
            out["x15_profile"] = p.name
            out["x15_fan_profile"] = fp.name
            out["x15_gpu_power"] = variant == .x15KC ? p.gpuPowerWatts : NSNull()
            out["x15_cpu_pl1"] = p.pl1
            out["x15_cpu_pl2"] = p.pl2
            out["x15_variant"] = variant == .x15KC ? "kc" : "arc"
            out["x15_gpu"] = variant == .x15KC ? "3070" : "arc"
            out["x15_write_supported"] = true
            out["x15_lightbar"] = variant == .x15KC
            out["x15_legacy_keyboard"] = variant == .x15Arc
            out["x15_fan_table_active"] = false
            out["x15_preview"] = true
            out["platform"] = "nuc-x15"
            if variant == .x15KC {
                out["x15_gpu_tgp"] = p.gpuPowerWatts
                out["x15_gpu_ctgp"] = p.gpuCtgp
                out["x15_gpu_db"] = p.gpuDbWatt
                out["x15_dstate"] = p.dState
            }
        } else {
            out["modeindex"] = benchmark ? 0 : ((powerLevel << 4) | thermal)
            out["platform"] = "lapqc71d"
            out["x15_variant"] = NSNull()
        }
        return out
    }

    private func snapshot() -> [String: Any] {
        let m = model
        let memoryBytes = Double(m.memoryGB) * 1_073_741_824
        let diskBytes = Double(m.diskGB) * 1_000_000_000
        let usedDisk = diskBytes * 0.42
        let gpus: [[String: Any]] = m.gpus.enumerated().map { idx, g in
            var g2 = g
            let isNvidia = ((g["vendor"] as? String) ?? "").lowercased().contains("nvidia")
            g2["usage"] = isNvidia ? 4.0 : 7.0
            g2["temp"] = isNvidia ? 45.0 : 48.0
            g2["enc_pct"] = 0.0
            g2["dec_pct"] = 0.0
            g2["vram_used"] = idx == 0 ? 1_600_000_000.0 : 0.0
            g2["sensors"] = isNvidia ? [
                "core_mhz": 1110, "mem_mhz": 7001, "pstate": 1,
                "power_limit_w": 100, "power_avg_w": 9.5, "power_instant_w": 8.0,
                "pcie_gen": 3, "pcie_width": 16, "pcie_max_gen": 3, "pcie_max_width": 16,
                "vram_used_bytes": 1_600_000_000, "vram_size_bytes": 8_000_000_000,
                "mem_ctrl_pct": 2.0, "nvjpg_pct": 0.0,
            ] : [:]
            return g2
        }
        let cpuUsage = 14.0
        let perCore: [Double] = (0..<m.logical).map { i in Double(8 + (i * 7) % 19) }
        let overview: [String: Any] = [
            "model": variant == .qc71 ? "MacBookPro16,1" : "MacBookPro18,2",
            "uptime": 19_860.0,
            "process_count": 286,
            "thermal_state": "nominal",
            "low_power_mode": false,
            "cpu": [
                "brand": m.cpuBrand,
                "physical": m.physical,
                "logical": m.logical,
                "arch": "x86_64",
                "usage": cpuUsage,
                "per_core": perCore,
                "freq_mhz": 2295,
                "max_freq_mhz": 4500,
                "temp": 53.0,
            ],
            "gpus": gpus,
            "memory": [
                "total": memoryBytes,
                "used": memoryBytes * 0.47,
                "wired": memoryBytes * 0.16,
                "compressed": memoryBytes * 0.05,
                "app": memoryBytes * 0.22,
                "cached": memoryBytes * 0.18,
                "swap_total": 2_147_483_648.0,
                "swap_used": 0.0,
            ],
            "os": [
                "version": "26.2", "build": "25C56", "osrelease": "25.2.0",
                "boot_args": "", "name": "macOS",
            ],
            "disk_temp": ["ok": true, "temperature_c": 36.0],
            "smart": [[
                "bsd": "disk0", "ok": true, "temperature_c": 36.0,
                "model": "NVMe SSD 1TB",
            ]],
            "network": [
                "interfaces": [
                    ["name": "en0", "up": true, "rx_bps": 42000.0, "tx_bps": 12000.0, "ip": "192.168.1.36"],
                    ["name": "en1", "up": false, "rx_bps": 0.0, "tx_bps": 0.0, "ip": ""],
                ],
                "rx_bps": 42000.0, "tx_bps": 12000.0,
            ],
            "displays": [[
                "name": "Built-in Retina Display", "width": 1920, "height": 1080,
                "scale": 1.0, "refresh_hz": 144.0, "main": true,
            ]],
        ]
        let sensors: [String: Any] = [
            "raw_temps": ["TC0P": 53.0, "TB0T": 41.0],
            "power": [
                ["key": "PCPT", "value": 18.4, "stale": false, "age_ms": 80],
                ["key": "PCPR", "value": 17.9, "stale": false, "age_ms": 80],
            ],
            "temps": [
                ["key": "TC0P", "label": "CPU Package", "value": 53.0],
                ["key": "TB0T", "label": "Battery", "value": 41.0],
            ],
        ]
        let battery: [String: Any] = [
            "present": true, "percent": 76.0, "charging": false, "ac_connected": true,
            "cycle_count": 128, "health": "Normal", "design_capacity": 5000.0,
            "max_capacity": 4680.0, "current_capacity": 3557.0,
            "voltage_mv": 15800.0, "amperage_ma": -620.0, "temperature": 31.0,
        ]
        let disks: [[String: Any]] = [[
            "mount": "/", "name": "Macintosh HD", "total": diskBytes,
            "used": usedDisk, "free": diskBytes - usedDisk,
            "percent": Int((usedDisk / diskBytes * 100).rounded()),
        ]]
        let processes: [[String: Any]] = [
            ["pid": 512, "name": "WindowServer", "cpu": 6.2, "mem": 380_000_000],
            ["pid": 1042, "name": "Sky CC", "cpu": 2.1, "mem": 196_000_000],
            ["pid": 884, "name": "Finder", "cpu": 1.4, "mem": 122_000_000],
            ["pid": 1260, "name": "Safari", "cpu": 3.8, "mem": 512_000_000],
        ]
        return [
            "overview": overview,
            "sensors": sensors,
            "battery": battery,
            "disks": disks,
            "processes": processes,
            "fan": fanStatus(),
            "volume": ["output": 45, "muted": false, "input": 60],
            "elapsed_ms": 2,
            "updated_at": Date().timeIntervalSince1970,
        ]
    }

    private func rgbState() -> [String: Any] {
        let palette = KeyboardCatalog.defaultPalette.map { [$0.0, $0.1, $0.2] }
        return [
            "available": variant != .x15Arc || true,
            "present": true,
            "state": [
                "off": !rgbOn,
                "brightness_valid": true,
                "brightness_pct": Int(rgbBright),
                "brightness": Int(rgbBright),
                "brightness_max": 100,
                "program": 0x08,
            ],
            "profile": [
                "mode": "effect",
                "style": rgbEffect,
                "speed": Int(rgbSpeed),
                "brightness": Int(rgbBright),
                "direction": Int(rgbDirection),
                "colors": palette,
            ],
            "info": [
                "name": "ITE 8291", "product": "IT8291 Keyboard",
                "vendor_id": "048D", "product_id": "8291", "usage_page": "FF00",
                "feature_report_size": 64, "led_vendor": "ITE",
            ],
            "firmware": ["version": "22.1", "version_bytes": [22, 1]],
            "profile_path": "/Users/skyone/Library/Application Support/SkyCC/rgb-profile.json",
            "ap_present": apPresent,
        ]
    }

    private func lightbarState() -> [String: Any] {
        [
            "available": variant == .x15KC || variant == .qc71,
            "mode": lightbarMode,
            "hex": lightbarHex,
            "breathing": lightbarBreathing,
            "reason": "ok",
        ]
    }

    // MARK: - GET / POST

    func get(_ path: String) -> Any? {
        switch path {
        case "/api/snapshot", "/api/state":
            return snapshot()
        case "/api/fan/refresh":
            return fanStatus()
        case "/api/fan/live":
            return fanStatus()
        case "/api/fan":
            return fanStatus()
        case "/api/fnlock":
            return ["available": true, "ok": true, "fn_lock": fnLock]
        case "/api/rgb":
            return rgbState()
        case "/api/lightbar":
            return lightbarState()
        case "/api/x15kbd":
            return x15Kbd
        case "/api/gpu":
            return [
                "dylibPresent": true, "injected": gpuInjected,
                "include": gpuInclude, "frontApp": "com.apple.finder",
                "note": "本地预览模式（未注入任何进程）",
            ]
        case "/api/control":
            return ["ok": true, "preview": true]
        case "/api/apbeat":
            return ["available": true, "ap_present": apPresent]
        case "/api/continuity-camera":
            return ["available": true, "enabled": false, "preview": true]
        default:
            return ["ok": false, "available": false, "error": "预览模式未提供 \(path)"]
        }
    }

    func post(_ path: String, _ params: [String: Any]) -> [String: Any] {
        switch path {
        case "/api/fan":
            handleFanPost(params)
            return ["ok": true, "preview": true].merging(fanStatus()) { _, new in new }
        case "/api/rgb":
            handleRGBPost(params)
            return ["ok": true, "status": rgbState()]
        case "/api/lightbar":
            handleLightbarPost(params)
            return ["ok": true]
        case "/api/x15kbd":
            handleX15KbdPost(params)
            return ["ok": true, "status": x15Kbd]
        case "/api/gpu/mode":
            gpuInjected = ((params["mode"] as? String) == "dgpu")
            return ["ok": true, "note": "已应用（预览模式）"]
        case "/api/gpu/include":
            let bid = params["bundle"] as? String ?? ""
            let on = params["on"] as? Bool ?? false
            if on { if !gpuInclude.contains(bid) { gpuInclude.append(bid) } }
            else { gpuInclude.removeAll { $0 == bid } }
            return ["ok": true]
        case "/api/control":
            return ["ok": true, "preview": true]
        case "/api/apbeat":
            if let v = params["ap_present"] as? Bool { apPresent = v }
            return ["ok": true, "ap_present": apPresent]
        default:
            return ["ok": true, "preview": true]
        }
    }

    private func handleFanPost(_ p: [String: Any]) {
        func int(_ k: String) -> Int? {
            if let v = p[k] as? Int { return v }
            if let v = p[k] as? NSNumber { return v.intValue }
            if let v = p[k] as? Double { return Int(v) }
            return nil
        }
        if let code = int("modeindex") {
            let power = code >> 4
            if (1...3).contains(power) {
                if variant.isX15 {
                    // X15：功耗档只动功耗，散热档保持
                    if let t = int("thermal"), (1...3).contains(t) { thermal = t }
                    powerLevel = power
                } else {
                    // QC71 原厂语义：动功耗档时散热档跟随
                    powerLevel = power
                    thermal = power
                }
            } else if code == 0 {
                benchmark = true
            }
        }
        if let t = int("thermal"), (1...3).contains(t) { thermal = t }
        if let b = p["benchmark"] as? Bool {
            benchmark = b
            if !b { fanMode = "normal" }
        }
        if let b = p["passive_cooling_disabled"] as? Bool { passiveCoolingDisabled = b }
        if let c = int("charge"), (20...100).contains(c) { charge = c }
        if let m = p["mode"] as? String {
            switch m {
            case "normal", "auto", "boost":
                fanMode = "normal"
            case "custom":
                fanMode = "custom"
                if let lv = int("level") { fanLevel = max(0, min(7, lv)) }
            case "curve":
                fanMode = "curve"
            default:
                break
            }
        }
        if let v = p["fn_lock"] as? Bool { fnLock = v }
        if let v = p["ac_auto_boot"] as? Bool { acAutoBoot = v }
        if let v = p["win_lock"] as? Bool { winLock = v }
        if let v = p["ap_present"] as? Bool { apPresent = v }
        if let v = p["touchpad"] as? Bool { trackpadLocked = !v }
        if let v = p["num_pad_lock"] as? Bool { numPadLock = v }
    }

    private func handleRGBPost(_ p: [String: Any]) {
        if let m = p["mode"] as? String {
            if m == "off" { rgbOn = false }
            else if m == "effect" { rgbOn = true }
        }
        if let s = p["style"] as? String { rgbEffect = s }
        if let v = p["speed"] as? Int { rgbSpeed = Double(v) }
        if let v = p["speed"] as? Double { rgbSpeed = v }
        if let v = p["brightness"] as? Int { rgbBright = Double(v) }
        if let v = p["brightness"] as? Double { rgbBright = v }
        if let v = p["direction"] as? Int { rgbDirection = Double(v) }
        if let v = p["direction"] as? Double { rgbDirection = v }
        if let on = p["on"] as? Bool { rgbOn = on }
    }

    private func handleLightbarPost(_ p: [String: Any]) {
        if let m = p["mode"] as? String { lightbarMode = m }
        if let h = p["hex"] as? String { lightbarHex = h }
        if let b = p["breathing"] as? Bool { lightbarBreathing = b }
    }

    private func handleX15KbdPost(_ p: [String: Any]) {
        if let v = p["enabled"] as? Bool { x15Kbd["enabled"] = v }
        if let v = p["brightness"] as? Int { x15Kbd["brightness"] = max(0, min(4, v)) }
        if let v = p["rainbow"] as? Bool { x15Kbd["rainbow"] = v }
        if let v = p["hex"] as? String { x15Kbd["hex"] = v }
    }
}
#endif
