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

    /// Capsule-shaped control surface: Liquid Glass on iOS 26+, the original
    /// raised capsule on earlier systems.
    @ViewBuilder
    func glassPill(
        tint: Color? = nil,
        interactive: Bool = true,
        fallbackFill: Color = Palette.raised,
        fallbackStroke: Bool = true
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: Capsule())
        } else {
            self
                .background(Capsule().fill(fallbackFill))
                .overlay(Capsule().strokeBorder(fallbackStroke ? Palette.hairline : Color.clear, lineWidth: 1))
        }
    }

    /// Circular control surface with the same Liquid Glass treatment.
    @ViewBuilder
    func glassCircle(
        tint: Color? = nil,
        interactive: Bool = true,
        fallbackFill: Color = Palette.raised,
        fallbackStroke: Bool = true
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: Circle())
        } else {
            self
                .background(Circle().fill(fallbackFill))
                .overlay(Circle().strokeBorder(fallbackStroke ? Palette.hairline : Color.clear, lineWidth: 1))
        }
    }

    /// Rounded-rectangle surface (picker panels, selectable chips): Liquid
    /// Glass on iOS 26+, the original filled rounded rectangle on earlier
    /// systems.
    @ViewBuilder
    func glassRoundedRect(
        cornerRadius: CGFloat,
        tint: Color? = nil,
        interactive: Bool = false,
        fallbackFill: Color = Palette.raised,
        fallbackStrokeColor: Color? = nil
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(
                makeGlass(tint: tint, interactive: interactive),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            self
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fallbackFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(fallbackStrokeColor ?? Color.clear, lineWidth: 1)
                )
        }
    }
}

extension View {
    /// Opaque capsule control surface with **no** Liquid Glass. Used for
    /// controls that sit on or over the live viewfinder, where the system
    /// glass refracts / blurs the preview at its edges.
    func solidPill(fill: Color, stroke: Color? = nil) -> some View {
        self
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(stroke ?? Color.clear, lineWidth: 1))
    }

    /// Opaque circular control surface, no Liquid Glass.
    func solidCircle(fill: Color, stroke: Color? = nil) -> some View {
        self
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(stroke ?? Color.clear, lineWidth: 1))
    }

    /// Opaque rounded-rectangle surface, no Liquid Glass.
    func solidRoundedRect(cornerRadius: CGFloat, fill: Color, stroke: Color? = nil) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(stroke ?? Color.clear, lineWidth: 1)
            )
    }
}

/// Builds the Liquid Glass style used by `glassPill` / `glassCircle`.
@available(iOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint {
        glass = glass.tint(tint)
    }
    if interactive {
        glass = glass.interactive()
    }
    return glass
}
