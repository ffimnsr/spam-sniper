//
//  SpamBlockerModel+Support.swift
//  SpamSniper
//

import CallKit
import Contacts
import Foundation

struct RefreshCoordinatorResult {
    let repositoryFetch: RepositoryFetchResult
    let resolvedSelections: [StoredBlocklistSelection]
    let signatureStatus: String
    let databaseSummary: BlocklistDatabaseSummary
    let effectiveSnapshot: EffectiveBlocklistSnapshot
    let extensionStatus: SpamBlockerModel.ExtensionStatus

    var repository: BlocklistRepositoryDocument {
        repositoryFetch.document
    }
}

struct ManualSyncStatus: Equatable {
    enum Style: Equatable {
        case success
        case warning
        case failure
    }

    let title: String
    let message: String
    let style: Style
    let recordedAt: Date
}

struct RepositoryKeyStatus: Equatable {
    enum State: Equatable {
        case builtIn
        case trusted
        case untrusted
        case missing
    }

    let state: State
    let title: String
    let detail: String
    let fingerprint: String?

    var isWarning: Bool {
        switch state {
        case .trusted, .builtIn:
            return false
        case .untrusted, .missing:
            return true
        }
    }
}

struct RepositoryKeyMatchStatus: Equatable {
    let title: String
    let detail: String
    let isWarning: Bool
}

extension SpamBlockerModel {
    func resetNumberSearch() {
        numberSearchQuery = ""
        numberSearchResults = []
        numberSearchMessage = Self.defaultNumberSearchMessage
        isSearchingNumbers = false
    }

    func searchNumbers() async {
        let rawQuery = numberSearchQuery
        let normalizedDigits = BlockedNumberRecord.normalizedDigits(from: rawQuery)
        numberSearchQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        numberSearchMessage = nil

        guard !normalizedDigits.isEmpty else {
            numberSearchResults = []
            numberSearchMessage = "Enter a phone number to search the local blocklist."
            return
        }

        isSearchingNumbers = true
        defer { isSearchingNumbers = false }

        // Querying and ranking can touch large tables; keep it off the main actor
        // so the search field and results list never freeze.
        let entriesForSearch = personalEntries
        let response = await Task.detached(priority: .userInitiated) { () -> EffectiveBlocklistSearchResponse? in
            try? BlocklistSyncService.searchEffectiveNumbers(
                matching: rawQuery,
                personalEntries: entriesForSearch
            )
        }.value

        numberSearchResults = response?.results ?? []

        let totalCount = numberSearchResults.count
        if totalCount == 0 {
            numberSearchMessage = "No matches found for +\(normalizedDigits)."
        } else {
            numberSearchMessage = "Found \(totalCount) match\(totalCount == 1 ? "" : "es") for +\(normalizedDigits)."
        }
    }

    func reloadExtension() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CXCallDirectoryManager.sharedInstance.reloadExtension(
                withIdentifier: SpamBlockerShared.extensionIdentifier
            ) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func reloadExtensionAndRecordResult(at date: Date = Date()) async throws {
        do {
            try await reloadExtension()
            recordExtensionReloadResult(succeeded: true, message: "The Call Directory extension reloaded successfully.", at: date)
        } catch {
            recordExtensionReloadResult(
                succeeded: false,
                message: userFacingMessage(for: error),
                at: date
            )
            throw error
        }
    }

    func fetchExtensionStatus() async throws -> ExtensionStatus {
#if targetEnvironment(simulator)
        return .unavailableOnSimulator
#else
        try await withCheckedThrowingContinuation { continuation in
            CXCallDirectoryManager.sharedInstance.getEnabledStatusForExtension(
                withIdentifier: SpamBlockerShared.extensionIdentifier
            ) { status, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let value: ExtensionStatus
                switch status {
                case .enabled:
                    value = .enabled
                case .disabled:
                    value = .disabled
                case .unknown:
                    value = .unknown
                @unknown default:
                    value = .unknown
                }

                continuation.resume(returning: value)
            }
        }
#endif
    }

    func applyEffectiveSnapshot(_ snapshot: EffectiveBlocklistSnapshot) {
        blockedNumberCount = snapshot.totalEntries
        blocklistSource = snapshot.source
        lastSyncDescription = snapshot.syncedAt.map {
            Self.syncFormatter.localizedString(for: $0, relativeTo: Date())
        } ?? "Not synced yet"
    }

    func refreshStoredState() {
        SpamBlockerShared.registerDefaults()
        isBlockingEnabled = SpamBlockerShared.isEnabled
        protectionMode = SpamBlockerShared.protectionMode
        contactsPermissionState = ContactFilteringService.currentPermissionState()
        contactsStatusDescription = contactsPermissionState.description
        repositories = [.builtIn] + BlocklistSyncService.repositories
        activeRepositoryID = BlocklistSyncService.activeRepository.id
        trustedKeys = SpamBlockerShared.trustedKeys
        syncDiagnostics = SpamBlockerShared.syncDiagnostics
        refreshPersonalEntries()
    }

    func applyCachedEffectiveSnapshotIfAvailable() {
        if let snapshot = try? BlocklistSyncService.fetchEffectiveSnapshot() {
            applyEffectiveSnapshot(snapshot)
        }
    }

    func applySummary(_ summary: BlocklistDatabaseSummary, effectiveSnapshot: EffectiveBlocklistSnapshot) {
        blockedNumberCount = effectiveSnapshot.totalEntries
        blocklistSource = effectiveSnapshot.source
        lastSyncDescription = summary.syncedAt.map {
            Self.syncFormatter.localizedString(for: $0, relativeTo: Date())
        } ?? "Not synced yet"
    }

    func applyRefreshResult(_ result: RefreshCoordinatorResult) {
        availableBlocklists = result.repository.resolvedCountries(relativeTo: BlocklistSyncService.repositoryURL)
        applySelections(result.resolvedSelections)
        blocklistSignatureStatus = result.signatureStatus
        applySummary(result.databaseSummary, effectiveSnapshot: result.effectiveSnapshot)
        extensionStatus = result.extensionStatus
        persistSuccessfulSyncDiagnostics(result)
        refreshStoredState()
    }

    @discardableResult
    func applyRepository(_ repository: BlocklistRepositoryDocument) -> [StoredBlocklistSelection] {
        availableBlocklists = repository.resolvedCountries(relativeTo: BlocklistSyncService.repositoryURL)
        if let selections = try? BlocklistSyncService.resolveSelections(in: repository) {
            applySelections(selections)
            return selections
        }

        return []
    }

    func applySelections(_ selections: [StoredBlocklistSelection]) {
        selectedBlocklistIDs = Set(selections.map(\.id))

        guard !selections.isEmpty else {
            selectedBlocklistTitle = "No blocklists selected"
            selectedBlocklistDescription = "Choose one or more blocklists to sync into the local database."
            selectedBlocklistCountry = ""
            blocklistSignatureStatus = "Unavailable"
            return
        }

        if selections.count == 1, let selection = selections.first {
            selectedBlocklistTitle = selection.title
            selectedBlocklistDescription = selection.description
            selectedBlocklistCountry = "\(selection.countryName) (\(selection.countryCode))"
            blocklistSignatureStatus = selection.resolvedSignatureURL == nil ? "Unavailable" : "Checking"
            return
        }

        let countryLabels = Array(
            NSOrderedSet(array: selections.map { "\($0.countryName) (\($0.countryCode))" })
        ) as? [String] ?? []
        selectedBlocklistTitle = "\(selections.count) Blocklists Selected"
        selectedBlocklistDescription = selections.map(\.title).joined(separator: ", ")
        selectedBlocklistCountry = countryLabels.joined(separator: " • ")
        blocklistSignatureStatus = selections.contains { $0.resolvedSignatureURL != nil }
        ? "Checking"
        : "Unavailable"
    }

    func updateSignatureStatus(for selections: [StoredBlocklistSelection]) async {
        blocklistSignatureStatus = await signatureStatusDescription(for: selections)
    }

    func coordinatedRefresh(forceSync: Bool) async throws -> RefreshCoordinatorResult {
        let refreshDate = Date()
        let repositoryFetch = try await BlocklistSyncService.fetchRepositoryResult()
        let selections = try BlocklistSyncService.resolveSelections(in: repositoryFetch.document)
        let contactNumbers = await contactNumbersForSync(
            selectedCountryCodes: selections.map(\.countryCode)
        )

        let summary: BlocklistDatabaseSummary
        let didSync: Bool
        if forceSync {
            try await BlocklistSyncService.refreshNow(using: selections, excluding: contactNumbers)
            summary = try BlocklistDatabase.fetchSummary()
            didSync = true
        } else {
            let outcome = try await BlocklistSyncService.refreshIfNeeded(
                using: selections,
                excluding: contactNumbers
            )
            summary = outcome.summary
            didSync = outcome.didSync
        }

        // Importing a blocklist already verifies its signature. Downloading
        // every list again just to show the trust badge duplicates the whole
        // sync download, so only run the standalone check when nothing was
        // imported (for example when the cached feed is still fresh).
        let signatureStatus = didSync
            ? signatureStatusLabel(for: selections)
            : await signatureStatusDescription(for: selections)

        let effectiveSnapshot = try BlocklistSyncService.fetchEffectiveSnapshot()
        let extensionStatus: ExtensionStatus
        if forceSync || didSync {
            do {
                try await reloadExtensionAndRecordResult(at: refreshDate)
                extensionStatus = try await fetchExtensionStatus()
            } catch {
                extensionStatus = fallbackExtensionStatus(for: error)
            }
        } else {
            // Nothing changed, so the extension already holds this feed. Read
            // its status without asking CallKit to rebuild the directory.
            do {
                extensionStatus = try await fetchExtensionStatus()
            } catch {
                extensionStatus = fallbackExtensionStatus(for: error)
            }
        }

        return RefreshCoordinatorResult(
            repositoryFetch: repositoryFetch,
            resolvedSelections: selections,
            signatureStatus: signatureStatus,
            databaseSummary: summary,
            effectiveSnapshot: effectiveSnapshot,
            extensionStatus: extensionStatus
        )
    }

    @discardableResult
    func processPersonalBlocklistChange() async -> Bool {
        refreshPersonalEntries()
        errorMessage = nil

        if let effectiveSnapshot = try? BlocklistSyncService.fetchEffectiveSnapshot() {
            applyEffectiveSnapshot(effectiveSnapshot)
        }

        if !numberSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await searchNumbers()
        }

        do {
            try await reloadExtensionAndRecordResult()
            extensionStatus = try await fetchExtensionStatus()
            return true
        } catch {
            extensionStatus = fallbackExtensionStatus(for: error)
            errorMessage = userFacingMessage(for: error)
            return false
        }
    }

    func userFacingMessage(for error: Error) -> String {
        Self.userFacingMessage(for: error, contactsPermissionState: contactsPermissionState)
    }

    static func userFacingMessage(
        for error: Error,
        contactsPermissionState: ContactFilterSnapshot.PermissionState
    ) -> String {
        if let syncError = error as? BlocklistSyncServiceError {
            return message(for: syncError)
        }

        let nsError = error as NSError
        if nsError.domain == CXErrorDomainCallDirectoryManager {
            return """
            Turn on SpamSniper in Settings > Phone > Call Blocking & Identification \
            to finish setup.
            """
        }

        if nsError.domain == CNErrorDomain {
            if contactsPermissionState == .denied {
                return """
                Contacts access is turned off. Enable Contacts in Settings if you want SpamSniper \
                to avoid blocking saved contacts.
                """
            }

            return "SpamSniper could not read your contacts. Check Contacts access in Settings and try again."
        }

        return "SpamSniper could not finish setup right now. Check your connection and iPhone settings, then try again."
    }

    func fallbackExtensionStatus(for error: Error) -> ExtensionStatus {
#if targetEnvironment(simulator)
        return .unavailableOnSimulator
#else
        _ = error
        return .unknown
#endif
    }

    var isUsingCustomRepository: Bool {
        !BlocklistSyncService.activeRepository.isBuiltIn
    }

    static let syncFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
}

private extension SpamBlockerModel {
    static func message(for syncError: BlocklistSyncServiceError) -> String {
        switch syncError {
        case .remoteBlocklistUnavailable:
            return """
            SpamSniper could not download the selected blocklists. \
            Check your internet connection and try again.
            """
        case .repositoryEmpty:
            return "No blocklists are currently available. Try again later."
        case .invalidRepositoryURL:
            return "The custom repository URL is invalid. Use a GitHub repo URL or a direct repo.json URL."
        case let .repositoryUnavailable(repositoryName):
            return "The custom repository \"\(repositoryName)\" is unavailable right now. SpamSniper kept your last synced snapshot."
        case .repositoryKeyUnavailable:
            return "SpamSniper could not find a usable public key for the selected repository."
        case .repositoryKeyUntrusted:
            return "The repository signing key is not trusted. Go to Settings → Trusted Keys and add the key."
        case .repositoryMetadataInvalid:
            return "The selected repository metadata is invalid."
        case .bundledSeedMissing:
            return "SpamSniper could not load its backup blocklist catalog. Reinstall the app and try again."
        case .repositorySignatureUnavailable, .repositorySignatureInvalid:
            return """
            SpamSniper could not trust the remote blocklist repository. \
            Try again later or verify the repo signing setup.
            """
        case .blocklistSignatureUnavailable, .blocklistSignatureInvalid:
            return "SpamSniper refused to import a blocklist because its signature could not be verified."
        }
    }
}
