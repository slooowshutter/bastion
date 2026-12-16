import SwiftUI

/// The parent owns the selected Mac and closes the book when that selection ends.
@MainActor
public struct HabitBoard: View {
    private let book: HabitBook
    private let target: HabitBook.Target
    private let machine: String
    private let projects: [BNProject]
    private let compact: Bool
    private let current: @MainActor () -> HabitBook.Target?

    private struct Creation: Identifiable {
        let id = BastionID.make()
        let revision: String
    }

    private struct Removal: Identifiable {
        let row: HabitRow
        let revision: String
        var id: String { row.id }
    }

    @State private var selected: String?
    @State private var creation: Creation?
    @State private var activity: HabitBoardActivityVisit?
    @State private var removal: Removal?
    @State private var operation: Task<Void, Never>?
    @FocusState private var listFocused: Bool

    public init(book: HabitBook, target: HabitBook.Target, machine: String, projects: [BNProject], compact: Bool = true,
                current: @escaping @MainActor () -> HabitBook.Target?) {
        self.book = book
        self.target = target
        self.machine = machine
        self.projects = projects
        self.compact = compact
        self.current = current
    }

    private var busy: Bool { book.loading || book.saving || operation != nil || activity != nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = book.message {
                Text(verbatim: message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot = book.snapshot {
                let rows = HabitRows(snapshot, projects: projects)
                header(rows, snapshot)
                Divider()
                if rows.sorted.isEmpty {
                    ContentUnavailableView("No habits yet", systemImage: "repeat",
                        description: Text(rows.choices.isEmpty
                            ? "Open a project on this Mac to schedule a report."
                            : "Add a weekly activity report for a project on this Mac."))
                } else {
                    contents(rows, snapshot)
                        .disabled(busy)
                }
            } else if busy {
                ProgressView("Reading habits…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                refresh
            }
        }
        .sheet(item: $activity, onDismiss: { if activity == nil { book.hideActivity() } }) { visit in
            HabitBoardActivity(book: book, visit: visit, projects: projects) {
                guard activity?.id == visit.id else { return }
                activity = nil
                book.hideActivity()
            } choose: { id, token in
                guard visit.accepts(id, visit: activity?.id, current: current(), book: book, chart: token) else { return }
                selected = id
                activity = nil
                book.hideActivity()
            }
            .task(id: visit.id) {
                guard activity?.id == visit.id, book.snapshot == visit.snapshot, current() == visit.target else { return }
                await book.readActivity(revision: visit.snapshot.revision, on: visit.target, current: current)
            }
        }
        .sheet(item: $creation) { form in
            if let snapshot = book.snapshot, snapshot.revision == form.revision {
                HabitBoardForm(id: form.id, machine: machine, projects: projects, snapshot: snapshot, book: book) { draft in
                    guard current() == target, book.snapshot?.revision == form.revision,
                          creation?.id == form.id else { return }
                    if await book.change(.create(draft), revision: form.revision, on: target, current: current),
                       current() == target, creation?.id == form.id {
                        selected = draft.habitID
                        creation = nil
                    }
                }
            } else {
                VStack {
                    Text("Habits changed. Refresh before creating a report.")
                    Button("Close") { creation = nil }
                }.padding()
            }
        }
        .alert("Remove habit?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { item in
            Button("Remove", role: .destructive) { act(.remove(item.id), revision: item.revision) }
                .accessibilityIdentifier("habits.confirmRemove")
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("This removes “\(item.row.name)” and its saved reports from \(machine).")
        }
        .onChange(of: book.snapshot) { _, snapshot in
            if let activity, activity.snapshot != snapshot {
                self.activity = nil
                book.hideActivity()
            }
        }
        .onDisappear {
            activity = nil
            book.hideActivity()
            operation?.cancel()
            operation = nil
            creation = nil
            removal = nil
        }
    }

    private var refresh: some View {
        Button {
            guard !busy, current() == target else { return }
            operation = Task {
                defer { operation = nil }
                await book.load(target, current: current)
            }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
        }
        .accessibilityIdentifier("habits.refresh")
        .disabled(busy)
    }

    private func header(_ rows: HabitRows, _ snapshot: BNHabitBook) -> some View {
        HStack {
            Text(rows.total).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("Scheduled habits, \(rows.total)")
            Spacer()
            if busy && activity == nil { ProgressView().controlSize(.small) }
            let visit = book.activityVisit
            Button {
                guard !busy, book.activityVisit == visit, book.snapshot == snapshot,
                      current() == target, creation == nil, removal == nil else { return }
                activity = HabitBoardActivityVisit(target: target, snapshot: snapshot)
            } label: {
                Label("Around now", systemImage: "chart.xyaxis.line")
                    .labelStyle(.iconOnly)
            }
            .help("Around now")
            .accessibilityIdentifier("habits.aroundNow")
            .disabled(busy)
            refresh
            Button {
                guard !busy, current() == target, snapshot.revision == book.snapshot?.revision else { return }
                creation = Creation(revision: snapshot.revision)
            } label: {
                Label("New habit", systemImage: "plus")
            }
            .accessibilityIdentifier("habits.new")
            .disabled(busy || rows.choices.isEmpty || rows.sorted.count >= Limits.habitMax)
        }
    }

    @ViewBuilder
    private func contents(_ rows: HabitRows, _ snapshot: BNHabitBook) -> some View {
        let active = rows.sorted.first(where: { $0.id == selected }) ?? rows.sorted.first
        #if os(macOS)
        if compact {
            list(rows, snapshot, active: active?.id, inline: true)
        } else {
            HStack(alignment: .top, spacing: 16) {
                list(rows, snapshot, active: active?.id, inline: false)
                if let active {
                    Divider()
                    ScrollView {
                        detail(active, snapshot)
                            .padding(.trailing, 4)
                    }
                    .id(active.id)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        #else
        list(rows, snapshot, active: active?.id, inline: true)
        #endif
    }

    private func list(_ rows: HabitRows, _ snapshot: BNHabitBook, active: String?, inline: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: rows.outlook(checked: snapshot.checkedMs, machine: machine))
                        .foregroundStyle(.secondary).font(.callout)
                        .accessibilityIdentifier("habits.outlook")
                    Text(verbatim: "Checked \(HabitRow.date(snapshot.checkedMs))")
                        .foregroundStyle(.secondary).font(.caption)
                    ForEach(rows.sorted) { row in
                        VStack(alignment: .leading, spacing: 12) {
                            confirmation(for: row.id, revision: snapshot.revision)
                            item(row, snapshot, active: row.id == active)
                            if inline && row.id == active {
                                detail(row, snapshot).padding(.horizontal, 8)
                            }
                        }
                        .id(row.id)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onChange(of: snapshot.revision, initial: true) { _, _ in
                if let id = book.noticeHabitID { reader.scrollTo(id, anchor: .top) }
            }
            .onChange(of: selected) { _, id in
                if let id { reader.scrollTo(id, anchor: .top) }
            }
            #if os(macOS)
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onAppear { listFocused = true }
            .onKeyPress(keys: [.upArrow, .downArrow, "j", "k"]) { press in
                guard listFocused, press.modifiers.isEmpty, creation == nil, removal == nil, !busy else { return .ignored }
                selected = rows.position(active, forward: press.key == .downArrow || press.key == "j")
                return .handled
            }
            #endif
        }
    }

    // Scroll the notice with its row so larger text leaves the controls reachable.
    @ViewBuilder func confirmation(for id: String, revision: String) -> some View {
        if book.noticeHabitID == id, let notice = book.notice, book.message == nil,
           book.snapshot?.revision == revision, current() == target {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark.circle").accessibilityHidden(true)
                Text(verbatim: notice)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("habits.confirmation")
                Button {
                    guard book.snapshot?.revision == revision, current() == target else { return }
                    book.dismissNotice()
                } label: {
                    Label("Dismiss confirmation", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                }
                .fixedSize()
                .buttonStyle(.plain)
                .accessibilityIdentifier("habits.dismissConfirmation")
            }
            .foregroundStyle(.secondary)
        }
    }

    struct RowLabel: View {
        let row: HabitRow
        let checked: UInt64

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.name).fontWeight(.semibold)
                Text(verbatim: "\(row.projectName) · \(HabitRow.cadence)").foregroundStyle(.secondary)
                Text(verbatim: row.schedule(checked: checked)).font(.caption).monospacedDigit()
                Text(verbatim: row.latestReport).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func item(_ row: HabitRow, _ snapshot: BNHabitBook, active: Bool) -> some View {
        HStack {
            Button {
                selected = row.id
                listFocused = true
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: row.paused ? "square" : "square.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    RowLabel(row: row, checked: snapshot.checkedMs)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("habits.row.\(row.id)")
            .accessibilityAddTraits(active ? .isSelected : [])
            Toggle(isOn: Binding(get: { !row.paused }, set: { enabled in
                guard enabled == row.paused else { return }
                act(enabled ? .resume(row.id) : .pause(row.id), revision: snapshot.revision)
            })) {
                Text(row.paused ? "Resume \(row.name)" : "Pause \(row.name)")
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(row.paused && row.project == nil)
            .accessibilityIdentifier(row.paused ? "habits.resume" : "habits.pause")
        }
        .padding(10)
        .background(Color.accentColor.opacity(active ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10))
    }

    private func detail(_ row: HabitRow, _ snapshot: BNHabitBook) -> some View {
        HabitBoardDetail(row: row, checked: snapshot.checkedMs, revision: snapshot.revision) { action in
            if case .remove = action {
                removal = Removal(row: row, revision: snapshot.revision)
            } else {
                act(action, revision: snapshot.revision)
            }
        }
    }

    private func act(_ action: BNChangeHabit.OneOf_Action, revision: String) {
        guard !busy, book.snapshot?.revision == revision, current() == target else { return }
        operation = Task {
            defer { operation = nil }
            if await book.change(action, revision: revision, on: target, current: current),
               case .remove(let id) = action, selected == id { selected = nil }
        }
    }
}
