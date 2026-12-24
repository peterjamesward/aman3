import Foundation
import SQLite3

extension OCRIndexStore {
    func matchingPhotos(_ query: String, termMode: SearchTermMode = .all) throws -> [OCRSearchDocument] {
        let tokens = Self.searchTokens(query)
        guard !tokens.isEmpty else { return [] }
        let matchQuery = tokens.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            .joined(separator: termMode.ftsOperator)
        let statement = try db.prepare("""
            SELECT \(Self.documentColumns)
            FROM photos_fts
            JOIN photos p ON p.id = photos_fts.photo_id
            WHERE photos_fts MATCH ?
            ORDER BY p.hierarchy_json, p.album_position
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(matchQuery, to: statement, at: 1)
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
        let statement = try db.prepare("""
            SELECT \(Self.documentColumns),
                   snippet(photos_fts, -1, '', '', ' … ', 18)
            FROM photos_fts
            JOIN photos p ON p.id = photos_fts.photo_id
            WHERE photos_fts MATCH ? \(scopeClause)
            ORDER BY bm25(photos_fts)
            LIMIT ?
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(matchQuery, to: statement, at: 1)
        var limitIndex: Int32 = 2
        if let identifier {
            db.bind(identifier, to: statement, at: 2)
            limitIndex = 3
        }
        sqlite3_bind_int64(statement, limitIndex, Int64(limit))

        var results: [OCRSearchResult] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw db.lastError() }
            let document = try readDocument(statement, startingAt: 0)
            results.append(OCRSearchResult(
                document: document,
                snippet: db.columnText(statement, 17)
            ))
        }
        return results
    }

    static let documentColumns = """
        p.id, p.asset_identifier, p.image_name, p.hierarchy_json,
        p.hierarchy_ids_json, p.album_position, p.archive_fields_json,
        p.ocr_text, p.text_blocks_json, p.imported_at, p.creation_date,
        p.summary_title, p.summary_text, p.summary_model, p.summary_prompt_version,
        p.possible_author, p.image_note
        """

    static func searchTokens(_ query: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}_]+") else { return [] }
        let range = NSRange(query.startIndex..<query.endIndex, in: query)
        return regex.matches(in: query, range: range).compactMap {
            Range($0.range, in: query).map { String(query[$0]) }
        }
    }

    func updateSearchIndex(photoID: String) throws {
        let delete = try db.prepare("DELETE FROM photos_fts WHERE photo_id = ?")
        defer { sqlite3_finalize(delete) }
        db.bind(photoID, to: delete, at: 1)
        try db.stepDone(delete)

        let select = try db.prepare("""
            SELECT ocr_text, archive_fields_json, image_note
            FROM photos
            WHERE id = ?
            """)
        defer { sqlite3_finalize(select) }
        db.bind(photoID, to: select, at: 1)
        guard sqlite3_step(select) == SQLITE_ROW else { return }
        let text = db.columnText(select, 0)
        let fields: ArchiveAlbumFields = try decode(db.columnText(select, 1))
        let note = db.columnText(select, 2)

        let archiveText = [fields.code, fields.series, fields.piece, fields.item]
            .compactMap { $0 }
            .joined(separator: " ")
        guard !text.isEmpty || !archiveText.isEmpty || !note.isEmpty else { return }

        let insert = try db.prepare("""
            INSERT INTO photos_fts (photo_id, ocr_text, archive_text, image_note)
            VALUES (?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(insert) }
        db.bind(photoID, to: insert, at: 1)
        db.bind(text, to: insert, at: 2)
        db.bind(archiveText, to: insert, at: 3)
        db.bind(note, to: insert, at: 4)
        try db.stepDone(insert)
    }
}
