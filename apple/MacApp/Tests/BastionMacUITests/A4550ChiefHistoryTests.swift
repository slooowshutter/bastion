import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4550Mac: TransportDialer {
    let id = BastionID.make()
    let host = A35Host()

    func dial() async throws -> any Transport {
        Link(id: id, wire: try await A962bDialer(host: host).dial())
    }

    private struct Link: Transport {
        let id: String
        let wire: any Transport
        func close() async { await wire.close() }
        func send(_ frame: Data) async throws { try await wire.send(frame) }
        func receive() async throws -> Data? {
            guard let data = try await wire.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(data) else { return data }
            switch message.body {
            case .welcome:
                message.welcome.protocol = Limits.protocolVersion
                message.welcome.hostID = id
                message.welcome.os = "macos"
                message.welcome.hostTimeMs = UInt64(Date().addingTimeInterval(60).timeIntervalSince1970 * 1_000)
            case .resumeReset: message.resumeReset.epoch = 1
            default: return data
            }
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor
private struct A4550Visit {
    let app: AppModel
    let model: DashboardModel
    let work: NeedsYouWork
    let record: String
    let host: A35Host
    var history: NeedsYouChiefHistory { work.chiefHistory }

    static func run(layout: PageLayout = .classic, _ body: @MainActor (Self) async throws -> Void) async throws {
        try await withFixApp { app, dock in
            let mac = A4550Mac()
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = "alpine-record"
            record.name = "Alpine Mac"
            record.firstHostID = mac.id
            try await app.addHost(record)
            try await a35Until("the paired Mac is live") { app.hosts[record.id]?.state.epoch != nil }
            app.hosts[record.id]?.clockOffset = 60
            app.appIsActive = { true }
            dock.controller.attachDashboard()
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            model.clock = { a959Now }
            model.timeZone = .gmt
            model.layout = { layout }
            let work = NeedsYouWork(model: model, source: .app(app))
            NeedsYouWork.register(work, for: model)
            dock.controller.openDashboard(page: .needsYou, alone: true)
            try await a923Until("the Needs you visit") {
                dock.rootView.layoutSubtreeIfNeeded()
                return work.answerPlacement(in: model) != nil
            }
            try await body(Self(app: app, model: model, work: work, record: record.id, host: mac.host))
        }
    }

    func requests() async -> [BNReadChiefAnswers] {
        await host.commands.compactMap { request in
            switch request.body {
            case .readChiefAnswers(let target): return target
            case .answerChiefItem, .openChief, .reopenCurrentTest, .sendPrompt:
                Issue.record("The history is a read only")
                return nil
            default: return nil
            }
        }
    }

    func respond(_ outcomes: [BNChiefReceiptOutcome], cut: Bool = false) async {
        await host.set { command in
            guard case .readChiefAnswers(let target) = command.body else { return nil }
            var reply = BNChiefAnswers()
            reply.target = target
            reply.cut = cut
            reply.receipts = outcomes.enumerated().map { index, outcome in
                BNChiefReceipt.with {
                    $0.itemID = BastionID.make()
                    $0.answeredMs = target.toMs - 1 - UInt64(index + 1) * 60_000
                    $0.outcome = outcome
                }
            }
            return .chiefAnswers(reply)
        }
    }

    func wait() async throws {
        try await a35Until("the checked answers reached the same visit") {
            if case .checked = history.display?.status { return true }
            return false
        }
    }
}

@MainActor @Test(arguments: [PageLayout.notion, .classic])
func a4550_readsOneVerifiedMacOnlyAfterATapWithoutChangingTotals(_ layout: PageLayout) async throws {
    try await A4550Visit.run(layout: layout) { scene in
        let history = scene.history, before = scene.work.count, done = scene.work.doneToday
        let outcomes: [BNChiefReceiptOutcome] = [.questionAnswered, .looksRight, .somethingWrong, .works, .doesNotWork]
        await scene.respond(outcomes)
        history.open(true)
        let mac = try #require(history.choices.first)
        let button = try #require(await history.button(for: mac))
        #expect(history.choices.count == 1 && mac.name == "Alpine Mac")
        #expect(await scene.requests().isEmpty)
        history.check(button)
        history.check(button)
        #expect(history.display?.status == .checking)
        try await scene.wait()
        let requests = await scene.requests()
        try #require(requests.count == 1)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = UInt64(calendar.startOfDay(for: a959Now).timeIntervalSince1970 * 1_000)
        #expect(requests[0].fromMs == start + 60_000)
        #expect(requests[0].toMs == a959NowMs + 60_001)
        guard case .checked(let checked, let answers, let cut) = history.display?.status else {
            Issue.record("Missing report")
            return
        }
        #expect(!cut && checked == scene.model.clock(of: a959Now))
        #expect(answers.first?.time == scene.model.clock(of: a959Now.addingTimeInterval(-60)))
        #expect(answers.map(\.outcome) == ["Question answered", "Looks right", "Something is wrong", "Works", "Does not work"])
        #expect(scene.work.count == before && scene.work.doneToday == done && scene.model.page == .needsYou)
        scene.work.refresh()
        #expect(await scene.requests().count == 1)
        await scene.respond([])
        history.check(button)
        try await scene.wait()
        #expect(history.display?.status == .checked(time: checked, answers: [], cut: false))
        #expect(await scene.requests().count == 2)
    }
}

@MainActor @Test func a4550_latestOnlyAndAnErrorNeverLookEmptyOrShowPrivateDetails() async throws {
    try await A4550Visit.run { scene in
        let history = scene.history
        history.open(true)
        let mac = try #require(history.choices.first)
        let button = try #require(await history.button(for: mac))
        await scene.respond(Array(repeating: .looksRight, count: Limits.chiefAnswersMax), cut: true)
        history.check(button)
        try await scene.wait()
        guard case .checked(_, let answers, let cut) = history.display?.status else {
            Issue.record("Missing bounded list")
            return
        }
        #expect(cut && answers.count == Limits.chiefAnswersMax)
        await scene.host.set { _ in a35Error(.failedPrecondition, "Private diagnostic") }
        history.check(button)
        try await a35Until("safe unavailable state") { history.display?.status == .unavailable }
        history.close()
        history.open(true)
        history.check(button)
        #expect(history.display == nil)
        #expect(await scene.requests().count == 2)
    }
}

@MainActor @Test func a4550_unverifiedOrPrivateNamesAndUntrustedClocksCannotOfferReadButtons() async throws {
    try await A4550Visit.run { scene in
        let history = scene.history
        history.open(true)
        let original = try #require(scene.app.hosts[scene.record])
        let mac = try #require(history.choices.first)
        let button = try #require(await history.button(for: mac))
        for change: (inout AppModel.Host) -> Void in [
            { $0.record.name = "Unsafe\nName" },
            { $0.record.name = $0.welcomeHostID },
            { $0.record.firstHostID = BastionID.make() },
            { $0.verifiedClockOffset = nil },
            { $0.verifiedClockOffset = .infinity },
            { $0.toolSnapshotGeneration = nil }
        ] {
            var host = original
            change(&host)
            scene.app.hosts[scene.record] = host
            #expect(history.choices.isEmpty)
            history.check(button)
            #expect(history.display == nil)
            scene.app.hosts[scene.record] = original
        }
        #expect(await scene.requests().isEmpty)
    }
}

@MainActor @Test(arguments: ["dismiss", "visit", "day", "zone", "clock", "epoch", "filter", "project", "name", "lost"])
func a4550_aLateResponseCannotFollowAChangedScope(_ change: String) async throws {
    try await A4550Visit.run { scene in
        let history = scene.history
        await scene.respond([.works])
        await scene.host.hold { if case .readChiefAnswers = $0.body { true } else { false } }
        history.open(true)
        let mac = try #require(history.choices.first)
        let button = try #require(await history.button(for: mac))
        history.check(button)
        try await a35Until("the host is holding one read") { await scene.requests().count == 1 }
        switch change {
        case "dismiss": history.close()
        case "visit": scene.model.cameForward()
        case "day": scene.model.clock = { a959Now.addingTimeInterval(86_400) }
        case "zone": scene.model.timeZone = try #require(TimeZone(secondsFromGMT: 3_600))
        case "clock": scene.app.hosts[scene.record]?.clockOffset = 0
        case "epoch": scene.app.hosts[scene.record]?.state.epoch = 2
        case "filter": history.select(.test)
        case "project": scene.model.needsYou.projectID = .init(hostID: scene.record, projectID: BastionID.make())
        case "name": scene.app.hosts["rec-box"]?.record.name = "alpine mac"
        default: scene.app.hosts[scene.record]?.connectionState = .disconnected
        }
        #expect(history.display == nil)
        scene.work.refresh()
        await scene.host.release()
        history.check(button)
        #expect(history.display == nil && !history.choices.contains(mac))
        #expect(await scene.requests().count == 1)
    }
}
