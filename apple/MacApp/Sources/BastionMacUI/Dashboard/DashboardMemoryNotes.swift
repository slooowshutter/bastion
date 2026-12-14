import BastionKit
import SwiftUI

struct DashboardMemoryNotes: View {
    @ObservedObject var model: DashboardModel
    @Bindable var reading: DashboardMemoryReading
    let compact: Bool
    private enum Focus { case list, tabs, search, words }
    @FocusState private var focus: Focus?
    private var book: OwnerMemoryBook { reading.book }
    private var look: DashboardLook { model.look }
    private var locked: Bool { book.busy || reading.draft != nil }
    private var marked: Bool { (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true }

    var body: some View {
        VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
            feedback
            if book.loaded {
                toolbar
                if let draft = reading.draft, draft.entry == nil {
                    editor(draft)
                }
                if reading.guessed {
                    ContentUnavailableView("Guesses unavailable", systemImage: "sparkles",
                                           description: Text("Memory only contains the notes you save."))
                } else {
                    panes
                }
            } else if book.busy {
                ProgressView("Reading saved notes…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Saved notes unavailable", systemImage: "exclamationmark.triangle")
            }
        }
        .onChange(of: book.busy) { _, busy in
            if !busy { reading.finished() }
        }
        .onChange(of: book.notice) { _, notice in if notice != nil { reading.finished() } }
        .onChange(of: book.problem) { _, problem in if problem != nil { reading.finished() } }
        .onChange(of: book.loaded) { reading.finished() }
        .onChange(of: reading.query) { reading.cursor = nil }
        .onChange(of: compact) { if !compact { reading.sheet = false } }
        .onChange(of: focus) { prior, next in
            guard prior == .words, next != .words, reading.draft?.entry != nil, !marked,
                  model.page == .memory, !book.busy, book.problem == nil, NSApp.keyWindow != nil else { return }
            reading.save()
        }
        .onKeyPress(keys: ["n", "/"]) { key in
            guard !locked, ready(key) else { return .ignored }
            if key.key == "n" { reading.begin() }
            else { reading.guessed = false; focus = .search }
            return .handled
        }
        .sheet(isPresented: $reading.sheet) {
            if compact, let note = reading.selected {
                VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                    HStack {
                        Text("Memory").font(look.ui(DashboardMetrics.titleFont, .semibold))
                        Spacer()
                        Button("Done") { reading.sheet = false }.disabled(locked)
                    }
                    feedback
                    detail(note)
                }
                .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.strong)
                .padding().frame(width: NeedsYouMetrics.listMax, height: NeedsYouMetrics.listMax)
                .background(Color(look.tokens.work))
                .interactiveDismissDisabled(locked)
                .onExitCommand { if !locked { reading.sheet = false } }
            }
        }
    }

    private func ready(_ key: KeyPress) -> Bool {
        model.page == .memory && book.loaded && focus != .search && focus != .words && !marked
            && !(NSApp.keyWindow?.firstResponder is NSTextView)
            && key.modifiers.intersection([.command, .option, .control, .shift]).isEmpty
    }

    @ViewBuilder private var feedback: some View {
        if let message = book.problem ?? book.notice {
            HStack {
                Text(verbatim: message).foregroundStyle(book.problem == nil ? look.strong : look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.status")
                Spacer(minLength: 0)
                if book.canUndo {
                    Button("Undo") { book.undo() }.disabled(locked).accessibilityIdentifier("memory.undo")
                } else if book.problem != nil {
                    Button("Reload") { book.reload() }.disabled(locked)
                }
            }
        }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Notes", selection: $reading.guessed) {
                    Text("Saved").tag(false)
                    Text("Guessed").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("memory.tabs")
                .focused($focus, equals: .tabs)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end]) { key in
                    guard ready(key) else { return .ignored }
                    reading.guessed = key.key == .rightArrow || key.key == .end
                    return .handled
                }
                Spacer(minLength: 0)
                if !compact { search }
                if book.busy { ProgressView().controlSize(.small) }
                Button { book.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).accessibilityLabel("Reload memory")
                DashboardSmallButton(title: "Remember", look: look, primary: true) { reading.begin() }
                    .accessibilityIdentifier("memory.remember")
            }
            if compact && !reading.guessed { search }
        }
        .disabled(locked)
    }

    private var search: some View {
        TextField("Search the memory", text: $reading.query)
            .accessibilityIdentifier("memory.search")
            .focused($focus, equals: .search)
            .disabled(reading.guessed)
            .onExitCommand {
                guard !marked else { return }
                if reading.query.isEmpty { focus = .list } else { reading.query = "" }
            }
            .onKeyPress(keys: [.downArrow]) { key in
                guard !marked, key.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
                focus = .list
                reading.cursor = reading.groups.first?.entries.first.map { .note($0.memoryID) }
                return .handled
            }
    }

    @ViewBuilder private var panes: some View {
        let groups = reading.groups
        if book.entries.isEmpty {
            ContentUnavailableView("Nothing remembered yet", systemImage: "brain",
                                   description: Text("Choose Remember to save your first note."))
        } else if groups.isEmpty {
            ContentUnavailableView {
                Label("Nothing matches", systemImage: "magnifyingglass")
            } description: {
                Text("Try other words, or show everything.")
            } actions: {
                Button("Show all") { reading.query = "" }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                            ForEach(groups, id: \.kind) { group in
                                Section {
                                    if !reading.collapsed(group.kind) {
                                        ForEach(group.entries, id: \.memoryID) { entry in row(entry) }
                                    }
                                } header: {
                                    heading(group.kind, count: group.entries.count)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .focusable()
                    .focused($focus, equals: .list)
                    .onChange(of: reading.cursor) { _, row in if let row { reader.scrollTo(row) } }
                    .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end,
                                       .delete, .deleteForward, .return, .space, "j", "k"], phases: .down) { key in
                        guard ready(key), focus == .list,
                              reading.navigate(key.key, compact: compact) else { return .ignored }
                        return .handled
                    }
                }
                .disabled(locked)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if !compact {
                    Divider()
                    if let note = reading.selected {
                        detail(note).frame(width: NeedsYouMetrics.listMax)
                    } else {
                        Text("Pick a saved note to see its details.")
                            .frame(width: NeedsYouMetrics.listMax).frame(maxHeight: .infinity)
                    }
                }
            }
            .needsYouSurface(look)
            .defaultFocus($focus, .list)
        }
    }

    private func heading(_ kind: BNOwnerMemoryKind, count: Int) -> some View {
        let target = DashboardMemoryReading.Row.group(kind)
        return Button {
            reading.pick(target, compact: compact)
            focus = .list
        } label: {
            HStack(spacing: 7) {
                Image(systemName: reading.collapsed(kind) ? "chevron.right" : "chevron.down")
                    .font(look.ui(10)).frame(width: 12)
                Image(systemName: icon(kind))
                Text(OwnerMemoryBook.title(kind)).foregroundStyle(look.strong)
                Text("\(count)").monospacedDigit()
                Spacer()
            }
            .font(look.ui(DashboardMetrics.bodyFont, .medium))
            .padding(8)
            .background(look.well)
            .overlay(cursor(target))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!reading.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityValue(reading.collapsed(kind) ? "Collapsed" : "Expanded")
        .accessibilityIdentifier("memory.group.\(kind.rawValue)")
        .id(target)
    }

    private func row(_ entry: BNOwnerMemory) -> some View {
        let target = DashboardMemoryReading.Row.note(entry.memoryID)
        let chosen = entry.memoryID == book.selectedID
        let words = PairSheetModel.shown(entry.words)
        return Button {
            reading.pick(target, compact: compact)
            focus = .list
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person").foregroundStyle(look.soft)
                Text(verbatim: words).foregroundStyle(look.strong).lineLimit(compact ? 2 : 1)
                Spacer(minLength: 0)
                if !compact { Text("You").foregroundStyle(look.soft) }
            }
            .padding(9)
            .background(chosen ? look.accentWash : Color.clear, in: RoundedRectangle(cornerRadius: look.innerRadius))
            .overlay(cursor(target))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(words)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("memory.row")
        .id(target)
    }

    private func cursor(_ row: DashboardMemoryReading.Row) -> some View {
        RoundedRectangle(cornerRadius: look.innerRadius)
            .strokeBorder(focus == .list && reading.cursor == row ? look.accent : .clear)
    }

    private func icon(_ kind: BNOwnerMemoryKind) -> String {
        switch kind {
        case .rule: "list.bullet"
        case .fact: "pin"
        case .decision: "checkmark.circle"
        case .brief: "doc.text"
        default: "lightbulb"
        }
    }

    private func detail(_ note: BNOwnerMemory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let draft = reading.draft, let entry = draft.entry, reading.matches(entry) {
                        editor(draft)
                    } else {
                        Button { reading.begin(note) } label: {
                            Text(verbatim: PairSheetModel.shown(note.words))
                                .font(look.ui(DashboardMetrics.titleFont, .medium))
                                .foregroundStyle(look.strong).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain).disabled(locked)
                        .accessibilityHint("Edit words")
                        .accessibilityIdentifier("memory.edit")
                    }
                    Picker("Kind", selection: Binding(
                        get: { note.kind },
                        set: { kind in
                            guard !locked, reading.matches(note), kind != note.kind else { return }
                            book.revise(note, words: note.words, kind: kind)
                        })) {
                        kinds
                    }
                    .disabled(locked)
                    .accessibilityIdentifier("memory.kind")
                    Divider()
                    Label("You said it", systemImage: "person")
                    Text("Learned \(DashboardDates.long(Int64(clamping: note.learnedMs), in: model))")
                        .foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(role: .destructive) {
                guard !locked, reading.matches(note) else { return }
                book.forget(note)
                reading.sheet = false
            } label: { Label("Forget", systemImage: "trash") }
            .buttonStyle(.plain).foregroundStyle(look.red).disabled(locked)
            .accessibilityIdentifier("memory.forget")
        }
        .padding()
        .id(note.memoryID)
    }

    private var kinds: some View {
        ForEach(OwnerMemoryBook.kinds, id: \.self) { kind in Text(OwnerMemoryBook.title(kind)).tag(kind) }
    }

    private func editor(_ draft: DashboardMemoryReading.Draft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Something to remember", text: Binding(
                get: { reading.draft?.words ?? "" }, set: { reading.draft?.words = $0 }))
                .focused($focus, equals: .words)
                .onAppear { focus = .words }
                .onSubmit { if !marked { reading.save() } }
                .onExitCommand { if !marked { reading.draft = nil } }
                .accessibilityIdentifier("memory.words")
            HStack {
                if draft.entry == nil {
                    Picker("Kind", selection: Binding(
                        get: { reading.draft?.kind ?? draft.kind }, set: { reading.draft?.kind = $0 })) { kinds }
                }
                Spacer(minLength: 0)
                Button("Cancel") { reading.draft = nil }
                Button(draft.entry == nil ? "Remember" : "Save") { reading.save() }
                    .disabled(OwnerMemoryBook.normalized(draft.words) == nil)
                    .accessibilityIdentifier("memory.save")
            }
        }
        .disabled(book.busy)
    }
}
