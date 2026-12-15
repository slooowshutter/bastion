#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

// Keep the buttons on screen while the backing selection or connection changes.
@MainActor private final class A4256Home {
    let now = Date()
    var selected: String? = "office"
    var paired = "office-mac"
    var generation = 1
    var connected = true
    var account = "work"
    var expiredWeek = false
    var reads: [String] = []
    var opened: [String?] = []

    func card(shown: Bool = true) -> some View {
        let machines = [
            PhoneMachineRow(recordID: "home", machine: .home, address: "home", link: .connected),
            PhoneMachineRow(recordID: "office", machine: .work, address: "office", link: .connected),
        ]
        return PhoneHomeUsage(machines: machines, shown: shown, source: source,
                              settings: { self.opened.append(self.selected) })
            .environment(\.phoneUsageMachine, Binding(get: { self.selected }, set: { self.selected = $0 }))
            .frame(width: 320)
    }

    private func source(_ record: String) -> PhoneUsageSource? {
        guard connected else { return nil }
        let id = PhoneModelSpendSource.ID(
            machine: .init(recordID: record, hostID: paired, connection: ObjectIdentifier(self),
                           generation: generation, epoch: 1), epoch: 1)
        let owner = BNOrganization.with {
            $0.organizationID = "studio"
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = account; $0.agent = "claude"; $0.name = "Work" }]
        }
        var host = PhoneUsageSource(
            connectionID: id.machine.connection, now: now, organizations: [owner], activeClaude: "Work",
            limits: { _ in await self.read(record) },
            tokens: { _ in Issue.record("Opening Settings must not request tokens"); return .init() })
        host.homeLimits = (id, { self.connected && self.generation == id.machine.generation })
        return host
    }

    private func read(_ record: String) -> BNLimitSamples {
        reads.append(record)
        let session = BNLimitSample.with {
            $0.agent = "claude"
            $0.account = "Work"
            $0.standardWindow = "session"
            $0.tsMs = UInt64(now.timeIntervalSince1970 * 1000) - 1
            $0.resetsAtMs = UInt64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)
            $0.usedPercent = 21
        }
        var week = session
        week.standardWindow = "weekly_all"
        week.usedPercent = 38
        if expiredWeek { week.resetsAtMs = session.tsMs }
        return .with { $0.samples = [session, week] }
    }
}

@MainActor @Test func a4256_fourExplicitActionsStayWithTheDisplayedMac() async throws {
    let home = A4256Home()
    let (window, view) = PhoneSnapshot.laidOutView(of: home.card(), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    #expect(!window.isVisible)
    func nodes(_ name: String) -> [A3012Node] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == "home.usage." + name }
    }
    await phoneEventually("verified session and week") { nodes("window").count == 2 }
    let top = try #require(nodes("settings").first)
    let heading = try #require(nodes("account").first)
    let session = try #require(nodes("window").first { $0.object.accessibilityLabel?()?.contains("79% left") == true })
    let week = try #require(nodes("window").first { $0.object.accessibilityLabel?()?.contains("62% left") == true })
    let buttons = [top, heading, session, week]
    #expect(home.opened.isEmpty && nodes("account").count == 1)
    for button in buttons { #expect(button.press()) }
    #expect(home.opened == ["office", "office", "office", "office"])
    home.opened.removeAll()
    func reject() {
        for button in buttons { _ = button.press() }
        #expect(home.opened.isEmpty)
    }
    home.selected = "home"
    reject()
    home.selected = "office"
    home.paired = "replacement"
    reject()
    home.paired = "office-mac"
    home.connected = false
    reject()
    home.connected = true
    home.account = "new-work"
    reject()
    home.account = "work"
    home.generation += 1
    reject()
    #expect(home.selected == "office" && home.reads == ["office"])
}

@MainActor @Test func a4256_expiredWeekAndHiddenHomeCannotOpenSettings() async throws {
    let home = A4256Home()
    home.expiredWeek = true
    let (window, view) = PhoneSnapshot.laidOutView(of: home.card(), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func windows() -> [A3012Node] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == "home.usage.window" }
    }
    await phoneEventually("one current session, one expired week") { windows().count == 2 }
    for node in windows() { _ = node.press() }
    #expect(home.opened == ["office"])
    let (hidden, page) = PhoneSnapshot.laidOutView(of: home.card(shown: false), dynamicTypeSize: .large)
    defer { hidden.orderOut(nil) }
    let nodes = a3012Nodes(page)
    #expect(!nodes.contains { $0.id == "home.usage.account" || $0.id == "home.usage.window" })
    _ = nodes.first { $0.id == "home.usage.settings" }?.press()
    #expect(home.opened == ["office"] && home.reads == ["office"])
}
#endif
