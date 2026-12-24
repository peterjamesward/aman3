import Foundation
import SQLite3

extension OCRIndexStore {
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
}
