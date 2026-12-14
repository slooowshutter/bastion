import BastionKit
import SwiftUI

/// A reconnect may reuse the Connection object. Bind this page to the phone's
/// ready generation as well as the pin, connection and epoch checked by Kit.
struct PhoneMemorySource: Equatable {
    let target: OwnerMemoryBook.Target
    let generation: Int
    let name: String

    @MainActor static func live(_ model: PhoneModel, recordID: String) -> Self? {
        guard !recordID.isEmpty, model.hosts.count(where: { $0.id == recordID }) == 1,
              let source = PhoneDrawerGroups.live(model).first(where: { $0.recordID.utf8.elementsEqual(recordID.utf8) }),
              source.current, let pin = source.hostID, BastionID.isValid(pin),
              model.hosts.count(where: { $0.record.firstHostID == pin }) == 1,
              let epoch = source.epoch, let generation = model.modelListsConnection[recordID], generation > 0,
              let connection = model.connection(ofRecord: recordID), source.connectionID == ObjectIdentifier(connection)
        else { return nil }
        return Self(target: .init(recordID: recordID, connection: connection, expectedHostID: pin, epoch: epoch),
                    generation: generation, name: source.machine)
    }

    @MainActor func show(_ book: OwnerMemoryBook, on model: PhoneModel) {
        book.show { [weak model] in
            guard let model, Self.live(model, recordID: target.recordID) == self else { return nil }
            return target
        }
    }
}

struct PhoneMemorySheet: View {
    let model: PhoneModel
    let machines: [PhoneMachineRow]
    @State private var selectedID: String?
    @State private var opened: PhoneMemorySource?
    @State private var book = OwnerMemoryBook()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    init(model: PhoneModel, machines: [PhoneMachineRow], selectedID: String?) {
        self.model = model
        self.machines = machines
        _selectedID = State(initialValue: selectedID ?? (machines.count == 1 ? machines.first?.id : nil))
    }

    var body: some View {
        let selected = machines.first { $0.id == selectedID }
        let current = phase == .active && selected?.link == .connected
            ? selected.flatMap { PhoneMemorySource.live(model, recordID: $0.id) } : nil
        VStack(spacing: 0) {
            if let current, opened == current, book.target == current.target {
                PhoneMemoryLibrary(book: book, name: current.name, machine: machine)
                    .id(ObjectIdentifier(book))
            } else {
                NavigationStack {
                    List {
                        machine
                        if let current, opened != current {
                            ProgressView("Opening Memory…")
                        } else {
                            Text(machines.isEmpty ? "Pair a Mac to use Memory." :
                                selected == nil ? "Choose a Mac to see its saved notes." :
                                "Memory is unavailable. Check the Mac’s connection.")
                                .accessibilityIdentifier("memory.unavailable")
                        }
                    }
                    .navigationTitle("Memory")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    }
                }
            }
        }
        .onChange(of: current, initial: true) { _, source in
            close()
            guard let source else { return }
            opened = source
            source.show(book, on: model)
        }
        .onDisappear { book.close() }
    }

    @ViewBuilder private var machine: some View {
        if !machines.isEmpty && (machines.count > 1 || machines.first?.id != selectedID) {
            PhoneUsageSheet.machineMenu(machines.first { $0.id == selectedID }, in: machines) { id in
                guard id != selectedID else { return }
                close()
                selectedID = id
            }
            .accessibilityIdentifier("memory.machine")
        } else if let selected = machines.first {
            Label(selected.machine.name, systemImage: "desktopcomputer")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Selected Mac, \(selected.machine.name)")
                .accessibilityIdentifier("memory.machine")
        }
    }

    private func close() {
        book.close()
        opened = nil
        // A prompt, a back gesture or a delayed action must keep its old,
        // closed book. No presentation state follows a Mac switch.
        book = OwnerMemoryBook()
    }
}
