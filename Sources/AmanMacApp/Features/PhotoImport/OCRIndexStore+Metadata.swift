import Foundation
import SQLite3

extension OCRIndexStore {
    func metadataValue(for key: String) throws -> String? {
        let statement = try db.prepare("SELECT value FROM metadata WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        db.bind(key, to: statement, at: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return db.columnText(statement, 0)
    }

    func setMetadata(_ key: String, value: String) throws {
        let statement = try db.prepare("INSERT OR REPLACE INTO metadata (key, value) VALUES (?, ?)")
        defer { sqlite3_finalize(statement) }
        db.bind(key, to: statement, at: 1)
        db.bind(value, to: statement, at: 2)
        try db.stepDone(statement)
    }

    func encode<Value: Encodable>(_ value: Value) throws -> String {
        let data = try encoder.encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw OCRIndexError.encoding
        }
        return string
    }

    func decode<Value: Decodable>(_ value: String) throws -> Value {
        try decoder.decode(Value.self, from: Data(value.utf8))
    }
}
