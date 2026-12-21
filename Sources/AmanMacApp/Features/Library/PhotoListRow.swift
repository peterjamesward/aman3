import SwiftUI

struct PhotoListRow: View {
    let page: OCRSearchDocument
    @Environment(\.navigateToBrowsePage) private var navigateToBrowsePage
    @Environment(\.navigateToImagePage) private var navigateToImagePage
    @Environment(\.openWindow) private var openWindow
    @Environment(\.researchWorkspaceID) private var researchWorkspaceID
    @EnvironmentObject private var researchNotesCatalog: ResearchNotesCatalog
    @AppStorage(ImageDoubleClickBehavior.storageKey)
    private var imageDoubleClickBehavior = ImageDoubleClickBehavior.newWindow.rawValue
    var isCited = false
    var previewSearchQuery = ""
    var contentCard: ContentCard?
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName
    @State private var isCitationBadgeHovered = false
    @State private var isPreviewHovered = false
    @State private var isPreviewPresented = false
    @State private var previewDismissTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let contentCard {
                ContentCardView(card: contentCard) {
                    rowContent
                }
            } else {
                rowContent
            }
        }
        .onTapGesture(count: 2) {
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
        .onDisappear {
            previewDismissTask?.cancel()
        }
    }

    private var rowContent: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                if let contentCard {
                    Text(contentCard.content)
                        .font(.callout)
                        .lineLimit(3)
                } else {
                    Text(hasCurrentSummary ? page.summaryTitle ?? "Untitled item" : "Image \(page.albumPosition + 1)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                if contentCard == nil, hasCurrentSummary {
                    Text(page.summaryText ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else if contentCard == nil {
                    if !page.text.isEmpty {
                        Text(page.text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        Text("No text recognized")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let researchWorkspaceID,
               let noteContent = researchNotesCatalog.noteContent(
                   photoID: page.id,
                   in: researchWorkspaceID
               ) {
                ResearchNoteBadge(noteContent: noteContent)
            }

            if isCited {
                Button {
                    navigateToBrowsePage(page)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.green.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open cited item in Browse")
                .help("Open cited item in Browse")
                .onHover { hovering in
                    isCitationBadgeHovered = hovering
                    if hovering {
                        previewDismissTask?.cancel()
                        isPreviewPresented = true
                    } else {
                        schedulePreviewDismissal()
                    }
                }
                .popover(isPresented: $isPreviewPresented, arrowEdge: .trailing) {
                    PageDetailView(page: page, searchQuery: previewSearchQuery)
                        .frame(width: 520, height: 420)
                        .onHover { hovering in
                            isPreviewHovered = hovering
                            if hovering {
                                previewDismissTask?.cancel()
                            } else {
                                schedulePreviewDismissal()
                            }
                        }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func schedulePreviewDismissal() {
        previewDismissTask?.cancel()
        previewDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, !isCitationBadgeHovered, !isPreviewHovered else { return }
            isPreviewPresented = false
        }
    }

    private var hasCurrentSummary: Bool {
        page.summaryModel == selectedSummaryModel
            && page.summaryPromptVersion == OCRIndexStore.summaryPromptVersion
            && page.summaryTitle != nil
            && page.summaryText != nil
    }
}
