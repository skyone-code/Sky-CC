import SwiftUI

/// 无线连续互通相机解锁段：总开关 + 状态行。
///
/// 2026-12-06 引入（用户用桌面调试版 dylib 实测 hook 可用后要求入库）。
/// 注入原理与安全设计见 Sources/ContinuityCamera/continuity-camera.m；
/// 开关逻辑（App 侧 LaunchAgent 覆盖副本 + bootout/bootstrap）见
/// ContinuityCamera.swift —— **钉死单进程**注入，与显卡路由的全局注入
/// 通道完全解耦（2026-12-08 定案）。
///
/// 这里只提供**段落**（不带 Card 外壳），由 ControlView 用 `Card(title:)` 包起来，
/// 放在「显卡 · 独显白名单」卡上方（用户指定位置）。自带 @State：进页面读一次
/// 当前状态，不轮询；开关是 App 侧动作，不走 helper 的 XPC（提权弹窗不能堵 XPC 队列）。
struct ContinuityCameraSection: View {
    /// AWDL 被强制关闭时整段置灰禁用（由设备控制页的「关闭 AWDL」开关控制）。
    var disabled: Bool = false

    @State private var ccOn: Bool
    @State private var ccInfo: [String: Any] = [:]
    @State private var ccBusy = false
    @State private var ccMsg: String?
    @State private var devices: [ContinuityCameraControl.DiscoveredDevice] = []
    @State private var targets: Set<String> = []
    @State private var showDevices = false

    // 首帧记忆：构造时同步读镜像，首帧即上次开关位置；plist 回读对不上时再校正
    init(disabled: Bool = false) {
        self.disabled = disabled
        _ccOn = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.continuityCamera) ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("强制启用无线连续互通相机").font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.txt)
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { ccOn }, set: { setMode($0) }))
                    .toggleStyle(SkyMSLookSwitchStyle())
                    .disabled(ccBusy || ccInfo["dylibPresent"] as? Bool == false)
            }

            Button {
                showDevices.toggle()
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Theme.cyan.opacity(0.16))
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.cyan)
                    }
                    .frame(width: 22, height: 22)
                    Text("目标设备")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Chip(text: "已选 \(targets.count) 台", color: targets.isEmpty ? Theme.dim : Theme.cyan)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 38)
            .skyMSInnerPanel(radius: Tile.radius)
            .popover(isPresented: $showDevices, arrowEdge: .top) { devicesPopover }
        }
        // 进页面读一次当前状态（这条设置只在用户点击时变，不需要轮询）
        .task { refresh() }
        .kextGated(!disabled)
    }

    private var devicesPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("目标设备")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text("已选 \(targets.count) / \(devices.count)")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
                Spacer(minLength: 4)
                Button {
                    refreshDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ccBusy || !ccOn ? Theme.dim2 : Theme.blue)
                        .frame(width: 22, height: 20)
                        .background(ccBusy || !ccOn ? Theme.dim2.opacity(0.06) : Theme.blue.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(ccBusy || !ccOn ? Theme.dim2.opacity(0.20) : Theme.blue.opacity(0.35),
                                          lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(ccBusy || !ccOn)
                .help(ccOn ? "刷新设备列表：重启相机协商进程，重新发现附近的设备" : "开启注入后才能刷新")
                .accessibilityLabel("刷新设备列表")
                if ccBusy { ProgressView().controlSize(.small) }
            }

            if let m = ccMsg, !m.isEmpty {
                Text(m)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if devices.isEmpty {
                Text("暂未发现设备——保持 iPhone 在附近并打开蓝牙与 Wi-Fi，注入开启后点「刷新设备列表」")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(devices) { d in
                            Toggle(isOn: Binding(
                                get: { targets.contains(d.id) },
                                set: { on in setTarget(d.id, on: on) })) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.name).font(.system(size: 11.5))
                                        .foregroundStyle(Theme.txt)
                                    Text(d.id).font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(Theme.dim2)
                                }
                            }
                            .toggleStyle(.checkbox)
                            .disabled(ccBusy)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            }

            VStack(alignment: .leading, spacing: 5) {
                Button {
                    restartAgentProcess()
                } label: {
                    Label("重启枚举进程", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ccBusy ? Theme.dim2 : Theme.blue)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(ccBusy ? Theme.dim2.opacity(0.06) : Theme.blue.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(ccBusy ? Theme.dim2.opacity(0.20) : Theme.blue.opacity(0.30), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(ccBusy)
                .help("设备枚举失败时点这个：重启 ContinuityCaptureAgent（相机协商/枚举进程）再枚举一轮")
                Text("设备枚举失败时重启 ContinuityCaptureAgent，再枚举一轮")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 360)
    }

    private func refresh() {
        let s = ContinuityCameraControl.state()
        ccInfo = s
        ccOn = (s["injected"] as? Bool) ?? false
        devices = ContinuityCameraControl.discoveredDevices()
        targets = Set(ContinuityCameraControl.selectedTargets())
        // 真值同步写回镜像：下次进页首帧就是它
        UIControlPrefs.set(UIControlPrefs.K.continuityCamera, ccOn)
    }

    /// 重启 Agent 重新发现设备（发现发生在 Agent 进程内，只能靠它自己再看一圈）
    private func refreshDevices() {
        ccBusy = true
        ccMsg = nil
        Task {
            _ = ContinuityCameraControl.restartAgent()
            // 设备对象建立需要一两秒，等落定再读
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            ccBusy = false
            refresh()
        }
    }

    /// 重启枚举进程（ContinuityCaptureAgent）：设备枚举失败时的重试手段。
    /// 与注入开关无关——开着重启注入保持，关着重启系统原版，随时可用
    private func restartAgentProcess() {
        ccBusy = true
        ccMsg = nil
        Task {
            let ok = ContinuityCameraControl.restartAgent()
            // 设备枚举要一两秒，等落定再读
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            ccBusy = false
            ccMsg = ok
                ? "ContinuityCaptureAgent 已重启——等一两秒看设备列表有没有出来"
                : "重启 ContinuityCaptureAgent 失败（进程可能未在运行）"
            refresh()
        }
    }

    /// 勾选/取消一台设备：重写白名单 → 重启 Agent 生效（秒级）
    private func setTarget(_ id: String, on: Bool) {
        var ids = targets
        if on { ids.insert(id) } else { ids.remove(id) }
        targets = ids
        ccBusy = true
        ccMsg = nil
        Task {
            let ok = ContinuityCameraControl.setSelectedTargets(ids.sorted())
            ccBusy = false
            if !ok { ccMsg = "写设备白名单失败"; refresh() }
            else if ids.isEmpty { ccMsg = "已清空选择——magic 不干预（原厂判定）" }
            else { ccMsg = "白名单已更新（\(ids.count) 台）——已重启相机协商进程生效" }
            refresh()
        }
    }

    private func setMode(_ on: Bool) {
        ccBusy = true
        ccMsg = nil
        Task {
            let r = await ContinuityCameraControl.setMode(on: on)
            let ok = r["ok"] as? Bool == true
            ccBusy = false
            ccMsg = ok
                ? (r["note"] as? String ?? "已应用")
                : (r["error"] as? String ?? "应用失败")
            refresh()
            // 开启成功：开关流程本身已重启 Agent，设备对象要一两秒才落定——
            // 等落定后自动再读一轮设备列表（2026-12-13 用户定：开开关的最后
            // 一步就是刷新设备列表，不用再手动点「刷新设备列表」）
            if on && ok {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                refresh()
            }
        }
    }
}
