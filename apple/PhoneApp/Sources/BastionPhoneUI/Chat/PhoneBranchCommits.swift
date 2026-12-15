import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet
private typealias M = PhoneTheme.Metric

/// A read belongs to one tap, even if the sheet appears again after a presentation change.
@MainActor final class PhoneBranchCheck: Identifiable {
    let key: PhoneGitKey
    let link: PhoneMachineLink.ID
    let request: BranchHistory.Request
    private let connection: Connection
    private let projectCreated: UInt64
    private let origin: String
    private let watch: ObjectIdentifier?
    private var started = false
    let load = PhoneChangesLoad<BranchHistory>()

    static func live(_ model: PhoneModel, _ key: PhoneGitKey) -> PhoneBranchCheck? {
        guard let link = PhoneReviewSource(model: model, key: key).shipLink else { return nil }
        return PhoneBranchCheck(key, on: link, watch: model.chat.map(ObjectIdentifier.init),
                                git: model.gitWatchers[key] == nil ? nil : model.gits[key])
    }

    init?(_ key: PhoneGitKey, on live: PhoneMachineLink, watch: ObjectIdentifier?, git: PhoneGit?) {
        let host = live.host
        let work = host.work
        guard live.id.epoch != nil, host.state == .ready, host.id.utf8.elementsEqual(key.recordID.utf8),
              work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
              let workspace = work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
              !work.isChiefWorkspace(key.workspaceID), git?.ended == nil,
              git?.state.map({ $0.branch.utf8.elementsEqual(workspace.branch.utf8) }) != false,
              work.projects.count(where: { $0.projectID == workspace.projectID }) == 1,
              let project = work.projects.first(where: { $0.projectID == workspace.projectID }),
              let request = BranchHistory.Request(workspace: workspace, project: project) else { return nil }
        self.key = key
        self.request = request
        self.watch = watch
        connection = live.connection
        link = live.id
        projectCreated = project.createdMs
        origin = project.originURL
    }

    func current(in entry: PhoneChangesEntry?) -> Bool {
        guard entry?.id == key, let source = entry?.source(), source.key == key,
              source.connectionID == link.source.connection, let now = source.history?() else { return false }
        return now.link == link && now.connection === connection && now.watch == watch
            && now.request == request && now.projectCreated == projectCreated
            && now.origin.utf8.elementsEqual(origin.utf8)
    }

    func read(in entry: PhoneChangesEntry?) async {
        guard !started, current(in: entry), let source = entry?.source() else { return }
        started = true
        await load.read(machine: source.machine) { [self] in
            try Task.checkCancellation()
            let result = try await connection.branchHistory(request, generation: link.commandGeneration,
                                                            expectedHostID: link.source.hostID)
            guard await current(in: entry) else { throw CancellationError() }
            return result
        }
    }
}

struct PhoneBranchCommits: View {
    let check: PhoneBranchCheck
    let entry: PhoneChangesEntry?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = check.current(in: entry)
        VStack(alignment: .leading, spacing: S.gap) {
            HStack(spacing: S.gap) {
                Text("Commits").phoneFont(S.sheetTitleSize, .semibold).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .phoneFont(S.actionSize, .semibold)
                    .frame(minHeight: M.tap)
                    .foregroundStyle(C.accent)
                    .accessibilityIdentifier("commits.done")
            }
            if current {
                switch check.load.result {
                case .success(let report):
                    history(report)
                case .failure(let error):
                    Text(verbatim: error.message).foregroundStyle(C.del)
                        .accessibilityIdentifier("commits.error")
                case nil:
                    ProgressView("Checking branch history…")
                }
            } else {
                Text("This workspace is no longer available.")
            }
        }
        .phoneFont(S.actionSize)
        .foregroundStyle(C.body)
        .padding(.horizontal, M.side)
        .padding(.top, M.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(C.bg.ignoresSafeArea())
        .buttonStyle(PhonePlainStyle())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .task { await check.read(in: entry) }
        .onChange(of: current) { if !current { dismiss() } }
    }

    static func summary(_ report: BranchHistory) -> String {
        let count = report.commits.count
        let amount = "\(count) \(count == 1 ? "commit" : "commits")"
        let base = report.remoteBase ? "Origin tracking base" : "Local base"
        let names = report.request.target
        return (report.cut ? "\(amount) shown · Partial history" : amount)
            + "\n\(ToolCallText.safe(names.branch)) · \(report.head.prefix(7))"
            + "\n\(base) \(ToolCallText.safe(names.baseBranch)) · \(report.base.prefix(7))"
    }

    private func history(_ report: BranchHistory) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: S.gap) {
                Text(verbatim: Self.summary(report))
                    .phoneFont(S.subSize, .medium, mono: true)
                    .foregroundStyle(C.body)
                    .accessibilityIdentifier("commits.summary")
                Text("Local snapshot. Changes for each commit are measured against its first parent.")
                    .phoneFont(S.subSize).foregroundStyle(C.soft)
                ForEach(report.commits, id: \.sha) { commit in
                    row(commit)
                }
            }
            .padding(.bottom, M.side)
        }
    }

    private func row(_ commit: BNBranchCommit) -> some View {
        let date = Date(timeIntervalSince1970: Double(commit.committedMs) / 1_000)
        let files = "\(commit.files) \(commit.files == 1 ? "file" : "files")"
        return VStack(alignment: .leading, spacing: S.gap) {
            Text(verbatim: commit.subject + (commit.subjectCut ? "…" : ""))
                .phoneFont(S.rowSize, .medium).foregroundStyle(C.text)
            Text(verbatim: "\(commit.sha.prefix(7)) · \(date.formatted(date: .abbreviated, time: .shortened))")
                .phoneFont(S.subSize, mono: true).foregroundStyle(C.soft)
            let added = Text(verbatim: "+\(commit.linesAdded)").foregroundStyle(C.add)
            let removed = Text(verbatim: "−\(commit.linesRemoved)").foregroundStyle(C.del)
            Text("\(files)  \(added)  \(removed)")
                .accessibilityLabel("\(files), \(commit.linesAdded) added, \(commit.linesRemoved) removed")
        }
        .phoneFont(S.subSize, .medium, mono: true)
        .fixedSize(horizontal: false, vertical: true)
        .padding(M.cardInside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(C.surface, in: RoundedRectangle(cornerRadius: S.actionRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("commits.row.\(commit.sha)")
    }
}
