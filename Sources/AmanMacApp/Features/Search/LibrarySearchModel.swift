import SwiftUI

@MainActor
final class LibrarySearchModel: ObservableObject {
    @Published var selectedResultID: String?
    @Published private(set) var results: [OCRSearchResult] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var activeQuery = ""
    @Published private(set) var activeTermMode: SearchTermMode = .all
    @Published private(set) var answerTitle = ""
    @Published private(set) var answer = ""
    @Published private(set) var citedPages: [OllamaQuestionAnswer.CitedPage] = []
    @Published private(set) var isAsking = false
    @Published private(set) var askErrorMessage: String?

    private var searchTask: Task<Void, Never>?
    private var askTask: Task<Void, Never>?
    private var askGeneration = 0
    private var requestedQuery = ""
    private var requestedTermMode: SearchTermMode = .all

    deinit {
        searchTask?.cancel()
        askTask?.cancel()
    }

    var selectedResult: OCRSearchResult? {
        results.first { $0.id == selectedResultID }
    }

    nonisolated static func filterResults(
        _ results: [OCRSearchResult],
        byAlbumPrefix prefix: String
    ) -> [OCRSearchResult] {
        let prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return results }
        return results.filter {
            BrowseNode.matchesAlbumPrefix($0.document.hierarchy.last ?? "", prefix: prefix)
        }
    }

    func refresh() {
        search(requestedQuery, matching: requestedTermMode)
    }

    func clearAnswer() {
        cancelAsk()
        answer = ""
        answerTitle = ""
        citedPages = []
        askErrorMessage = nil
        selectedResultID = nil
    }

    func search(
        _ query: String,
        matching termMode: SearchTermMode,
        inCollectionIdentifier collectionIdentifier: String? = nil
    ) {
        searchTask?.cancel()
        cancelAsk()
        let searchText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        requestedQuery = searchText
        requestedTermMode = termMode
        activeTermMode = termMode
        guard !searchText.isEmpty || collectionIdentifier != nil else {
            results = []
            selectedResultID = nil
            activeQuery = ""
            errorMessage = nil
            isSearching = false
            return
        }

        activeQuery = searchText
        isSearching = true
        searchTask = Task {
            errorMessage = nil
            do {
                let foundResults = try await Task.detached(priority: .userInitiated) {
                    let store = try OCRIndexStore()
                    if searchText.isEmpty, let collectionIdentifier {
                        return try store.photos(inCollectionIdentifier: collectionIdentifier).map {
                            OCRSearchResult(
                                document: $0,
                                snippet: $0.summaryText ?? $0.imageName
                            )
                        }
                    }
                    return try store.search(
                        searchText,
                        inCollectionIdentifier: collectionIdentifier,
                        termMode: termMode
                    )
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

    func ask(
        _ question: String,
        using pages: [OCRSearchDocument],
        draftingInstructions: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        baseURL: String,
        model modelName: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !pages.isEmpty else { return }

        cancelAsk()
        askErrorMessage = nil
        isAsking = true
        let generation = askGeneration

        askTask = Task {
            defer {
                if generation == askGeneration {
                    isAsking = false
                    askTask = nil
                }
            }

            do {
                guard useFoundationModels || useCoreAIQwen3 || !modelName.isEmpty else {
                    throw OllamaServiceError.invalidResponse(
                        "Choose a text-generation model in Settings > Language models."
                    )
                }
                let connection: OllamaConnection?
                if useFoundationModels || useCoreAIQwen3 {
                    connection = nil
                } else {
                    let ollamaConnection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
                    guard ollamaConnection.models.contains(where: { $0.name == modelName }) else {
                        throw OllamaServiceError.invalidResponse(
                            "The selected model “\(modelName)” is not available."
                        )
                    }
                    connection = ollamaConnection
                }
                let response = try await TextGenerationService.answerQuestion(
                    question,
                    using: pages,
                    draftingInstructions: draftingInstructions,
                    useFoundationModels: useFoundationModels,
                    useCoreAIQwen3: useCoreAIQwen3,
                    model: modelName,
                    baseURL: connection?.baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
                guard !Task.isCancelled, generation == askGeneration else { return }
                answerTitle = response.title
                answer = response.answer
                citedPages = response.citedPages(from: pages)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == askGeneration else { return }
                askErrorMessage = error.localizedDescription
            }
        }
    }

    private func cancelAsk() {
        askGeneration += 1
        askTask?.cancel()
        askTask = nil
        isAsking = false
        answerTitle = ""
        answer = ""
        citedPages = []
        askErrorMessage = nil
    }
}
