import Foundation

enum ProductCitationLocality: String, CaseIterable, Identifiable, Hashable {
    case block
    case section
    case chapter
    case end

    var id: String { rawValue }

    var title: String {
        switch self {
        case .block: "Citation at block end"
        case .section: "Citation at section end"
        case .chapter: "Citation at chapter end"
        case .end: "Citation at document end"
        }
    }
}

enum ProductCitationDetailLevel: String, CaseIterable, Identifiable, Hashable {
    case albumTitle
    case documentAndAlbum
    case documentAuthorAndAlbum

    var id: String { rawValue }

    var title: String {
        switch self {
        case .albumTitle: "Cite: Folder title only"
        case .documentAndAlbum: "Cite: Document title and folder"
        case .documentAuthorAndAlbum: "Cite: Document title, author if known, folder"
        }
    }

    func citationText(for citation: ContentCard.Citation) -> String {
        let album = citation.albumTitle?.nonEmptyCitationValue
            ?? citation.location.split(separator: "›").last.flatMap {
                String($0).nonEmptyCitationValue
            }
            ?? "Unknown album"
        let title = citation.title.citationValue
        let author = citation.author?.nonEmptyCitationValue
        switch self {
        case .albumTitle:
            return album
        case .documentAndAlbum:
            return "\(title) — \(album)"
        case .documentAuthorAndAlbum:
            if let author {
                return "\(title), \(author) — \(album)"
            }
            return "\(title) — \(album)"
        }
    }
}

extension String {
    var nonEmptyCitationValue: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var citationValue: String {
        nonEmptyCitationValue ?? "Untitled"
    }
}

struct ProductCitationFootnotes {
    private(set) var definitions: [String: [String]] = [:]
    private var ids: [String: [String: String]] = [:]
    private var nextNumber = 1

    mutating func references(
        for citations: [ContentCard.Citation],
        detailLevel: ProductCitationDetailLevel,
        scope: String
    ) -> [String] {
        var seen = Set<String>()
        var references: [String] = []
        for citation in citations {
            let text = detailLevel.citationText(for: citation)
            let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard seen.insert(key).inserted else { continue }
            if let id = ids[scope]?[key] {
                references.append("[^\(id)]")
            } else {
                let id = "citation-\(nextNumber)"
                nextNumber += 1
                ids[scope, default: [:]][key] = id
                definitions[scope, default: []].append("[^\(id)]: \(text)")
                references.append("[^\(id)]")
            }
        }
        return references
    }
}
