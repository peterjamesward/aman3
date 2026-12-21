import Foundation

enum LanguageModelProvider {
    static let foundationModelsPreferenceKey = "useAppleFoundationModels"
    static let coreAIQwen3PreferenceKey = "useCoreAIQwen3"
    static let coreAIQwen3ModelBookmarkKey = "coreAIQwen3ModelBookmark"
    static let coreAIQwen3ModelPathKey = "coreAIQwen3ModelPath"
    static let foundationModelIdentifier = "apple-foundation-model-v1"
    static let coreAIQwen3ModelIdentifier = "coreai-qwen3-4b-int4"

    enum Selection: String, Equatable {
        case ollama
        case foundationModels
        case coreAIQwen3
    }

    static func selection(
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool
    ) -> Selection {
        if useCoreAIQwen3 { return .coreAIQwen3 }
        if useFoundationModels { return .foundationModels }
        return .ollama
    }

    static func modelIdentifier(
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool = false,
        ollamaModel: String
    ) -> String {
        switch selection(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3
        ) {
        case .ollama:
            ollamaModel
        case .foundationModels:
            foundationModelIdentifier
        case .coreAIQwen3:
            coreAIQwen3ModelIdentifier
        }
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

    static var coreAIQwen3Available: Bool {
        #if os(macOS)
        if #available(macOS 27.0, *) {
            return UserDefaults.standard.data(forKey: coreAIQwen3ModelBookmarkKey)?.isEmpty == false
        }
        #endif
        return false
    }

    static var coreAIQwen3AvailabilityMessage: String {
        #if os(macOS)
        if #available(macOS 27.0, *) {
            return coreAIQwen3Available
                ? "Qwen3 4B is configured for on-device Core AI inference."
                : "Select an exported Qwen3 4B model folder to use Core AI."
        }
        #endif
        return "Core AI with Qwen3 requires macOS 27 or later."
    }
}

enum TextGenerationService {
    static func summarize(
        text: String,
        imageName: String,
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaPageSummary {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.summarize(text: text, imageName: imageName)
        }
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
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaAlbumSummary {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.summarize(album: album)
        }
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
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> [OllamaKnowledgeEntity] {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.extractKnowledgeEntities(
                text: text,
                imageName: imageName
            )
        }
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
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> OllamaQuestionAnswer {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.answerQuestion(
                question,
                using: pages,
                draftingInstructions: draftingInstructions
            )
        }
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
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> String {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.generateKnowledgeFacts(for: entry)
        }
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
        useCoreAIQwen3: Bool = false,
        model: String,
        baseURL: URL?,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async throws -> String {
        if useCoreAIQwen3 {
            guard #available(macOS 27.0, *) else {
                throw FoundationModelServiceError.unavailable(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage
                )
            }
            return try await CoreAIQwen3Service.generateProductAbstract(cards: cards)
        }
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
