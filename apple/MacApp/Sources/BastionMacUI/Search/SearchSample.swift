import Foundation
import BastionKit

/// Card A923. The search of the fixture mode: the sample files searched in
/// the app as the engine searches the files of a workspace (CONTRACTS-9.md
/// 1.1), so the sample window answers with no host. Its texts are a few
/// kilobytes: `SEARCH_RESULT_BYTES` is never near.
enum SearchSample {
    /// `search_results` for `query` in `files` (text by path).
    static func results(_ files: [String: String], query: String) -> BNSearchResults {
        var results = BNSearchResults()
        results.complete = true
        let needle = Array(query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars)
        guard needle.count >= Limits.searchQueryMinChars else { return results }
        var given = 0
        // In the byte order of the paths (1.1.3).
        for path in files.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            guard let text = files[path] else { continue }
            var file = BNSearchFile()
            file.path = path
            var found = false
            var lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            for (index, whole) in lines.enumerated() {
                let line = whole.hasSuffix("\r") ? String(whole.dropLast()) : whole
                let ranges = matches(of: needle, in: line)
                guard !ranges.isEmpty else { continue }
                found = true
                results.matchCount += UInt32(ranges.count)
                results.lineCount += 1
                guard given < Limits.searchLinesMax else { continue }
                given += 1
                file.lines.append(searchLine(index + 1, line, ranges))
            }
            if found { results.fileCount += 1 }
            if !file.lines.isEmpty { results.files.append(file) }
        }
        return results
    }

    /// One line of a result: its text cut at `SEARCH_LINE_MAX_BYTES` at a
    /// character boundary, and the matches that end inside what is kept.
    private static func searchLine(_ number: Int, _ text: String, _ ranges: [(Int, Int)]) -> BNSearchLine {
        var line = BNSearchLine()
        line.line = UInt32(number)
        var kept = text
        if text.utf8.count > Limits.searchLineMaxBytes {
            var end = text.utf8.index(text.utf8.startIndex, offsetBy: Limits.searchLineMaxBytes)
            while end.samePosition(in: text.unicodeScalars) == nil { end = text.utf8.index(before: end) }
            kept = String(text[..<end])
            line.cut = true
        }
        line.text = kept
        let length = kept.utf8.count
        line.ranges = ranges.filter { $0.1 <= length }.map { start, end in
            var range = BNSearchRange()
            range.start = UInt32(start)
            range.end = UInt32(end)
            return range
        }
        return line
    }

    /// The matches of `needle` in the first `SEARCH_LINE_SCAN_MAX_BYTES` of
    /// `line`, in bytes, in order, not overlapping (1.1.3, 1.1.6).
    static func matches(of needle: [Unicode.Scalar], in line: String) -> [(Int, Int)] {
        var scalars: [Unicode.Scalar] = []
        var starts: [Int] = []
        var byte = 0
        for scalar in line.unicodeScalars {
            guard byte < Limits.searchLineScanMaxBytes else { break }
            scalars.append(scalar)
            starts.append(byte)
            byte += String(scalar).utf8.count
        }
        starts.append(byte)
        var ranges: [(Int, Int)] = []
        var at = 0
        while at + needle.count <= scalars.count {
            if needle.indices.allSatisfy({ same(scalars[at + $0], needle[$0]) }) {
                ranges.append((starts[at], starts[at + needle.count]))
                at += needle.count
            } else {
                at += 1
            }
        }
        return ranges
    }

    /// 1.1.5: equal, or equal once each is lowered to exactly one character.
    private static func same(_ a: Unicode.Scalar, _ b: Unicode.Scalar) -> Bool {
        if a == b { return true }
        guard let lowA = lowered(a), let lowB = lowered(b) else { return false }
        return lowA == lowB
    }

    private static func lowered(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        let lower = scalar.properties.lowercaseMapping.unicodeScalars
        return lower.count == 1 ? lower.first : nil
    }
}
