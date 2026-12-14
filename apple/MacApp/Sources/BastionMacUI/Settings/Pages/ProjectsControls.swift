import AppKit
import BastionKit
import SwiftUI

// Card A927. The controls of the Projects page that `SettingsControls` lacks:
// the web's `TextField`, which saves when its edit ends; the web's `Select`
// with a note at the right of a choice ("This workspace"); and the web's
// `Switch` as an AppKit control. Each is AppKit inside, with the row's
// identifier, so that a test finds it and presses it as a person does (card
// A927b), with no window on the screen.

/// A text that saves when its edit ends, on Return or when it loses the keyboard, the page or its window (the
/// web's `TextField`); nothing goes out while the owner types. Escape puts the row's value back. A list
/// (`multiline`) holds one item for each line: Return adds a line there, and leaving the field saves it.
///
/// Card A927b. The text belongs to `project`, the project whose value it shows: the commit goes with it, and
/// another project shown drops what was typed. `onCommit` gets the text, untrimmed, when it differs from the
/// value, with its project and whether the field is leaving the page, and says whether the field keeps it (it
/// went out, or it was refused) or shows the value again.
struct ProjectsTextField: View {
    let id: String
    let project: ProjectSettingsRef?
    let value: String
    let label: String
    let mono: Bool
    let multiline: Bool
    let placeholder: String?
    let enabled: Bool
    /// The refused value or the host's error of the row: the ring takes the problem's red, and the same text
    /// may be sent again (a host's error is worth a retry).
    let note: String?
    let tokens: StyleTokens
    /// True while the field shows a text that is not the host's value: typed, refused, or on its way.
    let onDirty: (Bool) -> Void
    let onCommit: (_ text: String, _ project: ProjectSettingsRef?, _ leaving: Bool) -> Bool

    @State private var editing = false
    /// The text being typed, for the height of a list; nil when it is the value.
    @State private var draft: String?

    var body: some View {
        let font = mono ? tokens.monoFont(ProjectsMetrics.fieldMonoFont) : tokens.font(ProjectsMetrics.fieldFont)
        let lines = multiline ? Self.height(of: draft ?? value, font: font) : Self.height(of: "", font: font)
        // A single line sits in the middle of the web's 32 points; a list grows down from there.
        let inset = (ProjectsMetrics.fieldHeight - Self.height(of: "", font: font)) / 2
        ProjectsFieldView(
            id: id, project: project, value: value, label: label, font: font, multiline: multiline, color: tokens.text.color(),
            placeholder: placeholder, placeholderColor: tokens.soft.color(), enabled: enabled, note: note, editing: $editing,
            draft: $draft, onDirty: onDirty, onCommit: onCommit
        )
        .frame(height: lines)
        .padding(.horizontal, ProjectsMetrics.fieldPadding)
        .padding(.vertical, inset)
        .overlay(alignment: .topLeading) {
            // Off, AppKit would grey the text again under the row's own dimming: SwiftUI draws it, as the web's
            // field that is off is the field at a lower opacity.
            if !enabled {
                Text(value.isEmpty ? placeholder ?? "" : value)
                    .font(mono ? tokens.mono(ProjectsMetrics.fieldMonoFont) : tokens.ui(ProjectsMetrics.fieldFont))
                    .foregroundStyle(Color(value.isEmpty ? tokens.soft : tokens.text))
                    .lineLimit(multiline ? nil : 1)
                    .truncationMode(.tail)
                    .frame(width: ProjectsMetrics.fieldWidth - 2 * ProjectsMetrics.fieldPadding, alignment: .leading)
                    .padding(.horizontal, ProjectsMetrics.fieldPadding)
                    .padding(.top, inset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: ProjectsMetrics.fieldWidth)
        .background(RoundedRectangle(cornerRadius: ProjectsMetrics.fieldRadius).fill(tokens.tintShade))
        .innerRing(ring, radius: ProjectsMetrics.fieldRadius)
    }

    private var ring: Color {
        if editing { return Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) }
        if note != nil { return Color(ProjectsMetrics.problem, alpha: ProjectsMetrics.refusedRingAlpha) }
        return tokens.lineShade
    }

    /// The height of `text` in `font`, in the field's width, as AppKit lays it out: one line at least.
    static func height(of text: String, font: NSFont) -> CGFloat {
        let cell = NSTextFieldCell(textCell: text.isEmpty ? " " : text)
        cell.font = font
        cell.wraps = true
        cell.lineBreakMode = .byCharWrapping
        let width = ProjectsMetrics.fieldWidth - 2 * ProjectsMetrics.fieldPadding
        return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height)
    }
}

/// The `NSTextField` of `ProjectsTextField`: no bezel, no ground, the page's font and colors.
private struct ProjectsFieldView: NSViewRepresentable {
    let id: String
    let project: ProjectSettingsRef?
    let value: String
    let label: String
    let font: NSFont
    let multiline: Bool
    let color: NSColor
    let placeholder: String?
    let placeholderColor: NSColor
    let enabled: Bool
    let note: String?
    @Binding var editing: Bool
    @Binding var draft: String?
    let onDirty: (Bool) -> Void
    let onCommit: (_ text: String, _ project: ProjectSettingsRef?, _ leaving: Bool) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = ProjectsNSTextField(string: value)
        let coordinator = context.coordinator
        field.identifier = NSUserInterfaceItemIdentifier(id)
        // An unspecified field can offer verification codes while editing
        // a branch, path or command. Give each literal value its own type.
        if id != ProjectsRow.name.id { field.contentType = NSTextContentType(rawValue: id) }
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        if multiline {
            field.usesSingleLineMode = false
            field.cell?.wraps = true
            field.cell?.isScrollable = false
            field.lineBreakMode = .byCharWrapping
        } else {
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.cell?.isScrollable = true
        }
        // Leaving the field ends its edit as Return does.
        field.cell?.sendsActionOnEndEditing = true
        field.target = coordinator
        field.action = #selector(Coordinator.commit(_:))
        field.delegate = coordinator
        // The ring shows while the field has the keyboard, as the web's `focus:` ring, typed into or not.
        field.onFocus = { [weak coordinator] in coordinator?.parent.editing = $0 }
        // The field holds its coordinator for this: SwiftUI lets go of the coordinator before the field leaves.
        field.onLeave = { [weak field] in
            guard let field else { return }
            coordinator.leave(field)
        }
        field.setAccessibilityLabel(label)
        coordinator.applied = value
        coordinator.project = project
        coordinator.note = note
        style(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if project != coordinator.project {
            // Card A927b. Another project: what was typed was for the one before, and goes.
            if field.currentEditor() != nil { field.abortEditing() }
            coordinator.project = project
            coordinator.applied = value
            coordinator.sent = nil
            coordinator.kept = false
            field.stringValue = value
            coordinator.reset()
        } else if value != coordinator.applied {
            // A new value of the host shows, but never over what the owner is typing. A redraw with the same value
            // leaves the owner's text (a value on its way to the host, or one that was refused).
            coordinator.applied = value
            coordinator.sent = nil
            coordinator.kept = false
            if field.currentEditor() == nil { field.stringValue = value }
            coordinator.report(field, later: true)
        }
        if note != coordinator.note {
            coordinator.note = note
            // An error of the host (or a refusal): the same text may go again.
            if note != nil { coordinator.retry = true }
        }
        style(field)
    }

    private func style(_ field: NSTextField) {
        // Off, the field draws nothing of its own: `ProjectsTextField` draws its text.
        let color = enabled ? color : .clear
        if field.font != font { field.font = font }
        if field.textColor != color { field.textColor = color }
        field.isEnabled = enabled
        let shown = placeholder.map {
            NSAttributedString(string: $0, attributes: [.font: font, .foregroundColor: enabled ? placeholderColor : NSColor.clear])
        }
        if field.placeholderAttributedString != shown { field.placeholderAttributedString = shown }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ProjectsFieldView
        /// The value last put in the field.
        var applied = ""
        /// The project whose value the field shows: its text goes to it alone.
        var project: ProjectSettingsRef?
        /// The text last given to `onCommit`, until the value changes: Return, then leaving the field, sends it once.
        var sent: String?
        /// True while the field keeps a text that is not the value: on its way to the host, or refused.
        var kept = false
        /// True once the row's note says the last text did not go through: the same text may go again.
        var retry = false
        /// The row's note last seen.
        var note: String?
        /// What the owner typed and did not save yet: what goes when the field leaves its window, which AppKit
        /// ends without telling the field.
        var typing: String?

        init(_ parent: ProjectsFieldView) {
            self.parent = parent
        }

        /// The action of the field: Return, or the end of its edit.
        @objc func commit(_ sender: NSTextField) {
            commit(sender.stringValue, in: sender)
        }

        /// Gives `text` to the row for the field's project. The value itself goes out only to put back a row
        /// whose last text was refused or is on its way.
        func commit(_ text: String, in field: NSTextField?) {
            typing = nil
            defer { report(field) }
            guard text != parent.value || kept else {
                if let field, field.stringValue != parent.value { field.stringValue = parent.value }
                return
            }
            guard text != sent || retry else { return }
            sent = text
            retry = false
            kept = parent.onCommit(text, project, false)
            if !kept {
                sent = nil
                if let field, field.currentEditor() == nil { field.stringValue = parent.value }
            }
        }

        /// The field leaves its window, or its window closes, while the owner types: the text goes, for the
        /// project it was typed for (card A927c: read now, not once the page has drawn another), once the page is
        /// done drawing. The field shows the value after, with nothing kept: that visit is over.
        func leave(_ field: NSTextField) {
            guard let text = typing else { return }
            let project = self.project
            typing = nil
            if field.currentEditor() != nil { field.abortEditing() }
            sent = nil
            kept = false
            retry = false
            Task { @MainActor in
                self.parent.editing = false
                if text != self.parent.value { _ = self.parent.onCommit(text, project, true) }
                self.report(nil)
            }
        }

        /// Back to the value, with no text being typed. Told after the page has drawn.
        func reset() {
            typing = nil
            Task { @MainActor in
                self.parent.editing = false
                self.parent.draft = nil
                self.parent.onDirty(false)
            }
        }

        /// Tells the row whether the field shows a text that is not the host's value (`onDirty`), and that text
        /// for the height of a list. `later`: while the page draws, told once it is done.
        func report(_ field: NSTextField?, later: Bool = false) {
            let text = field?.stringValue ?? parent.value
            let on = text != parent.value
            let tell = { @MainActor [weak self] in
                guard let self else { return }
                self.parent.draft = on ? text : nil
                self.parent.onDirty(on)
            }
            if later {
                Task { @MainActor in tell() }
            } else {
                tell()
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            typing = field.stringValue
            report(field)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if parent.multiline {
                    // A list: Return starts the next item, as in the sheet's lists.
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                // Return saves and lets go of the keyboard, as the web's field blurs.
                commit(field)
                field.window?.makeFirstResponder(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape sends nothing. A text on its way stays, since it goes anyway; a refused one gives way to
                // the value, and its row's note goes; else the value as it is.
                typing = nil
                field.abortEditing()
                parent.editing = false
                if kept, note == nil, let sent {
                    field.stringValue = sent
                } else if kept {
                    field.stringValue = parent.value
                    commit(parent.value, in: field)
                } else {
                    field.stringValue = parent.value
                }
                report(field)
                return true
            default:
                return false
            }
        }
    }
}

/// The field of `ProjectsFieldView`: its text drawn as SwiftUI draws the page's, with no font smoothing, so that a
/// value does not look heavier than the words beside it (also in a picture of the window). It tells when it
/// takes the keyboard, and when it leaves its window or its window closes while it is being edited.
private final class ProjectsNSTextField: NSTextField {
    /// True when the field takes the keyboard, false when its edit ends.
    var onFocus: ((Bool) -> Void)?
    /// It leaves its window, or its window closes: what the owner typed and did not save goes then.
    var onLeave: (() -> Void)?

    override class var cellClass: AnyClass? {
        get { ProjectsFieldCell.self }
        set {}
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?(true) }
        return took
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus?(false)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil, newWindow !== window { onLeave?() }
        if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: window)
        }
    }

    @objc private func windowWillClose(_ notification: Notification) {
        onLeave?()
    }
}

private final class ProjectsFieldCell: NSTextFieldCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

/// The web's `Switch` (as `SettingsSwitch`), an AppKit button with the row's identifier: a click, or VoiceOver's
/// press, sends the other state. It shows `on` until the host sends the new value.
struct ProjectsSwitch: NSViewRepresentable {
    let id: String
    let on: Bool
    let label: String
    let enabled: Bool
    let onChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange) }

    func makeNSView(context: Context) -> ProjectsSwitchButton {
        let button = ProjectsSwitchButton()
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.target = context.coordinator
        button.action = #selector(Coordinator.pressed(_:))
        button.setAccessibilityLabel(label)
        return button
    }

    func updateNSView(_ button: ProjectsSwitchButton, context: Context) {
        context.coordinator.onChange = onChange
        button.isEnabled = enabled
        if button.isOn != on {
            button.isOn = on
            button.needsDisplay = true
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProjectsSwitchButton, context: Context) -> CGSize? {
        CGSize(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Bool) -> Void

        init(_ onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
        }

        @objc func pressed(_ sender: ProjectsSwitchButton) {
            onChange(!sender.isOn)
        }
    }
}

/// The drawing of `ProjectsSwitch`: a capsule, blue when on, and its white knob.
final class ProjectsSwitchButton: NSButton {
    var isOn = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight))
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight) }

    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }

    /// VoiceOver's press is a click: it sends the other state, unless the switch is off.
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let action else { return false }
        return sendAction(action, to: target)
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 0, y: 0, width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
        (isOn ? SettingsMetrics.blue.color() : SettingsMetrics.white.color(SettingsMetrics.switchOffAlpha)).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        let knob = SettingsMetrics.switchKnob
        let x = isOn ? SettingsMetrics.switchWidth - knob - SettingsMetrics.switchInset : SettingsMetrics.switchInset
        let shadow = NSShadow()
        shadow.shadowColor = SettingsMetrics.black.color(SettingsMetrics.switchShadowAlpha)
        shadow.shadowBlurRadius = SettingsMetrics.knobShadowBlur
        shadow.shadowOffset = NSSize(width: 0, height: isFlipped ? SettingsMetrics.shadowY : -SettingsMetrics.shadowY)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        SettingsMetrics.white.color().setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: (track.height - knob) / 2, width: knob, height: knob)).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// A choice of a menu: its value, its name, and a note at its right ("This workspace").
struct ProjectsMenuChoice: Equatable {
    let value: String
    let label: String
    var note: String?
}

/// A choice from a menu (the web's `Select`): drawn as `MenuField`, the choice in front and the arrows; a click
/// opens the Mac's menu under it, its right edge on the field's, as the web's list. A choice has its note at its
/// right, in the quiet color. The menu is ready on the field's anchor (`ProjectsMenuAnchor`, with the row's
/// identifier) before any click, so that a test chooses an item of it as a person does. Choosing ends the edit of
/// a field first: its text goes to the project it was typed for, before another one shows.
struct ProjectMenuField: View {
    let id: String
    let choices: [ProjectsMenuChoice]
    let value: String?
    let label: String
    let tokens: StyleTokens
    let onChoose: @MainActor (String) -> Void

    @State private var anchor = MenuAnchorBox()

    var body: some View {
        let shown = choices.first { $0.value == value }?.label ?? ""
        Button {
            anchor.view?.open()
        } label: {
            HStack(spacing: SettingsMetrics.menuSpacing) {
                Text(shown)
                    .font(tokens.ui(SettingsMetrics.menuFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                Spacer(minLength: 0)
                SettingsGlyph.chevronsUpDown.view(size: SettingsMetrics.menuGlyph, color: Color(tokens.soft))
            }
            .padding(.leading, SettingsMetrics.menuLeading)
            .padding(.trailing, SettingsMetrics.menuTrailing)
            .frame(minWidth: SettingsMetrics.menuWidth, minHeight: SettingsMetrics.menuHeight, maxHeight: SettingsMetrics.menuHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(Color(SettingsMetrics.white, alpha: SettingsMetrics.menuAlpha)))
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius))
            .background(MenuAnchorView(box: anchor, id: id, choices: choices, value: value, tokens: tokens, onChoose: onChoose))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(label): \(shown)")
    }

    /// The menu of `choices`: each name, its note at the right in the theme's muted text (`soft`, as the pages'
    /// descriptions), the one chosen ticked. An item calls `onChoose`.
    static func menu(
        choices: [ProjectsMenuChoice], value: String?, tokens: StyleTokens, onChoose: @escaping @MainActor (String) -> Void
    ) -> NSMenu {
        let font = NSFont.menuFont(ofSize: 0)
        let width = { (text: String) in (text as NSString).size(withAttributes: [.font: font]).width }
        // One tab stop for every note: right-aligned, past the longest name and the longest note.
        let names = choices.map { width($0.label) }.max() ?? 0
        let notes = choices.compactMap { $0.note.map(width) }.max() ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: ceil(names + ProjectsMetrics.menuNoteGap + notes))]
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        for choice in choices {
            let item = NSMenuItem(title: choice.label, action: #selector(MenuTarget.chosen(_:)), keyEquivalent: "")
            let title = NSMutableAttributedString(string: choice.label, attributes: [.font: font, .paragraphStyle: paragraph])
            if let note = choice.note {
                title.append(
                    NSAttributedString(
                        string: "\t\(note)", attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: tokens.soft.color()]))
            }
            item.attributedTitle = title
            item.state = choice.value == value ? .on : .off
            let target = MenuTarget { onChoose(choice.value) }
            item.target = target
            // The item keeps its target: a menu holds its targets weakly.
            item.representedObject = target
            menu.addItem(item)
        }
        return menu
    }

    @MainActor
    final class MenuTarget: NSObject {
        let run: @MainActor () -> Void

        init(_ run: @escaping @MainActor () -> Void) {
            self.run = run
        }

        @objc func chosen(_ sender: NSMenuItem) {
            run()
        }
    }
}

/// The anchor of a `ProjectMenuField`, once it is made.
@MainActor
final class MenuAnchorBox {
    weak var view: ProjectsMenuAnchor?
}

/// The view that a menu of the page opens from, with the row's identifier and the menu it opens.
final class ProjectsMenuAnchor: NSView {
    /// The menu that a click opens, made again at each change of the page.
    var popUpMenu = NSMenu()

    /// Opens the menu under the field, its right edge on the field's.
    func open() {
        let menu = popUpMenu
        menu.minimumWidth = max(bounds.width, ProjectsMetrics.menuWidth)
        let x = bounds.width - max(menu.size.width, menu.minimumWidth)
        let y = isFlipped ? bounds.height + ProjectsMetrics.menuGap : -ProjectsMetrics.menuGap
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: self)
    }
}

private struct MenuAnchorView: NSViewRepresentable {
    let box: MenuAnchorBox
    let id: String
    let choices: [ProjectsMenuChoice]
    let value: String?
    let tokens: StyleTokens
    let onChoose: @MainActor (String) -> Void

    func makeNSView(context: Context) -> ProjectsMenuAnchor {
        let anchor = ProjectsMenuAnchor()
        anchor.identifier = NSUserInterfaceItemIdentifier(id)
        updateNSView(anchor, context: context)
        return anchor
    }

    func updateNSView(_ anchor: ProjectsMenuAnchor, context: Context) {
        box.view = anchor
        let onChoose = onChoose
        anchor.popUpMenu = ProjectMenuField.menu(choices: choices, value: value, tokens: tokens) { [weak anchor] value in
            // The edit of a field ends first: its text goes to the project that it was typed for.
            anchor?.window?.makeFirstResponder(nil)
            onChoose(value)
        }
    }
}
