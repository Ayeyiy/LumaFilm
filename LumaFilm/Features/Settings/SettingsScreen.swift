import Photos
import SwiftUI
import UIKit

struct SettingsScreen: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("capture.preferProRAW") private var preferProRAW = true
    @AppStorage("capture.outputFormat") private var outputFormatRaw = ExportFormat.jpeg.rawValue
    @AppStorage("capture.keepOriginal") private var keepOriginal = true
    @AppStorage("camera.showGrid") private var showGrid = true
    @AppStorage(RawDecoderMode.storageKey) private var rawDecoderRaw = RawDecoderMode.auto.rawValue
    @AppStorage(ColorSpaceMode.storageKey) private var colorSpaceRaw = ColorSpaceMode.auto.rawValue
    @AppStorage(LUTRenderer.userDefaultsKey) private var gpuPreviewLUT = true

    @State private var showLicenses = false
    @State private var toastText: String?
    @State private var photoAccess: PHAuthorizationStatus = PhotoExporter.authorizationStatus()

    private var manifest: LUTManifest? { app.library.manifest }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ScreenTitle(
                        title: L("设置", "Settings"),
                        subtitle: L("全部功能在本机离线运行", "Everything runs on-device, offline")
                    )

                    appearanceSection
                    shootingSection
                    developSection
                    cameraSection
                    photoAccessSection
                    aboutSection
                    privacySection
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .overlay(alignment: .top) {
            if let toastText {
                ToastView(text: toastText)
                    .padding(.top, 16)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showLicenses) {
            LicensesScreen()
        }
        .onAppear {
            photoAccess = PhotoExporter.authorizationStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back from system Settings: reflect the level the user picked.
            if phase == .active {
                photoAccess = PhotoExporter.authorizationStatus()
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("外观", "Appearance"))
            VStack(alignment: .leading, spacing: 10) {
                Text(L("界面主题", "Theme"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                Text(L("「暗房」是原来的深色暖灰配琥珀；「米白」取自 LumaFilm 标志的米白底 + 陶土橙 / 雾蓝，整体切换为浅色界面。",
                       "Darkroom is the original warm near-black with amber. Cream comes from the LumaFilm logo — off-white paper with terracotta and dusty blue — and switches the whole UI to a light style."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(AppTheme.allCases) { theme in
                        themeCard(theme)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 18)
        }
    }

    private func themeCard(_ theme: AppTheme) -> some View {
        let selected = app.theme == theme
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                app.theme = theme
            }
            Haptics.selection()
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 4) {
                    ForEach(Array(theme.previewHexes.enumerated()), id: \.offset) { entry in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(hex: entry.element))
                            .frame(height: 14)
                    }
                }
                HStack(spacing: 6) {
                    Text(theme.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? Palette.onAccent : Palette.textPrimary)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                    }
                }
                Text(theme.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? Palette.onAccent.opacity(0.9) : Palette.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Palette.amber : Palette.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.clear : Palette.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(theme.title) — \(theme.subtitle)"))
    }

    // MARK: - Sections

    private var selectedOutputFormat: ExportFormat {
        ExportFormat(rawValue: outputFormatRaw) ?? .jpeg
    }

    private var shootingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("拍摄与保存", "Capture & saving"))
            VStack(spacing: 0) {
                toggleRow(
                    title: L("优先拍摄 ProRAW（默认）", "Prefer Apple ProRAW (default)"),
                    subtitle: L("支持的机型与镜头（iPhone 12 Pro 及后续 Pro 机型的主摄）会直接拍无损的 Apple ProRAW DNG；超广角、长焦、前置或非 Pro 机型自动回退到标准拍摄。",
                                "Supported lenses (main camera on iPhone 12 Pro and later Pro models) shoot a lossless Apple ProRAW DNG. Ultra-wide, telephoto, front camera and non-Pro models fall back to standard capture."),
                    isOn: $preferProRAW
                )
                rowDivider
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("成片格式（默认 JPEG 无损画质）", "Film-render format (JPEG max quality by default)"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                    Text(L("ProRAW 经胶片管线冲洗后写入相册的格式。JPEG 以 quality 1.0 编码；需要严格无损请选择 PNG；原始文件是否另存由下方开关决定。",
                           "Format of the film-rendered photo saved to Photos. JPEG is encoded at quality 1.0; pick PNG for strictly lossless output. Whether the untouched original is saved too is controlled below."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(ExportFormat.allCases) { item in
                            PillButton(title: item.label, isSelected: selectedOutputFormat == item, compact: true) {
                                outputFormatRaw = item.rawValue
                                Haptics.selection()
                            }
                        }
                    }
                    Text(selectedOutputFormat.qualityNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.amber.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                rowDivider
                toggleRow(
                    title: L("同时保存原始文件（默认）", "Also save the untouched original (default)"),
                    subtitle: L("ProRAW 拍摄时把未经处理的原始 DNG（无损）连同胶片成片一起存入相册；标准拍摄时保留相机直出的 HEIC / JPEG。方便日后重新调色或换胶片重冲洗。",
                                "With ProRAW the untouched lossless DNG is saved alongside the film render; with standard capture the camera's own HEIC / JPEG is kept. Lets you re-edit or re-develop with another film later."),
                    isOn: $keepOriginal
                )
                rowDivider
                toggleRow(
                    title: L("取景构图网格", "Viewfinder grid"),
                    subtitle: L("在取景框中显示三分线。", "Shows rule-of-thirds lines in the viewfinder."),
                    isOn: $showGrid
                )
            }
            .cardBackground(cornerRadius: 18)
        }
    }

    // MARK: - Decoding & colour

    private var selectedRawDecoder: RawDecoderMode {
        RawDecoderMode(rawValue: rawDecoderRaw) ?? .auto
    }

    private var selectedColorSpace: ColorSpaceMode {
        ColorSpaceMode(rawValue: colorSpaceRaw) ?? .auto
    }

    private var developSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("解码与色彩", "Decoding & colour"))
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("RAW 解码器", "RAW decoder"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                    Text(L("用于 RAW / DNG（含 Apple ProRAW DNG 与暗房导入的 RAW）。非 RAW 格式（HEIC / JPEG / PNG / TIFF）始终由系统 ImageIO 解码。",
                           "Used for RAW / DNG files (including Apple ProRAW DNG and RAW photos imported into the darkroom). Non-RAW formats (HEIC / JPEG / PNG / TIFF) always decode via ImageIO."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(RawDecoderMode.allCases) { mode in
                            PillButton(title: mode.label, isSelected: selectedRawDecoder == mode, compact: true) {
                                rawDecoderRaw = mode.rawValue
                                Haptics.selection()
                            }
                        }
                    }
                    Text(selectedRawDecoder.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.amber.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)

                rowDivider

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("色彩空间", "Colour space"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                    Text(L("决定成片与导出文件嵌入并编码的色彩空间（取景与胶片查表固定在 sRGB 工作域，保证色彩稳定一致）。",
                           "Sets the colour space renders and exports are encoded and tagged in (the viewfinder and film LUT lookups stay in a fixed sRGB working space for consistent colour)."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(ColorSpaceMode.allCases) { mode in
                            PillButton(title: mode.label, isSelected: selectedColorSpace == mode, compact: true) {
                                colorSpaceRaw = mode.rawValue
                                Haptics.selection()
                            }
                        }
                    }
                    Text(selectedColorSpace.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.amber.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("当前生效：\(ColorSpaceResolver.current.label)（屏幕\(ColorSpaceResolver.deviceSupportsWideGamut ? "支持" : "不支持")广色域 P3）",
                           "Active now: \(ColorSpaceResolver.current.label) (display \(ColorSpaceResolver.deviceSupportsWideGamut ? "supports" : "does not support") wide-gamut P3)"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("预览 LUT：\(gpuPreviewLUT ? "Metal 3D 纹理" : "CPU 三线性")（\(LUTRenderer.shared.statusText)）；成片导出：CPU 参考路径",
                           "Preview LUT: \(gpuPreviewLUT ? "Metal 3D texture" : "CPU trilinear") (\(LUTRenderer.shared.statusText)); exports: CPU reference path"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("LUT 加载：\(LUTLibrary.shared.lastCubeLoadDiagnostic.isEmpty ? "—" : LUTLibrary.shared.lastCubeLoadDiagnostic)",
                           "LUT load: \(LUTLibrary.shared.lastCubeLoadDiagnostic.isEmpty ? "—" : LUTLibrary.shared.lastCubeLoadDiagnostic)"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("管线自检（灰阶 64/128/192 → 原片 / Portra 400）：\(RenderService.pipelineSelfTestSummary)",
                           "Pipeline self-test (grey 64/128/192 → plain / Portra 400): \(RenderService.pipelineSelfTestSummary)"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                rowDivider
                toggleRow(
                    title: L("预览 LUT 使用 Metal 3D 纹理（GPU）", "Metal 3D-texture LUT for the viewfinder (GPU)"),
                    subtitle: L("开启后取景预览的胶片查表在 GPU 上完成，不再每帧读回 CPU（更流畅、更省电）；首次使用会与 CPU 参考结果做像素比对，不一致自动回退 CPU。成片导出始终走 CPU 参考路径。关闭则强制 CPU。",
                                "Applies the film lookup to the live viewfinder on the GPU instead of a per-frame CPU readback (smoother, less power). On first use the GPU output is pixel-compared against the CPU reference and falls back to CPU on mismatch. Exports always use the CPU reference path. Turn off to force CPU."),
                    isOn: $gpuPreviewLUT
                )
            }
            .cardBackground(cornerRadius: 18)
        }
    }

    private var cameraSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("取景器", "Viewfinder"))
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("当前胶片", "Active look"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                        Text("\(app.library.title(for: app.cameraSettings.primaryLookID)) · \(L("强度", "strength")) \(Fmt.percent(app.cameraSettings.primaryIntensity))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Button {
                        app.cameraSettings = .cameraDefault
                        flashToast(L("已恢复默认取景配方", "Viewfinder look reset"))
                    } label: {
                        Text(L("恢复默认", "Reset"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.amber)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Palette.raised))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                rowDivider

                infoRow(L("我的 LUT", "My LUTs"), L("\(app.library.imported.count) 枚", "\(app.library.imported.count)"))
                rowDivider
                infoRow(L("已存配方", "Formulas"), L("\(app.presets.presets.count) 个", "\(app.presets.presets.count)"))
                rowDivider
                infoRow(L("内置胶片", "Built-in looks"), L("\(app.library.looks.count) 枚", "\(app.library.looks.count)"))
                rowDivider
                infoRow(L("取景帧原始均值", "Raw viewfinder frame mean"), previewFrameMeanText)
            }
            .cardBackground(cornerRadius: 18)
        }
    }

    /// Diagnostic: sampled raw RGB mean of the latest camera frame (0…255),
    /// before any look is applied. A normal display-encoded feed reads around
    /// 90–140 here; a linear-light feed reads much lower.
    private var previewFrameMeanText: String {
        guard let mean = app.camera.previewStore.lastFrameMeanRGB() else { return "—" }
        return "R \(mean.r) · G \(mean.g) · B \(mean.b)"
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("关于", "About"))
            VStack(spacing: 0) {
                infoRow(L("版本", "Version"), versionText)
                rowDivider
                infoRow(L("胶片模型", "Film model"), "spektrafilm \(shortCommit(manifest?.spektrafilmCommit))", link: URL(string: manifest?.spektrafilmProject ?? "https://github.com/andreavolpato/spektrafilm"))
                rowDivider
                infoRow(L("工作流参考", "Workflow reference"), "runzeni/SpektraCam", link: URL(string: "https://github.com/runzeni/SpektraCam"))
                rowDivider
                infoRow(L("LUT 烘焙", "LUT bake"), manifest.map { "\($0.looks.count) × \($0.resolution)³ sRGB · \(shortDate($0.bakedAt))" } ?? "—")
                rowDivider
                Button {
                    showLicenses = true
                } label: {
                    HStack {
                        Text(L("开源许可与致谢", "Licences & credits"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Palette.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .cardBackground(cornerRadius: 18)
        }
    }

    private var photoAccessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("权限", "Permissions"))
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("照片图库访问", "Photo library access"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                    Text(photoAccessDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if photoAccess == .authorized {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L("完全访问", "Full access"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Palette.amber)
                } else {
                    Button(action: handlePhotoAccess) {
                        Text(photoAccessButtonTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.amber)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .cardBackground(cornerRadius: 18)
        }
    }

    private var photoAccessDetail: String {
        switch photoAccess {
        case .authorized:
            return L("已开启完全访问：可读取相册照片，并把胶片成片与原始文件保存回相册。",
                     "Full access enabled: LumaFilm can read library photos and save film renders and originals back to Photos.")
        case .limited:
            return L("当前为受限访问：只能读取你选定的照片，仍可保存成片。可在系统设置中改为「完全访问」。",
                     "Limited access: only the photos you selected can be read; saving still works. Switch to Full Access in Settings.")
        case .denied, .restricted:
            return L("未授权：请点右侧按钮，在系统设置 → 隐私与安全性 → 照片中允许 LumaFilm 访问。",
                     "Not allowed: open Settings, then Privacy & Security > Photos, and allow LumaFilm access.")
        case .notDetermined:
            return L("尚未选择：开启后可在暗房读取相册照片编辑，并把成片与原始文件保存回相册。",
                     "Not chosen yet: enable full access to read library photos for editing and save renders and originals back to Photos.")
        @unknown default:
            return ""
        }
    }

    private var photoAccessButtonTitle: String {
        photoAccess == .notDetermined ? L("开启完全访问", "Enable full access") : L("打开系统设置", "Open Settings")
    }

    private func handlePhotoAccess() {
        switch photoAccess {
        case .notDetermined:
            Task {
                let status = await PhotoExporter.requestAccess()
                await MainActor.run {
                    photoAccess = status
                    switch status {
                    case .authorized:
                        flashToast(L("已开启照片图库完全访问", "Full photo library access enabled"))
                    case .limited:
                        flashToast(L("已开启受限访问，可在系统设置中改为完全访问", "Limited access enabled; switch to Full Access in Settings"))
                    default:
                        flashToast(L("未获得照片访问权限", "Photo access was not granted"))
                    }
                }
            }
        default:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("隐私", "Privacy"))
            VStack(alignment: .leading, spacing: 8) {
                privacyLine("iphone.and.arrow.forward", L("不联网、不统计、不追踪，应用内没有任何网络请求代码。", "No networking, analytics or tracking code is included."))
                privacyLine("internaldrive", L("导入的 LUT、保存的配方与取景设置都只保存在本机。", "Imported LUTs, saved formulas and viewfinder settings stay on this device."))
                privacyLine("photo", L("成片只在你按下快门或点击导出时写入相册，且不附带位置信息；相册中的照片只会在你主动选取时于本机读取，绝不上传。", "Photos are written to the library only when you shoot or export, without location metadata. Library photos are read on-device only when you pick them, and are never uploaded."))
                privacyLine("camera", L("相机权限仅用于实时取景与拍摄，画面不会离开设备。", "Camera access is used only for the live viewfinder and capture; frames never leave the device."))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 18)
        }
    }

    private var footer: some View {
        Text(L("LumaFilm 以 GPLv3 许可开源；内置胶片 LUT 由 spektrafilm 生成，以 CC BY-SA 4.0 许可发布，作者 Andrea Volpato。界面与相机工作流参考了 runzeni/SpektraCam 的开源实践。",
               "LumaFilm is free software under GPLv3. Built-in film LUTs are generated by spektrafilm and licensed CC BY-SA 4.0 by Andrea Volpato. Camera and workflow design reference the open-source SpektraCam project."))
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    // MARK: - Rows

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Palette.textTertiary)
            .padding(.leading, 4)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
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
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func infoRow(_ label: String, _ value: String, link: URL? = nil) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            if let link {
                Link(destination: link) {
                    HStack(spacing: 4) {
                        Text(value)
                            .font(.system(size: 12.5, weight: .medium))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Palette.amber)
                }
            } else {
                Text(value)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }

    private func privacyLine(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.amber)
                .frame(width: 18, alignment: .center)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Helpers

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private func shortCommit(_ commit: String?) -> String {
        guard let commit, !commit.isEmpty, commit != "unknown" else { return "" }
        return "@\(commit.prefix(7))"
    }

    private func shortDate(_ iso: String) -> String {
        String(iso.prefix(10))
    }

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
