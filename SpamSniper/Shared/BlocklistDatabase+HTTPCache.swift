//
//  BlocklistDatabase+HTTPCache.swift
//  SpamSniper
//

import Foundation
import SQLite3

nonisolated struct CachedHTTPResponse {
    let etag: String?
    let body: Data
}

nonisolated extension BlocklistDatabase {
    /// Reads the last stored response for a URL, including its `ETag` and body.
    static func cachedHTTPResponse(for url: URL) throws -> CachedHTTPResponse? {
        try withDatabase { database in
            let sql = "SELECT etag, body FROM http_cache WHERE url = ? LIMIT 1;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, url.absoluteString, -1, transientDestructor)

            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_DONE {
                return nil
            }
            guard stepResult == SQLITE_ROW else {
                throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
            }

            let etag = sqlite3_column_text(statement, 0).map { String(cString: $0) }
            let body: Data
            if let bytes = sqlite3_column_blob(statement, 1) {
                body = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
            } else {
                body = Data()
            }

            return CachedHTTPResponse(etag: etag, body: body)
        }
    }

    /// Stores a successful response body and its `ETag` so the next refresh can
    /// send `If-None-Match` and reuse the body on `304 Not Modified`.
    static func storeHTTPResponse(url: URL, etag: String?, body: Data) throws {
        try withDatabase { database in
            let sql =
            """
            INSERT INTO http_cache(url, etag, body, updated_at)
            VALUES(?, ?, ?, ?)
            ON CONFLICT(url) DO UPDATE SET
                etag = excluded.etag,
                body = excluded.body,
                updated_at = excluded.updated_at;
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, url.absoluteString, -1, transientDestructor)
            if let etag {
                sqlite3_bind_text(statement, 2, etag, -1, transientDestructor)
            } else {
                sqlite3_bind_null(statement, 2)
            }
            body.withUnsafeBytes { buffer in
                if let baseAddress = buffer.baseAddress, !buffer.isEmpty {
                    sqlite3_bind_blob(statement, 3, baseAddress, Int32(buffer.count), transientDestructor)
                } else {
                    sqlite3_bind_zeroblob(statement, 3, 0)
                }
            }
            sqlite3_bind_text(statement, 4, iso8601Formatter.string(from: Date()), -1, transientDestructor)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
            }
        }
    }
}
