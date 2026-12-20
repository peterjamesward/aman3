import Foundation

struct PhotoFolderSummary: Identifiable, Sendable {
    let id: String
    let name: String
    let photoCount: Int
}

struct PhotoImportProgress: Sendable {
    let completed: Int
    let total: Int
    let detail: String
    let downloadFraction: Double?

    var fractionCompleted: Double {
        guard total > 0 else { return 1 }
        return min(1, (Double(completed) + (downloadFraction ?? 0)) / Double(total))
    }
}

struct OCRSearchDocument: Codable, Identifiable, Sendable {
    let id: String
    let sourceAssetIdentifier: String
    let imageName: String
    let hierarchy: [String]
    let hierarchyIdentifiers: [String]
    let albumPosition: Int
    let archiveFields: ArchiveAlbumFields
    let text: String
    let textBlocks: [OCRTextBlock]
    let importedAt: Date
    var creationDate: Date? = nil
    var summaryTitle: String? = nil
    var summaryText: String? = nil
    var possibleAuthor: String? = nil
    var summaryModel: String? = nil
    var summaryPromptVersion: Int? = nil
    var imageNote: String? = nil
}

extension OCRSearchDocument {
    private enum CodingKeys: String, CodingKey {
        case id
        case sourceAssetIdentifier
        case imageName
        case hierarchy
        case hierarchyIdentifiers
        case albumPosition
        case archiveFields
        case text
        case textBlocks
        case importedAt
        case creationDate
        case summaryTitle
        case summaryText
        case possibleAuthor
        case summaryModel
        case summaryPromptVersion
        case imageNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hierarchy = try container.decode([String].self, forKey: .hierarchy)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            sourceAssetIdentifier: try container.decode(String.self, forKey: .sourceAssetIdentifier),
            imageName: try container.decode(String.self, forKey: .imageName),
            hierarchy: hierarchy,
            hierarchyIdentifiers: try container.decodeIfPresent([String].self, forKey: .hierarchyIdentifiers)
                ?? hierarchy,
            albumPosition: try container.decodeIfPresent(Int.self, forKey: .albumPosition) ?? 0,
            archiveFields: try container.decodeIfPresent(ArchiveAlbumFields.self, forKey: .archiveFields)
                ?? ArchiveAlbumFields.parse(hierarchy.last ?? ""),
            text: try container.decode(String.self, forKey: .text),
            textBlocks: try container.decodeIfPresent([OCRTextBlock].self, forKey: .textBlocks) ?? [],
            importedAt: try container.decode(Date.self, forKey: .importedAt),
            creationDate: try container.decodeIfPresent(Date.self, forKey: .creationDate),
            summaryTitle: try container.decodeIfPresent(String.self, forKey: .summaryTitle),
            summaryText: try container.decodeIfPresent(String.self, forKey: .summaryText),
            possibleAuthor: try container.decodeIfPresent(String.self, forKey: .possibleAuthor),
            summaryModel: try container.decodeIfPresent(String.self, forKey: .summaryModel),
            summaryPromptVersion: try container.decodeIfPresent(Int.self, forKey: .summaryPromptVersion),
            imageNote: try container.decodeIfPresent(String.self, forKey: .imageNote)
        )
    }
}

struct ArchiveAlbumFields: Codable, Hashable, Sendable {
    let code: String?
    let series: String?
    let piece: String?
    let item: String?

    static func parse(_ albumName: String) -> ArchiveAlbumFields {
        let parts = albumName
            .split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3,
              let separator = parts[0].firstIndex(where: \.isWhitespace) else {
            return ArchiveAlbumFields(code: nil, series: nil, piece: nil, item: nil)
        }

        let code = String(parts[0][..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
        let series = String(parts[0][separator...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !series.isEmpty, !parts[1].isEmpty, !parts[2].isEmpty else {
            return ArchiveAlbumFields(code: nil, series: nil, piece: nil, item: nil)
        }

        return ArchiveAlbumFields(code: code, series: series, piece: parts[1], item: parts[2])
    }
}

struct OCRTextBlock: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let text: String
    let bounds: NormalizedBounds
}

struct NormalizedBounds: Codable, Hashable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct OCRSearchResult: Identifiable, Sendable {
    var id: String { document.id }
    let document: OCRSearchDocument
    let snippet: String
}

struct OCRAlbum: Identifiable, Sendable {
    let id: String
    let name: String
    let pages: [OCRSearchDocument]
}

struct BrowseNode: Hashable, Identifiable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case folder
        case album
    }

    let id: String
    let parentID: String?
    let name: String
    let kind: Kind
    let photoCount: Int
    let hierarchy: [String]
    let children: [BrowseNode]?

    static func matchesAlbumPrefix(_ albumName: String, prefix: String) -> Bool {
        let prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty
            || albumName.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil
    }

    func filteringAlbums(byPrefix prefix: String) -> BrowseNode? {
        let prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return self }
        if kind == .album {
            return Self.matchesAlbumPrefix(name, prefix: prefix) ? self : nil
        }

        let children = (children ?? []).compactMap { $0.filteringAlbums(byPrefix: prefix) }
        guard !children.isEmpty else { return nil }
        return BrowseNode(
            id: id,
            parentID: parentID,
            name: name,
            kind: kind,
            photoCount: children.reduce(0) { $0 + $1.photoCount },
            hierarchy: hierarchy,
            children: children
        )
    }

    func flatteningInnerFolders() -> BrowseNode {
        guard kind == .folder else { return self }
        let visibleChildren = (children ?? []).flatMap { child in
            child.kind == .folder
                ? child.flatteningInnerFolders().children ?? []
                : [child]
        }
        return BrowseNode(
            id: id,
            parentID: parentID,
            name: name,
            kind: kind,
            photoCount: photoCount,
            hierarchy: hierarchy,
            children: visibleChildren.isEmpty ? nil : visibleChildren
        )
    }
}

struct PhotoImportResult: Sendable {
    let processedCount: Int
    let indexedCount: Int
    let alreadyIndexedCount: Int
    let failures: [String]
    let cancelled: Bool
}
