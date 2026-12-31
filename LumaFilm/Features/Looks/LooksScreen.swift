import SwiftUI
import UniformTypeIdentifiers

struct LookDetailSelection: Identifiable {
    let id: String
}

/// The catalogue: 13 baked spektrafilm looks plus any `.cube` files the user
/// imported. Cards show a colour strip sampled from each LUT; tapping opens a
/// detail sheet with "use in camera" / "use in darkroom" actions.
struct LooksScreen: View {
    @EnvironmentObject private var app: AppModel

    @State private var category: String = "all"
    @State private var showLUTImporter = false
    @State private var detail: LookDetailSelection?
    @State private var renameTarget: UserLUT?
    @State private var renameDraft: String = ""
    @State private var deleteTarget: UserLUT?
    @State private var toastText: String?

    private var library: LUTLibrary { app.library }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    private var categories: [(id: String, title: String)] {
        [
            ("all", L("全部", "All")),
            ("fav", L("收藏", "Favourites")),
            ("portrait", L("人像", "Portrait")),
            ("everyday", L("日常", "Everyday")),
            ("landscape", L("风光", "Landscape")),
            ("cinema", L("电影", "Cinema")),
            ("user", L("我的 LUT", "My LUTs")),
        ]
    }

    private var visibleIDs: [String] {
        library.filteredIDs(category: category)
    }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    filterChips
                    if let error = library.loadError {
                        errorCard(error)
                    }
                    if visibleIDs.isEmpty && category != "user" {
                        emptyCard(
                            icon: category == "fav" ? "heart" : "square.stack.3d.down.right",
                            title: category == "fav" ? L("还没有收藏的胶片", "No favourites yet") : L("这里还没有胶片", "Nothing here yet"),
                            message: category == "fav"
                                ? L("点卡片右上角的心形，把常用的胶片固定到最前面。", "Tap the heart on a card to pin your go-to looks to the front.")
                                : L("换个分类看看，或导入自己的 .cube LUT。", "Try another category, or import your own .cube LUT.")
                        )
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            if category == "user" {
                                importCard
                            }
                            ForEach(visibleIDs, id: \.self) { id in
                                card(for: id)
                            }
                            if category == "all" {
                                importCard
                            }
                        }
                    }
                    footerNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
        .overlay(alignment: .top) {
            if let toastText {
                ToastView(text: toastText)
                    .padding(.top, 16)
                    .transition(.opacity)
            }
        }
        .sheet(item: $detail) { selection in
            LookDetailSheet(
                lutID: selection.id,
                onDelete: { lut in
                    detail = nil
                    deleteTarget = lut
                }
            )
            .environmentObject(app)
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data]
        ) { result in
            handleImport(result)
        }
        .alert(L("重命名 LUT", "Rename LUT"), isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField(L("LUT 名称", "LUT name"), text: $renameDraft)
            Button(L("保存", "Save")) {
                if let target = renameTarget {
                    library.rename(target, to: renameDraft)
                }
                renameTarget = nil
            }
            Button(L("取消", "Cancel"), role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog(
            L("删除这个 LUT？", "Delete this LUT?"),
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("删除", "Delete"), role: .destructive) {
                if let target = deleteTarget {
                    library.delete(target)
                    flashToast(L("已删除「\(target.name)」", "Deleted “\(target.name)”"))
                }
                deleteTarget = nil
            }
            Button(L("取消", "Cancel"), role: .cancel) { deleteTarget = nil }
        } message: {
            Text(L("对应的 .cube 文件会从 LumaFilm 中移除，已保存的配方不受影响。",
                   "The .cube file is removed from LumaFilm. Saved formulas are not affected."))
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            ScreenTitle(
                title: L("胶片库", "Looks"),
                subtitle: L("\(library.looks.count) 枚 spektrafilm 光谱胶片 · 我的 LUT \(library.imported.count) 枚",
                           "\(library.looks.count) spektrafilm looks · \(library.imported.count) imported LUTs")
            )
            Button {
                showLUTImporter = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text(L("导入", "Import"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(Palette.onAccent)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(Capsule().fill(Palette.amber))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("导入 .cube LUT", "Import .cube LUT")))
        }
        .padding(.top, 4)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.id) { item in
                    PillButton(title: item.title, isSelected: category == item.id, compact: true) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            category = item.id
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Cards

    @ViewBuilder
    private func card(for id: String) -> some View {
        if let look = library.look(for: id) {
            LookCardView(
                title: look.displayTitle,
                subtitle: look.kind == "cinema" ? L("电影负片 · 电影正片", "Cinema negative · print") : L("彩色负片 · 相纸", "Colour negative · paper"),
                tagline: look.tagline,
                swatch: library.swatchColors(for: id),
                badge: look.categoryLabel,
                isFavorite: library.isFavorite(id),
                onTap: { detail = LookDetailSelection(id: id) },
                onFavorite: { toggleFavorite(id) }
            )
        } else if let lut = library.userLUT(for: id) {
            LookCardView(
                title: lut.name,
                subtitle: L("我的 LUT · \(lut.size)³", "My LUT · \(lut.size)³"),
                tagline: L("导入的 .cube 文件，可用于取景与暗房。", "Imported .cube file, ready for camera and darkroom."),
                swatch: library.swatchColors(for: id),
                badge: "CUBE",
                isFavorite: library.isFavorite(id),
                onTap: { detail = LookDetailSelection(id: id) },
                onFavorite: { toggleFavorite(id) },
                onRename: {
                    renameDraft = lut.name
                    renameTarget = lut
                },
                onDelete: { deleteTarget = lut }
            )
        }
    }

    private var importCard: some View {
        Button {
            showLUTImporter = true
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Palette.amber)
                Text(L("导入 .cube LUT", "Import .cube LUT"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                Text(L("3D LUT · 2–65 点", "3D LUT · 2–65 points"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 132)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            )
        }
        .buttonStyle(.plain)
    }

    private func emptyCard(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(Palette.textTertiary)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .cardBackground(cornerRadius: 20)
    }

    private func errorCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Palette.danger)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 14, fill: Palette.raised.opacity(0.6))
    }

    private var footerNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("关于这些胶片", "About these looks"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
            Text(L("内置胶片由 spektrafilm 根据公开的胶片与相纸光谱数据烘焙成 33³ sRGB LUT（负片 → 相纸 → 扫描），每一枚都是中性的光谱渲染结果；颗粒、光晕、褪色等风格化效果由 LumaFilm 在 LUT 之后叠加。",
                   "Built-in looks are baked from spektrafilm's spectral film and paper models into 33³ sRGB LUTs (negative → paper → scan). Each cube is the neutral spectral render; grain, halation and fade are added afterwards by LumaFilm."))
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("LUT 数据由 Andrea Volpato 生成，以 CC BY-SA 4.0 许可发布。", "LUT data generated by Andrea Volpato, licensed CC BY-SA 4.0."))
                .font(.system(size: 11))
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.top, 6)
    }

    // MARK: - Actions

    private func toggleFavorite(_ id: String) {
        library.toggleFavorite(id)
        Haptics.selection()
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let lut = try library.importLUT(from: url)
                flashToast(L("已导入「\(lut.name)」 · \(lut.size)³", "Imported “\(lut.name)” · \(lut.size)³"))
                Haptics.notify(.success)
            } catch {
                flashToast(error.localizedDescription)
                Haptics.notify(.error)
            }
        case .failure:
            break
        }
    }

    private func flashToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toastText = text
        }
        let shown = text
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastText == shown {
                withAnimation(.easeInOut(duration: 0.25)) {
                    toastText = nil
                }
            }
        }
    }
}

// MARK: - Grid card

struct LookCardView: View {
    let title: String
    let subtitle: String
    let tagline: String
    let swatch: [Color]
    let badge: String?
    let isFavorite: Bool
    let onTap: () -> Void
    let onFavorite: () -> Void
    var onRename: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        LookSwatch(colors: swatch, cornerRadius: 14)
                            .frame(height: 104)
                        if let badge {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(Color.white.opacity(0.92))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.42)))
                                .padding(8)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.amber)
                            .lineLimit(1)
                        Text(tagline)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(height: 30, alignment: .topLeading)
                    }
                    .padding(.top, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .cardBackground(cornerRadius: 20, fill: Palette.surface)
        .overlay(alignment: .topTrailing) {
            Button(action: onFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isFavorite ? Palette.amber : Color.white.opacity(0.9))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.black.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityLabel(Text(isFavorite ? L("取消收藏", "Remove favourite") : L("收藏", "Favourite")))
        }
        .contextMenu {
            Button(action: onFavorite) {
                Label(isFavorite ? L("取消收藏", "Remove favourite") : L("收藏", "Favourite"),
                      systemImage: isFavorite ? "heart.slash" : "heart")
            }
            if let onRename {
                Button(action: onRename) {
                    Label(L("重命名", "Rename"), systemImage: "pencil")
                }
            }
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label(L("删除 LUT", "Delete LUT"), systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Detail sheet

struct LookDetailSheet: View {
    let lutID: String
    var onDelete: ((UserLUT) -> Void)? = nil

    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    private var library: LUTLibrary { app.library }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    swatchHeader
                    if let look = library.look(for: lutID) {
                        builtinDetails(look)
                    } else if let lut = library.userLUT(for: lutID) {
                        userDetails(lut)
                    } else {
                        missingView
                    }
                }
                .padding(20)
                .padding(.bottom, 10)
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
    }

    private var swatchHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topTrailing) {
                LookSwatch(colors: library.swatchColors(for: lutID), cornerRadius: 22)
                    .frame(height: 168)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel(Text(L("关闭", "Close")))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(titleText)
                    .font(.system(size: 26, weight: .bold, design: .serif))
                    .foregroundStyle(Palette.textPrimary)
                Text(taglineText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var titleText: String {
        if let look = library.look(for: lutID) { return look.displayTitle }
        if let lut = library.userLUT(for: lutID) { return lut.name }
        return lutID
    }

    private var taglineText: String {
        if let look = library.look(for: lutID) { return look.tagline }
        return L("导入的 3D LUT，可直接用于相机取景、照片编辑与配方。", "An imported 3D LUT for the viewfinder, the darkroom and formulas.")
    }

    // MARK: Built-in

    @ViewBuilder
    private func builtinDetails(_ look: FilmLook) -> some View {
        VStack(spacing: 0) {
            infoRow(L("胶片", "Film"), look.filmDisplay)
            divider
            infoRow(L("相纸 / 输出", "Paper / output"), look.printDisplay ?? L("直接扫描", "Direct scan"))
            infoRow(L("类型", "Process"), look.kindLabel)
            divider
            infoRow(L("LUT 规格", "LUT format"), "\(look.resolution)³ · sRGB → sRGB")
            divider
            infoRow(L("烘焙曝光", "Baked exposure"), bakeExposureText(look))
            divider
            infoRow(L("数据来源", "Source"), "spektrafilm · Andrea Volpato · CC BY-SA 4.0")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .cardBackground(cornerRadius: 18)

        Text(L("这枚 LUT 是 spektrafilm 按胶片的感光特性、染料密度曲线与相纸响应计算出的中性渲染，不含额外风格化调色。建议再叠加颗粒、光晕或轻微褪色来还原完整胶片观感。",
               "This cube is spektrafilm's neutral render from the film's spectral sensitivity, dye curves and paper response — no stylistic grade baked in. Add grain, halation or a touch of fade for the full film feel."))
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

        actionButtons(id: look.id)
        favoriteButton
    }

    private func bakeExposureText(_ look: FilmLook) -> String {
        guard let stops = look.bake?.stopsAboveMidgray else {
            return L("原生曝光（白点 +2.47 档）", "Native exposure (white at +2.47 stops)")
        }
        if abs(stops - 2.47) < 0.05 {
            return L("原生曝光（白点 +2.47 档）", "Native exposure (white at +2.47 stops)")
        }
        return String(format: L("白点 +%.2f 档", "White at +%.2f stops"), stops)
    }

    // MARK: User LUT

    @ViewBuilder
    private func userDetails(_ lut: UserLUT) -> some View {
        VStack(spacing: 0) {
            infoRow(L("类型", "Type"), L("导入的 3D LUT", "Imported 3D LUT"))
            divider
            infoRow(L("LUT 规格", "LUT format"), "\(lut.size)³ · sRGB → sRGB")
            divider
            infoRow(L("来源文件", "Source file"), lut.sourceName ?? "\(lut.filename)")
            divider
            infoRow(L("导入时间", "Imported"), formatDate(lut.createdAt))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .cardBackground(cornerRadius: 18)

        Text(L("LUT 按 sRGB 编码值应用，支持 2–65 点的 3D .cube 文件。带自定义 DOMAIN_MIN / DOMAIN_MAX 的 LUT 会自动重采样到标准范围。",
               "LUTs are applied to sRGB-encoded values. 3D .cube files with 2–65 points are supported; custom DOMAIN_MIN / DOMAIN_MAX ranges are resampled automatically."))
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

        actionButtons(id: lut.lutID)

        HStack(spacing: 10) {
            favoriteButton
            Button {
                dismiss()
                onDelete?(lut)
            } label: {
                Label(L("删除", "Delete"), systemImage: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(Palette.raised))
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private var missingView: some View {
        Text(L("这枚 LUT 的文件已不在设备上，可能已被删除。", "This LUT file is no longer on the device and may have been deleted."))
            .font(.system(size: 13))
            .foregroundStyle(Palette.textSecondary)
    }

    // MARK: Shared actions

    private func actionButtons(id: String) -> some View {
        VStack(spacing: 10) {
            Button {
                app.chooseLookForCamera(id)
                app.tab = .camera
                Haptics.selection()
                dismiss()
            } label: {
                Label(L("用于相机取景", "Use in viewfinder"), systemImage: "camera.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(Palette.amber))
            }
            .buttonStyle(.plain)

            Button {
                app.applyLookToEditor(id)
                Haptics.selection()
                dismiss()
            } label: {
                Label(L("用于暗房当前照片", "Apply to darkroom photo"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(Palette.raised))
                    .overlay(Capsule().strokeBorder(Palette.hairlineStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private var favoriteButton: some View {
        Button {
            library.toggleFavorite(lutID)
            Haptics.selection()
        } label: {
            Label(
                library.isFavorite(lutID) ? L("已收藏", "Favourited") : L("收藏到最前", "Add to favourites"),
                systemImage: library.isFavorite(lutID) ? "heart.fill" : "heart"
            )
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(library.isFavorite(lutID) ? Palette.amber : Palette.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Capsule().fill(Palette.raised))
            .overlay(Capsule().strokeBorder(library.isFavorite(lutID) ? Palette.amber.opacity(0.6) : Palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Bits

    private var divider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
