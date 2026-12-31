import SwiftUI

/// Displays the bundled licence texts: GPLv3 (application code), the
/// spektrafilm LUT licence (CC BY-SA 4.0) and third-party notices.
struct LicensesScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection = 0

    private struct Document: Identifiable {
        let id: Int
        let title: String
        let resource: String
        let fileExtension: String
    }

    private var documents: [Document] {
        [
            Document(id: 0, title: "GPLv3", resource: "LICENSE", fileExtension: "txt"),
            Document(id: 1, title: L("胶片 LUT 许可", "Film LUT licence"), resource: "SPEKTRAFILM_LICENSE", fileExtension: "txt"),
            Document(id: 2, title: L("LibRaw (LGPL 2.1)", "LibRaw (LGPL 2.1)"), resource: "LIBRAW_LICENSE", fileExtension: "txt"),
            Document(id: 3, title: L("第三方声明", "Third-party notices"), resource: "ThirdPartyNotices", fileExtension: "txt"),
        ]
    }

    private var currentText: String {
        guard let doc = documents.first(where: { $0.id == selection }),
              let url = Bundle.main.url(forResource: doc.resource, withExtension: doc.fileExtension),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return L("未找到许可文本文件。", "The licence text file is missing.")
        }
        return text
    }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    ScreenTitle(
                        title: L("开源许可与致谢", "Licences & credits"),
                        subtitle: L("LumaFilm 以 GPLv3 开源；胶片数据以 CC BY-SA 4.0 发布", "LumaFilm is GPLv3; film data is CC BY-SA 4.0")
                    )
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(documents) { doc in
                            PillButton(title: doc.title, isSelected: selection == doc.id, compact: true) {
                                selection = doc.id
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                ScrollView {
                    Text(currentText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .cardBackground(cornerRadius: 16, fill: Palette.surface)
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
    }
}
