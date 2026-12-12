import XCTest
@testable import AmanMacApp

final class DraftingStyleStoreTests: XCTestCase {
    @MainActor
    func testStylesCanBeAddedEditedDeletedAndPersisted() {
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DraftingStyleStore(defaults: defaults)
        XCTAssertEqual(store.styles, DraftingStyle.samples)
        let style = store.addStyle()
        var editedStyle = style
        editedStyle.name = "Concise"
        editedStyle.instructions = "Use short, direct sentences."
        store.update(editedStyle)

        let reloadedStore = DraftingStyleStore(defaults: defaults)
        XCTAssertEqual(reloadedStore.styles.last, editedStyle)

        reloadedStore.deleteStyle(id: style.id)
        XCTAssertFalse(DraftingStyleStore(defaults: defaults).styles.contains(editedStyle))
    }
}
