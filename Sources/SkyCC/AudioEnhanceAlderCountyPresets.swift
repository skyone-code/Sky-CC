// 12 代 NUC X15（Alder County / LAPAC71G/H）官方 Windows Sound Research APO 预设（AnyOutput）。
// 数据来源：Audio_Pacakge-Win11-1.2 的 0.AlderCounty.txt 与四个官方 Preset.bin。
// 四个模式共用 12 代 SoundEdge Music mode-0 基础链路，仅切换 4 组混合增益，不做尾部均衡衰减。
import Foundation

extension AlderCountyModel {
    struct ModePreset {
        let p0Mix: Float
        let p1Mix: Float
        let stereoMix: Float
        let p2Mix: Float
        let equalizer: [AlderCountyBiquadCoeff]
        let trimGain: Float
    }

    // AnyContent
    static let anyContentPreset = ModePreset(
        p0Mix: 0.0630957335,
        p1Mix: 0.0630957335,
        stereoMix: 0.0630957335,
        p2Mix: 0.195428178,
        equalizer: [],
        trimGain: 1.0
    )

    // Gaming
    static let gamingPreset = ModePreset(
        p0Mix: 0.125892535,
        p1Mix: 0.125892535,
        stereoMix: 0.0630957335,
        p2Mix: 0.316948414,
        equalizer: [],
        trimGain: 1.0
    )

    // Movie
    static let moviePreset = ModePreset(
        p0Mix: 0.158489317,
        p1Mix: 0.0630957335,
        stereoMix: 0.158489317,
        p2Mix: 0.176166803,
        equalizer: [],
        trimGain: 1.0
    )

    // Voice
    static let voicePreset = ModePreset(
        p0Mix: 0.100000001,
        p1Mix: 0.0158489328,
        stereoMix: 0.0158489328,
        p2Mix: 0.0158489328,
        equalizer: [],
        trimGain: 1.0
    )

    static func preset(for mode: NUCMode) -> ModePreset {
        switch mode {
        case .anyContent: return anyContentPreset
        case .gaming: return gamingPreset
        case .movie: return moviePreset
        case .voice: return voicePreset
        }
    }
}
