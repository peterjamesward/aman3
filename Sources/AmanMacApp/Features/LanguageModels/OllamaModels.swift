import Foundation

enum OllamaTokenLimit {
    static let minimum = 4 * 1_024
    static let maximum = 256 * 1_024
    static let step = 4 * 1_024
    static let defaultContext = 256 * 1_024
    static let defaultOutput = 4 * 1_024
}

enum OllamaAnswerLimit {
    static let maxWords = 300
    static let maxOutputTokens = 2 * 1_024

    static func apply(to answer: String) -> String {
        let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        var wordCount = 0
        var isInsideWord = false

        for index in answer.indices {
            guard !answer[index].isWhitespace else {
                isInsideWord = false
                continue
            }
            guard !isInsideWord else { continue }

            wordCount += 1
            if wordCount > maxWords {
                return String(answer[..<index])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            isInsideWord = true
        }

        return answer
    }
}

struct OllamaQuestionAnswer: Sendable {
    let title: String
    let answer: String
    let citations: [Citation]

    enum CitationStyle: String, CaseIterable, Identifiable, Sendable {
        case albumTitle
        case albumAndPageTitle
        case documentAlbumAndAuthor

        var id: String { rawValue }

        var title: String {
            switch self {
            case .albumTitle:
                "Album title only"
            case .albumAndPageTitle:
                "Album title + page title"
            case .documentAlbumAndAuthor:
                "Document + album + author"
            }
        }
    }

    struct Citation: Decodable, Sendable {
        let resultNumber: Int
        let pageTitle: String

        private enum CodingKeys: String, CodingKey {
            case resultNumber = "result_number"
            case pageTitle = "page_title"
        }
    }

    struct CitedPage: Identifiable, Sendable {
        let page: OCRSearchDocument
        let title: String

        var id: String { page.id }
        var albumTitle: String { page.hierarchy.last ?? "Unknown album" }

        func formattedCitation(for style: CitationStyle) -> String {
            let lines: [String]
            switch style {
            case .albumTitle:
                lines = [albumTitle]
            case .albumAndPageTitle:
                lines = [albumTitle, title]
            case .documentAlbumAndAuthor:
                lines = [title, albumTitle, page.possibleAuthor]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            return lines.joined(separator: "\n")
        }
    }

    func citedPages(from pages: [OCRSearchDocument]) -> [CitedPage] {
        var resolved: [CitedPage] = []
        for citation in citations {
            guard citation.resultNumber > 0, citation.resultNumber <= pages.count else { continue }
            let page = pages[citation.resultNumber - 1]
            guard !resolved.contains(where: { $0.id == page.id }) else { continue }
            let storedTitle = page.summaryTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let generatedTitle = citation.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            resolved.append(CitedPage(
                page: page,
                title: !storedTitle.isEmpty ? storedTitle : (generatedTitle.isEmpty ? "Untitled item" : generatedTitle)
            ))
        }
        return resolved
    }

    static func parse(
        _ content: String,
        allowingTruncatedJSON: Bool = false
    ) throws -> OllamaQuestionAnswer {
        struct Response: Decodable {
            let title: String?
            let answer: String
            let citations: [Citation]

            private enum CodingKeys: String, CodingKey {
                case title
                case answer
                case citations = "cited_pages"
            }
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: Data(content.utf8))
        } catch {
            if allowingTruncatedJSON,
               let answer = partialStringField("answer", in: content) {
                let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !answer.isEmpty else {
                    throw OllamaServiceError.invalidResponse("Ollama returned an empty answer.")
                }
                return OllamaQuestionAnswer(
                    title: normalizedTitle(partialStringField("title", in: content)),
                    answer: OllamaAnswerLimit.apply(to: answer),
                    citations: completeCitations(in: content)
                )
            }
            throw OllamaServiceError.invalidResponse(
                "Expected question-answer JSON with an answer and cited result numbers."
            )
        }

        let answer = response.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else {
            throw OllamaServiceError.invalidResponse("Ollama returned an empty answer.")
        }
        return OllamaQuestionAnswer(
            title: normalizedTitle(response.title),
            answer: OllamaAnswerLimit.apply(to: answer),
            citations: response.citations
        )
    }

    private static func normalizedTitle(_ title: String?) -> String {
        let trimmedTitle = (title ?? "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        let words = trimmedTitle.split(whereSeparator: \.isWhitespace).prefix(8)
        let normalized = words.joined(separator: " ")
        return normalized.isEmpty ? "Answer" : normalized
    }

    private static func partialStringField(_ field: String, in content: String) -> String? {
        let bytes = Array(content.utf8)
        guard let valueStart = fieldValueStart(field, in: bytes),
              bytes[valueStart] == 34,
              let valueEnd = stringEnd(startingAt: valueStart, in: bytes) else {
            return nil
        }
        return try? JSONDecoder().decode(
            String.self,
            from: Data(bytes[valueStart...valueEnd])
        )
    }

    private static func completeCitations(in content: String) -> [Citation] {
        let bytes = Array(content.utf8)
        guard let valueStart = fieldValueStart("cited_pages", in: bytes),
              bytes[valueStart] == 91 else {
            return []
        }

        var citations: [Citation] = []
        var index = valueStart + 1
        while index < bytes.count {
            while index < bytes.count,
                  bytes[index] == 32 || bytes[index] == 9 || bytes[index] == 10 ||
                    bytes[index] == 13 || bytes[index] == 44 {
                index += 1
            }
            guard index < bytes.count, bytes[index] == 123,
                  let valueEnd = balancedValueEnd(startingAt: index, in: bytes) else {
                break
            }
            if let citation = try? JSONDecoder().decode(
                Citation.self,
                from: Data(bytes[index...valueEnd])
            ) {
                citations.append(citation)
            }
            index = valueEnd + 1
        }
        return citations
    }

    private static func fieldValueStart(_ field: String, in bytes: [UInt8]) -> Int? {
        var index = 0
        while index < bytes.count {
            guard bytes[index] == 34,
                  let keyEnd = stringEnd(startingAt: index, in: bytes) else {
                index += 1
                continue
            }
            let key = try? JSONDecoder().decode(
                String.self,
                from: Data(bytes[index...keyEnd])
            )
            var valueStart = keyEnd + 1
            while valueStart < bytes.count,
                  bytes[valueStart] == 32 || bytes[valueStart] == 9 ||
                    bytes[valueStart] == 10 || bytes[valueStart] == 13 {
                valueStart += 1
            }
            if key == field, valueStart < bytes.count, bytes[valueStart] == 58 {
                valueStart += 1
                while valueStart < bytes.count,
                      bytes[valueStart] == 32 || bytes[valueStart] == 9 ||
                        bytes[valueStart] == 10 || bytes[valueStart] == 13 {
                    valueStart += 1
                }
                return valueStart
            }
            index = keyEnd + 1
        }
        return nil
    }

    private static func stringEnd(startingAt start: Int, in bytes: [UInt8]) -> Int? {
        var index = start + 1
        while index < bytes.count {
            if bytes[index] == 92 {
                index += 2
            } else if bytes[index] == 34 {
                return index
            } else {
                index += 1
            }
        }
        return nil
    }

    private static func balancedValueEnd(startingAt start: Int, in bytes: [UInt8]) -> Int? {
        var expectedClosers: [UInt8] = []
        var index = start
        while index < bytes.count {
            switch bytes[index] {
            case 34:
                guard let end = stringEnd(startingAt: index, in: bytes) else { return nil }
                index = end
            case 123:
                expectedClosers.append(125)
            case 91:
                expectedClosers.append(93)
            case 125, 93:
                guard expectedClosers.popLast() == bytes[index] else { return nil }
                if expectedClosers.isEmpty { return index }
            default:
                break
            }
            index += 1
        }
        return nil
    }
}

struct OllamaModel: Decodable, Hashable, Identifiable, Sendable {
    static let preferredSummarizationModelName = "deepseek-v4.1-flash:cloud"

    let name: String
    let capabilities: [String]?
    let remoteHost: String?

    var id: String { name }

    var isCloud: Bool {
        remoteHost != nil || name.lowercased().hasSuffix(":cloud")
    }

    var supportsSummarization: Bool {
        guard let capabilities else { return true }
        return capabilities.contains("completion") || capabilities.contains("chat")
    }

    static func preferredSummarizationModel(in models: [OllamaModel]) -> String {
        if models.contains(where: { $0.name == preferredSummarizationModelName }) {
            return preferredSummarizationModelName
        }
        return models.first(where: { !$0.isCloud })?.name ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case capabilities
        case remoteHost = "remote_host"
    }
}

struct OllamaConnection: Sendable {
    let baseURL: URL
    let models: [OllamaModel]
}

struct OllamaPageSummary: Decodable, Sendable {
    let title: String
    let summary: String
    let possibleAuthor: String?

    static func parse(_ content: String) throws -> OllamaPageSummary {
        if let decoded = try? JSONDecoder().decode(Self.self, from: Data(content.utf8)) {
            return decoded
        }

        var title: String?
        var summaryLines: [String] = []
        var possibleAuthor: String?
        var currentField: String?
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if currentField == "summary" { summaryLines.append("") }
                continue
            }
            if let separator = trimmed.firstIndex(of: ":") {
                let key = trimmed[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(trimmed[trimmed.index(after: separator)...])
                    .trimmingCharacters(in: .whitespaces)
                switch key {
                case "title":
                    title = value
                    currentField = "title"
                    continue
                case "summary":
                    summaryLines = [value]
                    currentField = "summary"
                    continue
                case "possible author":
                    possibleAuthor = value
                    currentField = "possible author"
                    continue
                default:
                    break
                }
            }
            if currentField == "summary" {
                summaryLines.append(trimmed)
            }
        }

        let parsedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedSummary = summaryLines.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !parsedTitle.isEmpty, !parsedSummary.isEmpty else {
            throw OllamaServiceError.invalidResponse(
                "Expected item summary JSON or labeled Title: and Summary: fields."
            )
        }
        let parsedAuthor = possibleAuthor?.trimmingCharacters(in: .whitespacesAndNewlines)
        return OllamaPageSummary(
            title: parsedTitle,
            summary: parsedSummary,
            possibleAuthor: parsedAuthor.flatMap {
                $0.isEmpty || $0.localizedCaseInsensitiveCompare("unknown") == .orderedSame ? nil : $0
            }
        )
    }
}

struct OllamaAlbumSummary: Decodable, Sendable {
    let summary: String

    static func parse(_ content: String) throws -> OllamaAlbumSummary {
        struct JSONFields: Decodable {
            let summary: String?
            let answer: String?
        }
        if let decoded = try? JSONDecoder().decode(JSONFields.self, from: Data(content.utf8)) {
            for candidate in [decoded.summary, decoded.answer].compactMap({ $0 }) {
                if !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return OllamaAlbumSummary(summary: candidate)
                }
            }
        }

        var summaryLines: [String] = []
        var currentField: String?
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if currentField == "summary" { summaryLines.append("") }
                continue
            }
            if let separator = trimmed.firstIndex(of: ":") {
                let key = trimmed[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(trimmed[trimmed.index(after: separator)...])
                    .trimmingCharacters(in: .whitespaces)
                switch key {
                case "summary":
                    summaryLines = [value]
                    currentField = "summary"
                    continue
                default:
                    break
                }
            }
            if currentField == "summary" {
                summaryLines.append(trimmed)
            }
        }

        let parsedSummary = summaryLines.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !parsedSummary.isEmpty else {
            throw OllamaServiceError.invalidResponse(
                "Expected album summary JSON or labeled Summary: text."
            )
        }
        return OllamaAlbumSummary(summary: parsedSummary)
    }
}

enum OllamaServiceError: LocalizedError {
    case invalidURL(String)
    case executableNotFound
    case couldNotStart(String)
    case unreachable(String)
    case invalidResponse(String)
    case httpFailure(statusCode: Int, message: String)
    case noSummarizationModels

    var isRetryable: Bool {
        switch self {
        case .unreachable:
            true
        case .httpFailure(let statusCode, _):
            statusCode == 429 || statusCode >= 500
        default:
            false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidURL(let value):
            "The Ollama URL “\(value)” is invalid. Enter a URL such as http://127.0.0.1:11434."
        case .executableNotFound:
            "Ollama is not responding and the Ollama executable could not be found. Install Ollama or start it manually."
        case .couldNotStart(let message):
            "Ollama could not be started: \(message)"
        case .unreachable(let message):
            "Could not connect to Ollama. \(message)"
        case .invalidResponse(let message):
            "Ollama returned an invalid response: \(message)"
        case .httpFailure(let statusCode, let message):
            "Ollama returned HTTP \(statusCode). \(message)"
        case .noSummarizationModels:
            "Ollama is connected, but no text-generation models are installed. Install a model that supports text generation."
        }
    }
}

enum ProductAbstractPrompt {
    static func context(cards: [ProductContentCard]) -> String {
        let embeddedElements = cards.enumerated().map { index, productCard in
            let card = productCard.card
            var metadata = [
                "Element \(index + 1):",
                "Type: \(card.origin.title)",
                "Title: \(card.title)"
            ]
            append("Context", card.context, to: &metadata)
            append("Search term", card.searchTerm, to: &metadata)
            append("Question", card.question, to: &metadata)
            append("User notes", productCard.notes, to: &metadata)

            let sources = card.citations.map { citation in
                citation.location.isEmpty
                    ? citation.title
                    : "\(citation.title) - \(citation.location)"
            }
            append("Sources", sources.isEmpty ? nil : sources.joined(separator: "; "), to: &metadata)
            return metadata.joined(separator: "\n")
        }.joined(separator: "\n\n")

        return "Embedded element context:\n\(embeddedElements)"
    }

    private static func append(_ label: String, _ value: String?, to lines: inout [String]) {
        guard let value else { return }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else { return }
        lines.append("\(label): \(trimmedValue)")
    }
}
