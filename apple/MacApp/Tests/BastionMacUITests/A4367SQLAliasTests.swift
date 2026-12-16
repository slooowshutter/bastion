import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor @Test func a4367_onlyExpressionPositionsOfferArgumentExamples() throws {
    let schema = BNDataSchema.with { $0.server = "PostgreSQL 16" }
    let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: UUID(), kind: .postgres))
    func signature(_ sql: String) throws -> DataSQLSignature? {
        let selection = NSRange(location: sql.utf16.count, length: 0)
        return try DataSQLFormatter.advice(sql, selection: selection, kind: .postgres, catalog: catalog)?.signature
    }
    for relation in ["events", "notes.entries", "\"events\"", "(VALUES (1))", "generate_series(1, 3)"] {
        for alias in ["date_trunc(", "/* columns */ date_trunc(", "AS date_trunc("] {
            #expect(try signature("SELECT * FROM \(relation) \(alias)") == nil)
        }
    }
    for prefix in ["SELECT ", "SELECT DISTINCT ", "SELECT coalesce(", "SELECT x + ", "SELECT x FROM t WHERE stamp >= ",
                   "SELECT x FROM t ORDER BY ", "SELECT CASE WHEN x THEN ", "SELECT x FROM t JOIN u ON x = "] {
        #expect(try signature(prefix + "date_trunc(")?.examples.contains("'day'") == true)
    }
    #expect(try signature("SELECT * FROM generate_series(now(), now(), ")?.examples.contains("interval '1 day'") == true)
    #expect(try signature("SELECT * FROM t JOIN LATERAL generate_series(")?.name == "generate_series")
}
