//
//  BlocklistRepositoryModels.swift
//  SpamSniper
//

import Foundation

// MARK: - Trusted Key

struct TrustedKey: Codable, Identifiable, Equatable {
    /// Uppercase hex fingerprint of the OpenPGP key (e.g. "AABBCCDD…").
    let id: String
    /// Human-readable label shown in the UI.
    var name: String
    /// ASCII-armored public key block.
    var armoredData: String
    let addedAt: Date
    /// `true` for the read-only built-in community key.
    let isBuiltIn: Bool
}

extension TrustedKey {
    /// Short 8-char display fingerprint for the UI.
    var shortFingerprint: String {
        let hex = id.replacingOccurrences(of: " ", with: "")
        guard hex.count >= 8 else { return hex }
        return String(hex.suffix(8)).uppercased()
    }

    /// Formatted fingerprint split into 4-character groups.
    var formattedFingerprint: String {
        id.formattedAsFingerprintGroups()
    }
}

extension String {
    /// Formats a hex fingerprint string into space-separated 4-character groups.
    func formattedAsFingerprintGroups() -> String {
        let hex = self.replacingOccurrences(of: " ", with: "").uppercased()
        return stride(from: 0, to: hex.count, by: 4).map { offset -> String in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            let end = hex.index(start, offsetBy: min(4, hex.count - offset))
            return String(hex[start..<end])
        }.joined(separator: " ")
    }
}

// MARK: - Stored Repository

struct StoredRepository: Codable, Identifiable, Equatable {
    /// Stable identifier for this repository record.
    let id: String
    /// The repo.json URL (may be updated by the user).
    var urlString: String
    /// Name sourced from repo metadata at validation time.
    var name: String
    /// Optional user-supplied override label. When set this is what the UI shows.
    var customName: String
    /// `true` for the read-only built-in community repo entry.
    let isBuiltIn: Bool
    /// Fingerprint of the TrustedKey that must sign this repository's content.
    /// `nil` for the built-in repo (uses the bundled key) or repos not yet associated with a key.
    var trustedKeyFingerprint: String?

    /// The label that should be displayed in the UI.
    var displayName: String {
        let label = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? name : label
    }

    var resolvedURL: URL? { URL(string: urlString) }

    init(
        id: String,
        urlString: String,
        name: String,
        customName: String,
        isBuiltIn: Bool,
        trustedKeyFingerprint: String?
    ) {
        self.id = id
        self.urlString = urlString
        self.name = name
        self.customName = customName
        self.isBuiltIn = isBuiltIn
        self.trustedKeyFingerprint = trustedKeyFingerprint
    }

    /// Returns a copy with updated fields; `id` is always preserved.
    func updating(
        urlString: String? = nil,
        name: String? = nil,
        customName: String? = nil,
        trustedKeyFingerprint: String?? = nil
    ) -> StoredRepository {
        StoredRepository(
            id: id,
            urlString: urlString ?? self.urlString,
            name: name ?? self.name,
            customName: customName ?? self.customName,
            isBuiltIn: isBuiltIn,
            trustedKeyFingerprint: trustedKeyFingerprint ?? self.trustedKeyFingerprint
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let urlString = try container.decode(String.self, forKey: .urlString)
        let isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        let decodedID = try container.decodeIfPresent(String.self, forKey: .id)

        self.id = Self.migratedID(decodedID, urlString: urlString, isBuiltIn: isBuiltIn)
        self.urlString = urlString
        self.name = try container.decode(String.self, forKey: .name)
        self.customName = try container.decodeIfPresent(String.self, forKey: .customName) ?? ""
        self.isBuiltIn = isBuiltIn
        self.trustedKeyFingerprint = try container.decodeIfPresent(String.self, forKey: .trustedKeyFingerprint)
    }

    private static func migratedID(_ decodedID: String?, urlString: String, isBuiltIn: Bool) -> String {
        if isBuiltIn {
            return builtIn.id
        }

        guard let decodedID, !decodedID.isEmpty else {
            return UUID().uuidString
        }

        if decodedID == urlString || URL(string: decodedID)?.scheme != nil {
            return UUID().uuidString
        }

        return decodedID
    }
}

private extension StoredRepository {
    enum CodingKeys: String, CodingKey {
        case id
        case urlString
        case name
        case customName
        case isBuiltIn
        case trustedKeyFingerprint
    }
}

extension StoredRepository {
    static let builtIn = StoredRepository(
        id: "builtin",
        urlString: "https://raw.githubusercontent.com/ffimnsr/spam-sniper/master/blocklist/repo.json",
        name: "Built-in Community Repo",
        customName: "",
        isBuiltIn: true,
        trustedKeyFingerprint: nil
    )

    /// Convenience init used when saving a newly validated repo.
    init(
        validatedURL: URL,
        repoName: String,
        trustedKeyFingerprint: String? = nil,
        id: String = UUID().uuidString
    ) {
        self.init(
            id: id,
            urlString: validatedURL.absoluteString,
            name: repoName,
            customName: "",
            isBuiltIn: false,
            trustedKeyFingerprint: trustedKeyFingerprint
        )
    }
}

extension TrustedKey {
    nonisolated static func == (lhs: TrustedKey, rhs: TrustedKey) -> Bool {
        lhs.id == rhs.id
        && lhs.name == rhs.name
        && lhs.armoredData == rhs.armoredData
        && lhs.addedAt == rhs.addedAt
        && lhs.isBuiltIn == rhs.isBuiltIn
    }
}

extension StoredRepository {
    nonisolated static func == (lhs: StoredRepository, rhs: StoredRepository) -> Bool {
        lhs.id == rhs.id
        && lhs.urlString == rhs.urlString
        && lhs.name == rhs.name
        && lhs.customName == rhs.customName
        && lhs.isBuiltIn == rhs.isBuiltIn
        && lhs.trustedKeyFingerprint == rhs.trustedKeyFingerprint
    }
}
