import AppKit
import BastionKit

@testable import BastionMacUI

// Shared by the acceptance tests of the cards A11 to A15.

/// Clicks the control with this identifier.
@MainActor
func press(_ root: NSView, _ id: String) -> Bool {
    guard let control = find(root, id) as? NSControl, control.isEnabled else { return false }
    control.performClick(nil)
    return true
}

/// The text of the view with this identifier: of a label, a text field, a
/// button title or a text view.
@MainActor
func text(_ root: NSView, _ id: String) -> String? {
    switch find(root, id) {
    case let field as NSTextField: field.stringValue
    case let button as NSButton: button.title
    case let view as NSTextView: view.string
    default: nil
    }
}

/// Every label text under `root` that is shown.
@MainActor
func labels(_ root: NSView) -> [String] {
    var out: [String] = []
    if let field = root as? NSTextField, !field.isHidden, !field.stringValue.isEmpty { out.append(field.stringValue) }
    if let button = root as? NSButton, !button.isHidden, !button.title.isEmpty { out.append(button.title) }
    for child in root.subviews where !child.isHidden {
        out.append(contentsOf: labels(child))
    }
    return out
}

/// Types into the text field with this identifier, as a person does: the
/// text changes and the field sends its action.
@MainActor
func type(_ root: NSView, _ id: String, _ value: String) -> Bool {
    guard let field = find(root, id) as? NSTextField, field.isEnabled else { return false }
    field.stringValue = value
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    if let action = field.action { NSApp.sendAction(action, to: field.target, from: field) }
    return true
}

func makeOrganization(_ id: String, _ name: String, login: String = "") -> BNOrganization {
    var o = BNOrganization()
    o.organizationID = id
    o.name = name
    o.gitLoginID = login
    return o
}

func makeLogin(_ id: String, _ name: String, account: String = "") -> BNGitLogin {
    var l = BNGitLogin()
    l.gitLoginID = id
    l.name = name
    l.account = account
    l.state = account.isEmpty ? .loggedOut : .loggedIn
    return l
}
