import AppKit
import BastionKit

// Card A940. The view of the tab "Get started": the checklist at the left
// (v2-checklist.tsx's `Steps`) and the page of the step in front at the
// right (its `Media`), drawn again from the model at each change.

/// What the person does in the tab.
public enum GetStartedAction: Equatable, Sendable {
    /// "Set up Bastion", and "Continue".
    case next
    case skip
    case back
    /// A closed row of the checklist.
    case open(GetStartedStep)
    /// A Mac of "Where agents run".
    case choose(machineID: String)
    case addMachine
    case logIn(GetStartedToolID)
    case checkAgain
    case copy(String)
    case openFolder
    case clone
    /// "Skip the tour": the tab closes.
    case skipTour
    /// Card A962. "Start the tour": the one-minute tour plays.
    case startTour
}

/// The identifiers of the tab's parts, for VoiceOver and the tests.
public enum GetStartedID {
    public static let view = "getStarted"
    public static func step(_ step: GetStartedStep) -> String { "getStarted.step.\(step.rawValue)" }
    public static let current = "getStarted.current"
    public static let next = "getStarted.next"
    public static let skip = "getStarted.skip"
    public static let back = "getStarted.back"
    public static let progress = "getStarted.progress"
    public static let page = "getStarted.page"
    public static let pageTitle = "getStarted.pageTitle"
    public static func machine(_ id: String) -> String { "getStarted.machine.\(id)" }
    public static let addMachine = "getStarted.addMachine"
    public static func tool(_ tool: GetStartedToolID) -> String { "getStarted.tool.\(tool.rawValue)" }
    public static func logIn(_ tool: GetStartedToolID) -> String { "getStarted.logIn.\(tool.rawValue)" }
    public static let checkAgain = "getStarted.checkAgain"
    public static let openFolder = "getStarted.openFolder"
    static let branchCommit = "getStarted.branchCommit"
    static let firstWorkspace = "getStarted.firstWorkspace"
    public static let clone = "getStarted.clone"
    public static let tour = "getStarted.tour"
    public static let tourStart = "getStarted.tourStart"
    public static let tourSkip = "getStarted.tourSkip"
}

@MainActor
public final class GetStartedView: NSView {
    public var onAction: (@MainActor (GetStartedAction) -> Void)?
    public private(set) var model = GetStartedModel()
    /// Card A962. The tour can play here: "Start the tour" is on. Off, it
    /// says the tour comes later (card A940's tab, with no one to play it).
    public var tourIsBuilt = false {
        didSet { if tourIsBuilt != oldValue { show(model) } }
    }
    private let column = GetStartedChecklist()
    private var headingWidth: CGFloat = 0
    private let scroll = NSScrollView()
    private let page = FlippedView()
    private let card = GetStartedCard()
    private let previous = ShellButton(frame: .zero)
    private let stepScroll = NSScrollView()
    private var stepActions = GSStack()
    private var columnStack = GSStack()
    private var foot = gsParagraph("", 12.5, color: GS.mute, line: 19)
    private var pageStack = GSStack()
    weak var owner: GetStartedController?
    private var expand: GSButton?
    private weak var currentAction: GSButton?
    private weak var sleepCard: GetStartedSleepCard?
    private weak var machineDetailsCard: GetStartedMachineDetails?
    private weak var tailnetCard: GetStartedTailnetCard?

    let guided: Bool

    public convenience init() {
        self.init(guided: Quiet.on)
    }

    init(guided: Bool) {
        self.guided = guided
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: 1100, height: 800)))
        identifier = NSUserInterfaceItemIdentifier(GetStartedID.view)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = page
        page.identifier = NSUserInterfaceItemIdentifier(GetStartedID.page)
        addSubview(column)
        addSubview(scroll)
        show(model)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override public var isFlipped: Bool { true }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { removeExpansion() }
        if model.progress.current == .tools || (window != nil && owner?.firstWorkspace != nil) { show(model) }
        needsLayout = true
        owner?.refreshSleep()
        owner?.refreshTailnet()
        owner?.refreshBranchCommit()
    }

    override public func viewDidHide() {
        super.viewDidHide()
        removeExpansion()
        owner?.refreshSleep()
        owner?.clearTailnet()
        owner?.refreshBranchCommit(closing: true)
    }

    override public func viewDidUnhide() {
        super.viewDidUnhide()
        if model.progress.current == .tools || owner?.firstWorkspace != nil { show(model) }
        needsLayout = true
        owner?.refreshSleep()
        owner?.refreshTailnet()
        owner?.refreshBranchCommit()
    }

    func updateTailnet() {
        tailnetCard?.show(owner?.tailnet)
        needsLayout = true
    }

    func updateSleep() {
        sleepCard?.show(owner?.sleepRow)
        needsLayout = true
    }

    func updateMachineDetails() {
        machineDetailsCard?.refresh()
        needsLayout = true
    }

    /// Draws the tab for `model`, in the theme in front.
    public func show(_ model: GetStartedModel) {
        if guided, self.model.progress.current != model.progress.current {
            scroll.contentView.scroll(to: .zero)
            stepScroll.contentView.scroll(to: .zero)
        }
        self.model = model
        columnStack.removeFromSuperview()
        foot.removeFromSuperview()
        pageStack.removeFromSuperview()
        if guided {
            column.isHidden = true
            card.step = model.progress.current
            if card.superview == nil {
                page.addSubview(card)
                stepScroll.drawsBackground = false
                stepScroll.hasVerticalScroller = true
                stepScroll.autohidesScrollers = true
                stepScroll.scrollerStyle = .overlay
                card.addSubview(stepScroll)
                previous.identifier = NSUserInterfaceItemIdentifier(GetStartedID.back)
                previous.setAccessibilityLabel(GetStartedText.back)
                previous.focusRingType = .exterior
                previous.onClick = { [weak self] in self?.send(.back) }
                card.addSubview(previous)
            }
            previous.setSymbol("chevron.left", size: SidebarMetrics.chevron, color: GS.soft)
            previous.isHidden = card.step == .welcome
            stepActions.removeFromSuperview()
            pageStack = guidedStep()
            stepScroll.documentView = pageStack
            card.addSubview(stepActions)
            needsLayout = true
            return
        }
        columnStack = checklist()
        foot = gsParagraph(GetStartedText.footNote, 12.5, color: GS.mute, line: 19)
        pageStack = pageOf()
        column.addSubview(columnStack)
        column.addSubview(foot)
        page.addSubview(pageStack)
        needsLayout = true
        needsDisplay = true
    }

    /// The theme changed: the same model in the new colors.
    public func applyColors() {
        show(model)
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        min(GS.columnWidth, max(380, width * 0.32))
    }

    func fitsColumns(_ width: CGFloat) -> Bool { width >= columnWidth(width) + GS.columnWidth }

    private func removeExpansion() {
        expand?.onPress = nil
        expand?.removeFromSuperview()
        expand = nil
    }

    private func updateExpansion() {
        guard owner?.expansionDock != nil else { return removeExpansion() }
        guard expand == nil else { return }
        let button = GSButton("Expand setup", kind: .secondary, size: .small, id: "getStarted.expand")
        button.focusRingType = .exterior
        button.setAccessibilityHelp("Show the checklist and this step side by side.")
        button.onPress = { [weak self, weak button] in
            guard let self, let button, self.expand === button, !button.isHiddenOrHasHiddenAncestor,
                  let window = button.window, let owner = self.owner, let dock = owner.expansionDock,
                  window.attachedSheet == nil, !dock.controller.root.hasSheet, !dock.controller.palette.isOpen else { return }
            let focused = window.firstResponder === button
            dock.openGetStarted(owner.panel, alone: true)
            guard focused else { return }
            dock.controller.root.layoutSubtreeIfNeeded()
            if let action = self.currentAction, action.window === window, !action.isOff,
               window.attachedSheet == nil, !dock.controller.root.hasSheet, !dock.controller.palette.isOpen {
                window.makeFirstResponder(action)
            }
        }
        let height = button.height(forWidth: button.width)
        button.frame = NSRect(x: GS.columnPadX, y: (GS.columnTop - height) / 2, width: button.width, height: height)
        column.addSubview(button)
        expand = button
    }

    override public func layout() {
        super.layout()
        if guided {
            layoutCard()
            return
        }
        let width = min(columnWidth(bounds.width), max(headingWidth, bounds.width))
        let narrow = !fitsColumns(bounds.width)
        // A small group can always scroll to the full page, even in a small window.
        let container: NSView = narrow ? page : self
        if column.superview !== container { container.addSubview(column) }
        if scroll.hasHorizontalScroller != narrow { scroll.hasHorizontalScroller = narrow }
        updateExpansion()
        let inner = width - 2 * GS.columnPadX
        let footHeight = foot.height(forWidth: inner)
        let checklist = columnStack.height(forWidth: inner)
        let columnHeight = narrow ? max(bounds.height, GS.columnTop + checklist + GS.columnPadX + footHeight + GS.columnBottom) : bounds.height
        column.frame = NSRect(x: 0, y: 0, width: width, height: columnHeight)
        foot.frame = NSRect(x: GS.columnPadX, y: columnHeight - GS.columnBottom - footHeight, width: inner, height: footHeight)
        columnStack.frame = NSRect(x: GS.columnPadX, y: GS.columnTop, width: inner, height: checklist)

        scroll.frame = narrow ? bounds : NSRect(x: width, y: 0, width: bounds.width - width, height: bounds.height)
        let maxWidth = model.progress.current == .welcome ? GS.pictureWidth : GS.pageWidth
        let offset = narrow ? width : 0
        let room = narrow ? maxWidth : scroll.frame.width
        let pageWidth = min(maxWidth, room)
        let inner2 = pageWidth - 2 * GS.pagePadX
        let height = pageStack.height(forWidth: inner2)
        let extent = narrow ? columnHeight : scroll.contentSize.height
        page.frame = NSRect(x: 0, y: 0, width: offset + room, height: max(extent, GS.pageTop + height + GS.pageBottom))
        pageStack.frame = NSRect(x: offset + ((room - pageWidth) / 2).rounded() + GS.pagePadX, y: GS.pageTop, width: inner2, height: height)
    }

    override public func draw(_ dirtyRect: NSRect) {
        (guided ? GS.ink : GS.work).setFill()
        bounds.fill()
    }

    private func send(_ action: GetStartedAction) {
        onAction?(action)
    }

    private func button(_ title: String, _ kind: GSButton.Kind, id: String, _ action: GetStartedAction) -> GSButton {
        let button = GSButton(title, kind: kind, id: id)
        button.onPress = { [weak self] in self?.send(action) }
        return button
    }

    // MARK: Guided setup

    private func layoutCard() {
        scroll.frame = bounds
        let viewport = scroll.contentSize
        let margin = GetStartedCard.margin
        let pad = GetStartedCard.pad
        let width = min(GetStartedCard.width, max(GS.columnWidth - 2 * pad, viewport.width - 2 * margin))
        scroll.hasHorizontalScroller = width > viewport.width
        let inset = width < GS.columnWidth ? margin : pad
        let inner = width - 2 * inset
        let top = pad + (viewport.height < GetStartedCard.height + 2 * margin ? GS.columnPadX : GS.pagePadX)
        let needed = pageStack.height(forWidth: inner)
        let footer = stepActions.height(forWidth: inner)
        let fixed = top + margin + footer + inset
        let desired = max(GetStartedCard.height, fixed + needed)
        let height = max(fixed + GS.pagePadX, min(desired, viewport.height - 2 * margin))
        page.frame = NSRect(origin: .zero, size: NSSize(width: max(width, viewport.width), height: max(height + 2 * margin, viewport.height)))
        card.frame = NSRect(x: ((page.bounds.width - width) / 2).rounded(), y: ((page.bounds.height - height) / 2).rounded(),
                            width: width, height: height)
        previous.frame = NSRect(x: 0, y: pad - SidebarMetrics.chevron, width: pad, height: pad)
        stepActions.frame = NSRect(x: inset, y: height - inset - footer, width: inner, height: footer)
        // The middle scrolls on a small display. Back, Continue and Skip stay within reach.
        stepScroll.frame = NSRect(x: inset, y: top, width: inner + margin, height: height - fixed)
        pageStack.frame = NSRect(x: 0, y: 0, width: inner, height: needed)
    }

    private func guidedStep() -> GSStack {
        let step = model.progress.current
        let heading: String
        let detail: String
        var views: [NSView]
        var actions: [GSButton] = []
        func primary(_ label: String, _ id: String, _ action: GetStartedAction) -> GSButton {
            let control = GSButton(label, kind: .primary, size: .full, id: id)
            control.onPress = { [weak self] in self?.send(action) }
            return control
        }
        let mac = model.chosen?.isLocal == true ? "this Mac" : model.chosenName
        switch step {
        case .welcome:
            heading = "Welcome to Bastion"
            detail = "See what needs a decision, which emails need a reply and what’s coming up. Choose what appears on Home."
            views = [GetStartedHome(setup: self)]
        case .machine:
            heading = "Where should your agents run?"
            detail = "Start on this Mac, or choose one that stays awake so work can continue when you close your laptop."
            views = [SetupIllustration(.machine), machines()]
        case .tools:
            heading = "Connect your tools"
            detail = "Sign in to GitHub and one coding agent on \(mac). Bastion uses your existing subscriptions."
            views = [toolList(), button(GetStartedText.checkAgain, .secondary, id: GetStartedID.checkAgain, .checkAgain).small()]
        case .project:
            heading = "Choose your first project"
            detail = "Open a folder or clone a repository on \(mac). You can add more projects later."
            views = [projectChoices()]
            if let project = model.facts.projects.last { views.insert(chosenProject(project), at: 0) }
            else { views.insert(SetupIllustration(.project), at: 0) }
        case nil:
            heading = "You’re all set"
            detail = "Take a quick tour or choose New workspace in the sidebar when you’re ready to start."
            views = [SetupIllustration(.done)]
            if let project = model.facts.projects.last { views.append(chosenProject(project)) }
            let start = primary(GetStartedText.tourStart, GetStartedID.tourStart, .startTour)
            start.isOff = !tourIsBuilt
            actions = [start, button(GetStartedText.tourSkip, .quiet, id: GetStartedID.tourSkip, .skipTour)]
        }
        if let step {
            if step != .project || model.canContinue {
                let next = primary(GetStartedText.next, GetStartedID.next, .next)
                next.isOff = !model.canContinue
                actions.append(next)
            }
            if !model.canContinue { actions.append(button(GetStartedText.skip, .quiet, id: GetStartedID.skip, .skip)) }
        }
        currentAction = actions.first { !$0.isOff }
        let title = gsParagraph(heading, QuietHomeMetrics.headline, color: GS.text, line: GS.columnPadX, weight: .bold)
        title.identifier = NSUserInterfaceItemIdentifier(GetStartedID.pageTitle)
        let subtitle = gsParagraph(detail, HomeOverviewMetrics.sinceFont, color: GS.soft, line: SidebarMetrics.iconBox)
        let body = GSStack(spacing: GS.rowPadY, views)
        body.identifier = NSUserInterfaceItemIdentifier(step == nil ? GetStartedID.tour : GetStartedID.current)
        stepActions = GSStack(spacing: HomeOverviewMetrics.subTop, actions)
        let stack = GSStack(spacing: GS.rowPadX, [title, subtitle, body])
        stack.gaps = [1: QuietHomeMetrics.inset]
        return stack
    }

    // MARK: The checklist

    private func checklist() -> GSStack {
        let title = gsLabel(GetStartedText.title, 22, .semibold, color: GS.text)
        let length = gsLabel(GetStartedText.length, 13.5, color: GS.mute)
        headingWidth = max(fittedSize(title).width, fittedSize(length).width) + 2 * GS.columnPadX
        let progress = GSProgress(done: model.doneCount, of: GetStartedStep.allCases.count)
        progress.identifier = NSUserInterfaceItemIdentifier(GetStartedID.progress)
        var views: [NSView] = [title, length, progress]
        for step in GetStartedStep.allCases {
            if step == model.progress.current {
                views.append(currentBlock(step))
            } else {
                views.append(stepRow(step))
            }
        }
        views.append(tourBlock())
        let stack = GSStack(spacing: 4, views)
        stack.gaps = [1: 4, 2: 20, 3: 24, views.count - 1: 12]
        return stack
    }

    private func stepRow(_ step: GetStartedStep) -> NSView {
        let done = model.isDone(step)
        let skipped = model.progress.skipped.contains(step)
        let label = gsLabel(step.label, 14, color: done ? GS.soft : GS.mute)
        let summary = model.summary(step).map { gsLabel($0, 12.5, color: GS.mute) }
        let row = GSStepRow(mark: GSStepMark(done ? .done : .todo), label: label, summary: summary)
        row.identifier = NSUserInterfaceItemIdentifier(GetStartedID.step(step))
        row.setAccessibilityLabel("\(step.label), \(done ? "done" : skipped ? "skipped" : "to do")")
        let passed = step.rawValue < (model.progress.current?.rawValue ?? GetStartedStep.allCases.count)
        if done || skipped || passed {
            row.onPress = { [weak self] in self?.send(.open(step)) }
        }
        return row
    }

    private func currentBlock(_ step: GetStartedStep) -> NSView {
        let mark = GSStepMark(.now)
        let label = gsLabel(step.label, 14.5, .medium, color: GS.text)
        let body = gsParagraph(bodyText(step), 13.5, color: GS.soft, line: 21)
        let buttons = currentButtons(step)
        currentAction = buttons.first { !$0.isOff }
        let actions = GSRowOfButtons(buttons: buttons)
        let block = GSCurrentBlock(mark: mark, label: label, body: body, actions: actions)
        block.identifier = NSUserInterfaceItemIdentifier(GetStartedID.current)
        return block
    }

    private func bodyText(_ step: GetStartedStep) -> String {
        switch step {
        case .welcome: GetStartedText.welcomeBody
        case .machine: GetStartedText.machineBody
        case .tools: GetStartedText.toolsBody
        case .project:
            model.facts.projects.last.map { GetStartedText.chosenBody($0.name, model.chosenName) } ?? GetStartedText.projectBody
        }
    }

    private func currentButtons(_ step: GetStartedStep) -> [GSButton] {
        switch step {
        case .welcome:
            return [button(GetStartedText.start, .primary, id: GetStartedID.next, .next)]
        case .machine, .tools:
            let next = button(GetStartedText.next, .primary, id: GetStartedID.next, .next)
            next.isOff = !model.canContinue
            if next.isOff { next.toolTip = step == .machine ? "Pick a Mac that is ready" : "GitHub and one agent logged in" }
            return [next] + (model.canContinue ? [] : [button(GetStartedText.skip, .quiet, id: GetStartedID.skip, .skip)])
        case .project:
            if model.isDone(.project) { return [button(GetStartedText.next, .primary, id: GetStartedID.next, .next)] }
            return [button(GetStartedText.skip, .quiet, id: GetStartedID.skip, .skip)]
        }
    }

    private func tourBlock() -> NSView {
        let line = GSTourLine()
        if !model.isFinished {
            line.alphaValue = 0.5
            line.toolTip = GetStartedText.tourLater
            return GSStack(spacing: 0, [line]).padded(NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14))
        }
        let start = button(GetStartedText.tourStart, .primary, id: GetStartedID.tourStart, tourIsBuilt ? .startTour : .next)
        if !tourIsBuilt {
            start.isOff = true
            start.toolTip = GetStartedText.tourLater
        }
        let skip = button(GetStartedText.tourSkip, .quiet, id: GetStartedID.tourSkip, .skipTour)
        currentAction = start.isOff ? skip : start
        let buttons = GSRowOfButtons(buttons: [start, skip])
        let block = GSFinishedBlock(line: line, actions: buttons)
        block.identifier = NSUserInterfaceItemIdentifier(GetStartedID.tour)
        return block
    }

    // MARK: The page

    private func pageOf() -> GSStack {
        let step = model.progress.current
        let (title, aside) = header(step)
        let titleField = gsLabel(title, 17, .medium, color: GS.text)
        titleField.identifier = NSUserInterfaceItemIdentifier(GetStartedID.pageTitle)
        let head = GSHeader(title: titleField, aside: aside)
        let connections: [NSView] = step == .welcome ? [GetStartedHome(setup: self)] : []
        let stack = GSStack(spacing: 24, connections + [head] + body(step))
        return stack
    }

    private func header(_ step: GetStartedStep?) -> (String, NSView?) {
        let quiet = { (text: String) -> NSView in gsLabel(text, 12.5, color: GS.mute) }
        switch step {
        case .welcome: return (GetStartedText.windowTitle, quiet(GetStartedText.windowAside))
        case .machine: return (GetStartedText.machineTitle, quiet(GetStartedText.machineAside))
        case .tools:
            let refresh = GSIconButton(GSGlyph.refresh, title: GetStartedText.checked, id: GetStartedID.checkAgain)
            refresh.onPress = { [weak self] in self?.send(.checkAgain) }
            return (model.toolsReady ? GetStartedText.toolsReadyTitle : GetStartedText.toolsTitle(model.chosenName), refresh)
        case .project: return (GetStartedText.projectTitle, nil)
        case nil:
            return (model.facts.projects.isEmpty ? GetStartedText.projectTitle : GetStartedText.chosenTitle, nil)
        }
    }

    private func body(_ step: GetStartedStep?) -> [NSView] {
        switch step {
        case .welcome: return [GSMiniWindow()]
        case .machine: return [machines()]
        case .tools: return [GSStack(spacing: 12, [toolList(), never()])]
        case .project: return firstWorkspaceChoice() + [projectChoices()]
        case nil: return model.facts.projects.last.map { [chosenProject($0)] + firstWorkspaceChoice() } ?? [projectChoices()]
        }
    }

    private func machines() -> NSView {
        var cards: [NSView] = []
        for machine in model.facts.machines {
            let on = model.chosen?.id == machine.id
            let tile = GSTile(machine.isLocal ? .laptop : .studio, size: 38, accent: on)
            let title = gsLabel(machine.name, 14.5, .medium, color: GS.text)
            let detail = gsParagraph(machine.isLocal ? GetStartedText.thisMacDetail : GetStartedText.addedDetail, 13, color: GS.soft, line: 19.5)
            let state: NSView =
                machine.isReady
                ? GSStatus("Ready", dot: GSDot(size: 7) { GS.green }) : GSStatus(machine.isLocal ? "Starting" : "Connecting", dot: GSSpinner(size: 12))
            let card = GSChoice(lead: tile, words: [title, detail], trail: GSInline(views: [state, GSRadio(on: on)], gap: 12), selected: on)
            card.identifier = NSUserInterfaceItemIdentifier(GetStartedID.machine(machine.id))
            card.onPress = { [weak self] in self?.send(.choose(machineID: machine.id)) }
            card.setAccessibilityLabel("\(machine.name), \(machine.isReady ? "ready" : "not ready")\(on ? ", chosen" : "")")
            cards.append(card)
            if on, let owner, owner.app != nil {
                let sleep = GetStartedSleepCard(machine: machine)
                sleep.show(owner.sleepRow)
                sleepCard = sleep
                cards.append(sleep)
                if machine.isReady {
                    let details = GetStartedMachineDetails(machine, setup: owner)
                    machineDetailsCard = details
                    cards.append(details)
                }
            }
        }
        let title = GSTitleWithTag(title: GetStartedText.otherTitle, tag: GetStartedText.otherTag)
        let detail = gsParagraph(GetStartedText.otherDetail, 13, color: GS.soft, line: 19.5)
        let add = button(GetStartedText.addMachine, .secondary, id: GetStartedID.addMachine, .addMachine)
        let other = GSChoice(lead: GSTile(.studio, size: 38), words: [title, detail], trail: add, selected: false)
        cards.append(other)
        if let owner, owner.app != nil {
            let card = GetStartedTailnetCard()
            card.show(owner.tailnet)
            tailnetCard = card
            cards.append(card)
        }
        return GSStack(spacing: 10, cards)
    }

    func containsLogin(_ button: GSButton) -> Bool {
        guard let row = button.superview as? GSRow, row.trail === button else { return false }
        return row.isDescendant(of: pageStack) && pageStack.isDescendant(of: self)
            && button.isEnabled && !button.isOff && !button.isHiddenOrHasHiddenAncestor
            && button.window === window && window?.isMiniaturized != true
    }

    private func toolList() -> NSView {
        let mac = model.chosenName
        let rows = GetStartedToolID.allCases.map { tool -> NSView in
            let state = model.facts.tools[tool] ?? .checking
            let lead: NSView = tool.isAgent ? GSFace(seed: tool == .claude ? "claude-code" : "codex", size: 34) : GSTile(.pullRequest, size: 34)
            let name = GSNameLine(name: tool.name, program: programText(tool, state))
            let statusColor: NSColor =
                switch state {
                case .signedOut: GS.warm
                case .missing: GS.mute
                default: GS.soft
                }
            let status = gsLabel(GetStartedText.status(tool, state, mac: mac), 12.5, color: statusColor)
            var words: [NSView] = [name, status]
            if let detail = GetStartedText.detail(tool, state, mac: mac), !guided || state != .signedOut {
                words.append(GSSpace(6))
                words.append(gsParagraph(detail, 12.5, color: GS.mute, line: 18.75))
            }
            @MainActor func recheck() -> NSView? {
                guard !guided else { return nil }
                return button(GetStartedText.checkAgain, .secondary, id: GetStartedID.checkAgain + "." + tool.rawValue, .checkAgain).small()
            }
            let trail: NSView?
            var foot: NSView?
            switch state {
            case .ready:
                if tool == .claude, let target = model.facts.claudeLogin {
                    words.append(GSSpace(6))
                    words.append(gsParagraph("Sign-in status unknown. To log in, type \(tool.login) in the terminal on \(mac).",
                                             12.5, color: GS.mute, line: 18.75))
                    let login = GSButton(GetStartedText.logIn, kind: .secondary, size: .small, id: GetStartedID.logIn(tool))
                    login.onPress = { [weak self, weak login] in
                        guard let self, let login, login.isDescendant(of: self), login.isEnabled else { return }
                        self.owner?.offerClaudeLogin(target)
                    }
                    trail = login
                } else {
                    trail = GSDone()
                }
            case .checking, .inTerminal: trail = GSStatus(state == .checking ? GetStartedText.checking : "Waiting", dot: GSSpinner(size: 12))
            case .signedOut:
                let target = model.facts.signedOutLogins[tool]
                if target != nil || owner == nil {
                    let login = GSButton(GetStartedText.logIn, kind: .secondary, size: .small, id: GetStartedID.logIn(tool))
                    login.onPress = { [weak self, weak login] in
                        guard let self, let login else { return }
                        if let target, let owner = self.owner {
                            owner.offerLogin(tool, target: target, from: login)
                        } else if self.owner == nil, self.containsLogin(login) {
                            self.send(.logIn(tool))
                        }
                    }
                    trail = login
                } else {
                    trail = recheck()
                }
            case .failed:
                trail = recheck()
            case .missing(let install):
                trail = recheck()
                foot = DialogCommandBox(command: install) { [weak self] command in self?.send(.copy(command)) }
            }
            let row = GSRow(lead: lead, words: words, trail: trail, foot: foot, id: GetStartedID.tool(tool))
            row.setAccessibilityLabel("\(tool.name): \(GetStartedText.status(tool, state, mac: mac))")
            return row
        }
        return GSGroup(rows)
    }

    /// The program, with its version once the Mac said it.
    private func programText(_ tool: GetStartedToolID, _ state: GetStartedToolState) -> String {
        guard let version = model.facts.toolVersions[tool], !version.isEmpty, state != .checking else { return tool.command }
        return "\(tool.command) \(version)"
    }

    private func never() -> NSView {
        GSIconLine(.lock, GetStartedText.never(model.chosenName))
    }

    private func firstWorkspaceChoice() -> [NSView] {
        guard let target = owner?.firstWorkspace else { return [] }
        let title = "New workspace in \(target.project.name)…"
        let detail = "Review the project on \(model.chosenName) in Home. Choose New workspace to confirm creation."
        let choice = GSChoice(
            lead: GSTile(.branch, size: 38), words: [gsLabel(title, 14.5, .medium, color: GS.text), gsParagraph(detail, 13, color: GS.soft, line: 19.5)],
            trail: nil, selected: false)
        choice.identifier = NSUserInterfaceItemIdentifier(GetStartedID.firstWorkspace)
        choice.setAccessibilityLabel("\(title) \(detail)")
        choice.onPress = { [weak self, weak choice] in
            guard let choice else { return }
            self?.owner?.reviewFirstWorkspace(target, from: choice)
        }
        return [choice]
    }

    private func projectChoices() -> NSView {
        let mac = model.chosenName
        let open = GSChoice(
            lead: GSTile(.folder, size: 38), words: [gsLabel(GetStartedText.openFolder, 14.5, .medium, color: GS.text), gsParagraph(GetStartedText.openFolderDetail(mac), 13, color: GS.soft, line: 19.5)],
            trail: nil, selected: false)
        open.identifier = NSUserInterfaceItemIdentifier(GetStartedID.openFolder)
        open.onPress = { [weak self] in self?.send(.openFolder) }
        open.setAccessibilityLabel(GetStartedText.openFolder)
        let clone = GSChoice(
            lead: GSTile(.branch, size: 38), words: [gsLabel(GetStartedText.clone, 14.5, .medium, color: GS.text), gsParagraph(GetStartedText.cloneDetail(mac), 13, color: GS.soft, line: 19.5)],
            trail: nil, selected: false)
        clone.identifier = NSUserInterfaceItemIdentifier(GetStartedID.clone)
        clone.onPress = { [weak self] in self?.send(.clone) }
        clone.setAccessibilityLabel(GetStartedText.clone)
        return GSStack(spacing: 10, [open, clone])
    }

    private func chosenProject(_ project: GetStartedFacts.Project) -> NSView {
        let name = gsLabel(project.name, 16, .medium, color: GS.text)
        let place = gsLabel("\(project.folder) on \(model.chosenName)", 12.5, color: GS.mute)
        let head = GSRow(lead: GSTile(.folder, size: 46, accent: true), leadSize: 46, words: [name, place], trail: nil)
        if guided, owner?.branchCommit == nil, model.facts.projectBranch == nil, model.facts.projectChanges == nil {
            return GSGroup([head])
        }
        let origin = GitHubOrigin.repository("https://" + project.origin)
        let facts = GSFacts([("Branch", model.facts.projectBranch ?? "Unavailable"),
                             ("Changes", model.facts.projectChanges ?? "Unavailable"),
                             ("Origin", project.origin.isEmpty ? "None" : origin.map { ToolCallText.safe($0) } ?? "Unavailable")])
        if let commit = owner?.branchCommit { return GSGroup([head, facts, commit.row()]) }
        return GSGroup([head, facts])
    }
}

// MARK: - The parts of the view

extension GSButton {
    /// The same button, small (`h-[30px] px-3`, 13).
    func small() -> GSButton {
        let button = GSButton(title, kind: kind, size: .small, id: identifier?.rawValue)
        button.onPress = onPress
        button.isOff = isOff
        button.toolTip = toolTip
        return button
    }
}

extension GSStack {
    /// The stack in a stack of its own with room around it.
    func padded(_ inset: NSEdgeInsets) -> GSStack {
        let outer = GSStack(spacing: 0, [self])
        outer.inset = inset
        return outer
    }
}

/// Views side by side at their own widths, in the middle of the height.
@MainActor
final class GSInline: FlippedView, GSSized {
    let gap: CGFloat

    init(views: [NSView], gap: CGFloat) {
        self.gap = gap
        super.init(frame: .zero)
        views.forEach(addSubview)
        let width = views.reduce(0) { $0 + $1.frame.width } + gap * CGFloat(max(0, views.count - 1))
        frame.size = NSSize(width: width, height: views.map(\.frame.height).max() ?? 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { frame.height }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for view in subviews {
            view.frame.origin = CGPoint(x: x, y: ((bounds.height - view.frame.height) / 2).rounded())
            x += view.frame.width + gap
        }
    }
}

/// The bar of the checklist: 4 high, `text` at 9 percent with the accent's
/// share, and "n of 4 done" after it.
@MainActor
final class GSProgress: FlippedView, GSSized {
    let done: Int
    let total: Int
    private let label: NSTextField

    init(done: Int, of total: Int) {
        self.done = done
        self.total = total
        label = gsLabel("\(done) of \(total) done", 12, color: GS.mute)
        super.init(frame: .zero)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityValue("\(done) of \(total) done")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { 18 }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        label.frame = NSRect(x: bounds.width - size.width, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 0, y: (bounds.height - 4) / 2, width: max(0, label.frame.minX - 12), height: 4)
        GS.tokens.text.color(0.09).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        guard done > 0, total > 0 else { return }
        var fill = track
        fill.size.width = track.width * CGFloat(done) / CGFloat(total)
        GS.accent.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
    }
}

/// A closed row of the checklist: `h-11 px-3.5 gap-3`, the mark, the label,
/// and what the step chose at its right.
@MainActor
final class GSStepRow: FlippedView, GSSized {
    let mark: GSStepMark
    let label: NSTextField
    let summary: NSTextField?
    var onPress: (@MainActor () -> Void)?
    private var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    init(mark: GSStepMark, label: NSTextField, summary: NSTextField?) {
        self.mark = mark
        self.label = label
        self.summary = summary
        super.init(frame: .zero)
        [mark, label, summary].compactMap { $0 }.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { 44 }

    override func layout() {
        super.layout()
        mark.frame = NSRect(x: 14, y: 13, width: 18, height: 18)
        let summaryWidth = summary.map { fittedSize($0).width } ?? 0
        if let summary {
            let size = fittedSize(summary)
            summary.frame = NSRect(x: bounds.width - 14 - size.width, y: ((44 - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
        let size = fittedSize(label)
        label.frame = NSRect(x: 44, y: ((44 - size.height) / 2).rounded(), width: max(0, bounds.width - 44 - 14 - (summaryWidth > 0 ? summaryWidth + 12 : 0)), height: size.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = onPress != nil }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        if onPress == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { onPress != nil ? .button : .staticText }
    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        GS.tint.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
}

/// The step in front, open: `rounded-[12px] px-3.5 pb-4 pt-3` on `tint`,
/// the ring and the label, then the body and the buttons under the label.
@MainActor
final class GSCurrentBlock: FlippedView, GSSized {
    let mark: GSStepMark
    let label: NSTextField
    let body: DialogParagraph
    let actions: GSRowOfButtons

    init(mark: GSStepMark, label: NSTextField, body: DialogParagraph, actions: GSRowOfButtons) {
        self.mark = mark
        self.label = label
        self.body = body
        self.actions = actions
        super.init(frame: .zero)
        [mark, label, body, actions].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func inner(_ width: CGFloat) -> CGFloat { max(0, width - 14 - 30 - 14) }

    func height(forWidth width: CGFloat) -> CGFloat {
        12 + 22 + 8 + body.height(forWidth: inner(width)) + 16 + 36 + 16
    }

    override func layout() {
        super.layout()
        mark.frame = NSRect(x: 14, y: 14, width: 18, height: 18)
        let size = fittedSize(label)
        label.frame = NSRect(x: 44, y: 12 + ((22 - size.height) / 2).rounded(), width: bounds.width - 58, height: size.height)
        let width = inner(bounds.width)
        let height = body.height(forWidth: width)
        body.frame = NSRect(x: 44, y: 42, width: width, height: height)
        actions.frame = NSRect(x: 44, y: 42 + height + 16, width: width, height: 36)
    }

    override func draw(_ dirtyRect: NSRect) {
        GS.tint.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
    }
}

/// Buttons in a row, `gap-2`, each at its own width.
@MainActor
final class GSRowOfButtons: FlippedView, GSSized {
    let buttons: [GSButton]

    init(buttons: [GSButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        buttons.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { buttons.map { $0.height(forWidth: width) }.max() ?? 0 }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for button in buttons {
            let height = button.height(forWidth: 0)
            button.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: button.width, height: height)
            x += button.width + 8
        }
    }
}

/// The web's `TourLine`: a play mark on the accent at 16 percent, "Next: a
/// one-minute tour" and what the tour does.
@MainActor
final class GSTourLine: FlippedView, GSSized {
    private let title = gsLabel(GetStartedText.tourNext, 14, .medium, color: GS.text)
    private let detail = gsParagraph(GetStartedText.tourDetail, 12.5, color: GS.mute, line: 18)
    private let mark = GSGlyphView(.play, size: 13) { GS.accent }

    override init(frame: NSRect) {
        super.init(frame: frame)
        [title, detail, mark].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(GetStartedText.tourNext)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        max(34, 20 + detail.height(forWidth: max(0, width - 48)))
    }

    override func layout() {
        super.layout()
        let height = height(forWidth: bounds.width)
        let top = ((height - (20 + detail.height(forWidth: bounds.width - 48))) / 2).rounded()
        mark.frame = NSRect(x: 10.5, y: ((height - 13) / 2).rounded(), width: 13, height: 13)
        let size = fittedSize(title)
        title.frame = NSRect(x: 48, y: top + ((20 - size.height) / 2).rounded(), width: bounds.width - 48, height: size.height)
        detail.frame = NSRect(x: 48, y: top + 20, width: bounds.width - 48, height: detail.height(forWidth: bounds.width - 48))
    }

    override func draw(_ dirtyRect: NSRect) {
        let height = height(forWidth: bounds.width)
        GS.accent.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: ((height - 34) / 2).rounded(), width: 34, height: 34)).fill()
    }
}

/// The tour's line once every step was passed: on `tint`, with its buttons.
@MainActor
final class GSFinishedBlock: FlippedView, GSSized {
    let line: GSTourLine
    let actions: GSRowOfButtons

    init(line: GSTourLine, actions: GSRowOfButtons) {
        self.line = line
        self.actions = actions
        super.init(frame: .zero)
        addSubview(line)
        addSubview(actions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        14 + line.height(forWidth: width - 28) + 16 + 36 + 16
    }

    override func layout() {
        super.layout()
        let height = line.height(forWidth: bounds.width - 28)
        line.frame = NSRect(x: 14, y: 14, width: bounds.width - 28, height: height)
        actions.frame = NSRect(x: 14 + 48, y: 14 + height + 16, width: bounds.width - 28 - 48, height: 36)
    }

    override func draw(_ dirtyRect: NSRect) {
        GS.tint.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
    }
}

/// The header of the page: its title (17 medium) and, at its right, a
/// quiet word or a small button.
@MainActor
final class GSHeader: FlippedView, GSSized {
    let title: NSTextField
    let aside: NSView?
    private let line: CGFloat = 24
    private let gap: CGFloat = 16

    init(title: NSTextField, aside: NSView?) {
        self.title = title
        self.aside = aside
        super.init(frame: .zero)
        addSubview(title)
        if let aside { addSubview(aside) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var asideSize: NSSize {
        guard let aside else { return .zero }
        return (aside as? NSTextField).map(fittedSize) ?? aside.frame.size
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        aside != nil && fittedSize(title).width + gap + asideSize.width > width ? line * 2 : line
    }

    override func layout() {
        super.layout()
        let size = fittedSize(title)
        title.frame = NSRect(x: 0, y: ((line - size.height) / 2).rounded(), width: min(size.width, bounds.width), height: size.height)
        if let aside {
            let size = asideSize
            let below = height(forWidth: bounds.width) > line
            let y = (below ? line : 0) + ((line - size.height) / 2).rounded()
            aside.frame = NSRect(x: below ? 0 : bounds.width - size.width, y: y, width: min(size.width, bounds.width), height: size.height)
        }
    }
}

/// "Checked just now" with its arrow: a quiet button that checks again.
@MainActor
final class GSIconButton: HoverControl {
    private let glyph: GSGlyph
    private let words: String

    init(_ glyph: GSGlyph, title: String, id: String) {
        self.glyph = glyph
        words = title
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        setAccessibilityLabel(GetStartedText.checkAgain)
        toolTip = GetStartedText.checkAgain
        frame.size = NSSize(width: 12 + 6 + shellTextSize(title, font: GS.font(12.5)).width + 12, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            GS.tint.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let color = isHovered ? GS.text : GS.mute
        glyph.draw(in: NSRect(x: 6, y: 6, width: 12, height: 12), size: 12, color: color)
        let text = NSAttributedString(string: words, attributes: [.font: GS.font(12.5), .foregroundColor: color])
        let size = text.size()
        text.draw(at: CGPoint(x: 24, y: ((bounds.height - size.height) / 2).rounded()))
    }
}

/// A glyph and a quiet line: the lock of "A login is never copied…".
@MainActor
final class GSIconLine: FlippedView, GSSized {
    private let glyph: GSGlyphView
    private let words: DialogParagraph

    init(_ glyph: GSGlyph, _ text: String) {
        self.glyph = GSGlyphView(glyph, size: 13) { GS.mute }
        words = gsParagraph(text, 12.5, color: GS.mute, line: 18.75)
        super.init(frame: .zero)
        addSubview(self.glyph)
        addSubview(words)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { words.height(forWidth: width - 4 - 13 - 8) }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: 4, y: 3, width: 13, height: 13)
        words.frame = NSRect(x: 25, y: 0, width: bounds.width - 25, height: words.height(forWidth: bounds.width - 25))
    }
}

/// The name of a tool, and its program with its version in the code face.
@MainActor
final class GSNameLine: FlippedView, GSSized {
    private let name: NSTextField
    private let program: NSTextField

    init(name: String, program: String) {
        self.name = gsLabel(name, 14, color: GS.text)
        self.program = gsLabel(program, 12, color: GS.mute, mono: true)
        super.init(frame: .zero)
        addSubview(self.name)
        addSubview(self.program)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { 20 }

    override func layout() {
        super.layout()
        let size = fittedSize(name)
        name.frame = NSRect(x: 0, y: ((20 - size.height) / 2).rounded(), width: size.width, height: size.height)
        let code = fittedSize(program)
        // On the baseline of the name.
        let baseline = name.frame.minY + (name.font?.ascender ?? 0)
        program.frame = NSRect(x: size.width + 8, y: (baseline - (program.font?.ascender ?? 0)).rounded(), width: min(code.width, max(0, bounds.width - size.width - 8)), height: code.height)
    }
}

/// A title with a small tag after it: "My home Mac" and "Recommended".
@MainActor
final class GSTitleWithTag: FlippedView, GSSized {
    private let title: NSTextField
    private let tagField: NSTextField

    init(title: String, tag: String) {
        self.title = gsLabel(title, 14.5, .medium, color: GS.text)
        tagField = gsLabel(tag, 11.5, color: GS.accent)
        super.init(frame: .zero)
        addSubview(self.title)
        addSubview(tagField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { 20 }

    override func layout() {
        super.layout()
        let size = fittedSize(title)
        title.frame = NSRect(x: 0, y: ((20 - size.height) / 2).rounded(), width: size.width, height: size.height)
        let tagSize = fittedSize(tagField)
        tagField.frame = NSRect(x: size.width + 8 + 8, y: ((20 - tagSize.height) / 2).rounded(), width: tagSize.width, height: tagSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let pill = tagField.frame.insetBy(dx: -8, dy: -1)
        GS.accent.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
    }
}

/// A card of a choice (the web's `MacChoice`): the group's surface with the
/// card's shadow, ringed in the accent when it is the one chosen.
@MainActor
final class GSChoice: FlippedView, GSSized {
    private let row: GSRow
    let selected: Bool
    var onPress: (@MainActor () -> Void)? {
        get { row.onPress }
        set { row.onPress = newValue }
    }

    init(lead: NSView, words: [NSView], trail: NSView?, selected: Bool) {
        row = GSRow(lead: lead, leadSize: 38, words: words, trail: trail)
        self.selected = selected
        super.init(frame: .zero)
        addSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        row.setAccessibilityLabel(accessibilityLabel)
    }

    func height(forWidth width: CGFloat) -> CGFloat { row.height(forWidth: width) + 4 }

    override func layout() {
        super.layout()
        row.frame = NSRect(x: 0, y: 2, width: bounds.width, height: bounds.height - 4)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0, dy: 2)
        let radius = GS.groupRadius
        let fill = selected ? Theme.mix(GS.accent, GS.group, 0.06) : GS.group
        Depth.outer(GS.tokens.cardShadow, of: rect, radius: radius, fill: fill)
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        Depth.inner(GS.tokens.cardShadow, of: rect, radius: radius)
        if selected { Depth.band(of: rect, radius: radius, inset: 1.5, color: GS.accent.withAlphaComponent(0.7)) }
    }
}

/// The facts of the project: three columns of a quiet name over its value.
@MainActor
final class GSFacts: FlippedView, GSSized {
    private let pairs: [(NSTextField, NSTextField)]

    init(_ facts: [(String, String)]) {
        pairs = facts.map { (gsLabel($0.0, 12, color: GS.mute), gsLabel($0.1, 13.5, color: GS.text)) }
        super.init(frame: .zero)
        for (term, value) in pairs {
            addSubview(term)
            addSubview(value)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { 14 + 18 + 20 + 14 }

    override func layout() {
        super.layout()
        let column = (bounds.width - 2 * GS.rowPadX) / CGFloat(max(1, pairs.count))
        for (index, (term, value)) in pairs.enumerated() {
            let x = GS.rowPadX + CGFloat(index) * column
            term.frame = NSRect(x: x, y: 14, width: column - 12, height: 18)
            value.frame = NSRect(x: x, y: 32, width: column - 12, height: 20)
        }
    }
}

/// The window after the tour, drawn small and with no words (the web's
/// `MiniWindow`): the workspaces, the chat with its approval card, the
/// changes and the terminal, each a panel with its tabs.
@MainActor
final class GSMiniWindow: FlippedView, GSSized {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("The window after the tour: workspaces, a chat, the changes and a terminal, each a tab")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { (width * 10 / 16).rounded() }

    private func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ alpha: CGFloat, height: CGFloat = 4) {
        GS.tokens.text.color(alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: height / 2, yRadius: height / 2).fill()
    }

    /// One panel: its tab bar with `tabs` tabs, its ground, and its outline.
    private func panel(_ rect: NSRect, tabs: Int, work: Bool) -> NSRect {
        let radius: CGFloat = 7
        (work ? GS.work : GS.tokens.frame.color()).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        Depth.band(of: rect, radius: radius, inset: 1, color: GS.line)
        GS.line.setFill()
        NSRect(x: rect.minX, y: rect.minY + 17, width: rect.width, height: 1).fill()
        var x = rect.minX + 6
        for index in 0..<tabs {
            let width: CGFloat = index == 0 ? 26 : 20
            let tab = NSRect(x: x, y: rect.minY + 4, width: width, height: 9)
            if index == 0 {
                GS.tokens.text.color(0.13).setFill()
                NSBezierPath(roundedRect: tab, xRadius: 3, yRadius: 3).fill()
            } else {
                Depth.band(of: tab, radius: 3, inset: 1, color: GS.tokens.text.color(0.08))
            }
            x += width + 4
        }
        return NSRect(x: rect.minX + 8, y: rect.minY + 18 + 8, width: rect.width - 16, height: rect.height - 18 - 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds
        let radius: CGFloat = 12
        Depth.outer(GS.tokens.panelShadow, of: outer, radius: radius, fill: GS.tokens.window.color())
        GS.tokens.window.color().setFill()
        NSBezierPath(roundedRect: outer, xRadius: radius, yRadius: radius).fill()
        Depth.band(of: outer, radius: radius, inset: 1, color: GS.line)
        // The title bar: the lights, a title, the command center.
        for (index, light) in DockMetrics.lights.enumerated() {
            light.color().setFill()
            NSBezierPath(ovalIn: NSRect(x: 10 + CGFloat(index) * 10, y: 8, width: 6, height: 6)).fill()
        }
        bar(48, 9, 54, 0.55)
        GS.tint.setFill()
        NSBezierPath(roundedRect: NSRect(x: outer.midX - 60, y: 6, width: 120, height: 10), xRadius: 4, yRadius: 4).fill()

        let body = NSRect(x: 5, y: 22, width: outer.width - 10, height: outer.height - 27)
        let gap: CGFloat = 5
        let left = NSRect(x: body.minX, y: body.minY, width: (body.width * 0.26).rounded(), height: body.height)
        let rightWidth = (body.width * 0.3).rounded()
        let right = NSRect(x: body.maxX - rightWidth, y: body.minY, width: rightWidth, height: body.height)
        let middle = NSRect(x: left.maxX + gap, y: body.minY, width: right.minX - gap - left.maxX - gap, height: body.height)
        let topHeight = ((body.height - gap) * 1.35 / 2.35).rounded()
        let changes = NSRect(x: right.minX, y: right.minY, width: right.width, height: topHeight)
        let terminal = NSRect(x: right.minX, y: changes.maxY + gap, width: right.width, height: right.height - topHeight - gap)

        // The workspaces: a dot and a line each, the first waiting for you.
        let list = panel(left, tabs: 1, work: false)
        for (index, share) in [0.7, 0.55, 0.8, 0.48, 0.66, 0.58, 0.72].enumerated() {
            let y = list.minY + CGFloat(index) * 13
            (index == 0 ? GS.apricot : GS.tokens.text.color(0.18)).setFill()
            NSBezierPath(ovalIn: NSRect(x: list.minX, y: y, width: 4, height: 4)).fill()
            bar(list.minX + 10, y, (list.width - 10) * share, index == 0 ? 0.55 : 0.22)
        }

        // The chat: the owner's message, the answer, the approval card and the composer.
        let chat = panel(middle, tabs: 3, work: true)
        let message = NSRect(x: chat.maxX - chat.width * 0.58, y: chat.minY, width: chat.width * 0.58, height: 22)
        GS.tokens.raised.color(0.7).setFill()
        NSBezierPath(roundedRect: message, xRadius: 5, yRadius: 5).fill()
        bar(message.minX + 6, message.minY + 6, message.width - 12, 0.55)
        bar(message.minX + 6, message.minY + 13, (message.width - 12) * 0.6, 0.55)
        for (index, share) in [0.92, 0.86, 0.64].enumerated() {
            bar(chat.minX, message.maxY + 10 + CGFloat(index) * 9, chat.width * share, 0.22)
        }
        let card = NSRect(x: chat.minX, y: message.maxY + 10 + 3 * 9 + 6, width: chat.width, height: 40)
        GS.apricot.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: card, xRadius: 5, yRadius: 5).fill()
        Depth.band(of: card, radius: 5, inset: 1, color: GS.apricot.withAlphaComponent(0.22))
        bar(card.minX + 6, card.minY + 6, card.width * 0.4, 0.55)
        GS.glass.setFill()
        NSBezierPath(roundedRect: NSRect(x: card.minX + 6, y: card.minY + 14, width: card.width - 12, height: 9), xRadius: 3, yRadius: 3).fill()
        GS.text.setFill()
        NSBezierPath(roundedRect: NSRect(x: card.minX + 6, y: card.minY + 27, width: 18, height: 7), xRadius: 2, yRadius: 2).fill()
        GS.tokens.text.color(0.14).setFill()
        NSBezierPath(roundedRect: NSRect(x: card.minX + 28, y: card.minY + 27, width: 24, height: 7), xRadius: 2, yRadius: 2).fill()
        let composer = NSRect(x: chat.minX, y: chat.maxY - 18, width: chat.width, height: 18)
        GS.tokens.raised.color(0.55).setFill()
        NSBezierPath(roundedRect: composer, xRadius: 5, yRadius: 5).fill()
        Depth.band(of: composer, radius: 5, inset: 1, color: GS.line)

        // The changes: lines of a diff, two added and one removed.
        let diff = panel(changes, tabs: 3, work: false)
        for (index, share) in [0.6, 0.74, 0.82, 0.56, 0.7, 0.4].enumerated() {
            let row = NSRect(x: diff.minX - 4, y: diff.minY + CGFloat(index) * 10, width: diff.width + 8, height: 8)
            if index == 2 || index == 3 {
                GS.green.withAlphaComponent(0.12).setFill()
                row.fill()
            } else if index == 4 {
                Theme.Color.del.withAlphaComponent(0.12).setFill()
                row.fill()
            }
            bar(diff.minX, row.minY + 2, diff.width * share, 0.11)
        }

        // The terminal: a few lines.
        let shell = panel(terminal, tabs: 2, work: false)
        for (index, share) in [0.52, 0.68, 0.44, 0.6].enumerated() {
            bar(shell.minX, shell.minY + CGFloat(index) * 9, shell.width * share, 0.11)
        }
    }
}
