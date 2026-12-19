import XCTest
@testable import AmanMacApp

final class ResearchWorkspaceTests: XCTestCase {
    @MainActor
    func testWorkspacesCanBeRenamedCopiedAndDeletedIndependently() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResearchWorkspaceTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ResearchWorkspaceStore(
            repository: ResearchWorkspaceRepository(directoryURL: directory)
        )

        let workspace = try store.createWorkspace()
        XCTAssertEqual(workspace.name, "Unnamed 1")
        try store.rename(workspace.id, to: "Migration histories")
        let state = ResearchWorkspaceState(
            selectedSection: .semanticSearch,
            semanticSearchQuery: "migration"
        )
        try store.saveState(state, for: workspace.id)

        let copy = try store.saveCopy(of: workspace.id)
        XCTAssertNotEqual(copy.id, workspace.id)
        XCTAssertEqual(copy.name, "Copy of Migration histories")
        XCTAssertEqual(copy.state, state)
        XCTAssertEqual(try ResearchWorkspaceRepository(directoryURL: directory).workspaces().count, 2)

        store.markOpen(workspace.id)
        XCTAssertThrowsError(try store.delete(workspace.id))
        store.markClosed(workspace.id)
        try store.delete(workspace.id)

        XCTAssertNil(store.workspace(id: workspace.id))
        XCTAssertEqual(try ResearchWorkspaceRepository(directoryURL: directory).workspaces(), [copy])
    }

    @MainActor
    func testBlankRenameRestoresGeneratedNameAndAllocatesDistinctNames() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResearchWorkspaceNames.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ResearchWorkspaceStore(
            repository: ResearchWorkspaceRepository(directoryURL: directory)
        )

        let first = try store.createWorkspace()
        let second = try store.createWorkspace()
        XCTAssertEqual([first.name, second.name], ["Unnamed 1", "Unnamed 2"])

        try store.rename(first.id, to: "  ")
        XCTAssertEqual(store.workspace(id: first.id)?.name, "Unnamed 1")
    }

    @MainActor
    func testSceneAssociationAndWorkspaceStateSurviveReload() throws {
        let suiteName = "ResearchWorkspaceScenes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResearchWorkspaceReload.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ResearchWorkspaceRepository(directoryURL: directory)
        let store = ResearchWorkspaceStore(repository: repository)
        let workspace = try store.createWorkspace()
        let state = ResearchWorkspaceState(
            selectedSection: .browse,
            browseSearchQuery: "letters",
            searchTermMode: .any,
            planningFolders: [
                ResearchPlanFolder(
                    id: "album-1",
                    name: "Migration records",
                    path: ["Archive", "Migration records"],
                    status: .inProgress
                )
            ]
        )
        try store.saveState(state, for: workspace.id)

        let sceneStore = ResearchWorkspaceSceneStore(defaults: defaults)
        sceneStore.associate(workspace.id, with: "scene-1")

        let reloadedStore = ResearchWorkspaceStore(repository: repository)
        XCTAssertEqual(reloadedStore.workspace(id: workspace.id)?.state, state)
        XCTAssertEqual(sceneStore.workspaceID(for: "scene-1"), workspace.id)

        sceneStore.removeAssociation(for: "scene-1")
        XCTAssertNil(sceneStore.workspaceID(for: "scene-1"))
    }

    func testOlderWorkspaceStateDefaultsPlanningFoldersToEmpty() throws {
        let olderState = Data(#"{"selectedSection":"overview"}"#.utf8)

        let state = try JSONDecoder().decode(ResearchWorkspaceState.self, from: olderState)

        XCTAssertEqual(state.selectedSection, .overview)
        XCTAssertTrue(state.planningFolders.isEmpty)
    }

    @MainActor
    func testUnreadableRepositoryDoesNotCreateAnUnlistedWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResearchWorkspaceCorrupt.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("invalid".utf8).write(
            to: directory.appendingPathComponent("workspace-corrupt.json")
        )
        let store = ResearchWorkspaceStore(
            repository: ResearchWorkspaceRepository(directoryURL: directory)
        )

        XCTAssertNotNil(store.errorMessage)
        XCTAssertThrowsError(try store.createWorkspace())
        XCTAssertTrue(store.workspaces.isEmpty)
    }
}
