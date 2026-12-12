import SwiftUI

struct BrowseView: View {
    private enum HierarchyLayout: Equatable {
        case tree
        case columns
    }

    private var hasSearchQuery: Bool {
        !model.activeSearchQuery.isEmpty
    }

    @StateObject private var model = LibraryBrowserModel()
    @State private var hierarchyLayout = HierarchyLayout.tree
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    paneHeader("Folders and Albums", showsHierarchyLayoutToggle: true)
                    Divider()
                    if model.isLoading && model.hierarchy.isEmpty {
                        ProgressView("Loading index…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let searchErrorMessage = model.searchErrorMessage {
                        emptyMessage("Search failed", detail: searchErrorMessage)
                    } else if model.displayedHierarchy.isEmpty && !hasSearchQuery {
                        emptyMessage("No imported photos", detail: "Import a Photos folder to browse its hierarchy.")
                    } else if model.displayedHierarchy.isEmpty {
                        emptyMessage("No matching pages", detail: "Try a different search term.")
                    } else if hierarchyLayout == .columns {
                        hierarchyColumnView
                    } else {
                        List(selection: $model.selectedCollectionID) {
                            OutlineGroup(model.displayedHierarchy, children: \.children) { node in
                                hierarchyNodeLabel(node)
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
            .frame(minWidth: 420, idealWidth: 700, maxWidth: .infinity, maxHeight: .infinity)

            if let photo = model.selectedPhoto {
                PhotoDocumentDetailView(document: photo, searchQuery: model.activeSearchQuery)
                    .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyMessage(
                    model.errorMessage == nil && model.searchErrorMessage == nil
                        ? "Select a page"
                        : "Could not load the index",
                    detail: model.errorMessage ?? model.searchErrorMessage
                        ?? "Choose a folder or album, then select a page to view it."
                )
                .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.selectedCollectionID) { collectionID in
            Task {
                await model.loadPhotos(in: collectionID)
            }
        }
        .onChange(of: model.selectedDocumentID) { documentID in
            model.selectDocument(documentID)
        }
        .onChange(of: searchQuery) { query in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchPages("")
            }
        }
        .onChange(of: searchRequestID) { _ in
            model.searchPages(searchQuery)
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            Task {
                await model.refresh()
                if !model.activeSearchQuery.isEmpty {
                    model.searchPages(model.activeSearchQuery)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            Task {
                await model.refresh()
                if !model.activeSearchQuery.isEmpty {
                    model.searchPages(model.activeSearchQuery)
                }
            }
        }
        .task {
            await model.loadHierarchy()
        }
    }

    private var photoList: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Text("Documents")
                        .font(.headline)
                    Spacer()
                    Text("\(model.documents.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                if model.documents.isEmpty {
                    if let searchErrorMessage = model.searchErrorMessage {
                        emptyMessage("Search failed", detail: searchErrorMessage)
                    } else {
                        emptyMessage(
                            !hasSearchQuery ? "No documents identified" : "No matching documents",
                            detail: !hasSearchQuery
                                ? "Documents appear after page summaries are complete."
                                : "Try a different search term."
                        )
                    }
                } else {
                    List(selection: $model.selectedDocumentID) {
                        ForEach(model.documents) { document in
                            DocumentListRow(document: document)
                                .tag(document.id as String?)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 0) {
                HStack {
                    Text("Pages")
                        .font(.headline)
                    Spacer()
                    Text("\(model.selectedDocumentPages.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                if model.selectedDocumentPages.isEmpty {
                    if let searchErrorMessage = model.searchErrorMessage {
                        emptyMessage("Search failed", detail: searchErrorMessage)
                    } else {
                        emptyMessage(
                            !hasSearchQuery
                                ? model.documents.isEmpty ? "No documents identified" : "Select a document"
                                : "No matching pages",
                            detail: !hasSearchQuery
                                ? model.documents.isEmpty
                                    ? "Documents appear after page summaries are complete."
                                    : "The selected document has no pages."
                                : "Try a different search term."
                        )
                    }
                } else {
                    List(selection: $model.selectedPhotoID) {
                        ForEach(model.selectedDocumentPages) { photo in
                            PhotoListRow(document: photo)
                                .tag(photo.id as String?)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func paneHeader(_ title: String, showsHierarchyLayoutToggle: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            if showsHierarchyLayoutToggle {
                hierarchyLayoutButton(
                    .tree,
                    symbol: "list.bullet.indent",
                    label: "Tree view"
                )
                hierarchyLayoutButton(
                    .columns,
                    symbol: "rectangle.split.3x1",
                    label: "Column view"
                )
            }
            if model.isLoading || model.isSearching {
                ProgressView()
                    .controlSize(.small)
            }
        }

        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var hierarchyColumnView: some View {
        let columns = model.hierarchyColumns
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { column, nodes in
                    List {
                        ForEach(nodes) { node in
                            Button {
                                model.selectedCollectionID = node.id
                            } label: {
                                hierarchyNodeLabel(node)
                                    .padding(.vertical, 3)
                                    .padding(.horizontal, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background {
                                        if model.isOnSelectedHierarchyPath(node.id) {
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(Color.accentColor.opacity(0.16))
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                        }
                    }
                    .listStyle(.sidebar)
                    .frame(width: 230)
                    .frame(maxHeight: .infinity)

                    if column < columns.count - 1 {
                        Divider()
                    }
                }
            }
        }
    }

    private func hierarchyLayoutButton(
        _ layout: HierarchyLayout,
        symbol: String,
        label: String
    ) -> some View {
        Button {
            hierarchyLayout = layout
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(hierarchyLayout == layout ? Color.accentColor : Color.secondary)
                .padding(5)
                .background {
                    if hierarchyLayout == layout {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(0.12))
                    }
                }
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func hierarchyNodeLabel(_ node: BrowseNode) -> some View {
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

private struct DocumentListRow: View {
    let document: OCRDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(document.title ?? "Untitled document")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(document.summary ?? "Summary pending")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct PhotoListRow: View {
    let document: OCRSearchDocument
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if hasCurrentSummary {
                Text("Page \(document.summaryPageNumber ?? String(document.albumPosition + 1))")
                    .font(.subheadline.weight(.semibold))
                Text(document.summaryText ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Text("Page \(document.albumPosition + 1)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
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
