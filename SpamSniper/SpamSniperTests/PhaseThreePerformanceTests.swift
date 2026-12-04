import Darwin
import Foundation
import XCTest
@testable import SpamSniper

@MainActor
final class PhaseThreePerformanceTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.requestedURLs = []
        StubURLProtocol.responseFactory = nil
        super.tearDown()
    }

    // MARK: - Issue 9: Streaming Call Directory entries

    func testStreamedEntriesMergePersonalNumbersInAscendingOrder() throws {
        try withProtectionMode(.block) {
            try seed(
                [
                    makeRecord(phoneNumber: 1_555_000_1000, displayName: "Repo Low"),
                    makeRecord(phoneNumber: 1_555_000_3000, displayName: "Repo High")
                ],
                ids: ["phase3/core"],
                titles: ["Phase 3, Core"]
            )

            var entries: [CallDirectoryEntry] = []
            try EffectiveBlocklistComposer.streamCallDirectoryEntries(
                personalEntries: [makePersonalEntry(phoneNumber: 1_555_000_2000, displayName: "Personal")],
                readOnly: true
            ) { entries.append($0) }

            XCTAssertEqual(
                entries.map(\.phoneNumber),
                [1_555_000_1000, 1_555_000_2000, 1_555_000_3000]
            )
            XCTAssertTrue(entries.allSatisfy { $0.kind == .blocking })
        }
    }

    func testStreamedEntriesMatchComposedSnapshotInLabelOnlyMode() throws {
        try withProtectionMode(.labelOnly) {
            try seed(
                [
                    makeRecord(phoneNumber: 1_555_000_1000, displayName: "Repo Low"),
                    makeRecord(phoneNumber: 1_555_000_3000, displayName: "")
                ],
                ids: ["phase3/core"],
                titles: ["Phase 3, Core"]
            )

            let personalEntries = [
                makePersonalEntry(phoneNumber: 1_555_000_2000, displayName: "Personal Middle"),
                makePersonalEntry(phoneNumber: 1_555_000_3000, displayName: "Personal High")
            ]

            var streamed: [CallDirectoryEntry] = []
            try EffectiveBlocklistComposer.streamCallDirectoryEntries(
                personalEntries: personalEntries,
                readOnly: true
            ) { streamed.append($0) }

            let expected = try EffectiveBlocklistComposer.compose(
                repositorySnapshot: try BlocklistSyncService.fetchSnapshot(),
                personalEntries: personalEntries
            ).callDirectoryEntries

            XCTAssertEqual(streamed, expected)
            XCTAssertEqual(
                streamed.map(\.kind),
                [
                    .identification(label: "Repo Low"),
                    .blocking,
                    .blocking
                ]
            )
        }
    }

    func testStreaming100kEntriesKeepsMemoryBounded() throws {
        let total = 100_000
        let records = (0..<total).map { index in
            BlockedNumberRecord(
                phoneNumber: Int64(1_000_000_000 + index),
                displayName: "Spam \(index)",
                category: "Spam",
                confidence: "high",
                aliases: [],
                tags: [],
                notes: ""
            )
        }

        try seed(records, ids: ["phase3/benchmark"], titles: ["Benchmark"])
        defer {
            try? seed([], ids: [], titles: [])
        }

        let baseline = Self.residentMemoryBytes()
        var peak = baseline
        var emitted = 0
        var isAscending = true
        var previousNumber = Int64.min

        try EffectiveBlocklistComposer.streamCallDirectoryEntries(
            personalEntries: [],
            readOnly: true
        ) { entry in
            emitted += 1
            if entry.phoneNumber <= previousNumber {
                isAscending = false
            }
            previousNumber = entry.phoneNumber

            if emitted % 5_000 == 0 {
                peak = max(peak, Self.residentMemoryBytes())
            }
        }

        XCTAssertEqual(emitted, total)
        XCTAssertTrue(isAscending)

        let growth = peak > baseline ? peak - baseline : 0
        // Materializing 100k full records would need tens of megabytes; the
        // streaming path should stay within a small constant working set.
        XCTAssertLessThan(
            growth,
            48 * 1_024 * 1_024,
            "Streaming 100k entries grew resident memory by \(growth) bytes"
        )
    }

    // MARK: - Issue 10: Cached signature status and ETag handling

    func testFreshCacheReadsPersistedSignatureStatusWithoutNetwork() async throws {
        let originalRepositoryID = SpamBlockerShared.activeRepositoryID
        SpamBlockerShared.setActiveRepository(nil)
        defer { restoreActiveRepository(id: originalRepositoryID) }

        let selection = makeSelection()
        try seed(
            [makeRecord(phoneNumber: 1_555_000_0001, displayName: "Spam")],
            ids: [selection.id],
            titles: [selection.title]
        )
        try BlocklistDatabase.persistSignatureState(keyFingerprint: "ABCDEF0123456789")

        let originalSession = BlocklistSyncService.session
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        BlocklistSyncService.session = URLSession(configuration: configuration)
        defer {
            BlocklistSyncService.session = originalSession
            StubURLProtocol.requestedURLs = []
        }

        StubURLProtocol.requestedURLs = []
        let status = await BlocklistSyncService.signatureStatus(for: [selection])

        XCTAssertTrue(status)
        XCTAssertTrue(StubURLProtocol.requestedURLs.isEmpty)
    }

    func testNotModifiedResponseReusesCachedBody() async throws {
        let url = URL(string: "https://example.com/blocklist/core.json")!
        let body = Data(#"{"source":"Core","entries":[]}"#.utf8)

        try BlocklistDatabase.initializeIfNeeded()
        try BlocklistDatabase.storeHTTPResponse(url: url, etag: "\"abc123\"", body: body)

        let originalSession = BlocklistSyncService.session
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        BlocklistSyncService.session = URLSession(configuration: configuration)
        defer {
            BlocklistSyncService.session = originalSession
            StubURLProtocol.requestedURLs = []
            StubURLProtocol.responseFactory = nil
        }

        StubURLProtocol.requestedURLs = []
        StubURLProtocol.responseFactory = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"abc123\"")
            return StubResponse(statusCode: 304, data: Data(), headers: [:])
        }

        let result = try await BlocklistSyncService.fetchRemoteDataResponse(from: url)

        XCTAssertTrue(result.isNotModified)
        XCTAssertEqual(result.data, body)
        XCTAssertEqual(StubURLProtocol.requestedURLs, [url])
    }

    func testNotModifiedRefreshKeepsExistingRowsUntouched() throws {
        let selection = makeSelection()
        let records = [makeRecord(phoneNumber: 1_555_000_0002, displayName: "Existing")]
        try seed(records, ids: [selection.id], titles: [selection.title])

        let summary = try BlocklistDatabase.fetchSummary()

        XCTAssertTrue(
            BlocklistSyncService.shouldSkipImport(
                allDocumentsNotModified: true,
                summary: summary,
                selections: [selection],
                contactFingerprint: summary.excludedContactFingerprint
            )
        )
        XCTAssertFalse(
            BlocklistSyncService.shouldSkipImport(
                allDocumentsNotModified: false,
                summary: summary,
                selections: [selection],
                contactFingerprint: summary.excludedContactFingerprint
            )
        )
        XCTAssertFalse(
            BlocklistSyncService.shouldSkipImport(
                allDocumentsNotModified: true,
                summary: summary,
                selections: [makeSelection(id: "phase3/other")],
                contactFingerprint: summary.excludedContactFingerprint
            )
        )

        XCTAssertEqual(try BlocklistSyncService.fetchSnapshot().records, records)
    }

    // MARK: - Issue 11: SQLite-backed search

    func testDatabaseSearchMatchesSnapshotRankingAndMergeState() throws {
        try seed(
            [
                makeRecord(phoneNumber: 1_234, displayName: "Exact"),
                makeRecord(phoneNumber: 99_1234, displayName: "Suffix"),
                makeRecord(phoneNumber: 12_345, displayName: "Contains"),
                makeRecord(phoneNumber: 888_1234, displayName: "Combined")
            ],
            ids: ["phase3/core"],
            titles: ["Phase 3, Core"]
        )

        let personalEntries = [
            makePersonalEntry(phoneNumber: 666_1234, displayName: "Personal Only"),
            makePersonalEntry(phoneNumber: 888_1234, displayName: "Personal Combined")
        ]

        let databaseResponse = try EffectiveBlocklistComposer.searchNumbers(
            matching: "1234",
            personalEntries: personalEntries
        )

        let snapshot = try EffectiveBlocklistComposer.compose(
            repositorySnapshot: try BlocklistSyncService.fetchSnapshot(),
            personalEntries: personalEntries
        )
        let snapshotResponse = EffectiveBlocklistComposer.searchNumbers(matching: "1234", in: snapshot)

        XCTAssertEqual(databaseResponse.results, snapshotResponse.results)
        XCTAssertEqual(
            databaseResponse.results.map(\.record.phoneNumber),
            [1_234, 666_1234, 888_1234, 99_1234, 12_345]
        )
        XCTAssertEqual(
            databaseResponse.results.map(\.source),
            [.repo, .personal, .combined, .repo, .repo]
        )
    }

    // MARK: - Issue 13: JSON metadata and personal-list hardening

    func testBlocklistMetadataTitlesRoundTripWithCommas() throws {
        try seed(
            [makeRecord(phoneNumber: 1_555_000_0003, displayName: "Spam")],
            ids: ["PH/core", "US/core"],
            titles: ["Scam, Fraud, and More", "US, Toll Free"]
        )

        let summary = try BlocklistDatabase.fetchSummary()

        XCTAssertEqual(summary.blocklistIDs, ["PH/core", "US/core"])
        XCTAssertEqual(summary.blocklistTitles, ["Scam, Fraud, and More", "US, Toll Free"])
    }

    func testLegacyCommaSeparatedMetadataStillReads() throws {
        try BlocklistDatabase.initializeIfNeeded()
        try BlocklistDatabase.withDatabase { database in
            try BlocklistDatabase.setMetadataValue(
                "PH/core,US/core",
                forKey: "blocklist_ids",
                database: database
            )
            try BlocklistDatabase.setMetadataValue(
                "Core,Legacy",
                forKey: "blocklist_titles",
                database: database
            )
        }

        let summary = try BlocklistDatabase.fetchSummary()
        XCTAssertEqual(summary.blocklistIDs, ["PH/core", "US/core"])
        XCTAssertEqual(summary.blocklistTitles, ["Core", "Legacy"])
    }

    func testPersonalEntryMergePrefersNewestPerNumber() {
        let older = makePersonalEntry(
            phoneNumber: 1_555_000_0004,
            displayName: "Older",
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
        let newer = makePersonalEntry(
            phoneNumber: 1_555_000_0004,
            displayName: "Newer",
            updatedAt: Date(timeIntervalSince1970: 2_000)
        )
        let other = makePersonalEntry(
            phoneNumber: 1_555_000_0005,
            displayName: "Other",
            updatedAt: Date(timeIntervalSince1970: 1_500)
        )

        let merged = PersonalBlocklistStore.mergedEntries([older, other], with: [newer, older])

        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.displayName, "Newer")
        XCTAssertEqual(Set(merged.map(\.phoneNumber)), [1_555_000_0004, 1_555_000_0005])
    }

    func testPersonalListPayloadWarningExplainsICloudLimit() throws {
        let warning = try XCTUnwrap(
            PersonalBlocklistSyncState.payloadTooLarge(bytes: 1_500_000).warning
        )

        XCTAssertTrue(warning.contains("iCloud"))
        XCTAssertTrue(warning.contains("1 MB"))
        XCTAssertNil(PersonalBlocklistSyncState.synced.warning)
        XCTAssertNil(PersonalBlocklistSyncState.localOnly.warning)
    }
}

private extension PhaseThreePerformanceTests {
    func seed(
        _ records: [BlockedNumberRecord],
        ids: [String],
        titles: [String]
    ) throws {
        try BlocklistDatabase.initializeIfNeeded()
        try BlocklistDatabase.replaceEntries(
            records,
            metadata: BlocklistWriteMetadata(
                blocklistIDs: ids,
                blocklistTitles: titles,
                source: "Phase 3 Test",
                syncedAt: Date(timeIntervalSince1970: 1_800_000_000),
                importedRepoEntryCount: records.count,
                excludedContactCount: 0,
                excludedContactFingerprint: ""
            )
        )
    }

    func makeSelection(
        id: String = "phase3/core",
        title: String = "Phase 3, Core"
    ) -> StoredBlocklistSelection {
        StoredBlocklistSelection(
            id: id,
            countryCode: "PH",
            countryName: "Philippines",
            title: title,
            description: "",
            documentURL: "https://example.com/blocklist/core.json",
            signatureURL: "https://example.com/blocklist/core.json.asc"
        )
    }

    func makeRecord(phoneNumber: Int64, displayName: String) -> BlockedNumberRecord {
        BlockedNumberRecord(
            phoneNumber: phoneNumber,
            displayName: displayName,
            category: "Spam",
            confidence: "high",
            aliases: [],
            tags: [],
            notes: "Repository note",
            sourceBlocklistIDs: ["phase3/core"],
            sourceBlocklistTitles: ["Phase 3, Core"]
        )
    }

    func makePersonalEntry(
        phoneNumber: Int64,
        displayName: String,
        updatedAt: Date = Date(timeIntervalSince1970: 1_716_595_200)
    ) -> PersonalBlocklistEntry {
        PersonalBlocklistEntry(
            id: "entry-\(phoneNumber)",
            phoneNumber: phoneNumber,
            displayName: displayName,
            createdAt: Date(timeIntervalSince1970: 1_716_508_800),
            updatedAt: updatedAt
        )
    }

    func withProtectionMode(_ mode: ProtectionMode, _ body: () throws -> Void) throws {
        let originalMode = SpamBlockerShared.protectionMode
        SpamBlockerShared.protectionMode = mode
        defer { SpamBlockerShared.protectionMode = originalMode }
        try body()
    }

    func restoreActiveRepository(id: String?) {
        if let id,
           let repository = SpamBlockerShared.repositories.first(where: { $0.id == id }) {
            SpamBlockerShared.setActiveRepository(repository)
        } else {
            SpamBlockerShared.setActiveRepository(nil)
        }
    }

    static func residentMemoryBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), reboundPointer, &count)
            }
        }

        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}

private struct StubResponse {
    let statusCode: Int
    let data: Data
    let headers: [String: String]
}

// swiftlint:disable static_over_final_class
private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestedURLs: [URL] = []
    nonisolated(unsafe) static var responseFactory: ((URLRequest) -> StubResponse)?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        Self.requestedURLs.append(url)

        let stub = Self.responseFactory?(request) ?? StubResponse(statusCode: 200, data: Data(), headers: [:])
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: stub.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: stub.headers
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
// swiftlint:enable static_over_final_class
