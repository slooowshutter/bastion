import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A1301. The `.env` view in the fixture's dock window: the sample's `web/.env.local` (the web's own sample,
// its values made up) opens organized; Show reveals one value and Hide masks it again; a click on a line number
// shows Raw at that line; the Raw pick is kept for the next env file; the form adds a key, and the text sent to
// `write_file` is the web's (testing-ui/tests/env/env-view.mjs, the "+" part). No value of a key is in a label of
// accessibility, in a text of the page or in a tooltip until the owner clicks Show.

private let a1301Shots: URL = {
    let url = shotsDir.appendingPathComponent("a1301")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()

/// The fixture's dock window (`--fixture`) with an env file of its sample in front, laid out.
@MainActor
private final class EnvScene {
    let scene: A905Scene
    var root: NSView { scene.root }
    var review: ReviewController

    init(_ path: String = Fixture.envLocal) throws {
        scene = try A905Scene(theme: "graphite")
        review = try #require(scene.controller.review)
        review.openFile(path, line: nil)
        scene.root.layoutSubtreeIfNeeded()
    }

    func finish() { scene.finish() }

    var tab: EnvTab? { find(root, EnvID.tab) as? EnvTab }

    func picture(_ name: String) throws {
        root.layoutSubtreeIfNeeded()
        try Snapshotter.png(of: root, size: root.bounds.size).write(to: a1301Shots.appendingPathComponent(name))
    }
}

/// The row of `key` on the page (the first one of that key).
@MainActor
private func row(_ page: EnvView, _ key: String, line: Int? = nil) throws -> EnvRowView {
    try #require(page.rowViews.first { $0.row.key == key && (line == nil || $0.row.line == line) }, "no row \(key)")
}

/// Every text a person or an assistive app could read under `view`: labels and values of accessibility, tooltips,
/// the texts of fields, what a masked value draws.
@MainActor
private func readable(_ view: NSView) -> [String] {
    var out: [String] = []
    // What assistive apps read: the labels and values of the views that are elements of accessibility.
    if view.isAccessibilityElement() {
        if let label = view.accessibilityLabel() { out.append(label) }
        if let value = view.accessibilityValue() { out.append("\(value)") }
    }
    if let tip = view.toolTip { out.append(tip) }
    if let field = view as? NSTextField { out.append(field.stringValue) }
    if let button = view as? EnvValueButton { out.append(button.drawnText) }
    for child in view.subviews { out.append(contentsOf: readable(child)) }
    return out
}

/// The values that are masked on the page and not shown: none may be read anywhere.
@MainActor
private func hiddenValues(_ page: EnvView) -> [String] {
    page.rowViews.filter { $0.shown.hidden && !$0.open && !$0.row.missing }.map(\.row.value)
}

@MainActor @Test func a1301_anEnvFileOfTheSampleOpensOrganizedAsTheWebDoes() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let tab = try #require(scene.tab)
    // The tab of the file holds the `.env` view around the file's editor.
    #expect(scene.scene.dock.panel("file:\(Fixture.envLocal)")?.view === tab)
    #expect(isShown(scene.root, EnvID.page) && isShown(scene.root, EnvID.organized))
    #expect(tab.mode == .organized && tab.modeSwitch.value == "organized")
    // The web's own check: "41 variables in 19 services · 2 missing from .env.example".
    #expect(text(scene.root, EnvID.summary) == "41 variables in 19 services · 2 missing from .env.example")
    let page = tab.page
    #expect(page.visibleGroups.map(\.name) == [
        "App", "Supabase", "Postgres", "Redis", "Upstash QStash", "Cloudflare R2", "MongoDB", "Qdrant", "Google Cloud", "BigQuery", "OpenAI",
        "Anthropic", "Strava", "Stripe", "Apple push", "PostHog", "Sentry", "Resend", "Email", "Other",
    ])
    #expect(page.rowViews.count == 44)
    // The masks, the tags and the missing keys of the web's picture.
    #expect(try row(page, "STRIPE_SECRET_KEY").valueButton?.drawnText == "sk_test_•••• 53 chars")
    #expect(try row(page, "DATABASE_URL").valueButton?.drawnText == "postgresql://postgres:••••@127.0.0.1:54322/postgres 55 chars")
    #expect(try row(page, "APNS_PRIVATE_KEY").valueButton?.drawnText == "private key •••• 5 lines")
    #expect(try row(page, "UPSTASH_REDIS_REST_URL").valueButton == nil)
    #expect(try row(page, "STRIPE_WEBHOOK_SECRET").tags.map(\.text) == ["Commented out"])
    #expect(try row(page, "NEXT_PUBLIC_APP_URL", line: 5).tags.map(\.text) == ["Replaced", "Public"])
    #expect(try row(page, "RESEND_API_KEY").tags.map(\.text) == ["Missing"])
    #expect(try row(page, "RESEND_API_KEY").setButton != nil && row(page, "RESEND_API_KEY").copyButton == nil)
    #expect(try row(page, "LOG_LEVEL").accessibilityLabel() == "LOG_LEVEL, info in production")
    // The editor's hint of ⌘-click gives its place to the switch, in both modes.
    #expect(!isShown(scene.root, EditorID.hint))
    // Nothing of a masked value can be read: no label, no value, no tooltip, no text.
    let texts = readable(scene.root)
    for value in hiddenValues(page) {
        #expect(!texts.contains { $0.contains(value) }, "a masked value can be read")
    }
    try scene.picture("env-local-organized.png")
    // The end of the list, from Stripe on, as the web's picture scrolled to its end.
    if let stripe = find(scene.root, EnvID.group("Stripe")), let clip = stripe.enclosingScrollView?.contentView {
        clip.scroll(to: NSPoint(x: 0, y: stripe.frame.minY))
        stripe.enclosingScrollView?.reflectScrolledClipView(clip)
    }
    try scene.picture("env-local-end.png")
}

@MainActor @Test func a1301_showRevealsOneValueAndHideMasksItAgain() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let page = try #require(scene.tab).page
    let stripe = try row(page, "STRIPE_SECRET_KEY")
    let id = EnvID.value(envRowID(stripe.row))
    let button = try #require(stripe.valueButton)
    #expect(button.accessibilityLabel() == "Show the value of STRIPE_SECRET_KEY" && button.accessibilityValue() == nil)

    #expect(press(scene.root, id))
    #expect(stripe.open && button.drawnText == stripe.row.value)
    #expect(button.accessibilityLabel() == "Hide the value of STRIPE_SECRET_KEY")
    #expect(button.accessibilityValue() as? String == stripe.row.value)
    // One value only: every other masked value stays masked.
    #expect(page.rowViews.filter(\.open).map(\.row.key) == ["STRIPE_SECRET_KEY"])
    let others = readable(scene.root)
    for value in hiddenValues(page) { #expect(!others.contains { $0.contains(value) }) }
    stripe.scrollToVisible(stripe.bounds)
    try scene.picture("env-local-shown.png")

    #expect(press(scene.root, id))
    #expect(!stripe.open && button.drawnText == "sk_test_•••• 53 chars" && button.accessibilityValue() == nil)
    #expect(!readable(scene.root).contains { $0.contains(stripe.row.value) })
}

@MainActor @Test func a1301_aLineNumberShowsRawAtThatLineAndIsNoPick() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let tab = try #require(scene.tab)
    let database = try row(tab.page, "DATABASE_URL")
    #expect(press(scene.root, EnvID.line(envRowID(database.row))))
    scene.root.layoutSubtreeIfNeeded()
    #expect(tab.mode == .raw && tab.page.isHidden && tab.modeSwitch.value == "raw")
    let code = try #require(find(tab.editor, EditorID.code) as? CodeView)
    #expect(code.cursorLine == 14 && !code.isHiddenOrHasHiddenAncestor)
    // A jump is not a pick: the next env file opens organized.
    #expect(EnvTab.store.string(forKey: EnvTab.modeKey) != "raw")
    scene.review.openFile(Fixture.envSample, line: nil)
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.tab?.mode == .organized && scene.tab?.path == Fixture.envSample)
}

@MainActor @Test func a1301_theFormSaysWhereAKeyLands() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let page = try #require(scene.tab).page
    #expect(press(scene.root, EnvID.add))
    let draft = try #require(find(scene.root, EnvID.draft) as? EnvDraftView)
    #expect(draft.window?.firstResponder === draft.keyField.currentEditor())
    // What people type becomes a key; a key of another service says where it goes.
    #expect(type(scene.root, EnvID.draftKey, "stripe webhook"))
    #expect(draft.keyField.stringValue == "STRIPE_WEBHOOK" && draft.note.text == "Goes to Stripe" && draft.addButton.isEnabled)
    try scene.picture("env-local-draft-top.png")
    // A key that ends with "_" is not whole yet; a key the file has is refused with its line.
    #expect(type(scene.root, EnvID.draftKey, "stripe_"))
    #expect(draft.note.text.isEmpty && !draft.addButton.isEnabled)
    #expect(type(scene.root, EnvID.draftKey, "cron secret"))
    #expect(draft.note.text == "Already on line 7" && !draft.addButton.isEnabled)
    // A form at the top empties the filter; Cancel closes it.
    #expect(press(scene.root, EnvID.draftCancel))
    #expect(find(scene.root, EnvID.draft) == nil && page.draft == nil)
}

@MainActor @Test func a1301_aMissingKeysLineOpensTheTemplateThere() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let page = try #require(scene.tab).page
    let resend = try row(page, "RESEND_API_KEY")
    #expect(resend.row.missing && resend.row.line == 55)
    #expect(press(scene.root, EnvID.line(envRowID(resend.row))))
    scene.root.layoutSubtreeIfNeeded()
    let template = try #require(scene.tab)
    #expect(template.path == Fixture.envSample && template.mode == .organized)
    #expect(template.page.rowView(line: 55)?.row.key == "RESEND_API_KEY" && template.page.rowView(line: 55)?.isFlashing == true)
}

@MainActor @Test func a1301_theRawPickIsKeptForTheNextEnvFile() throws {
    let kept = EnvTab.store
    EnvTab.store = MemoryDefaults()
    defer { EnvTab.store = kept }
    let scene = try EnvScene()
    defer { scene.finish() }
    #expect(press(scene.root, EnvID.raw))
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.tab?.mode == .raw && scene.tab?.page.isHidden == true)
    #expect(EnvTab.store.string(forKey: EnvTab.modeKey) == "raw")
    // The template opens in Raw, and shows its values once organized again ("a template, values shown").
    scene.review.openFile(Fixture.envSample, line: nil)
    scene.root.layoutSubtreeIfNeeded()
    let template = try #require(scene.tab)
    #expect(template.path == Fixture.envSample && template.mode == .raw)
    #expect(press(scene.root, EnvID.organized))
    scene.root.layoutSubtreeIfNeeded()
    #expect(!template.page.isHidden && text(scene.root, EnvID.summary) == "43 variables in 18 services · a template, values shown")
    #expect(template.page.rowViews.allSatisfy { !$0.shown.hidden })
}

@MainActor @Test func a1301_theFilterAndTheHeadingsAreTheWebs() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let page = try #require(scene.tab).page
    #expect(type(scene.root, EnvID.filter, "stripe"))
    #expect(page.visibleGroups.map(\.name) == ["Stripe"])
    // The filter reads a comment, and a value only when it is not masked.
    #expect(type(scene.root, EnvID.filter, "info in production"))
    #expect(page.rowViews.map(\.row.key) == ["LOG_LEVEL"])
    #expect(type(scene.root, EnvID.filter, "sk_test_FAKE"))
    #expect(page.rowViews.isEmpty && text(scene.root, EnvID.summary)?.hasPrefix("41 variables") == true)
    #expect(type(scene.root, EnvID.filter, ""))
    #expect(press(scene.root, EnvID.byHeading))
    #expect(page.visibleGroups.map(\.name).contains("Supabase, the local stack (supabase start)"))
    #expect(page.visibleGroups.last?.name == "Missing here")
    #expect(text(scene.root, EnvID.summary) == "41 variables under 11 headings · 2 missing from .env.example")
    try scene.picture("env-local-headings.png")
    #expect(press(scene.root, EnvID.byService))
    #expect(page.visibleGroups.first?.name == "App")
}

@MainActor @Test func a1301_everyOtherFileStillOpensTheEditor() throws {
    let scene = try EnvScene(Fixture.reviewFile)
    defer { scene.finish() }
    #expect(scene.tab == nil)
    #expect(scene.scene.dock.panel("file:\(Fixture.reviewFile)")?.view is EditorView)
}

@MainActor @Test func a1301_copyGivesTheValueAndANarrowTabPutsItUnderItsKey() throws {
    let scene = try EnvScene()
    defer { scene.finish() }
    let page = try #require(scene.tab).page
    var copied: [String] = []
    page.copyValue = { copied.append($0) }
    let stripe = try row(page, "STRIPE_SECRET_KEY")
    #expect(press(scene.root, EnvID.copy(envRowID(stripe.row))))
    #expect(copied == [stripe.row.value])
    // The web's container query: at 640 points or less the value goes under its key.
    let wide = stripe.height(forWidth: 700)
    page.frame.size.width = 600
    page.layoutSubtreeIfNeeded()
    #expect(stripe.narrow && stripe.height(forWidth: 584) > wide)
    #expect(stripe.valueButton.map { $0.frame.minY > 20 } == true)
    #expect(press(scene.root, EnvID.add))
    try Snapshotter.png(of: page, size: NSSize(width: 600, height: 640)).write(to: a1301Shots.appendingPathComponent("env-local-narrow.png"))
}

@MainActor @Test func a1301_theSmallestChangeKeepsEveryCharacterWhole() {
    #expect(EnvTab.change(from: "A=1\nC=3\n", to: "A=1\nB=2\nC=3\n") == (NSRange(location: 4, length: 0), "B=2\n"))
    #expect(EnvTab.change(from: "", to: "A=1\n") == (NSRange(location: 0, length: 0), "A=1\n"))
    #expect(EnvTab.change(from: "A=1\n\n\n", to: "A=1\nB=2\n") == (NSRange(location: 4, length: 1), "B=2"))
    // Two emoji with the same first half: the change starts at the character, not in it.
    let change = EnvTab.change(from: "X=😀", to: "X=😁")
    #expect(change.range == NSRange(location: 2, length: 2) && change.text == "😁")
}

// MARK: - Adding keys, on a host

/// What the host has on disk, and every `write_file` it got.
private struct Disk: Sendable {
    var local = Fixture.envLocalText
    var revision = 1
    var writes: [BNWriteFile] = []
}

private func a1301Answers(_ disk: Shared<Disk>, binary: Bool = false) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .readFile(let read):
            switch read.path {
            case Fixture.envLocal:
                if binary {
                    var file = BNFileContent()
                    file.path = read.path
                    file.revision = "r1"
                    file.binary = true
                    return .file(file)
                }
                return a35File(read.path, disk.value.local, revision: "r\(disk.value.revision)", withData: read.maxBytes > 0)
            case Fixture.envSample:
                return a35File(read.path, Fixture.envSampleText, revision: "t1", withData: read.maxBytes > 0)
            default:
                return a35Error(.notFound, "no such file")
            }
        case .writeFile(let write):
            var next = disk.value
            next.writes.append(write)
            next.local = String(decoding: write.data, as: UTF8.self)
            next.revision += 1
            disk.value = next
            return a35File(write.path, "", revision: "r\(next.revision)", written: true, withData: false)
        case .listFiles: return .files(BNFileList())
        case .diffWorkspace:
            var diff = BNWorkspaceDiff()
            diff.base = "origin/main"
            return .diff(diff)
        default: return nil
        }
    }
}

/// Opens `web/.env.local` from the host, and waits for its page with the template's missing keys.
@MainActor
private func openOnHost(_ bench: A35Bench) async throws -> EnvTab {
    bench.review.filePollInterval = 3600
    bench.review.openFile(Fixture.envLocal, line: nil)
    try await a35Until("the page shows the file and its template") {
        bench.layout()
        guard let tab = find(bench.root, EnvID.tab) as? EnvTab else { return false }
        return !tab.page.isHidden && tab.page.missing.count == 2
    }
    return try #require(find(bench.root, EnvID.tab) as? EnvTab)
}

/// The keyboard's Return in a field of the form, as the field editor sends it.
@MainActor
private func pressReturn(in field: NSTextField) throws {
    let window = try #require(field.window)
    #expect(window.makeFirstResponder(field))
    let editor = try #require(field.currentEditor())
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
}

@MainActor @Test func a1301_theFormAddsKeysAndWritesTheWebsText() async throws {
    let disk = Shared(Disk())
    try await withA35(answer: a1301Answers(disk)) { bench in
        let tab = try await openOnHost(bench)
        let page = tab.page
        // The template was found by its place: `web/.env.local.example` first, then `web/.env.example`.
        let reads = await bench.commands { if case .readFile(let read) = $0, read.maxBytes > 0 { read.path } else { nil } }
        #expect(reads.contains(Fixture.envSample) && reads.contains("web/.env.local.example"))

        // A group's "+": the key starts with the group's prefix and lands under the group's last line.
        #expect(press(bench.root, EnvID.groupAdd("Stripe")))
        let draft = try #require(find(bench.root, EnvID.draft) as? EnvDraftView)
        #expect(draft.keyField.stringValue == "STRIPE_" && !draft.addButton.isEnabled)
        #expect(type(bench.root, EnvID.draftKey, "stripe price id"))
        #expect(draft.keyField.stringValue == "STRIPE_PRICE_ID")
        #expect(type(bench.root, EnvID.draftValue, "price_1QFAKE"))
        // It lands in its own group: nothing to say.
        #expect(draft.note.text.isEmpty && draft.addButton.isEnabled)
        bench.layout()
        try Snapshotter.png(of: bench.root, size: bench.root.bounds.size).write(to: a1301Shots.appendingPathComponent("env-local-draft.png"))
        #expect(press(bench.root, EnvID.draftAdd))
        // The new row lights up at once, in its group, while the save is on its way.
        #expect(page.rowView(line: 54)?.row.key == "STRIPE_PRICE_ID" && page.rowView(line: 54)?.isFlashing == true)
        try await a35Until("the key is written") { disk.value.writes.count == 1 && !tab.editor.model.isSaving }
        var lines = Fixture.envLocalText.components(separatedBy: "\n")
        lines.insert("STRIPE_PRICE_ID=price_1QFAKE", at: 53)
        let first = try #require(disk.value.writes.first)
        // `write_file` gets the file as read and the one new line, with the revision that was read.
        #expect(first.path == Fixture.envLocal && first.baseRevision == "r1" && !first.create)
        #expect(String(decoding: first.data, as: UTF8.self) == lines.joined(separator: "\n"))
        #expect(tab.editor.model.document?.revision == "r2" && !tab.editor.isDirty)
        bench.layout()
        let added = try row(page, "STRIPE_PRICE_ID")
        #expect(added.row.line == 54 && page.visibleGroups.first { $0.name == "Stripe" }?.rows.contains { $0.key == "STRIPE_PRICE_ID" } == true)

        // The bar's "+": a key the file has is refused; a new service says it makes a group, and Return adds it.
        #expect(press(bench.root, EnvID.add))
        #expect(type(bench.root, EnvID.draftKey, "LOG_LEVEL"))
        let top = try #require(find(bench.root, EnvID.draft) as? EnvDraftView)
        #expect(top.note.text == "Already on line 6" && !top.addButton.isEnabled)
        #expect(type(bench.root, EnvID.draftKey, "loops api key"))
        #expect(type(bench.root, EnvID.draftValue, "FAKE loops 123"))
        #expect(top.note.text == "New group Loops")
        try pressReturn(in: top.valueField)
        try await a35Until("the second key is written") { disk.value.writes.count == 2 && !tab.editor.model.isSaving }
        #expect(disk.value.local.hasSuffix("\n\n# Loops\nLOOPS_API_KEY=\"FAKE loops 123\"\n"))
        #expect(disk.value.writes.last?.baseRevision == "r2")
        bench.layout()
        #expect(page.visibleGroups.contains { $0.name == "Loops" })

        // A missing key is set under the template's heading for it, and is missing no more.
        #expect(press(bench.root, EnvID.set("RESEND_API_KEY")))
        let set = try #require(find(bench.root, EnvID.draft) as? EnvDraftView)
        #expect(set.keyField.stringValue == "RESEND_API_KEY" && !set.keyField.isEditable)
        #expect(type(bench.root, EnvID.draftValue, "re_FAKE_123"))
        #expect(press(bench.root, EnvID.draftAdd))
        try await a35Until("the missing key is written") { disk.value.writes.count == 3 && !tab.editor.model.isSaving }
        #expect(disk.value.local.hasSuffix("\n# Loops\nLOOPS_API_KEY=\"FAKE loops 123\"\n\n# Email: invites and the weekly results\nRESEND_API_KEY=re_FAKE_123\n"))
        bench.layout()
        #expect(text(bench.root, EnvID.summary)?.contains("1 missing") == true)

        // Escape closes a form and writes nothing.
        #expect(press(bench.root, EnvID.byHeading))
        #expect(press(bench.root, EnvID.add))
        let heading = try #require(find(bench.root, EnvID.draft) as? EnvDraftView)
        #expect(heading.heading && find(bench.root, EnvID.draftHeading) != nil)
        #expect(type(bench.root, EnvID.draftHeading, "Feature flags"))
        #expect(type(bench.root, EnvID.draftKey, "feature group chat"))
        let window = try #require(heading.window)
        #expect(window.makeFirstResponder(heading.keyField))
        heading.keyField.currentEditor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(find(bench.root, EnvID.draft) == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(disk.value.writes.count == 3)
    }
}

@MainActor @Test func a1301_aBinaryEnvFileShowsTheEditorAlone() async throws {
    let disk = Shared(Disk())
    try await withA35(answer: a1301Answers(disk, binary: true)) { bench in
        bench.review.filePollInterval = 3600
        bench.review.openFile(Fixture.envLocal, line: nil)
        try await a35Until("the editor has the file") {
            bench.layout()
            return (find(bench.root, ReviewID.editor) as? EditorView)?.model.document?.readOnly == .binary
        }
        let tab = try #require(find(bench.root, EnvID.tab) as? EnvTab)
        #expect(tab.page.isHidden && tab.modeSwitch.isHidden)
        #expect(text(bench.root, EditorID.notice) == "Read-only: a binary file.")
    }
}
