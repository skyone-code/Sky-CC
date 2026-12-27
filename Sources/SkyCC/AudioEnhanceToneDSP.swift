import Foundation

/// NUCtool Windows「音频调优」的音效模式与四项微调。
/// Windows 原版把参数交给 Sound Research APO；macOS 侧在 12 代整链后
/// 用等效的搁架/峰值滤波与立体声宽度实现一组可听、可调的对应控制。
enum NUCMode: String, CaseIterable, Identifiable {
    case anyContent = "AnyContent"
    case voice = "Voice"
    case movie = "Movie"
    case gaming = "Gaming"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .anyContent: return "音乐"
        case .voice: return "语音"
        case .movie: return "电影"
        case .gaming: return "游戏"
        }
    }
}

final class ToneDSP {
    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0
        var a1: Float = 0, a2: Float = 0
        var z1L: Float = 0, z2L: Float = 0
        var z1R: Float = 0, z2R: Float = 0
    }

    private let lock = NSLock()
    private var active = false
    private var low = Biquad()
    private var mid = Biquad()
    private var high = Biquad()
    private var width: Float = 1.0
    private var sampleRate: Double = 48000

    func update(mode: NUCMode, bass: Double, detail: Double, voice: Double, surround: Double,
                sampleRate: Double, useModeProfile: Bool = true) {
        let sr = sampleRate > 0 ? sampleRate : 48000
        let b = max(0, min(100, bass)) / 100.0
        let d = max(0, min(100, detail)) / 100.0
        let v = max(0, min(100, voice)) / 100.0
        let s = max(0, min(100, surround)) / 100.0

        // 四项滑块以 50 为中性点；模式提供少量官方风格的基础取向。
        var lowGain = (b - 0.5) * 12.0
        var midGain = (v - 0.5) * 10.0
        var highGain = (d - 0.5) * 10.0
        var widthValue = 1.0 + (s - 0.5) * 0.9

        if useModeProfile {
            switch mode {
            case .anyContent:
                break
            case .voice:
                lowGain -= 2.0
                midGain += 3.5
                highGain += 1.0
                widthValue -= 0.15
            case .movie:
                lowGain += 2.5
                highGain += 2.0
                widthValue += 0.25
            case .gaming:
                lowGain += 2.0
                highGain += 2.5
                widthValue += 0.20
            }
        }

        lowGain = max(-12, min(12, lowGain))
        midGain = max(-12, min(12, midGain))
        highGain = max(-12, min(12, highGain))
        widthValue = max(0.6, min(1.8, widthValue))

        let newLow = shelf(freq: 120, gainDB: lowGain, highShelf: false, sampleRate: sr)
        let newMid = peaking(freq: 2200, gainDB: midGain, q: 1.0, sampleRate: sr)
        let newHigh = shelf(freq: 6500, gainDB: highGain, highShelf: true, sampleRate: sr)
        let shouldRun = abs(lowGain) > 0.05 || abs(midGain) > 0.05 || abs(highGain) > 0.05 || abs(widthValue - 1.0) > 0.01

        lock.lock()
        let wasActive = active
        low = newLow
        mid = newMid
        high = newHigh
        width = Float(widthValue)
        active = shouldRun
        if !wasActive || !shouldRun {
            low.z1L = 0; low.z2L = 0; low.z1R = 0; low.z2R = 0
            mid.z1L = 0; mid.z2L = 0; mid.z1R = 0; mid.z2R = 0
            high.z1L = 0; high.z2L = 0; high.z1R = 0; high.z2R = 0
        }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        active = false
        low = Biquad(); mid = Biquad(); high = Biquad()
        width = 1.0
        lock.unlock()
    }

    private func peaking(freq: Double, gainDB: Double, q: Double, sampleRate: Double) -> Biquad {
        let f = min(freq, sampleRate * 0.45)
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * f / sampleRate
        let cw = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha / A
        var bq = Biquad()
        bq.b0 = Float((1.0 + alpha * A) / a0)
        bq.b1 = Float((-2.0 * cw) / a0)
        bq.b2 = Float((1.0 - alpha * A) / a0)
        bq.a1 = Float((-2.0 * cw) / a0)
        bq.a2 = Float((1.0 - alpha / A) / a0)
        return bq
    }

    private func shelf(freq: Double, gainDB: Double, highShelf: Bool, sampleRate: Double) -> Biquad {
        let f = min(freq, sampleRate * 0.45)
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * f / sampleRate
        let cw = cos(w0)
        let sw = sin(w0)
        let alpha = sw / 2.0 * sqrt(2.0) // S = 1
        let twoSqrtAlpha = 2.0 * sqrt(A) * alpha
        var b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double
        if highShelf {
            b0 = A * ((A + 1) + (A - 1) * cw + twoSqrtAlpha)
            b1 = -2 * A * ((A - 1) + (A + 1) * cw)
            b2 = A * ((A + 1) + (A - 1) * cw - twoSqrtAlpha)
            a0 = (A + 1) - (A - 1) * cw + twoSqrtAlpha
            a1 = 2 * ((A - 1) - (A + 1) * cw)
            a2 = (A + 1) - (A - 1) * cw - twoSqrtAlpha
        } else {
            b0 = A * ((A + 1) - (A - 1) * cw + twoSqrtAlpha)
            b1 = 2 * A * ((A - 1) - (A + 1) * cw)
            b2 = A * ((A + 1) - (A - 1) * cw - twoSqrtAlpha)
            a0 = (A + 1) + (A - 1) * cw + twoSqrtAlpha
            a1 = -2 * ((A - 1) + (A + 1) * cw)
            a2 = (A + 1) + (A - 1) * cw - twoSqrtAlpha
        }
        var bq = Biquad()
        bq.b0 = Float(b0 / a0)
        bq.b1 = Float(b1 / a0)
        bq.b2 = Float(b2 / a0)
        bq.a1 = Float(a1 / a0)
        bq.a2 = Float(a2 / a0)
        return bq
    }

    private func run(_ bq: inout Biquad, L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>, frames: Int) {
        for n in 0..<frames {
            let xl = L[n]
            let yl = bq.b0 * xl + bq.z1L
            bq.z1L = bq.b1 * xl - bq.a1 * yl + bq.z2L
            bq.z2L = bq.b2 * xl - bq.a2 * yl
            L[n] = yl

            let xr = R[n]
            let yr = bq.b0 * xr + bq.z1R
            bq.z1R = bq.b1 * xr - bq.a1 * yr + bq.z2R
            bq.z2R = bq.b2 * xr - bq.a2 * yr
            R[n] = yr
        }
    }

    func process(left L: UnsafeMutablePointer<Float>, right R: UnsafeMutablePointer<Float>, frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return }
        run(&low, L: L, R: R, frames: frames)
        run(&mid, L: L, R: R, frames: frames)
        run(&high, L: L, R: R, frames: frames)
        if abs(width - 1.0) > 0.01 {
            let w = width
            for n in 0..<frames {
                let l = L[n], r = R[n]
                let m = (l + r) * 0.5
                let s = (l - r) * 0.5 * w
                L[n] = m + s
                R[n] = m - s
            }
        }
        // 滤波/展宽后做温和限幅，避免超过 0 dBFS 硬削波。
        for n in 0..<frames {
            let l = L[n], r = R[n]
            if abs(l) > 0.98 || abs(r) > 0.98 {
                L[n] = tanh(l / 0.98) * 0.98
                R[n] = tanh(r / 0.98) * 0.98
            }
        }
    }
}
