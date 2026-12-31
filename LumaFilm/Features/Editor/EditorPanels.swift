import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared panel chrome

struct PanelHeader: View {
    let title: String
    var subtitle: String? = nil
    var resetTitle: String? = nil
    var onReset: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.textPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let onReset, let resetTitle {
                Button(action: onReset) {
                    Text(resetTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Palette.raised))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 2)
    }
}

/// One adjustment slider wired to the editor's undo-aware interaction lifecycle.
struct EditorSliderRow: View {
    @ObservedObject var editor: EditorModel
    let title: String
    let keyPath: WritableKeyPath<LookSettings, Double>
    let range: ClosedRange<Double>
    let defaultValue: Double
    var format: (Double) -> String = { Fmt.signed($0, digits: 2) }

    var body: some View {
        ParameterSlider(
            title: title,
            value: editor.binding(keyPath),
            range: range,
            defaultValue: defaultValue,
            format: format,
            onEditingChanged: { editing in
                if editing {
                    editor.beginInteraction()
                } else {
                    editor.endInteraction()
                }
            },
            onReset: { editor.resetParameter(keyPath, to: defaultValue) }
        )
    }
}

private func percentFormat(_ value: Double) -> String { Fmt.percent(value) }

// MARK: - Light

struct LightPanel: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeader(
                title: L("光效", "Light"),
                subtitle: L("曝光在胶片 LUT 之前生效", "Exposure is applied before the film LUT"),
                resetTitle: L("重置", "Reset"),
                onReset: { editor.resetTool(.light) }
            )
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    EditorSliderRow(editor: editor, title: L("曝光", "Exposure"), keyPath: \.exposure,
                                    range: LookSettings.exposureRange, defaultValue: 0,
                                    format: { Fmt.signed($0, digits: 2, suffix: " EV") })
                    EditorSliderRow(editor: editor, title: L("对比度", "Contrast"), keyPath: \.contrast,
                                    range: LookSettings.contrastRange, defaultValue: 0)
                    EditorSliderRow(editor: editor, title: L("高光回收", "Highlight recovery"), keyPath: \.highlights,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("阴影提升", "Shadow lift"), keyPath: \.shadows,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("褪色", "Fade"), keyPath: \.fade,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("色温", "Warmth"), keyPath: \.warmth,
                                    range: LookSettings.signedUnitRange, defaultValue: 0)
                    EditorSliderRow(editor: editor, title: L("色调", "Tint"), keyPath: \.tint,
                                    range: LookSettings.signedUnitRange, defaultValue: 0)
                }
                .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Colour

struct ColorPanel: View {
    @ObservedObject var editor: EditorModel

    private var monochromeBinding: Binding<Bool> {
        Binding(
            get: { editor.settings.monochrome },
            set: { newValue in
                editor.setMonochrome(newValue)
                Haptics.selection()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeader(
                title: L("色彩", "Colour"),
                subtitle: L("饱和度、自然饱和度与细节", "Saturation, vibrance and detail"),
                resetTitle: L("重置", "Reset"),
                onReset: { editor.resetTool(.color) }
            )
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    EditorSliderRow(editor: editor, title: L("饱和度", "Saturation"), keyPath: \.saturation,
                                    range: LookSettings.signedUnitRange, defaultValue: 0)
                    EditorSliderRow(editor: editor, title: L("自然饱和度", "Vibrance"), keyPath: \.vibrance,
                                    range: LookSettings.signedUnitRange, defaultValue: 0)
                    EditorSliderRow(editor: editor, title: L("锐化", "Sharpen"), keyPath: \.sharpen,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("黑白", "Monochrome"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Palette.textSecondary)
                            Text(L("去除全部色彩，并轻微提高反差", "Removes all colour and adds a touch of contrast"))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                        Toggle("", isOn: monochromeBinding)
                            .labelsHidden()
                            .tint(Palette.amber)
                    }
                    .padding(.vertical, 8)
                }
                .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Texture

struct TexturePanel: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeader(
                title: L("质感", "Texture"),
                subtitle: L("颗粒、光晕与暗角模拟胶片物理特性", "Grain, halation and vignette mimic film physics"),
                resetTitle: L("重置", "Reset"),
                onReset: { editor.resetTool(.texture) }
            )
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    EditorSliderRow(editor: editor, title: L("颗粒强度", "Grain amount"), keyPath: \.grain,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("颗粒大小", "Grain size"), keyPath: \.grainSize,
                                    range: LookSettings.unitRange, defaultValue: 0.35, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("光晕强度", "Halation"), keyPath: \.halation,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("光晕阈值", "Halation threshold"), keyPath: \.halationThreshold,
                                    range: LookSettings.thresholdRange, defaultValue: 0.72, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("光晕半径", "Halation radius"), keyPath: \.halationRadius,
                                    range: LookSettings.unitRange, defaultValue: 0.45, format: percentFormat)
                    EditorSliderRow(editor: editor, title: L("暗角", "Vignette"), keyPath: \.vignette,
                                    range: LookSettings.unitRange, defaultValue: 0, format: percentFormat)
                }
                .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Crop & geometry

struct CropPanel: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(
                title: L("裁剪与旋转", "Crop & Rotate"),
                subtitle: L("裁剪以画面中心为基准", "Crops are centred on the frame"),
                resetTitle: L("重置", "Reset"),
                onReset: { editor.resetTool(.crop) }
            )
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L("画幅比例", "Aspect ratio"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AspectRatio.allCases) { aspect in
                                PillButton(title: aspect.label, isSelected: editor.settings.aspectRatio == aspect, compact: true) {
                                    editor.setAspect(aspect)
                                    Haptics.selection()
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    HStack(spacing: 10) {
                        Button {
                            editor.rotateClockwise()
                            Haptics.impact(.light)
                        } label: {
                            actionLabel(icon: "rotate.right", title: L("顺时针旋转 90°", "Rotate 90° CW"))
                        }
                        .buttonStyle(.plain)

                        Button {
                            editor.toggleFlip()
                            Haptics.impact(.light)
                        } label: {
                            actionLabel(
                                icon: "arrow.left.and.right",
                                title: editor.settings.flipHorizontal ? L("已水平翻转", "Flipped") : L("水平翻转", "Flip horizontally"),
                                active: editor.settings.flipHorizontal
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Text(L("旋转与裁剪会同时作用于取景框、预览与导出的成片。", "Rotation and crop apply to the preview and the exported photo alike."))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textTertiary)
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func actionLabel(icon: String, title: String, active: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(active ? Palette.onAccent : Palette.textPrimary)
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(Capsule().fill(active ? Palette.amber : Palette.raised))
        .overlay(Capsule().strokeBorder(active ? Color.clear : Palette.hairline, lineWidth: 1))
    }
}

// MARK: - Film (LUT) panel

struct LookPanel: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LUTLibrary
    @State private var slot: EditorModel.LookSlot = .primary

    private var currentID: String? {
        slot == .primary ? editor.settings.primaryLookID : editor.settings.secondaryLookID
    }

    private var intensityPath: WritableKeyPath<LookSettings, Double> {
        slot == .primary ? \.primaryIntensity : \.secondaryIntensity
    }

    private var defaultIntensity: Double {
        slot == .primary ? 1.0 : 0.55
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(
                title: L("胶片 LUT", "Film LUT"),
                subtitle: library.title(for: currentID),
                resetTitle: L("重置", "Reset"),
                onReset: { editor.resetTool(.look) }
            )

            HStack(spacing: 8) {
                PillButton(title: L("主胶片", "Primary"), icon: "1.circle.fill", isSelected: slot == .primary, compact: true) {
                    slot = .primary
                }
                PillButton(title: L("叠加胶片", "Overlay"), icon: "2.circle.fill", isSelected: slot == .secondary, compact: true) {
                    slot = .secondary
                }
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    lookChip(id: nil, title: L("无", "None"))
                    ForEach(library.allLookIDs, id: \.self) { id in
                        lookChip(id: id, title: chipTitle(id))
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
            }

            if let id = currentID {
                EditorSliderRow(
                    editor: editor,
                    title: slot == .primary ? L("主胶片强度", "Primary strength") : L("叠加强度", "Overlay strength"),
                    keyPath: intensityPath,
                    range: LookSettings.intensityRange,
                    defaultValue: defaultIntensity,
                    format: percentFormat
                )
            } else {
                Text(slot == .primary
                     ? L("选择一枚胶片 LUT 作为起点，也可以在「叠加胶片」里再叠一层调色。", "Pick a film LUT to start, or stack a second one under “Overlay”.")
                     : L("叠加胶片会在主胶片之后按强度混合，用来微调色彩或叠加另一层风格。", "The overlay LUT is blended after the primary look to tweak colour or add a second style."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chipTitle(_ id: String) -> String {
        if let look = library.look(for: id) { return look.name }
        if let lut = library.userLUT(for: id) { return lut.name }
        return id
    }

    private func lookChip(id: String?, title: String) -> some View {
        let selected = currentID == id
        return Button {
            editor.setLook(id, slot: slot)
            Haptics.selection()
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    if let id, let cube = library.cube(for: id) {
                        LiveLookThumbnail(
                            photoToken: editor.photoToken,
                            base: editor.thumbnailBase,
                            lookID: id,
                            cube: cube,
                            side: 54
                        )
                    } else {
                        LookSwatch(colors: LookSwatch.originalColors, cornerRadius: 10)
                            .frame(width: 54, height: 54)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .selectionBorder(selected, cornerRadius: 10)
                Text(title)
                    .font(.system(size: 10, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? Palette.amber : Palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: 60)
            }
            .padding(.vertical, 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Formulas (saved presets)

struct PresetsPanel: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LUTLibrary
    @ObservedObject var presets: PresetStore
    var onToast: (String) -> Void

    @State private var showNamePrompt = false
    @State private var draftName = ""
    @State private var showImporter = false
    @State private var sharePayload: SharePayload?
    @State private var pendingDelete: LookPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(
                title: L("配方", "Formulas"),
                subtitle: presets.presets.isEmpty ? L("保存后可复用到任意照片或取景器", "Save once, reuse on any photo or in the viewfinder") : L("已保存 \(presets.presets.count) 个", "\(presets.presets.count) saved")
            )

            HStack(spacing: 8) {
                PillButton(title: L("存为配方", "Save Formula"), icon: "plus", isSelected: true, compact: true) {
                    draftName = suggestedName()
                    showNamePrompt = true
                }
                PillButton(title: L("导入 .lumafilm", "Import .lumafilm"), icon: "square.and.arrow.down", compact: true) {
                    showImporter = true
                }
                Spacer()
            }

            if presets.presets.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("配方 = 胶片 + 光效 + 色彩 + 质感。", "A formula = film + light + colour + texture."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.textSecondary)
                    Text(L("把调好的效果存下来，就能一键套用到别的照片，或在相机里直接取景拍摄。", "Save a look and apply it to other photos, or shoot with it live in the camera."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(presets.presets) { preset in
                            presetRow(preset)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .alert(L("保存为配方", "Save Formula"), isPresented: $showNamePrompt) {
            TextField(L("配方名称", "Formula name"), text: $draftName)
            Button(L("保存", "Save")) {
                let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = presets.add(name: name, settings: editor.settings)
                onToast(L("已保存配方「\(saved.name)」", "Saved “\(saved.name)”"))
                Haptics.notify(.success)
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("配方不包含裁剪与旋转，会保存当前的胶片、光效、色彩与质感。", "Crop and rotation are not part of a formula; film, light, colour and texture are saved."))
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [UTType(filenameExtension: LookPreset.fileExtension) ?? .data, .json]
        ) { result in
            switch result {
            case .success(let url):
                do {
                    let imported = try presets.importPreset(from: url)
                    onToast(L("已导入配方「\(imported.name)」", "Imported “\(imported.name)”"))
                } catch {
                    onToast(error.localizedDescription)
                }
            case .failure:
                break
            }
        }
        .sheet(item: $sharePayload) { payload in
            ActivityView(items: payload.items)
        }
        .confirmationDialog(
            L("删除这个配方？", "Delete this formula?"),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(L("删除", "Delete"), role: .destructive) {
                if let preset = pendingDelete {
                    presets.delete(preset)
                    onToast(L("已删除配方", "Formula deleted"))
                }
                pendingDelete = nil
            }
            Button(L("取消", "Cancel"), role: .cancel) { pendingDelete = nil }
        }
    }

    private func presetRow(_ preset: LookPreset) -> some View {
        HStack(spacing: 10) {
            Button {
                editor.commit(preset.settings)
                Haptics.selection()
                onToast(L("已应用配方「\(preset.name)」", "Applied “\(preset.name)”"))
            } label: {
                HStack(spacing: 10) {
                    LookSwatch(colors: swatch(for: preset.settings), cornerRadius: 9)
                        .frame(width: 38, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                        Text(summary(for: preset.settings))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Palette.amber)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    do {
                        let url = try presets.exportFile(for: preset)
                        sharePayload = SharePayload(items: [url])
                    } catch {
                        onToast(error.localizedDescription)
                    }
                } label: {
                    Label(L("分享 .lumafilm", "Share .lumafilm"), systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    pendingDelete = preset
                } label: {
                    Label(L("删除", "Delete"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .cardBackground(cornerRadius: 14, fill: Palette.raised.opacity(0.6))
    }

    private func suggestedName() -> String {
        let base = library.title(for: editor.settings.primaryLookID)
        let existing = Set(presets.presets.map { $0.name })
        if !existing.contains(base) { return base }
        var index = 2
        while existing.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    private func swatch(for settings: LookSettings) -> [Color] {
        guard let id = settings.primaryLookID else { return LookSwatch.originalColors }
        return library.swatchColors(for: id)
    }

    private func summary(for settings: LookSettings) -> String {
        var parts: [String] = [library.title(for: settings.primaryLookID)]
        if let second = settings.secondaryLookID {
            parts.append("+ \(library.title(for: second))")
        }
        if settings.monochrome { parts.append(L("黑白", "B&W")) }
        if settings.grain > 0.01 { parts.append(L("颗粒 \(Fmt.percent(settings.grain))", "Grain \(Fmt.percent(settings.grain))")) }
        if settings.halation > 0.01 { parts.append(L("光晕 \(Fmt.percent(settings.halation))", "Halation \(Fmt.percent(settings.halation))")) }
        return parts.joined(separator: " · ")
    }
}
