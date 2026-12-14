import BastionKit
import Foundation

extension DataExplainPlan.Step {
    // EXPLAIN reports row counts per execution. Multiplying by loops here
    // would compare the entire run against the estimate for just one pass.
    var estimateWarning: String? {
        guard let actual, let rows = Decimal(string: actual, locale: Locale(identifier: "en_US_POSIX")),
              !rows.isNaN else { return nil }
        let expected = Decimal(estimate)
        let factor = Decimal(Limits.dataPlanEstimateFactor)
        if rows > expected * factor { return "More rows than expected" }
        if rows < expected / factor { return "Fewer rows than expected" }
        return nil
    }

    var sequential: Bool {
        title.hasPrefix("Seq Scan on ") || title.hasPrefix("Parallel Seq Scan on ")
    }

    var scanTip: String? {
        guard sequential, actual != nil, details.contains(where: { $0.hasPrefix("Filter: ") }) else { return nil }
        return "If this filter keeps only a few rows, check whether an index covers it."
    }

    var operation: String? {
        guard actual != nil else { return nil }
        if let scan { return scan }
        if title.hasPrefix("Bitmap Heap Scan on ") { return "Reads the table pages marked in the bitmap" }
        if title.hasPrefix("Subquery Scan on ") { return "Reads the result of a subquery" }
        switch title {
        case "Hash", "Parallel Hash": return "Builds a hash table from the input rows"
        case "Hash Join", "Parallel Hash Join": return "Finds matching rows using a hash table"
        case "Merge Join": return "Matches rows in two ordered inputs"
        case "Nested Loop": return "Checks the inner input for each outer row"
        case "Aggregate": return "Combines input rows into an aggregate result"
        case "GroupAggregate", "HashAggregate": return "Combines rows that share a group key"
        case "Sort": return "Puts the input rows in order"
        case "Incremental Sort": return "Sorts within groups that are already in order"
        case "Limit": return "Returns the requested range of rows"
        case "Unique": return "Removes duplicate rows from ordered input"
        case "Gather": return "Collects rows from a parallel plan"
        case "Gather Merge": return "Merges ordered rows from a parallel plan"
        default: return nil
        }
    }

    /// Keep expressions verbatim. Their casts, quoting and grouping affect the result.
    var explainedDetails: [String] {
        guard actual != nil else { return details }
        let labels = [
            ("Filter: ", "Keeps rows where "),
            ("Index Cond: ", "Uses the index to find rows where "),
            ("Recheck Cond: ", "Checks again that "),
            ("Hash Cond: ", "Matches rows where "),
            ("Merge Cond: ", "Matches ordered rows where "),
            ("Join Filter: ", "Keeps joined rows where "),
            ("Sort Key: ", "Sorts by "),
            ("Group Key: ", "Groups by ")
        ]
        return details.map { line in
            guard let (key, label) = labels.first(where: { line.hasPrefix($0.0) }),
                  line.count > key.count else { return line }
            return label + line.dropFirst(key.count)
        }
    }
}
