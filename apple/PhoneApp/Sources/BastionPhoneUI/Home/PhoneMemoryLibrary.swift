import BastionKit
import SwiftUI

struct PhoneMemoryLibrary<Machine: View>: View {
    let book: OwnerMemoryBook
    let name: String
    let machine: Machine
    @Environment(\.dismiss) private var dismiss
    @State private var guessed = false
    @State private var query = ""
    @State private var folded: Set<BNOwnerMemoryKind> = []
    @State private var route: Route?
    @State private var submitted = false
    @State private var compactSearch = false
    @Environment(\.dynamicTypeSize) private var size
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif
    @FocusState private var focus: Focus?

    private enum Focus: Hashable {
        case search, note(String), group(BNOwnerMemoryKind)
    }

    private var compact: Bool {
        #if os(iOS)
        width == .compact || size.isAccessibilitySize
        #else
        size.isAccessibilitySize
        #endif
    }

    private enum Route: Hashable {
        case remember
        case note(String)
    }

    var body: some View {
        let search = OwnerMemoryBook.Search(query)
        let expanded = compactSearch || search.active
        NavigationStack {
            List {
                Section {
                    machine
                    Text("Only notes you save on \(name) appear here. Agents can’t read them.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("Memory", selection: $guessed) {
                        Text(book.loaded ? "Saved (\(book.entries.count))" : "Saved").tag(false)
                        Text("Guessed").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("memory.tabs")
                }
                if guessed {
                    Text("Bastion doesn’t guess facts or save anything automatically.")
                        .accessibilityIdentifier("memory.unsupported")
                } else if book.loaded {
                    saved(search, expanded: expanded)
                } else if book.busy {
                    ProgressView("Loading saved notes…")
                } else {
                    Button("Try again") { book.reload() }
                        .accessibilityIdentifier("memory.retry")
                }
            }
            .navigationTitle("Memory")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { book.close(); dismiss() }
                        .accessibilityIdentifier("memory.done")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guessed = false
                        route = .remember
                    } label: { Label("Remember", systemImage: "plus") }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(!book.loaded || book.busy)
                    .accessibilityIdentifier("memory.remember")
                }
            }
            .navigationDestination(item: $route) { destination in
                switch destination {
                case .remember:
                    editor(nil)
                case .note(let id):
                    if let entry = book.entries.first(where: { $0.memoryID == id }) {
                        editor(entry).id(PhoneMemoryEditID(entry))
                    } else if !book.busy {
                        Text("This note is no longer available.")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { feedback }
        .onChange(of: book.loaded) {
            if !book.loaded {
                route = nil
                query = ""
                compactSearch = false
            }
        }
        .onChange(of: focus) { prior, next in
            if prior == .search && next != .search { compactSearch = false }
        }
        .onChange(of: submitted && !book.busy) { _, finished in
            guard finished else { return }
            submitted = false
            guard book.problem == nil, book.notice != nil else { return }
            query = ""
            compactSearch = false
            guessed = false
            if let entry = book.entries.first(where: { $0.memoryID == book.selectedID }) {
                folded.remove(entry.kind)
                route = .note(entry.memoryID)
            } else {
                route = nil
            }
        }
        .onChange(of: book.problem ?? book.notice) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    @ViewBuilder private func saved(_ search: OwnerMemoryBook.Search, expanded: Bool) -> some View {
        let groups = search.groups(in: book.entries)
        Section {
            HStack {
                if compact && !expanded {
                    Button {
                        compactSearch = true
                    } label: {
                        Label("Search the memory", systemImage: "magnifyingglass")
                            .frame(minHeight: PhoneTheme.Metric.tap)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("memory.openSearch")
                } else {
                    TextField("Search the memory", text: $query)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityIdentifier("memory.search")
                        .focused($focus, equals: .search)
                        .task(id: compactSearch) {
                            if compactSearch { focus = .search }
                        }
                        .onKeyPress(keys: [.escape, .downArrow], phases: .down) { key in
                            guard key.modifiers.isEmpty, focus == .search, !composing else { return .ignored }
                            if key.key == .escape {
                                if !search.active { focus = nil }
                                query = ""
                            } else if let group = groups.first(where: { search.active || !folded.contains($0.kind) }),
                                      let first = group.entries.first {
                                focus = .note(first.memoryID)
                            } else if let first = groups.first {
                                focus = .group(first.kind)
                            } else {
                                return .ignored
                            }
                            return .handled
                        }
                    if compact || !query.isEmpty {
                        Button(action: closeSearch) {
                            Label(search.active ? "Clear search" : "Close search", systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("memory.clear")
                    }
                }
            }
            if groups.isEmpty {
                Text(book.entries.isEmpty ? "No saved notes yet. Choose Remember to add one." : "Nothing matches. Try other words, or show everything.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("memory.empty")
                if search.active && !book.entries.isEmpty {
                    Button("Show all", action: closeSearch)
                        .accessibilityIdentifier("memory.showAll")
                }
            }
        }
        ForEach(groups, id: \.kind) { group in
            let title = OwnerMemoryBook.title(group.kind)
            let open = search.active || !folded.contains(group.kind)
            Section {
                if open {
                    ForEach(group.entries, id: \.memoryID) { entry in
                        Button {
                            book.selectedID = entry.memoryID
                            route = .note(entry.memoryID)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: entry.words).lineLimit(2)
                                Text("You · \(date(entry).formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focused($focus, equals: .note(entry.memoryID))
                        .disabled(book.busy)
                        .privacySensitive()
                        .accessibilityIdentifier("memory.note." + entry.memoryID)
                    }
                }
            } header: {
                Button {
                    if open { folded.insert(group.kind) } else { folded.remove(group.kind) }
                } label: {
                    Label("\(title) · \(group.entries.count)", systemImage: open ? "chevron.down" : "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .focused($focus, equals: .group(group.kind))
                .disabled(search.active)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("memory.group." + title)
            }
        }
        Button("Refresh saved notes") { book.reload() }
            .disabled(book.busy)
            .accessibilityIdentifier("memory.refresh")
    }

    private func closeSearch() {
        guard !composing else { return }
        query = ""
        compactSearch = false
        focus = nil
    }

    private var composing: Bool {
        #if os(iOS)
        func marked(_ view: UIView) -> Bool {
            if view.isFirstResponder { return (view as? any UITextInput)?.markedTextRange != nil }
            return view.subviews.contains { marked($0) }
        }
        return UIApplication.shared.connectedScenes.contains { scene in
            guard scene.activationState == .foregroundActive, let window = (scene as? UIWindowScene)?.keyWindow else { return false }
            return marked(window)
        }
        #else
        return (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
        #endif
    }

    @ViewBuilder private var feedback: some View {
        if book.busy && book.loaded {
            ProgressView("Updating Memory…").padding()
        } else if let message = book.problem ?? book.notice {
            HStack {
                Text(verbatim: message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.message")
                if book.canUndo {
                    Button("Undo") { submitted = true; book.undo() }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .accessibilityIdentifier("memory.undo")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, PhoneTheme.Home.gap)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
        }
    }

    private func editor(_ entry: BNOwnerMemory?) -> some View {
        let kind = book.entries.first { $0.memoryID == book.selectedID }?.kind
        return PhoneMemoryNote(entry: entry, name: name, kind: entry?.kind ?? kind ?? .rule, busy: book.busy) { words, kind in
            submitted = true
            if let entry { book.revise(entry, words: words, kind: kind) }
            else { book.remember(words, kind: kind) }
        } forget: { original in
            submitted = true
            book.forget(original)
        }
    }
}

private func date(_ entry: BNOwnerMemory) -> Date {
    Date(timeIntervalSince1970: Double(entry.learnedMs) / 1000)
}

// A refused edit reloads the same note ID. Keep the draft only when its
// original record still matches, including canonically equivalent spellings.
struct PhoneMemoryEditID: Hashable {
    private let original: BNOwnerMemory

    init(_ entry: BNOwnerMemory) { original = entry }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.original == rhs.original && lhs.original.words.utf8.elementsEqual(rhs.original.words.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(original.memoryID)
        hasher.combine(original.learnedMs)
        hasher.combine(original.kind)
    }
}

private struct PhoneMemoryNote: View {
    let entry: BNOwnerMemory?
    let name: String
    let busy: Bool
    let save: (String, BNOwnerMemoryKind) -> Void
    let forget: (BNOwnerMemory) -> Void
    @State private var words: String
    @State private var kind: BNOwnerMemoryKind
    @State private var confirming = false

    init(entry: BNOwnerMemory?, name: String, kind: BNOwnerMemoryKind, busy: Bool,
         save: @escaping (String, BNOwnerMemoryKind) -> Void, forget: @escaping (BNOwnerMemory) -> Void) {
        self.entry = entry
        self.name = name
        self.busy = busy
        self.save = save
        self.forget = forget
        _words = State(initialValue: entry?.words ?? "")
        _kind = State(initialValue: kind)
    }

    var body: some View {
        let normalized = OwnerMemoryBook.normalized(words)
        let canSave = !busy && normalized != nil && (normalized != entry?.words || kind != entry?.kind)
        Form {
            Section {
                TextField("What should be remembered?", text: $words, axis: .vertical)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .accessibilityIdentifier("memory.words")
                Picker("Kind", selection: $kind) {
                    ForEach(OwnerMemoryBook.kinds, id: \.self) { value in
                        Text(verbatim: OwnerMemoryBook.title(value)).tag(value)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("memory.kind")
                if !words.isEmpty && normalized == nil {
                    Text("Enter a shorter note with visible text and no control characters.")
                        .foregroundStyle(.secondary)
                }
                Button {
                    if canSave { save(words, kind) }
                } label: {
                    Text(entry == nil ? "Remember" : "Save")
                        .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!canSave)
                .accessibilityIdentifier("memory.save")
            } header: {
                Text(verbatim: name)
            }
            if let entry {
                Section("Where it came from") {
                    LabeledContent("Source", value: "You").accessibilityIdentifier("memory.source")
                    if !name.isEmpty {
                        LabeledContent("Saved on", value: name).accessibilityIdentifier("memory.machineName")
                    }
                    LabeledContent("First saved", value: date(entry).formatted(date: .abbreviated, time: .shortened))
                        .accessibilityIdentifier("memory.learned")
                    Text("Edits keep the original save date. The words above are the current version.")
                        .foregroundStyle(.secondary)
                }
                Button("Forget", role: .destructive) { confirming = true }
                    .accessibilityIdentifier("memory.forget")
                    .alert("Forget this note on \(name)?", isPresented: $confirming) {
                        Button("Forget", role: .destructive) { forget(entry) }
                            .accessibilityIdentifier("memory.confirm")
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
        .disabled(busy)
        .navigationTitle(entry == nil ? "Remember" : "Saved note")
    }
}
