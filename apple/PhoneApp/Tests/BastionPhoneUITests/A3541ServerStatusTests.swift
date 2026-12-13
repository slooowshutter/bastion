import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3541_showOnlyKnownFailureReasonsForTheMatchingState() {
    var server = BNMcpServer()
    server.state = .failed
    server.error = "The certificate of the server is not valid."
    #expect(PhoneToolServer(server).problem == server.error)
    server.error = "The server refused the login. private-detail"
    #expect(PhoneToolServer(server).problem == "Check the connection on your Mac.")
    server.error = "A secret is missing: env:PRIVATE_SLOT."
    #expect(PhoneToolServer(server).problem == "A server credential is missing.")
    server.error = "The login expired. Log in again."
    server.state = .needsLogin
    #expect(PhoneToolServer(server).problem == "The login expired.")
    for state: BNMcpServerState in [.ready, .connecting, .off, .unspecified] {
        server.state = state
        #expect(PhoneToolServer(server).problem == nil)
    }
}

@MainActor @Test func a3541_compactHubRowsIncludeFailureFeedback() throws {
    var server = BNMcpServer()
    server.name = "tools"
    server.state = .failed
    server.error = "The certificate of the server is not valid."
    let accounts = GitLoginAssignments(WorkState(), showing: { $0 })
    func height(_ server: BNMcpServer) throws -> Int {
        let view = VStack { PhoneToolsContent(accounts: accounts, servers: [PhoneToolServer(server)]) }
        return try #require(ImageRenderer(content: view.frame(width: 248)).cgImage).height
    }
    let failure = try height(server)
    server.state = .ready
    let success = try height(server)
    #expect(failure > success && success > 0)
}
