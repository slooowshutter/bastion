import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A1711 (CONTRACTS-17.md 9): the stage of a workspace as a chip
// after its name in the list (grey, the accent for Ready to merge, amber for an
// Idle workspace past IDLE_AMBER_AFTER), its `next` line as the row's tooltip,
// the line above its chat ("In review · 3 left · next: …", "Idea" alone for an
// idea with nothing left), and the rows of "left before merge" that a click on
// the line opens, each with its mark, who does it and its link. Nothing shows
// before the first progress, nor for an archived workspace. The line and the
// rows are tried on the fixture's dock window; no window comes on the screen.

// MARK: - Samples

private func a1711Row(_ id: String, _ state: BNLeftState, _ who: BNLeftWho = .unspecified, _ text: String = "", url: String = "") -> BNLeftRow {
    var row = BNLeftRow()
    row.id = id
    row.state = state
    row.who = who
    row.text = text
    row.url = url
    return row
}

private func a1711Progress(
    _ id: String, _ stage: BNWorkspaceStage, _ waits: BNWaitsOn = .you, next: String = "", left: [BNLeftRow] = [], idleSinceMs: UInt64 = 0
) -> BNWorkspaceProgress {
    var progress = BNWorkspaceProgress()
    progress.workspaceID = id
    progress.stage = stage
    progress.waitsOn = waits
    progress.next = next
    progress.left = left
    progress.idleSinceMs = idleSinceMs
    return progress
}

private func a1711Workspace(_ id: String, _ state: BNWorkspaceState) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.name = id
    workspace.state = state
    return workspace
}

/// 25 Nov 2026, 12:00 UTC.
private let a1711Now = Date(timeIntervalSince1970: 1_795_608_000)
private let a1711NowMs = UInt64(1_795_608_000_000)

/// The three rows of an idea, all done.
private let a1711IdeaRows = [a1711Row("agent_done", .done), a1711Row("committed", .done), a1711Row("questions", .done)]

/// A light theme of the owner's own: graphite with light colors (no theme of the app is light), as card A1712's.
@MainActor
private func a1711LightStyle(_ defaults: UserDefaults) -> StyleModel {
    let style = StyleModel(defaults: defaults)
    style.select("graphite")
    style.setCustom(
        ThemeCustom(colors: [
            .window: RGB(red: 233, green: 230, blue: 223), .sheet: RGB(red: 246, green: 244, blue: 239), .raised: RGB(red: 255, green: 255, blue: 255),
            .text: RGB(red: 31, green: 30, blue: 27), .soft: RGB(red: 110, green: 106, blue: 98), .accent: RGB(red: 61, green: 111, blue: 180),
        ]), for: "graphite")
    return style
}

/// True when the two colors are the same in sRGB.
private func a1711Same(_ a: NSColor?, _ b: NSColor) -> Bool {
    guard let a = a?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) < 0.004 && abs(a.greenComponent - b.greenComponent) < 0.004
        && abs(a.blueComponent - b.blueComponent) < 0.004 && abs(a.alphaComponent - b.alphaComponent) < 0.004
}

@MainActor
@Suite(.serialized)
struct A1711StageTests {
    // MARK: The words

    @Test func a1711_theChipOfEachStage_greyTheAccentForReadyToMergeAndAmberForALateIdle() {
        let words: [(BNWorkspaceStage, String)] = [
            (.idea, "Idea"), (.building, "Building"), (.readyForPr, "Ready for PR"), (.inReview, "In review"), (.readyToMerge, "Ready to merge"),
            (.merged, "Merged"), (.closed, "Closed"),
        ]
        for (stage, word) in words {
            let chip = StageChip.of(a1711Progress("w", stage), now: a1711Now)
            #expect(chip?.word == word)
            #expect(chip?.tone == (stage == .readyToMerge ? .ready : .plain), "\(word)")
        }
        // No progress yet, or a stage this build does not know: no chip.
        #expect(StageChip.of(nil, now: a1711Now) == nil)
        #expect(StageChip.of(a1711Progress("w", .unspecified), now: a1711Now) == nil)
        #expect(StageChip.of(a1711Progress("w", .UNRECOGNIZED(9)), now: a1711Now) == nil)

        // Idle: grey until IDLE_AMBER_AFTER, amber from then.
        let hour = UInt64(Limits.idleAmberAfter * 1000)
        let fresh = a1711Progress("w", .readyForPr, .idle, idleSinceMs: a1711NowMs - hour + 60_000)
        #expect(StageChip.of(fresh, now: a1711Now)?.tone == .plain)
        #expect(StageChip.of(fresh, now: a1711Now.addingTimeInterval(60))?.tone == .late)
        #expect(StageChip.of(fresh, now: a1711Now.addingTimeInterval(60))?.spoken == "Ready for PR, idle")
        // Only Idle turns amber: a workspace that waits on the owner for hours does not.
        let you = a1711Progress("w", .inReview, .you, idleSinceMs: a1711NowMs - 10 * hour)
        #expect(StageChip.of(you, now: a1711Now)?.tone == .plain)
        // When it turns amber.
        #expect(WorkspaceStages.lateAt(fresh, now: a1711Now) == a1711Now.addingTimeInterval(60))
        #expect(WorkspaceStages.lateAt(fresh, now: a1711Now.addingTimeInterval(61)) == nil, "amber already")
        #expect(WorkspaceStages.lateAt(you, now: a1711Now) == nil)
        #expect(WorkspaceStages.nextLate([you, fresh], now: a1711Now) == a1711Now.addingTimeInterval(60))
        // A clock out of any sense never traps.
        #expect(WorkspaceStages.ms(Date(timeIntervalSince1970: -5)) == 0)
        #expect(WorkspaceStages.ms(.distantFuture) > 0)
    }

    @Test func a1711_theLineAboveTheChat_stageLeftAndNext_nothingLeft_andAnIdeaAlone() {
        let review = a1711Progress(
            "w", .inReview, next: "next: you test /signup",
            left: [
                a1711Row("agent_done", .done), a1711Row("pr_open", .done), a1711Row("tested", .notDone, .you, "1 of 2 to test"),
                a1711Row("reviews", .notDone, .github, "Waits for a review"), a1711Row("merge", .notDone, .you, "Merge it"),
            ])
        #expect(WorkspaceStages.line(review) == "In review · 3 left · next: you test /signup")
        // An unknown row is never a tick: it counts as left.
        let reading = a1711Progress("w", .building, .idle, left: a1711IdeaRows + [a1711Row("pr_open", .unknown, .unspecified, "Reading git…")])
        #expect(WorkspaceStages.line(reading) == "Building · 1 left")
        let merged = a1711Progress("w", .merged, .nobody, left: a1711IdeaRows + [a1711Row("merge", .done)])
        #expect(WorkspaceStages.line(merged) == "Merged · nothing left")
        // An idea has three rows and no next: its stage alone, not "nothing left".
        #expect(WorkspaceStages.line(a1711Progress("w", .idea, .idle, left: a1711IdeaRows)) == "Idea")
        let busy = a1711Progress(
            "w", .idea, .working, next: "next: the agent finishes",
            left: [a1711Row("agent_done", .notDone, .agent, "An agent is working"), a1711Row("committed", .done), a1711Row("questions", .done)])
        #expect(WorkspaceStages.line(busy) == "Idea · 1 left · next: the agent finishes")
        #expect(WorkspaceStages.line(a1711Progress("w", .unspecified)) == "")
    }

    @Test func a1711_theRowsOfThePopover_aMarkForEachState_whoDoesIt_andTheirLink() {
        // The marks of CONTRACTS-17.md 9.2.
        #expect(WorkspaceStages.mark(of: a1711Row("ci", .done)) == .ok)
        #expect(WorkspaceStages.mark(of: a1711Row("ci", .notDone, .github, "3 checks run")) == .run)
        #expect(WorkspaceStages.mark(of: a1711Row("ci", .notDone, .agent, "2 checks fail: lint, test")) == .fail)
        #expect(WorkspaceStages.mark(of: a1711Row("preview", .notDone, .agent, "The preview failed")) == .fail)
        #expect(WorkspaceStages.mark(of: a1711Row("committed", .notDone, .agent, "3 files not committed")) == .pending)
        #expect(WorkspaceStages.mark(of: a1711Row("tested", .notDone, .you, "1 of 3 to test")) == .pending)
        #expect(WorkspaceStages.mark(of: a1711Row("pr_open", .unknown, .unspecified, "Reading git…")) == .warn)
        // Who does it, only while it is left.
        #expect(WorkspaceStages.who(of: a1711Row("tested", .notDone, .you)) == "you")
        #expect(WorkspaceStages.who(of: a1711Row("committed", .notDone, .agent)) == "the agent")
        #expect(WorkspaceStages.who(of: a1711Row("ci", .notDone, .github)) == "GitHub")
        #expect(WorkspaceStages.who(of: a1711Row("ci", .done)) == "")
        #expect(WorkspaceStages.who(of: a1711Row("ci", .unknown, .unspecified, "Reading git…")) == "")
        // A link is a full http(s) address.
        let pull = "https://github.com/fitfight/fitfight/pull/452"
        #expect(WorkspaceStages.link(of: a1711Row("pr_open", .done, url: pull))?.absoluteString == pull)
        #expect(WorkspaceStages.link(of: a1711Row("preview", .done, url: "http://localhost:3000")) != nil)
        #expect(WorkspaceStages.link(of: a1711Row("tested", .notDone, url: "/signup")) == nil)
        #expect(WorkspaceStages.link(of: a1711Row("tested", .notDone, url: "javascript:alert(1)")) == nil)
        #expect(WorkspaceStages.link(of: a1711Row("tested", .notDone)) == nil)
        // Every row of 7.2 has its name; a row this build does not know shows its words.
        let names = ["agent_done", "committed", "questions", "pr_open", "ci", "preview", "tested", "reviews", "up_to_date", "merge"]
            .map { WorkspaceStages.name(of: a1711Row($0, .done)) }
        #expect(Set(names).count == 10 && !names.contains { $0.contains("_") })
        #expect(WorkspaceStages.name(of: a1711Row("ship_level", .notDone, .you, "Say yes to ship")) == "Say yes to ship")
        #expect(WorkspaceStages.name(of: a1711Row("ship_level", .done)) == "ship level")
    }

    @Test func a1711_onlyAListedWorkspaceThatIsSetUpAndNotArchivedShowsAStage() {
        var work = WorkState()
        let states: [(String, BNWorkspaceState)] = [
            ("ready", .ready), ("moving", .moving), ("creating", .creating), ("failed", .failed), ("archiving", .archiving),
            ("archived", .archived), ("restoring", .restoring), ("moved", .moved),
        ]
        work.workspaces = states.map { a1711Workspace($0.0, $0.1) }
        for (id, _) in states + [("gone", .ready)] { work.progress[id] = a1711Progress(id, .building) }
        #expect(Set(WorkspaceStages.shown(in: work).keys) == ["ready", "moving"])
        #expect(WorkspaceStages.progress(ofWorkspace: "ready", in: work)?.workspaceID == "ready")
        #expect(WorkspaceStages.progress(ofWorkspace: "archived", in: work) == nil, "a progress lingers after an archive until the app connects")
        #expect(WorkspaceStages.progress(ofWorkspace: "gone", in: work) == nil, "a progress alone never shows")
        #expect(WorkspaceStages.shown(in: nil).isEmpty)
    }

    // MARK: The list

    @Test func a1711_theRowShowsItsChipAfterItsName_itsTooltipIsTheNextLine_andItsDotStays() throws {
        defer { Theme.style = Theme.defaultStyle }
        let rows = [
            WorkspaceRow(id: "w-review", name: "Standings tie-break", branch: "b1", status: .ready, detail: "", portBase: 41000),
            WorkspaceRow(id: "w-merge", name: "Glossary", branch: "b2", status: .ready, detail: "", portBase: 41010),
            WorkspaceRow(id: "w-idle", name: "Voice agent call architecture with a name far too long for its row", branch: "b3", status: .ready,
                detail: "", portBase: 41020),
            WorkspaceRow(id: "w-none", name: "No progress yet", branch: "b4", status: .ready, detail: "", portBase: 41030),
        ]
        let sections = [OrganizationSection(id: "o1", name: "Fitfight", projects: [ProjectSection(id: "p1", name: "fitfight", isGit: true, rows: rows)])]
        let view = WorkspaceListView(sections: sections, selectedWorkspaceID: "w-review")
        var clock = a1711Now
        view.now = { clock }
        view.agentDots = ["w-review": .needsYou]
        let size = NSSize(width: WorkMetric.panelWidth, height: 360)
        let window = host(view, size: size)
        defer { window.close() }
        let hour = UInt64(Limits.idleAmberAfter * 1000)
        view.progress = [
            "w-review": a1711Progress("w-review", .inReview, .you, next: "next: you test the ranks of a tied fight"),
            "w-merge": a1711Progress("w-merge", .readyToMerge, .you, next: "next: you merge"),
            "w-idle": a1711Progress("w-idle", .readyForPr, .idle, next: "next: open the PR", idleSinceMs: a1711NowMs - hour + 120_000),
        ]
        view.layoutSubtreeIfNeeded()

        // The chip right after the name, on its line, inside the row.
        for id in ["w-review", "w-merge", "w-idle"] {
            let chip = try #require(find(view, StageID.chip(id)) as? StageChipView)
            let name = topFrame(try #require(find(view, WorkID.rowName(id))), in: view)
            let box = topFrame(chip, in: view)
            let row = topFrame(try #require(find(view, WorkID.row(id))), in: view)
            #expect(abs(box.minX - (name.maxX + Theme.Stage.chipGap)) < 0.5, "\(id): after the name")
            #expect(abs(box.midY - name.midY) <= 1, "\(id): on the name's line")
            #expect(box.maxX <= row.maxX - Theme.List.rowPaddingX + 0.5 && box.height == Theme.List.chipHeight)
            #expect(chip.field.stringValue == chip.chip.word && chip.width >= fittedSize(chip.field).width + 2 * Theme.List.chipPaddingX)
        }
        // A long name gives way and fades; the chip stays whole.
        let longName = try #require(find(view, WorkID.rowName("w-idle")) as? FadingLabel)
        #expect(longName.fades)
        // The tones: grey, the accent for Ready to merge.
        let review = try #require(find(view, StageID.chip("w-review")) as? StageChipView)
        #expect(review.field.stringValue == "In review" && a1711Same(review.field.textColor, Theme.List.mute))
        let merge = try #require(find(view, StageID.chip("w-merge")) as? StageChipView)
        #expect(merge.field.stringValue == "Ready to merge" && a1711Same(merge.field.textColor, Theme.style.accent.color()))
        let idle = try #require(find(view, StageID.chip("w-idle")) as? StageChipView)
        #expect(idle.chip.tone == .plain, "idle for 58 minutes")

        // The tooltip is the next line, under the name; the row says its stage.
        #expect(find(view, WorkID.row("w-review"))?.toolTip == "Standings tie-break\nnext: you test the ranks of a tied fight")
        #expect(find(view, WorkID.row("w-review"))?.accessibilityLabel() == "Standings tie-break, In review, needs you")
        // The dot of who it waits on stays the agent's.
        #expect(find(view, WorkID.mark("w-review")) != nil)
        // No progress: no chip, the tooltip of before.
        #expect(find(view, StageID.chip("w-none")) == nil)
        #expect(find(view, WorkID.row("w-none"))?.toolTip == "No progress yet")
        try Snapshotter.png(of: view, size: size).write(to: shotsDir.appendingPathComponent("a1711-list-rows.png"))

        // Two minutes later the Idle row is amber, with no event: the list is drawn again then.
        #expect(view.lateAt == a1711Now.addingTimeInterval(120))
        clock = a1711Now.addingTimeInterval(121)
        view.refreshStages()
        view.layoutSubtreeIfNeeded()
        let late = try #require(find(view, StageID.chip("w-idle")) as? StageChipView)
        #expect(late.chip.tone == .late && a1711Same(late.field.textColor, Theme.Color.amber))
        #expect(find(view, WorkID.row("w-idle"))?.accessibilityLabel()?.contains("Ready for PR, idle") == true)
        #expect(view.lateAt == nil)

        // The progress goes (an archive): the chips go.
        view.progress = [:]
        view.layoutSubtreeIfNeeded()
        #expect(findAll(view, prefix: "stage.chip.").isEmpty)
        #expect(find(view, WorkID.row("w-review"))?.toolTip == "Standings tie-break")
    }

    // MARK: Above the chat

    @Test func a1711_theLineAboveTheChat_inTheColumn_overTheList_withStartedByUnderIt_andNoneBeforeTheFirstProgress() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer {
            window.close()
            Theme.style = Theme.defaultStyle
        }
        let chat = try #require(window.chat)
        window.showStageSample("in-review", now: a1711Now)
        let pane = chat.pane
        window.root.layoutSubtreeIfNeeded()

        #expect(isShown(pane, StageID.line))
        #expect(text(pane, StageID.lineText) == "In review · 4 left · next: the agent finishes")
        let line = topFrame(try #require(find(pane, StageID.line)), in: pane)
        let words = topFrame(try #require(find(pane, StageID.lineText)), in: pane)
        let list = topFrame(pane.list, in: pane)
        #expect(list.minY >= line.maxY, "the list starts under the line")
        let column = min(Theme.Chat.columnWidth, pane.bounds.width)
        let left = ((pane.bounds.width - column) / 2).rounded() + Theme.Chat.sidePadding
        #expect(abs(words.minX - left) < 1, "its words in the column of the list")
        #expect(line.minY >= 0 && line.height == Theme.Stage.lineHeight)
        // The stage word in medium, the rest quiet.
        let field = try #require(find(pane, StageID.lineText) as? NSTextField)
        let head = field.attributedStringValue.attributes(at: 0, effectiveRange: nil)
        let tail = field.attributedStringValue.attributes(at: field.attributedStringValue.length - 1, effectiveRange: nil)
        #expect(a1711Same(head[.foregroundColor] as? NSColor, Theme.Color.text) && a1711Same(tail[.foregroundColor] as? NSColor, Theme.Color.soft))
        // The selected row of the list has the same stage.
        let workList = try #require((window.workShell?.view.list as? WorkPanelView)?.list)
        #expect((find(workList, StageID.chip(Fixture.chatWorkspaceID)) as? StageChipView)?.chip.word == "In review")
        // The archived workspaces keep a progress in the sample: neither shows it.
        #expect(workList.progress["ws-onboarding"] == nil && workList.progress["ws-push-tokens"] == nil)
        #expect(workList.progress.count == 11)

        // A nested chat: "Started by" under the line, the list under both.
        pane.parent = ParentLink(title: "Tie-break rule", chatID: "c1")
        pane.layoutSubtreeIfNeeded()
        let started = topFrame(try #require(find(pane, ChatShellID.parent)), in: pane)
        #expect(started.minY >= line.maxY && topFrame(pane.list, in: pane).minY >= started.maxY)
        pane.parent = nil

        // Each stage says its line; an idea with nothing left says "Idea" alone.
        let lines = [
            "idea": "Idea", "building": "Building · 4 left · next: the agent finishes", "ready-for-pr": "Ready for PR · 2 left · next: open the PR",
            "ready-to-merge": "Ready to merge · 1 left · next: you merge", "merged": "Merged · nothing left",
            "closed": "Closed · 2 left · next: open the PR",
        ]
        for (state, words) in lines {
            window.showStageSample(state, now: a1711Now)
            window.root.layoutSubtreeIfNeeded()
            #expect(text(chat.pane, StageID.lineText) == words, "\(state)")
            // With room in the column, the words are never cut.
            let shown = try #require(find(chat.pane, StageID.lineText) as? NSTextField)
            #expect(shown.frame.width >= fittedSize(shown).width - 0.5, "\(state): \(shown.frame.width) for \(fittedSize(shown).width)")
        }
        // Ready to merge in the accent; Idle past an hour in amber.
        window.showStageSample("ready-to-merge", now: a1711Now)
        let ready = try #require(find(chat.pane, StageID.lineText) as? NSTextField)
        #expect(a1711Same(ready.attributedStringValue.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor, Theme.style.accent.color()))
        window.showStageSample("idle", now: a1711Now)
        let idle = try #require(find(chat.pane, StageID.lineText) as? NSTextField)
        #expect(a1711Same(idle.attributedStringValue.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor, Theme.Color.amber))

        // No progress yet: no line, and the list starts at the top again.
        window.showStageSample("none", now: a1711Now)
        window.root.layoutSubtreeIfNeeded()
        #expect(find(chat.pane, StageID.line) == nil)
        #expect(topFrame(chat.pane.list, in: chat.pane).minY == 0)
        #expect(find(workList, StageID.chip(Fixture.chatWorkspaceID)) == nil)
    }

    @Test func a1711_anIdleLineTurnsAmberOnTime() throws {
        let pane = ChatPaneView()
        let window = host(pane, size: NSSize(width: 900, height: 600))
        defer { window.close() }
        var clock = a1711Now
        pane.now = { clock }
        pane.progress = a1711Progress(
            "w", .readyForPr, .idle, next: "next: open the PR", left: a1711IdeaRows + [a1711Row("pr_open", .notDone, .agent, "No PR yet")],
            idleSinceMs: a1711NowMs - 50 * 60_000)
        let field = try #require(find(pane, StageID.lineText) as? NSTextField)
        #expect(a1711Same(field.attributedStringValue.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor, Theme.Color.text))
        #expect(pane.stageLateAt == a1711Now.addingTimeInterval(600))
        // The same progress ten minutes later: the timer shows the line again, amber.
        clock = a1711Now.addingTimeInterval(601)
        pane.progress = nil
        pane.progress = a1711Progress(
            "w", .readyForPr, .idle, next: "next: open the PR", left: a1711IdeaRows + [a1711Row("pr_open", .notDone, .agent, "No PR yet")],
            idleSinceMs: a1711NowMs - 50 * 60_000)
        #expect(a1711Same(field.attributedStringValue.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor, Theme.Color.amber))
        #expect(pane.stageLateAt == nil)
    }

    // MARK: The popover

    @Test func a1711_aClickOnTheLineOpensItsRows_eachWithItsMarkWhoAndLink_andTheyFollowTheProgress() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer {
            window.close()
            Theme.style = Theme.defaultStyle
        }
        let chat = try #require(window.chat)
        window.showStageSample("checks", now: a1711Now)
        let pane = chat.pane
        var opened: [URL] = []
        pane.openLink = { opened.append($0) }
        let root = window.root
        root.layoutSubtreeIfNeeded()
        #expect(text(pane, StageID.lineText) == "In review · 5 left · next: fix 1 check")

        // Open: over the window, under the line, its left on the line's words.
        let popover = try #require(pane.stagePopover)
        #expect(popover.superview === root && find(root, StageID.popover) === popover)
        #expect((find(pane, StageID.line) as? StageLineButton)?.isOpen == true)
        let card = popover.card.convert(popover.card.cardRect, to: root)
        let line = try #require(find(pane, StageID.line))
        let lineFrame = line.convert(line.bounds, to: root)
        #expect(card.minY >= lineFrame.maxY && card.minY - lineFrame.maxY <= Theme.Stage.popoverGap + 1)
        #expect(abs(card.minX - lineFrame.minX) < 1 && card.width == Theme.Stage.popoverWidth)
        #expect(card.maxY <= root.bounds.maxY)

        // The title, who has the ball, and every row in the engine's order.
        #expect(text(root, StageID.popoverTitle) == "Left before merge")
        #expect(text(root, StageID.popoverWaits) == "Idle for 12 min")
        let ids = popover.card.rows.map(\.row.id)
        #expect(ids == ["agent_done", "committed", "questions", "pr_open", "ci", "preview", "tested", "reviews", "up_to_date", "merge"])
        // Each row's mark, as VoiceOver reads it.
        func mark(_ id: String) -> String? {
            find(root, StageID.row(id))?.subviews.first { $0 is DialogMark || $0 is StepPendingMark }?.accessibilityLabel()
        }
        #expect(mark("committed") == "Committed and pushed: Passed")
        #expect(mark("ci") == "CI checks: Failed")
        #expect(mark("preview") == "Preview deploy: Running")
        #expect(mark("tested") == "Tested by you: Waiting")
        #expect(mark("merge") == "Merged: Waiting")
        // The words of a row that is left, who does it; a done row has neither.
        #expect(text(root, StageID.rowText("ci")) == "1 check fails: lint")
        #expect(text(root, StageID.rowWho("ci")) == "the agent")
        #expect(text(root, StageID.rowWho("preview")) == "GitHub" && text(root, StageID.rowWho("reviews")) == "GitHub")
        #expect(text(root, StageID.rowWho("tested")) == "you" && text(root, StageID.rowWho("merge")) == "you")
        #expect(find(root, StageID.rowWho("committed")) == nil && find(root, StageID.rowText("committed")) == nil)
        // Every row fits its card: its words, who does it and its link, none over another.
        for row in popover.card.rows {
            let frame = row.convert(row.bounds, to: root)
            #expect(card.contains(frame), "\(row.row.id)")
            if let who = find(row, StageID.rowWho(row.row.id)), let link = find(row, StageID.rowLink(row.row.id)) {
                #expect(who.frame.maxX <= link.frame.minX, "\(row.row.id)")
            }
            if let who = find(row, StageID.rowWho(row.row.id)) {
                #expect(try #require(find(row, StageID.rowName(row.row.id))).frame.maxX <= who.frame.minX, "\(row.row.id)")
            }
        }
        // A link opens its address; a row with none has no button.
        #expect(press(root, StageID.rowLink("ci")))
        #expect(press(root, StageID.rowLink("pr_open")))
        #expect(opened.map(\.absoluteString) == ["https://github.com/fitfight/fitfight/actions/runs/9120418841", "https://github.com/fitfight/fitfight/pull/452"])
        #expect(find(root, StageID.rowLink("committed")) == nil)
        try Snapshotter.png(of: root, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a1711-popover-test.png"))

        // A newer progress: the open rows follow it.
        var fixed = try #require(pane.progress)
        fixed.left[4].state = .done
        fixed.left[4].who = .unspecified
        fixed.left[4].text = ""
        fixed.next = "next: the preview builds"
        fixed.waitsOn = .github
        pane.progress = fixed
        #expect(pane.stagePopover === popover)
        #expect(mark("ci") == "CI checks: Passed")
        #expect(text(root, StageID.popoverWaits) == "Waits on GitHub")
        #expect(text(pane, StageID.lineText) == "In review · 4 left · next: the preview builds")

        // A second click closes them; a third opens them again.
        #expect(press(pane, StageID.line))
        #expect(pane.stagePopover == nil && (find(pane, StageID.line) as? StageLineButton)?.isOpen == false)
        #expect(press(pane, StageID.line))
        #expect(pane.stagePopover != nil)
        // The progress goes (the workspace was archived): the line and its rows go.
        pane.progress = nil
        root.layoutSubtreeIfNeeded()
        #expect(pane.stagePopover == nil && find(pane, StageID.line) == nil)
        #expect(find(root, StageID.popover) == nil)
    }

    @Test func a1711_beforeGitIsReadItsRowsAreNotKnown_neverTicked() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer {
            window.close()
            Theme.style = Theme.defaultStyle
        }
        let chat = try #require(window.chat)
        window.showStageSample("reading", now: a1711Now)
        let root = window.root
        #expect(text(chat.pane, StageID.lineText) == "Building · 7 left")
        let unknown = ["committed", "pr_open", "ci", "preview", "reviews", "up_to_date", "merge"]
        for id in unknown {
            let mark = find(root, StageID.row(id))?.subviews.first { $0 is DialogMark }
            #expect(mark?.accessibilityLabel()?.hasSuffix(": Optional, not found") == true, "\(id): the warning mark")
            #expect(text(root, StageID.rowText(id)) == "Reading git…")
        }
    }

    // MARK: The wiring

    @Test func a1711_theWorkAndTheChatGiveTheListAndTheLineTheProgressOfTheirHost_andNoneOnceTheWorkspaceIsArchived() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer {
            window.close()
            Theme.style = Theme.defaultStyle
        }
        let chat = try #require(window.chat)
        let work = try #require(window.work)
        let shell = try #require(window.workShell)
        let list = try #require((shell.view.list as? WorkPanelView)?.list)
        #expect(list.progress.isEmpty && chat.pane.progress == nil, "the fixture's host sends no progress")

        // The host's snapshot brings the progress: the controllers give it to the list and to the line.
        var progress = A1711Sample.progress(front: "in-review", now: a1711Now)
        var archived = false
        let workHosts = work.hosts
        let chatHosts = chat.hosts
        let host: @MainActor ([WorkHost]) -> [WorkHost] = { hosts in
            A1711Sample.adding(progress, to: hosts).map { host in
                guard archived, host.chip.id == Fixture.workHostID else { return host }
                var state = host.work
                for index in state.workspaces.indices where state.workspaces[index].workspaceID == Fixture.chatWorkspaceID {
                    state.workspaces[index].state = .archived
                }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        work.hosts = { host(workHosts()) }
        chat.hosts = { host(chatHosts()) }
        shell.render()
        chat.render()
        #expect(list.progress.count == 11, "the eleven listed workspaces; the two archived ones keep theirs unseen")
        #expect(chat.pane.progress?.workspaceID == Fixture.chatWorkspaceID)
        #expect(text(chat.pane, StageID.lineText) == "In review · 4 left · next: the agent finishes")

        // A newer progress: both follow at the next render.
        progress[Fixture.chatWorkspaceID] = A1711Sample.progress(front: "ready-to-merge", now: a1711Now)[Fixture.chatWorkspaceID]
        shell.render()
        chat.render()
        #expect(text(chat.pane, StageID.lineText) == "Ready to merge · 1 left · next: you merge")
        #expect((find(list, StageID.chip(Fixture.chatWorkspaceID)) as? StageChipView)?.chip.word == "Ready to merge")

        // Archived while its progress lingers: no stage anywhere.
        archived = true
        shell.render()
        chat.render()
        #expect(list.progress[Fixture.chatWorkspaceID] == nil && find(list, StageID.chip(Fixture.chatWorkspaceID)) == nil)
        #expect(chat.pane.progress == nil && find(chat.pane, StageID.line) == nil)
    }

    // MARK: The fixture and its pictures

    @Test func a1711_theFixtureFlag() {
        #expect(DockWindowController.stageChoice(["BastionApp", "--fixture", "--stage", "idea"]) == "idea")
        #expect(DockWindowController.stageChoice(["BastionApp", "--fixture", "--stage"]) == "in-review")
        #expect(DockWindowController.stageChoice(["BastionApp", "--fixture", "--stage", "--screenshot", "x.png"]) == "in-review")
        #expect(DockWindowController.stageChoice(["BastionApp", "--fixture"]) == nil)
        #expect(DockWindowController.stageStates.first == "in-review")
    }

    @Test func a1711_picturesOfEachStageAndOfThePopover_inGraphiteAndALightTheme() throws {
        var pictures: [String: Data] = [:]
        defer { Theme.style = Theme.defaultStyle }
        for theme in ["graphite", "light"] {
            for state in DockWindowController.stageStates {
                let suite = "bastion.test.a1711.\(UUID().uuidString)"
                let defaults = try #require(UserDefaults(suiteName: suite))
                defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
                let style: StyleModel
                if theme == "light" {
                    style = a1711LightStyle(defaults)
                } else {
                    style = StyleModel(defaults: defaults)
                    style.select(theme)
                }
                let window = try Fixture.dockWindow(style: style)
                window.window?.setContentSize(Theme.Metric.referenceSize)
                window.showStageSample(state)
                let content = try #require(window.window?.contentView)
                content.layoutSubtreeIfNeeded()
                let png = try Snapshotter.png(of: content, size: Theme.Metric.referenceSize)
                try png.write(to: shotsDir.appendingPathComponent("a1711-\(theme)-\(state).png"))
                pictures["\(theme)-\(state)"] = png
                window.close()
            }
        }
        // Each state draws a window of its own.
        #expect(Set(pictures.values).count == pictures.count)
    }
}
