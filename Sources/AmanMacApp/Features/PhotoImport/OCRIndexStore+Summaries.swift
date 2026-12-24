import Foundation
import SQLite3

extension OCRIndexStore {
    func pendingSummaryCount(model: String?) throws -> Int {
        let pageStatement: OpaquePointer
        if let model {
            pageStatement = try db.prepare("""
                SELECT COUNT(*)
                FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (
                    summary_text IS NULL OR summary_title IS NULL
                    OR COALESCE(summary_model, '') != ?
                    OR COALESCE(summary_prompt_version, 0) != ?
                  )
                """)
            db.bind(model, to: pageStatement, at: 1)
            sqlite3_bind_int64(pageStatement, 2, Int64(Self.summaryPromptVersion))
        } else {
            pageStatement = try db.prepare("""
                SELECT COUNT(*)
                FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (summary_text IS NULL OR summary_title IS NULL)
                """)
        }
        defer { sqlite3_finalize(pageStatement) }
        guard sqlite3_step(pageStatement) == SQLITE_ROW else { throw db.lastError() }
        let pageCount = Int(sqlite3_column_int64(pageStatement, 0))

        let albumStatement: OpaquePointer
        if let model {
            albumStatement = try db.prepare("""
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
            db.bind(model, to: albumStatement, at: 1)
            sqlite3_bind_int64(albumStatement, 2, Int64(Self.albumSummaryPromptVersion))
        } else {
            albumStatement = try db.prepare("""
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
        guard sqlite3_step(albumStatement) == SQLITE_ROW else { throw db.lastError() }
        return pageCount + Int(sqlite3_column_int64(albumStatement, 0))
    }

    func nextPageNeedingSummary(
        model: String,
        skipping: Int = 0
    ) throws -> OCRSearchDocument? {
        let statement = try db.prepare("""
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
        db.bind(model, to: statement, at: 1)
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
        try db.transaction {
            let statement = try db.prepare("""
                UPDATE photos
                SET summary_title = ?, summary_text = ?, possible_author = ?, summary_model = ?, summary_prompt_version = ?
                WHERE id = ? AND length(trim(ocr_text)) > 0
                """)
            defer { sqlite3_finalize(statement) }
            db.bind(title, to: statement, at: 1)
            db.bind(summary, to: statement, at: 2)
            db.bind(possibleAuthor, to: statement, at: 3)
            db.bind(model, to: statement, at: 4)
            sqlite3_bind_int64(statement, 5, Int64(Self.summaryPromptVersion))
            db.bind(photoID, to: statement, at: 6)
            try db.stepDone(statement)
            saved = db.changes > 0
            guard saved else { return }

            let invalidateAlbumSummary = try db.prepare("""
                DELETE FROM album_summaries
                WHERE album_identifier = (SELECT album_identifier FROM photos WHERE id = ?)
                """)
            defer { sqlite3_finalize(invalidateAlbumSummary) }
            db.bind(photoID, to: invalidateAlbumSummary, at: 1)
            try db.stepDone(invalidateAlbumSummary)
        }
        return saved
    }

    static let albumSummaryPromptVersion = 1

    func nextAlbumNeedingSummary(
        model: String,
        skipping: Int = 0
    ) throws -> OCRAlbum? {
        let statement = try db.prepare("""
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
        db.bind(model, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(Self.summaryPromptVersion))
        db.bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.albumSummaryPromptVersion))
        sqlite3_bind_int64(statement, 5, Int64(max(0, skipping)))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let albumID = db.columnText(statement, 0)
        let pages = try photos(inCollectionIdentifier: albumID).filter {
            $0.summaryTitle != nil && $0.summaryText != nil
                && $0.summaryModel == model
                && $0.summaryPromptVersion == Self.summaryPromptVersion
        }
        guard let name = pages.first?.hierarchy.last, !pages.isEmpty else { return nil }
        return OCRAlbum(id: albumID, name: name, pages: pages)
    }

    func saveAlbumSummary(for albumIdentifier: String, summary: String, model: String) throws -> Bool {
        let statement = try db.prepare("""
            INSERT INTO album_summaries (album_identifier, summary_text, summary_model, prompt_version, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(album_identifier) DO UPDATE SET
                summary_text = excluded.summary_text,
                summary_model = excluded.summary_model,
                prompt_version = excluded.prompt_version,
                updated_at = excluded.updated_at
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(albumIdentifier, to: statement, at: 1)
        db.bind(summary, to: statement, at: 2)
        db.bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.albumSummaryPromptVersion))
        sqlite3_bind_double(statement, 5, Date().timeIntervalSince1970)
        try db.stepDone(statement)
        return db.changes > 0
    }

    func albumSummary(for albumIdentifier: String, model: String? = nil) throws -> String? {
        let modelClause = model == nil ? "" : "AND summary_model = ?"
        let statement = try db.prepare("""
            SELECT summary_text
            FROM album_summaries
            WHERE album_identifier = ?
              \(modelClause)
              AND prompt_version = ?
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(albumIdentifier, to: statement, at: 1)
        let promptVersionIndex: Int32
        if let model {
            db.bind(model, to: statement, at: 2)
            promptVersionIndex = 3
        } else {
            promptVersionIndex = 2
        }
        sqlite3_bind_int64(statement, promptVersionIndex, Int64(Self.albumSummaryPromptVersion))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return db.columnText(statement, 0)
    }
}
