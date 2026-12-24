import Foundation
import SQLite3

extension OCRIndexStore {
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
}
