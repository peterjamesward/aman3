import Foundation
import SQLite3

enum SearchTermMode: String, CaseIterable, Identifiable, Sendable {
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

    init(
        folderCount: Int,
        albumCount: Int,
        imageCount: Int,
        summarizedPageCount: Int,
        summarizedAlbumCount: Int = 0
    ) {
        self.folderCount = folderCount
        self.albumCount = albumCount
        self.imageCount = imageCount
        self.summarizedPageCount = summarizedPageCount
        self.summarizedAlbumCount = summarizedAlbumCount
    }
}

final class OCRIndexStore {
    static let summaryPromptVersion = 2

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
                    updated_at = ?
                WHERE asset_identifier = ? AND album_identifier = ?
                """)
            defer { sqlite3_finalize(update) }
            bind(folderIdentifier, to: update, at: 1)
            bind(document.imageName, to: update, at: 2)
            bind(try encode(document.hierarchy), to: update, at: 3)
            bind(try encode(document.hierarchyIdentifiers), to: update, at: 4)
            sqlite3_bind_int64(update, 5, Int64(document.albumPosition))
            bind(try encode(document.archiveFields), to: update, at: 6)
            sqlite3_bind_double(update, 7, Date().timeIntervalSince1970)
            bind(document.sourceAssetIdentifier, to: update, at: 8)
            bind(albumIdentifier, to: update, at: 9)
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
                    archive_fields_json, ocr_text, text_blocks_json, imported_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    ocr_text = excluded.ocr_text,
                    text_blocks_json = excluded.text_blocks_json,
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
            sqlite3_bind_double(insert, 13, Date().timeIntervalSince1970)
            try stepDone(insert)

            try updateSearchIndex(photoID: document.id)

            try replaceHierarchy(
                photoID: document.id,
                hierarchy: document.hierarchy,
                identifiers: document.hierarchyIdentifiers
            )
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
                   AND prompt_version = ? \(modelClause))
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
            summarizedAlbumCount: Int(sqlite3_column_int64(statement, 4))
        )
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

    func nextPageNeedingSummary(model: String) throws -> OCRSearchDocument? {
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
            LIMIT 1
            """)
        defer { sqlite3_finalize(statement) }
        bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.summaryPromptVersion))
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

    func nextAlbumNeedingSummary(model: String) throws -> OCRAlbum? {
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
            LIMIT 1
            """)
        defer { sqlite3_finalize(statement) }
        bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.summaryPromptVersion))
        bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.albumSummaryPromptVersion))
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

    func albumSummary(for albumIdentifier: String, model: String) throws -> String? {
        let statement = try prepare("""
            SELECT summary_text
            FROM album_summaries
            WHERE album_identifier = ?
              AND summary_model = ?
              AND prompt_version = ?
            """)
        defer { sqlite3_finalize(statement) }
        bind(albumIdentifier, to: statement, at: 1)
        bind(model, to: statement, at: 2)
        sqlite3_bind_int64(statement, 3, Int64(Self.albumSummaryPromptVersion))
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
                   snippet(photos_fts, 1, '', '', ' … ', 18)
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
                snippet: columnText(statement, 15)
            ))
        }
        return results
    }

    private static let documentColumns = """
        p.id, p.asset_identifier, p.image_name, p.hierarchy_json,
        p.hierarchy_ids_json, p.album_position, p.archive_fields_json,
        p.ocr_text, p.text_blocks_json, p.imported_at,
        p.summary_title, p.summary_text, p.summary_model, p.summary_prompt_version,
        p.possible_author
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
                updated_at REAL NOT NULL,
                summary_title TEXT,
                summary_text TEXT,
                possible_author TEXT,
                summary_model TEXT,
                summary_prompt_version INTEGER,
                UNIQUE(asset_identifier, album_identifier)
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
                USING fts5(photo_id UNINDEXED, ocr_text, archive_text, tokenize='unicode61 remove_diacritics 2');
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
            """)
        try ensureColumn("summary_title", declaration: "TEXT")
        try ensureColumn("summary_text", declaration: "TEXT")
        try ensureColumn("possible_author", declaration: "TEXT")
        try ensureColumn("summary_model", declaration: "TEXT")
        try ensureColumn("summary_prompt_version", declaration: "INTEGER")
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
                    importedAt: document.importedAt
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

    private func updateSearchIndex(photoID: String) throws {
        let delete = try prepare("DELETE FROM photos_fts WHERE photo_id = ?")
        defer { sqlite3_finalize(delete) }
        bind(photoID, to: delete, at: 1)
        try stepDone(delete)

        let select = try prepare("""
            SELECT ocr_text, archive_fields_json
            FROM photos
            WHERE id = ?
            """)
        defer { sqlite3_finalize(select) }
        bind(photoID, to: select, at: 1)
        guard sqlite3_step(select) == SQLITE_ROW else { return }
        let text = columnText(select, 0)
        let fields: ArchiveAlbumFields = try decode(columnText(select, 1))

        let archiveText = [fields.code, fields.series, fields.piece, fields.item]
            .compactMap { $0 }
            .joined(separator: " ")
        guard !text.isEmpty || !archiveText.isEmpty else { return }

        let insert = try prepare("""
            INSERT INTO photos_fts (photo_id, ocr_text, archive_text)
            VALUES (?, ?, ?)
            """)
        defer { sqlite3_finalize(insert) }
        bind(photoID, to: insert, at: 1)
        bind(text, to: insert, at: 2)
        bind(archiveText, to: insert, at: 3)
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
            summaryTitle: optionalColumnText(statement, offset + 10),
            summaryText: optionalColumnText(statement, offset + 11),
            possibleAuthor: optionalColumnText(statement, offset + 14),
            summaryModel: optionalColumnText(statement, offset + 12),
            summaryPromptVersion: sqlite3_column_type(statement, offset + 13) == SQLITE_NULL
                ? nil
                : Int(sqlite3_column_int64(statement, offset + 13))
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

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }

    private func optionalColumnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return columnText(statement, index)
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

    var errorDescription: String? {
        switch self {
        case .database(let message):
            "The local search database failed: \(message)"
        case .encoding:
            "An OCR record could not be encoded for storage."
        case .invalidHierarchy:
            "The Photos folder and album hierarchy is incomplete."
        }
    }
}
