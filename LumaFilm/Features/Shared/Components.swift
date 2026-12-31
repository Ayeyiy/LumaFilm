import CoreImage
import SwiftUI
import UIKit

// MARK: - Look swatch

/// Six-stop colour strip standing in for a LUT on cards and chips.
struct LookSwatch: View {
    let colors: [Color]
    var cornerRadius: CGFloat = 12

    /// Neutral ramp used for the "Original" (no LUT) chip.
    static let originalColors: [Color] = [
        Color(hex: "18181C"), Color(hex: "5E5E66"), Color(hex: "B9B9BF"), Color(hex: "F2F0EA"),
    ]

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LinearGradient(
                colors: colors.count >= 2 ? colors : Self.originalColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .overlay(
                LinearGradient(
                    colors: [Color.white.opacity(0.16), Color.clear, Color.black.opacity(0.24)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
            )
    }
}

// MARK: - Buttons

struct IconButton: View {
    let systemName: String
    var size: CGFloat = 17
    var active: Bool = false
    var disabled: Bool = false
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Palette.onAccent : Palette.textPrimary)
                .frame(width: 40, height: 40)
                .glassCircle(
                    tint: active ? Palette.amber : nil,
                    interactive: !disabled,
                    fallbackFill: active ? Palette.amber : Palette.raised,
                    fallbackStroke: !active
                )
                .opacity(disabled ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(accessibilityLabel))
    }
}

struct PillButton: View {
    let title: String
    var icon: String? = nil
    var isSelected: Bool = false
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Palette.onAccent : Palette.textPrimary)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(height: compact ? 30 : 36)
            .glassPill(
                tint: isSelected ? Palette.amber : nil,
                fallbackFill: isSelected ? Palette.amber : Palette.raised,
                fallbackStroke: !isSelected
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Slider row

/// Label + monospaced value + system slider. Tapping the value resets it.
struct ParameterSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var format: (Double) -> String = { Fmt.signed($0) }
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onReset: (() -> Void)? = nil

    private var isModified: Bool { abs(value - defaultValue) > 0.0005 }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 8)
                Button {
                    if let onReset {
                        onReset()
                    } else {
                        value = defaultValue
                    }
                } label: {
                    Text(format(value))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isModified ? Palette.amber : Palette.textTertiary)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isModified && onReset == nil)
                .accessibilityLabel(Text(L("重置 \(title)", "Reset \(title)")))
            }
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                .tint(Palette.amber)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Toast

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassPill(interactive: false, fallbackFill: Palette.raisedHigh)
            .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
            .padding(.horizontal, 28)
    }
}

// MARK: - Screen title

struct ScreenTitle: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 30, weight: .bold, design: .serif))
                .foregroundStyle(Palette.textPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Share sheet

/// Wrapper payload so `.sheet(item:)` can present `UIActivityViewController`.
struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Live LUT thumbnail

/// Renders the current photo through a LUT at thumbnail size (cached by
/// `ThumbnailProvider`). Used by the editor's film strip.
struct LiveLookThumbnail: View {
    let photoToken: UUID
    let base: CIImage?
    let lookID: String?
    let cube: CubeLUT?
    let side: CGFloat

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.raised
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .task(id: taskKey) {
            guard let base else { return }
            if lookID == nil {
                // "Original": no LUT pipeline needed, reuse the base rendering.
                let rendered = await ThumbnailProvider.shared.thumbnail(
                    photoToken: photoToken, source: base, lookID: nil, cube: nil, maxSide: side * 3
                )
                if !Task.isCancelled { image = rendered }
                return
            }
            let rendered = await ThumbnailProvider.shared.thumbnail(
                photoToken: photoToken, source: base, lookID: lookID, cube: cube, maxSide: side * 3
            )
            if !Task.isCancelled { image = rendered }
        }
    }

    private var taskKey: String {
        "\(photoToken.uuidString)|\(lookID ?? "original")|\(Int(side))|\(cube?.size ?? 0)"
    }
}

// MARK: - Viewfinder decorations

/// Rule-of-thirds grid drawn over the viewfinder frame.
struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                for index in 1...2 {
                    let x = w * CGFloat(index) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(index) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.26), lineWidth: 0.6)
        }
        .allowsHitTesting(false)
    }
}

/// Animated square shown where the user tapped to focus / meter.
struct FocusReticle: View {
    @State private var settled = false

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(Palette.amber, lineWidth: 1.6)
            .frame(width: settled ? 64 : 84, height: settled ? 64 : 84)
            .shadow(color: Color.black.opacity(0.45), radius: 3)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: 0.2)) { settled = true }
            }
    }
}

// MARK: - Zoom control

/// Geometry of the stop row read as a logarithmic zoom ruler: each pill centre
/// is anchored at its stop's log2(zoom), neighbouring pills are joined linearly
/// and the outer segments extrapolate. Moving the finger by one pill pitch
/// changes zoom by exactly the log step printed on the pills crossed, so the
/// mapping stays aligned for any stop list (two stops on the front camera,
/// 0.5–8×, or a 5× telephoto with unequal log gaps).
private struct ZoomStopScale {
    /// Diameter of one zoom stop circle (system-camera style).
    static let diameter: CGFloat = 38
    static let spacing: CGFloat = 8

    let logStops: [Double]
    let centers: [Double]
    let minLog: Double
    let maxLog: Double

    init(stops: [Double], width: Double) {
        let logs = stops.map { log2(max($0, 0.0001)) }
        let count = stops.count
        let d = Double(Self.diameter)
        let spacing = Double(Self.spacing)
        let total = d * Double(count) + spacing * Double(max(count - 1, 0))
        let start = max(0, (width - total) / 2) + d / 2
        let pitch = d + spacing
        self.logStops = logs
        self.centers = (0..<count).map { start + Double($0) * pitch }
        self.minLog = logs.first ?? 0
        self.maxLog = logs.last ?? 0
    }

    /// log2(zoom) corresponding to a horizontal position in the row.
    func logPosition(at x: Double) -> Double {
        let count = logStops.count
        guard count > 1 else { return logStops.first ?? 0 }
        if x <= centers[0] {
            let slope = (logStops[1] - logStops[0]) / max(centers[1] - centers[0], 0.001)
            return logStops[0] + (x - centers[0]) * slope
        }
        let last = count - 1
        if x >= centers[last] {
            let slope = (logStops[last] - logStops[last - 1]) / max(centers[last] - centers[last - 1], 0.001)
            return logStops[last] + (x - centers[last]) * slope
        }
        for index in 0..<last where x <= centers[index + 1] {
            let span = max(centers[index + 1] - centers[index], 0.001)
            let t = (x - centers[index]) / span
            return logStops[index] + (logStops[index + 1] - logStops[index]) * t
        }
        return logStops[last]
    }
}

/// Stepless zoom control: fixed stops (0.5×, 1×, 2×, 4×, 8× on a triple-camera
/// iPhone) sit in a row; tapping one jumps straight to it and dragging across
/// the row scrubs continuous zoom in between. Pinching the viewfinder drives
/// the same zoom state from `CameraScreen`.
struct ZoomControl: View {
    let stops: [Double]
    let zoom: Double
    let onSelect: (Double) -> Void
    let onScrub: (Double) -> Void

    @State private var tickedStopIndex: Int?
    /// log2 of the zoom while a scrub is in flight. The scrub integrates the
    /// ruler's log delta incrementally from `scrubLastX`, so hitting the ends
    /// never leaves a dead zone and the first event can anchor at the finger
    /// without jumping (the drag has already travelled `minimumDistance`).
    @State private var scrubLog: Double?
    @State private var scrubLastX: Double?
    /// `startLocation.x` of the drag currently tracked, so a new drag always
    /// re-anchors even if the previous gesture was cancelled without onEnded.
    @State private var scrubStartX: Double?

    private var activeStop: Double? {
        stops.first { abs($0 - zoom) < 0.005 }
    }

    private var isScrubbing: Bool { scrubLog != nil }

    /// The circle that is highlighted and carries the live readout: the exact
    /// stop when resting on one, otherwise the nearest stop — the system
    /// camera's zoom dial behaves the same way while the zoom sits between
    /// two fixed stops.
    private var highlightedStop: Double? {
        if let activeStop { return activeStop }
        guard !stops.isEmpty else { return nil }
        let current = log2(max(zoom, 0.0001))
        return stops.min { abs(log2($0) - current) < abs(log2($1) - current) }
    }

    /// Between stops (or mid-scrub) the highlighted circle shows the live
    /// value instead of its own stop label.
    private var showsLiveValue: Bool { isScrubbing || activeStop == nil }

    var body: some View {
        stopRow
            .frame(height: ZoomStopScale.diameter)
            .animation(.easeOut(duration: 0.14), value: highlightedStop)
    }

    /// No Liquid Glass here: the zoom circles sit inside the viewfinder, and
    /// the glass lens effect refracts the live preview at their edges.
    private var stopRow: some View {
        rowContent
    }

    private var rowContent: some View {
        GeometryReader { geo in
            let scale = ZoomStopScale(stops: stops, width: Double(max(geo.size.width, 1)))
            HStack(spacing: ZoomStopScale.spacing) {
                ForEach(stops, id: \.self) { stop in
                    stopButton(stop)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(scrubGesture(scale: scale))
        }
    }

    /// One round stop button, like the system camera's zoom dial: the
    /// selected circle is solid amber with dark text, the others are
    /// translucent black with light text. When zooming between stops the
    /// nearest circle turns into the live value ("1.8×") and is highlighted.
    private func stopButton(_ stop: Double) -> some View {
        let highlighted = highlightedStop == stop
        let label = (highlighted && showsLiveValue) ? Fmt.zoom(zoom) : Fmt.zoom(stop)
        return Button {
            onSelect(stop)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(highlighted ? Palette.onAccent : Palette.finderText)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: ZoomStopScale.diameter, height: ZoomStopScale.diameter)
                .background(
                    Circle().fill(highlighted ? Palette.amber : Palette.finderFill)
                )
                .overlay(
                    Circle().strokeBorder(
                        highlighted ? Color.clear : Palette.finderStroke,
                        lineWidth: 1
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("变焦 \(Fmt.zoom(stop))", "Zoom \(Fmt.zoom(stop))")))
    }

    /// Relative stepless zoom on a log ruler. Horizontal travel of the finger —
    /// not where it touches the row — moves zoom: every event converts the
    /// travelled segment through `scale`, so sliding across one pill pitch
    /// changes zoom by that pill's log step (×2 for 1×→2× on a 0.5–8× strip,
    /// 1.32 octaves for 2×→5× on a 5× tele), independent of where the drag
    /// started. Releasing leaves the zoom between stops; taps on a pill snap.
    private func scrubGesture(scale: ZoomStopScale) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard scale.logStops.count > 1 else { return }
                let x = Double(value.location.x)
                let startX = Double(value.startLocation.x)
                guard let previousLog = scrubLog, let previousX = scrubLastX,
                      let trackedStartX = scrubStartX, abs(trackedStartX - startX) < 0.5 else {
                    // First event of a drag: the finger has already moved the
                    // minimum distance. Anchor here so nothing jumps.
                    scrubLog = min(max(log2(max(zoom, 0.0001)), scale.minLog), scale.maxLog)
                    scrubLastX = x
                    scrubStartX = startX
                    return
                }
                scrubLastX = x
                let delta = scale.logPosition(at: x) - scale.logPosition(at: previousX)
                let logZoom = min(max(previousLog + delta, scale.minLog), scale.maxLog)
                scrubLog = logZoom
                guard logZoom != previousLog else { return }
                onScrub(pow(2.0, logZoom))
                tickIfNeeded(from: previousLog, to: logZoom)
            }
            .onEnded { _ in
                scrubLog = nil
                scrubLastX = nil
                scrubStartX = nil
                tickedStopIndex = nil
            }
    }

    /// Haptic tick when the scrub crosses a fixed stop, measured in log space
    /// so the feel is identical at 0.5× and 8×; re-armed once the zoom moves
    /// 0.04 octave away from the stop that ticked.
    private func tickIfNeeded(from previousLog: Double, to logZoom: Double) {
        guard !stops.isEmpty else { return }
        let logs = stops.map { log2(max($0, 0.0001)) }
        if let index = tickedStopIndex, index < logs.count, abs(logs[index] - logZoom) > 0.04 {
            tickedStopIndex = nil
        }
        let crossed = logs.indices
            .filter { index in
                let stopLog = logs[index]
                return (previousLog < stopLog && logZoom >= stopLog)
                    || (previousLog > stopLog && logZoom <= stopLog)
            }
            .min { abs(logs[$0] - logZoom) < abs(logs[$1] - logZoom) }
        if let crossed, tickedStopIndex != crossed {
            tickedStopIndex = crossed
            Haptics.selection()
        }
    }
}

// MARK: - Small helpers

extension View {
    /// Applies a rounded border that turns amber when selected.
    func selectionBorder(_ selected: Bool, cornerRadius: CGFloat = 12) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(selected ? Palette.amber : Color.clear, lineWidth: 2)
        )
    }
}
