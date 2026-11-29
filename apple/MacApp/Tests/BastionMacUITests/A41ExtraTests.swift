import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A41 beside the acceptance tests: a narrow list, a new
// context, and a config with no text.

private typealias Look = Theme.Chat

@MainActor
private final class Bench {
    let list = ChatListView()
    var rows: [ChatRow] = []
    private var window: NSWindow?

    init(width: CGFloat) {
        window = host(list, size: NSSize(width: width, height: 600))
    }

    func set(_ rows: [ChatRow]) {
        self.rows = rows
        list.setRows(rows, hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
    }

    func cell(_ id: String) -> NSView? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }

    func height(_ id: String) -> CGFloat {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return -1 }
        return list.tableView.rect(ofRow: index).height
    }
}

private func noticeRow(_ id: String, _ notice: BNNotice) -> ChatRow {
    var row = NoticeRow(id: id, gapAbove: .block, level: notice.level, text: notice.text)
    row.action = notice.action
    row.subject = notice.subject
    return .notice(row)
}

@MainActor @Test func a41_manyButtonsInANarrowListWrapToASecondRow() throws {
    let bench = Bench(width: 520)
    bench.list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac")
    let install = AgentSamples.notices[0]
    var plain = install
    plain.action = ""
    bench.set([noticeRow("notice-1", install), noticeRow("notice-2", plain)])

    let cell = try #require(bench.cell("notice-1"))
    cell.layoutSubtreeIfNeeded()
    let frames = try (0..<3).map { topFrame(try #require(find(cell, ChatListID.noticeButton("notice-1", $0))), in: cell) }
    let rowsOfButtons = Set(frames.map { Int($0.minY.rounded()) }).count
    #expect(rowsOfButtons == 2, "\(frames)")
    #expect(frames[2].minY > frames[0].minY && abs(frames[2].minX - frames[0].minX) <= 0.5, "the third button starts the second row")
    #expect(abs(frames[2].minY - frames[0].maxY - Look.noticeButtonGap) <= 0.5)
    let extra = Look.noticeButtonsTop + 2 * Look.noticeButtonHeight + Look.noticeButtonGap
    #expect(abs(bench.height("notice-1") - bench.height("notice-2") - extra) <= 0.5, "the row height counts both rows")
    #expect(strays(cell).isEmpty && cutLabels(cell).isEmpty)
}

@MainActor @Test func a41_aNewContextChangesTheHostNameAtTheNextApply() throws {
    let bench = Bench(width: 900)
    bench.list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac")
    bench.set([noticeRow("notice-1", AgentSamples.notices[0])])
    let id = ChatListID.noticeButton("notice-1", 1)
    #expect(shownText(find(try #require(bench.cell("notice-1")), id)).contains("Open a terminal on Home Mac"))

    bench.list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Studio")
    bench.list.applyPending()
    #expect(bench.list.lastChange.reloaded == ["notice-1"])
    #expect(shownText(find(try #require(bench.cell("notice-1")), id)).contains("Open a terminal on Studio"))

    // The same value again reloads nothing.
    bench.list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Studio")
    bench.list.applyPending()
    #expect(bench.list.lastChange.reloaded.isEmpty)
}

@MainActor @Test func a41_keepingANoticeGivesItsRowTheHeightOfItsText() throws {
    let bench = Bench(width: 900)
    bench.list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac")
    let nested = AgentSamples.notices[9]
    var plain = nested
    plain.action = ""
    bench.set([noticeRow("notice-1", nested), noticeRow("notice-2", plain)])
    #expect(bench.height("notice-1") > bench.height("notice-2"))
    bench.list.keptNotices = ["notice-1"]
    bench.list.applyPending()
    #expect(bench.list.lastChange.reloaded == ["notice-1"])
    #expect(abs(bench.height("notice-1") - bench.height("notice-2")) <= 0.5)
}

@MainActor @Test func a41_theConfirmationOfAConfigWhoseFilesAreEmptyHasNoTextViews() throws {
    var config = AgentSamples.projectConfig
    for index in config.files.indices {
        config.files[index].text = ""
        config.files[index].bytes = 0
    }
    var model = ProjectConfigModel()
    model.agentName = "Codex"
    model.config = config
    let sheet = ProjectConfigSheet(model: model)
    let window = host(sheet, size: ProjectConfigSheet.size)
    _ = window
    for file in config.files {
        #expect(find(sheet, ProjectConfigID.file(file.path)) != nil)
        #expect(find(sheet, ProjectConfigID.text(file.path)) == nil, "an empty text has no text view")
    }
    #expect(strays(sheet).isEmpty && cutLabels(sheet).isEmpty, "\(strays(sheet)) \(cutLabels(sheet))")
    #expect(isOn(sheet, ProjectConfigID.allow))
}
