import AppKit
import Combine
import PitwallKit
import SwiftUI

// Card A931. The Approvals page, the web's `ApprovalsSection` (v11-palette.tsx).
// Card A952: built. Its rows are those the Mac has:
// - "The “Always allow” button", one switch for each machine whose agents
//   may ask to run a command on this Mac ("From Home Mac"): the device
//   tool's "Allow 'Always' for <host>" (CONTRACTS-4.md 14.2 rule 7;
//   `DeviceRequests`), the same switch as in that machine's menu. Off, its
//   cards offer Run once and Deny only, and its list is not used. Off at
//   first, as the contract says (14.2: both switches of the device tool are
//   off by default); the web's "on for the home host" is not followed: a
//   command that runs on this Mac with no question is the owner's choice,
//   never a default. Card A952b: it shows its saved value; it turns off at
//   any time, and on only while that machine's agents may run commands here.
//   "Restore the defaults" turns every one off (the safe direction).
// - "Always allowed from <host> (they run on this Mac)": the commands that
//   "Always" added for that machine, kept on this Mac only (14.6; the host
//   never sees the list), each whole, with its folder, since when, and
//   "Remove".
// - "Settings that come with a project": "Ask before they run", always on.
//   The engine holds the hooks, MCP servers and allowed tools of a
//   repository's agent config until the owner's "Start anyway", once in
//   each workspace and again when the files change (CONTRACTS-5.md 5.10).
// Card A1203: first on the page, "Agents ask before they act"
// (CONTRACTS-12.md 9.8): for the machine chosen, each agent entry with
// "Auto" / "Ask", as its engine keeps it (`ApprovalsModes.swift`). "Restore
// the defaults" leaves these: each machine's engine keeps them, and the
// default, Auto, is the direction where agents ask less.
// Left out:
// - "On This Mac" of the web's switches: the Local engine has no device
//   tool (its own agents run here already; 14.2 rule 3), so no card of this
//   Mac asks.
// - "Send crash reports": the app sends no crash report (nothing in the app
//   or the engine collects or sends one).

extension SettingsPage {
    static let approvals = SettingsPage(
        id: .approvals, label: "Approvals", glyph: .shieldCheck, category: "Approvals",
        rows: { model in (model.app.map { ApprovalModesFeed.of($0).searchRows() } ?? []) + ApprovalsPageRows.rows(model.app?.alwaysAllow) },
        view: { model in
            AnyView(ApprovalsPageView(model: model, feed: model.app.map(ApprovalsFeed.of), modes: model.app.map(ApprovalModesFeed.of)))
        },
        results: { model, found in
            AnyView(
                ApprovalsResults(
                    model: model, feed: model.app.map(ApprovalsFeed.of), modes: model.app.map(ApprovalModesFeed.of), found: Set(found.map(\.id))))
        },
        // "Restore the defaults" turns every "Always" off (card A952b).
        store: { model in model.app.map(ApprovalsFeed.of) })
}

/// The rows of the page for the window's search and the command bar ("Approvals: Always allow on Home Mac").
enum ApprovalsPageRows {
    static let askFirst = "approvals.projectConfig"

    static func always(_ hostID: String) -> String { "approvals.always.\(hostID)" }
    static func allowed(_ hostID: String) -> String { "approvals.allowed.\(hostID)" }

    /// The heading of the switches, and the words under the first: the web's, said of the commands that agents
    /// on another machine ask to run on this Mac (not the approvals of a chat's tools).
    static let alwaysHeading = "The “Always allow” button, for commands on this Mac"
    static let alwaysNote =
        "Agents on another machine can ask to run a command on this Mac. A command you always allow runs again in the same folder with no question. This Mac keeps the list of each machine, and no engine sees it."
    static let askFirstNote = "Hooks, MCP servers and allowed tools in a repository wait for your OK once in each workspace, and again when they change."

    @MainActor
    static func rows(_ hosts: [AppModel.AlwaysAllowFacts]?) -> [SettingsPage.Row] {
        let hosts = hosts ?? []
        let switches = hosts.map { host in
            SettingsPage.Row(
                id: always(host.hostID), label: "Always allow from \(host.name)", description: alwaysNote,
                keywords: "approval allow list button device tool run commands this mac")
        }
        let lists = hosts.filter(\.showsList).map { host in
            SettingsPage.Row(
                id: allowed(host.hostID), label: listHeading(host.name),
                description: host.entries.isEmpty ? "No command is always allowed." : "\(host.entries.count) commands",
                keywords: "approval allow list remove commands")
        }
        return switches + lists + [
            SettingsPage.Row(
                id: askFirst, label: "Ask before they run", description: askFirstNote, keywords: "settings that come with a project hooks mcp config start anyway")
        ]
    }
}

extension ApprovalsPageRows {
    static func listHeading(_ name: String) -> String { "Always allowed from \(name) (they run on this Mac)" }

    /// The folder of an entry as the card shows it: its text with every control written out, "Home folder" when empty.
    @MainActor
    static func folder(_ cwd: String) -> String {
        cwd.isEmpty ? "Home folder" : DeviceRequests.escaped(cwd)
    }
}

extension DeviceAllowList.Entry {
    /// One entry of the list: its host, its command and its folder.
    var key: String { [hostRecord, command, cwd].joined(separator: "\u{0}") }
}

extension AppModel.AlwaysAllowFacts {
    /// The page lists the commands of a host whose "Always" is on, or that has some.
    var showsList: Bool { allowAlways || !entries.isEmpty }
}

/// The device tool of the app's hosts, read again after each change of the app (its `onChange`) while the page
/// shows (card A952b: no list is read for a page that does not show).
@MainActor
final class ApprovalsFeed: ObservableObject, SettingsStore {
    /// Nil: the allow list was not read, and the device tool is off.
    @Published private(set) var hosts: [AppModel.AlwaysAllowFacts]?
    /// "It asks again before <command>": what the last "Remove" did, the web's words.
    @Published private(set) var removed: String?
    /// The command of `removed`, as the page shows it.
    @Published private(set) var removedCommand: String?
    /// The reason the last "Remove" or switch did nothing, or was not saved.
    @Published private(set) var error: String?
    private(set) weak var app: AppModel?
    /// The pages that show the lists now (the page, the results of a search).
    private var showing = 0

    private static var feeds: [ObjectIdentifier: ApprovalsFeed] = [:]

    static func of(_ app: AppModel) -> ApprovalsFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = ApprovalsFeed(app: app)
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    private init(app: AppModel) {
        self.app = app
        hosts = app.alwaysAllow
        // After the app's other followers, as they chain theirs.
        let previous = app.onChange
        app.onChange = { [weak self] in
            previous?()
            self?.refresh()
        }
    }

    /// Reads the lists again, while a page shows them.
    func refresh() {
        guard showing > 0 else { return }
        let now = app?.alwaysAllow
        if now != hosts { hosts = now }
    }

    /// A page that shows the lists comes on the screen, or goes.
    func appeared() {
        showing += 1
        refresh()
    }

    func disappeared() {
        showing = max(0, showing - 1)
    }

    /// The reason it did not change, or was not saved, shows on the page.
    func setAllowAlways(_ on: Bool, ofHost hostID: String) {
        removed = nil
        removedCommand = nil
        error = app?.setAllowAlways(on, ofHost: hostID)
        hosts = app?.alwaysAllow
    }

    // "Restore the defaults" (card A952b): every "Always" goes off, the safe direction.

    var isChanged: Bool { app?.alwaysAllow?.contains(where: \.allowAlways) ?? false }

    func restore() {
        guard let app else { return }
        var failures: [String] = []
        for host in app.alwaysAllow ?? [] where host.allowAlways {
            if let failure = app.setAllowAlways(false, ofHost: host.hostID) { failures.append(failure) }
        }
        removed = nil
        removedCommand = nil
        error = failures.first
        hosts = app.alwaysAllow
    }

    func remove(_ entry: DeviceAllowList.Entry) {
        guard let app else { return }
        if let failure = app.removeAllowed(entry) {
            error = failure
            removed = nil
            removedCommand = nil
        } else {
            error = nil
            removedCommand = DeviceRequests.escaped(entry.command)
            removed = "It asks again before \(DeviceRequests.escaped(entry.command))."
        }
        hosts = app.alwaysAllow
    }
}

/// Lucide's `Lock`, on the grid of 24.
private struct LockGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var pen = SettingsPen(rect: rect)
        pen.rect(3, 11, 18, 11, radius: 2)
        pen.move(7, 11)
        pen.line(7, 7)
        pen.arc(5, sweep: true, 17, 7)
        pen.line(17, 11)
        return pen.path
    }
}

private struct ApprovalsPageView: View {
    @ObservedObject var model: SettingsModel
    let feed: ApprovalsFeed?
    let modes: ApprovalModesFeed?

    var body: some View {
        SettingsPane(model: model, title: "Approvals") {
            ApprovalsContent(model: model, feed: feed, modes: modes, found: nil)
        }
        .onAppear {
            feed?.appeared()
            modes?.appeared()
        }
        .onDisappear {
            feed?.disappeared()
            modes?.disappeared()
        }
    }
}

/// The rows that a search found.
private struct ApprovalsResults: View {
    let model: SettingsModel
    let feed: ApprovalsFeed?
    let modes: ApprovalModesFeed?
    let found: Set<String>

    var body: some View {
        ApprovalsContent(model: model, feed: feed, modes: modes, found: found)
            .onAppear {
                feed?.appeared()
                modes?.appeared()
            }
            .onDisappear {
                feed?.disappeared()
                modes?.disappeared()
            }
    }
}

/// The page's rows; with `found`, only those, as the results of a search show them.
struct ApprovalsContent: View {
    let model: SettingsModel
    let feed: ApprovalsFeed?
    let modes: ApprovalModesFeed?
    let found: Set<String>?

    private var tokens: StyleTokens { model.tokens }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let modes {
                ApprovalModesSection(model: model, tokens: tokens, feed: modes, found: found)
            } else if found == nil {
                SettingsHeading(title: ApprovalsPageRows.modesHeading, tokens: tokens, first: true) { EmptyView() }
                ApprovalsQuiet(text: "No machine yet.", tokens: tokens)
            }
            if let feed {
                ApprovalsAlways(tokens: tokens, feed: feed, found: found)
            } else if found == nil {
                SettingsHeading(title: ApprovalsPageRows.alwaysHeading, tokens: tokens) { EmptyView() }
                ApprovalsQuiet(text: "No machine yet.", tokens: tokens)
            }
            if found?.contains(ApprovalsPageRows.askFirst) ?? true {
                if found == nil {
                    SettingsHeading(title: "Settings that come with a project", tokens: tokens) { EmptyView() }
                }
                ApprovalsRow(label: "Ask before they run", note: ApprovalsPageRows.askFirstNote, tokens: tokens) {
                    HStack(spacing: 6) {
                        LockGlyph()
                            .stroke(Color(tokens.soft), style: StrokeStyle(lineWidth: DockMetrics.iconStroke * 13 / 24, lineCap: .round, lineJoin: .round))
                            .frame(width: 13, height: 13)
                        Text("Always on").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
                    }
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The switches of "Always allow", and the list of each machine.
private struct ApprovalsAlways: View {
    let tokens: StyleTokens
    @ObservedObject var feed: ApprovalsFeed
    let found: Set<String>?

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        if let hosts = feed.hosts {
            let switches = hosts.filter { found?.contains(ApprovalsPageRows.always($0.hostID)) ?? true }
            if found == nil {
                SettingsHeading(title: ApprovalsPageRows.alwaysHeading, tokens: tokens) { EmptyView() }
                if hosts.isEmpty {
                    ApprovalsQuiet(text: "No other machine yet: only agents on another machine ask to run a command on this Mac.", tokens: tokens)
                }
            }
            ForEach(Array(switches.enumerated()), id: \.element.hostID) { index, host in
                // The saved value, always. Off at any time; on only while that machine's agents may run commands here.
                let canChange = host.enabled || host.allowAlways
                let note =
                    !host.enabled
                    ? "Agents on \(host.name) do not run commands on this Mac now. Turn that on in the menu of \(host.name)."
                        + (host.allowAlways ? " Its list is used again once it is on." : "")
                    : (index == 0 && found == nil) || found != nil ? ApprovalsPageRows.alwaysNote : nil
                ApprovalsRow(label: "From \(host.name)", note: note, tokens: tokens) {
                    SettingsSwitch(on: host.allowAlways, label: "Always allow from \(host.name)") { feed.setAllowAlways($0, ofHost: host.hostID) }
                        .disabled(!canChange)
                        .opacity(canChange ? 1 : SettingsMetrics.offAlpha)
                }
            }
            ForEach(hosts.filter { $0.showsList && (found?.contains(ApprovalsPageRows.allowed($0.hostID)) ?? true) }, id: \.hostID) { host in
                SettingsHeading(title: ApprovalsPageRows.listHeading(host.name), tokens: tokens) {
                    if !host.entries.isEmpty {
                        Text(host.entries.count == 1 ? "1 command" : "\(host.entries.count) commands").foregroundStyle(mute).text(tokens, SettingsMetrics.noteFont)
                    }
                }
                if host.entries.isEmpty {
                    ApprovalsQuiet(text: "No command is always allowed. Every command asks first.", tokens: tokens)
                } else {
                    if !host.allowAlways {
                        ApprovalsQuiet(text: "Not used while “Always allow” is off for \(host.name).", tokens: tokens)
                    } else if host.isFull {
                        ApprovalsQuiet(text: "The list is full: a card offers no “Always” until a command is removed.", tokens: tokens)
                    }
                    // Keyed by the command and its folder: one entry of the list each.
                    ForEach(host.entries, id: \.key) { entry in
                        AllowedRow(entry: entry, tokens: tokens) { feed.remove(entry) }
                    }
                }
            }
            if found == nil, let error = feed.error {
                AgentsErrorLine(text: error, tokens: tokens)
            } else if found == nil, let command = feed.removedCommand {
                (Text("It asks again before ") + Text(command).font(tokens.mono(AgentsMetrics.monoFont - 0.5)) + Text("."))
                    .foregroundStyle(mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .padding(.top, AgentsMetrics.buttonSpacing)
            }
        } else if found == nil {
            SettingsHeading(title: "The “Always allow” button", tokens: tokens) { EmptyView() }
            ApprovalsQuiet(text: "The device tool is off: its allow list was not read.", tokens: tokens)
        }
    }
}

/// One command of the list: the command, its folder and since when, and "Remove".
private struct AllowedRow: View {
    let entry: DeviceAllowList.Entry
    let tokens: StyleTokens
    let remove: () -> Void

    private var since: String {
        let added = Date(timeIntervalSince1970: TimeInterval(entry.addedMs) / 1000)
        let sameYear = Calendar.current.isDate(added, equalTo: Date(), toGranularity: .year)
        return sameYear ? added.formatted(.dateTime.day().month(.abbreviated)) : added.formatted(.dateTime.day().month(.abbreviated).year())
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                // The command came from a host and runs here unattended: shown whole, wrapped and selectable, its
                // controls written out, never run by the page (card A952b).
                Text(DeviceRequests.escaped(entry.command))
                    .font(tokens.mono(AgentsMetrics.monoFont))
                    .foregroundStyle(Color(tokens.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .text(tokens, AgentsMetrics.monoFont, leading: SettingsMetrics.labelLeading)
                // Where it runs, whole too.
                Text("In \(ApprovalsPageRows.folder(entry.cwd)), since \(since)")
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .text(tokens, SettingsMetrics.descriptionFont, leading: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AgentsButton(title: "Remove", tokens: tokens, action: remove)
        }
        .padding(.vertical, AgentsMetrics.buttonSpacing)
    }
}

/// A row as the web's `SettingRow`: its label and what it does at the left, its control at the right; under the
/// label, why its last change failed (card A1203).
struct ApprovalsRow<Control: View>: View {
    let label: String
    var note: String?
    var error: String?
    let tokens: StyleTokens
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let note {
                    Text(note)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
                if let error {
                    AgentsErrorLine(text: error, tokens: tokens).frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// A quiet line where a list has nothing to show.
struct ApprovalsQuiet: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.mute(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, AgentsMetrics.fieldFont)
            .padding(.vertical, AgentsMetrics.buttonSpacing)
    }
}
