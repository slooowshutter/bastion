import BastionKit
import SwiftUI

/// A menu can stay open while its chat gets another answer.
struct PhoneWorkspaceRead: Equatable, Sendable {
    let workspaceID: String
    let createdMs: UInt64
    let lastSeq: UInt64

    init(_ chat: BNChat) {
        workspaceID = chat.workspaceID
        createdMs = chat.createdMs
        lastSeq = chat.lastSeq
    }

    func matches(_ chat: BNChat) -> Bool {
        workspaceID == chat.workspaceID && createdMs == chat.createdMs && lastSeq <= chat.lastSeq
    }
}

struct PhoneWorkspaceMenu: Equatable, Sendable {
    enum Action { case pin(Bool), read, terminal, ship, archive }

    let ready: Bool
    let terminalID: String?
    let canShip: Bool
    let pull: UInt32?
    let changes: String
    let stageAction: PhoneDrawerStageAction?

    @MainActor
    init(_ workspace: BNWorkspace, on host: PhoneHost, terminal: TerminalRecord?, progress: BNWorkspaceProgress?) {
        let project = host.work.projects.first { $0.projectID == workspace.projectID }
        ready = workspace.state == .ready && project?.chief == false && (project?.kind == .git || project?.kind == .folder)
        terminalID = ready && terminal?.id.isEmpty == false ? terminal?.id : nil
        canShip = ready && PhoneRoot.hasGitHub(project, in: host.work)
        pull = progress.flatMap(PhoneShip.reference(in:))
        var counts: [String] = []
        if let progress, progress.hasLinesAdded { counts.append("+\(progress.linesAdded)") }
        if let progress, progress.hasLinesRemoved { counts.append("−\(progress.linesRemoved)") }
        changes = counts.joined(separator: " ")
        stageAction = canShip ? PhoneDrawerStageAction(workspace, on: host, progress: progress, number: pull, changes: changes) : nil
    }

    func shipTitle(_ stage: BNWorkspaceStage?) -> String {
        switch stage {
        case .readyForPr: "Create PR…"
        case .readyToMerge: "Merge PR…"
        case .inReview, .merged: pull.map { "PR #\($0)" } ?? "Pull request"
        default: "Pull request"
        }
    }

    @MainActor @ViewBuilder
    func buttons(for row: PhoneDrawerRow, pinned: Bool, perform: @escaping @MainActor (Action) -> Void) -> some View {
        if let action = row.stageAction {
            Button { perform(.ship) } label: {
                Label(shipTitle(action.stage), systemImage: PhoneStageChip.symbol(action.stage))
            }
            .accessibilityIdentifier("drawer.workspace.ship")
        }
        Button { perform(.pin(!pinned)) } label: {
            Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
        }
        Button { perform(.read) } label: {
            Label("Mark as read", systemImage: "envelope.open")
        }
        .disabled(!ready || !row.chats.contains { $0.unread != nil })
        .accessibilityIdentifier("drawer.workspace.read")
        Button { perform(.terminal) } label: {
            Label("Open terminal", systemImage: "apple.terminal")
        }
        .disabled(terminalID == nil)
        .accessibilityIdentifier("drawer.workspace.terminal")
        if canShip && row.stageAction == nil {
            Button { perform(.ship) } label: {
                Label(row.stage == .merged ? shipTitle(row.stage) : "Pull request", systemImage: "arrow.triangle.pull")
            }
            .accessibilityIdentifier("drawer.workspace.ship")
        }
    }
}

extension PhoneDrawerRow {
    /// Recheck the pairing and the workspace before using anything captured by a long press.
    @MainActor
    func currentHost(_ source: PhoneDrawerGroups, in model: PhoneModel) -> PhoneHost? {
        guard source.recordID == recordID, !recordID.isEmpty, !workspace.id.isEmpty, !projectID.isEmpty,
            let connection = model.connection(ofRecord: recordID),
            let host = model.hosts.first(where: { $0.id == recordID }), source.isLive(on: host, connection: connection),
            let space = host.work.workspaces.first(where: { $0.workspaceID == workspace.id }),
            space.projectID == projectID, space.createdMs == UInt64(exactly: workspace.created),
            space.branch == workspace.branch, space.label == workspace.name,
            PhoneRoot.isListed(space), !host.work.isChiefWorkspace(workspace.id)
        else { return nil }
        return host
    }

    @MainActor
    func terminalPath(on host: PhoneHost) -> [PhoneLiveRoute]? {
        guard let terminalID = menu?.terminalID, host.id == recordID,
            host.host.terminals.first(where: { $0.workspaceID == workspace.id })?.id == terminalID,
            host.work.workspaces.contains(where: { $0.workspaceID == workspace.id && $0.state == .ready }),
            host.work.projects.contains(where: { $0.projectID == projectID && !$0.chief && ($0.kind == .git || $0.kind == .folder) })
        else { return nil }
        return [.chat(recordID: recordID, workspaceID: workspace.id), .terminal(recordID: recordID, workspaceID: workspace.id)]
    }

    @MainActor
    func shipSheet(on host: PhoneHost) -> PhoneRootSheet? {
        let key = PhoneGitKey(recordID: recordID, workspaceID: workspace.id)
        let progress = host.work.progress[workspace.id]
        guard let menu, menu.canShip, let archive, archive == PhoneShip.target(on: [host], key),
            progress?.workspaceID == nil || progress?.workspaceID == workspace.id,
            progress?.stage == stage, progress.flatMap(PhoneShip.reference(in:)) == menu.pull
        else { return nil }
        if let stageAction {
            guard let space = host.work.workspaces.first(where: { $0.workspaceID == workspace.id }),
                  PhoneWorkspaceMenu(space, on: host, terminal: nil, progress: progress).stageAction == stageAction,
                  !host.work.chats.contains(where: {
                      $0.workspaceID == workspace.id && ($0.pendingApprovals > 0 || ($0.state != .idle && $0.state != .exited))
                  })
            else { return nil }
            if review?.checksPending == true {
                guard host.work.workspaces.count(where: { $0.workspaceID == workspace.id }) == 1,
                      host.work.projects.count(where: { $0.projectID == projectID }) == 1,
                      let project = host.work.projects.first(where: { $0.projectID == projectID }),
                      host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
                      PhoneDrawerReview(progress, menu: menu, project: project, epoch: host.host.epoch) == review
                else { return nil }
            }
        }
        return .ship(key)
    }
}

struct PhoneWorkspacePreview: View {
    let row: PhoneDrawerRow
    let machine: String
    var review: PhoneDrawerReview?
    var displayed: PhoneWorkspace?

    private var space: PhoneWorkspace { displayed ?? row.displayWorkspace }
    private var pending: Bool { row.pendingChecks(review) }
    private var number: UInt32? { row.group == .inReview ? review?.number : row.menu?.pull }
    private var progress: PhoneCompactProgress? {
        guard row.fromSyncedHost, row.menu?.canShip == true, row.group != .inReview || review != nil else { return nil }
        return PhoneCompactProgress(row.stage, number: number, checksRunning: pending)
    }

    private var summary: String {
        let count = row.chats.count
        let changes = row.menu?.changes ?? ""
        let pull = review?.title ?? number.map { "PR #\($0)" } ?? ""
        var parts = ["\(count) \(count == 1 ? "chat" : "chats")", changes, pull]
        if pending { parts.append("Checks pending") }
        return parts.filter { !$0.isEmpty && $0 != space.detail }.joined(separator: " · ")
    }

    private var facts: [String] { [machine, space.branch, summary].filter { !$0.isEmpty } }

    var spoken: String {
        let state = space.state.spoken
        let status = space.detail == state || space.detail.hasPrefix(state + " · ") ? "" : state
        return ([space.name, status, space.detail] + facts).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var heading: some View {
        Text(verbatim: ([space.name, space.detail] + facts).filter { !$0.isEmpty }.joined(separator: " · "))
            .accessibilityLabel(Text(verbatim: spoken))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("drawer.workspace.heading")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Drawer.placeGap) {
            HStack {
                PhoneProjectBadge(face: row.face, size: PhoneTheme.Drawer.project, state: space.state)
                VStack(alignment: .leading) {
                    Text(verbatim: space.name).phoneFont(PhoneTheme.Drawer.nameSize, .semibold)
                    if !space.branch.isEmpty {
                        Text(verbatim: space.branch).phoneFont(PhoneTheme.Drawer.detailSize).foregroundStyle(PhoneTheme.Color.soft)
                    }
                }
            }
            if let progress {
                HStack {
                    PhoneCompactTrack(progress: progress)
                    if pending { ProgressView().controlSize(.mini).accessibilityHidden(true) }
                }
            }
            Text(verbatim: space.detail).phoneFont(PhoneTheme.Drawer.detailSize)
            Text(verbatim: machine).phoneFont(PhoneTheme.Drawer.detailSize, .medium)
            Text(verbatim: summary).phoneFont(PhoneTheme.Drawer.detailSize).monospacedDigit()
                .foregroundStyle(PhoneTheme.Color.soft)
        }
        .lineLimit(2)
        .padding(PhoneTheme.Drawer.side)
        .frame(width: PhoneTheme.Drawer.width, alignment: .leading)
        .foregroundStyle(PhoneTheme.Color.text)
        .background(PhoneTheme.Color.bg)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [spoken, progress?.spoken].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityIdentifier("drawer.workspace.preview")
    }
}
