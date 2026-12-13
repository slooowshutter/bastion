import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

private struct ActivityNote: View {
    let activity: PhoneActivity

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            if activity.stale {
                Text("Showing the last known activity. Some updates may be missing.")
                    .foregroundStyle(C.amber)
                    .accessibilityIdentifier("activity.stale")
            }
            Text("Each chat appears at its last update. Earlier events and time worked aren’t shown.")
            if activity.invalidTimes {
                Text("Chats with missing or future timestamps are left out.")
            }
        }
        .phoneFont(H.detailSize)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PhoneActivityCard: View {
    let activity: PhoneActivity
    let show: @MainActor () -> Void
    @State private var spokenHour = 0

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if activity.count > 0 {
                Button(action: show) {
                    HStack(spacing: H.gap) {
                        Text(activity.count == 1 ? "1 chat in the last 24 hours" : "\(activity.count) chats in the last 24 hours")
                            .phoneFont(H.rowSize, .semibold)
                            .foregroundStyle(C.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                    }
                    .frame(minHeight: M.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Shows these chats by hour")
                .accessibilityIdentifier("home.activity.chats")
                chart
            } else {
                Text("No recorded updates in the last 24 hours.")
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.text)
            }
            ActivityNote(activity: activity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(H.gap)
        .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: H.cardRadius).stroke(C.line))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.activity")
    }

    private var chart: some View {
        let hours = activity.hours
        let maximum = max(1, hours.map { $0.updates.count }.max() ?? 0)
        return VStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
            HStack(alignment: .bottom, spacing: PhoneTheme.Workspaces.rowLineGap) {
                ForEach(hours.reversed()) { hour in
                    RoundedRectangle(cornerRadius: PhoneTheme.Workspaces.rowLineGap)
                        .fill(hour.id == spokenHour ? C.accent : C.soft)
                        .frame(maxWidth: .infinity)
                        .frame(height: H.rowHeight * CGFloat(hour.updates.count) / CGFloat(maximum))
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(C.lineStrong).frame(height: M.hairline) }
            HStack {
                Text("24h ago")
                Spacer()
                Text("Now")
            }
            .phoneFont(H.detailSize)
            .foregroundStyle(C.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chats by hour")
        .accessibilityValue(hours[spokenHour].summary)
        .accessibilityHint("Swipe up for an earlier hour or down for a later one.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: spokenHour = min(hours.count - 1, spokenHour + 1)
            case .decrement: spokenHour = max(0, spokenHour - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("home.activity.hours")
    }
}

struct PhoneActivityList: View {
    let activity: PhoneActivity
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var timeZone
    @State private var unavailable = false

    var body: some View {
        VStack(spacing: H.gap) {
            HStack {
                Text("Last 24 hours")
                    .phoneFont(H.sectionSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: H.gap)
                Button("Done") { dismiss() }
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("activity.done")
            }
            .padding(.top, M.side)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: H.gap) {
                    ActivityNote(activity: activity)
                    if activity.count == 0 {
                        Text("No recorded updates in the last 24 hours.").phoneFont(H.rowSize).foregroundStyle(C.text)
                    }
                    ForEach(activity.hours) { hour in
                        if !hour.updates.isEmpty {
                            Text(hour.summary)
                                .phoneFont(H.rowSize, .semibold)
                                .foregroundStyle(C.text)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(hour.updates) { update in chat(update) }
                        }
                    }
                }
                .padding(.bottom, M.side)
            }
        }
        .padding(.horizontal, M.side)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .buttonStyle(PhonePlainStyle())
        .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private func chat(_ update: PhoneActivity.Update) -> some View {
        let row = update.row
        let chat = update.chat
        return Button {
            if open(row, chat.id) { dismiss() } else { unavailable = true }
        } label: {
            HStack(spacing: H.gap) {
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Text(verbatim: chat.title).phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                    Text(verbatim: "\(row.workspace.name) · \(row.workspace.machine.name)")
                    Text(verbatim: update.time(in: timeZone)).monospacedDigit()
                }
                .phoneFont(H.detailSize)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
            .padding(H.gap)
            .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
            .contentShape(Rectangle())
        }
        .accessibilityHint("Opens this chat")
        .accessibilityIdentifier("activity.chat.\(row.id).\(chat.id)")
    }
}
