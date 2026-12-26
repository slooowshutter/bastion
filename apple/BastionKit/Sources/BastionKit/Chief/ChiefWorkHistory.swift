import CryptoKit
import Foundation
import SwiftUI

/// The label is local to the inspected transcript. Only the typed reference goes back to the host.
struct ChiefLinkChoice: Identifiable {
    let source: BNChiefWorkLink
    let label: String
    var id: BNChiefWorkLink { source }

    static func messages(_ state: ChatState, thread: String) -> [Self] {
        guard state.chat.chatID == thread else { return [] }
        let queued = Set(state.queue.map(\.id))
        return state.entries.reversed().compactMap { entry in
            guard entry.author == .owner, !entry.isStreaming, entry.id.hasPrefix("prompt-"),
                  case .item(let item) = entry.body, item.kind == .userMessage, !item.synthetic,
                  entry.id == item.itemID else { return nil }
            let prompt = String(entry.id.dropFirst("prompt-".count))
            guard BastionID.isValid(prompt), !queued.contains(prompt) else { return nil }
            let label = item.blocks.compactMap { block -> String? in
                if case .text(let text) = block.block { return text }
                return nil
            }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let message = BNChiefWorkLink.with {
                $0.kind = .message
                $0.chatID = thread
                $0.promptID = prompt
            }
            return Self(source: message, label: label.isEmpty ? "Message with attachment" : label)
        }
    }

    /// The answer can change while the original question stays the same.
    static func revision(_ item: BNChiefItem) throws -> Data {
        var open = item
        open.answeredMs = 0
        open.choiceID = ""
        open.note = ""
        return Data(SHA256.hash(data: try open.serializedData()))
    }

    static func revision(_ item: BNPlanItem) throws -> Data {
        var open = item
        open.answer = ""
        return Data(SHA256.hash(data: try open.serializedData()))
    }

    static func isCurrent(_ link: BNChiefWorkLink, in state: WorkState) throws -> Bool {
        guard !link.unavailable else { return false }
        switch link.kind {
        case .item:
            guard let item = state.chief.item(link.itemID), ChiefState.isOpen(item) else { return false }
            return try revision(item) == link.sourceRevision
        case .question:
            guard let item = state.chief.plan(link.planID)?.items.first(where: { $0.number == link.number }),
                  item.kind == .questionForOwner else { return false }
            return try revision(item) == link.sourceRevision
        default: return true
        }
    }

    static func assignments(_ page: BNChiefWork) -> [Self] {
        page.work.compactMap { work in
            guard work.link.kind == .action, !work.link.unavailable, work.hasAttempt else { return nil }
            let started = Date(timeIntervalSince1970: Double(work.attempt.startedMs) / 1_000)
            return Self(source: work.link, label: work.title + " · " + started.formatted(date: .abbreviated, time: .standard))
        }
    }

    static func sources(_ state: WorkState, thread: String) throws -> [Self] {
        var result: [Self] = []
        for plan in state.chief.plans where plan.threadID == thread {
            for lane in plan.lanes {
                for task in lane.tasks {
                    let source = BNChiefWorkLink.with {
                        $0.kind = .task
                        $0.planID = plan.planID
                        $0.laneID = lane.laneID
                        $0.taskID = task.taskID
                    }
                    result.append(Self(source: source, label: "Task · " + lane.title + " / " + task.title))
                }
            }
            for item in plan.items where item.kind == .questionForOwner {
                let version = try revision(item)
                let source = BNChiefWorkLink.with {
                    $0.sourceRevision = version
                    $0.kind = .question
                    $0.planID = plan.planID
                    $0.number = item.number
                }
                result.append(Self(source: source, label: "Question · " + plan.title + " / " + item.note))
            }
        }
        for item in state.chief.items where item.threadID == thread {
            let version = try revision(item)
            let source = BNChiefWorkLink.with {
                $0.kind = .item
                $0.itemID = item.itemID
                $0.sourceRevision = version
            }
            result.append(Self(source: source, label: "Needs you · " + item.title))
        }
        for action in state.chief.actions where action.threadID == thread && action.kind != .stopChat {
            let source = BNChiefWorkLink.with { $0.kind = .action; $0.actionID = action.actionID }
            result.append(Self(source: source, label: "Assignment " + action.actionID))
        }
        return result.filter { ChiefWork.valid($0.source) }
    }
}

private extension BNChiefWorkLink {
    var reference: Self {
        var link = self
        link.unavailable = false
        return link
    }

    var descriptionForOwner: String {
        switch kind {
        case .message: "Owner message"
        case .item: "Needs you"
        case .question: "Plan question \(number)"
        case .task: "Plan task"
        case .action: "Chief assignment"
        default: "Unknown source"
        }
    }
}

/// A private history is requested only when the owner opens this panel.
public struct ChiefWorkHistory: View {
    private let session: ChiefWorkSession
    private let messages: [ChiefLinkChoice]
    private let openWork: ((BNChiefWorkEntry) -> Void)?
    @State private var page: BNChiefWork?
    @State private var recent: (thread: String, choices: [ChiefLinkChoice])?
    @State private var generation: Int?
    @State private var failure: String?
    @State private var busy = false
    @State private var origin: BNChiefWorkLink?
    @State private var title = ""
    @State private var visit = UUID()

    public init(session: ChiefWorkSession, chat: ChatState? = nil, openWork: ((BNChiefWorkEntry) -> Void)? = nil) {
        self.session = session
        self.openWork = openWork
        messages = chat.map { ChiefLinkChoice.messages($0, thread: session.id.thread) } ?? []
    }

    private var thread: BNReadChiefWork { .with { $0.threadID = session.id.thread } }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Requests", systemImage: "list.bullet.rectangle").font(.title2.bold())
                    Spacer()
                    if busy { ProgressView() }
                    Button("Refresh", systemImage: "arrow.clockwise") { load(page?.target ?? thread) }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Refresh request history")
                }
                if let failure { Text(failure).foregroundStyle(.orange) }
                if let page {
                    let checked = Date(timeIntervalSince1970: Double(page.checkedMs) / 1_000)
                    Text("Checked \(checked.formatted(date: .abbreviated, time: .standard))").font(.caption).foregroundStyle(.secondary)
                    if page.cut {
                        Text("Partial history. Open an individual request to inspect its sources.").foregroundStyle(.orange)
                    }
                    if page.target != thread { Button("This conversation’s requests") { load(thread) } }
                    if let threads = session.current?.chiefThreads, threads.count > 1 {
                        Menu("Browse another conversation") {
                            ForEach(threads, id: \.chatID) { conversation in
                                Button(conversation.title.isEmpty ? "Untitled conversation" : conversation.title) {
                                    load(.with { $0.threadID = conversation.chatID })
                                }
                            }
                        }
                        if let owner = threads.first(where: { $0.chatID == page.target.threadID }) {
                            Text(verbatim: owner.title).font(.subheadline.weight(.medium))
                        }
                    }
                    if !messages.isEmpty && page.target.threadID == session.id.thread {
                        sourcePicker(page)
                    }
                    if page.requests.isEmpty {
                        Text(page.target.promptID.isEmpty ? "No requests in this conversation yet." : "This message has no linked requests.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.requests, id: \.requestID) { request in
                        requestView(request, in: page)
                    }
                    if !page.work.isEmpty {
                        Divider()
                        Text("Work and decisions").font(.headline)
                        Text("Shared work appears once. Editing a link never starts or stops a task.")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(page.work.enumerated()), id: \.offset) { _, work in
                            workView(work, in: page)
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(busy)
        }
        .task(id: session.id) {
            let token = UUID()
            visit = token
            recent = nil
            generation = await session.ready()
            if !Task.isCancelled, token == visit { load(thread) }
        }
        .onDisappear {
            visit = UUID()
            page = nil
            recent = nil
            generation = nil
            busy = false
        }
    }

    @ViewBuilder private func sourcePicker(_ page: BNChiefWork) -> some View {
        VStack(alignment: .leading) {
            Menu("Choose an owner message") {
                ForEach(messages) { message in
                    Button(message.label) { origin = message.source; title = "" }
                }
            }
            if let origin, let chosen = messages.first(where: { $0.source == origin }) {
                Text(verbatim: chosen.label).lineLimit(4)
                Button("Find requests for this message") {
                    var selected = thread
                    selected.chatID = origin.chatID
                    selected.promptID = origin.promptID
                    load(selected)
                }
                if page.target.requestID.isEmpty && !page.cut && page.target.threadID == session.id.thread {
                    TextField("What should be accomplished?", text: $title, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    let create = ChiefWork.change(.create, in: page, link: origin, title: title)
                    Button("Create request") { if let create { load(page.target, change: create) } }
                        .disabled(create == nil)
                }
            }
        }
    }

    private func requestView(_ request: BNChiefRequest, in page: BNChiefWork) -> some View {
        let choices = Result { try session.current.map { try ChiefLinkChoice.sources($0, thread: request.threadID) } ?? [] }
        let options: [ChiefLinkChoice]
        switch choices {
        case .success(let sources):
            let known = Set(sources.map(\.source))
            let prior = recent.flatMap { $0.thread == request.threadID ? $0.choices : nil } ?? []
            options = messages + sources + prior.filter { !known.contains($0.source) }
        case .failure: options = messages
        }
        let used = Set(request.links.filter { !$0.unavailable }.map(\.reference))
        let available = options.filter { !used.contains($0.source) }
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(verbatim: request.title).font(.headline)
            if let owner = session.current?.chiefThreads.first(where: { $0.chatID == request.threadID }) {
                Text("Responsible conversation · " + (owner.title.isEmpty ? "Untitled" : owner.title)).font(.caption)
            }
            if page.target.requestID != request.requestID {
                Button("Inspect request") {
                    var target = BNReadChiefWork.with { $0.threadID = request.threadID }
                    target.requestID = request.requestID
                    load(target)
                }
            }
            ForEach(request.links, id: \.self) { link in
                HStack(alignment: .top) {
                    let matched = options.first { $0.source == link.reference }?.label
                    let label = link.unavailable ? link.descriptionForOwner + " · unavailable" : matched ?? link.descriptionForOwner
                    Text(verbatim: label).font(.subheadline).lineLimit(3)
                    Spacer()
                    if let detach = ChiefWork.change(.detach, in: page, request: request, link: link) {
                        Button("Unlink") { load(page.target, change: detach) }
                            .accessibilityLabel("Unlink \(label) from \(request.title)")
                    }
                }
                if link.kind == .message, !link.unavailable {
                    Button("Show related requests") {
                        var target = thread
                        target.chatID = link.chatID
                        target.promptID = link.promptID
                        load(target)
                    }
                    .font(.caption)
                }
            }
            if case .failure = choices {
                Text("Couldn’t verify the available decisions. Refresh to try again.").foregroundStyle(.orange)
            }
            if !available.isEmpty, !page.cut {
                Menu("Link message, work or decision") {
                    if available.contains(where: { $0.source.kind == .message }) {
                        Section("Messages from the open conversation") {
                            ForEach(available.filter { $0.source.kind == .message }) { choice in
                                linkButton(choice, to: request, in: page)
                            }
                        }
                    }
                    ForEach(available.filter { $0.source.kind != .message }) { choice in
                        linkButton(choice, to: request, in: page)
                    }
                }
            }
        }
    }

    private func linkButton(_ choice: ChiefLinkChoice, to request: BNChiefRequest, in page: BNChiefWork) -> some View {
        Button(choice.label) {
            if let change = ChiefWork.change(.attach, in: page, request: request, link: choice.source) {
                load(page.target, change: change)
            }
        }
    }

    @ViewBuilder private func workView(_ work: BNChiefWorkEntry, in page: BNChiefWork) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(work.title.isEmpty ? work.link.descriptionForOwner : work.title).bold()
            if work.requestIds.count > 1 { Label("Shared across \(work.requestIds.count) requests", systemImage: "link") }
            let related = page.requests.filter { work.requestIds.contains($0.requestID) }.map(\.title)
            if !related.isEmpty { Text(related.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            if work.link.unavailable {
                Text("Source unavailable").foregroundStyle(.secondary)
            } else {
                if !work.status.isEmpty { Text(verbatim: work.status) }
                if work.hasAttempt { ChiefAttemptDetails(attempt: work.attempt) }
                if !work.previous.isEmpty {
                    DisclosureGroup("Previous attempts") {
                        ForEach(work.previous, id: \.promptID) { ChiefAttemptDetails(attempt: $0) }
                    }
                }
                ForEach(Array(work.evidence.enumerated()), id: \.offset) { _, fact in
                    VStack(alignment: .leading) {
                        Text(fact.source + " · " + (fact.freshness.isEmpty ? "Freshness unknown" : fact.freshness)).font(.subheadline.bold())
                        Text(verbatim: fact.summary)
                        let observed = fact.observedMs > 0
                            ? Date(timeIntervalSince1970: Double(fact.observedMs) / 1_000).formatted() : "Time unknown"
                        Text([fact.scope, fact.head, observed].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if work.hasInputTokens || work.hasOutputTokens {
                    let input = work.hasInputTokens ? work.inputTokens.formatted() : "unknown"
                    let output = work.hasOutputTokens ? work.outputTokens.formatted() : "unknown"
                    Text("Measured tokens · \(input) in · \(output) out").font(.caption)
                }
                if let openWork, !work.link.planID.isEmpty || !work.workspaceID.isEmpty
                    || (work.link.kind == .item && session.current?.chief.item(work.link.itemID) != nil) {
                    Button("Open " + work.link.descriptionForOwner) {
                        do {
                            guard let state = session.current, try ChiefLinkChoice.isCurrent(work.link, in: state) else {
                                failure = "This decision changed or closed. Refresh to see the latest work."
                                return
                            }
                            openWork(work)
                        } catch {
                            failure = "Couldn’t verify this decision. Refresh to try again."
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load(_ target: BNReadChiefWork, change: BNChangeChiefRequest? = nil) {
        guard !busy else { return }
        guard let generation, session.current != nil else {
            page = nil
            failure = "Reconnect to the original Mac and reopen Requests."
            return
        }
        let token = visit
        busy = true
        failure = nil
        Task {
            defer { if token == visit { busy = false } }
            guard token == visit else { return }
            do {
                if let change, change.edit == .attach {
                    guard let state = session.current, try ChiefLinkChoice.isCurrent(change.link, in: state) else {
                        failure = "This decision changed or closed. Refresh to see the latest work."
                        return
                    }
                }
                let result = try await session.read(target, change: change, generation: generation)
                guard token == visit else { return }
                if change?.edit == .create { title = "" }
                // Keep only public choices when drilling into a request on a partial thread page.
                if target.requestID.isEmpty && target.promptID.isEmpty {
                    recent = (target.threadID, ChiefLinkChoice.assignments(result))
                }
                page = result
            } catch {
                guard token == visit else { return }
                page = nil
                recent = nil
                failure = (error as? CommandError)?.message
                    ?? (change == nil ? "Can’t verify this history. Refresh to check again."
                        : "The Mac didn’t confirm the change. Refresh to check the current links.")
            }
        }
    }
}
