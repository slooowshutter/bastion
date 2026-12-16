import BastionKit
import Foundation

@MainActor
struct DataShapeAttachment {
    let report: DataJSONShape.Report
    let group: Int
    let current: @MainActor (UUID, Int) -> Bool
}

extension DataAgentFile {
    init(shape: DataJSONShape, group index: Int, filtered: Bool, more: Bool) throws {
        guard shape.groups.indices.contains(index) else { throw DataAgentError.changed }
        let group = shape.groups[index]
        let count = group.documents.count
        guard count > 0 else { throw DataAgentError.invalid }
        let scope = group.parent == nil ? "Top-level" : "Nested"
        let state = filtered ? "Filtered" : "Unfiltered"
        let eligible = shape.documents.count
        let excluded = shape.total - eligible
        var summary = """
        Loaded SQL JSON sample only
        \(state) · \(shape.total) \(shape.total == 1 ? "row" : "rows") loaded.\(more ? " More rows excluded." : "")
        \(eligible) eligible \(eligible == 1 ? "document" : "documents") · \(excluded) \(excluded == 1 ? "row" : "rows") omitted
        """
        for reason in DataJSONShape.Omission.allCases {
            if let omitted = shape.omitted[reason] {
                summary += "\n\(reason.rawValue) · \(omitted) omitted"
            }
        }
        summary += "\n\(scope) selection · \(count) \(count == 1 ? "object" : "objects")"
        summary += " · \(group.fields.count) \(group.fields.count == 1 ? "field" : "fields")"
        let budget = min(Limits.dataResultBytes, Limits.attachmentMaxBytes)
        // Number the fields in display order. Even a field name can contain private data.
        for (offset, field) in group.fields.enumerated() {
            try Task.checkCancellation()
            let present = field.rows.values.reduce(0) { $0 + $1.count }
            let counts = DataJSONShape.Kind.allCases.compactMap { kind -> String? in
                let n = kind == .missing ? count - present : field.rows[kind]?.count ?? 0
                return n == 0 ? nil : "\(kind.rawValue) \(n)"
            }
            summary += "\nField \(offset + 1) · present in \(present) of \(count) · " + counts.joined(separator: ", ")
        }
        guard summary.utf8.count <= budget else { throw DataAgentError.invalid }
        name = "json-shape.txt"
        label = "JSON shape"
        mediaType = "text/plain"
        text = summary
        disclosure = "\(scope) counts from the loaded SQL JSON sample only. No field names or values."
        previewCounts = nil
    }
}
