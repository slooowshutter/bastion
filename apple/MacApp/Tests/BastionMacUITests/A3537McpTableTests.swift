import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3537_columnsRequireRoomForOrganizationsAndActions() {
    #expect(!DashboardToolsServers.fitsColumns(width: 520, organizations: 0, acts: false))
    #expect(DashboardToolsServers.fitsColumns(width: 1200, organizations: 1, acts: true))
    #expect(!DashboardToolsServers.fitsColumns(width: 1200, organizations: 6, acts: true))
    #expect(DashboardToolsServers.fitsColumns(width: 900, organizations: 1, acts: false))
    #expect(!DashboardToolsServers.fitsColumns(width: 900, organizations: 1, acts: true))
}

@MainActor @Test func a3537_hubUsesTheSelectedMacAndOnlyItsOriginAndCurrentCount() throws {
    var server = BNMcpServer()
    server.name = "docs"
    server.url = "https://docs.example.test/private-path?view=private-view"
    server.transport = .http
    server.state = .ready
    server.toolCount = 4
    let row = try #require(DashboardToolsServer.make(servers: [server], lists: []).first)
    #expect(row.origin == "Remote address, docs.example.test")
    #expect(row.inHub)
    #expect(row.tools == 4)
    server.state = .failed
    let failed = try #require(DashboardToolsServer.make(servers: [server], lists: []).first)
    #expect(failed.inHub && failed.tools == nil)
    var tools = BNChatTools()
    tools.tools = [.with { $0.origin = .outside; $0.server = server.name }]
    let list = DashboardToolsList(organizationID: "one", agentID: "claude", tools: tools)
    let other = try #require(DashboardToolsServer.make(servers: [], lists: [list]).first)
    #expect(!other.inHub && other.origin == nil && other.tools == nil)
}

@MainActor @Test func a3537_narrowCellsShowTheStateAndEveryOrganizationBelowTheName() throws {
    let accounts: [BNOrganization] = ["Design", "Analysts", "Partner development team"].map { name in
        .with { $0.organizationID = name; $0.name = name }
    }
    let server = DashboardToolsServer(name: "docs", origin: "Remote address, docs.example.test", state: .failed,
                                      error: "The server refused the login.", tools: nil)
    let look = DashboardLook(Theme.style)
    func render(_ width: CGFloat, _ organizations: [BNOrganization]) throws -> CGImage {
        let compact = !DashboardToolsServers.fitsColumns(width: width, organizations: organizations.count, acts: true)
        let row = DashboardToolsServerRow(server: server, organizations: organizations, lists: [], acts: true,
                                          compact: compact, look: look) { Issue.record("Rendering opened Settings") }
        let image = try #require(ImageRenderer(content: row.frame(width: width)).cgImage)
        #expect(image.width == Int(width))
        return image
    }
    let narrow = try render(285, accounts)
    let few = try render(285, [accounts[0]])
    let wide = try render(1340, accounts)
    #expect(narrow.height > few.height)
    #expect(few.height > wide.height)
    #expect(wide.height > 0)
}
