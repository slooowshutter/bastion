import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func openingHost() -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = "office"
    mac.record.firstHostID = "office-host"
    mac.record.deviceID = "paired-device"
    mac.host.epoch = 1
    var space = BNWorkspace()
    space.workspaceID = "notes"
    space.state = .ready
    mac.work.workspaces = [space]
    return mac
}

@MainActor @Test func a3700_homeNeverRestoresAndLastChatWaitsOnceForTheOriginalPair() {
    let saved = "office\nnotes"
    let mac = openingHost()
    var connecting = mac
    connecting.state = .connecting
    var home = PhoneOpening()
    home.begin(home: true, saved: saved, hosts: [connecting])
    #expect(!home.pending)
    home.begin(home: false, saved: saved, hosts: [mac])
    #expect(home.decision([mac]) == nil)
    var last = PhoneOpening()
    last.begin(home: false, saved: saved, hosts: [connecting])
    #expect(last.pending && last.decision([connecting]) == nil)
    var catchingUp = mac
    catchingUp.catchingUp = true
    #expect(last.decision([catchingUp]) == nil)
    #expect(last.decision([mac]) == .restore(.chat(recordID: "office", workspaceID: "notes")))
    last.cancel()
    #expect(last.decision([mac]) == nil)

    for bad in ["", "office", "office\n", "\nnotes", "office\nnotes\nextra", "elsewhere\nnotes"] {
        #expect(PhoneRoot.lastChatRoute(bad, hosts: [mac]) == nil)
    }
    var duplicate = mac
    duplicate.record.id = "second-record"
    #expect(PhoneRoot.lastChatRoute(saved, hosts: [mac, duplicate]) == nil)
    duplicate.record.firstHostID = "second-host"
    #expect(PhoneRoot.lastChatRoute(saved, hosts: [duplicate, mac]) == .chat(recordID: "office", workspaceID: "notes"))
    #expect(PhoneRoot.lastChatRoute(saved, hosts: [mac, mac]) == nil)
}

@MainActor @Test func a3700_replacementsClosedWorkspacesAndUserIntentPreventLateNavigation() {
    let mac = openingHost()
    var pending = PhoneOpening()
    pending.begin(home: false, saved: "office\nnotes", hosts: [mac])
    let mutations: [(inout PhoneHost) -> Void] = [
        { $0.record.firstHostID = "other" }, { $0.record.deviceID = "other" }, { $0.host.epoch = nil },
        { $0.row = .unreachable }, { $0.state = .unverified }, { $0.state = .keyMissing },
        { $0.work.workspaces = [] }, { $0.work.workspaces[0].state = .archived },
        { $0.work.workspaces[0].state = .restoring }, { $0.work.workspaces[0].state = .failed },
        { $0.work.workspaces += mac.work.workspaces }
    ]
    for mutate in mutations {
        var changed = mac
        mutate(&changed)
        #expect(pending.decision([changed]) == .home)
    }
    #expect(pending.decision([]) == .home)
    #expect(pending.decision([mac], onHome: false) == .home)
    #expect(pending.decision([mac], drafting: true) == .home)
    #expect(pending.decision([mac], sheet: true) == .home)
    #expect(pending.decision([mac], notification: true) == .home)
    var link = PhoneOpening()
    link.cancel()
    link.begin(home: false, saved: "office\nnotes", hosts: [mac])
    #expect(!link.pending)
}

#if os(macOS)
@MainActor @Test func a3700_homeInteractionCancelsWaitingAndSettingsExposesOneOpeningMenu() throws {
    let mac = openingHost()
    var pending = PhoneOpening()
    pending.begin(home: false, saved: "office\nnotes", hosts: [mac])
    let home = PhoneHomeScreen(values: PhoneDrawerSample.home,
                               actions: PhoneHomeActions(interacted: { pending.cancel() }))
    let (screen, root) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: .large)
    defer { screen.orderOut(nil) }
    let agents = try #require(a3012Nodes(root).first { $0.id == "home.agents" })
    #expect(agents.press())
    #expect(!pending.pending)
    #expect(pending.decision([mac]) == nil)

    let settings = PhoneSettingsSheet(machines: [], actions: .none, usageSource: { _ in nil },
                                       limitsSource: { _ in nil }) { EmptyView() }
        .frame(width: 320)
    let size = PhoneTheme.largestTextSize
    let picture = try PhoneSnapshot.png(drawing: settings, dynamicTypeSize: size)
    Attachment.record(picture, named: "a3700-opening-large.png")
    let (window, view) = PhoneSnapshot.laidOutView(of: settings, dynamicTypeSize: size)
    defer { window.orderOut(nil) }
    let controls = a3012Nodes(view).filter { $0.id == "settings.opening" }
    #expect(controls.count == 1)
    let control = try #require(controls.first)
    #expect(control.object.accessibilityLabel?()?.contains("Open on") == true)
}
#endif
