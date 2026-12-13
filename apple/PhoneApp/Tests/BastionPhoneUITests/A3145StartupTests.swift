#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor @Observable
private final class StartupUsageHosts {
    var secondReady = false
    var reads: [String] = []

    func limits(_ id: String) -> BNLimitSamples {
        reads.append(id)
        return BNLimitSamples()
    }
}

private struct StartupUsageView: View {
    let hosts: StartupUsageHosts

    var body: some View {
        PhoneHomeUsage(
            machines: [
                PhoneMachineRow(recordID: "one", machine: .home, address: "", link: .connecting),
                PhoneMachineRow(recordID: "two", machine: .work, address: "", link: hosts.secondReady ? .connected : .connecting),
            ],
            shown: true,
            source: { id in
                PhoneUsageSource(now: Date(), limits: { _ in await hosts.limits(id) }, tokens: { _ in
                    Issue.record("Unexpected token report")
                    return BNUsageReport()
                })
            },
            settings: {})
    }
}

@MainActor @Test func a3145_usageWaitsForTheFirstAvailableMacAtLaunch() async {
    let hosts = StartupUsageHosts()
    let (window, view) = PhoneSnapshot.laidOutView(of: StartupUsageView(hosts: hosts), dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    await phoneEventually("No machine is ready yet") {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).contains { $0.id == "home.usage.note" }
    }
    #expect(hosts.reads.isEmpty)
    hosts.secondReady = true
    await phoneEventually("The second Mac answers first") {
        view.layoutSubtreeIfNeeded()
        return hosts.reads == ["two"]
    }
}
#endif
