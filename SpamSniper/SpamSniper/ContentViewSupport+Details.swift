//
//  ContentViewSupport+Details.swift
//  SpamSniper
//

import SwiftUI

extension ContentView {
    var staleSyncCard: some View {
        Group {
            if let staleWarningTitle, let staleWarningDetail {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "clock.badge.exclamationmark.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(theme.warning)
                        .frame(width: 42, height: 42)
                        .background(theme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(staleWarningTitle)
                            .font(.headline.weight(.bold))
                        Text(staleWarningDetail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(cornerRadius: 26)
            }
        }
    }
    
    var statsRow: some View {
        VStack(spacing: 12) {
            numberSummaryCard
            
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    compactStatusCard(
                        title: "Extension",
                        value: statusShortValue,
                        detail: "iOS status",
                        symbol: "antenna.radiowaves.left.and.right",
                        tint: model.extensionStatus == .enabled ? theme.success : theme.warning
                    )
                    compactStatusCard(
                        title: "Trust",
                        value: model.blocklistSignatureStatus,
                        detail: "Signature",
                        symbol: "checkmark.seal.fill",
                        tint: signatureStatusColor
                    )
                }
                
                VStack(spacing: 12) {
                    compactStatusCard(
                        title: "Extension",
                        value: statusShortValue,
                        detail: "iOS status",
                        symbol: "antenna.radiowaves.left.and.right",
                        tint: model.extensionStatus == .enabled ? theme.success : theme.warning
                    )
                    compactStatusCard(
                        title: "Trust",
                        value: model.blocklistSignatureStatus,
                        detail: "Signature",
                        symbol: "checkmark.seal.fill",
                        tint: signatureStatusColor
                    )
                }
            }
        }
    }
    
    var numberSummaryCard: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "number.circle.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.tint)
                .frame(width: 44, height: 44)
                .background(theme.tint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Circle())
            
            VStack(alignment: .leading, spacing: 4) {
                Text("NUMBERS")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(.secondary)
                Text("In protection feed")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            
            Spacer(minLength: 12)
            
            Text("\(model.blockedNumberCount)")
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(cornerRadius: 26)
    }
    
    var detailsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Blocklist Intelligence", subtitle: "Selected sources, verification, and how SpamSniper keeps blocking safe.")
            
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "rectangle.stack.badge.person.crop.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(theme.success)
                        .frame(width: 44, height: 44)
                        .background(theme.success.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.selectedBlocklistTitle)
                            .font(.headline.weight(.bold))
                        if !model.selectedBlocklistCountry.isEmpty {
                            Text(model.selectedBlocklistCountry)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.tint)
                        }
                        Text(model.selectedBlocklistDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .panelStyle()
            
            detailPanel {
                VStack(alignment: .leading, spacing: 14) {
                    sourceSummary
                    Divider().opacity(0.45)
                    signatureSummary
                }
            }
        }
        .cardStyle()
    }
    
    var syncResultCard: some View {
        Group {
            if let status = model.lastManualSyncStatus {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: syncResultSymbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(syncResultTint)
                        .frame(width: 42, height: 42)
                        .background(syncResultBackground, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(status.title)
                            .font(.headline.weight(.bold))
                        Text(status.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Updated \(SpamBlockerModel.syncFormatter.localizedString(for: status.recordedAt, relativeTo: Date())).")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(cornerRadius: 26)
            }
        }
    }
    
    func errorCard(message: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.warning)
                .frame(width: 42, height: 42)
                .background(theme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text("Needs attention")
                    .font(.headline.weight(.bold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(cornerRadius: 26)
    }
    
    var aboutEntryCard: some View {
        NavigationLink {
            AboutView()
        } label: {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.tint)
                    .frame(width: 46, height: 46)
                    .background(theme.tintSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("About SpamSniper")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("App details, license, and third-party license information.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelStyle(cornerRadius: 24)
        }
        .buttonStyle(.plain)
    }
    
    var actionRowDivider: some View {
        Divider()
            .overlay(.white.opacity(colorScheme == .dark ? 0.06 : 0.14))
            .padding(.leading, 46)
    }
    
    func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.title3.weight(.black))
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    func heroMetric(symbol: String, title: String? = nil, value: String, expands: Bool = true) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.tint)
                .frame(width: 28, height: 28)
                .background(.white.opacity(colorScheme == .dark ? 0.12 : 0.58), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title.uppercased())
                        .font(.caption2.weight(.black))
                        .foregroundStyle(theme.heroSecondaryForeground)
                }
                Text(value)
                    .font(title == nil ? .title3.weight(.black) : .caption.weight(.bold))
                    .foregroundStyle(theme.heroForeground)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
        .background(.white.opacity(colorScheme == .dark ? 0.08 : 0.46), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    
    func actionTileContent(symbol: String, title: String, detail: String, tint: Color, accessory: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            
            Spacer(minLength: 8)
            
            Image(systemName: accessory)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    
    func compactStatusCard(title: String, value: String, detail: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Circle())
                Spacer()
                Text(title.uppercased())
                    .font(.caption2.weight(.black))
                    .foregroundStyle(.secondary)
            }
            
            Text(value)
                .font(.system(size: 24, weight: .black, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .panelStyle(cornerRadius: 22)
    }
    
    func statusPill(title: String, tint: Color? = nil) -> some View {
        Text(title)
            .font(.caption.weight(.black))
            .foregroundStyle(tint ?? theme.heroForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((tint ?? theme.tint).opacity(colorScheme == .dark ? 0.20 : 0.14), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.20 : 0.42), lineWidth: 1)
            }
    }
}
