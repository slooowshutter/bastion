import BastionKit
import SwiftUI

struct PhoneHabitSelection: Equatable {
    let source: PhoneMemorySource
    let link: PhoneMachineLink.ID
    let projects: [BNProject]

    @MainActor init?(_ model: PhoneModel, machines: [PhoneMachineRow], selectedID: String?) {
        guard let selectedID, machines.count(where: { $0.id == selectedID }) == 1,
              let row = machines.first(where: { $0.id.utf8.elementsEqual(selectedID.utf8) }),
              let source = PhoneMemorySource.live(model, recordID: selectedID),
              let live = PhoneMachineLink(selectedID, hosts: model.hosts, connection: source.target.connection,
                                          generation: source.generation), live.matches(row) else { return nil }
        self.source = source
        link = live.id
        projects = live.host.work.projects
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.link == rhs.link && lhs.source == rhs.source && sameProjects(lhs.projects, rhs.projects)
    }

    // Reordering is harmless, but even an identical duplicate makes a project ineligible.
    static func sameProjects(_ lhs: [BNProject], _ rhs: [BNProject]) -> Bool {
        struct Choice: Hashable {
            let id: Data
            let organization: Data
            let created: UInt64
            let kind: BNProjectKind
            let chief: Bool
            let name: Data
            let origin: Data
        }
        func counts(_ projects: [BNProject]) -> [Choice: Int] {
            projects.reduce(into: [:]) { counts, project in
                let choice = Choice(id: Data(project.projectID.utf8), organization: Data(project.organizationID.utf8),
                                    created: project.createdMs, kind: project.kind, chief: project.chief,
                                    name: Data(project.name.utf8), origin: Data(project.originURL.utf8))
                counts[choice, default: 0] += 1
            }
        }
        return lhs.count == rhs.count && counts(lhs) == counts(rhs)
    }
}

struct PhoneHabitSheet: View {
    let model: PhoneModel
    let machines: [PhoneMachineRow]
    let visible: @MainActor () -> Bool
    @State private var selectedID: String?
    @State private var opened: PhoneHabitSelection?
    @State private var book: HabitBook?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    init(model: PhoneModel, machines: [PhoneMachineRow], selectedID: String?,
         visible: @escaping @MainActor () -> Bool = { true }) {
        self.model = model
        self.machines = machines
        self.visible = visible
        _selectedID = State(initialValue: selectedID ?? (machines.count == 1 ? machines.first?.id : nil))
    }

    private var live: PhoneHabitSelection? {
        guard phase == .active, visible() else { return nil }
        return PhoneHabitSelection(model, machines: machines, selectedID: selectedID)
    }

    var body: some View {
        let selection = live
        let selected = machines.first { $0.id == selectedID }
        VStack(spacing: 0) {
            VStack(alignment: .leading) {
                HStack {
                    Text("Habits").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { close(); dismiss() }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .accessibilityIdentifier("habits.done")
                }
                if !machines.isEmpty && (machines.count > 1 || selected == nil) {
                    PhoneUsageSheet.machineMenu(selected, in: machines) { id in
                        guard id != selectedID else { return }
                        close()
                        selectedID = id
                    }
                    .accessibilityIdentifier("habits.machine")
                } else if let selected {
                    Label(selected.machine.name, systemImage: "desktopcomputer")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Selected Mac, \(selected.machine.name)")
                        .accessibilityIdentifier("habits.machine")
                }
            }
            .padding()
            Divider()
            if let selection, opened == selection, let book {
                HabitBoard(book: book, target: selection.source.target, machine: selection.source.name,
                           projects: selection.projects, current: { current(selection, book) })
                    .padding()
                    .id(ObjectIdentifier(book))
            } else if selection != nil {
                ProgressView("Opening Habits…").frame(maxHeight: .infinity)
            } else {
                Text(machines.isEmpty ? "Pair a Mac to use Habits." :
                     selected == nil ? "Choose a Mac to see its habits." :
                     "Habits are unavailable. Check the Mac’s connection.")
                    .padding()
                    .frame(maxHeight: .infinity)
                    .accessibilityIdentifier("habits.unavailable")
            }
        }
        .task(id: selection) {
            guard !Task.isCancelled, live == selection else { return }
            close()
            guard let selection else { return }
            let fresh = HabitBook()
            opened = selection
            book = fresh
            await fresh.load(selection.source.target, current: { current(selection, fresh) })
        }
        .onDisappear { close() }
    }

    // A delayed action from a prior visit cannot follow the owner back to the same Mac.
    private func current(_ selection: PhoneHabitSelection, _ visit: HabitBook) -> HabitBook.Target? {
        guard book === visit, opened == selection, let live, live == selection else { return nil }
        return live.source.target
    }

    private func close() {
        book?.close()
        book = nil
        opened = nil
    }
}
