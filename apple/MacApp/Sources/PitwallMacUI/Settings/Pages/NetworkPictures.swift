import AppKit
import PitwallKit
import SwiftUI

// Part 20. The Network page of the pictures: `PitwallApp --fixture --settings
// --network <case>` draws charlot's tailnet as the page shows it, with no app
// and nothing sent: `tested` (each device after "Test all"), `testing` (the
// phone's test runs, the Mac mini's waits) and `fresh` (the list before any
// test). The parts are the page's own views.

public enum NetworkPictures {
    public enum Case: String, CaseIterable, Sendable {
        case tested, testing, fresh
    }

    static let hostID = "charlot"

    /// charlot's tailnet as on 27 Nov 2026, at `now`.
    static func state(_ kind: Case, now: Date) -> NetworkHostState {
        let ms = UInt64(now.timeIntervalSince1970 * 1000)
        func device(_ name: String, _ os: String, _ address: String, online: Bool, path: PWLinkPath = .unspecified, relay: String = "", apps: [String] = [])
            -> PWTailnetDevice
        {
            var device = PWTailnetDevice()
            device.name = name
            device.os = os
            device.address = address
            device.online = online
            device.path = path
            device.relay = relay
            device.apps = apps
            device.testable = !apps.isEmpty
            return device
        }
        func test(_ address: String, ping: UInt32, path: PWLinkPath, relay: String = "", down: UInt64 = 0, up: UInt64 = 0, rtt: UInt32 = 0, note: String = "", ago: UInt64)
            -> PWLinkTest
        {
            var test = PWLinkTest()
            test.address = address
            test.pingMs = ping
            test.path = path
            test.relay = relay
            test.downBps = down
            test.upBps = up
            test.appRttMs = rtt
            test.note = note
            test.testedMs = ms - ago * 1000
            return test
        }
        var phone = device("iphone181", "iOS", "100.75.197.11", online: true, path: .relay, relay: "par", apps: ["Marc\u{2019}s iPhone"])
        var laptop = device("marcs-macbook-pro-1", "macOS", "100.113.143.21", online: true, path: .direct, apps: ["MacBook Pro"])
        var mini = device("squires-mac-mini-1", "macOS", "100.103.209.24", online: true)
        let old = device("marcs-macbook-pro", "macOS", "100.64.33.36", online: false)
        let box = device("squires-mac-mini", "macOS", "100.77.224.122", online: false)
        var state = NetworkHostState()
        if kind != .fresh {
            laptop.last = test(laptop.address, ping: 8, path: .direct, down: 412_600_000, up: 96_300_000, rtt: 11, ago: 40)
            mini.last = test(mini.address, ping: 96, path: .relay, relay: "nyc", ago: 25)
        }
        if kind == .tested {
            phone.last = test(phone.address, ping: 21, path: .relay, relay: "par", down: 48_300_000, up: 12_100_000, rtt: 34, ago: 55)
        }
        if kind == .testing {
            state.testing = phone.address
            state.queue = [mini.address]
        }
        var tailnet = PWTailnet()
        tailnet.host = "charlot"
        tailnet.devices = [phone, laptop, mini, old, box]
        state.tailnet = tailnet
        return state
    }

    /// The Network page of the picture of `kind`.
    static func page(_ kind: Case) -> SettingsPage {
        SettingsPage(
            id: .network, label: "Network", glyph: .wifi, category: "Network",
            rows: { _ in [] },
            view: { model in
                let now = Date()
                let feed = NetworkFeed.sample([hostID: state(kind, now: now)])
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
