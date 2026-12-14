import XCTest
@testable import AmanMacApp

final class ContentCardTests: XCTestCase {
    func testLegacyContextRestoresAskRouteAndKnowledgeEntryIdentifier() {
        let askCard = ContentCard(
            id: "ask:photos:question",
            origin: .ask,
            title: "Answer",
            context: "Search term: photos\nQuestion: Who is pictured?",
            content: "A saved answer",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
        let knowledgeCard = ContentCard(
            id: "knowledge-base:entry-7",
            origin: .knowledgeBase,
            title: "Entity",
            context: "Person",
            content: "Saved facts",
            citations: [
                ContentCard.Citation(
                    id: "page-1",
                    title: "Page 1",
                    location: "Folder › Album",
                    imageName: "scan-1.jpg",
                    sourceAssetIdentifier: "asset-1"
                )
            ],
            imageName: nil,
            imageAssetIdentifier: nil
        )

        XCTAssertEqual(askCard.routeSearchTerm, "photos")
        XCTAssertEqual(askCard.routeQuestion, "Who is pictured?")
        XCTAssertEqual(knowledgeCard.routeSourceIdentifier, "entry-7")
    }

    func testTransferPayloadPreservesContentContextCitationsAndImageReference() throws {
        let citation = ContentCard.Citation(
            id: "page-1",
            title: "Page 1",
            location: "Folder › Album",
            imageName: "scan-1.jpg",
            sourceAssetIdentifier: "asset-1"
        )
        let card = ContentCard(
            id: "browse:page-1",
            origin: .browse,
            title: "Letter",
            context: "Folder › Album",
            content: "A short summary",
            citations: [citation],
            imageName: "scan-1.jpg",
            imageAssetIdentifier: "asset-1"
        )

        let decoded = try JSONDecoder().decode(ContentCard.self, from: JSONEncoder().encode(card))

        XCTAssertEqual(decoded, card)
        XCTAssertEqual(decoded.citations.first?.sourceAssetIdentifier, "asset-1")
        XCTAssertEqual(decoded.deduplicationHash, card.deduplicationHash)
        XCTAssertNotEqual(
            ContentCard(
                id: card.id,
                origin: card.origin,
                title: card.title,
                context: card.context,
                content: "A different summary",
                citations: card.citations,
                imageName: card.imageName,
                imageAssetIdentifier: card.imageAssetIdentifier
            ).deduplicationHash,
            card.deduplicationHash
        )
    }

    func testKnowledgeBaseDisplayContentOmitsOnlyMatchingLeadingTitleHeading() {
        let card = ContentCard(
            id: "knowledge-base:entry",
            origin: .knowledgeBase,
            title: "Ada Lovelace",
            context: "Person",
            content: "# Ada Lovelace\n\nA mathematician and writer.",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )

        XCTAssertEqual(card.displayContent, "A mathematician and writer.")
    }

    func testKnowledgeBaseDisplayContentKeepsOtherHeadings() {
        let card = ContentCard(
            id: "knowledge-base:entry",
            origin: .knowledgeBase,
            title: "Ada Lovelace",
            context: "Person",
            content: "# Historical context\n\nA mathematician and writer.",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )

        XCTAssertEqual(card.displayContent, card.content)
    }
}
