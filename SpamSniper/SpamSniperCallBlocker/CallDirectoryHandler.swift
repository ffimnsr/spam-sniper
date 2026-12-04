//
//  CallDirectoryHandler.swift
//  SpamSniperCallBlocker
//

import CallKit
import Foundation

final class CallDirectoryHandler: CXCallDirectoryProvider {
    override func beginRequest(with context: CXCallDirectoryExtensionContext) {
        context.delegate = self

        guard SpamBlockerShared.isEnabled else {
            clearExistingEntries(in: context)
            context.completeRequest()
            return
        }

        var didClearExistingEntries = false

        // Stream the payload straight into the context instead of materializing
        // the whole blocklist. `onReady` fires only after the SQLite query is
        // prepared, so a temporarily unavailable database cancels the request
        // and preserves whatever iOS already has.
        do {
            try BlocklistSyncService.streamCallDirectoryEntries(readOnly: true) {
                // Incremental requests only replace what we remove, so clear both
                // stored categories. Otherwise stale labels survive a mode switch.
                if !didClearExistingEntries {
                    clearExistingEntries(in: context)
                    didClearExistingEntries = true
                }
            } emit: { entry in
                // iOS requires every entry to have a greater phone number than
                // the one before it, across blocking and identification entries
                // alike. The stream is already sorted, so emit it in one pass.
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
        } catch {
            NSLog("SpamSniper could not load call directory entries: %@", error.localizedDescription)
            context.cancelRequest(withError: error)
            return
        }

        context.completeRequest()
    }

    private func clearExistingEntries(in context: CXCallDirectoryExtensionContext) {
        guard context.isIncremental else {
            return
        }

        context.removeAllBlockingEntries()
        context.removeAllIdentificationEntries()
    }
}

extension CallDirectoryHandler: CXCallDirectoryExtensionContextDelegate {
    func requestFailed(for extensionContext: CXCallDirectoryExtensionContext, withError error: Error) {
        NSLog("SpamSniper call directory request failed: %@", error.localizedDescription)
    }
}
