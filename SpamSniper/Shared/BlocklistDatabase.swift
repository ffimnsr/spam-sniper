//
//  BlocklistDatabase.swift
//  SpamSniper
//

import Foundation
import SQLite3

nonisolated enum BlocklistDatabaseError: Error {
    case sharedContainerUnavailable
    case openDatabaseFailed
    case prepareFailed(String)
    case executionFailed(String)
}

nonisolated struct BlocklistDatabaseSummary {
    let totalEntries: Int
    let blocklistIDs: [String]
    let blocklistTitles: [String]
    let source: String?
    let syncedAt: Date?
    let importedRepoEntryCount: Int
    let excludedContactCount: Int
    /// Stable fingerprint of the excluded-contact set used by the last import.
    let excludedContactFingerprint: String

    init(
        totalEntries: Int,
        blocklistIDs: [String],
        blocklistTitles: [String] = [],
        source: String?,
        syncedAt: Date?,
        importedRepoEntryCount: Int = 0,
        excludedContactCount: Int = 0,
        excludedContactFingerprint: String = ""
    ) {
        self.totalEntries = totalEntries
        self.blocklistIDs = blocklistIDs
        self.blocklistTitles = blocklistTitles
        self.source = source
        self.syncedAt = syncedAt
        self.importedRepoEntryCount = importedRepoEntryCount
        self.excludedContactCount = excludedContactCount
        self.excludedContactFingerprint = excludedContactFingerprint
    }
}

nonisolated struct BlocklistWriteMetadata {
    let blocklistIDs: [String]
    let blocklistTitles: [String]
    let source: String
    let syncedAt: Date
    let importedRepoEntryCount: Int
    let excludedContactCount: Int
    let excludedContactFingerprint: String
}

/// Verified signature state persisted at import time so foreground refreshes can
/// read the trust result from SQLite instead of re-downloading every blocklist.
nonisolated struct BlocklistSignatureState {
    let isVerified: Bool
    let keyFingerprint: String?
    let verifiedAt: Date?
}

/// A single lightweight row for the Call Directory extension.
///
/// Deliberately excludes `aliases_json`, `tags_json`, `notes`, and the source
/// blocklist JSON columns so large feeds can be streamed without decoding them.
struct BlocklistCallDirectoryRow: Equatable {
    let phoneNumber: Int64
    let displayName: String
    let category: String
}

nonisolated enum BlocklistDatabase {
    static func initializeIfNeeded() throws {
        try withDatabase { database in
            try execute(
                """
                CREATE TABLE IF NOT EXISTS blocked_numbers (
                    phone_number INTEGER PRIMARY KEY,
                    display_name TEXT NOT NULL,
                    category TEXT NOT NULL,
                    confidence TEXT NOT NULL,
                    aliases_json TEXT NOT NULL,
                    tags_json TEXT NOT NULL,
                    notes TEXT NOT NULL,
                    source_blocklist_ids_json TEXT NOT NULL DEFAULT '[]',
                    source_blocklist_titles_json TEXT NOT NULL DEFAULT '[]'
                );
                """,
                database: database
            )

            try addColumnIfNeeded(
                "source_blocklist_ids_json",
                definition: "TEXT NOT NULL DEFAULT '[]'",
                to: "blocked_numbers",
                database: database
            )
            try addColumnIfNeeded(
                "source_blocklist_titles_json",
                definition: "TEXT NOT NULL DEFAULT '[]'",
                to: "blocked_numbers",
                database: database
            )

            try execute(
                """
                CREATE TABLE IF NOT EXISTS metadata (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                """,
                database: database
            )

            try execute(
                """
                CREATE TABLE IF NOT EXISTS http_cache (
                    url TEXT PRIMARY KEY,
                    etag TEXT,
                    body BLOB NOT NULL,
                    updated_at TEXT NOT NULL
                );
                """,
                database: database
            )
        }
    }

    static func replaceEntries(_ records: [BlockedNumberRecord], metadata: BlocklistWriteMetadata) throws {
        try withDatabase { database in
            try execute("BEGIN IMMEDIATE TRANSACTION;", database: database)

            do {
                try execute("DELETE FROM blocked_numbers;", database: database)
                try insertRecords(records, database: database)
                try writeMetadata(metadata, database: database)
                try execute("COMMIT;", database: database)
            } catch {
                try? execute("ROLLBACK;", database: database)
                throw error
            }
        }
    }

    private static func insertRecords(_ records: [BlockedNumberRecord], database: OpaquePointer?) throws {
        let insertSQL =
        """
        INSERT INTO blocked_numbers (
            phone_number,
            display_name,
            category,
            confidence,
            aliases_json,
            tags_json,
            notes,
            source_blocklist_ids_json,
            source_blocklist_titles_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, insertSQL, -1, &statement, nil) == SQLITE_OK else {
            throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
        }
        defer { sqlite3_finalize(statement) }

        let encoder = JSONEncoder()

        for record in records.sorted(by: { $0.phoneNumber < $1.phoneNumber }) {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(record, to: statement, encoder: encoder)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
            }
        }
    }

    private static func bind(
        _ record: BlockedNumberRecord,
        to statement: OpaquePointer?,
        encoder: JSONEncoder
    ) throws {
        let aliasesJSON = try encodedJSON(record.aliases, using: encoder)
        let tagsJSON = try encodedJSON(record.tags, using: encoder)
        let sourceBlocklistIDsJSON = try encodedJSON(record.sourceBlocklistIDs, using: encoder)
        let sourceBlocklistTitlesJSON = try encodedJSON(record.sourceBlocklistTitles, using: encoder)

        sqlite3_bind_int64(statement, 1, record.phoneNumber)
        sqlite3_bind_text(statement, 2, record.displayName, -1, transientDestructor)
        sqlite3_bind_text(statement, 3, record.category, -1, transientDestructor)
        sqlite3_bind_text(statement, 4, record.confidence, -1, transientDestructor)
        sqlite3_bind_text(statement, 5, aliasesJSON, -1, transientDestructor)
        sqlite3_bind_text(statement, 6, tagsJSON, -1, transientDestructor)
        sqlite3_bind_text(statement, 7, record.notes, -1, transientDestructor)
        sqlite3_bind_text(statement, 8, sourceBlocklistIDsJSON, -1, transientDestructor)
        sqlite3_bind_text(statement, 9, sourceBlocklistTitlesJSON, -1, transientDestructor)
    }

    private static func writeMetadata(_ metadata: BlocklistWriteMetadata, database: OpaquePointer?) throws {
        let encoder = JSONEncoder()
        // JSON keeps titles containing commas (or any other delimiter) intact.
        try setMetadataValue(encodedJSON(metadata.blocklistIDs, using: encoder), forKey: "blocklist_ids", database: database)
        try setMetadataValue(encodedJSON(metadata.blocklistTitles, using: encoder), forKey: "blocklist_titles", database: database)
        if let firstBlocklistID = metadata.blocklistIDs.first {
            try setMetadataValue(firstBlocklistID, forKey: "blocklist_id", database: database)
        }
        try setMetadataValue(metadata.source, forKey: "source", database: database)
        try setMetadataValue(iso8601Formatter.string(from: metadata.syncedAt), forKey: "synced_at", database: database)
        try setMetadataValue(String(metadata.importedRepoEntryCount), forKey: "imported_repo_entry_count", database: database)
        try setMetadataValue(String(metadata.excludedContactCount), forKey: "excluded_contact_count", database: database)
        try setMetadataValue(
            metadata.excludedContactFingerprint,
            forKey: "excluded_contact_fingerprint",
            database: database
        )
    }

    private static func encodedJSON(_ value: [String], using encoder: JSONEncoder) throws -> String {
        try String(data: encoder.encode(value), encoding: .utf8).unwrap()
    }

    static func fetchSnapshot(readOnly: Bool = false) throws -> BlocklistSnapshot {
        try withDatabase(readOnly: readOnly) { database in
            let query =
            """
            SELECT phone_number, display_name, category, confidence, aliases_json, tags_json, notes
            , source_blocklist_ids_json, source_blocklist_titles_json
            FROM blocked_numbers
            ORDER BY phone_number ASC;
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            let decoder = JSONDecoder()
            var records: [BlockedNumberRecord] = []

            while true {
                let stepResult = sqlite3_step(statement)
                if stepResult == SQLITE_ROW {
                    records.append(try decodeRecord(from: statement, decoder: decoder))
                } else if stepResult == SQLITE_DONE {
                    break
                } else {
                    throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
                }
            }

            return BlocklistSnapshot(
                records: records,
                blocklistIDs: metadataValues(forKeys: ["blocklist_ids", "blocklist_id"], database: database),
                blocklistTitles: metadataValues(forKeys: ["blocklist_titles"], database: database),
                source: metadataValue(forKey: "source", database: database) ?? "Unknown source",
                syncedAt: metadataValue(forKey: "synced_at", database: database)
                    .flatMap { iso8601Formatter.date(from: $0) }
            )
        }
    }

    static func fetchSummary() throws -> BlocklistDatabaseSummary {
        try withDatabase { database in
            let countSQL = "SELECT COUNT(*) FROM blocked_numbers;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, countSQL, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            let totalEntries: Int
            let countResult = sqlite3_step(statement)
            if countResult == SQLITE_ROW {
                totalEntries = Int(sqlite3_column_int(statement, 0))
            } else if countResult == SQLITE_DONE {
                totalEntries = 0
            } else {
                throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
            }

            return BlocklistDatabaseSummary(
                totalEntries: totalEntries,
                blocklistIDs: metadataValues(forKeys: ["blocklist_ids", "blocklist_id"], database: database),
                blocklistTitles: metadataValues(forKeys: ["blocklist_titles"], database: database),
                source: metadataValue(forKey: "source", database: database),
                syncedAt: metadataValue(forKey: "synced_at", database: database)
                    .flatMap { iso8601Formatter.date(from: $0) },
                importedRepoEntryCount: Int(metadataValue(forKey: "imported_repo_entry_count", database: database) ?? "") ?? 0,
                excludedContactCount: Int(metadataValue(forKey: "excluded_contact_count", database: database) ?? "") ?? 0,
                excludedContactFingerprint: metadataValue(forKey: "excluded_contact_fingerprint", database: database) ?? ""
            )
        }
    }

    /// Streams the columns needed by the Call Directory extension straight out of
    /// SQLite. Nothing is materialized beyond the current row, which keeps the
    /// extension well under its Jetsam memory cap for 100k+ entry feeds.
    static func streamCallDirectoryRows(
        readOnly: Bool = false,
        onReady: () throws -> Void = {},
        emit: (BlocklistCallDirectoryRow) throws -> Void
    ) throws {
        try withDatabase(readOnly: readOnly) { database in
            let query =
            """
            SELECT phone_number, display_name, category
            FROM blocked_numbers
            ORDER BY phone_number ASC;
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            // Called after the statement is prepared but before any row is read,
            // so callers only clear existing Call Directory entries once the
            // database is known to be readable.
            try onReady()

            while true {
                let stepResult = sqlite3_step(statement)
                if stepResult == SQLITE_ROW {
                    try emit(
                        BlocklistCallDirectoryRow(
                            phoneNumber: sqlite3_column_int64(statement, 0),
                            displayName: sqliteString(from: statement, column: 1),
                            category: sqliteString(from: statement, column: 2)
                        )
                    )
                } else if stepResult == SQLITE_DONE {
                    break
                } else {
                    throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
                }
            }
        }
    }

    /// Searches `blocked_numbers` in SQLite instead of decoding the whole table
    /// in Swift. Candidate rows are capped so a very broad query cannot spike
    /// memory; ranking and the final `limit` are applied by the caller.
    static func searchRecords(matchingDigits queryDigits: String, candidateLimit: Int = 5_000) throws -> [BlockedNumberRecord] {
        guard !queryDigits.isEmpty else {
            return []
        }

        return try withDatabase { database in
            let query =
            """
            SELECT phone_number, display_name, category, confidence, aliases_json, tags_json, notes,
                   source_blocklist_ids_json, source_blocklist_titles_json
            FROM blocked_numbers
            WHERE CAST(phone_number AS TEXT) LIKE ? ESCAPE '\\'
            ORDER BY phone_number ASC
            LIMIT ?;
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
                throw BlocklistDatabaseError.prepareFailed(lastErrorMessage(from: database))
            }
            defer { sqlite3_finalize(statement) }

            let escapedDigits = queryDigits
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            let pattern = "%\(escapedDigits)%"

            sqlite3_bind_text(statement, 1, pattern, -1, transientDestructor)
            sqlite3_bind_int(statement, 2, Int32(max(1, candidateLimit)))

            let decoder = JSONDecoder()
            var records: [BlockedNumberRecord] = []

            while true {
                let stepResult = sqlite3_step(statement)
                if stepResult == SQLITE_ROW {
                    records.append(try decodeRecord(from: statement, decoder: decoder))
                } else if stepResult == SQLITE_DONE {
                    break
                } else {
                    throw BlocklistDatabaseError.executionFailed(lastErrorMessage(from: database))
                }
            }

            return records
        }
    }

    static func persistSignatureState(keyFingerprint: String, verifiedAt: Date = Date()) throws {
        try withDatabase { database in
            try setMetadataValue("verified", forKey: "signature_status", database: database)
            try setMetadataValue(keyFingerprint, forKey: "signature_key_fingerprint", database: database)
            try setMetadataValue(
                iso8601Formatter.string(from: verifiedAt),
                forKey: "signature_verified_at",
                database: database
            )
        }
    }

    static func signatureState() throws -> BlocklistSignatureState {
        try withDatabase(readOnly: true) { database in
            let status = metadataValue(forKey: "signature_status", database: database)
            let fingerprint = metadataValue(forKey: "signature_key_fingerprint", database: database)
            let verifiedAt = metadataValue(forKey: "signature_verified_at", database: database)
                .flatMap { iso8601Formatter.date(from: $0) }

            return BlocklistSignatureState(
                isVerified: status == "verified" && !(fingerprint ?? "").isEmpty,
                keyFingerprint: fingerprint,
                verifiedAt: verifiedAt
            )
        }
    }
}
