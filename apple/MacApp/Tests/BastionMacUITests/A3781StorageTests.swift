import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func storage381() -> BNDataStructure {
    var table = DataSample.fightStructure
    table.totalBytes = 131_072
    table.tableBytes = 65_536
    table.indexBytes = 49_152
    table.indexActivity = zip(table.indexes, [32_768, 8_192, 4_096]).map { index, bytes in
        BNDataIndexActivity.with {
            $0.name = index.name
            $0.accessMethod = "btree"
            $0.keys = ["id"]
            $0.bytes = UInt64(bytes)
        }
    }.reversed()
    return table
}

private func measured381(_ table: BNDataStructure) -> DataStorageBreakdown? {
    DataStorageBreakdown(table, activity: DataIndexActivity(table, kind: .postgres))
}

@MainActor @Test func a3781_onlyTheMeasuredPartsGetCredit() throws {
    var table = storage381()
    let report = try #require(measured381(table))
    #expect(report.other == 16_384)
    #expect(report.measured.map(\.bytes) == [32_768, 8_192, 4_096])
    #expect(report.measured.first?.fraction == 2.0 / 3.0)
    #expect(report.largest?.name == table.indexes.first?.name)
    table.indexActivity[0].clearBytes()
    let partial = try #require(measured381(table))
    #expect(!partial.complete && partial.largest == nil)
    #expect(partial.measured.count == 2 && partial.measured.first?.fraction == 2.0 / 3.0)
    table.indexActivity[2].bytes = 8_192
    table.indexActivity[0].bytes = 0
    let tie = try #require(measured381(table))
    #expect(tie.complete && tie.measured.last?.fraction == 0 && tie.largest == nil)
    table.indexActivity = []
    let legacy = try #require(measured381(table))
    #expect(legacy.measured.isEmpty && legacy.largest == nil && legacy.indexes == report.indexes)
}

@MainActor @Test func a3781_overflowAndMismatchedMeasurementsNeverProduceFalseShares() throws {
    var table = storage381()
    table.totalBytes = .max
    #expect(measured381(table) == nil)
    table.totalBytes = table.tableBytes
    #expect(measured381(table) == nil)
    table = storage381()
    table.indexActivity[0].bytes = .max
    let changed = try #require(measured381(table))
    #expect(changed.measured.isEmpty && changed.largest == nil)
    table.totalBytes = 0
    table.tableBytes = 0
    table.indexBytes = 0
    for i in table.indexActivity.indices { table.indexActivity[i].bytes = 0 }
    let empty = try #require(measured381(table))
    #expect(empty.complete && empty.largest == nil && empty.measured.allSatisfy { $0.fraction == nil })
    table.hasSize_p = false
    #expect(measured381(table) == nil)
    #expect(DataStorageBreakdown.connectionName("Local") == "Local")
    #expect(DataStorageBreakdown.connectionName("postgres://db.example") == nil)
    #expect(DataStorageBreakdown.connectionName("Bad\nname") == nil)
    #expect(DataStorageBreakdown.connectionName("Postgres\u{202e}") == nil)
}

@MainActor @Test(arguments: [420, 820])
func a3781_storagePanelNamesTheConnectionAtNarrowAndWideWidths(width: Int) throws {
    _ = NSApplication.shared
    let report = try #require(measured381(storage381()))
    let size = NSSize(width: width, height: 360)
    let root = NSHostingView(rootView: DataStorageView(report: report, connection: "Local")
        .font(DataLook.ui(13)).foregroundStyle(DataLook.text)
        .padding().frame(width: size.width, height: size.height).background(DataLook.work))
    let owner = host(root, size: size)
    defer { owner.close() }
    root.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: root, size: size, scale: 1)
    #expect(!png.isEmpty)
    Attachment.record(png, named: "a3781-storage-\(width).png")
}
