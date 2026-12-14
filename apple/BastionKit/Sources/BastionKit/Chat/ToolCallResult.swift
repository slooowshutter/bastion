import Foundation

/// A count is useful only when the tool reports it. Requested ranges, context lines
/// in a search and intermediate test suites don't describe the final result.
enum ToolCallResult {
    static func summary(_ item: BNItem, input: [String: Any]) -> String? {
        guard item.status == .completed, !item.redacted, !item.inputCut, !item.textCut, !item.outputCut,
              !item.output.isEmpty, item.output.utf8.count <= Limits.toolOutputEventMaxBytes,
              item.inputJson.utf8.count <= Limits.toolInputEventMaxBytes, input["cut"] == nil else { return nil }
        let result: String?
        switch (item.toolKind, item.name) {
        case (.read, "Read"):
            guard let path = input["file_path"] as? String, !path.isEmpty else { return nil }
            result = range(item.output)
        case (.search, "Grep"):
            guard let pattern = input["pattern"] as? String, !pattern.isEmpty else { return nil }
            result = search(item.output)
        case (.execute, "Bash"), (.execute, "shell"):
            guard let command = input["command"] as? String else { return nil }
            result = tests(item.output, command: command)
        default:
            return nil
        }
        guard let result, !ToolCallText.sensitive(item.inputJson), !ToolCallText.sensitive(item.output),
              !ToolCallText.sensitive(item.title) else { return nil }
        return result
    }

    private static func range(_ output: String) -> String? {
        var start: Int?
        var end = 0
        var rows = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if rows.last?.isEmpty == true { rows.removeLast() }
        for row in rows {
            guard let prefix = row.prefixMatch(of: /[ ]*([1-9][0-9]*)[→\t]/),
                  let n = Int(prefix.1), start == nil || n - 1 == end else { return nil }
            if start == nil { start = n }
            end = n
        }
        guard let start else { return nil }
        return start == end ? "line \(start)" : "lines \(start)–\(end)"
    }

    private static func search(_ output: String) -> String? {
        guard let head = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first else { return nil }
        if output == "No matches found" { return "0 hits" }
        guard let match = head.wholeMatch(of: /Found ([0-9]+) (match|matches|file|files)/),
              let count = Int(match.1) else { return nil }
        if match.2.hasPrefix("file") { return count == 1 ? "1 file" : "\(count) files" }
        return count == 1 ? "1 hit" : "\(count) hits"
    }

    private static func tests(_ output: String, command: String) -> String? {
        guard let run = command.wholeMatch(of: /(cargo|swift) test(?: [a-zA-Z0-9_:.=-]+)*/) else { return nil }
        let lines = output.split(whereSeparator: \.isNewline)
        guard let last = lines.last else { return nil }
        let count: Int?
        if run.1 == "cargo" {
            guard lines.dropLast().allSatisfy({ !$0.hasPrefix("test result:") }),
                  let summary = last.wholeMatch(of: /test result: ok\. ([0-9]+) passed; 0 failed; [0-9]+ ignored; [0-9]+ measured; [0-9]+ filtered out; finished in [0-9]+(?:\.[0-9]+)?s/)
            else { return nil }
            count = Int(summary.1)
        } else {
            guard lines.dropLast().allSatisfy({ !$0.contains("Test run with ") && !$0.hasPrefix("Test Suite ") }),
                  let summary = last.wholeMatch(of: /✔ Test run with ([0-9]+) tests? in [0-9]+ suites? passed after [0-9]+(?:\.[0-9]+)? seconds\./)
            else { return nil }
            count = Int(summary.1)
        }
        guard let count, count > 0 else { return nil }
        return "\(count) passed"
    }
}
