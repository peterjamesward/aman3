import SwiftUI

@MainActor
final class LibraryBrowserModel: ObservableObject {
    @Published private(set) var hierarchy: [BrowseNode] = []
    @Published private(set) var photos: [OCRSearchDocument] = []
    @Published private(set) var matchingPages: [OCRSearchDocument]?
    @Published private(set) var activeSearchQuery = ""
    @Published private(set) var activeSearchTermMode: SearchTermMode = .all
    @Published var selectedCollectionID: String?
    @Published var selectedPhotoID: String?
    @Published private(set) var albumSummary: String?
    @Published private(set) var isAlbumSummaryLoading = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchErrorMessage: String?

    private var searchTask: Task<Void, Never>?
    private var photoLoadGeneration = 0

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
                let summary = isAlbum && !model.isEmpty
                    ? try store.albumSummary(for: collectionID, model: model)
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

    func searchPages(_ query: String, matching termMode: SearchTermMode = .all) {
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

        searchTask = Task {
            isSearching = true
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

    func showPage(withID pageID: String) async {
        searchTask?.cancel()
        do {
            let page = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().photo(withIdentifier: pageID)
            }.value
            guard let page else {
                errorMessage = "The page for this Content Card is no longer available."
                return
            }

            matchingPages = [page]
            activeSearchQuery = ""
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

    var visiblePages: [OCRSearchDocument] {
        guard let matchingPages else { return photos }
        guard let selectedCollectionID else { return matchingPages }
        return matchingPages.filter { $0.hierarchyIdentifiers.contains(selectedCollectionID) }
    }

    var displayedHierarchy: [BrowseNode] {
        guard let matchingPages else { return hierarchy }
        var matchCountByCollection: [String: Int] = [:]
        for page in matchingPages {
            for identifier in page.hierarchyIdentifiers {
                matchCountByCollection[identifier, default: 0] += 1
            }
        }

        func filter(_ nodes: [BrowseNode]) -> [BrowseNode] {
            nodes.compactMap { node in
                guard let matchCount = matchCountByCollection[node.id] else { return nil }
                let children = filter(node.children ?? [])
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
        return filter(hierarchy)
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

    var selectedHierarchyPath: [BrowseNode] {
        func find(_ nodes: [BrowseNode], path: [BrowseNode]) -> [BrowseNode]? {
            for node in nodes {
                let currentPath = path + [node]
                if node.id == selectedCollectionID { return currentPath }
                if let found = find(node.children ?? [], path: currentPath) { return found }
            }
            return nil
        }
        return find(displayedHierarchy, path: []) ?? []
    }

    var hierarchyColumns: [[BrowseNode]] {
        var columns = [displayedHierarchy]
        for node in selectedHierarchyPath {
            guard let children = node.children else { break }
            columns.append(children)
        }
        return columns
    }

    func isOnSelectedHierarchyPath(_ nodeID: String) -> Bool {
        selectedHierarchyPath.contains { $0.id == nodeID }
    }
}
