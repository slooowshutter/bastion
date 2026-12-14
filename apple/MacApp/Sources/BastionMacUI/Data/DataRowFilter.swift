import BastionKit
import Foundation

struct DataRowFilter: Identifiable {
    let id = UUID()
    let applied: BNDataFilter?
    var condition: BNDataFilter

    static let operators: [BNDataFilterOp] = [.equal, .notEqual, .less, .greater, .contains, .startsWith, .isNull, .notNull]

    static func same(_ a: BNDataFilter, _ b: BNDataFilter) -> Bool {
        a.op == b.op && a.column.utf8.elementsEqual(b.column.utf8) && a.value.utf8.elementsEqual(b.value.utf8)
    }

    var edited: Bool { applied.map { !Self.same($0, condition) } ?? false }
}

/// Bind the buttons and the Return key to the same grid and filter editor.
struct DataRowFilterSource: Equatable {
    let grid: UUID
    let schema: UUID
    let panel: UUID
    let request: UUID
    let row: Int?
    let column: Int?
    let selection: IndexSet
}
