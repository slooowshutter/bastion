import BastionKit
import Foundation
import Observation

/// The live root owns only text left behind by a dismissed editor. Opening
/// another editor consumes that text, so a later send has no copy to revive.
@MainActor @Observable
final class PhoneChatDrafts {
    typealias Route = PhoneAttachmentTarget.Route

    struct Target: Equatable {
        let source: PhoneChoices.Source
        let device: String
        let workspaceCreated: UInt64
        let projectID: String
        let projectCreated: UInt64
        let organization: String
        let parent: String
    }

    struct Visit {
        let target: Target
        let id = UUID()
        let files: PhoneAttachmentTarget
    }

    private struct Entry {
        let target: Target
        let editor: UUID?
        var text: String?
        weak var dictation: Dictation?
    }

    private let model: PhoneModel
    private var entries: [Route: Entry] = [:]

    init(_ model: PhoneModel) { self.model = model }

    private func resolve(_ route: Route) -> Target? {
        guard let source = model.choiceSource(route.chatID, on: route.recordID), source.created > 0,
              source.route.workspaceID.utf8.elementsEqual(route.workspaceID.utf8),
              let host = model.hosts.first(where: { $0.id == route.recordID }), !host.record.deviceID.isEmpty,
              model.hosts.count(where: { $0.record.firstHostID == source.machine.hostID }) == 1,
              let chat = host.work.chats.first(where: { $0.chatID == route.chatID }),
              host.work.workspaces.count(where: { $0.workspaceID == route.workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(route.workspaceID.utf8) }),
              space.createdMs > 0, space.state == .ready, !host.work.isChiefWorkspace(route.workspaceID),
              !space.projectID.isEmpty, host.work.projects.count(where: { $0.projectID == space.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID.utf8.elementsEqual(space.projectID.utf8) }),
              !project.chief else { return nil }
        return Target(source: source, device: host.record.deviceID, workspaceCreated: space.createdMs,
                      projectID: project.projectID, projectCreated: project.createdMs, organization: project.organizationID,
                      parent: chat.parentChatID)
    }

    func target(_ values: ChatValues, files: PhoneAttachmentTarget) -> Target? {
        let route = files.route
        guard !values.thread, !values.catchingUp, values.connected, values.hostRow == nil,
              values.recordID == route.recordID, values.workspace.id == route.workspaceID, values.chatID == route.chatID,
              !model.chatCatchingUp, model.chatRecordID == route.recordID, let watch = model.chat?.state.chat,
              watch.workspaceID.utf8.elementsEqual(route.workspaceID.utf8),
              watch.chatID.utf8.elementsEqual(route.chatID.utf8), let target = resolve(route),
              watch.createdMs == target.source.created, watch.parentChatID == target.parent,
              Data(watch.agent.utf8) == target.source.agent, values.projectID == target.projectID,
              UInt64(exactly: values.workspace.created) == target.workspaceCreated else { return nil }
        return target
    }

    func open(_ visit: Visit) -> String? {
        let route = visit.files.route
        guard resolve(route) == visit.target else { return nil }
        let previous = entries.updateValue(Entry(target: visit.target, editor: visit.id, text: nil), forKey: route)
        guard previous?.target == visit.target, let text = previous?.text, !text.isEmpty else { return nil }
        return text
    }

    private func owns(_ visit: Visit) -> Bool {
        let route = visit.files.route
        return entries[route]?.editor == visit.id && entries[route]?.target == visit.target && resolve(route) == visit.target
    }

    func isEditing(_ visit: Visit) -> Bool {
        owns(visit) && entries[visit.files.route]?.text == nil
    }

    /// Once the field leaves the screen, keep applying the shared dictation's
    /// tail edits to this visit's draft. Reopening consumes it and revokes us.
    func dictate(_ visit: Visit, on dictation: Dictation, field: DictationTarget,
                 start: @MainActor (DictationTarget) -> Void) {
        let route = visit.files.route
        guard !dictation.isRunning, isEditing(visit) else { return }
        entries[route]?.dictation = dictation
        start(DictationTarget(read: { [weak self] in
            guard let self, self.owns(visit) else { return "" }
            return self.entries[route]?.text ?? field.read()
        }, write: { [weak self] text in
            guard let self, self.owns(visit) else { return }
            if self.entries[route]?.text != nil { self.entries[route]?.text = text }
            else { field.write(text) }
        }))
        dictation.onIdle { [weak self] in
            guard let self, self.entries[route]?.editor == visit.id else { return }
            self.entries[route]?.dictation = nil
            // An error keeps the original text and the words received so far.
            if let text = self.entries[route]?.text { self.leave(visit, text: text) }
        }
    }

    func handOff(_ visit: Visit, text: String) -> Bool {
        let route = visit.files.route
        guard isEditing(visit), let dictation = entries[route]?.dictation else { return false }
        // Empty is meaningful here. The first words may arrive after Done.
        entries[route]?.text = text
        dictation.finish()
        return true
    }

    func leave(_ visit: Visit, text: String?) {
        let route = visit.files.route
        // Navigation can present the new editor before removing the old one.
        guard entries[route]?.editor == visit.id, entries[route]?.text == nil || entries[route]?.dictation == nil else { return }
        guard let text, !text.isEmpty, resolve(route) == visit.target else {
            entries[route] = nil
            return
        }
        entries[route] = Entry(target: visit.target, editor: nil, text: text)
    }

    var expired: Set<Route> {
        Set(entries.compactMap { route, entry in resolve(route) == entry.target ? nil : route })
    }

    func removeExpired() {
        for route in expired { entries[route] = nil }
    }
}
