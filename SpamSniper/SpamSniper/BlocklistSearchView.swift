import SwiftUI
import UniformTypeIdentifiers

struct BlocklistSearchView: View {
    @Bindable var model: SpamBlockerModel
    @FocusState var isSearchFieldFocused: Bool
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.colorScheme) var colorScheme

    @State private var isAddEntryPresented = false
    @State var editingEntry: PersonalBlocklistEntry?
    @State var deletingEntry: PersonalBlocklistEntry?
    @State var selectedExplanationResult: BlockedNumberSearchResult?
    @State private var isImportingPersonalList = false
    @State var importPreview: PersonalBlocklistImportPreview?
    @State var importResult: PersonalBlocklistImportResult?
    @State var importErrorMessage: String?
    @State private var isExportConfirmationPresented = false
    @State var isExportingPersonalList = false
    @State var exportDocument: PersonalBlocklistExportDocument?
    @State var exportErrorMessage: String?

    var palette: AppPalette { AppPalette(colorScheme: colorScheme) }
    var trimmedQuery: String { model.numberSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func personalListSyncWarning(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "icloud.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.orange.opacity(0.35), lineWidth: 1)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: palette.pageBackground, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()

                decorativeBackground

                ScrollView {
                    VStack(spacing: 16) {
                        searchPanel

                        if let warning = model.personalBlocklistSyncWarning {
                            personalListSyncWarning(warning)
                        }

                        if showsCenteredResultsPanel {
                            Spacer(minLength: 0)
                            resultsPanel
                            Spacer(minLength: 0)
                        } else {
                            resultsPanel
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, contentTopPadding)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height - contentTopPadding - 28, alignment: .top)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Number Search")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 10) {
                    Menu {
                        Button {
                            isImportingPersonalList = true
                        } label: {
                            Label("Import Personal List", systemImage: "square.and.arrow.down")
                        }

                        Button {
                            isExportConfirmationPresented = true
                        } label: {
                            Label("Export Personal List", systemImage: "square.and.arrow.up")
                        }
                        .disabled(model.personalEntries.isEmpty)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(palette.tint)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay {
                                Circle()
                                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Import or export personal list")

                    Button {
                        isAddEntryPresented = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(palette.tint)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay {
                                Circle()
                                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add to personal list")
                }
            }
        }
        .sheet(isPresented: $isAddEntryPresented) {
            AddPersonalBlocklistEntryView(model: model)
        }
        .sheet(item: $editingEntry) { entry in
            AddPersonalBlocklistEntryView(model: model, editingEntry: entry)
        }
        .sheet(item: $selectedExplanationResult) { result in
            NumberExplanationView(
                model: model,
                result: result,
                onEditPersonal: {
                    if let entry = result.personalEntry {
                        editingEntry = entry
                    }
                }
            )
        }
        .task {
            if model.numberSearchMessage == nil {
                model.numberSearchMessage = SpamBlockerModel.defaultNumberSearchMessage
            }
        }
        .onChange(of: model.numberSearchQuery) { oldValue, newValue in
            let trimmedNewValue = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let hadSearchText = !oldValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard trimmedNewValue.isEmpty, hadSearchText || !model.numberSearchResults.isEmpty else { return }
            resetSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .personalBlocklistStoreDidChange)) { _ in
            model.refreshPersonalEntries()
            guard !trimmedQuery.isEmpty, !model.isSearchingNumbers else { return }
            Task { await model.searchNumbers() }
        }
        .confirmationDialog(
            "Delete \(deletingEntry?.phoneNumberE164 ?? "this entry") from your personal list?",
            isPresented: Binding(
                get: { deletingEntry != nil },
                set: { if !$0 { deletingEntry = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive, action: deleteSelectedPersonalEntry)
            Button("Cancel", role: .cancel) {
                deletingEntry = nil
            }
        }
        .fileImporter(
            isPresented: $isImportingPersonalList,
            allowedContentTypes: [.plainText, .json]
        ) { result in
            handleImportSelection(result)
        }
        .fileExporter(
            isPresented: $isExportingPersonalList,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: "spamsniper-personal-blocklist.jsonl"
        ) { result in
            if case .failure(let error) = result {
                exportErrorMessage = error.localizedDescription
            }
        }
        .alert(
            importPreviewTitle,
            isPresented: Binding(
                get: { importPreview != nil },
                set: { isPresented in
                    if !isPresented {
                        importPreview = nil
                    }
                }
            )
        ) {
            Button("Merge") {
                mergeImportedEntries()
            }
            Button("Cancel", role: .cancel) {
                importPreview = nil
            }
        } message: {
            Text(importPreviewMessage)
        }
        .alert(
            "Personal List Imported",
            isPresented: Binding(
                get: { importResult != nil },
                set: { isPresented in
                    if !isPresented {
                        importResult = nil
                    }
                }
            )
        ) {
            Button("OK") {
                importResult = nil
            }
        } message: {
            Text(importResultMessage)
        }
        .alert(
            "Import Failed",
            isPresented: Binding(
                get: { importErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        importErrorMessage = nil
                    }
                }
            )
        ) {
            Button("OK") {
                importErrorMessage = nil
            }
        } message: {
            Text(importErrorMessage ?? "The selected file could not be imported.")
        }
        .alert(
            exportConfirmationTitle,
            isPresented: $isExportConfirmationPresented
        ) {
            Button("Export") {
                beginExport()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(exportConfirmationMessage)
        }
        .alert(
            "Export Failed",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        exportErrorMessage = nil
                    }
                }
            )
        ) {
            Button("OK") {
                exportErrorMessage = nil
            }
        } message: {
            Text(exportErrorMessage ?? "The personal list could not be exported.")
        }
    }
}
