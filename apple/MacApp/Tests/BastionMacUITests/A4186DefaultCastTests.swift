import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4186Column(_ sql: String) -> BNDataColumn {
    .with { $0.name = "status"; $0.type = "text"; $0.defaultValue = sql }
}

@MainActor @Test func a4186_onlyThePostgresTypeSuffixUsesTheMutedColor() throws {
    let examples = [
        ("42::integer", "::integer"),
        ("-4.25e+2 ::numeric  ", "::numeric"),
        ("false::boolean", "::boolean"),
        ("'draft'::public.fight_status", "::public.fight_status"),
        ("'🍃 cafe\u{301}''s ::text'::text", "::text"),
        ("'active'::\"Public\".\"État\"", "::\"Public\".\"État\""),
        (#"E'it\'s ::text'::varchar"#, "::varchar"),
        ("$tag$::jsonb$tag$::text", "::text"),
    ]
    for (sql, suffix) in examples {
        let span = try #require(sql.range(of: suffix, options: .backwards))
        let expected = NSRange(span, in: sql)
        #expect(try DataSQLFormatter.defaultCast(in: sql) == expected)
        let column = a4186Column(sql)
        var usual = DataDefinition.highlighted(sql)
        let cast = try #require(Range(expected, in: usual))
        usual[cast].foregroundColor = DataLook.mute
        let actual = DataDefinition.highlightedDefault(column, kind: .postgres)
        #expect(String(actual.characters).utf8.elementsEqual(sql.utf8))
        #expect(actual == usual)
    }
}

@MainActor @Test func a4186_quotedCommentsIncompleteTypesAndExpressionsKeepTheirExistingSQLColors() {
    for sql in [
        "", "now()", "'inside::text'", "'it''s ::text'", #""label::text""#, "$tag$value::text$tag$",
        "'unfinished::text", "/* outer /* nested */ ::text */", "1 -- ::int", "1::int -- ::text",
        "1::/* note */int", "1/*note*/::int", "1::int;", "1::", "::int", "1::42", "1::public.",
        "1::a.b.c", "1::int::text", "1::int + 2", "1 + 2::int", "now()::date", "nextval('a'::regclass)",
        "'a'::\"unterminated", "'a'::text[]", "3::numeric(8,2)", "1::int AS other", "1::SELECT", "$1::int",
        "1::int /*", "foo::text", #"'a\'::text"#,
    ] {
        let column = a4186Column(sql)
        let usual = DataDefinition.highlighted(DataEnumCatalog.displayedDefault(column))
        #expect(DataDefinition.highlightedDefault(column, kind: .postgres) == usual, "Unexpected cast in \(sql)")
    }
}

@MainActor @Test func a4186_privateDefaultsRemainMaskedAndOtherDialectsKeepTheirColors() throws {
    let status = try #require(DataSample.fights.columns.first { $0.name == "status" })
    let original = DataDefinition.highlighted(status.defaultValue)
    #expect(DataDefinition.highlightedDefault(status, kind: .sqlite) == original)
    #expect(DataDefinition.highlightedDefault(status, kind: nil) == original)
    let postgres = DataDefinition.highlightedDefault(status, kind: .postgres)
    let cast = try #require(postgres.range(of: "::fight_status"))
    #expect(postgres[cast].foregroundColor == DataLook.mute)
    #expect(String(postgres.characters) == "'draft'::fight_status")
    var privateColumn = status
    privateColumn.name = "password"
    for column in [privateColumn, a4186Column("'\u{202e}draft'::text")] {
        let hidden = DataDefinition.highlightedDefault(column, kind: .postgres)
        #expect(hidden == DataDefinition.highlighted("Sensitive content hidden."))
    }
}
