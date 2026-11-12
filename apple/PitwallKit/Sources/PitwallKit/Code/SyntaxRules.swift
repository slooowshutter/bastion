// Card A26a. The colors of code, from a small rule set for each language:
// comments, strings, numbers and keywords. No parser and no dependency
// (CONTRACTS-6.md 3.6 and decision 3). The code view of card A26b draws
// the spans in the colors of `Theme.Code`.

/// The languages that the editor colors (CONTRACTS-6.md section 14).
public enum CodeLanguage: String, CaseIterable, Equatable, Sendable {
    case swift, rust, typescript, javascript, python, go, json, yaml, toml, markdown, shell, sql, html, css

    /// The name for the foot of the peek and of the editor.
    public var name: String {
        switch self {
        case .swift: "Swift"
        case .rust: "Rust"
        case .typescript: "TypeScript"
        case .javascript: "JavaScript"
        case .python: "Python"
        case .go: "Go"
        case .json: "JSON"
        case .yaml: "YAML"
        case .toml: "TOML"
        case .markdown: "Markdown"
        case .shell: "Shell"
        case .sql: "SQL"
        case .html: "HTML"
        case .css: "CSS"
        }
    }

    /// The language of a file, from its path. Only the last part of the
    /// path counts (after the last "/"), and letters compare with no
    /// regard to case.
    ///
    /// 1. The whole name: `Dockerfile` is no language (`nil`);
    ///    `.bashrc`, `.zshrc`, `.bash_profile`, `.zprofile`, `.profile`
    ///    and `.envrc` are `.shell`; `Cargo.lock` is `.toml`;
    ///    `package-lock.json` is `.json` (by rule 2).
    /// 2. Else the text after the last "." of the name (a name with no "."
    ///    or that only starts with one has none: `nil`):
    ///
    /// | Extension | Language |
    /// |---|---|
    /// | `swift` | `.swift` |
    /// | `rs` | `.rust` |
    /// | `ts`, `tsx`, `mts`, `cts` | `.typescript` |
    /// | `js`, `jsx`, `mjs`, `cjs` | `.javascript` |
    /// | `py`, `pyi` | `.python` |
    /// | `go` | `.go` |
    /// | `json`, `jsonc`, `json5` | `.json` |
    /// | `yaml`, `yml` | `.yaml` |
    /// | `toml` | `.toml` |
    /// | `md`, `markdown`, `mdx` | `.markdown` |
    /// | `sh`, `bash`, `zsh`, `fish` | `.shell` |
    /// | `sql` | `.sql` |
    /// | `html`, `htm`, `xml`, `svg`, `plist` | `.html` |
    /// | `css`, `scss`, `less` | `.css` |
    ///
    /// Any other extension: `nil`. The file then shows in one color.
    public static func of(path: String) -> CodeLanguage? {
        notBuilt("A26a")
    }
}

/// What a span of code is. `Theme.Code` has one color for each.
public enum CodeColor: String, Equatable, Sendable {
    case comment, keyword, string, number
}

/// A run of code in one color. `start` and `length` count UTF-16 code
/// units, as `NSRange` and `NSTextView` do.
public struct ColoredSpan: Equatable, Sendable {
    public var start: Int
    public var length: Int
    public var color: CodeColor

    public init(start: Int, length: Int, color: CodeColor) {
        self.start = start
        self.length = length
        self.color = color
    }
}

/// The rules of one language. `SyntaxRules.grammar` has one for each.
public struct SyntaxGrammar: Equatable, Sendable {
    /// A comment from `open` to `close`. With `nests`, an `open` inside it
    /// needs its own `close` (Swift and Rust).
    public struct Block: Equatable, Sendable {
        public var open: String
        public var close: String
        public var nests: Bool

        public init(_ open: String, _ close: String, nests: Bool = false) {
            self.open = open
            self.close = close
            self.nests = nests
        }
    }

    /// A string that starts and ends with `quote`.
    public struct Quote: Equatable, Sendable {
        public var quote: String
        /// False: the string also ends just before the next line end.
        public var manyLines: Bool
        /// True: a backslash and the character after it are part of the
        /// string and never end it.
        public var escapes: Bool

        public init(_ quote: String, manyLines: Bool = false, escapes: Bool = true) {
            self.quote = quote
            self.manyLines = manyLines
            self.escapes = escapes
        }
    }

    /// Each starts a comment that ends just before the next line end.
    public var lineComments: [String] = []
    public var blockComments: [Block] = []
    /// Tried in this order: a longer quote stands before a shorter one
    /// that starts the same way.
    public var strings: [Quote] = []
    public var keywords: Set<String> = []
    /// SQL: `select` and `SELECT` are both keywords.
    public var keywordsIgnoreCase = false
    public var numbers = true
    /// Markdown: a line that starts with 1 to 6 "#" and then a space is a
    /// keyword, up to its line end.
    public var headings = false

    public init() {}
}

public enum SyntaxRules {
    /// The spans of `text` in the rules of `language`, in the order of the
    /// text. They never overlap and never have the length 0. A line end is
    /// "\n" (a "\r" before it is a character like any other). With `nil`
    /// as the language, and for an empty text: no span.
    ///
    /// **The scan.** One pass from the start. At each place that is not
    /// inside a span, the first of these rules that fits makes a span, and
    /// the scan goes on after it. With none, the scan moves one character on.
    ///
    /// 1. **A block comment**: the text here starts with the `open` of a
    ///    `Block` (in the order of `blockComments`). `.comment`, up to and
    ///    with its `close`. With `nests`, each `open` inside adds one level
    ///    and each `close` ends one: the comment ends with the `close` of
    ///    the first level. With no end: up to the end of the text.
    /// 2. **A line comment**: the text here starts with one of
    ///    `lineComments`. `.comment`, up to the next "\n" (not with it) or
    ///    the end of the text. A starter "#" counts only at the start of
    ///    the text or just after a space, a tab or a "\n" (so `$#` and
    ///    `a#b` are no comment).
    /// 3. **A string**: the text here starts with the `quote` of a `Quote`
    ///    (in the order of `strings`). `.string`, from the quote up to and
    ///    with the next same quote. With `escapes`, a backslash takes the
    ///    character after it with it: `"a\"b"` is one string. With
    ///    `manyLines` false, a string with no closing quote on its line
    ///    ends just before the "\n". With no end at all: up to the end of
    ///    the text.
    /// 4. **A heading** (only with `headings`): the place is the start of a
    ///    line, and the line starts with 1 to 6 "#" and then a space.
    ///    `.keyword`, up to the "\n" (not with it).
    /// 5. **A number** (only with `numbers`): an ASCII digit, when the
    ///    character before it is not a word character. `.number`: the
    ///    digit and every word character after it, and every "." that has
    ///    an ASCII digit right after it. So `0xFF`, `1_000`, `3.14`,
    ///    `1e9` and `10px` are one number each, `1.` is the number `1`,
    ///    and the `2` of `x2` is no number.
    /// 6. **A word**: a word character that is not a digit, and every word
    ///    character after it. When the word is in `keywords` (with
    ///    `keywordsIgnoreCase`: when its lower case form is), it is a
    ///    `.keyword` span. Else it is no span, and the scan goes on after
    ///    the whole word (so `format` holds no `for`).
    ///
    /// A word character is an ASCII letter, an ASCII digit, "_", or any
    /// character outside ASCII.
    ///
    /// The work is linear in the length of the text: the editor calls it
    /// for a file of `Limits.fileReadMaxBytes` after each change.
    public static func spans(_ text: String, language: CodeLanguage?) -> [ColoredSpan] {
        notBuilt("A26a")
    }

    /// The rules of a language. This table is the contract: card A26a does
    /// not change it.
    public static func grammar(_ language: CodeLanguage) -> SyntaxGrammar {
        var g = SyntaxGrammar()
        switch language {
        case .swift:
            g.lineComments = ["//"]
            g.blockComments = [.init("/*", "*/", nests: true)]
            g.strings = [.init("\"\"\"", manyLines: true), .init("\"")]
            g.keywords = words(
                """
                actor any Any as associatedtype async await break case catch class continue convenience default defer deinit do else enum
                extension fallthrough false fileprivate final for func guard if import in indirect init inout internal is lazy let mutating
                nil nonisolated open operator override private protocol public repeat required rethrows return self Self some static struct
                subscript super switch throw throws true try typealias unowned var weak where while
                """)
        case .rust:
            g.lineComments = ["//"]
            g.blockComments = [.init("/*", "*/", nests: true)]
            // No rule for 'a': it is a character or a lifetime.
            g.strings = [.init("\"", manyLines: true)]
            g.keywords = words(
                """
                as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref
                return self Self static struct super trait true type unsafe use where while
                """)
        case .javascript, .typescript:
            g.lineComments = ["//"]
            g.blockComments = [.init("/*", "*/")]
            g.strings = [.init("\""), .init("'"), .init("`", manyLines: true)]
            g.keywords = words(
                """
                async await break case catch class const continue debugger default delete do else export extends false finally for from
                function if import in instanceof let new null of return static super switch this throw true try typeof undefined var void
                while yield
                """)
            if language == .typescript {
                g.keywords.formUnion(
                    words(
                        "abstract any as boolean declare enum implements interface keyof namespace never number private protected public readonly string type unknown"
                    ))
            }
        case .python:
            g.lineComments = ["#"]
            g.strings = [.init("\"\"\"", manyLines: true), .init("'''", manyLines: true), .init("\""), .init("'")]
            g.keywords = words(
                """
                False None True and as assert async await break class continue def del elif else except finally for from global if import
                in is lambda nonlocal not or pass raise return try while with yield
                """)
        case .go:
            g.lineComments = ["//"]
            g.blockComments = [.init("/*", "*/")]
            g.strings = [.init("\""), .init("'"), .init("`", manyLines: true, escapes: false)]
            g.keywords = words(
                """
                break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package
                range return select struct switch true type var
                """)
        case .json:
            g.strings = [.init("\"")]
            g.keywords = ["true", "false", "null"]
        case .yaml:
            g.lineComments = ["#"]
            g.strings = [.init("\""), .init("'", escapes: false)]
            g.keywords = ["true", "false", "null", "yes", "no", "on", "off"]
        case .toml:
            g.lineComments = ["#"]
            g.strings = [
                .init("\"\"\"", manyLines: true), .init("'''", manyLines: true, escapes: false), .init("\""), .init("'", escapes: false),
            ]
            g.keywords = ["true", "false"]
        case .markdown:
            g.blockComments = [.init("<!--", "-->")]
            g.strings = [.init("```", manyLines: true, escapes: false), .init("`", escapes: false)]
            g.numbers = false
            g.headings = true
        case .shell:
            g.lineComments = ["#"]
            g.strings = [.init("\"", manyLines: true), .init("'", manyLines: true, escapes: false)]
            g.keywords = words(
                "case do done elif else esac exit export fi for function if in local readonly return then until while")
        case .sql:
            g.lineComments = ["--"]
            g.blockComments = [.init("/*", "*/")]
            g.strings = [.init("'", manyLines: true, escapes: false), .init("\"", escapes: false)]
            g.keywordsIgnoreCase = true
            g.keywords = words(
                """
                all alter and as begin between by case commit create default delete distinct drop else end exists foreign from full group
                having in index inner insert into is join key left like limit not null offset on or order outer primary references right
                rollback select set table then union unique update values view when where
                """)
        case .html:
            g.blockComments = [.init("<!--", "-->")]
            g.strings = [.init("\"", manyLines: true, escapes: false), .init("'", manyLines: true, escapes: false)]
            g.numbers = false
        case .css:
            g.blockComments = [.init("/*", "*/")]
            g.strings = [.init("\""), .init("'")]
        }
        return g
    }

    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }
}
