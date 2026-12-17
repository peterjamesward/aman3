import CryptoKit
import Combine
import Foundation
import NaturalLanguage

struct SemanticSearchResult: Sendable {
    let sources: [OCRSearchDocument]
    let usedSemanticEmbeddings: Bool
}

struct SemanticIndexState: Sendable {
    let contentHash: String
    let modelVersion: String
}

struct SemanticIndexChunk: Sendable {
    let text: String
    let vector: [Double]
}

struct StoredSemanticChunk: Sendable {
    let photoID: String
    let text: String
    let vector: [Double]
}

@MainActor
final class RecentSemanticQuestions: ObservableObject {
    static let maximumCount = 10
    private let defaults: UserDefaults
    private let storageKey: String

    @Published private(set) var questions: [String]

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "recentSemanticQuestions"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        questions = defaults.stringArray(forKey: storageKey) ?? []
    }

    convenience init(defaults: UserDefaults = .standard, windowID: String) {
        self.init(defaults: defaults, storageKey: "recentSemanticQuestions.\(windowID)")
    }

    func record(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }

        questions.removeAll { $0.localizedCaseInsensitiveCompare(question) == .orderedSame }
        questions.insert(question, at: 0)
        questions = Array(questions.prefix(Self.maximumCount))
        defaults.set(questions, forKey: storageKey)
    }
}

enum OCRTextChunker {
    static let maximumCharacters = 600

    static func chunks(from document: OCRSearchDocument) -> [String] {
        let text = document.textBlocks.isEmpty
            ? document.text
            : document.textBlocks.map(\.text).joined(separator: "\n")
        return chunks(in: text)
    }

    static func chunks(in text: String) -> [String] {
        var chunks: [String] = []
        var current = ""

        func appendCurrent() {
            guard !current.isEmpty else { return }
            chunks.append(current)
            current = ""
        }

        for word in text.split(whereSeparator: \.isWhitespace) {
            var remaining = String(word)
            while remaining.count > maximumCharacters {
                appendCurrent()
                let splitIndex = remaining.index(
                    remaining.startIndex,
                    offsetBy: maximumCharacters
                )
                chunks.append(String(remaining[..<splitIndex]))
                remaining = String(remaining[splitIndex...])
            }

            guard !remaining.isEmpty else { continue }
            if current.isEmpty {
                current = remaining
            } else if current.count + remaining.count + 1 <= maximumCharacters {
                current += " " + remaining
            } else {
                appendCurrent()
                current = remaining
            }
        }

        appendCurrent()
        return chunks
    }
}

enum SemanticSearchRanking {
    private static let reciprocalRankOffset = 60

    static func combine(
        semanticIDs: [String],
        lexicalIDs: [String],
        limit: Int
    ) -> [String] {
        var scores: [String: Double] = [:]
        for (index, id) in semanticIDs.enumerated() {
            scores[id, default: 0] += 1 / Double(reciprocalRankOffset + index + 1)
        }
        for (index, id) in lexicalIDs.enumerated() {
            scores[id, default: 0] += 1 / Double(reciprocalRankOffset + index + 1)
        }
        return scores.keys.sorted {
            let leftScore = scores[$0] ?? 0
            let rightScore = scores[$1] ?? 0
            return leftScore == rightScore ? $0 < $1 : leftScore > rightScore
        }
        .prefix(max(0, limit))
        .map { $0 }
    }
}

enum SemanticSearchError: LocalizedError {
    case embeddingUnavailable
    case sourceUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .embeddingUnavailable:
            "The on-device English sentence embedding model is unavailable."
        case .sourceUnavailable(let title):
            "The cited source “\(title)” is no longer available in the local OCR index."
        }
    }
}

enum SemanticSearchService {
    static let modelVersion = "apple-natural-language-english-sentence-v1"
    private static let maximumResults = 8
    private static let maximumLexicalCandidates = 200
    private static let maximumSemanticCandidates = 200
    private static let minimumSemanticSimilarity = 0.2

    static func search(question: String) throws -> SemanticSearchResult {
        try search(question: question, store: OCRIndexStore())
    }

    static func citedPages(
        for card: ContentCard,
        store: OCRIndexStore
    ) throws -> [OllamaQuestionAnswer.CitedPage] {
        try card.citations.map { citation in
            guard let page = try store.photo(withIdentifier: citation.id) else {
                throw SemanticSearchError.sourceUnavailable(citation.title)
            }
            let storedTitle = page.summaryTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return OllamaQuestionAnswer.CitedPage(
                page: page,
                title: storedTitle.isEmpty ? citation.title : storedTitle
            )
        }
    }

    static func citedPages(for card: ContentCard) throws -> [OllamaQuestionAnswer.CitedPage] {
        try citedPages(for: card, store: OCRIndexStore())
    }

    static func search(
        question: String,
        store: OCRIndexStore
    ) throws -> SemanticSearchResult {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .english) else {
            throw SemanticSearchError.embeddingUnavailable
        }

        let documents = try store.allPhotos()
        let documentsByID = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
        let indexedStates = try store.semanticIndexStates()

        for document in documents where !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try Task.checkCancellation()
            let contentHash = SHA256.hash(data: Data(document.text.utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            if let state = indexedStates[document.id],
               state.contentHash == contentHash,
               state.modelVersion == modelVersion {
                continue
            }

            let chunks = OCRTextChunker.chunks(from: document).compactMap { text -> SemanticIndexChunk? in
                guard let vector = embedding.vector(for: text) else { return nil }
                return SemanticIndexChunk(text: text, vector: vector)
            }
            try store.replaceSemanticIndex(
                for: document.id,
                contentHash: contentHash,
                modelVersion: modelVersion,
                chunks: chunks
            )
        }

        let lexicalResults = try store.search(
            question,
            limit: maximumLexicalCandidates,
            termMode: .any
        )
        guard let queryVector = embedding.vector(for: question) else {
            return SemanticSearchResult(
                sources: lexicalResults.prefix(maximumResults).map(\.document),
                usedSemanticEmbeddings: false
            )
        }

        var bestSimilarityByPhoto: [String: Double] = [:]
        for chunk in try store.semanticChunks() {
            try Task.checkCancellation()
            guard let similarity = cosineSimilarity(queryVector, chunk.vector),
                  similarity >= minimumSemanticSimilarity else {
                continue
            }
            if similarity > (bestSimilarityByPhoto[chunk.photoID] ?? -.infinity) {
                bestSimilarityByPhoto[chunk.photoID] = similarity
            }
        }

        let semanticIDs = bestSimilarityByPhoto
            .sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }
            .prefix(maximumSemanticCandidates)
            .map(\.key)
        let lexicalIDs = lexicalResults.map(\.id)
        let rankedIDs = SemanticSearchRanking.combine(
            semanticIDs: semanticIDs,
            lexicalIDs: lexicalIDs,
            limit: maximumResults
        )

        return SemanticSearchResult(
            sources: rankedIDs.compactMap { documentsByID[$0] },
            usedSemanticEmbeddings: true
        )
    }

    private static func cosineSimilarity(_ lhs: [Double], _ rhs: [Double]) -> Double? {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return nil }
        var dotProduct = 0.0
        var lhsMagnitude = 0.0
        var rhsMagnitude = 0.0
        for (left, right) in zip(lhs, rhs) {
            dotProduct += left * right
            lhsMagnitude += left * left
            rhsMagnitude += right * right
        }
        guard lhsMagnitude > 0, rhsMagnitude > 0 else { return nil }
        return dotProduct / (sqrt(lhsMagnitude) * sqrt(rhsMagnitude))
    }
}

@MainActor
final class SemanticSearchModel: ObservableObject {
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var sources: [OCRSearchDocument] = []
    @Published private(set) var usedSemanticEmbeddings = true

    private var retrievalTask: Task<SemanticSearchResult, Error>?
    private var completionTask: Task<Void, Never>?
    private var generation = 0

    deinit {
        retrievalTask?.cancel()
        completionTask?.cancel()
    }

    func search(
        _ question: String,
        onCompletion: @escaping (SemanticSearchResult) -> Void
    ) {
        cancel()
        generation += 1
        let currentGeneration = generation
        errorMessage = nil
        sources = []
        isSearching = true

        let retrieval = Task.detached(priority: .userInitiated) {
            try SemanticSearchService.search(question: question)
        }
        retrievalTask = retrieval
        completionTask = Task {
            defer {
                if currentGeneration == generation {
                    isSearching = false
                    retrievalTask = nil
                    completionTask = nil
                }
            }

            do {
                let result = try await retrieval.value
                guard !Task.isCancelled, currentGeneration == generation else { return }
                sources = result.sources
                usedSemanticEmbeddings = result.usedSemanticEmbeddings
                onCompletion(result)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, currentGeneration == generation else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancel() {
        generation += 1
        retrievalTask?.cancel()
        completionTask?.cancel()
        retrievalTask = nil
        completionTask = nil
        isSearching = false
        errorMessage = nil
        sources = []
    }
}
