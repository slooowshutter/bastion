import AppKit
import Combine
import PitwallKit
import SwiftUI

// Card A931. The Approvals page, the web's `ApprovalsSection` (v11-palette.tsx).
// Card A952: built. Its rows are those the Mac has:
// - "The “Always allow” button", one switch for each machine whose agents
//   may ask to run a command on this Mac: the device tool's "Allow 'Always'
//   for <host>" (CONTRACTS-4.md 14.2 rule 7; `DeviceRequests`), the same
//   switch as in that machine's menu. Off, its cards offer Run once and
//   Deny only, and its list is not used. Off at first, as the contract
//   says (14.2: both switches of the device tool are off by default); the
//   web's "on for the home host" is not followed: a command that runs on
//   this Mac with no question is the owner's choice, never a default.
// - "Always allowed on <host>": the commands that "Always" added for that
//   machine, kept on this Mac only (14.6; the host never sees the list),
//   each with its folder, since when, and "Remove".
// - "Settings that come with a project": "Ask before they run", always on.
//   The engine holds the hooks, MCP servers and allowed tools of a
//   repository's agent config until the owner's "Start anyway", once in
//   each workspace and again when the files change (CONTRACTS-5.md 5.10).
// Left out:
// - "On This Mac" of the web's switches: the Local engine has no device
//   tool (its own agents run here already; 14.2 rule 3), so no card of this
//   Mac asks.
// - "Send crash reports": the app sends no crash report (nothing in the app
//   or the engine collects or sends one).

extension SettingsPage {
    static let approvals = SettingsPage(
        id: .approvals, label: "Approvals", glyph: .shieldCheck, category: "Approvals",
        rows: { model in ApprovalsPageRows.rows(model.app.flatMap { ApprovalsFeed.of($0).hosts }) },
        view: { model in AnyView(ApprovalsPageView(model: model, feed: model.app.map(ApprovalsFeed.of))) },
        results: { model, found in
            AnyView(ApprovalsContent(tokens: model.tokens, feed: model.app.map(ApprovalsFeed.of), found: Set(found.map(\.id))))
        })
}

/// The rows of the page for the window's search and the command bar ("Approvals: Always allow on Home Mac").
enum ApprovalsPageRows {
    static let askFirst = "approvals.projectConfig"

    static func always(_ hostID: String) -> String { "approvals.always.\(hostID)" }
    static func allowed(_ hostID: String) -> String { "approvals.allowed.\(hostID)" }

    /// The words under the first switch, the web's.
    static let alwaysNote = "A command you always allow runs again in the same folder with no question. Each machine keeps its own list, and the engine never sees it."
    static let askFirstNote = "Hooks, MCP servers and allowed tools in a repository wait for your OK once in each workspace, and again when they change."

    @MainActor
    static func rows(_ hosts: [AppModel.AlwaysAllowFacts]?) -> [SettingsPage.Row] {
        let hosts = hosts ?? []
        let switches = hosts.map { host in
            SettingsPage.Row(
                id: always(host.hostID), label: "Always allow on \(host.name)", description: alwaysNote,
                keywords: "approval allow list button device tool run commands this mac")
        }
        let lists = hosts.filter(\.showsList).map { host in
            SettingsPage.Row(
                id: allowed(host.hostID), label: "Always allowed on \(host.name)",
                description: host.entries.isEmpty ? "No command is always allowed." : "\(host.entries.count) commands",
                keywords: "approval allow list remove commands")
        }
        return switches + lists + [
            SettingsPage.Row(
                id: askFirst, label: "Ask before they run", description: askFirstNote, keywords: "settings that come with a project hooks mcp config start anyway")
        ]
    }
}

extension AppModel.AlwaysAllowFacts {
    /// The page lists the commands of a host whose "Always" is on, or that has some.
    var showsList: Bool { allowAlways || !entries.isEmpty }
}

/// The device tool of the app's hosts, read again after each change of the app (its `onChange`).
@MainActor
final class ApprovalsFeed: ObservableObject {
    /// Nil: the allow list was not read, and the device tool is off.
    @Published private(set) var hosts: [AppModel.AlwaysAllowFacts]?
    /// "It asks again before <command>": what the last "Remove" did, the web's words.
    @Published private(set) var removed: String?
    /// The command of `removed`, as the page shows it.
    @Published private(set) var removedCommand: String?
    /// The reason the last "Remove" did nothing.
    @Published private(set) var error: String?
    private(set) weak var app: AppModel?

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

    func refresh() {
        let now = app?.alwaysAllow
        if now != hosts { hosts = now }
    }

    func setAllowAlways(_ on: Bool, ofHost hostID: String) {
        removed = nil
        removedCommand = nil
        error = nil
        app?.setAllowAlways(on, ofHost: hostID)
        refresh()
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
        refresh()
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

    var body: some View {
        SettingsPane(model: model, title: "Approvals") {
            ApprovalsContent(tokens: model.tokens, feed: feed, found: nil)
        }
    }
}

/// The page's rows; with `found`, only those, as the results of a search show them.
struct ApprovalsContent: View {
    let tokens: StyleTokens
    let feed: ApprovalsFeed?
    let found: Set<String>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let feed {
                ApprovalsAlways(tokens: tokens, feed: feed, found: found)
            } else if found == nil {
                SettingsHeading(title: "The “Always allow” button", tokens: tokens, first: true) { EmptyView() }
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
                SettingsHeading(title: "The “Always allow” button", tokens: tokens, first: true) { EmptyView() }
                if hosts.isEmpty {
                    ApprovalsQuiet(text: "No other machine yet: only agents on another machine ask to run a command on this Mac.", tokens: tokens)
                }
            }
            ForEach(Array(switches.enumerated()), id: \.element.hostID) { index, host in
                let note =
                    !host.enabled
                    ? "Agents on \(host.name) do not run commands on this Mac. Turn that on in the menu of \(host.name)."
                    : (index == 0 && found == nil) || found != nil ? ApprovalsPageRows.alwaysNote : nil
                ApprovalsRow(label: "On \(host.name)", note: note, tokens: tokens) {
                    SettingsSwitch(on: host.enabled && host.allowAlways, label: "Always allow on \(host.name)") { feed.setAllowAlways($0, ofHost: host.hostID) }
                        .disabled(!host.enabled)
                        .opacity(host.enabled ? 1 : SettingsMetrics.offAlpha)
                }
            }
            ForEach(hosts.filter { $0.showsList && (found?.contains(ApprovalsPageRows.allowed($0.hostID)) ?? true) }, id: \.hostID) { host in
                SettingsHeading(title: "Always allowed on \(host.name)", tokens: tokens) {
                    if !host.entries.isEmpty {
                        Text(host.entries.count == 1 ? "1 command" : "\(host.entries.count) commands").foregroundStyle(mute).text(tokens, SettingsMetrics.noteFont)
                    }
                }
                if host.entries.isEmpty {
                    ApprovalsQuiet(text: "No command is always allowed. Every command asks first.", tokens: tokens)
                } else {
                    if !host.allowAlways {
                        ApprovalsQuiet(text: "Not used while “Always allow” is off for \(host.name).", tokens: tokens)
                    }
                    ForEach(Array(host.entries.enumerated()), id: \.offset) { _, entry in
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
            SettingsHeading(title: "The “Always allow” button", tokens: tokens, first: true) { EmptyView() }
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
                // The command came from a host: shown as text, never run, its controls written out.
                Text(DeviceRequests.escaped(entry.command))
                    .font(tokens.mono(AgentsMetrics.monoFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: SettingsMetrics.labelLeading)
                Text("In \((entry.cwd as NSString).abbreviatingWithTildeInPath), since \(since)")
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .text(tokens, SettingsMetrics.descriptionFont, leading: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AgentsButton(title: "Remove", tokens: tokens, action: remove)
        }
        .padding(.vertical, AgentsMetrics.buttonSpacing)
    }
}

/// A row as the web's `SettingRow`: its label and what it does at the left, its control at the right.
private struct ApprovalsRow<Control: View>: View {
    let label: String
    var note: String?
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// A quiet line where a list has nothing to show.
private struct ApprovalsQuiet: View {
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
