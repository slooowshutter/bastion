import AppKit
import BastionKit
import SwiftUI

// Part 20. The Network page of the pictures: `BastionApp --fixture --settings
// --network <case>` draws charlot's tailnet (`TailnetSample`) as the page
// shows it, with no app and nothing sent. The parts are the page's own views.

public enum NetworkPictures {
    public typealias Case = TailnetSample.Case

    static let hostID = "charlot"

    /// The Network page of the picture of `kind`.
    static func page(_ kind: Case) -> SettingsPage {
        SettingsPage(
            id: .network, label: "Network", glyph: .wifi, category: "Network",
            rows: { _ in [] },
            view: { model in
                let now = Date()
                let feed = NetworkFeed.sample([hostID: TailnetSample.speed(kind, now: now)])
                return AnyView(
                    SettingsPane(model: model, title: "Network", note: NetworkPageRows.note) {
                        VStack(alignment: .leading, spacing: 0) {
                            NetworkHostPart(feed: feed, hostID: hostID, name: "charlot", isReady: true, tokens: model.tokens, now: now)
                            NetworkFoot(tokens: model.tokens)
                        }
                    })
            },
            results: { _, _ in AnyView(EmptyView()) })
    }
}

extension SettingsWindowController {
    /// Part 20. The Settings window at the Network page of the picture of `sample` (a `NetworkPictures.Case` name) as a
    /// PNG, at `size` (the window's own when nil), with no window on the screen. Nil: no such sample.
    public static func networkPicture(style: StyleModel, sample: String, size: NSSize? = nil) throws -> Data? {
        guard let kind = NetworkPictures.Case(rawValue: sample) else { return nil }
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .network ? NetworkPictures.page(kind) : $0 } }
        let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .network
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return try controller.picture(size: size)
    }
}
