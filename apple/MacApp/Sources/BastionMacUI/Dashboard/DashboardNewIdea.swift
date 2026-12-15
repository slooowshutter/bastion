import BastionKit
import Combine
import Foundation

struct DashboardNewIdeaHost: Hashable, Identifiable {
    let id: String
    let name: String
    let connection: ObjectIdentifier?
    var generation: Int?
}

@MainActor
final class DashboardNewIdea: ObservableObject, Identifiable {
    struct Attempt {
        let token = UUID()
        let host: DashboardNewIdeaHost
        let request: BNSaveIdea
    }

    @Published private(set) var text: String
    @Published private(set) var host: DashboardNewIdeaHost?
    @Published private(set) var problem: String?
    @Published var confirming = false
    @Published private(set) var sending = false
    private var last: Attempt?

    init(_ text: String) { self.text = text }

    func edit(_ text: String) {
        guard !sending else { return }
        self.text = text
        confirming = false
    }

    func choose(_ host: DashboardNewIdeaHost) {
        guard !sending else { return }
        self.host = host
        confirming = false
    }

    /// The phone's convention: the first line is the title, the remaining paragraphs are the body.
    private var parts: (title: String, body: String) {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return (lines.first?.trimmingCharacters(in: .whitespaces) ?? "",
                lines.dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    func refusal(_ hosts: [DashboardNewIdeaHost]) -> String? {
        if hosts.isEmpty { return "Connect a Mac before saving." }
        if let host, !hosts.contains(host) { return "The selected Mac changed or went offline. Choose a Mac again." }
        let words = parts
        if words.title.isEmpty { return "Enter a title on the first line." }
        if words.title.utf8.count > Limits.ideaTitleMaxBytes { return "The title exceeds \(Limits.ideaTitleMaxBytes) UTF-8 bytes." }
        if words.body.utf8.count > Limits.ideaTextMaxBytes { return "The body exceeds \(Limits.ideaTextMaxBytes) UTF-8 bytes." }
        return host == nil ? "Choose where to save this idea." : nil
    }

    /// A retry uses the same idea ID and timestamp. A changed draft may create a second idea.
    func start(hosts: [DashboardNewIdeaHost], confirmed: Bool) -> Attempt? {
        guard !sending, let host, refusal(hosts) == nil else { return nil }
        let words = parts
        let request: BNSaveIdea
        if let last, last.host.id == host.id, last.request.title.utf8.elementsEqual(words.title.utf8),
           last.request.body.utf8.elementsEqual(words.body.utf8) {
            request = last.request
        } else {
            if last != nil, !confirmed {
                confirming = true
                return nil
            }
            request = BNSaveIdea.with {
                $0.ideaID = BastionID.make()
                $0.title = words.title
                $0.body = words.body
                $0.source = "typed"
                $0.createdMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            }
        }
        let attempt = Attempt(host: host, request: request)
        last = attempt
        sending = true
        problem = nil
        confirming = false
        return attempt
    }

    func finish(_ attempt: Attempt, result: DashboardCommands.Answer, hosts: [DashboardNewIdeaHost]) -> Bool {
        guard sending, last?.token == attempt.token else { return false }
        let request = attempt.request
        guard hosts.contains(attempt.host), case .success(.idea(let idea)) = result,
              idea.ideaID == request.ideaID, idea.createdMs == request.createdMs, idea.source == request.source,
              idea.title.utf8.elementsEqual(request.title.utf8), idea.body.utf8.elementsEqual(request.body.utf8),
              idea.editedMs == 0, idea.photos.isEmpty, idea.url.isEmpty, idea.talkID.isEmpty,
              idea.transcript.isEmpty, idea.summary.isEmpty else {
            sending = false
            // Host errors may echo entered text. Never put them into a log or an alert.
            problem = "\(attempt.host.name) did not confirm the save. Retry unchanged to avoid a duplicate."
            return false
        }
        sending = false
        return true
    }
}
