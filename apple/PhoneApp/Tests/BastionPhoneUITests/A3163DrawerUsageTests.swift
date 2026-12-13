import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3163Now = Date(timeIntervalSince1970: 1_795_000_000)

@MainActor private func a3163Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.row = nil
    host.state = .ready
    host.catchingUp = false
    host.work.organizations = [.with {
        $0.organizationID = "studio"
        $0.name = "Studio"
        $0.accounts = [.with { $0.accountID = "first"; $0.agent = "codex"; $0.name = "work" }]
    }]
    return host
}

private func a3163Sample(_ used: Double) -> BNLimitSample {
    .with {
        $0.agent = "codex"
        $0.account = "work"
        $0.standardWindow = "session"
        $0.tsMs = 1_794_999_000_000
        $0.resetsAtMs = 1_795_000_100_000
        $0.usedPercent = used
    }
}

private func a3163Source(
    _ host: PhoneHost, limits: @escaping @Sendable () async -> BNLimitSamples = { BNLimitSamples() }
) -> PhoneUsageSource {
    PhoneUsageSource(
        now: a3163Now, organizations: host.work.organizations,
        limits: { _ in await limits() },
        tokens: { _ in
            Issue.record("The drawer must not query tokens")
            return BNUsageReport()
        })
}

@MainActor @Test func a3163_onlyFreshSessionOfTheDisplayedVendorAndAccount() throws {
    let host = a3163Host("home")
    let local = a3163Now.addingTimeInterval(-30)
    let usage = try #require(PhoneDrawerUsage(shown: true, hosts: [host], now: local) { _ in a3163Source(host) })
    #expect(usage.request.recordID == host.id && usage.request.period == nil)
    var weekly = a3163Sample(10)
    weekly.standardWindow = "weekly_all"
    var other = a3163Sample(50)
    other.account = "other"
    var claude = a3163Sample(80)
    claude.agent = "claude"
    func report(_ sample: BNLimitSample) -> PhoneUsageReport {
        var result = PhoneUsageReport()
        result.read(.with { $0.samples = [sample, weekly, other, claude] }, now: a3163Now)
        return result
    }
    let valid = report(a3163Sample(87))
    let reading = try #require(usage.reading(valid, now: local))
    #expect(reading.used == 0.87 && reading.reset == local.addingTimeInterval(100))
    #expect(usage.reading(valid, now: reading.reset) == nil)
    #expect(usage.reading(report(a3163Sample(0)), now: local)?.used == 0)
    #expect(usage.reading(report(a3163Sample(.infinity)), now: local) == nil)
    #expect(usage.reading(report(weekly), now: local) == nil)
    var unknown = a3163Sample(4)
    unknown.clearUsedPercent()
    #expect(usage.reading(report(unknown), now: local) == nil)
    var unconfirmed = a3163Sample(4)
    unconfirmed.resetsAtMs = 0
    #expect(usage.reading(report(unconfirmed), now: local) == nil)
    unconfirmed.resetsAtMs = unconfirmed.tsMs
    #expect(usage.reading(report(unconfirmed), now: local) == nil)
    var incomplete = valid
    incomplete.limitsCut = true
    #expect(usage.reading(incomplete, now: local) == nil)
    #expect(usage.reading(nil, now: local) == nil)
}

@MainActor @Test func a3163_doesNotSubstituteAnotherMacOrGuessAnAccount() throws {
    var home = a3163Host("home")
    let work = a3163Host("office")
    var requests: [String] = []
    func selection(_ shown: Bool) -> PhoneDrawerUsage? {
        PhoneDrawerUsage(shown: shown, hosts: [home, work]) { id in
            requests.append(id)
            return a3163Source(home)
        }
    }
    let first = try #require(selection(true))
    #expect(requests == ["home"])
    #expect(selection(false) == nil)
    home.state = .disconnected
    #expect(selection(true) == nil)
    home.state = .ready
    home.catchingUp = true
    #expect(selection(true) == nil)
    home.catchingUp = false
    home.work.organizations += work.work.organizations
    #expect(selection(true) == nil)
    home.work.organizations.removeLast()
    home.work.organizations[0].accounts = []
    #expect(selection(true) == nil && requests == ["home"])
    home = a3163Host("home")
    home.work.organizations[0].accounts[0].accountID = "replacement"
    let replacement = try #require(selection(true))
    #expect(replacement.id != first.id)
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3163DrawerState {
    var hosts = [a3163Host("home"), a3163Host("office")]
    var open = false
    var count = 0
    var requests: [String] = []
    var settings = 0
    var machines = 0
    let resume = AsyncStream<Void>.makeStream()

    func read(_ id: String) async -> BNLimitSamples {
        requests.append(id)
        if requests.count == 1 { for await _ in resume.stream {} }
        return .with { $0.samples = [a3163Sample(id == "home" ? 13 : 87)] }
    }
}

private struct A3163Drawer: View {
    let state: A3163DrawerState

    var body: some View {
        let account = PhoneRoot.drawerAccount(hosts: state.hosts)
        PhoneDrawer(
            values: .init(needsYou: state.count, accountName: account.name, accountDetail: account.detail),
            actions: .init(openSettings: { state.settings += 1 }, openMachines: { state.machines += 1 }),
            usage: PhoneDrawerUsage(shown: state.open, hosts: state.hosts) { id in
                guard let host = state.hosts.first(where: { $0.id == id }) else { return nil }
                return a3163Source(host) { await state.read(id) }
            })
            .frame(width: PhoneTheme.Drawer.width)
    }
}

@MainActor @Test func a3163_drawerCancelsOnCloseAndLoadsOnlyOncePerIdentity() async {
    let state = A3163DrawerState()
    let (window, view) = PhoneSnapshot.laidOutView(of: A3163Drawer(state: state), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    func button(_ name: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "drawer." + name }
    }
    func label() -> String {
        let text = button("settings")?.object.accessibilityLabel?() ?? nil
        return text ?? ""
    }
    await phoneEventually("closed drawer has no request") { label().contains("Studio") }
    #expect(state.requests.isEmpty)
    state.open = true
    await phoneEventually("first request held") { state.requests == ["home"] }
    state.open = false
    state.hosts.reverse()
    await Task.yield()
    state.resume.continuation.finish()
    #expect(!label().contains("percent"))
    state.open = true
    await phoneEventually("the second Mac owns the visible window") { label().contains("87 percent of the 5-hour window used") }
    state.count += 1
    await Task.yield()
    #expect(label().contains("87 percent") && state.requests == ["home", "office"])
    #expect(button("settings")?.press() == true && button("machines")?.press() == true)
    await phoneEventually("both drawer buttons still work") { state.settings == 1 && state.machines == 1 }
    state.hosts[0].state = .disconnected
    await phoneEventually("disconnect removes the ring") { !label().contains("percent") }
    #expect(state.requests == ["home", "office"])
}
#endif
