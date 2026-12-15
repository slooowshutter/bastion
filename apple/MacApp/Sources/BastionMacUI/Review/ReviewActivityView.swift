import AppKit
import BastionKit

@MainActor
final class ReviewActivityView: FlippedView {
    var onResize: () -> Void = {}
    private weak var owner: ReviewController?
    private var target: ReviewActivityTarget?
    private var disclosure: UUID?
    private var task: Task<Void, Never>?
    private var generation: Int?
    private var details: BNPullRequestDetails?
    private var choices: [BNChat] = []
    private var selected: BNChat?
    private var message = ""
    // A close and reopen cannot turn an unanswered prompt into another send.
    private var attempt: (host: String, chat: BNChat, message: String)?
    private var sending = false
    private var merge: ReviewPullMerge?
    private var prepared: BNPullMergeTarget?
    private var method: BNMergeMethod?
    private var merging = false
    private var attempted: BNPullMergeTarget?
    private let mergeChanged = "The review changed. Reopen review activity to check the latest revision."
    private let mergeUncertain = "The merge was not confirmed. Check GitHub before taking another action."
    private let changed = "The review, chat or connection changed. Close review activity and check again."
    private let uncertain = "Delivery was not confirmed. Check the chat before asking again."
    var expanded: Bool { disclosure != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func refresh(_ owner: ReviewController) {
        self.owner = owner
        let now = owner.activityTarget(self)
        if now != target {
            target = now
            dismiss()
        } else if let id = disclosure, message.isEmpty, details != nil, merge != mergeSource() {
            if merge != nil {
                status(merging ? mergeUncertain : mergeChanged, id)
            } else {
                redraw()
            }
        }
    }

    func dismiss() {
        disclosure = nil
        merge = nil
        prepared = nil
        method = nil
        task?.cancel()
        task = nil
        generation = nil
        details = nil
        choices = []
        selected = nil
        message = ""
        redraw()
    }

    private func current(_ id: UUID) -> Bool {
        guard disclosure == id, let target, let owner, let window, window.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor, !owner.otherSheetIsOpen() else { return false }
        return owner.activityTarget(self) == target
    }

    private func status(_ text: String, _ id: UUID) {
        guard disclosure == id else { return }
        message = text
        redraw()
    }

    private func open() {
        guard !expanded, let target, let owner, let link = owner.connection(target.selection.hostID) else { return }
        let id = UUID()
        disclosure = id
        status("Reading review activity…", id)
        task = Task { [weak self] in
            guard let self, current(id), let epoch = await link.chatActionGeneration, current(id) else {
                self?.status("Reconnect to the Mac and reopen review activity.", id)
                return
            }
            guard await link.connectionVersion == Limits.protocolVersion else {
                status("Update Bastion on the Mac to read review activity.", id)
                return
            }
            do {
                guard current(id) else { return status(changed, id) }
                let result = try await link.readPullRequest(workspaceID: target.selection.workspace.workspaceID)
                guard await link.chatActionGeneration == epoch, current(id), target.matches(result) else {
                    return status(changed, id)
                }
                generation = epoch
                details = result
                choices = target.actionable(result) ? target.choices(owner) : []
                status("", id)
            } catch {
                status(Self.readFailure(error), id)
            }
        }
    }

    private static func readFailure(_ error: Error) -> String {
        switch (error as? CommandError)?.code {
        case .invalidArgument, .badFrame, .unspecified: "Update Bastion on the Mac to read review activity."
        case .failedPrecondition: "Check the GitHub login and the current branch before reopening review activity."
        default: "Could not read review activity from the Mac. Close and reopen to try again."
        }
    }

    private func choose(_ chat: BNChat, _ id: UUID) {
        guard message.isEmpty, current(id), let target, let owner,
              choices.contains(chat), target.choices(owner).contains(chat) else { return status(changed, id) }
        selected = chat
        redraw()
    }

    private func confirm(_ id: UUID, destination: BNChat) {
        guard !sending, !merging, message.isEmpty, disclosure == id, selected == destination else { return }
        guard let target, let selected, let details, let owner, let chat = owner.reviewChat,
              let epoch = generation, let link = owner.connection(target.selection.hostID),
              let key = owner.key, current(id), target.choices(owner).contains(selected),
              !alreadyAsked(target, selected) else { return status(changed, id) }
        let original = chat.shown
        status("Checking the latest review…", id)
        task = Task { [weak self] in
            guard let self else { return }
            @MainActor func valid() -> Bool {
                current(id) && chat.shown == original && selected == self.selected && target.choices(owner).contains(selected)
            }
            do {
                guard await link.chatActionGeneration == epoch, valid() else { return status(changed, id) }
                let fresh = try await link.readPullRequest(workspaceID: key.workspaceID)
                guard fresh.reviews == details.reviews, fresh.comments == details.comments, fresh.cut == details.cut,
                      target.actionable(fresh),
                      await link.chatActionGeneration == epoch, valid() else { return status(changed, id) }
            } catch {
                return status(Self.readFailure(error), id)
            }

            let prompt = BNSendPrompt.with {
                $0.chatID = selected.chatID
                $0.promptID = BastionID.make()
                $0.blocks = [.with { $0.text = target.prompt }]
            }
            attempt = (key.hostID, selected, uncertain)
            sending = true
            defer {
                sending = false
                if disclosure != id { redraw() }
            }
            status("Asking the agent…", id)
            let call = chat.enqueue(on: link, ofHost: key.hostID, checking: { valid() }) { connection in
                guard connection.chatActionGeneration == epoch else { throw ChatController.Unsent() }
                return try await connection.sendReviewPrompt(prompt, generation: epoch)
            }
            do {
                let result = try await call.value
                guard result.state == .accepted || result.state == .delivered else { return status(uncertain, id) }
                let sent = "Sent. Follow the draft in the selected chat."
                attempt?.message = sent
                status(sent, id)
                // The accepted prompt can have advanced the turn before its reply arrived.
                guard await link.chatActionGeneration == epoch, current(id), chat.shown == original,
                      chat.connection(key.hostID) === link, chat.hostID(ofWorkspace: key.workspaceID) == key.hostID,
                      let records = chat.workHost(key.hostID)?.work.chats.filter({ $0.chatID == selected.chatID }),
                      records.count == 1, let record = records.first, record.workspaceID == key.workspaceID,
                      record.createdMs == selected.createdMs, record.parentChatID.isEmpty, record.agent == selected.agent else { return }
                owner.openReviewChat(selected.chatID, key.workspaceID)
            } catch is ChatController.Unsent {
                attempt = nil
                status(changed, id)
            } catch let error as CommandError where [.failedPrecondition, .notFound, .limitExceeded, .invalidArgument].contains(error.code) {
                attempt = nil
                status("The Mac refused this request. Check the chat before asking again.", id)
            } catch {
                status(uncertain, id)
            }
        }
    }

    private func alreadyAsked(_ target: ReviewActivityTarget, _ chat: BNChat) -> Bool {
        attempt?.host == target.selection.hostID && attempt?.chat == chat
    }

    // MARK: A separate, owner-confirmed merge. The header still asks the agent.

    private func mergeSource() -> ReviewPullMerge? {
        guard let owner, let generation, let details, !sending else { return nil }
        return ReviewPullMerge(owner, view: self, details: details, generation: generation)
    }

    private func mergeButton(_ title: String, _ name: String, source: ReviewPullMerge, id: UUID,
                             action: @escaping @MainActor (SheetFootButton) -> Void) {
        let control = SheetFootButton()
        control.identifier = .init("review.activity.merge." + name)
        control.show(title: title, style: name == "confirm" ? .destructive : .normal, enabled: !merging)
        control.focusRingType = .exterior
        control.setAccessibilityLabel(title)
        control.onPress = { [weak self, weak control] in
            guard let self, let control, control.superview === self, control.pressClickCount == 1,
                  !merging, message.isEmpty, current(id), !control.isHiddenOrHasHiddenAncestor,
                  !control.visibleRect.isEmpty, !PageCover.isCovered(control) else { return }
            guard source == mergeSource() else { return status(mergeChanged, id) }
            action(control)
        }
        addSubview(control)
    }

    private func showMerge(_ source: ReviewPullMerge, _ id: UUID) {
        guard let prepared else {
            mergeButton("Review merge", "review", source: source, id: id) { [weak self] button in
                self?.dispatch(source, id, button, confirmation: nil)
            }
            return
        }
        label("\(prepared.repo) #\(prepared.number)\nFrom \(prepared.branch)\nInto \(prepared.base)", "merge.branch")
        label("Commit \(prepared.head)", "merge.head", meta: true)
        let methods: [(BNMergeMethod, String, String)] = [
            (.squash, "squash", "Squash and merge"), (.merge, "merge", "Create a merge commit"), (.rebase, "rebase", "Rebase and merge"),
        ]
        for (choice, key, title) in methods {
            mergeButton(choice == method ? "✓ " + title : title, key, source: source, id: id) { [weak self] _ in
                self?.method = choice
                self?.redraw()
            }
        }
        guard let method, let choice = methods.first(where: { $0.0 == method }) else { return }
        label("\(choice.2) into \(prepared.base)? GitHub applies this directly. Bastion cannot undo it.", "merge.question")
        mergeButton("Confirm merge", "confirm", source: source, id: id) { [weak self] button in
            self?.dispatch(source, id, button, confirmation: (prepared, method))
        }
    }

    private enum MergeReply: Sendable {
        case prepared(BNPullMergeTarget)
        case submitted(BNPullRequest)
    }

    private func dispatch(_ source: ReviewPullMerge, _ id: UUID, _ button: SheetFootButton,
                          confirmation: (BNPullMergeTarget, BNMergeMethod)?) {
        guard let owner, let chat = owner.reviewChat,
              confirmation == nil || owner.beginMerge(source.activity.selection) else { return }
        let link = source.machine.connection
        let host = source.machine.welcome
        let epoch = source.generation
        let request = source.request
        merging = true
        button.show(title: confirmation == nil ? "Checking revision…" : "Merging…", style: .normal, enabled: false)
        let call = chat.enqueue(on: link, ofHost: source.activity.selection.hostID, checking: { [weak self, weak button] in
            guard let self, let button, button.superview === self, !button.isHiddenOrHasHiddenAncestor,
                  !button.visibleRect.isEmpty, !PageCover.isCovered(button), message.isEmpty,
                  current(id), mergeSource() == source else { return false }
            if let (target, method) = confirmation {
                guard prepared == target, self.method == method, attempted != target, source.matches(target) else { return false }
                attempted = target
            }
            return true
        }) { connection -> MergeReply in
            guard connection.chatActionGeneration == epoch else { throw ChatController.Unsent() }
            if let (target, method) = confirmation {
                return .submitted(try await connection.confirmPullMerge(target, method: method, generation: epoch, expectedHostID: host))
            }
            return .prepared(try await connection.preparePullMerge(request, generation: epoch, expectedHostID: host))
        }
        Task { [weak self, weak owner] in
            let result = await call.result
            let same = await link.chatActionGeneration == epoch
            if confirmation != nil { owner?.finishMerge() }
            guard let self else { return }
            merging = false
            guard disclosure == id else { return redraw() }
            guard same, message.isEmpty, current(id), mergeSource() == source, button.superview === self,
                  !button.isHiddenOrHasHiddenAncestor, !button.visibleRect.isEmpty, !PageCover.isCovered(button)
            else { return status(confirmation == nil ? mergeChanged : mergeUncertain, id) }
            switch result {
            case .success(.prepared(let target)):
                guard source.matches(target) else { return status(mergeChanged, id) }
                guard attempted != target else { return status(mergeUncertain, id) }
                prepared = target
                redraw()
            case .success(.submitted(let request)):
                guard request.number == source.activity.number, request.url.utf8.elementsEqual(source.activity.url.utf8)
                else { return status(mergeUncertain, id) }
                status(request.state == .merged ? "Merged on GitHub." : "The pull request is still open. Check its status on GitHub.", id)
            case .failure(is ChatController.Unsent):
                status(mergeChanged, id)
            case .failure:
                status(confirmation == nil ? "Could not verify this revision. Check the Mac version, branch and GitHub access." : mergeUncertain, id)
            }
        }
    }

    // MARK: The inline disclosure, inside the existing Checks scroll view

    private func label(_ text: String, _ id: String, meta: Bool = false) {
        let field = NSTextField(wrappingLabelWithString: text)
        field.identifier = .init("review.activity." + id)
        field.font = meta ? Theme.Review.metaFont : Theme.Font.ui(Theme.Review.textSize)
        field.textColor = meta ? Theme.Color.soft : Theme.Color.text
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        addSubview(field)
    }

    private func button(_ title: String, _ id: String, main: Bool = false, press: @escaping @MainActor () -> Void) {
        let button = SheetFootButton()
        button.identifier = .init("review.activity." + id)
        button.show(title: title, style: main ? .main : .normal, enabled: true)
        button.setAccessibilityLabel(title)
        button.onPress = press
        addSubview(button)
    }

    func redraw() {
        subviews.forEach { $0.removeFromSuperview() }
        isHidden = target == nil
        defer { onResize() }
        guard let target else { return }
        button(expanded ? "Hide review activity" : "Review activity", "toggle") { [weak self] in
            guard let self else { return }
            if expanded { dismiss() } else { open() }
        }
        guard let id = disclosure else { return }
        if message.isEmpty, let source = mergeSource() {
            if merge == nil { merge = source }
            if merge == source { showMerge(source, id) }
        }
        if let details {
            if details.cut { label("The Mac returned only part of the activity.", "cut", meta: true) }
            for (index, note) in details.reviews.reversed().enumerated() {
                let author = note.author.isEmpty ? "Unknown reviewer" : note.author
                let verdict = note.state.replacingOccurrences(of: "_", with: " ").lowercased()
                label(verdict.isEmpty ? author : "\(author) · \(verdict)", "author.\(index)", meta: true)
                if !note.body.isEmpty { label(note.body, "note.\(index)") }
            }
            for (index, note) in details.comments.reversed().enumerated() {
                label(note.author.isEmpty ? "Unknown commenter" : note.author, "commenter.\(index)", meta: true)
                if !note.body.isEmpty { label(note.body, "comment.\(index)") }
            }
            if details.reviews.isEmpty && details.comments.isEmpty { label("No review activity yet.", "empty") }
        }
        if !message.isEmpty { return label(message, "status") }
        guard let details, target.actionable(details) else { return }
        if sending { return label("Waiting for the previous request…", "status") }
        if choices.isEmpty { return label("An idle chat in this workspace is needed to draft a reply.", "noChats") }
        addSubview(shellLine())
        label("Choose a chat for a draft", "choose")
        for (index, chat) in choices.enumerated() {
            let title = ReviewActivityTarget.title(chat)
            button(selected == chat ? "✓ " + title : title, "chat.\(index)") { [weak self] in self?.choose(chat, id) }
        }
        guard let selected else { return }
        label([target.host, target.selection.workspace.label, ReviewActivityTarget.title(selected)].joined(separator: " · "), "destination")
        if alreadyAsked(target, selected), let attempt { return label(attempt.message, "status") }
        label(target.prompt, "prompt", meta: true)
        button("Ask the agent", "confirm", main: true) { [weak self] in self?.confirm(id, destination: selected) }
    }

    func place(width: CGFloat, top: CGFloat) -> CGFloat {
        guard !isHidden else { return 0 }
        let look = Theme.Review.self
        let inner = max(0, width - 2 * look.rowPaddingX)
        var y = CGFloat.zero
        for row in subviews {
            y += look.checkGap
            let height: CGFloat
            if let field = row as? NSTextField {
                let box = NSRect(x: 0, y: 0, width: inner, height: .greatestFiniteMagnitude)
                height = ceil(field.cell?.cellSize(forBounds: box).height ?? look.checkRowHeight)
            } else {
                height = row is NSButton ? look.checkRowHeight : 1
            }
            row.frame = NSRect(x: look.rowPaddingX, y: y, width: inner, height: height)
            y += height
        }
        frame = NSRect(x: 0, y: top, width: width, height: y + look.checkGap)
        return frame.height
    }
}
