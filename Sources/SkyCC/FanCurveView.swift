import SwiftUI

private enum FanCurvePalette {
    static let cpu = Color(hex: 0x3987e5)
    static let gpu = Color(hex: 0xd95926)
}

/// NUCtool 风格固定节点曲线图：15 个固定温度节点（30–100°C，每 5°C 一格），
/// 仅允许纵向拖动调节 0–100% 转速；不横向拖温度、不增删节点。
struct FixedFanCurveGraph: View {
    @Binding var values: [Int]
    var color: Color
    var currentTemp: Int
    var height: CGFloat = 196
    var onCommit: () -> Void = {}

    @State private var dragIndex: Int? = nil
    @State private var hoverIndex: Int? = nil

    private let temps = FanCurveConfig.fixedTemps
    private let padLeft: CGFloat = 32
    private let padRight: CGFloat = 8
    private let padTop: CGFloat = 10
    private let padBottom: CGFloat = 21

    private func value(_ i: Int) -> Int {
        guard i >= 0, i < values.count else { return 0 }
        return min(100, max(0, values[i]))
    }

    private func plotRect(in size: CGSize) -> CGRect {
        CGRect(x: padLeft,
               y: padTop,
               width: max(1, size.width - padLeft - padRight),
               height: max(1, size.height - padTop - padBottom))
    }

    private func x(_ temp: Int, in rect: CGRect) -> CGFloat {
        let lo = temps.first ?? FanCurveConfig.tempMin
        let hi = temps.last ?? FanCurveConfig.tempMax
        let span = max(1, hi - lo)
        return rect.minX + CGFloat(temp - lo) / CGFloat(span) * rect.width
    }

    private func y(_ percent: Int, in rect: CGRect) -> CGFloat {
        rect.minY + (1 - CGFloat(min(100, max(0, percent))) / 100) * rect.height
    }

    private func percent(atY yy: CGFloat, in rect: CGRect) -> Int {
        let frac = 1 - (yy - rect.minY) / rect.height
        return min(100, max(0, Int((frac * 100).rounded())))
    }

    private func interpolatedPercent(at temp: Int) -> Int {
        guard let first = temps.first, let last = temps.last else { return 0 }
        if temp <= first { return value(0) }
        if temp >= last { return value(temps.count - 1) }
        for i in 0..<(temps.count - 1) {
            let a = temps[i], b = temps[i + 1]
            if temp >= a && temp <= b {
                let span = Double(b - a)
                let frac = span == 0 ? 0 : Double(temp - a) / span
                let v = Double(value(i)) + frac * Double(value(i + 1) - value(i))
                return min(100, max(0, Int(v.rounded())))
            }
        }
        return value(temps.count - 1)
    }

    private func nearestIndex(to loc: CGPoint, in rect: CGRect) -> Int? {
        var best: Int? = nil
        var bestD: CGFloat = 20
        for i in temps.indices {
            let px = x(temps[i], in: rect)
            let py = y(value(i), in: rect)
            let d = hypot(px - loc.x, py - loc.y)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        if best == nil,
           loc.x >= rect.minX - 10, loc.x <= rect.maxX + 10,
           loc.y >= rect.minY - 10, loc.y <= rect.maxY + 10 {
            let frac = (loc.x - rect.minX) / max(1, rect.width)
            let idx = min(temps.count - 1, max(0, Int((frac * CGFloat(temps.count - 1)).rounded())))
            if abs(x(temps[idx], in: rect) - loc.x) <= 10 { best = idx }
        }
        return best
    }

    var body: some View {
        GeometryReader { geo in
            let rect = plotRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.panel2.opacity(0.32))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Theme.line.opacity(0.45), lineWidth: 0.7)
                    )

                Canvas { context, size in
                    draw(context: &context, size: size, rect: rect)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(dragGesture(rect: rect))
                .onContinuousHover { phase in
                    guard dragIndex == nil else { return }
                    switch phase {
                    case .active(let loc):
                        hoverIndex = nearestIndex(to: loc, in: rect)
                    case .ended:
                        hoverIndex = nil
                    }
                }

                if let idx = dragIndex ?? hoverIndex, idx < temps.count {
                    tooltip(idx: idx, rect: rect, width: geo.size.width)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: height)
    }

    private func tooltip(idx: Int, rect: CGRect, width: CGFloat) -> some View {
        let px = x(temps[idx], in: rect)
        let py = y(value(idx), in: rect)
        let tipX = min(max(px, 36), max(36, width - 36))
        let tipY = max(py, 24)
        return HStack(spacing: 4) {
            Text("\(temps[idx])°C").foregroundStyle(Theme.dim)
            Text("\(value(idx))%").foregroundStyle(Theme.txt)
        }
        .font(.system(size: 10).monospacedDigit())
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
        )
        .position(x: tipX, y: tipY - 19)
        .allowsHitTesting(false)
    }

    private func dragGesture(rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                if dragIndex == nil {
                    guard let idx = nearestIndex(to: g.startLocation, in: rect) else { return }
                    dragIndex = idx
                }
                guard let idx = dragIndex, idx < values.count else { return }
                let p = percent(atY: g.location.y, in: rect)
                if values[idx] != p {
                    var next = values
                    while next.count < temps.count { next.append(0) }
                    next[idx] = p
                    values = Array(next.prefix(temps.count))
                }
            }
            .onEnded { _ in
                guard dragIndex != nil else { return }
                dragIndex = nil
                onCommit()
            }
    }

    // MARK: Canvas 绘制

    private func draw(context: inout GraphicsContext, size: CGSize, rect: CGRect) {
        drawGrid(&context, rect: rect)
        drawCurrentTemp(&context, rect: rect)
        drawCurve(&context, rect: rect)
        drawPoints(&context, rect: rect)
    }

    private func drawGrid(_ ctx: inout GraphicsContext, rect: CGRect) {
        for v in stride(from: 0, through: 100, by: 25) {
            let yy = y(v, in: rect)
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: yy))
            path.addLine(to: CGPoint(x: rect.maxX, y: yy))
            ctx.stroke(path,
                       with: .color(Theme.line.opacity(v == 0 ? 0.55 : 0.32)),
                       lineWidth: 0.6)
            if v == 0 || v == 50 || v == 100 {
                let label = Text("\(v)%")
                    .font(.system(size: 8.5))
                    .foregroundColor(Theme.dim2.opacity(0.9))
                ctx.draw(label,
                         at: CGPoint(x: rect.minX - 6, y: yy),
                         anchor: .trailing)
            }
        }
        for t in stride(from: FanCurveConfig.tempMin,
                        through: FanCurveConfig.tempMax, by: 10) {
            let xx = x(t, in: rect)
            var path = Path()
            path.move(to: CGPoint(x: xx, y: rect.minY))
            path.addLine(to: CGPoint(x: xx, y: rect.maxY))
            ctx.stroke(path, with: .color(Theme.line.opacity(0.22)), lineWidth: 0.6)
        }
        for (i, t) in temps.enumerated() where i % 2 == 0 {
            let label = Text("\(t)°")
                .font(.system(size: 8.5))
                .foregroundColor(Theme.dim2.opacity(0.85))
            ctx.draw(label,
                     at: CGPoint(x: x(t, in: rect), y: rect.maxY + 4),
                     anchor: .top)
        }
    }

    private func drawCurrentTemp(_ ctx: inout GraphicsContext, rect: CGRect) {
        guard currentTemp > 0 else { return }
        let t = min(FanCurveConfig.tempMax, max(FanCurveConfig.tempMin, currentTemp))
        let xx = x(t, in: rect)
        var line = Path()
        line.move(to: CGPoint(x: xx, y: rect.minY))
        line.addLine(to: CGPoint(x: xx, y: rect.maxY))
        ctx.stroke(line,
                   with: .color(color.opacity(0.42)),
                   style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        let p = interpolatedPercent(at: t)
        let dotRect = CGRect(x: xx - 3.6, y: y(p, in: rect) - 3.6, width: 7.2, height: 7.2)
        ctx.fill(Path(ellipseIn: dotRect), with: .color(color))
        ctx.stroke(Path(ellipseIn: dotRect),
                   with: .color(Color.black.opacity(0.65)),
                   lineWidth: 1.2)
    }

    private func drawCurve(_ ctx: inout GraphicsContext, rect: CGRect) {
        let pts = temps.indices.map { i in
            CGPoint(x: x(temps[i], in: rect), y: y(value(i), in: rect))
        }
        let path = monotonePath(pts)
        var glow = ctx
        glow.addFilter(.shadow(color: color.opacity(0.30), radius: 3, x: 0, y: 0))
        glow.stroke(path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
    }

    private func drawPoints(_ ctx: inout GraphicsContext, rect: CGRect) {
        for i in temps.indices {
            let px = x(temps[i], in: rect)
            let py = y(value(i), in: rect)
            let active = dragIndex == i
            let hover = hoverIndex == i
            let r: CGFloat = active ? 5.2 : (hover ? 4.3 : 3.1)
            if active {
                let halo = CGRect(x: px - r - 2.2, y: py - r - 2.2,
                                  width: (r + 2.2) * 2, height: (r + 2.2) * 2)
                ctx.fill(Path(ellipseIn: halo), with: .color(Color.white.opacity(0.10)))
            }
            let dot = CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: dot), with: .color(color))
            ctx.stroke(Path(ellipseIn: dot),
                       with: .color(active ? Color.white.opacity(0.95) : Color.black.opacity(0.62)),
                       lineWidth: active ? 1.8 : 1.2)
        }
    }

    /// 单调三次插值（与 NUCtool / HTML 预览的 monotone cubic 一致）。
    private func monotonePath(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        guard pts.count > 1 else { return path }
        let n = pts.count
        var dx = [CGFloat](repeating: 1, count: n - 1)
        var slope = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(0.001, pts[i + 1].x - pts[i].x)
            slope[i] = (pts[i + 1].y - pts[i].y) / dx[i]
        }
        var m = [CGFloat](repeating: 0, count: n)
        m[0] = slope[0]
        m[n - 1] = slope[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                if slope[i - 1] * slope[i] <= 0 {
                    m[i] = 0
                } else {
                    let w1 = 2 * dx[i] + dx[i - 1]
                    let w2 = dx[i] + 2 * dx[i - 1]
                    m[i] = (w1 + w2) / (w1 / slope[i - 1] + w2 / slope[i])
                }
            }
        }
        for i in 0..<(n - 1) {
            let h = dx[i] / 3
            let cp1 = CGPoint(x: pts[i].x + h, y: pts[i].y + m[i] * h)
            let cp2 = CGPoint(x: pts[i + 1].x - h, y: pts[i + 1].y - m[i + 1] * h)
            path.addCurve(to: pts[i + 1], control1: cp1, control2: cp2)
        }
        return path
    }
}

/// 单张风扇曲线卡片（CPU / GPU / QC71 单风扇共用）。
private struct FanCurveChartCard: View {
    let title: String
    let detail: String
    var color: Color = FanCurvePalette.cpu
    let currentTemp: Int
    @Binding var values: [Int]
    var chartHeight: CGFloat = 196
    var following: Bool = false
    var onCommit: () -> Void = {}

    private var readout: (temp: String, percent: String) {
        guard currentTemp > 0 else { return ("--°C", "--%") }
        let pts = FanCurveConfig.fixedPoints(fromPercents: values)
        let p = FanCurveConfig.percent(for: currentTemp, in: pts)
        return ("\(currentTemp)°C", "\(p)%")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .shadow(color: color.opacity(0.45), radius: 3)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text(readout.temp)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.dim)
                    Text("→")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                    Text(readout.percent)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(color)
                    if following {
                        Text("跟随 CPU")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.dim2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(Theme.line.opacity(0.7), lineWidth: 0.6))
                    }
                }
                .lineLimit(1)
            }
            .frame(height: 21)

            FixedFanCurveGraph(values: $values,
                               color: color,
                               currentTemp: currentTemp,
                               height: chartHeight,
                               onCommit: onCommit)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.024))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.line.opacity(0.65), lineWidth: 0.8)
        )
        .opacity(following ? 0.75 : 1)
    }
}

/// 风扇曲线编辑器（X15 双图 / QC71 单图）。
///
/// - 固定 15 个温度节点（30–100°C，每 5°C 一格），只允许纵向拖 0–100% 转速；
/// - X15：CPU / GPU 两张图并排，带「双风扇独立控制」开关，点「应用曲线」写入两张 EC 表；
/// - QC71：单张图，工具栏保留温度源（最大/CPU/GPU），应用后按曲线换算 EC 0–7 档运行。
/// - 编辑全部落在本地草稿 `draft`，只做防丢落盘；点「应用曲线」才提交并激活。
struct FanCurveView: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store

    @State private var draft: FanCurveConfig = (FanCurveStore.load() ?? .default)
    @State private var dirty = false
    @State private var note: String?

    private var curveSnap: [String: Any] { BackendService.dict(store.fan, "curve") ?? [:] }
    private var ctrlActive: Bool { (curveSnap["active"] as? Bool) ?? false }
    private var ctrlTemp: Int { (curveSnap["current_temp"] as? NSNumber)?.intValue ?? 0 }
    private var ctrlCPUTemp: Int {
        (curveSnap["current_temp_cpu"] as? NSNumber)?.intValue ?? ctrlTemp
    }
    private var ctrlGPUTemp: Int {
        (curveSnap["current_temp_gpu"] as? NSNumber)?.intValue ?? 0
    }
    private var ctrlLevel: Int { (curveSnap["current_level"] as? NSNumber)?.intValue ?? 0 }
    private var x15Table: Bool { (curveSnap["x15_table"] as? Bool) ?? false }
    private var isX15: Bool { PlatformSupport.isX15 }

    private func parsePoints(_ raw: Any?) -> [FanCurvePoint]? {
        guard let arr = raw as? [[String: Any]] else { return nil }
        var parsed: [FanCurvePoint] = []
        for d in arr {
            guard let t = (d["temp"] as? NSNumber)?.intValue,
                  (FanCurveConfig.tempMin...FanCurveConfig.tempMax).contains(t) else { continue }
            let pct: Int
            if let p = (d["percent"] as? NSNumber)?.intValue {
                pct = p
            } else if let l = (d["level"] as? NSNumber)?.intValue,
                      (0...FanCurveConfig.levelMax).contains(l) {
                pct = Int((Double(l) * 100.0 / Double(FanCurveConfig.levelMax)).rounded())
            } else {
                continue
            }
            parsed.append(FanCurvePoint(temp: t, percent: pct))
        }
        return parsed.count >= 2 ? FanCurveConfig.fixedPoints(resampling: parsed) : nil
    }

    /// 运行中的曲线配置：优先用 helper 回报值，拿不到退回磁盘上最后编辑。
    private var ctrlConfig: FanCurveConfig {
        var c = FanCurveStore.load() ?? .default
        if let src = curveSnap["source"] as? String { c.source = src }
        if let fs = (curveSnap["failsafe_temp"] as? NSNumber)?.intValue { c.failsafeTemp = fs }
        if let parsed = parsePoints(curveSnap["points"]) { c.points = parsed }
        if let gpuParsed = parsePoints(curveSnap["gpu_points"]) { c.gpuPoints = gpuParsed }
        if let indep = curveSnap["independent"] as? Bool { c.independent = indep }
        c = c.normalizedFixed()
        if isX15 { c.gpuPoints = c.effectiveGpuPoints }
        return c
    }

    private func normalizedDraft() -> FanCurveConfig {
        var c = draft.normalizedFixed()
        if isX15 {
            if c.gpuPoints == nil { c.gpuPoints = c.points }
            if c.independent == nil { c.independent = true }
        }
        return c
    }

    private func persistDraftLocal() {
        FanCurveStore.save(normalizedDraft())
    }

    private func syncFromBackendIfClean() {
        if !dirty {
            draft = ctrlConfig
            note = nil
        } else {
            draft = normalizedDraft()
        }
    }

    private func setPercents(cpu: Bool, _ newValues: [Int]) {
        var c = normalizedDraft()
        let fixed = FanCurveConfig.fixedPoints(fromPercents: newValues)
        if cpu {
            c.points = fixed
            if !c.isIndependent { c.gpuPoints = fixed }
        } else {
            c.gpuPoints = fixed
            if !c.isIndependent { c.points = fixed }
        }
        draft = c
        dirty = true
        note = nil
    }

    private func toggleIndependent(_ on: Bool) {
        var c = normalizedDraft()
        c.independent = on
        if !on { c.gpuPoints = c.points }
        draft = c
        dirty = true
        note = nil
        persistDraftLocal()
    }

    private func setSource(_ v: String) {
        var c = normalizedDraft()
        c.source = v
        draft = c
        dirty = true
        note = nil
        persistDraftLocal()
    }

    private func resetDefaults() {
        var c = normalizedDraft()
        c.points = FanCurveConfig.fixedPoints(fromPercents: FanCurveConfig.defaultCPUPercent)
        if isX15 {
            c.gpuPoints = FanCurveConfig.fixedPoints(fromPercents: FanCurveConfig.defaultGPUPercent)
            c.independent = true
        }
        draft = c
        dirty = true
        note = nil
        persistDraftLocal()
    }

    private func applyDraft() async {
        let cfg = normalizedDraft()
        draft = cfg
        FanCurveStore.save(cfg)
        let r = await backend.post("/api/fan", curveBody(cfg))
        dirty = false
        if r["ok"] as? Bool == true {
            note = isX15 ? "已写入 EC 双风扇表（CPU / GPU 各自按曲线闭环）"
                         : "已应用：曲线模式已激活，随温度自动调速"
        } else {
            note = "应用失败：\(BackendService.string(r, "error") ?? "未知")"
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func curveBody(_ c: FanCurveConfig) -> [String: Any] {
        var body: [String: Any] = [
            "mode": "curve",
            "source": c.source,
            "failsafe": c.failsafeTemp,
            "points": c.points.map {
                ["temp": $0.temp,
                 "percent": $0.percent,
                 "level": FanCurveConfig.hardwareLevel(percent: $0.percent)]
            },
        ]
        if isX15 {
            body["gpu_points"] = c.effectiveGpuPoints.map {
                ["temp": $0.temp,
                 "percent": $0.percent,
                 "level": FanCurveConfig.hardwareLevel(percent: $0.percent)]
            }
            body["independent"] = c.isIndependent
        }
        return body
    }

    private var cpuBinding: Binding<[Int]> {
        Binding(get: { draft.cpuPercents },
                set: { setPercents(cpu: true, $0) })
    }

    private var gpuBinding: Binding<[Int]> {
        Binding(get: { draft.gpuPercents },
                set: { setPercents(cpu: false, $0) })
    }

    private var independentBinding: Binding<Bool> {
        Binding(get: { draft.isIndependent },
                set: { toggleIndependent($0) })
    }

    private var sourceBinding: Binding<String> {
        Binding(get: { draft.source },
                set: { setSource($0) })
    }

    // MARK: 布局

    private var toolbar: some View {
        HStack(spacing: 8) {
            if isX15 {
                Toggle("", isOn: independentBinding)
                    .toggleStyle(SkyMSLookSwitchStyle())
                    .tint(Theme.cyan)
                    .labelsHidden()
                Text("双风扇独立控制")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                Text(draft.isIndependent ? "CPU / GPU 各写一张表" : "关闭后 GPU 跟随 CPU")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text("温度源")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                SegmentedPicker(
                    options: [("max", "最大"), ("cpu", "CPU"), ("gpu", "GPU")],
                    selection: sourceBinding,
                    compact: true)
                    .frame(width: 148)
            }
            Spacer(minLength: 8)
            dirtyPill
            Button("恢复默认") { resetDefaults() }
                .buttonStyle(SkyMSLookSecondaryButtonStyle())
            Button("应用曲线") {
                Task { await applyDraft() }
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(!dirty)
        }
    }

    private var dirtyPill: some View {
        Text(dirty ? "有未应用修改" : "已同步")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(dirty ? Theme.amber : Theme.dim2)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(dirty ? Theme.amber.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                Capsule().strokeBorder(
                    dirty ? Theme.amber.opacity(0.30) : Theme.line.opacity(0.6),
                    lineWidth: 0.7)
            )
            .lineLimit(1)
    }

    private var charts: some View {
        Group {
            if isX15 {
                HStack(alignment: .top, spacing: 10) {
                    FanCurveChartCard(
                        title: "CPU 风扇",
                        detail: "EC 0F00",
                        color: FanCurvePalette.cpu,
                        currentTemp: ctrlCPUTemp,
                        values: cpuBinding,
                        chartHeight: 196,
                        onCommit: persistDraftLocal)
                    FanCurveChartCard(
                        title: "GPU 风扇",
                        detail: "EC 0F30",
                        color: FanCurvePalette.gpu,
                        currentTemp: ctrlGPUTemp,
                        values: gpuBinding,
                        chartHeight: 196,
                        following: !draft.isIndependent,
                        onCommit: persistDraftLocal)
                }
            } else {
                FanCurveChartCard(
                    title: "系统风扇",
                    detail: "",
                    color: FanCurvePalette.cpu,
                    currentTemp: ctrlTemp,
                    values: cpuBinding,
                    chartHeight: 220,
                    onCommit: persistDraftLocal)
            }
        }
    }

    private var statusLine: some View {
        Group {
            if let note {
                Text(note)
                    .foregroundStyle(note.hasPrefix("应用失败") ? Theme.red : Theme.green)
                    .lineLimit(1)
            } else if ctrlActive {
                if x15Table {
                    Text("EC 硬件双表运行中 · CPU \(ctrlCPUTemp)°C / GPU \(ctrlGPUTemp)°C 各自闭环")
                        .foregroundStyle(Theme.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("实时：温度 \(ctrlTemp)°C → 档位 L\(ctrlLevel)")
                        .foregroundStyle(Theme.green)
                        .lineLimit(1)
                }
            } else {
                Text("曲线未激活（编辑后点「应用曲线」启动）")
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
    }

    private var footHint: String {
        isX15
            ? "15 个固定节点（30–100°C，每 5°C 一格）· 仅可纵向拖动转速 0–100%"
            : "15 个固定节点（30–100°C，每 5°C 一格）· 输出换算为 EC 0–7 档"
    }

    private var footer: some View {
        HStack(spacing: 8) {
            statusLine
            Spacer(minLength: 8)
            Text(footHint)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbar
            charts
            footer
        }
        .onAppear { syncFromBackendIfClean() }
    }
}