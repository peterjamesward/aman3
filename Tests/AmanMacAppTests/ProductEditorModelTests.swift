import XCTest
@testable import AmanMacApp

@MainActor
final class ProductEditorModelTests: XCTestCase {
    private func card(_ id: String) -> ContentCard {
        ContentCard(
            id: id,
            origin: .browse,
            title: id,
            context: "",
            content: "Body \(id)",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }

    func testNewModelHasNoUnsavedChangesUntilEdited() {
        let model = ProductEditorModel()
        XCTAssertFalse(model.hasUnsavedChanges)

        model.productName = "Draft"
        XCTAssertTrue(model.hasUnsavedChanges)

        model.startNewProduct()
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertTrue(model.contentCards.isEmpty)
    }

    func testAddCardsKeepsOrderAndMovesExistingCardInsteadOfDuplicating() {
        let model = ProductEditorModel()
        model.addCards([card("a"), card("b")], source: .contentCards)
        XCTAssertEqual(model.contentCards.map(\.card.id), ["a", "b"])

        model.addCards([card("a")], source: .researchNotes)
        XCTAssertEqual(model.contentCards.count, 2)
        XCTAssertEqual(model.contentCards.first { $0.card.id == "a" }?.source, .researchNotes)
    }

    func testMoveDuplicateAndRemoveCard() throws {
        let model = ProductEditorModel()
        model.addCards([card("a"), card("b")])
        let first = try XCTUnwrap(model.contentCards.first)

        model.moveCard(id: first.id, by: 1)
        XCTAssertEqual(model.contentCards.map(\.card.id), ["b", "a"])

        model.duplicateCard(id: first.id)
        XCTAssertEqual(model.contentCards.count, 3)

        XCTAssertEqual(model.removeCard(id: first.id)?.card.id, "a")
        XCTAssertNil(model.removeCard(id: first.id))
    }

    func testSplitSectionEnablesSections() throws {
        let model = ProductEditorModel()
        model.addCards([card("a"), card("b")])
        let first = try XCTUnwrap(model.contentCards.first)

        model.splitSection(after: first.id)

        XCTAssertTrue(model.usesSections)
        XCTAssertEqual(model.chapters.flatMap(\.sections).count, 2)
    }

    func testDiscardingReturnsOnlyUnsavedContentCardSourceCards() {
        let model = ProductEditorModel()
        model.addCards([card("a")], source: .contentCards)
        model.addCards([card("b")], source: .researchNotes)

        XCTAssertEqual(model.sourceContentCardsToReturnWhenDiscarding().map(\.id), ["a"])
    }
}
