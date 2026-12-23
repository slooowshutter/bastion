import BastionKit
import Testing

@Test func a4547_extensionUsesTheLowercaseFilenamesOwnIndices() {
    #expect(CodeLanguage.of(path: "src/İ.SwIfT") == .swift)
    #expect(CodeLanguage.of(path: "App.Swift/ẞ.TSX") == .typescript)
    #expect(CodeLanguage.of(path: "İ.ẞ/K.K.TOML") == .toml)
    #expect(CodeLanguage.of(path: "📁/.İ.YML") == .yaml)
    #expect(CodeLanguage.of(path: "İ/.ZSHRC") == .shell)
    #expect(CodeLanguage.of(path: "lib.ts/.Swift") == nil)
    #expect(CodeLanguage.of(path: "src/İ.swift.unknown") == nil)
    #expect(CodeLanguage.of(path: "x.swift/ẞ") == nil)
}

private func a4547Spans(_ text: String, _ language: CodeLanguage) -> [CodeSpan] {
    CodeKind.spans(in: text, language: language, rules: SyntaxRules.spans(text, language: language))
}

private func a4547Pieces(_ text: String, _ language: CodeLanguage, _ kind: CodeKind) -> [String] {
    let units = Array(text.utf16)
    return a4547Spans(text, language).filter { $0.kind == kind }.map {
        String(decoding: units[$0.start..<($0.start + $0.length)], as: UTF16.self)
    }
}

@Test func a4547_yamlRecognizesDashKeysAndDoubledSingleQuotes() {
    let text = #"""
        - 'it''s here': "a: b"
        -   "a\"b" : 'https://example.org:1234'
          "key #2": # 'ignored': 1
        'final':
        """#
    #expect(a4547Pieces(text, .yaml, .property) == ["'it''s here'", #""a\"b""#, #""key #2""#, "'final'"])
    #expect(a4547Pieces(text, .yaml, .string) == [#""a: b""#, "'https://example.org:1234'"])
    #expect(a4547Pieces(text, .yaml, .comment) == ["# 'ignored': 1"])
}

@Test func a4547_tomlRecognizesQuotedKeysAndPreservesValues() {
    let text = #"""
        "x\" = # y" = "a = b"
        'a.b'='yes' # "ignored" = false
        "true" = true
        """#
    #expect(a4547Pieces(text, .toml, .property) == [#""x\" = # y""#, "'a.b'", #""true""#])
    #expect(a4547Pieces(text, .toml, .string) == [#""a = b""#, "'yes'"])
    #expect(a4547Pieces(text, .toml, .comment) == [#"# "ignored" = false"#])
    #expect(a4547Pieces(text, .toml, .constant) == ["true"])
}

@Test func a4547_ambiguousAndUnfinishedTextStaysUnchanged() {
    let yaml = [
        #""http"://example.org"#, #""https://example.org""#, "'x':no-space", "'a''b: missing quote",
        "'a' 'b': 2", #""open\": 2"#, #"-"x": value"#, #"x "name": y"#, #""unfinished: true"#,
    ]
    let toml = [
        "'''unsupported''' = 1", "\"\"\"a\nb\"\"\" = 2", "'a''b' = false",
        "'a'.'b' = 1", "- 'x' = 1", "x 'key' = true", #""unfinished = 1"#,
    ]
    for text in yaml { #expect(a4547Pieces(text, .yaml, .property).isEmpty) }
    for text in toml { #expect(a4547Pieces(text, .toml, .property).isEmpty) }
}

@Test func a4547_incrementalAndWholeHighlightsAgreeAcrossCRLFAndUnicode() {
    let prefix = "# 🌊\r\n"
    let tint = RGB(red: 0x12, green: 0x34, blue: 0x56)
    let colors = CodeColors(custom: [.properties: tint, .functions: tint])
    let key = "\"🎿 café\""
    for language in [CodeLanguage.yaml, .toml] {
        let indent = language == .yaml ? "  - " : "\t"
        let line = indent + key + (language == .yaml ? ":\r\n" : "\t= '📁'\r\n")
        let whole = a4547Spans(prefix + line + "# end", language)
        let offset = prefix.utf16.count
        let inside = whole.filter { $0.start >= offset && $0.start < offset + line.utf16.count }
        let painted = colors.highlights(in: line, language: language, rules: SyntaxRules.spans(line, language: language))
        #expect(painted.kinds == inside.map { CodeSpan(start: $0.start - offset, length: $0.length, kind: $0.kind) })
        #expect(painted.functions.isEmpty)
        #expect(painted.kinds.filter { colors[$0.kind] == tint } == [
            CodeSpan(start: indent.utf16.count, length: key.utf16.count, kind: .property)
        ])
    }
}
