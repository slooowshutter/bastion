import Testing
import BastionKit

@Test func a3894_shellDecisionKeepsDurationAndSource() {
    #expect(ChatCommandApproval.label(.allowOnce, by: .user) == "You allowed once")
    #expect(ChatCommandApproval.label(.allowSession, by: .user) == "You allowed for this chat")
    #expect(ChatCommandApproval.label(.allowAlways, by: .agent) == "Agent allowed always")
    #expect(ChatCommandApproval.label(.deny, by: .user) == "You denied")
    #expect(ChatCommandApproval.label(.expired, by: .timeLimit) == "Request timed out")
    #expect(ChatCommandApproval.label(.expired, by: .processEnd) == "Request expired when the process ended")
    #expect(ChatCommandApproval.label(.UNRECOGNIZED(-1), by: .user) == "Approval outcome unknown")
}
