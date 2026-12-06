import AppKit
import BastionKit

// Card A3000 (CONTRACTS-30.md 2.3 and 10.1). The fixture's Chief
// (`BastionApp --fixture --chief`): a host in memory on the fixture's Home
// Mac that holds the sample of `ChiefSamples` and answers the nine commands
// of part 30 at once, as an engine would (`ChiefSampleHost`, in BastionKit,
// which the iPhone's fixture host uses too). What a command changes is
// folded as the events of a `host` stream are (`WorkStore.reduce`), so every
// view of the window that reads its hosts sees it.
//
// It is off until `attachChiefSample`: the fixture window of every other
// flag shows a host that knows no Chief, as before part 30. On, the host has
// the three actions, the three items and the three plans, and no home yet:
// the first `open_chief` (or the first level raised) makes Chief's project
// with its two threads.

@MainActor
final class ChiefFixture {
    /// The host that knows Chief: the fixture's Home Mac.
    let hostID: String
    /// The fixture's moment, the one of `DockWindowController.dashboardSampleNow`.
    let nowMs: UInt64
    private(set) var host: ChiefSampleHost
    /// What the host published so far, folded as an app folds it.
    private(set) var chief = ChiefState()
    /// False until `attach`: the hosts go through unchanged, and no command is answered.
    private(set) var isOn = false
    /// Called after a command changed the sample: the window draws again.
    var onChange: (@MainActor () -> Void)?

    /// `work`: what the fixture's host holds, for its organization and the workspaces whose level can change.
    init(hostID: String, work: WorkState, nowMs: UInt64 = ChiefSamples.nowMs) {
        self.hostID = hostID
        self.nowMs = nowMs
        host = ChiefSampleHost(nowMs: nowMs, organizationID: work.organizations.first?.organizationID ?? "", workspaces: work.workspaces)
    }

    /// Turns the sample on. Once; again changes nothing.
    func attach() {
        guard !isOn else { return }
        isOn = true
        chief = host.state
        onChange?()
    }

    /// The fixture's hosts with Chief's sample on its host: `chief` of its work, the level and the thread of each
    /// workspace, and once it has a home Chief's project, its workspace and its threads. Off: `hosts` as they are.
    func hosts(_ hosts: [WorkHost]) -> [WorkHost] {
        guard isOn else { return hosts }
        return hosts.map { item in item.chip.id == hostID ? WorkHost(chip: item.chip, work: merged(item.work)) : item }
    }

    private func merged(_ base: WorkState) -> WorkState {
        var work = base
        work.chief = chief
        // Only the two fields of part 30: what another sample did to a workspace stays.
        let kept = Dictionary(host.workspaces.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
        for index in work.workspaces.indices {
            guard let workspace = kept[work.workspaces[index].workspaceID] else { continue }
            work.workspaces[index].level = workspace.level
            work.workspaces[index].chiefThreadID = workspace.chiefThreadID
        }
        guard host.home != nil else { return work }
        // Through the store, so its lists keep their order.
        for event in [.projectUpserted(host.project), .workspaceUpserted(host.workspace)] + host.threads.map({ BNHostEvent.OneOf_Event.chatUpserted($0) }) {
            var message = BNHostMessage()
            message.hostEvent.event = event
            WorkStore.reduce(&work, message)
        }
        return work
    }

    /// The answer of an engine of part 30 to `command` on `hostID`. `nil` while the sample is off, for another host
    /// and for a command of another part: the fixture's other hosts answer those.
    func answer(_ command: BNCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer? {
        guard isOn, hostID == self.hostID, let answer = host.answer(command, nowMs: nowMs) else { return nil }
        var folded = WorkState()
        folded.chief = chief
        for event in answer.events {
            var message = BNHostMessage()
            message.hostEvent.event = event
            WorkStore.reduce(&folded, message)
        }
        chief = folded.chief
        // The home has its own field in a snapshot; here the sample's host says it.
        chief.home = host.home
        if !answer.events.isEmpty { onChange?() }
        if case .error(let error) = answer.result { return .failure(DashboardCommandFailure(error.message)) }
        return .success(answer.result)
    }
}

extension DockWindowController {
    /// `--chief`: the fixture's Home Mac knows Chief, with the sample of `ChiefSamples`. Nothing in a window with
    /// no fixture (the app's). Once; again changes nothing.
    public func attachChiefSample() {
        chiefSample?.attach()
    }

    /// `--chief`: Chief's sample, and Chief's place in front.
    public func showChiefSample() {
        attachChiefSample()
        showChief(nil)
    }
}
