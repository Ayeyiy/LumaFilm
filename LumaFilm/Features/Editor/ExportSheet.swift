import SwiftUI

/// What one export run wrote to Photos, shown on the success screen.
struct ExportSummary: Equatable {
    var renderLine: String?
    var originalLine: String?
    /// Set when one of the two items could not be saved.
    var warning: String?
}

/// Export sheet: the darkroom render (JPEG / HEIC / PNG, with edits applied)
/// and the untouched ProRAW / RAW DNG can be saved independently — either one
/// alone, or both together as two assets in the system photo library.
struct ExportSheet: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LUTLibrary
    @Environment(\.dismiss) private var dismiss

    enum SizeOption: String, CaseIterable, Identifiable {
        case original
        case long4096
        case long2048

        var id: String { rawValue }

        var label: String {
            switch self {
            case .original: return L("原始尺寸", "Original")
            case .long4096: return "4096 px"
            case .long2048: return "2048 px"
            }
        }

        var maxDimension: CGFloat? {
            switch self {
            case .original: return nil
            case .long4096: return 4096
            case .long2048: return 2048
            }
        }
    }

    @State private var includeRender = true
    @State private var includeOriginal = true
    @State private var format: ExportFormat = .jpeg
    @State private var quality: Double = 1.0
    @State private var sizeOption: SizeOption = .original
    @State private var isExporting = false
    @State private var summary: ExportSummary?
    @State private var errorText: String?

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                header

                if let summary {
                    successView(summary)
                } else {
                    settingsView
                }
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
    }

    // MARK: - Derived state

    private var rawOriginal: OriginalRAWFile? { editor.originalRAW }

    /// True when the untouched DNG will actually be written.
    private var wantsOriginal: Bool { includeOriginal && rawOriginal != nil }

    private var canExport: Bool { includeRender || wantsOriginal }

    private var exportButtonTitle: String {
        switch (includeRender, wantsOriginal) {
        case (true, true):
            return L("保存到相册（成片 + 原始 DNG）", "Save to Photos (render + original DNG)")
        case (true, false):
            return L("保存到相册", "Save to Photos")
        case (false, true):
            return L("保存原始 DNG 到相册", "Save original DNG to Photos")
        case (false, false):
            return L("请至少选择一项", "Pick at least one item")
        }
    }

    private var progressTitle: String {
        includeRender
            ? L("正在渲染全分辨率成片…", "Rendering full-resolution photo…")
            : L("正在写入原始文件…", "Saving the original file…")
    }

    private var selectionLine: String {
        var parts: [String] = []
        if includeRender {
            parts.append("\(library.title(for: editor.settings.primaryLookID)) · \(format.label)")
        }
        if wantsOriginal {
            parts.append(L("原始 DNG", "Original DNG"))
        }
        return parts.joined(separator: "  +  ")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("导出", "Export"))
                    .font(.system(size: 24, weight: .bold, design: .serif))
                    .foregroundStyle(Palette.textPrimary)
                Text(L("暗房成片与原始 DNG 可分别选择 · 不写入位置信息",
                       "Render and original DNG selectable separately · no location metadata"))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Palette.raised))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("关闭", "Close")))
        }
    }

    // MARK: - Settings

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    previewCard
                    renderSection
                    originalSection

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 4)
            }
            exportButton
        }
    }

    private var previewCard: some View {
        HStack(spacing: 14) {
            if let preview = editor.previewImage {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .background(Palette.raised)
                    .opacity(includeRender ? 1 : 0.35)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(includeRender ? L("暗房成片预览", "Darkroom render") : L("成片不导出", "Render off"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                if includeRender {
                    let size = estimatedOutputSize()
                    Text("\(Int(size.width)) × \(Int(size.height)) px")
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(Palette.textPrimary)
                }
                Text(selectionLine.isEmpty ? L("未选择任何输出", "Nothing selected") : selectionLine)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 16)
    }

    private var renderSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            toggleHeader(
                title: L("暗房成片（套用当前胶片与调整）", "Darkroom render (film + edits)"),
                subtitle: includeRender
                    ? L("全分辨率渲染后以所选格式写入相册。", "Rendered at full resolution and saved in the chosen format.")
                    : L("已关闭：本次不导出暗房成片。", "Off: no darkroom render will be saved."),
                isOn: $includeRender
            )

            if includeRender {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(L("格式", "Format"))
                    HStack(spacing: 8) {
                        ForEach(ExportFormat.allCases) { item in
                            PillButton(title: item.label, isSelected: format == item, compact: true) {
                                format = item
                                Haptics.selection()
                            }
                        }
                    }
                    Text(format.qualityNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if format.supportsQuality {
                    ParameterSlider(
                        title: L("画质", "Quality"),
                        value: $quality,
                        range: 0.6...1.0,
                        defaultValue: 1.0,
                        format: { Fmt.percent($0) }
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(L("输出尺寸", "Output size"))
                    HStack(spacing: 8) {
                        ForEach(SizeOption.allCases) { option in
                            PillButton(title: option.label, isSelected: sizeOption == option, compact: true) {
                                sizeOption = option
                                Haptics.selection()
                            }
                        }
                    }
                    if let note = sizeNote {
                        Text(note)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 16)
    }

    @ViewBuilder
    private var originalSection: some View {
        if let raw = rawOriginal {
            VStack(alignment: .leading, spacing: 10) {
                toggleHeader(
                    title: L("原始文件（ProRAW / RAW DNG）", "Untouched original (ProRAW / RAW DNG)"),
                    subtitle: L("把导入时的原始 DNG 原样写入相册：逐字节不变，不套用 LUT、光效、裁剪或旋转。",
                                "Saves the imported DNG to Photos byte-for-byte — no LUT, effects, crop or rotation applied."),
                    isOn: $includeOriginal
                )
                HStack(spacing: 8) {
                    tagPill(L("DNG 原文件 · \(Fmt.bytes(raw.byteCount))", "DNG file · \(Fmt.bytes(raw.byteCount))"))
                    tagPill(L("不重新编码", "Not re-encoded"))
                }
                .opacity(includeOriginal ? 1 : 0.45)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 16)
        } else {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                    .padding(.top, 1)
                Text(L("当前照片不是 RAW / ProRAW DNG（或导入时已被系统转码），因此只有暗房成片可导出。想同时保留原始文件，请在拍摄时开启「同时保存原始文件」，之后从「文件」导入那段 DNG。",
                       "This photo is not a RAW / ProRAW DNG (or it was transcoded on import), so only the darkroom render can be exported. To keep originals, enable \"Also save the untouched original\" when shooting and import that DNG via Files."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 16, fill: Palette.ink)
        }
    }

    private var exportButton: some View {
        Button {
            export()
        } label: {
            HStack(spacing: 8) {
                if isExporting {
                    ProgressView().tint(Palette.onAccent)
                    Text(progressTitle)
                        .font(.system(size: 15, weight: .semibold))
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                    Text(exportButtonTitle)
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(canExport ? Palette.onAccent : Palette.textTertiary)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Capsule().fill(buttonFill))
        }
        .buttonStyle(.plain)
        .disabled(!canExport || isExporting)
    }

    private var buttonFill: Color {
        if isExporting { return Palette.amberDeep }
        return canExport ? Palette.amber : Palette.raised
    }

    // MARK: - Shared bits

    private func toggleHeader(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Palette.amber)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.textTertiary)
    }

    private func tagPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Palette.raised))
    }

    // MARK: - Success

    private func successView(_ summary: ExportSummary) -> some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(Palette.amber.opacity(0.16)).frame(width: 84, height: 84)
                Image(systemName: "checkmark")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Palette.amber)
            }
            Text(L("已保存到相册", "Saved to Photos"))
                .font(.system(size: 20, weight: .bold, design: .serif))
                .foregroundStyle(Palette.textPrimary)

            VStack(spacing: 8) {
                if let line = summary.renderLine {
                    savedRow(icon: "photo", text: line)
                }
                if let line = summary.originalLine {
                    savedRow(icon: "doc.fill", text: line)
                }
            }

            if let warning = summary.warning {
                Text(warning)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
            Button {
                dismiss()
            } label: {
                Text(L("完成", "Done"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(Palette.amber))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func savedRow(icon: String, text: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.amber)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 12)
    }

    // MARK: - Actions

    private func export() {
        guard !isExporting else { return }
        let wantsRender = includeRender
        let rawFile = includeOriginal ? rawOriginal : nil
        guard wantsRender || rawFile != nil else { return }
        guard !wantsRender || editor.fullImage != nil else { return }

        isExporting = true
        errorText = nil

        let source = editor.fullImage
        let settings = editor.settings
        let cubes = library.resolve(settings)
        let chosenFormat = format
        let chosenQuality = quality
        let maxDimension = sizeOption.maxDimension
        let creationDate = Date()

        Task {
            var result = ExportSummary()
            var failure: String?

            // 1. Darkroom render (full-resolution pipeline → encode → Photos).
            if wantsRender, let source {
                do {
                    let photo = try await PhotoExporter.renderEncodeAndSave(
                        source: source,
                        settings: settings,
                        cubes: cubes,
                        format: chosenFormat,
                        quality: chosenQuality,
                        maxDimension: maxDimension,
                        creationDate: creationDate
                    )
                    var line = "\(chosenFormat.label) · \(photo.pixelWidth) × \(photo.pixelHeight) px"
                    if chosenFormat.supportsQuality {
                        line += " · \(L("画质", "quality")) \(Fmt.percent(chosenQuality))"
                    }
                    result.renderLine = line
                } catch {
                    failure = error.localizedDescription
                }
            }

            // 2. Untouched original DNG, written from disk without re-encoding.
            if failure == nil, let rawFile {
                do {
                    try await PhotoExporter.saveFileToPhotoLibrary(
                        url: rawFile.url,
                        uniformTypeIdentifier: rawFile.uniformTypeIdentifier,
                        creationDate: creationDate
                    )
                    result.originalLine = L("原始文件 · DNG · \(Fmt.bytes(rawFile.byteCount))（未套用暗房调整）",
                                            "Original file · DNG · \(Fmt.bytes(rawFile.byteCount)) (no edits applied)")
                } catch {
                    failure = error.localizedDescription
                }
            }

            await MainActor.run {
                isExporting = false
                if let failure {
                    if result.renderLine != nil || result.originalLine != nil {
                        // Partial success: show what was written plus the failure.
                        var partial = result
                        partial.warning = L("有一项未能保存：\(failure)", "One item could not be saved: \(failure)")
                        summary = partial
                        Haptics.notify(.warning)
                    } else {
                        errorText = failure
                        Haptics.notify(.error)
                    }
                } else {
                    summary = result
                    Haptics.notify(.success)
                }
            }
        }
    }

    // MARK: - Size estimation

    /// Predicts the exported pixel size from the original dimensions, rotation,
    /// crop ratio and size cap.
    private func estimatedOutputSize() -> CGSize {
        var width = editor.photoPixelSize.width
        var height = editor.photoPixelSize.height
        guard width > 0, height > 0 else { return .zero }
        if editor.settings.rotationQuarterTurns % 2 != 0 {
            swap(&width, &height)
        }
        if let ratio = editor.settings.aspectRatio.ratio {
            let r = CGFloat(ratio)
            if width / height > r {
                width = (height * r).rounded(.down)
            } else if width / height < r {
                height = (width / r).rounded(.down)
            }
        }
        if let cap = sizeOption.maxDimension {
            let longest = max(width, height)
            if longest > cap {
                let scale = cap / longest
                width = (width * scale).rounded()
                height = (height * scale).rounded()
            }
        }
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    /// Explains what the chosen size option does, including whether the result
    /// is still full sensor resolution.
    private var sizeNote: String? {
        let estimated = estimatedOutputSize()
        guard estimated.width > 0, estimated.height > 0 else { return nil }
        switch sizeOption {
        case .original:
            return L("保持全分辨率（\(Int(estimated.width)) × \(Int(estimated.height)) px），与原始 DNG 像素一致。",
                     "Keeps full resolution (\(Int(estimated.width)) × \(Int(estimated.height)) px), matching the raw DNG.")
        case .long4096:
            return L("长边缩至 4096 px，适合分享与存档。", "Longest edge scaled to 4096 px — handy for sharing and archiving.")
        case .long2048:
            return L("长边缩至 2048 px，体积最小。", "Longest edge scaled to 2048 px — smallest files.")
        }
    }
}
