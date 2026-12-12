import SwiftUI

@MainActor
final class SummaryQueueModel: ObservableObject {
    @Published private(set) var remainingRequests = 0
    @Published private(set) var isRunning = false
    @Published private(set) var problem: String?

    private struct WorkSnapshot: Sendable {
        let remaining: Int
        let document: OCRSearchDocument?
    }

    private var workerTask: Task<Void, Never>?
    private var generation = 0
    private var configuredURL = ""
    private var configuredModel = ""
    private var configuredContextTokenLimit = OllamaTokenLimit.defaultContext
    private var configuredOutputTokenLimit = OllamaTokenLimit.defaultOutput

    func resume(
        baseURL: String,
        model: String,
        contextTokenLimit: Int = OllamaTokenLimit.defaultContext,
        outputTokenLimit: Int = OllamaTokenLimit.defaultOutput,
        forceRestart: Bool = false
    ) {
        if !forceRestart,
           configuredURL == baseURL,
           configuredModel == model,
           configuredContextTokenLimit == contextTokenLimit,
           configuredOutputTokenLimit == outputTokenLimit {
            if workerTask != nil || problem != nil {
                Task { await refreshRemaining(model: model.isEmpty ? nil : model) }
                return
            }
        }

        generation += 1
        let currentGeneration = generation
        workerTask?.cancel()
        workerTask = nil
        configuredURL = baseURL
        configuredModel = model
        configuredContextTokenLimit = contextTokenLimit
        configuredOutputTokenLimit = outputTokenLimit
        problem = nil

        guard !model.isEmpty else {
            isRunning = false
            problem = "Choose a summarisation model in Settings > Language models."
            Task { await refreshRemaining(model: nil) }
            return
        }
        guard !baseURL.isEmpty else {
            isRunning = false
            Task { await refreshRemaining(model: nil) }
            return
        }

        workerTask = Task {
            await processQueue(
                baseURL: baseURL,
                model: model,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit,
                generation: currentGeneration
            )
        }
    }

    func refreshRemaining(model: String?) async {
        do {
            remainingRequests = try await Task.detached(priority: .utility) {
                try OCRIndexStore().pendingSummaryCount(model: model)
            }.value
        } catch {
            problem = error.localizedDescription
        }
    }

    private func processQueue(
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int,
        generation currentGeneration: Int
    ) async {
        isRunning = true
        defer {
            if generation == currentGeneration {
                isRunning = false
                workerTask = nil
            }
        }

        do {
            await refreshRemaining(model: model)
            let connection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
            guard connection.models.contains(where: { $0.name == model }) else {
                throw OllamaServiceError.invalidResponse("The selected model “\(model)” is not available.")
            }

            while !Task.isCancelled, generation == currentGeneration {
                let snapshot = try await Task.detached(priority: .utility) {
                    let store = try OCRIndexStore()
                    return WorkSnapshot(
                        remaining: try store.pendingSummaryCount(model: model),
                        document: try store.nextPageNeedingSummary(model: model)
                    )
                }.value
                guard generation == currentGeneration else { return }
                remainingRequests = snapshot.remaining
                guard let document = snapshot.document else { break }

                let generated = try await summarize(
                    document,
                    model: model,
                    baseURL: connection.baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
                guard !Task.isCancelled, generation == currentGeneration else { return }

                _ = try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveSummary(
                        for: document.id,
                        title: generated.title,
                        pageNumber: generated.pageNumber,
                        summary: generated.summary,
                        model: model
                    )
                }.value
                NotificationCenter.default.post(name: .photoSummaryDidChange, object: nil)
            }

            try await Task.detached(priority: .utility) {
                try OCRIndexStore().prepareDocuments(model: model)
            }.value

            while !Task.isCancelled, generation == currentGeneration {
                guard let document = try await Task.detached(priority: .utility, operation: {
                    try OCRIndexStore().nextDocumentNeedingSummary(model: model)
                }).value else {
                    break
                }
                let generated = try await summarizeDocument(
                    document,
                    model: model,
                    baseURL: connection.baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
                guard !Task.isCancelled, generation == currentGeneration else { return }
                _ = try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveDocumentSummary(
                        for: document.id,
                        title: generated.title,
                        summary: generated.summary,
                        model: model
                    )
                }.value
                NotificationCenter.default.post(name: .photoSummaryDidChange, object: nil)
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
        baseURL: URL,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaPageSummary {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await OllamaService.shared.summarize(
                    text: document.text,
                    imageName: document.imageName,
                    model: model,
                    baseURL: baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                lastError = error
                guard attempt < 2, shouldRetry(error) else { throw error }
                try await Task.sleep(nanoseconds: attempt == 0 ? 1_000_000_000 : 3_000_000_000)
            }
        }
        throw lastError ?? OllamaServiceError.invalidResponse("The summary request failed.")
    }

    private func summarizeDocument(
        _ document: OCRDocument,
        model: String,
        baseURL: URL,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaDocumentSummary {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await OllamaService.shared.summarizeDocument(
                    pages: document.pages,
                    model: model,
                    baseURL: baseURL,
                    contextTokenLimit: contextTokenLimit,
                    outputTokenLimit: outputTokenLimit
                )
            } catch {
                guard !Task.isCancelled else { throw CancellationError() }
                lastError = error
                guard attempt < 2, shouldRetry(error) else { throw error }
                try await Task.sleep(nanoseconds: attempt == 0 ? 1_000_000_000 : 3_000_000_000)
            }
        }
        throw lastError ?? OllamaServiceError.invalidResponse("The document summary request failed.")
    }

    private func shouldRetry(_ error: Error) -> Bool {
        if let serviceError = error as? OllamaServiceError {
            return serviceError.isRetryable
        }
        guard let urlError = error as? URLError else { return false }
        return switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
             .notConnectedToInternet, .dnsLookupFailed, .resourceUnavailable:
            true
        default:
            false
        }
    }
}
