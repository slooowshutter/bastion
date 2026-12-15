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

    private enum Route: Hashable {
        case remember
        case note(String)
    }

    var body: some View {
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
                    saved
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
        .onChange(of: book.loaded) { if !book.loaded { route = nil } }
        .onChange(of: submitted && !book.busy) { _, finished in
            guard finished else { return }
            submitted = false
            guard book.problem == nil, book.notice != nil else { return }
            query = ""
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

    @ViewBuilder private var saved: some View {
        let groups = book.groups(matching: query)
        Section {
            HStack {
                TextField("Search saved notes", text: $query)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .accessibilityIdentifier("memory.search")
                if !query.isEmpty {
                    Button("Clear") { query = "" }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("memory.clear")
                }
            }
            if groups.isEmpty {
                Text(book.entries.isEmpty ? "No saved notes yet. Choose Remember to add one." : "No matching notes.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("memory.empty")
            }
        }
        ForEach(groups, id: \.kind) { group in
            let title = OwnerMemoryBook.title(group.kind)
            let open = !query.isEmpty || !folded.contains(group.kind)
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
                .disabled(!query.isEmpty)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("memory.group." + title)
            }
        }
        Button("Refresh saved notes") { book.reload() }
            .disabled(book.busy)
            .accessibilityIdentifier("memory.refresh")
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
                Section {
                    LabeledContent("Source", value: "You").accessibilityIdentifier("memory.source")
                    LabeledContent("Saved", value: date(entry).formatted(date: .abbreviated, time: .shortened))
                        .accessibilityIdentifier("memory.learned")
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
