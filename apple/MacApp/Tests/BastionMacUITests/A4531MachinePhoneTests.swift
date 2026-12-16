import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4531MachinePhoneTests {
    private let id = "rec-box"

    private func mount(_ app: AppModel, _ dock: DockAppHost, layout: PageLayout) async throws
        -> (DashboardController, DashboardMachinesSource)
    {
        try await a35Until("the paired Mac is ready") { WorkspaceMachineDefault(app).machine(for: id) != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        board.model.layout = { layout }
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: board.model)
        dock.controller.home.show(page: .machines)
        try await a35Until("Box in the Machines details panel") {
            board.view.layoutSubtreeIfNeeded()
            return source.load.state(for: id) == .closed
        }
        board.model.noteNeedsYouWindow(visible: true)
        return (board, source)
    }

    private func node(_ view: NSView, _ name: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let next = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == "dashboard.machines." + name { return next }
            nodes += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    @Test func a4531_bothLayoutsObserveOnlyCurrentBridgeStatus() async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        for layout in PageLayout.allCases {
            let phone = BNPhoneBridge.with {
                $0.name = "Travel"; $0.deviceID = BastionID.make(); $0.pairedMs = 1; $0.connected = true
                $0.capabilities = ["calendar"]
            }
            try await withFixApp(snapshot: .with { $0.phones = [phone] }) { app, dock in
                try await a35Until("the first Machines snapshot") { app.hosts[id]?.state.epoch != nil }
                app.hosts[id]?.welcomeOS = "macos"
                let (board, source) = try await mount(app, dock, layout: layout)
                let view = board.view
                view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 1160 : 360, height: 2100)
                @MainActor func words(_ key: String) -> String? {
                    guard let item = node(view, key) else { return nil }
                    let value: (() -> Any?)? = item.accessibilityValue
                    return value?() as? String ?? item.accessibilityLabel?()
                }
                try await a35Until("registered bridge with no device ID or capabilities") {
                    words("phone.0") == "Travel · Box · Bridge connected"
                }
                let preference = WorkspaceMachineDefault(app)
                let value = try #require(preference.machine(for: id)?.choice.value)
                try #require(preference.choose(value, in: app))
                if layout == .notion {
                    try await a35Until("the verified preference in the summary") {
                        words("summary") == "1 Mac connected · 0 agents at work · Preferred for new workspaces: Box"
                    }
                } else {
                    #expect(node(view, "summary") == nil)
                }
                var offline = phone
                offline.connected = false
                app.hosts[id]?.tools.apply(snapshot: .with { $0.phones = [offline] })
                app.render()
                try await a35Until("the subscription ended") { words("phone.0") == "Travel · Box · Bridge disconnected" }
                var duplicate = phone
                duplicate.name = "TRAVEL"
                duplicate.deviceID = BastionID.make()
                var unsafe = phone
                unsafe.name = "cat .env"
                unsafe.deviceID = BastionID.make()
                app.hosts[id]?.tools.apply(snapshot: .with { $0.phones = [phone, duplicate, unsafe] })
                app.render()
                try await a35Until("ambiguous and unsafe labels disappeared") { node(view, "phone.0") == nil }
                app.hosts[id]?.tools.apply(snapshot: .with { $0.phones = [phone] })
                app.hosts[id]?.connectionState = .disconnected
                #expect(DashboardMachinePhones(in: source).rows.isEmpty)
            }
        }
    }

    @Test func a4531_showMacRequiresCurrentVisitPairAndRegistration() async throws {
        let lab = A3997Fixture(kind: "string")
        try await withFixApp { app, dock in
            app.dialer = { _ in lab }
            var record = try #require(app.hosts[id]?.record)
            record.id = "rec-lab"
            record.name = "Studio"
            record.firstHostID = lab.hostID
            try await app.addHost(record)
            try await a35Until("both verified snapshots") { WorkspaceMachineDefault(app).choices.count == 3 }
            app.hosts[id]?.welcomeOS = "macos"
            app.hosts[record.id]?.welcomeOS = "macos"
            let phone = BNPhoneBridge.with { $0.name = "Travel"; $0.deviceID = BastionID.make(); $0.pairedMs = 1 }
            let tools = try #require(app.hosts[record.id]?.tools)
            tools.apply(snapshot: .with { $0.phones = [phone] })
            let (board, source) = try await mount(app, dock, layout: .classic)
            let visit = source.phoneVisit
            let choice = try #require(DashboardWorkspaceChoice(id, preference: WorkspaceMachineDefault(app), source: source))
            let phones = DashboardMachinePhones(in: source)
            let row = try #require(phones.rows.first)
            @MainActor func destination() -> String? {
                phones.destination(row, from: choice, in: source, visit: visit)
            }
            #expect(destination() == record.id)
            board.model.noteNeedsYouWindow(visible: false)
            #expect(destination() == nil)
            board.model.noteNeedsYouWindow(visible: true)
            app.hosts[record.id]?.record.deviceID = BastionID.make()
            #expect(destination() == nil)
            app.hosts[record.id]?.record = record
            tools.apply(snapshot: .init())
            #expect(destination() == nil)
            app.render()
            tools.apply(snapshot: .with { $0.phones = [phone] })
            app.render()
            #expect(destination() == nil)
            source.load.show(record.id, from: source)
            #expect(destination() == nil)
        }
    }
}
