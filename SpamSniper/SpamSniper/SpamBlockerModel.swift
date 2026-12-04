//
//  SpamBlockerModel.swift
//  SpamSniper
//

import CallKit
import Observation
import UIKit

@MainActor
@Observable
final class SpamBlockerModel {
    static let defaultNumberSearchMessage = "Search the numbers currently included in SpamSniper’s protection feed."

    enum ExtensionStatus: String {
        case enabled
        case disabled
        case unknown
        case unavailableOnSimulator

        var message: String {
            switch self {
            case .enabled:
                return "Call blocking is active."
            case .disabled:
                return "Enable the extension in Settings to block calls."
            case .unknown:
                return "SpamSniper is checking the call blocking status."
            case .unavailableOnSimulator:
                return """
                Call blocking status cannot be verified in Simulator. \
                Use a physical iPhone for the real extension flow.
                """
            }
        }
    }

    var isBlockingEnabled = SpamBlockerShared.isEnabled
    var protectionMode = SpamBlockerShared.protectionMode
    var extensionStatus: ExtensionStatus = .unknown
    var contactsPermissionState: ContactFilterSnapshot.PermissionState = .notDetermined
    var blockedNumberCount = 0
    var blocklistSource = "Loading"
    var selectedBlocklistIDs: Set<String> = []
    var selectedBlocklistTitle = "Loading"
    var selectedBlocklistDescription = ""
    var selectedBlocklistCountry = ""
    var blocklistSignatureStatus = "Checking"
    var lastSyncDescription = "Not synced yet"
    var availableBlocklists: [ResolvedBlocklistRepositoryCountry] = []
    var contactsStatusDescription = ContactFilterSnapshot.PermissionState.notDetermined.description
    var isBusy = false
    var isRefreshingBlocklists = false
    var isManualSyncInProgress = false
    var isTestingRepository = false
    var errorMessage: String?
    var lastManualSyncStatus: ManualSyncStatus?
    var repositoryInput = ""
    var repositoryNameInput = ""
    var repositoryTestMessage: String?
    var repositoryTestPassed = false
    var pendingValidatedRepositoryURL: URL?
    /// The name pulled from the repo's own metadata after a successful test.
    var pendingRepoMetaName: String = ""

    // MARK: - Multi-repo state
    var repositories: [StoredRepository] = [.builtIn] + SpamBlockerShared.repositories
    var activeRepositoryID: String = BlocklistSyncService.activeRepository.id

    // Edit-sheet state
    var editingRepository: StoredRepository?
    var editNameInput: String = ""
    var editURLInput: String = ""
    var editTestMessage: String?
    var editTestPassed: Bool = false
    var isTestingEditRepository: Bool = false
    var editValidatedRepositoryURL: URL?
    var editValidatedRepoMetaName: String = ""
    var editPendingKeyFingerprint: String = ""
    var editPendingKeyArmoredData: String = ""
    var editPendingKeyAlreadyTrusted: Bool = false

    // MARK: - Trusted Keys
    var trustedKeys: [TrustedKey] = SpamBlockerShared.trustedKeys
    /// Pending key fingerprint from the most recent successful repo test.
    var pendingKeyFingerprint: String = ""
    /// Pending armored key data from the most recent successful repo test.
    var pendingKeyArmoredData: String = ""
    /// Whether the pending key is already in the trusted store.
    var pendingKeyAlreadyTrusted: Bool = false
    var numberSearchQuery = ""
    var numberSearchResults: [BlockedNumberSearchResult] = []
    var isSearchingNumbers = false
    var numberSearchMessage: String?
    var syncDiagnostics = SpamBlockerShared.syncDiagnostics

    /// The refresh currently running, used to serialize automatic refreshes and
    /// manual syncs so they never write the database or reload the extension
    /// at the same time.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// Incremented for each started refresh so a finishing task only clears the
    /// slot it owns.
    @ObservationIgnored private var refreshGeneration = 0

    // MARK: - Personal Blocklist

    /// The user's personal blocklist store (iCloud-backed).
    let personalBlocklistStore = PersonalBlocklistStore.shared

    /// All personal entries; updated whenever the store changes.
    var personalEntries: [PersonalBlocklistEntry] = PersonalBlocklistStore.shared.entries
    /// iCloud warning for the personal list, e.g. when it exceeds the KV size cap.
    var personalBlocklistSyncWarning: String? = PersonalBlocklistStore.shared.syncWarning

    func refreshPersonalEntries() {
        personalEntries = personalBlocklistStore.entries
        personalBlocklistSyncWarning = personalBlocklistStore.syncWarning
    }

    func refresh() async {
        await runRefresh(forceSync: false)
    }

    func syncNow() async {
        guard !isManualSyncInProgress else { return }

        isManualSyncInProgress = true
        defer { isManualSyncInProgress = false }

        await runRefresh(forceSync: true)
    }

    /// Runs a refresh through a single slot so overlapping triggers (launch task,
    /// scene activation, contacts changes, manual sync) do not interleave.
    private func runRefresh(forceSync: Bool) async {
        if let refreshTask {
            await refreshTask.value
            // A manual sync still needs to run after an automatic refresh so the
            // user's forced sync is not silently dropped.
            guard forceSync else { return }
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        let task = Task { @MainActor in
            await self.performRefresh(forceSync: forceSync)
        }
        refreshTask = task
        await task.value

        if refreshGeneration == generation {
            refreshTask = nil
        }
    }

    private func performRefresh(forceSync: Bool) async {
        refreshStoredState()
        applyCachedEffectiveSnapshotIfAvailable()

        do {
            let result = try await coordinatedRefresh(forceSync: forceSync)
            applyRefreshResult(result)
            errorMessage = nil

            if forceSync {
                let syncStatus = manualSyncStatus(for: result)
                lastManualSyncStatus = syncStatus
                if syncStatus.style == .failure {
                    errorMessage = syncStatus.message
                }
            }
        } catch {
            extensionStatus = fallbackExtensionStatus(for: error)
            let message = userFacingMessage(for: error)
            errorMessage = message
            recordSyncAttemptFailure(message: message)

            if forceSync {
                lastManualSyncStatus = manualSyncStatus(for: error, fallbackMessage: message)
            }
        }
    }

    func requestContactsAccess() async {
        let state = await ContactFilteringService.requestAccessIfNeeded()
        contactsPermissionState = state
        contactsStatusDescription = state.description
        await refresh()
    }

    func setBlockingEnabled(_ enabled: Bool) async {
        isBusy = true
        errorMessage = nil
        isBlockingEnabled = enabled
        SpamBlockerShared.isEnabled = enabled

        do {
            try await reloadExtensionAndRecordResult()
            extensionStatus = try await fetchExtensionStatus()
        } catch {
            errorMessage = userFacingMessage(for: error)
        }

        isBusy = false
    }

    func setProtectionMode(_ mode: ProtectionMode) async {
        guard protectionMode != mode else { return }

        isBusy = true
        errorMessage = nil
        protectionMode = mode
        SpamBlockerShared.protectionMode = mode

        if let snapshot = try? BlocklistSyncService.fetchEffectiveSnapshot() {
            applyEffectiveSnapshot(snapshot)
        }

        if !numberSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await searchNumbers()
        }

        do {
            try await reloadExtensionAndRecordResult()
            extensionStatus = try await fetchExtensionStatus()
        } catch {
            errorMessage = userFacingMessage(for: error)
        }

        isBusy = false
    }

    func toggleBlocklistSelection(_ entry: BlocklistCatalogEntry) async {
        // Wait for any in-flight refresh so the selection is computed against
        // the latest repository catalog and the sync does not overlap it.
        if let refreshTask {
            await refreshTask.value
        }

        isRefreshingBlocklists = true
        errorMessage = nil

        let repositoryEntries = flattenedRepositoryEntries()
        let nextSelections = selectionsAfterToggling(entry, in: repositoryEntries)
        let storedSelections = storedSelections(for: nextSelections)

        BlocklistSyncService.updateSelectedBlocklists(to: nextSelections)
        applySelections(storedSelections)
        await updateSignatureStatus(for: storedSelections)

        do {
            try await syncSelections(nextSelections)
        } catch {
            errorMessage = userFacingMessage(for: error)
        }

        isRefreshingBlocklists = false
    }

    func openSettings() async {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                CXCallDirectoryManager.sharedInstance.openSettings { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            errorMessage = userFacingMessage(for: error)
        }
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            errorMessage = "Open the Settings app and review SpamSniper permissions."
            return
        }

        UIApplication.shared.open(url)
    }
}
