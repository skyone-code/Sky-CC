import Foundation

// MARK: - 曲线数据模型

/// 固定温度节点上的单个控制点：温度（°C）→ 风扇转速（0-100%）。
struct FanCurvePoint: Codable, Identifiable, Equatable {
    var id: UUID
    var temp: Int       // °C（30-100，固定节点）
    var percent: Int    // 0-100%

    init(id: UUID = UUID(), temp: Int, percent: Int) {
        self.id = id
        self.temp = temp
        self.percent = FanCurveConfig.clampPercent(percent)
    }

    private enum CodingKeys: String, CodingKey {
        case id, temp, percent, level
    }

    /// 兼容旧存档 / 旧 helper 的 `level`（0-7）字段；新格式以 `percent` 为准。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        temp = try c.decode(Int.self, forKey: .temp)
        if let p = try c.decodeIfPresent(Int.self, forKey: .percent) {
            percent = FanCurveConfig.clampPercent(p)
        } else if let l = try c.decodeIfPresent(Int.self, forKey: .level) {
            let lv = FanCurveConfig.clampLevel(l)
            percent = Int((Double(lv) * 100.0 / Double(FanCurveConfig.levelMax)).rounded())
        } else {
            percent = 0
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(temp, forKey: .temp)
        try c.encode(percent, forKey: .percent)
        // 同时写旧 level 字段：旧版 App / helper 读新存档时仍能按 0-7 档理解。
        try c.encode(FanCurveConfig.hardwareLevel(percent: percent), forKey: .level)
    }
}

/// 整条风扇曲线配置（可序列化，落盘恢复）。
///
/// 新模型统一为 15 个固定温度节点（30–100°C，每 5°C 一格）的 0-100% 转速：
/// - X15：正好 1:1 对应 CPU / GPU 两张 EC 硬件表的槽位 1…15，占空比 = percent × 2；
/// - QC71：软件控制环按曲线插值后换算成 EC 的 0-7 档（`hardwareLevel`）。
/// 旧版任意节点 + 0-7 档的存档在读取时自动重采样成固定 15 节点。
struct FanCurveConfig: Codable {
    var source: String = "max"      // QC71 温度源：cpu / gpu / max（X15 双表各跟各的温度）
    var failsafeTemp: Int = 95      // ≥ 此温度强制全速（绕过曲线）
    var points: [FanCurvePoint]     // 主曲线（X15 = CPU；QC71 = 唯一曲线）
    /// X15 GPU 第二张表曲线；旧存档为 nil 时沿用 `points`。
    var gpuPoints: [FanCurvePoint]? = nil
    /// X15「双风扇独立控制」；nil 按 true 兼容旧存档。
    var independent: Bool? = nil

    static let tempMin = 30
    static let tempMax = 100
    static let levelMax = 7
    static let fixedTemps: [Int] = Array(stride(from: tempMin, through: tempMax, by: 5))

    /// 默认曲线（与内嵌预览 HTML 一致）。
    static let defaultCPUPercent = [0, 0, 0, 0, 8, 20, 32, 45, 57, 63, 72, 86, 93, 100, 100]
    static let defaultGPUPercent = [0, 0, 0, 0, 0, 0, 12, 20, 28, 36, 44, 52, 68, 88, 100]

    static var `default`: FanCurveConfig {
        FanCurveConfig(source: "max",
                       failsafeTemp: 95,
                       points: fixedPoints(fromPercents: defaultCPUPercent),
                       gpuPoints: fixedPoints(fromPercents: defaultGPUPercent),
                       independent: true)
    }

    static func clampPercent(_ p: Int) -> Int { min(100, max(0, p)) }
    static func clampLevel(_ l: Int) -> Int { min(levelMax, max(0, l)) }

    /// 由 15 个百分比生成固定温度节点；长度不足按末端/0 补齐。
    static func fixedPoints(fromPercents values: [Int]) -> [FanCurvePoint] {
        fixedTemps.enumerated().map { i, t in
            let v: Int
            if i < values.count { v = values[i] }
            else { v = values.last ?? 0 }
            return FanCurvePoint(temp: t, percent: clampPercent(v))
        }
    }

    /// 任意旧曲线（任意温度 / 0-7 档）重采样为固定 15 节点（保留原百分比）。
    static func fixedPoints(resampling points: [FanCurvePoint]) -> [FanCurvePoint] {
        let sp = points.sorted { $0.temp < $1.temp }
        guard !sp.isEmpty else {
            return fixedPoints(fromPercents: Array(repeating: 0, count: fixedTemps.count))
        }
        if sp.count == fixedTemps.count,
           zip(sp.map(\.temp), fixedTemps).allSatisfy({ $0 == $1 }) {
            return sp.map { FanCurvePoint(id: $0.id, temp: $0.temp, percent: $0.percent) }
        }
        return fixedTemps.map { t in
            FanCurvePoint(temp: t, percent: percent(for: t, in: sp))
        }
    }

    static func percents(from points: [FanCurvePoint]) -> [Int] {
        fixedPoints(resampling: points).map(\.percent)
    }

    /// 给定温度按分段线性插值算 0-100%。
    static func percent(for temp: Int, in points: [FanCurvePoint]) -> Int {
        let pts = points.sorted { $0.temp < $1.temp }
        guard !pts.isEmpty else { return 0 }
        if temp <= pts.first!.temp { return clampPercent(pts.first!.percent) }
        if temp >= pts.last!.temp { return clampPercent(pts.last!.percent) }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            if temp >= a.temp && temp <= b.temp {
                let span = Double(b.temp - a.temp)
                let frac = span == 0 ? 0 : Double(temp - a.temp) / span
                let v = Double(a.percent) + frac * Double(b.percent - a.percent)
                return clampPercent(Int(v.rounded()))
            }
        }
        return clampPercent(pts.last!.percent)
    }

    /// 0-100% → QC71 EC 的 0-7 档。
    static func hardwareLevel(percent: Int) -> Int {
        let p = clampPercent(percent)
        return clampLevel(Int((Double(p) * Double(levelMax) / 100.0).rounded()))
    }

    var isIndependent: Bool { independent ?? true }

    var sortedPoints: [FanCurvePoint] { points.sorted { $0.temp < $1.temp } }
    var effectiveGpuPoints: [FanCurvePoint] {
        isIndependent ? (gpuPoints ?? points) : points
    }
    var sortedGpuPoints: [FanCurvePoint] { effectiveGpuPoints.sorted { $0.temp < $1.temp } }

    var cpuPercents: [Int] { Self.percents(from: points) }
    var gpuPercents: [Int] { Self.percents(from: effectiveGpuPoints) }

    func percent(for temp: Int) -> Int { Self.percent(for: temp, in: points) }
    /// QC71 控制环使用的 0-7 档；X15 不经过软件闭环。
    func level(for temp: Int) -> Int { Self.hardwareLevel(percent: percent(for: temp)) }

    /// 把 `points` / `gpuPoints` 都规整到固定 15 节点。
    func normalizedFixed() -> FanCurveConfig {
        var c = self
        c.points = Self.fixedPoints(resampling: points)
        if let g = gpuPoints { c.gpuPoints = Self.fixedPoints(resampling: g) }
        return c
    }

    /// 当前配置在新模型下的克隆（给 UI 用：确保 X15 有独立 GPU 曲线）。
    func withExplicitGpuIfNeeded() -> FanCurveConfig {
        var c = normalizedFixed()
        if c.gpuPoints == nil { c.gpuPoints = c.points }
        return c
    }
}

// MARK: - 持久化（重启后曲线随模式恢复）

enum FanCurveStore {
    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyCC", isDirectory: true)
            .appendingPathComponent("fan_curve.json")
    }

    static func load() -> FanCurveConfig? {
        guard let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(FanCurveConfig.self, from: data) else { return nil }
        return cfg.normalizedFixed()
    }

    @discardableResult
    static func save(_ cfg: FanCurveConfig) -> Bool {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(cfg) else { return false }
        return (try? data.write(to: url)) != nil
    }
}

// MARK: - 控制环（进程内常驻，随服务启动；服务随 app 启动即激活）

/// 软件风扇曲线控制环：每 2s 读温度 → 按曲线插值算档位 → 调 EC 写 FAN_CTRL。
/// 仅在目标档位变化且距上次写 ≥ 2.5s 时才写 EC，避免抖动。
/// 高温（≥ failsafeTemp）直接交 EC 自动+BOOST，绕过曲线作为保护。
final class FanCurveController: ObservableObject {
    static let shared = FanCurveController()

    @Published var config: FanCurveConfig = FanCurveStore.load() ?? .default
    @Published var active: Bool = false
    @Published var currentTemp: Int = 0
    @Published var currentLevel: Int = 0

    private var loop: Task<Void, Never>?
    private var appliedLevel: Int = -1
    private var lastWrite = Date.distantPast
    private let minDwell: TimeInterval = 2.5

    /// 2.7.6：控制环与「退出曲线模式」之间的竞态闸门。
    ///
    /// 以前 stop() 只是 cancel + 把 loop 置 nil，但 tick() 可能正跑到一半：
    /// 它算完目标档位后调 fc.setLevel()，这一步会**重新断言接管标志**并把
    /// FAN_CTRL 写回 0x80|档位——如果它恰好落在 setMode("normal") 之后，
    /// 0x751 就被写回手动档了，界面表现为「从曲线切不回自动」。
    /// 用户当时靠「先点手动再点自动」绕过去，正是因为第二次 stop() 之后没有
    /// 在途 tick 了。
    ///
    /// 修法：所有 EC 写都放进这条串行队列，stop() 用 queue.sync 做一次栅栏，
    /// 保证它返回之后不可能再有 tick 的写落地。
    private let writeGate = DispatchQueue(label: "com.skycc.fancurve.write")
    private var running = false

    func start() {
#if SKYCC_UI_PREVIEW
        DispatchQueue.main.async { self.active = false }
        return
#endif
        // NUC X15 的风扇曲线 RAM（0xF00-0xF5F + 0x7C6 commit）尚未接入，
        // 先不允许 QC71 的 0x80+n 手动档控制环在 X15 上启动。
        if FanControl.ecTransport() == .inou {
            DispatchQueue.main.async { self.active = false }
            return
        }
        guard loop == nil else { return }
        writeGate.sync { self.running = true }
        DispatchQueue.main.async { self.active = true }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
#if SKYCC_UI_PREVIEW
        loop?.cancel()
        loop = nil
        DispatchQueue.main.async { self.active = false }
        return
#endif
        loop?.cancel()
        loop = nil
        // 栅栏：等在途 tick 的写事务收尾，之后 running=false 才生效
        writeGate.sync { self.running = false }
        // 曲线运行期间每一笔 setLevel() 都会断言 0x741 bit0（AP exist / 控制中心接管）。
        // 2.8.14（用户要求）：**退出曲线必须把 0x751 交还**，否则界面一直显示「自定义档」，
        // 控制页的散热档 / 功耗档点了没反应。
        // 交还走安全顺序（先放档位 0x751←0x00，再确认接管标志在位），不触发 FAN_ABNORMAL。
        let doorHeld = appliedLevel >= 0   // 99 = 高温兜底的 boost，同样算「我们改过档位」
        appliedLevel = -1
        DispatchQueue.main.async { self.active = false }
        if doorHeld {
            let r = FanControl.shared.releaseManualDoor()
            if r?.ok != true {
                NSLog("[FanCurve] 交还风扇档位失败 status=%d（不影响曲线已停）", r?.status ?? -99)
            }
        }
    }

    /// 配置读取统一走主线程（UI 也在主线程写），避免结构体撕裂读。
    private func tick() {
        guard FanControl.kextLoaded() else { return }
        // 2.8.15：温度走 SMC / NVAccel（NativeAPI.fanStatusCached），
        // 曲线环**不再读 EC** —— 温度不来自 EC，转速只取缓存。
        let st = NativeAPI.fanStatusCached()
        let cfg = DispatchQueue.main.sync { self.config }
        // 返回的数值是 UInt8/Int 等具体类型，装箱进 Any 后不能用 as? Int
        // 直接取（UInt8 不是 Int 的子类，会失败变成 0）；统一走 NSNumber 桥接最稳。
        let tc = (st["temp_cpu"] as? NSNumber)?.intValue ?? 0
        let tg = (st["temp_gpu"] as? NSNumber)?.intValue ?? 0
        let temp: Int
        switch cfg.source {
        case "cpu": temp = tc
        case "gpu": temp = tg
        default: temp = max(tc, tg)
        }

        let fc = FanControl.shared
        if temp >= cfg.failsafeTemp {
            // 写事务必须过闸门：stop() 之后绝不能再碰 EC
            writeGate.sync {
                guard self.running, self.appliedLevel != 99 else { return }
                _ = fc.setMode("boost")
                self.appliedLevel = 99
                self.lastWrite = Date()
            }
            DispatchQueue.main.async { [weak self] in
                self?.currentTemp = temp
                self?.currentLevel = 7
            }
            return
        }

        let target = cfg.level(for: temp)
        writeGate.sync {
            guard self.running else { return }
            let now = Date()
            if target != self.appliedLevel && now.timeIntervalSince(self.lastWrite) >= self.minDwell {
                _ = fc.setLevel(target)
                self.appliedLevel = target
                self.lastWrite = now
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.currentTemp = temp
            self?.currentLevel = target
        }
    }

    /// 供 /api/fan GET 与 UI 使用：曲线当前状态快照。
    func snapshot() -> [String: Any] {
        [
            "active": active,
            "source": config.source,
            "failsafe_temp": config.failsafeTemp,
            "current_temp": currentTemp,
            "current_level": currentLevel,
            "points": config.points.map {
                ["temp": $0.temp,
                 "percent": $0.percent,
                 "level": FanCurveConfig.hardwareLevel(percent: $0.percent)]
            },
        ]
    }
}
