import CoreGraphics
import Foundation
import UIKit

/// Settings for the film-edge ("片边") treatment: the film render is placed on
/// a stylised film strip with a black film base, orange edge print, a frame
/// number, start markers and an optional date-back stamp.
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
    /// Brand word printed as the first edge-print block, e.g. "KODAK". Empty
    /// draws `edgeText` as a single block instead.
    var edgeBrand = ""
    /// Stock name printed as the second block, e.g. "PORTRA 400".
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
/// the 135 frame is 36 × 24 mm, the 120 6×7 frame about 56 × 70 mm. The strip
/// look — near-black base, orange edge print running along the right rebate
/// (frame number at the frame start, "BRAND" and "STOCK NAME" as two blocks
/// below it), an orange start triangle + tick on the left rebate, softly
/// rounded frame corners — is a **stylised recreation**, not a copy of any
/// manufacturer's strip or of another app's strip data.
enum FilmEdgeComposer {

    // MARK: - Gauge geometry (millimetres)

    private struct Layout {
        let frameShort: CGFloat
        let frameLong: CGFloat
        /// Across the strip: before the frame (portrait left / landscape top).
        let leftMargin: CGFloat
        /// Across the strip: after the frame (portrait right / landscape bottom).
        let rightMargin: CGFloat
        /// Along the strip: top and bottom (portrait) / left and right (landscape).
        let alongMargin: CGFloat
    }

    private static func layout(for gauge: FilmEdgeSettings.Gauge) -> Layout {
        switch gauge {
        case .film135:
            let short: CGFloat = 24
            return Layout(
                frameShort: short,
                frameLong: 36,
                leftMargin: 0.040 * short,
                rightMargin: 0.050 * short,
                alongMargin: 0.033 * short
            )
        case .film120:
            let short: CGFloat = 56
            return Layout(
                frameShort: short,
                frameLong: 70,
                leftMargin: 0.040 * short,
                rightMargin: 0.050 * short,
                alongMargin: 0.033 * short
            )
        }
    }

    private struct Style {
        let baseTop: UIColor
        let baseBottom: UIColor
        let ink: UIColor
        let dateInk: UIColor
    }

    private static func style(for gauge: FilmEdgeSettings.Gauge) -> Style {
        Style(
            baseTop: UIColor(red: 0.075, green: 0.074, blue: 0.080, alpha: 1),
            baseBottom: UIColor(red: 0.035, green: 0.034, blue: 0.038, alpha: 1),
            ink: UIColor(red: 0.905, green: 0.505, blue: 0.295, alpha: 1),
            dateInk: UIColor(red: 0.97, green: 0.62, blue: 0.38, alpha: 1)
        )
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

        // Horizontal strips for landscape frames, vertical strips for portrait
        // frames (the lettering/side markers follow the strip orientation).
        let canvasWmm = landscape
            ? geom.frameLong + geom.alongMargin * 2
            : geom.frameShort + geom.leftMargin + geom.rightMargin
        let canvasHmm = landscape
            ? geom.frameShort + geom.leftMargin + geom.rightMargin
            : geom.frameLong + geom.alongMargin * 2
        let sourceLong = max(sourceW, sourceH)
        let ppm = min(sourceLong / geom.frameLong, maxCanvasEdge / max(canvasWmm, canvasHmm))
        guard ppm > 0 else { return nil }

        let canvasW = (canvasWmm * ppm).rounded()
        let canvasH = (canvasHmm * ppm).rounded()
        let canvas = CGSize(width: canvasW, height: canvasH)

        let frameRect: CGRect = landscape
            ? CGRect(
                x: geom.alongMargin * ppm,
                y: geom.leftMargin * ppm,
                width: geom.frameLong * ppm,
                height: geom.frameShort * ppm
            )
            : CGRect(
                x: geom.leftMargin * ppm,
                y: geom.alongMargin * ppm,
                width: geom.frameShort * ppm,
                height: geom.frameLong * ppm
            )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard

        return UIGraphicsImageRenderer(size: canvas, format: format).image { rendererContext in
            let cg = rendererContext.cgContext

            // 1. Film base: near-black with a faint sheen across the strip.
            let colors = [st.baseTop.cgColor, st.baseBottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                let start = CGPoint(x: 0, y: 0)
                let end = landscape ? CGPoint(x: 0, y: canvasH) : CGPoint(x: canvasW, y: 0)
                cg.drawLinearGradient(gradient, start: start, end: end, options: [])
            } else {
                st.baseTop.setFill()
                cg.fill(CGRect(origin: .zero, size: canvas))
            }

            // 2. The picture, centre-cropped to the frame aspect (square
            // corners, exactly as the frame sits on the film base).
            cg.saveGState()
            cg.clip(to: frameRect)
            let picture = UIImage(cgImage: source)
            let scale = max(frameRect.width / sourceW, frameRect.height / sourceH)
            let drawW = sourceW * scale
            let drawH = sourceH * scale
            picture.draw(in: CGRect(
                x: frameRect.midX - drawW / 2,
                y: frameRect.midY - drawH / 2,
                width: drawW,
                height: drawH
            ))
            cg.restoreGState()

            // 3. Edge print.
            let shortPx = geom.frameShort * ppm
            let baseFontSize = 0.0315 * shortPx
            let trimBrand = settings.edgeBrand.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let trimName = settings.edgeText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let name = trimName.isEmpty ? "LUMAFILM 400" : trimName
            let brand = trimBrand == name ? "" : trimBrand
            let number = String(format: "%02d", max(1, settings.frameNumber))
            let numberKern = baseFontSize * 0.05

            // Shrink the stock lettering when brand + name would run past ~44 %
            // of the frame length (long names such as "FUJIFILM SUPERIA X-TRA 400").
            var fontSize = baseFontSize
            var kern = fontSize * 0.06
            var gap = fontSize * 1.75
            func stockLength(_ size: CGFloat, _ k: CGFloat, _ g: CGFloat) -> CGFloat {
                let f = UIFont.systemFont(ofSize: size, weight: .bold)
                let a = brand.isEmpty ? 0 : textSize(brand, font: f, kern: k).width
                let b = textSize(name, font: f, kern: k).width
                return a + (brand.isEmpty ? 0 : g) + b
            }
            let maxStock = 0.44 * frameRect.height
            let overflow = stockLength(fontSize, kern, gap)
            if overflow > maxStock, overflow > 0 {
                let ratio = maxStock / overflow
                fontSize = max(fontSize * ratio, baseFontSize * 0.55)
                kern = fontSize * 0.06
                gap = fontSize * 1.75
            }
            let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
            let ink = st.ink

            // Marker geometry (relative to the frame's short side).
            let triW = 0.022 * shortPx
            let triH = 0.036 * shortPx
            let markerGap = 0.022 * shortPx
            let tickW = 0.85 * triW
            let tickH = 0.72 * triW
            let tickBar = max(1, tickH * 0.34)

            // Next frame's number: printed across the frame's end edge, so the
            // single-frame output still reads like a slice of a running strip
            // ("45" at the start, "46" at the bottom / right edge).
            let nextNumber = String(format: "%02d", settings.frameNumber >= 36 ? 1 : settings.frameNumber + 1)

            if landscape {
                // Top band: frame number at the frame start (left), next
                // frame's number at its end (right), stock blocks centred.
                let topBandCenterY = geom.leftMargin * ppm / 2
                if settings.showFrameNumber {
                    let size = textSize(number, font: font, kern: numberKern)
                    drawText(number, font: font, color: ink, kern: numberKern, in: cg,
                             at: CGPoint(x: frameRect.minX, y: topBandCenterY - size.height / 2))
                    let nextSize = textSize(nextNumber, font: font, kern: numberKern)
                    drawText(nextNumber, font: font, color: ink, kern: numberKern, in: cg,
                             at: CGPoint(x: frameRect.maxX - nextSize.width, y: topBandCenterY - nextSize.height / 2))
                }
                drawStockBlocks(
                    brand: brand, name: name, font: font, color: ink, kern: kern, gap: gap,
                    in: cg, centerX: frameRect.midX, centerY: topBandCenterY, rotated: false
                )

                // Bottom band: two start triangles (at 28 % / 70 % of the
                // frame, pointing along the strip) with the tick right after
                // the second one; date back at the frame end when enabled.
                let bottomBandCenterY = frameRect.maxY + geom.rightMargin * ppm / 2
                for fraction in [CGFloat(0.28), CGFloat(0.70)] {
                    let cx = frameRect.minX + fraction * frameRect.width
                    drawTriangle(in: cg, color: ink, center: CGPoint(x: cx, y: bottomBandCenterY),
                                 width: triH, height: triW, pointingRight: true)
                }
                let secondCenter = frameRect.minX + 0.70 * frameRect.width
                let tickX = secondCenter + triH / 2 + markerGap
                drawTick(in: cg, color: ink, x: tickX, y: bottomBandCenterY - tickW / 2,
                         width: tickH, height: tickW, bar: tickBar, rotated: true)
                if settings.showDate, !settings.dateText.isEmpty {
                    let size = textSize(settings.dateText, font: font, kern: kern)
                    drawText(settings.dateText, font: font, color: st.dateInk, kern: kern, in: cg,
                             at: CGPoint(x: frameRect.maxX - size.width, y: bottomBandCenterY - size.height / 2),
                             glow: true)
                }
            } else {
                // Vertical strip: the right band carries the lettering rotated
                // 90° clockwise (reads top → bottom, glyph tops to the right).
                let rightBandCenterX = frameRect.maxX + geom.rightMargin * ppm / 2
                let numberCenterY = frameRect.minY + 0.067 * frameRect.height
                if settings.showFrameNumber {
                    drawTextDown(number, font: font, color: ink, kern: numberKern, in: cg,
                                 bandCenterX: rightBandCenterX, centerY: numberCenterY)
                    drawTextDown(nextNumber, font: font, color: ink, kern: numberKern, in: cg,
                                 bandCenterX: rightBandCenterX,
                                 centerY: frameRect.maxY + 0.006 * frameRect.height)
                }
                // With a date back enabled the stock block moves up so the
                // date has clear room below it even on 120 (long names, bigger
                // lettering).
                let hasDate = settings.showDate && !settings.dateText.isEmpty
                drawStockBlocks(
                    brand: brand, name: name, font: font, color: ink, kern: kern, gap: gap,
                    in: cg, centerX: rightBandCenterX,
                    centerY: frameRect.minY + (hasDate ? 0.55 : 0.65) * frameRect.height,
                    rotated: true
                )
                if hasDate {
                    let dateFont = UIFont.systemFont(ofSize: fontSize * 0.85, weight: .bold)
                    drawTextDown(settings.dateText, font: dateFont, color: st.dateInk, kern: kern * 0.85, in: cg,
                                 bandCenterX: rightBandCenterX,
                                 centerY: frameRect.minY + 0.90 * frameRect.height, glow: true)
                }

                // Left band: two start triangles (28 % / 70 % of the frame)
                // pointing down, small tick right below the second one.
                let leftBandCenterX = geom.leftMargin * ppm / 2
                for fraction in [CGFloat(0.28), CGFloat(0.70)] {
                    let cy = frameRect.minY + fraction * frameRect.height
                    drawTriangle(in: cg, color: ink, center: CGPoint(x: leftBandCenterX, y: cy),
                                 width: triW, height: triH, pointingRight: false)
                }
                let secondCenter = frameRect.minY + 0.70 * frameRect.height
                drawTick(in: cg, color: ink, x: leftBandCenterX - tickW / 2,
                         y: secondCenter + triH / 2 + markerGap,
                         width: tickW, height: tickH, bar: tickBar, rotated: false)
            }
        }
    }

    // MARK: - Markers

    /// Filled orange triangle with softly rounded corners. `pointingRight`
    /// draws it pointing along the strip (landscape strips); otherwise it
    /// points down (portrait strips). `width` is the extent across the
    /// pointing direction, `height` the extent along it.
    private static func drawTriangle(
        in ctx: CGContext,
        color: UIColor,
        center: CGPoint,
        width: CGFloat,
        height: CGFloat,
        pointingRight: Bool
    ) {
        let path = UIBezierPath()
        if pointingRight {
            path.move(to: CGPoint(x: center.x - height / 2, y: center.y - width / 2))
            path.addLine(to: CGPoint(x: center.x - height / 2, y: center.y + width / 2))
            path.addLine(to: CGPoint(x: center.x + height / 2, y: center.y))
        } else {
            path.move(to: CGPoint(x: center.x - width / 2, y: center.y - height / 2))
            path.addLine(to: CGPoint(x: center.x + width / 2, y: center.y - height / 2))
            path.addLine(to: CGPoint(x: center.x, y: center.y + height / 2))
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = width * 0.12
        color.setFill()
        color.setStroke()
        path.fill()
        path.stroke()
    }

    /// Small start tick next to the triangle. Normal orientation (portrait):
    /// a short vertical bar at the left with a horizontal arm to the right
    /// (⊢). `rotated` mirrors it for landscape strips: a horizontal bar at
    /// the bottom with a vertical arm pointing up.
    private static func drawTick(
        in ctx: CGContext,
        color: UIColor,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        bar: CGFloat,
        rotated: Bool
    ) {
        color.setFill()
        let corner = bar * 0.3
        if rotated {
            // Bottom bar + upward arm from its centre.
            UIBezierPath(
                roundedRect: CGRect(x: x, y: y + height - bar, width: width, height: bar),
                cornerRadius: corner
            ).fill()
            UIBezierPath(
                roundedRect: CGRect(x: x + (width - bar) / 2, y: y, width: bar, height: height),
                cornerRadius: corner
            ).fill()
        } else {
            // Left bar + rightward arm from its middle.
            UIBezierPath(
                roundedRect: CGRect(x: x, y: y, width: bar, height: height),
                cornerRadius: corner
            ).fill()
            UIBezierPath(
                roundedRect: CGRect(x: x, y: y + (height - bar) / 2, width: width, height: bar),
                cornerRadius: corner
            ).fill()
        }
    }

    // MARK: - Stock lettering

    /// Draws the brand block and the stock-name block. In the vertical strip
    /// (`rotated == true`) both are rotated 90° clockwise and centred along
    /// the band on `centerY`; in the horizontal strip they sit side by side
    /// and are centred on `centerX`.
    private static func drawStockBlocks(
        brand: String,
        name: String,
        font: UIFont,
        color: UIColor,
        kern: CGFloat,
        gap: CGFloat,
        in ctx: CGContext,
        centerX: CGFloat,
        centerY: CGFloat,
        rotated: Bool
    ) {
        let brandWidth = brand.isEmpty ? 0 : textSize(brand, font: font, kern: kern).width
        let nameWidth = textSize(name, font: font, kern: kern).width
        let total = brandWidth + (brand.isEmpty ? 0 : gap) + nameWidth
        if rotated {
            var cursor = centerY - total / 2
            if !brand.isEmpty {
                drawTextDown(brand, font: font, color: color, kern: kern, in: ctx,
                             bandCenterX: centerX, centerY: cursor + brandWidth / 2)
                cursor += brandWidth + gap
            }
            drawTextDown(name, font: font, color: color, kern: kern, in: ctx,
                         bandCenterX: centerX, centerY: cursor + nameWidth / 2)
        } else {
            let size = textSize(name, font: font, kern: kern)
            let topY = centerY - size.height / 2
            var cursor = centerX - total / 2
            if !brand.isEmpty {
                drawText(brand, font: font, color: color, kern: kern, in: ctx,
                         at: CGPoint(x: cursor, y: topY))
                cursor += brandWidth + gap
            }
            drawText(name, font: font, color: color, kern: kern, in: ctx,
                     at: CGPoint(x: cursor, y: topY))
        }
    }

    // MARK: - Text helpers

    private static func textSize(_ text: String, font: UIFont, kern: CGFloat) -> CGSize {
        NSAttributedString(string: text, attributes: [.font: font, .kern: kern]).size()
    }

    /// Draws a line rotated 90° clockwise (reads top → bottom, glyph tops to
    /// the right), centred on `bandCenterX` across the band and on `centerY`
    /// along it.
    private static func drawTextDown(
        _ text: String,
        font: UIFont,
        color: UIColor,
        kern: CGFloat,
        in ctx: CGContext,
        bandCenterX: CGFloat,
        centerY: CGFloat,
        glow: Bool = false
    ) {
        let size = textSize(text, font: font, kern: kern)
        // Under a +90° rotation (flipped UIKit context) the glyph box [0,w]×[0,h]
        // maps to screen offsets x ∈ [-h, 0], y ∈ [0, w] from the anchor, so
        // anchor at (bandCenterX + h/2, centerY - w/2) centres it.
        let anchor = CGPoint(x: bandCenterX + size.height / 2, y: centerY - size.width / 2)
        drawText(text, font: font, color: color, kern: kern, in: ctx,
                 at: anchor, rotation: .pi / 2, glow: glow)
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
