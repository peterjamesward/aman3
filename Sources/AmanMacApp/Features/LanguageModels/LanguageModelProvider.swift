import Foundation

enum LanguageModelProvider {
    static let foundationModelsPreferenceKey = "useAppleFoundationModels"
    static let foundationModelIdentifier = "apple-foundation-model-v1"

    static func modelIdentifier(
        useFoundationModels: Bool,
        ollamaModel: String
    ) -> String {
        useFoundationModels ? foundationModelIdentifier : ollamaModel
    }

    static var foundationModelsAvailable: Bool {
        if #available(macOS 26.0, *) {
            return FoundationModelService.isAvailable
        }
        return false
    }

    static var foundationModelsAvailabilityMessage: String {
        if #available(macOS 26.0, *) {
            return FoundationModelService.availabilityMessage
        }
        return "Apple Foundation Models requires macOS 26 or later."
    }
}

enum TextGenerationService {
    static func summarize(
        text: String,
        imageName: String,
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaPageSummary {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.summarize(text: text, imageName: imageName)
        }
        return try await OllamaService.shared.summarize(
            text: text,
            imageName: imageName,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    static func summarizeAlbum(
        album: OCRAlbum,
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaAlbumSummary {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.summarize(album: album)
        }
        return try await OllamaService.shared.summarizeAlbum(
            album: album,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    static func extractKnowledgeEntities(
        text: String,
        imageName: String,
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> [OllamaKnowledgeEntity] {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.extractKnowledgeEntities(
                text: text,
                imageName: imageName
            )
        }
        return try await OllamaService.shared.extractKnowledgeEntities(
            text: text,
            imageName: imageName,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    static func answerQuestion(
        _ question: String,
        using pages: [OCRSearchDocument],
        draftingInstructions: String,
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaQuestionAnswer {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.answerQuestion(
                question,
                using: pages,
                draftingInstructions: draftingInstructions
            )
        }
        return try await OllamaService.shared.answerQuestion(
            question,
            using: pages,
            draftingInstructions: draftingInstructions,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    static func generateKnowledgeFacts(
        for entry: KnowledgeBaseEntry,
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> String {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.generateKnowledgeFacts(for: entry)
        }
        return try await OllamaService.shared.generateKnowledgeFacts(
            for: entry,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    static func generateProductAbstract(
        cards: [ProductContentCard],
        useFoundationModels: Bool,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> String {
        if useFoundationModels {
            guard #available(macOS 26.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.foundationModelsAvailabilityMessage
                )
            }
            return try await FoundationModelService.generateProductAbstract(cards: cards)
        }
        return try await OllamaService.shared.generateProductAbstract(
            cards: cards,
            model: model,
            baseURL: try requireOllamaURL(baseURL),
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    private static func requireOllamaURL(_ baseURL: URL?) throws -> URL {
        guard let baseURL else {
            throw OllamaServiceError.invalidResponse("Connect to Ollama before generating content.")
        }
        return baseURL
    }
}
