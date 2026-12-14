import XCTest
@testable import AmanMacApp

final class ContentCardParkStoreTests: XCTestCase {
    func testCardsPersistPerWindow() throws {
        let suiteName = "ContentCardParkStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let card = makeCard()
        let store = ContentCardParkStore(defaults: defaults)

        try store.save([ParkedContentCard(card: card)], windowID: "window-a")

        let reopenedStore = ContentCardParkStore(defaults: defaults)
        let restored = try reopenedStore.load(windowID: "window-a", legacyData: Data())
        let otherWindow = try reopenedStore.load(windowID: "window-b", legacyData: Data())
        XCTAssertEqual(restored.map(\.card), [card])
        XCTAssertTrue(otherWindow.isEmpty)
    }

    func testLegacySceneCardsMigrateToPersistentStorage() throws {
        let suiteName = "ContentCardParkStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let card = makeCard()
        let legacyData = try JSONEncoder().encode([card])
        let store = ContentCardParkStore(defaults: defaults)

        let migrated = try store.load(windowID: "window-a", legacyData: legacyData)
        let restored = try store.load(windowID: "window-a", legacyData: Data())

        XCTAssertEqual(migrated.map(\.card), [card])
        XCTAssertEqual(restored.map(\.id), migrated.map(\.id))
    }

    private func makeCard() -> ContentCard {
        ContentCard(
            id: "browse:page-1",
            origin: .browse,
            title: "Letter",
            context: "Folder › Album",
            content: "A short summary",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }
}
