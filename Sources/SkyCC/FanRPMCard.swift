import SwiftUI

/// 风扇卡片：CPU / dGPU 双风扇信息面板 + 当前散热模式胶囊。
///
/// 3.0.4.5（2026-11-14 用户要求）：从「控制」页挪到「概览」页。
/// 2026-12-18（用户反馈）：原双大圆环对比电池卡显得太空，改为两块信息密度
/// 更高的内嵌面板（小进度环 + 大转速 + 温度胶囊 + 渐变负载条 + 占空/满速行），
/// 高度与电池卡对齐，不再留大片空白。
struct FanRPMCard: View {
    @EnvironmentObject var store: MonitorStore

    var body: some View {
        let avail = BackendService.bool(store.fan, "available") ?? false
        return Card(title: "风扇 · SkyCCEC",
                    trailing: { Chip(text: fanModeText, color: Theme.blue) }) {
            if !avail {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.dim2)
                    Text(BackendService.string(store.fan, "hint") ?? "kext 未加载")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.dim)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    fanPanel(name: "CPU",
                             rpm: BackendService.int(store.live, "rpm_cpu") ?? 0,
                             temp: BackendService.int(store.live, "temp_cpu") ?? 0)
                    fanPanel(name: "dGPU",
                             rpm: BackendService.int(store.live, "rpm_gpu") ?? 0,
                             temp: BackendService.int(store.live, "temp_gpu") ?? 0)
                }
            }
        }
    }

    /// 底环色（浅色用实灰、深色用半透深灰，保证两种外观都看得见）。
    private static let fanRingBase = Color(nsColor: NSColor(name: nil, dynamicProvider: { ap in
        (ap.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            ? NSColor(hex: 0x3a3b40).withAlphaComponent(0.45)
            : NSColor(hex: 0xaab1bb)
    }))

    /// 环色/进度条色随绝对转速分档：<2500 绿、2500–3500 蓝、3500–4500 橙、4500+ 红。
    private func fanAccent(_ rpm: Int) -> Color {
        switch Double(rpm) {
        case ..<2500: return Theme.green
        case ..<3500: return Theme.blue
        case ..<4500: return Theme.amber
        default: return Theme.red
        }
    }

    /// 单风扇信息面板：标题 + 温度胶囊 / 进度环 + 大转速 / 渐变负载条 + 占空/满速行。
    /// 宽度不足时自动切紧凑版（小环 + 两行转速单位），避免最窄窗口出现换行/截字。
    private func fanPanel(name: String, rpm: Int, temp: Int) -> some View {
        let progress = min(1.0, max(0.0, Double(rpm) / 6000.0))
        let accent = fanAccent(rpm)
        let tempColor = store.tempColor(Double(temp))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .fixedSize()
                Text("\(name) 风扇")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 2)
                Text("\(temp)℃")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tempColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(tempColor.opacity(0.13)))
            }

            ViewThatFits(in: .horizontal) {
                fanBody(progress: progress, accent: accent, rpm: rpm,
                        ring: 78, rpmSize: 27, unitInline: true)
                fanBody(progress: progress, accent: accent, rpm: rpm,
                        ring: 64, rpmSize: 21, unitInline: false)
            }

            Spacer(minLength: 0)

            MiniBar(value: progress, color: accent, height: 5, gradient: true)

            HStack(spacing: 4) {
                Text("占空 \(Int((progress * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("满速 6000 RPM")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 198, alignment: .topLeading)
        .skyMSInnerPanel(radius: 12)
    }

    /// 面板主体：宽版（环 + 右侧大转速 + 行内 RPM）/ 紧凑版（小环 + 转速与 RPM 两行）。
    private func fanBody(progress: Double, accent: Color, rpm: Int,
                         ring: CGFloat, rpmSize: CGFloat, unitInline: Bool) -> some View {
        let scale = ring / 78
        return HStack(alignment: .center, spacing: ring > 70 ? 10 : 7) {
            ZStack {
                Circle().stroke(Self.fanRingBase, lineWidth: ring > 70 ? 6 : 5.5)
                if progress > 0.004 {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(accent, style: StrokeStyle(lineWidth: ring > 70 ? 6 : 5.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .scaleEffect(x: -1)
                        .animation(.easeInOut(duration: 0.5), value: rpm / 20)
                }
                VStack(spacing: -1) {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 16 * scale, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                    Text("负载")
                        .font(.system(size: 8 * scale, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }
            }
            .frame(width: ring, height: ring)

            VStack(alignment: .leading, spacing: unitInline ? 1 : -1) {
                Text("转速")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
                if unitInline {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(rpm)")
                            .font(.system(size: rpmSize, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                        Text("RPM")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                } else {
                    Text("\(rpm)")
                        .font(.system(size: rpmSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text("RPM")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .tracking(0.6)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var fanModeText: String {
        // 2.7.10：两组分开显示 —— 功耗档（0x7AB 高半字节）+ 散热档（低半字节）。
        let power: String? = {
            switch BackendService.int(store.fan, "modeindex") {
            case 0x11: return "高性能"
            case 0x22: return "平衡"
            case 0x33: return "节能"
            default: return nil
            }
        }()
        let thermal: String? = {
            switch BackendService.int(store.fan, "thermal_level") {
            case 1: return "散热性能"
            case 2: return "散热标准"
            case 3: return "散热安静"
            default: return nil
            }
        }()
        if let p = power { return thermal.map { "\(p) · \($0)" } ?? p }
        switch BackendService.string(store.fan, "actual") ?? "" {
        case "normal": return thermal ?? "自动"
        case "boost": return "基准模式"
        case "custom": return "手动"
        case "curve": return "曲线"
        default: return thermal ?? "—"
        }
    }
}