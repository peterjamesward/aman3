import XCTest
import SQLite3
@testable import AmanMacApp

final class OCRIndexStoreTests: XCTestCase {
    func testUpsertPreservesAlbumOrderAndSearchableHierarchy() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)

        let creationDate = Date(timeIntervalSince1970: 1_700_000_000)
        let first = makeDocument(
            asset: "asset-1",
            position: 0,
            text: "Council records show a transfer request.",
            creationDate: creationDate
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
        XCTAssertEqual(try store.photo(withIdentifier: second.id)?.id, second.id)
        XCTAssertEqual(try store.photo(withIdentifier: first.id)?.creationDate, creationDate)
        XCTAssertNil(try store.photo(withIdentifier: "missing-page"))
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
        XCTAssertTrue(try store.matchingPhotos("request later", termMode: .all).isEmpty)
        XCTAssertEqual(
            Set(try store.matchingPhotos("request later", termMode: .any).map(\.id)),
            Set(["asset-1|album-1", "asset-2|album-1"])
        )
        XCTAssertTrue(try store.search("request later", termMode: .all).isEmpty)
        XCTAssertEqual(
            Set(try store.search("request later", termMode: .any).map(\.document.id)),
            Set(["asset-1|album-1", "asset-2|album-1"])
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

    func testImageNotesPersistRemainSearchableAndSurviveIndexMigration() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let document = makeDocument(
            asset: "asset-note",
            position: 0,
            text: "A photograph of a garden."
        )
        try store.upsert(document)
        try store.saveImageNote("Blue bicycle beside the old stone wall.", forPhotoIdentifier: document.id)

        XCTAssertEqual(
            try store.photo(withIdentifier: document.id)?.imageNote,
            "Blue bicycle beside the old stone wall."
        )
        XCTAssertEqual(
            try store.matchingPhotos("blue bicycle").map(\.id),
            [document.id]
        )
        XCTAssertTrue(
            try XCTUnwrap(store.search("blue bicycle").first?.snippet)
                .localizedCaseInsensitiveContains("blue")
        )

        try store.upsert(makeDocument(
            asset: "asset-note",
            position: 0,
            text: "Updated OCR text."
        ))
        XCTAssertEqual(
            try store.photo(withIdentifier: document.id)?.imageNote,
            "Blue bicycle beside the old stone wall."
        )

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        let replaceIndexWithLegacySchema = """
            DROP TABLE photos_fts;
            CREATE VIRTUAL TABLE photos_fts
                USING fts5(photo_id UNINDEXED, ocr_text, archive_text, tokenize='unicode61 remove_diacritics 2');
            INSERT INTO photos_fts (photo_id, ocr_text, archive_text)
                SELECT id, ocr_text, '' FROM photos;
            """
        XCTAssertEqual(
            sqlite3_exec(database, replaceIndexWithLegacySchema, nil, nil, nil),
            SQLITE_OK
        )
        if let database {
            sqlite3_close(database)
        }

        let migratedStore = try OCRIndexStore(databaseURL: databaseURL)
        XCTAssertEqual(
            try migratedStore.matchingPhotos("blue bicycle").map(\.id),
            [document.id]
        )
        try migratedStore.saveImageNote(nil, forPhotoIdentifier: document.id)
        XCTAssertTrue(try migratedStore.matchingPhotos("blue bicycle").isEmpty)
    }

    func testResearchNotesAreScopedToWorkspaceAndPersistAcrossCopies() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-research-notes-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let firstPage = makeDocument(asset: "asset-research-1", position: 0, text: "First page.")
        let secondPage = makeDocument(asset: "asset-research-2", position: 1, text: "Second page.")
        try store.upsert(firstPage)
        try store.upsert(secondPage)

        let workspaceID = UUID()
        let otherWorkspaceID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let originalNote = ResearchNote(
            workspaceID: workspaceID,
            photoID: firstPage.id,
            markdown: "## Key detail\n\nA note for this research.",
            createdAt: createdAt,
            updatedAt: createdAt
        )
        try store.saveResearchNote(originalNote)
        try store.saveResearchNote(
            ResearchNote(
                workspaceID: otherWorkspaceID,
                photoID: firstPage.id,
                markdown: "A different research note.",
                createdAt: createdAt,
                updatedAt: createdAt
            )
        )

        let updatedNote = ResearchNote(
            workspaceID: workspaceID,
            photoID: firstPage.id,
            markdown: "Updated markdown.",
            createdAt: createdAt,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let savedUpdatedNote = try store.saveResearchNote(updatedNote)

        let reopenedStore = try OCRIndexStore(databaseURL: databaseURL)
        XCTAssertEqual(
            try reopenedStore.researchNote(
                workspaceID: workspaceID,
                forPhotoIdentifier: firstPage.id
            ),
            savedUpdatedNote
        )
        XCTAssertEqual(savedUpdatedNote.citation, ContentCard.Citation(researchNotePage: firstPage))
        XCTAssertNil(
            try reopenedStore.researchNote(
                workspaceID: workspaceID,
                forPhotoIdentifier: secondPage.id
            )
        )
        XCTAssertEqual(
            try reopenedStore.researchNotes(workspaceID: workspaceID),
            [savedUpdatedNote]
        )
        XCTAssertEqual(
            try reopenedStore.researchNote(
                workspaceID: otherWorkspaceID,
                forPhotoIdentifier: firstPage.id
            )?.markdown,
            "A different research note."
        )

        let copyID = UUID()
        try reopenedStore.copyResearchNotes(from: workspaceID, to: copyID)
        XCTAssertEqual(
            try reopenedStore.researchNotes(workspaceID: copyID).map(\.markdown),
            [savedUpdatedNote.markdown]
        )
        XCTAssertEqual(
            try reopenedStore.researchNotes(workspaceID: copyID).first?.citation,
            savedUpdatedNote.citation
        )
        try reopenedStore.deleteAllIndexedData()
        XCTAssertEqual(
            try reopenedStore.researchNote(
                workspaceID: workspaceID,
                forPhotoIdentifier: firstPage.id
            ),
            savedUpdatedNote
        )
        try reopenedStore.deleteResearchNotes(workspaceID: copyID)
        XCTAssertTrue(try reopenedStore.researchNotes(workspaceID: copyID).isEmpty)
        XCTAssertEqual(try reopenedStore.researchNotes(workspaceID: workspaceID), [savedUpdatedNote])
    }

    func testResearchNoteCitationMigrationBackfillsExistingRows() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-research-note-citation-migration-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let page = makeDocument(asset: "asset-citation-migration", position: 0, text: "Source text.")
        let note = ResearchNote(
            workspaceID: UUID(),
            photoID: page.id,
            markdown: "Legacy note.",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        do {
            let store = try OCRIndexStore(databaseURL: databaseURL)
            try store.upsert(page)
            try store.saveResearchNote(note)
        }

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not open database for migration fixture.")
            return
        }
        let dropCitationColumn = "ALTER TABLE research_notes DROP COLUMN citation_json"
        let dropResult = sqlite3_exec(database, dropCitationColumn, nil, nil, nil)
        sqlite3_close(database)
        XCTAssertEqual(dropResult, SQLITE_OK)

        let migratedStore = try OCRIndexStore(databaseURL: databaseURL)
        let migratedNote = try XCTUnwrap(
            migratedStore.researchNote(workspaceID: note.workspaceID, forPhotoIdentifier: page.id)
        )
        XCTAssertEqual(migratedNote.citation, ContentCard.Citation(researchNotePage: page))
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
        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "Council", type: .organization)
        ], for: "asset-1|album-1", model: "local-model")
        XCTAssertTrue(try store.saveAlbumSummary(
            for: "album-1",
            summary: "A council records album.",
            model: "local-model"
        ))

        try store.deleteAllIndexedData()

        XCTAssertEqual(
            try store.summary(),
            LibraryIndexSummary(folderCount: 0, albumCount: 0, imageCount: 0, summarizedPageCount: 0)
        )
        XCTAssertTrue(try store.browseTree().isEmpty)
        XCTAssertTrue(try store.search("transfer").isEmpty)
        XCTAssertNil(try store.albumSummary(for: "album-1", model: "local-model"))
        XCTAssertTrue(try store.knowledgeEntries().isEmpty)
        XCTAssertEqual(try store.summary().knowledgeEntryCount, 0)
    }

    func testOCRChangesInvalidateCachedSemanticChunks() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let original = makeDocument(
            asset: "asset-1",
            position: 0,
            text: "Council records show a transfer request."
        )
        try store.upsert(original)
        try store.replaceSemanticIndex(
            for: original.id,
            contentHash: "old-text",
            modelVersion: "test-model",
            chunks: [SemanticIndexChunk(text: "transfer request", vector: [0.5, 0.25])]
        )
        XCTAssertEqual(try store.semanticChunks().map(\.text), ["transfer request"])

        try store.upsert(makeDocument(
            asset: "asset-1",
            position: 0,
            text: "A new page of OCR text."
        ))

        XCTAssertNil(try store.semanticIndexStates()[original.id])
        XCTAssertTrue(try store.semanticChunks().isEmpty)
    }

    func testKnowledgeEntriesMergePageCitationsAndRemoveStaleLinks() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let first = makeDocument(asset: "asset-1", position: 0, text: "The document identifies R.F.7.")
        let second = makeDocument(asset: "asset-2", position: 1, text: "The document identifies RF7.")
        try store.upsert(first)
        try store.upsert(second)

        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "R.F.7", type: .person),
            OllamaKnowledgeEntity(title: "123,456", type: .thing)
        ], for: first.id, model: "local-model")
        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "RF7", type: .thing, observedType: "artifact")
        ], for: second.id, model: "local-model")

        let reopenedStore = try OCRIndexStore(databaseURL: databaseURL)
        var entries = try reopenedStore.knowledgeEntries()
        XCTAssertEqual(entries.count, 1)
        let entity = try XCTUnwrap(entries.first { $0.title == "RF7" })
        XCTAssertEqual(Set(entity.types), Set([.person, .thing]))
        XCTAssertEqual(entity.observedTypes, ["artifact", "person"])
        XCTAssertEqual(Set(entity.citations.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(try reopenedStore.summary().knowledgeEntryCount, 1)
        XCTAssertEqual(try reopenedStore.pendingKnowledgeCount(model: "local-model"), 0)
        XCTAssertEqual(try reopenedStore.distinctKnowledgeTypes(), ["artifact", "person", "thing"])

        try reopenedStore.upsert(makeDocument(asset: "asset-1", position: 0, text: "Revised page identifies R.F.7."))
        entries = try reopenedStore.knowledgeEntries()
        XCTAssertEqual(entries.first { $0.title == "RF7" }?.citations.map(\.id), [second.id])
        XCTAssertEqual(entries.first { $0.title == "RF7" }?.types, [.thing])
        XCTAssertEqual(entries.first { $0.title == "RF7" }?.observedTypes, ["artifact"])
        XCTAssertEqual(try reopenedStore.pendingKnowledgeCount(model: "local-model"), 1)

        try reopenedStore.saveKnowledgeEntities([], for: first.id, model: "local-model")
        entries = try reopenedStore.knowledgeEntries()
        XCTAssertEqual(entries.first { $0.title == "RF7" }?.citations.map(\.id), [second.id])

        try reopenedStore.saveKnowledgeEntities([], for: second.id, model: "local-model")
        XCTAssertEqual(try reopenedStore.knowledgeEntries().map(\.title), [])
        XCTAssertEqual(try reopenedStore.summary().knowledgeEntryCount, 0)

        try reopenedStore.rebuildKnowledgeBase()
        XCTAssertEqual(try reopenedStore.pendingKnowledgeCount(model: "local-model"), 2)
        XCTAssertTrue(try reopenedStore.distinctKnowledgeTypes().isEmpty)
    }

    func testKnowledgeIdentityMigrationMergesLegacyEntriesAcrossTypes() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let first = makeDocument(asset: "asset-1", position: 0, text: "First page.")
        let second = makeDocument(asset: "asset-2", position: 1, text: "Second page.")
        try store.upsert(first)
        try store.upsert(second)
        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "RF7", type: .person)
        ], for: first.id, model: "local-model")

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        defer { if let database { sqlite3_close(database) } }
        let legacyRows = """
            PRAGMA foreign_keys = OFF;
            BEGIN;
            DELETE FROM knowledge_citations;
            UPDATE knowledge_entities SET id = 'person|rf7', title = 'R.F.7', type = 'person';
            INSERT INTO knowledge_entities (id, title, type) VALUES ('thing|rf7', 'RF7', 'thing');
            INSERT INTO knowledge_citations (entity_id, photo_id, types)
                VALUES ('person|rf7', '\(first.id)', 'person');
            INSERT INTO knowledge_citations (entity_id, photo_id, types)
                VALUES ('thing|rf7', '\(second.id)', 'thing');
            UPDATE metadata SET value = '1' WHERE key = 'knowledge_identity_version';
            COMMIT;
            """
        XCTAssertEqual(sqlite3_exec(database, legacyRows, nil, nil, nil), SQLITE_OK)

        let migratedStore = try OCRIndexStore(databaseURL: databaseURL)
        let entries = try migratedStore.knowledgeEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "RF7")
        XCTAssertEqual(Set(entries[0].types), Set([.person, .thing]))
        XCTAssertEqual(Set(entries[0].citations.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(try migratedStore.distinctKnowledgeTypes(), ["person", "thing"])
    }

    func testKnowledgeCitationTypesMigrationPopulatesFilterValues() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let page = makeDocument(asset: "asset-1", position: 0, text: "London is named.")
        try store.upsert(page)
        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "London", type: .place, observedType: "location")
        ], for: page.id, model: "local-model")

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        defer { if let database { sqlite3_close(database) } }
        let legacyCitationTypes = """
            UPDATE knowledge_citations SET observed_types = '[]';
            DELETE FROM metadata WHERE key = 'knowledge_citation_types_version';
            """
        XCTAssertEqual(sqlite3_exec(database, legacyCitationTypes, nil, nil, nil), SQLITE_OK)

        let migratedStore = try OCRIndexStore(databaseURL: databaseURL)
        let entry = try XCTUnwrap(migratedStore.knowledgeEntries().first)
        XCTAssertEqual(entry.observedTypes, ["place"])
        XCTAssertEqual(try migratedStore.distinctKnowledgeTypes(), ["location"])
    }

    func testKnowledgeFactsAreCachedByEntrySourceAndModel() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let page = makeDocument(asset: "asset-1", position: 0, text: "The item was used in 1943.")
        try store.upsert(page)
        try store.saveKnowledgeEntities([
            OllamaKnowledgeEntity(title: "The Item", type: .thing)
        ], for: page.id, model: "local-model")

        try store.saveKnowledgeFacts(
            "The item was used in 1943.",
            for: "the item",
            sourceSignature: "source-one",
            model: "local-model"
        )
        XCTAssertEqual(
            try store.cachedKnowledgeFacts(
                for: "the item",
                sourceSignature: "source-one",
                model: "local-model"
            ),
            "The item was used in 1943."
        )
        XCTAssertNil(try store.cachedKnowledgeFacts(
            for: "the item",
            sourceSignature: "source-two",
            model: "local-model"
        ))
        XCTAssertNil(try store.cachedKnowledgeFacts(
            for: "the item",
            sourceSignature: "source-one",
            model: "another-model"
        ))

        try store.rebuildKnowledgeBase()
        XCTAssertNil(try store.cachedKnowledgeFacts(
            for: "the item",
            sourceSignature: "source-one",
            model: "local-model"
        ))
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

        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 3)
        XCTAssertEqual(try store.nextPageNeedingSummary(model: "local-model")?.id, first.id)
        XCTAssertTrue(try store.saveSummary(
            for: first.id,
            title: "First page",
            summary: "A succinct first-page summary.",
            possibleAuthor: "Ada Lovelace",
            model: "local-model"
        ))
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 2)
        XCTAssertEqual(try store.pendingSummaryCount(model: "other-model"), 3)
        XCTAssertNil(try store.nextAlbumNeedingSummary(model: "local-model"))
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText,
            "A succinct first-page summary."
        )
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.possibleAuthor,
            "Ada Lovelace"
        )
        XCTAssertEqual(try store.summary(model: "local-model").summarizedPageCount, 1)
        XCTAssertEqual(try store.summary(model: "other-model").summarizedPageCount, 0)

        let updatedFirst = makeDocument(asset: "asset-1", position: 0, text: "Corrected first page text.")
        try store.upsert(updatedFirst)
        XCTAssertNil(try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText)
        XCTAssertNil(try store.photos(inCollectionIdentifier: "folder-1").first?.possibleAuthor)
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 3)
        XCTAssertEqual(try store.summary(model: "local-model").summarizedPageCount, 0)
    }

    func testExistingDatabaseGainsSummaryColumnsOnOpen() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        try createLegacyPhotosTable(at: databaseURL)

        let store = try OCRIndexStore(databaseURL: databaseURL)
        let creationDate = Date(timeIntervalSince1970: 1_700_000_000)
        let document = makeDocument(
            asset: "asset-1",
            position: 0,
            text: "A page with searchable text.",
            creationDate: creationDate
        )
        try store.upsert(document)
        XCTAssertTrue(try store.saveSummary(
            for: document.id,
            title: "Test page",
            summary: "A short summary.",
            possibleAuthor: "Grace Hopper",
            model: "local-model"
        ))
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.summaryText,
            "A short summary."
        )
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.possibleAuthor,
            "Grace Hopper"
        )
        XCTAssertEqual(
            try store.photos(inCollectionIdentifier: "folder-1").first?.creationDate,
            creationDate
        )
    }

    func testCompletePageSummariesEnableAlbumSummaryAndCount() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let first = makeDocument(asset: "asset-1", position: 0, text: "Council records transfer request")
        let second = makeDocument(asset: "asset-2", position: 1, text: "Council records transfer approval")
        try store.upsert(first)
        try store.upsert(second)
        XCTAssertTrue(try store.saveSummary(
            for: first.id,
            title: "Council record",
            summary: "Council records transfer request",
            model: "local-model"
        ))
        XCTAssertNil(try store.nextAlbumNeedingSummary(model: "local-model"))
        XCTAssertTrue(try store.saveSummary(
            for: second.id,
            title: "Council record",
            summary: "Council records transfer approval",
            model: "local-model"
        ))

        let album = try XCTUnwrap(store.nextAlbumNeedingSummary(model: "local-model"))
        XCTAssertEqual(album.id, "album-1")
        XCTAssertEqual(album.name, "AB Series/Box 4/Item 2")
        XCTAssertEqual(album.pages.map(\.id), [first.id, second.id])
        XCTAssertTrue(try store.saveAlbumSummary(
            for: album.id,
            summary: "An album of council transfer requests and approvals.",
            model: "local-model"
        ))
        XCTAssertNil(try store.nextAlbumNeedingSummary(model: "local-model"))
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 0)
        XCTAssertEqual(try store.summary(model: "local-model").summarizedAlbumCount, 1)
        XCTAssertEqual(
            try store.albumSummary(for: album.id, model: "local-model"),
            "An album of council transfer requests and approvals."
        )

        try store.upsert(makeDocument(asset: "asset-1", position: 0, text: "Revised council record text."))
        XCTAssertNil(try store.albumSummary(for: album.id, model: "local-model"))
        XCTAssertEqual(try store.pendingSummaryCount(model: "local-model"), 2)
    }

    func testProviderSwitchKeepsExistingSummariesAndMakesThemAvailable() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-provider-switch-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let page = makeDocument(asset: "asset-1", position: 0, text: "A historical record.")
        try store.upsert(page)
        XCTAssertTrue(try store.saveSummary(
            for: page.id,
            title: "Historical record",
            summary: "The record remains available.",
            model: "ollama-model"
        ))
        XCTAssertTrue(try store.saveAlbumSummary(
            for: "album-1",
            summary: "The prior folder summary remains available.",
            model: "ollama-model"
        ))

        XCTAssertEqual(
            try store.pendingSummaryCount(model: LanguageModelProvider.foundationModelIdentifier),
            2
        )
        let storedPage = try XCTUnwrap(store.photo(withIdentifier: page.id))
        XCTAssertEqual(storedPage.summaryTitle, "Historical record")
        XCTAssertEqual(storedPage.summaryText, "The record remains available.")
        XCTAssertEqual(
            try store.albumSummary(for: "album-1"),
            "The prior folder summary remains available."
        )
    }

    func testQueueCanSkipIndividualFailedItemsWithoutLosingOrdering() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-queue-skipping-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let pages = (0..<3).map {
            makeDocument(asset: "asset-\($0)", position: $0, text: "Page \($0) has OCR.")
        }
        for page in pages {
            try store.upsert(page)
        }

        XCTAssertEqual(try store.nextPageNeedingSummary(model: "test-model")?.id, pages[0].id)
        XCTAssertEqual(
            try store.nextPageNeedingSummary(model: "test-model", skipping: 1)?.id,
            pages[1].id
        )

        for page in pages {
            XCTAssertTrue(try store.saveSummary(
                for: page.id,
                title: "Page",
                summary: page.text,
                model: "test-model"
            ))
        }
        XCTAssertEqual(try store.nextPageNeedingKnowledgeExtraction(model: "test-model")?.id, pages[0].id)
        XCTAssertEqual(
            try store.nextPageNeedingKnowledgeExtraction(model: "test-model", skipping: 1)?.id,
            pages[1].id
        )
    }

    private func makeDocument(
        asset: String,
        position: Int,
        text: String,
        creationDate: Date? = nil
    ) -> OCRSearchDocument {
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
            importedAt: Date(),
            creationDate: creationDate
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
