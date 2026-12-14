import BastionKit
import SwiftUI

/// The host recomputes progress even when nobody talks. Only activeMs dates a chat.
@MainActor
struct PhoneWorkspaceFacts {
    let captions: [String: String]
    let project: String?
    let created: Date
    let activity: Date?
    let progress: Progress?

    init?(_ key: PhoneGitKey, model: PhoneModel, calls: PhoneAgentCalls) {
        guard let source = PhoneRoot.pickerSource(for: key, model: model, calls: calls) else { return nil }
        let work = source.host.work
        let chats = work.chats(ofWorkspace: key.workspaceID)
        let ids = Set(chats.map(\.chatID))
        guard ids.count == chats.count, !ids.contains(""), work.chats.count(where: { ids.contains($0.chatID) }) == ids.count,
              chats.allSatisfy({ $0.workspaceID.utf8.elementsEqual(key.workspaceID.utf8) }),
              chats.contains(where: { $0.chatID == calls.id.ref.chatID && $0.createdMs == calls.id.chatCreated }) else { return nil }
        let clock = model.hostClock(of: key.recordID)
        captions = PhoneRoot.chatCaptions(in: source.workspace, host: source.host, lists: model.modelLists)
        project = PhoneRoot.pickerLabel(source.project.name) ? source.project.name : nil
        created = Date(timeIntervalSince1970: Double(source.workspace.createdMs) / 1000 - clock.offset)
        activity = chats.max(by: { $0.activeMs < $1.activeMs }).flatMap {
            $0.activeMs == 0 ? nil : PhoneChatTab.activity(of: $0, clock: clock)
        }
        let watched = model.gitWatchers[key] == nil ? nil : model.gits[key]
        progress = work.progress[key.workspaceID].flatMap {
            Progress($0, space: source.workspace, chats: chats, watched: watched)
        }
    }

    struct Progress {
        let stage: String
        let waits: String?
        let changes: String?
        let next: String?

        @MainActor
        init?(_ report: BNWorkspaceProgress, space: BNWorkspace, chats: [BNChat], watched: PhoneGit?) {
            let git = watched?.state
            let answering = chats.contains { $0.pendingApprovals > 0 || $0.state == .requiresAction }
            let running = chats.contains { $0.state == .running || $0.state == .starting || $0.state == .compacting }
            let stopped = chats.contains { $0.state == .limitWait }
            let busy = answering || running || stopped
            guard report.workspaceID.utf8.elementsEqual(space.workspaceID.utf8), watched?.ended == nil,
                  let word = PhoneRoot.checkedStage(report, branch: space.branch, running: busy, git: git)
            else { return nil }
            if let git {
                guard !git.branch.isEmpty, git.fetchError.isEmpty,
                      !report.hasLinesAdded || (git.hasLinesAdded && git.linesAdded == report.linesAdded),
                      !report.hasLinesRemoved || (git.hasLinesRemoved && git.linesRemoved == report.linesRemoved)
                else { return nil }
                if let number = PhoneShip.reference(in: report), number != git.pullRequest.number { return nil }
            }
            if report.stage == .merged || report.stage == .closed {
                guard report.waitsOn == .nobody else { return nil }
            } else if answering || space.hasError {
                guard report.waitsOn == .you else { return nil }
            } else if running {
                guard report.waitsOn == .working else { return nil }
            } else if stopped {
                guard report.waitsOn == .stopped else { return nil }
            } else if [.working, .stopped, .nobody].contains(report.waitsOn) { return nil }
            for row in report.left {
                switch row.id {
                case "agent_done" where (row.state == .done) == busy: return nil
                case "questions" where (row.state == .done) == chats.contains(where: { $0.pendingApprovals > 0 }): return nil
                case "committed":
                    if let git, (row.state == .done) != (git.uncommitted == 0 && git.unpushed == 0) { return nil }
                default: break
                }
            }
            stage = word
            waits = switch report.waitsOn {
            case .you: "You"
            case .github: "GitHub"
            case .working: "Agent working"
            case .stopped: "Usage limit"
            case .idle: "Idle"
            case .nobody: "Nobody"
            case .unspecified, .UNRECOGNIZED: nil
            }
            changes = report.hasLinesAdded && report.hasLinesRemoved
                ? PhoneFormat.spokenCounts(added: Int(report.linesAdded), removed: Int(report.linesRemoved)) : nil
            let step = report.next.hasPrefix("next: ") ? String(report.next.dropFirst("next: ".count)) : report.next
            next = PhoneRoot.pickerLabel(step) ? step : nil
        }
    }
}

struct PhoneWorkspaceDetails: View {
    private typealias S = PhoneTheme.ChatsSheet
    private typealias C = PhoneTheme.Color
    let facts: PhoneWorkspaceFacts
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack {
                Text("Workspace details")
                Image(systemName: expanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
            }
            .phoneFont(S.subSize, .medium)
            .foregroundStyle(C.accent)
            .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("chats.details")
        if expanded {
            VStack(alignment: .leading, spacing: S.gap) {
                line("Project", facts.project ?? "Not reported", "project")
                line("Created", facts.created.formatted(date: .abbreviated, time: .shortened), "created")
                line("Latest chat activity", facts.activity?.formatted(date: .abbreviated, time: .shortened) ?? "Not reported", "activity")
                if let progress = facts.progress {
                    line("Stage", progress.stage, "stage")
                    if let waits = progress.waits { line("Waits on", waits, "waits") }
                    if let changes = progress.changes { line("Changes", changes, "changes") }
                    if let next = progress.next { line("Next", next, "next") }
                }
            }
            .phoneFont(S.subSize)
            .foregroundStyle(C.text)
            .privacySensitive()
        }
    }

    private func line(_ label: String, _ value: String, _ id: String) -> some View {
        Text(verbatim: "\(label) · \(value)")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("chats.details." + id)
    }
}
