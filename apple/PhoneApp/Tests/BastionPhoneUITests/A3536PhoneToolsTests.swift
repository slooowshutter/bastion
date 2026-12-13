import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func tool(_ id: String, _ name: String, state: BNMcpServerState = .ready) -> BNMcpServer {
    .with {
        $0.serverID = id
        $0.name = name
        $0.transport = .http
        $0.url = "https://tools.example.test/private-path?view=private-view"
        $0.headerName = "private-header"
        $0.envNames = ["private-setting"]
        $0.error = "private-detail"
        $0.state = state
        $0.toolCount = 8
    }
}

private func reset(_ servers: [BNMcpServer]) -> BNHostMessage {
    .with {
        $0.resumeReset.epoch = 1
        $0.resumeReset.host.seq = 5
        $0.resumeReset.host.snapshot.mcpServers = servers
    }
}

private func fold(_ message: BNHostMessage, into host: inout PhoneHost) {
    let seq = host.host.seq
    let effect = HostStore.reduce(&host.host, message)
    host.receiveTools(message, previousSequence: seq, effect: effect)
}

@MainActor @Test func a3536_onlyOrderedEventsOfTheChosenMacChangeTheHub() throws {
    var home = NeedsYouChiefSample.host
    var work = home
    fold(reset([tool("a", "design"), tool("b", "docs")]), into: &home)
    fold(reset([tool("a", "design", state: .off)]), into: &work)
    #expect(home.toolServers?["a"]?.count == 8)
    let change = BNHostMessage.with {
        $0.hostEvent.seq = 6
        $0.hostEvent.mcpServerUpserted = tool("a", "design", state: .failed)
    }
    fold(change, into: &home)
    #expect(home.toolServers?["a"]?.count == nil)
    #expect(home.toolServers?["a"]?.state == .failed)
    #expect(work.toolServers?["a"]?.state == .off)
    var remove = BNHostMessage()
    remove.hostEvent.seq = 6
    remove.hostEvent.mcpServerRemoved.id = "a"
    fold(remove, into: &home)
    #expect(home.toolServers?["a"]?.state == .failed)
    remove.hostEvent.seq = 7
    fold(remove, into: &home)
    #expect(home.toolServers?["a"] == nil)
    #expect(home.toolServers?.count == 1)
    remove.hostEvent.seq = 9
    fold(remove, into: &home)
    #expect(home.toolServers == nil)
    fold(reset([]), into: &home)
    #expect(home.toolServers?.count == 0)
    #expect(work.toolServers?.count == 1)
}

@Test func a3536_onlyTheOriginAndProgramSurvive() {
    var server = tool("id", "sample")
    server.command = ["/private-folder/stdio-tool", "private-arg"]
    let http = PhoneToolServer(server)
    #expect(http.origin == "Remote address, tools.example.test")
    #expect(!String(describing: http).contains("private-"))
    server.url = "https://private-view%2Fmore.example.test/"
    #expect(PhoneToolServer(server).origin == "Remote address")
    server.transport = .stdio
    let local = PhoneToolServer(server)
    #expect(local.origin == "Local command, stdio-tool")
    #expect(!String(describing: local).contains("private-"))
    server.command = ["program with private-arguments"]
    #expect(PhoneToolServer(server).origin == "Local command")
}

@MainActor @Test func a3536_hubAndLoginAssignmentsWrapOnCompactScreens() throws {
    var work = WorkState()
    work.gitLogins = [.with { $0.gitLoginID = "main"; $0.name = "Primary"; $0.state = .loggedIn; $0.account = "octo" }]
    work.organizations = [.with { $0.name = "Mobile app development and quality assurance"; $0.gitLoginID = "main" }]
    let accounts = GitLoginAssignments(work, showing: { $0 })
    #expect(accounts.rows.first?.status == "Signed in as @octo")
    #expect(accounts.rows.first?.assignment.contains("Mobile app") == true)
    let servers = [PhoneToolServer(tool("a", "sample")), PhoneToolServer(tool("b", "local", state: .needsLogin))]
    #expect(servers[1].status == "Needs a login on Mac")
    let content = VStack(alignment: .leading) { PhoneToolsContent(accounts: accounts, servers: servers) }
    let small = try #require(ImageRenderer(content: content.frame(width: 248)).cgImage)
    let wide = try #require(ImageRenderer(content: content.frame(width: 540)).cgImage)
    #expect(small.height > wide.height)
    #expect(wide.height > 0)
}
