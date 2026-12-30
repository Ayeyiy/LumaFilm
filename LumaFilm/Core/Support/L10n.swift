import Foundation
import UIKit

/// Lightweight bilingual helper. LumaFilm ships Simplified Chinese and English
/// strings inline instead of a string catalog so that every label stays next
/// to the view that uses it.
func L(_ zh: String, _ en: String) -> String {
    AppLanguage.isChinese ? zh : en
}

enum AppLanguage {
    /// Chinese for any `zh*` system language; English for everything else.
    static var isChinese: Bool {
        let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
        return preferred.lowercased().hasPrefix("zh")
    }
}

enum Fmt {
    /// "+0.3" / "−0.7" style signed value. Uses a real minus sign for negatives.
    static func signed(_ value: Double, digits: Int = 1, suffix: String = "") -> String {
        let rounded = (value * pow(10, Double(digits))).rounded() / pow(10, Double(digits))
        if rounded == 0 { return "0\(suffix)" }
        let magnitude = String(format: "%.\(digits)f", abs(rounded))
        return (rounded > 0 ? "+" : "−") + magnitude + suffix
    }

    /// "0.65"-style value without a sign.
    static func plain(_ value: Double, digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value)
    }

    /// "0.0×" style zoom factor.
    static func zoom(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 {
            return "\(Int(rounded.rounded()))×"
        }
        return String(format: "%.1f×", rounded)
    }

    /// Live zoom readout. Mirrors the stored 0.01× resolution and drops
    /// trailing zeros ("1×", "1.5×", "2.04×"), so it matches the fixed stop
    /// labels exactly whenever the zoom sits on a stop.
    static func zoomLive(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded - rounded.rounded()) < 0.001 {
            return "\(Int(rounded.rounded()))×"
        }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "×"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// Human readable file size, e.g. "24.6 MB" / "812 KB".
    static func bytes(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(max(count, 0)))
    }
}

/// Small wrapper around UIKit feedback generators so call sites stay terse.
enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }
}
