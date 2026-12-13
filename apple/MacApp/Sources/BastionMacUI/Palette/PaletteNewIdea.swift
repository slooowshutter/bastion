import AppKit
import BastionKit

extension PaletteController {
    /// Only free text in file mode can become a draft. Setting inputs and
    /// command filters may contain private values, even after leading spaces.
    var ideaQuery: String? {
        guard step.isRoot else { return nil }
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count > 3, let first = query.first, !">:@?".contains(first) else { return nil }
        return query
    }

    /// Snapshot the destination when offering the action. The sheet lets
    /// the owner choose a Mac and explicitly save.
    func newIdeaAction(prefill: String = "") -> (@MainActor () -> Void)? {
        guard let owner, let dashboard = owner.dashboard, let window = owner.window,
              !owner.root.hasSheet, window.attachedSheet == nil else { return nil }
        let ideas = DashboardIdeas.of(dashboard.model)
        guard ideas.canBeginNewIdea else { return nil }
        let hosts = Set(ideas.newIdeaHosts)
        let workspace = owner.review?.key
        let home = owner.home.isOn
        let presented = isOpen
        return { [weak self, weak card, weak dashboard, weak window] in
            guard let self, self.card === card, self.isOpen == presented, self.step.isRoot,
                  let owner = self.owner, let dashboard, let window else { return }
            if !prefill.isEmpty {
                guard let card, card.field.stringValue.utf8.elementsEqual(self.text.utf8),
                      self.ideaQuery?.utf8.elementsEqual(prefill.utf8) == true else { return }
            } else if presented, !self.text.hasPrefix(">") { return }
            @MainActor func ready() -> Bool {
                owner.palette === self && owner.dashboard === dashboard && owner.window === window && owner.review?.key == workspace &&
                    owner.home.isOn == home && !owner.root.hasSheet && window.attachedSheet == nil &&
                    ideas.canBeginNewIdea && Set(ideas.newIdeaHosts) == hosts
            }
            guard ready() else {
                self.say("New idea is unavailable. Check your Macs and any open draft.", isProblem: true)
                return
            }
            self.close()
            owner.chief.leave()
            if home { owner.home.show(page: .ideas) } else { owner.openDashboard(page: .ideas) }
            guard ready(), dashboard.model.page == .ideas, (home ? dashboard.isInHome : dashboard.isInFront),
                  ideas.beginNewIdea(prefill: prefill) else {
                self.say("Could not open a new idea.", isProblem: true)
                return
            }
        }
    }
}

@MainActor
final class PaletteIdeaButton: NSButton {
    private weak var controller: PaletteController?
    private var open: (@MainActor () -> Void)?

    init(_ controller: PaletteController) {
        self.controller = controller
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("palette.newIdea")
        setAccessibilityLabel("Use search as a new idea")
        toolTip = "Open a new idea draft with this search"
        image = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: nil)
        imagePosition = .imageLeading
        isBordered = false
        target = self
        action = #selector(begin)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func refresh(_ tokens: StyleTokens) {
        let color = tokens.text.color()
        contentTintColor = color
        attributedTitle = PaletteText.line("New idea", tokens.font(Theme.Bar.smallSize), color)
        open = controller?.ideaQuery.flatMap { controller?.newIdeaAction(prefill: $0) }
        isHidden = open == nil
    }

    @objc private func begin() { open?() }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}", " ": performClick(nil)
        case "\t", "\u{19}": window?.makeFirstResponder(controller?.card?.field)
        case "\u{1b}": controller?.close()
        default: super.keyDown(with: event)
        }
    }
}
