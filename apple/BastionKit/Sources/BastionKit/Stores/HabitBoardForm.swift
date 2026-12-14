import SwiftUI

struct HabitBoardForm: View {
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

    let id: String
    let machine: String
    let projects: [BNProject]
    let snapshot: BNHabitBook
    let book: HabitBook
    let submit: @MainActor (BNHabitDraft) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .task
    @State private var name = ""
    @State private var note = ""
    @State private var choice: BNHabitDraft?
    @State private var submitting: Task<Void, Never>?

    private var choices: [BNHabitDraft] {
        HabitRows(snapshot, projects: projects).choices.map { project in
            var draft = BNHabitDraft()
            draft.habitID = id
            draft.projectID = project.projectID
            draft.projectCreatedMs = project.createdMs
            draft.projectName = project.name
            return draft
        }
    }

    private var verified: BNHabitDraft? {
        guard var draft = choice, choices.contains(where: {
            $0.projectID == draft.projectID && $0.projectCreatedMs == draft.projectCreatedMs
                && $0.projectName.utf8.elementsEqual(draft.projectName.utf8)
        }) else { return nil }
        draft.name = name
        draft.note = note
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
                        Label("Weekly activity", systemImage: "chart.bar").font(.title3)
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

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Name").font(.headline)
            TextField("Weekly activity", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Name").accessibilityIdentifier("habits.name")
            Menu {
                ForEach(choices, id: \.projectID) { draft in
                    Button { choice = draft } label: { Text(verbatim: draft.projectName) }
                }
            } label: {
                Label(choice?.projectName ?? "Choose a project", systemImage: "folder")
            }
            .accessibilityIdentifier("habits.project")
            Text("Your note").font(.headline)
            TextField("Optional reminder", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Your note").accessibilityIdentifier("habits.note")
            Text("Only you read this note. It never goes to an agent.").font(.caption).foregroundStyle(.secondary)
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Give the habit a name.").foregroundStyle(.secondary)
            } else if verified == nil {
                Text("Choose a current project and use a single line for each field. Names allow \(Limits.nameMaxChars) characters and notes allow \(Limits.ideaTextMaxBytes) bytes.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var review: some View {
        if let draft = verified {
            Text("Ready to start").font(.headline)
            Text(verbatim: draft.name).font(.title3)
            Text(verbatim: "\(draft.projectName) · \(machine)")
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
