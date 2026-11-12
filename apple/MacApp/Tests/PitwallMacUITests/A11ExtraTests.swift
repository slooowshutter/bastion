import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A11: the parts that the acceptance tests do not reach.

private func a11Sections() -> [OrganizationSection] {
    [
        OrganizationSection(
            id: "o1", name: "Personal",
            projects: [
                ProjectSection(
                    id: "p1", name: "ide", isGit: true,
                    rows: [
                        WorkspaceRow(id: "w3", name: "lisbon", branch: "lisbon", status: .failed, detail: "Linking shared folders: git tracks data", portBase: 0),
                        WorkspaceRow(id: "w4", name: "New workspace", branch: "", status: .settingUp, detail: "Picking a name", portBase: 0),
                        WorkspaceRow(id: "w1", name: "caracas", branch: "caracas", status: .ready, detail: "", portBase: 41000),
                    ]),
            ]),
    ]
}

@MainActor @Test func a11_theSelectedRowLooksDifferentFromTheOthers() throws {
    let selected = WorkspaceListView(sections: a11Sections(), selectedWorkspaceID: "w1")
    _ = host(selected, size: NSSize(width: 320, height: 700))
    let plain = WorkspaceListView(sections: a11Sections(), selectedWorkspaceID: nil)
    _ = host(plain, size: NSSize(width: 320, height: 700))

    let row = try #require(find(selected, WorkID.row("w1")))
    let frame = topFrame(row, in: selected)
    let point = NSPoint(x: frame.midX, y: frame.midY)

    let selectedPNG = try Snapshotter.png(of: selected, size: NSSize(width: 320, height: 700))
    let plainPNG = try Snapshotter.png(of: plain, size: NSSize(width: 320, height: 700))
    let selectedColor = try #require(Snapshotter.color(in: selectedPNG, at: point))
    let plainColor = try #require(Snapshotter.color(in: plainPNG, at: point))

    #expect(!close(selectedColor, plainColor), "the selected row has the same background: \(selectedColor) vs \(plainColor)")
}

@MainActor @Test func a11_aListOfTwoHundredRowsLaysOutAndIsTallerThanItsPlace() throws {
    let rows = (0..<200).map { index in
        WorkspaceRow(id: "w\(index)", name: "workspace \(index)", branch: "", status: .ready, detail: "", portBase: 0)
    }
    let view = WorkspaceListView(
        sections: [OrganizationSection(id: "o1", name: "Personal", projects: [ProjectSection(id: "p1", name: "ide", isGit: true, rows: rows)])],
        selectedWorkspaceID: nil)
    let size = NSSize(width: 320, height: 700)
    _ = host(view, size: size)

    let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
    let document = try #require(scroll.documentView)
    #expect(document.frame.height > size.height, "the list must be taller than its place so it scrolls")
    #expect(find(view, WorkID.row("w199")) != nil)
}

@MainActor @Test func a11_anEmptyListStillHasTheButtonToAddAProject() {
    let view = WorkspaceListView(sections: [], selectedWorkspaceID: nil)
    _ = host(view, size: NSSize(width: 320, height: 400))
    #expect(find(view, WorkID.addProject) != nil, "the button to add a project is always there")
    #expect(press(view, WorkID.addProject))
}
