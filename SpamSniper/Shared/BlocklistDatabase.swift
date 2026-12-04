//
//  BlocklistDatabase.swift
//  SpamSniper
//

import Foundation
import SQLite3

enum BlocklistDatabaseError: Error {
    case sharedContainerUnavailable
    case openDatabaseFailed
    case prepareFailed(String)
    case executionFailed(String)
}

struct BlocklistDatabaseSummary {
    let totalEntries: Int
    let blocklistIDs: [String]
    let blocklistTitles: [String]
    let source: String?
    let syncedAt: Date?
    let importedRepoEntryCount: Int
    let excludedContactCount: Int

    init(
        totalEntries: Int,
        blocklistIDs: [String],
        blocklistTitles: [String] = [],
        source: String?,
        syncedAt: Date?,
        importedRepoEntryCount: Int = 0,
        excludedContactCount: Int = 0
    ) {
        self.totalEntries = totalEntries
        self.blocklistIDs = blocklistIDs
        self.blocklistTitles = blocklistTitles
        self.source = source
        self.syncedAt = syncedAt
        self.importedRepoEntryCount = importedRepoEntryCount
        self.excludedContactCount = excludedContactCount
    }
}

struct BlocklistWriteMetadata {
    let blocklistIDs: [String]
    let blocklistTitles: [String]
    let source: String
    let syncedAt: Date
    let importedRepoEntryCount: Int
    let excludedContactCount: Int
}

enum BlocklistDatabase {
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
        try setMetadataValue(metadata.blocklistIDs.joined(separator: ","), forKey: "blocklist_ids", database: database)
        try setMetadataValue(metadata.blocklistTitles.joined(separator: ","), forKey: "blocklist_titles", database: database)
        if let firstBlocklistID = metadata.blocklistIDs.first {
            try setMetadataValue(firstBlocklistID, forKey: "blocklist_id", database: database)
        }
        try setMetadataValue(metadata.source, forKey: "source", database: database)
        try setMetadataValue(iso8601Formatter.string(from: metadata.syncedAt), forKey: "synced_at", database: database)
        try setMetadataValue(String(metadata.importedRepoEntryCount), forKey: "imported_repo_entry_count", database: database)
        try setMetadataValue(String(metadata.excludedContactCount), forKey: "excluded_contact_count", database: database)
    }

    private static func encodedJSON(_ value: [String], using encoder: JSONEncoder) throws -> String {
        try String(data: encoder.encode(value), encoding: .utf8).unwrap()
    }

    static func fetchSnapshot() throws -> BlocklistSnapshot {
        try withDatabase { database in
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

            while sqlite3_step(statement) == SQLITE_ROW {
                records.append(try decodeRecord(from: statement, decoder: decoder))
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
            if sqlite3_step(statement) == SQLITE_ROW {
                totalEntries = Int(sqlite3_column_int(statement, 0))
            } else {
                totalEntries = 0
            }

            return BlocklistDatabaseSummary(
                totalEntries: totalEntries,
                blocklistIDs: metadataValues(forKeys: ["blocklist_ids", "blocklist_id"], database: database),
                blocklistTitles: metadataValues(forKeys: ["blocklist_titles"], database: database),
                source: metadataValue(forKey: "source", database: database),
                syncedAt: metadataValue(forKey: "synced_at", database: database)
                    .flatMap { iso8601Formatter.date(from: $0) },
                importedRepoEntryCount: Int(metadataValue(forKey: "imported_repo_entry_count", database: database) ?? "") ?? 0,
                excludedContactCount: Int(metadataValue(forKey: "excluded_contact_count", database: database) ?? "") ?? 0
            )
        }
    }
}
