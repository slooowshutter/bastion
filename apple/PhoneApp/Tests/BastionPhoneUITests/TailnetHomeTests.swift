import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func tailnetHome_cleanInstallShowsHomeBeforeTheTunnelConnects() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let model = phoneModel(folder, host: host, keys: MemoryDeviceKeys(), hasTailnet: { false })
    let flow = PairingFlow(phoneName: model.phoneName, actions: PhoneRoot.pairingActions(of: model))
    let access = PhoneHomeAccess(issuer: nil)
    PhoneRoot.began(model: model, flow: flow, access: access)
    await access.connect(model, flow: flow)
    #expect(access.status == .offline)
    #expect(PhoneRoot.liveScreen(model: model, flow: flow, access: access) == .workspaces)
    #expect(await host.dials == 0)
    #expect(try folder.pairing.load() == nil)
    await model.stop()
}

private let exampleInvitation = PairLink(host: "100.64.0.1", port: Limits.portStable, name: "home-mac", code: "K7QDM2XR9FTP")

@MainActor @Test func tailnetHome_reopensUnfinishedAccessAndStreamsWorkspacesWithoutSetup() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let issuer = PhoneHomeIssuer(invite: {
        await host.openOffer(code: exampleInvitation.code)
        return exampleInvitation
    }, confirm: { ip, device in
        #expect(ip == exampleInvitation.host)
        #expect(try folder.pairing.load()?.deviceID == device)
        try await host.answerPair(.allowed)
    })
    await host.set(snapshot: phoneSnapshot())
    let first = phoneModel(folder, host: host, keys: keys)
    first.firstLaunchFolder = folder.folder
    let firstFlow = PairingFlow(phoneName: first.phoneName, actions: PhoneRoot.pairingActions(of: first))
    let firstAccess = PhoneHomeAccess(issuer: issuer, defaults: defaults)
    PhoneRoot.began(model: first, flow: firstFlow, access: firstAccess)
    await firstAccess.connect(first, flow: firstFlow)
    await phoneEventually("request is awaiting the authorized Mac") { first.pairingState == .waiting }
    let id = try #require(folder.pairing.load()?.deviceID)
    firstAccess.follow(PhoneRoot.progress(of: first), model: first, flow: firstFlow)
    #expect(PhoneRoot.liveScreen(model: first, flow: firstFlow, access: firstAccess) == .workspaces)
    await first.stop()
    let reopened = phoneModel(folder, host: host, keys: keys)
    reopened.firstLaunchFolder = folder.folder
    let flow = PairingFlow(phoneName: reopened.phoneName, actions: PhoneRoot.pairingActions(of: reopened))
    let access = PhoneHomeAccess(issuer: issuer, defaults: defaults)
    PhoneRoot.began(model: reopened, flow: flow, access: access)
    #expect(PhoneRoot.liveScreen(model: reopened, flow: flow, access: access) == .workspaces)
    await phoneEventually("same request reconnects") { reopened.pairingState == .waiting }
    #expect(reopened.pairingRequest?.deviceID == id)
    await access.connect(reopened, flow: flow)
    await phoneEventually("Mac accepts the device") {
        if case .paired = reopened.pairingState { return true }
        return false
    }
    access.follow(PhoneRoot.progress(of: reopened), model: reopened, flow: flow)
    await phoneEventually("real workspace stream reaches Home") {
        reopened.hosts.first?.work.workspaces.first?.name == "Standings tie-break"
    }
    await access.connect(reopened, flow: flow)
    #expect(try folder.records.load().map(\.deviceID) == [id])
    #expect(try folder.pairing.load() == nil)
    #expect(!flow.isOpen)
    await reopened.stop()
}

@MainActor @Test func tailnetHome_manualSetupWinsOverALateInvitation() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let model = phoneModel(folder, host: host, keys: MemoryDeviceKeys())
    model.firstLaunchFolder = folder.folder
    let flow = PairingFlow(phoneName: model.phoneName, actions: PhoneRoot.pairingActions(of: model))
    flow.canReturnHome = true
    let issuer = PhoneHomeIssuer(invite: {
        await flow.openManualSetup()
        return exampleInvitation
    }, confirm: { _, _ in Issue.record("manual setup must not be approved") })
    let access = PhoneHomeAccess(issuer: issuer)
    PhoneRoot.began(model: model, flow: flow, access: access)
    await access.connect(model, flow: flow)
    #expect(PhoneRoot.liveScreen(model: model, flow: flow, access: access) == .pairing)
    flow.cancelTapped()
    #expect(PhoneRoot.liveScreen(model: model, flow: flow, access: access) == .workspaces)
    #expect(try folder.pairing.load() == nil)
    #expect(await host.dials == 0)
    await model.stop()
}

@MainActor @Test func tailnetHome_neverOverridesAnExplicitEmptyHostFile() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    try folder.records.save([])
    let host = PhoneTestHost()
    let model = phoneModel(folder, host: host, keys: MemoryDeviceKeys())
    model.firstLaunchFolder = folder.folder
    let flow = PairingFlow(phoneName: model.phoneName, actions: PhoneRoot.pairingActions(of: model))
    let issuer = PhoneHomeIssuer(invite: {
        Issue.record("must not request an invitation")
        return exampleInvitation
    }, confirm: { _, _ in Issue.record("must not confirm") })
    let access = PhoneHomeAccess(issuer: issuer)
    PhoneRoot.began(model: model, flow: flow, access: access)
    await access.connect(model, flow: flow)
    #expect(access.status == .unavailable)
    #expect(try folder.records.load().isEmpty)
    #expect(await host.dials == 0)
    await model.stop()
}

@Test func tailnetHome_onlyAnInvitationFromTheExpectedTailnetHost() throws {
    let bytes = Data("bastion://pair?v=1&host=100.64.0.1&port=\(Limits.portStable)&name=home-mac&code=\(exampleInvitation.code)".utf8)
    #expect(try PhoneHomeIssuer.invitation(bytes, from: "100.64.0.1") == exampleInvitation)
    #expect(throws: PhoneHomeIssuer.Failure.invalid) { try PhoneHomeIssuer.invitation(bytes, from: "100.64.0.2") }
    for ip in ["127.0.0.1", "192.168.1.1"] {
        let local = Data("bastion://pair?v=1&host=\(ip)&port=\(Limits.portStable)&name=home-mac&code=\(exampleInvitation.code)".utf8)
        #expect(throws: PhoneHomeIssuer.Failure.invalid) { try PhoneHomeIssuer.invitation(local, from: ip) }
    }
}
