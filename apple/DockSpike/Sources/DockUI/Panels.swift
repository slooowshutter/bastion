import Foundation
import DockModel

/// A panel of the spike: a tab with a title, maybe a count or a host after
/// it, and a placeholder of a few lines in place of the real panel.
public struct Panel: Sendable {
    public enum Kind: Sendable {
        /// Chats and files: the work, lit (`work`).
        case work
        /// The tools around the work, which sit back in the frame.
        case tool
        /// A terminal: a tool with a monospaced title.
        case terminal
    }

    public let id: String
    public let title: String
    public let aside: String?
    public let kind: Kind
    public let lines: [String]
}

/// The panels of the web's sample workspace, "Standings tie-break".
public enum Panels {
    public static let all: [Panel] = [
        Panel(id: "workspaces", title: "Workspaces", aside: nil, kind: .tool, lines: ["Standings tie-break", "Conductor IDE rebuild", "Voice agent call architecture", "Strava TOS workaround", "F1 realtime dashboard"]),
        Panel(id: "chat:tie-break", title: "Tie-break rule", aside: nil, kind: .work, lines: ["Two people with 9,000 steps both show #1, but the next person shows #2.", "It should be 1, 1, 3. And when two people tie, sort them the same way every time.", "Fixed. competitionRank now counts only the people above you, then adds one."]),
        Panel(id: "chat:review", title: "Review before merge", aside: nil, kind: .work, lines: ["Review the diff before I open the PR. Only real bugs.", "1 real issue, 1 note."]),
        Panel(id: "chat:badge", title: "Tie badge copy", aside: nil, kind: .work, lines: ["Write the copy of the tie badge: short, and the same on the phone."]),
        Panel(id: "file:score-fight.ts", title: "score-fight.ts", aside: nil, kind: .work, lines: ["web/lib/scoring/score-fight.ts", "export function competitionRank(value: number, values: number[]): number"]),
        Panel(id: "changes", title: "Changes", aside: "3", kind: .tool, lines: ["score-fight.ts  web/lib/scoring  +12 −3", "score-fight.test.ts  web/lib/scoring  +18 −0", "route.ts  web/app/api/v1/fights/[id]/standings  +2 −1"]),
        Panel(id: "files", title: "Files", aside: nil, kind: .tool, lines: ["web", "web/lib/scoring", "web/app/api/v1/fights"]),
        Panel(id: "checks", title: "Checks", aside: "3/5", kind: .tool, lines: ["Lint passed", "Unit tests passed", "Build passed", "E2E running", "Deploy preview waiting"]),
        Panel(id: "search", title: "Search", aside: nil, kind: .tool, lines: ["Search the files of this workspace."]),
        Panel(id: "term:tests", title: "tests", aside: "Home Mac", kind: .terminal, lines: ["✔ ties sort by user id (0.88ms)", "✔ goal is hit at exactly the goal (0.10ms)", "ℹ tests 14", "ℹ pass 14"]),
        Panel(id: "term:zsh", title: "zsh", aside: "This Mac", kind: .terminal, lines: ["standings-tie-break ❯ git status --short", " M web/lib/scoring/score-fight.ts"]),
    ]

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// The panel `id`. A saved layout may name one this build does not have:
    /// it shows as a tab with its id for a title.
    public static func named(_ id: String) -> Panel {
        byID[id] ?? Panel(id: id, title: id, aside: nil, kind: .tool, lines: [])
    }

    /// The default layout of these panels in a dock whose inside is `size`.
    public static func standard(size: CGSize, gap: Double) -> Layout {
        .standard(
            left: ["workspaces"],
            middle: ["chat:tie-break", "chat:review", "chat:badge", "file:score-fight.ts"],
            right: ["changes", "files", "checks", "search"],
            bottom: ["term:tests", "term:zsh"],
            size: size, gap: gap)
    }
}
