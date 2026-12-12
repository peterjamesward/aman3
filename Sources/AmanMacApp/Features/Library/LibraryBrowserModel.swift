import SwiftUI

@MainActor
final class LibraryBrowserModel: ObservableObject {
    @Published private(set) var hierarchy: [BrowseNode] = []
    @Published private(set) var photos: [OCRSearchDocument] = []
    @Published var selectedCollectionID: String?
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
            selectedPhotoID = nil
            return
        }
        let previousPhotoID = selectedPhotoID
        await loadPhotos(in: selectedCollectionID)
        if let previousPhotoID, photos.contains(where: { $0.id == previousPhotoID }) {
            selectedPhotoID = previousPhotoID
        }
    }

    func loadPhotos(in collectionID: String?) async {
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
            selectedPhotoID = photos.first?.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var selectedPhoto: OCRSearchDocument? {
        photos.first { $0.id == selectedPhotoID }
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
}
