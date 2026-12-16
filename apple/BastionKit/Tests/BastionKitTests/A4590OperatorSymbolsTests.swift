import BastionKit
import Foundation
import Testing

private let a4590Tint = RGB(red: 0x13, green: 0x29, blue: 0xb1)

@Test func a4590_onlyAnExplicitOperatorColorExtendsThePlainKinds() {
    let examples: [(CodeLanguage, String, [String])] = [
        (.typescript, "x => other > value + 1", ["=>", ">", "+"]),
        (.javascript, "x !== y && a ?? b", ["!==", "&&", "??"]),
        (.swift, "x -> a < b || c >= d", ["->", "<", "||", ">="]),
        (.rust, "x += a << b & !mask", ["+=", "<<", "&", "!"]),
        (.go, "x <- a / b % c ^ d", ["<-", "/", "%", "^"]),
        (.python, "x = a // b ** c - ~d # +=", ["=", "//", "**", "-", "~"]),
        (.sql, "SELECT a + b FROM t WHERE c <> 'x=>y' -- !", ["+", "<>"]),
    ]
    for (language, text, expected) in examples {
        let rules = SyntaxRules.spans(text, language: language)
        let base = CodeKind.spans(in: text, language: language, rules: rules)
        for preset in CodePresets.all {
            let colors = CodeColors(preset: preset, custom: [.keywords: a4590Tint])
            #expect(colors.highlights(in: text, language: language, rules: rules).kinds == base)
        }
        let colors = CodeColors(custom: [.operators: a4590Tint])
        let styled = colors.highlights(in: text, language: language, rules: rules)
        let operators = styled.kinds.filter { $0.kind == .punctuation }
        let symbols = operators.map { (text as NSString).substring(with: NSRange(location: $0.start, length: $0.length)) }
        #expect(symbols == expected)
        #expect(styled.kinds.filter { $0.kind != .punctuation } == base)
        #expect(colors[CodeKind.punctuation] == a4590Tint)
    }
}

@Test func a4590_operatorsRespectStringsCommentsAndUTF16AcrossLineEdits() {
    let text = "/* 🎿 => */\r\nrank(x => x + 1, \"https://example.org/?a=b+c\") // >"
    let colors = CodeColors(custom: [.operators: a4590Tint, .functions: a4590Tint])
    func highlights(_ text: String) -> (kinds: [CodeSpan], functions: [Range<Int>]) {
        colors.highlights(in: text, language: .typescript, rules: SyntaxRules.spans(text, language: .typescript))
    }
    let result = highlights(text)
    let source = text as NSString
    let symbols = result.kinds.filter { $0.kind == .punctuation }.map { source.substring(with: NSRange(location: $0.start, length: $0.length)) }
    #expect(symbols == ["(", "=>", "+", ",", ")"])
    #expect(result.functions.map { source.substring(with: NSRange($0)) } == ["rank"])
    let offset = source.range(of: "rank").location
    let line = highlights(source.substring(from: offset))
    let shifted = line.kinds.map { CodeSpan(start: $0.start + offset, length: $0.length, kind: $0.kind) }
    #expect(shifted == result.kinds.filter { $0.start >= offset })
}

@Test func a4590_pathsAndMarkupStayIndependentOfTheOperatorsOverride() {
    let text = "https://example.org/a-b?v=1+2&x=3"
    let examples: [(CodeLanguage?, String)] = [
        (nil, text), (.markdown, "[link](\(text))"), (.html, "<a href='\(text)'>+1</a>"),
        (.css, ".my-icon { background-image: url(\(text)); }"), (.shell, "curl \(text)"),
        (.json, "{\"path\":\"\(text)\"}"), (.yaml, "path: \(text)"), (.toml, "path = '\(text)'"),
    ]
    for (language, sample) in examples {
        let rules = SyntaxRules.spans(sample, language: language)
        let base = CodeKind.spans(in: sample, language: language, rules: rules)
        let colors = CodeColors(custom: [.operators: a4590Tint])
        #expect(colors.highlights(in: sample, language: language, rules: rules).kinds == base)
    }
}
