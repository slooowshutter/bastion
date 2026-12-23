import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

/// Only current, complete Dashboard snapshots may claim a live count or an empty queue.
struct PhoneHomeOverview {
    private let working: Set<PhoneAgentDetails.Target>?
    var active: Int? { working?.count }
    let clear: Bool

    init(_ home: PhoneHomeValues, details: PhoneAgentDetails, available: Bool) {
        let current = home.currentRecordIDs
        let agents = details.working.values.joined()
        guard available, let waiting = home.waiting, !waiting.stale,
              !current.isEmpty, !current.contains(""), current == home.syncedRecordIDs,
              current.count == home.machines.count,
              home.rows.allSatisfy({ $0.fromSyncedHost && current.contains($0.recordID) }),
              home.machines.reduce(0, { $0 + $1.workspaces }) == home.rows.count,
              agents.count == home.workingCount, agents.allSatisfy({ $0.chat.state == .working }) else {
            working = nil
            clear = false
            return
        }
        working = Set(agents.map(\.target))
        clear = waiting.total == 0 && home.needsYou == 0 && home.attention.isEmpty
            && home.machines.allSatisfy { $0.needsYou == 0 }
            && home.rows.allSatisfy { row in
                row.workspace.state != .needsYou && row.workspace.state != .failed
                    && !row.chats.contains { $0.state == .needsYou || $0.state == .failed }
            }
    }

    func canShowWorking(in home: PhoneHomeValues, details: PhoneAgentDetails) -> Bool {
        guard let working, !working.isEmpty,
              PhoneHomeOverview(home, details: details, available: true).working == working else { return false }
        // A refresh can replace an agent or a Mac without changing the displayed count.
        let groups = PhoneAgentsFilter(state: .working).groups(rows: home.rows, projects: home.projects,
                                                              page: .agents, organizations: home.organizations)
        let shown = groups.flatMap(\.agents).map(\.id)
        return shown.count == working.count && Set(shown) == Set(working.map(\.id))
    }
}

struct PhoneHomeOverviewHeader: View {
    let date: Date
    let active: Int?
    var open: (@MainActor () -> Void)?
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: H.gap) { day; Spacer(minLength: 0); working }
            VStack(alignment: .leading) { day; working }
        }
        .phoneFont(H.summarySize, .medium)
        .padding(.top, 6)
    }

    private var day: some View {
        VStack(alignment: .leading) {
            Text(date, format: .dateTime.weekday(.wide).month().day().hour().minute())
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.date")
            Text(verbatim: Self.greeting(at: date, timeZone: timeZone))
                .phoneFont(H.sectionSize, .semibold)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.greeting")
        }
    }

    nonisolated static func greeting(at date: Date, timeZone: TimeZone) -> String {
        // The greeting follows the app's English copy. The date keeps the phone's regional format.
        let period = date.formatted(.verbatim(
            "\(dayPeriod: .conversational(.wide))", locale: Locale(identifier: "en_US"),
            timeZone: timeZone, calendar: Calendar(identifier: .gregorian)))
        switch period {
        case "in the morning", "morning": return "Good morning"
        case "in the afternoon", "afternoon": return "Good afternoon"
        case "in the evening", "evening": return "Good evening"
        default: return "Welcome back"
        }
    }

    @ViewBuilder private var working: some View {
        if let active, active > 0 {
            let label = HStack(spacing: 6) {
                Circle().fill(C.blue).frame(width: H.talkDot, height: H.talkDot).accessibilityHidden(true)
                Text(active == 1 ? "1 agent at work" : "\(active) agents at work")
                    .foregroundStyle(C.blue)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let open {
                Button(action: open) {
                    label.frame(minHeight: PhoneTheme.Metric.tap).contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Shows working agents")
                .accessibilityIdentifier("home.working")
            } else {
                label.accessibilityElement(children: .combine).accessibilityIdentifier("home.working")
            }
        }
    }
}
