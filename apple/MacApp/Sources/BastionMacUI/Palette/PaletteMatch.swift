import Foundation

// Card A922. The search of the command bar, letter for letter the web's
// (testing-ui/app/variants/v11-palette.tsx): `boundary`, `matchWord` and
// `fuzzy` (285 to 317), `symbolsOf` (366) and the `parseInt` of ":". A text
// is read one character at a time, so a hit is the index of a character of
// the text, as `Marked` reads it.

enum PaletteMatch {
    /// How well a query fits a text, and the characters of the text it hit.
    struct Match: Equatable {
        var score: Double
        var hits: [Int]
    }

    /// The characters of `text` in lower case, one entry for each.
    static func letters(_ text: String) -> [String] {
        text.map { $0.lowercased() }
    }

    /// A word starts at `index`: the first letter, or one after a space, `/`, `.`, `_`, `:` or `-`.
    static func boundary(_ hay: [String], _ index: Int) -> Bool {
        guard index > 0 else { return true }
        let before = hay[index - 1]
        return ["/", ".", "_", ":", "-"].contains(before) || (!before.isEmpty && before.allSatisfy(\.isWhitespace))
    }

    /// One word of the query: a plain substring, or its letters in runs where each new run starts a word
    /// ("scft" finds "score-fight.test").
    static func matchWord(_ word: [String], _ hay: [String]) -> Match? {
        if let at = firstIndex(of: word, in: hay) {
            return Match(score: 100 + (boundary(hay, at) ? 30 : 0) - Double(at) * 0.2, hits: word.indices.map { at + $0 })
        }
        var hits: [Int] = []
        var from = 0
        for letter in word {
            let next: Int?
            if !hits.isEmpty, from < hay.count, hay[from] == letter {
                next = from
            } else {
                next = hay.indices.first { $0 >= from && hay[$0] == letter && boundary(hay, $0) }
            }
            guard let next else { return nil }
            hits.append(next)
            from = next + 1
        }
        guard let first = hits.first else { return nil }
        return Match(score: 40 + Double(hits.count) - Double(first) * 0.2, hits: hits)
    }

    /// VS Code's kind of match: every word of the query is found, in its letters or at the starts of words.
    static func fuzzy(_ query: String, _ text: String) -> Match? {
        fuzzy(query.split(whereSeparator: \.isWhitespace).map { letters(String($0)) }, letters(text))
    }

    /// `fuzzy` on a query and a text already read into letters: the files of a workspace are read once.
    static func fuzzy(_ words: [[String]], _ hay: [String]) -> Match? {
        let words = words.filter { !$0.isEmpty }
        guard !words.isEmpty else { return Match(score: 0, hits: []) }
        var score = -Double(hay.count) * 0.01
        var hits: [Int] = []
        for word in words {
            guard let found = matchWord(word, hay) else { return nil }
            score += found.score
            hits += found.hits
        }
        return Match(score: score, hits: hits)
    }

    /// Where `word` first stands whole in `hay`, as `String.indexOf`.
    private static func firstIndex(of word: [String], in hay: [String]) -> Int? {
        guard !word.isEmpty, word.count <= hay.count else { return nil }
        return (0...(hay.count - word.count)).first { start in
            word.indices.allSatisfy { hay[start + $0] == word[$0] }
        }
    }

    // MARK: The symbols of a file ("@")

    /// A name that a file declares: its kind ("function", "heading", "table"…) and its line, from 1.
    struct Symbol: Equatable {
        var name: String
        var kind: String
        var line: Int
    }

    // The web's three patterns. JavaScript's `\w` is ASCII: it is written out.
    private static let declaration = try? NSRegularExpression(
        pattern:
            #"^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?(?:public\s+|private\s+)?(function|class|interface|type|enum|const|struct|func|protocol|extension|let)\s+([A-Za-z_$][A-Za-z0-9_$]*)"#
    )
    private static let heading = try? NSRegularExpression(pattern: #"^#{1,3}\s+(.+)"#)
    private static let table = try? NSRegularExpression(
        pattern: #"^\s*create\s+(table|function|index|policy)\s+(?:if not exists\s+)?"?([A-Za-z0-9_.]+)"?"#, options: [.caseInsensitive])

    /// The code declarations, the Markdown headings (of a `.md` file) and the SQL `create` of `text`, in line order.
    static func symbols(path: String, text: String) -> [Symbol] {
        var found: [Symbol] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if let parts = groups(declaration, line) {
                found.append(Symbol(name: parts[1], kind: parts[0], line: index + 1))
            } else if path.hasSuffix(".md"), let parts = groups(heading, line) {
                found.append(Symbol(name: parts[0], kind: "heading", line: index + 1))
            } else if let parts = groups(table, line) {
                found.append(Symbol(name: parts[1], kind: parts[0].lowercased(), line: index + 1))
            }
        }
        return found
    }

    /// The groups of the first match of `pattern` in `line`, nil with none.
    private static func groups(_ pattern: NSRegularExpression?, _ line: String) -> [String]? {
        let range = NSRange(line.startIndex..., in: line)
        guard let pattern, let match = pattern.firstMatch(in: line, range: range) else { return nil }
        return (1..<match.numberOfRanges).map { at in
            Range(match.range(at: at), in: line).map { String(line[$0]) } ?? ""
        }
    }

    // MARK: A line number (":")

    /// JavaScript's `parseInt(text, 10)`: spaces, a sign, then digits, and anything after them is left. Nil when
    /// no digit comes. A number too large for an `Int` is the largest one.
    static func leadingInteger(_ text: String) -> Int? {
        var rest = Substring(text).drop(while: \.isWhitespace)
        var sign = 1
        if rest.first == "-" || rest.first == "+" {
            if rest.first == "-" { sign = -1 }
            rest = rest.dropFirst()
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return sign * (Int(digits) ?? Int.max)
    }
}
