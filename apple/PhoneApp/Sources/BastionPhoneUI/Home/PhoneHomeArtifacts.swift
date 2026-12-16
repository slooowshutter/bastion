import BastionKit
import SwiftUI

/// The Dashboard's machine picker never follows the active chat or the Usage selection.
struct PhoneHomeArtifacts: View {
    let model: PhoneModel
    let machines: [PhoneMachineRow]
    let store: PhoneMachineHealth?
    let visible: @MainActor () -> Bool

    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var presented: PhoneMachineArtifacts?
    @State private var pickerID = UUID()

    // A name collision is ambiguous even if the other Mac is currently offline.
    var choices: [PhoneMachineDetails.Selection] {
        guard model.presence.active, let store else { return [] }
        func label(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return machines.compactMap { row in
            let name = row.machine.name
            guard row.link == .connected, OrganizationAccounts.display(name) == name,
                  machines.count(where: { $0.id == row.id }) == 1,
                  machines.count(where: { label($0.machine.name) == label(name) }) == 1,
                  model.hosts.count(where: { label($0.record.name) == label(name) }) == 1,
                  let choice = PhoneMachineDetails.Selection(row, store: store),
                  let live = PhoneMachineArtifacts.link(choice, model: model),
                  live.id.source.generation > 0, BastionID.isValid(live.id.source.hostID),
                  live.host.record.name.utf8.elementsEqual(name.utf8),
                  PairingAddress.text(of: live.host.record.endpoint).utf8.elementsEqual(row.address.utf8)
            else { return nil }
            return choice
        }
    }

    private var active: Bool { phase == .active && visible() && model.presence.active }

    private func current(_ visit: PhoneMachineArtifacts) -> Bool {
        active && presented?.id == visit.id && visit.model === model && visit.current && choices.contains(visit.selection)
    }

    var body: some View {
        let options = active ? choices : []
        VStack(spacing: 0) {
            if let visit = presented {
                PhoneMachineArtifactsSheet(visit: visit, presented: $presented) { current(visit) }
                    .id(visit.id)
            } else {
                picker(options, id: pickerID)
            }
        }
        .privacySensitive()
        .onChange(of: options) {
            pickerID = UUID()
            if let presented, !current(presented) { self.presented = nil }
        }
        .onChange(of: active) { if !active { close() } }
        .onDisappear { close() }
    }

    private func close() {
        pickerID = UUID()
        presented = nil
    }

    private func picker(_ options: [PhoneMachineDetails.Selection], id: UUID) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Artifacts").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") {
                    guard id == pickerID, presented == nil else { return }
                    close()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityIdentifier("home.artifacts.done")
            }
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    if options.isEmpty {
                        Text("Connect a Mac to browse its artifacts.")
                            .accessibilityIdentifier("home.artifacts.unavailable")
                    } else {
                        Text("Choose a Mac to browse its saved pages and archived workspaces.")
                            .foregroundStyle(.secondary)
                        ForEach(options, id: \.link.source.recordID) { choice in
                            Button {
                                guard active, id == pickerID, presented == nil, choices.contains(choice),
                                      let visit = PhoneMachineArtifacts(choice, model: model) else { return }
                                pickerID = UUID()
                                presented = visit
                            } label: {
                                HStack {
                                    Label(choice.machine.name, systemImage: "desktopcomputer")
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    Image(systemName: "chevron.right").accessibilityHidden(true)
                                }
                                .frame(minHeight: PhoneTheme.Metric.tap)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(verbatim: "Artifacts on " + choice.machine.name))
                            .accessibilityIdentifier("home.artifacts.machine." + choice.link.source.recordID)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
    }
}
