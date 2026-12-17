import SwiftUI

/// SkyCC 自定义调色板：取代 macOS 原生 ColorPicker 的圆盘面板。
/// 点击色块弹出内置精选色谱 + 当前色值，和卡片内嵌面板视觉统一。
struct SkyPalettePicker: View {
    @Binding var color: Color
    var swatchWidth: CGFloat = 36
    var swatchHeight: CGFloat = 22
    var helpText: String? = nil

    @State private var showing = false

    private static let presets: [Color] = [
        Color(hex: 0x5B8DEF), Color(hex: 0x6C63F5), Color(hex: 0x8B5CF6),
        Color(hex: 0xC05BF5), Color(hex: 0xEC4899), Color(hex: 0xF43F5E),
        Color(hex: 0xEF4444), Color(hex: 0xF97316), Color(hex: 0xF59E0B),
        Color(hex: 0xEAB308), Color(hex: 0x84CC16), Color(hex: 0x22C55E),
        Color(hex: 0x10B981), Color(hex: 0x14B8A6), Color(hex: 0x06B6D4),
        Color(hex: 0x0EA5E9), Color(hex: 0x3B82F6), Color(hex: 0xF472B6),
        Color(hex: 0xFB923C), Color(hex: 0xFACC15), Color(hex: 0x4ADE80),
        Color(hex: 0x2DD4BF), Color(hex: 0x38BDF8), Color(hex: 0x818CF8),
        Color(hex: 0xE879F9), Color(hex: 0xFFFFFF), Color(hex: 0xE5E7EB),
        Color(hex: 0x9CA3AF), Color(hex: 0x4B5563), Color(hex: 0x1F2937),
        Color(hex: 0x111827), Color(hex: 0x000000),
    ]

    var body: some View {
        Button { showing.toggle() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.8)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    .padding(2)
            }
            .frame(width: swatchWidth, height: swatchHeight)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText ?? "选择颜色")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            palettePanel
        }
    }

    private var palettePanel: some View {
        let currentHex = color.toHex().uppercased()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("选择颜色")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color)
                        .frame(width: 12, height: 12)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.6))
                    Text("#\(currentHex)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.dim)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 7), count: 7),
                      spacing: 7) {
                ForEach(Array(Self.presets.enumerated()), id: \.offset) { _, c in
                    let selected = c.toHex() == color.toHex()
                    Button {
                        color = c
                        showing = false
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(c)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            selected ? SkyCCMTheme.accent : Color.primary.opacity(0.14),
                                            lineWidth: selected ? 2 : 0.8
                                        )
                                )
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(c.toHex() == "FFFFFF" || c.toHex() == "E5E7EB"
                                                     || c.toHex() == "FACC15" || c.toHex() == "4ADE80"
                                                     || c.toHex() == "2DD4BF" || c.toHex() == "38BDF8"
                                                     || c.toHex() == "9CA3AF" ? Color.black : Color.white)
                                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                            }
                        }
                        .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("#\(c.toHex().uppercased())")
                }
            }
        }
        .padding(12)
        .frame(width: 229)
    }
}