import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A936b: the editor's search for declarations reads one line at
// a time for real, whatever ends a line for ICU, and off the main thread.

/// A file of the size the editor opens, made of lines that ICU cuts with `end`: `@a(` and 48 more after
/// `end`, then `x) `. The pattern of A936 started again after each `end` and its parentheses ran past it.
private func a936bCrafted(_ end: String) -> String {
    let line = "@a(" + String(repeating: end + "@a(", count: 48) + "x) "
    return Array(repeating: line, count: (Limits.fileReadMaxBytes - 4_096) / (line.utf8.count + 1)).joined(separator: "\n")
}

/// The line ends that ICU knows besides "\n", by name.
private let a936bEnds = [("CR", "\r"), ("U+0085", "\u{85}"), ("U+2028", "\u{2028}"), ("U+2029", "\u{2029}")]

/// The time that a ⌘-click's question on the first name takes just after the text is set: the search itself.
/// Card A936c: the main thread's own time (its CPU time), not the clock's, which also counts the turns of
/// the other tests while the whole suite shares the main thread.
@MainActor
private func a936bDefinitionTime(_ text: String) -> Duration {
    let code = CodeView()
    code.text = text
    // The first letter: a question on anything else is answered before the search.
    let first = (text as NSString).rangeOfCharacter(from: .letters).location
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    _ = code.definitionLine(ofNameAt: first)
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}

@MainActor @Test func a936b_aCraftedFileWithAnyLineEndOfICUIsReadAtOnce() throws {
    for (name, end) in a936bEnds {
        let text = a936bCrafted(end)
        #expect(text.utf8.count <= Limits.fileReadMaxBytes)
        let time = a936bDefinitionTime(text)
        print("a936b: the crafted file with \(name), \(text.utf8.count) bytes: \(time)")
        #expect(time < .milliseconds(250), "\(name): \(time)")
    }
}

/// The search of card A936 as it was, to compare with: the same words, `^` with `.anchorsMatchLines`, and
/// each run of lines that are short enough read in one go, in a text no larger than the editor opens.
private func a936bBefore(_ text: String) throws -> [String: Int] {
    guard text.utf8.count <= Limits.fileReadMaxBytes else { return [:] }
    let pattern = try NSRegularExpression(
        pattern:
            #"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)\n]{0,200}\))?[ \t]+)*(?:(?:export|default|public|private|fileprivate|internal|open|static|final|async|override|mutating|nonmutating|nonisolated|indirect|lazy|weak|unowned|convenience|required|dynamic|class|pub|abstract|declare|unsafe|extern|readonly)(?:\([^)\n]{0,200}\))?[ \t]+)*(?:func|function|class|struct|enum|protocol|extension|actor|interface|type|typealias|const|let|var|def|fn|trait|mod)[ \t]+([A-Za-z_$][A-Za-z0-9_$]*)"#,
        options: [.anchorsMatchLines])
    let ns = text as NSString
    var starts = [0]
    for (index, unit) in text.utf16.enumerated() where unit == 0x0A { starts.append(index + 1) }
    func line(_ offset: Int) -> Int { starts.lastIndex { $0 <= offset }.map { $0 + 1 } ?? 1 }
    var found: [String: Int] = [:]
    func read(_ range: NSRange) {
        guard range.length > 0 else { return }
        pattern.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return }
            let word = ns.substring(with: match.range(at: 1))
            if found[word] == nil { found[word] = line(match.range(at: 1).location) }
        }
    }
    var runStart: Int?
    var runEnd = 0
    for number in 1...starts.count {
        let start = starts[number - 1]
        let end = number < starts.count ? starts[number] - 1 : ns.length
        if end - start > CodeLook.declarationLineMax {
            if let begun = runStart { read(NSRange(location: begun, length: runEnd - begun)) }
            runStart = nil
        } else {
            if runStart == nil { runStart = start }
            runEnd = end
        }
    }
    if let begun = runStart { read(NSRange(location: begun, length: runEnd - begun)) }
    return found
}

/// Real code: the fixture's sample files (`sample`), and the code of this repository (Swift, Rust, TypeScript).
private func a936bRealFiles(_ sample: [String: String]) -> [(path: String, text: String)] {
    var files = sample.map { (path: $0.key, text: $0.value) }
    let folders = ["apple/MacApp/Sources", "apple/PitwallKit/Sources", "engine", "testing-ui/app"]
    let kinds: Set<String> = ["swift", "rs", "ts", "tsx"]
    for folder in folders {
        let root = repoRoot.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
        for case let url as URL in walker {
            if url.lastPathComponent == "target" || url.lastPathComponent == "node_modules" || url.lastPathComponent == ".build" {
                walker.skipDescendants()
                continue
            }
            guard kinds.contains(url.pathExtension), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append((url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""), text))
        }
    }
    return files.sorted { $0.path < $1.path }
}

// Off the main actor: the comparison takes seconds, and the other tests of the run need the main actor.
@Test func a936b_realCodeHasTheSameDeclarationsAsBefore() async throws {
    let sample = await MainActor.run {
        let sample = Fixture.reviewSample()
        return sample.files.merging(sample.searchFiles) { first, _ in first }
    }
    let files = a936bRealFiles(sample)
    #expect(files.count > 300)
    var count = 0
    var time = Duration.zero
    var timeBefore = Duration.zero
    let clock = ContinuousClock()
    for file in files {
        let started = clock.now
        let before = try a936bBefore(file.text)
        timeBefore += clock.now - started
        let start = clock.now
        let now = CodeDeclarations.definitions(in: file.text)
        time += clock.now - start
        #expect(now == before, "\(file.path): \(now.count) names now, \(before.count) before")
        count += now.count
    }
    print("a936b: \(files.count) files of real code, \(count) names, read in \(time) (A936's search: \(timeBefore))")
    #expect(count > 2_000)
}

@MainActor @Test func a936b_aNameOfTheFixturesFileOpensItsDeclarationsLine() throws {
    // A file of the fixture, through the editor: a name used on a later line opens its declaration's line.
    let text = try #require(Fixture.reviewSample().files[Fixture.reviewFile])
    let code = CodeView()
    code.text = text
    let found = CodeDeclarations.definitions(in: text)
    let ns = text as NSString
    let lines = text.components(separatedBy: "\n")
    for (name, line) in found {
        // The first use of the name after its declaration's line, if any.
        guard let later = lines.indices.first(where: { $0 >= line && lines[$0].contains(name) }) else { continue }
        let offset = lines[..<later].reduce(0) { $0 + ($1 as NSString).length + 1 } + (lines[later] as NSString).range(of: name).location
        guard offset < ns.length else { continue }
        #expect(code.definitionLine(ofNameAt: offset) == line, "\(name)")
    }
}

@MainActor @Test func a936b_aMatchNeverGoesPastAnEndOfLineAndALineIsReadFromItsStart() {
    for (name, end) in a936bEnds {
        // Parentheses that would close only past the end: no declaration.
        #expect(CodeDeclarations.definitions(in: "@a(\(end)) func crossing() {}").isEmpty, "\(name)")
        // A declaration starts at the start of an editor's line ("\n"), not after another end.
        #expect(CodeDeclarations.definitions(in: "x = 1\(end)func after() {}").isEmpty, "\(name)")
        // A declaration before it is found, on its line.
        #expect(CodeDeclarations.definitions(in: "a\nfunc before()\(end)x") == ["before": 2], "\(name)")
    }
    // CRLF: each line holds its "\r" at its end, which ends nothing that a declaration needs.
    #expect(CodeDeclarations.definitions(in: "struct One {}\r\n@objc(two) private(set) var two = 2\r\nlet three = 3") == ["One": 1, "two": 2, "three": 3])
    // The line cap and the size cap of A936.
    #expect(CodeDeclarations.definitions(in: "func " + String(repeating: "z", count: CodeLook.declarationLineMax)).isEmpty)
    #expect(CodeDeclarations.definitions(in: "let a = 1\n" + String(repeating: "x", count: Limits.fileReadMaxBytes)).isEmpty)
    #expect(CodeDeclarations.definitions(in: "").isEmpty && CodeDeclarations.definitions(in: "\n\nfn last()\n") == ["last": 3])
}

@MainActor @Test func a936b_theNamesAreReadOffTheMainThreadBeforeTheFirstQuestion() async throws {
    let text = try #require(Fixture.reviewSample().files[Fixture.reviewFile])
    let big = Array(repeating: text, count: (Limits.fileReadMaxBytes - 4_096) / (text.utf8.count + 1)).joined(separator: "\n")
    let code = CodeView()
    code.text = big
    #expect(!code.hasReadDefinitions, "not read on the main thread as the text is set")
    // A moment later, with no question asked, they are read. Card A936c: waited by seconds and looks
    // (`waitUntil`), as the whole suite shares the main actor and the reading waits for it at its end.
    try await waitUntil("the names read off the main thread", seconds: 60, every: .milliseconds(10)) { code.hasReadDefinitions }
    #expect(code.hasReadDefinitions)
    // The first question then reads nothing. Card A936c: proven by the count of readings, not by a clock,
    // which measured the load of the suite.
    // A use of the name on another line than its declaration.
    let name = (big as NSString).range(of: "= competitionRank(").location + 2
    let readings = code.definitionsReadCount
    let clock = ContinuousClock()
    let start = clock.now
    let line = code.definitionLine(ofNameAt: name)
    print("a936b: the first question after the reading: \(clock.now - start)")
    #expect(code.definitionsReadCount == readings, "the first question read the names again")
    #expect(line == CodeDeclarations.definitions(in: big)["competitionRank"])
    // An edit forgets them, and they are read again a moment later; a reading of an old text is dropped.
    code.text = big + "\nfunc added() {}"
    #expect(!code.hasReadDefinitions)
    code.text = big + "\nfunc addedAgain() {}"
    try await waitUntil("the names of the edited text read", seconds: 60, every: .milliseconds(10)) { code.hasReadDefinitions }
    let again = (code.text as NSString).range(of: "addedAgain").location
    #expect(code.definitionLine(ofNameAt: again) == nil, "the declaration's own line is no link")
    #expect(CodeDeclarations.definitions(in: code.text)["addedAgain"] != nil)
}
