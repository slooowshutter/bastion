import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class BuildOwner4251 {
    let host = A1803Host()
    var record = BastionID.make()
    var mac = BastionID.make()
    var generation = 1
    var available = true
    var hold = false
    var pending: CheckedContinuation<Void, Never>?

    var machine: PhoneMachineLink.ID? {
        guard available else { return nil }
        return .init(source: .init(recordID: record, hostID: mac, connection: ObjectIdentifier(self),
                                   generation: generation),
                     commandGeneration: generation, device: "phone", epoch: 1)
    }

    init() {
        host.answer = { body in
            guard case .startBuild(let request) = body else { return nil }
            return .ask(.with {
                $0.askID = request.askID
                $0.projectID = request.projectID
                $0.agent = request.agent
                $0.state = "starting"
            })
        }
    }

    func store(_ defaults: UserDefaults) -> XStore {
        var seam = host.seam
        seam.retryMachine = { self.machine }
        let run = seam.run
        seam.run = { body in
            let answer = try await run(body)
            if self.hold { await withCheckedContinuation { self.pending = $0 } }
            return answer
        }
        let videos = FileManager.default.temporaryDirectory.appendingPathComponent(BastionID.make(), isDirectory: true)
        let store = XStore(host: seam, defaults: defaults, videos: videos)
        store.selectHost(record)
        return store
    }
}

@MainActor private func build4251(_ store: XStore, _ project: String = "p-ide", _ agent: String = "codex") async throws {
    let choices = store.buildChoices
    let name = try #require(choices.projects.first { $0.id == project }?.name)
    let request = BuildRequest(source: .idea("idea"), projectID: project, agent: agent, note: "",
                               version: choices.version, projectName: name)
    try await store.startBuild(request, askID: BastionID.make())
}

@MainActor @Test func a4251_theSameProjectIDsStayWithTheirMacEvenWhenTheRecordIsReused() async throws {
    let suite = "a4251.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("p-ide", forKey: XStore.lastProject)
    defaults.set("codex", forKey: XStore.lastAgent)
    let owner = BuildOwner4251()
    let first = owner.mac
    let store = owner.store(defaults)
    let idea = BuildItSource.idea(id: "idea", title: "Teams in FitFight")
    func selected() -> String {
        let options = store.buildChoices
        return options.initialProject(named: options.namedProject(for: idea))
    }
    #expect(selected() == "p-fitfight" && store.buildChoices.agent == "claude")
    try await build4251(store)
    #expect(selected() == "p-ide" && store.buildChoices.agent == "codex")
    owner.mac = BastionID.make()
    let second = owner.mac
    #expect(selected() == "p-fitfight" && !store.buildChoices.rememberedProject)
    #expect(store.buildChoices.agent == "claude")
    try await build4251(store, "p-blend", "claude")
    owner.mac = first
    owner.generation += 1
    let restored = owner.store(defaults).buildChoices
    #expect(restored.project == "p-ide" && restored.agent == "codex")
    owner.mac = second
    #expect(selected() == "p-blend" && store.buildChoices.agent == "claude")
    owner.record = BastionID.make()
    owner.mac = first
    store.selectHost(owner.record)
    #expect(selected() == "p-ide" && store.buildChoices.agent == "codex")
    #expect(defaults.string(forKey: XStore.lastProject) == "p-ide")
    #expect(defaults.string(forKey: XStore.lastAgent) == "codex")
    #expect(owner.host.names == ["start_build", "start_build"])
}

@MainActor @Test func a4251_staleAcknowledgementCannotReplaceEitherMacOrNewGeneration() async throws {
    let suite = "a4251.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = BuildOwner4251()
    let store = owner.store(defaults)
    let first = owner.mac
    try await build4251(store)
    for replace in [true, false] {
        owner.hold = true
        let sent = Task { try await build4251(store, "p-fitfight", "claude") }
        await phoneEventually("Waiting for the previous connection’s reply") { owner.pending != nil }
        owner.hold = false
        if replace { owner.mac = BastionID.make() } else { owner.generation += 1 }
        owner.pending?.resume()
        owner.pending = nil
        try await sent.value
        if replace { #expect(!store.buildChoices.rememberedProject) }
        owner.mac = first
        #expect(store.buildChoices.project == "p-ide" && store.buildChoices.agent == "codex")
    }
}

@MainActor @Test func a4251_unavailableAmbiguousAndRefusedBuildsLeaveTheLastChoiceAlone() async throws {
    let suite = "a4251.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = BuildOwner4251()
    let store = owner.store(defaults)
    try await build4251(store)
    owner.host.ready = false
    #expect(!store.buildChoices.rememberedProject)
    owner.host.ready = true
    owner.available = false
    #expect(!store.buildChoices.rememberedProject && store.buildChoices.agent == "claude")
    try await build4251(store, "p-fitfight", "claude")
    owner.available = true
    store.selectHost(BastionID.make())
    #expect(!store.buildChoices.rememberedProject)
    try await build4251(store, "p-fitfight", "claude")
    store.selectHost(owner.record)
    owner.host.answer = { _ in a1803_error(.notFound, "Missing source") }
    await #expect(throws: IdeasError.refused("Missing source")) {
        try await build4251(store, "p-fitfight", "claude")
    }
    #expect(store.buildChoices.project == "p-ide" && store.buildChoices.agent == "codex")
    #expect(defaults.string(forKey: XStore.lastProject) == nil && defaults.string(forKey: XStore.lastAgent) == nil)
}
