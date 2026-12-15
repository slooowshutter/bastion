import BastionKit
import SwiftUI

struct DataTableSummary: View {
    @ObservedObject var model: DataModel
    let object: BNDataObject

    var kind: String? {
        switch object.kind {
        case .view: "View"
        case .materializedView: "Materialized view"
        case .foreignTable: "Foreign table"
        default: nil
        }
    }

    var readOnlyReason: String {
        switch object.kind {
        case .view: "This view displays the result of a query."
        case .materializedView: "This materialized view stores the result of a query."
        case .table where !object.columns.isEmpty && !object.columns.contains(where: { $0.keyPosition > 0 }):
            "This table has no primary key."
        default: "Bastion opens this connection for reading only."
        }
    }

    // Both the estimate and the owner's count(*) describe the entire object.
    // Only the pages returned for the applied filters describe matches.
    var rowSummary: String {
        var facts: [String] = []
        let filtered = !model.filters.isEmpty
        if let page = model.rows, !page.hasError {
            let n = page.rows.count
            if filtered {
                if page.more {
                    facts.append("More than \(n.formatted()) match")
                } else {
                    facts.append(n == 1 ? "1 row matches" : "\(n.formatted()) rows match")
                }
            } else if model.count == nil && !object.hasEstimate_p {
                if page.more {
                    facts.append("More than \(n.formatted()) rows")
                } else {
                    facts.append(n == 1 ? "1 row shown" : "\(n.formatted()) rows shown")
                }
            }
        }
        if let count = model.count {
            facts.append("\(count) \(count == "1" ? "row" : "rows")" + (filtered ? " total" : ""))
        } else if object.hasEstimate_p {
            let n = object.rowEstimate
            facts.append("About \(n.formatted()) \(n == 1 ? "row" : "rows")" + (filtered ? " total" : ""))
        }
        return facts.joined(separator: "  ·  ")
    }

    var body: some View {
        if let kind {
            Text(kind).font(DataLook.ui(11.5)).foregroundStyle(DataLook.soft)
                .padding(.horizontal, 6).frame(height: 20)
                .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 6))
        }
        Label("Read only", systemImage: "lock")
            .font(DataLook.ui(11.5)).foregroundStyle(DataLook.amber)
            .padding(.horizontal, 6).frame(height: 20)
            .background(DataLook.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .help(readOnlyReason).accessibilityHint(readOnlyReason)
        let summary = rowSummary
        if !summary.isEmpty {
            DataCountLabel(summary: summary, elapsedMs: model.countElapsedMs, filtered: !model.filters.isEmpty)
                .monospacedDigit().foregroundStyle(DataLook.mute)
                .accessibilityIdentifier("data.rowSummary")
        }
        DataCountAction(model: model)
    }
}

struct DataCountLabel: View {
    let summary: String
    let elapsedMs: UInt32?
    var filtered = false

    var body: some View {
        // The protocol uses zero both for a sub-millisecond run and an omitted field.
        if let elapsedMs, elapsedMs > 0 {
            let timing = filtered ? "All rows counted in \(elapsedMs) ms" : "Counted in \(elapsedMs) ms"
            Text(verbatim: summary)
                .help(Text(verbatim: timing))
                .accessibilityLabel(Text(verbatim: "\(summary). \(timing)"))
        } else {
            Text(verbatim: summary)
        }
    }
}

struct DataCountAction: View {
    @ObservedObject var model: DataModel

    var body: some View {
        if model.counting {
            Text("Counting…").foregroundStyle(DataLook.mute)
        } else if model.count == nil {
            Button(model.filters.isEmpty ? "Count" : "Count all") { [grid = model.gridID, schema = model.structureID] in
                guard grid == model.gridID, schema == model.structureID else { return }
                model.requestCount()
            }
                .foregroundStyle(DataLook.soft).disabled(model.busy)
                .help("Count all rows, ignoring filters. This can take time on a large table.")
                .accessibilityIdentifier("data.count")
        }
    }
}
