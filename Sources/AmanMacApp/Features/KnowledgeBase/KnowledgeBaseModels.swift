import Foundation
import CryptoKit

enum KnowledgeEntityType: String, Codable, CaseIterable, Identifiable, Sendable {
    case person
    case place
    case thing
    case event
    case concept
    case organization
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .person: "Person"
        case .place: "Place"
        case .thing: "Thing"
        case .event: "Event"
        case .concept: "Concept"
        case .organization: "Organization"
        case .other: "Other"
        }
    }

    static func canonicalType(from value: String) -> KnowledgeEntityType {
        switch value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
        {
        case "person", "people", "human", "individual":
            .person
        case "place", "location", "city", "country", "region", "site":
            .place
        case "event", "occasion", "meeting", "date":
            .event
        case "concept", "idea", "topic", "legislation", "law", "policy", "position":
            .concept
        case "organization", "organisation", "institution", "company", "government", "agency":
            .organization
        case "thing", "object", "artifact", "identifier", "publication", "document", "record":
            .thing
        default:
            .other
        }
    }

    static func observedType(from value: String) -> String? {
        let normalized = value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    static func decodeStoredTypes(_ value: String) -> [KnowledgeEntityType] {
        let types = Set(value.split(separator: "|").map {
            canonicalType(from: String($0))
        })
        return ordered(types.isEmpty ? [.other] : types)
    }

    static func encodeStoredTypes(_ types: Set<KnowledgeEntityType>) -> String {
        ordered(types).map(\.rawValue).joined(separator: "|")
    }

    static func ordered(_ types: Set<KnowledgeEntityType>) -> [KnowledgeEntityType] {
        allCases.filter(types.contains)
    }
}

enum KnowledgeEntityName {
    static func canonical(_ value: String) -> (title: String, key: String)? {
        let scalars = Array(value.unicodeScalars)
        let punctuationRemoved = String(String.UnicodeScalarView(scalars.filter {
            !CharacterSet.punctuationCharacters.contains($0)
        }))
        let titleScalars = scalars.enumerated().filter { index, scalar in
            guard CharacterSet.punctuationCharacters.contains(scalar) else { return true }
            guard isNumericRangeDash(scalar),
                  index > 0,
                  index + 1 < scalars.count else { return false }
            return CharacterSet.decimalDigits.contains(scalars[index - 1])
                && CharacterSet.decimalDigits.contains(scalars[index + 1])
        }.map(\.element)
        let title = String(String.UnicodeScalarView(titleScalars))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let digitsOnlyCandidate = punctuationRemoved.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0)
        }
        var numericCandidate = digitsOnlyCandidate
        if value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("+."),
           numericCandidate.first == "+" {
            numericCandidate.removeFirst()
        }
        guard !title.isEmpty,
              !numericCandidate.isEmpty,
              !numericCandidate.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) else {
            return nil
        }
        let key = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        return (title, key)
    }

    private static func isNumericRangeDash(_ scalar: Unicode.Scalar) -> Bool {
        [0x002D, 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015].contains(scalar.value)
    }
}

struct OllamaKnowledgeEntity: Codable, Hashable, Sendable {
    let title: String
    let type: KnowledgeEntityType
    let observedType: String

    init(title: String, type: KnowledgeEntityType, observedType: String? = nil) {
        self.title = title
        self.type = type
        self.observedType = KnowledgeEntityType.observedType(from: observedType ?? type.rawValue)
            ?? type.rawValue
    }
}

struct KnowledgeBaseEntry: Identifiable, Sendable {
    let id: String
    let title: String
    var types: [KnowledgeEntityType]
    var observedTypes: [String]
    var citations: [OCRSearchDocument]

    var typeDescription: String {
        let labels = observedTypes.isEmpty ? types.map(\.title) : observedTypes.map(\.capitalized)
        return labels.joined(separator: " or ")
    }
}

enum KnowledgeFactsSource {
    static func signature(for entry: KnowledgeBaseEntry) -> String {
        let pages = entry.citations.sorted { $0.id < $1.id }.map { page in
            [
                page.id,
                page.hierarchy.joined(separator: " › "),
                page.summaryTitle ?? "",
                page.text
            ].joined(separator: "\n")
        }
        let source = ([entry.id, entry.title, entry.observedTypes.sorted().joined(separator: ",")] + pages)
            .joined(separator: "\u{0}")
        return SHA256.hash(data: Data(source.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func promptContent(for entry: KnowledgeBaseEntry) -> String {
        entry.citations.sorted { $0.id < $1.id }.enumerated().map { index, page in
            let title = page.summaryTitle ?? "Item \(page.albumPosition + 1)"
            let location = page.hierarchy.joined(separator: " › ")
            return """
            [Source \(index + 1): \(title)]
            Archive location: \(location)
            OCR text:
            \(page.text)
            """
        }
        .joined(separator: "\n\n")
    }
}

enum OllamaKnowledgeExtraction {
    private struct Payload: Decodable {
        struct Entity: Decodable {
            let title: String?
            let name: String?
            let type: String?
        }

        let entities: [Entity]
    }

    static func parse(_ content: String) throws -> [OllamaKnowledgeEntity] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let json: String
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start <= end {
            json = String(trimmed[start...end])
        } else {
            json = trimmed
        }
        let payload = try JSONDecoder().decode(Payload.self, from: Data(json.utf8))
        return payload.entities.compactMap { entity in
            guard let rawTitle = entity.title ?? entity.name,
                  let rawType = entity.type,
                  let observedType = KnowledgeEntityType.observedType(from: rawType) else { return nil }
            guard let name = KnowledgeEntityName.canonical(rawTitle) else { return nil }
            return OllamaKnowledgeEntity(
                title: String(name.title.prefix(150)),
                type: KnowledgeEntityType.canonicalType(from: rawType),
                observedType: observedType
            )
        }
    }
}
