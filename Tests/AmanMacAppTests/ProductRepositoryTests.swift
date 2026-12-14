import XCTest
@testable import AmanMacApp

final class ProductRepositoryTests: XCTestCase {
    func testRepositoryPreservesProductCardOrderAndNotes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProductRepositoryTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ProductRepository(directoryURL: directory)
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"), notes: "A note")
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        let product = Product(
            name: "Travel",
            contentCards: [first, second]
        )

        try repository.save(product)

        XCTAssertEqual(try repository.load(id: product.id), product)
        XCTAssertEqual(try repository.products(), [product])
        XCTAssertEqual(try repository.productCount(), 1)
        XCTAssertEqual(
            product.consolidatedMarkdown,
            "### First\n\n*Folder*\n\nContent first\n\n### Second\n\n*Folder*\n\nContent second"
        )
    }

    private func makeCard(id: String, title: String) -> ContentCard {
        ContentCard(
            id: id,
            origin: .browse,
            title: title,
            context: "Folder",
            content: "Content \(id)",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }
}
