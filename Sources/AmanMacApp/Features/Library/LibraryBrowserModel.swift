import SwiftUI

@MainActor
final class LibraryBrowserModel: ObservableObject {
    @Published private(set) var hierarchy: [BrowseNode] = []
    @Published private(set) var photos: [OCRSearchDocument] = []
    @Published var selectedCollectionID: String?
    @Published var selectedDocumentID: String?
    @Published var selectedPhotoID: String?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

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

    func selectDocument(_ documentID: String?) {
        selectedDocumentID = documentID
        selectedPhotoID = documents.first(where: { $0.id == documentID })?.pages.first?.id
    }

    var selectedPhoto: OCRSearchDocument? {
        selectedDocument?.pages.first { $0.id == selectedPhotoID }
    }

    var documents: [OCRDocument] {
        Dictionary(grouping: photos.compactMap { page in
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
        return find(hierarchy, path: []) ?? []
    }

    var hierarchyColumns: [[BrowseNode]] {
        var columns = [hierarchy]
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
