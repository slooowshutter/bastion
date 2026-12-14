import CoreFoundation
import Foundation

/// A verified change to this step alone. Neither paths nor line text leave the calculation.
public struct EditCount: Equatable, Sendable {
    public let added: UInt64
    public let removed: UInt64

    public var addedText: String { DiffCount.addedText(added) }
    public var removedText: String { "−" + DiffCount.compact(removed) }
    public var accessibilityLabel: String {
        "Changes in this edit, \(added) \(added == 1 ? "line" : "lines") added, \(removed) \(removed == 1 ? "line" : "lines") removed"
    }

    init?(tool: String, input: [String: Any]) {
        switch tool {
        case "Edit":
            guard input.keys.allSatisfy(["file_path", "old_string", "new_string", "replace_all"].contains),
                  let path = input["file_path"] as? String, Self.validPath(path),
                  let old = input["old_string"] as? String, let new = input["new_string"] as? String,
                  !old.utf8.elementsEqual(new.utf8) else { return nil }
            if let value = input["replace_all"] {
                guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), !flag.boolValue else { return nil }
            }
            guard let counts = Self.replacement(old, new) else { return nil }
            added = UInt64(counts.added)
            removed = UInt64(counts.removed)
        case "apply_patch":
            guard input.count == 1, let changes = input["changes"] as? [[String: Any]], !changes.isEmpty else { return nil }
            var paths: Set<String> = []
            var additions = 0, deletions = 0
            for change in changes {
                guard change.keys.allSatisfy(["path", "kind", "move_path", "diff"].contains),
                      let path = change["path"] as? String, Self.validPath(path), paths.insert(path).inserted,
                      let kind = change["kind"] as? String, ["add", "delete", "update"].contains(kind),
                      let diff = change["diff"] as? String, let counts = Self.patch(diff, kind: kind) else { return nil }
                if let move = change["move_path"] {
                    guard kind == "update", let target = move as? String, Self.validPath(target), paths.insert(target).inserted else { return nil }
                }
                additions += counts.added
                deletions += counts.removed
            }
            added = UInt64(additions)
            removed = UInt64(deletions)
        default:
            return nil
        }
    }

    private static func validPath(_ path: String) -> Bool {
        !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !path.utf8.contains(0)
    }

    // Preserve the line ending and compare the bytes. A CRLF is one ending, and
    // changing a final newline or the normalization of a character is still an edit.
    private static func lines(_ text: String) -> ArraySlice<ArraySlice<UInt8>> {
        let bytes = Array(text.utf8)
        var start = bytes.startIndex
        var result: [ArraySlice<UInt8>] = []
        for i in bytes.indices where bytes[i] == 10 {
            result.append(bytes[start...i])
            start = i + 1
        }
        if start < bytes.endIndex { result.append(bytes[start...]) }
        return result[...]
    }

    private static func replacement(_ old: String, _ new: String) -> (added: Int, removed: Int)? {
        var before = lines(old), after = lines(new)
        while !before.isEmpty && before.first == after.first { before.removeFirst(); after.removeFirst() }
        while !before.isEmpty && before.last == after.last { before.removeLast(); after.removeLast() }

        // Count common lines in order with Hunt–Szymanski. Repeated lines can
        // generate quadratic matches, so stop at the input event's work budget.
        var positions: [ArraySlice<UInt8>: [Int]] = [:]
        for i in before.indices { positions[before[i], default: []].append(i) }
        var remaining = Limits.toolInputEventMaxBytes
        var ends: [Int] = []
        for line in after {
            guard let matches = positions[line] else { continue }
            remaining -= matches.count
            guard remaining >= 0 else { return nil }
            for index in matches.reversed() {
                var low = 0, high = ends.count
                while low < high {
                    let mid = (low + high) / 2
                    if ends[mid] < index { low = mid + 1 } else { high = mid }
                }
                if low == ends.count { ends.append(index) } else { ends[low] = index }
            }
        }
        return (after.count - ends.count, before.count - ends.count)
    }

    private static func patch(_ text: String, kind: String) -> (added: Int, removed: Int)? {
        var raw = lines(text).map { line in
            guard line.last == 10 else { return line }
            let body = line.dropLast()
            return body.last == 13 ? body.dropLast() : body
        }[...]
        // UnifiedDiff accepts partial hunks for display. Check decimal ranges
        // before it advances line numbers, then require every record to match.
        for line in raw where line.starts(with: "@@ -".utf8) {
            for number in line.split(whereSeparator: { !(48...57).contains($0) }) {
                guard let n = Int(String(decoding: number, as: UTF8.self)), n <= Int.max - raw.count else { return nil }
            }
        }
        if let source = raw.first, source.starts(with: "--- ".utf8) {
            raw.removeFirst()
            guard let target = raw.first, target.starts(with: "+++ ".utf8), source.count > 4, target.count > 4 else { return nil }
            raw.removeFirst()
        }
        let hunks = UnifiedDiff.parse(text)
        var added = 0, removed = 0, oldEnd = 0, newEnd = 0
        for (i, hunk) in hunks.enumerated() {
            let old = hunk.oldStart - (hunk.oldCount > 0 ? 1 : 0)
            let new = hunk.newStart - (hunk.newCount > 0 ? 1 : 0)
            guard raw.popFirst()?.elementsEqual(hunk.header.utf8) == true,
                  old >= oldEnd, new >= newEnd, old - oldEnd == new - newEnd,
                  kind != "add" || (old == 0 && hunk.oldCount == 0),
                  kind != "delete" || (new == 0 && hunk.newCount == 0) else { return nil }
            var context = 0, plus = 0, minus = 0
            var previous: DiffLine.Kind?
            for line in hunk.lines {
                guard let record = raw.popFirst(), !record.isEmpty else { return nil }
                switch line.kind {
                case .added: plus += 1
                case .removed: minus += 1
                case .context: context += 1
                case .note:
                    guard record.elementsEqual(#"\ No newline at end of file"#.utf8),
                          i == hunks.count - 1, let previous, previous != .note,
                          previous == .added || context + minus == hunk.oldCount,
                          previous == .removed || context + plus == hunk.newCount else { return nil }
                }
                previous = line.kind
            }
            guard context + minus == hunk.oldCount, context + plus == hunk.newCount, plus + minus > 0 else { return nil }
            oldEnd = old + hunk.oldCount
            newEnd = new + hunk.newCount
            added += plus
            removed += minus
        }
        guard raw.isEmpty, added + removed > 0 else { return nil }
        return (added, removed)
    }
}
