// Part 22, card A2208. The web's code colors (testing-ui/app/shared/code-colors.ts, highlight.ts): sixteen presets,
// each Vitesse Dark with one color changed, and the ten roles of code whose color the owner sets over a preset. They
// go with every theme. The editor and the diff draw each run of code in the color of its kind (`CodeKind`).

/// A role of code whose color the owner can set: the web's `TokenRole`, in the order of its `tokenRoles`.
public enum CodeRole: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case text, variables, properties, functions, keywords, operators, types, strings, numbers, comments

    /// The name of its row on the Theme page.
    public var label: String {
        switch self {
        case .text: "Plain text"
        case .variables: "Variables"
        case .properties: "Properties and keys"
        case .functions: "Functions"
        case .keywords: "Keywords"
        case .operators: "Operators and brackets"
        case .types: "Types"
        case .strings: "Strings"
        case .numbers: "Numbers and constants"
        case .comments: "Comments"
        }
    }

    /// Code of this role, which its row shows in the role's color.
    public var example: String {
        switch self {
        case .text: "Anything no other color takes"
        case .variables: "value, members, today"
        case .properties: "rank:, .length"
        case .functions: "competitionRank, filter"
        case .keywords: "export, const, return"
        case .operators: "=> > + { }"
        case .types: "number, ScoreMemberResult"
        case .strings: "\"tie\""
        case .numbers: "1, true, null"
        case .comments: "// Ties share a place"
        }
    }

    /// Its color in Vitesse Dark: the color of its first token in the web's sample (`tokenDefaults`), as `#rrggbb`.
    var vitesse: RGB {
        switch self {
        case .text: CodeKind.vitessePlain
        case .variables: CodeKind.variable.vitesse
        case .properties: CodeKind.property.vitesse
        case .functions: CodeKind.vitesseFunction
        case .keywords: CodeKind.keyword.vitesse
        case .operators: CodeKind.punctuation.vitesse
        case .types: CodeKind.type.vitesse
        case .strings: CodeKind.string.vitesse
        case .numbers: CodeKind.number.vitesse
        case .comments: CodeKind.comment.vitesse
        }
    }
}

/// A run of code as the editor and the diff tell it apart, finer than a role: Vitesse Dark gives `export` and
/// `const`, both keywords, two colors. Plain text has no kind.
public enum CodeKind: String, CaseIterable, Sendable {
    /// `// …`, `/* … */`, `# …`.
    case comment
    case string
    case number
    /// `true`, `false`, Swift's `nil`, Python's `None`.
    case constant
    /// TypeScript's `null` and `undefined`, Go's `nil`: Vitesse Dark gives them the color of `const`.
    case null
    /// Every other keyword: `export`, `return`, `if`, `import`.
    case keyword
    /// Declarations, modifiers, and words that work as operators: `const`, `function`, `static`, `typeof`, `in`.
    case storage
    /// A built-in type (`number`, `i32`, `str`), or a name that starts with a capital (`Rank`).
    case type
    /// A name after "." (`above.length`), a key before ":" (`rank:`, a JSON or YAML key), a TOML key or a CSS property.
    case property
    /// Any other name, in the languages whose grammar on the web colors them: TypeScript, JavaScript, Rust and Go.
    case variable
    /// Brackets and separators: `( ) [ ] { } , ; . :`.
    case punctuation

    /// The role whose color the owner sets for it.
    public var role: CodeRole {
        switch self {
        case .comment: .comments
        case .string: .strings
        case .number, .constant, .null: .numbers
        case .keyword, .storage: .keywords
        case .type: .types
        case .property: .properties
        case .variable: .variables
        case .punctuation: .operators
        }
    }

    /// Its color in Vitesse Dark (`@shikijs/themes/vitesse-dark`, the alpha of a color dropped as the web's rows do).
    var vitesse: RGB {
        switch self {
        case .comment: RGB(red: 0x75, green: 0x85, blue: 0x75)
        case .string: RGB(red: 0xc9, green: 0x8a, blue: 0x7d)
        case .number: RGB(red: 0x4c, green: 0x9a, blue: 0x91)
        case .constant, .keyword: RGB(red: 0x4d, green: 0x93, blue: 0x75)
        case .null, .storage: CodePresets.keywords
        case .type: RGB(red: 0x5d, green: 0xa9, blue: 0x94)
        case .property: RGB(red: 0xb8, green: 0xa9, blue: 0x65)
        case .variable: CodePresets.names
        case .punctuation: RGB(red: 0x66, green: 0x66, blue: 0x66)
        }
    }

    /// Vitesse Dark's plain text (`#dbd7caee`) and functions, which no kind draws.
    static let vitessePlain = RGB(red: 0xdb, green: 0xd7, blue: 0xca)
    static let vitesseFunction = RGB(red: 0x80, green: 0xa6, blue: 0x65)
}

/// One preset: Vitesse Dark with the color `from` changed to `to`, which keeps its brightness (the web's `CodeColors`).
public struct CodePreset: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let note: String
    public let from: RGB
    public let to: RGB

    /// `color` as this preset has it: `to` in place of `from`, every other color as Vitesse Dark has it.
    func apply(_ color: RGB) -> RGB {
        color == from ? to : color
    }
}

/// The sixteen presets of the web, in its order. The first is the default.
public enum CodePresets {
    /// Vitesse Dark's color for names: variables, parameters, members.
    static let names = RGB(red: 0xbd, green: 0x97, blue: 0x6a)
    /// Vitesse Dark's color for const, function, type, operators and null.
    static let keywords = RGB(red: 0xcb, green: 0x76, blue: 0x76)

    public static let all: [CodePreset] = {
        func preset(_ id: String, _ name: String, _ note: String, _ from: RGB, _ to: String) -> CodePreset {
            CodePreset(id: id, name: name, note: note, from: from, to: RGB(hex: to) ?? from)
        }
        let namesNote = { (color: String) in "Names (members, today, steps) in \(color). const and function stay orange." }
        let constNote = { (color: String) in "const, function and operators in \(color). Names stay yellow." }
        return [
            // Yellow names changed, orange kept.
            preset("cc-names-sky", "Names sky", namesNote("sky blue"), names, "#6AA8C4"),
            preset("cc-names-blue", "Names blue", namesNote("blue"), names, "#76A4CB"),
            preset("cc-names-periwinkle", "Names periwinkle", namesNote("periwinkle"), names, "#8A9DCF"),
            preset("cc-names-violet", "Names violet", namesNote("violet"), names, "#9E97CB"),
            preset("cc-names-orchid", "Names orchid", namesNote("orchid pink"), names, "#B58FBB"),
            preset("cc-names-ice", "Names ice", namesNote("pale ice blue"), names, "#A7CADC"),
            preset("cc-names-white", "Names white", namesNote("the plain text color"), names, "#DBD7CA"),
            preset("cc-names-grey", "Names grey", namesNote("grey"), names, "#999FA6"),
            // Orange const changed, yellow kept.
            preset("cc-const-green", "const green", constNote("the green of export and return"), keywords, "#4D9375"),
            preset("cc-const-sky", "const sky", constNote("sky blue"), keywords, "#3E9EC7"),
            preset("cc-const-blue", "const blue", constNote("blue"), keywords, "#5C96D1"),
            preset("cc-const-periwinkle", "const periwinkle", constNote("periwinkle"), keywords, "#7B8DD3"),
            preset("cc-const-violet", "const violet", constNote("violet"), keywords, "#9C82CA"),
            preset("cc-const-magenta", "const magenta", constNote("magenta"), keywords, "#B779B1"),
            preset("cc-const-pink", "const pink", constNote("pink"), keywords, "#C47599"),
            preset("cc-const-grey", "const grey", constNote("grey"), keywords, "#8C9399"),
        ]
    }()

    /// The preset with this id, or nil.
    public static func named(_ id: String) -> CodePreset? {
        all.first { $0.id == id }
    }
}

/// The colors of code in front: a preset, and the owner's color of each role over it (the web's `customSyntax`).
public struct CodeColors: Sendable, Hashable {
    public let preset: CodePreset
    /// The owner's colors. A role with none takes the preset's.
    public let custom: [CodeRole: RGB]

    /// The first preset, with no color of the owner.
    public init(preset: CodePreset = CodePresets.all[0], custom: [CodeRole: RGB] = [:]) {
        self.preset = preset
        self.custom = custom
    }

    /// The color of a role, which its row shows: the owner's, else the preset's (the web's `tokenDefaults`).
    public subscript(role: CodeRole) -> RGB {
        custom[role] ?? preset.apply(role.vitesse)
    }

    /// Call names and operator symbols stay plain unless the owner colors their roles.
    public func highlights(in text: String, language: CodeLanguage?, rules: [ColoredSpan]) -> (kinds: [CodeSpan], functions: [Range<Int>]) {
        CodeKind.scan(in: text, language: language, rules: rules, functions: custom[.functions] != nil, operators: custom[.operators] != nil)
    }

    /// The color of a kind: the owner's color of its role, else the preset's color of the kind.
    public subscript(kind: CodeKind) -> RGB {
        custom[kind.role] ?? preset.apply(kind.vitesse)
    }
}

// MARK: - The kinds of a text

/// A run of code of one kind. `start` and `length` count UTF-16 code units, as `ColoredSpan` does.
public struct CodeSpan: Equatable, Sendable {
    public var start: Int
    public var length: Int
    public var kind: CodeKind

    public init(start: Int, length: Int, kind: CodeKind) {
        self.start = start
        self.length = length
        self.kind = kind
    }
}

extension CodeKind {
    /// The kinds of `text` in `language`, in order, never overlapping, never empty. `rules` are
    /// `SyntaxRules.spans(text, language:)`: a comment, a string and a number keep their kind; a keyword takes the kind
    /// of its word in the language (`storage`, `constant`, `null`, `type`, else `keyword`). In the text between them:
    ///
    /// - **Names** (Swift, Rust, TypeScript, JavaScript, Python, Go), in this order: a built-in type of the language
    ///   (`i32`, `int`) is a `type`; a name right before "(" (or Rust's "!(") stays plain, as card A26b's rules keep a
    ///   function's name; in TypeScript and JavaScript, a name right before one ":" is a `property` when the innermost
    ///   bracket open on its line is "{", or when no bracket is open and it starts its line (an object's key); a name
    ///   right after "." is a `property`; a name that starts with a capital and holds a small letter (or is one
    ///   capital alone, as `T`) is a `type`;
    ///   any other is a `variable` in TypeScript, JavaScript, Rust and Go, and plain in Swift and Python, as their
    ///   grammars on the web leave it.
    /// - **Keys**: in JSON, a string followed (after spaces) by ":" is a `property`; in YAML, a name at the start of
    ///   its line (after spaces and "- ") followed by ":" and a space or the line end; in TOML, a name at the start of
    ///   its line followed (after spaces) by "=". TOML also accepts a dotted path mixing bare and quoted names.
    /// - **CSS**: a declaration name before ":", including hyphens and the "--" of a custom property.
    /// - **Brackets and separators** `( ) [ ] { } , ; . :` are `punctuation` in the languages with names, JSON, CSS
    ///   and SQL. Operators (`+ = > /`) stay plain: card A26b's rules keep `//` plain in Python.
    ///
    /// Each line is read on its own (the brackets open on a line are forgotten at its end), so a line's kinds depend
    /// only on the line and on the spans of `rules` that reach it: the editor colors again only the lines that a
    /// change reaches. With `nil` as the language, the kinds of `rules` alone.
    public static func spans(in text: String, language: CodeLanguage?, rules: [ColoredSpan]) -> [CodeSpan] {
        scan(in: text, language: language, rules: rules, functions: false).kinds
    }

    fileprivate static func scan(in text: String, language: CodeLanguage?, rules: [ColoredSpan], functions: Bool, operators: Bool = false)
        -> (kinds: [CodeSpan], functions: [Range<Int>])
    {
        guard !rules.isEmpty || language != nil else { return ([], []) }
        let units = Array(text.utf16)
        let words = language.map(CodeWords.of) ?? CodeWords()
        // In markup, configuration, CSS and shell the same symbols often belong to paths, URLs or names.
        var scan = KindScan(units: units, words: words, functions: functions, operators: operators && (words.names || language == .sql),
                            rust: language == .rust)
        var next = 0
        var i = 0
        while i < units.count {
            // A YAML or TOML key may hold a keyword or a number of `SyntaxRules` (`runs-on`): the spans it holds are passed.
            if let end = scan.lineKey(at: i, rules: rules, next: next) {
                i = end
                continue
            }
            if next < rules.count, rules[next].start <= i {
                let rule = rules[next]
                next += 1
                let end = min(units.count, rule.start + rule.length)
                guard rule.start == i, end > i else { continue }
                scan.rule(rule.color, from: i, to: end)
                i = end
                continue
            }
            if language == .css, let end = scan.cssProperty(at: i, rules: rules, next: next) {
                i = end
                continue
            }
            i = scan.gap(at: i, before: next < rules.count ? rules[next].start : units.count)
        }
        return (scan.spans, scan.calls)
    }
}

/// The words of one language that sort its keywords and names.
private struct CodeWords {
    /// The kind of a keyword of `SyntaxRules` that is not a plain `keyword`.
    var keywords: [String: CodeKind] = [:]
    /// Built-in types that are no keyword of `SyntaxRules`.
    var types: Set<String> = []
    /// Names are sorted: types, properties, calls.
    var names = false
    /// Other names are variables.
    var variables = false
    /// A name before ":" in braces is a key.
    var objectKeys = false
    var punctuation = false
    /// A string before ":" is a key.
    var stringKeys = false
    /// The character after a key at the start of a line: ":" in YAML, "=" in TOML.
    var lineKey: UInt16?

    static func of(_ language: CodeLanguage) -> CodeWords {
        table[language] ?? CodeWords()
    }

    private static func kinds(_ list: [(CodeKind, String)]) -> [String: CodeKind] {
        var kinds: [String: CodeKind] = [:]
        for (kind, words) in list {
            for word in words.split(separator: " ") { kinds[String(word)] = kind }
        }
        return kinds
    }

    /// Taken from the web's grammars as Vitesse Dark colors them.
    private static let table: [CodeLanguage: CodeWords] = {
        var swift = CodeWords(names: true, punctuation: true)
        swift.keywords = kinds([
            (
                .storage,
                "actor async class convenience deinit enum extension final func indirect init inout lazy mutating nonisolated override protocol"
                    + " required rethrows static struct subscript throws"
            ),
            (.constant, "true false nil"),
        ])
        var rust = CodeWords(names: true, variables: true, punctuation: true)
        rust.keywords = kinds([(.storage, "const enum extern let mod mut static struct trait type"), (.constant, "true false")])
        rust.types = Set("bool char str i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64".split(separator: " ").map(String.init))
        var script = CodeWords(names: true, variables: true, objectKeys: true, punctuation: true)
        script.keywords = kinds([
            (
                .storage,
                "abstract async class const declare delete enum extends function implements in instanceof interface keyof let namespace new of"
                    + " private protected public readonly static type typeof var void"
            ),
            (.constant, "true false"), (.null, "null undefined"), (.type, "any bigint boolean never number string symbol unknown"),
        ])
        var python = CodeWords(names: true, punctuation: true)
        python.keywords = kinds([(.storage, "and async class def global in is lambda nonlocal not or"), (.constant, "True False None")])
        python.types = Set("bool bytes dict float int list set str tuple".split(separator: " ").map(String.init))
        var go = CodeWords(names: true, variables: true, punctuation: true)
        go.keywords = kinds([(.constant, "true false"), (.null, "nil")])
        go.types = Set(
            "any bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr"
                .split(separator: " ").map(String.init))
        var json = CodeWords(punctuation: true, stringKeys: true)
        json.keywords = kinds([(.constant, "true false null")])
        var yaml = CodeWords(lineKey: 0x3A)
        yaml.keywords = kinds([(.constant, "true false null yes no on off")])
        var toml = CodeWords(lineKey: 0x3D)
        toml.keywords = kinds([(.constant, "true false")])
        return [
            .swift: swift, .rust: rust, .typescript: script, .javascript: script, .python: python, .go: go, .json: json, .yaml: yaml,
            .toml: toml, .css: CodeWords(punctuation: true), .sql: CodeWords(punctuation: true),
        ]
    }()
}

/// One pass of `CodeKind.spans`: the spans so far, and the brackets open on the line.
private struct KindScan {
    let units: [UInt16]
    let words: CodeWords
    private(set) var spans: [CodeSpan] = []
    /// The brackets opened on this line and not closed.
    private var open: [UInt16] = []
    private var cssStart = true

    private let functions: Bool
    private let operators: Bool
    private let rust: Bool
    private(set) var calls: [Range<Int>] = []

    init(units: [UInt16], words: CodeWords, functions: Bool, operators: Bool, rust: Bool) {
        self.functions = functions
        self.operators = operators
        self.rust = rust
        self.units = units
        self.words = words
    }

    private static let newline: UInt16 = 0x0A
    private static let operatorSymbols = Set("!%&*+-/<=>?^|~".utf16)

    /// A span of `SyntaxRules` from `start` to `end`.
    mutating func rule(_ color: CodeColor, from start: Int, to end: Int) {
        let kind: CodeKind
        switch color {
        case .comment: kind = .comment
        case .number: kind = .number
        case .string: kind = words.stringKeys && isFollowed(by: 0x3A, at: end, skippingSpaces: true) ? .property : .string
        case .keyword: kind = words.keywords[String(decoding: units[start..<end], as: UTF16.self)] ?? .keyword
        }
        add(start, end, kind)
        if color != .comment { cssStart = false }
        if units[start..<end].contains(Self.newline) {
            open.removeAll()
            cssStart = true
        }
    }

    /// Test only the first name of a statement. Look ahead at most to its end on this line:
    /// a nested selector like `button:hover` opens a block, while a declaration ends in ";" or "}".
    mutating func cssProperty(at start: Int, rules: [ColoredSpan], next: Int) -> Int? {
        let first = units[start]
        switch first {
        case Self.newline, 0x7B, 0x7D:
            cssStart = true
            return nil
        case 0x3B:
            cssStart = open.isEmpty || open.last == 0x7B
            return nil
        case 0x20, 0x09, 0x0D: return nil
        default: break
        }
        guard cssStart else { return nil }
        cssStart = false
        guard (isWord(first) && !isDigit(first)) || first == 0x2D else { return nil }
        let limit = next < rules.count ? rules[next].start : units.count
        var end = start + 1
        while end < limit, isWord(units[end]) || units[end] == 0x2D { end += 1 }
        guard first != 0x2D || end > start + 1 else { return nil }

        var i = end
        var rule = next
        var colon = false
        while i < units.count {
            if rule < rules.count, rules[rule].start == i {
                let span = rules[rule]
                guard colon || span.color == .comment else { return nil }
                let stop = min(units.count, i + span.length)
                // A multiline comment restarts the scan. Never look through it into the next statement.
                guard stop > i, !units[i..<stop].contains(Self.newline) else { return nil }
                i = stop
                rule += 1
                continue
            }
            if colon {
                if units[i] == 0x7B || units[i] == Self.newline { return nil }
                if units[i] == 0x3B || units[i] == 0x7D { break }
            } else if units[i] == 0x3A {
                colon = true
                if i + 1 == units.count { break }
                let value = units[i + 1]
                if value == 0x3A { return nil }
                if first == 0x2D && units[start + 1] == 0x2D { break }
                // A pseudo-class starts immediately with an identifier.
                if value != 0x2D && (!isWord(value) || isDigit(value)) { break }
            } else if units[i] != 0x20 && units[i] != 0x09 {
                return nil
            }
            i += 1
        }
        guard colon, i < units.count else { return nil }
        add(start, end, .property)
        return end
    }

    /// Reads the text from `i`, which no span of `SyntaxRules` holds, up to at most `limit`; answers where it stopped.
    mutating func gap(at i: Int, before limit: Int) -> Int {
        let unit = units[i]
        if unit == Self.newline {
            open.removeAll()
            return i + 1
        }
        if isWord(unit), !isDigit(unit) {
            var end = i + 1
            while end < limit, isWord(units[end]) { end += 1 }
            if let kind = name(i, end) { add(i, end, kind) }
            return end
        }
        if words.punctuation {
            switch unit {
            case 0x28, 0x5B, 0x7B:  // ( [ {
                open.append(unit)
                add(i, i + 1, .punctuation)
            case 0x29, 0x5D, 0x7D:  // ) ] }
                if !open.isEmpty { open.removeLast() }
                add(i, i + 1, .punctuation)
            case 0x2C, 0x3B, 0x2E, 0x3A:  // , ; . :
                add(i, i + 1, .punctuation)
            default:
                if operators && Self.operatorSymbols.contains(unit) { add(i, i + 1, .punctuation) }
            }
        }
        return i + 1
    }

    /// The kind of the name from `start` to `end`, or nil for plain.
    private mutating func name(_ start: Int, _ end: Int) -> CodeKind? {
        guard words.names else { return nil }
        if !words.types.isEmpty, end - start <= 10, words.types.contains(String(decoding: units[start..<end], as: UTF16.self)) {
            return .type
        }
        let macro = end + 1 < units.count && units[end] == 0x21 && units[end + 1] == 0x28
        if isFollowed(by: 0x28, at: end, skippingSpaces: false) || macro {
            if functions && (!macro || rust) { calls.append(start..<end) }
            return nil
        }
        if words.objectKeys, isObjectKey(start, end) { return .property }
        if start > 0, units[start - 1] == 0x2E { return .property }
        if isCapitalized(start, end) { return .type }
        return words.variables ? .variable : nil
    }

    /// A name right before one ":", inside braces or first on a line with no bracket open.
    private func isObjectKey(_ start: Int, _ end: Int) -> Bool {
        guard end < units.count, units[end] == 0x3A, end + 1 >= units.count || units[end + 1] != 0x3A else { return false }
        if let last = open.last { return last == 0x7B }
        return startsLine(start, allowingDash: false)
    }

    /// The end of YAML's or TOML's key that starts at `i`, which it adds as a `property`; nil when none starts there.
    mutating func lineKey(at i: Int, rules: [ColoredSpan], next: Int) -> Int? {
        guard let mark = words.lineKey else { return nil }
        let quoted = units[i] == 0x22 || units[i] == 0x27
        guard quoted || isWord(units[i]) || (mark == 0x3D && units[i] == 0x2D),
              startsLine(i, allowingDash: mark == 0x3A) else { return nil }
        if mark == 0x3D {
            guard let end = tomlKeyEnd(at: i, rules: rules, next: next) else { return nil }
            add(i, end, .property)
            return end
        }
        var end = i
        if quoted {
            guard let stop = quotedKeyEnd(at: i, yaml: true, rules: rules, next: next) else { return nil }
            end = stop
        } else {
            while end < units.count, isWord(units[end]) || units[end] == 0x2D || units[end] == 0x2E { end += 1 }
        }
        let separator = quoted ? skippingSpaces(at: end) : end
        guard separator < units.count, units[separator] == mark else { return nil }
        let after = separator + 1 < units.count ? units[separator + 1] : Self.newline
        guard after == 0x20 || after == 0x09 || after == Self.newline || after == 0x0D else { return nil }
        add(i, end, .property)
        return end
    }

    /// Validate the whole path before replacing any string, number or keyword spans inside it.
    private func tomlKeyEnd(at start: Int, rules: [ColoredSpan], next: Int) -> Int? {
        var component = start
        var rule = next
        var hasBareName = false
        while component < units.count {
            var end = component
            if units[component] == 0x22 || units[component] == 0x27 {
                while rule < rules.count, rules[rule].start < component { rule += 1 }
                guard let stop = quotedKeyEnd(at: component, yaml: false, rules: rules, next: rule) else { return nil }
                end = stop
            } else {
                while end < units.count, units[end] < 0x80, isWord(units[end]) || units[end] == 0x2D { end += 1 }
                guard end > component else { return nil }
                hasBareName = true
            }
            let separator = skippingSpaces(at: end)
            guard separator < units.count else { return nil }
            if units[separator] == 0x3D {
                // Keep a series of quoted strings without any bare component ambiguous.
                return component == start || hasBareName ? end : nil
            }
            guard units[separator] == 0x2E else { return nil }
            component = skippingSpaces(at: separator + 1)
        }
        return nil
    }

    /// SyntaxRules handles backslashes. YAML doubles single quotes, which leaves adjacent string spans.
    private func quotedKeyEnd(at start: Int, yaml: Bool, rules: [ColoredSpan], next: Int) -> Int? {
        let quote = units[start]
        if !yaml, start + 2 < units.count, units[start + 1] == quote, units[start + 2] == quote { return nil }
        var i = next
        var end = start
        repeat {
            guard i < rules.count else { return nil }
            let rule = rules[i]
            guard rule.start == end, rule.color == .string, rule.length >= 2, rule.length <= units.count - end else { return nil }
            end += rule.length
            guard units[end - 1] == quote else { return nil }
            i += 1
        } while yaml && quote == 0x27 && end < units.count && units[end] == quote
        guard !units[start..<end].contains(Self.newline) else { return nil }
        return end
    }

    /// Only spaces and tabs (and, with `allowingDash`, YAML's "- " of a list) stand before `start` on its line.
    private func startsLine(_ start: Int, allowingDash: Bool) -> Bool {
        var i = start - 1
        while i >= 0, units[i] == 0x20 || units[i] == 0x09 { i -= 1 }
        if allowingDash, i >= 0, i < start - 1, units[i] == 0x2D {
            i -= 1
            while i >= 0, units[i] == 0x20 || units[i] == 0x09 { i -= 1 }
        }
        return i < 0 || units[i] == Self.newline
    }

    private func skippingSpaces(at: Int) -> Int {
        var i = at
        while i < units.count, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
        return i
    }

    /// `unit` stands at `at`, or after spaces and tabs with `skippingSpaces`.
    private func isFollowed(by unit: UInt16, at: Int, skippingSpaces: Bool) -> Bool {
        let i = skippingSpaces ? self.skippingSpaces(at: at) : at
        return i < units.count && units[i] == unit
    }

    /// Starts with an ASCII capital and holds an ASCII small letter, or is one capital alone: `Rank` and `T`, not
    /// `ID` or `MAX`.
    private func isCapitalized(_ start: Int, _ end: Int) -> Bool {
        guard units[start] >= 0x41, units[start] <= 0x5A else { return false }
        return end - start == 1 || units[start..<end].contains { $0 >= 0x61 && $0 <= 0x7A }
    }

    /// Adds a span, joined to the one before when it goes on with the same kind.
    private mutating func add(_ start: Int, _ end: Int, _ kind: CodeKind) {
        if let last = spans.last, last.kind == kind, last.start + last.length == start {
            spans[spans.count - 1].length += end - start
        } else {
            spans.append(CodeSpan(start: start, length: end - start, kind: kind))
        }
    }

    /// As `SyntaxRules`: an ASCII letter or digit, "_", or any character outside ASCII.
    private func isWord(_ u: UInt16) -> Bool {
        (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u >= 0x80
    }

    private func isDigit(_ u: UInt16) -> Bool {
        u >= 0x30 && u <= 0x39
    }
}
