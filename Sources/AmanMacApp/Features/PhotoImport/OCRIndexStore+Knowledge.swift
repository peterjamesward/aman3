import Foundation
import SQLite3

extension OCRIndexStore {
    func knowledgeEntries() throws -> [KnowledgeBaseEntry] {
        let statement = try db.prepare("""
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
            guard step == SQLITE_ROW else { throw db.lastError() }

            let id = db.columnText(statement, 0)
            let types = KnowledgeEntityType.decodeStoredTypes(db.columnText(statement, 2))
            let observedTypes: [String] = try decode(db.columnText(statement, 3))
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
                    title: db.columnText(statement, 1),
                    types: types,
                    observedTypes: observedTypes,
                    citations: [page]
                ))
            }
        }
    }

    func rebuildKnowledgeBase() throws {
        try db.transaction {
            try db.execute("DELETE FROM knowledge_citations")
            try db.execute("DELETE FROM knowledge_entities")
            try db.execute("DELETE FROM knowledge_type_catalog")
            try db.execute("""
                UPDATE photos
                SET knowledge_model = NULL, knowledge_prompt_version = NULL
                WHERE length(trim(ocr_text)) > 0
                """)
        }
    }

    func pendingKnowledgeCount(model: String?) throws -> Int {
        let statement: OpaquePointer
        if let model {
            statement = try db.prepare("""
                SELECT COUNT(*) FROM photos
                WHERE length(trim(ocr_text)) > 0
                  AND (
                    COALESCE(knowledge_model, '') != ?
                    OR COALESCE(knowledge_prompt_version, 0) != ?
                  )
                """)
            db.bind(model, to: statement, at: 1)
            sqlite3_bind_int64(statement, 2, Int64(Self.knowledgePromptVersion))
        } else {
            statement = try db.prepare("""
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
        guard sqlite3_step(statement) == SQLITE_ROW else { throw db.lastError() }
        return Int(sqlite3_column_int64(statement, 0))
    }

    func nextPageNeedingKnowledgeExtraction(
        model: String,
        skipping: Int = 0
    ) throws -> OCRSearchDocument? {
        let statement = try db.prepare("""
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
        db.bind(model, to: statement, at: 1)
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

        try db.transaction {
            let existingCitations = try db.prepare(
                "SELECT entity_id FROM knowledge_citations WHERE photo_id = ?"
            )
            defer { sqlite3_finalize(existingCitations) }
            db.bind(photoID, to: existingCitations, at: 1)
            var affectedEntryIDs = Set(detectedByName.keys)
            while sqlite3_step(existingCitations) == SQLITE_ROW {
                affectedEntryIDs.insert(db.columnText(existingCitations, 0))
            }

            let deleteCitations = try db.prepare("DELETE FROM knowledge_citations WHERE photo_id = ?")
            defer { sqlite3_finalize(deleteCitations) }
            db.bind(photoID, to: deleteCitations, at: 1)
            try db.stepDone(deleteCitations)

            let insertEntity = try db.prepare("""
                INSERT OR IGNORE INTO knowledge_entities (id, title, type)
                VALUES (?, ?, ?)
                """)
            defer { sqlite3_finalize(insertEntity) }
            let insertObservedType = try db.prepare(
                "INSERT OR IGNORE INTO knowledge_type_catalog (type) VALUES (?)"
            )
            defer { sqlite3_finalize(insertObservedType) }
            let readEntityTypes = try db.prepare("SELECT types FROM knowledge_citations WHERE entity_id = ?")
            defer { sqlite3_finalize(readEntityTypes) }
            let updateEntityTypes = try db.prepare("UPDATE knowledge_entities SET type = ? WHERE id = ?")
            defer { sqlite3_finalize(updateEntityTypes) }
            let insertCitation = try db.prepare("""
                INSERT OR IGNORE INTO knowledge_citations (entity_id, photo_id, types, observed_types)
                VALUES (?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insertCitation) }

            for observedType in observedTypes {
                db.bind(observedType, to: insertObservedType, at: 1)
                try db.stepDone(insertObservedType)
                sqlite3_reset(insertObservedType)
                sqlite3_clear_bindings(insertObservedType)
            }

            for (entityID, detected) in detectedByName {
                sqlite3_reset(insertEntity)
                sqlite3_clear_bindings(insertEntity)
                db.bind(entityID, to: insertEntity, at: 1)
                db.bind(detected.title, to: insertEntity, at: 2)
                db.bind(KnowledgeEntityType.encodeStoredTypes(detected.types), to: insertEntity, at: 3)
                try db.stepDone(insertEntity)

                sqlite3_reset(insertCitation)
                sqlite3_clear_bindings(insertCitation)
                db.bind(entityID, to: insertCitation, at: 1)
                db.bind(photoID, to: insertCitation, at: 2)
                db.bind(KnowledgeEntityType.encodeStoredTypes(detected.types), to: insertCitation, at: 3)
                db.bind(try encode(detected.observedTypes.sorted()), to: insertCitation, at: 4)
                try db.stepDone(insertCitation)
            }

            for entityID in affectedEntryIDs {
                sqlite3_reset(readEntityTypes)
                sqlite3_clear_bindings(readEntityTypes)
                db.bind(entityID, to: readEntityTypes, at: 1)
                var mergedTypes = Set<KnowledgeEntityType>()
                while sqlite3_step(readEntityTypes) == SQLITE_ROW {
                    mergedTypes.formUnion(KnowledgeEntityType.decodeStoredTypes(db.columnText(readEntityTypes, 0)))
                }
                guard !mergedTypes.isEmpty else { continue }
                sqlite3_reset(updateEntityTypes)
                sqlite3_clear_bindings(updateEntityTypes)
                db.bind(KnowledgeEntityType.encodeStoredTypes(mergedTypes), to: updateEntityTypes, at: 1)
                db.bind(entityID, to: updateEntityTypes, at: 2)
                try db.stepDone(updateEntityTypes)
            }

            try db.execute("""
                DELETE FROM knowledge_entities
                WHERE NOT EXISTS (
                    SELECT 1 FROM knowledge_citations
                    WHERE knowledge_citations.entity_id = knowledge_entities.id
                )
                """)

            let updatePhoto = try db.prepare("""
                UPDATE photos
                SET knowledge_model = ?, knowledge_prompt_version = ?
                WHERE id = ? AND length(trim(ocr_text)) > 0
                """)
            defer { sqlite3_finalize(updatePhoto) }
            db.bind(model, to: updatePhoto, at: 1)
            sqlite3_bind_int64(updatePhoto, 2, Int64(Self.knowledgePromptVersion))
            db.bind(photoID, to: updatePhoto, at: 3)
            try db.stepDone(updatePhoto)
        }
    }

    func distinctKnowledgeTypes() throws -> [String] {
        let statement = try db.prepare("""
            SELECT type FROM knowledge_type_catalog
            ORDER BY type COLLATE NOCASE
            """)
        defer { sqlite3_finalize(statement) }
        var types: [String] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return types }
            guard step == SQLITE_ROW else { throw db.lastError() }
            types.append(db.columnText(statement, 0))
        }
    }

    func cachedKnowledgeFacts(
        for entityID: String,
        sourceSignature: String,
        model: String
    ) throws -> String? {
        let statement = try db.prepare("""
            SELECT facts FROM knowledge_facts
            WHERE entity_id = ?
              AND source_signature = ?
              AND model = ?
              AND prompt_version = ?
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(entityID, to: statement, at: 1)
        db.bind(sourceSignature, to: statement, at: 2)
        db.bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.knowledgeFactsPromptVersion))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return db.columnText(statement, 0)
    }

    func saveKnowledgeFacts(
        _ facts: String,
        for entityID: String,
        sourceSignature: String,
        model: String
    ) throws {
        let statement = try db.prepare("""
            INSERT OR REPLACE INTO knowledge_facts (
                entity_id, source_signature, model, prompt_version, facts, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(statement) }
        db.bind(entityID, to: statement, at: 1)
        db.bind(sourceSignature, to: statement, at: 2)
        db.bind(model, to: statement, at: 3)
        sqlite3_bind_int64(statement, 4, Int64(Self.knowledgeFactsPromptVersion))
        db.bind(facts, to: statement, at: 5)
        sqlite3_bind_double(statement, 6, Date().timeIntervalSince1970)
        try db.stepDone(statement)
    }
}
