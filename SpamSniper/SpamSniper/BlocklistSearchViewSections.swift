//
//  BlocklistSearchViewSections.swift
//  SpamSniper
//

import SwiftUI

// MARK: - Sections

extension BlocklistSearchView {
    var decorativeBackground: some View {
        GeometryReader { proxy in
            ZStack {
                Circle()
                    .fill(palette.ambientGlow[0])
                    .frame(width: min(proxy.size.width * 0.78, 420), height: min(proxy.size.width * 0.78, 420))
                    .blur(radius: 70)
                    .offset(x: -proxy.size.width * 0.34, y: -120)

                Circle()
                    .fill(palette.ambientGlow[1])
                    .frame(width: min(proxy.size.width * 0.60, 320), height: min(proxy.size.width * 0.60, 320))
                    .blur(radius: 80)
                    .offset(x: proxy.size.width * 0.36, y: 120)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }

    var searchPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: palette.primaryButton, startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.onTint)
                }
                .frame(width: 40, height: 40)
                .shadow(color: palette.tint.opacity(0.18), radius: 10, x: 0, y: 6)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Search blocklists")
                        .font(.headline.weight(.bold))

                    if showsSearchSubtitle {
                        Text("Check the final protection feed built from synced repositories and your personal list.")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    searchField
                    HStack(spacing: 12) {
                        searchButton
                            .frame(width: 152)
                        if showsResetAction {
                            resetButton
                                .frame(width: 116)
                        }
                    }
                }

                VStack(spacing: 12) {
                    searchField
                    HStack(spacing: 12) {
                        searchButton
                        if showsResetAction {
                            resetButton
                        }
                    }
                }
            }

            if shouldShowStatusBanner {
                statusBanner
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.40), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08), radius: 22, x: 0, y: 12)
    }

    var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.headline.weight(.semibold))
                .foregroundStyle(isSearchFieldFocused ? palette.tint : palette.secondaryText)

            TextField("Enter phone number", text: $model.numberSearchQuery)
                .font(.body.weight(.medium))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.phonePad)
                .submitLabel(.search)
                .focused($isSearchFieldFocused)
                .onSubmit(performSearch)

            if !model.numberSearchQuery.isEmpty {
                Button {
                    resetSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear phone number")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isSearchFieldFocused
                        ? palette.tint.opacity(0.70)
                        : .white.opacity(colorScheme == .dark ? 0.12 : 0.34),
                    lineWidth: isSearchFieldFocused ? 1.5 : 1
                )
        }
    }

    var searchButton: some View {
        Button(action: performSearch) {
            HStack(spacing: 8) {
                if model.isSearchingNumbers {
                    ProgressView()
                        .tint(palette.onTint)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.bold))
                }
                Text(model.isSearchingNumbers ? "Searching" : "Search")
                    .font(.body.weight(.bold))
            }
            .foregroundStyle(palette.onTint)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                LinearGradient(colors: palette.primaryButton, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isSearchingNumbers || trimmedQuery.isEmpty)
        .opacity(model.isSearchingNumbers || !trimmedQuery.isEmpty ? 1 : 0.45)
    }

    var resetButton: some View {
        Button(action: resetSearch) {
            Label("Reset", systemImage: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.tint)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.tint.opacity(colorScheme == .dark ? 0.32 : 0.20), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reset search")
    }

    var statusBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: model.isSearchingNumbers ? "clock.arrow.circlepath" : "checkmark.shield.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.tint)
                .padding(.top, 1)

            Text(model.numberSearchMessage ?? SpamBlockerModel.defaultNumberSearchMessage)
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.tintSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    var resultsPanel: some View {
        if model.isSearchingNumbers && model.numberSearchResults.isEmpty {
            SearchStateCard(
                title: "Searching…",
                subtitle: "Scanning the final on-device protection feed used by the app and extension.",
                systemImage: "magnifyingglass.circle.fill",
                tint: palette.tint,
                showsProgress: true
            )
            .frame(minHeight: resultsMinHeight)
        } else if model.numberSearchResults.isEmpty {
            SearchStateCard(
                title: trimmedQuery.isEmpty ? "Search a number" : "No matches found",
                subtitle: emptyResultsDescription,
                systemImage: trimmedQuery.isEmpty ? "phone.circle.fill" : "xmark.circle.fill",
                tint: trimmedQuery.isEmpty ? palette.tint : palette.warning,
                showsProgress: false
            )
            .frame(minHeight: resultsMinHeight)
        } else {
            sectionedResultsList
        }
    }

    var sectionedResultsList: some View {
        let personal = model.numberSearchResults.filter { $0.source == .personal || $0.source == .combined }
        let repo = model.numberSearchResults.filter { $0.source == .repo }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Results")
                        .font(.title3.weight(.bold))
                    Text("Matches are grouped by source for quick review.")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer()

                Text("\(model.numberSearchResults.count)")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(palette.tint)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(palette.tintSoft, in: Capsule())
            }

            if !personal.isEmpty {
                resultsSection(
                    title: "My Personal List",
                    symbol: "person.fill",
                    tint: palette.tint,
                    results: personal,
                    allowsEditing: true
                )
            }

            if !repo.isEmpty {
                resultsSection(
                    title: "Synced Blocklist",
                    symbol: "arrow.triangle.2.circlepath",
                    tint: palette.tint,
                    results: repo,
                    allowsEditing: false
                )
            }
        }
    }

    func resultsSection(
        title: String,
        symbol: String,
        tint: Color,
        results: [BlockedNumberSearchResult],
        allowsEditing: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(0.4)
                Text("\(results.count)")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.14), in: Capsule())
            }
            .foregroundStyle(tint)

            VStack(spacing: 10) {
                ForEach(results) { result in
                    if allowsEditing {
                        NumberSearchResultRow(
                            result: result,
                            onShowDetails: {
                                selectedExplanationResult = result
                            },
                            onEditPersonal: {
                                if let entry = result.personalEntry {
                                    editingEntry = entry
                                }
                            },
                            onDeletePersonal: {
                                if let entry = result.personalEntry {
                                    deletingEntry = entry
                                }
                            }
                        )
                    } else {
                        NumberSearchResultRow(
                            result: result,
                            onShowDetails: {
                                selectedExplanationResult = result
                            },
                            onEditPersonal: nil,
                            onDeletePersonal: nil
                        )
                    }
                }
            }
        }
    }

    var resultsMinHeight: CGFloat {
        if verticalSizeClass == .compact { return 220 }
        if dynamicTypeSize.isAccessibilitySize { return 360 }
        return 420
    }

    var emptyResultsDescription: String {
        if trimmedQuery.isEmpty {
            return "Enter digits or paste a formatted number to search the final protection feed, "
                + "including synced blocklists and personal entries."
        }
        return model.numberSearchMessage ?? "Try a different number or refresh your blocklists first."
    }

    var contentTopPadding: CGFloat {
        verticalSizeClass == .compact ? 12 : 18
    }

    var showsCenteredResultsPanel: Bool {
        model.numberSearchResults.isEmpty
    }

}
