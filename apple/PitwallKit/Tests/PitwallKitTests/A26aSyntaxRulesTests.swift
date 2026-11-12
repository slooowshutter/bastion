import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A26a: the colors of code. The rules are in the
// doc comments of `Code/SyntaxRules.swift`.

/// The spans as "<color>:<text>", so a failure reads well.
private func colored(_ text: String, _ language: CodeLanguage?) -> [String] {
    let units = Array(text.utf16)
    return SyntaxRules.spans(text, language: language).map { span in
        let end = min(units.count, span.start + span.length)
        let part = span.start <= end ? String(decoding: units[span.start..<end], as: UTF16.self) : "?"
        return "\(span.color.rawValue):\(part)"
    }
}

@Test func a26a_theLanguageOfAPath() {
    let cases: [(String, CodeLanguage?)] = [
        ("apple/App.swift", .swift), ("engine/src/lib.rs", .rust), ("web/lib/score-fight.ts", .typescript), ("a/B.TSX", .typescript),
        ("x.mts", .typescript), ("x.js", .javascript), ("x.jsx", .javascript), ("x.mjs", .javascript), ("x.cjs", .javascript),
        ("tool.py", .python), ("stubs.pyi", .python), ("main.go", .go), ("package.json", .json), ("package-lock.json", .json),
        ("tsconfig.jsonc", .json), ("a.yaml", .yaml), (".github/workflows/ci.yml", .yaml), ("Cargo.toml", .toml), ("Cargo.lock", .toml),
        ("AGENTS.md", .markdown), ("notes.markdown", .markdown), ("page.mdx", .markdown), ("scripts/gate.sh", .shell), ("x.bash", .shell),
        ("x.zsh", .shell), (".zshrc", .shell), ("home/.bashrc", .shell), (".envrc", .shell), ("schema.sql", .sql), ("index.html", .html),
        ("icon.svg", .html), ("Info.plist", .html), ("a.xml", .html), ("site.css", .css), ("site.scss", .css),
        ("Dockerfile", nil), ("Makefile", nil), ("LICENSE", nil), ("photo.png", nil), (".gitignore", nil), ("", nil), ("folder.swift/readme", nil),
    ]
    for (path, language) in cases {
        #expect(CodeLanguage.of(path: path) == language, "\(path)")
    }
    #expect(CodeLanguage.allCases.count == 14)
    #expect(CodeLanguage.typescript.name == "TypeScript" && CodeLanguage.shell.name == "Shell" && CodeLanguage.sql.name == "SQL")
}

@Test func a26a_noLanguageAndNoTextGiveNoSpan() {
    #expect(SyntaxRules.spans("let x = 1 // one", language: nil).isEmpty)
    for language in CodeLanguage.allCases {
        #expect(SyntaxRules.spans("", language: language).isEmpty)
    }
}

@Test func a26a_swiftCommentsStringsNumbersAndKeywords() {
    let text = """
        // Ranks: 1, 1, 3
        func rank(_ value: Int) -> Int { /* outer /* inner */ still */ return 0xFF + 1_000 }
        let name = "a \\"quoted\\" for"
        let format = formatter2.x2
        """
    #expect(
        colored(text, .swift) == [
            "comment:// Ranks: 1, 1, 3",
            "keyword:func", "comment:/* outer /* inner */ still */", "keyword:return", "number:0xFF", "number:1_000",
            "keyword:let", "string:\"a \\\"quoted\\\" for\"",
            "keyword:let",
        ])
}

@Test func a26a_spansAreInOrderNeverOverlapAndCountUTF16() {
    // "é" is one UTF-16 unit, the flag is four.
    let text = "let é = \"🇫🇷\" // ok\nvar x = 2"
    let spans = SyntaxRules.spans(text, language: .swift)
    #expect(
        spans == [
            ColoredSpan(start: 0, length: 3, color: .keyword),
            ColoredSpan(start: 8, length: 6, color: .string),
            ColoredSpan(start: 15, length: 5, color: .comment),
            ColoredSpan(start: 21, length: 3, color: .keyword),
            ColoredSpan(start: 29, length: 1, color: .number),
        ])
    var end = 0
    for span in spans {
        #expect(span.start >= end && span.length > 0)
        end = span.start + span.length
    }
    #expect(end <= text.utf16.count)
    // A word with a letter outside ASCII is one word: no keyword inside it.
    #expect(colored("étéfor forêt for", .swift) == ["keyword:for"])
}

@Test func a26a_aStringEndsAtItsLineUnlessItsQuoteAllowsLines() {
    #expect(colored("let a = \"open\nlet b = 1", .swift) == ["keyword:let", "string:\"open", "keyword:let", "number:1"])
    #expect(colored("let a = \"\"\"\nfor 1\n\"\"\" + 2", .swift) == ["keyword:let", "string:\"\"\"\nfor 1\n\"\"\"", "number:2"])
    #expect(colored("x = `a\n${b}` + 'c\nd", .javascript) == ["string:`a\n${b}`", "string:'c"])
    // With no end at all: up to the end of the text.
    #expect(colored("/* never closed\nlet x", .swift) == ["comment:/* never closed\nlet x"])
    #expect(colored("s = \"\"\"never closed\nfor", .python) == ["string:\"\"\"never closed\nfor"])
    // A backslash at the very end of the text is the end of the string.
    #expect(colored("\"a\\", .swift) == ["string:\"a\\"])
}

@Test func a26a_numbers() {
    #expect(colored("a = 3.14 + 1. + x2 + 1e9 + .5 + 10px + v1.2", .css) == ["number:3.14", "number:1", "number:1e9", "number:5", "number:10px", "number:2"])
    #expect(colored("1", .json) == ["number:1"])
}

@Test func a26a_rust() {
    let text = "fn main<'a>() { let s = \"two\nlines\"; /* a /* b */ c */ loop {} } // end"
    #expect(colored(text, .rust) == ["keyword:fn", "keyword:let", "string:\"two\nlines\"", "comment:/* a /* b */ c */", "keyword:loop", "comment:// end"])
}

@Test func a26a_typeScriptAndJavaScript() {
    let text = "export const rank: number = other => 1; // tie\ninterface A {}"
    #expect(colored(text, .typescript) == ["keyword:export", "keyword:const", "keyword:number", "number:1", "comment:// tie", "keyword:interface"])
    #expect(colored(text, .javascript) == ["keyword:export", "keyword:const", "number:1", "comment:// tie"])
    // A block comment of JavaScript does not nest.
    #expect(colored("/* a /* b */ c */", .javascript) == ["comment:/* a /* b */"])
}

@Test func a26a_pythonAndTheHashRule() {
    let text = "def f(x):  # doc\n    return '''a\nb''' if x else None#no\n# last"
    #expect(colored(text, .python) == ["keyword:def", "comment:# doc", "keyword:return", "string:'''a\nb'''", "keyword:if", "keyword:else", "keyword:None", "comment:# last"])
}

@Test func a26a_go() {
    let text = "package main\nvar s = `raw \\` + \"x\" // c\nfunc f() { go g('a') }"
    #expect(colored(text, .go) == ["keyword:package", "keyword:var", "string:`raw \\`", "string:\"x\"", "comment:// c", "keyword:func", "keyword:go", "string:'a'"])
}

@Test func a26a_jsonYamlAndToml() {
    #expect(colored("{\"a\": [true, null, 12.5, \"x\\\"y\"]}", .json) == ["string:\"a\"", "keyword:true", "keyword:null", "number:12.5", "string:\"x\\\"y\""])
    #expect(colored("on: push # when\nname: 'it''s'\nok: yes\nurl: a#b", .yaml) == ["keyword:on", "comment:# when", "string:'it'", "string:'s'", "keyword:yes"])
    #expect(colored("a = 1 # one\nb = '''x\ny'''\nc = 'C:\\'\nd = true", .toml) == ["number:1", "comment:# one", "string:'''x\ny'''", "string:'C:\\'", "keyword:true"])
}

@Test func a26a_markdown() {
    let text = "# Title 1\nText with `code 2` and #no heading\n####### seven\n## Two\n```\nlet x = 1\n```\n<!-- note\nmore -->\n#tag"
    #expect(colored(text, .markdown) == ["keyword:# Title 1", "string:`code 2`", "keyword:## Two", "string:```\nlet x = 1\n```", "comment:<!-- note\nmore -->"])
}

@Test func a26a_shell() {
    let text = "#!/bin/bash\nif [ $# -gt 0 ]; then echo \"a\nb\" 'c\\'; fi # done\nexport X=${#Y}"
    #expect(colored(text, .shell) == ["comment:#!/bin/bash", "keyword:if", "number:0", "keyword:then", "string:\"a\nb\"", "string:'c\\'", "keyword:fi", "comment:# done", "keyword:export"])
}

@Test func a26a_sqlKeywordsHaveNoCase() {
    let text = "SELECT id, 'it''s' From t -- all\nwhere n > 10 /* x */"
    #expect(colored(text, .sql) == ["keyword:SELECT", "string:'it'", "string:'s'", "keyword:From", "comment:-- all", "keyword:where", "number:10", "comment:/* x */"])
    // The other languages tell the two apart.
    #expect(colored("Func func", .swift) == ["keyword:func"])
}

@Test func a26a_htmlAndCss() {
    #expect(colored("<a href=\"x\" id='y'>10 for</a><!-- c -->", .html) == ["string:\"x\"", "string:'y'", "comment:<!-- c -->"])
    #expect(colored("a { color: #123; width: 10px; /* c */ content: \"x\"; }", .css) == ["number:123", "number:10px", "comment:/* c */", "string:\"x\""])
}

@Test func a26a_aFileOfTheLargestSizeIsScannedInLinearTime() {
    // 524,288 bytes of code, the largest file that the editor opens, against
    // a quarter of it. Linear work takes about 4 times as long, quadratic
    // work 16 times. A limit in seconds failed under a load of 1000 (2.87 s
    // against 2 s), so the test compares the two sizes, each the best of two
    // runs, and keeps a wide limit in seconds against a hang.
    let line = "let value = other.filter { $0 > 10 } // tie \"x\"\n"
    let lines = 524_288 / line.utf8.count
    let full = String(repeating: line, count: lines)
    let quarter = String(repeating: line, count: lines / 4)
    let clock = ContinuousClock()
    var count = 0
    func best(_ text: String) -> Duration {
        (0..<2).map { _ in clock.measure { count = SyntaxRules.spans(text, language: .swift).count } }.min()!
    }
    let small = best(quarter)
    #expect(count == 4 * (lines / 4))
    let large = best(full)
    #expect(count == 4 * lines)
    #expect(large < small * 8, "\(large) for the file, \(small) for a quarter")
    #expect(large < .seconds(20), "\(large)")
}
