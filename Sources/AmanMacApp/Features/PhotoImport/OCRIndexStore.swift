import Foundation
import SQLite3

enum SearchTermMode: String, CaseIterable, Codable, Identifiable, Equatable, Sendable {
    case any
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any of the terms"
        case .all: "All of the terms"
        }
    }

    var ftsOperator: String {
        switch self {
        case .any: " OR "
        case .all: " AND "
        }
    }
}

struct LibraryIndexSummary: Equatable, Sendable {
    let folderCount: Int
    let albumCount: Int
    let imageCount: Int
    let summarizedPageCount: Int
    let summarizedAlbumCount: Int
    let knowledgeEntryCount: Int

    init(
        folderCount: Int,
        albumCount: Int,
        imageCount: Int,
        summarizedPageCount: Int,
        summarizedAlbumCount: Int = 0,
        knowledgeEntryCount: Int = 0
    ) {
        self.folderCount = folderCount
        self.albumCount = albumCount
        self.imageCount = imageCount
        self.summarizedPageCount = summarizedPageCount
        self.summarizedAlbumCount = summarizedAlbumCount
        self.knowledgeEntryCount = knowledgeEntryCount
    }
}

final class OCRIndexStore {
    static let summaryPromptVersion = 2
    static let knowledgePromptVersion = 1
    static let knowledgeFactsPromptVersion = 2

    private let database: OpaquePointer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let shouldRemoveLegacyJSON: Bool

    init(databaseURL customURL: URL? = nil, migrateLegacyJSON: Bool = true) throws {
        let url = try customURL ?? Self.databaseURL()
        shouldRemoveLegacyJSON = customURL == nil
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var openedDatabase: OpaquePointer?
        let openResult = sqlite3_open_v2(
            url.path,
            &openedDatabase,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openResult == SQLITE_OK, let openedDatabase else {
            let message = openedDatabase.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database."
            if let openedDatabase {
                sqlite3_close(openedDatabase)
            }
            throw OCRIndexError.database(message)
        }

        database = openedDatabase
        sqlite3_busy_timeout(database, 5_000)
        try execute("PRAGMA foreign_keys = ON")
        try createSchema()
        try migrateResearchNoteCitationsIfNeeded()
        try migrateImageNoteSearchIndexIfNeeded()
        try migrateKnowledgeIdentityIfNeeded()
        try migrateKnowledgeTypeCatalogIfNeeded()
        try migrateKnowledgeCitationTypesIfNeeded()
        if customURL == nil, migrateLegacyJSON {
            try migrateLegacyJSONIfNeeded()
        }
    }

    deinit {
        sqlite3_close(database)
    }

    func containsProcessedImage(assetIdentifier: String, albumIdentifier: String) throws -> Bool {
        let statement = try prepare(
            "SELECT 1 FROM photos WHERE asset_identifier = ? AND album_identifier = ? LIMIT 1"
        )
        defer { sqlite3_finalize(statement) }
        bind(assetIdentifier, to: statement, at: 1)
        bind(albumIdentifier, to: statement, at: 2)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    private func existingPhotoState(
        assetIdentifier: String,
        albumIdentifier: String
    ) throws -> (text: String, hierarchy: [String], albumPosition: Int)? {
        let statement = try prepare("""
            SELECT ocr_text, hierarchy_json, album_position
            FROM photos
            WHERE asset_identifier = ? AND album_identifier = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(assetIdentifier, to: statement, at: 1)
        bind(albumIdentifier, to: statement, at: 2)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return (
            text: columnText(statement, 0),
            hierarchy: try decode(columnText(statement, 1)),
            albumPosition: Int(sqlite3_column_int64(statement, 2))
        )
    }

    private func invalidateAlbumSummary(_ albumIdentifier: String) throws {
        let statement = try prepare("DELETE FROM album_summaries WHERE album_identifier = ?")
        defer { sqlite3_finalize(statement) }
        bind(albumIdentifier, to: statement, at: 1)
        try stepDone(statement)
    }

    func refreshLocation(for document: OCRSearchDocument) throws {
        guard let albumIdentifier = document.hierarchyIdentifiers.last,
              let folderIdentifier = document.hierarchyIdentifiers.first else {
            throw OCRIndexError.invalidHierarchy
        }
        try transaction {
            let previousState = try existingPhotoState(
                assetIdentifier: document.sourceAssetIdentifier,
                albumIdentifier: albumIdentifier
            )
            let shouldInvalidateAlbumSummary = previousState.map {
                $0.hierarchy != document.hierarchy || $0.albumPosition != document.albumPosition
            } ?? false
            let update = try prepare("""
                UPDATE photos
                SET folder_identifier = ?, image_name = ?, hierarchy_json = ?,
                    hierarchy_ids_json = ?, album_position = ?, archive_fields_json = ?,
                    creation_date = ?, updated_at = ?
                WHERE asset_identifier = ? AND album_identifier = ?
                """)
            defer { sqlite3_finalize(update) }
            bind(folderIdentifier, to: update, at: 1)
            bind(document.imageName, to: update, at: 2)
            bind(try encode(document.hierarchy), to: update, at: 3)
            bind(try encode(document.hierarchyIdentifiers), to: update, at: 4)
            sqlite3_bind_int64(update, 5, Int64(document.albumPosition))
            bind(try encode(document.archiveFields), to: update, at: 6)
            bind(document.creationDate, to: update, at: 7)
            sqlite3_bind_double(update, 8, Date().timeIntervalSince1970)
            bind(document.sourceAssetIdentifier, to: update, at: 9)
            bind(albumIdentifier, to: update, at: 10)
            try stepDone(update)

            guard sqlite3_changes(database) > 0 else { return }
            let id = "\(document.sourceAssetIdentifier)|\(albumIdentifier)"
            try updateSearchIndex(photoID: id)
            try replaceHierarchy(photoID: id, hierarchy: document.hierarchy, identifiers: document.hierarchyIdentifiers)
            if shouldInvalidateAlbumSummary {
                try invalidateAlbumSummary(albumIdentifier)
            }
        }
    }

    func upsert(_ document: OCRSearchDocument) throws {
        guard let albumIdentifier = document.hierarchyIdentifiers.last,
              let folderIdentifier = document.hierarchyIdentifiers.first else {
            throw OCRIndexError.invalidHierarchy
        }

        try transaction {
            let previousState = try existingPhotoState(
                assetIdentifier: document.sourceAssetIdentifier,
                albumIdentifier: albumIdentifier
            )
            let insert = try prepare("""
                INSERT INTO photos (
                    id, asset_identifier, album_identifier, folder_identifier,
                    image_name, hierarchy_json, hierarchy_ids_json, album_position,
                    archive_fields_json, ocr_text, text_blocks_json, imported_at,
                    creation_date, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(asset_identifier, album_identifier) DO UPDATE SET
                    id = excluded.id,
                    folder_identifier = excluded.folder_identifier,
                    image_name = excluded.image_name,
                    hierarchy_json = excluded.hierarchy_json,
                    hierarchy_ids_json = excluded.hierarchy_ids_json,
                    album_position = excluded.album_position,
                    archive_fields_json = excluded.archive_fields_json,
                    summary_title = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.summary_title END,
                    summary_text = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.summary_text END,
                    possible_author = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.possible_author END,
                    summary_model = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.summary_model END,
                    summary_prompt_version = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.summary_prompt_version END,
                    knowledge_model = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.knowledge_model END,
                    knowledge_prompt_version = CASE WHEN photos.ocr_text != excluded.ocr_text THEN NULL ELSE photos.knowledge_prompt_version END,
                    ocr_text = excluded.ocr_text,
                    text_blocks_json = excluded.text_blocks_json,
                    creation_date = excluded.creation_date,
                    updated_at = excluded.updated_at
                """)
            defer { sqlite3_finalize(insert) }

            bind(document.id, to: insert, at: 1)
            bind(document.sourceAssetIdentifier, to: insert, at: 2)
            bind(albumIdentifier, to: insert, at: 3)
            bind(folderIdentifier, to: insert, at: 4)
            bind(document.imageName, to: insert, at: 5)
            bind(try encode(document.hierarchy), to: insert, at: 6)
            bind(try encode(document.hierarchyIdentifiers), to: insert, at: 7)
            sqlite3_bind_int64(insert, 8, Int64(document.albumPosition))
            bind(try encode(document.archiveFields), to: insert, at: 9)
            bind(document.text, to: insert, at: 10)
            bind(try encode(document.textBlocks), to: insert, at: 11)
            sqlite3_bind_double(insert, 12, document.importedAt.timeIntervalSince1970)
            bind(document.creationDate, to: insert, at: 13)
            sqlite3_bind_double(insert, 14, Date().timeIntervalSince1970)
            try stepDone(insert)

            try updateSearchIndex(photoID: document.id)

            if previousState.map({ $0.text != document.text }) == true {
                let deleteSemanticChunks = try prepare(
                    "DELETE FROM semantic_chunks WHERE photo_id = ?"
                )
                defer { sqlite3_finalize(deleteSemanticChunks) }
                bind(document.id, to: deleteSemanticChunks, at: 1)
                try stepDone(deleteSemanticChunks)

                let deleteSemanticState = try prepare(
                    "DELETE FROM semantic_index_state WHERE photo_id = ?"
                )
                defer { sqlite3_finalize(deleteSemanticState) }
                bind(document.id, to: deleteSemanticState, at: 1)
                try stepDone(deleteSemanticState)
            }

            try replaceHierarchy(
                photoID: document.id,
                hierarchy: document.hierarchy,
                identifiers: document.hierarchyIdentifiers
            )
            if previousState.map({ $0.text != document.text }) == true {
                let deleteCitations = try prepare("DELETE FROM knowledge_citations WHERE photo_id = ?")
                defer { sqlite3_finalize(deleteCitations) }
                bind(document.id, to: deleteCitations, at: 1)
                try stepDone(deleteCitations)
                try execute("""
                    DELETE FROM knowledge_entities
                    WHERE NOT EXISTS (
                        SELECT 1 FROM knowledge_citations
                        WHERE knowledge_citations.entity_id = knowledge_entities.id
                    )
                    """)
            }
            let shouldInvalidateAlbumSummary = previousState.map {
                $0.text != document.text
                    || $0.hierarchy != document.hierarchy
                    || $0.albumPosition != document.albumPosition
            } ?? true
            if shouldInvalidateAlbumSummary {
                try invalidateAlbumSummary(albumIdentifier)
            }
        }
    }

    func deleteAllIndexedData() throws {
        try transaction {
            try execute("DELETE FROM photos_fts")
            try execute("DELETE FROM album_summaries")
            try execute("DELETE FROM semantic_chunks")
            try execute("DELETE FROM semantic_index_state")
            try execute("DELETE FROM knowledge_citations")
            try execute("DELETE FROM knowledge_entities")
            try execute("DELETE FROM knowledge_type_catalog")
            try execute("DELETE FROM photos")
        }

        if shouldRemoveLegacyJSON {
            let legacyURL = try Self.legacyJSONURL()
            if FileManager.default.fileExists(atPath: legacyURL.path) {
                try FileManager.default.removeItem(at: legacyURL)
            }
        }
    }

    func browseTree() throws -> [BrowseNode] {
        let statement = try prepare("""
            SELECT collection_identifier, parent_identifier, name, kind, depth, COUNT(*)
            FROM photo_hierarchy
            GROUP BY collection_identifier, parent_identifier, name, kind, depth
            ORDER BY depth, name COLLATE NOCASE
            """)
        defer { sqlite3_finalize(statement) }

        struct NodeRecord {
            let id: String
            let parentID: String?
            let name: String
            let kind: BrowseNode.Kind
            let count: Int
            let depth: Int
        }

        var records: [String: NodeRecord] = [:]
        var childIDs: [String: [String]] = [:]
        var rootIDs: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = columnText(statement, 0)
            let parentID = sqlite3_column_type(statement, 1) == SQLITE_NULL
                ? nil
                : columnText(statement, 1)
            let kind = BrowseNode.Kind(rawValue: columnText(statement, 3)) ?? .folder
            let record = NodeRecord(
                id: id,
                parentID: parentID,
                name: columnText(statement, 2),
                kind: kind,
                count: Int(sqlite3_column_int64(statement, 5)),
                depth: Int(sqlite3_column_int64(statement, 4))
            )
            records[id] = record
            if let parentID {
                childIDs[parentID, default: []].append(id)
            } else {
                rootIDs.append(id)
            }
        }

        func buildNode(_ id: String, ancestors: [String]) -> BrowseNode? {
            guard let record = records[id] else { return nil }
            let children = (childIDs[id] ?? [])
                .sorted { records[$0]?.name.localizedStandardCompare(records[$1]?.name ?? "") == .orderedAscending }
                .compactMap { buildNode($0, ancestors: ancestors + [record.name]) }
            return BrowseNode(
                id: record.id,
                parentID: record.parentID,
                name: record.name,
                kind: record.kind,
                photoCount: record.count,
                hierarchy: ancestors + [record.name],
                children: children.isEmpty ? nil : children
            )
        }

        return rootIDs
            .sorted { records[$0]?.name.localizedStandardCompare(records[$1]?.name ?? "") == .orderedAscending }
            .compactMap { buildNode($0, ancestors: []) }
    }

    func summary(model: String? = nil) throws -> LibraryIndexSummary {
        let modelClause = model == nil ? "" : "AND summary_model = ?"
        let statement = try prepare("""
            SELECT
                (SELECT COUNT(DISTINCT collection_identifier)
                 FROM photo_hierarchy WHERE kind = 'folder'),
                (SELECT COUNT(DISTINCT collection_identifier)
                 FROM photo_hierarchy WHERE kind = 'album'),
                (SELECT COUNT(DISTINCT photo_id) FROM photo_hierarchy),
                (SELECT COUNT(*) FROM photos
                 WHERE summary_title IS NOT NULL
                   AND summary_text IS NOT NULL
                   AND summary_prompt_version = ? \(modelClause)),
                (SELECT COUNT(*) FROM album_summaries
                 WHERE summary_text IS NOT NULL
                       AND prompt_version = ? \(modelClause)),
                    (SELECT COUNT(*) FROM knowledge_entities)
            """)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(Self.summaryPromptVersion))
        var index: Int32 = 2
        if let model { bind(model, to: statement, at: index); index += 1 }
        sqlite3_bind_int64(statement, index, Int64(Self.albumSummaryPromptVersion))
        index += 1
        if let model { bind(model, to: statement, at: index) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError() }
        return LibraryIndexSummary(
            folderCount: Int(sqlite3_column_int64(statement, 0)),
            albumCount: Int(sqlite3_column_int64(statement, 1)),
            imageCount: Int(sqlite3_column_int64(statement, 2)),
            summarizedPageCount: Int(sqlite3_column_int64(statement, 3)),
            summarizedAlbumCount: Int(sqlite3_column_int64(statement, 4)),
            knowledgeEntryCount: Int(sqlite3_column_int64(statement, 5))
        )
    }

    func knowledgeEntries() throws -> [KnowledgeBaseEntry] {
        let statement = try prepare("""
            SELECT e.id, e.title, c.types, c.observed_types, \(Self.documentColumns)
            FROM knowledge_entities e
            JOIN knowledge_citations c ON c.entity_id = e.id
            JOIN photos p ON p.id = c.photo_id
            ORDER BY e.title COLLATE NOCASE, p.hierarchy_json, p.album_position
            """)
        defer { sqlite3_finalize(statement) }

        var entries: [KnowledgeBaseEntry] = []
        var entryIndexes: [String: Int] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return entries }
            guard step == SQLITE_ROW else { throw databaseError() }

            let id = columnText(statement, 0)
            let types = KnowledgeEntityType.decodeStoredTypes(columnText(statement, 2))
            let observedTypes: [String] = try decode(columnText(statement, 3))
            let page = try readDocument(statement, startingAt: 4)
            if let index = entryIndexes[id] {
                entries[index].citations.append(page)
                let mergedTypes = Set(entries[index].types).union(types)
                entries[index].types = KnowledgeEntityType.ordered(mergedTypes)
                entries[index].observedTypes = Array(
                    Set(entries[index].observedTypes).union(observedTypes)
                ).sorted()
            } else {
                entryIndexes[id] = entries.count
                entries.append(KnowledgeBaseEntry(
                    id: id,
                    title: columnText(statement, 1),
                    types: types,
                    observedTypes: observedTypes,
                    citations: [page]
                ))
            }
        }
    }

    func rebuildKnowledgeBase() throws {
        try transaction {
            try execute("DELETE FROM knowledge_citations")
            try execute("DELETE FROM knowledge_entities")
            try execute("DELETE FROM knowledge_type_catalog")
            try execute("""
                UPDATE photos
                SET knowledge_model = NULL, knowledge_prompt_version = NULL
                WHERE length(trim(ocr_text)) > 0
                """)
        }
    }

    func pendingKnowledgeCount(model: String?) throws -> Int {
        let statement: OpaquePointer
        if let model {
            statement = try prepare("""
                SELECT COUNT(*) FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (
                    COALESCE(knowledge_model, '') != ?
                    OR COALESCE(knowledge_prompt_version, 0) != ?
                  )
                """)
            bind(model, to: statement, at: 1)
            sqlite3_bind_int64(statement, 2, Int64(Self.knowledgePromptVersion))
        } else {
            statement = try prepare("""
                SELECT COUNT(*) FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (
                    knowledge_model IS NULL
                    OR COALESCE(knowledge_prompt_version, 0) != ?
                  )
                """)
            sqlite3_bind_int64(statement, 1, Int64(Self.knowledgePromptVersion))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError() }
        return Int(sqlite3_column_int64(statement, 0))
    }

    func nextPageNeedingKnowledgeExtraction(
        model: String,
        skipping: Int = 0
    ) throws -> OCRSearchDocument? {
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos p
            WHERE length(trim(p.ocr_text)) > 0
              AND (
                COALESCE(p.knowledge_model, '') != ?
                OR COALESCE(p.knowledge_prompt_version, 0) != ?
              )
            ORDER BY p.imported_at, p.hierarchy_json, p.album_position
            LIMIT 1 OFFSET ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.knowledgePromptVersion))
        sqlite3_bind_int64(statement, 3, Int64(max(0, skipping)))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return try readDocument(statement, startingAt: 0)
    }

    func saveKnowledgeEntities(
        _ entities: [OllamaKnowledgeEntity],
        for photoID: String,
        model: String
    ) throws {
        let observedTypes = Set(entities.compactMap {
            KnowledgeEntityType.observedType(from: $0.observedType)
        })
        var detectedByName: [
            String: (title: String, types: Set<KnowledgeEntityType>, observedTypes: Set<String>)
        ] = [:]
        for entity in entities {
            guard let name = KnowledgeEntityName.canonical(entity.title) else { continue }
            var detected = detectedByName[name.key] ?? (name.title, [], [])
            detected.types.insert(entity.type)
            detected.observedTypes.insert(entity.observedType)
            detectedByName[name.key] = detected
        }

        try transaction {
            let existingCitations = try prepare(
                "SELECT entity_id FROM knowledge_citations WHERE photo_id = ?"
            )
            defer { sqlite3_finalize(existingCitations) }
            bind(photoID, to: existingCitations, at: 1)
            var affectedEntryIDs = Set(detectedByName.keys)
            while sqlite3_step(existingCitations) == SQLITE_ROW {
                affectedEntryIDs.insert(columnText(existingCitations, 0))
            }

            let deleteCitations = try prepare("DELETE FROM knowledge_citations WHERE photo_id = ?")
            defer { sqlite3_finalize(deleteCitations) }
            bind(photoID, to: deleteCitations, at: 1)
            try stepDone(deleteCitations)

            let insertEntity = try prepare("""
                INSERT OR IGNORE INTO knowledge_entities (id, title, type)
                VALUES (?, ?, ?)
                """)
            defer { sqlite3_finalize(insertEntity) }
            let insertObservedType = try prepare(
                "INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)"
            )
            defer { sqlite3_finalize(insertObservedType) }
            let readEntityTypes = try prepare("SELECT types FROM knowledge_citations WHERE entity_id = ?")
            defer { sqlite3_finalize(readEntityTypes) }
            let updateEntityTypes = try prepare("UPDATE knowledge_entities SET type = ? WHERE id = ?")
            defer { sqlite3_finalize(updateEntityTypes) }
            let insertCitation = try prepare("""
                INSERT OR IGNORE INTO knowledge_citations (entity_id, photo_id, types, observed_types)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertCitation) }

            for observedType in observedTypes {
                bind(observedType, to: insertObservedType, at: 1)
                try stepDone(insertObservedType)
                sqlite3_reset(insertObservedType)
                sqlite3_clear_bindings(insertObservedType)
            }

            for (entityID, detected) in detectedByName {
                sqlite3_reset(insertEntity)
                sqlite3_clear_bindings(insertEntity)
                bind(entityID, to: insertEntity, at: 1)
                bind(detected.title, to: insertEntity, at: 2)
                bind(KnowledgeEntityType.encodeStoredTypes(detected.types), to: insertEntity, at: 3)
                try stepDone(insertEntity)

                sqlite3_reset(insertCitation)
                sqlite3_clear_bindings(insertCitation)
                bind(entityID, to: insertCitation, at: 1)
                bind(photoID, to: insertCitation, at: 2)
                bind(KnowledgeEntityType.encodeStoredTypes(detected.types), to: insertCitation, at: 3)
                bind(try encode(detected.observedTypes.sorted()), to: insertCitation, at: 4)
                try stepDone(insertCitation)
            }

            for entityID in affectedEntryIDs {
                sqlite3_reset(readEntityTypes)
                sqlite3_clear_bindings(readEntityTypes)
                bind(entityID, to: readEntityTypes, at: 1)
                var mergedTypes = Set<KnowledgeEntityType>()
                while sqlite3_step(readEntityTypes) == SQLITE_ROW {
                    mergedTypes.formUnion(KnowledgeEntityType.decodeStoredTypes(columnText(readEntityTypes, 0)))
                }
                guard !mergedTypes.isEmpty else { continue }
                sqlite3_reset(updateEntityTypes)
                sqlite3_clear_bindings(updateEntityTypes)
                bind(KnowledgeEntityType.encodeStoredTypes(mergedTypes), to: updateEntityTypes, at: 1)
                bind(entityID, to: updateEntityTypes, at: 2)
                try stepDone(updateEntityTypes)
            }

            try execute("""
                DELETE FROM knowledge_entities
                WHERE NOT EXISTS (
                    SELECT 1 FROM knowledge_citations
                    WHERE knowledge_citations.entity_id = knowledge_entities.id
                )
                """)

            let updatePhoto = try prepare("""
                UPDATE photos
                SET knowledge_model = ?, knowledge_prompt_version = ?
                WHERE id = ? AND length(trim(ocr_text)) > 0
                """)
            defer { sqlite3_finalize(updatePhoto) }
            bind(model, to: updatePhoto, at: 1)
            sqlite3_bind_int64(updatePhoto, 2, Int64(Self.knowledgePromptVersion))
            bind(photoID, to: updatePhoto, at: 3)
            try stepDone(updatePhoto)
        }
    }

    func distinctKnowledgeTypes() throws -> [String] {
        let statement = try prepare("""
            SELECT type FROM knowledge_type_catalog
            ORDER BY type COLLATE NOCASE
            """)
        defer { sqlite3_finalize(statement) }
        var types: [String] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return types }
            guard step == SQLITE_ROW else { throw databaseError() }
            types.append(columnText(statement, 0))
        }
    }

    func cachedKnowledgeFacts(
        for entityID: String,
        sourceSignature: String,
        model: String
    ) throws -> String? {
        let statement = try prepare("""
            SELECT facts FROM knowledge_facts
            WHERE entity_id = ?
              AND source_signature = ?
              AND model = ?
              AND prompt_version = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(entityID, to: statement, at: 1)
        bind(sourceSignature, to: statement, at: 2)
        bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.knowledgeFactsPromptVersion))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return columnText(statement, 0)
    }

    func saveKnowledgeFacts(
        _ facts: String,
        for entityID: String,
        sourceSignature: String,
        model: String
    ) throws {
        let statement = try prepare("""
            INSERT OR REPLACE INTO knowledge_facts (
                entity_id, source_signature, model, prompt_version, facts, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(statement) }
        bind(entityID, to: statement, at: 1)
        bind(sourceSignature, to: statement, at: 2)
        bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.knowledgeFactsPromptVersion))
        bind(facts, to: statement, at: 5)
        sqlite3_bind_double(statement, 6, Date().timeIntervalSince1970)
        try stepDone(statement)
    }

    func pendingSummaryCount(model: String?) throws -> Int {
        let pageStatement: OpaquePointer
        if let model {
            pageStatement = try prepare("""
                SELECT COUNT(*)
                FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (
                    summary_text IS NULL OR summary_title IS NULL
                    OR COALESCE(summary_model, '') != ?
                    OR COALESCE(summary_prompt_version, 0) != ?
                  )
                """)
            bind(model, to: pageStatement, at: 1)
            sqlite3_bind_int64(pageStatement, 2, Int64(Self.summaryPromptVersion))
        } else {
            pageStatement = try prepare("""
                SELECT COUNT(*)
                FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (summary_text IS NULL OR summary_title IS NULL)
                """)
        }
        defer { sqlite3_finalize(pageStatement) }
        guard sqlite3_step(pageStatement) == SQLITE_ROW else { throw databaseError() }
        let pageCount = Int(sqlite3_column_int64(pageStatement, 0))

        let albumStatement: OpaquePointer
        if let model {
            albumStatement = try prepare("""
                SELECT COUNT(DISTINCT p.album_identifier)
                FROM photos p
                WHERE length(trim(p.ocr_text)) > 0
                  AND NOT EXISTS (
                    SELECT 1 FROM album_summaries s
                    WHERE s.album_identifier = p.album_identifier
                      AND s.summary_model = ?
                      AND s.prompt_version = ?
                  )
                """)
            bind(model, to: albumStatement, at: 1)
            sqlite3_bind_int64(albumStatement, 2, Int64(Self.albumSummaryPromptVersion))
        } else {
            albumStatement = try prepare("""
                SELECT COUNT(DISTINCT p.album_identifier)
                FROM photos p
                WHERE length(trim(p.ocr_text)) > 0
                  AND NOT EXISTS (
                    SELECT 1 FROM album_summaries s
                    WHERE s.album_identifier = p.album_identifier
                  )
                """)
        }
        defer { sqlite3_finalize(albumStatement) }
        guard sqlite3_step(albumStatement) == SQLITE_ROW else { throw databaseError() }
        return pageCount + Int(sqlite3_column_int64(albumStatement, 0))
    }

    func nextPageNeedingSummary(
        model: String,
        skipping: Int = 0
    ) throws -> OCRSearchDocument? {
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos p
            WHERE length(trim(p.ocr_text)) > 0
              AND (
                p.summary_text IS NULL OR p.summary_title IS NULL
                OR COALESCE(p.summary_model, '') != ?
                OR COALESCE(p.summary_prompt_version, 0) != ?
              )
            ORDER BY p.imported_at, p.hierarchy_json, p.album_position
            LIMIT 1 OFFSET ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.summaryPromptVersion))
        sqlite3_bind_int64(statement, 3, Int64(max(0, skipping)))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return try readDocument(statement, startingAt: 0)
    }

    func saveSummary(
        for photoID: String,
        title: String,
        summary: String,
        possibleAuthor: String? = nil,
        model: String
    ) throws -> Bool {
        var saved = false
        try transaction {
            let statement = try prepare("""
                UPDATE photos
                SET summary_title = ?, summary_text = ?, possible_author = ?, summary_model = ?, summary_prompt_version = ?
                WHERE id = ? AND length(trim(ocr_text)) > 0
                """)
            defer { sqlite3_finalize(statement) }
            bind(title, to: statement, at: 1)
            bind(summary, to: statement, at: 2)
            bind(possibleAuthor, to: statement, at: 3)
            bind(model, to: statement, at: 4)
            sqlite3_bind_int64(statement, 5, Int64(Self.summaryPromptVersion))
            bind(photoID, to: statement, at: 6)
            try stepDone(statement)
            saved = sqlite3_changes(database) > 0
            guard saved else { return }

            let invalidateAlbumSummary = try prepare("""
                DELETE FROM album_summaries
                WHERE album_identifier = (SELECT album_identifier FROM photos WHERE id = ?)
                """)
            defer { sqlite3_finalize(invalidateAlbumSummary) }
            bind(photoID, to: invalidateAlbumSummary, at: 1)
            try stepDone(invalidateAlbumSummary)
        }
        return saved
    }

    static let albumSummaryPromptVersion = 1

    func nextAlbumNeedingSummary(
        model: String,
        skipping: Int = 0
    ) throws -> OCRAlbum? {
        let statement = try prepare("""
            SELECT p.album_identifier
            FROM photos p
            WHERE length(trim(p.ocr_text)) > 0
            GROUP BY p.album_identifier
            HAVING COUNT(*) = SUM(
                CASE WHEN summary_title IS NOT NULL AND summary_text IS NOT NULL
                          AND summary_model = ? AND summary_prompt_version = ?
                     THEN 1 ELSE 0 END
            )
            AND NOT EXISTS (
                SELECT 1 FROM album_summaries s
                WHERE s.album_identifier = p.album_identifier
                  AND s.summary_model = ?
                  AND s.prompt_version = ?
            )
            ORDER BY MIN(p.imported_at), p.album_identifier
            LIMIT 1 OFFSET ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.summaryPromptVersion))
        bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.albumSummaryPromptVersion))
        sqlite3_bind_int64(statement, 5, Int64(max(0, skipping)))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let albumID = columnText(statement, 0)
        let pages = try photos(inCollectionIdentifier: albumID).filter {
            $0.summaryTitle != nil && $0.summaryText != nil
                && $0.summaryModel == model
                && $0.summaryPromptVersion == Self.summaryPromptVersion
        }
        guard let name = pages.first?.hierarchy.last, !pages.isEmpty else { return nil }
        return OCRAlbum(id: albumID, name: name, pages: pages)
    }

    func saveAlbumSummary(for albumIdentifier: String, summary: String, model: String) throws -> Bool {
        let statement = try prepare("""
            INSERT INTO album_summaries (album_identifier, summary_text, summary_model, prompt_version, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(album_identifier) DO UPDATE SET
                summary_text = excluded.summary_text,
                summary_model = excluded.summary_model,
                prompt_version = excluded.prompt_version,
                updated_at = excluded.updated_at
            """)
        defer { sqlite3_finalize(statement) }
        bind(albumIdentifier, to: statement, at: 1)
        bind(summary, to: statement, at: 2)
        bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.albumSummaryPromptVersion))
        sqlite3_bind_double(statement, 5, Date().timeIntervalSince1970)
        try stepDone(statement)
        return sqlite3_changes(database) > 0
    }

    func albumSummary(for albumIdentifier: String, model: String? = nil) throws -> String? {
        let modelClause = model == nil ? "" : "AND summary_model = ?"
        let statement = try prepare("""
            SELECT summary_text
            FROM album_summaries
            WHERE album_identifier = ?
              \(modelClause)
              AND prompt_version = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(albumIdentifier, to: statement, at: 1)
        let promptVersionIndex: Int32
        if let model {
            bind(model, to: statement, at: 2)
            promptVersionIndex = 3
        } else {
            promptVersionIndex = 2
        }
        sqlite3_bind_int64(statement, promptVersionIndex, Int64(Self.albumSummaryPromptVersion))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return columnText(statement, 0)
    }

    func photos(inCollectionIdentifier identifier: String) throws -> [OCRSearchDocument] {
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos p
            JOIN photo_hierarchy h ON h.photo_id = p.id
            WHERE h.collection_identifier = ?
            ORDER BY p.hierarchy_json, p.album_position
            """)
        defer { sqlite3_finalize(statement) }
        bind(identifier, to: statement, at: 1)
        return try readDocuments(statement)
    }

    func allPhotos() throws -> [OCRSearchDocument] {
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos p
            ORDER BY p.hierarchy_json, p.album_position
            """)
        defer { sqlite3_finalize(statement) }
        return try readDocuments(statement)
    }

    func semanticIndexStates() throws -> [String: SemanticIndexState] {
        let statement = try prepare("""
            SELECT photo_id, content_hash, model_version
            FROM semantic_index_state
            """)
        defer { sqlite3_finalize(statement) }

        var states: [String: SemanticIndexState] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return states }
            guard step == SQLITE_ROW else { throw databaseError() }
            states[columnText(statement, 0)] = SemanticIndexState(
                contentHash: columnText(statement, 1),
                modelVersion: columnText(statement, 2)
            )
        }
    }

    func semanticChunks() throws -> [StoredSemanticChunk] {
        let statement = try prepare("""
            SELECT photo_id, chunk_text, embedding_json
            FROM semantic_chunks
            ORDER BY photo_id, chunk_index
            """)
        defer { sqlite3_finalize(statement) }

        var chunks: [StoredSemanticChunk] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return chunks }
            guard step == SQLITE_ROW else { throw databaseError() }
            chunks.append(StoredSemanticChunk(
                photoID: columnText(statement, 0),
                text: columnText(statement, 1),
                vector: try decode(columnText(statement, 2))
            ))
        }
    }

    func replaceSemanticIndex(
        for photoID: String,
        contentHash: String,
        modelVersion: String,
        chunks: [SemanticIndexChunk]
    ) throws {
        try transaction {
            let deleteChunks = try prepare("DELETE FROM semantic_chunks WHERE photo_id = ?")
            defer { sqlite3_finalize(deleteChunks) }
            bind(photoID, to: deleteChunks, at: 1)
            try stepDone(deleteChunks)

            let insertChunk = try prepare("""
                INSERT INTO semantic_chunks (photo_id, chunk_index, chunk_text, embedding_json)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertChunk) }
            for (index, chunk) in chunks.enumerated() {
                bind(photoID, to: insertChunk, at: 1)
                sqlite3_bind_int64(insertChunk, 2, Int64(index))
                bind(chunk.text, to: insertChunk, at: 3)
                bind(try encode(chunk.vector), to: insertChunk, at: 4)
                try stepDone(insertChunk)
                sqlite3_reset(insertChunk)
                sqlite3_clear_bindings(insertChunk)
            }

            let saveState = try prepare("""
                INSERT INTO semantic_index_state (photo_id, content_hash, model_version)
                VALUES (?, ?, ?)
                ON CONFLICT(photo_id) DO UPDATE SET
                    content_hash = excluded.content_hash,
                    model_version = excluded.model_version
                """)
            defer { sqlite3_finalize(saveState) }
            bind(photoID, to: saveState, at: 1)
            bind(contentHash, to: saveState, at: 2)
            bind(modelVersion, to: saveState, at: 3)
            try stepDone(saveState)
        }
    }

    func photo(withIdentifier identifier: String) throws -> OCRSearchDocument? {
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos p
            WHERE p.id = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(identifier, to: statement, at: 1)
        return try readDocuments(statement).first
    }

    func saveImageNote(_ note: String?, forPhotoIdentifier identifier: String) throws {
        let normalizedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try transaction {
            let update = try prepare("UPDATE photos SET image_note = ? WHERE id = ?")
            defer { sqlite3_finalize(update) }
            bind(normalizedNote, to: update, at: 1)
            bind(identifier, to: update, at: 2)
            try stepDone(update)
            guard sqlite3_changes(database) > 0 else { throw OCRIndexError.photoNotFound }
            try updateSearchIndex(photoID: identifier)
        }
    }

    func researchNote(
        workspaceID: UUID,
        forPhotoIdentifier photoID: String
    ) throws -> ResearchNote? {
        let statement = try prepare("""
            SELECT workspace_id, photo_id, markdown, created_at, updated_at, citation_json
            FROM research_notes
            WHERE workspace_id = ? AND photo_id = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(workspaceID.uuidString.lowercased(), to: statement, at: 1)
        bind(photoID, to: statement, at: 2)
        let result = sqlite3_step(statement)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW else { throw databaseError() }
        return try readResearchNote(statement)
    }

    func researchNotes(workspaceID: UUID) throws -> [ResearchNote] {
        let statement = try prepare("""
            SELECT workspace_id, photo_id, markdown, created_at, updated_at, citation_json
            FROM research_notes
            WHERE workspace_id = ?
            ORDER BY created_at, photo_id
            """)
        defer { sqlite3_finalize(statement) }
        bind(workspaceID.uuidString.lowercased(), to: statement, at: 1)

        var notes: [ResearchNote] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return notes }
            guard result == SQLITE_ROW else { throw databaseError() }
            notes.append(try readResearchNote(statement))
        }
    }

    @discardableResult
    func saveResearchNote(_ note: ResearchNote) throws -> ResearchNote {
        var noteToSave = note
        if noteToSave.citation == nil, let page = try photo(withIdentifier: note.photoID) {
            noteToSave.citation = ContentCard.Citation(researchNotePage: page)
        }
        try transaction {
            let statement = try prepare("""
                INSERT INTO research_notes (
                    workspace_id, photo_id, markdown, citation_json, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(workspace_id, photo_id) DO UPDATE SET
                    markdown = excluded.markdown,
                    citation_json = COALESCE(excluded.citation_json, research_notes.citation_json),
                    updated_at = excluded.updated_at
                """)
            defer { sqlite3_finalize(statement) }
            bind(noteToSave.workspaceID.uuidString.lowercased(), to: statement, at: 1)
            bind(noteToSave.photoID, to: statement, at: 2)
            bind(noteToSave.markdown, to: statement, at: 3)
            if let citation = noteToSave.citation {
                bind(try encode(citation), to: statement, at: 4)
            } else {
                sqlite3_bind_null(statement, 4)
            }
            sqlite3_bind_double(statement, 5, noteToSave.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 6, noteToSave.updatedAt.timeIntervalSince1970)
            try stepDone(statement)
        }
        return noteToSave
    }

    func deleteResearchNote(workspaceID: UUID, forPhotoIdentifier photoID: String) throws {
        let statement = try prepare("""
            DELETE FROM research_notes
            WHERE workspace_id = ? AND photo_id = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(workspaceID.uuidString.lowercased(), to: statement, at: 1)
        bind(photoID, to: statement, at: 2)
        try stepDone(statement)
    }

    func copyResearchNotes(from sourceWorkspaceID: UUID, to destinationWorkspaceID: UUID) throws {
        try transaction {
            let statement = try prepare("""
                INSERT INTO research_notes (
                    workspace_id, photo_id, markdown, citation_json, created_at, updated_at
                )
                SELECT ?, photo_id, markdown, citation_json, created_at, updated_at
                FROM research_notes
                WHERE workspace_id = ?
                """)
            defer { sqlite3_finalize(statement) }
            bind(destinationWorkspaceID.uuidString.lowercased(), to: statement, at: 1)
            bind(sourceWorkspaceID.uuidString.lowercased(), to: statement, at: 2)
            try stepDone(statement)
        }
    }

    func deleteResearchNotes(workspaceID: UUID) throws {
        let statement = try prepare("DELETE FROM research_notes WHERE workspace_id = ?")
        defer { sqlite3_finalize(statement) }
        bind(workspaceID.uuidString.lowercased(), to: statement, at: 1)
        try stepDone(statement)
    }

    func matchingPhotos(_ query: String, termMode: SearchTermMode = .all) throws -> [OCRSearchDocument] {
        let tokens = Self.searchTokens(query)
        guard !tokens.isEmpty else { return [] }
        let matchQuery = tokens.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            .joined(separator: termMode.ftsOperator)
        let statement = try prepare("""
            SELECT \(Self.documentColumns)
            FROM photos_fts
            JOIN photos p ON p.id = photos_fts.photo_id
            WHERE photos_fts MATCH ?
            ORDER BY p.hierarchy_json, p.album_position
            """)
        defer { sqlite3_finalize(statement) }
        bind(matchQuery, to: statement, at: 1)
        return try readDocuments(statement)
    }

    func search(
        _ query: String,
        inCollectionIdentifier identifier: String? = nil,
        limit: Int = 200,
        termMode: SearchTermMode = .all
    ) throws -> [OCRSearchResult] {
        let tokens = Self.searchTokens(query)
        guard !tokens.isEmpty else { return [] }
        let matchQuery = tokens.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            .joined(separator: termMode.ftsOperator)
        let scopeClause = identifier == nil
            ? ""
            : "AND EXISTS (SELECT 1 FROM photo_hierarchy h WHERE h.photo_id = p.id AND h.collection_identifier = ?)"
        let statement = try prepare("""
            SELECT \(Self.documentColumns),
                   snippet(photos_fts, -1, '', '', ' … ', 18)
            FROM photos_fts
            JOIN photos p ON p.id = photos_fts.photo_id
            WHERE photos_fts MATCH ? \(scopeClause)
            ORDER BY bm25(photos_fts)
            LIMIT ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(matchQuery, to: statement, at: 1)
        var limitIndex: Int32 = 2
        if let identifier {
            bind(identifier, to: statement, at: 2)
            limitIndex = 3
        }
        sqlite3_bind_int64(statement, limitIndex, Int64(limit))

        var results: [OCRSearchResult] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw databaseError() }
            let document = try readDocument(statement, startingAt: 0)
            results.append(OCRSearchResult(
                document: document,
                snippet: columnText(statement, 17)
            ))
        }
        return results
    }

    private static let documentColumns = """
        p.id, p.asset_identifier, p.image_name, p.hierarchy_json,
        p.hierarchy_ids_json, p.album_position, p.archive_fields_json,
        p.ocr_text, p.text_blocks_json, p.imported_at, p.creation_date,
        p.summary_title, p.summary_text, p.summary_model, p.summary_prompt_version,
        p.possible_author, p.image_note
        """

    private static func searchTokens(_ query: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}_]+") else { return [] }
        let range = NSRange(query.startIndex..<query.endIndex, in: query)
        return regex.matches(in: query, range: range).compactMap {
            Range($0.range, in: query).map { String(query[$0]) }
        }
    }

    private func createSchema() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS photos (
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
                creation_date REAL,
                updated_at REAL NOT NULL,
                summary_title TEXT,
                summary_text TEXT,
                possible_author TEXT,
                summary_model TEXT,
                summary_prompt_version INTEGER,
                knowledge_model TEXT,
                knowledge_prompt_version INTEGER,
                image_note TEXT NOT NULL DEFAULT '',
                UNIQUE(asset_identifier, album_identifier)
            );
            CREATE TABLE IF NOT EXISTS semantic_index_state (
                photo_id TEXT PRIMARY KEY NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                content_hash TEXT NOT NULL,
                model_version TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS research_notes (
                workspace_id TEXT NOT NULL,
                photo_id TEXT NOT NULL,
                markdown TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                citation_json TEXT,
                PRIMARY KEY(workspace_id, photo_id)
            );
            CREATE TABLE IF NOT EXISTS semantic_chunks (
                photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                chunk_index INTEGER NOT NULL,
                chunk_text TEXT NOT NULL,
                embedding_json TEXT NOT NULL,
                PRIMARY KEY(photo_id, chunk_index)
            );
            CREATE TABLE IF NOT EXISTS photo_hierarchy (
                photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                depth INTEGER NOT NULL,
                collection_identifier TEXT NOT NULL,
                parent_identifier TEXT,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                PRIMARY KEY(photo_id, depth)
            );
            CREATE INDEX IF NOT EXISTS idx_photo_hierarchy_collection
                ON photo_hierarchy(collection_identifier);
            CREATE INDEX IF NOT EXISTS idx_photos_album_identifier
                ON photos(album_identifier);
            CREATE VIRTUAL TABLE IF NOT EXISTS photos_fts
                USING fts5(photo_id UNINDEXED, ocr_text, archive_text, image_note, tokenize='unicode61 remove_diacritics 2');
            CREATE TABLE IF NOT EXISTS metadata (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS album_summaries (
                album_identifier TEXT PRIMARY KEY,
                summary_text TEXT NOT NULL,
                summary_model TEXT NOT NULL,
                prompt_version INTEGER NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS knowledge_entities (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                type TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS knowledge_citations (
                entity_id TEXT NOT NULL REFERENCES knowledge_entities(id) ON DELETE CASCADE,
                photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                types TEXT NOT NULL DEFAULT '',
                observed_types TEXT NOT NULL DEFAULT '[]',
                PRIMARY KEY(entity_id, photo_id)
            );
            CREATE TABLE IF NOT EXISTS knowledge_type_catalog (
                type TEXT PRIMARY KEY
            );
            CREATE TABLE IF NOT EXISTS knowledge_facts (
                entity_id TEXT NOT NULL REFERENCES knowledge_entities(id) ON DELETE CASCADE,
                source_signature TEXT NOT NULL,
                model TEXT NOT NULL,
                prompt_version INTEGER NOT NULL,
                facts TEXT NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(entity_id, source_signature, model, prompt_version)
            );
            """)
        try ensureColumn("summary_title", declaration: "TEXT")
        try ensureColumn("summary_text", declaration: "TEXT")
        try ensureColumn("possible_author", declaration: "TEXT")
        try ensureColumn("creation_date", declaration: "REAL")
        try ensureColumn("summary_model", declaration: "TEXT")
        try ensureColumn("summary_prompt_version", declaration: "INTEGER")
        try ensureColumn("knowledge_model", declaration: "TEXT")
        try ensureColumn("knowledge_prompt_version", declaration: "INTEGER")
        try ensureColumn("image_note", declaration: "TEXT NOT NULL DEFAULT ''")
        try ensureTableColumn("research_notes", name: "citation_json", declaration: "TEXT")
        try ensureTableColumn(
            "knowledge_citations",
            name: "types",
            declaration: "TEXT NOT NULL DEFAULT ''"
        )
        try ensureTableColumn(
            "knowledge_citations",
            name: "observed_types",
            declaration: "TEXT NOT NULL DEFAULT '[]'"
        )
    }

    private func migrateResearchNoteCitationsIfNeeded() throws {
        let statement = try prepare("""
            SELECT workspace_id, photo_id
            FROM research_notes
            WHERE citation_json IS NULL
            """)
        defer { sqlite3_finalize(statement) }

        var notes: [(workspaceID: String, photoID: String)] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw databaseError() }
            notes.append((columnText(statement, 0), columnText(statement, 1)))
        }
        guard !notes.isEmpty else { return }

        try transaction {
            let update = try prepare("""
                UPDATE research_notes
                SET citation_json = ?
                WHERE workspace_id = ? AND photo_id = ? AND citation_json IS NULL
                """)
            defer { sqlite3_finalize(update) }
            for note in notes {
                guard let page = try photo(withIdentifier: note.photoID) else { continue }
                sqlite3_reset(update)
                sqlite3_clear_bindings(update)
                bind(try encode(ContentCard.Citation(researchNotePage: page)), to: update, at: 1)
                bind(note.workspaceID, to: update, at: 2)
                bind(note.photoID, to: update, at: 3)
                try stepDone(update)
            }
        }
    }

    private func migrateImageNoteSearchIndexIfNeeded() throws {
        guard try !tableHasColumn("photos_fts", name: "image_note") else { return }
        try transaction {
            try execute("DROP TABLE IF EXISTS photos_fts")
            try execute("""
                CREATE VIRTUAL TABLE photos_fts
                USING fts5(photo_id UNINDEXED, ocr_text, archive_text, image_note, tokenize='unicode61 remove_diacritics 2')
                """)

            let select = try prepare("SELECT id FROM photos")
            var photoIDs: [String] = []
            while sqlite3_step(select) == SQLITE_ROW {
                photoIDs.append(columnText(select, 0))
            }
            sqlite3_finalize(select)
            for photoID in photoIDs {
                try updateSearchIndex(photoID: photoID)
            }
        }
    }

    private func migrateKnowledgeIdentityIfNeeded() throws {
        guard try metadataValue(for: "knowledge_identity_version") != "2" else { return }

        struct MigratedEntry {
            let title: String
            var types: Set<KnowledgeEntityType>
            var citationIDs: Set<String>
        }

        let citationsStatement = try prepare("SELECT entity_id, photo_id FROM knowledge_citations")
        defer { sqlite3_finalize(citationsStatement) }
        var citationIDsByEntry: [String: Set<String>] = [:]
        while sqlite3_step(citationsStatement) == SQLITE_ROW {
            citationIDsByEntry[columnText(citationsStatement, 0), default: []]
                .insert(columnText(citationsStatement, 1))
        }

        let entriesStatement = try prepare("SELECT id, title, type FROM knowledge_entities")
        defer { sqlite3_finalize(entriesStatement) }
        var migratedEntries: [String: MigratedEntry] = [:]
        while sqlite3_step(entriesStatement) == SQLITE_ROW {
            let id = columnText(entriesStatement, 0)
            guard let name = KnowledgeEntityName.canonical(columnText(entriesStatement, 1)) else { continue }
            let types = Set(KnowledgeEntityType.decodeStoredTypes(columnText(entriesStatement, 2)))
            if var entry = migratedEntries[name.key] {
                entry.types.formUnion(types)
                entry.citationIDs.formUnion(citationIDsByEntry[id] ?? [])
                migratedEntries[name.key] = entry
            } else {
                migratedEntries[name.key] = MigratedEntry(
                    title: name.title,
                    types: types,
                    citationIDs: citationIDsByEntry[id] ?? []
                )
            }
        }

        try transaction {
            try execute("DELETE FROM knowledge_citations")
            try execute("DELETE FROM knowledge_entities")
            let insertEntity = try prepare("""
                INSERT INTO knowledge_entities (id, title, type) VALUES (?, ?, ?)
                """)
            defer { sqlite3_finalize(insertEntity) }
            let insertCitation = try prepare("""
                INSERT INTO knowledge_citations (entity_id, photo_id, types, observed_types)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertCitation) }
            let insertObservedType = try prepare(
                "INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)"
            )
            defer { sqlite3_finalize(insertObservedType) }

            for (id, entry) in migratedEntries where !entry.citationIDs.isEmpty {
                bind(id, to: insertEntity, at: 1)
                bind(entry.title, to: insertEntity, at: 2)
                bind(KnowledgeEntityType.encodeStoredTypes(entry.types), to: insertEntity, at: 3)
                try stepDone(insertEntity)
                sqlite3_reset(insertEntity)
                sqlite3_clear_bindings(insertEntity)
                for type in entry.types {
                    bind(type.rawValue, to: insertObservedType, at: 1)
                    try stepDone(insertObservedType)
                    sqlite3_reset(insertObservedType)
                    sqlite3_clear_bindings(insertObservedType)
                }

                for photoID in entry.citationIDs {
                    bind(id, to: insertCitation, at: 1)
                    bind(photoID, to: insertCitation, at: 2)
                    bind(KnowledgeEntityType.encodeStoredTypes(entry.types), to: insertCitation, at: 3)
                    bind(try encode(entry.types.map(\.rawValue).sorted()), to: insertCitation, at: 4)
                    try stepDone(insertCitation)
                    sqlite3_reset(insertCitation)
                    sqlite3_clear_bindings(insertCitation)
                }
            }
            try setMetadata("knowledge_identity_version", value: "2")
        }
    }

    private func migrateKnowledgeTypeCatalogIfNeeded() throws {
        guard try metadataValue(for: "knowledge_type_catalog_version") != "1" else { return }
        let statement = try prepare("SELECT type FROM knowledge_entities")
        defer { sqlite3_finalize(statement) }
        var types = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            types.formUnion(
                KnowledgeEntityType.decodeStoredTypes(columnText(statement, 0)).map(\.rawValue)
            )
        }

        try transaction {
            let insert = try prepare("INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)")
            defer { sqlite3_finalize(insert) }
            for type in types {
                bind(type, to: insert, at: 1)
                try stepDone(insert)
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
            }
            try setMetadata("knowledge_type_catalog_version", value: "1")
        }
    }

    private func migrateKnowledgeCitationTypesIfNeeded() throws {
        guard try metadataValue(for: "knowledge_citation_types_version") != "1" else { return }
        let statement = try prepare("""
            SELECT entity_id, photo_id, types, observed_types
            FROM knowledge_citations
            """)
        defer { sqlite3_finalize(statement) }
        var updates: [(entityID: String, photoID: String, types: [String])] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let observedTypes: [String] = try decode(columnText(statement, 3))
            guard observedTypes.isEmpty else { continue }
            updates.append((
                entityID: columnText(statement, 0),
                photoID: columnText(statement, 1),
                types: KnowledgeEntityType.decodeStoredTypes(columnText(statement, 2)).map(\.rawValue)
            ))
        }

        try transaction {
            let update = try prepare("""
                UPDATE knowledge_citations SET observed_types = ?
                WHERE entity_id = ? AND photo_id = ?
                """)
            defer { sqlite3_finalize(update) }
            for citation in updates {
                bind(try encode(citation.types), to: update, at: 1)
                bind(citation.entityID, to: update, at: 2)
                bind(citation.photoID, to: update, at: 3)
                try stepDone(update)
                sqlite3_reset(update)
                sqlite3_clear_bindings(update)
            }
            try setMetadata("knowledge_citation_types_version", value: "1")
        }
    }

    private func migrateLegacyJSONIfNeeded() throws {
        guard try metadataValue(for: "legacy_json_migrated") != "1" else { return }
        let legacyURL = try Self.legacyJSONURL()
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            let data = try Data(contentsOf: legacyURL)
            let legacyDocuments = try decoder.decode([OCRSearchDocument].self, from: data)
            for document in legacyDocuments {
                guard let albumIdentifier = document.hierarchyIdentifiers.last else { continue }
                let migrated = OCRSearchDocument(
                    id: Self.stableID(assetIdentifier: document.sourceAssetIdentifier, albumIdentifier: albumIdentifier),
                    sourceAssetIdentifier: document.sourceAssetIdentifier,
                    imageName: document.imageName,
                    hierarchy: document.hierarchy,
                    hierarchyIdentifiers: document.hierarchyIdentifiers,
                    albumPosition: document.albumPosition,
                    archiveFields: document.archiveFields,
                    text: document.text,
                    textBlocks: document.textBlocks,
                    importedAt: document.importedAt,
                    creationDate: document.creationDate
                )
                try upsert(migrated)
            }
        }
        try setMetadata("legacy_json_migrated", value: "1")
    }

    private func replaceHierarchy(photoID: String, hierarchy: [String], identifiers: [String]) throws {
        guard hierarchy.count == identifiers.count else {
            throw OCRIndexError.invalidHierarchy
        }
        let delete = try prepare("DELETE FROM photo_hierarchy WHERE photo_id = ?")
        defer { sqlite3_finalize(delete) }
        bind(photoID, to: delete, at: 1)
        try stepDone(delete)

        let insert = try prepare("""
            INSERT INTO photo_hierarchy (
                photo_id, depth, collection_identifier, parent_identifier, name, kind
            ) VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(insert) }
        for depth in hierarchy.indices {
            sqlite3_reset(insert)
            sqlite3_clear_bindings(insert)
            bind(photoID, to: insert, at: 1)
            sqlite3_bind_int64(insert, 2, Int64(depth))
            bind(identifiers[depth], to: insert, at: 3)
            if depth == 0 {
                sqlite3_bind_null(insert, 4)
            } else {
                bind(identifiers[depth - 1], to: insert, at: 4)
            }
            bind(hierarchy[depth], to: insert, at: 5)
            bind(depth == hierarchy.count - 1 ? BrowseNode.Kind.album.rawValue : BrowseNode.Kind.folder.rawValue, to: insert, at: 6)
            try stepDone(insert)
        }
    }

    private func ensureColumn(_ name: String, declaration: String) throws {
        let statement = try prepare("PRAGMA table_info(photos)")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if columnText(statement, 1) == name { return }
        }
        try execute("ALTER TABLE photos ADD COLUMN \(name) \(declaration)")
    }

    private func tableHasColumn(_ table: String, name: String) throws -> Bool {
        let statement = try prepare("PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if columnText(statement, 1) == name { return true }
        }
        return false
    }

    private func ensureTableColumn(_ table: String, name: String, declaration: String) throws {
        let statement = try prepare("PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if columnText(statement, 1) == name { return }
        }
        try execute("ALTER TABLE \(table) ADD COLUMN \(name) \(declaration)")
    }

    private func updateSearchIndex(photoID: String) throws {
        let delete = try prepare("DELETE FROM photos_fts WHERE photo_id = ?")
        defer { sqlite3_finalize(delete) }
        bind(photoID, to: delete, at: 1)
        try stepDone(delete)

        let select = try prepare("""
            SELECT ocr_text, archive_fields_json, image_note
            FROM photos
            WHERE id = ?
            """)
        defer { sqlite3_finalize(select) }
        bind(photoID, to: select, at: 1)
        guard sqlite3_step(select) == SQLITE_ROW else { return }
        let text = columnText(select, 0)
        let fields: ArchiveAlbumFields = try decode(columnText(select, 1))
        let note = columnText(select, 2)

        let archiveText = [fields.code, fields.series, fields.piece, fields.item]
            .compactMap { $0 }
            .joined(separator: " ")
        guard !text.isEmpty || !archiveText.isEmpty || !note.isEmpty else { return }

        let insert = try prepare("""
            INSERT INTO photos_fts (photo_id, ocr_text, archive_text, image_note)
            VALUES (?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(insert) }
        bind(photoID, to: insert, at: 1)
        bind(text, to: insert, at: 2)
        bind(archiveText, to: insert, at: 3)
        bind(note, to: insert, at: 4)
        try stepDone(insert)
    }

    private func readDocuments(_ statement: OpaquePointer) throws -> [OCRSearchDocument] {
        var documents: [OCRSearchDocument] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return documents }
            guard step == SQLITE_ROW else { throw databaseError() }
            documents.append(try readDocument(statement, startingAt: 0))
        }
    }

    private func readResearchNote(_ statement: OpaquePointer) throws -> ResearchNote {
        guard let workspaceID = UUID(uuidString: columnText(statement, 0)) else {
            throw OCRIndexError.invalidResearchNote
        }
        return ResearchNote(
            workspaceID: workspaceID,
            photoID: columnText(statement, 1),
            markdown: columnText(statement, 2),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4)),
            citation: try optionalColumnText(statement, 5).map { try decode($0) }
        )
    }

    private func readDocument(_ statement: OpaquePointer, startingAt offset: Int32) throws -> OCRSearchDocument {
        let hierarchy: [String] = try decode(columnText(statement, offset + 3))
        let hierarchyIdentifiers: [String] = try decode(columnText(statement, offset + 4))
        return OCRSearchDocument(
            id: columnText(statement, offset),
            sourceAssetIdentifier: columnText(statement, offset + 1),
            imageName: columnText(statement, offset + 2),
            hierarchy: hierarchy,
            hierarchyIdentifiers: hierarchyIdentifiers,
            albumPosition: Int(sqlite3_column_int64(statement, offset + 5)),
            archiveFields: try decode(columnText(statement, offset + 6)),
            text: columnText(statement, offset + 7),
            textBlocks: try decode(columnText(statement, offset + 8)),
            importedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, offset + 9)),
            creationDate: optionalColumnDate(statement, offset + 10),
            summaryTitle: optionalColumnText(statement, offset + 11),
            summaryText: optionalColumnText(statement, offset + 12),
            possibleAuthor: optionalColumnText(statement, offset + 15),
            summaryModel: optionalColumnText(statement, offset + 13),
            summaryPromptVersion: sqlite3_column_type(statement, offset + 14) == SQLITE_NULL
                ? nil
                : Int(sqlite3_column_int64(statement, offset + 14)),
            imageNote: optionalColumnText(statement, offset + 16)
        )
    }

    private func metadataValue(for key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM metadata WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        bind(key, to: statement, at: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return columnText(statement, 0)
    }

    private func setMetadata(_ key: String, value: String) throws {
        let statement = try prepare("INSERT OR REPLACE INTO metadata (key, value) VALUES (?, ?)")
        defer { sqlite3_finalize(statement) }
        bind(key, to: statement, at: 1)
        bind(value, to: statement, at: 2)
        try stepDone(statement)
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw databaseError()
        }
        return statement
    }

    private func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, sql, nil, nil, &message)
        guard result == SQLITE_OK else {
            let detail = message.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(database))
            sqlite3_free(message)
            throw OCRIndexError.database(detail)
        }
    }

    private func stepDone(_ statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError() }
    }

    private func bind(_ value: String, to statement: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func bind(_ value: String?, to statement: OpaquePointer, at index: Int32) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        bind(value, to: statement, at: index)
    }

    private func bind(_ value: Date?, to statement: OpaquePointer, at index: Int32) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }

    private func optionalColumnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return columnText(statement, index)
    }

    private func optionalColumnDate(_ statement: OpaquePointer, _ index: Int32) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    private func encode<Value: Encodable>(_ value: Value) throws -> String {
        let data = try encoder.encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw OCRIndexError.encoding
        }
        return string
    }

    private func decode<Value: Decodable>(_ value: String) throws -> Value {
        try decoder.decode(Value.self, from: Data(value.utf8))
    }

    private func databaseError() -> OCRIndexError {
        OCRIndexError.database(String(cString: sqlite3_errmsg(database)))
    }

    private static func stableID(assetIdentifier: String, albumIdentifier: String) -> String {
        "\(assetIdentifier)|\(albumIdentifier)"
    }

    private static func databaseURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("Aman", isDirectory: true)
        .appendingPathComponent("photos.sqlite")
    }

    private static func legacyJSONURL() throws -> URL {
        try databaseURL()
            .deletingLastPathComponent()
            .appendingPathComponent("ocr-index.json")
    }
}

private enum OCRIndexError: LocalizedError {
    case database(String)
    case encoding
    case invalidHierarchy
    case invalidResearchNote
    case photoNotFound

    var errorDescription: String? {
        switch self {
        case .database(let message):
            "The local search database failed: \(message)"
        case .encoding:
            "An OCR record could not be encoded for storage."
        case .invalidHierarchy:
            "The Photos folder and album hierarchy is incomplete."
        case .invalidResearchNote:
            "A research note could not be read because its research window ID is invalid."
        case .photoNotFound:
            "The image note could not be saved because the image is no longer indexed."
        }
    }
}
