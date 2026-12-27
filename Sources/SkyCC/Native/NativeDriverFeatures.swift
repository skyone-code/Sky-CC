//
//  NativeDriverFeatures.swift
//  Sky CC —— NVIDIA 驱动功能开关状态（只读，供 helper / /api/driver 使用）
//
//  驱动侧接口一览：
//   · 实时显示开关：debug.nvrmfb_hdr / tenbit / vrr / intscale
//   · 实时输出色彩：debug.nvrmfb_color_bpc / color_format / color_range / color_vibrance
//   · TGP：debug.nvrm_tgp_enable（读写） + state / ac / last_status / applies（只读）
//   · 启动配置：OpenCore config.plist 的 NVRAM → Add → boot-args
//   · HEVC 4:4:4：/usr/local/etc/nvencvt.conf 的 NVENCVT_HEVC_444=1
//
//  写入都要 root，helper（LaunchAgent，skyone 用户）只负责读取；
//  实际写入由 app 侧走管理员授权脚本（见 DriverFeatureAdmin.swift）。
//

import Foundation

enum NativeDriverFeatures {

    static let ocUUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    static let ocBootArgsKeyPath = "NVRAM.Add.\(ocUUID).boot-args"
    static let hevcConfPath = "/usr/local/etc/nvencvt.conf"
    static let nvrmConfPath = "/Library/GPUBundles/nvmtl/nvrm610.conf"
    static let profileBlockStart = "# --- my settings, kept on update ---"
    static let profileBlockEnd = "# --- end my settings ---"
    private static let profileControlKeys: Set<String> = [
        "NVMTL_APP_PROFILE", "NVMTL_PROCESS_ENV", "NVMTL_CONF_SET"
    ]

    // MARK: - 底层读取

    private static func sysctlInt(_ key: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func sysctlString(_ key: String) -> String? {
        var size: size_t = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    // MARK: - boot-args 解析

    /// 把 boot-args 字符串解析成「驱动实际语义」的开关状态。
    /// 注意源码里 PE_parse_boot_argn("nvfbhdr", ...) 是「出现即开启」，
    /// 即使写成 nvfbhdr=0 驱动也会当成开启，所以这里按出现判断。
    static func parseBootArgs(_ raw: String) -> [String: Any] {
        let tokens = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)

        func value(_ name: String) -> Int? {
            for t in tokens {
                if t == name { return 1 }
                if t.hasPrefix(name + "=") { return Int(t.dropFirst(name.count + 1)) }
            }
            return nil
        }
        func present(_ name: String) -> Bool {
            tokens.contains { $0 == name || $0.hasPrefix(name + "=") }
        }

        let rawHybridLevel = value("nmhybrid") ?? 0
        // 驱动只接受 1...4，其它值（包括 0 和越界值）都按关闭处理。
        let hybridLevel = (1...4).contains(rawHybridLevel) ? rawHybridLevel : 0
        return [
            "hybrid": hybridLevel >= 1,
            "hybrid_level": hybridLevel,
            "nvfbhdr": present("nvfbhdr"),
            "nvfb10bit": present("nvfb10bit"),
            "nvfbvrr": present("nvfbvrr"),
            "nvfbintscale": present("nvfbintscale"),
            "nvfbdsr": (value("nvfbdsr") ?? 0) > 0,
            "nvfbhidpi": (value("nvfbhidpi") ?? 0) > 0,
            "nvfbsurround": (value("nvfbsurround") ?? 0) & 0xff,
            "nvrmtgp": (value("nvrmtgp") ?? 0) > 0,
            "nvrmnvpcf": (value("nvrmnvpcf") ?? 0) > 0,
            "nvrmgps": (value("nvrmgps") ?? 0) > 0,
            "nmintelfboff": tokens.contains("-nmintelfboff"),
            "itlawdl": value("itlawdl") ?? 1,
            "awdl_off": (value("itlawdl") ?? 1) == 0 || tokens.contains("-itlawdloff"),
        ]
    }

    // MARK: - OpenCore 配置读取（只读；未挂载 EFI 时回退当前 NVRAM）

    private static func hardwareModel() -> String {
        var size: size_t = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    private static func stringsFromPlist(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    /// 当前生效的启动配置来源：优先 OpenCore config，未挂载 EFI 时回退当前 NVRAM boot-args
    static func currentBootArgs() -> (raw: String, source: String) {
        let current = sysctlString("kern.bootargs") ?? ""
        if let found = findOCConfig(), let args = found.bootArgs {
            return (args, "oc_config")
        }
        return (current, "nvram")
    }

    private static func findOCConfig() -> (path: String, bootArgs: String?)? {
        let fm = FileManager.default
        let model = hardwareModel()
        var candidates: [(path: String, model: String?, args: String?)] = []
        let volumes = (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []
        for v in volumes {
            let base = "/Volumes/\(v)"
            for rel in ["EFI/OC/config.plist", "EFI/BOOT/config.plist"] {
                let p = base + "/" + rel
                guard fm.isReadableFile(atPath: p),
                      let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
                      let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
                else { continue }
                let pi = stringsFromPlist(root["PlatformInfo"])
                let generic = stringsFromPlist(pi?["Generic"])
                let smbios = stringsFromPlist(pi?["SMBIOS"])
                let cfgModel = (generic?["SystemProductName"] as? String)
                    ?? (smbios?["SystemProductName"] as? String)
                let nvram = stringsFromPlist(root["NVRAM"])
                let add = stringsFromPlist(nvram?["Add"])
                let guid = stringsFromPlist(add?[ocUUID])
                let args = guid?["boot-args"] as? String
                candidates.append((p, cfgModel, args))
            }
        }
        // 优先本机机型（避免挑到安装盘/别的机器的 EFI），其次没有机型字段的配置
        let best = candidates.first(where: { !model.isEmpty && $0.model == model })
            ?? candidates.first(where: { $0.model == nil })
            ?? candidates.first
        if let best { return (best.path, best.args) }
        return nil
    }

    // MARK: - HEVC 4:4:4 配置

    private static func confValue(_ text: String, key: String) -> String? {
        var found: String?
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key else { continue }
            found = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return found
    }

    /// 3.4.8 起 HEVC Main 4:4:4 默认开启；只有显式写 0 才关闭
    /// （nvencvt.conf 的 NVENCVT_HEVC_444=0 或 nvrm610.conf 的 NVMTL_NVENC_HEVC_444=0）。
    private static func hevcState() -> [String: Any] {
        let fm = FileManager.default
        var exists = false
        var valid = false
        var readable = false
        var disabledBy: String?
        if let attrs = try? fm.attributesOfItem(atPath: hevcConfPath) {
            exists = true
            let uid = (attrs[.ownerAccountID] as? NSNumber)?.intValue ?? -1
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            // 驱动 load_conf() 的准入条件：普通文件、root 拥有、group/world 不可写
            valid = uid == 0 && (perms & 0o22) == 0
            if valid, let text = try? String(contentsOfFile: hevcConfPath, encoding: .utf8) {
                readable = true
                if confValue(text, key: "NVENCVT_HEVC_444") == "0" {
                    disabledBy = "nvencvt"
                }
            }
        }
        if let text = try? String(contentsOfFile: nvrmConfPath, encoding: .utf8),
           confValue(text, key: "NVMTL_NVENC_HEVC_444") == "0" {
            disabledBy = "nvrm610"
        }
        return [
            "enabled": disabledBy == nil,
            "exists": exists,
            "valid": valid,
            "readable": readable,
            "path": hevcConfPath,
            "disabled_by": disabledBy as Any? ?? NSNull(),
        ]
    }


    // MARK: - 按应用 3D 配置档（nvrm610.conf 用户区）

    /// 与驱动 nvmtl_user_profile_parse() 一致的校验；返回 nil 表示可以写入。
    static func validateUserProfile(kind: String,
                                    selector rawSelector: String,
                                    knob rawKnob: String,
                                    value rawValue: String) -> String? {
        let selector = rawSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        let knob = rawKnob.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind == "bundle" || kind == "exe" else {
            return "配置类型只能是 Bundle ID 或可执行文件"
        }
        guard !selector.isEmpty else {
            return kind == "bundle" ? "请填写 Bundle ID" : "请填写可执行文件名"
        }
        guard selector.count < 160 else { return "应用选择器太长（最多 159 个字符）" }
        guard selector.first != ".", selector.last != "." else {
            return "应用选择器不能以 . 开头或结尾"
        }
        guard selector.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            return "应用选择器只能包含字母、数字、. _ -"
        }
        guard !knob.isEmpty else { return "请填写驱动开关名" }
        guard knob.count < 80 else { return "驱动开关名太长（最多 79 个字符）" }
        guard knob.range(of: "^(NVMTL_|NVK_|NVRM_)[A-Za-z0-9_]+$", options: .regularExpression) != nil else {
            return "驱动开关名必须以 NVMTL_、NVK_ 或 NVRM_ 开头，且只能包含字母、数字、下划线"
        }
        guard !profileControlKeys.contains(knob) else {
            return "\(knob) 是配置读取控制项，不能作为按应用开关"
        }
        guard !value.isEmpty, value.count <= 160 else { return "配置值长度需为 1–160 个字符" }
        guard value.range(of: "^[A-Za-z0-9_.,=*-]+$", options: .regularExpression) != nil else {
            return "配置值只能包含字母、数字、. , _ - = *"
        }
        return nil
    }

    static func profileLineKey(kind: String, selector rawSelector: String, knob rawKnob: String) -> String? {
        let selector = rawSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        let knob = rawKnob.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateUserProfile(kind: kind, selector: selector, knob: knob, value: "1") == nil else {
            return nil
        }
        let k = kind == "bundle" ? "BUNDLE" : "EXE"
        return "NVMTL_APP_\(k)_\(selector)__\(knob)"
    }

    private static let global3DKeys: Set<String> = [
        "NVMTL_VSYNC", "NVMTL_ANISOTROPY", "NVMTL_TEXTURE_FILTER", "NVMTL_AA"
    ]

    static let global3DAllowedValues: [String: Set<String>] = [
        "NVMTL_VSYNC": ["app", "on", "off"],
        "NVMTL_ANISOTROPY": ["app", "off", "2", "4", "8", "16"],
        "NVMTL_TEXTURE_FILTER": ["app", "nearest", "bilinear", "trilinear"],
        "NVMTL_AA": ["app", "off"],
    ]

    static func validateGlobal3D(key: String, value: String) -> String? {
        guard let allowed = global3DAllowedValues[key] else { return "不支持的 3D 覆盖项" }
        guard allowed.contains(value) else { return "不支持的 3D 覆盖值" }
        return nil
    }

    private static func parseProfilesConf(_ text: String) -> (enabled: Bool, user: [[String: Any]], overrides: [String: String]) {
        var enabled = true
        var inMine = false
        var order: [String] = []
        var entries: [String: [String: Any]] = [:]
        var overrides: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == profileBlockStart { inMine = true; continue }
            if line == profileBlockEnd { inMine = false; continue }
            if line.hasPrefix("#") { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if key == "NVMTL_APP_PROFILE" {
                enabled = val != "0"
                continue
            }
            if global3DKeys.contains(key) {
                if validateGlobal3D(key: key, value: val) == nil { overrides[key] = val }
                continue
            }
            guard inMine else { continue }
            var kind = ""
            var rest = ""
            if key.hasPrefix("NVMTL_APP_BUNDLE_") {
                kind = "bundle"
                rest = String(key.dropFirst("NVMTL_APP_BUNDLE_".count))
            } else if key.hasPrefix("NVMTL_APP_EXE_") {
                kind = "exe"
                rest = String(key.dropFirst("NVMTL_APP_EXE_".count))
            } else {
                continue
            }
            guard let sep = rest.range(of: "__") else { continue }
            let selector = String(rest[..<sep.lowerBound])
            let knob = String(rest[sep.upperBound...])
            guard validateUserProfile(kind: kind, selector: selector, knob: knob, value: val) == nil else { continue }
            let id = "\(kind)|\(selector)|\(knob)"
            let row: [String: Any] = [
                "id": id,
                "kind": kind,
                "selector": selector,
                "knob": knob,
                "value": val,
                "key": key,
            ]
            if entries[id] == nil { order.append(id) }
            entries[id] = row
        }
        return (enabled, order.compactMap { entries[$0] }, overrides)
    }

    private static var builtinProfiles: [[String: Any]] {
        [
            [
                "id": "Cyberpunk2077",
                "name": "Cyberpunk 2077",
                "exe": "Cyberpunk2077",
                "bundle_prefix": "com.cdprojektred.cyberpunk",
                "summary": "着色器兼容修正 · mapped memory 放 VRAM · 512MB 共享显存预算 · 预翻译 · MetalFX / 光追工作集",
            ]
        ]
    }

    private static func profilesState() -> [String: Any] {
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: nvrmConfPath)
        var readable = false
        var enabled = true
        var user: [[String: Any]] = []
        var overrides: [String: String] = [:]
        if let text = try? String(contentsOfFile: nvrmConfPath, encoding: .utf8) {
            readable = true
            let parsed = parseProfilesConf(text)
            enabled = parsed.enabled
            user = parsed.user
            overrides = parsed.overrides
        }
        return [
            "conf_path": nvrmConfPath,
            "conf_exists": exists,
            "conf_readable": readable,
            "enabled": enabled,
            "builtin": builtinProfiles,
            "user": user,
            "overrides": overrides,
        ]
    }

    // MARK: - Vulkan loader / ICD（只读状态）

    private static func vulkanState() -> [String: Any] {
        let fm = FileManager.default
        let loaderPath = "/Library/GPUBundles/nvmtl/libvulkan.1.dylib"
        let icdPath = "/Library/GPUBundles/nvmtl/nvk_icd.json"
        let icdLib = "/Library/GPUBundles/nvmtl/libvulkan_nouveau.dylib"
        var installed = false
        var version: String?
        if let dest = try? fm.destinationOfSymbolicLink(atPath: loaderPath) {
            installed = true
            let name = URL(fileURLWithPath: dest).lastPathComponent
            if let range = name.range(of: "libvulkan.") {
                version = String(name[range.upperBound...].dropLast(".dylib".count))
            }
        } else if fm.fileExists(atPath: loaderPath) {
            installed = true
        }
        var icdReady = fm.fileExists(atPath: icdLib)
        var icdAPI: String?
        if let data = try? Data(contentsOf: URL(fileURLWithPath: icdPath)),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let icd = root["ICD"] as? [String: Any] {
            icdAPI = icd["api_version"] as? String
            if let lib = icd["library_path"] as? String, !fm.fileExists(atPath: lib) { icdReady = false }
        } else {
            icdReady = false
        }
        return [
            "loader_installed": installed,
            "loader_version": version as Any? ?? NSNull(),
            "icd_ready": icdReady,
            "icd_api": icdAPI as Any? ?? NSNull(),
        ]
    }

    // MARK: - 总状态

    static func state() -> [String: Any] {
        let hdr = sysctlInt("debug.nvrmfb_hdr")
        let tenbit = sysctlInt("debug.nvrmfb_tenbit")
        let vrr = sysctlInt("debug.nvrmfb_vrr")
        let intscale = sysctlInt("debug.nvrmfb_intscale")
        let bpc = sysctlInt("debug.nvrmfb_color_bpc")
        let format = sysctlInt("debug.nvrmfb_color_format")
        let range = sysctlInt("debug.nvrmfb_color_range")
        let vibrance = sysctlInt("debug.nvrmfb_color_vibrance")
        let tgpEnable = sysctlInt("debug.nvrm_tgp_enable")

        var runtime: [String: Any] = [:]
        if let hdr { runtime["hdr"] = hdr }
        if let tenbit { runtime["tenbit"] = tenbit }
        if let vrr { runtime["vrr"] = vrr }
        if let intscale { runtime["intscale"] = intscale }
        if let bpc { runtime["bpc"] = bpc }
        if let format { runtime["format"] = format }
        if let range { runtime["range"] = range }
        if let vibrance { runtime["vibrance"] = vibrance }
        if let tgpEnable { runtime["tgp_enable"] = tgpEnable }
        let runtimeAvailable = (hdr != nil || tenbit != nil || vrr != nil || intscale != nil)

        var tgp: [String: Any] = ["available": tgpEnable != nil]
        if let v = sysctlInt("debug.nvrm_tgp_state") { tgp["state"] = v }
        if let v = sysctlInt("debug.nvrm_tgp_ac") { tgp["ac"] = v }
        if let v = sysctlInt("debug.nvrm_tgp_last_status") { tgp["last_status"] = v }
        if let v = sysctlInt("debug.nvrm_tgp_applies") { tgp["applies"] = v }

        let currentArgs = sysctlString("kern.bootargs") ?? ""
        let found = findOCConfig()
        let configArgs = found?.bootArgs
        let args = configArgs ?? currentArgs
        let source = (configArgs != nil) ? "oc_config" : "nvram"
        var boot: [String: Any] = [
            "args": args,
            "current": currentArgs,
            "source": source,
            "oc_mounted": false,
            "flags": parseBootArgs(args),
            "current_flags": parseBootArgs(currentArgs),
        ]
        if let p = found?.path {
            boot["config_path"] = p
            boot["oc_mounted"] = found?.bootArgs != nil
        }

        return [
            "ok": true,
            "available": runtimeAvailable,
            "runtime": runtime,
            "tgp": tgp,
            "boot": boot,
            "profiles": profilesState(),
            "hevc": hevcState(),
            "vulkan": vulkanState(),
        ]
    }
}