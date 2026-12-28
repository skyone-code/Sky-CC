import Foundation
import Accelerate

/// SkyCC 音频增强引擎统一接口（QC71D/11 代 X15 参数均衡引擎与 12 代 X15 整链引擎共用）。
protocol AudioEnhanceEngine: AnyObject {
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int)
    func setStrength(_ s: Double)
    func setBoostDB(_ db: Double)
}

// MARK: - 12 代 X15（Alder County / LAPAC71G/H）Sound Research 整链 DSP

private struct AlderCountyBiquadState {
    var x1: Float = 0
    var x2: Float = 0
    var y1: Double = 0
    var y2: Double = 0

    mutating func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }

    /// 与 NUCtool `sr_biquad_process` 一致的定点边界：
    /// 前馈三项按 Float32 计算，反馈历史按 Double 累积，输出截回 Float32。
    @inline(__always)
    mutating func process(_ c: AlderCountyBiquadCoeff, _ x: Float) -> Float {
        let b0x = c.b0 * x
        let b1x1 = c.b1 * x1
        let b2x2 = c.b2 * x2
        let acc = (b1x1 + b0x) + b2x2
        let yd = Double(acc) - Double(c.a1) * y1 - Double(c.a2) * y2
        let y = Float(yd)
        x2 = x1
        x1 = x
        y2 = y1
        y1 = yd
        return y
    }
}

private struct AlderCountyDynamicsState {
    var env: Float = 0
    var gain: Float = 1

    mutating func reset() { env = 0; gain = 1 }

    @inline(__always)
    mutating func process(_ m: AlderCountyModel.DynamicsModel, detector: Float, x: Float) -> Float {
        let a = abs(detector)
        var e = env
        if a > e { e = a } else { e *= m.decay }
        env = e
        let diff = (e * gain) - m.threshold
        let coeff = diff >= 0 ? m.attackCoeff : m.releaseCoeff
        var ng = gain * coeff
        if ng > m.maxGain { ng = m.maxGain } else if ng < m.minGain { ng = m.minGain }
        gain = ng
        return x * ng
    }
}

private struct AlderCountyLimiterState {
    var env: Float = 0
    var gain: Float = 1
    var index: Int = 0

    mutating func reset() { env = 0; gain = 1; index = 0 }
}

// MARK: - AutoLevel 5 段多频压缩（官方 AnyOutput 预设参数）

private struct AutoLevelBiquadCoeff {
    let b0: Float
    let b1: Float
    let b2: Float
    let a1: Float
    let a2: Float
}

private struct AutoLevelBiquadState {
    var z1: Float = 0
    var z2: Float = 0

    mutating func reset() { z1 = 0; z2 = 0 }

    @inline(__always)
    mutating func process(_ c: AutoLevelBiquadCoeff, _ x: Float) -> Float {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }
}

private struct AutoLevelDynamicsModel {
    let threshold: Float
    let decay: Float
    let attackCoeff: Float
    let releaseCoeff: Float
    let minGain: Float
    let maxGain: Float

    init(targetDB: Double, envDecayMS: Double, attackMS: Double, releaseMS: Double,
         minGainDB: Double, maxGainDB: Double, sampleRate: Double = 48000) {
        let sr = sampleRate > 0 ? sampleRate : 48000
        self.threshold = Float(pow(10.0, targetDB / 20.0))
        self.decay = Float(exp(-1000.0 / (envDecayMS * sr)))
        self.attackCoeff = Float(1.0 - 1000.0 / (attackMS * sr))
        self.releaseCoeff = Float(1.0 + 1000.0 / (releaseMS * sr))
        self.minGain = Float(pow(10.0, minGainDB / 20.0))
        self.maxGain = Float(pow(10.0, maxGainDB / 20.0))
    }
}

private struct AutoLevelDynamicsState {
    var env: Float = 0
    var gain: Float = 1

    mutating func reset() { env = 0; gain = 1 }

    /// 立体声联动检测，五段各自独立压缩，增益同时作用于左右声道。
    @inline(__always)
    mutating func process(_ m: AutoLevelDynamicsModel, _ l: Float, _ r: Float) -> (Float, Float) {
        let det = (0.5 * (l * l + r * r)).squareRoot()
        var e = env
        if det > e { e = det } else { e *= m.decay }
        env = e
        let diff = e * gain - m.threshold
        let coeff = diff >= 0 ? m.attackCoeff : m.releaseCoeff
        var ng = gain * coeff
        if ng > m.maxGain { ng = m.maxGain } else if ng < m.minGain { ng = m.minGain }
        gain = ng
        return (l * ng, r * ng)
    }
}

private struct AutoLevelCrossoverState {
    var lpL0 = AutoLevelBiquadState()
    var lpL1 = AutoLevelBiquadState()
    var lpR0 = AutoLevelBiquadState()
    var lpR1 = AutoLevelBiquadState()
    var hpL0 = AutoLevelBiquadState()
    var hpL1 = AutoLevelBiquadState()
    var hpR0 = AutoLevelBiquadState()
    var hpR1 = AutoLevelBiquadState()

    mutating func reset() {
        lpL0.reset(); lpL1.reset(); lpR0.reset(); lpR1.reset()
        hpL0.reset(); hpL1.reset(); hpR0.reset(); hpR1.reset()
    }
}

/// AutoLevel 手动开启时使用预设中保存的 AnyOutput 参数（5 段 MBC）。
/// 注意：官方全部 8 个 Preset 中 AutoLevel 的 Enable(-6) 均为 0，官方默认整模块旁路；
/// 该开关属于手动强制开启的实验性增强，默认必须关闭。
private enum AutoLevelPreset {
    static let crossoverFreqs: [Double] = [300, 1500, 7000, 12000]

    static let bandTargetsDB: [Double] = [-4, 0, 0, -4, -9]
    static let bandAttackMS: [Double] = [1, 10, 4, 2, 2]
    static let bandReleaseMS: [Double] = [300, 200, 80, 40, 40.85]
    static let bandMaxGainDB: [Double] = [4, 3, 3, 4, 9]
    static let bandMinGainDB: Double = -26.444
    static let envDecayMS: Double = 200

    static func makeModels() -> [AutoLevelDynamicsModel] {
        (0..<5).map { i in
            AutoLevelDynamicsModel(targetDB: bandTargetsDB[i],
                                   envDecayMS: envDecayMS,
                                   attackMS: bandAttackMS[i],
                                   releaseMS: bandReleaseMS[i],
                                   minGainDB: bandMinGainDB,
                                   maxGainDB: bandMaxGainDB[i])
        }
    }

    static func makeBiquad(freq: Double, highPass: Bool, sampleRate: Double = 48000) -> AutoLevelBiquadCoeff {
        let sr = sampleRate > 0 ? sampleRate : 48000
        let w0 = 2.0 * Double.pi * freq / sr
        let cw = cos(w0)
        let sw = sin(w0)
        let q = 0.7071067811865476
        let alpha = sw / (2.0 * q)
        var b0: Double, b1: Double, b2: Double
        if highPass {
            b0 = (1.0 + cw) / 2.0
            b1 = -(1.0 + cw)
            b2 = (1.0 + cw) / 2.0
        } else {
            b0 = (1.0 - cw) / 2.0
            b1 = 1.0 - cw
            b2 = (1.0 - cw) / 2.0
        }
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cw
        let a2 = 1.0 - alpha
        return AutoLevelBiquadCoeff(b0: Float(b0 / a0), b1: Float(b1 / a0), b2: Float(b2 / a0),
                                    a1: Float(a1 / a0), a2: Float(a2 / a0))
    }
}

/// 12 代 NUC X15（Alder County，LAPAC71G/H）的 SoundEdge Music mode-0 整链移植。
/// 对应 NUCtool Linux 包里的 `sr_music.so`（48 kHz 立体声模型），完整包含：
/// parallel0 → stereo → parallel1 → parallel2 → 总增益 → 每声道 2 段双二阶 +
/// 512 抽头线性相位 FIR → post 10 段双二阶 → 两级 RMS 动态 → 192 样本前瞻限幅 → ±1 钳位。
///
/// 音频增强开关语义：
/// - 100% 音效强度：直接使用官方混合增益；
/// - 0 dB 音量增益：后级 +8 dB 前级增益由模型固定提供，再由官方动态/限幅保护峰值。
/// 当输出设备不是 48 kHz 时，内部用线性重采样桥接到 48 kHz 处理再转回。
final class AlderCountyAudioDSP: AudioEnhanceEngine {
    private let inputSampleRate: Double
    private var strength: Float = 0.70
    private var boostDB: Float = 2.0
    private var postGainEff: Float
    private var mode: NUCMode
    private var modePreset: AlderCountyModel.ModePreset
    private let usesModePreset: Bool
    private let autoLevelEnabled: Bool

    // AutoLevel 状态（48 kHz，5 段分频 + 5 段联动压缩）
    private var alXoverStates = [AutoLevelCrossoverState](repeating: AutoLevelCrossoverState(), count: 4)
    private let alLpCoeffs: [AutoLevelBiquadCoeff]
    private let alHpCoeffs: [AutoLevelBiquadCoeff]
    private let alDynamicsModels: [AutoLevelDynamicsModel]
    private var alDynamicsStates = [AutoLevelDynamicsState](repeating: AutoLevelDynamicsState(), count: 5)
    private var alBandL: [[Float]]
    private var alBandR: [[Float]]
    private var alWorkL: [Float]
    private var alWorkR: [Float]
    private var alNextL: [Float]
    private var alNextR: [Float]
    private var alOutL: [Float]
    private var alOutR: [Float]

    // 并联 / 立体声状态
    private var p0States = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 3)
    private var p1StatesL = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 1)
    private var p1StatesR = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 1)
    private var p2StatesL = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 2)
    private var p2StatesR = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 2)
    private var stereoMidStates = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 4)
    private var stereoSideStateL = AlderCountyBiquadState()
    private var stereoSideStateR = AlderCountyBiquadState()
    private var stereoDelayL = [Float](repeating: 0, count: AlderCountyModel.stereoDelayLen)
    private var stereoDelayR = [Float](repeating: 0, count: AlderCountyModel.stereoDelayLen)
    private var stereoIdxL = 0
    private var stereoIdxR = 0

    // 输出级状态
    private var preStatesL = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 2)
    private var preStatesR = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 2)
    private var postStatesL = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 10)
    private var postStatesR = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 10)
    private var masterEqStatesL = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 20)
    private var masterEqStatesR = [AlderCountyBiquadState](repeating: AlderCountyBiquadState(), count: 20)
    private var histL = [Float](repeating: 0, count: 512)
    private var histR = [Float](repeating: 0, count: 512)
    private var dynL = [AlderCountyDynamicsState](repeating: AlderCountyDynamicsState(), count: 2)
    private var dynR = [AlderCountyDynamicsState](repeating: AlderCountyDynamicsState(), count: 2)
    private var powerL: [Float] = [0, 0]
    private var powerR: [Float] = [0, 0]
    private var limStateL = AlderCountyLimiterState()
    private var limStateR = AlderCountyLimiterState()
    private var limDelayL = [Float](repeating: 0, count: AlderCountyModel.limiter.delayLen)
    private var limDelayR = [Float](repeating: 0, count: AlderCountyModel.limiter.delayLen)

    // 分块临时缓冲（固定最多 512 帧，避免音频线程分配）
    private let chunkSize = 512
    private var wetL: [Float]
    private var wetR: [Float]
    private var midBuf: [Float]
    private var sideL: [Float]
    private var sideR: [Float]
    private var bufL: [Float]
    private var bufR: [Float]
    private var outBuf: [Float]
    private var convPad: [Double]
    private var convOut: [Double]
    private let firRevDouble: [Double]

    // 非 48 kHz 重采样桥
    private let needsResample: Bool
    private var resampleState: LinearResampleState
    private var chainInputL: [Float]
    private var chainInputR: [Float]
    private var chainOutputL: [Float]
    private var chainOutputR: [Float]
    private var outFifo: [Float]
    private var outFifoR: [Float]
    private var outFifoRead = 0
    private var outFifoCount = 0

    init(sampleRate: Double, strength: Double = 0.70, boostDB: Double = 2.0, mode: NUCMode = .anyContent,
         official: Bool = false, autoLevel: Bool = false) {
        self.inputSampleRate = sampleRate > 0 ? sampleRate : 48000
        self.mode = mode
        self.modePreset = AlderCountyModel.preset(for: mode)
        self.usesModePreset = official
        self.autoLevelEnabled = autoLevel
        self.strength = Float(max(0.0, min(1.0, strength)))
        self.boostDB = Float(max(0.0, min(15.0, boostDB)))
        let boost = pow(10.0, Double(self.boostDB) / 20.0)
        self.postGainEff = Float(Double(AlderCountyModel.postGain) * boost)
        let fir = AlderCountyModel.outputFIR.map { Double($0) }
        self.firRevDouble = Array(fir.reversed())
        self.wetL = [Float](repeating: 0, count: chunkSize)
        self.wetR = [Float](repeating: 0, count: chunkSize)
        self.midBuf = [Float](repeating: 0, count: chunkSize)
        self.sideL = [Float](repeating: 0, count: chunkSize)
        self.sideR = [Float](repeating: 0, count: chunkSize)
        self.bufL = [Float](repeating: 0, count: chunkSize)
        self.bufR = [Float](repeating: 0, count: chunkSize)
        self.outBuf = [Float](repeating: 0, count: chunkSize)
        self.convPad = [Double](repeating: 0, count: 2048)
        self.convOut = [Double](repeating: 0, count: 1536)
        self.needsResample = abs(inputSampleRate - 48000.0) > 0.5
        self.resampleState = LinearResampleState()
        self.chainInputL = [Float](repeating: 0, count: 32768)
        self.chainInputR = [Float](repeating: 0, count: 32768)
        self.chainOutputL = [Float](repeating: 0, count: 32768)
        self.chainOutputR = [Float](repeating: 0, count: 32768)
        self.outFifo = [Float](repeating: 0, count: 32768)
        self.outFifoR = [Float](repeating: 0, count: 32768)

        self.alLpCoeffs = AutoLevelPreset.crossoverFreqs.map { AutoLevelPreset.makeBiquad(freq: $0, highPass: false) }
        self.alHpCoeffs = AutoLevelPreset.crossoverFreqs.map { AutoLevelPreset.makeBiquad(freq: $0, highPass: true) }
        self.alDynamicsModels = AutoLevelPreset.makeModels()
        self.alBandL = Array(repeating: [Float](repeating: 0, count: chunkSize), count: 5)
        self.alBandR = Array(repeating: [Float](repeating: 0, count: chunkSize), count: 5)
        self.alWorkL = [Float](repeating: 0, count: chunkSize)
        self.alWorkR = [Float](repeating: 0, count: chunkSize)
        self.alNextL = [Float](repeating: 0, count: chunkSize)
        self.alNextR = [Float](repeating: 0, count: chunkSize)
        self.alOutL = [Float](repeating: 0, count: chunkSize)
        self.alOutR = [Float](repeating: 0, count: chunkSize)
    }

    private var p0Mix: Float { usesModePreset ? modePreset.p0Mix : AlderCountyModel.p0Mix }
    private var p1Mix: Float { usesModePreset ? modePreset.p1Mix : AlderCountyModel.p1Mix }
    private var stereoMix: Float { usesModePreset ? modePreset.stereoMix : AlderCountyModel.stereoMix }
    private var p2Mix: Float { usesModePreset ? modePreset.p2Mix : AlderCountyModel.p2Mix }

    func setStrength(_ s: Double) {
        strength = Float(max(0.0, min(1.0, s)))
    }

    func setBoostDB(_ db: Double) {
        boostDB = Float(max(0.0, min(15.0, db)))
        let boost = pow(10.0, Double(boostDB) / 20.0)
        postGainEff = Float(Double(AlderCountyModel.postGain) * boost)
    }

    func setMode(_ newMode: NUCMode) {
        guard newMode != mode else { return }
        mode = newMode
        modePreset = AlderCountyModel.preset(for: newMode)
        for i in 0..<masterEqStatesL.count {
            masterEqStatesL[i].reset()
            masterEqStatesR[i].reset()
        }
    }

    func reset() {
        for i in 0..<p0States.count { p0States[i].reset() }
        for i in 0..<p1StatesL.count { p1StatesL[i].reset(); p1StatesR[i].reset() }
        for i in 0..<p2StatesL.count { p2StatesL[i].reset(); p2StatesR[i].reset() }
        for i in 0..<stereoMidStates.count { stereoMidStates[i].reset() }
        stereoSideStateL.reset(); stereoSideStateR.reset()
        for i in 0..<stereoDelayL.count { stereoDelayL[i] = 0; stereoDelayR[i] = 0 }
        stereoIdxL = 0; stereoIdxR = 0
        for i in 0..<preStatesL.count { preStatesL[i].reset(); preStatesR[i].reset() }
        for i in 0..<postStatesL.count { postStatesL[i].reset(); postStatesR[i].reset() }
        for i in 0..<masterEqStatesL.count { masterEqStatesL[i].reset(); masterEqStatesR[i].reset() }
        for i in 0..<512 { histL[i] = 0; histR[i] = 0 }
        for i in 0..<2 { dynL[i].reset(); dynR[i].reset(); powerL[i] = 0; powerR[i] = 0 }
        limStateL.reset(); limStateR.reset()
        for i in 0..<limDelayL.count { limDelayL[i] = 0; limDelayR[i] = 0 }
        resampleState.reset()
        outFifoRead = 0; outFifoCount = 0
        for i in 0..<alXoverStates.count { alXoverStates[i].reset() }
        for i in 0..<alDynamicsStates.count { alDynamicsStates[i].reset() }
    }

    // MARK: - 对外入口

    func process(left L: UnsafeMutablePointer<Float>, right R: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        if !needsResample {
            var off = 0
            while off < frames {
                let m = min(chunkSize, frames - off)
                for i in 0..<m {
                    bufL[i] = L[off + i]
                    bufR[i] = R[off + i]
                }
                processChunk48K(inputL: &bufL, inputR: &bufR, n: m)
                for i in 0..<m {
                    L[off + i] = bufL[i]
                    R[off + i] = bufR[i]
                }
                off += m
            }
        } else {
            processWithResample(left: L, right: R, frames: frames)
        }
    }

    // MARK: - 48 kHz 核心链路

    private func processChunk48K(inputL: inout [Float], inputR: inout [Float], n: Int) {
        // 1) parallel0（单声道湿声）
        processParallelMono(inputL: &inputL, inputR: &inputR, n: n)
        // 2) stereo
        processStereo(inputL: &inputL, inputR: &inputR, n: n)
        // 3) parallel1
        processParallelStereo(inputL: &inputL, inputR: &inputR,
                              coeffs: AlderCountyModel.p1Biquads,
                              statesL: &p1StatesL, statesR: &p1StatesR,
                              mix: p1Mix, n: n)
        // 4) parallel2
        processParallelStereo(inputL: &inputL, inputR: &inputR,
                              coeffs: AlderCountyModel.p2Biquads,
                              statesL: &p2StatesL, statesR: &p2StatesR,
                              mix: p2Mix, n: n)
        // 4.5) 官方 AutoLevel（5 段多频压缩，位于并联链之后、SCal 输出级之前）
        if autoLevelEnabled {
            processAutoLevel(inputL: &inputL, inputR: &inputR, n: n)
        }
        // 5) 总增益
        let g = AlderCountyModel.chainGain
        for i in 0..<n {
            inputL[i] = inputL[i] * g
            inputR[i] = inputR[i] * g
        }
        // 5.5) 官方模式（仅 12 代官方引擎）：目标曲线补偿均衡
        if usesModePreset && !modePreset.equalizer.isEmpty {
            applyBiquads(&inputL, coeffs: modePreset.equalizer, states: &masterEqStatesL, n: n)
            applyBiquads(&inputR, coeffs: modePreset.equalizer, states: &masterEqStatesR, n: n)
            let trim = modePreset.trimGain
            if trim != 1.0 {
                for i in 0..<n {
                    inputL[i] *= trim
                    inputR[i] *= trim
                }
            }
        }
        // 6) 输出级（双二阶 + FIR + post + 限幅）
        processOutputChannel(buf: &inputL, n: n,
                             pre: &preStatesL, post: &postStatesL,
                             hist: &histL, dyn: &dynL, power: &powerL,
                             limState: &limStateL, limDelay: &limDelayL)
        processOutputChannel(buf: &inputR, n: n,
                             pre: &preStatesR, post: &postStatesR,
                             hist: &histR, dyn: &dynR, power: &powerR,
                             limState: &limStateR, limDelay: &limDelayR)
    }

    @inline(__always)
    private func applyBiquads(_ buf: inout [Float], coeffs: [AlderCountyBiquadCoeff],
                              states: inout [AlderCountyBiquadState], n: Int) {
        for k in 0..<coeffs.count {
            let c = coeffs[k]
            var st = states[k]
            for i in 0..<n {
                buf[i] = st.process(c, buf[i])
            }
            states[k] = st
        }
    }

    private func processParallelMono(inputL: inout [Float], inputR: inout [Float], n: Int) {
        for i in 0..<n {
            wetL[i] = (inputL[i] + inputR[i]) * 0.5
        }
        applyBiquads(&wetL, coeffs: AlderCountyModel.p0Biquads, states: &p0States, n: n)
        let mix = p0Mix * strength
        for i in 0..<n {
            let w = wetL[i] * mix
            inputL[i] = inputL[i] + w
            inputR[i] = inputR[i] + w
        }
    }

    private func processParallelStereo(inputL: inout [Float], inputR: inout [Float],
                                       coeffs: [AlderCountyBiquadCoeff],
                                       statesL: inout [AlderCountyBiquadState],
                                       statesR: inout [AlderCountyBiquadState],
                                       mix baseMix: Float, n: Int) {
        for i in 0..<n {
            wetL[i] = inputL[i]
            wetR[i] = inputR[i]
        }
        applyBiquads(&wetL, coeffs: coeffs, states: &statesL, n: n)
        applyBiquads(&wetR, coeffs: coeffs, states: &statesR, n: n)
        let mix = baseMix * strength
        for i in 0..<n {
            inputL[i] = inputL[i] + wetL[i] * mix
            inputR[i] = inputR[i] + wetR[i] * mix
        }
    }

    private func processStereo(inputL: inout [Float], inputR: inout [Float], n: Int) {
        for i in 0..<n {
            midBuf[i] = (inputL[i] + inputR[i]) * 0.5
        }
        applyBiquads(&midBuf, coeffs: AlderCountyModel.stereoMidBiquads,
                     states: &stereoMidStates, n: n)
        let center = AlderCountyModel.stereoCenterGain
        for i in 0..<n {
            let m = midBuf[i] * center
            sideL[i] = inputL[i] - m
            sideR[i] = inputR[i] - m
        }
        // 侧声道 7 样本延迟反馈（组合滤波）
        let dlen = AlderCountyModel.stereoDelayLen
        let dgain = AlderCountyModel.stereoDelayGain
        var idxL = stereoIdxL
        var idxR = stereoIdxR
        for i in 0..<n {
            let vL = sideL[i]
            let oldL = stereoDelayL[idxL]
            stereoDelayL[idxL] = vL
            idxL += 1; if idxL >= dlen { idxL = 0 }
            sideL[i] = oldL * dgain + vL

            let vR = sideR[i]
            let oldR = stereoDelayR[idxR]
            stereoDelayR[idxR] = vR
            idxR += 1; if idxR >= dlen { idxR = 0 }
            sideR[i] = oldR * dgain + vR
        }
        stereoIdxL = idxL
        stereoIdxR = idxR

        let sideBq = AlderCountyModel.stereoSideBiquad
        var stL = stereoSideStateL
        var stR = stereoSideStateR
        for i in 0..<n {
            sideL[i] = stL.process(sideBq, sideL[i])
            sideR[i] = stR.process(sideBq, sideR[i])
        }
        stereoSideStateL = stL
        stereoSideStateR = stR

        let mix = stereoMix * strength
        for i in 0..<n {
            inputL[i] = inputL[i] + sideL[i] * mix
            inputR[i] = inputR[i] + sideR[i] * mix
        }
    }

    private func processAutoLevel(inputL: inout [Float], inputR: inout [Float], n: Int) {
        for i in 0..<n {
            alWorkL[i] = inputL[i]
            alWorkR[i] = inputR[i]
            alOutL[i] = 0
            alOutR[i] = 0
        }
        // 4 级 LR4 分频树：300 → 1500 → 7000 → 12000 Hz，得到 5 个频段
        for k in 0..<4 {
            var st = alXoverStates[k]
            let lp = alLpCoeffs[k]
            let hp = alHpCoeffs[k]
            for i in 0..<n {
                var l = alWorkL[i]
                l = st.lpL0.process(lp, l); l = st.lpL1.process(lp, l)
                var r = alWorkR[i]
                r = st.lpR0.process(lp, r); r = st.lpR1.process(lp, r)
                alBandL[k][i] = l
                alBandR[k][i] = r

                var hl = alWorkL[i]
                hl = st.hpL0.process(hp, hl); hl = st.hpL1.process(hp, hl)
                var hr = alWorkR[i]
                hr = st.hpR0.process(hp, hr); hr = st.hpR1.process(hp, hr)
                alNextL[i] = hl
                alNextR[i] = hr
            }
            alXoverStates[k] = st
            if k == 3 {
                for i in 0..<n {
                    alBandL[4][i] = alNextL[i]
                    alBandR[4][i] = alNextR[i]
                }
            } else {
                swap(&alWorkL, &alNextL)
                swap(&alWorkR, &alNextR)
            }
        }
        // 每段独立压缩，左右声道共用同一检测与增益
        for b in 0..<5 {
            var st = alDynamicsStates[b]
            let m = alDynamicsModels[b]
            for i in 0..<n {
                let (l, r) = st.process(m, alBandL[b][i], alBandR[b][i])
                alOutL[i] += l
                alOutR[i] += r
            }
            alDynamicsStates[b] = st
        }
        for i in 0..<n {
            inputL[i] = alOutL[i]
            inputR[i] = alOutR[i]
        }
    }

    private func processOutputChannel(buf: inout [Float], n: Int,
                                      pre: inout [AlderCountyBiquadState],
                                      post: inout [AlderCountyBiquadState],
                                      hist: inout [Float],
                                      dyn: inout [AlderCountyDynamicsState],
                                      power: inout [Float],
                                      limState: inout AlderCountyLimiterState,
                                      limDelay: inout [Float]) {
        // 拷贝并把输入级的 2 个双二阶跑完
        for i in 0..<n { outBuf[i] = buf[i] }
        applyBiquads(&outBuf, coeffs: AlderCountyModel.outputPreBiquads, states: &pre, n: n)

        // 512 抽头 FIR（重叠相加，Double 累加；vDSP 加速）
        let convLen = n + 511
        let padLen = convLen + 511   // vDSP_convD 输入长度 = N + P - 1 = n + 1022
        for i in 0..<padLen { convPad[i] = 0 }
        for i in 0..<n { convPad[511 + i] = Double(outBuf[i]) }
        convOut.withUnsafeMutableBufferPointer { cbuf in
            convPad.withUnsafeBufferPointer { pbuf in
                firRevDouble.withUnsafeBufferPointer { kbuf in
                    vDSP_convD(pbuf.baseAddress!, 1, kbuf.baseAddress!, 1,
                               cbuf.baseAddress!, 1,
                               vDSP_Length(convLen), vDSP_Length(512))
                }
            }
        }
        for i in 0..<n {
            buf[i] = Float(Double(hist[i]) + convOut[i])
        }
        for i in 0..<512 {
            let t = i + n
            var v: Double = t < convLen ? convOut[t] : 0
            if t < 512 { v += Double(hist[t]) }
            hist[i] = Float(v)
        }

        // 后级 10 段双二阶
        applyBiquads(&buf, coeffs: AlderCountyModel.postBiquads, states: &post, n: n)

        // 总增益（含 +2 dB 音量增益）
        let pg = postGainEff
        for i in 0..<n { buf[i] = buf[i] * pg }

        // 两级 RMS 动态
        let pow0 = AlderCountyModel.postPowerCoeffs[0]
        let pow1 = AlderCountyModel.postPowerCoeffs[1]
        for stage in 0..<2 {
            let model = stage == 0 ? AlderCountyModel.dyn1 : AlderCountyModel.dyn2
            let pc = stage == 0 ? pow0 : pow1
            var p = power[stage]
            var st = dyn[stage]
            for i in 0..<n {
                let x = buf[i]
                let x2 = x * x
                p = x2 + (p - x2) * pc
                let rms: Float = p >= 0 ? p.squareRoot() : Float.nan
                buf[i] = st.process(model, detector: rms, x: x)
            }
            power[stage] = p
            dyn[stage] = st
        }

        // 192 样本前瞻限幅
        let lm = AlderCountyModel.limiter
        var env = limState.env
        var gain = limState.gain
        var idx = limState.index
        let dl = lm.delayLen
        for i in 0..<n {
            let x = buf[i]
            let a = abs(x)
            if a > env { env = a } else { env *= lm.decay }
            let diff = (env * gain) - lm.threshold
            let coeff = diff >= 0 ? lm.attackCoeff : lm.releaseCoeff
            var ng = gain - diff * coeff
            if ng > lm.maxGain { ng = lm.maxGain } else if ng < lm.minGain { ng = lm.minGain }
            gain = ng
            let delayed = limDelay[idx]
            limDelay[idx] = x
            idx += 1
            if idx >= dl { idx = 0 }
            buf[i] = delayed * gain
        }
        limState.env = env
        limState.gain = gain
        limState.index = idx

        // ±1 钳位
        let hi = AlderCountyModel.clampHigh
        let lo = AlderCountyModel.clampLow
        for i in 0..<n {
            let v = buf[i]
            if v > hi { buf[i] = hi } else if v < lo { buf[i] = lo }
        }
    }

    // MARK: - 非 48 kHz 重采样桥

    private func processWithResample(left L: UnsafeMutablePointer<Float>,
                                     right R: UnsafeMutablePointer<Float>, frames: Int) {
        // 输入 fs → 48 kHz
        let inCount = resampleInputTo48K(srcL: L, srcR: R, n: frames)
        // 48 kHz 整链，按 512 帧分块
        var off = 0
        while off < inCount {
            let m = min(chunkSize, inCount - off)
            for i in 0..<m {
                bufL[i] = chainInputL[off + i]
                bufR[i] = chainInputR[off + i]
            }
            processChunk48K(inputL: &bufL, inputR: &bufR, n: m)
            for i in 0..<m {
                chainOutputL[off + i] = bufL[i]
                chainOutputR[off + i] = bufR[i]
            }
            off += m
        }
        // 48 kHz → 输入 fs，写入输出 FIFO
        resampleOutputToDevice(srcL: chainOutputL, srcR: chainOutputR, n: inCount)
        // 取 n 帧给管线
        for i in 0..<frames {
            if outFifoCount > 0 {
                L[i] = outFifo[outFifoRead]
                R[i] = outFifoR[outFifoRead]
                outFifoRead += 1
                if outFifoRead >= outFifo.count { outFifoRead = 0 }
                outFifoCount -= 1
            } else {
                L[i] = 0
                R[i] = 0
            }
        }
    }

    private func resampleInputTo48K(srcL: UnsafeMutablePointer<Float>,
                                    srcR: UnsafeMutablePointer<Float>, n: Int) -> Int {
        // 输出到 chainInputL/R，容量 4096；输入块通常 <= 4096 帧
        let step = inputSampleRate / 48000.0
        var pos = resampleState.inPos
        var outN = 0
        var carryL = resampleState.inCarryL
        var carryR = resampleState.inCarryR
        if !resampleState.inPrimed {
            carryL = srcL[0]; carryR = srcR[0]
            resampleState.inPrimed = true
            pos = 0
        }
        let cap = chainInputL.count
        while pos < Double(n - 1) && outN < cap {
            let k = Int(floor(pos))
            let f = Float(pos - Double(k))
            let x0L: Float = k < 0 ? carryL : srcL[k]
            let x1L: Float = k + 1 < n ? srcL[k + 1] : srcL[n - 1]
            let x0R: Float = k < 0 ? carryR : srcR[k]
            let x1R: Float = k + 1 < n ? srcR[k + 1] : srcR[n - 1]
            chainInputL[outN] = x0L + (x1L - x0L) * f
            chainInputR[outN] = x0R + (x1R - x0R) * f
            outN += 1
            pos += step
        }
        if n > 0 {
            carryL = srcL[n - 1]
            carryR = srcR[n - 1]
        }
        resampleState.inCarryL = carryL
        resampleState.inCarryR = carryR
        resampleState.inPos = pos - Double(n)
        return outN
    }

    private func appendOutFifo(l: Float, r: Float) {
        let cap = outFifo.count
        if outFifoCount >= cap {
            // 溢出：丢弃最旧一帧
            outFifoRead += 1
            if outFifoRead >= cap { outFifoRead = 0 }
            outFifoCount -= 1
        }
        var w = outFifoRead + outFifoCount
        if w >= cap { w -= cap }
        outFifo[w] = l
        outFifoR[w] = r
        outFifoCount += 1
    }

    private func resampleOutputToDevice(srcL: [Float], srcR: [Float], n: Int) {
        // 48 kHz → inputSampleRate
        let step = 48000.0 / inputSampleRate
        var pos = resampleState.outPos
        var outN = 0
        if !resampleState.outPrimed {
            resampleState.outPrimed = true
            pos = 0
            resampleState.outCarryL = n > 0 ? srcL[0] : 0
            resampleState.outCarryR = n > 0 ? srcR[0] : 0
        }
        let carryL = resampleState.outCarryL
        let carryR = resampleState.outCarryR
        while pos < Double(n - 1) {
            let k = Int(floor(pos))
            let f = Float(pos - Double(k))
            let x0L: Float = k < 0 ? carryL : srcL[k]
            let x1L: Float = k + 1 < n ? srcL[k + 1] : srcL[n - 1]
            let x0R: Float = k < 0 ? carryR : srcR[k]
            let x1R: Float = k + 1 < n ? srcR[k + 1] : srcR[n - 1]
            appendOutFifo(l: x0L + (x1L - x0L) * f, r: x0R + (x1R - x0R) * f)
            outN += 1
            pos += step
        }
        if n > 0 {
            resampleState.outCarryL = srcL[n - 1]
            resampleState.outCarryR = srcR[n - 1]
        }
        resampleState.outPos = pos - Double(n)
        _ = outN
    }
}

/// 非 48 kHz 输出设备时使用的线性重采样状态。
private struct LinearResampleState {
    var inPrimed = false
    var inCarryL: Float = 0
    var inCarryR: Float = 0
    var inPos: Double = 0

    var outPrimed = false
    var outCarryL: Float = 0
    var outCarryR: Float = 0
    var outPos: Double = 0

    mutating func reset() {
        inPrimed = false; inCarryL = 0; inCarryR = 0; inPos = 0
        outPrimed = false; outCarryL = 0; outCarryR = 0; outPos = 0
    }
}