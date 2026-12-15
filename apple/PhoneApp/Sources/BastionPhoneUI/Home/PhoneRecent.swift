import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneActivity {
    /// Hours and their updates are already newest first. Other chats in the
    /// same workspace remain available from the full activity list.
    var recent: [Update] {
        var seen = Set<String>()
        return hours.flatMap { hour in hour.updates.filter { seen.insert($0.row.id).inserted } }
    }
}

extension PhoneHomeValues {
    func machineSummary(_ machine: PhoneMachineRow) -> String {
        guard machine.link == .connected else { return machine.stateWord }
        guard syncedRecordIDs?.contains(machine.recordID) != false else { return "Catching up…" }
        var working = Set<String>()
        for row in rows where row.recordID == machine.recordID && !row.workspace.id.isEmpty {
            for chat in row.chats where !chat.id.isEmpty && chat.state == .working {
                working.insert(chat.id)
            }
        }
        let count = working.count
        let agents = count == 1 ? "1 agent working" : "\(count) agents working"
        let spaces = machine.workspaces == 1 ? "1 workspace" : "\(machine.workspaces) workspaces"
        return "\(machine.stateWord) · \(spaces) · \(agents)"
    }
}

struct PhoneRecent: View {
    let updates: [PhoneActivity.Update]
    let now: Date
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    @Environment(\.timeZone) private var timeZone
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var unavailable = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: H.gap) {
            Text("Latest chat update in each workspace")
                .phoneFont(H.detailSize)
                .foregroundStyle(C.soft)
            ForEach(updates) { update in
                Button {
                    if !open(update.row, update.chat.id) { unavailable = true }
                } label: {
                    label(update)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Opens this chat")
                .accessibilityIdentifier("home.recent.\(update.row.id).\(update.chat.id)")
            }
        }
        .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private func label(_ update: PhoneActivity.Update) -> some View {
        let chat = update.chat
        let state = chat.displayState
        let space = update.row.workspace
        let age = PhoneFormat.age(seconds: Int(max(0, now.timeIntervalSince1970 - Double(update.localMs) / 1000)))
        let line = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap))
            : AnyLayout(HStackLayout(spacing: H.gap))
        return HStack(alignment: .firstTextBaseline, spacing: H.gap) {
            Circle().fill(state.color).frame(width: 8, height: 8)
            line {
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Text(verbatim: chat.title)
                        .phoneFont(H.rowSize, .medium)
                        .foregroundStyle(C.text)
                        .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                    Text(verbatim: "\(state.spoken) · \(space.name) · \(space.machine.name)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: age).monospacedDigit().fixedSize()
            }
            .phoneFont(H.detailSize)
            .foregroundStyle(C.soft)
        }
        .frame(minHeight: PhoneTheme.Metric.tap)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(chat.title), \(state.spoken), \(space.name), \(space.machine.name), \(update.time(in: timeZone))"))
    }
}
