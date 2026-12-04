//
//  BlocklistModels.swift
//  SpamSniper
//

import Foundation

nonisolated enum ProtectionMode: String, Codable, CaseIterable {
    case block
    case labelOnly

    var title: String {
        switch self {
        case .block:
            return "Block"
        case .labelOnly:
            return "Label Only"
        }
    }

    var detail: String {
        switch self {
        case .block:
            return "Repo and personal entries are sent to iOS as blocking entries."
        case .labelOnly:
            return "Repo entries are labeled by iOS instead of blocked. Personal entries still block."
        }
    }
}

nonisolated enum EffectiveNumberAction: String, Codable {
    case block
    case identify

    var title: String {
        switch self {
        case .block:
            return "Blocking"
        case .identify:
            return "Label Only"
        }
    }
}

nonisolated struct BlocklistDocument: Decodable {
    let source: String
    let entries: [BlocklistEntryDocument]

    enum CodingKeys: String, CodingKey {
        case source
        case entries
    }
}

nonisolated struct BlocklistEntryDocument: Decodable {
    let phoneNumberE164: String
    let displayName: String
    let category: String
    let confidence: String
    let aliases: [String]
    let tags: [String]
    let notes: String

    enum CodingKeys: String, CodingKey {
        case phoneNumberE164 = "phone_number_e164"
        case displayName = "display_name"
        case category
        case confidence
        case aliases
        case tags
        case notes
    }
}

nonisolated struct BlockedNumberRecord: Identifiable, Equatable {
    let phoneNumber: Int64
    let displayName: String
    let category: String
    let confidence: String
    let aliases: [String]
    let tags: [String]
    let notes: String
    let sourceBlocklistIDs: [String]
    let sourceBlocklistTitles: [String]

    var id: Int64 { phoneNumber }

    var phoneNumberE164: String {
        "+\(phoneNumber)"
    }

    var normalizedDigits: String {
        Self.normalizedDigits(from: phoneNumberE164)
    }

    nonisolated init(
        phoneNumber: Int64,
        displayName: String,
        category: String,
        confidence: String,
        aliases: [String],
        tags: [String],
        notes: String,
        sourceBlocklistIDs: [String] = [],
        sourceBlocklistTitles: [String] = []
    ) {
        self.phoneNumber = phoneNumber
        self.displayName = displayName
        self.category = category
        self.confidence = confidence
        self.aliases = aliases
        self.tags = tags
        self.notes = notes
        self.sourceBlocklistIDs = sourceBlocklistIDs
        self.sourceBlocklistTitles = sourceBlocklistTitles
    }

    nonisolated static func from(document: BlocklistEntryDocument) -> BlockedNumberRecord? {
        guard let phoneNumber = try? PhoneNumberNormalizer.normalizedE164Digits(from: document.phoneNumberE164) else {
            return nil
        }

        return BlockedNumberRecord(
            phoneNumber: phoneNumber,
            displayName: document.displayName,
            category: document.category,
            confidence: document.confidence,
            aliases: document.aliases,
            tags: document.tags,
            notes: document.notes,
            sourceBlocklistIDs: [],
            sourceBlocklistTitles: []
        )
    }

    nonisolated static func normalizedDigits(from rawValue: String) -> String {
        rawValue.filter(\.isNumber)
    }
}

nonisolated struct BlockedNumberSearchResult: Identifiable, Equatable {
    let record: BlockedNumberRecord
    let matchedDigits: String
    let matchKind: MatchKind
    /// Where this result originated.
    let source: ResultSource
    /// Personal entry attached to this result (non-nil when source is .personal or .combined).
    let personalEntry: PersonalBlocklistEntry?
    let effectiveAction: EffectiveNumberAction

    var id: Int64 { record.id }

    init(
        record: BlockedNumberRecord,
        matchedDigits: String,
        matchKind: MatchKind,
        source: ResultSource = .repo,
        personalEntry: PersonalBlocklistEntry? = nil,
        effectiveAction: EffectiveNumberAction = .block
    ) {
        self.record = record
        self.matchedDigits = matchedDigits
        self.matchKind = matchKind
        self.source = source
        self.personalEntry = personalEntry
        self.effectiveAction = effectiveAction
    }

    enum MatchKind: String, Equatable {
        case exact
        case suffix
        case contains
    }

    /// Where the search result came from.
    enum ResultSource: Equatable {
        /// Found only in the synced repo database.
        case repo
        /// Found only in the user's personal blocklist.
        case personal
        /// Found in both; repo record is primary, personal entry supplemental.
        case combined
    }
}

nonisolated struct BlocklistSnapshot {
    let records: [BlockedNumberRecord]
    let blocklistIDs: [String]
    let blocklistTitles: [String]
    let source: String
    let syncedAt: Date?

    nonisolated init(
        records: [BlockedNumberRecord],
        blocklistIDs: [String],
        blocklistTitles: [String] = [],
        source: String,
        syncedAt: Date?
    ) {
        self.records = records
        self.blocklistIDs = blocklistIDs
        self.blocklistTitles = blocklistTitles
        self.source = source
        self.syncedAt = syncedAt
    }

    // swiftlint:disable:next unused_declaration
    var blockedNumbers: [Int64] {
        records.map(\.phoneNumber).sorted()
    }
}

struct BlocklistRepositoryDocument: Decodable {
    let name: String
    let gpgKeyURL: String?
    let defaultBlocklistID: String?
    let countries: [BlocklistRepositoryCountry]

    enum CodingKeys: String, CodingKey {
        case name
        case gpgKeyURL = "gpg_key_url"
        case defaultBlocklistID = "default_blocklist_id"
        case countries
    }
}

struct BlocklistRepositoryCountry: Decodable, Identifiable, Equatable {
    let code: String
    let name: String
    let signatureURL: String?
    let blocklists: [BlocklistRepositoryEntry]

    var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code
        case name
        case signatureURL = "signature_url"
        case blocklists
    }
}

struct BlocklistRepositoryEntry: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let path: String
    let source: String
    let signatureURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case description
        case path
        case source
        case signatureURL = "signature_url"
    }
}

struct BlocklistCatalogEntry: Identifiable, Equatable {
    let id: String
    let countryCode: String
    let countryName: String
    let title: String
    let description: String
    let source: String
    let documentURL: URL?
    let signatureURL: URL?
}

struct ResolvedBlocklistRepositoryCountry: Identifiable, Equatable {
    let code: String
    let name: String
    let blocklists: [BlocklistCatalogEntry]

    var id: String { code }
}

struct StoredBlocklistSelection: Codable, Equatable {
    let id: String
    let countryCode: String
    let countryName: String
    let title: String
    let description: String
    let documentURL: String?
    let signatureURL: String?
}

extension BlocklistRepositoryDocument {
    func resolvedCountries(relativeTo repositoryURL: URL?) -> [ResolvedBlocklistRepositoryCountry] {
        countries.map { country in
            ResolvedBlocklistRepositoryCountry(
                code: country.code,
                name: country.name,
                blocklists: country.blocklists.map { blocklist in
                    BlocklistCatalogEntry(
                        id: blocklist.id,
                        countryCode: country.code,
                        countryName: country.name,
                        title: blocklist.title,
                        description: blocklist.description,
                        source: blocklist.source,
                        documentURL: resolveDocumentURL(
                            blocklistPath: blocklist.path,
                            relativeTo: repositoryURL
                        ),
                        signatureURL: resolveBlocklistSignatureURL(
                            blocklistSignature: blocklist.signatureURL,
                            countrySignature: country.signatureURL,
                            relativeTo: repositoryURL
                        )
                    )
                }
            )
        }
    }

    func catalogEntries(relativeTo repositoryURL: URL?) -> [BlocklistCatalogEntry] {
        resolvedCountries(relativeTo: repositoryURL).flatMap(\.blocklists)
    }

    func resolvedRepositoryPublicKeyURL(relativeTo repositoryURL: URL?) -> URL? {
        resolveRepositoryRelativeURL(gpgKeyURL, relativeTo: repositoryURL)
    }

    private func resolveDocumentURL(
        blocklistPath: String,
        relativeTo repositoryURL: URL?
    ) -> URL? {
        resolveRepositoryRelativeURL(blocklistPath, relativeTo: repositoryURL)
    }

    private func resolveBlocklistSignatureURL(
        blocklistSignature: String?,
        countrySignature: String?,
        relativeTo repositoryURL: URL?
    ) -> URL? {
        resolveRepositoryRelativeURL(blocklistSignature ?? countrySignature, relativeTo: repositoryURL)
    }

    private func resolveRepositoryRelativeURL(
        _ value: String?,
        relativeTo repositoryURL: URL?
    ) -> URL? {
        guard let trimmedValue = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedValue.isEmpty else {
            return nil
        }

        if let url = URL(string: trimmedValue), url.scheme != nil {
            return url
        }

        guard let baseURL = repositoryURL?.deletingLastPathComponent() else {
            return nil
        }

        return URL(string: trimmedValue, relativeTo: baseURL)?.absoluteURL
    }
}

// MARK: -

extension StoredBlocklistSelection {
    nonisolated init(entry: BlocklistCatalogEntry) {
        self.init(
            id: entry.id,
            countryCode: entry.countryCode,
            countryName: entry.countryName,
            title: entry.title,
            description: entry.description,
            documentURL: entry.documentURL?.absoluteString,
            signatureURL: entry.signatureURL?.absoluteString
        )
    }

    var resolvedDocumentURL: URL? {
        documentURL.flatMap(URL.init(string:))
    }

    var resolvedSignatureURL: URL? {
        signatureURL.flatMap(URL.init(string:))
    }
}

extension BlockedNumberRecord {
    nonisolated static func == (lhs: BlockedNumberRecord, rhs: BlockedNumberRecord) -> Bool {
        lhs.phoneNumber == rhs.phoneNumber
        && lhs.displayName == rhs.displayName
        && lhs.category == rhs.category
        && lhs.confidence == rhs.confidence
        && lhs.aliases == rhs.aliases
        && lhs.tags == rhs.tags
        && lhs.notes == rhs.notes
        && lhs.sourceBlocklistIDs == rhs.sourceBlocklistIDs
        && lhs.sourceBlocklistTitles == rhs.sourceBlocklistTitles
    }
}

extension BlockedNumberSearchResult {
    nonisolated static func == (lhs: BlockedNumberSearchResult, rhs: BlockedNumberSearchResult) -> Bool {
        lhs.record == rhs.record
        && lhs.matchedDigits == rhs.matchedDigits
        && lhs.matchKind == rhs.matchKind
        && lhs.source == rhs.source
        && lhs.personalEntry == rhs.personalEntry
        && lhs.effectiveAction == rhs.effectiveAction
    }
}

extension BlockedNumberSearchResult.MatchKind {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue == rhs.rawValue
    }
}

extension BlockedNumberSearchResult.ResultSource {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.repo, .repo), (.personal, .personal), (.combined, .combined):
            true
        default:
            false
        }
    }
}

extension BlocklistRepositoryCountry {
    nonisolated static func == (lhs: BlocklistRepositoryCountry, rhs: BlocklistRepositoryCountry) -> Bool {
        lhs.code == rhs.code
        && lhs.name == rhs.name
        && lhs.signatureURL == rhs.signatureURL
        && lhs.blocklists == rhs.blocklists
    }
}

extension BlocklistRepositoryEntry {
    nonisolated static func == (lhs: BlocklistRepositoryEntry, rhs: BlocklistRepositoryEntry) -> Bool {
        lhs.id == rhs.id
        && lhs.title == rhs.title
        && lhs.description == rhs.description
        && lhs.path == rhs.path
        && lhs.source == rhs.source
        && lhs.signatureURL == rhs.signatureURL
    }
}

extension BlocklistCatalogEntry {
    nonisolated static func == (lhs: BlocklistCatalogEntry, rhs: BlocklistCatalogEntry) -> Bool {
        lhs.id == rhs.id
        && lhs.countryCode == rhs.countryCode
        && lhs.countryName == rhs.countryName
        && lhs.title == rhs.title
        && lhs.description == rhs.description
        && lhs.source == rhs.source
        && lhs.documentURL == rhs.documentURL
        && lhs.signatureURL == rhs.signatureURL
    }
}

extension ResolvedBlocklistRepositoryCountry {
    nonisolated static func == (lhs: ResolvedBlocklistRepositoryCountry, rhs: ResolvedBlocklistRepositoryCountry) -> Bool {
        lhs.code == rhs.code
        && lhs.name == rhs.name
        && lhs.blocklists == rhs.blocklists
    }
}

extension StoredBlocklistSelection {
    nonisolated static func == (lhs: StoredBlocklistSelection, rhs: StoredBlocklistSelection) -> Bool {
        lhs.id == rhs.id
        && lhs.countryCode == rhs.countryCode
        && lhs.countryName == rhs.countryName
        && lhs.title == rhs.title
        && lhs.description == rhs.description
        && lhs.documentURL == rhs.documentURL
        && lhs.signatureURL == rhs.signatureURL
    }
}
