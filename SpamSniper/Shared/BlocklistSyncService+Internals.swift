//
//  BlocklistSyncService+Internals.swift
//  SpamSniper
//

import CryptoKit
import Foundation

extension BlocklistSyncService {
    static var repositories: [StoredRepository] {
        SpamBlockerShared.repositories
    }

    static var activeRepository: StoredRepository {
        if let activeRepositoryID = SpamBlockerShared.activeRepositoryID,
           let repository = SpamBlockerShared.repositories.first(where: { $0.id == activeRepositoryID }) {
            return repository
        }

        return StoredRepository.builtIn
    }

    static func addRepository(_ repo: StoredRepository) {
        SpamBlockerShared.addRepository(repo)
    }

    static func removeRepository(id: String) {
        SpamBlockerShared.removeRepository(id: id)
    }

    static func updateRepository(_ updated: StoredRepository) {
        SpamBlockerShared.updateRepository(updated)
    }

    static func setActiveRepository(_ repo: StoredRepository) {
        SpamBlockerShared.setActiveRepository(repo.isBuiltIn ? nil : repo)
    }

    static func resolveSelections(in repository: BlocklistRepositoryDocument) throws -> [StoredBlocklistSelection] {
        let catalog = repository.catalogEntries(relativeTo: repositoryURL)
        let repositoryID = activeRepository.id

        let storedSelections = SpamBlockerShared.selectedBlocklists(forRepositoryID: repositoryID)
        let refreshedSelections = storedSelections.compactMap { storedSelection in
            catalog.first(where: { $0.id == storedSelection.id }).map(StoredBlocklistSelection.init(entry:))
        }

        if !refreshedSelections.isEmpty {
            SpamBlockerShared.setSelectedBlocklists(refreshedSelections, forRepositoryID: repositoryID)
            return refreshedSelections
        }

        let defaultEntry: BlocklistCatalogEntry? = if let defaultBlocklistID = repository.defaultBlocklistID {
            catalog.first(where: { $0.id == defaultBlocklistID })
        } else {
            nil
        }

        let selection = StoredBlocklistSelection(entry: try firstAvailableEntry(defaultEntry, catalog: catalog))
        SpamBlockerShared.setSelectedBlocklists([selection], forRepositoryID: repositoryID)
        return [selection]
    }

    static func updateSelectedBlocklists(to entries: [BlocklistCatalogEntry]) {
        SpamBlockerShared.setSelectedBlocklists(
            entries.map(StoredBlocklistSelection.init(entry:)),
            forRepositoryID: activeRepository.id
        )
    }

    static func githubRepositoryURL(owner: String, repo: String) throws -> URL {
        guard let url = githubRepositoryURLCandidates(owner: owner, repo: repo).first else {
            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        return url
    }

    static func githubRepositoryURLCandidates(owner: String, repo: String) -> [URL] {
        [
            URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/main/blocklist/repo.json"),
            URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/master/blocklist/repo.json")
        ]
            .compactMap { $0 }
    }

    static func resolvedRepositoryURLForValidation(from input: String) async throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let githubCandidates: [URL]

        if let directURL = URL(string: trimmed), directURL.host?.contains("github.com") == true {
            let components = directURL.path.split(separator: "/").map(String.init)
            guard components.count >= 2 else {
                throw BlocklistSyncServiceError.invalidRepositoryURL
            }
            githubCandidates = githubRepositoryURLCandidates(owner: components[0], repo: components[1])
        } else if !trimmed.contains("://"), trimmed.split(separator: "/").count == 2 {
            let parts = trimmed.split(separator: "/").map(String.init)
            githubCandidates = githubRepositoryURLCandidates(owner: parts[0], repo: parts[1])
        } else {
            githubCandidates = []
        }

        if !githubCandidates.isEmpty {
            for candidate in githubCandidates {
                do {
                    _ = try await fetchVerifiedRepositoryContext(from: candidate, requireTrust: false)
                    return candidate
                } catch {
                    continue
                }
            }
            throw BlocklistSyncServiceError.invalidRepositoryURL
        }

        return try normalizedRepositoryURL(from: input)
    }

    static func currentPublicKeyData() async throws -> Data {
        try await currentPublicKeyContext().data
    }

    /// Public key used to verify blocklists, plus its fingerprint so the trust
    /// result can be persisted alongside imported data.
    static func currentPublicKeyContext() async throws -> (data: Data, fingerprint: String) {
        if let repositoryURL {
            let context = try await fetchVerifiedRepositoryContext(from: repositoryURL)
            return (context.publicKeyData, context.publicKeyFingerprint)
        }

        let data = try bundledTrustedPublicKeyData()
        return (data, try BlocklistSignatureVerifier.fingerprint(of: data))
    }

    struct LoadedBlocklistDocument {
        let document: BlocklistDocument
        /// `true` when both the document and its signature returned `304`.
        let wasNotModified: Bool
    }

    static func loadDocument(
        for selection: StoredBlocklistSelection,
        publicKeyData: Data
    ) async throws -> LoadedBlocklistDocument {
        guard let remoteURL = selection.resolvedDocumentURL else {
            throw BlocklistSyncServiceError.remoteBlocklistUnavailable(selection.title)
        }

        do {
            let documentResponse = try await fetchRemoteDataResponse(from: remoteURL)
            guard let signatureURL = selection.resolvedSignatureURL else {
                throw BlocklistSyncServiceError.blocklistSignatureUnavailable(selection.title)
            }

            let signatureResponse = try await fetchRemoteDataResponse(from: signatureURL)
            try BlocklistSignatureVerifier.verifyDetachedSignature(
                signedData: documentResponse.data,
                signatureData: signatureResponse.data,
                publicKeyData: publicKeyData
            )

            return LoadedBlocklistDocument(
                document: try decoder.decode(BlocklistDocument.self, from: documentResponse.data),
                wasNotModified: documentResponse.isNotModified && signatureResponse.isNotModified
            )
        } catch let error as BlocklistSyncServiceError {
            throw error
        } catch is BlocklistSignatureVerifierError {
            throw BlocklistSyncServiceError.blocklistSignatureInvalid(selection.title)
        } catch {
            throw BlocklistSyncServiceError.remoteBlocklistUnavailable(selection.title)
        }
    }

    static func fetchVerifiedRepositoryContext(from repositoryURL: URL) async throws -> RepositoryContext {
        try await fetchVerifiedRepositoryContext(from: repositoryURL, requireTrust: true)
    }

    /// `requireTrust = false` is used during validation so the user can inspect the key before trusting it.
    static func fetchVerifiedRepositoryContext(
        from repositoryURL: URL,
        requireTrust: Bool
    ) async throws -> RepositoryContext {
        let data = try await fetchRemoteData(from: repositoryURL)
        let signatureData = try await fetchRemoteData(from: repositoryURL.appendingPathExtension("asc"))

        let untrustedDocument: BlocklistRepositoryDocument
        do {
            untrustedDocument = try decoder.decode(BlocklistRepositoryDocument.self, from: data)
        } catch {
            throw BlocklistSyncServiceError.repositoryMetadataInvalid
        }

        guard let publicKeyURL = untrustedDocument.resolvedRepositoryPublicKeyURL(relativeTo: repositoryURL) else {
            throw BlocklistSyncServiceError.repositoryKeyUnavailable
        }

        let publicKeyData = try await fetchRemoteData(from: publicKeyURL)

        // Extract fingerprint
        let fingerprint: String
        do {
            fingerprint = try BlocklistSignatureVerifier.fingerprint(of: publicKeyData)
        } catch {
            throw BlocklistSyncServiceError.repositorySignatureInvalid
        }

        let isBuiltInURL = repositoryURL.absoluteString == defaultRepositoryURL?.absoluteString
        if isBuiltInURL {
            do {
                try BlocklistSignatureVerifier.verifyDetachedSignature(signedData: data, signatureData: signatureData)
            } catch {
                throw BlocklistSyncServiceError.repositorySignatureInvalid
            }
        } else {
            if requireTrust && !SpamBlockerShared.isTrusted(fingerprint: fingerprint) {
                throw BlocklistSyncServiceError.repositoryKeyUntrusted
            }
            do {
                try BlocklistSignatureVerifier.verifyDetachedSignature(
                    signedData: data,
                    signatureData: signatureData,
                    publicKeyData: publicKeyData
                )
            } catch {
                throw BlocklistSyncServiceError.repositorySignatureInvalid
            }
        }

        return RepositoryContext(
            document: untrustedDocument,
            publicKeyData: publicKeyData,
            publicKeyFingerprint: fingerprint
        )
    }

    static func shouldRefresh(summary: BlocklistDatabaseSummary, selectedBlocklistIDs: [String]) -> Bool {
        guard summary.blocklistIDs == selectedBlocklistIDs else {
            return true
        }

        guard let syncedAt = summary.syncedAt else {
            return true
        }

        return Date().timeIntervalSince(syncedAt) >= 60 * 60 * 24
    }

    static func loadSeedRepository() throws -> BlocklistRepositoryDocument {
        let data = try loadBundledData(resourceName: "spam-blocklist-repo-seed")
        let signatureData = try loadBundledData(resourceName: "spam-blocklist-repo-seed", withExtension: "asc")
        try BlocklistSignatureVerifier.verifyDetachedSignature(signedData: data, signatureData: signatureData)
        return try decoder.decode(BlocklistRepositoryDocument.self, from: data)
    }

    static func bundledTrustedPublicKeyData() throws -> Data {
        let bundles = [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks
        for bundle in bundles {
            if let url = bundle.url(forResource: "spam-blocklist-trusted-public-key", withExtension: "asc") {
                return try Data(contentsOf: url)
            }
        }

        throw BlocklistSyncServiceError.repositoryKeyUnavailable
    }

    static func loadBundledData(resourceName: String) throws -> Data {
        try loadBundledData(resourceName: resourceName, withExtension: "json")
    }

    static func loadBundledData(resourceName: String, withExtension fileExtension: String) throws -> Data {
        let bundles = [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks
        for bundle in bundles {
            if let url = bundle.url(forResource: resourceName, withExtension: fileExtension) {
                return try Data(contentsOf: url)
            }
        }

        throw BlocklistSyncServiceError.bundledSeedMissing("\(resourceName).\(fileExtension)")
    }

    static func firstAvailableEntry(
        _ preferredEntry: BlocklistCatalogEntry?,
        catalog: [BlocklistCatalogEntry]
    ) throws -> BlocklistCatalogEntry {
        if let preferredEntry {
            return preferredEntry
        }

        guard let firstEntry = catalog.first else {
            throw BlocklistSyncServiceError.repositoryEmpty
        }

        return firstEntry
    }

    static func combinedSourceLabel(from sources: [String]) -> String {
        let uniqueSources = Array(NSOrderedSet(array: sources)) as? [String] ?? sources
        guard uniqueSources.count > 2 else {
            return uniqueSources.joined(separator: " + ")
        }

        return uniqueSources.prefix(2).joined(separator: " + ") + " + etc."
    }

    static func merge(_ record: BlockedNumberRecord, with existing: BlockedNumberRecord) -> BlockedNumberRecord {
        BlockedNumberRecord(
            phoneNumber: record.phoneNumber,
            displayName: record.displayName,
            category: record.category,
            confidence: record.confidence,
            aliases: record.aliases,
            tags: record.tags,
            notes: record.notes,
            sourceBlocklistIDs: uniqueOrdered(existing.sourceBlocklistIDs + record.sourceBlocklistIDs),
            sourceBlocklistTitles: uniqueOrdered(existing.sourceBlocklistTitles + record.sourceBlocklistTitles)
        )
    }

    static func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { value in
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else {
                return false
            }
            return true
        }
    }

    static let decoder = JSONDecoder()

    /// Stable fingerprint of the contact numbers excluded from the last import.
    /// Used to decide whether a `304 Not Modified` refresh still needs to rebuild.
    static func contactFingerprint(_ numbers: Set<Int64>) -> String {
        guard !numbers.isEmpty else {
            return ""
        }

        let joined = numbers.sorted().map(String.init).joined(separator: ",")
        return SHA256.hash(data: Data(joined.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    nonisolated(unsafe) static var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    struct RemoteDataResponse {
        let data: Data
        /// `true` when the server answered `304 Not Modified` and `data` came
        /// from the local HTTP cache.
        let isNotModified: Bool
    }

    static func fetchRemoteData(from url: URL) async throws -> Data {
        try await fetchRemoteDataResponse(from: url).data
    }

    /// Conditional GET with a persistent per-URL HTTP cache. Sends
    /// `If-None-Match` when an `ETag` is known and reuses the cached body on
    /// `304` responses.
    static func fetchRemoteDataResponse(from url: URL) async throws -> RemoteDataResponse {
        let cached = try? BlocklistDatabase.cachedHTTPResponse(for: url)

        var request = URLRequest(url: url)
        if let etag = cached?.etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: request)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 304 {
            if let cached {
                return RemoteDataResponse(data: cached.body, isNotModified: true)
            }

            // An ETag without a cached body (for example an interrupted write):
            // fall back to an unconditional request so callers still get data.
            let (fallbackData, fallbackResponse) = try await session.data(from: url)
            try validateHTTPResponse(fallbackResponse, for: url)
            if let fallbackHTTP = fallbackResponse as? HTTPURLResponse {
                try? BlocklistDatabase.storeHTTPResponse(
                    url: url,
                    etag: fallbackHTTP.value(forHTTPHeaderField: "ETag"),
                    body: fallbackData
                )
            }
            return RemoteDataResponse(data: fallbackData, isNotModified: false)
        }

        try validateHTTPResponse(response, for: url)
        if let httpResponse = response as? HTTPURLResponse {
            try? BlocklistDatabase.storeHTTPResponse(
                url: url,
                etag: httpResponse.value(forHTTPHeaderField: "ETag"),
                body: data
            )
        }

        return RemoteDataResponse(data: data, isNotModified: false)
    }

    private static func validateHTTPResponse(_ response: URLResponse, for url: URL) throws {
        guard let httpResponse = response as? HTTPURLResponse,
              200..<300 ~= httpResponse.statusCode else {
            if url.pathExtension == "asc" {
                if url.lastPathComponent == "repo.json.asc" {
                    throw BlocklistSyncServiceError.repositorySignatureUnavailable
                }

                throw BlocklistSyncServiceError.blocklistSignatureUnavailable(
                    url.deletingPathExtension().lastPathComponent
                )
            }

            throw URLError(.badServerResponse)
        }
    }

    static let defaultRepositoryURL = URL(
        string: "https://raw.githubusercontent.com/ffimnsr/spam-sniper/master/blocklist/repo.json"
    )
}

struct RepositoryContext {
    let document: BlocklistRepositoryDocument
    let publicKeyData: Data
    let publicKeyFingerprint: String
    var publicKeyArmoredData: String {
        String(data: publicKeyData, encoding: .utf8) ?? String(data: publicKeyData, encoding: .ascii) ?? ""
    }
}
