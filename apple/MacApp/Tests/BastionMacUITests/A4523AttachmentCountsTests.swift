import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private let a4523Result = BNDataResult.with {
    $0.columns = [
        .with { $0.name = "note" },
        .with { $0.name = "image"; $0.type = "blob" },
        .with { $0.name = "https://example.invalid" }
    ]
    $0.rows = [
        .with {
            $0.cells = [
                .with { $0.text = "north"; $0.cut = true },
                .with { $0.text = "hidden"; $0.cut = true },
                .with { $0.isNull = true }
            ]
        },
        .with {
            $0.cells = [
                .with { $0.text = "south"; $0.cut = true },
                .with { $0.isNull = true },
                .with { $0.text = "hidden" }
            ]
        }
    ]
}

@Test func a4523_countsMatchOnlyTheMarkdownInThisPreview() throws {
    let part = try DataAgentFile(result: a4523Result, selected: [0])
    #expect(part.previewCounts == "1 cell omitted · 1 header omitted · 1 cell shortened")
    #expect(part.text == #"""
        | note | image | \[omitted\] |
        | --- | --- | --- |
        | north… | \[omitted\] | NULL |
        """#)
    #expect(part.disclosure == "1 of 2 displayed rows. Long values shortened. Sensitive or binary values masked as [omitted].")

    let all = try DataAgentFile(result: a4523Result, selected: nil)
    #expect(all.previewCounts == "2 cells omitted · 1 header omitted · 2 cells shortened")
    #expect(all.text == part.text + "\n" + #"| south… | NULL | \[omitted\] |"#)
    #expect(all.label == "Query result · 2 rows")
}

@Test func a4523_duplicateHiddenHeadersCountOncePerColumnEvenWithOnlyNulls() throws {
    var result = a4523Result
    result.columns = [result.columns[2], result.columns[2]]
    result.rows = [.with { $0.cells = [.with { $0.isNull = true }, .with { $0.isNull = true }] }]
    let file = try DataAgentFile(result: result, selected: nil)
    #expect(file.previewCounts == "2 headers omitted")
    #expect(file.text.hasSuffix("| NULL | NULL |"))
    #expect(!file.text.contains("example.invalid"))
}

@Test func a4523_hiddenCutsAreNotVisibleCutsAndNullIsNeverOmitted() throws {
    var result = a4523Result
    result.columns[2].name = "place"
    result.rows[0].cells[0].cut = false
    let hidden = try DataAgentFile(result: result, selected: [0])
    #expect(hidden.previewCounts == "1 cell omitted")
    #expect(!hidden.text.contains("…"))
    let visible = try DataAgentFile(result: result, selected: [1])
    #expect(visible.previewCounts == "1 cell shortened")
    result.rows[1].cells[0].cut = false
    let clean = try DataAgentFile(result: result, selected: [1])
    #expect(clean.previewCounts == nil)
    #expect(clean.disclosure == "1 of 2 displayed rows.")
    let definition = try DataAgentFile(definition: "CREATE TABLE demo (id INTEGER)", kind: .table)
    #expect(definition.previewCounts == nil)
}

@Test func a4523_redactionDoesNotMakeInvalidAttachmentsEligible() throws {
    var result = a4523Result
    #expect(throws: DataAgentError.rows) { try DataAgentFile(result: result, selected: []) }
    result.rows[0].cells.removeLast()
    #expect(throws: DataExport.Failure.invalidResult) { try DataAgentFile(result: result, selected: [0]) }
    result.error.message = "Unavailable"
    #expect(throws: DataAgentError.invalid) { try DataAgentFile(result: result, selected: nil) }
}
