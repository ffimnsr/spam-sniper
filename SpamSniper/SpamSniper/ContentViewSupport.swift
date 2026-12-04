import SwiftUI

extension ContentView {
    var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: theme.heroBackground, startPoint: .topLeading, endPoint: .bottomTrailing)
            
            Circle()
                .fill(theme.ambientGlow.first ?? .clear)
                .frame(width: 180, height: 180)
                .blur(radius: 18)
                .offset(x: 62, y: -70)
            
            Circle()
                .fill(theme.ambientGlow.dropFirst().first ?? .clear)
                .frame(width: 150, height: 150)
                .blur(radius: 22)
                .offset(x: -190, y: 140)
            
            VStack(alignment: .leading, spacing: 22) {
                if model.extensionStatus == .unavailableOnSimulator {
                    heroStatusCopy
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .top, spacing: 18) {
                        heroStatusCopy
                        
                        Spacer(minLength: 8)
                        protectionOrb
                    }
                }
                
                heroMetric(symbol: "clock.arrow.circlepath", title: "Synced", value: model.lastSyncDescription)
            }
            .padding(24)
        }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.18 : 0.44), lineWidth: 1)
        }
        .shadow(color: theme.tint.opacity(colorScheme == .dark ? 0.18 : 0.14), radius: 30, x: 0, y: 18)
        .accessibilityElement(children: .combine)
    }
    
    var protectionOrb: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 82, height: 82)
                .overlay {
                    Circle()
                        .strokeBorder(.white.opacity(0.32), lineWidth: 1)
                }
            Image(systemName: model.isBlockingEnabled ? "shield.checkered" : "shield.slash")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(model.isBlockingEnabled ? theme.success : theme.warning)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 10)
    }
    
    var heroStatusCopy: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusPill(
                title: model.isBlockingEnabled ? "Live Protection" : "Protection Paused",
                tint: model.isBlockingEnabled ? theme.success : theme.warning
            )
            Text(statusTitle)
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(theme.heroForeground)
                .lineLimit(2)
                .minimumScaleFactor(0.78)
            Text(model.extensionStatus.message)
                .font(.callout)
                .foregroundStyle(theme.heroSecondaryForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    var quickActionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Command Center", subtitle: "Fast access to protection, sources, and search.")
            
            VStack(spacing: 0) {
                syncNowTile
                actionRowDivider
                callBlockingSettingsTile
                actionRowDivider
                contactsTile
                actionRowDivider
                repositorySettingsTile
                actionRowDivider
                blocklistSelectionTile
                actionRowDivider
                searchNumbersTile
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(theme.secondarySurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.12 : 0.24), lineWidth: 1)
            }
        }
        .cardStyle(cornerRadius: 28)
    }
    
    var syncNowTile: some View {
        Button {
            Task {
                await model.syncNow()
            }
        } label: {
            actionTileContent(
                symbol: model.isManualSyncInProgress ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.clockwise.circle.fill",
                title: model.isManualSyncInProgress ? "Syncing…" : "Sync Now",
                detail: syncNowDetail,
                tint: theme.tint,
                accessory: model.isManualSyncInProgress ? "ellipsis" : "arrow.clockwise"
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isManualSyncInProgress)
    }
    
    var callBlockingSettingsTile: some View {
        Button {
            Task {
                await model.openSettings()
            }
        } label: {
            actionTileContent(
                symbol: "phone.connection.fill",
                title: callBlockingSettingsTitle,
                detail: "Finish the system Call Blocking handoff in Settings.",
                tint: theme.warning,
                accessory: "arrow.up.right"
            )
        }
        .buttonStyle(.plain)
    }
    
    var contactsTile: some View {
        Button(action: handleContactsAction) {
            actionTileContent(
                symbol: contactsActionSymbol,
                title: contactsActionTitle,
                detail: model.contactsStatusDescription,
                tint: theme.tint,
                accessory: contactsActionAccessory
            )
        }
        .buttonStyle(.plain)
        .modifier(ContactAccessPickerModifier(isPresented: $isContactAccessPickerPresented) {
            Task { @MainActor in
                await model.refresh()
            }
        })
    }
    
    var repositorySettingsTile: some View {
        NavigationLink {
            SettingsView(model: model)
        } label: {
            actionTileContent(
                symbol: "gearshape.2.fill",
                title: "Settings",
                detail: "Repositories, protection mode, trust, and diagnostics.",
                tint: theme.tint,
                accessory: "chevron.right"
            )
        }
        .buttonStyle(.plain)
    }
    
    var blocklistSelectionTile: some View {
        NavigationLink {
            BlocklistSelectionView(model: model)
        } label: {
            actionTileContent(
                symbol: "checklist.checked",
                title: "Blocklists",
                detail: model.selectedBlocklistTitle,
                tint: theme.success,
                accessory: "chevron.right"
            )
        }
        .buttonStyle(.plain)
    }
    
    var searchNumbersTile: some View {
        NavigationLink {
            BlocklistSearchView(model: model)
        } label: {
            actionTileContent(
                symbol: "magnifyingglass.circle.fill",
                title: "Search",
                detail: "Look up numbers in the final protection feed.",
                tint: theme.tint,
                accessory: "chevron.right"
            )
        }
        .buttonStyle(.plain)
    }
    
    var stickyProtectionBar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: model.isBlockingEnabled ? "shield.fill" : "shield.slash.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(model.isBlockingEnabled ? theme.success : theme.warning)
                        .frame(width: 34, height: 34)
                        .background(theme.tintSoft, in: Circle())
                    
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.isBlockingEnabled ? "Protection is active" : "Protection is paused")
                            .font(.subheadline.weight(.bold))
                        Text(stickyStatusDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    
                    Spacer(minLength: 8)
                    
                    if model.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                
                Button {
                    Task {
                        await model.setBlockingEnabled(!model.isBlockingEnabled)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text(protectionButtonTitle)
                            .font(.headline.weight(.bold))
                        Spacer()
                        Image(systemName: model.isBlockingEnabled ? "pause.fill" : "power")
                            .font(.subheadline.weight(.black))
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.92), in: Circle())
                            .foregroundStyle(buttonAccentColor)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                    .background(
                        LinearGradient(colors: buttonGradientColors, startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.72 : 1)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(.white.opacity(0.16))
                    .frame(height: 1)
            }
        }
    }

}
