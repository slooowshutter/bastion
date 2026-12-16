import BastionKit
import Foundation

/// A host reports the beginning of a turn, not how long the model has been computing.
struct DashboardRunningTurn: Equatable {
    let start: Date
    let measured: Date
    let elapsed: String

    init?(_ chat: BNChat, now: Date, offset: TimeInterval?) {
        guard let offset, offset.isFinite else { return nil }
        let hostNow = now.addingTimeInterval(offset)
        guard let date = chat.runningTurnStart(hostNow: hostNow),
              let ms = UInt64(exactly: (hostNow.timeIntervalSince1970 * 1000).rounded(.down)),
              ms >= chat.turnStartedMs else { return nil }
        measured = now
        start = date.addingTimeInterval(-offset)
        elapsed = ChatRows.duration(ms - chat.turnStartedMs)
    }

    var label: String { "Turn started \(elapsed) ago · Includes waits" }

    func fraction(from beginning: Date, to now: Date) -> CGFloat {
        guard beginning < now, start < now else { return 0 }
        return min(1, now.timeIntervalSince(start) / now.timeIntervalSince(beginning))
    }

    @MainActor static func readings(_ agents: [DashboardAgent], in model: DashboardModel) -> [String: Self] {
        let active = agents.filter { $0.status == .running }
        guard !active.isEmpty, let app = model.registeredApp(), model.owner?.chat === app.chat else { return [:] }
        // A short turn can start and finish between the Dashboard's minute ticks.
        let now = model.clock()
        let targets = DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)
        let groups = Dictionary(grouping: active, by: \.hostID)
        var readings: [String: Self] = [:]
        for fact in app.machineFacts {
            guard let listed = groups[fact.id], let host = DashboardMachinesSource.readyHost(fact, in: app),
                  let offset = host.verifiedClockOffset, host.state.epoch != nil else { continue }
            let records = Dictionary(grouping: host.work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for agent in listed {
                guard let target = model.destination(for: agent), targets[agent.id] == target,
                      target.connection == ObjectIdentifier(host.connection),
                      target.shown.hostID == fact.id, target.shown.workspaceID == agent.workspaceID,
                      let space = spaces[agent.workspaceID]?.first, space.createdMs > 0,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                      let chat = records[agent.id]?.first, target.matches(chat), chat.createdMs >= space.createdMs,
                      !chat.hasRetry, !app.chat.isBehind(ofChat: agent.id, onHost: fact.id) else { continue }
                if let held = app.chat.heldState(ofChat: agent.id, onHost: fact.id) {
                    guard target.matches(held.chat), held.sessionState == .running, held.approvals.isEmpty,
                          held.retry == nil, held.lastSeq == chat.lastSeq else { continue }
                }
                readings[agent.id] = Self(chat, now: now, offset: offset)
            }
        }
        return readings
    }
}
