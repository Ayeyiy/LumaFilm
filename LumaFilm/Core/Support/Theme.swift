import SwiftUI

extension Color {
    /// Creates a colour from "#RRGGBB" or "RRGGBB" (alpha optional via "#RRGGBBAA").
    init(hex: String, opacity: Double = 1.0) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        var raw: UInt64 = 0
        _ = Scanner(string: value).scanHexInt64(&raw)

        let r, g, b, a: Double
        switch value.count {
        case 8:
            r = Double((raw & 0xFF00_0000) >> 24) / 255.0
            g = Double((raw & 0x00FF_0000) >> 16) / 255.0
            b = Double((raw & 0x0000_FF00) >> 8) / 255.0
            a = Double(raw & 0x0000_00FF) / 255.0
        case 6:
            r = Double((raw & 0xFF0000) >> 16) / 255.0
            g = Double((raw & 0x00FF00) >> 8) / 255.0
            b = Double(raw & 0x0000FF) / 255.0
            a = 1.0
        default:
            r = 0.5; g = 0.5; b = 0.5; a = 1.0
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a * opacity)
    }
}

/// LumaFilm's dark-room palette: near-black warm greys, an amber accent for
/// active controls and a faded teal for secondary highlights.
enum Palette {
    static let ink = Color(hex: "0C0C0F")
    static let surface = Color(hex: "16161A")
    static let raised = Color(hex: "212127")
    static let raisedHigh = Color(hex: "2C2C34")
    static let hairline = Color.white.opacity(0.08)
    static let hairlineStrong = Color.white.opacity(0.16)

    static let textPrimary = Color(hex: "F5F1E8")
    static let textSecondary = Color(hex: "A39F96")
    static let textTertiary = Color(hex: "6F6B64")

    static let amber = Color(hex: "E9A65C")
    static let amberDeep = Color(hex: "C77F38")
    static let teal = Color(hex: "6FBCC6")
    static let danger = Color(hex: "E5675B")
}

extension View {
    /// Standard rounded card treatment used across the editor and looks tabs.
    func cardBackground(cornerRadius: CGFloat = 18, fill: Color = Palette.surface) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
    }
}
