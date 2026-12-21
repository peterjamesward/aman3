import SwiftUI

@MainActor
final class SummaryQueueModel: ObservableObject {
    @Published private(set) var remainingRequests = 0
    @Published private(set) var isRunning = false
    @Published private(set) var problem: String?

    private struct WorkSnapshot: Sendable {
        let remaining: Int
        let page: OCRSearchDocument?
    }

    private var workerTask: Task<Void, Never>?
    private var generation = 0
    private var configuredURL = ""
    private var configuredModel = ""
    private var configuredProvider: LanguageModelProvider.Selection?
    private var configuredContextTokenLimit = OllamaTokenLimit.defaultContext
    private var configuredOutputTokenLimit = OllamaTokenLimit.defaultOutput

    func resume(
        baseURL: String,
        model: String,
        useFoundationModels: Bool = false,
        useCoreAIQwen3: Bool = false,
        contextTokenLimit: Int = OllamaTokenLimit.defaultContext,
        outputTokenLimit: Int = OllamaTokenLimit.defaultOutput,
        forceRestart: Bool = false
    ) {
        let provider = LanguageModelProvider.selection(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3
        )
        let modelIdentifier = LanguageModelProvider.modelIdentifier(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3,
            ollamaModel: model
        )
        if !forceRestart,
           configuredURL == baseURL,
           configuredModel == modelIdentifier,
           configuredProvider == provider,
           configuredContextTokenLimit == contextTokenLimit,
           configuredOutputTokenLimit == outputTokenLimit {
            if workerTask != nil || problem != nil {
                Task {
                    await refreshRemaining(model: modelIdentifier.isEmpty ? nil : modelIdentifier)
                }
                return
            }
        }

        generation += 1
        let currentGeneration = generation
        workerTask?.cancel()
        workerTask = nil
        configuredURL = baseURL
        configuredModel = modelIdentifier
        configuredProvider = provider
        configuredContextTokenLimit = contextTokenLimit
        configuredOutputTokenLimit = outputTokenLimit
        problem = nil

        guard provider != .ollama || !model.isEmpty else {
            isRunning = false
            problem = "Choose a summarisation model in Settings > Language models."
            Task { await refreshRemaining(model: modelIdentifier.isEmpty ? nil : modelIdentifier) }
            return
        }
        guard provider != .ollama || !baseURL.isEmpty else {
            isRunning = false
            Task { await refreshRemaining(model: modelIdentifier) }
            return
        }
        switch provider {
        case .ollama:
            break
        case .foundationModels:
            guard LanguageModelProvider.foundationModelsAvailable else {
                isRunning = false
                problem = LanguageModelProvider.foundationModelsAvailabilityMessage
                Task { await refreshRemaining(model: modelIdentifier) }
                return
            }
        case .coreAIQwen3:
            guard LanguageModelProvider.coreAIQwen3Available else {
                isRunning = false
                problem = LanguageModelProvider.coreAIQwen3AvailabilityMessage
                Task { await refreshRemaining(model: modelIdentifier) }
                return
            }
        }

        workerTask = Task {
            await processQueue(
                baseURL: baseURL,
                model: modelIdentifier,
                useFoundationModels: useFoundationModels,
                useCoreAIQwen3: useCoreAIQwen3,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit,
                generation: currentGeneration
            )
        }
    }

    func refreshRemaining(model: String?) async {
        do {
            remainingRequests = try await Task.detached(priority: .utility) {
                let store = try OCRIndexStore()
                return try store.pendingSummaryCount(model: model)
                    + store.pendingKnowledgeCount(model: model)
            }.value
        } catch {
            problem = error.localizedDescription
        }
    }

    func stopAndWait(clearProblem: Bool = false) async {
        generation += 1
        let task = workerTask
        task?.cancel()
        await task?.value
        workerTask = nil
        isRunning = false
        if clearProblem {
            problem = nil
        }
    }

    private func processQueue(
        baseURL: String,
        model: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        contextTokenLimit: Int,
        outputTokenLimit: Int,
        generation currentGeneration: Int
    ) async {
        isRunning = true
        var skippedRequests = 0
        var firstFailure: String?
        defer {
            if generation == currentGeneration {
                isRunning = false
                workerTask = nil
            }
        }

        do {
            await refreshRemaining(model: model)
            let connection: OllamaConnection?
            if useFoundationModels || useCoreAIQwen3 {
                connection = nil
                if useCoreAIQwen3 {
                    guard #available(macOS 27.0, *) else {
                        throw FoundationModelServiceError.unavailable(
                            LanguageModelProvider.coreAIQwen3AvailabilityMessage
                        )
                    }
                    try await CoreAIQwen3Service.prepare()
                }
            } else {
                let ollamaConnection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
                guard ollamaConnection.models.contains(where: { $0.name == model }) else {
                    throw OllamaServiceError.invalidResponse("The selected model “\(model)” is not available.")
                }
                connection = ollamaConnection
            }

            var skippedPageSummaries = 0
            while !Task.isCancelled, generation == currentGeneration {
                let snapshot = try await Task.detached(priority: .utility) {
                    let store = try OCRIndexStore()
                    return WorkSnapshot(
                        remaining: try store.pendingSummaryCount(model: model)
                            + store.pendingKnowledgeCount(model: model),
                        page: try store.nextPageNeedingSummary(
                            model: model,
                            skipping: skippedPageSummaries
                        )
                    )
                }.value
                guard generation == currentGeneration else { return }
                remainingRequests = snapshot.remaining
                guard let page = snapshot.page else { break }

                let generated: OllamaPageSummary
                do {
                    generated = try await summarize(
                        page,
                        model: model,
                        useFoundationModels: useFoundationModels,
                        useCoreAIQwen3: useCoreAIQwen3,
                        baseURL: connection?.baseURL,
                        contextTokenLimit: contextTokenLimit,
                        outputTokenLimit: outputTokenLimit
                    )
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedPageSummaries += 1
                    skippedRequests += 1
                    if firstFailure == nil {
                        firstFailure = "Summarizing \(sourceLocation(for: page)) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }

                _ = try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveSummary(
                        for: page.id,
                        title: generated.title,
                        summary: generated.summary,
                        possibleAuthor: generated.possibleAuthor,
                        model: model
                    )
                }.value
                NotificationCenter.default.post(name: .photoSummaryDidChange, object: nil)
            }

            var skippedAlbumSummaries = 0
            while !Task.isCancelled, generation == currentGeneration {
                guard let album = try await Task.detached(priority: .utility, operation: {
                    try OCRIndexStore().nextAlbumNeedingSummary(
                        model: model,
                        skipping: skippedAlbumSummaries
                    )
                }).value else {
                    break
                }
                let generated: OllamaAlbumSummary
                do {
                    generated = try await summarizeAlbum(
                        album,
                        model: model,
                        useFoundationModels: useFoundationModels,
                        useCoreAIQwen3: useCoreAIQwen3,
                        baseURL: connection?.baseURL,
                        contextTokenLimit: contextTokenLimit,
                        outputTokenLimit: outputTokenLimit
                    )
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedAlbumSummaries += 1
                    skippedRequests += 1
                    if firstFailure == nil {
                        firstFailure = "Summarizing folder \(album.name) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }
                _ = try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveAlbumSummary(
                        for: album.id,
                        summary: generated.summary,
                        model: model
                    )
                }.value
                NotificationCenter.default.post(name: .photoSummaryDidChange, object: nil)
            }

            var skippedKnowledgeExtractions = 0
            while !Task.isCancelled, generation == currentGeneration {
                let snapshot = try await Task.detached(priority: .utility) {
                    let store = try OCRIndexStore()
                    return (
                        remaining: try store.pendingSummaryCount(model: model)
                            + store.pendingKnowledgeCount(model: model),
                        page: try store.nextPageNeedingKnowledgeExtraction(
                            model: model,
                            skipping: skippedKnowledgeExtractions
                        )
                    )
                }.value
                guard generation == currentGeneration else { return }
                remainingRequests = snapshot.remaining
                guard let page = snapshot.page else { break }

                let entities: [OllamaKnowledgeEntity]
                do {
                    entities = try await extractKnowledgeEntities(
                        page,
                        model: model,
                        useFoundationModels: useFoundationModels,
                        useCoreAIQwen3: useCoreAIQwen3,
                        baseURL: connection?.baseURL,
                        contextTokenLimit: contextTokenLimit,
                        outputTokenLimit: outputTokenLimit
                    )
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedKnowledgeExtractions += 1
                    skippedRequests += 1
                    if firstFailure == nil {
                        firstFailure = "Extracting knowledge from \(sourceLocation(for: page)) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }

                try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveKnowledgeEntities(entities, for: page.id, model: model)
                }.value
                NotificationCenter.default.post(name: .knowledgeBaseDidChange, object: nil)
            }

            if skippedRequests > 0 {
                problem = """
                Skipped \(skippedRequests) model task\(skippedRequests == 1 ? "" : "s"); they remain pending. \
                First failure: \(firstFailure ?? "Unknown model-processing error.")
                """
            }
        } catch {
            if generation == currentGeneration, !Task.isCancelled {
                problem = error.localizedDescription
            }
        }

        guard generation == currentGeneration else { return }
        await refreshRemaining(model: model)
    }

    private func summarize(
        _ document: OCRSearchDocument,
        model: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaPageSummary {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await TextGenerationService.summarize(
                    text: document.text,
                    imageName: document.imageName,
                    useFoundationModels: useFoundationModels,
                    useCoreAIQwen3: useCoreAIQwen3,
                    model: model,
                    baseURL: baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                lastError = error
                guard attempt < 2, Self.shouldRetry(error) else { throw error }
                try await Task.sleep(nanoseconds: attempt == 0 ? 1_000_000_000 : 3_000_000_000)
            }
        }
        throw lastError ?? OllamaServiceError.invalidResponse("The summary request failed.")
    }

    private func summarizeAlbum(
        _ album: OCRAlbum,
        model: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaAlbumSummary {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await TextGenerationService.summarizeAlbum(
                    album: album,
                    useFoundationModels: useFoundationModels,
                    useCoreAIQwen3: useCoreAIQwen3,
                    model: model,
                    baseURL: baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                lastError = error
                guard attempt < 2, Self.shouldRetry(error) else { throw error }
                try await Task.sleep(nanoseconds: attempt == 0 ? 1_000_000_000 : 3_000_000_000)
            }
        }
        throw lastError ?? OllamaServiceError.invalidResponse("The folder summary request failed.")
    }

    private func extractKnowledgeEntities(
        _ document: OCRSearchDocument,
        model: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> [OllamaKnowledgeEntity] {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await TextGenerationService.extractKnowledgeEntities(
                    text: document.text,
                    imageName: document.imageName,
                    useFoundationModels: useFoundationModels,
                    useCoreAIQwen3: useCoreAIQwen3,
                    model: model,
                    baseURL: baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                lastError = error
                guard attempt < 2, Self.shouldRetry(error) else { throw error }
                try await Task.sleep(nanoseconds: attempt == 0 ? 1_000_000_000 : 3_000_000_000)
            }
        }
        throw lastError ?? OllamaServiceError.invalidResponse("The knowledge extraction request failed.")
    }

    static func shouldRetry(_ error: Error) -> Bool {
        if let serviceError = error as? OllamaServiceError {
            return serviceError.isRetryable
        }
        guard let urlError = error as? URLError else { return false }
        return switch urlError.code {
        case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
             .notConnectedToInternet, .dnsLookupFailed, .resourceUnavailable:
            true
        default:
            false
        }
    }

    private func isModelUnavailable(_ error: Error) -> Bool {
        guard let error = error as? FoundationModelServiceError else { return false }
        return error.kind == .unavailable
    }

    private func sourceLocation(for page: OCRSearchDocument) -> String {
        let hierarchy = page.hierarchy.joined(separator: " › ")
        return hierarchy.isEmpty ? page.imageName : "\(hierarchy) / \(page.imageName)"
    }
}
