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
                .foregroundStyle(active ? Palette.ink : Palette.textPrimary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(active ? Palette.amber : Palette.raised))
                .overlay(Circle().strokeBorder(active ? Color.clear : Palette.hairline, lineWidth: 1))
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
            .foregroundStyle(isSelected ? Palette.ink : Palette.textPrimary)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(height: compact ? 30 : 36)
            .background(Capsule().fill(isSelected ? Palette.amber : Palette.raised))
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Palette.hairline, lineWidth: 1))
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
            .background(Capsule().fill(Palette.raisedHigh))
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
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
