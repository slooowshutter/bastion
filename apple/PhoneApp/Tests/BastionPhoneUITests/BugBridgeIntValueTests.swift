import Testing
@testable import BastionPhoneUI

@Suite("Bug BridgeJSON intValue")
struct BugBridgeIntValueTests {
    // Int(Double) traps out of range, so one odd param from the Mac agent used to quit the app.
    @Test func bug_int_value_of_huge_double_is_nil() {
        let parsed = BridgeJSON.parseObject(#"{"a":1e30,"b":9223372036854775808,"c":2.9}"#)
        #expect(parsed?["a"]?.intValue == nil)
        #expect(parsed?["b"]?.intValue == nil)
        #expect(parsed?["c"]?.intValue == 2)
    }
}
