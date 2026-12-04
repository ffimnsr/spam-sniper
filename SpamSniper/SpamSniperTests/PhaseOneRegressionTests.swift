import CallKit
import Contacts
import SQLite3
import XCTest
@testable import SpamSniper

@MainActor
final class PhaseOneRegressionTests: XCTestCase {
    func testBuiltInRepositoryCatalogMatchesSharedResolverAcrossCallers() throws {
        try assertCatalogConsistency(usingActiveRepositoryURL: nil)
    }
    
    func testDirectRepositoryCatalogMatchesSharedResolverAcrossCallers() throws {
        try assertCatalogConsistency(usingActiveRepositoryURL: URL(string: "https://example.com/direct/repo.json"))
    }
    
    func testGitHubDerivedRepositoryCatalogMatchesSharedResolverAcrossCallers() throws {
        try assertCatalogConsistency(
            usingActiveRepositoryURL: BlocklistSyncService.githubRepositoryURLCandidates(owner: "example", repo: "spam-sniper").first
        )
    }
    
    func testBuiltInSelectionTogglingPreservesResolvedURLsForSignatureChecks() throws {
        try assertSelectionConsistency(usingActiveRepositoryURL: nil)
    }
    
    func testCustomRepositorySelectionTogglingPreservesResolvedURLsForSignatureChecks() throws {
        try assertSelectionConsistency(usingActiveRepositoryURL: URL(string: "https://example.com/custom/repo.json"))
    }

    func testSyncDiagnosticsHealthReportsNeverSyncedWhenNoTimestampExists() {
        XCTAssertEqual(SyncDiagnosticsSnapshot().health(relativeTo: Date(timeIntervalSince1970: 100)), .neverSynced)
    }

    func testSyncDiagnosticsHealthReportsHealthyWithinThreeDays() {
        let referenceDate = Date(timeIntervalSince1970: 60 * 60 * 24 * 2)
        let snapshot = SyncDiagnosticsSnapshot(lastSuccessfulSyncAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(snapshot.health(relativeTo: referenceDate), .healthy)
    }

    func testSyncDiagnosticsHealthReportsStaleAfterThreeDays() {
        let referenceDate = Date(timeIntervalSince1970: 60 * 60 * 24 * 4)
        let snapshot = SyncDiagnosticsSnapshot(lastSuccessfulSyncAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(snapshot.health(relativeTo: referenceDate), .stale)
    }

    // MARK: - Issue 1: Contact number normalization

    func testCountryCallingCodesResolveDeviceAndRepositoryRegions() {
        XCTAssertEqual(CountryCallingCodes.callingCode(forRegionCode: "PH"), "63")
        XCTAssertEqual(CountryCallingCodes.callingCode(forRegionCode: "US"), "1")
        XCTAssertEqual(CountryCallingCodes.callingCode(forRegionCode: "GB"), "44")
        XCTAssertEqual(CountryCallingCodes.callingCode(forRegionCode: "UK"), "44")
        XCTAssertNil(CountryCallingCodes.callingCode(forRegionCode: ""))
    }

    func testContactNormalizationKeepsExactE164NumberIntact() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "+63 (917) 123-4567",
            countryCallingCodes: ["63"]
        )

        XCTAssertEqual(candidates, [639_171_234_567])
    }

    func testContactNormalizationExpandsPhilippineLocalFormat() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "0917 123 4567",
            countryCallingCodes: ["63"]
        )

        XCTAssertTrue(candidates.contains(639_171_234_567))
    }

    func testContactNormalizationExpandsUnitedStatesLocalFormat() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "(408) 555-1234",
            countryCallingCodes: ["1"]
        )

        XCTAssertTrue(candidates.contains(14_085_551_234))
    }

    func testContactNormalizationExpandsUnitedKingdomLocalFormat() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "07700 900123",
            countryCallingCodes: ["44"]
        )

        XCTAssertTrue(candidates.contains(447_700_900_123))
    }

    func testContactNormalizationHandlesDoubleZeroInternationalPrefix() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "00639171234567",
            countryCallingCodes: []
        )

        XCTAssertEqual(candidates, [639_171_234_567])
    }

    func testContactNormalizationHandlesZeroElevenInternationalPrefix() {
        let candidates = PhoneNumberNormalizer.normalizedContactCandidates(
            from: "011639171234567",
            countryCallingCodes: []
        )

        XCTAssertEqual(candidates, [639_171_234_567])
    }

    // MARK: - Issue 2: Database read failure handling

    func testReadOnlySnapshotThrowsInsteadOfReturningEmptyEntriesWhenDatabaseIsLocked() throws {
        do {
            try BlocklistDatabase.initializeIfNeeded()
        } catch BlocklistDatabaseError.sharedContainerUnavailable {
            throw XCTSkip("The shared app group container is unavailable in this test environment.")
        }

        guard let databaseURL = try? BlocklistDatabase.databaseURL else {
            throw XCTSkip("The shared database URL is unavailable in this test environment.")
        }

        var lockDatabase: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &lockDatabase, flags, nil) == SQLITE_OK else {
            throw XCTSkip("Could not open the shared database for the concurrency regression test.")
        }
        defer {
            sqlite3_exec(lockDatabase, "ROLLBACK;", nil, nil, nil)
            sqlite3_close(lockDatabase)
        }

        guard sqlite3_exec(lockDatabase, "PRAGMA locking_mode=EXCLUSIVE;", nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(lockDatabase, "BEGIN EXCLUSIVE;", nil, nil, nil) == SQLITE_OK else {
            throw XCTSkip("Could not acquire an exclusive database lock.")
        }

        XCTAssertThrowsError(try BlocklistSyncService.fetchEffectiveSnapshot(readOnly: true))
    }

    // MARK: - Issue 3: Combined entry provenance

    func testCombinedEntriesPreserveRepositoryBlocklistProvenance() throws {
        let snapshot = try EffectiveBlocklistComposer.compose(
            repositorySnapshot: BlocklistSnapshot(
                records: [
                    BlockedNumberRecord(
                        phoneNumber: 639_171_234_567,
                        displayName: "Repository Label",
                        category: "Spam",
                        confidence: "high",
                        aliases: [],
                        tags: [],
                        notes: "Repository note",
                        sourceBlocklistIDs: ["PH/community-core"],
                        sourceBlocklistTitles: ["Philippines Community Core"]
                    )
                ],
                blocklistIDs: ["PH/community-core"],
                blocklistTitles: ["Philippines Community Core"],
                source: "Community Repo",
                syncedAt: nil
            ),
            personalEntries: [
                PersonalBlocklistEntry(
                    phoneNumber: 639_171_234_567,
                    displayName: "Personal Label"
                )
            ]
        )

        let entry = try XCTUnwrap(snapshot.entries.first)
        XCTAssertEqual(entry.source, .combined)
        XCTAssertEqual(entry.record.sourceBlocklistIDs, ["PH/community-core"])
        XCTAssertEqual(entry.record.sourceBlocklistTitles, ["Philippines Community Core"])
    }

    // MARK: - Issue 4: Error messages when Contacts are denied

    func testUserFacingMessageDoesNotMaskCallKitErrorWhenContactsAreDenied() {
        let error = NSError(domain: CXErrorDomainCallDirectoryManager, code: 1)
        let message = SpamBlockerModel.userFacingMessage(
            for: error,
            contactsPermissionState: .denied
        )

        XCTAssertTrue(message.contains("Call Blocking & Identification"))
        XCTAssertFalse(message.contains("Contacts access is turned off"))
    }

    func testUserFacingMessageFallsBackToGenericErrorWhenContactsAreDenied() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let message = SpamBlockerModel.userFacingMessage(
            for: error,
            contactsPermissionState: .denied
        )

        XCTAssertFalse(message.contains("Contacts access is turned off"))
        XCTAssertTrue(message.contains("could not finish setup"))
    }

    func testUserFacingMessageStillExplainsDeniedContactsForContactsErrors() {
        let error = NSError(domain: CNErrorDomain, code: 1)
        let message = SpamBlockerModel.userFacingMessage(
            for: error,
            contactsPermissionState: .denied
        )

        XCTAssertTrue(message.contains("Contacts access is turned off"))
    }
}

private extension PhaseOneRegressionTests {
    func assertCatalogConsistency(usingActiveRepositoryURL activeRepositoryURL: URL?) throws {
        try withSharedState(activeRepositoryURL: activeRepositoryURL, selectedBlocklists: []) {
            let repository = makeSelectionRepository()
            let expectedEntries = repository.catalogEntries(relativeTo: BlocklistSyncService.repositoryURL)
            let model = SpamBlockerModel()
            
            let resolvedSelections = model.applyRepository(repository)
            let availableEntries = model.availableBlocklists.flatMap(\.blocklists)
            let flattenedEntries = model.flattenedRepositoryEntries()
            
            XCTAssertEqual(availableEntries, expectedEntries)
            XCTAssertEqual(flattenedEntries, expectedEntries)
            XCTAssertEqual(resolvedSelections, [StoredBlocklistSelection(entry: try XCTUnwrap(expectedEntries.first))])
        }
    }
    
    func assertSelectionConsistency(usingActiveRepositoryURL activeRepositoryURL: URL?) throws {
        try withSharedState(activeRepositoryURL: activeRepositoryURL, selectedBlocklists: []) {
            let repository = makeSelectionRepository()
            let model = SpamBlockerModel()
            _ = model.applyRepository(repository)
            
            let entries = model.flattenedRepositoryEntries()
            let defaultEntry = try XCTUnwrap(entries.first(where: { $0.id == repository.defaultBlocklistID }))
            let additionalEntry = try XCTUnwrap(entries.first(where: { $0.id != defaultEntry.id }))
            
            let expandedSelections = model.selectionsAfterToggling(additionalEntry, in: entries)
            let storedExpandedSelections = model.storedSelections(for: expandedSelections)
            
            XCTAssertEqual(expandedSelections.map(\.id), [defaultEntry.id, additionalEntry.id].sorted())
            XCTAssertEqual(storedExpandedSelections.map(\.resolvedDocumentURL), expandedSelections.map(\.documentURL))
            XCTAssertEqual(storedExpandedSelections.map(\.resolvedSignatureURL), expandedSelections.map(\.signatureURL))
            
            model.applySelections(storedExpandedSelections)
            
            let reducedSelections = model.selectionsAfterToggling(defaultEntry, in: entries)
            let storedReducedSelections = model.storedSelections(for: reducedSelections)
            
            XCTAssertEqual(reducedSelections.map(\.id), [additionalEntry.id])
            XCTAssertEqual(storedReducedSelections.map(\.resolvedDocumentURL), [additionalEntry.documentURL])
            XCTAssertEqual(storedReducedSelections.map(\.resolvedSignatureURL), [additionalEntry.signatureURL])
        }
    }
    
    func withSharedState(
        activeRepositoryURL: URL?,
        selectedBlocklists: [StoredBlocklistSelection],
        perform body: () throws -> Void
    ) throws {
        let originalRepositories = SpamBlockerShared.repositories
        let originalActiveRepositoryID = SpamBlockerShared.activeRepositoryID
        let originalSelectedBlocklists = SpamBlockerShared.selectedBlocklists
        
        let customRepository = activeRepositoryURL.map {
            StoredRepository(validatedURL: $0, repoName: "Regression Repo", id: "regression-active-repo")
        }
        
        SpamBlockerShared.repositories = customRepository.map { [$0] } ?? []
        SpamBlockerShared.activeRepositoryID = customRepository?.id
        SpamBlockerShared.selectedBlocklists = selectedBlocklists
        
        defer {
            SpamBlockerShared.repositories = originalRepositories
            SpamBlockerShared.activeRepositoryID = originalActiveRepositoryID
            SpamBlockerShared.selectedBlocklists = originalSelectedBlocklists
        }
        
        try body()
    }
    
    func makeSelectionRepository() -> BlocklistRepositoryDocument {
        BlocklistRepositoryDocument(
            name: "Regression Repo",
            gpgKeyURL: "keys/community.asc",
            defaultBlocklistID: "PH/core",
            countries: [
                BlocklistRepositoryCountry(
                    code: "PH",
                    name: "Philippines",
                    signatureURL: "PH/default.asc",
                    blocklists: [
                        BlocklistRepositoryEntry(
                            id: "PH/core",
                            title: "Alpha Core",
                            description: "Default selection",
                            path: "PH/core.json",
                            source: "Community",
                            signatureURL: nil
                        ),
                        BlocklistRepositoryEntry(
                            id: "PH/secondary",
                            title: "Zulu Secondary",
                            description: "Optional selection",
                            path: "PH/secondary.json",
                            source: "Community",
                            signatureURL: "PH/secondary.json.asc"
                        )
                    ]
                )
            ]
        )
    }
}
