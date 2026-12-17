import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneClaudeMode: View {
    let picker: PhoneAccountPicker
    let order: PhoneAccountOrder
    let target: ClaudeModeEditor.Target
    let scope: String
    let visible: @MainActor () -> Bool

    private var context: String { "\(order.owner.name) on \(order.machine)" }

    var body: some View {
        let mode = picker.newChats.mode(for: target)
        let visit = picker.modeVisit
        VStack(alignment: .leading, spacing: H.gap) {
            Button {
                submit(nil, visit: visit)
            } label: {
                Label(mode == nil ? "Check account for new chats" : "Check again", systemImage: "arrow.clockwise")
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .accessibilityLabel(Text(verbatim: "Check account setting for new Claude chats in \(context)"))
            .accessibilityIdentifier(scope + ".check")
            if let mode {
                Text(verbatim: "New Claude chats · " + context)
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                choice(.ordered, title: "Account order", selected: mode, visit: visit)
                choice(.mostRoom, title: "Automatic", selected: mode, visit: visit)
                Text("Automatic picks the account with the most room left in its five-hour window. Account order tries the first available account and breaks ties or fills in when no readings are available. Picking a first account restores account order. Switching at a limit is separate.")
                    .phoneFont(H.detailSize).foregroundStyle(C.body)
            }
            if let message = picker.newChats.message(for: target) {
                Text(verbatim: message)
                    .phoneFont(H.detailSize, .medium).foregroundStyle(C.text)
                    .accessibilityIdentifier(scope + ".message")
                    .id(message)
                    .onAppear { AccessibilityNotification.Announcement(message).post() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .disabled(picker.busy)
        .onChange(of: target) { picker.clearMode() }
        .onDisappear { picker.clearMode() }
    }

    private func choice(
        _ value: ClaudeModeEditor.Mode, title: String, selected: ClaudeModeEditor.Mode, visit: UUID
    ) -> some View {
        let active = value == selected
        return Button {
            submit(value, visit: visit)
        } label: {
            Label(title, systemImage: active ? "checkmark.circle.fill" : "circle")
                .phoneFont(H.rowSize, .medium).foregroundStyle(active ? C.text : C.accent)
                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(active)
        .accessibilityLabel(Text(verbatim: "\(title) for new Claude chats in \(context)"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(scope + "." + value.rawValue)
    }

    private func submit(_ choice: ClaudeModeEditor.Mode?, visit: UUID) {
        Task { await picker.editMode(choice, order: order, target: target, visit: visit, visible: visible) }
    }
}
