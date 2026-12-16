import BastionKit
import Testing

private func a4656Pieces(_ text: String, _ kind: CodeKind, language: CodeLanguage = .toml) -> [String] {
    let rules = SyntaxRules.spans(text, language: language)
    let spans = CodeKind.spans(in: text, language: language, rules: rules)
    let units = Array(text.utf16)
    return spans.filter { $0.kind == kind }.map {
        String(decoding: units[$0.start..<($0.start + $0.length)], as: UTF16.self)
    }
}

@Test func a4656_mixedPathsPreserveValuesCommentsAndQuotedDots() {
    let text = #"""
        service."us.west".port = 8080
        "pack.age" . details . 'path' = 'a.b = 2' # ignored."key" = 3
        true.1.2.'literal\'.name = false
        -region . "a\".b = #c" = "east.west"
        "part".'part'.final = true
        edition.workspace = 42
        """#
    #expect(a4656Pieces(text, .property) == [
        #"service."us.west".port"#, #""pack.age" . details . 'path'"#, #"true.1.2.'literal\'.name"#,
        #"-region . "a\".b = #c""#, #""part".'part'.final"#, "edition.workspace",
    ])
    #expect(a4656Pieces(text, .number) == ["8080", "42"])
    #expect(a4656Pieces(text, .string) == ["'a.b = 2'", #""east.west""#])
    #expect(a4656Pieces(text, .constant) == ["false", "true"])
    #expect(a4656Pieces(text, .comment) == [#"# ignored."key" = 3"#])
}

@Test func a4656_noPartialPathOrValueBecomesAKey() {
    let incomplete = [
        ".leading = 1", "trailing. = 2", "bare..name = 3", "a. .b = 4", "a. 'key' .", "a. 'key' . = 5",
        "a. 'key' ..b = 6", "a.'key'b = 7", "a.'a''b' = 8", "a.'broken = 9", #"a."open\" = true"#,
        "a.'''triple''' = 1", "a.'first\nsecond' = 2", "a.'key'.inv@lid = 3", "a.\n. 'key' = 3",
        "a . 'b' # .c = true", "'a'.'b' = 1", "['a'.b]",
    ]
    for text in incomplete {
        #expect(a4656Pieces(text, .property).isEmpty)
    }
    let values = #"""
        body = """
        not."a.key" = false
        """
        title = { inner."key" = "value" }
        # 'a'.b = false
        """#
    #expect(a4656Pieces(values, .property) == ["body", "title"])
    #expect(a4656Pieces("true . 'key' . = 1", .constant) == ["true"])
    #expect(a4656Pieces("true . 'key' . = 1", .string) == ["'key'"])
}

@Test func a4656_incrementalHighlightsAgreeAfterEditsWithUnicodeAndCRLF() {
    let prefix = "# 🎿\r\nold.'👋' = true\r\n"
    let tint = RGB(red: 0x62, green: 0x16, blue: 0xAD)
    let colors = CodeColors(custom: [.properties: tint, .functions: tint, .operators: tint])
    let indent = "\t "
    for key in ["service\t.\t'🏠.東京'.name", "'cafe\u{301}' . 1 . \"🌊\"", "a.\"\".b", "a..'missing'"] {
        let line = indent + key + " \t= '🍎'\r\n"
        let text = prefix + line + "tail = 1"
        let whole = CodeKind.spans(in: text, language: .toml, rules: SyntaxRules.spans(text, language: .toml))
        let offset = prefix.utf16.count
        let inside = whole.filter { $0.start >= offset && $0.start < offset + line.utf16.count }
        let local = colors.highlights(in: line, language: .toml, rules: SyntaxRules.spans(line, language: .toml))
        #expect(local.kinds == inside.map { CodeSpan(start: $0.start - offset, length: $0.length, kind: $0.kind) })
        #expect(local.functions.isEmpty)
        let expected: [CodeSpan] = key == "a..'missing'" ? [] : [
            CodeSpan(start: indent.utf16.count, length: key.utf16.count, kind: .property)
        ]
        #expect(local.kinds.filter { colors[$0.kind] == tint } == expected)
    }
}

@Test func a4656_dottedKeyRecognitionStaysInTOML() {
    let yaml = "host.name: yes\n- 'it''s here': ok\nservice.'region'.port: true\npath . 'x' = 2"
    #expect(a4656Pieces(yaml, .property, language: .yaml) == ["host.name", "'it''s here'"])
    let json = #"{"a.b": "service.'us'.port = 123"}"#
    #expect(a4656Pieces(json, .property, language: .json) == [#""a.b""#])
    #expect(a4656Pieces("service.'us'.port = 123", .property, language: .shell).isEmpty)
}
