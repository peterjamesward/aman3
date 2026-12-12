import XCTest
@testable import AmanMacApp

final class OCRIndexStoreTests: XCTestCase {
    func testUpsertPreservesAlbumOrderAndSearchableHierarchy() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)

        let first = makeDocument(
            asset: "asset-1",
            position: 0,
            text: "Council records show a transfer request."
        )
        let second = makeDocument(
            asset: "asset-2",
            position: 1,
            text: "A later page confirms the transfer."
        )
        try store.upsert(first)
        try store.upsert(second)

        XCTAssertTrue(try store.containsProcessedImage(assetIdentifier: "asset-1", albumIdentifier: "album-1"))
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").map(\.albumPosition),
            [0, 1]
        )
        XCTAssertEqual(
            try store.summary(),
            LibraryIndexSummary(folderCount: 1, albumCount: 1, imageCount: 2)
        )
        XCTAssertEqual(try store.search("transfer request").count, 1)
        XCTAssertEqual(try store.search("Series").count, 2)

        let updatedFirst = makeDocument(
            asset: "asset-1",
            position: 2,
            text: "The imported text remains searchable."
        )
        try store.refreshLocation(for: updatedFirst)

        let rows = try store.photos(inCollectionIdentifier: "folder-1")
        XCTAssertEqual(rows.map(\.albumPosition), [1, 2])
        XCTAssertEqual(try store.search("transfer request").count, 1)
        XCTAssertEqual(try store.search("imported text").count, 0)
    }

    func testDeleteAllIndexedDataClearsPhotosAndSearchIndex() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        try store.upsert(makeDocument(
            asset: "asset-1",
            position: 0,
            text: "Council records show a transfer request."
        ))

        try store.deleteAllIndexedData()

        XCTAssertEqual(
            try store.summary(),
            LibraryIndexSummary(folderCount: 0, albumCount: 0, imageCount: 0)
        )
        XCTAssertTrue(try store.browseTree().isEmpty)
        XCTAssertTrue(try store.search("transfer").isEmpty)
    }

    private func makeDocument(asset: String, position: Int, text: String) -> OCRSearchDocument {
        let hierarchy = ["Archive", "AB Series/Box 4/Item 2"]
        return OCRSearchDocument(
            id: "\(asset)|album-1",
            sourceAssetIdentifier: asset,
            imageName: "\(asset).jpg",
            hierarchy: hierarchy,
            hierarchyIdentifiers: ["folder-1", "album-1"],
            albumPosition: position,
            archiveFields: ArchiveAlbumFields.parse(hierarchy.last ?? ""),
            text: text,
            textBlocks: [],
            importedAt: Date()
        )
    }
}
