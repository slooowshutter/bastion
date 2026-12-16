import SwiftUI

struct HabitBoardForm: View {
    struct Words {
        static let weekly = "Weekly activity"
        var name = "" { didSet { edited = true } }
        var note = "" { didSet { edited = true } }
        private var edited = false

        mutating func useWeekly() {
            // An empty field can be an explicit edit when returning from Words.
            if !edited { name = Self.weekly }
        }
    }

    struct Project: Identifiable {
        let draft: BNHabitDraft
        let label: String
        var id: String { draft.projectID }

        func isCurrent(in projects: [Project]) -> Bool {
            projects.contains {
                $0.id == id && $0.draft.habitID == draft.habitID && $0.draft.projectCreatedMs == draft.projectCreatedMs
                    && $0.draft.projectName.utf8.elementsEqual(draft.projectName.utf8) && $0.label == label
            }
        }

        static func choices(for id: String, in snapshot: BNHabitBook, projects: [BNProject]) -> [Project] {
            let available = HabitRows(snapshot, projects: projects).choices
            let names = available.map { project in
                let name = project.name
                guard !name.contains("/"), !name.contains("\\"), !ToolCallText.sensitive(name),
                      !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
                      !name.contains(/[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}/) else { return "Project" }
                return name
            }
            var labels = names
            var taken = Set(names.map { $0.lowercased() })
            for group in Dictionary(grouping: names.indices, by: { names[$0].lowercased() }).values where group.count > 1 {
                // Stable across host reordering, including when a numbered name already exists.
                var number = 0
                for index in group.sorted(by: { available[$0].projectID < available[$1].projectID }) {
                    repeat {
                        number += 1
                        labels[index] = "\(names[index]) (\(number))"
                    } while !taken.insert(labels[index].lowercased()).inserted
                }
            }
            return zip(available, labels).map { project, label in
                var draft = BNHabitDraft()
                draft.habitID = id
                draft.projectID = project.projectID
                draft.projectCreatedMs = project.createdMs
                draft.projectName = project.name
                return Project(draft: draft, label: label)
            }
        }
    }

    private enum Step: String, CaseIterable {
        case task = "Task", words = "Words", rules = "Rules", review = "Review"

        var next: Step? {
            switch self {
            case .task: .words
            case .words: .rules
            case .rules: .review
            case .review: nil
            }
        }

        var previous: Step? {
            switch self {
            case .task: nil
            case .words: .task
            case .rules: .words
            case .review: .rules
            }
        }
    }

    let machine: String
    let choices: [Project]
    let snapshot: BNHabitBook
    let book: HabitBook
    let submit: @MainActor (BNHabitDraft) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .task
    @State private var entry = Words()
    @State private var choice: Project?
    @State private var focusStarter = false
    @FocusState private var editingName: Bool
    @State private var submitting: Task<Void, Never>?

    init(
        id: String, machine: String, projects: [BNProject], snapshot: BNHabitBook, book: HabitBook,
        submit: @escaping @MainActor (BNHabitDraft) async -> Void
    ) {
        self.machine = machine
        self.choices = Project.choices(for: id, in: snapshot, projects: projects)
        self.snapshot = snapshot
        self.book = book
        self.submit = submit
    }

    private var selected: Project? {
        guard let choice, choice.isCurrent(in: choices) else { return nil }
        return choice
    }

    private var verified: BNHabitDraft? {
        guard var draft = selected?.draft else { return nil }
        draft.name = entry.name
        draft.note = entry.note
        guard case .create(let validated) = HabitBook.request(.create(draft), in: snapshot)?.action else { return nil }
        return validated
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New habit").font(.title2.bold())
            HStack {
                ForEach(Step.allCases, id: \.self) { part in
                    let done = Step.allCases.prefix(while: { $0 != step }).contains(part)
                    Button(part.rawValue) { step = part }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .fontWeight(part == step ? .bold : .regular)
                        .foregroundStyle(part == step ? Color.primary : Color.secondary)
                        .disabled(!done)
                        .frame(maxWidth: .infinity)
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case .task:
                        Text("What should it do every week?").font(.headline)
                        Button(action: startWeekly) {
                            Label(Words.weekly, systemImage: "chart.bar").font(.title3)
                        }
                        .buttonStyle(.bordered)
                        .onKeyPress(.return) {
                            startWeekly()
                            return .handled
                        }
                        .accessibilityHint("Opens the name and project fields for a read-only report.")
                        .accessibilityIdentifier("habits.weekly")
                        Text("Count workspaces, active chats, turns and tool calls, including failures. Each report covers the previous seven days.")
                        Text("The report uses only the activity saved on \(machine).").foregroundStyle(.secondary)
                    case .words:
                        words
                    case .rules:
                        Text("What it does and when").font(.headline)
                        Text("Every Monday at 06:00 UTC, \(machine) saves a read-only report. If the Mac is asleep, it catches up with the most recent report when the engine starts again.")
                        Text("It keeps the latest \(Limits.habitHistory) reports. It never runs a prompt, reads files, makes changes or calls a paid service.")
                    case .review:
                        review
                    }
                    if let message = book.message {
                        Text(verbatim: message).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .id(step)
            Divider()
            controls
        }
        .padding()
        #if os(macOS)
        .frame(width: 520, height: 440)
        #endif
        .disabled(submitting != nil)
        .interactiveDismissDisabled(submitting != nil)
        .onAppear { if choice == nil && choices.count == 1 { choice = choices.first } }
        .onDisappear { submitting?.cancel() }
    }

    private func startWeekly() {
        entry.useWeekly()
        focusStarter = true
        step = .words
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Name").font(.headline)
            TextField(Words.weekly, text: $entry.name)
                .focused($editingName)
                .onAppear {
                    if focusStarter {
                        focusStarter = false
                        editingName = true
                    }
                }
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Name").accessibilityIdentifier("habits.name")
            Menu {
                ForEach(choices) { project in
                    Button { choice = project } label: { Text(verbatim: project.label) }
                }
            } label: {
                Label(selected?.label ?? "Choose a project", systemImage: "folder")
            }
            .accessibilityIdentifier("habits.project")
            Text("Your note").font(.headline)
            TextField("Optional reminder", text: $entry.note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Your note").accessibilityIdentifier("habits.note")
            Text("Only you read this note. It never goes to an agent.").font(.caption).foregroundStyle(.secondary)
            if entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Give the habit a name.").foregroundStyle(.secondary)
            } else if verified == nil {
                Text("Choose a current project and use a single line for each field. Names allow \(Limits.nameMaxChars) characters and notes allow \(Limits.ideaTextMaxBytes) bytes.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var review: some View {
        if let draft = verified, let selected {
            Text("Ready to start").font(.headline)
            Text(verbatim: draft.name).font(.title3)
            Text(verbatim: "\(selected.label) · \(machine)")
            if !draft.note.isEmpty { Text(verbatim: draft.note).foregroundStyle(.secondary) }
            Label("Read-only activity report", systemImage: "doc.text")
            Label("Every Monday at 06:00 UTC", systemImage: "clock")
        } else {
            Text("Go back and select the project again. The project list changed.")
        }
    }

    private var controls: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("habits.cancel")
            Spacer()
            if let previous = step.previous {
                Button("Back") { step = previous }
                    .accessibilityIdentifier("habits.back")
            }
            if let next = step.next {
                Button("Continue") { step = next }
                    .keyboardShortcut(.defaultAction)
                    .disabled(step != .task && verified == nil)
                    .accessibilityIdentifier("habits.next")
            } else {
                Button("Create habit") {
                    guard submitting == nil, let draft = verified else { return }
                    submitting = Task {
                        defer { submitting = nil }
                        await submit(draft)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(verified == nil)
                .accessibilityIdentifier("habits.create")
            }
        }
    }
}
