import BastionKit
import Foundation
import Testing

@Test func a3685_theFunctionsOverrideIsSeparateFromDefaultCodeKindsAndRespectsSyntax() {
    let custom = CodeColors(custom: [.functions: RGB(red: 1, green: 2, blue: 3)])
    let examples: [(CodeLanguage?, String, [String])] = [
        (.typescript, "/* 🎿 ignore() */ function rank(a) {\n return a.filter(x => 'ignore()') // hide()\n}", ["rank", "filter"]),
        (.rust, "fn count() { println!(\"not()\", total()); i32(); }", ["count", "println", "total"]),
        (.swift, "func test() { if(flag) { it.run() } }", ["test", "run"]),
        (.python, "def xyz():\n  print('not()') # hide()", ["xyz", "print"]),
        (.json, "{\"value\": \"secret()\"}", []),
        (nil, "call()", []),
    ]
    for (language, text, expected) in examples {
        let rules = SyntaxRules.spans(text, language: language)
        let defaults = CodeColors().highlights(in: text, language: language, rules: rules)
        let styled = custom.highlights(in: text, language: language, rules: rules)
        #expect(defaults.functions.isEmpty)
        #expect(defaults.kinds == styled.kinds)
        #expect(styled.kinds == CodeKind.spans(in: text, language: language, rules: rules))
        #expect(styled.functions.map { (text as NSString).substring(with: NSRange($0)) } == expected)
        for call in styled.functions {
            #expect(!styled.kinds.contains { call.overlaps($0.start..<($0.start + $0.length)) })
        }
    }
}
