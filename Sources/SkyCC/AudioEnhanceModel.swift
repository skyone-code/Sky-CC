import Foundation
import Combine

/// 音频增强的界面状态与持久化参数。
/// 引擎链路：12 代 X15 官方四模式 + ToneDSP 四项微调 + 10 段均衡器。
/// 开关仍为单个「音频增强」；仅内建扬声器生效，插耳机/外接输出自动旁路。
final class AudioEnhanceModel: ObservableObject {
    static let shared = AudioEnhanceModel()

    enum ToneKey {
        case bass, detail, voice, surround
    }

    @Published private(set) var isOn: Bool = false
    @Published private(set) var available: Bool = true
    @Published private(set) var routeBlocked: Bool = false
    @Published private(set) var isBusy: Bool = false
    /// 管线已运行但 tap 长时间收不到任何非零输入时给出的自检提示。
    @Published private(set) var signalWarning: String?

    @Published var tuningMode: NUCMode = .anyContent
    @Published var autoLevel: Bool = false
    @Published var bass: Double = 50
    @Published var detail: Double = 50
    @Published var voice: Double = 50
    @Published var surround: Double = 50

    @Published var eqEnabled: Bool = false
    @Published var eqBands: [Double] = Array(repeating: 0, count: 10)
    @Published var eqPreset: String = "default"

    private enum Keys {
        static let enabled = "skycc.audioEnhance.enabled"
        static let tuningMode = "skycc.audioEnhance.tuningMode"
        static let autoLevel = "skycc.audioEnhance.autoLevel"
        static let bass = "skycc.audioEnhance.bass"
        static let detail = "skycc.audioEnhance.detail"
        static let voice = "skycc.audioEnhance.voice"
        static let surround = "skycc.audioEnhance.surround"
        static let eqEnabled = "skycc.audioEnhance.eqEnabled"
        static let eqBands = "skycc.audioEnhance.eqBands"
        static let eqPreset = "skycc.audioEnhance.eqPreset"
    }

    private let defaults = UserDefaults.standard
    private var tuningWork: DispatchWorkItem?
    private var eqWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var signalTimer: DispatchSourceTimer?
    private let previewMode: Bool
    private var didRestoreSavedState = false

    private init() {
#if SKYCC_UI_PREVIEW
        previewMode = UIPreview.isActive
#else
        previewMode = false
#endif
        let d = UserDefaults.standard
        if let raw = d.string(forKey: Keys.tuningMode), let m = NUCMode(rawValue: raw) {
            tuningMode = m
        }
        autoLevel = d.object(forKey: Keys.autoLevel) == nil ? false : d.bool(forKey: Keys.autoLevel)
        bass = Self.clamp(d.object(forKey: Keys.bass) as? Double ?? 50)
        detail = Self.clamp(d.object(forKey: Keys.detail) as? Double ?? 50)
        voice = Self.clamp(d.object(forKey: Keys.voice) as? Double ?? 50)
        surround = Self.clamp(d.object(forKey: Keys.surround) as? Double ?? 50)
        eqEnabled = d.bool(forKey: Keys.eqEnabled)
        if let saved = d.array(forKey: Keys.eqBands) as? [Double], saved.count == 10 {
            eqBands = saved.map { max(-100, min(100, $0)) }
        }
        eqPreset = d.string(forKey: Keys.eqPreset) ?? "default"

        if previewMode {
            available = true
            routeBlocked = false
            isOn = Self.previewAudioOn
        } else {
            available = AudioEnhanceControl.isAvailable
            routeBlocked = AudioOutputRoute.shouldBypass
            isOn = AudioEnhanceControl.isRunning()
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: .audioEnhanceStateChanged,
                                                object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.isBusy = false
                self.syncFromSystem()
            })
            observers.append(center.addObserver(forName: .audioEnhanceFailed,
                                                object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.isBusy = false
                self.syncFromSystem()
            })
            applyTuningNow()
            applyAutoLevelNow()
            applyEQNow()
            startSignalWatchTimer()
        }
    }

    deinit {
        signalTimer?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func startSignalWatchTimer() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            self?.checkSignalStatus()
        }
        timer.resume()
        signalTimer = timer
    }

    /// 权限失效时 tap 回调仍然触发，但每个样本都是 0，系统原声又被静音，
    /// 听感就是「打开音频增强后没声音」。持续 3 秒零输入时给出明确提示。
    private func checkSignalStatus() {
        guard isOn, AudioEnhanceControl.isRunning() else {
            if signalWarning != nil { signalWarning = nil }
            return
        }
        let status = AudioEnhanceControl.signalStatus
        if status.hasSignal {
            if signalWarning != nil { signalWarning = nil }
            return
        }
        guard status.callbacks > 0, status.elapsed >= 3.0 else { return }
        let msg = "未检测到系统音频信号：如果正在播放声音仍无声，可能是「仅系统音频录制」授权已失效，请重新安装 SkyCC 或重新授权"
        if signalWarning != msg { signalWarning = msg }
    }


#if SKYCC_UI_PREVIEW
    private static var previewAudioOn: Bool {
        MainActor.assumeIsolated { UIPreviewStore.shared.audioOn }
    }

    private static func setPreviewAudioOn(_ on: Bool) {
        MainActor.assumeIsolated { UIPreviewStore.shared.audioOn = on }
    }
#else
    private static var previewAudioOn: Bool { false }
    private static func setPreviewAudioOn(_ on: Bool) {}
#endif

    private static func clamp(_ v: Double) -> Double {
        max(0, min(100, v.rounded()))
    }

    // MARK: - 运行状态

    func refresh() {
        if previewMode {
            available = true
            routeBlocked = false
            isOn = Self.previewAudioOn
            return
        }
        syncFromSystem()
    }

    func refreshRoute() {
        guard !previewMode else { return }
        let blocked = AudioOutputRoute.shouldBypass
        if blocked != routeBlocked { routeBlocked = blocked }
        if !isBusy {
            let running = AudioEnhanceControl.isRunning()
            if running != isOn { isOn = running }
        }
    }

    private func syncFromSystem() {
        available = AudioEnhanceControl.isAvailable
        routeBlocked = AudioOutputRoute.shouldBypass
        let running = AudioEnhanceControl.isRunning()
        if running != isOn { isOn = running }
        if !running && signalWarning != nil { signalWarning = nil }
    }

    func setEnabled(_ on: Bool) {
        if previewMode {
            Self.setPreviewAudioOn(on)
            isOn = on
            return
        }
        guard !isBusy else { return }
        if on && AudioOutputRoute.shouldBypass {
            routeBlocked = true
            return
        }
        if !on {
            defaults.set(false, forKey: Keys.enabled)
            if signalWarning != nil { signalWarning = nil }
        }
        isBusy = true
        applyTuningNow()
        applyAutoLevelNow()
        applyEQNow()
        AudioEnhanceControl.setEnabled(on) { [weak self] ok, running, reason in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.isOn = running
                self.routeBlocked = AudioOutputRoute.shouldBypass
                if on {
                    // 打开成功后记住总开关；失败不回写 true，避免下次启动反复尝试。
                    self.defaults.set(ok, forKey: Keys.enabled)
                }
                if !ok {
                    self.signalWarning = nil
                    ToastCenter.shared.show("音频增强切换失败：\(reason)")
                }
            }
        }
    }

    /// 启动时恢复上次的音频增强总开关（AppDelegate 在应用启动完成时调用，
    /// 登录项静默启动也会恢复；当前是耳机/外接输出时先记住，切回内建扬声器自动启动）。
    func restoreSavedStateIfNeeded() {
        guard !previewMode, !didRestoreSavedState else { return }
        didRestoreSavedState = true
        guard defaults.bool(forKey: Keys.enabled), AudioEnhanceControl.isAvailable, !isBusy else { return }
        isBusy = true
        applyTuningNow()
        applyAutoLevelNow()
        applyEQNow()
        // 这里不能走 setEnabled 的路由拦截：开机时若插着耳机，也要先把 desiredEnabled
        // 恢复为 true，交给 AudioEnhanceControl 的路由轮询在切回内建扬声器后启动。
        AudioEnhanceControl.setEnabled(true) { [weak self] ok, running, reason in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.isOn = running
                self.routeBlocked = AudioOutputRoute.shouldBypass
                if !ok {
                    self.defaults.set(false, forKey: Keys.enabled)
                    ToastCenter.shared.show("音频增强自动恢复失败：\(reason)")
                }
            }
        }
    }

    // MARK: - 音效调优

    func setTuningMode(_ mode: NUCMode) {
        guard mode != tuningMode else { return }
        tuningMode = mode
        defaults.set(mode.rawValue, forKey: Keys.tuningMode)
        tuningWork?.cancel()
        applyTuningNow()
    }

    func setTone(_ key: ToneKey, _ value: Double) {
        let v = Self.clamp(value)
        switch key {
        case .bass: if v == bass { return }; bass = v
        case .detail: if v == detail { return }; detail = v
        case .voice: if v == voice { return }; voice = v
        case .surround: if v == surround { return }; surround = v
        }
        saveToneState()
        scheduleTuning()
    }

    private func saveToneState() {
        defaults.set(tuningMode.rawValue, forKey: Keys.tuningMode)
        defaults.set(bass, forKey: Keys.bass)
        defaults.set(detail, forKey: Keys.detail)
        defaults.set(voice, forKey: Keys.voice)
        defaults.set(surround, forKey: Keys.surround)
    }

    private func scheduleTuning() {
        tuningWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.applyTuningNow()
        }
        tuningWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func applyTuningNow() {
        saveToneState()
        AudioEnhanceControl.setTuning(mode: tuningMode,
                                      bass: bass,
                                      detail: detail,
                                      voice: voice,
                                      surround: surround)
    }

    // MARK: - AutoLevel 动态增强

    func setAutoLevel(_ on: Bool) {
        guard on != autoLevel else { return }
        autoLevel = on
        defaults.set(on, forKey: Keys.autoLevel)
        applyAutoLevelNow()
    }

    private func applyAutoLevelNow() {
        AudioEnhanceControl.setAutoLevel(autoLevel)
    }

    // MARK: - 均衡器

    func setEQEnabled(_ on: Bool) {
        eqEnabled = on
        defaults.set(on, forKey: Keys.eqEnabled)
        eqWork?.cancel()
        applyEQNow()
    }

    func selectEQPreset(_ id: String) {
        eqPreset = id
        if let preset = NUCEQ.presets.first(where: { $0.id == id }) {
            eqBands = preset.bands
        }
        saveEQState()
        eqWork?.cancel()
        applyEQNow()
    }

    func setEQBand(_ index: Int, _ value: Double) {
        guard eqBands.indices.contains(index) else { return }
        var next = eqBands
        next[index] = max(-100, min(100, value.rounded()))
        eqBands = next
        eqPreset = "custom"
        saveEQState()
        scheduleEQ()
    }

    private func saveEQState() {
        defaults.set(eqEnabled, forKey: Keys.eqEnabled)
        defaults.set(eqBands, forKey: Keys.eqBands)
        defaults.set(eqPreset, forKey: Keys.eqPreset)
    }

    private func scheduleEQ() {
        eqWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.applyEQNow()
        }
        eqWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    private func applyEQNow() {
        saveEQState()
        AudioEnhanceControl.setEQ(enabled: eqEnabled, bands: eqBands)
    }
}