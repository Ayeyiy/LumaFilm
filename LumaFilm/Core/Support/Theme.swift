import SwiftUI
import UIKit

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

// MARK: - Themes

/// Selectable appearance themes.
enum AppTheme: String, CaseIterable, Identifiable {
    /// The original dark-room look: warm near-blacks with an amber accent.
    case dark
    /// Logo palette: cream paper background, ink-dark text, terracotta accent
    /// and a dusty-blue highlight (sampled from the LumaFilm logo swatch).
    case cream

    var id: String { rawValue }

    /// System colour scheme the theme runs in. Every `Palette` colour is a
    /// dynamic colour keyed to the trait collection, so flipping the preferred
    /// colour scheme re-resolves the whole app (and the system chrome) at once.
    var colorScheme: ColorScheme { self == .cream ? .light : .dark }

    var title: String {
        switch self {
        case .dark: return L("暗房", "Darkroom")
        case .cream: return L("米白", "Cream")
        }
    }

    var subtitle: String {
        switch self {
        case .dark: return L("深色暖灰 + 琥珀强调色", "Warm near-black with an amber accent")
        case .cream: return L("标志米白 + 陶土橙 / 雾蓝", "Logo cream with terracotta and dusty blue")
        }
    }

    /// Swatch preview hexes shown on the Settings theme cards. Fixed values:
    /// each card previews its own palette regardless of the active theme.
    var previewHexes: [String] {
        switch self {
        case .dark: return ["0C0C0F", "212127", "E9A65C", "6FBCC6"]
        case .cream: return ["ECE4D6", "FAF5E9", "B9663F", "7AA3B5"]
        }
    }
}

/// Dynamic colour storage for `Palette`: resolves to the dark-room values
/// when the trait collection is dark and to the cream values when it is light.
/// Backed by a `UIColor` dynamic provider so UIKit appearance (tab bar) can use
/// the exact same definitions.
private enum ThemeColors {
    static func uiColor(
        dark: UInt32,
        cream: UInt32,
        alpha: (CGFloat, CGFloat) = (1, 1)
    ) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : cream
            let a = isDark ? alpha.0 : alpha.1
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: a
            )
        }
    }

    static func color(
        dark: UInt32,
        cream: UInt32,
        alpha: (CGFloat, CGFloat) = (1, 1)
    ) -> Color {
        Color(uiColor: uiColor(dark: dark, cream: cream, alpha: alpha))
    }
}

/// LumaFilm palette. Every token is a dynamic colour: dark-room values under
/// the `.dark` theme (warm near-black greys + amber accent), logo cream values
/// under the `.cream` theme (cream paper + ink text + terracotta accent +
/// dusty blue highlight). See `AppTheme`.
enum Palette {
    // Surfaces
    static let ink = ThemeColors.color(dark: 0x0C0C0F, cream: 0xF1E9D8)
    static let surface = ThemeColors.color(dark: 0x16161A, cream: 0xFAF5E9)
    static let raised = ThemeColors.color(dark: 0x212127, cream: 0xEAE1CD)
    static let raisedHigh = ThemeColors.color(dark: 0x2C2C34, cream: 0xDFD4BD)
    static let hairline = ThemeColors.color(dark: 0xFFFFFF, cream: 0x1A1712, alpha: (0.08, 0.12))
    static let hairlineStrong = ThemeColors.color(dark: 0xFFFFFF, cream: 0x1A1712, alpha: (0.16, 0.24))

    // Text
    static let textPrimary = ThemeColors.color(dark: 0xF5F1E8, cream: 0x101519)
    static let textSecondary = ThemeColors.color(dark: 0xA39F96, cream: 0x5B5448)
    static let textTertiary = ThemeColors.color(dark: 0x6F6B64, cream: 0x8A8172)

    // Accents (cream theme: terracotta #B9663F and dusty blue #7AA3B5 from the logo)
    static let amber = ThemeColors.color(dark: 0xE9A65C, cream: 0xB9663F)
    static let amberDeep = ThemeColors.color(dark: 0xC77F38, cream: 0x97502F)
    static let teal = ThemeColors.color(dark: 0x6FBCC6, cream: 0x6C99AC)
    static let danger = ThemeColors.color(dark: 0xE5675B, cream: 0xC0492F)

    /// Text / icons drawn on an accent (amber) fill: near-black in the
    /// dark-room theme, warm white on the terracotta accent in the cream theme.
    static let onAccent = ThemeColors.color(dark: 0x0C0C0F, cream: 0xFBF6EC)

    /// Backdrop behind the photo on the darkroom editor canvas.
    static let canvas = ThemeColors.color(dark: 0x000000, cream: 0xE4DAC4, alpha: (0.38, 1.0))

    // MARK: Chrome over the live viewfinder / photo
    //
    // These sit on the camera image or a photo, not on the app background, so
    // they stay light-on-dark in both themes.

    static let finderText = Color(hex: "F5F1E8")
    static let finderSecondary = Color(hex: "BDB8AD")
    static let finderFill = Color.black.opacity(0.52)
    static let finderStroke = Color.white.opacity(0.12)
}

/// Applies UIKit-level chrome (tab bar) with the dynamic palette so the system
/// bars follow the active theme too. Call once at launch; the dynamic colours
/// re-resolve by themselves when the preference flips.
enum ThemeChrome {
    static func apply() {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = ThemeColors.uiColor(dark: 0x16161A, cream: 0xFAF5E9)
        tab.shadowColor = ThemeColors.uiColor(dark: 0xFFFFFF, cream: 0x1A1712, alpha: (0.08, 0.12))
        let normal = ThemeColors.uiColor(dark: 0x8A867D, cream: 0x7C7362)
        let selected = ThemeColors.uiColor(dark: 0xE9A65C, cream: 0xB9663F)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = normal
            item.normal.titleTextAttributes = [.foregroundColor: normal]
            item.selected.iconColor = selected
            item.selected.titleTextAttributes = [.foregroundColor: selected]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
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
                .contentShape(Rectangle())
        } else {
            self
                .background(Capsule().fill(fallbackFill))
                .overlay(Capsule().strokeBorder(fallbackStroke ? Palette.hairline : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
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
                .contentShape(Rectangle())
        } else {
            self
                .background(Circle().fill(fallbackFill))
                .overlay(Circle().strokeBorder(fallbackStroke ? Palette.hairline : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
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
            .contentShape(Rectangle())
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
                .contentShape(Rectangle())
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
    // `.interactive()` is deliberately NOT applied: on iOS 26 its press /
    // touch tracking competes with SwiftUI Buttons drawn over the glass
    // (intensity chips, EV ±, capture-format chips ...), which made taps
    // intermittently disappear ("have to tap several times"). The glass look
    // is kept; only the system press effect is skipped.
    _ = interactive
    return glass
}
