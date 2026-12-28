import SwiftUI

/// 设备控制 →「音频增强」开关打开后，在「设备开关」卡下方展开的详情卡。
/// 左侧：四个官方音效模式 + 低音/细节/人声/环绕四项微调；
/// 右侧：10 段均衡器开关、预设与 10 个频段滑块。
struct AudioEnhanceCard: View {
    @ObservedObject var model: AudioEnhanceModel

    var body: some View {
        Card(title: "音频增强",
             icon: "waveform",
             tint: Theme.purple,
             contentPadding: 12,
             trailing: {
                 StatusPill(text: model.isOn ? "运行中" : "未启用",
                            color: model.isOn ? Theme.purple : Theme.dim,
                            dot: true)
             }) {
            VStack(alignment: .leading, spacing: 10) {
                statusStrip
                if let warning = model.signalWarning {
                    signalWarningBar(warning)
                }
                EqualHeightHStack(spacing: 10) {
                    tuningPanel
                    eqPanel
                }
            }
        }
    }

    // MARK: - 顶部状态条

    private var statusStrip: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.purple.opacity(0.16))
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Theme.purple.opacity(0.22), lineWidth: 0.8)
                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.purple)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.isOn ? "正在处理系统音频" : "音频增强未启用")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text("内建扬声器专用 · 插耳机 / 外接输出自动旁路")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.purple.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.purple.opacity(0.15), lineWidth: 0.8)
        )
    }

    /// tap 长时间收不到非零输入时的权限/信号自检提示。
    private func signalWarningBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.amber)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.txt)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("打开设置") {
                AudioCapturePermission.openPrivacySettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Theme.amber)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.amber.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.amber.opacity(0.28), lineWidth: 0.8)
        )
    }

    // MARK: - 音效调优

    private var tuningPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            panelHeader("音效调优", "模式、微调与动态增强")
            AutoLevelToggleRow(model: model)
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
            modePicker
            toneRow("低音 Bass", value: model.bass) { model.setTone(.bass, $0) }
            toneRow("细节 Detail", value: model.detail) { model.setTone(.detail, $0) }
            toneRow("人声 Voice", value: model.voice) { model.setTone(.voice, $0) }
            toneRow("环绕 Surround", value: model.surround) { model.setTone(.surround, $0) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .skyMSInnerPanel(radius: 11)
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(NUCMode.allCases) { mode in
                let selected = model.tuningMode == mode
                Button {
                    model.setTuningMode(mode)
                } label: {
                    Text(mode.title)
                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.txt : Theme.dim)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Theme.purple.opacity(0.30) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }

    private func toneRow(_ title: String,
                         value: Double,
                         onChange: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim)
                Spacer()
                Text("\(Int(value.rounded()))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.txt)
            }
            AudioHBarSlider(value: Binding(get: { value }, set: { onChange($0) }),
                            height: 16)
        }
    }

    // MARK: - 均衡器

    private var eqPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                panelHeader("均衡器", "10 段频率响应")
                Toggle("", isOn: Binding(
                    get: { model.eqEnabled },
                    set: { model.setEQEnabled($0) }))
                    .toggleStyle(SkyMSLookSwitchStyle(trackWidth: 30, trackHeight: 17, knobSize: 13))
                    .labelsHidden()
            }

            HStack(spacing: 6) {
                Text("预设")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                Picker("", selection: Binding(
                    get: { model.eqPreset },
                    set: { model.selectEQPreset($0) })) {
                        if model.eqPreset == "custom" {
                            Text("自定义").tag("custom")
                        }
                        ForEach(NUCEQ.presets, id: \.id) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 92, alignment: .leading)
                Spacer(minLength: 0)
            }

            GeometryReader { geo in
                let barHeight = max(geo.size.height - 16, 70)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<NUCEQ.frequencies.count, id: \.self) { i in
                        VStack(spacing: 4) {
                            EQBandSlider(value: Binding(
                                get: { model.eqBands.indices.contains(i) ? model.eqBands[i] : 0 },
                                set: { model.setEQBand(i, $0) }),
                                         height: barHeight)
                            Text(NUCEQ.labels[i])
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.dim2)
                                .lineLimit(1)
                                .frame(height: 11)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
            .frame(maxHeight: .infinity)
            .opacity(model.eqEnabled ? 1 : 0.42)
            .allowsHitTesting(model.eqEnabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .skyMSInnerPanel(radius: 11)
    }

    private func panelHeader(_ title: String, _ sub: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.txt)
            Text(sub)
                .font(.system(size: 10))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}
// MARK: - 菜单栏弹窗里的音频增强展开面板

/// 菜单栏弹出面板宽 296pt，放不下设备控制页的双列卡片；
/// 这里窄版单列展开：顶部用「音效调优 / 均衡器」两段切换，高度固定在一屏内。
struct MenuBarAudioOptions: View {
    @ObservedObject var model: AudioEnhanceModel
    @State private var tab: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MenuSegmented(options: [(0, "音效调优"), (1, "均衡器")],
                          selection: $tab)
            if tab == 0 {
                tuningSection
            } else {
                eqSection
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.purple.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.purple.opacity(0.15), lineWidth: 0.8)
        )
    }

    // MARK: 音效调优

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            AutoLevelToggleRow(model: model, compact: true)
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
            HStack(spacing: 2) {
                ForEach(NUCMode.allCases) { mode in
                    let selected = model.tuningMode == mode
                    Button {
                        model.setTuningMode(mode)
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 10, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Theme.txt : Theme.dim)
                            .frame(maxWidth: .infinity)
                            .frame(height: 19)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(selected ? Theme.purple.opacity(0.28) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
            )

            toneRow("低音", value: model.bass) { model.setTone(.bass, $0) }
            toneRow("细节", value: model.detail) { model.setTone(.detail, $0) }
            toneRow("人声", value: model.voice) { model.setTone(.voice, $0) }
            toneRow("环绕", value: model.surround) { model.setTone(.surround, $0) }
        }
    }

    private func toneRow(_ title: String, value: Double,
                         onChange: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim)
                .frame(width: 26, alignment: .leading)
            AudioHBarSlider(value: Binding(get: { value }, set: { onChange($0) }))
            Text("\(Int(value.rounded()))")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.txt)
                .frame(width: 22, alignment: .trailing)
        }
    }

    // MARK: 均衡器

    private var eqSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("启用均衡器")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim)
                Toggle("", isOn: Binding(
                    get: { model.eqEnabled },
                    set: { model.setEQEnabled($0) }))
                    .toggleStyle(SkyMSLookSwitchStyle(trackWidth: 30, trackHeight: 17, knobSize: 13))
                    .labelsHidden()
                Spacer(minLength: 4)
                Text("预设")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim2)
                Picker("", selection: Binding(
                    get: { model.eqPreset },
                    set: { model.selectEQPreset($0) })) {
                        if model.eqPreset == "custom" {
                            Text("自定义").tag("custom")
                        }
                        ForEach(NUCEQ.presets, id: \.id) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 88, alignment: .trailing)
            }

            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<NUCEQ.frequencies.count, id: \.self) { i in
                    VStack(spacing: 3) {
                        EQBandSlider(value: Binding(
                            get: { model.eqBands.indices.contains(i) ? model.eqBands[i] : 0 },
                            set: { model.setEQBand(i, $0) }),
                                     height: 82)
                        Text(NUCEQ.labels[i])
                            .font(.system(size: 8.5))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
            .opacity(model.eqEnabled ? 1 : 0.42)
            .allowsHitTesting(model.eqEnabled)
        }
    }
}


// MARK: - AutoLevel 动态增强开关行

private struct AutoLevelToggleRow: View {
    @ObservedObject var model: AudioEnhanceModel
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("AutoLevel 动态增强")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                    Text("实验")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Theme.amber.opacity(0.13),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .lineLimit(1)
                }
                Text("可选 5 段多频压缩 · 官方预设默认关闭")
                    .font(.system(size: compact ? 9 : 10))
                    .foregroundStyle(Theme.dim2)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(
                get: { model.autoLevel },
                set: { model.setAutoLevel($0) }))
                .toggleStyle(SkyMSLookSwitchStyle(trackWidth: 30, trackHeight: 17, knobSize: 13))
                .labelsHidden()
        }
    }
}

// MARK: - 自绘纵向均衡器滑块

/// 不用旋转后的原生 Slider：macOS 上旋转 Slider 会出现双轨错位。
/// 这里直接按几何位置自绘轨道、零位刻度、填充与圆形滑块，拖拽按纵向位置换算 -100...100。
struct EQBandSlider: View {
    @Binding var value: Double
    var height: CGFloat = 94

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let usable = max(h - 12, 1)
            let clamped = min(max(value, -100), 100)
            let knobY = h / 2 - CGFloat(clamped / 100) * usable / 2
            let zeroY = h / 2
            let fillTop = min(zeroY, knobY)
            let fillHeight = max(abs(knobY - zeroY), 1)

            ZStack {
                Capsule()
                    .fill(Color.primary.opacity(0.13))
                    .frame(width: 4, height: usable + 4)
                    .position(x: w / 2, y: h / 2)
                Rectangle()
                    .fill(Color.primary.opacity(0.20))
                    .frame(width: 10, height: 1)
                    .position(x: w / 2, y: zeroY)
                Capsule()
                    .fill(Theme.purple.opacity(abs(clamped) < 0.5 ? 0 : 0.88))
                    .frame(width: 4, height: fillHeight)
                    .position(x: w / 2, y: fillTop + fillHeight / 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5))
                    .shadow(color: Color.black.opacity(0.32), radius: 1.6, y: 0.9)
                    .position(x: w / 2, y: knobY)
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let ratio = 1 - 2 * Double(g.location.y / h)
                        let stepped = (ratio * 100).rounded()
                        value = min(max(stepped, -100), 100)
                    }
            )
        }
        .frame(width: 18, height: height)
        .accessibilityElement()
        .accessibilityLabel("均衡器频段")
        .accessibilityValue("\(Int(value.rounded()))")
    }
}

// MARK: - 音频增强用的横向自绘滑块

/// 菜单栏弹窗是窗口自适应尺寸的 MenuBarExtra(.window)：
/// 内嵌原生 Slider 会在每次布局/更新时反复协商弹性宽度，叠加音效调优四项连续发布，
/// 导致「音效调优」页整体重排卡顿（均衡器页用自绘滑块所以正常）。
/// 这里改成固定高度、按几何宽度自绘的横向滑块，避免原生控件参与面板尺寸协商；
/// 设备控制页的音频增强卡片也共用同一控件，保持手感一致。
private struct AudioHBarSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...100
    var height: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = geo.size.height
            let clamped = min(max(value, range.lowerBound), range.upperBound)
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let ratio = CGFloat((clamped - range.lowerBound) / span)
            let knobX = min(max(ratio * w, 5), max(w - 5, 5))
            let trackHeight: CGFloat = 4

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.13))
                    .frame(width: w, height: trackHeight)
                    .position(x: w / 2, y: h / 2)
                Capsule()
                    .fill(Theme.purple.opacity(0.88))
                    .frame(width: knobX, height: trackHeight)
                    .position(x: knobX / 2, y: h / 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5))
                    .shadow(color: Color.black.opacity(0.30), radius: 1.5, y: 0.8)
                    .position(x: knobX, y: h / 2)
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let r = min(max(g.location.x / w, 0), 1)
                        let raw = range.lowerBound + Double(r) * (range.upperBound - range.lowerBound)
                        value = min(max(raw.rounded(), range.lowerBound), range.upperBound)
                    }
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("音效调优滑块")
        .accessibilityValue("\(Int(value.rounded()))")
    }
}
