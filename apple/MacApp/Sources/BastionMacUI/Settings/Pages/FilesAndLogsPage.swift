import AppKit
import BastionKit
import SwiftUI

// Card A1204 (CONTRACTS-12.md 10.5). The page "Files and logs", after
// Machines: for the host chosen at the top (a picker when the app knows more
// than one), what Bastion keeps there and the free space of its disk, the
// engine's log level, then one group for each kind of 10.1 in its order,
// with its total and its retention field, and its entries: name (a chat's
// title when the app knows it), size, last write ("now" while written),
// Open, Show in Finder (this Mac), Copy path, and Clear or Delete where the
// host allows it, each asked first in the row. Journals, terminal logs and
// the database show their size and why they are not deleted here. The
// groups of chats and terminals open on a click. Section 75 of
// docs/TODO.md extends this page into the Files page later. No web page
// draws it: it takes the Settings window's rows, headings and buttons.

extension SettingsPage {
    static let files = filesPage { model in model.app.map(FilesAndLogsFeed.of) }

    /// The page, with the feed of `feed` (nil: a picture with no app). A test gives its own.
    static func filesPage(feed: @escaping @MainActor @Sendable (SettingsModel) -> FilesAndLogsFeed?) -> SettingsPage {
        SettingsPage(
            id: .files, label: "Files and logs", glyph: .fileText, category: "Files",
            rows: { _ in FilesPageRows.rows },
            view: { model in
                AnyView(
                    SettingsPane(model: model, title: "Files and logs") {
                        FilesContent(model: model, feed: feed(model), found: nil)
                    })
            },
            results: { model, found in AnyView(FilesContent(model: model, feed: feed(model), found: Set(found.map(\.id)))) })
    }
}

/// The rows of the page for the window's search and the command bar ("Files: Log level").
enum FilesPageRows {
    static let disk = "files.disk"
    static let level = "files.level"
    /// Part 21: the button at the bottom.
    static let access = "files.access"

    static func kind(_ raw: String) -> String { "files.kind.\(raw)" }

    static let rows: [SettingsPage.Row] =
        [
            SettingsPage.Row(
                id: disk, label: "On disk", description: "What Bastion keeps on a machine, and the free space of its disk",
                keywords: "storage space size free total disk use"),
            SettingsPage.Row(
                id: level, label: "Log level", description: "How much the engine writes to its log",
                keywords: "logging logs debug trace verbose info warning error bastion_log engine"),
        ]
        + FilesKind.known.map { raw in
            let kind = FilesKind(raw: raw)
            return SettingsPage.Row(
                id: Self.kind(raw), label: kind.title, description: kind.about,
                keywords: "log logs file files size delete clear keep retention days mb \(raw.replacingOccurrences(of: "_", with: " "))")
        }
        + [
            SettingsPage.Row(
                id: access, label: "What Bastion can reach",
                description: "The macOS permissions, the jobs that start by themselves and the folders Bastion uses",
                keywords: "access permissions privacy security full disk accessibility automation screen recording folders launchd login items tcc control"),
        ]
}

/// The lengths of the page, beside the Settings window's own.
enum FilesMetrics {
    /// A file's row: its name, then a column of sizes and one of times, then its buttons.
    static let entryPadding: CGFloat = 9
    static let sizeColumn: CGFloat = 74
    static let whenColumn: CGFloat = 86
    static let columnSpacing: CGFloat = 12
    /// The green dot of a file being written.
    static let writingDot: CGFloat = 6
    static let writingSpacing: CGFloat = 6
    /// The retention field: as small as a button of a row (`h-[26px] rounded-[7px]`), its unit inside it after the
    /// figure, "Keep" before it.
    static let keepWidth: CGFloat = 92
    static let keepSpacing: CGFloat = 8
    static let unitSpacing: CGFloat = 4
    /// The totals at the top: the size of a label over a note.
    static let totalSpacing: CGFloat = 2
    /// The groups of chats and terminals: "Show" and "Hide" after the total.
    static let toggleSpacing: CGFloat = 10
}

/// The page, or the rows that a search found (`found`).
private struct FilesContent: View {
    @ObservedObject var model: SettingsModel
    let feed: FilesAndLogsFeed?
    let found: Set<String>?

    var body: some View {
        if let feed {
            FilesSections(model: model, feed: feed, found: found)
                .onAppear { feed.appeared() }
                .onDisappear { feed.disappeared() }
        } else if found == nil {
            // A picture of the window, with no app.
            FilesNote(text: "No machine yet.", tokens: model.tokens)
        }
    }
}

private struct FilesSections: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: FilesAndLogsFeed
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        let facts = feed.facts
        VStack(alignment: .leading, spacing: 0) {
            if found == nil, facts.hosts.count > 1, let hostID = facts.hostID {
                AgentsFormRow(label: "Machine", note: "Its logs and the files Bastion keeps there.", tokens: tokens) {
                    MenuField(choices: facts.hosts.map { ThemeChoice(value: $0.id, label: $0.name) }, value: hostID, label: "Machine", tokens: tokens) {
                        feed.chooseHost($0)
                    }
                }
            }
            // One identity for each machine: what was typed in a field never passes to another (A948b).
            FilesHostView(model: model, feed: feed, facts: facts, found: found)
                .id(facts.hostID ?? "")
        }
    }
}

/// What the page shows of the host chosen.
private struct FilesHostView: View {
    @ObservedObject var model: SettingsModel
    let feed: FilesAndLogsFeed
    let facts: FilesPageFacts
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        let name = facts.hostName
        switch facts.phase {
        case .noHost:
            FilesNote(text: "No machine yet.", tokens: tokens)
        case .notConnected:
            FilesNote(text: "\(name) is not connected. Its files show once it is.", tokens: tokens)
        case .reading:
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                ProgressView().controlSize(.small)
                Text("Reading the files of \(name)…").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
            }
            .padding(.vertical, SettingsMetrics.rowPadding)
        case .outdated:
            // As the Approvals page says it of a host too old for its commands.
            FilesNote(text: "Update Bastion on \(name) to see its files.", tokens: tokens)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 0) {
                AgentsErrorLine(text: "\(name) could not list its files: \(PairSheetModel.shown(reason))", tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { feed.reload() }
                    .padding(.top, AgentsMetrics.rowButtonsTop)
            }
            .padding(.vertical, SettingsMetrics.rowPadding)
        case .shown:
            FilesShown(model: model, feed: feed, facts: facts, found: found)
        }
    }
}

private struct FilesShown: View {
    @ObservedObject var model: SettingsModel
    let feed: FilesAndLogsFeed
    let facts: FilesPageFacts
    let found: Set<String>?
    @State private var showingAccess = false

    var body: some View {
        let tokens = model.tokens
        let mute = AgentsMetrics.mute(tokens)
        let hostID = facts.hostID ?? ""
        VStack(alignment: .leading, spacing: 0) {
            if found?.contains(FilesPageRows.disk) ?? true {
                FilesRow(label: "On disk", note: "What Bastion keeps on \(facts.hostName), and the free space of its disk.", tokens: tokens) {
                    HStack(spacing: SettingsMetrics.rowSpacing) {
                        VStack(alignment: .trailing, spacing: FilesMetrics.totalSpacing) {
                            Text(FilesFormat.size(facts.total)).foregroundStyle(Color(tokens.text)).monospacedDigit()
                                .text(tokens, SettingsMetrics.labelFont, .medium, leading: SettingsMetrics.labelLeading)
                            Text("\(FilesFormat.size(facts.free)) free").foregroundStyle(mute).monospacedDigit().text(tokens, SettingsMetrics.descriptionFont)
                        }
                        .accessibilityElement(children: .combine)
                        if found == nil {
                            AgentsButton(title: "Refresh", small: true, tokens: tokens) { feed.reload() }
                                .help("Read the files of \(facts.hostName) again")
                        }
                    }
                }
                .settingsRow(FilesPageRows.disk, model: model)
            }
            if found?.contains(FilesPageRows.level) ?? true {
                FilesRow(
                    label: "Log level", note: "How much the engine of \(facts.hostName) writes to its log. Debug and Trace write much more: turn them on to find a bug.",
                    error: facts.levelError, tokens: tokens
                ) {
                    MenuField(
                        choices: FilesPageFacts.levels.map { ThemeChoice(value: $0.value, label: $0.label) }, value: facts.level, label: "Log level", tokens: tokens
                    ) { feed.setLevel($0, hostID: hostID) }
                    .disabled(facts.levelBusy)
                }
                .settingsRow(FilesPageRows.level, model: model)
            }
            ForEach(facts.groups.filter { found?.contains(FilesPageRows.kind($0.id)) ?? true }) { group in
                FilesGroupView(model: model, feed: feed, facts: facts, group: group, inResults: found != nil)
                    .settingsRow(FilesPageRows.kind(group.id), model: model)
            }
            if found?.contains(FilesPageRows.access) ?? true, let host = facts.host {
                // Part 21 (CONTRACTS-8.md 21.3).
                SettingsHeading(title: "Access", tokens: tokens) { EmptyView() }
                FilesRow(
                    label: "What Bastion can reach",
                    note: "The macOS permissions, the jobs that start by themselves and the folders Bastion uses on \(facts.hostName).", tokens: tokens
                ) {
                    AgentsButton(title: "Show…", small: true, tokens: tokens) { showingAccess = true }
                }
                .settingsRow(FilesPageRows.access, model: model)
                .sheet(isPresented: $showingAccess) {
                    AccessSheet(reading: AccessReading(host: host, send: feed.source.send), tokens: tokens) { showingAccess = false }
                }
            }
        }
    }
}

/// A row of the page as the web's `SettingRow`: its label and note at the left, its control at the right, and
/// why the host refused under the note.
private struct FilesRow<Control: View>: View {
    let label: String
    let note: String
    var error: String?
    let tokens: StyleTokens
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(note)
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                if let error { AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// A quiet line where a list would be.
private struct FilesNote: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.mute(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

// MARK: - A kind

/// One kind: its heading with its total, what it is for and its retention, then its entries.
private struct FilesGroupView: View {
    @ObservedObject var model: SettingsModel
    let feed: FilesAndLogsFeed
    let facts: FilesPageFacts
    let group: FilesGroup
    /// In the results of a search: the heading and its field, no entries.
    let inResults: Bool

    var body: some View {
        let tokens = model.tokens
        let mute = AgentsMetrics.mute(tokens)
        let kind = group.kind
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(title: kind.title, tokens: tokens) {
                HStack(spacing: FilesMetrics.toggleSpacing) {
                    Text(group.summary).foregroundStyle(mute).monospacedDigit().text(tokens, SettingsMetrics.noteFont)
                    if kind.items != nil, !group.entries.isEmpty, !inResults {
                        Button(group.expanded ? "Hide" : "Show") { feed.toggle(kind.raw) }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color(tokens.soft))
                            .text(tokens, SettingsMetrics.noteFont)
                            .accessibilityLabel("\(group.expanded ? "Hide" : "Show") the \(kind.title.lowercased())")
                    }
                }
            }
            // The field stands on the line of what the kind is for.
            HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                    Text(kind.about).foregroundStyle(mute).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
                    if let kept = kind.kept {
                        Text(kept).foregroundStyle(Color(tokens.soft)).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
                    }
                    if let error = group.keepError { AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let keep = kind.keep, let value = group.keep {
                    FilesKeepField(
                        value: value, unit: keep, busy: group.keepBusy, label: "Keep \(kind.title.lowercased())", tokens: tokens
                    ) { [hostID = facts.hostID ?? ""] typed in
                        feed.setKeep(typed, kind: kind.raw, hostID: hostID)
                    }
                }
            }
            .padding(.bottom, AgentsMetrics.rowButtonsTop)
            if !inResults {
                if group.entries.isEmpty {
                    Text("No file yet.").foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                        .padding(.vertical, FilesMetrics.entryPadding)
                } else if group.expanded {
                    ForEach(group.entries) { entry in
                        FilesEntryRow(feed: feed, entry: entry, confirming: facts.confirming, tokens: tokens)
                    }
                }
            }
        }
    }
}

/// The retention of a kind: "Keep [50 MB]" or "Keep [14 days]", the unit in the field after the figure, saved on
/// Return or when the field loses the keyboard. Empty is 0, "no limit" (10.2): the field says "all". Only digits
/// go in.
private struct FilesKeepField: View {
    let value: UInt32
    let unit: FilesKind.Keep
    let busy: Bool
    let label: String
    let tokens: StyleTokens
    let commit: (UInt32) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool

    init(value: UInt32, unit: FilesKind.Keep, busy: Bool, label: String, tokens: StyleTokens, commit: @escaping (UInt32) -> Void) {
        self.value = value
        self.unit = unit
        self.busy = busy
        self.label = label
        self.tokens = tokens
        self.commit = commit
        _draft = State(initialValue: Self.text(value))
    }

    static func text(_ value: UInt32) -> String { value == 0 ? "" : String(value) }

    private func save() {
        guard !draft.isEmpty else {
            if value != 0 { commit(0) }
            return
        }
        guard let typed = UInt32(draft) else {
            draft = Self.text(value)
            return
        }
        if typed != value { commit(typed) }
        draft = Self.text(typed)
    }

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let font = tokens.ui(SettingsMetrics.controlFont)
        let unitText = unit == .megabytes ? "MB" : "days"
        HStack(alignment: .firstTextBaseline, spacing: FilesMetrics.keepSpacing) {
            Text("Keep").foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
            HStack(alignment: .firstTextBaseline, spacing: FilesMetrics.unitSpacing) {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(font)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(tokens.text))
                    .focused($focused)
                    .disabled(busy)
                    .onSubmit(save)
                    .background(alignment: .trailing) {
                        if draft.isEmpty {
                            Text("all").font(font).foregroundStyle(mute).lineLimit(1).allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel(label)
                    .accessibilityValue(draft.isEmpty ? "No limit" : "\(draft) \(unitText)")
                if !draft.isEmpty {
                    Text(unitText).font(font).foregroundStyle(mute).fixedSize().accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AgentsMetrics.smallButtonPadding)
            .frame(width: FilesMetrics.keepWidth, height: AgentsMetrics.smallButtonHeight)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.smallButtonRadius).fill(tokens.tintShade))
            .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: AgentsMetrics.smallButtonRadius)
            .opacity(busy ? SettingsMetrics.offAlpha : 1)
        }
        .help(
            unit == .megabytes
                ? "Above this size, the oldest half of the file is cut at a line end. Empty: no limit."
                : "A file older than this many days is deleted. Empty: no limit.")
        .onChange(of: draft) { _, now in
            let digits = now.filter(\.isASCII).filter(\.isNumber)
            if digits != now { draft = digits }
        }
        .onChange(of: focused) { _, now in
            if !now { save() }
        }
        .onChange(of: value) { _, now in
            if !focused { draft = Self.text(now) }
        }
    }
}

// MARK: - An entry

/// One entry: its name (and file under a chat's title), its size, its last write, Open and its menu; the question
/// before Clear or Delete, in the row.
private struct FilesEntryRow: View {
    let feed: FilesAndLogsFeed
    let entry: FilesEntry
    let confirming: FilesConfirm?
    let tokens: StyleTokens

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let asked = confirming.flatMap { $0.entryID == entry.id && $0.hostID == entry.hostID ? $0 : nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: FilesMetrics.columnSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.name)
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    if let busy = entry.busy {
                        Text(busy.doing).foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                    } else if let detail = entry.detail {
                        Text(detail).foregroundStyle(mute).lineLimit(1).truncationMode(.middle).text(tokens, SettingsMetrics.descriptionFont)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(entry.path)
                Text(FilesFormat.size(entry.size))
                    .foregroundStyle(Color(tokens.soft))
                    .monospacedDigit()
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(width: FilesMetrics.sizeColumn, alignment: .trailing)
                HStack(spacing: FilesMetrics.writingSpacing) {
                    if entry.writing {
                        Circle().fill(Color(nsColor: StatusBarLook.toneColor(.ok))).frame(width: FilesMetrics.writingDot, height: FilesMetrics.writingDot)
                    }
                    Text(entry.when).foregroundStyle(Color(entry.writing ? tokens.text : tokens.soft)).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont)
                }
                .frame(width: FilesMetrics.whenColumn, alignment: .leading)
                .help(entry.writing ? "Written in the last minute" : "Last written \(entry.when.lowercased())")
                HStack(spacing: AgentsMetrics.buttonSpacing) {
                    if entry.canOpen {
                        AgentsButton(title: "Open", small: true, isEnabled: entry.busy == nil, tokens: tokens) { feed.open(entry, tokens: tokens) }
                            .help(feed.facts.isLocal ? "Open it in the default editor" : "Read it from \(feed.facts.hostName) into a window")
                    } else {
                        // Its room, so the sizes and times of every row stand in the same columns.
                        AgentsButton(title: "Open", small: true, tokens: tokens) {}.hidden().accessibilityHidden(true)
                    }
                    AgentsMoreMenu(label: "Actions for \(entry.name)", tokens: tokens) {
                        if entry.canReveal {
                            Button("Show in Finder") { feed.reveal(entry) }
                        }
                        Button("Copy path") { feed.copyPath(entry) }
                        if !entry.actions.isEmpty {
                            Divider()
                            ForEach(entry.actions, id: \.title) { action in
                                Button("\(action.title)…") { feed.ask(action, entry: entry) }.disabled(entry.busy != nil)
                            }
                        }
                    }
                    .padding(.trailing, -AgentsMetrics.moreTuck)
                }
            }
            if let error = entry.error { AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens) }
            if let asked {
                HStack(spacing: AgentsMetrics.buttonSpacing) {
                    Text(asked.text).foregroundStyle(Color(tokens.text)).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
                    Spacer(minLength: 0)
                    // "Cancel", not "Keep": "Keep" is the retention's word on this page.
                    AgentsButton(title: "Cancel", small: true, tokens: tokens) { feed.cancel() }
                    AgentsButton(title: asked.action.title, kind: .destructive, small: true, tokens: tokens) { feed.confirm() }
                }
                .padding(.top, AgentsMetrics.rowButtonsTop)
            }
        }
        .padding(.vertical, FilesMetrics.entryPadding)
        .overlay(alignment: .top) { Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line) }
        .accessibilityElement(children: .contain)
    }
}
