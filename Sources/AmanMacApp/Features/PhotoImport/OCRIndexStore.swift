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

    let database: OpaquePointer
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let shouldRemoveLegacyJSON: Bool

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

    func existingPhotoState(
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

    func invalidateAlbumSummary(_ albumIdentifier: String) throws {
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

    func replaceHierarchy(photoID: String, hierarchy: [String], identifiers: [String]) throws {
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

    func readDocuments(_ statement: OpaquePointer) throws -> [OCRSearchDocument] {
        var documents: [OCRSearchDocument] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return documents }
            guard step == SQLITE_ROW else { throw databaseError() }
            documents.append(try readDocument(statement, startingAt: 0))
        }
    }

    func readResearchNote(_ statement: OpaquePointer) throws -> ResearchNote {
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

    func readDocument(_ statement: OpaquePointer, startingAt offset: Int32) throws -> OCRSearchDocument {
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

    func databaseError() -> OCRIndexError {
        OCRIndexError.database(String(cString: sqlite3_errmsg(database)))
    }

    static func stableID(assetIdentifier: String, albumIdentifier: String) -> String {
        "\(assetIdentifier)|\(albumIdentifier)"
    }

    static func databaseURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("Aman", isDirectory: true)
        .appendingPathComponent("photos.sqlite")
    }

    static func legacyJSONURL() throws -> URL {
        try databaseURL()
            .deletingLastPathComponent()
            .appendingPathComponent("ocr-index.json")
    }
}


enum OCRIndexError: LocalizedError {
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
