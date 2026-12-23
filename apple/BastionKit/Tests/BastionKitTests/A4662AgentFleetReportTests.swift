import Foundation
import Testing
@testable import BastionKit

private struct Fleet62 {
    let host = BastionID.make()
    let now = Date(timeIntervalSince1970: 100_000)
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    let first: BNWorkspace
    let second: BNWorkspace
    let lead: BNChat
    let helper: BNChat
    let leaf: BNChat
    let neighbor: BNChat
    let other: BNChat
    var chats: [BNChat] { [lead, helper, leaf, neighbor, other] }

    init() {
        func space() -> BNWorkspace {
            .with {
                $0.workspaceID = BastionID.make()
                $0.projectID = BastionID.make()
                $0.createdMs = 1
                $0.state = .ready
            }
        }
        func chat(_ space: BNWorkspace, at time: UInt64, parent: String = "") -> BNChat {
            .with {
                $0.chatID = BastionID.make()
                $0.workspaceID = space.workspaceID
                $0.createdMs = time
                $0.parentChatID = parent
                $0.state = .idle
            }
        }
        first = space()
        second = space()
        lead = chat(first, at: 95_000_000)
        helper = chat(first, at: 95_000_001, parent: lead.chatID)
        leaf = chat(first, at: 95_000_002, parent: helper.chatID)
        neighbor = chat(first, at: 3)
        other = chat(second, at: 4)
    }

    func branch(_ root: BNChat, space: BNWorkspace? = nil, at date: Date? = nil,
                using zone: Calendar? = nil) throws -> AgentBranchReport.Request {
        let workspace = space ?? (root == other ? second : first)
        return try #require(AgentBranchReport.Request(root: root, chats: chats, workspace: workspace,
                                                      now: date ?? now, calendar: zone ?? calendar))
    }

    func request() throws -> AgentFleetReport.Request {
        let branches = try [branch(lead), branch(neighbor), branch(other)]
        return try #require(AgentFleetReport.Request(branches: branches))
    }

    func row(_ chat: BNChat, cost: Double? = 1, duration: UInt64? = 2) -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = "turn"
            $0.keys = [chat.workspaceID, chat.chatID + "/turn", "completed",
                       cost == nil ? "missing" : "reported", duration == nil ? "missing" : "reported"]
            $0.turns = 1
            $0.tsMs = 99_999_999
            $0.durationMs = duration ?? 0
            $0.costReportedUsd = cost ?? 0
        }
    }

    func read(_ rows: [BNUsageRow]) throws -> AgentFleetReport? {
        try AgentFleetReport(.with { $0.rows = rows }, request: request(), hostID: host)
    }
}

@Test func a4662_onlyCompleteDisjointFamiliesAtTheSameSnapshot() throws {
    let f = Fleet62()
    let request = try f.request()
    let first = try f.branch(f.lead)
    let child = try f.branch(f.helper)
    #expect(AgentFleetReport.Request(branches: []) == nil)
    #expect(AgentFleetReport.Request(branches: [child]) == nil)
    #expect(AgentFleetReport.Request(branches: [first, first]) == nil)
    #expect(AgentFleetReport.Request(branches: [first, child]) == nil)
    #expect(AgentFleetReport.Request(branches: Array(repeating: first, count: Limits.usageRowsMax + 1)) == nil)
    #expect(request.branches.map(\.rootID) == [f.lead.chatID, f.neighbor.chatID, f.other.chatID])

    var changed = f.first
    changed.createdMs += 1
    let replaced = try f.branch(f.neighbor, space: changed)
    #expect(AgentFleetReport.Request(branches: [first, replaced]) == nil)
    changed = f.first
    changed.projectID = BastionID.make()
    let reassigned = try f.branch(f.neighbor, space: changed)
    #expect(AgentFleetReport.Request(branches: [first, reassigned]) == nil)
    changed.projectID = ""
    let incomplete = try f.branch(f.neighbor, space: changed)
    #expect(AgentFleetReport.Request(branches: [incomplete]) == nil)
    let period = try #require(AgentBranchReport.Request(root: f.other, chats: f.chats, workspace: f.second,
                                                         interval: first.interval))
    #expect(AgentFleetReport.Request(branches: [first, period]) == nil)
    let later = try f.branch(f.other, at: f.now.addingTimeInterval(1))
    #expect(AgentFleetReport.Request(branches: [first, later]) == nil)
    var alternate = f.calendar
    alternate.timeZone = try #require(TimeZone(identifier: "Africa/Abidjan"))
    let elsewhere = try f.branch(f.other, using: alternate)
    #expect(AgentFleetReport.Request(branches: [first, elsewhere]) == nil)

    let tomorrow = try #require(f.calendar.dateInterval(of: .day, for: f.now)).end
    let next = try f.branch(f.other, at: tomorrow.addingTimeInterval(1))
    #expect(AgentFleetReport.Request(branches: [first, next]) == nil)
    #expect(!request.branches[0].matches(root: f.lead, chats: f.chats, workspace: f.first, now: tomorrow, calendar: f.calendar))
    var changedChats = f.chats
    changedChats[2].parentChatID = f.neighbor.chatID
    #expect(!request.branches[0].matches(root: f.lead, chats: changedChats, workspace: f.first, now: f.now, calendar: f.calendar))
}

@Test func a4662_rollsUpEachRootOnceAndKeepsMissingMeasurementsUnknown() throws {
    let f = Fleet62()
    var early = f.row(f.neighbor, cost: 0, duration: 0)
    early.tsMs = 86_400_000
    let data = try f.read([early, f.row(f.leaf), f.row(f.other), f.row(f.helper), f.row(f.lead)])
    let report = try #require(data)
    #expect(report.summary == "5 reported turns today · Agent time 8 ms · Cost " + WorkspaceSpend.reportedDollars(4))
    #expect(report.summary(for: f.lead.chatID, includingChildren: true)?.hasPrefix("3 reported turns today") == true)
    #expect(report.summary(for: f.lead.chatID, includingChildren: false)?.hasPrefix("1 reported turn today") == true)
    #expect(report.summary(for: f.helper.chatID, includingChildren: true)?.hasPrefix("2 reported turns today") == true)
    #expect(report.summary(for: f.neighbor.chatID, includingChildren: true) == "1 reported turn today · Agent time 0 ms · Cost $0.00")
    #expect(report.summary(for: f.host, includingChildren: true) == nil)

    let split = try f.read([f.row(f.lead), f.row(f.lead, cost: nil), f.row(f.other, duration: nil)])
    #expect(split?.summary == "2 reported turns today · Agent time not reported · Cost not reported")
    #expect(split?.summary(for: f.lead.chatID, includingChildren: true) == "1 reported turn today · Agent time 2 ms · Cost not reported")
    #expect(split?.summary(for: f.neighbor.chatID, includingChildren: true) == "No turns reported today.")
    #expect(try f.read([])?.summary == "No turns reported today.")
}

@Test func a4662_rejectsCrossedUnknownDuplicateMalformedAndOversizedRows() throws {
    let f = Fleet62()
    let request = try f.request()
    let row = f.row(f.lead)
    var report = BNUsageReport.with { $0.rows = [row]; $0.cut = true }
    #expect(try AgentFleetReport(report, request: request, hostID: f.host) == nil)
    report.cut = false
    report.dayCoverage = [BNUsageDayCoverage()]
    #expect(try AgentFleetReport(report, request: request, hostID: f.host) == nil)
    #expect(try f.read([row, row]) == nil)
    #expect(try f.read([f.row(Fleet62().lead)]) == nil)
    var invalid = row
    invalid.keys[0] = f.second.workspaceID
    #expect(try f.read([invalid]) == nil)
    invalid = row
    invalid.tsMs = request.query.toMs
    #expect(try f.read([invalid]) == nil)
    invalid.tsMs = f.lead.createdMs - 1
    #expect(try f.read([invalid]) == nil)
    invalid = row
    invalid.turns = 2
    #expect(try f.read([invalid]) == nil)
    let huge = Double.greatestFiniteMagnitude
    #expect(try f.read([f.row(f.lead, cost: huge), f.row(f.other, cost: huge)]) == nil)
    var tokens = row
    tokens.inputNew.value = .max
    tokens.inputNew.reported = 1
    var more = f.row(f.other)
    more.inputNew.value = 1
    more.inputNew.reported = 1
    #expect(try f.read([tokens, more]) == nil)
    #expect(try f.read(Array(repeating: row, count: Limits.usageRowsMax + 1)) == nil)
    let long = String(repeating: "t", count: Limits.eventNameMaxBytes)
    let oversized = (0...Limits.usageReportBytes / Limits.eventNameMaxBytes).map { index in
        var copy = row
        let suffix = String(index)
        copy.turnID = String(long.dropLast(suffix.count)) + suffix
        copy.keys[1] = copy.chatID + "/" + copy.turnID
        return copy
    }
    #expect(try f.read(oversized) == nil)
}

@Test func a4662_exactlyOneBoundCommandForAllLeadsAndOnlyTheirChats() async throws {
    let f = Fleet62()
    let request = try f.request()
    let query = request.query
    #expect(query.fromMs == 86_400_000 && query.toMs == 100_000_000)
    #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
    #expect(query.filter.map(\.key) == [.workspace, .chat])
    #expect(query.filter.map(\.values) == [[f.first.workspaceID, f.second.workspaceID], f.chats.map(\.chatID)])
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
        $0.commandResult.usageReport.rows = [f.row(f.leaf), f.row(f.other)]
    })
    try send(.with { $0.command.usageQuery = query })
    let host = ReplayDialer(connections: [frames])
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.agentFleet(request, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.agentFleet(request, generation: generation + 1, expectedHostID: f.host)
    }
    let report = try await client.agentFleet(request, generation: generation, expectedHostID: f.host)
    #expect(report.request == request && report.hostID == f.host)
    #expect(report.summary.hasPrefix("2 reported turns today"))
    let commands = try await host.clientFramesByConnection().joined().compactMap { frame -> BNCommand? in
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
              case .command(let command) = packet.body else { return nil }
        return command
    }
    #expect(commands.map(\.usageQuery) == [query])
    #expect(await host.allMismatches().isEmpty)
}
