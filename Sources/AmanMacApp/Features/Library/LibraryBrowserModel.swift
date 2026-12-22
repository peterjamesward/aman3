import SwiftUI

enum BrowseCaptureDateSummary {
    static func formatted(_ dates: [Date], calendar: Calendar = .current) -> String? {
        let captureDays = Set(dates.map { calendar.startOfDay(for: $0) }).sorted()
        guard let firstDay = captureDays.first else { return nil }

        func format(_ date: Date) -> String {
            date.formatted(date: .abbreviated, time: .omitted)
        }

        guard captureDays.count > 1, let lastDay = captureDays.last else {
            return format(firstDay)
        }
        if captureDays.count == 2 {
            return "\(format(firstDay)) · \(format(lastDay))"
        }
        return "\(format(firstDay)) – \(format(lastDay))"
    }
}

@MainActor
final class LibraryBrowserModel: ObservableObject {
    @Published private(set) var hierarchy: [BrowseNode] = []
    @Published private(set) var photos: [OCRSearchDocument] = []
    @Published private(set) var matchingPages: [OCRSearchDocument]?
    @Published private(set) var albumPrefixFilter = ""
    @Published private(set) var activeSearchQuery = ""
    @Published private(set) var activeSearchTermMode: SearchTermMode = .all
    @Published var selectedCollectionID: String? {
        didSet {
            guard selectedCollectionID != oldValue, selectedCollectionID != nil else { return }
            pageRouteGeneration += 1
            if activeSearchQuery.isEmpty {
                matchingPages = nil
            }
        }
    }
    @Published var selectedPhotoID: String?
    @Published private(set) var albumSummary: String?
    @Published private(set) var isAlbumSummaryLoading = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchErrorMessage: String?

    private var searchTask: Task<Void, Never>?
    private var photoLoadGeneration = 0
    private var pageRouteGeneration = 0

    deinit {
        searchTask?.cancel()
    }

    func loadHierarchy() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            hierarchy = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().browseTree()
            }.value
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refresh(model: String) async {
        await loadHierarchy()
        guard let selectedCollectionID else {
            await loadPhotos(in: nil, model: model)
            return
        }
        guard selectedNode != nil else {
            self.selectedCollectionID = nil
            await loadPhotos(in: nil, model: model)
            return
        }
        let previousPhotoID = selectedPhotoID
        await loadPhotos(in: selectedCollectionID, model: model)
        if let previousPhotoID, visiblePages.contains(where: { $0.id == previousPhotoID }) {
            selectedPhotoID = previousPhotoID
        }
    }

    func loadPhotos(in collectionID: String?, model: String) async {
        photoLoadGeneration += 1
        let currentGeneration = photoLoadGeneration
        selectedPhotoID = nil
        albumSummary = nil
        errorMessage = nil
        guard let collectionID else {
            photos = []
            selectedPhotoID = visiblePages.first?.id
            isLoading = false
            isAlbumSummaryLoading = false
            return
        }

        isLoading = true
        errorMessage = nil
        let isAlbum = selectedNode?.kind == .album
        isAlbumSummaryLoading = isAlbum
        defer {
            if photoLoadGeneration == currentGeneration {
                isLoading = false
                isAlbumSummaryLoading = false
            }
        }

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let store = try OCRIndexStore()
                let photos = try store.photos(inCollectionIdentifier: collectionID)
                let summary = isAlbum
                    ? try store.albumSummary(for: collectionID)
                    : nil
                return (photos, summary)
            }.value
            guard photoLoadGeneration == currentGeneration else { return }
            photos = result.0
            albumSummary = result.1
            selectedPhotoID = visiblePages.first?.id
        } catch {
            guard photoLoadGeneration == currentGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func selectCollection(withID collectionID: String) -> Bool {
        guard allNodes(in: hierarchy).contains(where: { $0.id == collectionID }) else {
            errorMessage = "The selected folder is no longer available in the archive."
            return false
        }
        errorMessage = nil
        selectedCollectionID = collectionID
        return true
    }

    func searchPages(_ query: String, matching termMode: SearchTermMode = .all) {
        pageRouteGeneration += 1
        searchTask?.cancel()
        let searchText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchTermMode = termMode
        guard !searchText.isEmpty else {
            matchingPages = nil
            activeSearchQuery = ""
            searchErrorMessage = nil
            isSearching = false
            selectedPhotoID = visiblePages.first?.id
            return
        }

        isSearching = true
        searchTask = Task {
            searchErrorMessage = nil
            do {
                let foundPages = try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().matchingPhotos(searchText, termMode: termMode)
                }.value
                guard !Task.isCancelled else { return }
                matchingPages = foundPages
                activeSearchQuery = searchText
                if let selectedCollectionID,
                   !foundPages.contains(where: { $0.hierarchyIdentifiers.contains(selectedCollectionID) }) {
                    self.selectedCollectionID = nil
                    albumSummary = nil
                }
                selectedPhotoID = visiblePages.first?.id
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                matchingPages = []
                activeSearchQuery = searchText
                searchErrorMessage = error.localizedDescription
                selectedPhotoID = nil
            }
            isSearching = false
        }
    }

    func updateAlbumPrefixFilter(_ prefix: String, showInnerFolders: Bool) {
        guard prefix != albumPrefixFilter else { return }
        albumPrefixFilter = prefix

        let visibleHierarchy = hierarchyForDisplay(showInnerFolders: showInnerFolders)
        let visibleCollectionIDs = Set(allNodes(in: visibleHierarchy).map(\.id))
        if let selectedCollectionID, !visibleCollectionIDs.contains(selectedCollectionID) {
            let path = selectedHierarchyPath(in: hierarchy)
            self.selectedCollectionID = path.reversed().first {
                visibleCollectionIDs.contains($0.id)
            }?.id ?? visibleHierarchy.first?.id
        }

        let pages = visiblePages
        if let selectedPhotoID, pages.contains(where: { $0.id == selectedPhotoID }) {
            return
        }
        selectedPhotoID = pages.first?.id
    }

    func showPage(withID pageID: String) async {
        pageRouteGeneration += 1
        let currentGeneration = pageRouteGeneration
        searchTask?.cancel()
        do {
            let page = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().photo(withIdentifier: pageID)
            }.value
            guard currentGeneration == pageRouteGeneration else { return }
            guard let page else {
                errorMessage = "The item for this Content Card is no longer available."
                return
            }

            matchingPages = [page]
            activeSearchQuery = ""
            albumPrefixFilter = ""
            searchErrorMessage = nil
            errorMessage = nil
            selectedPhotoID = page.id
            selectedCollectionID = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var selectedPhoto: OCRSearchDocument? {
        visiblePages.first { $0.id == selectedPhotoID }
    }

    var selectedAlbumName: String? {
        guard let node = selectedNode, node.kind == .album else { return nil }
        return node.name
    }

    var selectedAlbumCaptureDateSummary: String? {
        guard selectedAlbumName != nil,
              !isAlbumSummaryLoading,
              errorMessage == nil else { return nil }
        return BrowseCaptureDateSummary.formatted(photos.compactMap(\.creationDate))
    }

    var visiblePages: [OCRSearchDocument] {
        let sourcePages = matchingPages ?? photos
        return sourcePages.filter { page in
            let inSelectedCollection = selectedCollectionID.map {
                page.hierarchyIdentifiers.contains($0)
            } ?? true
            return inSelectedCollection
                && BrowseNode.matchesAlbumPrefix(page.hierarchy.last ?? "", prefix: albumPrefixFilter)
        }
    }

    var hasAlbumPrefixFilter: Bool {
        !albumPrefixFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayedHierarchy: [BrowseNode] {
        let hierarchy: [BrowseNode]
        if let matchingPages {
            var matchCountByCollection: [String: Int] = [:]
            for page in matchingPages {
                for identifier in page.hierarchyIdentifiers {
                    matchCountByCollection[identifier, default: 0] += 1
                }
            }

            func filterBySearch(_ nodes: [BrowseNode]) -> [BrowseNode] {
                nodes.compactMap { node in
                    guard let matchCount = matchCountByCollection[node.id] else { return nil }
                    let children = filterBySearch(node.children ?? [])
                    return BrowseNode(
                        id: node.id,
                        parentID: node.parentID,
                        name: node.name,
                        kind: node.kind,
                        photoCount: matchCount,
                        hierarchy: node.hierarchy,
                        children: children.isEmpty ? nil : children
                    )
                }
            }
            hierarchy = filterBySearch(self.hierarchy)
        } else {
            hierarchy = self.hierarchy
        }

        let prefix = albumPrefixFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return hierarchy }
        return hierarchy.compactMap { $0.filteringAlbums(byPrefix: prefix) }
    }

    func hierarchyForDisplay(showInnerFolders: Bool) -> [BrowseNode] {
        let hierarchy = displayedHierarchy
        guard !showInnerFolders else { return hierarchy }
        return hierarchy.map { $0.flatteningInnerFolders() }
    }

    var selectedNode: BrowseNode? {
        func find(_ nodes: [BrowseNode]) -> BrowseNode? {
            for node in nodes {
                if node.id == selectedCollectionID { return node }
                if let found = find(node.children ?? []) { return found }
            }
            return nil
        }
        return find(hierarchy)
    }

    func hierarchyColumns(for displayedHierarchy: [BrowseNode]) -> [[BrowseNode]] {
        var columns = [displayedHierarchy]
        for node in selectedHierarchyPath(in: displayedHierarchy) {
            guard let children = node.children else { break }
            columns.append(children)
        }
        return columns
    }

    func isOnSelectedHierarchyPath(_ nodeID: String, in displayedHierarchy: [BrowseNode]) -> Bool {
        selectedHierarchyPath(in: displayedHierarchy).contains { $0.id == nodeID }
    }

    func updateInnerFolderVisibility(showInnerFolders: Bool) {
        guard !showInnerFolders else { return }
        let path = selectedHierarchyPath(in: hierarchy)
        guard path.count > 1, path.last?.kind == .folder else { return }
        selectedCollectionID = path.first?.id
    }

    private func selectedHierarchyPath(in nodes: [BrowseNode]) -> [BrowseNode] {
        func find(_ nodes: [BrowseNode], path: [BrowseNode]) -> [BrowseNode]? {
            for node in nodes {
                let currentPath = path + [node]
                if node.id == selectedCollectionID { return currentPath }
                if let found = find(node.children ?? [], path: currentPath) { return found }
            }
            return nil
        }
        return find(nodes, path: []) ?? []
    }

    private func allNodes(in nodes: [BrowseNode]) -> [BrowseNode] {
        nodes.flatMap { [$0] + allNodes(in: $0.children ?? []) }
    }
}
