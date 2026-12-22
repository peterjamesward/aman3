import AppKit
import SwiftUI

private struct BrowseAlbum: Identifiable {
    let id: String
    let name: String
    let pageCount: Int
    let hierarchy: [String]
}

struct BrowseView: View {
    @StateObject private var model = LibraryBrowserModel()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @Binding var cardToOpen: ContentCardRoute?
    @Binding var planningFolders: [ResearchPlanFolder]
    @Binding var folderToOpen: PlanningBrowseRoute?
    @State private var albumPrefixFilter = ""
    @State private var lastOpenedCardRouteID: UUID?
    @State private var lastOpenedFolderRouteID: UUID?
    @State private var didLoadHierarchy = false
    @State private var resizingColumnRatios: [CGFloat]?
    @AppStorage("browseColumnRatios") private var browseColumnRatios = ""
    @AppStorage("pageDetailTab") private var previewTab = PageDetailTab.image
    @AppStorage("browsePagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("browsePagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName
    private let splitDividerWidth: CGFloat = 8

    private var activeSummaryModel: String {
        LanguageModelProvider.modelIdentifier(
            useFoundationModels: useFoundationModels,
            ollamaModel: selectedSummaryModel
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - splitDividerWidth * 2)
            let ratios = resizingColumnRatios ?? BrowseColumnLayout.ratios(from: browseColumnRatios)
            let widths = BrowseColumnLayout.widths(for: ratios, availableWidth: availableWidth)

            HStack(spacing: 0) {
                albumList
                    .frame(width: widths[0])
                    .frame(maxHeight: .infinity)
                columnDivider(at: 0, availableWidth: availableWidth)
                pageList
                    .frame(width: widths[1])
                    .frame(maxHeight: .infinity)
                columnDivider(at: 1, availableWidth: availableWidth)
                previewPane
                    .frame(width: widths[2])
                    .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .onChange(of: model.selectedCollectionID) { albumID in
            Task {
                await model.loadPhotos(in: albumID, model: activeSummaryModel)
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
        .onChange(of: activeSummaryModel) { _ in
            refreshLibrary()
        }
        .onChange(of: model.selectedPhotoID) { _ in
            updateOpenContentCard(.browse, model.selectedPhoto.map(ContentCard.browse))
        }
        .onChange(of: cardToOpen?.id) { _ in restoreCardRoute() }
        .onChange(of: folderToOpen?.requestID) { _ in
            guard didLoadHierarchy else { return }
            Task { await openRequestedFolder() }
        }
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
            didLoadHierarchy = true
            await openRequestedFolder()
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchPages(searchQuery, matching: searchTermMode)
            }
        }
    }

    private func columnDivider(at index: Int, availableWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: splitDividerWidth)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        guard abs(value.translation.width) > 0.5 else { return }
                        let startingRatios = BrowseColumnLayout.ratios(from: browseColumnRatios)
                        resizingColumnRatios = BrowseColumnLayout.ratios(
                            afterResizingDivider: index,
                            by: value.translation.width,
                            startingRatios: startingRatios,
                            availableWidth: availableWidth
                        )
                    }
                    .onEnded { _ in
                        if let resizingColumnRatios {
                            browseColumnRatios = BrowseColumnLayout.storedValue(for: resizingColumnRatios)
                        }
                        resizingColumnRatios = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Resize Browse columns")
            .accessibilityHint("Adjust the widths of the Browse columns")
            .accessibilityAdjustableAction { direction in
                let delta: CGFloat = direction == .increment ? 20 : -20
                guard let ratios = BrowseColumnLayout.ratios(
                    afterResizingDivider: index,
                    by: delta,
                    startingRatios: BrowseColumnLayout.ratios(from: browseColumnRatios),
                    availableWidth: availableWidth
                ) else { return }
                browseColumnRatios = BrowseColumnLayout.storedValue(for: ratios)
            }
            .help("Drag to resize columns")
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

    private func openRequestedFolder() async {
        guard let route = folderToOpen,
              route.requestID != lastOpenedFolderRouteID else { return }
        lastOpenedFolderRouteID = route.requestID
        albumPrefixFilter = ""
        searchQuery = ""
        _ = model.selectCollection(withID: route.folderID)
    }

    private func addToPlanning(_ album: BrowseAlbum) {
        guard !planningFolders.contains(where: { $0.id == album.id }) else { return }
        planningFolders.append(
            ResearchPlanFolder(id: album.id, name: album.name, path: album.hierarchy)
        )
    }

    private func addAllSearchFoldersToPlanning() {
        planningFolders.append(contentsOf: unplannedSearchAlbums.map {
            ResearchPlanFolder(id: $0.id, name: $0.name, path: $0.hierarchy)
        })
    }

    private var hasSearchResultFolders: Bool {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return !query.isEmpty
            && model.activeSearchQuery == query
            && !model.isSearching
            && !filteredAlbums.isEmpty
    }

    private var unplannedSearchAlbums: [BrowseAlbum] {
        filteredAlbums.filter { album in
            !planningFolders.contains { $0.id == album.id }
        }
    }

    private var searchFoldersAddHelp: String {
        unplannedSearchAlbums.isEmpty
            ? "All matching folders are already in Planning"
            : "Add all \(unplannedSearchAlbums.count) matching folders to Planning"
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
                        .monospacedDigit()
                    if hasSearchResultFolders {
                        Button(action: addAllSearchFoldersToPlanning) {
                            Image(systemName: "folder.badge.plus")
                        }
                        .buttonStyle(.borderless)
                        .disabled(unplannedSearchAlbums.isEmpty)
                        .help(searchFoldersAddHelp)
                        .accessibilityLabel("Add all matching folders to Planning")
                    }
                }

                FolderListFilterField(text: $albumPrefixFilter)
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
                        FolderListEntry(
                            name: album.name,
                            count: album.pageCount,
                            isPlanned: planningFolders.contains { $0.id == album.id },
                            isSelected: model.selectedCollectionID == album.id
                        ) {
                            addToPlanning(album)
                        }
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
                        Text(model.selectedPhoto?.summaryTitle ?? "Item Preview")
                            .font(.headline)
                        Spacer()
                        if let page = model.selectedPhoto {
                            Text(page.imageName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .layoutPriority(-1)
                        }
                        PageDetailTabPicker(selection: $previewTab)
                            .disabled(model.selectedPhoto == nil)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider()

                    if let page = model.selectedPhoto {
                        PageDetailView(
                            page: page,
                            searchQuery: model.activeSearchQuery,
                            showsPageContext: false,
                            showsPreviewPicker: false,
                            selectedTab: $previewTab,
                            opensImageOnDoubleClick: true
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
                Text(model.selectedAlbumName ?? "Folder Summary")
                    .font(.headline)
                Spacer()
                if let captureDates = model.selectedAlbumCaptureDateSummary {
                    Text(captureDates)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel("Image capture dates: \(captureDates)")
                }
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
                    ? [BrowseAlbum(
                        id: node.id,
                        name: node.name,
                        pageCount: pageCount,
                        hierarchy: node.hierarchy
                    )]
                    : []
                return album + albums(in: node.children ?? [])
            }
        }

        return albums(in: model.hierarchy)
            .filter { BrowseNode.matchesAlbumPrefix($0.name, prefix: albumPrefixFilter) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func refreshLibrary() {
        Task {
            await model.refresh(model: activeSummaryModel)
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
