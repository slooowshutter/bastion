import AppKit
import PitwallKit

// Card A1712. The sample of "Needs you" for `PitwallApp --fixture --dashboard
// needs-you`: the progress the engine (card E1712) would keep for the
// fixture's eleven workspaces (CONTRACTS-17.md 7), their test items as
// `.context/review.json` would give them, the ports of their dev servers, a
// workspace whose setup failed, and a machine that needs an update. Its
// buttons are answered as a host would answer them, after a moment, in memory;
// a link opens nothing (the fixture has no browser to open). `--needs-you
// <what>` puts one in front for a picture:
//
//   --needs-you test      the test of "Admin charts", whose dev server listens: "Open /admin"
//   --needs-you start     the test of "Group image sizes", where nothing listens: "Start the dev server"
//   --needs-you address   the test of "50+ people challenge", a full address of its preview
//   --needs-you note      the test of "Admin charts" with its "Does not work" open and a note typed
//   --needs-you sending   the test of "Admin charts" answered "Works", pinned in front with "Sending…"
//   --needs-you todo      the setup of "Stripe webhooks" that failed, with "Try again"
//   --needs-you update    Work Mac, which needs an update
//   --needs-you stages    the list from its foot, where "Workspaces by stage" is

enum A1712Fixture {
    /// The flag of the picture's choice.
    static let flag = "--needs-you"
    /// The sample's workspace whose setup failed: it is not in the fixture's list of workspaces.
    static let failedWorkspaceID = "ws-stripe"
    /// The sample's machine that needs an update.
    static let staleMachineID = "work"
    /// How long the sample's host takes to answer, so "Sending…" shows.
    static let answerDelay: Duration = .milliseconds(700)

    /// The fixture's moment, in ms (`DockWindowController.dashboardSampleNow`).
    @MainActor static var nowMs: UInt64 { UInt64(DockWindowController.dashboardSampleNow.timeIntervalSince1970 * 1000) }

    /// The word after `--needs-you` in `arguments`, unless it is another flag.
    static func choice(_ arguments: [String] = CommandLine.arguments) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else { return nil }
        return arguments[index + 1]
    }

    /// What the sample's host keeps of the answers it got.
    @MainActor
    final class Host {
        /// By test key.
        var answers: [String: PWTestAnswer] = [:]
        var retried: Set<String> = []
    }

    /// The sample's source on the fixture window's work: its hosts with their progress, answered in memory.
    @MainActor
    static func source(work: WorkController) -> NeedsYouWorkSource {
        let host = Host()
        return NeedsYouWorkSource(
            hosts: { [weak work] in Self.hosts(work?.hosts() ?? [], host: host) },
            machines: {
                [
                    NeedsYouMachine(id: Fixture.workHostID, name: "Home Mac", needsUpdate: false, reason: ""),
                    NeedsYouMachine(id: staleMachineID, name: "Work Mac", needsUpdate: true, reason: "Update Bastion on Work Mac."),
                ]
            },
            ports: { _, workspaceID in Self.ports(workspaceID) },
            run: { hostID, command in
                try? await Task.sleep(for: Self.answerDelay)
                switch command {
                case .answerTestItem(let answer): host.answers[NeedsYouKey.test(hostID, answer.workspaceID, answer.itemID)] = answer.answer
                case .retryWorkspace(let retry): host.retried.insert(retry.workspaceID)
                default: return "the sample's host takes only an answer to a test, or a try again"
                }
                return nil
            },
            openWorkspace: { [weak work] hostID, workspaceID in work?.show(workspaceID: workspaceID, onHost: hostID) })
    }

    /// The fixture's hosts with the sample: on Home Mac, the progress of each workspace with the answers given, and the
    /// workspace whose setup failed (setting up again once it was tried again).
    @MainActor
    static func hosts(_ hosts: [WorkHost], host: Host) -> [WorkHost] {
        hosts.map { item in
            guard item.chip.id == Fixture.workHostID else { return item }
            var work = item.work
            var answered = 0
            work.progress = Self.progress(nowMs: Self.nowMs).mapValues { progress in
                var progress = progress
                for index in progress.tests.indices {
                    guard let answer = host.answers[NeedsYouKey.test(item.chip.id, progress.workspaceID, progress.tests[index].id)] else { continue }
                    progress.tests[index].answer = answer
                    answered += 1
                }
                return progress
            }
            // A newer progress for each answer, as the engine publishes one.
            for key in work.progress.keys { work.progress[key]?.updatedMs += UInt64(answered) }
            var failed = PWWorkspace()
            failed.workspaceID = failedWorkspaceID
            failed.projectID = "p-fitfight"
            failed.name = "Stripe webhooks"
            failed.branch = "bern/stripe-webhooks"
            failed.createdMs = 12
            if host.retried.contains(failedWorkspaceID) {
                failed.state = .creating
                failed.step = .copy
            } else {
                failed.state = .failed
                failed.step = .shared
                failed.error.message = "git tracks data/cache, so it cannot be a shared folder"
            }
            work.workspaces.append(failed)
            return WorkHost(chip: item.chip, work: work)
        }
    }

    /// The ports that listen in the sample's workspaces: the dev servers of "Standings tie-break" and "Admin charts"
    /// (the first port of each one's block); nothing in "Group image sizes".
    static func ports(_ workspaceID: String) -> [PWListeningPort] {
        let ports: [String: UInt32] = ["ws-standings": 41010, "ws-admin": 41070]
        guard let number = ports[workspaceID] else { return [] }
        var port = PWListeningPort()
        port.port = number
        port.address = "127.0.0.1"
        port.command = "next-server"
        return [port]
    }

    /// Puts the picture's choice in front (or the list at its foot), before the page is first drawn.
    @MainActor
    static func show(_ choice: String?, in store: NeedsYouWork, model: DashboardModel) {
        let home = Fixture.workHostID
        let key: String
        switch choice {
        case "test", "note", "sending": key = NeedsYouKey.test(home, "ws-admin", "admin-charts")
        case "start": key = NeedsYouKey.test(home, "ws-images", "group-sizes")
        case "address": key = NeedsYouKey.test(home, "ws-cap", "member-cap")
        case "todo": key = NeedsYouKey.setup(home, failedWorkspaceID)
        case "update": key = NeedsYouKey.update(staleMachineID)
        case "stages":
            store.startsAtStages = true
            return
        default:
            return
        }
        model.needsYou.picked = key
        if choice == "note" { store.notes[key] = "The second chart stays empty when I choose Last 30 days." }
        if choice == "sending", let test = store.tests.first(where: { $0.id == key }) {
            store.showSending(.test(test), how: NeedsYouWork.how(.works, note: ""))
        }
    }

    // MARK: - The progress of the sample

    /// The progress of the fixture's workspaces at `nowMs`: five stages, each kind of "waits on", four test items.
    static func progress(nowMs: UInt64) -> [String: PWWorkspaceProgress] {
        let pull = "https://github.com/fitfight/fitfight/pull/"
        let working = row("agent_done", .notDone, .agent, "An agent is working")
        let finished = done("agent_done")
        let committed = done("committed")
        let questions = done("questions")
        let noPR = row("pr_open", .notDone, .agent, "No PR yet")
        let merge = row("merge", .notDone, .you, "Merge it")
        let list: [PWWorkspaceProgress] = [
            progress(
                "ws-standings", .inReview, .you, next: "next: the agent finishes",
                left: [
                    working, committed, row("questions", .notDone, .you, "1 approval waits"), done("pr_open", url: pull + "452"), done("ci"),
                    done("preview", url: "https://fitfight-git-standings-tie-break.vercel.app"), row("tested", .notDone, .you, "1 of 1 to test"),
                    done("up_to_date"), merge,
                ],
                tests: [
                    item(
                        "tied-fight", "Look at a tied fight: the ranks read 1, 1, 3", url: "/fights/42",
                        steps: [
                            "Open the fight 42: the seed made it with a tie.", "Two members share the first place, with the same score.",
                            "The next member is third, not second.",
                        ],
                        expect: "The ranks read 1, 1, 3, and the tie shows a small \"tied\" badge.")
                ], nowMs: nowMs),
            progress(
                "ws-ide-rebuild", .building, .working, next: "next: the agent finishes",
                left: [working, row("committed", .notDone, .agent, "4 files not committed"), questions, noPR, merge], nowMs: nowMs),
            progress(
                "ws-voice-calls", .readyForPr, .idle, next: "next: open the PR", left: [finished, committed, questions, noPR, merge], idle: 130,
                nowMs: nowMs),
            progress(
                "ws-strava", .building, .working, next: "next: the agent finishes",
                left: [working, row("committed", .notDone, .agent, "2 files not committed"), questions, noPR, merge], nowMs: nowMs),
            progress("ws-f1", .idea, .idle, next: "next: open the PR", left: [finished, committed, questions, noPR, merge], idle: 25, nowMs: nowMs),
            progress(
                "ws-scaleway", .building, .idle, next: "next: commit and push",
                left: [finished, row("committed", .notDone, .agent, "3 files not committed"), questions, noPR, merge], idle: 190, nowMs: nowMs),
            progress(
                "ws-admin", .inReview, .you, next: "next: you test Test the three charts of the admin page",
                left: [
                    finished, committed, questions, done("pr_open", url: pull + "449"), done("ci"), done("preview", url: "https://fitfight-git-admin-charts.vercel.app"),
                    row("tested", .notDone, .you, "1 of 1 to test"), done("up_to_date"), merge,
                ],
                tests: [
                    item(
                        "admin-charts", "Test the three charts of the admin page", url: "/admin",
                        steps: [
                            "Log in with the admin account of .env.local.", "The three charts show, each with its title and its last value.",
                            "Choose Last 30 days. The charts redraw without a jump.", "Point at a bar. A small card gives the day and the count.",
                        ],
                        expect: "Sign-ups, fights a day and active members, 30 bars each. The seed made 3 groups and 40 fights.")
                ], nowMs: nowMs),
            progress(
                "ws-images", .inReview, .you, next: "next: you test Upload a group picture and see its three sizes",
                left: [
                    finished, committed, questions, done("pr_open", url: pull + "448"), done("ci"), row("tested", .notDone, .you, "1 of 1 to test"),
                    done("up_to_date"), merge,
                ],
                tests: [
                    item(
                        "group-sizes", "Upload a group picture and see its three sizes", url: "/groups/new",
                        steps: [
                            "Log in with the test account of .env.local.", "Make a group and give it a picture heavier than 2 MB.",
                            "The group page shows it sharp, without a wait.", "Open the picture alone. Its address ends with 640.webp.",
                        ],
                        expect: "Three files are made at the upload: 160, 640 and 1,280 pixels wide.")
                ], nowMs: nowMs),
            progress(
                "ws-glossary", .readyToMerge, .you, next: "next: you merge",
                left: [finished, committed, questions, done("pr_open", url: pull + "446"), done("ci"), done("up_to_date"), merge], nowMs: nowMs),
            progress(
                "ws-cap", .inReview, .github, next: "next: checks run",
                left: [
                    finished, committed, questions, done("pr_open", url: pull + "451"), row("ci", .notDone, .github, "3 checks run"),
                    done("preview", url: "https://fitfight-git-remove-member-cap.vercel.app"), row("tested", .notDone, .you, "1 of 1 to test"),
                    done("up_to_date"), merge,
                ],
                tests: [
                    item(
                        "member-cap", "Add a 51st member to a challenge, on the preview",
                        url: "https://fitfight-git-remove-member-cap.vercel.app/challenges/7/members",
                        steps: [
                            "Open the challenge with 50 members.", "Invite one more, and accept the invite with the second test account.",
                            "The list shows 51 members, and no error.",
                        ],
                        expect: "No \"This challenge is full\". The count reads 51.")
                ], nowMs: nowMs),
            progress(
                "ws-blend", .building, .idle, next: "next: commit and push",
                left: [finished, row("committed", .notDone, .agent, "1 file not committed"), questions, noPR, merge], idle: 40, nowMs: nowMs),
        ]
        return Dictionary(list.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func row(_ id: String, _ state: PWLeftState, _ who: PWLeftWho, _ text: String, url: String = "") -> PWLeftRow {
        var row = PWLeftRow()
        row.id = id
        row.state = state
        row.who = who
        row.text = text
        row.url = url
        return row
    }

    private static func done(_ id: String, url: String = "") -> PWLeftRow {
        var row = PWLeftRow()
        row.id = id
        row.state = .done
        row.url = url
        return row
    }

    private static func item(_ id: String, _ title: String, url: String, steps: [String], expect: String) -> PWTestItem {
        var item = PWTestItem()
        item.id = id
        item.title = title
        item.url = url
        item.steps = steps
        item.expect = expect
        item.answer = .open
        return item
    }

    private static func progress(
        _ workspaceID: String, _ stage: PWWorkspaceStage, _ waits: PWWaitsOn, next: String, left: [PWLeftRow], tests: [PWTestItem] = [],
        idle minutes: UInt64 = 0, nowMs: UInt64
    ) -> PWWorkspaceProgress {
        var progress = PWWorkspaceProgress()
        progress.workspaceID = workspaceID
        progress.stage = stage
        progress.waitsOn = waits
        progress.left = left
        progress.next = next
        progress.tests = tests
        progress.idleSinceMs = waits == .idle ? nowMs - minutes * 60_000 : 0
        progress.updatedMs = nowMs
        return progress
    }
}
