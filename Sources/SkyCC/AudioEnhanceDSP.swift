import Foundation

/// RBJ 双二阶滤波器（音频增强 DSP 内部使用）
struct AudioEnhanceBiquad {
    var b0: Double = 1, b1: Double = 0, b2: Double = 0
    var a1: Double = 0, a2: Double = 0
    var z1: Double = 0, z2: Double = 0

    mutating func reset() { z1 = 0; z2 = 0 }

    @inline(__always)
    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    static func makePeaking(fs: Double, freq: Double, q: Double, gainDB: Double) -> AudioEnhanceBiquad {
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * .pi * freq / fs
        let cs = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha / A
        var bq = AudioEnhanceBiquad()
        bq.b0 = (1.0 + alpha * A) / a0
        bq.b1 = (-2.0 * cs) / a0
        bq.b2 = (1.0 - alpha * A) / a0
        bq.a1 = (-2.0 * cs) / a0
        bq.a2 = (1.0 - alpha / A) / a0
        return bq
    }

    static func makeHighPass(fs: Double, freq: Double, q: Double = 0.70710678) -> AudioEnhanceBiquad {
        let w0 = 2.0 * .pi * freq / fs
        let cs = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        var bq = AudioEnhanceBiquad()
        bq.b0 = ((1.0 + cs) / 2.0) / a0
        bq.b1 = (-(1.0 + cs)) / a0
        bq.b2 = ((1.0 + cs) / 2.0) / a0
        bq.a1 = (-2.0 * cs) / a0
        bq.a2 = (1.0 - alpha) / a0
        return bq
    }
}

/// 参数均衡段：(中心频率 Hz, Q, 增益 dB)，左右声道相同。
struct AudioEnhanceEQBand {
    let freq: Double
    let q: Double
    let gainDB: Double
}

/// QC71D（LAPQC71C/D，Realtek ALC269VC）Sound Research 预设：
/// 从官方 APO 包 `SEAPODAT.INTELAUDIO.FUNC_01&VEN_10EC&DEV_0269.zip` 内
/// `1/0/EFX/AnyOutput/AnyContent/Preset.bin`（QueenCountyRefresh 03162020）提取的 16 段参数均衡。
let qc71dAutoEQBands: [AudioEnhanceEQBand] = [
    AudioEnhanceEQBand(freq: 155.46, q: 2.1, gainDB: 12.49),
    AudioEnhanceEQBand(freq: 195.87, q: 2.1, gainDB: 6.68),
    AudioEnhanceEQBand(freq: 302.07, q: 2.1, gainDB: 0.48),
    AudioEnhanceEQBand(freq: 310.92, q: 4.0, gainDB: 3.21),
    AudioEnhanceEQBand(freq: 391.74, q: 2.1, gainDB: 4.29),
    AudioEnhanceEQBand(freq: 604.14, q: 2.1, gainDB: -3.69),
    AudioEnhanceEQBand(freq: 739.50, q: 4.0, gainDB: -5.42),
    AudioEnhanceEQBand(freq: 783.47, q: 2.1, gainDB: 0.25),
    AudioEnhanceEQBand(freq: 1173.88, q: 4.0, gainDB: 6.07),
    AudioEnhanceEQBand(freq: 1356.25, q: 4.0, gainDB: -4.29),
    AudioEnhanceEQBand(freq: 1810.37, q: 2.1, gainDB: -1.80),
    AudioEnhanceEQBand(freq: 2152.91, q: 2.4, gainDB: -5.45),
    AudioEnhanceEQBand(freq: 3044.67, q: 2.1, gainDB: 4.95),
    AudioEnhanceEQBand(freq: 3726.84, q: 4.0, gainDB: 8.72),
    AudioEnhanceEQBand(freq: 3948.45, q: 2.1, gainDB: -3.48),
    AudioEnhanceEQBand(freq: 5583.95, q: 2.1, gainDB: 1.56),
]

/// SkyCC 内置音频增强 DSP 引擎（独立进程内运行，不依赖外部 App）。
/// 链路: 高通保护 -> 16 段 QC71D AutoEQ（增益按强度缩放）-> M/S 立体声展宽
///       -> 前级预留 + 音量增益 -> 立体声联动限幅器 -> 软保护。
final class AudioEnhanceDSP: AudioEnhanceEngine {
    private(set) var sampleRate: Double = 48000
    private(set) var strength: Double = 0.70
    /// 响度增益（dB，独立于音效强度，补足 macOS 下偏小的扬声器音量）
    private(set) var boostDB: Double = 2.0

    private let bands: [AudioEnhanceEQBand]
    private var hpL = AudioEnhanceBiquad()
    private var hpR = AudioEnhanceBiquad()
    private var eqL: [AudioEnhanceBiquad] = []
    private var eqR: [AudioEnhanceBiquad] = []

    private var preGain: Double = 1.0
    private var boostGain: Double = 1.0
    private var width: Double = 1.0
    private var limiterGain: Double = 1.0
    private let limiterThreshold: Double = 0.89   // ≈ -1 dBFS
    private let limiterReleaseCoef: Double = 0.9997

    init(sampleRate: Double,
         bands: [AudioEnhanceEQBand] = qc71dAutoEQBands,
         strength: Double = 0.70,
         boostDB: Double = 2.0) {
        self.sampleRate = sampleRate
        self.bands = bands
        self.strength = max(0.0, min(1.0, strength))
        self.boostDB = max(0.0, min(15.0, boostDB))
        self.boostGain = pow(10.0, self.boostDB / 20.0)
        rebuild()
    }

    func setStrength(_ s: Double) {
        strength = max(0.0, min(1.0, s))
        rebuild()
    }

    /// 只改响度增益：不重建 EQ 系数，避免滤波器状态丢失造成爆音。
    func setBoostDB(_ db: Double) {
        boostDB = max(0.0, min(15.0, db))
        boostGain = pow(10.0, boostDB / 20.0)
    }

    private func rebuild() {
        let fs = sampleRate
        let s = strength
        // 高通：保护小尺寸扬声器，减少 60 Hz 以下无效行程
        hpL = AudioEnhanceBiquad.makeHighPass(fs: fs, freq: 58.0); hpR = hpL

        eqL = bands.map { AudioEnhanceBiquad.makePeaking(fs: fs, freq: $0.freq, q: $0.q, gainDB: $0.gainDB * s) }
        eqR = eqL

        // M/S 立体声展宽（最多 1.28）
        width = 1.0 + 0.28 * s

        // 前级预留：预设低频提升较大，留出余量避免限幅器频繁动作
        preGain = pow(10.0, (-4.0 * s) / 20.0)
        limiterGain = 1.0
    }

    /// 原地处理一块立体声数据（非交织 L/R 分离指针）
    func process(left L: UnsafeMutablePointer<Float>, right R: UnsafeMutablePointer<Float>, frames: Int) {
        let n = eqL.count
        for i in 0..<frames {
            var l = Double(L[i])
            var r = Double(R[i])

            l = hpL.process(l)
            r = hpR.process(r)

            for k in 0..<n {
                l = eqL[k].process(l)
                r = eqR[k].process(r)
            }

            // M/S 展宽 + 前级预留 + 响度增益
            let g = preGain * boostGain
            let mid = (l + r) * 0.5
            let side = (l - r) * 0.5 * width
            l = (mid + side) * g
            r = (mid - side) * g

            // 立体声联动限幅器
            let peak = max(abs(l), abs(r))
            if peak > limiterThreshold {
                let g = limiterThreshold / peak
                if g < limiterGain {
                    limiterGain = g
                } else {
                    limiterGain += (g - limiterGain) * 0.02
                }
            } else {
                limiterGain += (1.0 - limiterGain) * (1.0 - limiterReleaseCoef)
            }
            l *= limiterGain
            r *= limiterGain

            // 软保护
            L[i] = Float(Self.softClip(l))
            R[i] = Float(Self.softClip(r))
        }
    }

    @inline(__always)
    private static func softClip(_ x: Double) -> Double {
        let knee = 0.94
        let ax = abs(x)
        if ax <= knee { return x }
        let over = (ax - knee) / (1.0 - knee)
        let limited = knee + (1.0 - knee) * tanh(over)
        return x < 0 ? -limited : limited
    }
}