import SwiftUI

private struct BrowseAlbum: Identifiable {
    let id: String
    let name: String
    let pageCount: Int
}

struct BrowseView: View {
    @StateObject private var model = LibraryBrowserModel()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @Binding var cardToOpen: ContentCardRoute?
    @State private var albumPrefixFilter = ""
    @State private var lastOpenedCardRouteID: UUID?
    @AppStorage("browsePagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("browsePagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName

    var body: some View {
        HSplitView {
            albumList
                .frame(minWidth: 180, idealWidth: 240, maxWidth: .infinity, maxHeight: .infinity)

            pageList
                .frame(minWidth: 200, idealWidth: 280, maxWidth: .infinity, maxHeight: .infinity)

            previewPane
                .frame(minWidth: 300, idealWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.selectedCollectionID) { albumID in
            Task {
                await model.loadPhotos(in: albumID, model: selectedSummaryModel)
            }
        }

        .onChange(of: searchQuery) { query in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchPages("", matching: searchTermMode)
            }
        }
        .onChange(of: searchRequestID) { _ in
            model.searchPages(searchQuery, matching: searchTermMode)
        }
        .onChange(of: searchTermMode) { termMode in
            if !model.activeSearchQuery.isEmpty {
                model.searchPages(model.activeSearchQuery, matching: termMode)
            }
        }
        .onChange(of: selectedSummaryModel) { _ in
            refreshLibrary()
        }
        .onChange(of: model.selectedPhotoID) { _ in
            updateOpenContentCard(.browse, model.selectedPhoto.map(ContentCard.browse))
        }
        .onChange(of: cardToOpen?.id) { _ in restoreCardRoute() }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            refreshLibrary()
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            refreshLibrary()
        }
        .onAppear {
            if let page = model.selectedPhoto {
                updateOpenContentCard(.browse, .browse(page))
            }
            restoreCardRoute()
        }
        .task {
            await model.loadHierarchy()
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchPages(searchQuery, matching: searchTermMode)
            }
        }
    }

    private func restoreCardRoute() {
        guard let route = cardToOpen,
              route.id != lastOpenedCardRouteID,
              route.card.origin == .browse,
              let pageID = route.card.routeSourceIdentifier else { return }
        lastOpenedCardRouteID = route.id
        albumPrefixFilter = ""
        updateOpenContentCard(.browse, route.card)
        searchQuery = ""
        Task {
            await model.showPage(withID: pageID)
        }
    }

    private var albumList: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    Text("Folders")
                        .font(.headline)
                    Spacer()
                    Text("\(filteredAlbums.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                filterField(
                    placeholder: "Filter folders by prefix",
                    text: $albumPrefixFilter,
                    accessibilityLabel: "Filter folders by prefix"
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if model.isLoading && model.hierarchy.isEmpty {
                ProgressView("Loading folders…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage = model.errorMessage, model.hierarchy.isEmpty {
                emptyMessage("Couldn’t load folders", detail: errorMessage)
            } else if filteredAlbums.isEmpty {
                emptyMessage(
                    albumPrefixFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "No folders available"
                        : "No matching folders",
                    detail: "Try a different folder prefix."
                )
            } else {
                List(selection: $model.selectedCollectionID) {
                    ForEach(filteredAlbums) { album in
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.stack")
                                .foregroundStyle(.secondary)
                            Text(album.name)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(album.pageCount.formatted())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .appListRow(isSelected: model.selectedCollectionID == album.id)
                        .tag(album.id as String?)
                    }
                }
                .appListSurface()
            }
        }
    }

    private var pageList: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    Text("Items")
                        .font(.headline)
                    Spacer()
                    PagePickerViewToggle(
                        showsPhotoPicker: $showsPhotoPicker,
                        detailLevel: $photoPickerDetail
                    )
                    if model.isSearching {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("\(model.visiblePages.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if let errorMessage = model.searchErrorMessage {
                emptyMessage("Search failed", detail: errorMessage)
            } else if let errorMessage = model.errorMessage {
                emptyMessage("Could not load items", detail: errorMessage)
            } else if model.visiblePages.isEmpty {
                emptyMessage(
                    model.activeSearchQuery.isEmpty ? "Select a folder" : "No matching items",
                    detail: model.activeSearchQuery.isEmpty
                        ? "Choose a folder to see its items."
                        : "Try a different item filter."
                )
            } else if showsPhotoPicker {
                PagePickerGrid(
                    pages: model.visiblePages,
                    selectedPageID: model.selectedPhotoID,
                    detailLevel: photoPickerDetail
                ) { page in
                    model.selectedPhotoID = page.id
                }
            } else {
                List(selection: $model.selectedPhotoID) {
                    ForEach(model.visiblePages) { page in
                        PhotoListRow(page: page, previewSearchQuery: model.activeSearchQuery)
                            .appListRow(isSelected: model.selectedPhotoID == page.id)
                            .tag(page.id as String?)
                    }
                }
                .appListSurface()
            }
        }
    }

    private var previewPane: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                albumSummary
                    .frame(height: geometry.size.height * 0.25)

                Divider()

                VStack(spacing: 0) {
                    HStack {
                        Text("Item Preview")
                            .font(.headline)
                        Spacer()
                        if let page = model.selectedPhoto {
                            Text(page.imageName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider()

                    if let page = model.selectedPhoto {
                        PageDetailView(
                            page: page,
                            searchQuery: model.activeSearchQuery,
                            showsPageContext: false
                        )
                    } else {
                        emptyMessage("Select an item", detail: "Choose an item to preview it.")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var albumSummary: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Folder Summary")
                    .font(.headline)
                Spacer()
                if model.isAlbumSummaryLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if let summary = model.albumSummary {
                ScrollView {
                    Text(summary)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            } else if model.isAlbumSummaryLoading {
                ProgressView("Loading folder summary…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage = model.errorMessage {
                emptyMessage("Could not load folder summary", detail: errorMessage)
            } else if model.selectedAlbumName == nil {
                emptyMessage("Select a folder", detail: "Folder summaries appear here when a folder is selected.")
            } else {
                emptyMessage(
                    "Summary pending",
                    detail: "The folder summary is generated after its items have been summarized."
                )
            }
        }
    }

    private var filteredAlbums: [BrowseAlbum] {
        var matchingPageCounts: [String: Int] = [:]
        if !model.activeSearchQuery.isEmpty {
            for page in model.matchingPages ?? [] {
                if let albumID = page.hierarchyIdentifiers.last {
                    matchingPageCounts[albumID, default: 0] += 1
                }
            }
        }

        func albums(in nodes: [BrowseNode]) -> [BrowseAlbum] {
            nodes.flatMap { node in
                let pageCount = model.activeSearchQuery.isEmpty
                    ? node.photoCount
                    : matchingPageCounts[node.id, default: 0]
                let album = node.kind == .album && pageCount > 0
                    ? [BrowseAlbum(id: node.id, name: node.name, pageCount: pageCount)]
                    : []
                return album + albums(in: node.children ?? [])
            }
        }

        return albums(in: model.hierarchy)
            .filter { BrowseNode.matchesAlbumPrefix($0.name, prefix: albumPrefixFilter) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func filterField(
        placeholder: String,
        text: Binding<String>,
        accessibilityLabel: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .accessibilityLabel(accessibilityLabel)
                .onExitCommand { text.wrappedValue = "" }
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
    }

    private func refreshLibrary() {
        Task {
            await model.refresh(model: selectedSummaryModel)
            if !model.activeSearchQuery.isEmpty {
                model.searchPages(model.activeSearchQuery, matching: model.activeSearchTermMode)
            }
        }
    }

    private func emptyMessage(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "photo")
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
