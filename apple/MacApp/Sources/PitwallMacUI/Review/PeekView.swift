import AppKit
import PitwallKit

// Card A25b. The peek: a file that opens as a window over the chat, to
// read it without leaving the chat. Every size, font and color is in
// `Theme.Review`, `Theme.Code` and `Theme.Color`. The code is a `CodeView`
// (card A26b) that cannot be edited. Design 15, lines 538 to 606.

/// What the peek shows. Its owner (card A35) makes it from `read_file`.
public struct PeekModel: Equatable, Sendable {
    /// The path of the file that shows, relative to the workspace.
    public var path = ""
    /// The files of the row of tabs, in the order in which they were
    /// opened. It holds `path`.
    public var openPaths: [String] = []
    /// The text of the file.
    public var text = ""
    /// A line to jump to (from 1), for a click on a line of a diff. `nil`:
    /// the view stays where it is.
    public var line: Int?
    /// The back button is on.
    public var canGoBack = false
    /// A small text in the foot: "Loading…", why the file is read-only, or
    /// why it could not be read. Empty: none.
    public var status = ""
    /// The status is in `del` (the file could not be read), not in `mute`.
    public var statusIsError = false
    /// The machine of the workspace, for the foot. Empty: that part is
    /// not shown.
    public var hostName = ""
    /// "#rrggbb", the color of the machine. Any other text: `Theme.Color.mute`.
    public var hostColorHex = ""

    public init() {}

    /// The language of the colors and of the foot: `CodeLanguage.of(path:)`.
    public var language: CodeLanguage? { CodeLanguage.of(path: path) }
}

/// What the owner did in the peek.
public enum PeekAction: Equatable, Sendable {
    /// The back button: the file that showed before.
    case back
    /// "Open full": the owner of the view shows the file in the editor.
    case openFull
    /// The close button, a click beside the peek, and Escape.
    case close
    /// "Try again" in the foot of a file that could not be read (card A35).
    case retry
    /// A click on a tab: its path.
    case selectTab(String)
    /// The "x" of a tab: its path.
    case closeTab(String)
}

/// The identifiers of the views of the peek.
public enum PeekID {
    /// The dark layer over the chat. It is a button.
    public static let scrim = "peek.scrim"
    /// The window of the peek.
    public static let panel = "peek.panel"
    public static let back = "peek.back"
    /// The label of the path.
    public static let path = "peek.path"
    public static let openFull = "peek.openFull"
    public static let close = "peek.close"
    /// A tab of an open file and its "x", by the path.
    public static func tab(_ path: String) -> String { "peek.tab.\(path)" }
    public static func tabClose(_ path: String) -> String { "peek.tabClose.\(path)" }
    /// The `CodeView`.
    public static let code = "peek.code"
    /// The labels of the foot.
    public static let language = "peek.language"
    public static let status = "peek.status"
    /// "Try again", shown beside a status that is an error.
    public static let retry = "peek.retry"
    public static let host = "peek.host"
}

/// The peek. The view covers the whole middle pane: its owner gives it the
/// frame of the pane.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. Every button is an `NSControl`: `performClick(nil)`
/// clicks it, and `isEnabled` says if it can be clicked. The view lays out
/// with no window on the screen. A label of one line is as wide as its
/// `fittingSize`, or it cuts its text with "…".
///
/// **The scrim** (`PeekID.scrim`) fills the view with `peekScrim`. It is a
/// button with no title and no border: a click on it sends `.close`.
///
/// **The panel** (`PeekID.panel`) is in the middle of the view:
/// `peekWidthShare` of its width and `peekHeightShare` of its height
/// (rounded to whole points), `surface` behind, corners of `peekRadius`, a
/// border of 1 in `lineStrong`, and what is inside is cut at the corners.
/// A click on the panel is no click on the scrim. From the top:
///
/// 1. **The head**, `peekHeadHeight` high, with a line of 1 in `line`
///    under it. From the left, `peekHeadPaddingLeft` from the edge and
///    `peekHeadGap` apart, each centered in the height:
///    - the back button (`PeekID.back`): the SF Symbol `arrow.left` of
///      `peekIcon` in `soft`, with `peekIconPadding` around it. It sends
///      `.back`. With `canGoBack` false it is not enabled and drawn at
///      `peekOffOpacity`;
///    - the icon of the file, `peekIcon` wide, in `soft`: the SF Symbol
///      `doc.text` when the path ends in ".md", `curlybraces` when it ends
///      in ".json", else `doc`;
///    - the path (`PeekID.path`), one label in
///      `Theme.Font.mono(peekPathSize)`: the folder with its "/" in
///      `mute`, then the name (after the last "/") in `text`. A path that
///      is too long is cut at its start (`.byTruncatingHead`): the name
///      always shows.
///
///    From the right, `peekHeadPaddingRight` from the edge:
///    - the close button (`PeekID.close`): `peekButtonHeight` high, with
///      `peekButtonPaddingX` at each side, a key cap "esc" (the look of
///      `Theme.Chat.keyCap…`), `peekButtonGap`, and the SF Symbol `xmark`
///      of `peekIcon` in `soft`. It sends `.close`;
///    - `peekButtonsGap`;
///    - "Open full" (`PeekID.openFull`): `peekButtonHeight` high, with
///      `peekButtonPaddingX` at each side, the SF Symbol
///      `arrow.up.left.and.arrow.down.right` of `peekButtonIcon`,
///      `peekButtonGap`, and the title "Open full" in
///      `Theme.Font.ui(peekButtonSize)`, both in `soft`. It sends `.openFull`.
///
///    The three buttons have corners of 6 and `hoverWash` behind them
///    while the pointer is over them. The path ends `peekHeadGap` before
///    "Open full".
/// 2. **The tabs**, `peekTabsHeight` high, with a line of 1 in `line`
///    under them: one tab for each path of `openPaths`, from
///    `peekTabsPaddingX`, `peekTabGap` apart, centered in the height. A
///    tab (`PeekID.tab(path)`) is `peekTabHeight` high with corners of
///    `peekTabRadius`: `peekTabPaddingLeft`, the name of the file (after
///    the last "/") in `Theme.Font.mono(peekTabSize)`, `peekTabInnerGap`,
///    a button (`PeekID.tabClose(path)`) with the SF Symbol `xmark` of
///    `peekTabClose`, and `peekTabPaddingRight`. The tab of `model.path`
///    has `hover` behind it and is in `text`; the others have nothing
///    behind them and are in `mute`. The tab is a button (an
///    `NSControl`), and its "x" is a button of its own that lies over it:
///    a click on the tab sends `.selectTab(path)`, a click on the "x"
///    sends `.closeTab(path)` and nothing else. Tabs that do
///    not fit scroll sideways, with no scroller shown.
/// 3. **The code**: a `CodeView` with the identifier `PeekID.code`, from
///    the tabs down to the foot, over the whole width, with `isEditable`
///    false, the text `model.text` and the language `model.language`.
/// 4. **The foot**, `peekFootHeight` high, with a line of 1 in `line`
///    above it, its text in `Theme.Font.ui(peekFootSize)`. From the left,
///    `peekFootPaddingX` from the edge and `peekFootGap` apart: the name
///    of the language (`PeekID.language`: `language.name`, or "Plain text"
///    with no language) in `mute`; and, when `status` is not empty, the
///    status (`PeekID.status`) in `mute`, or in `del` with
///    `statusIsError`, cut with "…". At the right, `peekFootPaddingX` from
///    the edge, when `hostName` is not empty: a round dot of `peekFootDot`
///    in the color of the machine, `peekFootDotGap`, and the name of the
///    machine (`PeekID.host`) in `mute`.
@MainActor
public final class PeekView: NSView {
    private var storedModel = PeekModel()

    private let scrim = ShellButton(frame: .zero)
    private let panel = PeekPanel()
    private let backButton = PeekButton(radius: Theme.Review.chipRadius, hover: true)
    private let backIcon = PeekView.makeIcon("arrow.left", size: Theme.Review.peekIcon, color: Theme.Color.soft)
    private let fileIcon = NSImageView()
    private let pathField = shellLabel("", font: Theme.Font.mono(Theme.Review.peekPathSize), color: Theme.Color.text)
    private let closeButton = PeekButton(radius: Theme.Review.chipRadius, hover: true)
    private let closeKeyCap = PeekView.makeKeyCap("esc")
    private let closeIcon = PeekView.makeIcon("xmark", size: Theme.Review.peekIcon, color: Theme.Color.soft)
    private let openFullButton = PeekButton(radius: Theme.Review.chipRadius, hover: true)
    private let openFullIcon = PeekView.makeIcon(
        "arrow.up.left.and.arrow.down.right", size: Theme.Review.peekButtonIcon, color: Theme.Color.soft)
    private let openFullLabel = shellLabel("Open full", font: Theme.Font.ui(Theme.Review.peekButtonSize), color: Theme.Color.soft)
    private let headLine = PeekView.makeLine()
    private let tabsScroll = NSScrollView()
    private let tabsDocument = FlippedView()
    private let tabsLine = PeekView.makeLine()
    private let codeView = CodeView()
    private let footLine = PeekView.makeLine()
    private let languageField = shellLabel("", font: Theme.Font.ui(Theme.Review.peekFootSize), color: Theme.Color.mute)
    private let statusField = shellLabel("", font: Theme.Font.ui(Theme.Review.peekFootSize), color: Theme.Color.mute)
    private let retryButton = PeekButton(radius: Theme.Review.chipRadius, hover: true)
    private let hostDot = NSView()
    private let hostField = shellLabel("", font: Theme.Font.ui(Theme.Review.peekFootSize), color: Theme.Color.mute)

    private var tabs: [(button: PeekButton, name: NSTextField, close: PeekButton, cross: NSImageView)] = []

    /// What the view shows. A new value never sends an action.
    ///
    /// The code view gets a new text only when `path` or `text` changed.
    /// The view jumps to `line` (`CodeView.show(line:flash:)` with a
    /// flash) when the new value has a line and its `path`, `text` or
    /// `line` differs from the value before: the same model given twice
    /// does not take the owner back to the line.
    public var model: PeekModel {
        get { storedModel }
        set {
            let old = storedModel
            storedModel = newValue
            updateCode(from: old)
            applyModel()
        }
    }

    public var onAction: (@MainActor (PeekAction) -> Void)?

    /// A `line` of the first model is shown from the start.
    public init(model: PeekModel) {
        storedModel = model
        super.init(frame: .zero)
        build()
        codeView.text = model.text
        codeView.language = model.language
        if let line = model.line { codeView.show(line: line, flash: true) }
        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PeekView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// A key while the peek is open. The owner of the view passes the key
    /// events of the window to it first. Escape (the key code 53): when a
    /// bar of the code view is open (find, go to line), the code view
    /// takes it (`CodeView.handleKey`) and the bar closes; else `.close`
    /// is sent. True in both cases. Every other key goes to
    /// `CodeView.handleKey`, and its answer is the answer (so cmd-F and
    /// cmd-L work in the peek).
    public func handleKey(_ event: NSEvent) -> Bool {
        if codeView.handleKey(event) { return true }
        if event.keyCode == 53 {
            onAction?(.close)
            return true
        }
        return false
    }

    // MARK: - Build

    private func build() {
        scrim.identifier = NSUserInterfaceItemIdentifier(PeekID.scrim)
        scrim.layer?.backgroundColor = Theme.Review.peekScrim.cgColor
        scrim.onClick = { [weak self] in self?.onAction?(.close) }
        addSubview(scrim)

        panel.identifier = NSUserInterfaceItemIdentifier(PeekID.panel)
        panel.wantsLayer = true
        panel.layer?.backgroundColor = Theme.Color.surface.cgColor
        panel.layer?.cornerRadius = Theme.Review.peekRadius
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = Theme.Color.lineStrong.cgColor
        panel.layer?.masksToBounds = true
        addSubview(panel)

        backButton.identifier = NSUserInterfaceItemIdentifier(PeekID.back)
        backButton.onClick = { [weak self] in self?.onAction?(.back) }
        backButton.addSubview(backIcon)
        panel.addSubview(backButton)

        panel.addSubview(fileIcon)

        pathField.lineBreakMode = .byTruncatingHead
        pathField.identifier = NSUserInterfaceItemIdentifier(PeekID.path)
        panel.addSubview(pathField)

        openFullButton.identifier = NSUserInterfaceItemIdentifier(PeekID.openFull)
        openFullButton.onClick = { [weak self] in self?.onAction?(.openFull) }
        openFullButton.addSubview(openFullIcon)
        openFullButton.addSubview(openFullLabel)
        panel.addSubview(openFullButton)

        closeButton.identifier = NSUserInterfaceItemIdentifier(PeekID.close)
        closeButton.onClick = { [weak self] in self?.onAction?(.close) }
        closeButton.addSubview(closeKeyCap)
        closeButton.addSubview(closeIcon)
        panel.addSubview(closeButton)

        panel.addSubview(headLine)

        tabsScroll.drawsBackground = false
        tabsScroll.borderType = .noBorder
        tabsScroll.hasVerticalScroller = false
        tabsScroll.hasHorizontalScroller = true
        tabsScroll.scrollerStyle = .overlay
        tabsScroll.autohidesScrollers = true
        tabsScroll.documentView = tabsDocument
        panel.addSubview(tabsScroll)

        panel.addSubview(tabsLine)

        codeView.identifier = NSUserInterfaceItemIdentifier(PeekID.code)
        codeView.isEditable = false
        panel.addSubview(codeView)

        panel.addSubview(footLine)

        languageField.identifier = NSUserInterfaceItemIdentifier(PeekID.language)
        panel.addSubview(languageField)

        statusField.identifier = NSUserInterfaceItemIdentifier(PeekID.status)
        statusField.lineBreakMode = .byTruncatingTail
        panel.addSubview(statusField)
        retryButton.identifier = NSUserInterfaceItemIdentifier(PeekID.retry)
        retryButton.attributedTitle = NSAttributedString(
            string: "Try again", attributes: [.font: Theme.Font.ui(Theme.Review.peekFootSize, .medium), .foregroundColor: Theme.Color.text])
        retryButton.onClick = { [weak self] in self?.onAction?(.retry) }
        retryButton.isHidden = true
        panel.addSubview(retryButton)

        hostDot.wantsLayer = true
        hostDot.layer?.cornerRadius = Theme.Review.peekFootDot / 2
        panel.addSubview(hostDot)

        hostField.identifier = NSUserInterfaceItemIdentifier(PeekID.host)
        panel.addSubview(hostField)
    }

    // MARK: - The model

    /// Writes the code view, and jumps to the line of a new value. Sends no
    /// action. The `path` and `text` of the value before decide whether the
    /// text is written again and whether the line is taken.
    private func updateCode(from old: PeekModel) {
        if old.path != storedModel.path || old.text != storedModel.text {
            codeView.text = storedModel.text
        }
        codeView.language = storedModel.language
        if let line = storedModel.line,
            old.path != storedModel.path || old.text != storedModel.text || old.line != storedModel.line
        {
            codeView.show(line: line, flash: true)
        }
    }

    /// Writes every part of the model into the views. Sends no action.
    private func applyModel() {
        applyPath()
        fileIcon.image = PeekView.symbol(fileSymbol(storedModel.path), size: Theme.Review.peekIcon)
        fileIcon.contentTintColor = Theme.Color.soft

        backButton.isEnabled = storedModel.canGoBack
        backButton.alphaValue = storedModel.canGoBack ? 1 : Theme.Review.peekOffOpacity

        languageField.stringValue = storedModel.language?.name ?? "Plain text"

        statusField.stringValue = storedModel.status
        statusField.isHidden = storedModel.status.isEmpty
        statusField.textColor = storedModel.statusIsError ? Theme.Color.del : Theme.Color.mute
        retryButton.isHidden = !storedModel.statusIsError || storedModel.status.isEmpty

        hostField.stringValue = storedModel.hostName
        hostField.isHidden = storedModel.hostName.isEmpty
        hostDot.isHidden = storedModel.hostName.isEmpty
        hostDot.layer?.backgroundColor = (NSColor(hexString: storedModel.hostColorHex) ?? Theme.Color.mute).cgColor

        rebuildTabs()
        needsLayout = true
    }

    /// The path label: the folder with its "/" in `mute`, the name in
    /// `text`. A path with no "/" shows only its name, in `text`.
    private func applyPath() {
        let font = Theme.Font.mono(Theme.Review.peekPathSize)
        let ns = storedModel.path as NSString
        let slash = ns.range(of: "/", options: .backwards)
        if slash.location == NSNotFound {
            pathField.attributedStringValue = NSAttributedString(
                string: storedModel.path, attributes: [.font: font, .foregroundColor: Theme.Color.text])
            return
        }
        let split = slash.location + slash.length
        let text = NSMutableAttributedString(
            string: ns.substring(to: split), attributes: [.font: font, .foregroundColor: Theme.Color.mute])
        text.append(
            NSAttributedString(string: ns.substring(from: split), attributes: [.font: font, .foregroundColor: Theme.Color.text]))
        pathField.attributedStringValue = text
    }

    /// Makes one tab for each open path again. A click on a tab sends
    /// `.selectTab`, a click on its "x" sends `.closeTab`.
    private func rebuildTabs() {
        for subview in tabsDocument.subviews { subview.removeFromSuperview() }
        tabs = storedModel.openPaths.map { path in
            let selected = path == storedModel.path
            let tab = PeekButton(radius: Theme.Review.peekTabRadius, hover: false)
            tab.identifier = NSUserInterfaceItemIdentifier(PeekID.tab(path))
            tab.onClick = { [weak self] in self?.onAction?(.selectTab(path)) }
            tab.layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil
            let name = shellLabel(
                baseName(path), font: Theme.Font.mono(Theme.Review.peekTabSize), color: selected ? Theme.Color.text : Theme.Color.mute)
            tab.addSubview(name)

            let close = PeekButton(radius: Theme.Review.peekTabRadius, hover: false)
            close.identifier = NSUserInterfaceItemIdentifier(PeekID.tabClose(path))
            close.onClick = { [weak self] in self?.onAction?(.closeTab(path)) }
            let cross = PeekView.makeIcon("xmark", size: Theme.Review.peekTabClose, color: Theme.Color.mute)
            close.addSubview(cross)
            tab.addSubview(close)

            tabsDocument.addSubview(tab)
            return (tab, name, close, cross)
        }
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        scrim.frame = bounds

        let panelWidth = (width * Theme.Review.peekWidthShare).rounded()
        let panelHeight = (height * Theme.Review.peekHeightShare).rounded()
        panel.frame = NSRect(
            x: ((width - panelWidth) / 2).rounded(), y: ((height - panelHeight) / 2).rounded(), width: panelWidth, height: panelHeight)

        layoutHead(panelWidth)
        layoutTabs(panelWidth)
        layoutCode(panelWidth, panelHeight)
        layoutFoot(panelWidth, panelHeight)
        codeView.layoutSubtreeIfNeeded()
    }

    private func layoutHead(_ panelWidth: CGFloat) {
        let head = Theme.Review.peekHeadHeight
        let icon = Theme.Review.peekIcon
        let backSide = icon + 2 * Theme.Review.peekIconPadding
        backButton.frame = NSRect(
            x: Theme.Review.peekHeadPaddingLeft, y: (head - backSide) / 2, width: backSide, height: backSide)
        backIcon.frame = NSRect(x: Theme.Review.peekIconPadding, y: Theme.Review.peekIconPadding, width: icon, height: icon)

        var x = Theme.Review.peekHeadPaddingLeft + backSide + Theme.Review.peekHeadGap
        fileIcon.frame = NSRect(x: x, y: (head - icon) / 2, width: icon, height: icon)
        x += icon + Theme.Review.peekHeadGap
        let pathX = x

        let buttonHeight = Theme.Review.peekButtonHeight
        let keyCapWidth = closeKeyCap.frame.width
        let closeWidth = 2 * Theme.Review.peekButtonPaddingX + keyCapWidth + Theme.Review.peekButtonGap + icon
        let openFullLabelWidth = fittedSize(openFullLabel).width
        let openFullWidth =
            2 * Theme.Review.peekButtonPaddingX + Theme.Review.peekButtonIcon + Theme.Review.peekButtonGap + openFullLabelWidth
        let closeX = panelWidth - Theme.Review.peekHeadPaddingRight - closeWidth
        let openFullX = closeX - Theme.Review.peekButtonsGap - openFullWidth

        closeButton.frame = NSRect(x: closeX, y: (head - buttonHeight) / 2, width: closeWidth, height: buttonHeight)
        closeKeyCap.frame = NSRect(
            x: Theme.Review.peekButtonPaddingX, y: (buttonHeight - closeKeyCap.frame.height) / 2, width: keyCapWidth,
            height: closeKeyCap.frame.height)
        closeIcon.frame = NSRect(
            x: Theme.Review.peekButtonPaddingX + keyCapWidth + Theme.Review.peekButtonGap, y: (buttonHeight - icon) / 2, width: icon,
            height: icon)

        openFullButton.frame = NSRect(x: openFullX, y: (head - buttonHeight) / 2, width: openFullWidth, height: buttonHeight)
        openFullIcon.frame = NSRect(
            x: Theme.Review.peekButtonPaddingX, y: (buttonHeight - Theme.Review.peekButtonIcon) / 2,
            width: Theme.Review.peekButtonIcon, height: Theme.Review.peekButtonIcon)
        let openFullLabelHeight = fittedSize(openFullLabel).height
        openFullLabel.frame = NSRect(
            x: Theme.Review.peekButtonPaddingX + Theme.Review.peekButtonIcon + Theme.Review.peekButtonGap,
            y: (buttonHeight - openFullLabelHeight) / 2, width: openFullLabelWidth, height: openFullLabelHeight)

        let pathHeight = fittedSize(pathField).height
        let pathAvailable = max(0, openFullX - Theme.Review.peekHeadGap - pathX)
        let pathWidth = min(fittedSize(pathField).width, pathAvailable)
        pathField.frame = NSRect(x: pathX, y: (head - pathHeight) / 2, width: pathWidth, height: pathHeight)

        headLine.frame = NSRect(x: 0, y: head, width: panelWidth, height: 1)
    }

    private func layoutTabs(_ panelWidth: CGFloat) {
        let head = Theme.Review.peekHeadHeight
        let tabsHeight = Theme.Review.peekTabsHeight
        tabsScroll.frame = NSRect(
            x: Theme.Review.peekTabsPaddingX, y: head, width: max(0, panelWidth - 2 * Theme.Review.peekTabsPaddingX), height: tabsHeight)
        let tabHeight = Theme.Review.peekTabHeight
        let closeSize = Theme.Review.peekTabClose
        var x: CGFloat = 0
        for part in tabs {
            let nameSize = fittedSize(part.name)
            let tabWidth =
                Theme.Review.peekTabPaddingLeft + nameSize.width + Theme.Review.peekTabInnerGap + closeSize
                + Theme.Review.peekTabPaddingRight
            part.button.frame = NSRect(x: x, y: (tabsHeight - tabHeight) / 2, width: tabWidth, height: tabHeight)
            part.name.frame = NSRect(
                x: Theme.Review.peekTabPaddingLeft, y: (tabHeight - nameSize.height) / 2, width: nameSize.width, height: nameSize.height)
            part.close.frame = NSRect(
                x: Theme.Review.peekTabPaddingLeft + nameSize.width + Theme.Review.peekTabInnerGap, y: (tabHeight - closeSize) / 2,
                width: closeSize, height: closeSize)
            part.cross.frame = NSRect(x: 0, y: 0, width: closeSize, height: closeSize)
            x += tabWidth + Theme.Review.peekTabGap
        }
        let documentWidth = tabs.isEmpty ? 0 : x - Theme.Review.peekTabGap
        tabsDocument.frame = NSRect(x: 0, y: 0, width: documentWidth, height: tabsHeight)
        tabsLine.frame = NSRect(x: 0, y: head + tabsHeight, width: panelWidth, height: 1)
    }

    private func layoutCode(_ panelWidth: CGFloat, _ panelHeight: CGFloat) {
        let top = Theme.Review.peekHeadHeight + Theme.Review.peekTabsHeight + 1
        let height = max(0, panelHeight - top - Theme.Review.peekFootHeight)
        codeView.frame = NSRect(x: 0, y: top, width: panelWidth, height: height)
        codeView.needsLayout = true
    }

    private func layoutFoot(_ panelWidth: CGFloat, _ panelHeight: CGFloat) {
        let foot = Theme.Review.peekFootHeight
        let top = panelHeight - foot
        footLine.frame = NSRect(x: 0, y: top, width: panelWidth, height: 1)

        let languageSize = fittedSize(languageField)
        languageField.frame = NSRect(
            x: Theme.Review.peekFootPaddingX, y: top + (foot - languageSize.height) / 2, width: languageSize.width,
            height: languageSize.height)

        let hostSize = fittedSize(hostField)
        let hostX = panelWidth - Theme.Review.peekFootPaddingX - hostSize.width
        let dot = Theme.Review.peekFootDot
        let dotX = hostX - Theme.Review.peekFootDotGap - dot
        hostField.frame = NSRect(x: hostX, y: top + (foot - hostSize.height) / 2, width: hostSize.width, height: hostSize.height)
        hostDot.frame = NSRect(x: dotX, y: top + (foot - dot) / 2, width: dot, height: dot)

        guard !statusField.isHidden else {
            statusField.frame = .zero
            retryButton.frame = .zero
            return
        }
        let statusSize = fittedSize(statusField)
        let statusX = languageField.frame.maxX + Theme.Review.peekFootGap
        let statusRight = storedModel.hostName.isEmpty ? panelWidth - Theme.Review.peekFootPaddingX : dotX
        // "Try again" keeps its room: the text of the error is cut first.
        let retryWidth = retryButton.isHidden ? 0 : ceil(retryButton.attributedTitle.size().width) + 2 * Theme.Review.chipPaddingX
        let retrySpace = retryButton.isHidden ? 0 : retryWidth + Theme.Review.chipGap
        let statusWidth = min(statusSize.width, max(0, statusRight - Theme.Review.peekFootGap - statusX - retrySpace))
        statusField.frame = NSRect(x: statusX, y: top + (foot - statusSize.height) / 2, width: statusWidth, height: statusSize.height)
        let retryHeight = min(foot - 4, Theme.Review.chipHeight)
        retryButton.frame = NSRect(
            x: statusField.frame.maxX + Theme.Review.chipGap, y: top + (foot - retryHeight) / 2, width: retryWidth, height: retryHeight)
    }

    // MARK: - Small parts

    private func baseName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private func fileSymbol(_ path: String) -> String {
        if path.hasSuffix(".md") { return "doc.text" }
        if path.hasSuffix(".json") { return "curlybraces" }
        return "doc"
    }

    private static func symbol(_ name: String, size: CGFloat) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    private static func makeIcon(_ name: String, size: CGFloat, color: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = symbol(name, size: size)
        view.contentTintColor = color
        view.imageScaling = .scaleProportionallyDown
        return view
    }

    private static func makeKeyCap(_ text: String) -> NSView {
        let label = shellLabel(text, font: Theme.Font.ui(Theme.Chat.keyCapSize, .medium), color: Theme.Color.soft)
        let size = fittedSize(label)
        let width = size.width + 2 * Theme.Chat.keyCapPaddingX
        let height = size.height + 2 * Theme.Chat.keyCapPaddingY
        let cap = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        cap.wantsLayer = true
        cap.layer?.backgroundColor = Theme.Chat.keyCapBackground.cgColor
        cap.layer?.cornerRadius = Theme.Chat.keyCapRadius
        cap.layer?.borderWidth = 1
        cap.layer?.borderColor = Theme.Color.line.cgColor
        label.frame = NSRect(x: Theme.Chat.keyCapPaddingX, y: Theme.Chat.keyCapPaddingY, width: size.width, height: size.height)
        cap.addSubview(label)
        return cap
    }

    private static func makeLine() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.Color.line.cgColor
        return view
    }
}

// MARK: - The window of the peek

/// The panel of the peek. It takes its own clicks: a click on the head is
/// no click on the scrim behind it.
@MainActor
private final class PeekPanel: NSView {
    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {}
}

// MARK: - The buttons

/// A button of the peek: no border, no title of its own, corners of
/// `radius`. A click reports through `onClick` and changes nothing. With
/// `hover`, `hoverWash` is behind it while the pointer is over it.
@MainActor
private final class PeekButton: NSButton {
    var onClick: (@MainActor () -> Void)?
    private let showsHover: Bool

    init(radius: CGFloat, hover: Bool) {
        showsHover = hover
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = radius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PeekButton is made in code")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard showsHover else { return }
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard showsHover else { return }
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        guard showsHover else { return }
        layer?.backgroundColor = nil
    }

    @objc private func fire() {
        onClick?()
    }
}
