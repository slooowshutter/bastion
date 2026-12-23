import BastionKit
import SwiftUI

struct FeedTurnDetail: View {
    struct ID: Hashable {
        let report: UUID
        let row: Int
    }

    let event: WorkspaceFeed.Event
    let record: WorkspaceTurnReport.Record
    var calendar = Calendar.current
    let look: DashboardLook
    let open: (@MainActor () -> Void)?
    var inspection: FeedTurnInspection.Source?
    @State private var expanded = false

    static func details(_ record: WorkspaceTurnReport.Record, calendar: Calendar) -> [String] {
        let date = Date(timeIntervalSince1970: Double(record.endMs / 1_000))
        let clock = String(format: "%02d:%02d:%02d.%03d", calendar.component(.hour, from: date),
                           calendar.component(.minute, from: date), calendar.component(.second, from: date), Int(record.endMs % 1_000))
        let zone = calendar.timeZone.abbreviation(for: date) ?? calendar.timeZone.identifier
        let duration = record.durationMs.map { "\($0.formatted()) ms" }
        let tokens = record.tokens.map { $0.formatted() + (record.partialTokens ? " (partial)" : "") }
        let price = record.costUSD.map { "\($0) USD" }
        return ["Ended \(clock) \(zone)", "Duration \(duration ?? "not reported")",
                "Tokens \(tokens ?? "not reported")", "Cost \(price ?? "not reported")"]
    }

    var body: some View {
        let time = event.laneClock(calendar)
        VStack(alignment: .leading, spacing: 7) {
            Button { expanded.toggle() } label: {
                FeedLogRow(event: event, calendar: calendar, look: look) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(look.ui(11)).foregroundStyle(look.accent).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(time), \(event.title), \(event.detail)"))
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("feed.turn.toggle.\(record.id)")
            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: Self.details(record, calendar: calendar).joined(separator: "\n"))
                        .font(look.ui(12)).foregroundStyle(look.body).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("feed.turn.detail.\(record.id)")
                    if let open {
                        Button("Open chat", action: open)
                            .buttonStyle(.link)
                            .accessibilityLabel(Text(verbatim: "Open chat, \(event.title)"))
                            .accessibilityIdentifier("feed.open." + event.id)
                    }
                    if let inspection { FeedTurnInspection.row(event, in: inspection, look: look) }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(look.well, in: RoundedRectangle(cornerRadius: look.innerRadius))
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1) }
    }
}
