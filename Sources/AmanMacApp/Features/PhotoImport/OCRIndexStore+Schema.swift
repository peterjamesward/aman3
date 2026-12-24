import Foundation
import SQLite3

extension OCRIndexStore {
    func createSchema() throws {
        try db.execute("""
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

    func migrateResearchNoteCitationsIfNeeded() throws {
        let statement = try db.prepare("""
            SELECT workspace_id, photo_id
            FROM research_notes
            WHERE citation_json IS NULL
            """)
        defer { sqlite3_finalize(statement) }

        var notes: [(workspaceID: String, photoID: String)] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw db.lastError() }
            notes.append((db.columnText(statement, 0), db.columnText(statement, 1)))
        }
        guard !notes.isEmpty else { return }

        try db.transaction {
            let update = try db.prepare("""
                UPDATE research_notes
                SET citation_json = ?
                WHERE workspace_id = ? AND photo_id = ? AND citation_json IS NULL
                """)
            defer { sqlite3_finalize(update) }
            for note in notes {
                guard let page = try photo(withIdentifier: note.photoID) else { continue }
                sqlite3_reset(update)
                sqlite3_clear_bindings(update)
                db.bind(try encode(ContentCard.Citation(researchNotePage: page)), to: update, at: 1)
                db.bind(note.workspaceID, to: update, at: 2)
                db.bind(note.photoID, to: update, at: 3)
                try db.stepDone(update)
            }
        }
    }

    func migrateImageNoteSearchIndexIfNeeded() throws {
        guard try !tableHasColumn("photos_fts", name: "image_note") else { return }
        try db.transaction {
            try db.execute("DROP TABLE IF EXISTS photos_fts")
            try db.execute("""
                CREATE VIRTUAL TABLE photos_fts
                USING fts5(photo_id UNINDEXED, ocr_text, archive_text, image_note, tokenize='unicode61 remove_diacritics 2')
                """)

            let select = try db.prepare("SELECT id FROM photos")
            var photoIDs: [String] = []
            while sqlite3_step(select) == SQLITE_ROW {
                photoIDs.append(db.columnText(select, 0))
            }
            sqlite3_finalize(select)
            for photoID in photoIDs {
                try updateSearchIndex(photoID: photoID)
            }
        }
    }

    func migrateKnowledgeIdentityIfNeeded() throws {
        guard try metadataValue(for: "knowledge_identity_version") != "2" else { return }

        struct MigratedEntry {
            let title: String
            var types: Set<KnowledgeEntityType>
            var citationIDs: Set<String>
        }

        let citationsStatement = try db.prepare("SELECT entity_id, photo_id FROM knowledge_citations")
        defer { sqlite3_finalize(citationsStatement) }
        var citationIDsByEntry: [String: Set<String>] = [:]
        while sqlite3_step(citationsStatement) == SQLITE_ROW {
            citationIDsByEntry[db.columnText(citationsStatement, 0), default: []]
                .insert(db.columnText(citationsStatement, 1))
        }

        let entriesStatement = try db.prepare("SELECT id, title, type FROM knowledge_entities")
        defer { sqlite3_finalize(entriesStatement) }
        var migratedEntries: [String: MigratedEntry] = [:]
        while sqlite3_step(entriesStatement) == SQLITE_ROW {
            let id = db.columnText(entriesStatement, 0)
            guard let name = KnowledgeEntityName.canonical(db.columnText(entriesStatement, 1)) else { continue }
            let types = Set(KnowledgeEntityType.decodeStoredTypes(db.columnText(entriesStatement, 2)))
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

        try db.transaction {
            try db.execute("DELETE FROM knowledge_citations")
            try db.execute("DELETE FROM knowledge_entities")
            let insertEntity = try db.prepare("""
                INSERT INTO knowledge_entities (id, title, type) VALUES (?, ?, ?)
                """)
            defer { sqlite3_finalize(insertEntity) }
            let insertCitation = try db.prepare("""
                INSERT INTO knowledge_citations (entity_id, photo_id, types, observed_types)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertCitation) }
            let insertObservedType = try db.prepare(
                "INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)"
            )
            defer { sqlite3_finalize(insertObservedType) }

            for (id, entry) in migratedEntries where !entry.citationIDs.isEmpty {
                db.bind(id, to: insertEntity, at: 1)
                db.bind(entry.title, to: insertEntity, at: 2)
                db.bind(KnowledgeEntityType.encodeStoredTypes(entry.types), to: insertEntity, at: 3)
                try db.stepDone(insertEntity)
                sqlite3_reset(insertEntity)
                sqlite3_clear_bindings(insertEntity)
                for type in entry.types {
                    db.bind(type.rawValue, to: insertObservedType, at: 1)
                    try db.stepDone(insertObservedType)
                    sqlite3_reset(insertObservedType)
                    sqlite3_clear_bindings(insertObservedType)
                }

                for photoID in entry.citationIDs {
                    db.bind(id, to: insertCitation, at: 1)
                    db.bind(photoID, to: insertCitation, at: 2)
                    db.bind(KnowledgeEntityType.encodeStoredTypes(entry.types), to: insertCitation, at: 3)
                    db.bind(try encode(entry.types.map(\.rawValue).sorted()), to: insertCitation, at: 4)
                    try db.stepDone(insertCitation)
                    sqlite3_reset(insertCitation)
                    sqlite3_clear_bindings(insertCitation)
                }
            }
            try setMetadata("knowledge_identity_version", value: "2")
        }
    }

    func migrateKnowledgeTypeCatalogIfNeeded() throws {
        guard try metadataValue(for: "knowledge_type_catalog_version") != "1" else { return }
        let statement = try db.prepare("SELECT type FROM knowledge_entities")
        defer { sqlite3_finalize(statement) }
        var types = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            types.formUnion(
                KnowledgeEntityType.decodeStoredTypes(db.columnText(statement, 0)).map(\.rawValue)
            )
        }

        try db.transaction {
            let insert = try db.prepare("INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)")
            defer { sqlite3_finalize(insert) }
            for type in types {
                db.bind(type, to: insert, at: 1)
                try db.stepDone(insert)
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
            }
            try setMetadata("knowledge_type_catalog_version", value: "1")
        }
    }

    func migrateKnowledgeCitationTypesIfNeeded() throws {
        guard try metadataValue(for: "knowledge_citation_types_version") != "1" else { return }
        let statement = try db.prepare("""
            SELECT entity_id, photo_id, types, observed_types
            FROM knowledge_citations
            """)
        defer { sqlite3_finalize(statement) }
        var updates: [(entityID: String, photoID: String, types: [String])] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let observedTypes: [String] = try decode(db.columnText(statement, 3))
            guard observedTypes.isEmpty else { continue }
            updates.append((
                entityID: db.columnText(statement, 0),
                photoID: db.columnText(statement, 1),
                types: KnowledgeEntityType.decodeStoredTypes(db.columnText(statement, 2)).map(\.rawValue)
            ))
        }

        try db.transaction {
            let update = try db.prepare("""
                UPDATE knowledge_citations SET observed_types = ?
                WHERE entity_id = ? AND photo_id = ?
                """)
            defer { sqlite3_finalize(update) }
            for citation in updates {
                db.bind(try encode(citation.types), to: update, at: 1)
                db.bind(citation.entityID, to: update, at: 2)
                db.bind(citation.photoID, to: update, at: 3)
                try db.stepDone(update)
                sqlite3_reset(update)
                sqlite3_clear_bindings(update)
            }
            try setMetadata("knowledge_citation_types_version", value: "1")
        }
    }

    func migrateLegacyJSONIfNeeded() throws {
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

    func ensureColumn(_ name: String, declaration: String) throws {
        let statement = try db.prepare("PRAGMA table_info(photos)")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if db.columnText(statement, 1) == name { return }
        }
        try db.execute("ALTER TABLE photos ADD COLUMN \(name) \(declaration)")
    }

    func tableHasColumn(_ table: String, name: String) throws -> Bool {
        let statement = try db.prepare("PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if db.columnText(statement, 1) == name { return true }
        }
        return false
    }

    func ensureTableColumn(_ table: String, name: String, declaration: String) throws {
        let statement = try db.prepare("PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if db.columnText(statement, 1) == name { return }
        }
        try db.execute("ALTER TABLE \(table) ADD COLUMN \(name) \(declaration)")
    }
}
