import AppKit
import PitwallKit

// Card A29. "Behind <base> by <n>" and the button "Rebase" in the header
// of a workspace. The texts are `Rebase` (PitwallKit). Every size, font
// and color is in `Theme.Review` and `Theme.Color`. CONTRACTS-6.md
// section 6.

/// What the header shows about the base. Its owner (card A35) makes it
/// from the `git:` stream.
public struct BehindModel: Equatable, Sendable {
    /// The base of the project, as the owner reads it: "origin/main".
    public var base = ""
    /// `GitState.behind`. 0: nothing shows (a project with no origin is
    /// always 0).
    public var behind: UInt32 = 0
    /// False: the button is off (the host is not connected, or the
    /// workspace is not ready).
    public var isEnabled = true

    public init() {}

    public init(base: String, behind: UInt32, isEnabled: Bool = true) {
        self.base = base
        self.behind = behind
        self.isEnabled = isEnabled
    }
}

public enum BehindAction: Equatable, Sendable {
    /// "Rebase": the prompt to send to the chat on the screen
    /// (`Rebase.prompt(base:)`). With no chat in the workspace, the owner
    /// of the view makes one first.
    case rebase(prompt: String)
}

public enum BehindID {
    public static let text = "behind.text"
    public static let rebase = "behind.rebase"
}

/// The part of the header about the base. With `behind` above 0, from the
/// left: the text (`BehindID.text`): `Rebase.behindText(base:behind:)` in
/// `Theme.Font.ui(Theme.Review.headerSize)`, `amber`; `chipGap`; and the
/// button "Rebase" (`BehindID.rebase`): a chip of the header
/// (`chipHeight` high, corners of `chipRadius`, `chipPaddingX` at each
/// side, `raised` behind and `hover` under the pointer), its title in
/// `Theme.Font.ui(chipSize, .medium)`, `text` (`mute` when it is off). A
/// click sends `.rebase` with the prompt of `model.base`, and changes
/// nothing. The button is enabled when `model.isEnabled`.
///
/// With `behind` 0 the view is empty and its width is 0. The view is as
/// high as a chip, and the text is centered in that height.
@MainActor
public final class BehindView: NSView {
    /// The title of the button, in every state.
    private static let buttonTitle = "Rebase"

    private var storedModel: BehindModel
    private let textField = shellLabel("", font: Theme.Font.ui(Theme.Review.headerSize), color: Theme.Color.amber)
    private let button = RebaseChip()

    /// What the view shows. A new value never sends an action. The view
    /// calls `invalidateIntrinsicContentSize()` when its width changes.
    public var model: BehindModel {
        get { storedModel }
        set {
            storedModel = newValue
            applyModel()
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (BehindAction) -> Void)?

    public init(model: BehindModel) {
        self.storedModel = model
        super.init(frame: .zero)
        textField.identifier = NSUserInterfaceItemIdentifier(BehindID.text)
        addSubview(textField)
        button.identifier = NSUserInterfaceItemIdentifier(BehindID.rebase)
        button.onClick = { [weak self] in
            guard let self else { return }
            self.onAction?(.rebase(prompt: Rebase.prompt(base: self.storedModel.base)))
        }
        addSubview(button)
        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("BehindView is made in code")
    }

    /// The width of the text, the gap and the button, and `chipHeight`.
    /// A width of 0 with `behind` 0.
    public override var intrinsicContentSize: NSSize {
        let height = Theme.Review.chipHeight
        guard storedModel.behind > 0 else { return NSSize(width: 0, height: height) }
        return NSSize(width: textWidth() + Theme.Review.chipGap + chipSize().width, height: height)
    }

    public override func layout() {
        super.layout()
        guard storedModel.behind > 0 else {
            textField.frame = .zero
            button.frame = .zero
            return
        }
        let text = fittedSize(textField)
        textField.frame = NSRect(x: 0, y: (bounds.height - text.height) / 2, width: text.width, height: text.height)
        let chip = chipSize()
        button.frame = NSRect(
            x: textField.frame.maxX + Theme.Review.chipGap, y: (bounds.height - chip.height) / 2, width: chip.width,
            height: chip.height)
    }

    /// Writes the model into the two parts and shows them only with `behind`
    /// above 0. Sends no action.
    private func applyModel() {
        let shows = storedModel.behind > 0
        textField.stringValue = Rebase.behindText(base: storedModel.base, behind: storedModel.behind)
        textField.isHidden = !shows
        button.isHidden = !shows
        button.isEnabled = storedModel.isEnabled
        let color = storedModel.isEnabled ? Theme.Color.text : Theme.Color.mute
        button.attributedTitle = NSAttributedString(string: Self.buttonTitle, attributes: [
            .font: Theme.Font.ui(Theme.Review.chipSize, .medium),
            .foregroundColor: color,
        ])
    }

    /// The width that the text needs, as `fittingSize` (`intrinsicContentSize`
    /// is some points too narrow and would cut it).
    private func textWidth() -> CGFloat {
        fittedSize(textField).width
    }

    /// The chip of the button: its title, `chipPaddingX` at each side.
    private func chipSize() -> NSSize {
        let title = shellTextSize(Self.buttonTitle, font: Theme.Font.ui(Theme.Review.chipSize, .medium))
        return NSSize(width: title.width + 2 * Theme.Review.chipPaddingX, height: Theme.Review.chipHeight)
    }
}

/// The "Rebase" chip. A click reports through `onClick` and changes nothing.
/// `raised` behind, and `hover` under the pointer.
@MainActor
private final class RebaseChip: NSButton {
    var onClick: (@MainActor () -> Void)?

    // The title is drawn as it was set, also when the chip is off: AppKit
    // would grey it and the `mute` of the contract could not be read.
    override class var cellClass: AnyClass? {
        get { ChipTitleCell.self }
        set {}
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .noImage
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Review.chipRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RebaseChip is made in code")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hover.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.raised.cgColor
    }

    @objc private func fire() {
        onClick?()
    }
}

/// Draws the attributed title as it is, centered, in every state, and
/// nothing else: the background of the chip is its layer, which the view
/// paints and turns to `hover`. AppKit would draw its own light bezel.
private final class ChipTitleCell: NSButtonCell {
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
