import BastionKit
import Foundation

/// Keep just enough identity on an existing local confirmation to recognize the same test in progress.
struct NeedsYouTestReceipt: Hashable, Sendable {
    struct Scope: Hashable, Sendable {
        let record: String
        let welcome: Data
        let project: String
        let projectCreated: UInt64
        let workspace: String
        let created: UInt64
        let branch: Data
    }

    struct Source: Hashable {
        let scope: Scope
        let connection: ObjectIdentifier
        let generation: Int
        let epoch: UInt32
        let offset: TimeInterval
        let title: String
    }

    let scope: Scope
    let item: Data
    let title: Data
    let answer: Int

    init(_ current: NeedsYouCurrentTest, answer: BNTestAnswer) {
        let check = current.request
        let scope = Scope(record: current.machine.record.id, welcome: Data(current.machine.welcome.utf8),
                          project: check.projectID, projectCreated: current.projectCreated,
                          workspace: check.answer.workspaceID, created: check.workspaceCreatedMs, branch: Data(check.branch.utf8))
        self.init(scope, check.expectedItem, answer)
    }

    private init(_ scope: Scope, _ test: BNTestItem, _ answer: BNTestAnswer) {
        self.scope = scope
        item = Data(test.id.utf8)
        title = Data(test.title.utf8)
        self.answer = answer.rawValue
    }

    private static func safe(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !ToolCallText.sensitive(name)
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    @MainActor static func sources(
        in source: NeedsYouWorkSource, model: DashboardModel?, state: NeedsYouWorkState
    ) -> [Source] {
        guard !state.progress.isEmpty, let model, !model.isFixture,
              let app = source.testApp?(), app === model.registeredApp(), model.owner?.work === app.work else { return [] }
        var result: [Source] = []
        for id in app.order {
            guard let live = LiveMachineTarget.resolve(id, in: app), !live.welcome.isEmpty,
                  !live.welcome.contains(where: \.isWhitespace), safe(live.record.name),
                  app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
                  let generation = app.dashboardGeneration(id), let host = app.hosts[id],
                  let epoch = host.state.epoch, let offset = host.verifiedClockOffset, offset.isFinite else { continue }
            let work = host.work
            let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            let projects = Dictionary(grouping: work.projects, by: \.projectID)
            for space in work.workspaces {
                let key = space.workspaceID
                guard let progress = work.progress[key], !progress.tests.isEmpty,
                      progress.tests.count <= Limits.testItemsMax, progress.unknownFields.data.isEmpty,
                      progress.workspaceID.utf8.elementsEqual(key.utf8),
                      state.progress[NeedsYouStageRow.key(id, key)] == progress,
                      BastionID.isValid(key), spaces[key]?.count == 1, !work.isChiefWorkspace(key),
                      space.state == .ready, space.createdMs > 0, !space.branch.isEmpty, space.archivedMs == 0,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                      BastionID.isValid(space.projectID), projects[space.projectID]?.count == 1,
                      let project = projects[space.projectID]?.first, project.kind == .git, !project.chief,
                      project.createdMs > 0, project.createdMs <= space.createdMs, safe(space.label) else { continue }
                let scope = Scope(record: id, welcome: Data(live.welcome.utf8), project: project.projectID,
                                  projectCreated: project.createdMs, workspace: key, created: space.createdMs,
                                  branch: Data(space.branch.utf8))
                result.append(Source(scope: scope, connection: ObjectIdentifier(live.connection), generation: generation,
                                     epoch: epoch, offset: offset, title: "\(space.label) · \(live.record.name)"))
            }
        }
        return result
    }

    @MainActor static func answers(
        in work: NeedsYouWork, model: DashboardModel, sources: [Source], local: [NeedsYouDone], now: Date, calendar: Calendar
    ) -> [NeedsYouDone] {
        let verified = Set(Self.sources(in: work.source, model: model, state: work.state))
        let confirmed = Set(local.compactMap(\.localTest))
        let filter = model.needsYou.projectID
        var result: [NeedsYouDone] = []
        for source in sources where verified.contains(source) {
            let scope = source.scope
            func date(_ ms: UInt64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000 - source.offset) }
            guard filter == nil || (filter?.hostID == scope.record && filter?.projectID == scope.project),
                  let progress = work.progress(scope.record, scope.workspace), date(progress.updatedMs) <= now else { continue }
            let items = Dictionary(grouping: progress.tests, by: \.id)
            for test in progress.tests {
                let key = NeedsYouKey.test(scope.record, scope.workspace, test.id)
                guard work.sending[key] == nil, !test.id.isEmpty, items[test.id]?.count == 1,
                      test.unknownFields.data.isEmpty, !test.title.isEmpty, test.title.utf8.count <= Limits.testTextMaxBytes,
                      scope.created <= test.answeredMs, test.answeredMs <= progress.updatedMs,
                      calendar.isDate(date(test.answeredMs), inSameDayAs: now),
                      !confirmed.contains(Self(scope, test, test.answer)) else { continue }
                let how: String
                var expires: Date?
                switch test.answer {
                case .works where test.laterUntilMs == 0 && test.note.isEmpty:
                    how = "Works"
                case .doesNotWork where test.laterUntilMs == 0 && test.note.utf8.count <= Limits.testNoteMaxBytes:
                    how = "Does not work"
                case .later where test.note.isEmpty && test.laterUntilMs > test.answeredMs
                        && test.laterUntilMs - test.answeredMs == UInt64(Limits.testLaterFor * 1000)
                        && date(test.laterUntilMs) > now:
                    how = "Later"
                    expires = date(test.laterUntilMs)
                default: continue
                }
                result.append(NeedsYouDone(id: "progress|\(key)", title: source.title, how: how,
                                           at: date(test.answeredMs), fromProgress: true, expires: expires))
            }
        }
        return result
    }
}
