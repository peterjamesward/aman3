import SwiftUI

@MainActor
final class LibrarySearchModel: ObservableObject {
    @Published var selectedResultID: String?
    @Published private(set) var results: [OCRSearchResult] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var activeQuery = ""
    @Published private(set) var activeTermMode: SearchTermMode = .all

    private var searchTask: Task<Void, Never>?
    private var requestedQuery = ""
    private var requestedTermMode: SearchTermMode = .all

    deinit {
        searchTask?.cancel()
    }

    var selectedResult: OCRSearchResult? {
        results.first { $0.id == selectedResultID }
    }

    func refresh() {
        search(requestedQuery, matching: requestedTermMode)
    }

    func search(_ query: String, matching termMode: SearchTermMode) {
        searchTask?.cancel()
        let searchText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        requestedQuery = searchText
        requestedTermMode = termMode
        activeTermMode = termMode
        guard !searchText.isEmpty else {
            results = []
            selectedResultID = nil
            activeQuery = ""
            errorMessage = nil
            isSearching = false
            return
        }

        activeQuery = searchText
        searchTask = Task {
            isSearching = true
            errorMessage = nil
            do {
                let foundResults = try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().search(searchText, termMode: termMode)
                }.value
                guard !Task.isCancelled else { return }
                results = foundResults
                if !results.contains(where: { $0.id == selectedResultID }) {
                    selectedResultID = results.first?.id
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                results = []
                selectedResultID = nil
            }
            isSearching = false
        }
    }
}
