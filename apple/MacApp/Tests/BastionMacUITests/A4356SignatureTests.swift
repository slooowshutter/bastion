import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor
private func signature56(_ marked: String, _ kind: BNDataKind = .postgres) throws -> DataSQLSignature? {
    var schema = BNDataSchema()
    schema.server = kind == .sqlite ? "SQLite 3" : "PostgreSQL 16"
    let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: UUID(), kind: kind))
    let caret = marked.firstIndex(of: "|") ?? marked.endIndex
    let range = NSRange(location: marked[..<caret].utf16.count, length: 0)
    let sql = marked.replacingOccurrences(of: "|", with: "")
    do {
        return try DataSQLFormatter.advice(sql, selection: range, kind: kind, catalog: catalog)?.signature
    } catch is DataSQLFormatter.Failure {
        return nil
    }
}

@MainActor @Test func a4356_examplesAreLocalToEachDialect() throws {
    let postgres = ["sum", "avg", "coalesce", "date_trunc", "to_char", "jsonb_build_object", "jsonb_agg",
                    "string_agg", "generate_series", "now", "gen_random_uuid"]
    let sqlite = ["ifnull", "strftime", "datetime", "json_extract", "group_concat"]
    for name in postgres + sqlite {
        let kind: BNDataKind = postgres.contains(name) ? .postgres : .sqlite
        let sql = "SELECT \(name.uppercased())("
        let example = try #require(try signature56(sql, kind))
        #expect(example.name == name)
        #expect(!example.returns.isEmpty && !example.doc.isEmpty)
        if name == "now" || name == "gen_random_uuid" {
            #expect(example.arguments.isEmpty && example.active == nil)
        } else {
            #expect(example.active == 0 && !example.arguments.isEmpty)
        }
        #expect(try signature56(sql, kind == .postgres ? .sqlite : .postgres) == nil)
    }
    #expect(try signature56("SELECT CoUnT(|*)")?.returns == "bigint")
    #expect(try signature56("SELECT count(|*)", .sqlite)?.returns == "INTEGER")
}

@MainActor @Test func a4356_followsTheCaretAcrossNestedCallsAndIgnoresOpaqueCommas() throws {
    let prefix = "SELECT '🌏', date_trunc('day', "
    let outer = try #require(try signature56(prefix + "now()|, 'UTC');"))
    #expect(outer.name == "date_trunc" && outer.active == 1)
    #expect(outer.arguments == ["field text", "source timestamptz", "[time_zone text]"])
    #expect(try signature56(prefix + "now(|), 'UTC');")?.name == "now")
    #expect(try signature56(prefix + "now(), 'U|TC');")?.active == 2)
    #expect(try signature56(prefix + "now(), 'UTC')|;") == nil)
    #expect(try signature56("SELECT to_char(unknown((1, 2), ARRAY[1, |2]), 'YY')")?.active == 0)
    #expect(try signature56("SELECT to_char(ARRAY[1,2], /* ), */ |'YY')")?.active == 1)
    #expect(try signature56("SELECT to_char($arg$),;($arg$, -- ,\n |'YY')")?.active == 1)
    #expect(try signature56("SELECT ifnull([a,)b], '|')", .sqlite)?.active == 1)
    #expect(try signature56("SELECT count('abc,)|''def')")?.active == 0)
    #expect(try signature56("WITH x AS (SELECT sum(|n) FROM t) SELECT * FROM x")?.name == "sum")
}

@MainActor @Test func a4356_repeatingParametersAlwaysHaveAVisibleLabel() throws {
    #expect(try signature56("SELECT jsonb_build_object('x', 0, |'y', 1)")?.active == 0)
    #expect(try signature56("SELECT jsonb_build_object('x', 0, 'y', |1)")?.active == 1)
    #expect(try signature56("SELECT coalesce(NULL, NULL, NULL, |42)")?.active == 1)
    #expect(try signature56("SELECT strftime('%Y', 'now', '+1 day', |)", .sqlite)?.active == 2)
    #expect(try signature56("VALUES (json_extract('[]', '$', '$', |))", .sqlite)?.active == 2)
}

@MainActor @Test func a4356_hidesUnverifiedNamesBoundariesAndInvalidSelections() throws {
    for sql in [
        "SELECT count|(*)", "SELECT count(*)|", "SELECT upsert_daily_total(", "SELECT app.count(",
        #"SELECT "count"("#, "SELECT n::count(", "SELECT CAST(n AS count(", "WITH count(",
        "UPDATE t SET x = count(", "WITH t AS (DELETE FROM x RETURNING *) SELECT count(",
        "SELECT 'count(|)'", "SELECT /* count( */ 1", "SELECT count(|]", "SELECT count('",
        "SELECT count(;| -- trailing", "SELECT count(|); SELECT 1", "SELECT 1; SELECT sum(",
        "SELECT count(\n\nSELECT sum(", "SELECT \u{202E}count(", "SELECT count(\0",
    ] {
        #expect(try signature56(sql) == nil)
    }
    let catalog = try #require(DataSQLSuggestion.Catalog(DataSample.schema, id: UUID(), kind: .postgres))
    let sql = "SELECT count(*)"
    let selected = (sql as NSString).range(of: "*")
    let caret = NSRange(location: selected.location, length: 0)
    let invalid = NSRange(location: sql.utf16.count + 1, length: 0)
    for range in [selected, invalid] {
        #expect(try DataSQLFormatter.advice(sql, selection: range, kind: .postgres, catalog: catalog)?.signature == nil)
    }
    #expect(try DataSQLFormatter.advice(sql, selection: caret, kind: .postgres, catalog: catalog, complete: false)?.signature == nil)
    #expect(try DataSQLFormatter.advice(sql, selection: caret, kind: .sqlite, catalog: catalog)?.signature == nil)
}
