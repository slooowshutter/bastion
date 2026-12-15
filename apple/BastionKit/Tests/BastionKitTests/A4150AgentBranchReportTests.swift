import Foundation
import Testing
@testable import BastionKit

private struct Branch50 {
    let host = BastionID.make()
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 1
        $0.state = .ready
    }
    let now = Date(timeIntervalSince1970: 100_000)
    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = .gmt
        return result
    }
    let root: BNChat
    let child: BNChat
    let leaf: BNChat

    init() {
        let space = workspace
        func chat(_ parent: String) -> BNChat {
            .with {
                $0.chatID = BastionID.make()
                $0.workspaceID = space.workspaceID
                $0.createdMs = 2
                $0.parentChatID = parent
                $0.state = .idle
            }
        }
        root = chat("")
        child = chat(root.chatID)
        leaf = chat(child.chatID)
    }

    var chats: [BNChat] { [root, child, leaf] }

    func request(_ members: [BNChat]? = nil) -> AgentBranchReport.Request? {
        .init(root: root, chats: members ?? chats, workspace: workspace, now: now, calendar: calendar)
    }

    func row(_ chat: BNChat, cost: Double?) -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = "turn"
            $0.keys = [workspace.workspaceID, chat.chatID + "/turn", "completed",
                       cost == nil ? "missing" : "reported", "reported"]
            $0.turns = 1
            $0.tsMs = 99_999_999
            $0.durationMs = 1
            $0.costReportedUsd = cost ?? 0
        }
    }
}

@Test func a4150_usesOneDayOnlyAndRejectsReplacingOrExpandingTheSelectedBranch() throws {
    let f = Branch50()
    let request = try #require(f.request())
    let query = try #require(request.query)
    #expect(query.fromMs == 86_400_000 && query.toMs == 100_000_000)
    #expect(query.filter.map(\.values) == [[f.workspace.workspaceID], f.chats.map(\.chatID)])
    #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
    #expect(f.request(f.chats + [f.leaf]) == nil)
    var cross = f.leaf
    cross.workspaceID = BastionID.make()
    #expect(f.request([f.root, f.child, cross]) == nil)
    var cycle = f.root
    cycle.parentChatID = f.leaf.chatID
    #expect(AgentBranchReport.Request(root: cycle, chats: [f.child, cycle, f.leaf], workspace: f.workspace,
                                      now: f.now, calendar: f.calendar) == nil)
    var changed = f.leaf
    changed.lastSeq += 1
    #expect(!request.matches(root: f.root, chats: [f.root, f.child, changed], workspace: f.workspace,
                             now: f.now, calendar: f.calendar))
    #expect(!request.matches(root: f.root, chats: f.chats, workspace: f.workspace,
                             now: Date(timeIntervalSince1970: 172_800), calendar: f.calendar))
    let unrelated = Branch50()
    #expect(request.matches(root: f.root, chats: Array(f.chats.reversed()) + unrelated.chats, workspace: f.workspace,
                            now: f.now.addingTimeInterval(1), calendar: f.calendar))
}

@Test func a4150_branchTotalsCountOverlappingAgentTimeAndPreserveUnknownPrices() throws {
    let f = Branch50()
    let request = try #require(f.request())
    let root = f.row(f.root, cost: 0)
    let child = f.row(f.child, cost: 1)
    let leaf = f.row(f.leaf, cost: 2)
    func read(_ rows: [BNUsageRow], cut: Bool = false) -> AgentBranchReport? {
        AgentBranchReport(.with { $0.rows = rows; $0.cut = cut }, request: request, hostID: f.host)
    }
    let report = try #require(read([root, child, leaf]))
    #expect(report.summary(for: f.root.chatID, includingChildren: false) == "1 reported turn today · Agent time 1 ms · Cost $0.00")
    #expect(report.summary(for: f.root.chatID, includingChildren: true) == "3 reported turns today · Agent time 3 ms · Cost " + WorkspaceSpend.reportedDollars(3))
    #expect(report.summary(for: f.child.chatID, includingChildren: true)?.contains("2 reported turns") == true)
    #expect(report.summary(for: f.host, includingChildren: true) == nil)
    let partial = try #require(read([root, f.row(f.child, cost: nil), child]))
    #expect(partial.summary(for: f.root.chatID, includingChildren: true) == "2 reported turns today · Agent time 2 ms · Cost not reported")
    #expect(partial.summary(for: f.leaf.chatID, includingChildren: false) == "No turns reported today.")
    #expect(read([root, root]) == nil)
    #expect(read([root], cut: true) == nil)
    #expect(read([f.row(Branch50().root, cost: 1)]) == nil)
    let huge = Double.greatestFiniteMagnitude
    #expect(read([f.row(f.root, cost: huge), f.row(f.child, cost: huge)]) == nil)
}

@Test func a4150_requestsOnlyTheChosenFamilyAndChecksTheCurrentMac() async throws {
    let f = Branch50()
    let request = try #require(f.request())
    let query = try #require(request.query)
    let commandID = BastionID.make()
    var frames = [ReplayLine]()
    func send(_ message: BNClientMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .client, frame: try FrameCodec.encode(message)))
    }
    func reply(_ message: BNHostMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .host, frame: try FrameCodec.encode(message)))
    }
    try send(.with { $0.hello.protocol = Limits.protocolVersion })
    try reply(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = f.host })
    try send(.with { $0.subscribe.handle = 1; $0.subscribe.stream = StreamName.host.name })
    try send(.with { $0.command.commandID = commandID; $0.command.usageQuery = query })
    try reply(.with {
        $0.commandResult.commandID = commandID
        $0.commandResult.usageReport.rows = [f.row(f.child, cost: 2)]
    })
    try send(.with { $0.command.usageQuery = query })
    let host = ReplayDialer(connections: [frames])
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.agentBranch(request, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.agentBranch(request, generation: generation + 1, expectedHostID: f.host)
    }
    let report = try await client.agentBranch(request, generation: generation, expectedHostID: f.host)
    #expect(report.request == request && report.hostID == f.host)
    let commands = try await host.clientFramesByConnection().joined().compactMap { frame -> BNCommand? in
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
              case .command(let command) = packet.body else { return nil }
        return command
    }
    #expect(commands.map(\.usageQuery) == [query])
    #expect(await host.allMismatches().isEmpty)
}
