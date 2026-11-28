import Foundation
import Observation
import BastionKit

// Card A1502 (CONTRACTS-15.md 5.2, 5.3). One share from start to end: what
// came fills the card; Save writes the idea and its photos into the shared
// inbox first, then sends it; the request of the extension ends with Cancel,
// Done, or 0.6 s after "Saved to charlot".

/// The life of one share, for the card.
@MainActor
@Observable
final class ShareFlow {
    private(set) var values: ShareCardValues

    /// Nil when the extension has no App Group (a build signed without it):
    /// then nothing is sent, since nothing could be kept.
    @ObservationIgnored let inbox: SharedInbox?
    /// The host records that the app copied into the shared folder; the first one is dialed.
    @ObservationIgnored let hosts: [HostRecord]
    @ObservationIgnored private let send: @MainActor (SharedItem, [String: Data], HostRecord) async -> ShareSendOutcome
    @ObservationIgnored private let pageTitle: @MainActor (URL) async -> String?
    /// Ends the request of the extension: completed (true) or cancelled.
    @ObservationIgnored private let finish: @MainActor (_ completed: Bool) -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private(set) var content = ShareContent()
    @ObservationIgnored private var pageTitleFound: String?
    @ObservationIgnored private var saving = false

    init(
        inbox: SharedInbox?, hosts: [HostRecord], send: @escaping @MainActor (SharedItem, [String: Data], HostRecord) async -> ShareSendOutcome,
        pageTitle: @escaping @MainActor (URL) async -> String?, finish: @escaping @MainActor (_ completed: Bool) -> Void,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.inbox = inbox
        self.hosts = hosts
        self.send = send
        self.pageTitle = pageTitle
        self.finish = finish
        self.now = now
        values = ShareCardValues(host: hosts.first?.name ?? "", hostColor: hosts.first?.colorHex ?? "", reading: true, title: "")
    }

    /// Reads what came, one provider at a time, and shows each photo as it
    /// is ready; Save is off until all of it is read. Then, for a link,
    /// asks the page for its title (5.2).
    func load(_ items: [NSExtensionItem]) async {
        let expected = ShareContent.imageCount(items)
        values.photosComing = expected
        content = await ShareContent.read(items) { [weak self] partial in
            self?.show(partial, coming: max(0, expected - partial.photos.count - partial.failedPhotos.count))
        }
        // `keep` builds the idea from `content`: Save turns on only now.
        values.reading = false
        show(content, coming: 0)
        guard let link = content.link else { return }
        pageTitleFound = await pageTitle(link)
        show(content, coming: 0)
    }

    /// The values of `content` on the card.
    private func show(_ content: ShareContent, coming: Int) {
        values.photos = content.photos.map(\.thumb)
        values.photosComing = coming
        values.photoProblem = content.failedPhotos.last?.description
        values.link = content.link.map {
            ShareLinkValues(pageTitle: pageTitleFound, site: SharedLink.host(of: $0), url: $0.absoluteString)
        }
        values.text = content.text
        values.title = ShareContent.title(given: content.givenTitle, pageTitle: pageTitleFound, text: content.text, link: content.link)
    }

    /// Save: into the inbox first, then to the host (5.3). Once only.
    func save(title: String, note: String) {
        guard values.phase == .editing, values.ready, !saving else { return }
        saving = true
        Task {
            await keep(title: title, note: note)
            saving = false
        }
    }

    func cancel() { finish(false) }

    /// Done after "Saved on this iPhone…": the idea is kept, so the request completes.
    func done() { finish(true) }

    func keep(title: String, note: String) async {
        guard let inbox else {
            values.failure = "Bastion cannot keep this on the iPhone: its shared folder is missing. Open Bastion, then share again."
            shareLog.error("no shared folder: the extension is signed without the App Group \(SharedFolder.appGroup, privacy: .public)")
            return
        }
        let item = Self.item(of: content, title: title, note: note, id: BastionID.make(), now: now())
        let photos = Dictionary(content.photos.map { ($0.photoID, $0.photo.data) }, uniquingKeysWith: { first, _ in first })
        do {
            try await Task.detached { try inbox.add(item, photos: photos) }.value
        } catch {
            shareLog.error("the shared idea could not be kept: \(String(describing: error), privacy: .public)")
            values.failure = "This could not be kept on this iPhone. \(error.localizedDescription)"
            return
        }
        values.failure = nil
        guard let host = hosts.first else {
            values.phase = .keptNoHost
            return
        }
        values.phase = .saving
        switch await send(item, photos, host) {
        case .sent:
            do {
                try await Task.detached { try inbox.markSent(item.ideaID) }.value
            } catch {
                // The app then saves it once more, which the host takes as a retry.
                shareLog.error("the sent idea could not be marked sent: \(String(describing: error), privacy: .public)")
            }
            values.phase = .saved
            try? await Task.sleep(for: .seconds(PhoneTheme.Share.savedShown))
            finish(true)
        case .kept(let reason):
            shareLog.notice("the shared idea waits for the app: \(reason, privacy: .public)")
            values.phase = .keptForLater
        }
    }

    /// The idea of a share (5.2, "The idea"): the title as the owner left it
    /// (the suggested one when emptied), the note as the body, then the
    /// shared text without the line that became its title; the clean link;
    /// the photos. Cut to the limits of a host, so that none refuses it for
    /// its size: a link longer than `Limits.ideaURLMaxBytes` goes to the end
    /// of the body.
    nonisolated static func item(of content: ShareContent, title: String, note: String, id: String, now: Date) -> SharedItem {
        var kept = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if kept.isEmpty { kept = ShareContent.title(given: content.givenTitle, pageTitle: nil, text: content.text, link: content.link) }
        kept = PhoneIdea.start(of: kept, maxBytes: Limits.ideaTitleMaxBytes)
        var parts = [note.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let text = content.text {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let first = lines.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            parts.append(first == kept ? lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) : text)
        }
        var url = content.link?.absoluteString ?? ""
        if url.utf8.count > Limits.ideaURLMaxBytes {
            parts.append(url)
            url = ""
        }
        let body = PhoneIdea.start(of: parts.filter { !$0.isEmpty }.joined(separator: "\n\n"), maxBytes: Limits.ideaTextMaxBytes)
        return SharedItem(
            ideaID: id, title: kept, body: body, url: url, createdMs: PhoneIdea.milliseconds(now),
            photos: content.photos.map {
                SharedPhoto(photoID: $0.photoID, width: $0.photo.width, height: $0.photo.height, bytes: $0.photo.data.count)
            })
    }
}
