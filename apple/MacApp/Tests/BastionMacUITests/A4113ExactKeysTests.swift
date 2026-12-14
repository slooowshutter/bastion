import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4113_receiptsCannotDropOrModifyAnotherKey() {
    let a = BNMcpHeaderKey.with { $0.keyID = "primary"; $0.name = "Work" }
    let b = BNMcpHeaderKey.with { $0.keyID = BastionID.make(); $0.name = "Home" }
    var renamed = b
    renamed.name = "Weekend"
    let before = [a, b]
    func accepted(_ action: BNMcpHeaderKeys.OneOf_Action, _ keys: [BNMcpHeaderKey]) -> Bool {
        McpHeaderSession.matches(action, before: before, after: keys)
    }
    #expect(accepted(.rename(renamed), [a, renamed]))
    #expect(!accepted(.rename(renamed), [renamed, a]))
    #expect(accepted(.removeID(b.keyID), [a]))
    #expect(!accepted(.removeID(b.keyID), []))
    let order = BNMcpHeaderOrder.with { $0.keyIds = [b.keyID, a.keyID] }
    #expect(accepted(.order(order), [b, a]))
    #expect(!accepted(.order(order), [renamed, a]))
    let replace = BNMcpHeaderValue.with { $0.keyID = b.keyID; $0.value = BastionID.make() }
    #expect(accepted(.replace(replace), before))
    #expect(!accepted(.replace(replace), [a, renamed]))
    let add = BNMcpHeaderValue.with { $0.name = "Away"; $0.value = BastionID.make() }
    let next = BNMcpHeaderKey.with { $0.keyID = BastionID.make(); $0.name = add.name }
    #expect(accepted(.add(add), before + [next]))
    #expect(!accepted(.add(add), [a, next]))
}
