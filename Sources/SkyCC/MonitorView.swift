import SwiftUI

// MARK: - 性能页（2.7.0 重写）
//
// 2026-12-14（用户要求）：风扇 / 电池两卡自「概览」页迁回本页（Grid 第三行），
// 实时转速租约（demandLiveFan）随之搬回；本页现为 CPU / GPU / 内存 / 网络 /
// 风扇 / 电池 六卡三行。
//
// 3.0.3.7 起是唯一的监测页（原「概览」页合并进来，见 SystemIdentity.swift）：
// 顶部机型 hero 条 + 每核占用、内存分项、双显卡、每块卷、每块盘 SMART、
// 每路风扇、电池全字段。
//
// 2.7.6（2026-10-22 用户要求）：删掉「进程 · CPU 占用 Top 10」卡片（连同 processRow）。
// 数据仍在：store.processes 照旧由快照下发，AllDataView 的原始数据页里还能看到，
// 只是性能页不再渲染这张卡。
//
// 数据全部来自 MonitorStore 的同一份 /api/snapshot（1 秒一次、一次 XPC 往返），
// 页面本身不再发任何请求；曲线由 store.hist（HistoryStore）的 90 点环形缓冲直接画。

/// 90 秒曲线子视图（2026-11-18 极限优化）：只订阅 HistoryStore。
/// 曲线追加点（每秒一次的 objectWillChange）只会重算这一小块，
/// 不再把 CPU / GPU / 内存 / 网络整卡拖着重算。
struct HistoryCurve: View {
    @ObservedObject var hist: HistoryStore
    var key: String
    var color: Color
    var maxValue: Double? = nil
    var minValue: Double? = nil

    var body: some View {
        Sparkline(points: hist.history[key] ?? [], color: color,
                  maxValue: maxValue, minValue: minValue)
            // 2026-11-21（性能优化）：记账「有人在画曲线」—— 无人观看时 HistoryStore
            // 只写私有缓冲、不再每秒发 @Published；回到本页时 attach 会把离开期间
            // 攒下的点补进来，曲线不断档。
            .onAppear { hist.attach() }
            .onDisappear { hist.detach() }
    }
}

struct MonitorView: View {
    @EnvironmentObject var backend: BackendService
    @EnvironmentObject var store: MonitorStore

    /// 网络卡「全部接口」浮层开关（不改变卡片高度）
    @State private var showAllInterfaces = false

    /// 性能页 CPU / GPU 两张卡的竖向节奏（2026-11-07 用户要求：两卡逐行对齐、等高）。
    ///
    /// 卡片是 Grid 的一行，外高由 Grid 拉平，但**内部**各行原来各自按内容自然高度排：
    /// 曲线 44/34、每核占用 3 行 vs 引擎占用 2 行、核心温度一格 6 块 vs 驱动遥测一行
    /// 4 格 —— 累加起来「每核占用 / 引擎占用」「核心温度 / 驱动遥测」两处各偏 8pt 左右。
    ///
    /// 现在把「主数字」「曲线」「两个分组」**整段**（连 GroupTitle 一起）都钉死高度，
    /// 内容一律顶端对齐：余量只会留在区块内部，不会再把它下面的行推歪。
    /// 两张卡用的是同一组常量，所以这 4 段分界线必然落在相同的 y 上，卡高自然一致。
    private enum Rhy {
        static let hero: CGFloat = 44     // 34pt 圆角主数字那行
        static let spark: CGFloat = 44    // 曲线
        /// 「每核占用」（3 行 × 4 列）和「引擎占用」（2 行 × 2 列）**整段**。
        /// 连同 GroupTitle 一起钉死：只钉网格的话，标题行本身的微小差异还会往下传。
        static let blockA: CGFloat = 80
        /// 「核心温度」（1 行 6 块）和「驱动遥测」（1 行 6 格，外加可能出现的链路错误行）**整段**。
        static let blockB: CGFloat = 70
    }

    /// `GPU Throttle Mask` 的 bit0：**GPU 空闲**。
    /// 它描述的是「现在为什么跑在低频」，不是「有东西在压频率」，所以卡片里
    /// 一律滤掉这一位再决定要不要报警（见「驱动遥测」段）。掩码本身仍原样保留。
    private static let kThrottleIdleBit = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !backend.kextLoaded { KextBanner() }
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 3.0.4.5：机型 hero 条已按用户要求迁去「概览」页顶部。
                // 2026-10-26（用户定的版式）：核心温度并进 CPU 卡后，那张卡删掉，
                // 剩下的卡按**实测高度**配对，让每一行的两张尽量一样高（空位最小）。
                //
                // 2026-11-07（用户要求）：风扇卡整体挪到「控制」页（FanRPMCard）。
                // 3.0.4.5（用户要求）：存储 / 电池迁去「概览」页。
                // 2026-12-14（用户要求）：风扇 / 电池迁回本页第三行。
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        cpuCard.gridEqual()
                        gpuCard.gridEqual()
                    }
                    GridRow {
                        memCard.gridEqual()
                        netCard.gridEqual()
                    }
                    // 风扇 + 电池并排双列（自「概览」页迁回，同一行版式照搬）
                    GridRow {
                        FanRPMCard().gridEqual()
                        batteryCard.gridEqual()
                    }
                }
            }
            .padding(22)
        }
        .pageToolbarHeader(title: "性能监测", sub: "每 1 秒刷新 · 一次快照取全", icon: "waveform.path.ecg") {
            LiveBadge(connected: store.connected,
                      updatedAt: store.updatedAt,
                      ms: store.snapshotMs)
        }

        .onAppear {
            // 2026-11-08（性能）：本页需要 1 秒逐拍刷新，在这里登记「快速轮询」需求；
            // 切到别的页面后自动降到 3 秒。
            // 2026-12-14：风扇卡在本页，声明实时转速租约（helper 才按 1 秒读 EC），离开即收回。
            store.demandFast(true, page: "performance")
            store.demandLiveFan(true, page: "performance")
            // 2026-11-14（用户反馈）：Wi-Fi SSID 被 macOS 14 的定位服务门控，
            // 系统设置里不会主动出现本 app 的条目 —— 进页申请一次，系统弹授权框。
            LocationPermission.shared.requestIfNeeded()
        }
        .onDisappear {
            store.demandFast(false, page: "performance")
            store.demandLiveFan(false, page: "performance")
        }
        // 授权刚批下来：立即拉一拍快照，SSID 下一秒就出现在网络卡里
        .onReceive(NotificationCenter.default.publisher(for: .locationAuthChanged)) { _ in
            Task { await store.refresh() }
        }
    }

    // MARK: - CPU

    private var cpuCard: some View {
        let usage = BackendService.double(store.overview, "cpu_usage") ?? 0
        let cores = (store.cpu["cores"] as? [Double]) ?? []
        let load = (BackendService.array(store.overview, "load") as? [Double]) ?? []
        let pw = store.cpuPower()
        let phys = BackendService.int(store.cpu, "physical") ?? 0
        let logical = BackendService.int(store.cpu, "logical") ?? 0
        return Card(title: "CPU",
                    contentPadding: 16,
                    badge: {
                        Text("\(cpuBrandClean) @ \(freqNote)")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .lazyHelp { freqHelp }
                    },
                    trailing: {
                        Chip(text: "\(phys) 核 / \(logical) 线程", color: Theme.blue)
                    }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(format: "%.0f", usage))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(SkyCCMTheme.heroTextGradient)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("%")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("CPU 使用率")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                            .fixedSize(horizontal: true, vertical: false)
                        Text("实时 · 负载 \(loadText(load))")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .lazyHelp { loadHelp(load) }
                    }
                    .padding(.leading, 3)
                    Spacer(minLength: 6)
                    HStack(spacing: 5) {
                        if store.cpuTemp > 0 {
                            metricPill(icon: "thermometer.medium",
                                       text: "\(Fmt.celsius(store.cpuTemp))℃",
                                       color: store.tempColor(store.cpuTemp),
                                       help: packageTempsHelp)
                        }
                        metricPill(icon: "bolt.fill", text: Fmt.watts(store.cpuWatts),
                                   color: pw.watts == nil ? Theme.dim2 : Theme.amber,
                                   help: powerHelp(pw))
                    }
                }
                .frame(minHeight: 34)

                sparkBox("CPU 使用率 · 60 秒") {
                    HistoryCurve(hist: store.hist, key: "cpu", color: Theme.blue,
                                 maxValue: 100, minValue: 0)
                }
                .frame(minHeight: 46, maxHeight: .infinity)

                if !cores.isEmpty {
                    let maxV = cores.max() ?? 0
                    let minV = cores.min() ?? 0
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("线程负载")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.dim)
                        Text("\(cores.count) 逻辑线程")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.dim2)
                        Spacer(minLength: 4)
                        Text("最高 \(Int(maxV))% · 最低 \(Int(minV))%")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                              spacing: 10) {
                        ForEach(Array(cores.enumerated()), id: \.offset) { i, v in
                            threadRow(i, v)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(panelBg)
                }

                if !coreTemps.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                              spacing: 8) {
                        ForEach(Array(coreTemps.enumerated()), id: \.offset) { i, c in
                            let t = BackendService.double(c, "celsius") ?? 0
                            let tc = store.tempColor(t)
                            let tempText = String(format: "%.0f℃", t)
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .center, spacing: 3) {
                                    Text("C\(i)")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(Theme.dim2)
                                        .lineLimit(1)
                                        .fixedSize()
                                    Spacer(minLength: 1)
                                    Text(tempText)
                                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(tc)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                Text(tempText)
                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(tc)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 6)
                            .background(tc.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(tc.opacity(0.24), lineWidth: 0.7))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(panelBg)
                    .lazyHelp { packageTempsHelp }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func threadRow(_ i: Int, _ v: Double) -> some View {
        HStack(spacing: 5) {
            Text("T\(i)")
                .font(.system(size: 8.5).monospacedDigit())
                .foregroundStyle(Theme.dim2)
                .frame(width: 21, alignment: .leading)
            MiniBar(value: v / 100, color: Theme.blue, height: 5, gradient: true)
                .frame(maxWidth: .infinity)
            Text(String(format: "%.0f%%", v))
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.dim)
                .frame(width: 26, alignment: .trailing)
        }
    }

    // MARK: - GPU（独显 + 核显同卡）

    private var gpuCard: some View {
        let reported = store.dgpuReported
        let gr = store.dgpuUtil
        let temp = store.gpuTemp
        let edge = store.gpuEdgeTemp
        let powerAvg = store.dgpuPowerAvg
        let tempText: String = {
            if temp > 0 { return "\(Fmt.celsius(temp))℃" }
            if edge > 0 { return "\(Fmt.celsius(edge))℃" }
            return "—"
        }()
        let tempColor = (temp > 0 || edge > 0) ? store.tempColor(max(temp, edge)) : Theme.dim2
        let igpuStats = igpuStatEntry
        let iUsed = BackendService.double(igpuStats, "In use system memory")
            ?? BackendService.double(igpuStats, "vramUsedBytes")
            ?? BackendService.double(igpuStats, "gartUsedBytes")
        let iDetail = BackendService.dict(igpuInfo, "detail")
        let iCap = BackendService.string(iDetail, "VRAM (Dynamic, Max)")
            ?? BackendService.string(iDetail, "VRAM (Total)")
        let iVramPct: Double = {
            guard let cap = iCap, let capB = Self.parseSize(cap), let u = iUsed, u > 0 else { return 0 }
            return min(100, u / Double(capB) * 100)
        }()
        let iVramText: String = {
            guard let u = iUsed, let cap = iCap, let capB = Self.parseSize(cap) else { return "—" }
            return Self.compactVram(u, Double(capB))
        }()
        let iUtil = BackendService.double(store.overview, "gpu_usage")
        return Card(title: "GPU",
                    contentPadding: 16,
                    badge: {
                        HStack(spacing: 6) {
                            Text(dgpuShortName)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.dim2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            throttleBadge
                        }
                    },
                    trailing: {
                        Chip(text: "第三方驱动", color: Theme.purple)
                    }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(reported ? Fmt.tridiagonal(gr) : "—")
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(reported ? AnyShapeStyle(SkyCCMTheme.heroTextGradient) : AnyShapeStyle(Theme.dim2))
                    Text("%")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("GR 利用率 · 1 秒")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                        Text(gr < 0.5 ? "独立显卡 · 当前空载" : "独立显卡 · 负载中")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    }
                    .padding(.leading, 3)
                    .lazyHelp { dgpuDetailHelp }
                    Spacer(minLength: 6)
                    HStack(spacing: 5) {
                        metricPill(icon: "thermometer.medium", text: tempText,
                                   color: tempColor,
                                   help: "核心温度 \(temp > 0 ? "\(Fmt.celsius(temp))℃" : "—")"
                                       + " · 边缘温度 \(edge > 0 ? "\(Fmt.celsius(edge))℃" : "—")")
                        metricPill(icon: "bolt.fill",
                                   text: powerAvg.map { "\(Int($0.rounded())) W" } ?? "—",
                                   color: powerAvg == nil ? Theme.dim2 : Theme.amber,
                                   help: gpuPowerHelp)
                    }
                }
                .frame(minHeight: 34)

                sparkBox("GPU 利用率 · 60 秒") {
                    HistoryCurve(hist: store.hist, key: "dgpu", color: Theme.purple,
                                 maxValue: 100, minValue: 0)
                }
                .frame(minHeight: 44, maxHeight: .infinity)

                // 引擎占用（2×2）+ 驱动遥测（3×2）：去掉小标题，两块面板等高
                HStack(alignment: .top, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                        GridItem(.flexible(), spacing: 14)],
                              spacing: 8) {
                        engineCell("GR 3D", gr, Theme.amber)
                        engineCell("FB / Copy", store.dgpuFb, Theme.cyan)
                        engineCell("ENC", store.dgpuEnc, Theme.purple)
                        engineCell("DEC", store.dgpuDec, Theme.green)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
                    .background(panelBg)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                              spacing: 8) {
                        ForEach(Array(telemetryRows.enumerated()), id: \.offset) { _, row in
                            telemetryCell(row.0, row.1)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
                    .background(panelBg)
                }

                if let err = store.dgpuPcieErrorText {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text("链路错误：\(err)")
                            .font(.system(size: 9.5))
                            .lineLimit(2)
                    }
                    .foregroundStyle(Theme.amber)
                }

                VStack(spacing: 0) {
                    gpuFooterRow(name: dgpuShortName, tint: Theme.purple,
                                 icon: "memorychip",
                                 metrics: [("显存",
                                            Self.compactVram(store.dgpuVramUsed, store.dgpuVramSize),
                                            (store.dgpuVramPct ?? 0) / 100, Theme.purple)],
                                 hasLeadingGap: true)
                    SkyCardDivider()
                    gpuFooterRow(name: igpuDisplayName, tint: Theme.cyan,
                                 icon: "display",
                                 metrics: [("利用率", iUtil.map { "\(Fmt.tridiagonal($0))%" } ?? "—",
                                            (iUtil ?? 0) / 100, Theme.cyan),
                                           ("显存", iVramText, iVramPct / 100, Theme.cyan)],
                                 hasLeadingGap: false)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(panelBg)

                if let hint = dgpuHint {
                    Text(hint)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func engineCell(_ key: String, _ v: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(key)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Spacer(minLength: 1)
                Text(String(format: "%.1f%%", v))
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            MiniBar(value: v / 100, color: color, height: 5, gradient: true)
        }
    }

    private func telemetryCell(_ key: String, _ value: String) -> some View {
        let color: Color = (key == "P 级" && value.hasPrefix("P0")) ? Theme.green : Theme.txt
        return VStack(alignment: .leading, spacing: 2) {
            Text(key)
                .font(.system(size: 8.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 窄宽可读：显存用紧凑格式（0.3 / 8.0 GB），避免在 1020 最窄宽度被截断。
    private static func compactVram(_ used: Double?, _ total: Double?) -> String {
        guard let u = used, let t = total, t > 0, u >= 0 else { return "—" }
        let gb = 1_073_741_824.0
        if t >= gb {
            return String(format: "%.1f / %.1f GB", u / gb, t / gb)
        }
        let mb = 1_048_576.0
        return String(format: "%.0f / %.0f MB", u / mb, t / mb)
    }

    private var igpuDisplayName: String {
        let n = igpuName
        return n.hasPrefix("Intel ") ? String(n.dropFirst(6)) : n
    }

    private func gpuFooterRow(name: String, tint: Color, icon: String,
                              metrics: [(String, String, Double, Color)],
                              hasLeadingGap: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 5) {
                    SkyIconTile(icon: icon, tint: tint, size: 20)
                    Text(name)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 4)
                HStack(spacing: 10) {
                    ForEach(Array(metrics.enumerated()), id: \.offset) { _, m in
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(m.0)
                                .font(.system(size: 8.8))
                                .foregroundStyle(Theme.dim2)
                                .lineLimit(1)
                            Text(m.1)
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.txt)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                ForEach(Array(metrics.enumerated()), id: \.offset) { _, m in
                    MiniBar(value: m.2, color: m.3, height: 4, gradient: true)
                }
            }
        }
        .padding(.vertical, 7)
    }

    /// 独显完整型号（标题旁 badge 用）
    private var dgpuFullName: String {
        let raw = BackendService.string(dgpuInfo, "name") ?? ""
        guard !raw.isEmpty else { return "未识别" }
        return raw.replacingOccurrences(of: " with Max-Q Design", with: " with Max-Q")
            .trimmingCharacters(in: .whitespaces)
    }

    private var dgpuShortName: String {
        let raw = BackendService.string(dgpuInfo, "name") ?? ""
        guard !raw.isEmpty else { return "未识别" }
        return raw
            .replacingOccurrences(of: "NVIDIA GeForce ", with: "")
            .replacingOccurrences(of: "NVIDIA ", with: "")
            .replacingOccurrences(of: " with Max-Q Design", with: " Max-Q")
            .replacingOccurrences(of: " with Max-Q", with: " Max-Q")
            .trimmingCharacters(in: .whitespaces)
    }

    @ViewBuilder
    private var throttleBadge: some View {
        if let thr = store.dgpuThrottleMask, (thr & ~Self.kThrottleIdleBit) != 0 {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .semibold))
                Text("降频：\(throttleText(thr & ~Self.kThrottleIdleBit))")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.amber)
            .fixedSize()
            .help("GPU Throttle Mask = 0x\(String(thr, radix: 16))"
                  + "（bit0「GPU 空闲」已滤掉，空闲不算降频）\n"
                  + "当前：\(throttleText(thr & ~Self.kThrottleIdleBit))")
        }
    }

    private var telemetryRows: [(String, String)] {
        [
            ("核心频率", store.dgpuCoreMHz.map { "\(Int($0)) MHz" } ?? "—"),
            ("显存频率", store.dgpuMemMHz.map { "\(Int($0)) MHz" } ?? "—"),
            ("P 级", pstateText(store.dgpuPState)),
            ("功耗墙", store.dgpuPowerLimit.map { "\(Int($0)) W" } ?? "—"),
            ("显存控制器", store.dgpuMemCtrlPct.map { "\(Int($0))%" } ?? "—"),
            ("JPEG 引擎", store.dgpuJpgPct.map { "\(Int($0))%" } ?? "—"),
        ]
    }

    private var dgpuDetailHelp: String {
        let detail = BackendService.dict(dgpuInfo, "detail")
        let dev = BackendService.string(detail, "Device ID") ?? "—"
        let slot = BackendService.string(detail, "Slot") ?? "—"
        return "GR（3D 引擎）当前 \(Fmt.tridiagonal(store.dgpuUtil))%，"
             + "5 秒均值 \(Fmt.tridiagonal(store.dgpuUtilAvg5))%，"
             + "15 秒均值 \(Fmt.tridiagonal(store.dgpuUtilAvg15))%。\n"
             + "数据来自 NVAccel 的 PerformanceStatistics。\n"
             + "功耗 均值 \(wattText(store.dgpuPowerAvg))"
             + " · 瞬时 \(wattText(store.dgpuPowerInstant))"
             + " · 墙 \(wattText(store.dgpuPowerLimit))\n"
             + "链路 \(store.dgpuPcieLinkText ?? "—")\n"
             + "设备 \(dev) · \(slot)"
    }

    private var gpuPowerHelp: String {
        let pct: String = {
            guard let a = store.dgpuPowerAvg, let l = store.dgpuPowerLimit, l > 1 else { return "—" }
            return String(format: "%.0f%%", min(999, a / l * 100))
        }()
        return "dGPU 功耗（RUSD 功率块）\n"
             + "主数字 \(wattText(store.dgpuPowerAvg))（驱动自算 8 拍环均值）\n"
             + "瞬时 \(wattText(store.dgpuPowerInstant))"
             + " · 功耗墙 \(wattText(store.dgpuPowerLimit))（已用 \(pct)）"
    }

    private func wattText(_ w: Double?) -> String {
        guard let w else { return "—" }
        return "\(Int(w.rounded())) W"
    }

    private var dgpuHint: String? {
        if !store.dgpuAvailable {
            return "未找到 NVAccel 服务 —— 驱动未加载或版本太旧，dGPU 利用率不可用。"
        }
        if !store.dgpuReported {
            return "NVAccel 在，但这一拍没有利用率键：驱动查询失败，或样本超过 5 秒没更新。"
        }
        return nil
    }

    private var dgpuInfo: [String: Any] {
        store.gpus.first { (BackendService.string($0, "bus") ?? "") == "PCIe" } ?? [:]
    }

    private var igpuInfo: [String: Any] {
        store.gpus.first { (BackendService.string($0, "bus") ?? "") != "PCIe" } ?? [:]
    }

    private var igpuName: String {
        let n = BackendService.string(igpuInfo, "name") ?? ""
        return n.isEmpty ? "Intel GPU" : n
    }

    private var igpuStatEntry: [String: Any] {
        let stats = (BackendService.array(store.overview, "gpu_stats") as? [[String: Any]]) ?? []
        if let intel = stats.first(where: {
            (BackendService.string($0, "io_class") ?? "").localizedCaseInsensitiveContains("Intel")
        }) { return intel }
        return stats.first ?? [:]
    }

    private static func parseSize(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let digits = t.filter { "0123456789.".contains($0) }
        guard let num = Double(digits), num > 0 else { return nil }
        if t.uppercased().contains("TB") { return Int(num * 1e12) }
        if t.uppercased().contains("GB") { return Int(num * 1e9) }
        if t.uppercased().contains("MB") { return Int(num * 1e6) }
        if t.uppercased().contains("KB") { return Int(num * 1e3) }
        return Int(num)
    }

    private func pstateText(_ mask: Int?) -> String {
        guard let m = mask else { return "—" }
        switch m {
        case 0: return "—"
        case 0x1: return "P0"
        case 0x2: return "P1"
        case 0x4: return "P2"
        case 0x8: return "P3"
        case 0x10: return "P4"
        case 0x20: return "P5"
        case 0x40: return "P6"
        case 0x80: return "P7"
        case 0x100: return "P8"
        case 0x200: return "P9"
        case 0x400: return "P10"
        case 0x800: return "P11"
        case 0x1000: return "P12"
        default: return String(format: "0x%X", m)
        }
    }

    private func throttleText(_ mask: Int) -> String {
        let bits: [(Int, String)] = [
            (0, "GPU 空闲"), (1, "应用限频"), (2, "软件功耗墙"), (3, "硬件降频"),
            (4, "同步加速"), (5, "软件温度保护"), (6, "硬件温度保护"), (7, "硬件功耗刹车"),
            (8, "显示时钟"), (9, "主板限制"), (10, "可靠性"),
        ]
        var out: [String] = []
        for (b, name) in bits where ((mask >> b) & 1) == 1 { out.append(name) }
        return out.isEmpty ? "未知" : out.joined(separator: " / ")
    }

    // MARK: - 内存

    private var memCard: some View {
        let total = BackendService.double(store.memory, "total") ?? 0
        let used = BackendService.double(store.memory, "used") ?? 0
        let pct = BackendService.double(store.memory, "percent") ?? 0
        let d = store.memDetail
        let app = BackendService.double(d, "app") ?? 0
        let wired = BackendService.double(d, "wired") ?? 0
        let comp = BackendService.double(d, "compressed") ?? 0
        let activeMem = BackendService.double(d, "active") ?? 0
        let swap = BackendService.dict(d, "swap") ?? [:]
        let swapUsed = BackendService.double(swap, "used") ?? 0
        let swapTotal = BackendService.double(swap, "total") ?? 0
        let other = max(0, total - app - wired - comp - swapUsed)
        let pressure: (String, Color) = {
            if pct >= 90 { return ("偏高", Theme.amber) }
            if swapTotal > 0, swapUsed / swapTotal > 0.6 { return ("偏高", Theme.amber) }
            return ("正常", Theme.green)
        }()
        return Card(title: "内存",
                    contentPadding: 16,
                    badge: {
                        Text("\(Fmt.bytes(total)) 物理内存")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    },
                    trailing: { Chip(text: "实时", color: Theme.purple) }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(format: "%.1f", pct))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(SkyCCMTheme.heroTextGradient)
                    Text("%")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim2)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(Fmt.bytes(used)) / \(Fmt.bytes(total))")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                        Text("已用 / 系统可见")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.dim2)
                    }
                }
                .frame(minHeight: 34)

                sparkBox("内存占用 · 60 秒") {
                    HistoryCurve(hist: store.hist, key: "mem", color: Theme.purple,
                                 maxValue: 100, minValue: 0)
                }
                .frame(minHeight: 34, maxHeight: .infinity)

                StackedBar(segments: [
                    ("应用", app, Theme.blue),
                    ("联动", wired, Theme.cyan),
                    ("压缩", comp, Theme.purple),
                    ("交换", swapUsed, Theme.amber),
                    ("其他", other, Theme.dim2),
                ], height: 10)

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    legendItem("应用", app, Theme.blue)
                    legendItem("联动", wired, Theme.cyan)
                    legendItem("压缩", comp, Theme.purple)
                    legendItem("交换", swapUsed, Theme.amber)
                    Spacer(minLength: 4)
                    Text("压力：\(pressure.0)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(pressure.1)
                        .lineLimit(1)
                }

                HStack(spacing: 0) {
                    memCell("应用内存", Fmt.bytes(app))
                    memCellDivider
                    memCell("活跃内存", Fmt.bytes(activeMem))
                    memCellDivider
                    memCell("已压缩", Fmt.bytes(comp))
                    memCellDivider
                    memCell("交换使用", Fmt.bytes(swapUsed))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(panelBg)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var panelBg: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.025))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7))
    }

    private func metricPill(icon: String, text: String, color: Color, help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(text)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.11), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.7))
        .lineLimit(1)
        .fixedSize()
        .help(help)
    }

    private func sparkBox<Content: View>(_ label: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Color.primary.opacity(0.032),
                                              Color.primary.opacity(0.012)],
                                     startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
            // 曲线从标签下方开始画，避免线条穿过「XX · 60 秒」文字。
            content()
                .padding(.top, 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(Theme.dim2)
                .padding(.horizontal, 8)
                .padding(.top, 3)
                .padding(.bottom, 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func legendItem(_ name: String, _ v: Double, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 6, height: 6)
            Text("\(name) \(Fmt.bytes(v))")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var memCellDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 1, height: 26)
            .padding(.horizontal, 10)
    }

    private func memCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 网络

    private var netCard: some View {
        let down = BackendService.double(store.net, "down_kbs") ?? 0
        let up = BackendService.double(store.net, "up_kbs") ?? 0
        let ifs = (BackendService.array(store.net, "interfaces") as? [[String: Any]]) ?? []
        let nonLoop = ifs.filter { !(BackendService.bool($0, "loopback") ?? false) }
        let active = nonLoop.filter { BackendService.bool($0, "up") ?? false }
        let primary = active.first(where: {
            !((BackendService.array($0, "ipv4") as? [String]) ?? []).isEmpty
        }) ?? active.first ?? nonLoop.first
        let primaryName = primary.flatMap { BackendService.string($0, "name") } ?? "无活动接口"
        let wifiOn = BackendService.bool(wifi, "available") ?? false
        return Card(title: "网络",
                    contentPadding: 16,
                    badge: {
                        Text(wifiOn ? "\(primaryName) · Wi-Fi" : primaryName)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    },
                    trailing: { Chip(text: "\(active.count) 个活动接口", color: Theme.cyan) }) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    rateTile("下行速率", down, Theme.cyan, "arrow.down")
                    rateTile("上行速率", up, Theme.purple, "arrow.up")
                }

                sparkBox("上下行 · 60 秒") {
                    ZStack {
                        HistoryCurve(hist: store.hist, key: "up", color: Theme.purple)
                        HistoryCurve(hist: store.hist, key: "down", color: Theme.cyan)
                    }
                }
                .frame(minHeight: 42, maxHeight: .infinity)

                if let p = primary {
                    primaryIfaceRow(p, totalCount: nonLoop.count, all: nonLoop)
                } else {
                    Text("无活动接口")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .background(panelBg)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func rateTile(_ label: String, _ kbs: Double, _ tint: Color, _ icon: String) -> some View {
        let parts = Fmt.rate(kbs).split(separator: " ", maxSplits: 1).map(String.init)
        let num = parts.first ?? "0"
        let unit = parts.count > 1 ? parts[1] : "KB/s"
        return HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.15))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(tint.opacity(0.26), lineWidth: 0.7)
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.dim2)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(num)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(unit)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBg)
    }

    private func primaryIfaceRow(_ it: [String: Any], totalCount: Int,
                                 all: [[String: Any]]) -> some View {
        let name = BackendService.string(it, "name") ?? "—"
        let ip = ((BackendService.array(it, "ipv4") as? [String]) ?? []).first ?? "—"
        let up = BackendService.bool(it, "up") ?? false
        let recv = BackendService.double(it, "recv") ?? 0
        let sent = BackendService.double(it, "sent") ?? 0
        return HStack(spacing: 7) {
            Circle()
                .fill(up ? Theme.green : Theme.dim2)
                .frame(width: 6, height: 6)
            Text(name)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
            Text(ip)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Spacer(minLength: 4)
            Text("↓ \(Fmt.bytes(recv)) · ↑ \(Fmt.bytes(sent))")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if totalCount > 1 {
                Button {
                    showAllInterfaces = true
                } label: {
                    Text("全部 \(totalCount) 个接口 ›")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Theme.blue.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.blue.opacity(0.24), lineWidth: 0.7))
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAllInterfaces, arrowEdge: .bottom) {
                    interfacePopover(all)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBg)
    }

    private func interfacePopover(_ list: [[String: Any]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("网络接口")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Spacer()
                Text("\(list.count) 个")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim2)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            Divider().overlay(Theme.line)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.offset) { idx, it in
                        ifRow(it)
                        if idx < list.count - 1 {
                            Rectangle().fill(Color.primary.opacity(0.06))
                                .frame(height: 1)
                                .padding(.horizontal, 10)
                        }
                    }
                }
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 350)
    }

    private func ifRow(_ it: [String: Any]) -> some View {
        let name = BackendService.string(it, "name") ?? "—"
        let ip = ((BackendService.array(it, "ipv4") as? [String]) ?? []).first ?? "—"
        let up = BackendService.bool(it, "up") ?? false
        return HStack(spacing: 7) {
            Circle().fill(up ? Theme.green : Theme.dim2).frame(width: 6, height: 6)
            Text(name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.txt)
            Text(ip).font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.dim2).lineLimit(1)
            Spacer(minLength: 0)
            Text("↓\(Fmt.rate(BackendService.double(it, "down_kbs")))  ↑\(Fmt.rate(BackendService.double(it, "up_kbs")))")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(Theme.dim2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var wifi: [String: Any] { BackendService.dict(store.overview, "wifi") ?? [:] }

    // MARK: - 取值（CPU / 核心温度）

    private static var brandCleanMemo: (raw: String, out: String)?
    private var cpuBrandClean: String {
        let raw = BackendService.string(store.cpu, "brand") ?? "—"
        if Self.brandCleanMemo?.raw == raw { return Self.brandCleanMemo!.out }
        var out = raw
            .replacingOccurrences(of: "Intel(R) Core(TM) ", with: "")
            .replacingOccurrences(of: " CPU", with: "")
            .trimmingCharacters(in: .whitespaces)
        if let r = out.range(of: " @ ") { out = String(out[..<r.lowerBound]) }
        Self.brandCleanMemo = (raw, out)
        return out
    }

    private var freqNote: String {
        if let mhz = BackendService.double(store.cpu, "freq_cur_mhz"), mhz > 0 {
            return MenuBarMonitors.compactMHz(mhz)
        }
        let base = BackendService.double(store.cpu, "freq_base_mhz") ?? 0
        return base > 0 ? String(format: "%.2fGHz", base / 1000) : "—"
    }

    private var coreTemps: [[String: Any]] {
        (BackendService.array(store.sensors, "cores") as? [[String: Any]]) ?? []
    }

    private var packageTempsHelp: String {
        let pkg = (BackendService.array(store.sensors, "package") as? [[String: Any]]) ?? []
        guard !pkg.isEmpty else { return "SMC 封装温度不可用" }
        let parts = pkg.map { p in
            "\(BackendService.string(p, "name") ?? "—") "
                + String(format: "%.1f℃", BackendService.double(p, "celsius") ?? 0)
        }
        return "封装 / 接近温度（SMC）：\n" + parts.joined(separator: " · ")
    }

    private var freqHelp: String {
        let base = BackendService.double(store.cpu, "freq_base_mhz") ?? 0
        let baseText = base > 0 ? String(format: "%.2fGHz", base / 1000) : "—"
        return "CPU 实时运行频率（IA32_PERF_STATUS），随负载与睿频变化；\n"
            + "读数不可用时回落到标称基频 \(baseText)。"
    }

    private func powerHelp(_ p: (watts: Double?, stale: Bool, ageMs: Int)) -> String {
        let base = "CPU 封装功耗（SMC PCPT）"
        guard p.stale else { return base }
        let age = Double(p.ageMs) / 1000
        return base + String(format: "（SMC 这一拍未更新，显示 %.1f 秒前实测值）", age)
    }

    private func loadText(_ load: [Double]) -> String {
        guard !load.isEmpty else { return "—" }
        return load.prefix(3).map { String(format: "%.2f", $0) }.joined(separator: " / ")
    }

    private func loadHelp(_ load: [Double]) -> String {
        guard load.count >= 3 else { return "系统负载（1 / 5 / 15 分钟均值）" }
        return "系统负载均值（load average），不是 CPU 占用率。\n"
            + "1 分钟 \(String(format: "%.2f", load[0]))　"
            + "5 分钟 \(String(format: "%.2f", load[1]))　"
            + "15 分钟 \(String(format: "%.2f", load[2]))"
    }

    // MARK: - 电池

    private var cycleAvailable: Bool {
        if let b = store.battery["cycle_count_available"] as? Bool { return b }
        return (BackendService.int(store.battery, "cycle_count") ?? 0) > 0
    }

    private var cycleValueText: String {
        let c = BackendService.int(store.battery, "cycle_count") ?? 0
        let design = BackendService.int(store.battery, "design_cycle_count") ?? 0
        if cycleAvailable { return design > 0 ? "\(c) / \(design) 次" : "\(c) 次" }
        return design > 0 ? "— / \(design) 次" : "—"
    }

    private var healthPercent: Double? {
        if let h = BackendService.double(store.battery, "health_percent"), h > 0 { return h }
        guard let maxCap = BackendService.int(store.battery, "max_capacity"),
              let design = BackendService.int(store.battery, "design_capacity"),
              design > 0, maxCap > 0 else { return nil }
        return Double(maxCap) / Double(design) * 100
    }

    private var healthColor: Color {
        guard let h = healthPercent else { return Theme.txt }
        return h >= 80 ? Theme.green : (h >= 60 ? Theme.amber : Theme.red)
    }

    private var capacityWhText: String {
        let mv = BackendService.double(store.battery, "voltage_mv") ?? 0
        let maxCap = BackendService.int(store.battery, "max_capacity") ?? 0
        let design = BackendService.int(store.battery, "design_capacity") ?? 0
        if mv > 0, maxCap > 0, design > 0 {
            let v = mv / 1000
            return String(format: "%.1f / %.1f Wh",
                          v * Double(maxCap) / 1000, v * Double(design) / 1000)
        }
        if design > 0 { return "\(maxCap) / \(design) mAh" }
        return maxCap > 0 ? "\(maxCap) mAh" : "—"
    }

    private var batteryCard: some View {
        let pct = BackendService.double(store.battery, "percent") ?? 0
        let state = BackendService.string(store.battery, "state") ?? "—"
        let mv = BackendService.double(store.battery, "voltage_mv") ?? 0
        let ma = BackendService.double(store.battery, "amperage_ma") ?? 0
        let aText: String = abs(ma) >= 1000
            ? String(format: "%.2f A", ma / 1000)
            : String(format: "%.0f mA", ma)
        return Card(title: "电池",
                    contentPadding: 16,
                    badge: {
                        Text("内置锂电池")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                    },
                    trailing: {
                        Chip(text: state, color: state.contains("充电") ? Theme.green : Theme.blue)
                    }) {
            HStack(alignment: .top, spacing: 12) {
                // 电池图形直接放在卡片底色上（无背板面板）
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.primary.opacity(0.25))
                        .frame(width: 20, height: 5)
                    ZStack {
                        GeometryReader { geo in
                            let inner = max(4, geo.size.height - 8)
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill((pct > 20 ? Theme.green : Theme.red)
                                        .skyHueGradient(startPoint: .top, endPoint: .bottom))
                                    .frame(height: max(6, inner * min(max(pct, 0), 100) / 100))
                            }
                            .padding(4)
                        }
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1.5)
                        Text("\(Int(pct))%")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: 86)
                    .frame(maxHeight: .infinity)
                }
                .frame(width: 90)
                .frame(maxHeight: .infinity)
                .padding(.top, 2)

                VStack(spacing: 7) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 7),
                                        GridItem(.flexible(), spacing: 7)], spacing: 7) {
                        battMiniCell("电压", String(format: "%.1f V", mv / 1000))
                        battMiniCell("电流", aText)
                        battMiniCell("功率", Fmt.watts(BackendService.double(store.battery, "power_w")))
                        battMiniCell("温度", String(format: "%.0f℃",
                                                    BackendService.double(store.battery, "temperature_c") ?? 0))
                    }
                    VStack(spacing: 0) {
                        battDetailRow("循环次数", cycleValueText, Theme.txt)
                        battDetailRow("电池健康",
                                      healthPercent.map { String(format: "%.1f%%", $0) } ?? "—",
                                      healthColor)
                        battDetailRow("满充容量", capacityWhText, Theme.txt)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(panelBg)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func battMiniCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBg)
    }

    private func battDetailRow(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Theme.dim2)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}

/// Grid 单元格内撑满——同一行卡片等高、同列等宽的关键
extension View {
    /// 2.7.1：只撑宽，不再撑高。
    /// 之前用 maxHeight: .infinity 会把同一行每张卡都拉到最高那张的高度，
    /// 于是「风扇 / 电池 / 本机」这类内容少的卡下面会空出一大片（用户反馈的大空）。
    /// 现在卡片高度跟着内容走，行内对齐顶部，允许留小空。
    @ViewBuilder func gridEqual() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
