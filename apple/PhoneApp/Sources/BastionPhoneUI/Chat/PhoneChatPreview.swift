import BastionKit
import Foundation

extension PhoneChatTab {
    /// Store the instant on the phone's clock so the sheet can age every tab without watching its session.
    static func activity(of chat: BNChat, clock: PhoneModel.HostClock) -> Date? {
        let ms = chat.activeMs > 0 ? chat.activeMs : chat.createdMs
        return ms == 0 ? nil : Date(timeIntervalSince1970: Double(ms) / 1000 - clock.offset)
    }

    func age(at now: Date) -> String? {
        activity.map { PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince($0)))) }
    }

    /// The host list has no message text. Only the current session can supply a preview, from the same
    /// visible blocks as the chat. Never use raw events, tool output, approvals or a folded Chief wake.
    static func preview(in blocks: [PhoneChatEntry]) -> String? {
        func text(_ runs: [PhoneRun]) -> String {
            runs.map { run in
                switch run {
                case .plain(let text), .bold(let text), .code(let text), .link(let text, _): text
                case .file(let name, let line): "\(name):\(line)"
                }
            }.joined()
        }
        for entry in blocks.reversed() {
            let value: String
            switch entry.block {
            case .agentText(let runs): value = text(runs)
            case .agentList(let items): value = items.last.map(text) ?? ""
            case .owner(_, let message): value = message
            case .authored(let prompt) where prompt.events.isEmpty: value = prompt.parts.first?.text ?? ""
            case .authored, .tool, .approval, .turnEnd: continue
            }
            let line = value.drop(while: \.isWhitespace).prefix { !$0.isNewline }
            if !line.isEmpty { return line.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

extension PhoneRoot {
    /// The optional counts belong to this record and branch. Closing Ship leaves a cached Git snapshot,
    /// so prefer a live watch and use workspace progress when it is the only source.
    static func chatChips(of model: PhoneModel, _ key: PhoneGitKey, values: ChatValues) -> (
        ship: PhoneShipEntry?, counts: PhoneShipTrack.Changes?
    ) {
        guard !values.thread, values.recordID == key.recordID, values.workspace.id == key.workspaceID,
            let host = model.hosts.first(where: { $0.id == key.recordID }), !host.work.isChiefWorkspace(key.workspaceID)
        else { return (nil, nil) }
        let progress = host.work.progress[key.workspaceID].flatMap { $0.workspaceID == key.workspaceID ? $0 : nil }
        let watched = model.gitWatchers[key] == nil ? nil : model.gits[key]
        let git = watched?.state
        var ship = shipEntry(of: model, key)
        // Keep the entry during a disconnect so dismissing the sheet still balances its Git watch.
        guard PhoneChangesEntry.available(key, on: model.hosts), watched?.ended == nil,
            git == nil || (!values.workspace.branch.isEmpty && git?.branch == values.workspace.branch) else {
            ship?.summary = PhoneShip.summary(git: nil, stage: nil)
            return (ship, nil)
        }
        let stage = chatStage(on: model.hosts, key, values: values, git: git) == nil ? nil : progress?.stage
        ship?.summary = PhoneShip.summary(git: git?.prError.isEmpty == true ? git : nil, stage: stage)
        if let git, git.hasLinesAdded, git.hasLinesRemoved {
            return (ship, .init(added: Int(git.linesAdded), removed: Int(git.linesRemoved)))
        }
        if let progress, progress.hasLinesAdded, progress.hasLinesRemoved {
            return (ship, .init(added: Int(progress.linesAdded), removed: Int(progress.linesRemoved)))
        }
        return (ship, nil)
    }
}
