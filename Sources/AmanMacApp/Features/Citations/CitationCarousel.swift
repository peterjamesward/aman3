import SwiftUI

struct CitationCarousel: View {
    @Environment(\.navigateToImagePage) private var navigateToImagePage
    @Environment(\.openWindow) private var openWindow
    @Environment(\.researchWorkspaceID) private var researchWorkspaceID
    @AppStorage(ImageDoubleClickBehavior.storageKey)
    private var imageDoubleClickBehavior = ImageDoubleClickBehavior.newWindow.rawValue

    let citations: [OllamaQuestionAnswer.CitedPage]
    let selectedCitationID: String?
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(citations) { citation in
                    Button {
                        onSelect(citation.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(citation.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(citation.page.hierarchy.joined(separator: " › "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(8)
                        .frame(width: 160, alignment: .leading)
                        .background(
                            selectedCitationID == citation.id ? Color.accentColor.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            openPage(citation.page)
                        }
                    )
                    .help("Double-click to open this source image")
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }

    private func openPage(_ page: OCRSearchDocument) {
        switch ImageDoubleClickBehavior(rawValue: imageDoubleClickBehavior) ?? .newWindow {
        case .inPlace:
            navigateToImagePage(page)
        case .newWindow:
            openWindow(
                id: ImageViewerWindow.windowID,
                value: ImageViewerRequest(pageID: page.id, researchID: researchWorkspaceID)
            )
        }
    }
}
