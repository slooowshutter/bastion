import BastionKit
import Testing

@Test func a3578_plainAndStructuredInertTextRetainsItsSpelling() {
    for value in ["Run tests", "See [link](file)", "Line 1\nLine 2", #"{"query":"rank","results":[null,3,true,"Zoë"]}"#,
                  #"{"message":"He said \"yes\"","path":"src\\file"}"#, #"{"other":"{\"count\":2}"}"#] {
        #expect(!ToolCallText.sensitive(value))
        #expect(ToolCallText.safe(value) == value)
    }
}

@Test func a3578_blocksEscapedFieldsKeysNestedPayloadsAndShadowedValues() {
    for value in [
        #"{"nested":[{"\u0063ookie":null}]}"#,
        #"{"fields":{"SESSION_\u0053ID":[]}}"#,
        #"{"info":["read \u002Eenv"]}"#,
        #"{"info":"{\"\\u0063ookie\":null}"}"#,
        #"{"path":"https:\/\/example.invalid\/docs"}"#,
        #"{"path":"\u002Eenv","path":"ok"}"#,
        #"["\\x00"]"#,
        #""\u002Eenv""#,
        #"{"field":"\u202e"}"#,
    ] {
        #expect(ToolCallText.sensitive(value))
        #expect(ToolCallText.safe(value) == "Sensitive content hidden.")
    }
}

@Test func a3578_hidesBinaryPayloadsAndControlsAndPreservesTheExistingDisplayBound() {
    for value in [#"\x00"#, "X'4142'", "data:image/png,", "<svg/>"] {
        #expect(ToolCallText.hasPrivateContent(value))
        #expect(ToolCallText.safe(value) == "Sensitive content hidden.")
    }
    for value in ["https://example.invalid", "text\u{0}more", "word\u{202E}"] {
        #expect(ToolCallText.unsafeForChat(value))
        #expect(ToolCallText.safe(value) == "Sensitive content hidden.")
    }
    for value in ["{", "[1", #"{"list":"[1"}"#] {
        #expect(ToolCallText.sensitive(value))
        #expect(ToolCallText.safe(value) == "Incomplete or unreadable JSON.")
    }
    let full = String(repeating: "a", count: Limits.toolCallMostShown)
    #expect(ToolCallText.safe(full) == full)
    #expect(ToolCallText.safe(full + "b") == "Too long to display here.")
    #expect(ToolCallText.sensitive(full + "b"))
}
