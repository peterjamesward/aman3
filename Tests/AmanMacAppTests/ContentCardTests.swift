import XCTest
@testable import AmanMacApp

final class ContentCardTests: XCTestCase {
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
}
