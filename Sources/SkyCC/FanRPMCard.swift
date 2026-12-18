import SwiftUI

/// 风扇卡片：两路全宽风扇行（圆环 + 实时转速 / 占空比），右侧大号数据右对齐。
struct FanRPMCard: View {
    @EnvironmentObject var store: MonitorStore

    var body: some View {
        let avail = BackendService.bool(store.fan, "available") ?? false
        return Card(title: "风扇 · SkyCCEC",
                    contentPadding: 12,
                    badge: {
                        Text("EC 风扇控制")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim2)
                    },
                    trailing: { Chip(text: fanModeText, color: Theme.blue) }) {
            if !avail {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.dim2)
                    Text(BackendService.string(store.fan, "hint") ?? "kext 未加载")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.dim)
                }
            } else {
                VStack(spacing: 8) {
                    fanRow(name: "CPU",
                           rpm: BackendService.int(store.live, "rpm_cpu") ?? 0,
                           temp: BackendService.double(store.live, "temp_cpu") ?? 0)
                    fanRow(name: "dGPU",
                           rpm: BackendService.int(store.live, "rpm_gpu") ?? 0,
                           temp: BackendService.double(store.live, "temp_gpu") ?? 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// 环色随绝对转速分档：<2500 绿、2500–3500 蓝、3500–4500 橙、4500+ 红。
    private func fanAccent(_ rpm: Int) -> Color {
        switch Double(rpm) {
        case ..<2500: return Theme.green
        case ..<3500: return Theme.blue
        case ..<4500: return Theme.amber
        default: return Theme.red
        }
    }

    private func fanRow(name: String, rpm: Int, temp: Double) -> some View {
        let progress = min(1.0, max(0.0, Double(rpm) / 6000.0))
        let accent = fanAccent(rpm)
        let duty = Int((progress * 100).rounded())
        return HStack(alignment: .center, spacing: 10) {
            SkyRingGauge(progress: progress, color: accent,
                         value: "\(rpm)", unit: "RPM", size: 54)
                .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 5) {
                Text("\(name) 风扇")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(rpm)")
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .layoutPriority(1)
                    Text("RPM")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.dim2)
                        .tracking(0.4)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.primary.opacity(0.075))
                .frame(width: 1, height: 36)

            HStack(spacing: 12) {
                fanMetric(label: "温度",
                          value: temp > 0 ? "\(Int(temp))℃" : "—",
                          color: temp > 0 ? store.tempColor(temp) : Theme.dim2)
                fanMetric(label: "占空比", value: "\(duty)%", color: accent)
            }
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7))
    }

    private func fanMetric(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var fanRowMode: String {
        switch BackendService.string(store.fan, "actual") ?? "" {
        case "normal": return "自动模式"
        case "boost": return "基准模式"
        case "custom": return "手动模式"
        case "curve": return "曲线模式"
        default: return "自动模式"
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
