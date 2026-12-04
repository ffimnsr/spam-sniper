# SpamSniper Issues and Improvement Plan

Last reviewed: 2026-12-04  
Scope: `SpamSniper/` (iOS app + Call Directory extension) and `spam-triage/` (web frontend + Cloudflare Worker).

---

## Phase 1 — Critical Correctness & Reliability Bugs (iOS)

### 1. Normalize local-format phone numbers during Contacts exclusion
- Finding:
  - `SpamSniper/SpamSniper/ContactFilteringService.swift` (`fetchPhoneNumbers()`) strips non-digits and casts directly to `Int64(digits)`.
- Exact problem:
  - Contacts stored in local format (e.g., `0917 123 4567` → `9171234567` in PH, `(408) 555-1234` → `4085551234` in US, `07700 900123` → `7700900123` in UK) do not include a country code, whereas repo blocklist entries are stored in E.164 (`639171234567`, `14085551234`, `447700900123`).
  - International dialing prefixes such as `011...` also fail to match E.164 integers.
- Risk:
  - Saved contacts stored without an explicit `+` country code are never excluded and can be blocked if present in a synced blocklist.
- [x] Normalize contact numbers against the device's current region and/or selected blocklist country calling codes (strip trunk `0` / international prefix, prepend country code).
- [x] Emit normalized E.164 `Int64` candidates into the contact exclusion set while keeping exact E.164 matches intact.
- [x] Add unit tests covering E.164, local PH/US/UK formats, and international dialing prefixes (`00`, `011`).

### 2. Prevent Call Directory extension from wiping entries on DB read failure
- Finding:
  - `SpamSniper/SpamSniperCallBlocker/CallDirectoryHandler.swift` (`beginRequest(with:)`)
  - `SpamSniper/Shared/BlocklistDatabase+Internals.swift` (`withDatabase(_:)`)
- Exact problem:
  - `context.removeAllBlockingEntries()` and `context.removeAllIdentificationEntries()` run before `BlocklistSyncService.fetchEffectiveSnapshot()`.
  - `BlocklistDatabase.withDatabase(_:)` does not configure `PRAGMA busy_timeout`, and runs `PRAGMA journal_mode=WAL` on every open even for read-only extension reads.
  - If the main app is writing to SQLite while the extension reads, SQLite immediately returns `SQLITE_BUSY`, `try?` returns `nil`, and the extension calls `context.completeRequest()` after already clearing all entries.
- Risk:
  - A transient concurrent read/write leaves iOS with zero blocked or labeled numbers until the next manual reload.
- [x] Set `PRAGMA busy_timeout = 3000;` in `BlocklistDatabase.withDatabase(_:)`.
- [x] Support a read-only open path (`SQLITE_OPEN_READONLY`) for the Call Directory extension so it does not run write PRAGMAs on open.
- [x] Load/validate effective entries in `CallDirectoryHandler` *before* calling `removeAllBlockingEntries()` / `removeAllIdentificationEntries()`, and call `context.cancelRequest(withError:)` instead of `completeRequest()` if reading fails.
- [x] Add a regression test simulating concurrent DB access and verifying failure handling.

### 3. Preserve `sourceBlocklistIDs` and `sourceBlocklistTitles` on merged entries
- Finding:
  - `SpamSniper/Shared/EffectiveBlocklistSnapshot.swift` (`EffectiveBlocklistComposer.mergedRepositoryRecord(_:personalEntry:)`)
- Exact problem:
  - When constructing the merged `BlockedNumberRecord` for a number present in both a repo blocklist and the user's personal blocklist (`.combined`), `sourceBlocklistIDs` and `sourceBlocklistTitles` are omitted and default to `[]`.
- Risk:
  - Combined entries lose their repository provenance in search results and explanation sheets.
- [x] Pass `sourceBlocklistIDs: repositoryRecord.sourceBlocklistIDs` and `sourceBlocklistTitles: repositoryRecord.sourceBlocklistTitles` in `mergedRepositoryRecord(_:personalEntry:)`.
- [x] Add a unit test verifying combined entries retain their source blocklist IDs and titles.

### 4. Stop denied Contacts permission from masking unrelated errors
- Finding:
  - `SpamSniper/SpamSniper/SpamBlockerModel+Support.swift` (`userFacingMessage(for:)`)
- Exact problem:
  - `if contactsPermissionState == .denied` is checked before `CXErrorDomainCallDirectoryManager` and generic errors.
- Risk:
  - Users who intentionally deny Contacts access see `"Contacts access is turned off..."` whenever a CallKit extension reload, SQLite, or network error occurs.
- [x] Check `CXErrorDomainCallDirectoryManager` and other concrete error domains before falling back, and remove the blanket `contactsPermissionState == .denied` override from `userFacingMessage(for:)`.
- [x] Add unit tests for `userFacingMessage(for:)` when Contacts permission is `.denied`.

---

## Phase 2 — Security & State-Machine Fixes (`spam-triage`)

### 5. Verify Turnstile before password check in admin login & use constant-time comparison
- Finding:
  - `spam-triage/worker/routes/admin.ts` (`handleAdminLogin`, `requireAdmin`)
- Exact problem:
  - `handleAdminLogin` checks `parsed.data.password !== env.ADMIN_PASSWORD` and returns `401` *before* calling `verifyTurnstile(...)`. An attacker can send any invalid Turnstile token and brute-force the password by distinguishing `401` (wrong password) from `400 TURNSTILE_FAILED` (correct password).
  - Both `handleAdminLogin` and `requireAdmin` compare secrets using `!==` instead of constant-time comparison.
- Risk:
  - Complete Turnstile bypass on admin password brute-forcing and timing side-channel exposure.
- [x] Run `verifyTurnstile(...)` *before* checking `env.ADMIN_PASSWORD` in `handleAdminLogin` (and pass `CF-Connecting-IP`).
- [x] Implement a constant-time comparison helper using `crypto.subtle.timingSafeEqual` (or HMAC-equal fallback) and use it in both `handleAdminLogin` and `requireAdmin`.
- [x] Update `spam-triage/worker/routes/admin.test.ts` to verify Turnstile runs before password validation.

### 6. Block duplicate removal requests while a number is contested/disputed
- Finding:
  - `spam-triage/worker/routes/removal-requests.ts` (`handleCreateRemovalRequest`)
- Exact problem:
  - Duplicate check only rejects when `existing.status === "open"`.
  - If a removal request was already `contested` (leaving `numbers.status = 'disputed'`), submitting another removal request succeeds, overwrites `numbers.status` back to `'under_removal_review'`, and starts a fresh 7-day auto-approval window.
- Risk:
  - A spammer whose removal request was contested can loop new removal requests until one slips through uncontested.
- [x] Reject new removal requests when `existing.status === "open"` or `existing.status === "contested"`, or when `numberRow.status === "disputed"`.
- [x] Add unit tests in `spam-triage/worker/routes/removal-requests.test.ts` covering disputed/contested numbers.

### 7. Prevent a single new report from immediately resurrecting a removed number
- Finding:
  - `spam-triage/worker/jobs/finalize-removals.ts` (`finalizeRemovalRequests`)
  - `spam-triage/worker/routes/reports.ts` (`handleReport`)
  - `spam-triage/worker/routes/admin.ts` (`handleAdminResolve`)
- Exact problem:
  - When a removal is approved, `numbers.status` becomes `'removed'` and `removal_request_id` is cleared to `NULL`, while historical rows in `reports` remain.
  - On the very next report, `handleReport` sees `removal_request_id == null` and counts *all* historical `reports` rows—immediately flipping a previously removed number back to `verified_spam` from a single report.
- Risk:
  - Approved removals are effectively undone by a single subsequent report.
- [x] Either archive/clear prior `reports` (or track a `removed_at` timestamp and only count reports created after `removed_at`) when a removal is approved.
- [x] Add tests confirming a removed number requires fresh unique reports (meeting normal thresholds) before becoming `suspected` or `verified_spam` again.

### 8. Harden Turnstile IP forwarding and removal request public lookup
- Finding:
  - `spam-triage/worker/routes/numbers.ts` (`handleCheckNumber`)
  - `spam-triage/worker/routes/removal-requests.ts` (`handleGetRemovalRequest`)
- Exact problem:
  - `handleCheckNumber` does not pass `CF-Connecting-IP` to `verifyTurnstile`, unlike `handleReport` and `handleCreateRemovalRequest`.
  - `GET /api/removal-requests/:id` exposes sequential integer IDs (`1, 2, 3...`) with no auth or Turnstile, allowing trivial enumeration of all removal reasons and masked numbers.
- Risk:
  - Weaker bot signal on lookup and public scraping of all removal requests.
- [x] Pass `request.headers.get("CF-Connecting-IP") ?? undefined` to `verifyTurnstile` in `handleCheckNumber`.
- [x] Add an unguessable `public_token` (random UUID/hex) column to `removal_requests` for public status/contest links instead of exposing sequential integer IDs (or gate `GET` appropriately).
- [x] Update frontend routing/API calls and tests accordingly.

---

## Phase 3 — Performance, Scalability & Data Integrity

### 9. Stream lightweight Call Directory entries to stay under iOS extension memory limits
- Finding:
  - `SpamSniper/SpamSniperCallBlocker/CallDirectoryHandler.swift`
  - `SpamSniper/Shared/BlocklistDatabase.swift` (`fetchSnapshot()`)
  - `SpamSniper/Shared/EffectiveBlocklistSnapshot.swift` (`EffectiveBlocklistComposer`)
- Exact problem:
  - `CallDirectoryHandler` loads every full `BlockedNumberRecord` into memory (decoding 4 JSON arrays per row plus `notes`), builds `[EffectiveBlockedNumber]`, maps to `[CallDirectoryEntry]`, and sorts again.
  - iOS Call Directory extensions have a strict ~12–24 MB memory cap; large blocklists (50k–100k+ entries) will trigger Jetsam OOM kills.
- Risk:
  - Call Directory reloads fail silently or crash once community blocklists scale up.
- [x] Add a lightweight streaming SQLite query in `BlocklistDatabase` selecting only `(phone_number, display_name, category) ORDER BY phone_number ASC` (skipping `aliases_json`, `tags_json`, `notes`, and source JSON columns).
- [x] Merge the streamed SQLite rows with sorted personal entries in a single two-pointer pass, emitting directly to `CXCallDirectoryExtensionContext`.
- [x] Benchmark memory usage with 100k synthetic entries in tests.

### 10. Eliminate redundant network downloads on app foreground & support HTTP `ETag`
- Finding:
  - `SpamSniper/SpamSniper/SpamBlockerModel+Support.swift` (`coordinatedRefresh(forceSync:)`)
  - `SpamSniper/Shared/BlocklistSyncService.swift` (`signatureStatus(for:)`)
  - `SpamSniper/Shared/BlocklistSyncService+Internals.swift` (`fetchRemoteData(from:)`)
- Exact problem:
  - When the local 24h cache is still fresh (`didSync == false`), `coordinatedRefresh` calls `signatureStatusDescription(for:)` → `BlocklistSyncService.signatureStatus(for:)`, which re-downloads `repo.json`, the public key, and every selected blocklist `.json` + `.asc` over the network on every launch/foreground.
  - `URLSessionConfiguration.ephemeral` bypasses HTTP caching and does not send `If-None-Match` / `ETag` headers.
- Risk:
  - Wastes bandwidth, slows down app startup, and defeats the 24-hour sync cache.
- [x] Persist verified signature status (and signing key fingerprint) in SQLite metadata at sync time so `didSync == false` reads cached trust state instead of re-downloading all blocklists.
- [x] Store response `ETag` headers per URL and send `If-None-Match` on refreshes, skipping re-parse/re-import on `304 Not Modified`.
- [x] Add tests confirming no blocklist download occurs when cache is fresh and `304` responses preserve existing data.

### 11. Move local number search into SQLite off the main thread
- Finding:
  - `SpamSniper/SpamSniper/SpamBlockerModel+Support.swift` (`searchNumbers()`)
  - `SpamSniper/Shared/EffectiveBlocklistSnapshot.swift` (`searchNumbers(matching:limit:)`)
- Exact problem:
  - `searchNumbers()` runs synchronously on `@MainActor`, loading and JSON-decoding the entire `blocked_numbers` table on every search.
- Risk:
  - UI freezes and high memory spikes as blocklists grow.
- [x] Add a dedicated SQLite search query (`WHERE CAST(phone_number AS TEXT) LIKE ? LIMIT ...`) in `BlocklistDatabase`.
- [x] Run search work off the main actor (`Task.detached` / nonisolated async helper) and merge matching personal entries before updating UI state.
- [x] Preserve exact/suffix/contains ranking and keep existing Phase 6 search tests passing.

### 12. Eliminate N+1 SQL queries in `handleAdminExport`
- Finding:
  - `spam-triage/worker/routes/admin.ts` (`handleAdminExport`)
- Exact problem:
  - Executes a separate `SELECT category, COUNT(*) ... FROM reports WHERE number_id = ?` query inside a `for` loop for every `verified_spam` number.
- Risk:
  - Hits Cloudflare Worker/D1 subrequest and latency limits as verified spam entries grow.
- [x] Replace the per-row query loop with a single aggregated SQL query (e.g., CTE with `ROW_NUMBER() OVER (PARTITION BY number_id ORDER BY cnt DESC)` joined onto `numbers`).
- [x] Verify export output remains identical via `spam-triage/worker/routes/admin.test.ts`.

### 13. Store blocklist metadata as JSON arrays and harden iCloud personal list sync
- Finding:
  - `SpamSniper/Shared/BlocklistDatabase.swift` (`writeMetadata(_:database:)`)
  - `SpamSniper/Shared/PersonalBlocklistStore.swift` (`save(_:)`, `mirrorICloudEntriesToLocalStore()`)
- Exact problem:
  - `blocklist_ids` and `blocklist_titles` are stored as comma-joined strings; any title containing a comma splits incorrectly on read.
  - `PersonalBlocklistStore` stores the entire list in a single `NSUbiquitousKeyValueStore` key with last-write-wins overwrites and no check against the 1 MB iCloud KV limit.
- Risk:
  - Corrupted UI titles for custom repos with commas; silent iCloud sync loss on multi-device edits or large personal lists.
- [x] Store `blocklist_ids` and `blocklist_titles` as JSON arrays (with backward-compatible fallback reader for legacy comma-separated strings).
- [x] Merge local and iCloud personal entries by `(phoneNumber, updatedAt)` instead of blindly overwriting on external change notifications.
- [x] Check encoded payload size against the 1 MB `NSUbiquitousKeyValueStore` limit and surface a clear status/warning if exceeded.

---

## Phase 4 — High-Impact Feature & UX Improvements

### 14. Add automatic background blocklist sync (`BGAppRefreshTask`)
- Finding:
  - `SpamSniper/SpamSniper/SpamSniperApp.swift`
  - `SpamSniper/SpamSniper/ContentView.swift`
- Exact problem:
  - Blocklists only refresh when the user actively opens the app.
- [ ] Enable Background Modes (`fetch`) and register a `BGAppRefreshTask` identifier in `Info.plist` and `SpamSniperApp.init()`.
- [ ] Schedule a daily refresh task that runs `BlocklistSyncService.refreshIfNeeded(...)` (respecting contacts exclusion) and reloads the Call Directory extension when updates are imported.
- [ ] Record background sync outcomes in `SyncDiagnosticsSnapshot`.

### 15. Surface published `blocklist/` entries on `spam-triage`'s `/check` page
- Finding:
  - `spam-triage/worker/routes/numbers.ts` (`handleCheckNumber`)
  - `spam-triage/worker/index.ts` (`scheduled`)
  - `spam-triage/src/pages/CheckPage.tsx`
- Exact problem:
  - `/check` only queries the `spam-triage` D1 `numbers` table and does not know whether a number is already published in the GitHub `blocklist/` repo.
- [ ] Add a `blocklist_entries` table in D1 indexed by `number_hash` (`HMAC-SHA256(HASH_SECRET, e164)`), storing masked display info, display name, category, confidence, and source blocklist ID.
- [ ] Sync published `blocklist/` JSON files into D1 from the Worker's daily `scheduled` job (plus an optional admin trigger).
- [ ] Return published blocklist match info alongside triage report status in `handleCheckNumber` and render it in `CheckPage.tsx`.

### 16. Add one-tap "Report to Community" from the iOS app
- Finding:
  - `SpamSniper/SpamSniper/AddPersonalBlocklistEntryView.swift`
  - `SpamSniper/SpamSniper/BlocklistSearchView.swift`
- Exact problem:
  - Users who manually add spam numbers to their personal blocklist have no quick path to submit those numbers to `spam-triage`.
- [ ] Add an optional "Report to Community" button on personal blocklist entries and search results that opens `https://spam-triage.vastorigins.com/report` (optionally pre-filling query params on `ReportPage.tsx`).

---

## Recommended Execution Order Summary

- [ ] Phase 1: Fix iOS Contacts normalization, Call Directory wipe-on-error + SQLite `busy_timeout`, merged source attribution, and error masking.
- [ ] Phase 2: Fix `spam-triage` admin login Turnstile order + constant-time auth, contested removal bypass, removed-number resurrection, and lookup/removal hardening.
- [ ] Phase 3: Stream Call Directory entries for low RAM, cache signature status + add `ETag` support, move search to SQLite off main thread, fix `handleAdminExport` N+1, and harden metadata/iCloud sync.
- [ ] Phase 4: Add `BGAppRefreshTask`, sync published blocklists into `spam-triage` `/check`, and add iOS "Report to Community" link.
