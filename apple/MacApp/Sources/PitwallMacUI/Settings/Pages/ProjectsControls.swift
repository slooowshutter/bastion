import AppKit
import PitwallKit
import SwiftUI

// Card A927. The two controls of the Projects page that `SettingsControls`
// lacks: the web's `TextField`, which saves when its edit ends, and the web's
// `Select` with a note at the right of a choice ("This workspace").

/// A text that saves when its edit ends, on Return or when it loses the keyboard (the web's `TextField`);
/// nothing goes out while the owner types. Escape puts the row's value back. `onCommit` gets the trimmed text
/// when it differs from the value, and says whether the field keeps it (it went out, or it was refused) or
/// shows the value again. The text is an `NSTextField` with the row's identifier, so that a test finds it and
/// types into it as a person does.
struct ProjectsTextField: View {
    let id: String
    let value: String
    let label: String
    let mono: Bool
    let placeholder: String?
    let enabled: Bool
    /// The row shows a refused value or the host's error: the ring takes the problem's red.
    let refused: Bool
    let tokens: StyleTokens
    let onCommit: (String) -> Bool

    @State private var editing = false

    var body: some View {
        let font = mono ? tokens.monoFont(ProjectsMetrics.fieldMonoFont) : tokens.font(ProjectsMetrics.fieldFont)
        ProjectsFieldView(
            id: id, value: value, label: label, font: font, color: tokens.text.color(), placeholder: placeholder, placeholderColor: tokens.soft.color(),
            enabled: enabled, editing: $editing, onCommit: onCommit
        )
        .padding(.horizontal, ProjectsMetrics.fieldPadding)
        .overlay(alignment: .leading) {
            // Off, AppKit would grey the text again under the row's own dimming: SwiftUI draws it, as the web's
            // field that is off is the field at a lower opacity.
            if !enabled {
                Text(value.isEmpty ? placeholder ?? "" : value)
                    .font(mono ? tokens.mono(ProjectsMetrics.fieldMonoFont) : tokens.ui(ProjectsMetrics.fieldFont))
                    .foregroundStyle(Color(value.isEmpty ? tokens.soft : tokens.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, ProjectsMetrics.fieldPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: ProjectsMetrics.fieldWidth, height: ProjectsMetrics.fieldHeight)
        .background(RoundedRectangle(cornerRadius: ProjectsMetrics.fieldRadius).fill(tokens.tintShade))
        .innerRing(ring, radius: ProjectsMetrics.fieldRadius)
    }

    private var ring: Color {
        if editing { return Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) }
        if refused { return Color(ProjectsMetrics.problem, alpha: ProjectsMetrics.refusedRingAlpha) }
        return tokens.lineShade
    }
}

/// The `NSTextField` of `ProjectsTextField`: no bezel, no ground, the page's font and colors.
private struct ProjectsFieldView: NSViewRepresentable {
    let id: String
    let value: String
    let label: String
    let font: NSFont
    let color: NSColor
    let placeholder: String?
    let placeholderColor: NSColor
    let enabled: Bool
    @Binding var editing: Bool
    let onCommit: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = ProjectsNSTextField(string: value)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        // Leaving the field ends its edit as Return does.
        field.cell?.sendsActionOnEndEditing = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit(_:))
        field.delegate = context.coordinator
        // The ring shows while the field has the keyboard, as the web's `focus:` ring, typed into or not.
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.editing = $0 }
        field.setAccessibilityLabel(label)
        context.coordinator.applied = value
        style(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // A new value of the host shows, but never over what the owner is typing. A redraw with the same value
        // leaves the owner's text (a value on its way to the host, or one that was refused).
        if value != coordinator.applied {
            coordinator.applied = value
            coordinator.sent = nil
            if field.currentEditor() == nil { field.stringValue = value }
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
        /// The text last given to `onCommit`, until the value changes: Return, then leaving the field, sends it once.
        var sent: String?

        init(_ parent: ProjectsFieldView) {
            self.parent = parent
        }

        /// The action of the field: Return, or the end of its edit. The value itself goes out only to put back a
        /// row whose last text was refused or is on its way.
        @objc func commit(_ sender: NSTextField) {
            let text = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text != parent.value || sent != nil else {
                if sender.stringValue != parent.value { sender.stringValue = parent.value }
                return
            }
            guard text != sent else { return }
            sent = text
            if !parent.onCommit(text) {
                sent = nil
                sender.stringValue = parent.value
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Return saves and lets go of the keyboard, as the web's field blurs.
                commit(field)
                field.window?.makeFirstResponder(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape: the value as it is, and nothing sent.
                field.stringValue = parent.value
                field.window?.makeFirstResponder(nil)
                return true
            default:
                return false
            }
        }
    }
}

/// The field of `ProjectsFieldView`: its text drawn as SwiftUI draws the page's, with no font smoothing, so that a
/// value does not look heavier than the words beside it (also in a picture of the window).
private final class ProjectsNSTextField: NSTextField {
    /// True when the field takes the keyboard, false when its edit ends.
    var onFocus: ((Bool) -> Void)?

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
}

private final class ProjectsFieldCell: NSTextFieldCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

/// The picker of the Projects page (the web's `Select`): drawn as `MenuField`, the project shown and the
/// arrows; a click opens the Mac's menu under it, its right edge on the field's, as the web's list. A
/// choice has its note at its right, in the quiet color.
struct ProjectMenuField: View {
    let choices: [ProjectsPageContent.Choice]
    let chosen: ProjectSettingsRef?
    let label: String
    let tokens: StyleTokens
    let onChoose: @MainActor (ProjectSettingsRef) -> Void

    @State private var anchor = MenuAnchor()

    var body: some View {
        let shown = choices.first { $0.ref == chosen }?.label ?? ""
        Button {
            open()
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
            .background(MenuAnchorView(anchor: anchor))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(label): \(shown)")
    }

    private func open() {
        guard let view = anchor.view else { return }
        let menu = Self.menu(choices: choices, chosen: chosen, onChoose: onChoose)
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.minimumWidth = max(view.bounds.width, ProjectsMetrics.menuWidth)
        // The list's right edge on the field's, `menuGap` under it.
        let x = view.bounds.width - max(menu.size.width, menu.minimumWidth)
        let y = view.isFlipped ? view.bounds.height + ProjectsMetrics.menuGap : -ProjectsMetrics.menuGap
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: view)
    }

    /// The menu of `choices`: each name, its note at the right, the one shown ticked. A choice calls `onChoose`.
    static func menu(choices: [ProjectsPageContent.Choice], chosen: ProjectSettingsRef?, onChoose: @escaping @MainActor (ProjectSettingsRef) -> Void) -> NSMenu {
        let font = NSFont.menuFont(ofSize: 0)
        let width = { (text: String) in (text as NSString).size(withAttributes: [.font: font]).width }
        // One tab stop for every note: right-aligned, past the longest name and the longest note.
        let names = choices.map { width($0.label) }.max() ?? 0
        let notes = choices.compactMap { $0.note.map(width) }.max() ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: ceil(names + ProjectsMetrics.menuNoteGap + notes))]
        let menu = NSMenu()
        menu.autoenablesItems = false
        for choice in choices {
            let item = NSMenuItem(title: choice.label, action: #selector(MenuTarget.chosen(_:)), keyEquivalent: "")
            let title = NSMutableAttributedString(string: choice.label, attributes: [.font: font, .paragraphStyle: paragraph])
            if let note = choice.note {
                title.append(
                    NSAttributedString(
                        string: "\t\(note)", attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            item.attributedTitle = title
            item.state = choice.ref == chosen ? .on : .off
            let target = MenuTarget { onChoose(choice.ref) }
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

/// The view that the picker's menu opens from.
@MainActor
final class MenuAnchor {
    weak var view: NSView?
}

private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}
