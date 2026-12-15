import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3918Path = "Sources/Café.swift"

private func a3918Event(_ title: String = a3918Path, kind: BNToolKind = .read) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = 1
    event.tsMs = 7
    event.turnID = "turn"
    event.itemID = "call"
    event.itemCompleted.item.itemID = event.itemID
    event.itemCompleted.item.kind = .toolCall
    event.itemCompleted.item.toolKind = kind
    event.itemCompleted.item.name = kind == .read ? "Read" : "Edit"
    event.itemCompleted.item.title = title
    event.itemCompleted.item.status = .completed
    event.itemCompleted.item.output = "17→start\n18→end"
    return event
}

private func a3918State(_ event: BNAgentEvent = a3918Event()) -> ChatState {
    var state = ChatState()
    state.entries = [ChatEntry(id: event.itemID, turnID: event.turnID, tsMs: event.tsMs, body: .item(event.itemCompleted.item))]
    return state
}

private func a3918Diff(_ path: String = a3918Path) -> BNWorkspaceDiff {
    var file = BNDiffEntry()
    file.path = path
    file.status = .modified
    file.added = 1
    file.removed = 1
    var diff = BNWorkspaceDiff()
    diff.files = [file]
    diff.base = "origin/main"
    diff.mergeBase = String(repeating: "a", count: 40)
    diff.added = 1
    diff.removed = 1
    return diff
}

@Test func a3918_linkRequiresATypedObservedReadOrEditAndPreservesOrdinaryCallText() throws {
    for kind in [BNToolKind.read, .edit] {
        let state = a3918State(a3918Event(a3918Path + ":12", kind: kind))
        let link = try #require(PhoneStepFile.links(in: state, diff: a3918Diff())["call"])
        let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
        var group = PhoneStepGroup()
        for case .tools(let tools) in rows { group.add(tools, observed: .init(in: state)) }
        var step = try #require(group.steps.first)
        #expect(link.file.path == a3918Path && link.matches(step) && link.matches(in: state))
        #expect(step.output == "17→start\n18→end" && step.preview == a3918Path + ":12")
        step.observed = false
        #expect(!link.matches(step))
        var stale = state
        stale.entries[0].turnID = "other"
        #expect(!link.matches(in: stale))
        stale = state
        stale.entries[0].tsMs += 1
        #expect(!link.matches(in: stale))
        var updated = a3918Event(a3918Path + ":12", kind: kind)
        updated.itemCompleted.item.output = "a different call"
        #expect(!link.matches(in: a3918State(updated)))
        stale.entries += state.entries
        #expect(!link.matches(in: stale) && PhoneStepFile.links(in: stale, diff: a3918Diff()).isEmpty)
    }
}

@Test func a3918_noInferredSecretUnsupportedOrAmbiguousLinks() {
    for path in ["", "file.swift", "/a/file", "a//b", "a/../b", "a/.git/config", "a/.env", "a/credentials.json",
                 "a/prod.pem", "a/b:0", "a/ab\u{202e}d", "a/%2e/file", "a\\b/file"] {
        #expect(PhoneStepFile.links(in: a3918State(a3918Event(path)), diff: a3918Diff(path)).isEmpty)
    }
    let raw = "Sources/Cafe\u{301}.swift"
    let state = a3918State()
    #expect(PhoneStepFile.links(in: state, diff: a3918Diff(raw)).isEmpty)
    var duplicate = a3918Diff()
    duplicate.files += a3918Diff(raw).files
    #expect(PhoneStepFile.links(in: state, diff: duplicate).isEmpty)
    var ambiguous = a3918Diff()
    ambiguous.files += a3918Diff(a3918Path + ":12").files
    #expect(PhoneStepFile.links(in: a3918State(a3918Event(a3918Path + ":12")), diff: ambiguous).isEmpty)
    let change: [(inout BNItem) -> Void] = [
        { $0.inputCut = true }, { $0.textCut = true }, { $0.outputCut = true },
        { $0.inputJson = #"{"cut":true}"# }, { $0.redacted = true }, { $0.synthetic = true }, { $0.status = .failed },
        { $0.status = .running }, { $0.parentItemID = "parent" }, { $0.toolKind = .execute },
        { $0.title = ""; $0.inputJson = #"{"file_path":"Sources/Café.swift"}"#; $0.output = a3918Path },
    ]
    for mutate in change {
        var event = a3918Event()
        mutate(&event.itemCompleted.item)
        #expect(PhoneStepFile.links(in: a3918State(event), diff: a3918Diff()).isEmpty)
    }
    let badList: [(inout BNWorkspaceDiff) -> Void] = [
        { $0.cut = true }, { $0.files[0].binary = true }, { $0.files[0].status = .deleted },
        { $0.files[0].status = .renamed; $0.files[0].oldPath = "Sources/Other.swift" },
        { $0.files[0].clearAdded() }, { $0.files[0].oldPath = "Sources/Other.swift" },
        { $0.skipped = [.with { $0.path = a3918Path }] },
    ]
    for mutate in badList {
        var diff = a3918Diff()
        mutate(&diff)
        #expect(PhoneStepFile.links(in: state, diff: diff).isEmpty)
        #expect(PhoneChangesSummary(diff) != nil)
    }
}

@Test func a3918_readRequiresTheSameBaseByteExactFileAndCompleteChangeCounts() throws {
    let link = try #require(PhoneStepFile.links(in: a3918State(), diff: a3918Diff())["call"])
    var list = a3918Diff()
    #expect(link.matches(list))
    list.mergeBase = String(repeating: "b", count: 40)
    #expect(!link.matches(list))
    list = a3918Diff()
    list.files[0].removed += 1
    #expect(!link.matches(list))
    let raw = "Sources/Cafe\u{301}.swift"
    #expect(!link.matches(a3918Diff(raw)))
    var patch = BNFileDiff()
    patch.path = a3918Path
    patch.text = "@@ -10 +10 @@\n-old\n+new\n"
    let changes = try link.changes(patch)
    #expect(changes.hunks.count == 1 && changes.hunks.first?.lines.last?.text == "new")
    patch.cut = true
    #expect(throws: PhoneCreateError.self) { try link.changes(patch) }
    patch.cut = false
    patch.path = raw
    #expect(throws: PhoneCreateError.self) { try link.changes(patch) }
    patch.path = a3918Path
    for text in ["", "Binary files differ", "@@ -10 +10 @@\n-old\n", "@@ -10,2 +10 @@\n-old\n+new\n"] {
        patch.text = text
        #expect(throws: PhoneCreateError.self) { try link.changes(patch) }
    }
}

private actor A3918Reads {
    private(set) var lists = 0
    private(set) var files = 0

    func list() -> BNWorkspaceDiff {
        lists += 1
        return a3918Diff()
    }

    func file() -> BNFileDiff {
        files += 1
        return BNFileDiff()
    }
}

@MainActor @Test func a3918_onePreviewAndNoReadFromAnOldVisitOrChangedConnection() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: BastionID.make())
    var snapshot = phoneSnapshot(workspace: key.workspaceID)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.workspaceProgress = [.with { $0.workspaceID = key.workspaceID; $0.linesAdded = 1; $0.linesRemoved = 1 }]
    var reset = phoneSession()
    reset.chat = snapshot.chats[0]
    await setup.host.set(session: reset, for: "chat-1")
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("ready host") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("chat-1", on: key.recordID)
    await phoneEventually("live chat") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    try await setup.host.pushSessionEvent(a3918Event(), chat: "chat-1")
    snapshot.chats[0].lastSeq = 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = snapshot.chats[0] })
    await phoneEventually("same stored tool") {
        model.chat?.state.lastSeq == 1 && model.hosts.first?.work.chats.first?.lastSeq == 1
    }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: key.recordID, workspaceID: key.workspaceID))
    let reads = A3918Reads()
    let connection = try #require(model.connection(ofRecord: key.recordID))
    let entry = PhoneChangesEntry(id: key) {
        PhoneChangesSource(key: key, connectionID: ObjectIdentifier(connection), machine: "Mac",
                           list: { await reads.list() }, file: { _, _ in await reads.file() })
    }
    let preview = try #require(PhoneChangesPreview.live(model, entry: entry, values: values))
    let source = try #require(preview.steps)
    let summary = await preview.read()
    let link = try #require(summary?.stepFiles["call"])
    #expect(await reads.lists == 1)
    #expect(await reads.files == 0)
    var changed = values
    changed.tabs += values.tabs
    #expect(PhoneStepFile.Source(model, values: changed) == nil)
    changed = values
    changed.running = true
    #expect(PhoneStepFile.Source(model, values: changed) == nil)
    changed = values
    changed.thread = true
    #expect(PhoneStepFile.Source(model, values: changed) == nil)
    let hiddenVisit = source.entry(for: link, preview: preview.entry, visit: UUID(), visible: { false })
    let hidden = try #require(hiddenVisit)
    #expect(hidden.source() == nil)
    let openVisit = source.entry(for: link, preview: preview.entry, visit: UUID(), visible: { true })
    let old = try #require(openVisit)
    #expect(old.source() != nil)
    model.modelListsConnection[key.recordID, default: 0] += 1
    #expect(old.source() == nil)
    let stale = source.entry(for: link, preview: preview.entry, visit: UUID(), visible: { true })
    #expect(stale == nil)
    for visit in [hidden, old] {
        let step = try #require(visit.step)
        await #expect(throws: PhoneCreateError.self) { try await step.read() }
    }
    let commands = await setup.host.commands
    #expect(!commands.contains { command in
        switch command {
        case .diffWorkspace, .diffFile: true
        default: false
        }
    })
    #expect(await reads.lists == 1)
    #expect(await reads.files == 0)
}
