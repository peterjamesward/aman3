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

        let firstRegistration = registry.registerWindow(sceneID: "new-scene") {
            restoredWindowOpened.fulfill()
        }

        XCTAssertEqual(firstRegistration.windowID, "window-a")
        XCTAssertFalse(firstRegistration.restoresOrphans)
        await fulfillment(of: [restoredWindowOpened], timeout: 1)

        let secondRegistration = registry.registerWindow(sceneID: "another-new-scene") {}
        XCTAssertEqual(secondRegistration.windowID, "window-b")
        XCTAssertFalse(secondRegistration.restoresOrphans)

        registry.closeWindow(firstRegistration.windowID)
        XCTAssertEqual(defaults.stringArray(forKey: "mainAppWindowIDs"), ["window-b"])
    }

    @MainActor
    func testOpeningANewWorkspaceDoesNotClaimASavedWindowID() async throws {
        let suiteName = "AppWindowRegistryNewWorkspace.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["saved-window"], forKey: "mainAppWindowIDs")
        let registry = AppWindowRegistry(defaults: defaults)
        let restoreOpened = expectation(description: "Open the saved window")

        let newWindow = registry.registerWindow(sceneID: "new-scene", isNewWindow: true) {
            restoreOpened.fulfill()
        }
        XCTAssertNotEqual(newWindow.windowID, "saved-window")
        XCTAssertFalse(newWindow.restoresOrphans)

        await fulfillment(of: [restoreOpened], timeout: 1)
        let restoredWindow = registry.registerWindow(sceneID: "restored-scene") {}
        XCTAssertEqual(restoredWindow.windowID, "saved-window")
    }

    @MainActor
    func testQuitSnapshotIncludesOnlyWindowsStillOpenAtTermination() throws {
        let suiteName = "AppWindowRegistryQuitSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["window-a", "window-b", "already-closed"], forKey: "mainAppWindowIDs")
        let registry = AppWindowRegistry(defaults: defaults)

        let first = registry.registerWindow(sceneID: "window-a") {}
        let second = registry.registerWindow(sceneID: "window-b") {}
        registry.markAppTerminating()

        XCTAssertEqual(first.windowID, "window-a")
        XCTAssertEqual(second.windowID, "window-b")
        XCTAssertEqual(defaults.stringArray(forKey: "mainAppWindowIDs"), ["window-a", "window-b"])
    }

    @MainActor
    func testRegistersAnAdditionalOrphanRecoveryWindow() async throws {
        let suiteName = "AppWindowRegistryOrphans.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["window-a"], forKey: "mainAppWindowIDs")
        let orphan = ParkedContentCard(card: makeCard())
        defaults.set(
            try JSONEncoder().encode([orphan]),
            forKey: OrphanContentCardStore.storageKey
        )
        let registry = AppWindowRegistry(defaults: defaults)
        let recoveryWindowOpened = expectation(description: "Open an orphan recovery window")

        let restoredWindow = registry.registerWindow(sceneID: "new-scene") {
            recoveryWindowOpened.fulfill()
        }
        XCTAssertEqual(restoredWindow.windowID, "window-a")
        await fulfillment(of: [recoveryWindowOpened], timeout: 1)

        let recoveryWindow = registry.registerWindow(sceneID: "recovery-scene") {}
        XCTAssertTrue(recoveryWindow.restoresOrphans)
        XCTAssertNotEqual(recoveryWindow.windowID, restoredWindow.windowID)

        registry.markAppTerminating()
        XCTAssertEqual(
            defaults.stringArray(forKey: "mainAppWindowIDs"),
            [restoredWindow.windowID, recoveryWindow.windowID]
        )
    }

    @MainActor
    func testReusesPendingOrphanWindowIDAfterInterruptedRecovery() async throws {
        let suiteName = "AppWindowRegistryInterruptedOrphans.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let orphanWindowID = "orphan-window"
        defaults.set(["window-a", orphanWindowID], forKey: "mainAppWindowIDs")
        defaults.set(orphanWindowID, forKey: "orphanRecoveryWindowID")
        defaults.set(
            try JSONEncoder().encode([ParkedContentCard(card: makeCard())]),
            forKey: OrphanContentCardStore.storageKey
        )
        let registry = AppWindowRegistry(defaults: defaults)
        let recoveryWindowOpened = expectation(description: "Reopen the orphan window")

        let restoredWindow = registry.registerWindow(sceneID: "new-scene") {
            recoveryWindowOpened.fulfill()
        }
        XCTAssertEqual(restoredWindow.windowID, "window-a")
        await fulfillment(of: [recoveryWindowOpened], timeout: 1)

        let recoveryWindow = registry.registerWindow(sceneID: "another-new-scene") {}
        XCTAssertEqual(recoveryWindow.windowID, orphanWindowID)
        XCTAssertTrue(recoveryWindow.restoresOrphans)
        XCTAssertEqual(defaults.stringArray(forKey: "mainAppWindowIDs"), ["window-a", orphanWindowID])
    }

    private func makeCard() -> ContentCard {
        ContentCard(
            id: "orphan",
            origin: .browse,
            title: "Orphan",
            context: "",
            content: "Saved for recovery",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }
}
