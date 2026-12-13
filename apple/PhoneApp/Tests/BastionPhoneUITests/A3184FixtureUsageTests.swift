import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3184_limitsAndWorkspaceTotalsComeThroughThePairedFixture() async throws {
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let world = FixtureWorld(now: now)
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let record = FixtureHost.recordID
    await phoneEventually("ready for limits") { PhoneUsageSource.live(recordID: record, model: model, home: true) != nil }
    let connection = try #require(model.connection(ofRecord: record))
    var source = try #require(PhoneUsageSource.live(recordID: record, model: model, home: true))
    source.now = now
    let loader = PhoneUsageLoader()
    await loader.load(.init(recordID: record, period: nil, connectionID: source.connectionID), source: source, timeZone: .gmt)
    let home = try #require(loader.report)
    #expect(home.limitsError == nil && home.limits.count == 2 && !home.limitsCut)
    let row = try #require(PhoneHomeUsageAccount.claudeRows(home, organizations: source.organizations).first)
    #expect(row.title == "Claude account b" && row.organization == PhoneSample.organization)
    #expect(row.windows.map(\.percent) == [21, 38])
    let reset = try #require(row.windows.first?.reset)
    #expect(reset > now && reset < (row.windows.last?.reset ?? now))
    #expect(PhoneHomeUsageMeter(limit: try #require(row.windows.first), now: reset).reading == "Awaiting update")

    let snapshot = await world.hostState().snapshot
    let chat = try #require(snapshot.chats.first { $0.chatID == PhoneChatSample.tabs.first?.id })
    #expect(chat.account == row.title)
    let at = chat.activeMs
    var history = BNLimitHistory()
    history.account = chat.account
    history.fromMs = at
    history.toMs = at + 1
    history.bucketMs = .max
    let answer = try await connection.run(.limitHistory(history))
    #expect(answer.limitSamples.samples.map(\.window) == ["five_hour", "seven_day"])
    history.account = "different"
    let other = try await connection.run(.limitHistory(history))
    #expect(other.limitSamples.samples.isEmpty)
    #expect(try await connection.limitHistory(fromMs: 0, toMs: at).samples.isEmpty)

    var detail = try #require(PhoneUsageSource.live(recordID: record, model: model))
    detail.now = now
    await loader.load(.init(recordID: record, period: .today, connectionID: detail.connectionID), source: detail, timeZone: .gmt)
    let usage = try #require(loader.report)
    #expect(usage.tokensError == nil && usage.limitsError == nil && !usage.tokensCut)
    #expect(usage.workspaces == [.init(name: PhoneSample.chatWorkspace.name, tokens: 2752)])
    var query = BNUsageQuery()
    query.fromMs = at
    query.toMs = at + 1
    query.groupBy = [.workspace, .chat, .turn, .account, .agent, .model]
    query.filter = [
        .with { $0.key = .account; $0.values = ["other", chat.account] },
        .with { $0.key = .workspace; $0.values = [chat.workspaceID] },
    ]
    let reply = try await connection.run(.usageQuery(query))
    let turn = try #require(reply.usageReport.rows.first)
    #expect(turn.keys == [chat.workspaceID, chat.chatID, chat.chatID + "/t1", chat.account, chat.agent, FixtureHost.itemModel])
    #expect(turn.tsMs == at && turn.turns == 1 && turn.durationMs == 48_000)
    #expect(turn.inputNew.reported == 1 && turn.cacheRead.reported == 0 && turn.reasoning.reported == 0)
    query.filter[1].values = ["elsewhere"]
    let absent = try await connection.run(.usageQuery(query))
    #expect(absent.usageReport.rows.isEmpty)
    query.filter = []
    query.groupBy = [.hour, .dayHour, .day, .weekday, .tool, .source]
    query.utcOffsetMinutes = 60
    let tools = try await connection.run(.usageQuery(query))
    let tool = try #require(tools.usageReport.rows.first)
    #expect(tool.calls == 1 && tool.durationMs == 3100 && tool.outputBytes > 0)
    #expect(tool.keys == ["12", "2026-11-18 12", "2026-11-18", "3", "Bash", "builtin"])
    query.groupBy.append(.turn)
    let invalid = try await connection.run(.usageQuery(query))
    #expect(invalid.error.code == .invalidArgument)
    #expect(try await connection.usageQuery(fromMs: 0, toMs: at, groupBy: [.workspace], utcOffsetMinutes: 0).rows.isEmpty)
    await model.stop()
}
