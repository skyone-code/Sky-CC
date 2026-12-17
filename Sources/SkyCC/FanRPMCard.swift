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
                VStack(spacing: 10) {
                    fanRow(name: "CPU",
                           rpm: BackendService.int(store.live, "rpm_cpu") ?? 0,
                           temp: BackendService.int(store.live, "temp_cpu") ?? 0)
                    fanRow(name: "dGPU",
                           rpm: BackendService.int(store.live, "rpm_gpu") ?? 0,
                           temp: BackendService.int(store.live, "temp_gpu") ?? 0)
                }
            }
        }
    }

    /// 环色/进度条色随绝对转速分档：<2500 绿、2500–3500 蓝、3500–4500 橙、4500+ 红。
    private func fanAccent(_ rpm: Int) -> Color {
        switch Double(rpm) {
        case ..<2500: return Theme.green
        case ..<3500: return Theme.blue
        case ..<4500: return Theme.amber
        default: return Theme.red
        }
    }

    /// 单路风扇横条面板：名称 + 温度胶囊 / 大号转速 / 渐变负载条 / 占空与满速说明。
    /// 两路上下堆叠，内容自然撑满，无固定高度与中间空洞；窄宽度下只缩 RPM，不断行。
    private func fanRow(name: String, rpm: Int, temp: Int) -> some View {
        let progress = min(1.0, max(0.0, Double(rpm) / 6000.0))
        let accent = fanAccent(rpm)
        let tempColor = store.tempColor(Double(temp))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                    .fixedSize()
                Text("\(name) 风扇")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text("\(temp)℃")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tempColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(tempColor.opacity(0.13)))
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: -2) {
                    Text("转速")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(rpm)")
                            .font(.system(size: 27, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                        Text("RPM")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }

            MiniBar(value: progress, color: accent, height: 5, gradient: true)
                .animation(.easeInOut(duration: 0.5), value: rpm / 20)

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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyMSInnerPanel(radius: 12)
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