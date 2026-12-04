//
//  SpamBlockerShared+TrustedKeys.swift
//  SpamSniper
//

import Foundation

extension SpamBlockerShared {
    private static let trustedKeysKey = "spamBlocker.trustedKeys"

    /// All trusted public keys. The built-in community key is always first and read-only.
    static var trustedKeys: [TrustedKey] {
        get {
            var keys: [TrustedKey] = []
            if let data = sharedDefaults.data(forKey: trustedKeysKey),
               let stored = try? JSONDecoder().decode([TrustedKey].self, from: data) {
                keys = stored
            }
            // Ensure the built-in key is always present (it's not persisted – derived from bundle)
            if !keys.contains(where: { $0.isBuiltIn }) {
                if let builtIn = builtInTrustedKey() {
                    keys.insert(builtIn, at: 0)
                }
            }
            return keys
        }
        set {
            // Never persist the built-in key entry
            let filtered = newValue.filter { !$0.isBuiltIn }
            if let data = try? JSONEncoder().encode(filtered) {
                sharedDefaults.set(data, forKey: trustedKeysKey)
            }
        }
    }

    static func addTrustedKey(_ key: TrustedKey) {
        guard !key.isBuiltIn else { return }
        var current = trustedKeys.filter { !$0.isBuiltIn }
        if !current.contains(where: { $0.id == key.id }) {
            current.append(key)
            trustedKeys = current
        }
    }

    static func removeTrustedKey(id: String) {
        trustedKeys = trustedKeys.filter { $0.id != id && !$0.isBuiltIn }
        // If any repo was associated with this key, clear the association
        let updated = repositories.map { repo -> StoredRepository in
            if repo.trustedKeyFingerprint == id {
                return repo.updating(trustedKeyFingerprint: .some(nil))
            }
            return repo
        }
        repositories = updated
    }

    static func isTrusted(fingerprint: String) -> Bool {
        trustedKeys.contains { $0.id.uppercased() == fingerprint.uppercased() }
    }

    private static func builtInTrustedKey() -> TrustedKey? {
        let bundles = [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks
        guard let url = bundles.lazy.compactMap({
            $0.url(forResource: "spam-blocklist-trusted-public-key", withExtension: "asc")
        }).first,
              let armoredData = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }

        // Use a stable well-known fingerprint placeholder; real fingerprint resolved at runtime
        // by BlocklistSignatureVerifier when needed.
        return TrustedKey(
            id: "BUILTIN",
            name: "SpamSniper Community Key",
            armoredData: armoredData,
            addedAt: Date(timeIntervalSince1970: 0),
            isBuiltIn: true
        )
    }
}
