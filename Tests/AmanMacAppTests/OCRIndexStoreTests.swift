import XCTest
import SQLite3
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
            LibraryIndexSummary(folderCount: 1, albumCount: 1, imageCount: 2, summarizedPageCount: 0)
        )
        XCTAssertEqual(try store.search("transfer request").count, 1)
        XCTAssertTrue(try XCTUnwrap(store.search("transfer request").first?.snippet).contains("transfer"))
        XCTAssertEqual(
            try store.matchingPhotos("transfer request").map(\.id),
            ["asset-1|album-1"]
        )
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
            LibraryIndexSummary(folderCount: 0, albumCount: 0, imageCount: 0, summarizedPageCount: 0)
        )
        XCTAssertTrue(try store.browseTree().isEmpty)
        XCTAssertTrue(try store.search("transfer").isEmpty)
    }

    func testSummaryQueueUsesMissingOrStaleSummariesWithoutPersistedJobs() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let first = makeDocument(asset: "asset-1", position: 0, text: "First page text.")
        let second = makeDocument(asset: "asset-2", position: 1, text: "Second page text.")
        try store.upsert(first)
        try store.upsert(second)

        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 2)
        XCTAssertEqual(try store.nextPageNeedingSummary(model: "local-model")?.id, first.id)
        XCTAssertTrue(try store.saveSummary(
            for: first.id,
            title: "First page",
            pageNumber: "1",
            summary: "A succinct first-page summary.",
            model: "local-model"
        ))
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 1)
        XCTAssertEqual(try store.pendingSummaryCount(model: "other-model"), 2)
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText,
            "A succinct first-page summary."
        )
        XCTAssertEqual(try store.summary(model: "local-model").summarizedPageCount, 1)
        XCTAssertEqual(try store.summary(model: "other-model").summarizedPageCount, 0)

        let updatedFirst = makeDocument(asset: "asset-1", position: 0, text: "Corrected first page text.")
        try store.upsert(updatedFirst)
        XCTAssertNil(try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText)
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 2)
        XCTAssertEqual(try store.summary(model: "local-model").summarizedPageCount, 0)
    }

    func testExistingDatabaseGainsSummaryColumnsOnOpen() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        try createLegacyPhotosTable(at: databaseURL)

        let store = try OCRIndexStore(databaseURL: databaseURL)
        let document = makeDocument(asset: "asset-1", position: 0, text: "A page with searchable text.")
        try store.upsert(document)
        XCTAssertTrue(try store.saveSummary(
            for: document.id,
            title: "Test page",
            pageNumber: nil,
            summary: "A short summary.",
            model: "local-model"
        ))
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText,
            "A short summary."
        )
    }

    func testCompleteSummariesCreateStableDocumentsAndDocumentCount() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let first = makeDocument(asset: "asset-1", position: 0, text: "Council records transfer request")
        let second = makeDocument(asset: "asset-2", position: 1, text: "Council records transfer approval")
        try store.upsert(first)
        try store.upsert(second)
        for (document, pageNumber) in [(first, "1"), (second, "2")] {
            XCTAssertTrue(try store.saveSummary(
                for: document.id,
                title: "Council record",
                pageNumber: pageNumber,
                summary: "Council records transfer request",
                model: "local-model"
            ))
        }

        try store.prepareDocuments(model: "local-model")
        let documents = try store.documents(inCollectionIdentifier: "folder-1", model: "local-model")
        XCTAssertEqual(documents.count, 1)
        XCTAssertEqual(documents.first?.pages.map(\.id), [first.id, second.id])
        XCTAssertTrue(try store.saveDocumentSummary(
            for: documents[0].id,
            title: "Transfer record",
            summary: "A council transfer record and its approval.",
            model: "local-model"
        ))
        try store.prepareDocuments(model: "local-model")
        XCTAssertEqual(try store.summary(model: "local-model").documentCount, 1)
        XCTAssertEqual(
            try store.documents(inCollectionIdentifier: "folder-1", model: "local-model").first?.title,
            "Transfer record"
        )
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

    private func createLegacyPhotosTable(at url: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            throw NSError(domain: "OCRIndexStoreTests", code: 1)
        }
        defer { sqlite3_close(database) }
        let sql = """
            CREATE TABLE photos (
                id TEXT PRIMARY KEY,
                asset_identifier TEXT NOT NULL,
                album_identifier TEXT NOT NULL,
                folder_identifier TEXT NOT NULL,
                image_name TEXT NOT NULL,
                hierarchy_json TEXT NOT NULL,
                hierarchy_ids_json TEXT NOT NULL,
                album_position INTEGER NOT NULL,
                archive_fields_json TEXT NOT NULL,
                ocr_text TEXT NOT NULL,
                text_blocks_json TEXT NOT NULL,
                imported_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                UNIQUE(asset_identifier, album_identifier)
            );
            """
        var message: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, sql, nil, nil, &message)
        guard result == SQLITE_OK else {
            let description = message.map { String(cString: $0) } ?? "Could not create fixture database."
            sqlite3_free(message)
            throw NSError(domain: "OCRIndexStoreTests", code: Int(result), userInfo: [NSLocalizedDescriptionKey: description])
        }
    }
}
