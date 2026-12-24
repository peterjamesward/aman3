import Foundation
import SQLite3

extension OCRIndexStore {
    func semanticIndexStates() throws -> [String: SemanticIndexState] {
        let statement = try db.prepare("""
            SELECT photo_id, content_hash, model_version
            FROM semantic_index_state
            """)
        defer { sqlite3_finalize(statement) }

        var states: [String: SemanticIndexState] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return states }
            guard step == SQLITE_ROW else { throw db.lastError() }
            states[db.columnText(statement, 0)] = SemanticIndexState(
                contentHash: db.columnText(statement, 1),
                modelVersion: db.columnText(statement, 2)
            )
        }
    }

    func semanticChunks() throws -> [StoredSemanticChunk] {
        let statement = try db.prepare("""
            SELECT photo_id, chunk_text, embedding_json
            FROM semantic_chunks
            ORDER BY photo_id, chunk_index
            """)
        defer { sqlite3_finalize(statement) }

        var chunks: [StoredSemanticChunk] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return chunks }
            guard step == SQLITE_ROW else { throw db.lastError() }
            chunks.append(StoredSemanticChunk(
                photoID: db.columnText(statement, 0),
                text: db.columnText(statement, 1),
                vector: try decode(db.columnText(statement, 2))
            ))
        }
    }

    func replaceSemanticIndex(
        for photoID: String,
        contentHash: String,
        modelVersion: String,
        chunks: [SemanticIndexChunk]
    ) throws {
        try db.transaction {
            let deleteChunks = try db.prepare("DELETE FROM semantic_chunks WHERE photo_id = ?")
            defer { sqlite3_finalize(deleteChunks) }
            db.bind(photoID, to: deleteChunks, at: 1)
            try db.stepDone(deleteChunks)

            let insertChunk = try db.prepare("""
                INSERT INTO semantic_chunks (photo_id, chunk_index, chunk_text, embedding_json)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertChunk) }
            for (index, chunk) in chunks.enumerated() {
                db.bind(photoID, to: insertChunk, at: 1)
                sqlite3_bind_int64(insertChunk, 2, Int64(index))
                db.bind(chunk.text, to: insertChunk, at: 3)
                db.bind(try encode(chunk.vector), to: insertChunk, at: 4)
                try db.stepDone(insertChunk)
                sqlite3_reset(insertChunk)
                sqlite3_clear_bindings(insertChunk)
            }

            let saveState = try db.prepare("""
                INSERT INTO semantic_index_state (photo_id, content_hash, model_version)
                VALUES (?, ?, ?)
                ON CONFLICT(photo_id) DO UPDATE SET
                    content_hash = excluded.content_hash,
                    model_version = excluded.model_version
                """)
            defer { sqlite3_finalize(saveState) }
            db.bind(photoID, to: saveState, at: 1)
            db.bind(contentHash, to: saveState, at: 2)
            db.bind(modelVersion, to: saveState, at: 3)
            try db.stepDone(saveState)
        }
    }
}
