import Testing

@testable import BastionKit

private func cssSpans(_ text: String) -> [CodeSpan] {
    CodeKind.spans(in: text, language: .css, rules: SyntaxRules.spans(text, language: .css))
}

private func pieces(_ text: String, _ spans: [CodeSpan], of kind: CodeKind) -> [String] {
    let units = Array(text.utf16)
    return spans.filter { $0.kind == kind }.map {
        String(decoding: units[$0.start..<($0.start + $0.length)], as: UTF16.self)
    }
}

@Test func a4452_declarationsKeepTheirWholeNameAndLeaveSelectorsPlain() {
    let text = """
        @media (min-width: 20em) {
          :root { --brand-color: #abc; }
          a:hover,
          button:focus-visible { background-color:var(--brand-color); color:red;
            &:is(.selected, a:hover) { outline: none }
            input[aria-label="a:b"]::placeholder { -webkit-user-select: none }
            label:not([hidden]) { font-weight:bold }
            div::after { content: ""; }
          }
        }
        """
    #expect(pieces(text, cssSpans(text), of: .property) == [
        "--brand-color", "background-color", "color", "outline", "-webkit-user-select", "font-weight", "content",
    ])
}

@Test func a4452_rulesTakePrecedenceAndPunctuationStaysInOrder() {
    let text = #"a { /* fake: 1; */ content: "{; hidden: 3; }"; width /* size */ : 10px; opacity:0.5 }"#
    let spans = cssSpans(text)
    #expect(pieces(text, spans, of: .property) == ["content", "width", "opacity"])
    #expect(pieces(text, spans, of: .comment) == ["/* fake: 1; */", "/* size */"])
    #expect(pieces(text, spans, of: .string) == [#""{; hidden: 3; }""#])
    #expect(pieces(text, spans, of: .number) == ["10px", "0.5"])
    #expect(pieces(text, spans, of: .punctuation) == ["{", ":", ";", ":", ";", ":", "}"])
    for (left, right) in zip(spans, spans.dropFirst()) {
        #expect(left.start + left.length <= right.start)
    }
}

@Test func a4452_multilineCommentsEndSelectorLookaheadBeforeLaterDeclarations() {
    let text = String(repeating: "button:hover /* { ;\n*/ ", count: 512) + "color: blue;"
    let spans = cssSpans(text)
    #expect(pieces(text, spans, of: .property) == ["color"])
    #expect(pieces(text, spans, of: .comment).count == 512)
}

@Test func a4452_lineEditsAndDiffUseTheSameUTF16PositionsAndPropertyOverride() {
    let prefix = ".tile {\r\n"
    let indent = "  /* 🎨 */ "
    let name = "--été-🌱"
    let line = indent + name + ": blue; border-color: var(" + name + ")\r\n"
    let whole = cssSpans(prefix + line + "}").filter { $0.start >= prefix.utf16.count && $0.start < (prefix + line).utf16.count }
    let tint = RGB(red: 0x12, green: 0x34, blue: 0x56)
    let colors = CodeColors(custom: [.properties: tint, .functions: tint])
    let result = colors.highlights(in: line, language: .css, rules: SyntaxRules.spans(line, language: .css))
    #expect(result.functions.isEmpty)
    #expect(result.kinds == whole.map { CodeSpan(start: $0.start - prefix.utf16.count, length: $0.length, kind: $0.kind) })
    #expect(pieces(line, result.kinds, of: .property) == [name, "border-color"])
    #expect(result.kinds.contains(CodeSpan(start: indent.utf16.count, length: name.utf16.count, kind: .property)))
    #expect(result.kinds.filter { colors[$0.kind] == tint }.map(\.kind) == [.property, .property])
}
