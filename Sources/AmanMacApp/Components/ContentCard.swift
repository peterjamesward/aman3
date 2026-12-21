import CoreTransferable
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentCard: Codable, Hashable, Identifiable, Sendable, Transferable {
    enum Origin: String, Codable, Hashable, Sendable {
        case browse
        case seek
        case ask
        case semanticSearch
        case knowledgeBase
        case researchNote
        case paste

        var title: String {
            switch self {
            case .browse: "Browse"
            case .seek: "Seek"
            case .ask: "Ask"
            case .semanticSearch: "Semantic Search"
            case .knowledgeBase: "Knowledge Base"
            case .researchNote: "Research Note"
            case .paste: "Paste"
            }
        }
    }

    struct Citation: Codable, Hashable, Identifiable, Sendable {
        let id: String
        let title: String
        let location: String
        let imageName: String
        let sourceAssetIdentifier: String
        let albumTitle: String?
        let author: String?

        init(
            id: String,
            title: String,
            location: String,
            imageName: String,
            sourceAssetIdentifier: String,
            albumTitle: String? = nil,
            author: String? = nil
        ) {
            self.id = id
            self.title = title
            self.location = location
            self.imageName = imageName
            self.sourceAssetIdentifier = sourceAssetIdentifier
            self.albumTitle = albumTitle
            self.author = author
        }

        init(page: OCRSearchDocument) {
            self.init(
                id: page.id,
                title: page.summaryTitle ?? "Item \(page.albumPosition + 1)",
                location: page.hierarchy.joined(separator: " › "),
                imageName: page.imageName,
                sourceAssetIdentifier: page.sourceAssetIdentifier,
                albumTitle: page.hierarchy.last,
                author: page.possibleAuthor
            )
        }

        init(researchNotePage page: OCRSearchDocument) {
            self.init(
                id: page.id,
                title: page.summaryTitle ?? (page.imageName.isEmpty ? "Item \(page.albumPosition + 1)" : page.imageName),
                location: page.hierarchy.joined(separator: " › "),
                imageName: page.imageName,
                sourceAssetIdentifier: page.sourceAssetIdentifier,
                albumTitle: page.hierarchy.last,
                author: page.possibleAuthor
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case title
            case location
            case imageName
            case sourceAssetIdentifier
            case albumTitle
            case author
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decode(String.self, forKey: .title)
            location = try container.decode(String.self, forKey: .location)
            imageName = try container.decode(String.self, forKey: .imageName)
            sourceAssetIdentifier = try container.decode(String.self, forKey: .sourceAssetIdentifier)
            albumTitle = try container.decodeIfPresent(String.self, forKey: .albumTitle)
            author = try container.decodeIfPresent(String.self, forKey: .author)
        }
    }

    let id: String
    let origin: Origin
    let title: String
    let context: String
    let content: String
    let citations: [Citation]
    let imageName: String?
    let imageAssetIdentifier: String?
    let pastedImagePNGData: Data?
    let sourceIdentifier: String?
    let searchTerm: String?
    let question: String?

    init(
        id: String,
        origin: Origin,
        title: String,
        context: String,
        content: String,
        citations: [Citation],
        imageName: String?,
        imageAssetIdentifier: String?,
        pastedImagePNGData: Data? = nil,
        sourceIdentifier: String? = nil,
        searchTerm: String? = nil,
        question: String? = nil
    ) {
        self.id = id
        self.origin = origin
        self.title = title
        self.context = context
        self.content = content
        self.citations = citations
        self.imageName = imageName
        self.imageAssetIdentifier = imageAssetIdentifier
        self.pastedImagePNGData = pastedImagePNGData
        self.sourceIdentifier = sourceIdentifier
        self.searchTerm = searchTerm
        self.question = question
    }

    var deduplicationHash: String {
        let fields = [
            origin.rawValue,
            title,
            context,
            content,
            imageName ?? "",
            imageAssetIdentifier ?? "",
            pastedImagePNGData?.base64EncodedString() ?? "",
            sourceIdentifier ?? "",
            searchTerm ?? "",
            question ?? ""
        ] + citations.flatMap {
            [$0.id, $0.title, $0.location, $0.imageName, $0.sourceAssetIdentifier]
        }
        let serializedFields = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(serializedFields.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    var routeSourceIdentifier: String? {
        switch origin {
        case .browse, .seek:
            sourceIdentifier ?? citations.first?.id
        case .knowledgeBase:
            sourceIdentifier ?? id.stripPrefix("knowledge-base:")
        case .researchNote:
            sourceIdentifier
        case .ask, .semanticSearch, .paste:
            sourceIdentifier
        }
    }

    var routeSearchTerm: String? {
        searchTerm ?? contextValue(for: "Search term:")
    }

    var routeQuestion: String? {
        question ?? contextValue(for: "Question:")
    }

    var displayContent: String {
        guard origin == .knowledgeBase else { return content }
        return Self.removingDuplicateTitleHeading(from: content, title: title)
    }

    private func contextValue(for label: String) -> String? {
        guard let line = context.split(separator: "\n", omittingEmptySubsequences: false)
            .first(where: { $0.hasPrefix(label) }) else { return nil }
        return line.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
    }

    private static func removingDuplicateTitleHeading(from content: String, title: String) -> String {
        let lines = content.components(separatedBy: .newlines)
        guard let headingIndex = lines.firstIndex(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else { return content }
        let heading = lines[headingIndex].trimmingCharacters(in: .whitespaces)
        let headingLevel = heading.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(headingLevel) else { return content }
        let headingTitle = heading.dropFirst(headingLevel)
            .trimmingCharacters(in: .whitespaces)
        guard headingTitle.localizedCaseInsensitiveCompare(title) == .orderedSame else { return content }

        var remainingLines = Array(lines.dropFirst(headingIndex + 1))
        while let firstLine = remainingLines.first,
              firstLine.trimmingCharacters(in: .whitespaces).isEmpty {
            remainingLines.removeFirst()
        }
        return remainingLines.joined(separator: "\n")
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .json) { card in
            try JSONEncoder().encode(card)
        } importing: { data in
            try JSONDecoder().decode(ContentCard.self, from: data)
        }
    }

    static func browse(_ page: OCRSearchDocument) -> ContentCard {
        ContentCard(
            id: "browse:\(page.id)",
            origin: .browse,
            title: page.summaryTitle ?? "Image \(page.albumPosition + 1)",
            context: page.hierarchy.joined(separator: " › "),
            content: page.summaryText ?? page.text,
            citations: [Citation(page: page)],
            imageName: page.imageName,
            imageAssetIdentifier: page.sourceAssetIdentifier,
            sourceIdentifier: page.id
        )
    }

    static func researchNote(_ note: ResearchNote) -> ContentCard {
        let title = note.citation.map {
            "\($0.albumTitle ?? "Unfiled") — \($0.title)"
        } ?? "Research note"
        return ContentCard(
            id: "research-note:\(note.id)",
            origin: .researchNote,
            title: title,
            context: note.citation?.location ?? "",
            content: note.markdown,
            citations: note.citation.map { [$0] } ?? [],
            imageName: nil,
            imageAssetIdentifier: nil,
            sourceIdentifier: note.id
        )
    }

    static func seek(_ result: OCRSearchResult, searchTerm: String) -> ContentCard {
        let page = result.document
        return ContentCard(
            id: "seek:\(page.id):\(searchTerm)",
            origin: .seek,
            title: page.summaryTitle ?? "Image \(page.albumPosition + 1)",
            context: "Search term: \(searchTerm)",
            content: result.snippet,
            citations: [Citation(page: page)],
            imageName: page.imageName,
            imageAssetIdentifier: page.sourceAssetIdentifier,
            sourceIdentifier: page.id,
            searchTerm: searchTerm
        )
    }

    static func ask(
        answer: String,
        title: String = "Answer",
        searchTerm: String,
        question: String,
        citedPages: [OCRSearchDocument]
    ) -> ContentCard {
        ContentCard(
            id: "ask:\(searchTerm):\(question)",
            origin: .ask,
            title: title,
            context: "Search term: \(searchTerm)\nQuestion: \(question)",
            content: answer,
            citations: citedPages.map(Citation.init(page:)),
            imageName: nil,
            imageAssetIdentifier: nil,
            searchTerm: searchTerm,
            question: question
        )
    }

    static func semanticSearch(
        answer: String,
        title: String = "Answer",
        question: String,
        citedPages: [OCRSearchDocument]
    ) -> ContentCard {
        ContentCard(
            id: "semantic-search:\(question)",
            origin: .semanticSearch,
            title: title,
            context: "Question: \(question)",
            content: answer,
            citations: citedPages.map(Citation.init(page:)),
            imageName: nil,
            imageAssetIdentifier: nil,
            searchTerm: question,
            question: question
        )
    }

    static func knowledgeBase(entry: KnowledgeBaseEntry, facts: String) -> ContentCard {
        ContentCard(
            id: "knowledge-base:\(entry.id)",
            origin: .knowledgeBase,
            title: entry.title,
            context: entry.typeDescription,
            content: facts,
            citations: entry.citations.map(Citation.init(page:)),
            imageName: nil,
            imageAssetIdentifier: nil,
            sourceIdentifier: entry.id
        )
    }

    static func pasted(text: String) -> ContentCard {
        ContentCard(
            id: "paste:\(UUID().uuidString)",
            origin: .paste,
            title: "Pasted text",
            context: "",
            content: text,
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }

    static func pasted(imagePNGData: Data) -> ContentCard {
        ContentCard(
            id: "paste:\(UUID().uuidString)",
            origin: .paste,
            title: "Pasted image",
            context: "",
            content: "",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil,
            pastedImagePNGData: imagePNGData
        )
    }

}

private extension String {
    func stripPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        return String(dropFirst(prefix.count))
    }
}

struct ContentCardRoute: Identifiable {
    let id = UUID()
    let card: ContentCard
}

struct ContentCardView<Content: View>: View {
    @Environment(\.saveContentCard) private var saveContentCard
    @Environment(\.navigateToContentCard) private var navigateToContentCard

    let card: ContentCard
    let content: Content
    let contentPadding: CGFloat
    let showsCardDetails: Bool
    let showsCitationSummary: Bool

    init(
        card: ContentCard,
        contentPadding: CGFloat = 14,
        showsCardDetails: Bool = true,
        showsCitationSummary: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.card = card
        self.content = content()
        self.contentPadding = contentPadding
        self.showsCardDetails = showsCardDetails
        self.showsCitationSummary = showsCitationSummary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(card.origin.title.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button {
                        saveContentCard(card)
                    } label: {
                        Label("Save", systemImage: "tray.and.arrow.down")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Save this content card")
                    Label("Drag", systemImage: "hand.draw")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if showsCardDetails {
                    Button {
                        navigateToContentCard(card)
                    } label: {
                        Label(card.title, systemImage: "arrow.up.right")
                            .font(card.origin == .knowledgeBase ? .headline.weight(.bold) : .headline)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open this card's source in \(card.origin.title)")

                    if !card.context.isEmpty {
                        Text(card.context)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
            }

            content

            if showsCardDetails, showsCitationSummary, !card.citations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        "\(card.citations.count.formatted()) \(card.citations.count == 1 ? "citation" : "citations")",
                        systemImage: "quote.opening"
                    )
                    Text(card.citations.map { citation in
                        citation.location.isEmpty
                            ? citation.title
                            : "\(citation.title) · \(citation.location)"
                    }.joined(separator: "  |  "))
                    .lineLimit(2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.accentColor.opacity(0.035),
            in: RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
        .draggable(card)
        .help("Drag this content card to a document")
    }
}

private struct SaveContentCardActionKey: EnvironmentKey {
    static let defaultValue: (ContentCard) -> Void = { _ in }
}

private struct UpdateOpenContentCardActionKey: EnvironmentKey {
    static let defaultValue: (AppSection, ContentCard?) -> Void = { _, _ in }
}

private struct NavigateToContentCardActionKey: EnvironmentKey {
    static let defaultValue: (ContentCard) -> Void = { _ in }
}

private struct NavigateToBrowsePageActionKey: EnvironmentKey {
    static let defaultValue: (OCRSearchDocument) -> Void = { _ in }
}

private struct NavigateToImagePageActionKey: EnvironmentKey {
    static let defaultValue: (OCRSearchDocument) -> Void = { _ in }
}

private struct NavigateBackActionKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var saveContentCard: (ContentCard) -> Void {
        get { self[SaveContentCardActionKey.self] }
        set { self[SaveContentCardActionKey.self] = newValue }
    }

    var updateOpenContentCard: (AppSection, ContentCard?) -> Void {
        get { self[UpdateOpenContentCardActionKey.self] }
        set { self[UpdateOpenContentCardActionKey.self] = newValue }
    }

    var navigateToContentCard: (ContentCard) -> Void {
        get { self[NavigateToContentCardActionKey.self] }
        set { self[NavigateToContentCardActionKey.self] = newValue }
    }

    var navigateToBrowsePage: (OCRSearchDocument) -> Void {
        get { self[NavigateToBrowsePageActionKey.self] }
        set { self[NavigateToBrowsePageActionKey.self] = newValue }
    }

    var navigateToImagePage: (OCRSearchDocument) -> Void {
        get { self[NavigateToImagePageActionKey.self] }
        set { self[NavigateToImagePageActionKey.self] = newValue }
    }

    var navigateBack: (() -> Void)? {
        get { self[NavigateBackActionKey.self] }
        set { self[NavigateBackActionKey.self] = newValue }
    }
}
