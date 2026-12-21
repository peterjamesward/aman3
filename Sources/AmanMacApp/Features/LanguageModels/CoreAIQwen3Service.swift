import CoreAILanguageModels
import Foundation
import FoundationModels

@available(macOS 27.0, *)
enum CoreAIQwen3Service {
    static func prepare() async throws {
        _ = try await CoreAIQwen3ModelStore.shared.model()
    }

    static func unload() async {
        await CoreAIQwen3ModelStore.shared.unload()
    }

    static func test() async throws -> String {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        let session = LanguageModelSession(
            model: model,
            dynamicInstructions: Instructions {
                "Summarize the supplied text in one concise sentence."
            }
        )
        let response = try await session.respond(to: """
            Text: The unit left the harbour at dawn. Heavy fog delayed the convoy until midday.
            """)
        let result = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else {
            throw FoundationModelServiceError.invalidResponse("Qwen3 returned an empty test response.")
        }
        return result
    }

    static func summarize(text: String, imageName: String) async throws -> OllamaPageSummary {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.summarize(
            text: text,
            imageName: imageName,
            using: model
        )
    }

    static func summarize(album: OCRAlbum) async throws -> OllamaAlbumSummary {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.summarize(album: album, using: model)
    }

    static func extractKnowledgeEntities(
        text: String,
        imageName: String
    ) async throws -> [OllamaKnowledgeEntity] {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.extractKnowledgeEntities(
            text: text,
            imageName: imageName,
            using: model
        )
    }

    static func answerQuestion(
        _ question: String,
        using pages: [OCRSearchDocument],
        draftingInstructions: String
    ) async throws -> OllamaQuestionAnswer {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.answerQuestion(
            question,
            using: pages,
            draftingInstructions: draftingInstructions,
            languageModel: model
        )
    }

    static func generateKnowledgeFacts(for entry: KnowledgeBaseEntry) async throws -> String {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.generateKnowledgeFacts(for: entry, using: model)
    }

    static func generateProductAbstract(cards: [ProductContentCard]) async throws -> String {
        let model = try await CoreAIQwen3ModelStore.shared.model()
        return try await FoundationModelService.generateProductAbstract(cards: cards, using: model)
    }
}

@available(macOS 27.0, *)
private actor CoreAIQwen3ModelStore {
    static let shared = CoreAIQwen3ModelStore()

    private var loadedBookmark: Data?
    private var loadedModel: CoreAILanguageModel?
    private var accessedURL: URL?

    func model() async throws -> CoreAILanguageModel {
        guard let bookmark = UserDefaults.standard.data(
            forKey: LanguageModelProvider.coreAIQwen3ModelBookmarkKey
        ), !bookmark.isEmpty else {
            throw FoundationModelServiceError.unavailable(
                "Choose an exported Qwen3 4B model folder in Settings > Language models."
            )
        }
        if loadedBookmark == bookmark, let loadedModel {
            return loadedModel
        }

        releaseModel()
        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw FoundationModelServiceError.unavailable(
                "The selected Qwen3 folder is no longer accessible. Select it again in Settings > Language models. \(error.localizedDescription)"
            )
        }

        guard url.startAccessingSecurityScopedResource() else {
            throw FoundationModelServiceError.unavailable(
                "The selected Qwen3 folder could not be opened. Select it again in Settings > Language models."
            )
        }

        do {
            let model = try await CoreAILanguageModel(resourcesAt: url, mode: .lazy)
            var activeBookmark = bookmark
            if isStale {
                activeBookmark = try url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                UserDefaults.standard.set(
                    activeBookmark,
                    forKey: LanguageModelProvider.coreAIQwen3ModelBookmarkKey
                )
            }
            loadedBookmark = activeBookmark
            loadedModel = model
            accessedURL = url
            return model
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    func unload() {
        releaseModel()
    }

    private func releaseModel() {
        loadedModel?.unload()
        accessedURL?.stopAccessingSecurityScopedResource()
        loadedBookmark = nil
        loadedModel = nil
        accessedURL = nil
    }
}
