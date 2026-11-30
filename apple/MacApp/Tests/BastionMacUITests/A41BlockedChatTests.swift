import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A41: the buttons under the notice of a blocked
// chat, the confirmation of "Start anyway", the question of a checkpoint,
// and the line above the login terminal. The rules are in the doc comments
// of `Chat/BlockedViews.swift` and of `ChatListView` (`.notice`).
// CONTRACTS-5.md 18.5 and 18.6.

private typealias Look = Theme.Chat
private typealias SheetLook = Theme.Sheet

private let context = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac")

private func noticeRow(_ id: String, _ notice: BNNotice) -> ChatRow {
    var row = NoticeRow(id: id, gapAbove: .block, level: notice.level, text: notice.text)
    row.action = notice.action
    row.subject = notice.subject
    return .notice(row)
}

@MainActor
private final class ListBench {
    let list = ChatListView()
    let seen = Seen<ChatListAction>()
    var rows: [ChatRow] = []
    private var window: NSWindow?

    init(size: NSSize = Theme.Metric.referenceSize) {
        list.onAction = { [seen] in seen.actions.append($0) }
        window = host(list, size: size)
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

@MainActor @Test func a41_theButtonsUnderTheNoticeOfABlockedChat() throws {
    let bench = ListBench()
    bench.list.noticeContext = context
    let install = AgentSamples.notices[0]
    var plain = install
    plain.action = ""
    bench.set([noticeRow("notice-1", install), noticeRow("notice-2", plain), noticeRow("notice-3", AgentSamples.notices[9])])

    let cell = try #require(bench.cell("notice-1"))
    #expect(text(cell, ChatListID.noticeText("notice-1")) == install.text)
    #expect((0..<3).map { shownText(find(cell, ChatListID.noticeButton("notice-1", $0))) } == ["Copy the install command", "Open a terminal on Home Mac", "Check again"])
    #expect(abs(bench.height("notice-1") - bench.height("notice-2") - Look.noticeButtonsTop - Look.noticeButtonHeight) <= 0.5, "one row of buttons under the text")
    let first = topFrame(try #require(find(cell, ChatListID.noticeButton("notice-1", 0))), in: cell)
    let second = topFrame(try #require(find(cell, ChatListID.noticeButton("notice-1", 1))), in: cell)
    #expect(abs(first.height - Look.noticeButtonHeight) <= 0.5 && abs(second.minX - first.maxX - Look.noticeButtonGap) <= 0.5 && abs(second.minY - first.minY) <= 0.5)
    #expect(cutLabels(cell).isEmpty && strays(cell).isEmpty, "\(cutLabels(cell)) \(strays(cell))")

    #expect(press(cell, ChatListID.noticeButton("notice-1", 0)) && press(cell, ChatListID.noticeButton("notice-1", 2)))
    let nested = try #require(bench.cell("notice-3"))
    #expect(press(nested, ChatListID.noticeButton("notice-3", 1)))
    #expect(bench.seen.actions == [
        .notice(rowID: "notice-1", .copyInstall("npm install -g @openai/codex")), .notice(rowID: "notice-1", .checkAgain), .notice(rowID: "notice-3", .keepNestedRepo),
    ])

    let png = try shoot(cell, size: cell.frame.size, as: "a41-notice.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: first.minX + 3, y: first.midY)), Theme.Color.text), "the first button is the main one")

    // "Keep it": the owner hides the buttons, and the row is the height of its text.
    bench.list.keptNotices = ["notice-3"]
    bench.list.applyPending()
    let kept = try #require(bench.cell("notice-3"))
    #expect(find(kept, ChatListID.noticeButton("notice-3", 0)) == nil || !isShown(kept, ChatListID.noticeButton("notice-3", 0)))
}

@MainActor @Test func a41_everyNoticeOfTheSamplesInTheList() throws {
    let bench = ListBench()
    bench.list.noticeContext = context
    let rows = AgentSamples.notices.enumerated().map { noticeRow("notice-\($0.offset + 1)", $0.element) }
    bench.set(rows)
    for (index, notice) in AgentSamples.notices.enumerated() {
        let id = "notice-\(index + 1)"
        let cell = try #require(bench.cell(id))
        let expected = NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text, context: context)
        #expect(!expected.isEmpty && expected.indices.allSatisfy { isOn(cell, ChatListID.noticeButton(id, $0)) }, "\(notice.text)")
    }
    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(bench.list)
    try shoot(page, size: Theme.Metric.referenceSize, as: "a41-blocked.png")
}

@MainActor @Test func a41_theConfirmationOfStartAnyway() throws {
    var model = ProjectConfigModel()
    model.agentName = "Codex"
    let sheet = ProjectConfigSheet(model: model)
    let seen = Seen<ProjectConfigAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: ProjectConfigSheet.size)
    _ = window
    #expect(text(sheet, ProjectConfigID.heading) == "Start Codex anyway?")
    #expect(text(sheet, ProjectConfigID.sentence) == NoticeActions.projectConfigSentence(agentName: "Codex"))
    #expect(text(sheet, ProjectConfigID.loading) == "Reading the files…" && !isOn(sheet, ProjectConfigID.allow))

    model.config = AgentSamples.projectConfig
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(!isShown(sheet, ProjectConfigID.loading))
    #expect(text(sheet, ProjectConfigID.path(".codex/config.toml")) == ".codex/config.toml")
    #expect(text(sheet, ProjectConfigID.size(".codex/hooks.json")) == ByteCountFormatter.string(fromByteCount: 54, countStyle: .file))
    #expect(text(sheet, ProjectConfigID.text(".codex/config.toml")) == AgentSamples.projectConfig.files[0].text)
    #expect(find(sheet, ProjectConfigID.cutNote(".codex/config.toml")) == nil && !isShown(sheet, ProjectConfigID.leftOut) && !isShown(sheet, ProjectConfigID.tooLarge))
    let sentence = topFrame(try #require(find(sheet, ProjectConfigID.sentence)), in: sheet)
    let file = topFrame(try #require(find(sheet, ProjectConfigID.file(".codex/config.toml"))), in: sheet)
    #expect(sentence.maxY < file.minY, "the sentence is above the files")
    let allow = topFrame(try #require(find(sheet, ProjectConfigID.allow)), in: sheet)
    #expect(abs(allow.maxX - (ProjectConfigSheet.size.width - SheetLook.padding)) <= 0.5 && abs(allow.maxY - (ProjectConfigSheet.size.height - SheetLook.padding)) <= 0.5)
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")
    let png = try shoot(sheet, size: ProjectConfigSheet.size, as: "a41-start-anyway.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: allow.minX + 3, y: allow.midY)), Theme.Color.del), "Start anyway trusts code: it destroys")
    #expect(press(sheet, ProjectConfigID.allow) && press(sheet, ProjectConfigID.cancel))
    #expect(seen.actions == [.allow(digest: AgentSamples.projectConfig.digest), .cancel])

    // Too large: no digest, no "Start anyway", the text of fix_on_host.
    var large = AgentSamples.projectConfig
    large.digest = ""
    large.cut = true
    large.files[1].cut = true
    model.config = large
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(find(sheet, ProjectConfigID.allow) == nil || !isShown(sheet, ProjectConfigID.allow))
    #expect(text(sheet, ProjectConfigID.tooLarge) == NoticeActions.tooLargeText(agentName: "Codex"))
    #expect(text(sheet, ProjectConfigID.leftOut) == "Some files are left out: the answer would be too large.")
    #expect(text(sheet, ProjectConfigID.cutNote(".codex/hooks.json")) == "The file goes on after this.")
    try shoot(sheet, size: ProjectConfigSheet.size, as: "a41-too-large.png")
}

@MainActor @Test func a41_theQuestionOfACheckpoint() throws {
    var model = CheckpointCheckModel(problem: .checkNeeded(n: 4, estimatedMs: 95_000))
    let sheet = CheckpointCheckSheet(model: model)
    let seen = Seen<CheckpointCheckAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: CheckpointCheckSheet.size)
    _ = window
    #expect(text(sheet, CheckpointCheckID.heading) == "Restore checkpoint 4?")
    #expect(text(sheet, CheckpointCheckID.text) == "Checking checkpoint 4 takes about 2 minutes.")
    #expect(isOn(sheet, CheckpointCheckID.checkThenRestore) && isOn(sheet, CheckpointCheckID.noCheck) && find(sheet, CheckpointCheckID.chooseAnother) == nil)
    let main = topFrame(try #require(find(sheet, CheckpointCheckID.checkThenRestore)), in: sheet)
    let other = topFrame(try #require(find(sheet, CheckpointCheckID.noCheck)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, CheckpointCheckID.cancel)), in: sheet)
    #expect(abs(main.maxX - (CheckpointCheckSheet.size.width - SheetLook.padding)) <= 0.5 && abs(other.maxX - main.minX + SheetLook.buttonGap) <= 0.5 && abs(cancel.maxX - other.minX + SheetLook.buttonGap) <= 0.5)
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")
    let png = try shoot(sheet, size: CheckpointCheckSheet.size, as: "a41-check-needed.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: main.minX + 3, y: main.midY)), Theme.Color.text))
    #expect(press(sheet, CheckpointCheckID.checkThenRestore) && press(sheet, CheckpointCheckID.noCheck))
    #expect(seen.actions == [.checkThenRestore(n: 4), .askNoCheck])

    model.isConfirmingNoCheck = true
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, CheckpointCheckID.heading) == "Restore without the check?" && text(sheet, CheckpointCheckID.text) == NoticeActions.noCheckConfirmation)
    #expect(press(sheet, CheckpointCheckID.noCheck) && seen.actions.last == .restoreNoCheck(n: 4))
    try shoot(sheet, size: CheckpointCheckSheet.size, as: "a41-no-check.png")

    sheet.model = CheckpointCheckModel(problem: .gone(n: 3))
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, CheckpointCheckID.text) == "Checkpoint 3 is gone from the repository. Choose another checkpoint." && find(sheet, CheckpointCheckID.noCheck) == nil)
    #expect(press(sheet, CheckpointCheckID.chooseAnother) && seen.actions.last == .chooseAnother)

    var damaged = CheckpointCheckModel(problem: .damaged(n: 5))
    sheet.model = damaged
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, CheckpointCheckID.heading) == "Checkpoint 5 is damaged" && isOn(sheet, CheckpointCheckID.chooseAnother) && isOn(sheet, CheckpointCheckID.noCheck))
    // The three buttons fit in one row between the paddings.
    let choose = topFrame(try #require(find(sheet, CheckpointCheckID.chooseAnother)), in: sheet)
    let without = topFrame(try #require(find(sheet, CheckpointCheckID.noCheck)), in: sheet)
    let stop = topFrame(try #require(find(sheet, CheckpointCheckID.cancel)), in: sheet)
    #expect(abs(choose.maxX - (CheckpointCheckSheet.size.width - SheetLook.padding)) <= 0.5)
    #expect(abs(without.maxX - choose.minX + SheetLook.buttonGap) <= 0.5 && abs(stop.maxX - without.minX + SheetLook.buttonGap) <= 0.5)
    #expect(stop.minX >= SheetLook.padding - 0.5 && abs(stop.minY - choose.minY) <= 0.5 && abs(without.minY - choose.minY) <= 0.5)
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")
    let damagedShot = try shoot(sheet, size: CheckpointCheckSheet.size, as: "a41-damaged.png")
    #expect(close(Snapshotter.color(in: damagedShot, at: NSPoint(x: choose.minX + 3, y: choose.midY)), Theme.Color.text), "the main button")
    damaged.isWorking = true
    sheet.model = damaged
    #expect(!isOn(sheet, CheckpointCheckID.chooseAnother) && !isOn(sheet, CheckpointCheckID.noCheck) && isOn(sheet, CheckpointCheckID.cancel))
}

@MainActor @Test func a41_theLineAboveTheLoginTerminal() throws {
    let line = "Follow the login of Codex below, then close this tab."
    let bar = LoginTerminalBar(text: line)
    let size = NSSize(width: 900, height: Look.loginBarHeight)
    let window = host(bar, size: size)
    _ = window
    #expect(text(bar, LoginTerminalBarID.text) == line && textColor(bar, LoginTerminalBarID.text) == Theme.Color.soft && find(bar, LoginTerminalBarID.text)?.toolTip == line)
    let label = topFrame(try #require(find(bar, LoginTerminalBarID.text)), in: bar)
    #expect(abs(label.minX - Look.loginBarPaddingX) <= 0.5 && abs(label.midY - size.height / 2) <= 1)
    let png = try shoot(bar, size: size, as: "a41-login-bar.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 4, y: 4)), Theme.Color.surface))
    bar.text = "Run `claude` here and log in, then close this tab."
    #expect(text(bar, LoginTerminalBarID.text) == "Run `claude` here and log in, then close this tab.")
}
