import CoreTransferable
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentCard: Codable, Hashable, Identifiable, Sendable, Transferable {
    enum Origin: String, Codable, Hashable, Sendable {
        case browse
        case seek
        case ask
        case knowledgeBase

        var title: String {
            switch self {
            case .browse: "Browse"
            case .seek: "Seek"
            case .ask: "Ask"
            case .knowledgeBase: "Knowledge Base"
            }
        }
    }

    struct Citation: Codable, Hashable, Identifiable, Sendable {
        let id: String
        let title: String
        let location: String
        let imageName: String
        let sourceAssetIdentifier: String

        init(
            id: String,
            title: String,
            location: String,
            imageName: String,
            sourceAssetIdentifier: String
        ) {
            self.id = id
            self.title = title
            self.location = location
            self.imageName = imageName
            self.sourceAssetIdentifier = sourceAssetIdentifier
        }

        init(page: OCRSearchDocument) {
            self.init(
                id: page.id,
                title: page.summaryTitle ?? "Page \(page.albumPosition + 1)",
                location: page.hierarchy.joined(separator: " › "),
                imageName: page.imageName,
                sourceAssetIdentifier: page.sourceAssetIdentifier
            )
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

    var deduplicationHash: String {
        let fields = [
            origin.rawValue,
            title,
            context,
            content,
            imageName ?? "",
            imageAssetIdentifier ?? ""
        ] + citations.flatMap {
            [$0.id, $0.title, $0.location, $0.imageName, $0.sourceAssetIdentifier]
        }
        let serializedFields = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(serializedFields.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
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
            imageAssetIdentifier: page.sourceAssetIdentifier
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
            imageAssetIdentifier: page.sourceAssetIdentifier
        )
    }

    static func ask(
        answer: String,
        searchTerm: String,
        question: String,
        citedPages: [OCRSearchDocument]
    ) -> ContentCard {
        ContentCard(
            id: "ask:\(searchTerm):\(question)",
            origin: .ask,
            title: "Answer",
            context: "Search term: \(searchTerm)\nQuestion: \(question)",
            content: answer,
            citations: citedPages.map(Citation.init(page:)),
            imageName: nil,
            imageAssetIdentifier: nil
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
            imageAssetIdentifier: nil
        )
    }
}

struct ContentCardView<Content: View>: View {
    let card: ContentCard
    let content: Content

    init(card: ContentCard, @ViewBuilder content: () -> Content) {
        self.card = card
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(card.origin.title.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Label("Drag", systemImage: "hand.draw")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(card.title)
                    .font(.headline)
                    .lineLimit(2)

                if !card.context.isEmpty {
                    Text(card.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }

            content

            if !card.citations.isEmpty {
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
        .padding(14)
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
