import SwiftUI

extension PhoneKeyPriorities.Group {
    var priorityHelp: String {
        switch use {
        case .provider where name == "ElevenLabs":
            "Keys are listed in priority order. For previews and speech, Bastion may try the key that listed the voice first."
        case .provider:
            "Keys are listed in priority order."
        case .legacySpeech:
            "Available only if legacy speech is enabled and no Microsoft Azure provider is configured."
        case .stored:
            "Storage only. Bastion doesn’t select keys from this custom list automatically."
        case .inactive:
            "Inactive backups are kept in the Vault and won’t be used."
        }
    }
}

struct PhoneKeyPrioritiesSheet: View {
    let reader: PhoneKeyPrioritiesRead
    let model: PhoneModel
    let visible: @MainActor () -> Bool

    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    private var current: Bool {
        phase == .active && visible() && reader.state != .closed && reader.target.connection(on: model) != nil
    }

    var body: some View {
        NavigationStack {
            List {
                if current {
                    Section {
                        Text(verbatim: reader.target.name).font(.headline)
                        Text("Manage key names and order in Settings → Vault on this Mac.")
                        Text("For supported services, Bastion tries the next key only if the provider explicitly refuses one before work starts.")
                    }
                    .font(.subheadline)
                    switch reader.state {
                    case .fresh, .reading:
                        ProgressView("Reading priorities…")
                    case .failed:
                        Text("Couldn’t verify this Mac’s priorities. Refresh to try again.")
                    case .older:
                        Text("Update Bastion on this Mac to see key priorities.")
                    case .ready:
                        if let report = reader.report { PhoneKeyPrioritiesRows(report: report) }
                    case .closed:
                        EmptyView()
                    }
                }
            }
            .privacySensitive()
            .textSelection(.disabled)
            .navigationTitle("API key priorities")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Refresh") { reader.refresh(on: model, visible: { current }) }
                        .disabled(!current || (reader.state != .ready && reader.state != .failed))
                        .accessibilityIdentifier("keyPriorities.refresh")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        reader.close()
                        dismiss()
                    }
                }
            }
        }
        .onChange(of: current, initial: true) { _, active in
            if active {
                reader.open(on: model, visible: { current })
            } else {
                reader.close()
                dismiss()
            }
        }
        .onDisappear { reader.close() }
    }
}

struct PhoneKeyPrioritiesRows: View {
    let report: PhoneKeyPriorities

    var body: some View {
        if report.groups.isEmpty {
            Text("No key lists on this Mac.")
        }
        ForEach(Array(report.groups.enumerated()), id: \.offset) { index, group in
            Section {
                ForEach(Array(group.keys.enumerated()), id: \.offset) { rank, key in
                    let role = detail(group.use, rank: rank, original: key.original)
                    VStack(alignment: .leading) {
                        Text(verbatim: key.name)
                        Text(verbatim: role)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .privacySensitive()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(key.name), \(role)"))
                    .accessibilityIdentifier("keyPriorities.group.\(index).row.\(rank)")
                }
            } header: {
                Text(verbatim: report.heading(for: group, at: index)).textCase(nil).privacySensitive()
            } footer: {
                Text(verbatim: group.priorityHelp)
            }
        }
    }

    private func detail(_ use: PhoneKeyPriorities.Use, rank: Int, original: Bool) -> String {
        if use == .inactive { return "Inactive backup" }
        let position: String
        if use == .stored || use == .legacySpeech {
            position = "Saved order \(rank + 1)"
        } else {
            position = rank == 0 ? "First choice" : "Priority \(rank + 1)"
        }
        return position + (original ? " · Original" : "")
    }
}
