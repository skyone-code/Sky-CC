import Foundation
import CoreAudio
import Darwin
import AppKit

extension Notification.Name {
    /// 音频增强管线在运行中意外失败（例如切换默认输出设备后重建失败）。
    static let audioEnhanceFailed = Notification.Name("com.skycc.audioEnhance.failed")
    /// 输出路由变化导致管线自动旁路/停止（例如插入耳机）。
    static let audioEnhanceStateChanged = Notification.Name("com.skycc.audioEnhance.stateChanged")
}

/// 「仅系统音频录制」权限查询。ad-hoc 签名的 SkyCC 在更新/重装后 CDHash 会变化，
/// 旧 TCC 授权会失效；此时 tap 创建成功但回调全 0，原声又会被静音。
enum AudioCapturePermission {
    enum State {
        case authorized
        case notDetermined
        case denied
        case unavailable
    }

    static func preflight() -> State {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW),
              let sym = dlsym(handle, "TCCAccessPreflight") else { return .unavailable }
        typealias Fn = @convention(c) (CFString, CFDictionary?) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        switch fn("kTCCServiceAudioCapture" as CFString, nil) {
        case 0: return .authorized
        case 1: return .notDetermined
        case 2: return .denied
        default: return .unavailable
        }
    }

    static func openPrivacySettings() {
        for s in ["x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                  "x-apple.systempreferences:com.apple.preference.security?Privacy"] {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
        }
    }
}

/// 判断当前默认输出是内建扬声器还是耳机/外接设备。
/// 音频增强只对内建扬声器生效：插耳机、蓝牙/USB/HDMI 等输出一律旁路。
enum AudioOutputRoute {
    private static func fourCC(_ s: String) -> UInt32 {
        let b = Array(s.utf8)
        guard b.count == 4 else { return 0 }
        return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
    }

    static func currentIsBuiltInSpeakers() -> Bool {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
              dev != 0 else { return false }

        // 非内建输出（HDMI / USB / 蓝牙 / 虚拟设备等）全部旁路
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &transport) == noErr,
              transport == kAudioDeviceTransportTypeBuiltIn else { return false }

        // 设备名明确是耳机/耳麦的，旁路
        var nameU: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceNameCFString,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
        var devName = ""
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &nameU) == noErr, let nameU {
            devName = (nameU.takeRetainedValue() as String).lowercased()
        }
        if devName.contains("耳机") || devName.contains("headphone") || devName.contains("headset") {
            return false
        }

        // 内建输出设备的数据源：hdpn=耳机口，ispk/spkr=内建扬声器
        var dataSource: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                          mScope: kAudioObjectPropertyScopeOutput,
                                          mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &dataSource) == noErr {
            let hdpn = fourCC("hdpn")
            let ispk = fourCC("ispk")
            let spkr = fourCC("spkr")
            if dataSource == hdpn { return false }
            if dataSource == ispk || dataSource == spkr { return true }
        }

        // 兜底：只认可明确的内建/内建输出设备
        return devName.contains("内建") || devName.contains("built-in") || devName.contains("builtin")
    }

    static var shouldBypass: Bool { !currentIsBuiltInSpeakers() }
}

/// 「音频增强」开关 —— 直接在 SkyCC 进程内完成音频处理，不依赖外部 App。
///
/// 固定预设：100% Sound Research 音效强度 + 0 dB 音量增益，三代（QC71 / X15 11 代 / X15 12 代）
/// 统一使用 NUC X15 12 代 SoundEdge Music mode-0 整链（界面不暴露参数）。
/// CoreAudio Process Tap 接管默认输出，DSP 处理后由同一设备播放，原声被静音替代；
/// 关闭开关或退出 SkyCC 即释放 tap、原声恢复。
enum AudioEnhanceControl {
    static let presetStrength = 1.00
    static let presetBoostDB = 0.0

    private static let pipeline = AudioEnhancePipeline()
    private static var desiredEnabled = false
    private static var starting = false
    private static var routeMonitor: DispatchSourceTimer?

    static var isAvailable: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    static func isRunning() -> Bool {
        pipeline.isRunning
    }

    /// 管线运行状态里的输入信号自检（用于识别授权失效时 tap 全 0）。
    static var signalStatus: AudioEnhancePipeline.SignalStatus {
        pipeline.signalStatus
    }

    /// 更新四模式 / 四项微调（试听 App 定稿的 ToneDSP 参数）。
    static func setTuning(mode: NUCMode, bass: Double, detail: Double, voice: Double, surround: Double) {
        pipeline.setTuning(mode: mode, bass: bass, detail: detail, voice: voice, surround: surround)
    }

    /// 更新 10 段均衡器（enabled=false 时旁路）。
    static func setEQ(enabled: Bool, bands: [Double]) {
        pipeline.setEQ(enabled: enabled, bands: bands)
    }

    /// 官方 AutoLevel 动态增强（5 段多频压缩，默认开启）。
    static func setAutoLevel(_ on: Bool) {
        pipeline.setAutoLevel(on)
    }

    /// 切换音频增强。completion 在主线程回调（ok: 是否成功，running: 操作后的运行态）。
    static func setEnabled(_ on: Bool,
                           completion: @escaping (_ ok: Bool, _ running: Bool, _ reason: String) -> Void) {
        guard isAvailable else {
            completion(false, false, "需要 macOS 14.2 及以上")
            return
        }
        if on {
            desiredEnabled = true
            if AudioOutputRoute.shouldBypass {
                // 当前是耳机/外接输出：先记住用户想开启，切回内建扬声器后自动启动
                ensureRouteMonitor()
                completion(true, false, "")
                return
            }
            if pipeline.isRunning {
                // 管线运行期间自带 CoreAudio 设备/数据源监听，不需要主线程轮询兜底
                stopRouteMonitor()
                completion(true, true, "")
                return
            }
            guard !starting else {
                completion(true, false, "")
                return
            }
            starting = true
            stopRouteMonitor()
            pipeline.setStrength(presetStrength)
            pipeline.setBoostDB(presetBoostDB)
            pipeline.start { ok, err in
                starting = false
                if ok && AudioCapturePermission.preflight() == .denied {
                    // 权限已失效：tap 虽然能建起来，但回调全 0，继续运行会把原声静音。
                    // 立刻停掉恢复原声，并让 UI 明确提示需要重新授权。
                    desiredEnabled = false
                    pipeline.stop {
                        completion(false, pipeline.isRunning, "系统音频录制授权已失效，请重新安装 SkyCC 或重新授权")
                        reportStateChanged()
                    }
                    return
                }
                completion(ok, pipeline.isRunning, ok ? "" : (err ?? "启动失败"))
                if ok {
                    stopRouteMonitor()
                    reportStateChanged()
                } else {
                    desiredEnabled = false
                    stopRouteMonitor()
                }
            }
        } else {
            desiredEnabled = false
            stopRouteMonitor()
            starting = false
            pipeline.stop {
                completion(true, pipeline.isRunning, "")
                reportStateChanged()
            }
        }
    }

    private static func ensureRouteMonitor() {
        guard routeMonitor == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.4, repeating: 1.0, leeway: .milliseconds(150))
        timer.setEventHandler { routeTick() }
        timer.resume()
        routeMonitor = timer
    }

    private static func stopRouteMonitor() {
        routeMonitor?.cancel()
        routeMonitor = nil
    }

    /// 耳机拔出/切回内建扬声器后，如果用户之前开着音频增强，则自动恢复处理。
    private static func routeTick() {
        guard desiredEnabled else {
            stopRouteMonitor()
            return
        }
        if AudioOutputRoute.shouldBypass {
            return
        }
        guard !pipeline.isRunning, !starting else { return }
        starting = true
        pipeline.setStrength(presetStrength)
        pipeline.setBoostDB(presetBoostDB)
        pipeline.start { ok, err in
            starting = false
            if ok && AudioCapturePermission.preflight() == .denied {
                desiredEnabled = false
                pipeline.stop {
                    reportPipelineFailure("系统音频录制授权已失效，请重新安装 SkyCC 或重新授权")
                }
                return
            }
            if ok {
                stopRouteMonitor()
                reportStateChanged()
            } else {
                desiredEnabled = false
                stopRouteMonitor()
                reportPipelineFailure(err ?? "启动失败")
            }
        }
    }

    /// 供管线在后台线程通知 UI（内部转主线程）。
    static func reportPipelineFailure(_ message: String) {
        DispatchQueue.main.async {
            // 设备切换后重建失败等场景：desiredEnabled 仍为 true 时恢复路由轮询，
            // 等下一次路由变化再试（轮询在管线运行期间是关闭的）。
            if desiredEnabled && !pipeline.isRunning { ensureRouteMonitor() }
            NotificationCenter.default.post(name: .audioEnhanceFailed,
                                            object: nil,
                                            userInfo: ["message": message])
        }
    }

    /// 管线因输出切到耳机/外接设备而主动旁路停止时通知 UI。
    /// 管线停止时自带的设备监听已卸载，这里恢复主线程路由轮询等切回内建扬声器。
    static func reportRouteStopped() {
        DispatchQueue.main.async {
            if desiredEnabled && !pipeline.isRunning { ensureRouteMonitor() }
            NotificationCenter.default.post(name: .audioEnhanceStateChanged, object: nil)
        }
    }

    /// 通知 UI 刷新运行/路由状态（内部转主线程）。
    static func reportStateChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .audioEnhanceStateChanged, object: nil)
        }
    }
}