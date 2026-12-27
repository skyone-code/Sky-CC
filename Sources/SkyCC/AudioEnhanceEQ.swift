import Foundation

/// NUCtool Windows「音频调优」的 10 段均衡器参数与预设。
/// 预设数值与顺序来自 NUCtool `audio_tuning.rs` 的 EQ_PRESETS 表，
/// 并按原版 UI 映射为 -100...100 的滑块值。
enum NUCEQ {
    static let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels: [String] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    struct Preset {
        let id: String
        let title: String
        let bands: [Double] // UI 值 -100...100
    }

    private static func ui(_ tableValue: Double) -> Double {
        // 来自 audio_tuning.rs: detect_current_preset
        (tableValue + 18.0) * (200.0 / 36.0) - 100.0
    }

    private static let table: [(String, String, [Double])] = [
        ("default", "默认", [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        ("acoustic", "原声", [0.5, 2.0, 3.0, 2.0, 1.4736842, 0.5, 3.5, 3.0, 3.0, 4.0]),
        ("blues", "蓝调", [1.0, 2.5, 3.0, 1.5, 0.2, -1.0, 2.0, 2.0, 3.0, 3.0]),
        ("classical", "古典", [3.0, 4.0, 1.5, 0.9736842, 1.0, 0.0, 1.0, 2.0, 3.0, 4.0]),
        ("country", "乡村", [1.5, 2.0, 3.0, 2.5, 1.0, 0.0, 2.0, 2.0526316, 3.5, 2.0]),
        ("dance", "舞曲", [2.0, 4.0, 3.0, -1.0, 0.0, 0.0, 1.0, 3.0, 3.0, 4.0]),
        ("electronic", "电子", [2.0, 4.0, 1.0, -1.0, 1.5, 0.0, 2.0, 3.0, 3.5, 3.5]),
        ("hip_hop", "嘻哈", [3.0, 4.0, 2.0, -1.0, 0.0, -2.0, 2.0, 3.0, 4.0, 2.0]),
        ("jazz", "爵士", [2.0, 3.0, 2.0, 1.5, 0.0, 0.0, 2.5, 2.0, 3.5, 3.0]),
        ("metal", "金属", [3.5, 4.0, 1.5, 2.0, 1.0, 0.5, 1.5263158, 2.5, 3.0, 2.0]),
        ("pop", "流行", [0.0, 4.0, 1.0, 1.0, -0.5, 0.0, 3.5, 4.0, 4.0, 4.0]),
        ("rock", "摇滚", [3.0, 3.0, 1.5, 1.0, 1.0, 0.0, 4.0, 2.5, 4.0, 4.0]),
    ]

    static let presets: [Preset] = table.map { entry in
        // 0.0 等表值按默认 flat 处理；其余按 NUCtool detect 映射转换
        let bands = entry.2.map { $0 == 0.0 ? 0.0 : ui($0) }
        return Preset(id: entry.0, title: entry.1, bands: bands)
    }
}

/// 10 段 peaking EQ；NUCtool 的滑块 -100...100 映射为 ±12 dB。
final class GraphicEQ {
    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0
        var a1: Float = 0, a2: Float = 0
        var z1L: Float = 0, z2L: Float = 0
        var z1R: Float = 0, z2R: Float = 0
    }

    private let lock = NSLock()
    private var enabled = false
    private var bands: [Biquad] = Array(repeating: Biquad(), count: NUCEQ.frequencies.count)
    private var sampleRate: Double = 48000

    // 每段 Q 取约 1.4（相邻频段倍频程，接近 1 octave 带宽）
    private let q: Double = 1.4

    func update(enabled: Bool, uiBands: [Double], sampleRate: Double) {
        var newBands = [Biquad](repeating: Biquad(), count: NUCEQ.frequencies.count)
        let sr = sampleRate > 0 ? sampleRate : 48000
        for i in 0..<NUCEQ.frequencies.count {
            let ui = i < uiBands.count ? max(-100.0, min(100.0, uiBands[i])) : 0.0
            let db = ui / 100.0 * 12.0
            newBands[i] = makePeaking(freq: NUCEQ.frequencies[i], gainDB: db, sampleRate: sr)
        }
        lock.lock()
        self.enabled = enabled
        self.sampleRate = sr
        self.bands = newBands
        lock.unlock()
    }

    func bypass() {
        lock.lock()
        enabled = false
        lock.unlock()
    }

    private func makePeaking(freq: Double, gainDB: Double, sampleRate: Double) -> Biquad {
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

    func process(left L: UnsafeMutablePointer<Float>, right R: UnsafeMutablePointer<Float>, frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        for i in 0..<bands.count {
            var bq = bands[i]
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
            bands[i] = bq
        }
    }
}
