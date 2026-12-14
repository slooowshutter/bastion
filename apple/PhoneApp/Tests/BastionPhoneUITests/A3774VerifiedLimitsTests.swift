import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Observable private final class A3774Live {
    let now = Date()
    var generation = 1
    var epoch: UInt32 = 1
    var pairing = "home-mac"
    var owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
    }
    var extra: [BNOrganization] = []
    var reads = 0
    var replaceDuringRead = false

    var host: PhoneHost {
        var mac = NeedsYouChiefSample.host
        mac.record.id = "home"
        mac.record.firstHostID = pairing
        mac.row = nil
        mac.state = .ready
        mac.catchingUp = false
        mac.host.epoch = epoch
        mac.work.organizations = [owner] + extra
        return mac
    }

    var identity: PhoneModelSpendSource.ID {
        .init(machine: .init(recordID: host.id, hostID: pairing, connection: ObjectIdentifier(self),
                             generation: generation, epoch: epoch), epoch: epoch)
    }

    var sample: BNLimitSample {
        .with {
            $0.agent = "claude"
            $0.account = "Work"
            $0.standardWindow = "session"
            $0.tsMs = UInt64(now.timeIntervalSince1970 * 1000) - 1
            $0.resetsAtMs = UInt64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)
            $0.usedPercent = 35
        }
    }

    func source() -> PhoneUsageSource {
        let captured = identity
        var live = PhoneUsageSource(connectionID: captured.machine.connection, now: now,
                                    organizations: host.work.organizations, activeClaude: "Work",
                                    limits: { _ in await self.read() }, tokens: { _ in
            Issue.record("No token report here")
            return .init()
        })
        live.homeLimits = (captured, { self.identity == captured })
        return live
    }

    private func read() -> BNLimitSamples {
        reads += 1
        if replaceDuringRead { generation += 1 }
        return .with { $0.samples = [sample] }
    }

    func drawer() throws -> PhoneDrawerUsage {
        try #require(PhoneDrawerUsage(shown: true, hosts: [host], now: now) { _ in self.source() })
    }

    func report(_ samples: [BNLimitSample]) -> PhoneUsageReport {
        var report = PhoneUsageReport(limitOwners: host.work.organizations, limitSource: identity)
        report.read(.with { $0.samples = samples }, now: now, range: PhoneUsageRange(.today, now: now, timeZone: .gmt))
        return report
    }

    func windows(_ report: PhoneUsageReport) -> [PhoneUsageReport.Limit] {
        let live = source()
        return PhoneHomeUsageAccount.claudeRows(report, organizations: live.organizations, source: live).flatMap(\.windows)
    }
}

@MainActor @Test func a3774_ringAndSettingsUseOnlyTheSameConfirmedSessionAsHome() throws {
    let data = A3774Live()
    let drawer = try data.drawer()
    let sample = data.sample
    let valid = data.report([sample])
    #expect(drawer.reading(valid, now: data.now)?.used == 0.35)
    #expect(data.windows(valid).map(\.percent) == [35, nil])
    var missingPoint = valid
    missingPoint.limits[0].point = nil
    #expect(drawer.reading(missingPoint, now: data.now) == nil)
    #expect(data.windows(missingPoint).allSatisfy { $0.percent == nil })
    let precomputed = PhoneUsageReport(limits: missingPoint.limits)
    let pictures = PhoneHomeUsageAccount.claudeRows(precomputed, organizations: [data.owner])
    #expect(pictures.flatMap(\.windows).map(\.percent) == [35, nil])
    #expect(data.windows(precomputed).allSatisfy { $0.percent == nil })
    var disputed = sample
    disputed.usedPercent = 40
    var rejected = sample
    rejected.status = "rejected"
    var earlier = sample
    earlier.tsMs = 1
    var future = sample
    future.tsMs += 2
    var reset = sample
    reset.resetsAtMs = 0
    for samples in [[sample, disputed], [rejected], [earlier], [future], [reset]] {
        let report = data.report(samples)
        #expect(drawer.reading(report, now: data.now) == nil)
        #expect(data.windows(report).allSatisfy { $0.percent == nil })
        #expect(PhoneUsageWarning.homeAccounts(report, host: data.source()).flatMap(\.windows).allSatisfy { $0.percent == nil })
    }
    var replacement = data.owner
    replacement.accounts[0].accountID = BastionID.make()
    data.owner = replacement
    let changed = try data.drawer()
    #expect(changed.id != drawer.id && changed.reading(valid, now: data.now) == nil)
    #expect(data.windows(valid).allSatisfy { $0.percent == nil })
    replacement.organizationID = BastionID.make()
    replacement.accounts[0].accountID = BastionID.make()
    replacement.accounts[0].name = "WORK"
    data.extra = [replacement]
    let ambiguous = data.report([sample])
    #expect(try data.drawer().reading(ambiguous, now: data.now) == nil)
    #expect(data.windows(ambiguous).allSatisfy { $0.percent == nil })
}

@MainActor @Test func a3774_changedPairingEpochAndSessionInvalidateVisibleAndLateReadings() async throws {
    let data = A3774Live()
    let loader = PhoneUsageLoader()
    let drawer = try data.drawer()
    #expect(drawer.request.identity == data.identity)
    await loader.load(drawer.request, source: drawer.source)
    let report = try #require(loader.report)
    #expect(drawer.reading(report, now: data.now)?.used == 0.35)
    data.pairing = "new-mac"
    let paired = try data.drawer()
    #expect(drawer.reading(report, now: data.now) == nil && paired.id != drawer.id)
    #expect(paired.reading(report, now: data.now) == nil)
    #expect(data.windows(report).allSatisfy { $0.percent == nil })
    data.epoch += 1
    let next = try data.drawer()
    #expect(next.id != paired.id)
    data.replaceDuringRead = true
    await loader.load(next.request, source: next.source)
    #expect(loader.report == nil && data.reads == 2)
    let fresh = try data.drawer()
    #expect(fresh.id != next.id)
    await loader.load(next.request, source: next.source)
    #expect(loader.report == nil && data.reads == 2)
}

#if os(macOS)
@MainActor @Test func a3774_pressOpensTheDisplayedMacWithoutChangingChatOrHomeAndShowsOneRealOwner() async throws {
    let data = A3774Live()
    let home = data.host
    var office = home
    office.record.id = "office"
    office.record.firstHostID = "office-mac"
    let selection = PhoneDrawerPlace.workspace(recordID: office.id, workspaceID: "space", chatID: "chat")
    let hosts = [home, office]
    let display = PhoneDrawerValues(place: selection, accountName: "Studio", accountDetail: "Work",
                                    groupHosts: hosts.map { PhoneDrawerGroups($0, machine: $0.id, connection: nil) })
    let account = try data.drawer()
    var destination: PhoneRootSheet?
    let button = PhoneDrawerAccount(values: display, usage: account) {
        destination = display.settings(on: [office, home])
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: button, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func ring() -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "drawer.settings" }
    }
    await phoneEventually("verified drawer") { ring()?.object.accessibilityLabel?()?.contains("35 percent") == true }
    #expect(ring()?.press() == true)
    #expect(destination == .settings(recordID: home.id) && display.place == selection)
    #expect(display.settings(on: [office]) == nil)
    var changed = home
    changed.record.firstHostID = "replacement"
    #expect(display.settings(on: [changed, office]) == nil)
    guard case .settings(let selected) = destination else { Issue.record("Settings did not open"); return }
    let machines = [PhoneMachineRow(recordID: office.id, machine: .work, address: "office", link: .connected),
                    PhoneMachineRow(recordID: home.id, machine: .home, address: "home", link: .connected)]
    let active = office.id
    let dashboard = Binding<String?>(get: { active }, set: { _ in Issue.record("Dashboard selection changed") })
    let sheet = PhoneSettingsSheet(machines: machines, actions: .none, usageSource: { _ in nil },
                                    limitsSource: { id in
        #expect(id == home.id)
        return data.source()
    }, selectedID: selected) { EmptyView() }
        .environment(\.phoneUsageMachine, dashboard)
        .frame(width: PhoneTheme.Drawer.width)
    let (sheetWindow, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { sheetWindow.orderOut(nil) }
    func labels(_ id: String) -> [String] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == id }.compactMap { node in
            if let label = node.object.accessibilityLabel?(), !label.isEmpty { return label }
            let value = NSSelectorFromString("accessibilityValue")
            guard let object = node.object as? NSObject, object.responds(to: value) else { return nil }
            return object.perform(value)?.takeUnretainedValue() as? String
        }
    }
    await phoneEventually("actual limits in Settings") {
        labels("settings.accounts.window").contains { $0.contains("35% used") }
    }
    let profile = labels("settings.profile")
    #expect(profile.contains { $0.contains("Studio") && $0.contains("Home Mac") })
    #expect(data.reads == 2 && dashboard.wrappedValue == office.id)
    data.extra = [.with { $0.organizationID = BastionID.make(); $0.name = "Other" }]
    await phoneEventually("ambiguous profile and stale limits disappear") {
        labels("settings.profile").contains { $0.contains("Home Mac") && !$0.contains("Studio") }
            && labels("settings.accounts.window").contains { $0.contains("Not reported") }
    }
    #expect(!labels("settings.accounts.window").contains { $0.contains("35% used") })
    #expect(data.reads == 2)
}
#endif
