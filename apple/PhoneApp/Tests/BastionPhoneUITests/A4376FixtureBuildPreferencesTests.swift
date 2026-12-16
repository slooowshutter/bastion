import Foundation
import Testing
import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4376_sampleChoicesAreInitialValuesForOnlyTheSampleMac() async throws {
    let name = "a4376.\(UUID().uuidString)"
    let suite = try #require(UserDefaults(suiteName: name))
    defer { suite.removePersistentDomain(forName: name) }
    suite.set("p-ide", forKey: XStore.lastProject)
    suite.set("codex", forKey: XStore.lastAgent)

    let host = A1803Host()
    func store(_ mac: String) -> XStore {
        var seam = host.seam
        seam.retryMachine = {
            .init(source: .init(recordID: FixtureHost.recordID, hostID: mac, connection: ObjectIdentifier(host), generation: 1),
                  commandGeneration: 1, device: "phone", epoch: 1)
        }
        let store = XStore(host: seam, defaults: suite)
        store.selectHost(FixtureHost.recordID)
        return store
    }

    let sample = store(FixtureHost.hostID)
    XStore.seedFixtureChoices(in: suite, arguments: [XStore.lastProject: "", XStore.lastAgent: 1])
    #expect(!sample.buildChoices.rememberedProject && sample.buildChoices.agent == "claude")
    XStore.seedFixtureChoices(in: suite, arguments: [XStore.lastProject: "p-ide", XStore.lastAgent: "codex"])
    #expect(sample.buildChoices.rememberedProject && sample.buildChoices.project == "p-ide")
    #expect(sample.buildChoices.agent == "codex")
    let other = store(BastionID.make())
    #expect(!other.buildChoices.rememberedProject && other.buildChoices.agent == "claude")

    host.answer = { body in
        guard case .startBuild(let request) = body else { return nil }
        return .ask(.with { $0.askID = request.askID; $0.state = "starting" })
    }
    let choice = BuildRequest(source: .idea("choice"), projectID: "p-blend", agent: "claude", note: "")
    try await sample.startBuild(choice, askID: BastionID.make())
    #expect(sample.buildChoices.project == "p-blend" && sample.buildChoices.agent == "claude")
    #expect(suite.string(forKey: XStore.lastProject) == "p-ide")
    #expect(suite.string(forKey: XStore.lastAgent) == "codex")
}
