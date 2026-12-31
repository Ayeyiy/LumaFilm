import CoreGraphics
import Foundation
import UIKit

/// Settings for the film-edge ("片边") treatment: the film render is placed on
/// a stylised film strip with rebate (film base), perforations, the stock's
/// edge print, a frame number and an optional date-back stamp.
struct FilmEdgeSettings: Equatable {
    enum Gauge: String, CaseIterable, Identifiable {
        case film135 = "135"
        case film120 = "120"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .film135: return "135"
            case .film120: return "120 · 6×7"
            }
        }
    }

    var enabled = false
    var gauge: Gauge = .film135
    /// Stock imprint printed along the edge, e.g. "PORTRA 400".
    var edgeText = "PORTRA 400"
    var showFrameNumber = true
    var frameNumber = 1
    var showDate = false
    /// Date-back imprint, e.g. "26 12 31".
    var dateText = ""
}

/// Composes a film render onto a stylised film strip.
///
/// Everything here is original drawing code written from public facts only:
/// the 135 frame is 36 × 24 mm on 35 mm film with 8 perforations per 38 mm
/// (perforation ≈ 2.8 × 1.98 mm); the 120 6×7 frame is about 56 × 70 mm on a
/// wider roll film strip with no perforations. The edge print layout (which
/// side carries the stock name, frame number and date, the exact placement)
/// is a **stylised recreation**, not a copy of any manufacturer's strip or of
/// another app's strip data.
enum FilmEdgeComposer {

    // MARK: - Gauge geometry (millimetres)

    private struct Layout {
        /// Short axis of the strip canvas (35 mm / 68 mm).
        let filmWidth: CGFloat
        let frameShort: CGFloat
        let frameLong: CGFloat
        /// Film base before / after the frame along its long axis.
        let sideMargin: CGFloat
        let hasSprockets: Bool
    }

    private static func layout(for gauge: FilmEdgeSettings.Gauge) -> Layout {
        switch gauge {
        case .film135:
            // 36 mm frame on a 38 mm pitch: only ~1 mm of film base beyond the
            // frame on each side, as on a real strip.
            return Layout(filmWidth: 35, frameShort: 24, frameLong: 36, sideMargin: 1.6, hasSprockets: true)
        case .film120:
            // 120 roll film, 6 × 7 frame (~56 × 70 mm); no perforations, a thin
            // gap between frames.
            return Layout(filmWidth: 68, frameShort: 56, frameLong: 70, sideMargin: 2.8, hasSprockets: false)
        }
    }

    private struct Style {
        let baseTop: UIColor
        let baseBottom: UIColor
        let ink: UIColor
        let perfFill: UIColor
    }

    private static func style(for gauge: FilmEdgeSettings.Gauge) -> Style {
        switch gauge {
        case .film135:
            return Style(
                baseTop: UIColor(red: 0.20, green: 0.145, blue: 0.095, alpha: 1),
                baseBottom: UIColor(red: 0.095, green: 0.070, blue: 0.050, alpha: 1),
                ink: UIColor(red: 0.94, green: 0.70, blue: 0.42, alpha: 0.95),
                perfFill: UIColor(red: 0.955, green: 0.935, blue: 0.89, alpha: 1)
            )
        case .film120:
            return Style(
                baseTop: UIColor(red: 0.17, green: 0.13, blue: 0.10, alpha: 1),
                baseBottom: UIColor(red: 0.09, green: 0.068, blue: 0.05, alpha: 1),
                ink: UIColor(red: 0.92, green: 0.78, blue: 0.56, alpha: 0.95),
                perfFill: .clear
            )
        }
    }

    /// Longest canvas edge in pixels; larger renders (48 MP) are scaled down so
    /// the strip stays within a sane bitmap size.
    private static let maxCanvasEdge: CGFloat = 6000

    // MARK: - Compose

    /// Returns the film render placed on a film strip, or nil when the input
    /// has no bitmap. The frame is centre-cropped to the gauge's aspect.
    static func compose(_ image: UIImage, settings: FilmEdgeSettings) -> UIImage? {
        guard settings.enabled, let source = image.cgImage else { return nil }
        let geom = layout(for: settings.gauge)
        let st = style(for: settings.gauge)

        let sourceW = CGFloat(source.width)
        let sourceH = CGFloat(source.height)
        guard sourceW > 0, sourceH > 0 else { return nil }
        let landscape = sourceW >= sourceH

        // Horizontal strips for landscape frames, vertical strips (film turned
        // 90°) for portrait frames.
        let canvasWmm = landscape ? geom.frameLong + geom.sideMargin * 2 : geom.filmWidth
        let canvasHmm = landscape ? geom.filmWidth : geom.frameLong + geom.sideMargin * 2
        let sourceLong = max(sourceW, sourceH)
        let ppm = min(sourceLong / geom.frameLong, maxCanvasEdge / max(canvasWmm, canvasHmm))
        guard ppm > 0 else { return nil }

        let canvasW = (canvasWmm * ppm).rounded()
        let canvasH = (canvasHmm * ppm).rounded()
        let canvas = CGSize(width: canvasW, height: canvasH)

        let frameRect: CGRect = landscape
            ? CGRect(
                x: geom.sideMargin * ppm,
                y: (geom.filmWidth - geom.frameShort) / 2 * ppm,
                width: geom.frameLong * ppm,
                height: geom.frameShort * ppm
            )
            : CGRect(
                x: (geom.filmWidth - geom.frameShort) / 2 * ppm,
                y: geom.sideMargin * ppm,
                width: geom.frameShort * ppm,
                height: geom.frameLong * ppm
            )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard

        return UIGraphicsImageRenderer(size: canvas, format: format).image { rendererContext in
            let cg = rendererContext.cgContext

            // 1. Film base: warm dark gradient.
            let colors = [st.baseTop.cgColor, st.baseBottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                let start = CGPoint(x: 0, y: 0)
                let end = landscape ? CGPoint(x: 0, y: canvasH) : CGPoint(x: canvasW, y: 0)
                cg.drawLinearGradient(gradient, start: start, end: end, options: [])
            } else {
                st.baseTop.setFill()
                cg.fill(CGRect(origin: .zero, size: canvas))
            }

            // 2. Perforations (135 only): 2.8 × 1.98 mm rounded rectangles at a
            //    4.75 mm pitch, centres 2.7 mm in from the film edge.
            if geom.hasSprockets {
                let perfW = 2.8 * ppm
                let perfH = 1.98 * ppm
                let pitch = 4.75 * ppm
                let corner = 0.5 * ppm
                let inset = 2.7 * ppm
                st.perfFill.setFill()
                if landscape {
                    let count = max(2, Int(canvasW / pitch))
                    let span = CGFloat(count - 1) * pitch
                    let firstX = (canvasW - span) / 2
                    for row in 0..<2 {
                        let cy = row == 0 ? inset : canvasH - inset
                        for i in 0..<count {
                            let cx = firstX + CGFloat(i) * pitch
                            let rect = CGRect(x: cx - perfW / 2, y: cy - perfH / 2, width: perfW, height: perfH)
                            UIBezierPath(roundedRect: rect, cornerRadius: corner).fill()
                        }
                    }
                } else {
                    let count = max(2, Int(canvasH / pitch))
                    let span = CGFloat(count - 1) * pitch
                    let firstY = (canvasH - span) / 2
                    for col in 0..<2 {
                        let cx = col == 0 ? inset : canvasW - inset
                        for i in 0..<count {
                            let cy = firstY + CGFloat(i) * pitch
                            let rect = CGRect(x: cx - perfH / 2, y: cy - perfW / 2, width: perfH, height: perfW)
                            UIBezierPath(roundedRect: rect, cornerRadius: corner).fill()
                        }
                    }
                }
            }

            // 3. The picture, centre-cropped to the frame aspect.
            cg.saveGState()
            cg.clip(to: frameRect)
            let picture = UIImage(cgImage: source)
            let scale = max(frameRect.width / sourceW, frameRect.height / sourceH)
            let drawW = sourceW * scale
            let drawH = sourceH * scale
            let drawRect = CGRect(
                x: frameRect.midX - drawW / 2,
                y: frameRect.midY - drawH / 2,
                width: drawW,
                height: drawH
            )
            picture.draw(in: drawRect)
            cg.restoreGState()

            // Thin dark line so the picture sits inside the rebate.
            let lineWidth = 0.35 * ppm
            UIColor(red: 0.04, green: 0.03, blue: 0.02, alpha: 0.85).setStroke()
            let outline = UIBezierPath(rect: frameRect.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2))
            outline.lineWidth = lineWidth
            outline.stroke()

            // 4. Edge print, frame number and optional date back.
            //
            // 135: the lettering sits in the inner strip between the
            // perforation row and the frame (≈ 3.7–5.5 mm from the film edge),
            // so the text never runs across the perforations. 120 (no
            // perforations): centred in its 6 mm rebate.
            let ink = st.ink
            let band = geom.sideMargin * ppm
            let textCenterFromEdge = (geom.hasSprockets ? 4.55 : geom.sideMargin / 2) * ppm
            let fontSize = (geom.hasSprockets ? 1.3 : 2.4) * ppm
            let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
            let kern = fontSize * 0.12
            let trimmed = settings.edgeText.trimmingCharacters(in: .whitespacesAndNewlines)
            let stock = trimmed.isEmpty ? "LUMAFILM 400" : trimmed.uppercased()
            let frameLabel = "▸ " + String(format: "%02d", max(1, settings.frameNumber))
            let gaugeLabel = settings.gauge.rawValue
            let dateColor = UIColor(red: 0.96, green: 0.52, blue: 0.22, alpha: 0.96)
            // `NSAttributedString.draw(at:)` places the glyph box's top-left at
            // the point; its height is about 1.22 × font size, so half of it
            // (~0.61 × font size) centres the line on a band.
            let textHalfHeight = fontSize * 0.61

            if landscape {
                // Top band: stock imprint (left) · frame number (right).
                let topY = textCenterFromEdge - textHalfHeight
                drawText(stock, font: font, color: ink, kern: kern, in: cg,
                         at: CGPoint(x: band * 0.55, y: topY))
                if settings.showFrameNumber {
                    let label = textSize(frameLabel, font: font, kern: kern)
                    drawText(frameLabel, font: font, color: ink, kern: kern, in: cg,
                             at: CGPoint(x: canvasW - band * 0.55 - label.width, y: topY))
                }
                // Bottom band: date back (left) · gauge tag (right).
                let bottomY = canvasH - textCenterFromEdge - textHalfHeight
                if settings.showDate, !settings.dateText.isEmpty {
                    drawText(settings.dateText, font: font, color: dateColor, kern: kern, in: cg,
                             at: CGPoint(x: band * 0.55, y: bottomY), glow: true)
                }
                let gauge = textSize(gaugeLabel, font: font, kern: kern)
                drawText(gaugeLabel, font: font, color: ink, kern: kern, in: cg,
                         at: CGPoint(x: canvasW - band * 0.55 - gauge.width, y: bottomY))
            } else {
                // Vertical strip: text runs bottom → top in the two rebate
                // columns. With rotation -90° the string starts at the
                // translate point and advances upward (decreasing y), so a
                // string of width w starting at y spans [y - w, y].
                // Under rotation -90° the glyph box (local top-left origin)
                // spans to the right of the translate point, so shift left by
                // half the box height to centre the line on the band.
                let leftBaselineX = textCenterFromEdge - textHalfHeight
                let rightBaselineX = canvasW - textCenterFromEdge - textHalfHeight

                // Left column: stock imprint centred along the frame.
                let stockSize = textSize(stock, font: font, kern: kern)
                drawText(stock, font: font, color: ink, kern: kern, in: cg,
                         at: CGPoint(x: leftBaselineX, y: frameRect.midY + stockSize.width / 2),
                         rotation: -.pi / 2)

                // Right column, bottom: frame number inside the frame's span.
                if settings.showFrameNumber {
                    let y = frameRect.maxY - band * 0.5
                    drawText(frameLabel, font: font, color: ink, kern: kern, in: cg,
                             at: CGPoint(x: rightBaselineX, y: y), rotation: -.pi / 2)
                }
                // Right column, top: date back inside the frame's span.
                if settings.showDate, !settings.dateText.isEmpty {
                    let dateSize = textSize(settings.dateText, font: font, kern: kern)
                    let y = frameRect.minY + band * 0.5 + dateSize.width
                    drawText(settings.dateText, font: font, color: dateColor, kern: kern, in: cg,
                             at: CGPoint(x: rightBaselineX, y: y), rotation: -.pi / 2, glow: true)
                }
            }
        }
    }

    // MARK: - Text helpers

    private static func textSize(_ text: String, font: UIFont, kern: CGFloat) -> CGSize {
        NSAttributedString(string: text, attributes: [.font: font, .kern: kern]).size()
    }

    private static func drawText(
        _ text: String,
        font: UIFont,
        color: UIColor,
        kern: CGFloat,
        in ctx: CGContext,
        at point: CGPoint,
        rotation: CGFloat = 0,
        glow: Bool = false
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: kern,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        ctx.saveGState()
        ctx.translateBy(x: point.x, y: point.y)
        if rotation != 0 {
            ctx.rotate(by: rotation)
        }
        if glow {
            ctx.setShadow(
                offset: .zero,
                blur: font.pointSize * 0.35,
                color: color.withAlphaComponent(0.5).cgColor
            )
        }
        string.draw(at: .zero)
        ctx.restoreGState()
    }
}
