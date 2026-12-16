import BastionKit
import SwiftUI

/// A sheet may be reused after a read. No retained field or menu can cross that boundary.
@MainActor final class McpHeaderKeyDraft: ObservableObject {
    enum Mode { case add, rename, replace, remove }

    struct Form: Identifiable {
        let id = UUID()
        let mode: Mode
        let keyID: String
        var needsName: Bool { mode == .add || mode == .rename }
        var needsValue: Bool { mode == .add || mode == .replace }
    }

    typealias Submit = @MainActor (String, BNMcpHeaderKeys.OneOf_Action) -> Void

    @Published private(set) var visit: UUID?
    @Published private(set) var form: Form?
    @Published private var name = ""
    @Published private var value = ""
    private var list: BNMcpHeaderList?

    func present(_ next: BNMcpHeaderList?) {
        clear()
        list = next
        visit = next == nil ? nil : UUID()
    }

    private func clear() {
        value = ""
        name = ""
        form = nil
    }

    func begin(_ mode: Mode, keyID: String = "", visit: UUID?) {
        guard let list, let visit, visit == self.visit, form == nil else { return }
        if mode == .add {
            guard keyID.isEmpty, list.keys.count < Limits.vaultKeysMax else { return }
        } else {
            guard let key = list.keys.first(where: { $0.keyID == keyID }) else { return }
            if mode == .rename { name = key.name }
        }
        form = Form(mode: mode, keyID: keyID)
    }

    func cancel(_ edit: Form) {
        guard form?.id == edit.id else { return }
        clear()
        visit = UUID()
    }

    func field(_ edit: Form, secure: Bool) -> Binding<String> {
        Binding {
            guard self.form?.id == edit.id else { return "" }
            return secure ? self.value : self.name
        } set: { text in
            guard self.form?.id == edit.id else { return }
            if secure && edit.needsValue { self.value = text }
            if !secure && edit.needsName { self.name = text }
        }
    }

    func problem(_ edit: Form) -> String? {
        guard let list, form?.id == edit.id else { return "Check the current list." }
        if edit.needsName {
            guard BNMcpHeaderKey.validName(name) else { return "Enter a short public label without spaces at either end." }
            let folded = BNMcpHeaderKey.foldedName(name)
            for key in list.keys {
                if key.keyID == edit.keyID {
                    if key.name == name { return "Enter a different label." }
                } else if BNMcpHeaderKey.foldedName(key.name) == folded {
                    return "That label is already in use."
                }
            }
        }
        if edit.needsValue {
            guard BNMcpHeaderKey.validValue(value) else { return "Enter the complete header value on one line." }
            guard !exposesCredential(in: list) else {
                return "Use a different public label and header value."
            }
        }
        return nil
    }

    private func exposesCredential(in list: BNMcpHeaderList) -> Bool {
        let labels = [name] + list.keys.map(\.name)
        if labels.contains(value) { return true }
        func parts(_ text: String) -> (String, String)? {
            let pair = text.unicodeScalars.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            return (String(pair[0]), String(pair[1].drop(while: { $0 == " " })))
        }
        guard let (scheme, key) = parts(BNMcpHeaderKey.foldedName(value)) else { return false }
        // Only authorization headers allow arbitrary HTTP authentication schemes.
        switch list.target.headerName.lowercased() {
        case "authorization", "proxy-authorization":
            guard !scheme.isEmpty, scheme.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0))
            }) else { return false }
        default:
            guard ["bearer", "basic", "token", "apikey", "api-key", "key"].contains(scheme) else { return false }
        }
        return labels.contains { label in
            let folded = BNMcpHeaderKey.foldedName(label)
            if folded.utf8.elementsEqual(key.utf8) { return true }
            guard let (prefix, rest) = parts(folded) else { return false }
            return prefix == scheme && rest.utf8.elementsEqual(key.utf8)
        }
    }

    func save(_ edit: Form, submit: Submit) {
        guard let list, problem(edit) == nil else { return }
        let action: BNMcpHeaderKeys.OneOf_Action
        switch edit.mode {
        case .add:
            action = .add(.with { $0.name = name; $0.value = value })
        case .rename:
            action = .rename(.with { $0.keyID = edit.keyID; $0.name = name })
        case .replace:
            action = .replace(.with { $0.keyID = edit.keyID; $0.value = value })
        case .remove:
            action = .removeID(edit.keyID)
        }
        present(nil)
        submit(list.revision, action)
    }

    func move(_ keyID: String, up: Bool, visit: UUID?, submit: Submit) {
        move(keyID, move: up ? .up : .down, visit: visit, submit: submit)
    }

    func move(_ keyID: String, move: KeyPriorityMove, visit: UUID?, submit: Submit) {
        guard let list, let visit, self.visit == visit, form == nil, BastionID.isValid(list.revision) else { return }
        let ids = list.keys.map(\.keyID)
        guard Set(ids).count == ids.count, let next = move.order(ids, moving: keyID) else { return }
        present(nil)
        submit(list.revision, .order(.with { $0.keyIds = next }))
    }
}

@MainActor struct McpHeaderKeyEditor: View {
    private let list: BNMcpHeaderList
    private let busy: Bool
    private let submit: McpHeaderKeyDraft.Submit
    @StateObject private var draft = McpHeaderKeyDraft()

    init(list: BNMcpHeaderList, busy: Bool, submit: @escaping @MainActor (String, BNMcpHeaderKeys.OneOf_Action) -> Void) {
        self.list = list
        self.busy = busy
        self.submit = submit
    }

    var body: some View {
        let visit = draft.visit
        let disabled = busy || visit == nil || draft.form != nil
        VStack(alignment: .leading, spacing: VaultMetrics.rowSpacing) {
            Text("Bastion tries keys in order. If the server refuses the initial sign-in, Bastion can try the next key. It keeps the accepted key for that session.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                draft.begin(.add, visit: visit)
            } label: {
                Label("Add key", systemImage: "plus")
            }
            .disabled(disabled || list.keys.count >= Limits.vaultKeysMax)
            .accessibilityIdentifier("mcp.keys.add")
            if let edit = draft.form, edit.mode == .add { fields(edit) }
            ForEach(Array(list.keys.enumerated()), id: \.element.keyID) { index, key in
                Divider()
                HStack(spacing: VaultMetrics.controlSpacing) {
                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                    Text(verbatim: key.name).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if index > 0 {
                        KeyPriorityFirstButton(name: key.name) {
                            draft.move(key.keyID, move: .first, visit: visit, submit: submit)
                        }
                    }
                    move(key, up: true, visit: visit).disabled(index == 0)
                    move(key, up: false, visit: visit).disabled(index == list.keys.count - 1)
                    Menu {
                        KeyPriorityLastButton(name: key.name, index: index, count: list.keys.count) {
                            draft.move(key.keyID, move: .last, visit: visit, submit: submit)
                        }
                        Button("Rename…") { draft.begin(.rename, keyID: key.keyID, visit: visit) }
                        Button("Replace…") { draft.begin(.replace, keyID: key.keyID, visit: visit) }
                        Button("Remove…", role: .destructive) { draft.begin(.remove, keyID: key.keyID, visit: visit) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("Manage \(key.name)")
                }
                .disabled(disabled)
                if let edit = draft.form, edit.keyID == key.keyID { fields(edit) }
            }
        }
        .font(.callout)
        .disabled(busy)
        .onChange(of: busy ? nil : list, initial: true) { _, next in draft.present(next) }
        .onDisappear { draft.present(nil) }
    }

    private func move(_ key: BNMcpHeaderKey, up: Bool, visit: UUID?) -> some View {
        let text = "Move \(key.name) \(up ? "up" : "down")"
        return Button {
            draft.move(key.keyID, up: up, visit: visit, submit: submit)
        } label: {
            Image(systemName: up ? "arrow.up" : "arrow.down")
                .frame(width: AgentsMetrics.smallButtonHeight, height: AgentsMetrics.smallButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel(text)
    }

    private func fields(_ edit: McpHeaderKeyDraft.Form) -> some View {
        VStack(alignment: .leading, spacing: VaultMetrics.controlSpacing) {
            if edit.mode == .remove {
                Text(list.keys.count == 1 ? "Remove the last key and clear this header?" : "Remove this key?")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if edit.needsName {
                    TextField("Public label", text: draft.field(edit, secure: false))
                        .accessibilityIdentifier("mcp.keys.label")
                }
                if edit.needsValue {
                    SecureField("Complete header value", text: draft.field(edit, secure: true))
                        .accessibilityLabel("Complete header value")
                        .accessibilityValue(Text(""))
                        .accessibilityIdentifier("mcp.keys.value")
                }
                if let problem = draft.problem(edit) {
                    Text(verbatim: problem).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: VaultMetrics.controlSpacing) {
                if edit.mode == .remove {
                    Button("Remove", role: .destructive) { draft.save(edit, submit: submit) }
                        .accessibilityIdentifier("mcp.keys.confirmRemove")
                } else {
                    Button("Save") { draft.save(edit, submit: submit) }
                        .disabled(draft.problem(edit) != nil)
                        .accessibilityIdentifier("mcp.keys.save")
                }
                Button("Cancel") { draft.cancel(edit) }
                    .accessibilityIdentifier("mcp.keys.cancel")
            }
        }
        .autocorrectionDisabled()
        .id(edit.id)
    }
}
