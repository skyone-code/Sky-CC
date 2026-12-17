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

    /// 大号主数值的轻微纵向明暗渐变（浅/深色自动跟随系统 primary 色）
    static let heroTextGradient = LinearGradient(
        colors: [Color.primary, Color.primary.opacity(0.72)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - 主按钮（SkyMS SkyMSPrimaryButtonStyle）

struct SkyMSLookPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(SkyCCMTheme.accentGradient)
                    .opacity(isEnabled ? 1 : 0.42)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.34), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.7
                    )
            )
            .shadow(color: SkyCCMTheme.accent.opacity(isEnabled ? 0.22 : 0), radius: 4, x: 0, y: 1)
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


// MARK: - 卡片内统一规范组件（第一批）

/// 卡片内嵌面板：10 圆角 + 3.5% 轻底 + 6% 描边，无阴影（禁止卡片套阴影卡片）
struct SkyMSInnerPanelModifier: ViewModifier {
    var radius: CGFloat = 10
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isDark = colorScheme == .dark
        content
            .background(
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(isDark ? 0.055 : 0.040),
                            Color.primary.opacity(isDark ? 0.028 : 0.022)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.10 : 0.75),
                            Color.primary.opacity(isDark ? 0.07 : 0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            )
    }
}

extension View {
    func skyMSInnerPanel(radius: CGFloat = 10) -> some View {
        modifier(SkyMSInnerPanelModifier(radius: radius))
    }
}

/// 卡片内二级分组标题：11pt 半粗弱化标签，不再用小号大写字母间距风格。
struct SkyMSSectionLabel: View {
    var text: String
    var sub: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.dim)
            if let sub {
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
            }
            Spacer(minLength: 0)
        }
    }
}


// MARK: - 统一开关（开：蓝紫渐变；关：中性轻底）

struct SkyMSLookSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Button {
                withAnimation(.easeOut(duration: 0.16)) { configuration.isOn.toggle() }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn
                              ? AnyShapeStyle(SkyCCMTheme.accentGradient)
                              : AnyShapeStyle(Color.primary.opacity(0.22)))
                    Capsule()
                        .strokeBorder(configuration.isOn ? Color.white.opacity(0.26) : Color.primary.opacity(0.16), lineWidth: 0.8)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .shadow(color: Color.black.opacity(0.20), radius: 2, x: 0, y: 1)
                        .padding(2)
                }
                .frame(width: 38, height: 20)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .opacity(isEnabled ? 1 : 0.5)
    }
}

struct SkyMSLookSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
            .opacity(isEnabled ? 1 : 0.45)
    }
}


// MARK: - 紧凑次级/图标按钮（不抢主按钮，统一中性浅底）

struct SkyMSLookCompactButtonStyle: ButtonStyle {
    var active: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.86))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active
                          ? AnyShapeStyle(SkyCCMTheme.accentGradient)
                          : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.11 : 0.055)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), lineWidth: 0.8)
            )
            .opacity(isEnabled ? 1 : 0.45)
    }
}


// MARK: - 卡片标题栏图标按钮（与 Chip 同高 20）

struct SkyMSLookHeaderButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(configuration.isPressed ? 0.95 : 0.72))
            .frame(width: 22, height: 20)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.11 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
            .opacity(isEnabled ? 1 : 0.4)
    }
}

// MARK: - 菜单按钮（与主/次按钮同高 24）

struct SkyMSLookMenuLabel: View {
    var title: String
    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }
}
