//
//  BlocklistSearchViewComponents.swift
//  SpamSniper
//

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Actions

extension BlocklistSearchView {
    func performSearch() {
        guard !model.isSearchingNumbers, !trimmedQuery.isEmpty else { return }
        isSearchFieldFocused = false
        Task { await model.searchNumbers() }
    }

    func resetSearch() {
        isSearchFieldFocused = false
        model.resetNumberSearch()
    }

    func deleteSelectedPersonalEntry() {
        guard let entry = deletingEntry else { return }
        deletingEntry = nil

        Task { @MainActor in
            model.personalBlocklistStore.delete(ids: [entry.id])
            await model.processPersonalBlocklistChange()
        }
    }

    func handleImportSelection(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let data = try Data(contentsOf: url)
            importPreview = try model.personalBlocklistStore.previewImport(from: data)
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }

    func mergeImportedEntries() {
        guard let importPreview else { return }
        self.importPreview = nil

        Task { @MainActor in
            importResult = model.personalBlocklistStore.mergeImportedEntries(using: importPreview)
            _ = await model.processPersonalBlocklistChange()
        }
    }

    func beginExport() {
        do {
            exportDocument = try PersonalBlocklistExportDocument(
                data: model.personalBlocklistStore.exportJSONLines()
            )
            isExportingPersonalList = true
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    var showsResetAction: Bool {
        !model.numberSearchQuery.isEmpty ||
        !model.numberSearchResults.isEmpty ||
        (model.numberSearchMessage != nil && model.numberSearchMessage != SpamBlockerModel.defaultNumberSearchMessage)
    }

    var shouldShowStatusBanner: Bool {
        model.isSearchingNumbers
    }

    var showsSearchSubtitle: Bool {
        verticalSizeClass != .compact || dynamicTypeSize.isAccessibilitySize
    }

    var importPreviewTitle: String {
        guard let importPreview else {
            return "Merge Imported Entries?"
        }
        return "Merge \(importPreview.importedCount) Imported Entries?"
    }

    var importPreviewMessage: String {
        guard let importPreview else {
            return ""
        }

        var parts = [
            "Current total: \(importPreview.currentCount).",
            "\(importPreview.updatesCount) existing numbers will be updated.",
            "\(importPreview.additionsCount) new numbers will be added.",
            "Final total after merge: \(importPreview.mergedTotalCount)."
        ]

        if importPreview.duplicateCountInImport > 0 {
            parts.append(
                "\(importPreview.duplicateCountInImport) duplicate lines in the import file "
                    + "were collapsed to the last value for each number."
            )
        }

        return parts.joined(separator: " ")
    }

    var importResultMessage: String {
        guard let importResult else {
            return ""
        }

        return "\(importResult.importedCount) numbers were imported. "
            + "\(importResult.updatesCount) existing numbers were updated, "
            + "\(importResult.additionsCount) new numbers were added, and your personal "
            + "list now contains \(importResult.finalTotalCount) entries."
    }

    var exportConfirmationTitle: String {
        "Export \(model.personalEntries.count) Personal Entries?"
    }

    var exportConfirmationMessage: String {
        "SpamSniper will export your personal blocklist as JSON Lines (.jsonl)."
    }
}

// MARK: - SearchStateCard

struct SearchStateCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let showsProgress: Bool
    
    @Environment(\.colorScheme) private var colorScheme
    
    private var palette: AppPalette { AppPalette(colorScheme: colorScheme) }
    
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(tint.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    .frame(width: 92, height: 92)
                
                Image(systemName: systemImage)
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .overlay(alignment: .bottomTrailing) {
                if showsProgress {
                    ProgressView()
                        .tint(tint)
                        .padding(8)
                        .background(.regularMaterial, in: Circle())
                        .offset(x: 4, y: 4)
                }
            }
            
            VStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.36), lineWidth: 1)
        }
    }
}

// MARK: - NumberSearchResultRow

struct NumberSearchResultRow: View {
    let result: BlockedNumberSearchResult
    let onShowDetails: () -> Void
    var onEditPersonal: (() -> Void)?
    var onDeletePersonal: (() -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    
    private var palette: AppPalette { AppPalette(colorScheme: colorScheme) }
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsSourceIcon {
                sourceIcon
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.record.phoneNumberE164)
                            .font(.headline.weight(.bold))
                            .textSelection(.enabled)

                        if !trimmedDisplayName.isEmpty {
                            Text(trimmedDisplayName)
                                .font(.subheadline)
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 8)
                    MatchChip(label: result.matchKind.rawValue.capitalized, tint: matchColor)
                    if showsPersonalActions {
                        personalActionsMenu
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        InfoChip(label: result.record.category, tint: sourceColor)
                        NeutralInfoChip(label: result.record.confidence.capitalized)
                        ActionChip(action: result.effectiveAction)
                        if result.source == .combined {
                            InfoChip(label: "Personal + Repo", tint: sourceColor)
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        InfoChip(label: result.record.category, tint: sourceColor)
                        NeutralInfoChip(label: result.record.confidence.capitalized)
                        ActionChip(action: result.effectiveAction)
                        if result.source == .combined {
                            InfoChip(label: "Personal + Repo", tint: sourceColor)
                        }
                    }
                }

                if let detailSummary {
                    Text(detailSummary)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.34), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.16 : 0.05), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: showsPersonalActions ? .contain : .combine)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture(perform: onShowDetails)
    }
    
    private var sourceIcon: some View {
        ZStack {
            Circle()
                .fill(sourceColor.opacity(colorScheme == .dark ? 0.20 : 0.12))
            Image(systemName: sourceSymbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(sourceColor)
        }
        .frame(width: 38, height: 38)
    }
    
    private var personalActionsMenu: some View {
        Menu {
            if let onEditPersonal {
                Button("Edit", systemImage: "pencil", action: onEditPersonal)
            }
            if let onDeletePersonal {
                Button("Delete", systemImage: "trash", role: .destructive, action: onDeletePersonal)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.tint)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Personal entry actions")
        .fixedSize()
    }
    
    private var trimmedDisplayName: String {
        result.record.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private var detailSummary: String? {
        var details: [String] = []
        var seen = Set<String>()
        let excluded = Set([trimmedDisplayName.lowercased(), result.record.phoneNumberE164.lowercased()])
        
        func appendUnique(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.lowercased()
            guard !trimmed.isEmpty, !excluded.contains(normalized), seen.insert(normalized).inserted else { return }
            details.append(trimmed)
        }
        
        if !result.record.aliases.isEmpty {
            appendUnique("Aliases: \(result.record.aliases.joined(separator: ", "))")
        }
        if !result.record.tags.isEmpty {
            appendUnique("Tags: \(result.record.tags.joined(separator: ", "))")
        }
        let personalNotes: String = {
            if let entry = result.personalEntry, !entry.notes.isEmpty {
                return entry.notes
            }
            return result.record.notes
        }()
        appendUnique(personalNotes)
        
        return details.isEmpty ? nil : details.joined(separator: " • ")
    }
    
    private var sourceSymbol: String {
        switch result.source {
        case .personal: return "person.fill"
        case .combined: return "person.2.fill"
        case .repo: return "shield.lefthalf.filled"
        }
    }
    
    private var sourceColor: Color {
        switch result.source {
        case .personal, .combined: return palette.tint
        case .repo: return palette.warning
        }
    }
    
    private var matchColor: Color {
        switch result.matchKind {
        case .exact: return palette.success
        case .suffix: return palette.tint
        case .contains: return palette.warning
        }
    }
    
    private var showsSourceIcon: Bool {
        !showsPersonalActions
    }
    
    private var showsPersonalActions: Bool {
        onEditPersonal != nil || onDeletePersonal != nil
    }
}

struct NumberExplanationView: View {
    @Bindable var model: SpamBlockerModel
    let result: BlockedNumberSearchResult
    let onEditPersonal: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Why This Number Is Here") {
                    LabeledContent("Phone number", value: result.record.phoneNumberE164)
                    LabeledContent("Source", value: sourceLabel)
                    LabeledContent("Action", value: result.effectiveAction.title)
                    if !result.record.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        LabeledContent("Label", value: result.record.displayName)
                    }
                }

                if !result.record.sourceBlocklistTitles.isEmpty {
                    Section("Contributing Blocklists") {
                        ForEach(result.record.sourceBlocklistTitles, id: \.self) { title in
                            Text(title)
                        }
                    }
                }

                Section(metadataSectionTitle) {
                    LabeledContent("Category", value: result.record.category)
                    LabeledContent("Confidence", value: result.record.confidence.capitalized)
                    if !result.record.aliases.isEmpty {
                        LabeledContent("Aliases", value: result.record.aliases.joined(separator: ", "))
                    }
                    if !result.record.tags.isEmpty {
                        LabeledContent("Tags", value: result.record.tags.joined(separator: ", "))
                    }
                    if let repositoryNotes {
                        LabeledContent("Notes", value: repositoryNotes)
                    }
                }

                if let personalEntry = result.personalEntry {
                    Section("Personal Entry") {
                        if !personalEntry.displayName.isEmpty {
                            LabeledContent("Display name", value: personalEntry.displayName)
                        }
                        if !personalEntry.tags.isEmpty {
                            LabeledContent("Tags", value: personalEntry.tags.joined(separator: ", "))
                        }
                        if !personalEntry.notes.isEmpty {
                            LabeledContent("Notes", value: personalEntry.notes)
                        }

                        Button("Edit Personal Entry") {
                            dismiss()
                            onEditPersonal()
                        }
                    }
                }

                Section("Repository Context") {
                    LabeledContent("Repository", value: repositoryContextName)
                    LabeledContent("Resolved source", value: repositoryContextSource)
                }
            }
            .navigationTitle("Number Details")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var sourceLabel: String {
        switch result.source {
        case .repo:
            return "Synced repository"
        case .personal:
            return "Personal list"
        case .combined:
            return "Personal + repository"
        }
    }

    private func fallback(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown" : value
    }

    private var metadataSectionTitle: String {
        result.source == .personal ? "Entry Metadata" : "Repository Metadata"
    }

    private var repositoryNotes: String? {
        guard result.source == .repo else { return nil }

        let trimmedNotes = result.record.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedNotes.isEmpty ? nil : result.record.notes
    }

    private var repositoryContextName: String {
        result.source == .personal ? "N/A" : fallback(model.syncDiagnostics.repositoryDisplayName)
    }

    private var repositoryContextSource: String {
        result.source == .personal ? "N/A" : fallback(model.syncDiagnostics.repositorySourceLabel)
    }
}

// MARK: - Preview

struct BlocklistSearchPreviewHost: View {
    @State private var model = SpamBlockerModel()
    
    var body: some View {
        NavigationStack {
            BlocklistSearchView(model: model)
        }
    }
}

#Preview {
    BlocklistSearchPreviewHost()
}
