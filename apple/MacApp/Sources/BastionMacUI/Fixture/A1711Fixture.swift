import AppKit
import BastionKit

// Card A1711. The stage of each workspace on the fixture's dock window, for the
// pictures (`BastionApp --fixture --stage [state]`): the progress the engine
// (card E1712, CONTRACTS-17.md 7) would keep for the fixture's eleven
// workspaces, in every stage, one of them Idle past `IDLE_AMBER_AFTER`. The
// list shows each one's chip; "Standings tie-break", the workspace of the chat
// in front, is in the state's stage, with its line above the chat. The two
// archived workspaces keep a progress, as one can after an archive until the
// app connects again: neither shows it. Sample texts only: no host, no tool.
//
//   in-review       (the default) In review, 4 left, the next line of the agent that waits on the owner
//   idea            an Idea with nothing done yet: "Idea" alone
//   building        Building while an agent works
//   ready-for-pr    Ready for PR, idle for 10 min
//   ready-to-merge  Ready to merge: only the owner's merge is left, in the accent
//   merged          Merged: nothing left
//   closed          Closed: the PR was closed with no merge
//   idle            Ready for PR, idle for 2 h 10 min: in amber
//   popover         in-review, its rows open under the line
//   checks          In review with a check that fails, the preview that builds and a review that waits, its rows open
//   reading         before git was read: the rows that need it are not known, its rows open
//   none            no progress yet for Standings tie-break: no line, no chip on its row

extension DockWindowController {
    /// The states of `showStageSample`, the default first.
    static let stageStates = [
        "in-review", "idea", "building", "ready-for-pr", "ready-to-merge", "merged", "closed", "idle", "popover", "checks", "reading", "none",
    ]

    /// The word after `--stage` in `arguments`, "in-review" with none; `nil` without the flag.
    static func stageChoice(_ arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "--stage") else { return nil }
        let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        return next.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "in-review"
    }

    /// `--stage [state]` in `arguments` shows that state; without the flag nothing changes.
    func showA1711Samples(_ arguments: [String]) {
        guard let state = Self.stageChoice(arguments) else { return }
        showStageSample(state)
    }

    /// The window in the state `state` of `stageStates` ("in-review" when `nil`), at `now`.
    func showStageSample(_ state: String?, now: Date = Date()) {
        let word = state ?? "in-review"
        guard Self.stageStates.contains(word), let chat, let work, let workShell else {
            NSLog("Bastion: no sample of a stage %@: %@", word, Self.stageStates.joined(separator: ", "))
            return
        }
        let progress = A1711Sample.progress(front: word, now: now)
        // The hosts of the work and of the chat carry the progress, as the host's snapshot would.
        let workHosts = work.hosts
        work.hosts = { A1711Sample.adding(progress, to: workHosts()) }
        let chatHosts = chat.hosts
        chat.hosts = { A1711Sample.adding(progress, to: chatHosts()) }
        workShell.render()
        chat.render()
        let clock: @MainActor () -> Date = { now }
        // The list and the line, from the same progress, at the sample's moment.
        let state = work.hosts().first { $0.chip.id == Fixture.workHostID }?.work
        if let list = (workShell.view.list as? WorkPanelView)?.list {
            list.now = clock
            list.progress = WorkspaceStages.shown(in: state)
            list.refreshStages()
        }
        let pane = chat.pane
        pane.now = clock
        pane.progress = WorkspaceStages.progress(ofWorkspace: Fixture.chatWorkspaceID, in: state)
        root.layoutSubtreeIfNeeded()
        if A1711Sample.opens(word) { pane.toggleStagePopover(animated: false) }
    }
}

/// The sample of card A1711.
enum A1711Sample {
    static let pull = "https://github.com/fitfight/fitfight/pull/"

    /// True for the states whose rows are open.
    static func opens(_ state: String) -> Bool {
        ["popover", "checks", "reading"].contains(state)
    }

    /// `hosts` with the sample's progress on Home Mac.
    static func adding(_ progress: [String: BNWorkspaceProgress], to hosts: [WorkHost]) -> [WorkHost] {
        hosts.map { host in
            guard host.chip.id == Fixture.workHostID else { return host }
            var work = host.work
            work.progress = progress
            return WorkHost(chip: host.chip, work: work)
        }
    }

    /// The progress of the fixture's workspaces at `now`, "Standings tie-break" in the stage of `front`.
    static func progress(front: String, now: Date) -> [String: BNWorkspaceProgress] {
        let nowMs = WorkspaceStages.ms(now)
        let merge = row("merge", .notDone, .you, "Merge it")
        let noPR = row("pr_open", .notDone, .agent, "No PR yet")
        let working = row("agent_done", .notDone, .agent, "An agent is working")
        var list: [BNWorkspaceProgress] = [
            progress(
                "ws-ide-rebuild", .building, .working, next: "next: the agent finishes",
                left: [working, row("committed", .notDone, .agent, "4 files not committed"), done("questions"), noPR, merge], nowMs: nowMs),
            progress(
                "ws-voice-calls", .readyForPr, .idle, next: "next: open the PR", left: [done("agent_done"), done("committed"), done("questions"), noPR, merge],
                idle: 130, nowMs: nowMs),
            progress(
                "ws-strava", .building, .working, next: "next: the agent finishes",
                left: [working, row("committed", .notDone, .agent, "2 files not committed"), done("questions"), noPR, merge], nowMs: nowMs),
            progress("ws-f1", .idea, .idle, next: "", left: [done("agent_done"), done("committed"), done("questions")], idle: 25, nowMs: nowMs),
            progress(
                "ws-scaleway", .building, .idle, next: "next: commit and push",
                left: [done("agent_done"), row("committed", .notDone, .agent, "3 files not committed"), done("questions"), noPR, merge], idle: 190,
                nowMs: nowMs),
            progress(
                "ws-admin", .inReview, .you, next: "next: you test the three charts of the admin page",
                left: [
                    done("agent_done"), done("committed"), done("questions"), done("pr_open", url: pull + "449"), done("ci", url: pull + "449"),
                    done("preview", url: "https://fitfight-git-admin-charts.vercel.app"),
                    row("tested", .notDone, .you, "1 of 1 to test", url: pull + "449"), done("up_to_date", url: pull + "449"),
                    row("merge", .notDone, .you, "Merge it", url: pull + "449"),
                ], nowMs: nowMs),
            progress(
                "ws-images", .closed, .nobody, next: "next: open the PR",
                left: [done("agent_done"), done("committed"), done("questions"), row("pr_open", .notDone, .agent, "No PR yet", url: pull + "448"), merge],
                nowMs: nowMs),
            progress(
                "ws-glossary", .readyToMerge, .you, next: "next: you merge",
                left: [
                    done("agent_done"), done("committed"), done("questions"), done("pr_open", url: pull + "446"), done("ci", url: pull + "446"),
                    done("up_to_date", url: pull + "446"), row("merge", .notDone, .you, "Merge it", url: pull + "446"),
                ], nowMs: nowMs),
            progress(
                "ws-cap", .inReview, .github, next: "next: checks run",
                left: [
                    done("agent_done"), done("committed"), done("questions"), done("pr_open", url: pull + "451"),
                    row("ci", .notDone, .github, "3 checks run", url: pull + "451"),
                    done("preview", url: "https://fitfight-git-remove-member-cap.vercel.app"), done("up_to_date", url: pull + "451"),
                    row("merge", .notDone, .you, "Merge it", url: pull + "451"),
                ], nowMs: nowMs),
            progress(
                "ws-blend", .merged, .nobody, next: "",
                left: [
                    done("agent_done"), done("committed"), done("questions"), done("pr_open", url: pull + "440"), done("ci", url: pull + "440"),
                    done("merge", url: pull + "440"),
                ], nowMs: nowMs),
            // Archived: a progress that lingers until the app connects again, never shown.
            progress("ws-onboarding", .readyToMerge, .you, next: "next: you merge", left: [merge], nowMs: nowMs),
            progress("ws-push-tokens", .building, .idle, next: "next: commit and push", left: [merge], idle: 600, nowMs: nowMs),
        ]
        if let standings = standings(front, nowMs: nowMs) { list.append(standings) }
        return Dictionary(list.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// "Standings tie-break" in the state `front`; `nil` for "none".
    private static func standings(_ front: String, nowMs: UInt64) -> BNWorkspaceProgress? {
        let id = Fixture.chatWorkspaceID
        let pr = pull + "452"
        let preview = "https://fitfight-git-standings-tie-break.vercel.app"
        let open = [done("agent_done"), done("committed"), done("questions")]
        let reading = "Reading git…"
        switch front {
        case "none":
            return nil
        case "idea":
            return progress(id, .idea, .idle, next: "", left: open, idle: 20, nowMs: nowMs)
        case "building":
            return progress(
                id, .building, .working, next: "next: the agent finishes",
                left: [
                    row("agent_done", .notDone, .agent, "An agent is working"), row("committed", .notDone, .agent, "3 files not committed"),
                    done("questions"), row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it"),
                ], nowMs: nowMs)
        case "ready-for-pr", "idle":
            return progress(
                id, .readyForPr, .idle, next: "next: open the PR",
                left: open + [row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it")], idle: front == "idle" ? 130 : 10,
                nowMs: nowMs)
        case "ready-to-merge":
            return progress(
                id, .readyToMerge, .you, next: "next: you merge",
                left: open + [
                    done("pr_open", url: pr), done("ci", url: pr), done("preview", url: preview), done("tested", url: pr), done("up_to_date", url: pr),
                    row("merge", .notDone, .you, "Merge it", url: pr),
                ], nowMs: nowMs)
        case "merged":
            return progress(
                id, .merged, .nobody, next: "",
                left: open + [
                    done("pr_open", url: pr), done("ci", url: pr), done("preview", url: preview), done("tested", url: pr), done("merge", url: pr),
                ], nowMs: nowMs)
        case "closed":
            return progress(
                id, .closed, .nobody, next: "next: open the PR",
                left: open + [row("pr_open", .notDone, .agent, "No PR yet", url: pr), row("merge", .notDone, .you, "Merge it", url: pr)], nowMs: nowMs)
        case "checks":
            return progress(
                id, .inReview, .idle, next: "next: fix 1 check",
                left: open + [
                    done("pr_open", url: pr),
                    row("ci", .notDone, .agent, "1 check fails: lint", url: "https://github.com/fitfight/fitfight/actions/runs/9120418841"),
                    row("preview", .notDone, .github, "The preview builds", url: preview), row("tested", .notDone, .you, "1 of 1 to test", url: pr),
                    row("reviews", .notDone, .github, "Waits for a review", url: pr), done("up_to_date", url: pr),
                    row("merge", .notDone, .you, "Merge it", url: pr),
                ], idle: 12, nowMs: nowMs)
        case "reading":
            return progress(
                id, .building, .idle, next: "",
                left: [
                    done("agent_done"), row("committed", .unknown, .unspecified, reading), done("questions"), row("pr_open", .unknown, .unspecified, reading),
                    row("ci", .unknown, .unspecified, reading), row("preview", .unknown, .unspecified, reading),
                    row("reviews", .unknown, .unspecified, reading), row("up_to_date", .unknown, .unspecified, reading),
                    row("merge", .unknown, .unspecified, reading),
                ], idle: 2, nowMs: nowMs)
        default:
            // In review: the chat in front waits on the owner's approval, so the agent is not done and an approval waits.
            return progress(
                id, .inReview, .you, next: "next: the agent finishes",
                left: [
                    row("agent_done", .notDone, .agent, "An agent is working"), done("committed"), row("questions", .notDone, .you, "1 approval waits"),
                    done("pr_open", url: pr), done("ci", url: pr), done("preview", url: preview), row("tested", .notDone, .you, "1 of 1 to test", url: pr),
                    done("up_to_date", url: pr), row("merge", .notDone, .you, "Merge it", url: pr),
                ], nowMs: nowMs)
        }
    }

    private static func row(_ id: String, _ state: BNLeftState, _ who: BNLeftWho, _ text: String, url: String = "") -> BNLeftRow {
        var row = BNLeftRow()
        row.id = id
        row.state = state
        row.who = who
        row.text = text
        row.url = url
        return row
    }

    private static func done(_ id: String, url: String = "") -> BNLeftRow {
        var row = BNLeftRow()
        row.id = id
        row.state = .done
        row.url = url
        return row
    }

    private static func progress(
        _ workspaceID: String, _ stage: BNWorkspaceStage, _ waits: BNWaitsOn, next: String, left: [BNLeftRow], idle minutes: UInt64 = 0,
        nowMs: UInt64
    ) -> BNWorkspaceProgress {
        var progress = BNWorkspaceProgress()
        progress.workspaceID = workspaceID
        progress.stage = stage
        progress.waitsOn = waits
        progress.left = left
        progress.next = next
        progress.idleSinceMs = waits == .idle ? nowMs - min(nowMs, minutes * 60_000) : 0
        progress.updatedMs = nowMs
        return progress
    }
}
