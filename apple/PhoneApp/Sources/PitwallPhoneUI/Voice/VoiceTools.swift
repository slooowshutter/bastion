import Foundation
import PitwallKit

// Card A1001 (CONTRACTS-10.md 5.6). The three client tools that the phone
// answers for the voice agent. Their names and arguments are those of
// `deploy/voice-agent/agent.json`.

/// What a tool answers: the text that the agent reads, and whether it is an
/// error.
struct VoiceToolAnswer: Equatable, Sendable {
    var text: String
    var isError: Bool = false
}

@MainActor
enum VoiceTools {
    static let saveIdea = "save_idea"
    static let findIdeas = "find_ideas"
    static let workspacesStatus = "workspaces_status"

    /// `find_ideas` gives at most this many ideas (5.6).
    static let foundMax = 10
    /// …each with the first this many characters of its summary or body (5.6).
    static let foundTextMax = 200

    /// Answers one call. `transcript` is the talk until now; `hosts` and
    /// `facts` are the phone's own model of the workspaces (read only).
    static func answer(
        _ call: VoiceToolCall, store: IdeasStore, transcript: String, hosts: [PhoneHost], facts: [String: PhoneChatFacts],
        now: Date, makeID: () -> String = PitwallID.make
    ) -> VoiceToolAnswer {
        switch call.name {
        case saveIdea:
            let title = (call.parameters["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return VoiceToolAnswer(text: "save_idea needs a title.", isError: true) }
            let idea = PhoneIdea(
                ideaID: makeID(), title: title,
                body: (call.parameters["body"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                summary: (call.parameters["summary"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                transcript: transcript, source: PhoneIdea.Source.voice, createdMs: PhoneIdea.milliseconds(now))
            store.save(idea)
            return VoiceToolAnswer(text: "Saved.")
        case findIdeas:
            return VoiceToolAnswer(text: find(call.parameters["query"] ?? "", in: store.all, now: now))
        case workspacesStatus:
            return VoiceToolAnswer(text: status(hosts: hosts, facts: facts))
        default:
            return VoiceToolAnswer(text: "The phone has no tool named \(call.name).", isError: true)
        }
    }

    // MARK: find_ideas

    /// The ideas whose title, body or summary holds `query` (ignoring case),
    /// newest first, at most `foundMax`, one line each: `<date>: <title>.
    /// <summary or body, first 200 characters>`. A query of several words
    /// also finds an idea that holds each word, in any order: the agent
    /// passes what it heard. An empty query gives the newest ideas.
    static func find(_ query: String, in ideas: [PhoneIdea], now: Date, calendar: Calendar = .current) -> String {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = wanted.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = ideas.sorted(by: IdeasStore.newestFirst).filter { idea in
            guard !wanted.isEmpty else { return true }
            let text = [idea.title, idea.body, idea.summary].joined(separator: "\n")
            return text.localizedCaseInsensitiveContains(wanted) || words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
        guard !found.isEmpty else { return "No idea matches." }
        return found.prefix(foundMax).map { line($0, now: now, calendar: calendar) }.joined(separator: "\n")
    }

    static func line(_ idea: PhoneIdea, now: Date, calendar: Calendar = .current) -> String {
        let title = idea.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let stop = title.last.map { ".!?".contains($0) } ?? false
        let text = (idea.summary.isEmpty ? idea.body : idea.summary).split(whereSeparator: \.isNewline).joined(separator: " ")
        let cut = String(text.prefix(foundTextMax))
        return "\(spokenDate(idea.created, now: now, calendar: calendar)): \(title)\(stop ? "" : ".")" + (cut.isEmpty ? "" : " \(cut)")
    }

    /// "Today at 14:05", "Yesterday at 09:12", or "Wednesday 18 November
    /// 2026": the agent knows at once how old an idea is.
    static func spokenDate(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        if calendar.isDate(date, inSameDayAs: now) { return "Today at \(formatter.string(from: date))" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday at \(formatter.string(from: date))"
        }
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter.string(from: date)
    }

    // MARK: workspaces_status

    /// One line for each workspace of every host, from the phone's model:
    /// its name, its project, and what its chats do. A host that is not
    /// connected says that its lines are the last it told.
    static func status(hosts: [PhoneHost], facts: [String: PhoneChatFacts]) -> String {
        guard !hosts.isEmpty else { return "No Mac is paired with this phone." }
        var lines: [String] = []
        var listed = 0
        for host in hosts {
            if host.state != .ready {
                lines.append("\(host.record.name) is not connected now: what follows is what it said last.")
            }
            let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
            for space in host.work.workspaces where PhoneRoot.isListed(space) {
                var line = space.name
                if let project = host.work.projects.first(where: { $0.projectID == space.projectID })?.name, !project.isEmpty {
                    line += ", project \(project)"
                }
                if hosts.count > 1 { line += ", on \(host.record.name)" }
                lines.append(line + ": " + doing(space, chats: chats[space.workspaceID] ?? [], facts: facts) + ".")
                listed += 1
            }
        }
        if listed == 0 { lines.append("No workspaces.") }
        return lines.joined(separator: "\n")
    }

    /// What the chats of a workspace do: "1 chat waiting for the owner, 2
    /// working", or the state of a workspace that has no work yet.
    static func doing(_ space: PWWorkspace, chats: [PWChat], facts: [String: PhoneChatFacts]) -> String {
        if let moving = PhoneMoveRows.detail(of: space.state) { return moving.lowercased() }
        switch WorkspaceList.status(space.state) {
        case .settingUp:
            return "being set up (\(WorkspaceList.stepText(space.step).lowercased()))"
        case .failed:
            return space.error.message.isEmpty ? "its setup failed" : "its setup failed: \(space.error.message)"
        default:
            break
        }
        guard !chats.isEmpty else { return "no chat yet" }
        var counts: [String: Int] = [:]
        for chat in chats { counts[word(PhoneRoot.dot(of: chat, facts: facts)), default: 0] += 1 }
        let order = ["waiting for the owner", "working", "failed", "done"]
        let parts = order.compactMap { word in counts[word].map { "\($0) \($0 == 1 ? "chat" : "chats") \(word)" } }
        return parts.joined(separator: ", ")
    }

    /// The word of a chat's dot (5.6): working, waiting for the owner,
    /// done, failed.
    static func word(_ dot: AgentDot) -> String {
        switch dot {
        case .needsYou: "waiting for the owner"
        case .working: "working"
        case .error: "failed"
        case .unread, .idle: "done"
        }
    }
}
