import BastionKit
import Foundation

/// PostgreSQL's text format gives one result row per plan line. JSON format
/// would put the entire tree in a single cell, subject to the cell cut.
struct DataExplainPlan: Identifiable {
    let id = UUID()
    private(set) var steps: [Step] = []
    private(set) var planning: String?
    private(set) var planningBuffers: String?
    private(set) var execution: String?
    private(set) var slowest: Int?
    private(set) var longest: Double?
    private(set) var fallback: String?

    struct Step {
        let title: String
        let level: Int
        let estimate: UInt64
        let actual: String?
        let loops: UInt64?
        let elapsed: String?
        let inclusive: Double?
        var parent: Int?
        var firstChild: Int?
        var lastChild: Int?
        var details: [String] = []

        var scan: String? {
            if title.hasPrefix("Seq Scan on ") || title.hasPrefix("Parallel Seq Scan on ") { return "Scans the table sequentially" }
            if title.hasPrefix("Index Only Scan ") || title.hasPrefix("Parallel Index Only Scan ") { return "Uses an index-only scan" }
            if title.hasPrefix("Bitmap Index Scan on ") { return "Finds matching rows through an index bitmap" }
            if title.hasPrefix("Index Scan ") || title.hasPrefix("Parallel Index Scan ") { return "Uses an index scan" }
            return nil
        }

        var facts: String {
            guard let actual, let loops, let elapsed else { return "Never executed · Estimated \(estimate) rows" }
            let unit = loops == 1 ? "" : " per loop"
            return "\(elapsed) ms\(unit) · \(actual) rows\(unit) · Estimated \(estimate) · \(loops) \(loops == 1 ? "loop" : "loops")"
        }
    }

    init(_ result: BNDataResult) {
        if result.more || result.rows.contains(where: { $0.cells.contains(where: \.cut) }) {
            fallback = "The host cut this plan. Showing the available rows."
            return
        }
        guard !result.hasError, result.columns.count == 1, result.columns.first?.name == "QUERY PLAN",
              result.rows.count <= Limits.dataQueryRowsMax, read(result.rows) else {
            steps = []
            planning = nil
            planningBuffers = nil
            execution = nil
            fallback = "Plan details unavailable. Showing the original result."
            return
        }
        let measured = steps.indices.compactMap { i in steps[i].inclusive.map { (i, $0) } }
        if let largest = measured.map(\.1).max(), largest > 0 {
            longest = largest
            let peaks = measured.filter { $0.1 == largest }
            if peaks.count == 1 { slowest = peaks.first?.0 }
        }
    }

    /// PostgreSQL omits unused counters. Only advance through the known fields
    /// so duplicates and out-of-order sections keep the original text view.
    private static func bufferCounts(_ line: String) -> String? {
        let prefix = "Buffers: "
        guard line.hasPrefix(prefix) else { return nil }
        let counts = String(line.dropFirst(prefix.count))
        var groups: ArraySlice<Substring> = ["shared", "local", "temp"]
        for group in counts.components(separatedBy: ", ") {
            let fields = group.split(separator: " ", omittingEmptySubsequences: false)
            guard fields.count > 1, let name = fields.first, let index = groups.firstIndex(of: name) else { return nil }
            groups = groups[(index + 1)...]
            var keys: ArraySlice<Substring> = name == "temp" ? ["read", "written"] : ["hit", "read", "dirtied", "written"]
            for field in fields.dropFirst() {
                let pair = field.split(separator: "=", omittingEmptySubsequences: false)
                guard pair.count == 2, let key = keys.firstIndex(of: pair[0]),
                      let value = UInt64(pair[1]), String(value) == pair[1] else { return nil }
                keys = keys[(key + 1)...]
            }
        }
        return counts
    }

    private mutating func read(_ rows: [BNDataRow]) -> Bool {
        var levels: [(indent: Int, index: Int)] = []
        var awaitingBuffers = false
        for row in rows {
            guard row.cells.count == 1, let cell = row.cells.first, !cell.isNull, !cell.text.isEmpty,
                  cell.text.utf8.count <= Limits.dataCellMaxBytes, execution == nil else { return false }
            let indent = cell.text.prefix(while: { $0 == " " }).count
            let line = String(cell.text.dropFirst(indent))
            if awaitingBuffers {
                guard indent > 0, let counts = Self.bufferCounts(line) else { return false }
                planningBuffers = counts
                awaitingBuffers = false
                continue
            }
            if let time = line.wholeMatch(of: /(Planning|Execution) Time: ([0-9]+(?:\.[0-9]+)?) ms/) {
                guard !steps.isEmpty, indent == 0, Double(time.2)?.isFinite == true else { return false }
                if time.1 == "Planning" {
                    guard planning == nil else { return false }
                    planning = String(time.2)
                } else {
                    guard planningBuffers == nil || planning != nil else { return false }
                    execution = String(time.2)
                }
                continue
            }
            guard planning == nil, planningBuffers == nil else { return false }
            if line.hasPrefix("Planning:") {
                guard !steps.isEmpty, indent == 0, line == "Planning:" else { return false }
                awaitingBuffers = true
                continue
            }
            if let boundary = line.range(of: "  (cost=", options: .backwards) {
                guard (steps.isEmpty ? indent == 0 && !line.hasPrefix("->") : indent > 0 && line.hasPrefix("->")),
                      let metric = line[boundary.upperBound...].wholeMatch(of: /[0-9]+\.[0-9]+\.\.[0-9]+\.[0-9]+ rows=([0-9]+) width=[0-9]+\) (.+)/),
                      let estimate = UInt64(metric.1) else { return false }
                let title = line.dropFirst(steps.isEmpty ? 0 : 2).prefix(upTo: boundary.lowerBound).trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { return false }
                while let last = levels.last, last.indent >= indent { levels.removeLast() }
                let level = levels.count
                let index = steps.count
                if metric.2 == "(never executed)" {
                    steps.append(Step(title: title, level: level, estimate: estimate, actual: nil, loops: nil, elapsed: nil, inclusive: nil))
                } else {
                    guard let info = metric.2.wholeMatch(of: /\(actual time=([0-9]+\.[0-9]+)\.\.([0-9]+\.[0-9]+) rows=([0-9]+(?:\.[0-9]+)?) loops=([0-9]+)\)/),
                          let start = Double(info.1), let end = Double(info.2), start <= end,
                          Double(info.3)?.isFinite == true, let loops = UInt64(info.4), loops > 0,
                          (end * Double(loops)).isFinite else { return false }
                    steps.append(Step(title: title, level: level, estimate: estimate, actual: String(info.3), loops: loops,
                                      elapsed: String(info.2), inclusive: end * Double(loops)))
                }
                if let parent = levels.last?.index {
                    steps[index].parent = parent
                    if steps[parent].firstChild == nil { steps[parent].firstChild = index }
                    steps[parent].lastChild = index
                }
                levels.append((indent, index))
            } else {
                guard !steps.isEmpty, indent > 0, !line.hasPrefix("->"), !line.contains("(cost="), !line.isEmpty else { return false }
                steps[steps.count - 1].details.append(line)
            }
        }
        return !steps.isEmpty && execution != nil
    }
}
