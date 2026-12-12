import SwiftUI

@MainActor
final class LibrarySearchModel: ObservableObject {
    enum ResultLayout: String, CaseIterable, Identifiable {
        case hierarchy
        case list

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hierarchy: "Hierarchy"
            case .list: "List"
            }
        }
    }

    @Published var query = "" {
        didSet { scheduleSearch() }
    }
    @Published var resultLayout: ResultLayout = .hierarchy
    @Published var selectedResultID: String?
    @Published private(set) var results: [OCRSearchResult] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?

    private var searchTask: Task<Void, Never>?

    deinit {
        searchTask?.cancel()
    }

    var selectedResult: OCRSearchResult? {
        results.first { $0.id == selectedResultID }
    }

    func refresh() {
        scheduleSearch()
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let searchText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchText.isEmpty else {
            results = []
            selectedResultID = nil
            errorMessage = nil
            isSearching = false
            return
        }

        searchTask = Task {
            isSearching = true
            errorMessage = nil
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                let foundResults = try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().search(searchText)
                }.value
                guard !Task.isCancelled else { return }
                results = foundResults
                if !results.contains(where: { $0.id == selectedResultID }) {
                    selectedResultID = results.first?.id
                }
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
                results = []
                selectedResultID = nil
            }
            isSearching = false
        }
    }
}
