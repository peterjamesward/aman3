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

    func resume(forceRestart: Bool = false) {
        if !forceRestart, workerTask != nil || problem != nil {
            Task { await refreshRemaining() }
            return
        }

        generation += 1
        let currentGeneration = generation
        workerTask?.cancel()
        workerTask = nil
        problem = nil

        guard FoundationModelService.isAvailable else {
            isRunning = false
            problem = FoundationModelService.availabilityMessage
            Task { await refreshRemaining() }
            return
        }

        workerTask = Task {
            await processQueue(generation: currentGeneration)
        }
    }

    func refreshRemaining() async {
        do {
            remainingRequests = try await Task.detached(priority: .utility) {
                let store = try OCRIndexStore()
                let model = FoundationModelService.modelIdentifier
                return try store.pendingSummaryCount(model: model)
                    + store.pendingKnowledgeCount(model: model)
            }.value
        } catch {
            problem = error.localizedDescription
        }
    }

    func stopAndWait() async {
        generation += 1
        let task = workerTask
        task?.cancel()
        await task?.value
        workerTask = nil
        isRunning = false
    }

    private func processQueue(generation currentGeneration: Int) async {
        isRunning = true
        var currentOperation = "Checking pending archive work"
        var failedRequestCount = 0
        var firstFailure: String?
        defer {
            if generation == currentGeneration {
                isRunning = false
                workerTask = nil
            }
        }

        do {
            await refreshRemaining()
            let model = FoundationModelService.modelIdentifier
            var skippedPageSummaries = 0

            while !Task.isCancelled, generation == currentGeneration {
                currentOperation = "Finding items to summarize"
                let snapshot = try await Task.detached(priority: .utility) {
                    let store = try OCRIndexStore()
                    return WorkSnapshot(
                        remaining: try store.pendingSummaryCount(model: model)
                            + store.pendingKnowledgeCount(model: model),
                        page: try store.nextPageNeedingSummary(model: model, skipping: skippedPageSummaries)
                    )
                }.value
                guard generation == currentGeneration else { return }
                remainingRequests = snapshot.remaining
                guard let page = snapshot.page else { break }

                currentOperation = "Summarizing \(sourceLocation(for: page))"
                let generated: PageSummary
                do {
                    generated = try await FoundationModelService.summarize(
                        text: page.text,
                        imageName: page.imageName
                    )
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedPageSummaries += 1
                    failedRequestCount += 1
                    if firstFailure == nil {
                        firstFailure = "\(currentOperation) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }

                currentOperation = "Saving summary for \(sourceLocation(for: page))"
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
                currentOperation = "Finding albums to summarize"
                guard let album = try await Task.detached(priority: .utility, operation: {
                    try OCRIndexStore().nextAlbumNeedingSummary(
                        model: model,
                        skipping: skippedAlbumSummaries
                    )
                }).value else {
                    break
                }
                currentOperation = "Summarizing album \(album.name)"
                let generated: AlbumSummary
                do {
                    generated = try await FoundationModelService.summarize(album: album)
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedAlbumSummaries += 1
                    failedRequestCount += 1
                    if firstFailure == nil {
                        firstFailure = "\(currentOperation) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }
                currentOperation = "Saving summary for album \(album.name)"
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
                currentOperation = "Finding items for knowledge extraction"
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

                currentOperation = "Extracting knowledge from \(sourceLocation(for: page))"
                let entities: [KnowledgeEntity]
                do {
                    entities = try await FoundationModelService.extractKnowledgeEntities(
                        text: page.text,
                        imageName: page.imageName
                    )
                } catch {
                    guard !Task.isCancelled, generation == currentGeneration else { return }
                    if isModelUnavailable(error) { throw error }
                    skippedKnowledgeExtractions += 1
                    failedRequestCount += 1
                    if firstFailure == nil {
                        firstFailure = "\(currentOperation) failed: \(error.localizedDescription)"
                    }
                    continue
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }

                currentOperation = "Saving knowledge from \(sourceLocation(for: page))"
                try await Task.detached(priority: .utility) {
                    try OCRIndexStore().saveKnowledgeEntities(entities, for: page.id, model: model)
                }.value
                NotificationCenter.default.post(name: .knowledgeBaseDidChange, object: nil)
            }

            if failedRequestCount > 0 {
                problem = """
                Skipped \(failedRequestCount) model task\(failedRequestCount == 1 ? "" : "s"); they remain pending. \
                First failure: \(firstFailure ?? "Unknown model-processing error.")
                """
            }
        } catch {
            if generation == currentGeneration, !Task.isCancelled {
                problem = "\(currentOperation) failed: \(error.localizedDescription)"
            }
        }

        guard generation == currentGeneration else { return }
        await refreshRemaining()
    }

    private func isModelUnavailable(_ error: Error) -> Bool {
        guard let serviceError = error as? FoundationModelServiceError else { return false }
        if case .unavailable = serviceError { return true }
        return false
    }

    private func sourceLocation(for page: OCRSearchDocument) -> String {
        let hierarchy = page.hierarchy.joined(separator: " › ")
        return hierarchy.isEmpty ? page.imageName : "\(hierarchy) / \(page.imageName)"
    }
}
