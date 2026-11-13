import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A39: the pickers of the composer by the
// capabilities of the chat. The rules are in the doc comment of
// `ComposerView` ("The pickers by capability") and of `ModelChoices`.
// CONTRACTS-5.md 18.2.

private typealias Look = Theme.Chat

private var codexModel: ComposerModel {
    var model = ComposerModel()
    model.modelID = "gpt-5.6-sol"
    model.effort = "high"
    model.account = "a"
    model.accounts = ["a", "b"]
    model.agentName = ""
    model.capabilities = AgentSamples.codexChat.capabilities
    model.hostName = "Home Mac"
    return model
}

@MainActor
private final class Bench {
    let composer: ComposerView
    let seen = Seen<ComposerAction>()
    private var window: NSWindow?

    init(_ model: ComposerModel) {
        composer = ComposerView(model: model)
        composer.onAction = { [seen] in seen.actions.append($0) }
        window = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    }

    func set(_ change: (inout ComposerModel) -> Void) {
        var model = composer.model
        change(&model)
        composer.model = model
        composer.layoutSubtreeIfNeeded()
    }

    var modelMenu: NSMenu? { menuOf(composer, ComposerID.model) }
}

/// The view of the item of a menu that holds a view with this identifier.
@MainActor
private func itemView(_ menu: NSMenu?, holding id: String) -> NSView? {
    for item in menu?.items ?? [] {
        if let view = item.view, let hit = find(view, id) { return hit }
    }
    return nil
}

@MainActor @Test func a39_theModelPickerAsksTheEngineAndWaits() throws {
    let bench = Bench(codexModel)
    let composer = bench.composer
    #expect(shownText(find(composer, ComposerID.model)).contains("gpt-5.6-sol"), "no list yet: the name as it is")
    let menu = try #require(bench.modelMenu)
    menu.delegate?.menuWillOpen?(menu)
    #expect(bench.seen.actions == [.modelMenuOpened])

    // While it waits: a spinner, and the field under it.
    bench.set { $0.modelList = .loading }
    let waiting = try #require(bench.modelMenu)
    let spinner = try #require(itemView(waiting, holding: ComposerID.modelSpinner) as? NSProgressIndicator)
    #expect(spinner.style == .spinning)
    #expect(choiceItems(waiting).isEmpty)
    let field = try #require(itemView(waiting, holding: ComposerID.modelField) as? NSTextField)
    #expect(field.isEditable && field.placeholderString == "Another model, by its name")
    #expect(waiting.items.last?.view != nil && waiting.items.contains { $0.isSeparatorItem })

    // The list came: the choices, the one of the chat on.
    bench.set { $0.modelList = .loaded(AgentSamples.models) }
    #expect(shownText(find(composer, ComposerID.model)).contains("GPT-5.6-Sol"))
    let loaded = try #require(bench.modelMenu)
    #expect(choiceItems(loaded).map(\.id) == ["", "gpt-6-astra", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"])
    #expect(choiceItems(loaded).map(\.item.state) == [.off, .off, .on, .off, .off])
    #expect(itemView(loaded, holding: ComposerID.modelSpinner) == nil)
    bench.seen.actions = []
    #expect(pickItem(loaded, "gpt-5.6-terra"))
    #expect(bench.seen.actions == [.pickModel("gpt-5.6-terra")])

    // A model by its name, from the field.
    let named = try #require(itemView(loaded, holding: ComposerID.modelField) as? NSTextField)
    named.stringValue = "  gpt-9  "
    _ = named.sendAction(named.action, to: named.target)
    #expect(bench.seen.actions.last == .pickModel("gpt-9"))
    named.stringValue = "   "
    _ = named.sendAction(named.action, to: named.target)
    #expect(bench.seen.actions.count == 2, "an empty name sends nothing")

    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    try shoot(page, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight), as: "a39-codex.png")
}

@MainActor @Test func a39_aListThatFailedHasTryAgain() throws {
    // `agentName` stays empty here: with a name the agent chip of card A37 shows too.
    var model = codexModel
    model.modelList = .loaded(PWModelList())
    let bench = Bench(model)
    let menu = try #require(bench.modelMenu)
    let problem = try #require(menu.items.first { $0.attributedTitle?.string == "The agent lists no model for this account." })
    #expect(!problem.isEnabled)
    let color = problem.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(color.map { close($0, Theme.Color.del) } == true)
    #expect(pickItem(menu, ComposerID.retryModels) && bench.seen.actions == [.retryModels])
    #expect(itemView(menu, holding: ComposerID.modelField) != nil, "a model can always be named")

    bench.set { $0.modelList = .failed("the side process did not answer") }
    #expect(bench.modelMenu?.items.contains { $0.attributedTitle?.string == "the side process did not answer" } == true)
}

@MainActor @Test func a39_theEffortAndTheAccountByCapability() throws {
    var model = codexModel
    model.modelList = .loaded(AgentSamples.models)
    let bench = Bench(model)
    let composer = bench.composer
    #expect(shownText(find(composer, ComposerID.effort)).contains("High"))
    #expect(choiceItems(menuOf(composer, ComposerID.effort)).map(\.id) == ["", "low", "medium", "high", "xhigh", "max", "ultra"])
    #expect(pickItem(menuOf(composer, ComposerID.effort), "ultra") && bench.seen.actions == [.pickEffort("ultra")])
    // With `account`: the menu of card A36a.
    #expect(isOn(composer, ComposerID.account) && choiceItems(menuOf(composer, ComposerID.account)).map(\.id) == ["a", "b"])
    #expect(cutLabels(composer).isEmpty && strays(composer).isEmpty, "\(cutLabels(composer)) \(strays(composer))")

    // OpenCode: no `account`, the chip is a label; no list yet, the efforts are Default and the one of the chat.
    bench.set {
        $0.capabilities = AgentSamples.openCodeChat.capabilities
        $0.modelList = nil
        $0.modelID = "opencode/deepseek-v4.1-flash-free"
        $0.effort = ""
    }
    let account = try #require(find(composer, ComposerID.account))
    #expect(!(account is NSControl) && shownText(account) == "Own login")
    #expect(choiceItems(menuOf(composer, ComposerID.effort)).map(\.id) == [""])
    let effort = topFrame(try #require(find(composer, ComposerID.effort)), in: composer)
    let chip = topFrame(account, in: composer)
    let attach = topFrame(try #require(find(composer, ComposerID.attach)), in: composer)
    #expect(abs(chip.minX - effort.maxX - Look.controlGap) <= 0.5 && abs(attach.minX - chip.maxX - Look.controlGap) <= 0.5 && abs(chip.height - Look.pillHeight) <= 0.5)
    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    let png = try shoot(page, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight), as: "a39-opencode.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: chip.minX + 3, y: chip.midY)), Theme.Color.raised), "the account label is a chip on `raised`")

    // No `effort`: no effort picker. Claude Code without `model_list`: the picker of part 3.
    bench.set { $0.capabilities = ["model_list"] }
    #expect(find(composer, ComposerID.effort) == nil || !isShown(composer, ComposerID.effort))
    bench.set {
        $0.capabilities = ["images", "effort", "deny_message", "account", "limits"]
        $0.modelID = "opus"
        $0.effort = "xhigh"
    }
    #expect(choiceItems(menuOf(composer, ComposerID.model)).map(\.id) == AgentModels.models.map(\.id))
    #expect(choiceItems(menuOf(composer, ComposerID.effort)).map(\.id) == AgentModels.efforts.map(\.id))
}

@MainActor @Test func a39_aPictureGoesAsItsPathWithoutImages() throws {
    var model = codexModel
    model.capabilities = AgentSamples.openCodeChat.capabilities
    model.attachments = [ComposerAttachment(id: "p1", name: "standings.png", bytes: 48_000, isImage: true, state: .ready(path: ".context/attachments/standings.png"))]
    let bench = Bench(model)
    let size = ByteCountFormatter.string(fromByteCount: 48_000, countStyle: .file)
    #expect(shownText(find(bench.composer, ComposerID.attachment("p1"))).contains("\(size) · sent as a file path"))
    #expect(isOn(bench.composer, ComposerID.attach), "the paperclip works for every chat")

    bench.set { $0.capabilities = AgentSamples.codexChat.capabilities }
    #expect(!shownText(find(bench.composer, ComposerID.attachment("p1"))).contains("sent as a file path"))
}
