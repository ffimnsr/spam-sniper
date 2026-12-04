//
//  BlocklistSyncService.swift
//  SpamSniper
//

import Foundation

enum BlocklistSyncServiceError: LocalizedError {
    case bundledSeedMissing(String)
    case repositoryEmpty
    case invalidRepositoryURL
    case repositoryUnavailable(String)
    case repositoryKeyUnavailable
    case repositoryKeyUntrusted
    case repositoryMetadataInvalid
    case remoteBlocklistUnavailable(String)
    case repositorySignatureUnavailable
    case repositorySignatureInvalid
    case blocklistSignatureUnavailable(String)
    case blocklistSignatureInvalid(String)

    var errorDescription: String? {
        switch self {
        case let .bundledSeedMissing(resourceName):
            return """
            The bundled seed blocklist resource \(resourceName) is missing from the app build. \
            Clean the build folder, delete the app from Simulator, and run it again.
            """
        case .repositoryEmpty:
            return "The blocklist repository did not publish any blocklists."
        case .invalidRepositoryURL:
            return "The repository URL is invalid. Use a GitHub repository URL or a direct repo.json URL."
        case let .repositoryUnavailable(repositoryName):
            return "The repository \"\(repositoryName)\" is currently unavailable."
        case .repositoryKeyUnavailable:
            return "The repository public key is missing or could not be fetched."
        case .repositoryKeyUntrusted:
            return "The repository signing key is not in your trusted keys. Add it in Settings → Trusted Keys."
        case .repositoryMetadataInvalid:
            return "The repository metadata is invalid or incomplete."
        case let .remoteBlocklistUnavailable(title):
            return """
            SpamSniper could not download the blocklist "\(title)". Connect to the internet and try syncing again.
            """
        case .repositorySignatureUnavailable:
            return "The blocklist repository signature is missing."
        case .repositorySignatureInvalid:
            return "The blocklist repository signature is invalid."
        case let .blocklistSignatureUnavailable(title):
            return "The blocklist signature for \"\(title)\" is missing."
        case let .blocklistSignatureInvalid(title):
            return "The blocklist signature for \"\(title)\" is invalid."
        }
    }
}

struct RepositoryValidationResult {
    let normalizedRepositoryURL: URL
    let repositoryName: String
    let blocklistCount: Int
    /// Uppercase hex fingerprint of the key that signed the repository.
    let signingKeyFingerprint: String
    /// ASCII-armored public key data.
    let signingKeyArmoredData: String
    /// `true` when the signing key fingerprint is already in the user's trusted keys store.
    var isKeyAlreadyTrusted: Bool {
        SpamBlockerShared.isTrusted(fingerprint: signingKeyFingerprint)
    }
}

struct RepositoryFetchResult {
    enum Source {
        case verifiedRemote
        case bundledSeedFallback
    }

    let document: BlocklistRepositoryDocument
    let source: Source

    var usedBundledSeedFallback: Bool {
        source == .bundledSeedFallback
    }
}

struct BlocklistRefreshOutcome {
    let summary: BlocklistDatabaseSummary
    /// `true` when the local database was rebuilt from the selected blocklists.
    let didSync: Bool
}

enum BlocklistSyncService {
    static func signatureStatus(for selections: [StoredBlocklistSelection]) async -> Bool {
        guard !selections.isEmpty else {
            return false
        }

        // Signatures are verified during import, so a fresh cache can read the
        // persisted trust result instead of downloading every blocklist again.
        if let cachedStatus = cachedSignatureStatus(for: selections) {
            return cachedStatus
        }

        let publicKeyData: Data
        do {
            publicKeyData = try await currentPublicKeyData()
        } catch {
            return false
        }

        for selection in selections {
            guard let documentURL = selection.resolvedDocumentURL,
                  let signatureURL = selection.resolvedSignatureURL else {
                return false
            }

            do {
                let documentData = try await fetchRemoteData(from: documentURL)
                let signatureData = try await fetchRemoteData(from: signatureURL)
                try BlocklistSignatureVerifier.verifyDetachedSignature(
                    signedData: documentData,
                    signatureData: signatureData,
                    publicKeyData: publicKeyData
                )
            } catch {
                return false
            }
        }

        return true
    }

    /// Reads the signature result stored at import time. Returns `nil` when the
    /// stored state cannot be trusted (different selection, revoked key, or no
    /// previous verified sync) so the caller falls back to the network check.
    static func cachedSignatureStatus(for selections: [StoredBlocklistSelection]) -> Bool? {
        guard !selections.isEmpty,
              let summary = try? BlocklistDatabase.fetchSummary(),
              summary.blocklistIDs == selections.map(\.id),
              let state = try? BlocklistDatabase.signatureState(),
              state.isVerified,
              let fingerprint = state.keyFingerprint else {
            return nil
        }

        guard activeRepository.isBuiltIn || SpamBlockerShared.isTrusted(fingerprint: fingerprint) else {
            return nil
        }

        return true
    }

    static func refreshIfNeeded(
        using selections: [StoredBlocklistSelection],
        excluding contactNumbers: Set<Int64> = []
    ) async throws -> BlocklistRefreshOutcome {
        try BlocklistDatabase.initializeIfNeeded()

        let currentSummary = try BlocklistDatabase.fetchSummary()
        let didSync = shouldRefresh(summary: currentSummary, selectedBlocklistIDs: selections.map(\.id))
        if didSync {
            try await refreshNow(using: selections, excluding: contactNumbers)
        }

        return BlocklistRefreshOutcome(
            summary: try BlocklistDatabase.fetchSummary(),
            didSync: didSync
        )
    }

    static func refreshNow(
        using selections: [StoredBlocklistSelection],
        excluding contactNumbers: Set<Int64> = []
    ) async throws {
        try BlocklistDatabase.initializeIfNeeded()

        var deduplicatedRecords: [Int64: BlockedNumberRecord] = [:]
        var sourceLabels: [String] = []
        var excludedNumbers = Set<Int64>()
        let existingSummary = try BlocklistDatabase.fetchSummary()
        let exclusionsFingerprint = contactFingerprint(contactNumbers)
        let keyContext: (data: Data, fingerprint: String)?

        if selections.isEmpty {
            keyContext = nil
        } else {
            let publicKeyContext: (data: Data, fingerprint: String)
            do {
                publicKeyContext = try await currentPublicKeyContext()
            } catch let error as BlocklistSyncServiceError {
                throw error
            } catch {
                throw BlocklistSyncServiceError.remoteBlocklistUnavailable(selections[0].title)
            }
            keyContext = publicKeyContext

            let loaded = try await loadDocuments(
                for: selections,
                publicKeyData: publicKeyContext.data
            )
            let loadedDocuments = loaded.documents
            let allNotModified = loaded.allNotModified

            // Every document and signature answered `304 Not Modified` and the
            // import scope is identical, so the existing table is already what a
            // rebuild would produce. Skip the delete/insert churn entirely.
            if shouldSkipImport(
                allDocumentsNotModified: allNotModified,
                summary: existingSummary,
                selections: selections,
                contactFingerprint: exclusionsFingerprint
            ) {
                try BlocklistDatabase.persistSignatureState(
                    keyFingerprint: publicKeyContext.fingerprint
                )
                return
            }

            for (selection, document) in loadedDocuments {
                sourceLabels.append(document.source)
                accumulate(
                    document: document,
                    selection: selection,
                    contactNumbers: contactNumbers,
                    into: &deduplicatedRecords,
                    excludedNumbers: &excludedNumbers
                )
            }
        }

        let records = deduplicatedRecords.values.sorted { $0.phoneNumber < $1.phoneNumber }
        try BlocklistDatabase.replaceEntries(
            records,
            metadata: BlocklistWriteMetadata(
                blocklistIDs: selections.map(\.id),
                blocklistTitles: selections.map(\.title),
                source: combinedSourceLabel(from: sourceLabels),
                syncedAt: Date(),
                importedRepoEntryCount: records.count,
                excludedContactCount: excludedNumbers.count,
                excludedContactFingerprint: exclusionsFingerprint
            )
        )

        if let keyContext {
            try BlocklistDatabase.persistSignatureState(keyFingerprint: keyContext.fingerprint)
        }
    }

    private static func loadDocuments(
        for selections: [StoredBlocklistSelection],
        publicKeyData: Data
    ) async throws -> (
        documents: [(selection: StoredBlocklistSelection, document: BlocklistDocument)],
        allNotModified: Bool
    ) {
        var documents: [(selection: StoredBlocklistSelection, document: BlocklistDocument)] = []
        var allNotModified = true

        for selection in selections {
            let loaded = try await loadDocument(for: selection, publicKeyData: publicKeyData)
            allNotModified = allNotModified && loaded.wasNotModified
            documents.append((selection, loaded.document))
        }

        return (documents, allNotModified)
    }

    /// `true` when a refresh can leave the existing rows untouched because every
    /// download was a `304` and the import scope did not change.
    static func shouldSkipImport(
        allDocumentsNotModified: Bool,
        summary: BlocklistDatabaseSummary,
        selections: [StoredBlocklistSelection],
        contactFingerprint: String
    ) -> Bool {
        allDocumentsNotModified
            && summary.blocklistIDs == selections.map(\.id)
            && summary.excludedContactFingerprint == contactFingerprint
    }

    private static func accumulate(
        document: BlocklistDocument,
        selection: StoredBlocklistSelection,
        contactNumbers: Set<Int64>,
        into deduplicatedRecords: inout [Int64: BlockedNumberRecord],
        excludedNumbers: inout Set<Int64>
    ) {
        for baseRecord in document.entries.compactMap(BlockedNumberRecord.from(document:)) {
            if contactNumbers.contains(baseRecord.phoneNumber) {
                excludedNumbers.insert(baseRecord.phoneNumber)
                continue
            }

            let record = BlockedNumberRecord(
                phoneNumber: baseRecord.phoneNumber,
                displayName: baseRecord.displayName,
                category: baseRecord.category,
                confidence: baseRecord.confidence,
                aliases: baseRecord.aliases,
                tags: baseRecord.tags,
                notes: baseRecord.notes,
                sourceBlocklistIDs: [selection.id],
                sourceBlocklistTitles: [selection.title]
            )

            if let existing = deduplicatedRecords[record.phoneNumber] {
                deduplicatedRecords[record.phoneNumber] = merge(record, with: existing)
            } else {
                deduplicatedRecords[record.phoneNumber] = record
            }
        }
    }

    static func fetchSnapshot(readOnly: Bool = false) throws -> BlocklistSnapshot {
        if !readOnly {
            try BlocklistDatabase.initializeIfNeeded()
        }
        return try BlocklistDatabase.fetchSnapshot(readOnly: readOnly)
    }

    static func fetchEffectiveSnapshot(readOnly: Bool = false) throws -> EffectiveBlocklistSnapshot {
        if !readOnly {
            try BlocklistDatabase.initializeIfNeeded()
        }
        return try EffectiveBlocklistComposer.fetchSnapshot(readOnly: readOnly)
    }

    nonisolated static func searchEffectiveNumbers(
        matching rawQuery: String,
        personalEntries: [PersonalBlocklistEntry],
        limit: Int = 100
    ) throws -> EffectiveBlocklistSearchResponse {
        try BlocklistDatabase.initializeIfNeeded()
        return try EffectiveBlocklistComposer.searchNumbers(
            matching: rawQuery,
            personalEntries: personalEntries,
            limit: limit
        )
    }

    /// Streams Call Directory entries straight from SQLite, merging personal
    /// entries on the fly, so the extension never holds the full blocklist in
    /// memory. `onReady` runs after the query is prepared but before the first
    /// row, which is when callers can safely clear existing entries.
    nonisolated static func streamCallDirectoryEntries(
        readOnly: Bool = true,
        onReady: () throws -> Void = {},
        emit: (CallDirectoryEntry) throws -> Void
    ) throws {
        if !readOnly {
            try BlocklistDatabase.initializeIfNeeded()
        }

        try EffectiveBlocklistComposer.streamCallDirectoryEntries(
            personalEntries: PersonalBlocklistStore.shared.entries,
            readOnly: readOnly,
            onReady: onReady,
            emit: emit
        )
    }

    static func fetchRepository() async throws -> BlocklistRepositoryDocument {
        try await fetchRepositoryResult().document
    }

    static func fetchRepositoryResult() async throws -> RepositoryFetchResult {
        try await fetchRepositoryResult(
            for: activeRepository,
            fetchVerifiedRepository: { repositoryURL in
                try await fetchVerifiedRepositoryContext(from: repositoryURL).document
            },
            loadSeedRepository: loadSeedRepository
        )
    }

    static func fetchRepository(
        for activeRepository: StoredRepository,
        fetchVerifiedRepository: (URL) async throws -> BlocklistRepositoryDocument,
        loadSeedRepository: () throws -> BlocklistRepositoryDocument
    ) async throws -> BlocklistRepositoryDocument {
        try await fetchRepositoryResult(
            for: activeRepository,
            fetchVerifiedRepository: fetchVerifiedRepository,
            loadSeedRepository: loadSeedRepository
        ).document
    }

    static func fetchRepositoryResult(
        for activeRepository: StoredRepository,
        fetchVerifiedRepository: (URL) async throws -> BlocklistRepositoryDocument,
        loadSeedRepository: () throws -> BlocklistRepositoryDocument
    ) async throws -> RepositoryFetchResult {
        guard let repositoryURL = activeRepository.resolvedURL else {
            if activeRepository.isBuiltIn {
                return RepositoryFetchResult(document: try loadSeedRepository(), source: .bundledSeedFallback)
            }

            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        do {
            return RepositoryFetchResult(
                document: try await fetchVerifiedRepository(repositoryURL),
                source: .verifiedRemote
            )
        } catch let error as BlocklistSyncServiceError {
            guard activeRepository.isBuiltIn else {
                throw error
            }

            switch error {
            case .repositorySignatureUnavailable,
                    .repositorySignatureInvalid,
                    .repositoryKeyUnavailable,
                    .repositoryMetadataInvalid:
                throw error
            default:
                return RepositoryFetchResult(document: try loadSeedRepository(), source: .bundledSeedFallback)
            }
        } catch {
            guard !activeRepository.isBuiltIn else {
                return RepositoryFetchResult(document: try loadSeedRepository(), source: .bundledSeedFallback)
            }

            throw BlocklistSyncServiceError.repositoryUnavailable(activeRepository.displayName)
        }
    }

    static func validateRepository(at input: String) async throws -> RepositoryValidationResult {
        let normalizedRepositoryURL = try await resolvedRepositoryURLForValidation(from: input)
        let context = try await fetchVerifiedRepositoryContext(from: normalizedRepositoryURL, requireTrust: false)
        let entries = context.document.catalogEntries(relativeTo: normalizedRepositoryURL)

        guard !entries.isEmpty else {
            throw BlocklistSyncServiceError.repositoryEmpty
        }

        for entry in entries {
            guard let documentURL = entry.documentURL else {
                throw BlocklistSyncServiceError.remoteBlocklistUnavailable(entry.title)
            }
            guard let signatureURL = entry.signatureURL else {
                throw BlocklistSyncServiceError.blocklistSignatureUnavailable(entry.title)
            }

            let documentData = try await fetchRemoteData(from: documentURL)
            let signatureData = try await fetchRemoteData(from: signatureURL)
            try BlocklistSignatureVerifier.verifyDetachedSignature(
                signedData: documentData,
                signatureData: signatureData,
                publicKeyData: context.publicKeyData
            )
            _ = try decoder.decode(BlocklistDocument.self, from: documentData)
        }

        return RepositoryValidationResult(
            normalizedRepositoryURL: normalizedRepositoryURL,
            repositoryName: context.document.name,
            blocklistCount: entries.count,
            signingKeyFingerprint: context.publicKeyFingerprint,
            signingKeyArmoredData: context.publicKeyArmoredData
        )
    }

    static func normalizedRepositoryURL(from input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        if let directURL = URL(string: trimmed), let scheme = directURL.scheme, !scheme.isEmpty {
            if directURL.lastPathComponent == "repo.json" {
                return directURL
            }

            if directURL.host?.contains("github.com") == true {
                let components = directURL.path.split(separator: "/").map(String.init)
                if components.count >= 2 {
                    let owner = components[0]
                    let repo = components[1]
                    if let resolved = try? githubRepositoryURL(owner: owner, repo: repo) {
                        return resolved
                    }
                }
            }

            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        let parts = trimmed.split(separator: "/").map(String.init)
        guard parts.count == 2 else {
            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        return try githubRepositoryURL(owner: parts[0], repo: parts[1])
    }

    static var repositoryURL: URL? {
        activeRepository.resolvedURL ?? defaultRepositoryURL
    }
}
