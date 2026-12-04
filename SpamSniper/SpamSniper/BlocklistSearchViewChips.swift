//
//  BlocklistSearchViewChips.swift
//  SpamSniper
//

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Components
struct PersonalBlocklistExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.plainText]
    }
    
    let data: Data
    
    init(data: Data) {
        self.data = data
    }
    
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Chips

struct MatchChip: View {
    let label: String
    let tint: Color
    
    var body: some View {
        Text(label)
            .font(.caption.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.13), in: Capsule())
            .fixedSize()
    }
}

struct InfoChip: View {
    let label: String
    let tint: Color
    
    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

struct NeutralInfoChip: View {
    let label: String
    
    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
    }
}

struct ActionChip: View {
    let action: EffectiveNumberAction

    var body: some View {
        Text(action.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(action == .block ? .red : .orange)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background((action == .block ? Color.red : Color.orange).opacity(0.12), in: Capsule())
            .fixedSize()
    }
}
