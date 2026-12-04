//
//  PhoneAndSyncModels.swift
//  SpamSniper
//

import Foundation

struct SyncDiagnosticsSnapshot: Codable, Equatable {
    enum SyncHealth: Equatable {
        case healthy
        case stale
        case neverSynced
    }

    var lastSuccessfulSyncAt: Date?
    var repositoryDisplayName: String
    var repositorySourceLabel: String
    var usedBundledFallback: Bool
    var importedRepoEntryCount: Int
    var excludedContactCount: Int
    var repositoryKeyFingerprint: String
    var lastExtensionReloadAt: Date?
    var lastExtensionReloadSucceeded: Bool?
    var lastExtensionReloadMessage: String
    var lastAttemptAt: Date?
    var lastAttemptSucceeded: Bool?
    var lastAttemptMessage: String

    init(
        lastSuccessfulSyncAt: Date? = nil,
        repositoryDisplayName: String = "",
        repositorySourceLabel: String = "",
        usedBundledFallback: Bool = false,
        importedRepoEntryCount: Int = 0,
        excludedContactCount: Int = 0,
        repositoryKeyFingerprint: String = "",
        lastExtensionReloadAt: Date? = nil,
        lastExtensionReloadSucceeded: Bool? = nil,
        lastExtensionReloadMessage: String = "",
        lastAttemptAt: Date? = nil,
        lastAttemptSucceeded: Bool? = nil,
        lastAttemptMessage: String = ""
    ) {
        self.lastSuccessfulSyncAt = lastSuccessfulSyncAt
        self.repositoryDisplayName = repositoryDisplayName
        self.repositorySourceLabel = repositorySourceLabel
        self.usedBundledFallback = usedBundledFallback
        self.importedRepoEntryCount = importedRepoEntryCount
        self.excludedContactCount = excludedContactCount
        self.repositoryKeyFingerprint = repositoryKeyFingerprint
        self.lastExtensionReloadAt = lastExtensionReloadAt
        self.lastExtensionReloadSucceeded = lastExtensionReloadSucceeded
        self.lastExtensionReloadMessage = lastExtensionReloadMessage
        self.lastAttemptAt = lastAttemptAt
        self.lastAttemptSucceeded = lastAttemptSucceeded
        self.lastAttemptMessage = lastAttemptMessage
    }

    func health(relativeTo referenceDate: Date = Date()) -> SyncHealth {
        guard let lastSuccessfulSyncAt else {
            return .neverSynced
        }

        let staleInterval: TimeInterval = 60 * 60 * 24 * 3
        return referenceDate.timeIntervalSince(lastSuccessfulSyncAt) > staleInterval ? .stale : .healthy
    }

    var health: SyncHealth {
        health(relativeTo: Date())
    }
}

enum PhoneNumberNormalizationError: LocalizedError, Equatable {
    case empty
    case missingCountryCode
    case invalidCharacters
    case tooShort
    case tooLong
    case notNumeric

    var errorDescription: String? {
        switch self {
        case .empty:
            return "Enter a phone number."
        case .missingCountryCode:
            return "Enter the number with a leading + and country code."
        case .invalidCharacters:
            return "Use only digits, spaces, parentheses, hyphens, periods, and a leading +."
        case .tooShort:
            return "The phone number is too short to be valid."
        case .tooLong:
            return "The phone number is too long to be valid."
        case .notNumeric:
            return "Enter a valid phone number."
        }
    }
}

enum PhoneNumberNormalizer {
    nonisolated static func normalizedE164Digits(from rawValue: String) throws -> Int64 {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PhoneNumberNormalizationError.empty
        }

        let allowedPunctuation = CharacterSet(charactersIn: "+-(). ")
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar) || allowedPunctuation.contains(scalar) {
                continue
            }
            throw PhoneNumberNormalizationError.invalidCharacters
        }

        let cleaned = trimmed
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: ".", with: "")

        guard cleaned.first == "+" else {
            throw PhoneNumberNormalizationError.missingCountryCode
        }

        let digits = String(cleaned.dropFirst())
        guard digits.allSatisfy(\.isNumber) else {
            throw PhoneNumberNormalizationError.notNumeric
        }
        guard digits.count >= 8 else {
            throw PhoneNumberNormalizationError.tooShort
        }
        guard digits.count <= 15 else {
            throw PhoneNumberNormalizationError.tooLong
        }
        guard let phoneNumber = Int64(digits), phoneNumber > 0 else {
            throw PhoneNumberNormalizationError.notNumeric
        }

        return phoneNumber
    }

    nonisolated static func normalizedE164String(from rawValue: String) throws -> String {
        "+\(try normalizedE164Digits(from: rawValue))"
    }
}
