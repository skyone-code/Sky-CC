import SwiftUI
import Combine
import AppKit

/// 设备控制 →「设备开关」卡里的开关网格。
///
/// 一行三列、两行六个开关：
/// - 「关闭 AWDL」：单开关，拨动时同时写入立即生效（驱动门控 + awdl0）与开机默认（boot-args）；
/// - 「音频增强」：单开关，由 SkyCC 进程内直接接管系统输出做 DSP（Sound Research 预设），
///   固定 100% 音效 + 0 dB 音量增益，三代统一走 12 代整链；打开后下方展开卡片承载
///   四模式/四项微调与 10 段均衡器；文案不绑定机型。
///   仅对内建扬声器生效：插耳机或切到外接设备时自动旁路并置灰；
/// - 「触控板」「Fn 锁」「接电自动开机 / 数字键锁」「Win 键锁定」：由设置页「系统调整」迁入。
///
/// 进页面只读状态、不写硬件；所有写入均由用户真实操作触发。
struct DeviceSwitchRow: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store
    @Binding var awdlLiveOff: Bool

    // 关闭 AWDL
    @State private var awdlAvailable = UIPreview.isActive ? true : AWDLControl.isAvailable()
    @State private var awdlBusy = false
    @State private var epoch = 0

    // 音频增强（开关 + 展开卡片共用同一状态模型）
    @ObservedObject private var audio = AudioEnhanceModel.shared

    // 触控板：真值只能在本进程读（TrackpadLock.status()），3 秒节流
    @State private var trackpadOn = true
    @State private var lastPadProbe = Date.distantPast
    @State private var padEpoch = 0

    // Fn 锁：真值走 /api/fnlock 现读，1.5 秒轮询只在 app 前台时跑
    @State private var fnLock = false
    @State private var lastFnWrite = Date.distantPast

    // 接电自动开机（QC71）/ 数字键锁（X15）
    @State private var acAutoBoot = false
    @State private var numPadLock = false

    // Win 键锁定
    @State private var winLock = false

    private var kextOK: Bool { backend.kextLoaded }
    private var isX15: Bool { PlatformSupport.isX15 }

    init(awdlLiveOff: Binding<Bool>) {
        _awdlLiveOff = awdlLiveOff
        _winLock = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.winLock) ?? false)
        _fnLock = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.fnLock) ?? false)
        _acAutoBoot = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.acAutoBoot) ?? false)
        _numPadLock = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.numLock) ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            tile(title: "关闭 AWDL",
                 icon: awdlLiveOff ? "wifi.slash" : "wifi",
                 tint: awdlLiveOff ? Theme.green : Theme.blue,
                 isOn: awdlLiveOff,
                 disabled: !awdlAvailable,
                 busy: awdlBusy) { setAwdlLive($0) }

            tile(title: "音频增强",
                 icon: "waveform",
                 tint: audio.isOn ? Theme.purple : Theme.blue,
                 isOn: audio.isOn,
                 disabled: !audio.available || audio.routeBlocked,
                 busy: audio.isBusy) { audio.setEnabled($0) }
                .opacity(audio.routeBlocked ? 0.45 : 1)

            tile(title: "触控板",
                 icon: "hand.tap.fill",
                 tint: Theme.cyan,
                 isOn: trackpadOn) { v in
                trackpadOn = v
                Task { await applyTrackpad(v) }
            }

            tile(title: "Fn 锁",
                 icon: "keyboard.fill",
                 tint: Theme.purple,
                 isOn: fnLock,
                 disabled: !kextOK || PlatformSupport.isUnsupported) { v in
                fnLock = v
                Task { await applyFnLock(v) }
            }

            if isX15 {
                tile(title: "数字键锁",
                     icon: "number.square.fill",
                     tint: Theme.green,
                     isOn: numPadLock) { v in
                    numPadLock = v
                    applyNumPadLock(v)
                }
            } else {
                tile(title: "接电自动开机",
                     icon: "power",
                     tint: Theme.green,
                     isOn: acAutoBoot,
                     disabled: !kextOK || PlatformSupport.isUnsupported) { v in
                    acAutoBoot = v
                    Task { await applyAcAutoBoot(v) }
                }
            }

            tile(title: "Win 键锁定",
                 icon: "lock.fill",
                 tint: Theme.amber,
                 isOn: winLock,
                 disabled: !kextOK || PlatformSupport.isUnsupported) { v in
                winLock = v
                Task { await applySystem("win_lock", v, "Win 键锁定") }
            }
        }
        if PlatformSupport.isUnsupported {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.amber)
                Text("Fn 锁 / 电源开关 / Win 键锁定暂未适配")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim)
            }
        }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .audioEnhanceFailed)) { note in
            guard !UIPreview.isActive else { return }
            if let msg = note.userInfo?["message"] as? String {
                ToastCenter.shared.show("音频增强已停止：\(msg)")
            }
        }
        // 只在 app 前台时探测路由；后台/被遮挡时省掉 CoreAudio 查询，切回前台立刻补一次。
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            guard !UIPreview.isActive, NSApp.isActive else { return }
            audio.refreshRoute()
        }
        // Fn 锁走 XPC 现读 EC（helper 侧约 130ms），从 1.5s 放宽到 3s；
        // kext 未加载时不再发无效请求。
        .task {
            while !Task.isCancelled {
                if NSApp.isActive && backend.kextLoaded && PlatformSupport.isSupported { probeFnLock() }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            audio.refreshRoute()
            probeFnLock()
            lastPadProbe = .distantPast
            refreshTrackpad()
        }
        .onChange(of: store.fanRevision) { _, _ in
            syncFromBackend()
        }
        .onReceive(NotificationCenter.default.publisher(for: .skyCCStateChanged)) { _ in
            lastPadProbe = .distantPast
            refreshTrackpad()
        }
    }

    @ViewBuilder
    private func tile(title: String,
                      icon: String,
                      tint: Color,
                      isOn: Bool,
                      disabled: Bool = false,
                      busy: Bool = false,
                      onToggle: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.13))
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 25, height: 25)

            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)

            Spacer(minLength: 4)

            if busy {
                ProgressView().controlSize(.small).scaleEffect(0.7)
            } else {
                Toggle("", isOn: Binding(
                    get: { isOn },
                    set: { v in onToggle(v) }))
                .toggleStyle(SkyMSLookSwitchStyle())
                .tint(tint)
                .labelsHidden()
                .disabled(disabled)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.radius)
        .opacity(disabled ? 0.45 : 1)
    }

    // MARK: - 刷新

    private func refresh() {
        epoch += 1
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive {
            let st = UIPreviewStore.shared
            awdlAvailable = true
            awdlLiveOff = st.awdlLiveOff
            audio.refresh()
            trackpadOn = !st.trackpadLocked
            fnLock = st.fnLock
            acAutoBoot = st.acAutoBoot
            numPadLock = st.numPadLock
            winLock = st.winLock
            return
        }
#endif
        awdlAvailable = AWDLControl.isAvailable()
        if let off = AWDLControl.driverForceOff() {
            awdlLiveOff = off
        }
        audio.refresh()
        syncFromBackend()
        refreshTrackpad(force: true)
        probeFnLock()
    }

    // MARK: - 关闭 AWDL（单开关：同时写立即生效与开机默认）

    private func setAwdlLive(_ on: Bool) {
        guard !awdlBusy else { return }
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive {
            UIPreviewStore.shared.awdlLiveOff = on
            UIPreviewStore.shared.awdlBootOff = on
            awdlLiveOff = on
            return
        }
#endif
        awdlBusy = true
        let myEpoch = epoch
        DispatchQueue.global(qos: .userInitiated).async {
            let beforeLive = AWDLControl.driverForceOff() ?? awdlLiveOff
            // 1) 驱动硬门控（非 root，立即生效）
            let dr = AWDLControl.setDriverForceOff(on)
            guard dr.ok else {
                finishAwdl(myEpoch, ok: false, live: beforeLive, reason: dr.reason)
                return
            }
            // 2) 同一管理员脚本：写 OpenCore boot-args 开机默认 + 同步 awdl0 接口
            let r = DriverFeatureAdmin.setAwdlBootOff(on)
            guard r.ok else {
                _ = AWDLControl.setDriverForceOff(beforeLive)
                finishAwdl(myEpoch, ok: false, live: beforeLive,
                           reason: r.failureReason)
                return
            }
            finishAwdl(myEpoch, ok: true, live: AWDLControl.driverForceOff() ?? on, reason: "")
        }
    }

    private func finishAwdl(_ myEpoch: Int, ok: Bool, live: Bool, reason: String) {
        DispatchQueue.main.async {
            guard myEpoch == epoch else { return }
            awdlBusy = false
            awdlLiveOff = live
            if !ok {
                ToastCenter.shared.show("关闭 AWDL 失败：\(reason)")
            }
        }
    }

    // MARK: - 同步其余开关（来自设置页的系统调整）

    private func syncFromBackend() {
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive { return }
#endif
        guard !store.fan.isEmpty else { return }
        UIControlPrefs.seedIfNeeded(store.fan)
        UIControlPrefs.adoptHardwareIfNeeded(store.fan)
        if let v = UIControlPrefs.bool(UIControlPrefs.K.winLock), v != winLock { winLock = v }
        if let misc = store.fan["misc"] as? [String: Any],
           let acb = misc["ac_auto_boot"] as? Bool, acb != acAutoBoot {
            acAutoBoot = acb
        }
        if NSApp.isActive { refreshTrackpad() }
    }

    /// X15 数字键锁（官方 Number Pad，等价系统 NumLock，不走 EC）。
    private func applyNumPadLock(_ on: Bool) {
        UIControlPrefs.set(UIControlPrefs.K.numLock, on)
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive { UIPreviewStore.shared.numPadLock = on }
#endif
        ToastCenter.shared.showSwitch("数字键锁", on)
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applySystem(_ key: String, _ value: Bool, _ name: String) async {
        if let prefKey = UIControlPrefs.prefKey(forFanKey: key) {
            UIControlPrefs.set(prefKey, value)
        }
        let r = await backend.post("/api/fan", [key: value])
        if r["ok"] as? Bool == true {
            ToastCenter.shared.showSwitch(name, value)
        } else {
            ToastCenter.shared.show("失败：\(BackendService.string(r, "error") ?? "未知")")
            if let prefKey = UIControlPrefs.prefKey(forFanKey: key) {
                UIControlPrefs.set(prefKey, !value)
            }
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    /// Fn 锁（0x074E bit4）：键盘上 Esc 那颗 Fn Lk，与 Fn+Esc 同一个位。
    @MainActor
    private func applyFnLock(_ on: Bool) async {
        UIControlPrefs.set(UIControlPrefs.K.fnLock, on)
        let r = await backend.post("/api/fan", ["fn_lock": on])
        if r["ok"] as? Bool == true {
            lastFnWrite = Date()
            if let v = r["fn_lock"] as? Bool { fnLock = v }
            ToastCenter.shared.showSwitch("Fn 锁", fnLock)
        } else {
            ToastCenter.shared.show("失败：\(BackendService.string(r, "error") ?? "未知")")
            fnLock = !on
            UIControlPrefs.set(UIControlPrefs.K.fnLock, !on)
            probeFnLock()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    /// 接电自动开机（0x0726 bit3）。
    private func applyAcAutoBoot(_ on: Bool) async {
        UIControlPrefs.set(UIControlPrefs.K.acAutoBoot, on)
        let r = await backend.post("/api/fan", ["ac_auto_boot": on])
        if r["ok"] as? Bool == true {
            if let v = r["ac_auto_boot"] as? Bool { acAutoBoot = v }
            ToastCenter.shared.showSwitch("接电自动开机", on)
        } else {
            ToastCenter.shared.show("失败：\(BackendService.string(r, "error") ?? "未知")")
            acAutoBoot = !on
            UIControlPrefs.set(UIControlPrefs.K.acAutoBoot, !on)
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    // MARK: Fn 锁真实状态（现读 EC）

    private func probeFnLock() {
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive { return }
#endif
        guard PlatformSupport.isSupported,
              Date().timeIntervalSince(lastFnWrite) > 1.6 else { return }
        Task {
            guard let r = try? await backend.getJSON("/api/fnlock") as? [String: Any],
                  r["available"] as? Bool != false,
                  let fn = r["fn_lock"] as? Bool else { return }
            await MainActor.run {
                if fn != fnLock {
                    fnLock = fn
                    UIControlPrefs.set(UIControlPrefs.K.fnLock, fn)
                }
            }
        }
    }

    // MARK: 触控板真实状态（本进程读）

    private func refreshTrackpad(force: Bool = false) {
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive { return }
#endif
        let now = Date()
        guard force || now.timeIntervalSince(lastPadProbe) > 3 else { return }
        lastPadProbe = now
        let epoch = padEpoch
        DispatchQueue.global(qos: .utility).async {
            let s = TrackpadLock.status()
            DispatchQueue.main.async {
                guard epoch == padEpoch else { return }
                guard let locked = s["locked"] as? Bool else { return }
                let enabled = !locked
                if enabled != trackpadOn { trackpadOn = enabled }
            }
        }
    }

    /// 触控板开关：写触控板固件开关（Feature Report 0x07），失败回落 HID 独占。
    @MainActor
    private func applyTrackpad(_ enabled: Bool) async {
        if !InputMonitorPermission.granted {
            let ok = InputMonitorPermission.request()
            if !ok {
                InputMonitorPermission.presentGuidance()
                trackpadOn = !enabled
                return
            }
        }

        let r = await TrackpadAPI.apply(["touchpad": enabled])
        if r["ok"] as? Bool == true {
            padEpoch += 1
            lastPadProbe = Date()
            if let locked = r["locked"] as? Bool {
                trackpadOn = !locked
            } else if let v = r["touchpad"] as? Bool {
                trackpadOn = v
            }
#if SKYCC_UI_PREVIEW
            if UIPreview.isActive {
                UIPreviewStore.shared.trackpadLocked = !trackpadOn
            }
#endif
            ToastCenter.shared.showSwitch("触控板", enabled)
        } else {
            ToastCenter.shared.show("失败：\(BackendService.string(r, "error") ?? "未知")")
            padEpoch += 1
            trackpadOn = !enabled
            refreshTrackpad(force: true)
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }
}