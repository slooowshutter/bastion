import AppKit
import PitwallKit
import QuartzCore

// Card A28b. The pull request in the header (its chip, "Open PR" and
// "Push"), the confirmation of a push with force, and the body of the
// Checks drawer. Every size, font and color is in `Theme.Review`,
// `Theme.Sheet` and `Theme.Color`. CONTRACTS-6.md 5.2, 5.4 and 5.5,
// `design/reference/v15-drawer-checks.png`.

/// One check of a pull request (`Check` of the schema).
public struct CheckInfo: Equatable, Sendable, Identifiable {
    public enum State: String, Equatable, Sendable {
        case pending, passed, failed, skipped, cancelled

        /// The word at the right of a row: "running", "passed", "failed",
        /// "skipped", "cancelled".
        public var word: String {
            switch self {
            case .pending: "running"
            case .passed: "passed"
            case .failed: "failed"
            case .skipped: "skipped"
            case .cancelled: "cancelled"
            }
        }
    }

    public var name: String
    public var state: State
    /// Empty: the check has no page to open.
    public var url: String

    public var id: String { name }

    public init(name: String, state: State, url: String = "") {
        self.name = name
        self.state = state
        self.url = url
    }
}

/// The pull request of a branch (`PullRequest` of the schema).
public struct PullRequestInfo: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case open, draft, merged, closed
    }

    public var number: UInt32
    public var url: String
    public var state: State
    /// Sorted by name, at most `CHECKS_MAX`.
    public var checks: [CheckInfo]
    /// Counted by the host before the cut. Skipped and cancelled checks
    /// are in no count.
    public var passed: UInt32
    public var failed: UInt32
    public var pending: UInt32

    public init(number: UInt32, url: String, state: State, checks: [CheckInfo] = [], passed: UInt32 = 0, failed: UInt32 = 0, pending: UInt32 = 0) {
        self.number = number
        self.url = url
        self.state = state
        self.checks = checks
        self.passed = passed
        self.failed = failed
        self.pending = pending
    }
}

/// True for a URL that the app opens: it starts with "https://"
/// (CONTRACTS-6.md 5.4 rule 6). Every other text, the empty one included,
/// is never opened.
public func isOpenableURL(_ url: String) -> Bool {
    url.hasPrefix("https://")
}

// MARK: - The header

/// What the header shows about the branch on GitHub. Its owner (card A35)
/// makes it from the `git:` stream.
public struct PullRequestBarModel: Equatable, Sendable {
    /// `GitState.pull_request`. `nil`: the branch has none.
    public var pullRequest: PullRequestInfo?
    /// The project has a GitHub origin and a GitHub login, and the
    /// workspace is ready: "Open PR" can show.
    public var canCreate = false
    /// `GitState.unpushed`.
    public var unpushed: UInt32 = 0
    /// A `push_branch` is on its way.
    public var isPushing = false
    /// `GitState.pr_error`. Empty: the last ask worked.
    public var error = ""

    public init() {}
}

public enum PullRequestBarAction: Equatable, Sendable {
    /// A click on the chip: its URL. The owner of the view opens it in the
    /// browser.
    case openURL(String)
    /// "Open PR": the owner of the view shows the pull request sheet.
    case createPullRequest
    /// "Push": `push_branch` with no force.
    case push
}

public enum PullRequestBarID {
    /// The chip "#<number>".
    public static let chip = "prbar.chip"
    public static let create = "prbar.create"
    public static let push = "prbar.push"
    /// The warning mark of `error`.
    public static let error = "prbar.error"
}

/// The part of the header about the pull request: a row of chips, each
/// `Theme.Review.chipHeight` high with corners of `chipRadius`,
/// `chipPaddingX` at each side, `raised` behind and `hover` under the
/// pointer, `chipGap` apart. The view is as high as a chip. It is "dumb":
/// a click sends an action and changes nothing. Every chip is an
/// `NSControl`. From the left, each only when its rule holds:
///
/// 1. **The warning** (`PullRequestBarID.error`), when `error` is not
///    empty: the SF Symbol `exclamationmark.triangle` of 12 in `amber`,
///    with `error` as its tooltip. It is an image view, no button.
/// 2. **The chip of the pull request** (`PullRequestBarID.chip`), when
///    there is one: "#<number>" in `Theme.Font.mono(chipSize)`, in the
///    color of its state (CONTRACTS-6.md 5.5): open `add`, draft `soft`,
///    merged `blue`, closed `mute`. Its tooltip is "Pull request
///    #<number>, <state>" with the state as "open", "draft", "merged" or
///    "closed". A click sends `.openURL(url)`. With a URL that
///    `isOpenableURL` refuses, the chip is not enabled.
/// 3. **"Open PR"** (`PullRequestBarID.create`), when there is no pull
///    request, or the one there is merged or closed, and `canCreate` is
///    true: the title in `Theme.Font.ui(chipSize, .medium)`, `text`. A
///    click sends `.createPullRequest`.
/// 4. **"Push"** (`PullRequestBarID.push`), when `unpushed` is above 0:
///    the title "Push" in the same font, `text`; its tooltip is "1 commit
///    is not on origin" or "<n> commits are not on origin". While
///    `isPushing` its title is "Pushing…", in `mute`, and it is not
///    enabled. A click sends `.push`.
///
/// With nothing to show the view is empty and its width is 0.
///
/// Card A916. A bar made while the dock's window lives has the web's look of
/// the title bar (`Theme.Review.Web.bar…`): every chip `barHeight` high,
/// `barSpacing` apart. The pull request is a quiet chip: Lucide's
/// `git-pull-request` in the color of its state, then "PR #<number>" in
/// `soft`, nothing behind until the pointer is over it (`hoverWash`). "Open
/// PR" is the web's "Create PR": the glyph in `soft` and the words in `text`
/// on `raised`; "Push" is on `raised` too. What a click sends stays.
@MainActor
public final class PullRequestBarView: NSView {
    /// The width of the warning mark: the SF Symbol of 12.
    private static let warningWidth: CGFloat = 12
    /// Card A916. True for a bar made while the dock's window lives.
    private let web = Theme.Review.Web.isOn

    private var storedModel: PullRequestBarModel
    private let errorView = NSImageView()
    private let chipButton = BarChipButton()
    private let createButton = BarChipButton()
    private let pushButton = BarChipButton()

    /// What the view shows. A new value never sends an action. The view
    /// calls `invalidateIntrinsicContentSize()` when its width changes.
    public var model: PullRequestBarModel {
        get { storedModel }
        set {
            storedModel = newValue
            applyModel()
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (PullRequestBarAction) -> Void)?

    public init(model: PullRequestBarModel) {
        storedModel = model
        super.init(frame: .zero)

        errorView.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.error)
        errorView.imageScaling = .scaleProportionallyDown
        addSubview(errorView)

        chipButton.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.chip)
        chipButton.onClick = { [weak self] in
            guard let self, let pullRequest = self.storedModel.pullRequest else { return }
            self.onAction?(.openURL(pullRequest.url))
        }
        addSubview(chipButton)

        createButton.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.create)
        createButton.onClick = { [weak self] in self?.onAction?(.createPullRequest) }
        addSubview(createButton)

        pushButton.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.push)
        pushButton.onClick = { [weak self] in self?.onAction?(.push) }
        addSubview(pushButton)

        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PullRequestBarView is made in code")
    }

    /// The width of the chips with their gaps, and `chipHeight`.
    public override var intrinsicContentSize: NSSize {
        var width: CGFloat = 0
        var first = true
        for part in parts() {
            if !first { width += gap }
            width += part.size.width
            first = false
        }
        return NSSize(width: width, height: web ? Theme.Review.Web.barHeight : Theme.Review.chipHeight)
    }

    /// Between two chips.
    private var gap: CGFloat { web ? Theme.Review.Web.barSpacing : Theme.Review.chipGap }

    public override func layout() {
        super.layout()
        var x: CGFloat = 0
        for (index, part) in parts().enumerated() {
            if index > 0 { x += gap }
            part.view.frame = NSRect(
                x: x, y: (bounds.height - part.size.height) / 2, width: part.size.width, height: part.size.height)
            x += part.size.width
        }
    }

    /// The color of the chip of a pull request in this state.
    public static func color(for state: PullRequestInfo.State) -> NSColor {
        switch state {
        case .open: Theme.Color.add
        case .draft: Theme.Color.soft
        case .merged: Theme.Color.blue
        case .closed: Theme.Color.mute
        }
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds already.
    func applyColors() {
        applyModel()
        needsLayout = true
    }

    /// Writes the model into the chips, their titles, colors, tooltips and
    /// enabled state. Sends no action.
    private func applyModel() {
        if web {
            applyModelTheWebsWay()
            return
        }
        let showsWarning = !storedModel.error.isEmpty
        errorView.isHidden = !showsWarning
        errorView.toolTip = showsWarning ? storedModel.error : nil
        errorView.image = warningImage()
        errorView.contentTintColor = Theme.Color.amber

        if let pullRequest = storedModel.pullRequest {
            chipButton.isHidden = false
            chipButton.toolTip = "Pull request #\(pullRequest.number), \(pullRequest.state.rawValue)"
            chipButton.setChipTitle(
                "#\(pullRequest.number)", font: Theme.Font.mono(Theme.Review.chipSize), color: Self.color(for: pullRequest.state))
            chipButton.isEnabled = isOpenableURL(pullRequest.url)
        } else {
            chipButton.isHidden = true
            chipButton.isEnabled = false
        }

        let leavesRoom = storedModel.pullRequest == nil || storedModel.pullRequest?.state == .merged || storedModel.pullRequest?.state == .closed
        let showsCreate = storedModel.canCreate && leavesRoom
        createButton.isHidden = !showsCreate
        createButton.isEnabled = showsCreate
        createButton.setChipTitle("Open PR", font: Theme.Font.ui(Theme.Review.chipSize, .medium), color: Theme.Color.text)

        let showsPush = storedModel.unpushed > 0
        pushButton.isHidden = !showsPush
        if showsPush {
            pushButton.setChipTitle(
                storedModel.isPushing ? "Pushing…" : "Push",
                font: Theme.Font.ui(Theme.Review.chipSize, .medium),
                color: storedModel.isPushing ? Theme.Color.mute : Theme.Color.text)
            pushButton.isEnabled = !storedModel.isPushing
            pushButton.toolTip = storedModel.unpushed == 1 ? "1 commit is not on origin" : "\(storedModel.unpushed) commits are not on origin"
        } else {
            pushButton.isEnabled = false
            pushButton.toolTip = nil
        }
    }

    /// Card A916. `applyModel` in the web's look: the same chips, rules,
    /// tooltips and enabled states, with the web's words and colors.
    private func applyModelTheWebsWay() {
        let look = Theme.Review.Web.self
        let font = Theme.Font.ui(look.barSize)
        let showsWarning = !storedModel.error.isEmpty
        errorView.isHidden = !showsWarning
        errorView.toolTip = showsWarning ? storedModel.error : nil
        errorView.image = warningImage()
        errorView.contentTintColor = Theme.Color.amber

        if let pullRequest = storedModel.pullRequest {
            chipButton.isHidden = false
            chipButton.toolTip = "Pull request #\(pullRequest.number), \(pullRequest.state.rawValue)"
            chipButton.setChipTitle("PR #\(pullRequest.number)", font: font, color: Theme.Color.soft)
            chipButton.useTheWebsLook(glyph: Self.color(for: pullRequest.state), fill: .clear, hover: Theme.Color.hoverWash, paddingX: look.quietPaddingX)
            chipButton.isEnabled = isOpenableURL(pullRequest.url)
        } else {
            chipButton.isHidden = true
            chipButton.isEnabled = false
        }

        let leavesRoom = storedModel.pullRequest == nil || storedModel.pullRequest?.state == .merged || storedModel.pullRequest?.state == .closed
        let showsCreate = storedModel.canCreate && leavesRoom
        createButton.isHidden = !showsCreate
        createButton.isEnabled = showsCreate
        createButton.setChipTitle("Create PR", font: font, color: Theme.Color.text)
        createButton.useTheWebsLook(glyph: Theme.Color.soft, fill: Theme.Color.raised, hover: look.barHover, paddingX: look.barPaddingX)

        let showsPush = storedModel.unpushed > 0
        pushButton.isHidden = !showsPush
        pushButton.useTheWebsLook(glyph: nil, fill: Theme.Color.raised, hover: look.barHover, paddingX: look.barPaddingX)
        if showsPush {
            pushButton.setChipTitle(storedModel.isPushing ? "Pushing…" : "Push", font: font, color: storedModel.isPushing ? Theme.Color.mute : Theme.Color.text)
            pushButton.isEnabled = !storedModel.isPushing
            pushButton.toolTip = storedModel.unpushed == 1 ? "1 commit is not on origin" : "\(storedModel.unpushed) commits are not on origin"
        } else {
            pushButton.isEnabled = false
            pushButton.toolTip = nil
        }
    }

    /// The shown parts from the left with the size each takes.
    private func parts() -> [(view: NSView, size: NSSize)] {
        if web {
            return [errorView, chipButton, createButton, pushButton].filter { !$0.isHidden }.map { view in
                (view, view === errorView ? NSSize(width: Self.warningWidth, height: Self.warningWidth) : (view as? BarChipButton)?.webSize ?? .zero)
            }
        }
        var out: [(NSView, NSSize)] = []
        if !errorView.isHidden {
            out.append((errorView, NSSize(width: Self.warningWidth, height: Self.warningWidth)))
        }
        if !chipButton.isHidden {
            out.append((chipButton, chipSize(chipButton.attributedTitle.string, font: Theme.Font.mono(Theme.Review.chipSize))))
        }
        if !createButton.isHidden {
            out.append((createButton, chipSize(createButton.attributedTitle.string, font: Theme.Font.ui(Theme.Review.chipSize, .medium))))
        }
        if !pushButton.isHidden {
            out.append((pushButton, chipSize(pushButton.attributedTitle.string, font: Theme.Font.ui(Theme.Review.chipSize, .medium))))
        }
        return out
    }

    /// The size of a chip: its title, `chipPaddingX` at each side.
    private func chipSize(_ title: String, font: NSFont) -> NSSize {
        NSSize(width: shellTextSize(title, font: font).width + 2 * Theme.Review.chipPaddingX, height: Theme.Review.chipHeight)
    }

    /// The SF Symbol of the warning, in the size of the contract.
    private func warningImage() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.warningWidth, weight: .regular)
        let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

/// The chip of the header. A click reports through `onClick` and changes
/// nothing. `raised` behind, and `hover` under the pointer. Its title is
/// drawn as it was set, also when the chip is off.
@MainActor
private final class BarChipButton: ShellButton {
    override class var cellClass: AnyClass? {
        get { BarChipCell.self }
        set {}
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .regularSquare
        layer?.cornerRadius = Theme.Review.chipRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
    }

    func setChipTitle(_ title: String, font: NSFont, color: NSColor) {
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
    }

    /// Card A916. The web's look of the title bar: `fill` behind, `hover`
    /// under the pointer, corners of `barRadius`, `paddingX` at each side;
    /// with a `glyph` color, Lucide's `git-pull-request` in it before the
    /// title, `barGap` apart. `nil` until set: design 15's chip.
    private(set) var web: (glyph: NSColor?, fill: NSColor, hover: NSColor, paddingX: CGFloat)?
    private var hovered = false

    func useTheWebsLook(glyph: NSColor?, fill: NSColor, hover: NSColor, paddingX: CGFloat) {
        web = (glyph, fill, hover, paddingX)
        layer?.cornerRadius = Theme.Review.Web.barRadius
        layer?.backgroundColor = (hovered ? hover : fill).cgColor
        needsDisplay = true
    }

    /// The size of the chip in the web's look: its glyph, its title, its paddings.
    var webSize: NSSize {
        guard let web else { return .zero }
        let look = Theme.Review.Web.self
        let glyph = web.glyph == nil ? 0 : look.barGlyph + look.barGap
        return NSSize(width: 2 * web.paddingX + glyph + ceil(attributedTitle.size().width), height: look.barHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        layer?.backgroundColor = (web?.hover ?? Theme.Color.hover).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        layer?.backgroundColor = (web?.fill ?? Theme.Color.raised).cgColor
    }
}

/// Draws the attributed title as it is, centered, in every state, and
/// nothing else: the background of a chip is its layer.
private final class BarChipCell: NSButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        if let web = (controlView as? BarChipButton)?.web {
            // Card A916: the glyph, then the title, from the left padding.
            let look = Theme.Review.Web.self
            var x = cellFrame.minX + web.paddingX
            if let glyph = web.glyph {
                let box = NSRect(x: x, y: cellFrame.midY - look.barGlyph / 2, width: look.barGlyph, height: look.barGlyph)
                DockGlyph.pullRequest.draw(in: box, size: look.barGlyph, color: glyph)
                x = box.maxX + look.barGap
            }
            let size = attributedTitle.size()
            attributedTitle.draw(in: NSRect(x: x, y: cellFrame.midY - size.height / 2, width: size.width, height: size.height))
            return
        }
        _ = drawTitle(attributedTitle, withFrame: cellFrame, in: controlView)
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {}

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

// MARK: - The push with force

/// What the confirmation of a push with force shows. The app offers it
/// when a push answered `FAILED_PRECONDITION` (CONTRACTS-6.md 5.2, 5.5).
public struct ForcePushModel: Equatable, Sendable {
    public var branch = ""
    public var isPushing = false
    /// Why the push with force failed. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum ForcePushAction: Equatable, Sendable {
    /// "Push with force": `push_branch` with `force` true.
    case forcePush
    case cancel
}

public enum ForcePushID {
    public static let heading = "force.heading"
    public static let text = "force.text"
    public static let branch = "force.branch"
    public static let problem = "force.problem"
    public static let push = "force.push"
    public static let cancel = "force.cancel"
}

/// The confirmation of a push with force: a view of `ForcePushSheet.size`,
/// on `surface`, "dumb", with `Theme.Sheet.padding` around. From the top:
/// 1. The heading (`ForcePushID.heading`): "Push with force?", as the
///    title of a sheet (`titleSize`, semibold, `text`, `titleHeight`).
///    Then `titleBottom`.
/// 2. The text (`ForcePushID.text`), in `Theme.Font.ui(textSize)`, `body`,
///    with the line height `textLineHeight`, on as many lines as it needs
///    at the width of the sheet: `ForcePushSheet.warning`.
/// 3. `gap`, then the branch (`ForcePushID.branch`): `model.branch` in
///    `Theme.Font.mono(metaSize)`, `soft`, cut in its middle when too long.
/// 4. When `error` is not empty: `gap`, and the error
///    (`ForcePushID.problem`) in `Theme.Font.ui(problemSize)`, `del`, cut
///    with "…".
/// 5. At the bottom right: "Push with force" (`ForcePushID.push`: a button
///    that destroys, `del` behind and its title in `bg`) and, `buttonGap`
///    to its left, "Cancel" (`ForcePushID.cancel`). While `isPushing` the
///    first one reads "Pushing…" and is not enabled. "Cancel" is always
///    enabled. They send `.forcePush` and `.cancel`.
@MainActor
public final class ForcePushSheet: NSView {
    public static let size = NSSize(width: 440, height: 220)

    /// The text of the confirmation: it says that the commits of origin
    /// that this branch does not have are replaced (CONTRACTS-6.md 5.5).
    public static let warning =
        "Origin has commits that this branch does not have. A push with force replaces them with the commits of this branch. Git refuses it when origin moved again since this workspace last saw it."

    private var storedModel: ForcePushModel
    private let headingField = shellLabel("Push with force?", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let textField = NSTextField(wrappingLabelWithString: ForcePushSheet.warning)
    private let branchField = shellLabel("", font: Theme.Font.mono(Theme.Sheet.metaSize), color: Theme.Color.soft)
    private let problemField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let pushButton = SheetActionButton()
    private let cancelButton = SheetActionButton()

    public var model: ForcePushModel {
        get { storedModel }
        set {
            storedModel = newValue
            applyModel()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (ForcePushAction) -> Void)?

    public init(model: ForcePushModel) {
        storedModel = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        appearance = NSAppearance(named: .darkAqua)

        headingField.identifier = NSUserInterfaceItemIdentifier(ForcePushID.heading)
        addSubview(headingField)

        textField.identifier = NSUserInterfaceItemIdentifier(ForcePushID.text)
        textField.font = Theme.Font.ui(Theme.Sheet.textSize)
        textField.textColor = Theme.Color.body
        textField.isEditable = false
        textField.isSelectable = false
        textField.drawsBackground = false
        textField.isBezeled = false
        textField.lineBreakMode = .byWordWrapping
        textField.maximumNumberOfLines = 0
        textField.attributedStringValue = warningText()
        addSubview(textField)

        branchField.identifier = NSUserInterfaceItemIdentifier(ForcePushID.branch)
        branchField.lineBreakMode = .byTruncatingMiddle
        addSubview(branchField)

        problemField.identifier = NSUserInterfaceItemIdentifier(ForcePushID.problem)
        addSubview(problemField)

        pushButton.identifier = NSUserInterfaceItemIdentifier(ForcePushID.push)
        pushButton.onClick = { [weak self] in self?.onAction?(.forcePush) }
        addSubview(pushButton)

        cancelButton.identifier = NSUserInterfaceItemIdentifier(ForcePushID.cancel)
        cancelButton.onClick = { [weak self] in self?.onAction?(.cancel) }
        addSubview(cancelButton)

        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ForcePushSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        let padding = Theme.Sheet.padding
        let width = bounds.width
        let height = bounds.height
        let contentWidth = max(0, width - 2 * padding)

        var y = padding
        let headingSize = fittedSize(headingField)
        headingField.frame = NSRect(x: padding, y: y, width: min(headingSize.width, contentWidth), height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let textHeight = warningHeight(width: contentWidth)
        textField.frame = NSRect(x: padding, y: y, width: contentWidth, height: textHeight)
        y += textHeight + Theme.Sheet.gap

        let branchSize = fittedSize(branchField)
        branchField.frame = NSRect(x: padding, y: y, width: contentWidth, height: branchSize.height)
        y += branchSize.height

        if !problemField.isHidden {
            y += Theme.Sheet.gap
            let problemSize = fittedSize(problemField)
            problemField.frame = NSRect(x: padding, y: y, width: contentWidth, height: problemSize.height)
        }

        let buttonTop = height - padding - Theme.Sheet.buttonHeight
        let pushWidth = buttonWidth(pushButton.attributedTitle.string)
        let cancelWidth = buttonWidth(cancelButton.attributedTitle.string)
        pushButton.frame = NSRect(x: width - padding - pushWidth, y: buttonTop, width: pushWidth, height: Theme.Sheet.buttonHeight)
        cancelButton.frame = NSRect(
            x: pushButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonTop, width: cancelWidth,
            height: Theme.Sheet.buttonHeight)
    }

    /// Writes the model into the views. Sends no action.
    private func applyModel() {
        branchField.stringValue = storedModel.branch
        problemField.stringValue = storedModel.error
        problemField.isHidden = storedModel.error.isEmpty

        pushButton.configure(
            title: storedModel.isPushing ? "Pushing…" : "Push with force",
            background: Theme.Color.del, titleColor: Theme.Color.bg)
        pushButton.isEnabled = !storedModel.isPushing
        cancelButton.configure(title: "Cancel", background: Theme.Color.raised, titleColor: Theme.Color.text)
        cancelButton.isEnabled = true
    }

    /// The warning, with the line height of the contract.
    private func warningText() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Theme.Sheet.textLineHeight
        paragraph.maximumLineHeight = Theme.Sheet.textLineHeight
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(
            string: Self.warning,
            attributes: [
                .font: Theme.Font.ui(Theme.Sheet.textSize),
                .foregroundColor: Theme.Color.body,
                .paragraphStyle: paragraph,
            ])
    }

    /// The height the warning needs at this width.
    private func warningHeight(width: CGFloat) -> CGFloat {
        guard let cell = textField.cell else { return Theme.Sheet.textLineHeight }
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: CGFloat.greatestFiniteMagnitude))
        return max(Theme.Sheet.textLineHeight, ceil(size.height))
    }

    /// The width of a button: its title, `buttonPaddingX` at each side.
    private func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + 2 * Theme.Sheet.buttonPaddingX
    }
}

/// A button of a sheet: its title centered, the background it was given.
/// A click reports through `onClick` and changes nothing.
@MainActor
private final class SheetActionButton: ShellButton {
    override class var cellClass: AnyClass? {
        get { SheetActionCell.self }
        set {}
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .regularSquare
        layer?.cornerRadius = Theme.Sheet.buttonRadius
    }

    func configure(title: String, background: NSColor, titleColor: NSColor) {
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: titleColor])
    }
}

/// Draws the attributed title as it is, centered, in every state.
private final class SheetActionCell: NSButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        _ = drawTitle(attributedTitle, withFrame: cellFrame, in: controlView)
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {}

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

// MARK: - The Checks drawer

/// What the Checks drawer shows. Its owner (card A35) makes it with `make`.
public struct ChecksDrawerModel: Equatable, Sendable {
    public var checks: [CheckInfo] = []
    /// The small text of the head of the drawer.
    public var meta = ""
    /// A line under the list, in `mute`. Empty: none.
    public var note = ""
    /// Shown in place of the list while `checks` is empty.
    public var emptyText = ""

    public init() {}

    /// The model of a branch.
    /// - `checks`: those of the pull request, in their order. With no pull
    ///   request: none.
    /// - `meta`: with checks that count, "<passed> of <n> passed", where
    ///   `n` is `passed` + `failed` + `pending`; with a pull request and
    ///   `n` 0: "no checks"; with no pull request: empty.
    /// - `emptyText`: with no pull request "This branch has no pull
    ///   request."; with one that has no check "This pull request has no
    ///   check."; else empty.
    /// - `note`: `error` when it is not empty (`GitState.pr_error`: the
    ///   list is then the last one that the host got).
    public static func make(pullRequest: PullRequestInfo?, error: String) -> ChecksDrawerModel {
        var model = ChecksDrawerModel()
        guard let pullRequest else {
            model.emptyText = "This branch has no pull request."
            return model
        }
        model.checks = pullRequest.checks
        let counted = pullRequest.passed + pullRequest.failed + pullRequest.pending
        model.meta = counted == 0 ? "no checks" : "\(pullRequest.passed) of \(counted) passed"
        if pullRequest.checks.isEmpty {
            model.emptyText = "This pull request has no check."
        }
        model.note = error
        return model
    }
}

public enum ChecksDrawerAction: Equatable, Sendable {
    /// A click on a check: its URL.
    case openURL(String)
}

public enum ChecksID {
    /// The row of a check, the label of its name and the label of its
    /// word, by the name of the check.
    public static func row(_ name: String) -> String { "checks.row.\(name)" }
    public static func name(_ name: String) -> String { "checks.name.\(name)" }
    public static func word(_ name: String) -> String { "checks.word.\(name)" }
    /// Card A915. The mark of the state of a check, in the web's look.
    public static func mark(_ name: String) -> String { "checks.mark.\(name)" }
    public static let note = "checks.note"
    public static let empty = "checks.empty"
}

/// The body of the Checks drawer. The shell draws the drawer around it
/// (the head with "Checks" and `model.meta`). The view is "dumb" and lays
/// out with no window on the screen.
///
/// **The list**: one row for each check, from the top, with
/// `bodyPaddingX` at each side, in a scroll view with a vertical scroller
/// of the overlay style, down to the note or to the bottom. A row is a
/// button (an `NSControl`) with the identifier `ChecksID.row(name)`,
/// `checkRowHeight` high, with corners of `rowRadius` and `hoverWash`
/// behind it while the pointer is over it. A click sends `.openURL(url)`;
/// with a URL that `isOpenableURL` refuses, the row is not enabled. From
/// the left, `checkRowPaddingX` from the edge and `checkGap` apart:
/// - the icon of the state, `checkIcon` wide: passed, the SF Symbol
///   `checkmark` in `add`; pending, `circle.dashed` in `amber` (it pulses
///   as a working dot: SHEET.md, "Motion"); failed, `xmark.circle` in
///   `del`; skipped and cancelled, `slash.circle` in `faint`;
/// - the name (`ChecksID.name(name)`) in `Theme.Font.ui(checkNameSize)`:
///   `text`, and `mute` for a skipped or cancelled check; cut with "…".
///
/// At the right, `checkRowPaddingX` from the edge: the word of the state
/// (`ChecksID.word(name)`: `state.word`) in
/// `Theme.Font.mono(checkMetaSize)`, `mute`. The name ends `checkGap`
/// before it.
///
/// **The note** (`ChecksID.note`), when not empty: `noteHeight` high at
/// the bottom, `bodyPaddingX` + `checkRowPaddingX` from the left,
/// `Theme.Font.ui(noteSize)`, `amber`, cut with "…".
///
/// **With no check**, a label with the identifier `ChecksID.empty` shows
/// `model.emptyText`, centered, `emptyTop` under the top, in
/// `Theme.Font.ui(emptySize)`, `mute`.
@MainActor
public final class ChecksDrawerView: NSView {
    private var storedModel: ChecksDrawerModel

    private let scroll = NSScrollView()
    private let content = FlippedView()
    private let noteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.noteSize), color: Theme.Color.amber)
    private let emptyLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.emptySize), color: Theme.Color.mute)
    private var rows: [CheckRowButton] = []
    /// Card A915. True in the dock: the view wears the web's look
    /// (`Theme.Review.Web`) for its life. False: design 15's, as before.
    private let web = Theme.Review.Web.isOn

    public var model: ChecksDrawerModel {
        get { storedModel }
        set {
            storedModel = newValue
            applyModel()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (ChecksDrawerAction) -> Void)?

    public init(model: ChecksDrawerModel) {
        storedModel = model
        super.init(frame: .zero)

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.Color.surface.cgColor
        scroll.documentView = content
        addSubview(scroll)

        noteLabel.identifier = NSUserInterfaceItemIdentifier(ChecksID.note)
        addSubview(noteLabel)

        emptyLabel.identifier = NSUserInterfaceItemIdentifier(ChecksID.empty)
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        if web {
            // The web's `ChecksPanel` (1075): the list on the panel's own
            // ground, the note at 12, the empty text as its `Quiet`.
            content.layer?.backgroundColor = nil
            noteLabel.font = Theme.Font.ui(Theme.Review.Web.metaSize)
            quietLabel(emptyLabel, detail: false)
        }
        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChecksDrawerView is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        if web {
            layoutTheWebsWay()
            return
        }
        let width = bounds.width
        let height = bounds.height
        let padding = Theme.Review.bodyPaddingX
        let contentWidth = max(0, width - 2 * padding)
        let noteHeight = storedModel.note.isEmpty ? 0 : Theme.Review.noteHeight
        let areaHeight = max(0, height - noteHeight)

        let rowsHeight = CGFloat(rows.count) * Theme.Review.checkRowHeight
        scroll.frame = NSRect(x: padding, y: 0, width: contentWidth, height: areaHeight)
        content.frame = NSRect(x: 0, y: 0, width: contentWidth, height: max(rowsHeight, areaHeight))
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(
                x: 0, y: CGFloat(index) * Theme.Review.checkRowHeight, width: contentWidth, height: Theme.Review.checkRowHeight)
        }

        if noteHeight > 0 {
            noteLabel.frame = NSRect(
                x: padding + Theme.Review.checkRowPaddingX, y: height - noteHeight,
                width: max(0, contentWidth - Theme.Review.checkRowPaddingX), height: noteHeight)
        }

        emptyLabel.frame = NSRect(x: 0, y: Theme.Review.emptyTop, width: width, height: fittedSize(emptyLabel).height)
    }

    /// Card A915. The list `px-2` with rows `h-8`; the note at the bottom.
    private func layoutTheWebsWay() {
        let look = Theme.Review.Web.self
        let width = bounds.width
        let height = bounds.height
        let contentWidth = max(0, width - 2 * look.listInset)
        let noteHeight = storedModel.note.isEmpty ? 0 : Theme.Review.noteHeight
        let areaHeight = max(0, height - noteHeight)
        let rowsHeight = CGFloat(rows.count) * look.checkRowHeight
        scroll.frame = NSRect(x: look.listInset, y: 0, width: contentWidth, height: areaHeight)
        content.frame = NSRect(x: 0, y: 0, width: contentWidth, height: max(rowsHeight, areaHeight))
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * look.checkRowHeight, width: contentWidth, height: look.checkRowHeight)
        }
        if noteHeight > 0 {
            noteLabel.frame = NSRect(
                x: look.listInset + look.rowPaddingX, y: height - noteHeight, width: max(0, contentWidth - look.rowPaddingX), height: noteHeight)
        }
        placeQuiet(title: emptyLabel, in: bounds)
    }

    /// Card A908. The colors of `Theme.Color` again, after a change of the
    /// theme: the ground of the list, the labels, and the rows, made again.
    func applyColors() {
        content.layer?.backgroundColor = web ? nil : Theme.Color.surface.cgColor
        noteLabel.textColor = Theme.Color.amber
        emptyLabel.textColor = web ? Theme.Color.soft : Theme.Color.mute
        rebuildRows()
        needsLayout = true
    }

    /// Writes the model into the rows, the note and the empty text. Sends
    /// no action.
    private func applyModel() {
        noteLabel.stringValue = storedModel.note
        noteLabel.isHidden = storedModel.note.isEmpty
        emptyLabel.stringValue = storedModel.emptyText
        emptyLabel.isHidden = !storedModel.checks.isEmpty
        scroll.isHidden = storedModel.checks.isEmpty
        rebuildRows()
    }

    /// One row for each check, from the top.
    private func rebuildRows() {
        for row in rows {
            row.removeFromSuperview()
        }
        rows = []
        for check in storedModel.checks {
            let row = CheckRowButton()
            row.configure(check: check)
            row.onClick = { [weak self] in self?.onAction?(.openURL(check.url)) }
            content.addSubview(row)
            rows.append(row)
        }
    }
}

/// One row of a check: the icon of its state, its name and the word of the
/// state.
@MainActor
private final class CheckRowButton: ShellButton {
    private let iconView = NSImageView()
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Review.checkNameSize), color: Theme.Color.text)
    private let wordField: NSTextField
    /// Card A915. The web's row (1081): Lucide's marks, or its `Working`.
    private let web = Theme.Review.Web.isOn
    private let markView = CheckMarkView()

    override init(frame frameRect: NSRect) {
        if Theme.Review.Web.isOn {
            // The word keeps its text (`state.word`) and is drawn as the web writes it: "Skipped".
            let word = TypesetLabel.make("", font: Theme.Review.Web.metaFont, color: Theme.Review.Web.mute)
            word.shown = { $0.prefix(1).uppercased() + $0.dropFirst() }
            wordField = word
        } else {
            wordField = shellLabel("", font: Theme.Font.mono(Theme.Review.checkMetaSize), color: Theme.Color.mute)
        }
        super.init(frame: frameRect)
        if web {
            layer?.cornerRadius = Theme.Review.Web.rowRadius
            nameField.font = Theme.Font.ui(Theme.Review.Web.textSize)
            addSubview(markView)
            addSubview(nameField)
            addSubview(wordField)
            return
        }
        layer?.cornerRadius = Theme.Review.rowRadius
        iconView.wantsLayer = true
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)
        addSubview(nameField)
        addSubview(wordField)
    }

    func configure(check: CheckInfo) {
        identifier = NSUserInterfaceItemIdentifier(ChecksID.row(check.name))
        isEnabled = isOpenableURL(check.url)
        if web {
            configureTheWebsWay(check)
            return
        }

        iconView.image = symbol(for: check.state)
        iconView.contentTintColor = Self.color(for: check.state)
        if check.state == .pending {
            pulse()
        } else {
            iconView.layer?.removeAnimation(forKey: "pulse")
        }

        nameField.stringValue = check.name
        nameField.identifier = NSUserInterfaceItemIdentifier(ChecksID.name(check.name))
        nameField.textColor = check.state == .skipped || check.state == .cancelled ? Theme.Color.mute : Theme.Color.text

        wordField.stringValue = check.state.word
        wordField.identifier = NSUserInterfaceItemIdentifier(ChecksID.word(check.name))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    /// Card A915. The mark of the state in `checkSlot`; the name in `text`
    /// (`mute` when skipped or cancelled); at the right, in `mute`, the word
    /// of a state that the mark does not say alone ("Running", "Skipped",
    /// "Cancelled"). The web shows a check's time there; a check of the
    /// schema has none, so a passed or failed one shows its mark only.
    private func configureTheWebsWay(_ check: CheckInfo) {
        markView.state = check.state
        markView.identifier = NSUserInterfaceItemIdentifier(ChecksID.mark(check.name))
        nameField.stringValue = check.name
        nameField.identifier = NSUserInterfaceItemIdentifier(ChecksID.name(check.name))
        nameField.textColor = check.state == .skipped || check.state == .cancelled ? Theme.Review.Web.mute : Theme.Color.text
        wordField.stringValue = check.state.word
        wordField.identifier = NSUserInterfaceItemIdentifier(ChecksID.word(check.name))
        wordField.isHidden = check.state == .passed || check.state == .failed
        toolTip = check.state.word.prefix(1).uppercased() + check.state.word.dropFirst()
    }

    private func layoutTheWebsWay() {
        let look = Theme.Review.Web.self
        let width = bounds.width
        let height = bounds.height
        var x = look.rowPaddingX
        markView.frame = NSRect(x: x, y: ((height - look.checkSlot) / 2).rounded(), width: look.checkSlot, height: look.checkSlot)
        x += look.checkSlot + look.checkGap
        var right = width - look.rowPaddingX
        if !wordField.isHidden {
            let wordSize = fittedSize(wordField)
            wordField.frame = NSRect(x: right - wordSize.width, y: ((height - wordSize.height) / 2).rounded() + 1, width: wordSize.width, height: wordSize.height)
            right -= wordSize.width + look.checkGap
        }
        let nameSize = fittedSize(nameField)
        nameField.frame = NSRect(x: x, y: ((height - nameSize.height) / 2).rounded(), width: max(0, min(nameSize.width, right - x)), height: nameSize.height)
    }

    override func layout() {
        super.layout()
        if web {
            layoutTheWebsWay()
            return
        }
        let width = bounds.width
        let height = bounds.height
        var x = Theme.Review.checkRowPaddingX
        iconView.frame = NSRect(
            x: x, y: (height - Theme.Review.checkIcon) / 2, width: Theme.Review.checkIcon, height: Theme.Review.checkIcon)
        x += Theme.Review.checkIcon + Theme.Review.checkGap

        let wordSize = fittedSize(wordField)
        let wordX = width - Theme.Review.checkRowPaddingX - wordSize.width
        wordField.frame = NSRect(x: wordX, y: (height - wordSize.height) / 2, width: wordSize.width, height: wordSize.height)

        let nameSize = fittedSize(nameField)
        let nameWidth = max(0, min(nameSize.width, wordX - Theme.Review.checkGap - x))
        nameField.frame = NSRect(x: x, y: (height - nameSize.height) / 2, width: nameWidth, height: nameSize.height)
    }

    /// The pulse of a check that runs: a layer animation, never a wait.
    private func pulse() {
        guard let layer = iconView.layer, layer.animation(forKey: "pulse") == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.35
        animation.duration = 0.8
        animation.autoreverses = true
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "pulse")
    }

    private static func color(for state: CheckInfo.State) -> NSColor {
        switch state {
        case .passed: Theme.Color.add
        case .pending: Theme.Color.amber
        case .failed: Theme.Color.del
        case .skipped, .cancelled: Theme.Color.faint
        }
    }

    private func symbol(for state: CheckInfo.State) -> NSImage? {
        let name: String
        switch state {
        case .passed: name = "checkmark"
        case .pending: name = "circle.dashed"
        case .failed: name = "xmark.circle"
        case .skipped, .cancelled: name = "slash.circle"
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: Theme.Review.checkIcon, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

/// Card A915. The mark of a check in the web's `ChecksPanel` (1083 to
/// 1086): a check of 14 with a line of 2 in green, a cross in red, the
/// web's `Working` (the list's arc, which turns) for a check that runs, a
/// circle with a minus in `faint` for a skipped or cancelled one. Its
/// accessibility label says the state.
@MainActor
private final class CheckMarkView: FlippedView {
    var state: CheckInfo.State = .passed {
        didSet { update() }
    }
    private var arc: CALayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CheckMarkView is made in code")
    }

    private func update() {
        setAccessibilityLabel(state.word)
        arc?.removeFromSuperlayer()
        arc = nil
        if state == .pending { addArc() }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if state == .pending { addArc() }
    }

    /// The web's `Working`, as the list of workspaces draws it: a ring at
    /// 28 percent with a quarter in `soft` that turns, still when the
    /// person asked for less motion.
    private func addArc() {
        arc?.removeFromSuperlayer()
        let side = Theme.List.arc
        let line = Theme.List.arcLine
        let box = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        let holder = CALayer()
        holder.frame = box
        let path = CGPath(ellipseIn: CGRect(x: line / 2, y: line / 2, width: side - line, height: side - line), transform: nil)
        let track = CAShapeLayer()
        track.frame = holder.bounds
        track.path = path
        track.fillColor = nil
        track.lineWidth = line
        track.strokeColor = Theme.Color.soft.withAlphaComponent(Theme.List.arcTrackAlpha).cgColor
        let head = CAShapeLayer()
        head.frame = holder.bounds
        head.path = path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = Theme.Color.soft.cgColor
        head.strokeStart = 0
        head.strokeEnd = 0.25
        head.lineCap = .round
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = Theme.List.arcTurn
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        holder.addSublayer(track)
        holder.addSublayer(head)
        layer?.addSublayer(holder)
        arc = holder
    }

    override func draw(_ dirtyRect: NSRect) {
        let look = Theme.Review.Web.self
        switch state {
        case .passed: ReviewGlyph.check.draw(in: bounds, size: look.checkIcon, stroke: look.checkStroke, color: look.green)
        case .failed: ReviewGlyph.cross.draw(in: bounds, size: look.checkIcon, stroke: look.checkStroke, color: look.red)
        case .skipped, .cancelled: ReviewGlyph.circleMinus.draw(in: bounds, size: look.checkIcon, stroke: look.iconStroke, color: look.faint)
        case .pending: break
        }
    }
}
