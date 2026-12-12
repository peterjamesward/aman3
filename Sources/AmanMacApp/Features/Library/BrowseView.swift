import SwiftUI

struct BrowseView: View {
    @StateObject private var model = LibraryBrowserModel()

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    paneHeader("Folders and Albums")
                    Divider()
                    if model.isLoading && model.hierarchy.isEmpty {
                        ProgressView("Loading index…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.hierarchy.isEmpty {
                        emptyMessage("No imported photos", detail: "Import a Photos folder to browse its hierarchy.")
                    } else {
                        List(selection: $model.selectedCollectionID) {
                            OutlineGroup(model.hierarchy, children: \.children) { node in
                                Label {
                                    HStack {
                                        Text(node.name)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(node.photoCount.formatted())
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                } icon: {
                                    Image(systemName: node.kind == .folder ? "folder" : "rectangle.stack")
                                }
                                .tag(node.id as String?)
                            }
                        }
                        .listStyle(.sidebar)
                    }
                }
                .frame(maxHeight: .infinity)

                Divider()

                photoList
                    .frame(maxHeight: .infinity)
            }
            .frame(minWidth: 250, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)

            if let photo = model.selectedPhoto {
                PhotoDocumentDetailView(document: photo, searchQuery: "")
                    .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyMessage(
                    model.errorMessage == nil ? "Select a page" : "Could not load the index",
                    detail: model.errorMessage ?? "Choose a folder or album, then select a page to view it."
                )
                .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.selectedCollectionID) { collectionID in
            Task {
                await model.loadPhotos(in: collectionID)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            Task {
                await model.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            Task {
                await model.refresh()
            }
        }
        .task {
            await model.loadHierarchy()
        }
    }

    private var photoList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pages")
                    .font(.headline)
                Spacer()
                Text("\(model.photos.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if model.photos.isEmpty {
                emptyMessage("No photos in this location", detail: "Try a folder or album with imported photos.")
            } else {
                List(model.photos, selection: $model.selectedPhotoID) { photo in
                    PhotoListRow(document: photo)
                        .tag(photo.id as String?)
                }
                .listStyle(.inset)
            }
        }
    }

    private func paneHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func emptyMessage(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PhotoListRow: View {
    let document: OCRSearchDocument
    @AppStorage("ollamaSummarizationModel") private var selectedSummaryModel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if hasCurrentSummary {
                HStack {
                    Text(document.summaryTitle ?? "Untitled page")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    if let pageNumber = document.summaryPageNumber {
                        Text("Page \(pageNumber)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(document.summaryText ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(document.imageName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            } else {
                HStack {
                    Text("Page \(document.albumPosition + 1)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Text(document.imageName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !document.text.isEmpty {
                    Text(document.text)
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
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var hasCurrentSummary: Bool {
        document.summaryModel == selectedSummaryModel
            && document.summaryPromptVersion == OCRIndexStore.summaryPromptVersion
            && document.summaryTitle != nil
            && document.summaryText != nil
    }
}
