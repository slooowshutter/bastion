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

    struct Review {
        let draft: BNHabitDraft?
        let project: String?
        private(set) var nameIssue: String?
        private(set) var noteIssue: String?
        private(set) var projectIssue: String?

        @MainActor init(_ words: Words, choice: Project?, choices: [Project], snapshot: BNHabitBook) {
            let selected = choice.flatMap { $0.isCurrent(in: choices) ? $0 : nil }
            project = selected?.label
            if var request = selected?.draft {
                request.name = words.name
                request.note = words.note
                if case .create(let checked) = HabitBook.request(.create(request), in: snapshot)?.action {
                    draft = checked
                    return
                }
            }
            draft = nil
            // Explain a refused request without normalizing away invalid raw input.
            func hasControl(_ text: String) -> Bool {
                text.unicodeScalars.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
            }
            let name = words.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if hasControl(words.name) {
                nameIssue = "Use one line for the name, without control characters."
            } else if name.isEmpty {
                nameIssue = "Give the habit a name."
            } else if name.unicodeScalars.count > Limits.nameMaxChars {
                nameIssue = "Shorten the name to \(Limits.nameMaxChars) characters or fewer."
            }
            if words.note.utf8.count > Limits.ideaTextMaxBytes {
                noteIssue = "Shorten your note to \(Limits.ideaTextMaxBytes) UTF-8 bytes or fewer, including spaces."
            } else if hasControl(words.note) {
                noteIssue = "Use one line for your note, without control characters."
            }
            if choices.isEmpty {
                projectIssue = "No project is available on this Mac."
            } else if choice == nil {
                projectIssue = "Choose a project."
            } else if selected == nil {
                projectIssue = "The project list changed. Choose the project again."
            } else if nameIssue == nil && noteIssue == nil {
                projectIssue = "Refresh Habits and check the project before trying again."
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
    @State private var editingReview = false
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

    var body: some View {
        let checked = Review(entry, choice: choice, choices: choices, snapshot: snapshot)
        VStack(alignment: .leading, spacing: 16) {
            Text("New habit").font(.title2.bold())
            HStack {
                ForEach(Step.allCases, id: \.self) { part in
                    let done = Step.allCases.prefix(while: { $0 != step }).contains(part)
                    Button(part.rawValue) {
                        editingReview = false
                        step = part
                    }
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
                        words(checked)
                    case .rules:
                        Text("What it does and when").font(.headline)
                        Text("Every Monday at 06:00 UTC, \(machine) saves a read-only report. If the Mac is asleep, it catches up with the most recent report when the engine starts again.")
                        Text("It keeps the latest \(Limits.habitHistory) reports. It never runs a prompt, reads files, makes changes or calls a paid service.")
                        if let issue = checked.projectIssue { Text(verbatim: issue).foregroundStyle(.secondary) }
                    case .review:
                        review(checked)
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
            controls(checked)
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

    private func words(_ checked: Review) -> some View {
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
            if let issue = checked.nameIssue {
                Text(verbatim: issue).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("habits.name.issue")
            }
            Menu {
                ForEach(choices) { project in
                    Button { choice = project } label: { Text(verbatim: project.label) }
                }
            } label: {
                Label(checked.project ?? "Choose a project", systemImage: "folder")
            }
            .accessibilityIdentifier("habits.project")
            if let issue = checked.projectIssue {
                Text(verbatim: issue).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("habits.project.issue")
            }
            Text("Your note").font(.headline)
            TextField("Optional reminder", text: $entry.note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Your note").accessibilityIdentifier("habits.note")
            Text("Only you read this note. It never goes to an agent.").font(.caption).foregroundStyle(.secondary)
            if let issue = checked.noteIssue {
                Text(verbatim: issue).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("habits.note.issue")
            }
        }
    }

    private func heading(_ title: String, id: String, edit: Step) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Edit") {
                editingReview = edit == .words
                step = edit
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit \(title)")
            .accessibilityHint(edit == .words ? "Change the name, project or note." : "Review the fixed report and schedule.")
            .accessibilityIdentifier("habits.review.edit." + id)
        }
    }

    @ViewBuilder private func review(_ checked: Review) -> some View {
        heading("Habit", id: "habit", edit: .words)
        if let draft = checked.draft, let project = checked.project {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: draft.name).font(.title3)
                Text(verbatim: "\(project) · \(machine)")
                    .accessibilityIdentifier("habits.review.destination")
                if !draft.note.isEmpty {
                    Text("Your note").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: draft.note)
                }
            }
            Divider()
            heading("Produces", id: "produces", edit: .rules)
            Label("Read-only activity report", systemImage: "doc.text")
            Divider()
            heading("Clock", id: "clock", edit: .rules)
            Label("Every Monday at 06:00 UTC", systemImage: "clock")
        } else {
            Text(verbatim: checked.projectIssue ?? checked.nameIssue ?? checked.noteIssue ?? "Check the habit again.")
        }
    }

    private func controls(_ checked: Review) -> some View {
        HStack {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("habits.cancel")
            Spacer()
            if let previous = step.previous {
                Button("Back") {
                    editingReview = false
                    step = previous
                }
                .accessibilityIdentifier("habits.back")
            }
            if let next = step.next {
                Button(editingReview ? "Review" : "Continue") {
                    step = editingReview ? .review : next
                    editingReview = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(step != .task && checked.draft == nil)
                .accessibilityIdentifier("habits.next")
            } else {
                Button("Create habit") {
                    guard step == .review, submitting == nil, let draft = checked.draft,
                          let live = Review(entry, choice: choice, choices: choices, snapshot: snapshot).draft,
                          live == draft, live.name.utf8.elementsEqual(draft.name.utf8),
                          live.note.utf8.elementsEqual(draft.note.utf8) else { return }
                    submitting = Task {
                        defer { submitting = nil }
                        await submit(draft)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(checked.draft == nil)
                .accessibilityIdentifier("habits.create")
            }
        }
    }
}
