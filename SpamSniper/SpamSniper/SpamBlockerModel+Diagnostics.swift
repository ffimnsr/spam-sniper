//
//  SpamBlockerModel+Diagnostics.swift
//  SpamSniper
//

import Foundation

extension SpamBlockerModel {
    func recordExtensionReloadResult(succeeded: Bool, message: String, at date: Date = Date()) {
        var diagnostics = SpamBlockerShared.syncDiagnostics
        diagnostics.lastExtensionReloadAt = date
        diagnostics.lastExtensionReloadSucceeded = succeeded
        diagnostics.lastExtensionReloadMessage = message
        SpamBlockerShared.syncDiagnostics = diagnostics
        syncDiagnostics = diagnostics
    }

    func recordSyncAttemptFailure(message: String, at date: Date = Date()) {
        var diagnostics = SpamBlockerShared.syncDiagnostics
        diagnostics.lastAttemptAt = date
        diagnostics.lastAttemptSucceeded = false
        diagnostics.lastAttemptMessage = message
        SpamBlockerShared.syncDiagnostics = diagnostics
        syncDiagnostics = diagnostics
    }

    func persistSuccessfulSyncDiagnostics(_ result: RefreshCoordinatorResult, at date: Date = Date()) {
        var diagnostics = SpamBlockerShared.syncDiagnostics
        diagnostics.lastSuccessfulSyncAt = result.databaseSummary.syncedAt
        diagnostics.repositoryDisplayName = BlocklistSyncService.activeRepository.displayName
        diagnostics.repositorySourceLabel = result.databaseSummary.source ?? result.effectiveSnapshot.repositorySource
        diagnostics.usedBundledFallback = result.repositoryFetch.usedBundledSeedFallback
        diagnostics.importedRepoEntryCount = result.databaseSummary.importedRepoEntryCount
        diagnostics.excludedContactCount = result.databaseSummary.excludedContactCount
        diagnostics.repositoryKeyFingerprint = currentRepositoryKeyFingerprint()
        diagnostics.lastAttemptAt = date
        diagnostics.lastAttemptSucceeded = true
        diagnostics.lastAttemptMessage = result.repositoryFetch.usedBundledSeedFallback
        ? "Sync completed using the bundled fallback repository."
        : "Sync completed successfully."
        SpamBlockerShared.syncDiagnostics = diagnostics
        syncDiagnostics = diagnostics
    }

    func currentRepositoryKeyFingerprint() -> String {
        if BlocklistSyncService.activeRepository.isBuiltIn {
            return "BUILTIN"
        }

        return BlocklistSyncService.activeRepository.trustedKeyFingerprint ?? ""
    }

    func signatureStatusDescription(for selections: [StoredBlocklistSelection]) async -> String {
        guard selections.contains(where: { $0.resolvedSignatureURL != nil }) else {
            return "Unavailable"
        }

        return await BlocklistSyncService.signatureStatus(for: selections) ? "Good" : "Unavailable"
    }

    /// Trust label for a feed that was just imported and therefore already verified.
    func signatureStatusLabel(for selections: [StoredBlocklistSelection]) -> String {
        selections.contains { $0.resolvedSignatureURL != nil } ? "Good" : "Unavailable"
    }

    func manualSyncStatus(for result: RefreshCoordinatorResult, at date: Date = Date()) -> ManualSyncStatus {
        if result.repositoryFetch.usedBundledSeedFallback {
            return ManualSyncStatus(
                title: "Bundled fallback used",
                message: "SpamSniper refreshed using the bundled community repository catalog "
                    + "because the live built-in index was unavailable.",
                style: .warning,
                recordedAt: date
            )
        }

        return ManualSyncStatus(
            title: "Sync complete",
            message: "SpamSniper refreshed repository metadata, rebuilt the protection feed, and reloaded the Call Directory extension.",
            style: .success,
            recordedAt: date
        )
    }

    func manualSyncStatus(
        for error: Error,
        fallbackMessage: String,
        at date: Date = Date()
    ) -> ManualSyncStatus {
        if let syncError = error as? BlocklistSyncServiceError {
            switch syncError {
            case let .repositoryUnavailable(repositoryName):
                return ManualSyncStatus(
                    title: "Repository unavailable",
                    message: "The active custom repository \"" + repositoryName + "\" is unavailable right now. "
                        + "SpamSniper kept your last synced snapshot.",
                    style: .warning,
                    recordedAt: date
                )
            case .repositorySignatureUnavailable,
                    .repositorySignatureInvalid,
                    .blocklistSignatureUnavailable,
                    .blocklistSignatureInvalid:
                return ManualSyncStatus(
                    title: "Signature verification failed",
                    message: "SpamSniper refused to complete the manual sync because repository "
                        + "or blocklist signatures could not be verified.",
                    style: .failure,
                    recordedAt: date
                )
            default:
                break
            }
        }

        return ManualSyncStatus(
            title: "Sync needs attention",
            message: fallbackMessage,
            style: .failure,
            recordedAt: date
        )
    }

    func repositoriesUsingTrustedKey(_ key: TrustedKey) -> [StoredRepository] {
        repositories
            .filter { !$0.isBuiltIn && $0.trustedKeyFingerprint?.uppercased() == key.id.uppercased() }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    func repositoryKeyStatus(for repository: StoredRepository) -> RepositoryKeyStatus {
        guard !repository.isBuiltIn else {
            return RepositoryKeyStatus(
                state: .builtIn,
                title: "Built-in community key",
                detail: "This repository always uses SpamSniper’s bundled community signing key.",
                fingerprint: nil
            )
        }

        guard let fingerprint = repository.trustedKeyFingerprint, !fingerprint.isEmpty else {
            return RepositoryKeyStatus(
                state: .missing,
                title: "No saved key association",
                detail: "Test this repository again to capture and trust its signing key before the next sync.",
                fingerprint: nil
            )
        }

        if SpamBlockerShared.isTrusted(fingerprint: fingerprint) {
            return RepositoryKeyStatus(
                state: .trusted,
                title: "Trusted key matches last validation",
                detail: "The key saved for this repository is still trusted and will be used for future syncs.",
                fingerprint: fingerprint
            )
        }

        return RepositoryKeyStatus(
            state: .untrusted,
            title: "Last validated key is no longer trusted",
            detail: "Syncing this repository will fail until that key is trusted again or the repository is revalidated.",
            fingerprint: fingerprint
        )
    }

    func repositoryKeyMatchStatus(
        savedFingerprint: String?,
        validatedFingerprint: String
    ) -> RepositoryKeyMatchStatus {
        let normalizedSavedFingerprint = savedFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let normalizedSavedFingerprint, !normalizedSavedFingerprint.isEmpty else {
            return RepositoryKeyMatchStatus(
                title: "New key association",
                detail: "Saving will bind this repository to the validated signing key shown below.",
                isWarning: false
            )
        }

        if normalizedSavedFingerprint.caseInsensitiveCompare(validatedFingerprint) == .orderedSame {
            return RepositoryKeyMatchStatus(
                title: "Matches current saved key",
                detail: "The validated signing key matches the repository’s currently saved fingerprint.",
                isWarning: false
            )
        }

        return RepositoryKeyMatchStatus(
            title: "Different from saved key",
            detail: "Saving will replace the repository’s saved fingerprint with the validated key from this URL.",
            isWarning: true
        )
    }

}
