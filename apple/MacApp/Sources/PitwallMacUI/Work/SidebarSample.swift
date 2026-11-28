import AppKit
import PitwallKit

// Part 22, card A2205 (CONTRACTS-22.md 5.3). The lines the fixture's workspaces add and remove, for the Sidebar's
// pictures: the web's sample (`testing-ui/app/shared/data.ts`) for the workspaces of the same names, on top of card
// A1711's stages (`A1711Sample`), as the engine would send them in each workspace's progress (CONTRACTS-22.md 3.2
// rule 4). Sample numbers only: no host, no git.

enum SidebarSample {
    /// Added and removed, by workspace.
    static let lines: [String: (added: UInt32, removed: UInt32)] = [
        Fixture.chatWorkspaceID: (26, 2), "ws-ide-rebuild": (61, 3), "ws-voice-calls": (595, 5), "ws-strava": (90, 7), "ws-f1": (5630, 0),
        "ws-scaleway": (64, 2), "ws-admin": (86, 6), "ws-images": (43, 3), "ws-glossary": (4087, 10), "ws-cap": (65, 9),
        "ws-blend": (2793, 6),
    ]

    /// `hosts` with the sample's lines in the progress of Home Mac's workspaces. A workspace with no progress gets
    /// none: its lines come with its progress.
    static func adding(to hosts: [WorkHost]) -> [WorkHost] {
        hosts.map { host in
            guard host.chip.id == Fixture.workHostID else { return host }
            var work = host.work
            for (id, counts) in lines {
                guard var progress = work.progress[id] else { continue }
                progress.linesAdded = counts.added
                progress.linesRemoved = counts.removed
                work.progress[id] = progress
            }
            return WorkHost(chip: host.chip, work: work)
        }
    }
}

extension DockWindowController {
    /// The fixture's window with the stages of card A1711's state `stage` ("building" puts Standings tie-break in
    /// progress, as the web's picture has it) and the sample's lines.
    public func showSidebarSample(stage: String = "building", now: Date = Date()) {
        showStageSample(stage, now: now)
        guard let work, let workShell else { return }
        let hosts = work.hosts
        work.hosts = { SidebarSample.adding(to: hosts()) }
        workShell.render()
        root.layoutSubtreeIfNeeded()
    }
}
