import Foundation
import BastionKit

/// Card A936. The names that a file declares, for ⌘-click: the web's
/// `definitionOf` for one file (shared/code.ts). Card A936b: one line at a
/// time, for real, and on any thread (`CodeView` reads it off the main one).
enum CodeDeclarations {
    /// A line that declares a name: the keyword of a declaration (Swift,
    /// TypeScript and JavaScript, Rust, Python, Go and the like), after
    /// attributes (`@x`, `@x(…)`) and the modifiers named here
    /// (`private(set)`, `pub(crate)`), then the name, in group 1. Bounded
    /// (security review of A936, the text is an agent's): the text in
    /// parentheses is at most 200 characters; the two repeated groups are a
    /// list of words that cannot be read in two ways, with no group that
    /// repeats inside another.
    ///
    /// Card A936b: it has no `^`, and is run `.anchored` at the start of
    /// each line, once. ICU ends a line at "\r", U+0085, U+2028 and U+2029
    /// as well as "\n", so a `^` with `.anchorsMatchLines` started the
    /// pattern again after each of them; and the class in parentheses, the
    /// only one that takes any character, leaves all five out, so no match
    /// goes past the end of a line however it is counted (`[ \t]`, never
    /// `\s`, elsewhere).
    private static let pattern: NSRegularExpression? = try? NSRegularExpression(
        pattern:
            #"[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)\n\r\x{85}\x{2028}\x{2029}]{0,200}\))?[ \t]+)*(?:(?:export|default|public|private|fileprivate|internal|open|static|final|async|override|mutating|nonmutating|nonisolated|indirect|lazy|weak|unowned|convenience|required|dynamic|class|pub|abstract|declare|unsafe|extern|readonly)(?:\([^)\n\r\x{85}\x{2028}\x{2029}]{0,200}\))?[ \t]+)*(?:func|function|class|struct|enum|protocol|extension|actor|interface|type|typealias|const|let|var|def|fn|trait|mod)[ \t]+([A-Za-z_$][A-Za-z0-9_$]*)"#)

    /// Every name that `text` declares, with the line (from 1; a line ends
    /// at "\n", as the editor counts them) of its first declaration. A line
    /// longer than `CodeLook.declarationLineMax` is no declaration and is
    /// not read, and a text above `Limits.fileReadMaxBytes` (more than the
    /// editor opens) is not read at all.
    static func definitions(in text: String) -> [String: Int] {
        guard let pattern, text.utf8.count <= Limits.fileReadMaxBytes else { return [:] }
        // One string that the pattern reads in UTF-16 with no conversion at each line.
        let ns = NSString(string: text)
        let source = ns as String
        var found: [String: Int] = [:]
        var number = 0
        var start = 0
        while start <= ns.length {
            number += 1
            let newline = ns.range(of: "\n", options: .literal, range: NSRange(location: start, length: ns.length - start))
            let end = newline.location == NSNotFound ? ns.length : newline.location
            let line = NSRange(location: start, length: end - start)
            if line.length > 0, line.length <= CodeLook.declarationLineMax,
                let match = pattern.firstMatch(in: source, options: .anchored, range: line), match.numberOfRanges > 1
            {
                let name = match.range(at: 1)
                if name.location != NSNotFound {
                    let word = ns.substring(with: name)
                    if found[word] == nil { found[word] = number }
                }
            }
            start = end + 1
        }
        return found
    }
}
