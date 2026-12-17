import SwiftUI
import AppKit

// MARK: - Sky MS UI 标准色板（用于 Sky CC 视觉改版预览）
// 对齐 SkyMSTheme / SkyMSDesign 的强调色、渐变、卡片与主按钮样式，不改变任何功能逻辑。

enum SkyCCMTheme {
    static let accent = Color(red: 0.31, green: 0.54, blue: 1.0)
    static let accentAlt = Color(red: 0.52, green: 0.38, blue: 1.0)

    static let accentGradient = LinearGradient(
        colors: [accent, accentAlt],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let tileGradient = LinearGradient(
        colors: [
            Color(red: 0.34, green: 0.63, blue: 1.0),
            Color(red: 0.55, green: 0.40, blue: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - 主按钮（SkyMS SkyMSPrimaryButtonStyle）

struct SkyMSLookPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(SkyCCMTheme.accentGradient)
                    .opacity(isEnabled ? 1 : 0.42)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.40), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.7
                    )
            )
            .shadow(color: SkyCCMTheme.accent.opacity(isEnabled ? 0.38 : 0), radius: 8, x: 0, y: 3)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 页头图标块（SkyMS skyMSPageHeader 的 44×44 渐变图标块）

struct SkyCCMPageHeaderIcon: View {
    let icon: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SkyCCMTheme.tileGradient)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 44, height: 44)
        .shadow(color: SkyCCMTheme.accent.opacity(0.32), radius: 10, x: 0, y: 5)
        .accessibilityHidden(true)
    }
}
