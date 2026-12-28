import Foundation
import CoreAudio
import AudioToolbox

struct AudioEnhancePipelineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func fourCCString(_ s: OSStatus) -> String {
    let u = UInt32(bitPattern: s)
    let bytes: [UInt8] = [UInt8((u >> 24) & 0xff), UInt8((u >> 16) & 0xff), UInt8((u >> 8) & 0xff), UInt8(u & 0xff)]
    if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
        return "'" + String(bytes: bytes, encoding: .ascii)! + "' (\(s))"
    }
    return "\(s)"
}

/// SkyCC 内置音频增强管线：CoreAudio Process Tap 抓默认输出 → 12 代 SoundEdge 整链 → 原设备播放。
/// 直接在 SkyCC 主进程内运行，不依赖任何外部 App。
final class AudioEnhancePipeline {
    private let queue = DispatchQueue(label: "com.skycc.audioenhance.pipeline")
    private var au: AudioUnit?
    private var aggID: AudioDeviceID = 0
    private var tapID: AudioObjectID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private var running = false
    private let stateLock = NSLock()

    // 固定预设（100% 音效强度 + 0 dB 音量增益），仅内部使用，不暴露到界面
    private var strengthValue: Double = 1.0
    private var boostDBValue: Double = 0.0
    private let engineLock = NSLock()
    private var engine: AudioEnhanceEngine?
    private var currentSampleRate: Double = 48000

    // 音效调优 / 10 段均衡器（由 AudioEnhanceModel 通过 AudioEnhanceControl 写入）
    private var tuningModeValue: NUCMode = .anyContent
    private var autoLevelValue: Bool = false
    private var toneBassValue: Double = 50
    private var toneDetailValue: Double = 50
    private var toneVoiceValue: Double = 50
    private var toneSurroundValue: Double = 50
    private var eqEnabledValue = false
    private var eqBandsValue: [Double] = Array(repeating: 0, count: 10)
    private let toneDSP = ToneDSP()
    private let graphicEQ = GraphicEQ()

    // 环形缓冲（交织 L/R）
    private let ringLock = NSLock()
    private var ring: [Float] = []
    private var ringCap = 0
    private var ringRead = 0
    private var ringWrite = 0
    private var ringCount = 0

    // 临时缓冲（各线程独占）
    private var tapL: [Float] = []
    private var tapR: [Float] = []
    private var renderL: [Float] = []
    private var renderR: [Float] = []

    // tap 输入信号自检（用于识别「授权失效时 tap 全 0」）
    private let signalLock = NSLock()
    private var tapCallbackCount: UInt64 = 0
    private var tapHasSignal = false
    private var tapStartTime: TimeInterval = 0

    // 设备/输出路由监听
    private var deviceListenerInstalled = false
    private var deviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var dataSourceListenerDevice: AudioDeviceID = 0
    private var dataSourceListenerBlock: AudioObjectPropertyListenerBlock?
    private var outputDeviceID: AudioDeviceID = 0

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    private func setRunning(_ v: Bool) {
        stateLock.lock()
        running = v
        stateLock.unlock()
    }

    struct SignalStatus {
        let callbacks: UInt64
        let hasSignal: Bool
        let elapsed: TimeInterval
    }

    var signalStatus: SignalStatus {
        signalLock.lock()
        defer { signalLock.unlock() }
        let elapsed = tapStartTime > 0 ? Date().timeIntervalSince1970 - tapStartTime : 0
        return SignalStatus(callbacks: tapCallbackCount, hasSignal: tapHasSignal, elapsed: elapsed)
    }

    init() {
        tapL = [Float](repeating: 0, count: 8192)
        tapR = [Float](repeating: 0, count: 8192)
        renderL = [Float](repeating: 0, count: 8192)
        renderR = [Float](repeating: 0, count: 8192)
        ringCap = 32768
        ring = [Float](repeating: 0, count: ringCap * 2)
    }

    private func log(_ s: String) {
        NSLog("SkyCC audio enhance: %@", s)
    }

    private func makeEngine(sampleRate: Double, mode: NUCMode) -> AudioEnhanceEngine {
        AlderCountyAudioDSP(sampleRate: sampleRate,
                            strength: strengthValue,
                            boostDB: boostDBValue,
                            mode: mode,
                            official: true,
                            autoLevel: autoLevelValue)
    }

    private func rebuildEngineIfNeededLocked() {
        guard isRunning else { return }
        let eng = makeEngine(sampleRate: currentSampleRate, mode: tuningModeValue)
        engineLock.lock()
        engine = eng
        engineLock.unlock()
    }

    // MARK: - Public API

    func start(completion: @escaping (Bool, String?) -> Void) {
        queue.async {
            do {
                try self.startLocked()
                DispatchQueue.main.async { completion(true, nil) }
            } catch {
                let msg = (error as? AudioEnhancePipelineError)?.message ?? error.localizedDescription
                self.setRunning(false)
                DispatchQueue.main.async { completion(false, msg) }
            }
        }
    }

    func stop(completion: @escaping () -> Void = {}) {
        queue.async {
            self.stopLocked()
            DispatchQueue.main.async { completion() }
        }
    }

    func setStrength(_ s: Double) {
        queue.async {
            self.strengthValue = max(0.0, min(1.0, s))
            self.engineLock.lock()
            self.engine?.setStrength(self.strengthValue)
            self.engineLock.unlock()
        }
    }

    func setBoostDB(_ db: Double) {
        queue.async {
            self.boostDBValue = max(0.0, min(15.0, db))
            self.engineLock.lock()
            self.engine?.setBoostDB(self.boostDBValue)
            self.engineLock.unlock()
        }
    }

    func setTuning(mode: NUCMode, bass: Double, detail: Double, voice: Double, surround: Double) {
        queue.async {
            let modeChanged = mode != self.tuningModeValue
            self.tuningModeValue = mode
            self.toneBassValue = max(0, min(100, bass))
            self.toneDetailValue = max(0, min(100, detail))
            self.toneVoiceValue = max(0, min(100, voice))
            self.toneSurroundValue = max(0, min(100, surround))
            self.toneDSP.update(mode: mode,
                                bass: self.toneBassValue,
                                detail: self.toneDetailValue,
                                voice: self.toneVoiceValue,
                                surround: self.toneSurroundValue,
                                sampleRate: self.currentSampleRate,
                                useModeProfile: false)
            if modeChanged && self.isRunning {
                self.rebuildEngineIfNeededLocked()
            }
        }
    }

    /// 官方 AutoLevel 5 段多频压缩（默认开启；切换后重建当前引擎）。
    func setAutoLevel(_ on: Bool) {
        queue.async {
            guard on != self.autoLevelValue else { return }
            self.autoLevelValue = on
            self.rebuildEngineIfNeededLocked()
        }
    }

    func setEQ(enabled: Bool, bands: [Double]) {
        queue.async {
            self.eqEnabledValue = enabled
            self.eqBandsValue = Array(bands.prefix(10)) + Array(repeating: 0, count: max(0, 10 - bands.count))
            self.graphicEQ.update(enabled: enabled, uiBands: self.eqBandsValue, sampleRate: self.currentSampleRate)
        }
    }

    // MARK: - CoreAudio helpers

    private static func defaultOutputDevice() -> AudioDeviceID {
        var dev = AudioDeviceID(0)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return st == noErr ? dev : 0
    }

    private static func deviceUID(_ dev: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var out: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &out)
        guard st == noErr, let out else { return nil }
        return out.takeRetainedValue() as String
    }

    private static func translatePID(_ pid: pid_t) -> AudioObjectID {
        var p = pid
        var obj = AudioObjectID(0)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                            UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return st == noErr ? obj : 0
    }

    private static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var fmt = AudioStreamBasicDescription()
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let st = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &fmt)
        return st == noErr ? fmt : nil
    }

    private static func tapUID(_ tap: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyUID,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var out: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &out)
        guard st == noErr, let out else { return nil }
        return out.takeRetainedValue() as String
    }

    // MARK: - Start / Stop

    private func startLocked() throws {
        if isRunning { stopLocked() }

        let dev = Self.defaultOutputDevice()
        guard dev != 0 else {
            throw AudioEnhancePipelineError(message: "未找到默认输出设备")
        }
        guard !AudioOutputRoute.shouldBypass else {
            throw AudioEnhancePipelineError(message: "当前为耳机/外接输出，音频增强已旁路")
        }
        outputDeviceID = dev
        guard let uid = Self.deviceUID(dev) else {
            throw AudioEnhancePipelineError(message: "无法读取输出设备标识")
        }

        // 1. 先创建 AUHAL 输出单元（让本进程在 coreaudiod 注册，后续 tap 才能排除自身）
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else {
            throw AudioEnhancePipelineError(message: "无法创建音频输出单元")
        }
        var unit: AudioUnit?
        var st = AudioComponentInstanceNew(comp, &unit)
        guard st == noErr, let unit else {
            throw AudioEnhancePipelineError(message: "无法实例化音频输出单元: \(fourCCString(st))")
        }
        var device = dev
        st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                  &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard st == noErr else {
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法绑定输出设备: \(fourCCString(st))")
        }
        var enable: UInt32 = 0
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, 4)
        enable = 1
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enable, 4)

        // 2. 取得本进程音频对象，创建 tap（绑定默认输出设备 0 号流、静音原声、排除自身）
        let myProcess = Self.translatePID(getpid())
        guard myProcess != 0 else {
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "音频进程尚未注册，无法创建系统音频 tap")
        }
        let tapDesc = CATapDescription(__excludingProcesses: [NSNumber(value: myProcess)],
                                       andDeviceUID: uid, withStream: 0)
        tapDesc.name = "SkyCC 音频增强"
        tapDesc.uuid = UUID()
        tapDesc.muteBehavior = .muted
        tapDesc.isPrivate = true
        var newTap = AudioObjectID(0)
        st = AudioHardwareCreateProcessTap(tapDesc, &newTap)
        guard st == noErr else {
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法创建系统音频捕获（可能缺少录音权限）: \(fourCCString(st))")
        }
        guard let tfmt = Self.tapFormat(newTap), let tuid = Self.tapUID(newTap) else {
            AudioHardwareDestroyProcessTap(newTap)
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法读取系统音频流格式")
        }
        let fs = tfmt.mSampleRate > 0 ? tfmt.mSampleRate : 44100

        // 3. 配置 AUHAL 客户端格式（float32 非交织立体声）与渲染回调
        var clientFmt = AudioStreamBasicDescription(mSampleRate: fs,
                                                    mFormatID: kAudioFormatLinearPCM,
                                                    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                    mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                    mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
                                  &clientFmt, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
        guard st == noErr else {
            AudioHardwareDestroyProcessTap(newTap)
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法设置输出格式: \(fourCCString(st))")
        }

        var cb = AURenderCallbackStruct(
            inputProc: { refCon, _, _, _, numFrames, ioData -> OSStatus in
                let pipe = Unmanaged<AudioEnhancePipeline>.fromOpaque(refCon).takeUnretainedValue()
                return pipe.render(ioData: ioData, frames: Int(numFrames))
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        st = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                  &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        guard st == noErr else {
            AudioHardwareDestroyProcessTap(newTap)
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法安装输出回调: \(fourCCString(st))")
        }

        // 4. 创建 tap 聚合设备
        let aggUID = "com.skycc.audioenhance.agg.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SkyCC Audio Enhance Tap",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceMainSubDeviceKey: "",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [] as [Any],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tuid, kAudioSubTapDriftCompensationKey: true]]
        ]
        var newAgg = AudioDeviceID(0)
        st = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAgg)
        guard st == noErr else {
            AudioHardwareDestroyProcessTap(newTap)
            AudioComponentInstanceDispose(unit)
            throw AudioEnhancePipelineError(message: "无法创建系统音频聚合设备: \(fourCCString(st))")
        }

        // 5. 初始化引擎 / 缓冲
        self.au = unit
        self.tapID = newTap
        self.aggID = newAgg

        self.currentSampleRate = fs
        toneDSP.update(mode: tuningModeValue,
                       bass: toneBassValue,
                       detail: toneDetailValue,
                       voice: toneVoiceValue,
                       surround: toneSurroundValue,
                       sampleRate: fs,
                       useModeProfile: false)
        graphicEQ.update(enabled: eqEnabledValue, uiBands: eqBandsValue, sampleRate: fs)

        let eng = makeEngine(sampleRate: fs, mode: tuningModeValue)
        engineLock.lock()
        engine = eng
        engineLock.unlock()

        resetRing()
        signalLock.lock()
        tapCallbackCount = 0
        tapHasSignal = false
        tapStartTime = Date().timeIntervalSince1970
        signalLock.unlock()

        // 6. 在聚合设备上安装 IO 回调
        var newProc: AudioDeviceIOProcID?
        st = AudioDeviceCreateIOProcIDWithBlock(&newProc, newAgg, nil) { [weak self] _, inData, _, _, _ in
            self?.tapIO(inputData: inData)
        }
        guard st == noErr, let newProc else {
            cleanupLocked()
            throw AudioEnhancePipelineError(message: "无法安装音频捕获回调: \(fourCCString(st))")
        }
        ioProcID = newProc

        st = AudioDeviceStart(newAgg, newProc)
        guard st == noErr else {
            cleanupLocked()
            throw AudioEnhancePipelineError(message: "无法启动音频捕获: \(fourCCString(st))")
        }

        // 7. 启动输出单元
        st = AudioUnitInitialize(unit)
        guard st == noErr else {
            cleanupLocked()
            throw AudioEnhancePipelineError(message: "无法初始化输出单元: \(fourCCString(st))")
        }
        st = AudioOutputUnitStart(unit)
        guard st == noErr else {
            cleanupLocked()
            throw AudioEnhancePipelineError(message: "无法启动输出单元: \(fourCCString(st))")
        }

        setRunning(true)
        installDeviceListenerLocked()
        log(String(format: "started fs=%.0f preset=alderCountyOfficial mode=%@ strength=%.2f boost=%.1fdB", fs, tuningModeValue.rawValue, strengthValue, boostDBValue))
    }

    private func stopLocked() {
        removeDeviceListenerLocked()
        if au != nil || tapID != 0 || aggID != 0 || ioProcID != nil {
            cleanupLocked()
        }
        setRunning(false)
        engineLock.lock()
        engine = nil
        engineLock.unlock()
        toneDSP.reset()
        signalLock.lock()
        tapCallbackCount = 0
        tapHasSignal = false
        tapStartTime = 0
        signalLock.unlock()
        log("stopped")
    }

    private func cleanupLocked() {
        if let unit = au {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            au = nil
        }
        if let proc = ioProcID, aggID != 0 {
            AudioDeviceStop(aggID, proc)
            AudioDeviceDestroyIOProcID(aggID, proc)
            ioProcID = nil
        }
        if aggID != 0 {
            AudioHardwareDestroyAggregateDevice(aggID)
            aggID = 0
        }
        if tapID != 0 {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = 0
        }
    }

    // MARK: - Ring buffer

    private func resetRing() {
        ringLock.lock()
        ringRead = 0
        ringWrite = 0
        ringCount = 0
        ringLock.unlock()
    }

    private func ringPush(l: UnsafePointer<Float>, r: UnsafePointer<Float>, frames: Int) {
        ringLock.lock()
        var w = ringWrite
        var read = ringRead
        var count = ringCount
        for i in 0..<frames {
            ring[w * 2] = l[i]
            ring[w * 2 + 1] = r[i]
            w += 1
            if w >= ringCap { w = 0 }
            if count < ringCap {
                count += 1
            } else {
                // 溢出：丢掉最旧的一帧，保持低延迟
                read += 1
                if read >= ringCap { read = 0 }
            }
        }
        ringWrite = w
        ringRead = read
        ringCount = count
        ringLock.unlock()
    }

    private func ringPop(l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        ringLock.lock()
        var rIdx = ringRead
        var count = ringCount
        var got = 0
        while got < frames && count > 0 {
            l[got] = ring[rIdx * 2]
            r[got] = ring[rIdx * 2 + 1]
            rIdx += 1
            if rIdx >= ringCap { rIdx = 0 }
            count -= 1
            got += 1
        }
        ringRead = rIdx
        ringCount = count
        ringLock.unlock()
        return got
    }

    // MARK: - Audio callbacks

    private func tapIO(inputData: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        let nBuf = abl.count
        guard nBuf > 0, let base = abl[0].mData else { return }
        let ch = Int(abl[0].mNumberChannels)
        let bytes = Int(abl[0].mDataByteSize)
        guard ch > 0 else { return }
        let frames = bytes / (4 * ch)
        if frames == 0 { return }
        let limit = min(frames, 8192)
        let src = base.assumingMemoryBound(to: Float.self)
        if nBuf >= 2 && abl[0].mNumberChannels == 1 {
            // 非交织多 buffer
            let rsrc = abl[1].mData!.assumingMemoryBound(to: Float.self)
            for i in 0..<limit {
                tapL[i] = src[i]; tapR[i] = rsrc[i]
            }
        } else if ch == 1 {
            for i in 0..<limit {
                let v = src[i]
                tapL[i] = v
                tapR[i] = v
            }
        } else {
            for i in 0..<limit {
                let lv = src[i * ch]
                let rv = ch > 1 ? src[i * ch + 1] : lv
                tapL[i] = lv; tapR[i] = rv
            }
        }

        var inputPeak: Float = 0
        for i in 0..<limit {
            let lv = abs(tapL[i]), rv = abs(tapR[i])
            if lv > inputPeak { inputPeak = lv }
            if rv > inputPeak { inputPeak = rv }
        }
        signalLock.lock()
        tapCallbackCount &+= 1
        if inputPeak > 1e-5 { tapHasSignal = true }
        signalLock.unlock()

        engineLock.lock()
        let eng = engine
        engineLock.unlock()
        if let eng {
            tapL.withUnsafeMutableBufferPointer { lp in
                tapR.withUnsafeMutableBufferPointer { rp in
                    eng.process(left: lp.baseAddress!, right: rp.baseAddress!, frames: limit)
                    toneDSP.process(left: lp.baseAddress!, right: rp.baseAddress!, frames: limit)
                    graphicEQ.process(left: lp.baseAddress!, right: rp.baseAddress!, frames: limit)
                }
            }
        }
        tapL.withUnsafeBufferPointer { lp in
            tapR.withUnsafeBufferPointer { rp in
                ringPush(l: lp.baseAddress!, r: rp.baseAddress!, frames: limit)
            }
        }
    }

    private func render(ioData: UnsafeMutablePointer<AudioBufferList>?, frames: Int) -> OSStatus {
        guard let ioData else { return noErr }
        let abl = UnsafeMutableAudioBufferListPointer(ioData)
        let n = min(frames, 8192)
        let got = renderL.withUnsafeMutableBufferPointer { lp in
            renderR.withUnsafeMutableBufferPointer { rp in
                ringPop(l: lp.baseAddress!, r: rp.baseAddress!, frames: n)
            }
        }
        if got < n {
            for i in got..<n {
                renderL[i] = 0
                renderR[i] = 0
            }
        }
        if abl.count >= 2 && abl[0].mNumberChannels == 1 && abl[1].mNumberChannels == 1 {
            let l = abl[0].mData!.assumingMemoryBound(to: Float.self)
            let r = abl[1].mData!.assumingMemoryBound(to: Float.self)
            for i in 0..<n { l[i] = renderL[i]; r[i] = renderR[i] }
        } else if let p = abl[0].mData {
            let ch = Int(abl[0].mNumberChannels)
            let dst = p.assumingMemoryBound(to: Float.self)
            if ch >= 2 {
                for i in 0..<n { dst[i * ch] = renderL[i]; dst[i * ch + 1] = renderR[i] }
            } else {
                for i in 0..<n { dst[i] = renderL[i] }
            }
        }
        return noErr
    }

    // MARK: - Device change listener

    private func installDeviceListenerLocked() {
        guard !deviceListenerInstalled else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + 0.2) {
                self.handleOutputRouteChangeLocked()
            }
        }
        let st = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, block)
        if st == noErr {
            deviceListenerInstalled = true
            deviceListenerBlock = block
        }
        installDataSourceListenerLocked(device: outputDeviceID)
    }

    /// 监听内建输出设备的数据源切换（扬声器 ↔ 耳机口）。
    private func installDataSourceListenerLocked(device: AudioDeviceID) {
        guard device != 0 else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                              mScope: kAudioObjectPropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + 0.15) {
                self.handleOutputRouteChangeLocked()
            }
        }
        let st = AudioObjectAddPropertyListenerBlock(device, &addr, queue, block)
        if st == noErr {
            dataSourceListenerDevice = device
            dataSourceListenerBlock = block
        }
    }

    private func removeDeviceListenerLocked() {
        if deviceListenerInstalled {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
            if let block = deviceListenerBlock {
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, block)
                deviceListenerBlock = nil
            }
            deviceListenerInstalled = false
        }
        if dataSourceListenerDevice != 0, let block = dataSourceListenerBlock {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                                  mScope: kAudioObjectPropertyScopeOutput,
                                                  mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(dataSourceListenerDevice, &addr, queue, block)
            dataSourceListenerBlock = nil
            dataSourceListenerDevice = 0
        }
    }

    private func handleOutputRouteChangeLocked() {
        guard isRunning else { return }
        if AudioOutputRoute.shouldBypass {
            log("output is headphone/external, bypassing and stopping pipeline")
            stopLocked()
            AudioEnhanceControl.reportRouteStopped()
            return
        }
        let dev = Self.defaultOutputDevice()
        if dev == outputDeviceID { return }
        log("default output device changed, restarting pipeline")
        stopLocked()
        do {
            try startLocked()
        } catch {
            let msg = (error as? AudioEnhancePipelineError)?.message ?? error.localizedDescription
            setRunning(false)
            log("restart failed: \(msg)")
            DispatchQueue.main.async {
                AudioEnhanceControl.reportPipelineFailure(msg)
            }
        }
    }
}
