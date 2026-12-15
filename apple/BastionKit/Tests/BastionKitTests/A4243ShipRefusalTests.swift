import Testing
@testable import BastionKit

@Test func a4243_onlyAnOrdinaryPushRefusedForMovingOriginCanOfferForce() {
    let push = BNCommand.OneOf_Body.pushBranch(.init())
    var refusal = BNError.with {
        $0.code = .failedPrecondition
        $0.message = "origin has commits that this branch does not have"
    }
    #expect(Connection.shipRefusal(refusal, for: push) == Connection.shipOriginMoved)
    #expect(Connection.shipRefusal(refusal, for: .pushBranch(.with { $0.force = true })) != Connection.shipOriginMoved)
    #expect(Connection.shipRefusal(refusal, for: .createPullRequest(.init())) != Connection.shipOriginMoved)

    refusal.code = .toolFailed
    let other = Connection.shipRefusal(refusal, for: push)
    #expect(other.code == .toolFailed)
    #expect(other.message != refusal.message)
    refusal.code = .failedPrecondition
    for message in ["", "no GitHub login", "no GitHub origin", refusal.message + " "] {
        refusal.message = message
        let error = Connection.shipRefusal(refusal, for: push)
        #expect(error.code == .failedPrecondition)
        #expect(error != Connection.shipOriginMoved)
        #expect(error.message == other.message)
    }
}
