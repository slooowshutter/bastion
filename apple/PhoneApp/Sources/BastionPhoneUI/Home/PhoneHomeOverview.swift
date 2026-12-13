import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

/// Only current, complete Dashboard snapshots may claim a live count or an empty queue.
struct PhoneHomeOverview {
    let active: Int?
    let clear: Bool

    init(_ home: PhoneHomeValues, details: PhoneAgentDetails, available: Bool) {
        let current = home.currentRecordIDs
        let count = details.working.values.reduce(0) { $0 + $1.count }
        guard available, let waiting = home.waiting, !waiting.stale,
              !current.isEmpty, !current.contains(""), current == home.syncedRecordIDs,
              current.count == home.machines.count,
              home.rows.allSatisfy({ $0.fromSyncedHost && current.contains($0.recordID) }),
              home.machines.reduce(0, { $0 + $1.workspaces }) == home.rows.count,
              count == home.workingCount else {
            active = nil
            clear = false
            return
        }
        active = count
        clear = waiting.total == 0 && home.needsYou == 0 && home.attention.isEmpty
            && home.machines.allSatisfy { $0.needsYou == 0 }
            && home.rows.allSatisfy { row in
                row.workspace.state != .needsYou && row.workspace.state != .failed
                    && !row.chats.contains { $0.state == .needsYou || $0.state == .failed }
            }
    }
}

struct PhoneHomeOverviewHeader: View {
    let date: Date
    let active: Int?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: H.gap) { day; Spacer(minLength: 0); working }
            VStack(alignment: .leading) { day; working }
        }
        .phoneFont(H.summarySize, .medium)
        .padding(.top, 6)
    }

    private var day: some View {
        Text(date, format: .dateTime.weekday(.wide).month().day().hour().minute())
            .foregroundStyle(C.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("home.date")
    }

    @ViewBuilder private var working: some View {
        if let active, active > 0 {
            HStack(spacing: 6) {
                Circle().fill(C.blue).frame(width: H.talkDot, height: H.talkDot).accessibilityHidden(true)
                Text(active == 1 ? "1 agent at work" : "\(active) agents at work")
                    .foregroundStyle(C.blue)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.working")
            }
        }
    }
}
