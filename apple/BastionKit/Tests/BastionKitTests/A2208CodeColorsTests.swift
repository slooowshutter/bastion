import Foundation
import Testing

@testable import BastionKit

// Tests of card A2208: the web's code colors (testing-ui/app/shared/code-colors.ts, highlight.ts), saved with the
// style, and the kinds of code that the editor and the diff draw in them.

/// The presets of `code-colors.ts`, in its order: id, name, the color changed, the color it becomes.
private let webPresets: [(id: String, name: String, from: String, to: String)] = [
    ("cc-names-sky", "Names sky", "#bd976a", "#6aa8c4"), ("cc-names-blue", "Names blue", "#bd976a", "#76a4cb"),
    ("cc-names-periwinkle", "Names periwinkle", "#bd976a", "#8a9dcf"), ("cc-names-violet", "Names violet", "#bd976a", "#9e97cb"),
    ("cc-names-orchid", "Names orchid", "#bd976a", "#b58fbb"), ("cc-names-ice", "Names ice", "#bd976a", "#a7cadc"),
    ("cc-names-white", "Names white", "#bd976a", "#dbd7ca"), ("cc-names-grey", "Names grey", "#bd976a", "#999fa6"),
    ("cc-const-green", "const green", "#cb7676", "#4d9375"), ("cc-const-sky", "const sky", "#cb7676", "#3e9ec7"),
    ("cc-const-blue", "const blue", "#cb7676", "#5c96d1"), ("cc-const-periwinkle", "const periwinkle", "#cb7676", "#7b8dd3"),
    ("cc-const-violet", "const violet", "#cb7676", "#9c82ca"), ("cc-const-magenta", "const magenta", "#cb7676", "#b779b1"),
    ("cc-const-pink", "const pink", "#cb7676", "#c47599"), ("cc-const-grey", "const grey", "#cb7676", "#8c9399"),
]

/// The color of each role in Vitesse Dark, as the web's `tokenDefaults` reads it from its sample with shiki (run on
/// 28 Nov 2026 with testing-ui's own `@shikijs/themes/vitesse-dark`); a "Names" preset changes `variables` only.
private let webRoles: [CodeRole: String] = [
    .text: "#dbd7ca", .variables: "#bd976a", .properties: "#b8a965", .functions: "#80a665", .keywords: "#4d9375", .operators: "#666666",
    .types: "#5da994", .strings: "#c98a7d", .numbers: "#4c9a91", .comments: "#758575",
]

@Test func a2208_theSixteenPresetsAreTheWebsInItsOrder() {
    #expect(CodePresets.all.map(\.id) == webPresets.map(\.id))
    #expect(CodePresets.all.map(\.name) == webPresets.map(\.name))
    #expect(CodePresets.all.map(\.from.hex) == webPresets.map(\.from))
    #expect(CodePresets.all.map(\.to.hex) == webPresets.map(\.to))
    #expect(CodePresets.all[0].note == "Names (members, today, steps) in sky blue. const and function stay orange.")
    #expect(CodePresets.all[6].note == "Names (members, today, steps) in the plain text color. const and function stay orange.")
    #expect(CodePresets.all[8].note == "const, function and operators in the green of export and return. Names stay yellow.")
    #expect(CodePresets.all[15].note == "const, function and operators in grey. Names stay yellow.")
    #expect(CodePresets.named("cc-const-pink")?.name == "const pink" && CodePresets.named("vitesse-dark") == nil)
}

@Test func a2208_eachRoleHasTheColorTheWebsRowShowsInEachPreset() throws {
    for preset in CodePresets.all {
        let colors = CodeColors(preset: preset)
        for role in CodeRole.allCases {
            let web = try #require(webRoles[role])
            let expected = role == .variables && preset.id.hasPrefix("cc-names") ? preset.to.hex : web
            #expect(colors[role].hex == expected, "\(preset.id) \(role)")
        }
        // A "const" preset changes what Vitesse colors as const: declarations, TypeScript's null, and no row.
        let constColor = preset.id.hasPrefix("cc-const") ? preset.to.hex : "#cb7676"
        #expect(colors[CodeKind.storage].hex == constColor && colors[CodeKind.null].hex == constColor, "\(preset.id)")
        #expect(colors[CodeKind.variable] == colors[CodeRole.variables], "\(preset.id)")
    }
}

@Test func a2208_theRolesAreTheWebsInItsOrderWithItsWords() {
    #expect(CodeRole.allCases.map(\.rawValue) == ["text", "variables", "properties", "functions", "keywords", "operators", "types", "strings", "numbers", "comments"])
    #expect(CodeRole.allCases.map(\.label) == [
        "Plain text", "Variables", "Properties and keys", "Functions", "Keywords", "Operators and brackets", "Types", "Strings",
        "Numbers and constants", "Comments",
    ])
    #expect(CodeRole.allCases.map(\.example) == [
        "Anything no other color takes", "value, members, today", "rank:, .length", "competitionRank, filter", "export, const, return",
        "=> > + { }", "number, ScoreMemberResult", "\"tie\"", "1, true, null", "// Ties share a place",
    ])
    // Every kind belongs to one role; a role with no kind (functions: card A26b keeps a function's name plain) only colors
    // its row and the preview.
    #expect(Set(CodeKind.allCases.map(\.role)) == Set(CodeRole.allCases).subtracting([.text, .functions]))
}

@Test func a2208_theOwnersColorOfARoleGoesOverEveryKindOfItAndThePresetsOwnIsNoChange() {
    var settings = StyleSettings()
    #expect(settings.codePreset == "cc-names-sky" && settings.codeColors.isEmpty && !settings.codeIsChanged)
    let red = RGB(red: 0xff, green: 0x40, blue: 0x40)
    settings.setCodeColor(red, for: .keywords)
    #expect(settings.code[CodeKind.keyword] == red && settings.code[CodeKind.storage] == red && settings.code[CodeRole.keywords] == red)
    #expect(settings.code[CodeKind.constant].hex == "#4d9375", "true is a number's, not a keyword's")
    #expect(settings.codeIsChanged)
    // The preset changes under the owner's color: the color stays.
    settings.codePreset = "cc-const-sky"
    #expect(settings.code[CodeKind.storage] == red && settings.code[CodeKind.null].hex == "#3e9ec7")
    // The color the preset gives, or nil, gives the role back to the preset.
    settings.setCodeColor(RGB(red: 0x4d, green: 0x93, blue: 0x75), for: .keywords)
    #expect(settings.codeColors[.keywords] == nil)
    settings.setCodeColor(red, for: .strings)
    settings.setCodeColor(nil, for: .strings)
    #expect(settings.codeColors.isEmpty && settings.codeIsChanged, "another preset is a change")
    // An id that no preset has: the first preset.
    settings.codePreset = "gone"
    #expect(settings.code.preset.id == "cc-names-sky")
}

@Test func a2208_aStyleSavedBeforeLoadsWithTheFirstPresetAndTheCodeColorsAreSaved() throws {
    let before = Data(#"{"themeID":"clay","customs":{"clay":{"depth":0,"colors":{}}}}"#.utf8)
    let old = try JSONDecoder().decode(StyleSettings.self, from: before)
    #expect(old.themeID == "clay" && old.customs["clay"]?.depth == 0)
    #expect(old.codePreset == CodePresets.all[0].id && old.codeColors.isEmpty && old.code == CodeColors())

    var settings = old
    settings.codePreset = "cc-const-violet"
    settings.setCodeColor(RGB(red: 0x12, green: 0x34, blue: 0x56), for: .comments)
    let data = try JSONEncoder().encode(settings)
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains(#""codePreset":"cc-const-violet""#) && text.contains(##""comments":"#123456""##), "\(text)")
    #expect(try JSONDecoder().decode(StyleSettings.self, from: data) == settings)
    // The tokens carry them: what every view reads.
    let tokens = StyleTokens(settings.look, code: settings.code)
    #expect(tokens.code[CodeRole.comments].hex == "#123456" && tokens.code.preset.id == "cc-const-violet")
    #expect(StyleTokens(settings.look).code == CodeColors())
}

// MARK: - The kinds

/// The text of each span of `text`, with its kind.
private func kinds(_ text: String, _ language: CodeLanguage?) -> [(String, CodeKind)] {
    let units = Array(text.utf16)
    return CodeKind.spans(in: text, language: language, rules: SyntaxRules.spans(text, language: language)).map {
        (String(decoding: units[$0.start..<($0.start + $0.length)], as: UTF16.self), $0.kind)
    }
}

/// The kind of the first run that is exactly `piece`, or nil when it is plain.
private func kind(of piece: String, in found: [(String, CodeKind)]) -> CodeKind? {
    found.first { $0.0 == piece }?.1
}

@Test func a2208_theWebsSampleInTypeScriptHasTheKindsVitesseGivesIt() {
    let sample = """
        // Ties share a place: 1, 1, 3.
        export function competitionRank(value: number, values: number[]) {
            const above = values.filter((other) => other > value);
            return { rank: above.length + 1, tied: true, label: "tie" };
        }
        """
    let found = kinds(sample, .typescript)
    #expect(found.first?.0 == "// Ties share a place: 1, 1, 3." && found.first?.1 == .comment)
    #expect(kind(of: "export", in: found) == .keyword && kind(of: "return", in: found) == .keyword)
    #expect(kind(of: "function", in: found) == .storage && kind(of: "const", in: found) == .storage)
    #expect(kind(of: "value", in: found) == .variable && kind(of: "values", in: found) == .variable && kind(of: "other", in: found) == .variable)
    #expect(kind(of: "number", in: found) == .type)
    #expect(kind(of: "rank", in: found) == .property && kind(of: "length", in: found) == .property && kind(of: "label", in: found) == .property)
    #expect(kind(of: "1", in: found) == .number && kind(of: "true", in: found) == .constant && kind(of: "\"tie\"", in: found) == .string)
    #expect(kind(of: "(", in: found) == .punctuation && kind(of: "[])", in: found) == .punctuation && kind(of: "};", in: found) == .punctuation)
    // A function's name stays plain (card A26b), and so do operators.
    #expect(kind(of: "competitionRank", in: found) == nil && kind(of: "filter", in: found) == nil)
    #expect(!found.contains { $0.0.contains("=") || $0.0.contains("+") || $0.0.contains(">") })
    #expect(kinds("let x = null ?? undefined; type T = Rank<string>;", .typescript).map(\.1) == [
        .storage, .variable, .null, .null, .punctuation, .storage, .type, .type, .type, .punctuation,
    ])
}

@Test func a2208_eachLanguageSortsItsWordsAsItsGrammarOnTheWebDoes() {
    // Swift: names stay plain; `let` is a keyword, `func` a declaration, as the web's grammar has them.
    let swift = kinds("func next(by step: Int) -> Rank? {\n    let items = [1].map { $0 }\n    return items.count > 0 ? self : nil\n}", .swift)
    #expect(kind(of: "func", in: swift) == .storage && kind(of: "let", in: swift) == .keyword && kind(of: "return", in: swift) == .keyword)
    #expect(kind(of: "Int", in: swift) == .type && kind(of: "Rank", in: swift) == .type && kind(of: "nil", in: swift) == .constant)
    #expect(kind(of: "count", in: swift) == .property && kind(of: "items", in: swift) == nil && kind(of: "step", in: swift) == nil)
    // Rust: names are variables, `let` a declaration, the built-in types are types, a macro's name stays plain.
    let rust = kinds("let above: i32 = values.len();\nprintln!(\"{}\", above);\nlet r = Rank { rank: 1 };", .rust)
    #expect(kind(of: "let", in: rust) == .storage && kind(of: "i32", in: rust) == .type && kind(of: "above", in: rust) == .variable)
    #expect(kind(of: "println", in: rust) == nil && kind(of: "len", in: rust) == nil && kind(of: "Rank", in: rust) == .type)
    // Python: names plain, `def` and `in` like const, `//` plain.
    let python = kinds("def rank(value: int) -> bool:\n    return value // 2 in [True, None]", .python)
    #expect(kind(of: "def", in: python) == .storage && kind(of: "in", in: python) == .storage && kind(of: "int", in: python) == .type)
    #expect(kind(of: "True", in: python) == .constant && kind(of: "None", in: python) == .constant && kind(of: "value", in: python) == nil)
    #expect(!python.contains { $0.0.contains("/") })
    // Go: nil is null, int a type.
    let go = kinds("var x int = nil", .go)
    #expect(kind(of: "nil", in: go) == .null && kind(of: "int", in: go) == .type && kind(of: "x", in: go) == .variable)
    // JSON, YAML and TOML: their keys.
    let json = kinds("{\n  \"name\": \"bastion\",\n  \"private\" : true\n}", .json)
    #expect(kind(of: "\"name\"", in: json) == .property && kind(of: "\"private\"", in: json) == .property)
    #expect(kind(of: "\"bastion\"", in: json) == .string && kind(of: "true", in: json) == .constant && kind(of: "{", in: json) == .punctuation)
    let yaml = kinds("on: push\njobs:\n  - runs-on: macos\n    note: \"a: b\"\nurl: http://x\n", .yaml)
    #expect(kind(of: "on", in: yaml) == .property && kind(of: "jobs", in: yaml) == .property && kind(of: "runs-on", in: yaml) == .property)
    #expect(kind(of: "note", in: yaml) == .property && kind(of: "url", in: yaml) == .property && kind(of: "http", in: yaml) == nil)
    let toml = kinds("[package]\nname = \"bastion\"\nedition.workspace = true\n", .toml)
    #expect(kind(of: "name", in: toml) == .property && kind(of: "edition.workspace", in: toml) == .property && kind(of: "package", in: toml) == nil)
    // Prose keeps its dots and commas plain; no language, no kind.
    #expect(kinds("# Title\nA line, with words. And `code`.", .markdown).map(\.1) == [.keyword, .string])
    #expect(kinds("let x = 1", nil).isEmpty)
}

/// The editor colors again only the lines that a change reaches: each line, read alone from its start with the spans
/// of `SyntaxRules` of that piece, has the kinds that it has in the whole text.
@Test func a2208_aLineHasTheSameKindsReadAloneAsInTheWholeText() {
    let samples: [(CodeLanguage, String)] = [
        (.typescript, "const a = {\n  rank: 1,\n  f(x: number) { return x.y }\n};\nfunction g(value: string) {}\n/* a\n b */ c.d(e)\n"),
        (.rust, "fn main() {\n    let s = Rank { a: 1 };\n    println!(\"{}\", s.a);\n}\n"),
        (.yaml, "a: 1\n- b: [x, y]\nc: |\n  text: here\n"),
        (.json, "{\n  \"a\": [1, 2],\n  \"b\": {\"c\": null}\n}\n"),
    ]
    for (language, text) in samples {
        let whole = CodeKind.spans(in: text, language: language, rules: SyntaxRules.spans(text, language: language))
        let units = Array(text.utf16)
        var start = 0
        for (index, unit) in units.enumerated() where unit == 0x0A {
            let end = index + 1
            let piece = String(decoding: units[start..<end], as: UTF16.self)
            let alone = CodeKind.spans(in: piece, language: language, rules: SyntaxRules.spans(piece, language: language)).map {
                CodeSpan(start: $0.start + start, length: $0.length, kind: $0.kind)
            }
            let inWhole = whole.filter { $0.start >= start && $0.start < end }
            // Only lines that no comment or string crosses read the same alone.
            if !whole.contains(where: { ($0.start < start && $0.start + $0.length > start) || ($0.start < end && $0.start + $0.length > end) }) {
                #expect(alone == inWhole, "\(language) line \(piece.debugDescription)")
            }
            start = end
        }
    }
}
