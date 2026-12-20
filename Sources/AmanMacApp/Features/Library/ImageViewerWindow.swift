import SwiftUI

@MainActor
private final class ImageViewerWindowModel: ObservableObject {
    @Published private(set) var page: OCRSearchDocument?
    @Published private(set) var errorMessage: String?

    func loadPage(withID pageID: String) async {
        page = nil
        errorMessage = nil

        do {
            let page = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().photo(withIdentifier: pageID)
            }.value
            guard !Task.isCancelled else { return }
            guard let page else {
                errorMessage = "This image is no longer available in the archive."
                return
            }
            self.page = page
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct ImageViewerWindow: View {
    static let windowID = "ImageViewerWindow"

    @Binding var pageID: String?
    var showsWindowTitle = true
    @StateObject private var model = ImageViewerWindowModel()

    @ViewBuilder
    var body: some View {
        if showsWindowTitle {
            viewerContent
                .navigationTitle(toolbarTitle)
        } else {
            viewerContent
        }
    }

    private var viewerContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text(toolbarTitle)
                    .font(.headline.weight(.bold))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            Group {
                if let page = model.page {
                    PageDetailView(
                        page: page,
                        searchQuery: "",
                        showsPageContext: false,
                        showsPreviewTabs: false
                    )
                } else if let errorMessage = model.errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("Could not open image")
                            .font(.headline)
                        Text(errorMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("Loading image…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: pageID) {
            guard let pageID else { return }
            await model.loadPage(withID: pageID)
        }
    }

    private var toolbarTitle: String {
        guard let page = model.page else { return "Image" }
        let folderName = page.hierarchy.last ?? "Unfiled"
        let imageTitle = page.summaryTitle ?? page.imageName
        return "\(folderName) — \(imageTitle)"
    }
}
