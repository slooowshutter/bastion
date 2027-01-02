import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
import SwiftUI
#endif

@Test func tailnetHome_phoneBuildCarriesBothDeploymentInputs() throws {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: source.appendingPathComponent("Info.plist"))
    let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    let home = try #require(plist?["BastionHome"] as? [String: String])
    #expect(home == ["Endpoint": "$(BASTION_HOME_ENDPOINT)", "CertificateSHA256": "$(BASTION_HOME_CERTIFICATE_SHA256)"])
}

@MainActor @Test func tailnetHome_noIssuerDoesNotReportAMacRefusal() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let model = phoneModel(folder, host: host, keys: MemoryDeviceKeys())
    model.firstLaunchFolder = folder.folder
    let flow = PairingFlow(phoneName: model.phoneName, actions: PhoneRoot.pairingActions(of: model))
    let access = PhoneHomeAccess(issuer: nil)
    PhoneRoot.began(model: model, flow: flow, access: access)
    await access.connect(model, flow: flow)
    let card = try #require(access.connection(model, flow: flow))
    #expect(card.status == .unavailable)
    #expect(card.status.detail.contains("Add a phone"))
    #expect(await host.dials == 0)
    #if os(macOS)
    let frame = NSRect(origin: .zero, size: PhoneSnapshot.points)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let root = NSHostingView(rootView: card)
    window.contentView = root
    root.frame = frame
    defer { window.orderOut(nil) }
    root.layoutSubtreeIfNeeded()
    let nodes = a3012Nodes(root)
    #expect(nodes.contains { $0.id == "home.connection.title" })
    let options = try #require(nodes.first { $0.id == "home.connection.options" })
    #expect(options.press())
    #else
    card.manual?()
    #endif
    #expect(flow.isOpen)
    await model.stop()
}

@MainActor @Test func tailnetHome_updateWithoutTheTemporaryIssuerKeepsItsPairedMac() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    await host.set(snapshot: phoneSnapshot())
    let issuer = PhoneHomeIssuer(invite: {
        let link = try PhoneHomeIssuer.invitation(Data(a709_link.utf8), from: "100.64.0.1")
        await host.openOffer(code: link.code)
        return link
    }, confirm: { _, _ in try await host.answerPair(.allowed) })
    let first = phoneModel(folder, host: host, keys: keys)
    first.firstLaunchFolder = folder.folder
    let setup = PairingFlow(phoneName: first.phoneName, actions: PhoneRoot.pairingActions(of: first))
    let automatic = PhoneHomeAccess(issuer: issuer, defaults: defaults)
    PhoneRoot.began(model: first, flow: setup, access: automatic)
    await automatic.connect(first, flow: setup)
    await phoneEventually("automatic pairing reaches the Mac") { first.pairingState == .waiting }
    let device = try #require(first.pairingRequest?.deviceID)
    await automatic.connect(first, flow: setup)
    await phoneEventually("the Mac approves the phone") {
        if case .paired = first.pairingState { return true }
        return false
    }
    automatic.follow(PhoneRoot.progress(of: first), model: first, flow: setup)
    await first.stop()

    let next = phoneModel(folder, host: host, keys: keys)
    next.firstLaunchFolder = folder.folder
    let flow = PairingFlow(phoneName: next.phoneName, actions: PhoneRoot.pairingActions(of: next))
    let access = PhoneHomeAccess(issuer: nil, defaults: defaults)
    PhoneRoot.began(model: next, flow: flow, access: access)
    await access.connect(next, flow: flow)
    await phoneEventually("the saved Mac streams workspaces on the next launch") {
        next.hosts.first?.work.workspaces.first?.name == "Standings tie-break"
    }
    #expect(next.hosts.map(\.record.deviceID) == [device])
    #expect(try folder.pairing.load() == nil)
    #expect(access.connection(next, flow: flow) == nil)
    #expect(!flow.isOpen)
    await next.stop()
}
