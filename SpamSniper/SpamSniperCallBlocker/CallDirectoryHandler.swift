//
//  CallDirectoryHandler.swift
//  SpamSniperCallBlocker
//

import CallKit
import Foundation

final class CallDirectoryHandler: CXCallDirectoryProvider {
    override func beginRequest(with context: CXCallDirectoryExtensionContext) {
        context.delegate = self

        if context.isIncremental {
            // Incremental requests only replace what we remove, so clear both
            // stored categories. Otherwise stale labels survive a mode switch.
            context.removeAllBlockingEntries()
            context.removeAllIdentificationEntries()
        }

        guard SpamBlockerShared.isEnabled,
              let snapshot = try? BlocklistSyncService.fetchEffectiveSnapshot() else {
            context.completeRequest()
            return
        }

        // iOS requires every entry to have a greater phone number than the one
        // before it, across blocking and identification entries alike. The
        // payload is already sorted together, so emit it in a single pass.
        for entry in snapshot.callDirectoryEntries {
            switch entry.kind {
            case .blocking:
                context.addBlockingEntry(withNextSequentialPhoneNumber: entry.phoneNumber)
            case let .identification(label):
                context.addIdentificationEntry(
                    withNextSequentialPhoneNumber: entry.phoneNumber,
                    label: label
                )
            }
        }

        context.completeRequest()
    }
}

extension CallDirectoryHandler: CXCallDirectoryExtensionContextDelegate {
    func requestFailed(for extensionContext: CXCallDirectoryExtensionContext, withError error: Error) {
        NSLog("SpamSniper call directory request failed: %@", error.localizedDescription)
    }
}
