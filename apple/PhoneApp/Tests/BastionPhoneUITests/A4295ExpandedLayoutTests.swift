#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4295_switchingTheOpenRowKeepsItsNeighborsInReportOrder() async throws {
    let labels = ["First", "Second", "Third"]
    let data = try #require(WorkspaceBreakdown(BNUsageReport.with { report in
        for (index, label) in labels.enumerated() {
            report.rows.append(.with {
                $0.keys = [label]
                $0.turns = 1
                $0.costReportedUsd = Double(labels.count - index)
                $0.inputNew = .with { $0.value = UInt64(index + 1); $0.reported = 1 }
            })
        }
    }))
    let names = Dictionary(uniqueKeysWithValues: labels.map { ($0, $0) })
    let page = ScrollViewReader { reader in
        ScrollView {
            PhoneWorkspaceBreakdown(data: data, names: names, verified: true, reader: reader, measure: .constant(.cost))
        }
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: page.frame(width: 320, height: 1600), dynamicTypeSize: .large)
    defer { window.close() }
    func rows() -> [A3012Node] {
        root.layoutSubtreeIfNeeded()
        // The helper traverses the accessibility hierarchy breadth first.
        return a3012Nodes(root).filter { $0.id?.hasPrefix("usage.workspace.row.") == true }.sorted {
            ($0.object.accessibilityFrame?().midY ?? 0) > ($1.object.accessibilityFrame?().midY ?? 0)
        }
    }
    func details() -> [A3012Node] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).filter { $0.id == "usage.workspace.details" }
    }
    await phoneEventually("all three workspaces") { rows().count == labels.count }
    for i in [1, 0, 2, 1] {
        let item = try #require(rows().first { $0.id == "usage.workspace.row.\(i)" })
        #expect(item.press())
        await phoneEventually("the selected price and only one open workspace") {
            let open = details()
            guard open.count == 1, let detail = open.first?.object as? NSObject else { return false }
            let selector = NSSelectorFromString("accessibilityValue")
            let value = detail.responds(to: selector) ? detail.perform(selector)?.takeUnretainedValue() as? String : nil
            let text = value ?? open.first?.object.accessibilityLabel?() ?? ""
            return text.contains("USD \(labels.count - i).0")
        }
        let visible = rows()
        #expect(visible.compactMap(\.id) == labels.indices.map { "usage.workspace.row.\($0)" })
        for (row, label) in zip(visible, labels) {
            #expect(row.object.accessibilityLabel?()?.contains(label) == true)
        }
    }
    let middle = try #require(rows().first { $0.id == "usage.workspace.row.1" })
    #expect(middle.press())
    await phoneEventually("closing restores the complete list") { details().isEmpty && rows().count == labels.count }
    #expect(!window.isVisible)
}
#endif
