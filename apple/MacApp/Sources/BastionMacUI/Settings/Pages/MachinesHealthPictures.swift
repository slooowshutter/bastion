import AppKit
import BastionKit
import SwiftUI

// Card A1903. The Machines page of the pictures: `BastionApp --fixture
// --settings --machines-health <case>` draws charlot as the page shows it in
// each state of `MachineHealthSample.Case` (healthy, sick with fseventsd,
// with no automatic login, restarting, back), with no app and nothing sent.
// The rows and the panels are the page's own views.

enum MachinesHealthPictures {
    static let hostID = "charlot"

    /// charlot, as its row says it: the Mac the app runs on in the healthy and login-off pictures (its settings have
    /// their buttons), a host over Tailscale in the others.
    static func entry(_ kind: MachineHealthSample.Case) -> (line: MachineEntry, isLocal: Bool) {
        let isLocal = kind == .healthy || kind == .loginOff
        let away = kind == .restarting
        let line = MachineEntry(
            id: hostID, name: "charlot", kind: "MacBook Pro", glyph: .laptop,
            detail: isLocal ? "macOS 26.1, Engine 0a0e1d32ab12, 6 workspaces" : "macOS 26.1, over Tailscale, Engine 0a0e1d32ab12, 6 workspaces",
            state: isLocal ? .runningHere : away ? .notConnected("The host does not answer.") : .connected)
        return (line, isLocal)
    }

    /// The feed of the picture of `kind`, at `now`.
    @MainActor
    static func feed(_ kind: MachineHealthSample.Case, now: Date = Date()) -> MachinesHealthFeed {
        var state = MachineHealthState()
        state.health = MachineHealthSample.health(kind == .back ? .back : kind, now: now)
        state.track = MachineHealthSample.track(kind, now: now)
        let feed = MachinesHealthFeed.sample([hostID: state])
        feed.clock = { now }
        return feed
    }

    /// The Machines page of the picture of `kind`.
    static func page(_ kind: MachineHealthSample.Case) -> SettingsPage {
        SettingsPage(
            id: .machines, label: "Machines", glyph: .laptop, category: "Machines",
            rows: { _ in [] },
            view: { model in
                AnyView(SettingsPane(model: model, title: "Machines") { MachinesHealthPicture(model: model, kind: kind, feed: feed(kind)) })
            },
            results: { _, _ in AnyView(EmptyView()) })
    }
}

private struct MachinesHealthPicture: View {
    @ObservedObject var model: SettingsModel
    let kind: MachineHealthSample.Case
    let feed: MachinesHealthFeed

    var body: some View {
        let tokens = model.tokens
        let (line, isLocal) = MachinesHealthPictures.entry(kind)
        VStack(alignment: .leading, spacing: 0) {
            MachineRowView(tokens: tokens, line: line) { _ in }
            MachineHealthPanel(
                feed: feed, hostID: line.id, name: line.name, isLocal: isLocal, isReady: kind != .restarting, tokens: tokens)
        }
    }
}

extension SettingsWindowController {
    /// Card A1903. The Settings window at the Machines page of the picture of `sample` (a `MachineHealthSample.Case`
    /// name) as a PNG, at `size` (the window's own when nil), with no window on the screen. Nil: no such sample.
    public static func machinesHealthPicture(style: StyleModel, sample: String, size: NSSize? = nil) throws -> Data? {
        guard let kind = MachineHealthSample.Case(rawValue: sample) else { return nil }
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .machines ? MachinesHealthPictures.page(kind) : $0 } }
        let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .machines
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return try controller.picture(size: size)
    }
}
