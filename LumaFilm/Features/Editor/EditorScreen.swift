import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Tab entry point: binds the app's `EditorModel` to a local workspace that
/// observes every published change of the editor.
struct EditorScreen: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        EditorWorkspace(editor: app.editor, library: app.library, presets: app.presets)
    }
}

struct EditorWorkspace: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LUTLibrary
    @ObservedObject var presets: PresetStore

    @State private var tool: EditorTool = .look
    @State private var pickerItem: PhotosPickerItem?
    @State private var showImageImporter = false
    @State private var showExport = false
    @State private var showingOriginal = false
    @State private var toastText: String?

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { editor.errorMessage != nil },
            set: { if !$0 { editor.errorMessage = nil } }
        )
    }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if editor.hasPhoto {
                    canvas
                    toolTabs
                    panel
                } else {
                    emptyState
                }
            }
        }
        .overlay(alignment: .top) {
            if let toastText {
                ToastView(text: toastText)
                    .padding(.top, 64)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .alert(L("提示", "Notice"), isPresented: errorBinding) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(editor.errorMessage ?? "")
        }
        .sheet(isPresented: $showExport) {
            ExportSheet(editor: editor, library: library)
        }
        .fileImporter(isPresented: $showImageImporter, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url):
                editor.load(url: url)
            case .failure:
                break
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    editor.load(data: data)
                } else {
                    editor.errorMessage = L("无法载入所选照片。", "The selected photo could not be loaded.")
                }
                pickerItem = nil
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Palette.raised))
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("从相册选择照片", "Pick from library")))

            VStack(alignment: .leading, spacing: 1) {
                Text(L("暗房", "Darkroom"))
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .foregroundStyle(Palette.textPrimary)
                Text(editor.hasPhoto
                     ? "\(Int(editor.photoPixelSize.width)) × \(Int(editor.photoPixelSize.height))"
                     : L("导入一张照片开始创作", "Import a photo to start"))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.textTertiary)
            }

            Spacer(minLength: 4)

            IconButton(
                systemName: "arrow.uturn.backward",
                size: 15,
                disabled: !editor.canUndo,
                accessibilityLabel: L("撤销", "Undo")
            ) {
                editor.undo()
            }

            IconButton(
                systemName: "arrow.uturn.forward",
                size: 15,
                disabled: !editor.canRedo,
                accessibilityLabel: L("重做", "Redo")
            ) {
                editor.redo()
            }

            IconButton(
                systemName: "square.and.arrow.up",
                size: 16,
                active: editor.hasPhoto && !editor.settings.isNeutral,
                disabled: !editor.hasPhoto,
                accessibilityLabel: L("导出成片", "Export")
            ) {
                showExport = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    // MARK: - Canvas

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Palette.canvas)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                )

            if let image = showingOriginal ? editor.originalPreview : editor.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(10)
            } else {
                ProgressView()
                    .tint(Palette.amber)
            }

            if editor.isLoadingPhoto && editor.previewImage == nil {
                VStack(spacing: 8) {
                    ProgressView().tint(Palette.amber)
                    Text(L("正在冲洗底片…", "Developing…"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.textSecondary)
                }
            }

            VStack {
                Spacer()
                HStack {
                    if !editor.settings.isNeutral && !showingOriginal {
                        Text(L("已调整", "Edited"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Palette.amber))
                    }
                    Spacer()
                    compareButton
                }
            }
            .padding(14)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compareButton: some View {
        Text(showingOriginal ? L("原片", "Original") : L("按住看原片", "Hold to compare"))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(showingOriginal ? Palette.onAccent : Palette.finderText)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(showingOriginal ? Palette.amber : Palette.finderFill))
            .overlay(Capsule().strokeBorder(showingOriginal ? Color.clear : Color.white.opacity(0.16), lineWidth: 1))
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: 0.1, maximumDistance: 40, pressing: { pressing in
                guard editor.hasPhoto else { return }
                showingOriginal = pressing
            }, perform: {})
            .accessibilityLabel(Text(L("按住查看原片", "Hold to see the original")))
    }

    // MARK: - Tool tabs

    private var toolTabs: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(EditorTool.allCases) { item in
                        Button {
                            tool = item
                            Haptics.selection()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(tool == item ? Palette.onAccent : Palette.textSecondary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(tool == item ? Palette.amber : Palette.raised))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            IconButton(
                systemName: "arrow.counterclockwise",
                size: 13,
                disabled: editor.settings.isNeutral,
                accessibilityLabel: L("重置全部调整", "Reset all edits")
            ) {
                editor.resetAll()
                flashToast(L("已重置全部调整", "All edits reset"))
            }
            .padding(.trailing, 14)
        }
        .padding(.top, 8)
    }

    // MARK: - Panel

    private var panel: some View {
        Group {
            switch tool {
            case .presets:
                PresetsPanel(editor: editor, library: library, presets: presets, onToast: { flashToast($0) })
            case .look:
                LookPanel(editor: editor, library: library)
            case .light:
                LightPanel(editor: editor)
            case .color:
                ColorPanel(editor: editor)
            case .texture:
                TexturePanel(editor: editor)
            case .crop:
                CropPanel(editor: editor)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(height: 238, alignment: .top)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.raised, Palette.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 136, height: 136)
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Palette.hairline, lineWidth: 1)
                    )
                LookSwatch(
                    colors: [Color(hex: "D9A05B"), Color(hex: "8C5A3C"), Color(hex: "2E4A52"), Color(hex: "12161C")],
                    cornerRadius: 16
                )
                .frame(width: 82, height: 102)
                .rotationEffect(.degrees(-8))
                .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
            }
            VStack(spacing: 6) {
                Text(L("把照片带进暗房", "Bring a photo into the darkroom"))
                    .font(.system(size: 21, weight: .bold, design: .serif))
                    .foregroundStyle(Palette.textPrimary)
                Text(L("选择一张照片，套用 spektrafilm 光谱胶片 LUT，再细调光效、颗粒与光晕。",
                       "Pick a photo, apply a spektrafilm spectral film LUT, then fine-tune light, grain and halation."))
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 34)
            }
            VStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Label(L("从相册选择", "Choose from library"), systemImage: "photo.on.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.onAccent)
                        .frame(width: 240, height: 48)
                        .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)

                Button {
                    showImageImporter = true
                } label: {
                    Label(L("从文件导入", "Import from Files"), systemImage: "folder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(width: 240, height: 46)
                        .background(Capsule().fill(Palette.raised))
                        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Toast

    private func flashToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toastText = text
        }
        let shown = text
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toastText == shown {
                withAnimation(.easeInOut(duration: 0.25)) {
                    toastText = nil
                }
            }
        }
    }
}
