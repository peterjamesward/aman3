import SwiftUI

@MainActor
final class LibraryBrowserModel: ObservableObject {
    @Published private(set) var hierarchy: [BrowseNode] = []
    @Published private(set) var photos: [OCRSearchDocument] = []
    @Published private(set) var matchingPages: [OCRSearchDocument]?
    @Published private(set) var activeSearchQuery = ""
    @Published var selectedCollectionID: String?
    @Published var selectedDocumentID: String?
    @Published var selectedPhotoID: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchErrorMessage: String?

    private var searchTask: Task<Void, Never>?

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

    func refresh() async {
        await loadHierarchy()
        guard let selectedCollectionID else { return }
        guard selectedNode != nil else {
            self.selectedCollectionID = nil
            photos = []
            selectedDocumentID = nil
            selectedPhotoID = nil
            return
        }
        let previousDocumentID = selectedDocumentID
        let previousPhotoID = selectedPhotoID
        await loadPhotos(in: selectedCollectionID)
        if let previousDocumentID, documents.contains(where: { $0.id == previousDocumentID }) {
            selectDocument(previousDocumentID)
        }
        if let previousPhotoID,
           selectedDocument?.pages.contains(where: { $0.id == previousPhotoID }) == true {
            selectedPhotoID = previousPhotoID
        }
    }

    func loadPhotos(in collectionID: String?) async {
        selectedDocumentID = nil
        selectedPhotoID = nil
        guard let collectionID else {
            photos = []
            selectedDocumentID = documents.first?.id
            selectedPhotoID = selectedDocument?.pages.first?.id
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            photos = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().photos(inCollectionIdentifier: collectionID)
            }.value
            selectedDocumentID = documents.first?.id
            selectedPhotoID = selectedDocument?.pages.first?.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func searchPages(_ query: String) {
        searchTask?.cancel()
        let searchText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchText.isEmpty else {
            matchingPages = nil
            activeSearchQuery = ""
            searchErrorMessage = nil
            isSearching = false
            if !documents.contains(where: { $0.id == selectedDocumentID }) {
                selectDocument(documents.first?.id)
            }
            return
        }

        searchTask = Task {
            isSearching = true
            searchErrorMessage = nil
            do {
                let foundPages = try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().matchingPhotos(searchText)
                }.value
                guard !Task.isCancelled else { return }
                matchingPages = foundPages
                activeSearchQuery = searchText
                if let selectedCollectionID,
                   !foundPages.contains(where: { $0.hierarchyIdentifiers.contains(selectedCollectionID) }) {
                    self.selectedCollectionID = nil
                }
                selectedDocumentID = documents.first?.id
                selectedPhotoID = selectedDocument?.pages.first?.id
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                matchingPages = []
                activeSearchQuery = searchText
                searchErrorMessage = error.localizedDescription
                selectedDocumentID = nil
                selectedPhotoID = nil
            }
            isSearching = false
        }
    }

    func selectDocument(_ documentID: String?) {
        selectedDocumentID = documentID
        selectedPhotoID = documents.first(where: { $0.id == documentID })?.pages.first?.id
    }

    var selectedPhoto: OCRSearchDocument? {
        selectedDocument?.pages.first { $0.id == selectedPhotoID }
    }

    var documents: [OCRDocument] {
        Dictionary(grouping: visiblePages.compactMap { page in
            page.documentID == nil ? nil : page
        }) { $0.documentID! }
        .values
        .map { pages in
            let ordered = pages.sorted { $0.albumPosition < $1.albumPosition }
            guard let first = ordered.first, let id = first.documentID else { return nil }
            return OCRDocument(
                id: id,
                pages: ordered,
                title: first.documentTitle,
                summary: first.documentSummary,
                model: first.documentModel,
                promptVersion: first.documentPromptVersion
            )
        }
        .compactMap { $0 }
        .sorted { $0.pages[0].albumPosition < $1.pages[0].albumPosition }
    }

    private var visiblePages: [OCRSearchDocument] {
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

    var selectedDocument: OCRDocument? {
        documents.first { $0.id == selectedDocumentID }
    }

    var selectedDocumentPages: [OCRSearchDocument] {
        selectedDocument?.pages ?? []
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
