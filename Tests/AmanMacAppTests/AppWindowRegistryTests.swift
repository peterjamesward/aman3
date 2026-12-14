import XCTest
@testable import AmanMacApp

final class AppWindowRegistryTests: XCTestCase {
    @MainActor
    func testRestoresSavedWindowIDsAndRemovesClosedWindows() async throws {
        let suiteName = "AppWindowRegistryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["window-a", "window-b"], forKey: "mainAppWindowIDs")
        let registry = AppWindowRegistry(defaults: defaults)
        let restoredWindowOpened = expectation(description: "Open the saved second window")

        let firstWindowID = registry.registerWindow(sceneID: "new-scene") {
            restoredWindowOpened.fulfill()
        }

        XCTAssertEqual(firstWindowID, "window-a")
        await fulfillment(of: [restoredWindowOpened], timeout: 1)

        let secondWindowID = registry.registerWindow(sceneID: "another-new-scene") {}
        XCTAssertEqual(secondWindowID, "window-b")

        registry.closeWindow(firstWindowID)
        XCTAssertEqual(defaults.stringArray(forKey: "mainAppWindowIDs"), ["window-b"])
    }
}
