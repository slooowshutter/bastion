import BastionKit

extension NeedsYouApproval {
    typealias Recent = @MainActor (
        NeedsYouAsk, NeedsYouApproval, @escaping @MainActor () -> Bool
    ) -> PhoneAgentTurnsSource?

    /// The displayed question and the recorded calls have independent lifetimes.
    /// A later request in the same chat cannot inherit this sheet.
    @MainActor func recentSource(
        for ask: NeedsYouAsk, in home: PhoneHomeValues, model: PhoneModel, controls: PhoneAgentControls,
        displayed: @escaping @MainActor () -> Bool
    ) -> PhoneAgentTurnsSource? {
        let ref = target.chat
        let rows = home.rows.filter { $0.recordID == ref.recordID && $0.workspace.id == target.workspaceID }
        guard rows.count == 1, let row = rows.first, row.fromSyncedHost,
              row.recordID.utf8.elementsEqual(ref.recordID.utf8),
              row.workspace.id.utf8.elementsEqual(target.workspaceID.utf8),
              row.projectID.utf8.elementsEqual(target.projectID.utf8),
              target.createdMs > 0, target.lastSeq > 0, target.lastSeq < UInt64.max,
              displayed(), NeedsYouCommandTarget.current(ask, model: model) == target,
              !(model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID)
        else { return nil }

        let details = controls.details(in: home)
        let candidates = details.agents(row).filter { $0.chat.id == ref.chatID }
        guard candidates.count == 1, let agent = candidates.first?.target, agent.start == nil,
              agent.chat.created == target.createdMs, agent.id.chatID.utf8.elementsEqual(ref.chatID.utf8),
              agent.pairing.utf8.elementsEqual(target.hostID.utf8), agent.connection == target.connection,
              let family = PhoneAgentFamily(agent, in: details),
              let access = controls.toolAccess(family.id, in: home, selected: { [weak model] in
                  guard let model, displayed() else { return false }
                  return NeedsYouCommandTarget.current(ask, model: model) == target
              })
        else { return nil }
        return controls.recordedTurns(access)
    }
}
