import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneTodaySection: View {
    let hosts: [PhoneToolActivity.Host]
    let now: Date
    var publish: @MainActor ([String: PhoneToday.Spend]) -> Void = { _ in }
    @Environment(\.timeZone) private var zone
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var window: PhoneToday.Window?
    @State private var readings: [String: Reading] = [:]

    private struct Day: Equatable {
        let start: Date
        let zone: TimeZone
    }

    private struct Request: Equatable {
        let identity: PhoneToolActivity.Identity
        let end: UInt64
        let zone: TimeZone
    }

    private struct Reading {
        let request: Request
        let result: Result<PhoneToday.Totals, PhoneCreateError>
    }

    private var day: Day {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        return Day(start: calendar.startOfDay(for: now), zone: zone)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack {
                Text("Today").phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { refresh(Date()) } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(C.accent)
                        .frame(width: M.tap, height: M.tap)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Refresh today's usage")
                .accessibilityIdentifier("home.today.refresh")
            }
            if hosts.isEmpty {
                note("Connect a Mac to see today's usage.")
            } else if let window, window.start == day.start, window.zone == zone {
                reports(window)
            } else if window == nil {
                note("Check the date and time, then refresh.")
            }
        }
        .onChange(of: day, initial: true) { refresh(now) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.today")
    }

    private func refresh(_ date: Date) {
        readings = [:]
        window = PhoneToday.Window(now: date, zone: zone)
    }

    @ViewBuilder private func reports(_ window: PhoneToday.Window) -> some View {
        let complete = hosts.compactMap { host -> (id: PhoneToolActivity.Identity, totals: PhoneToday.Totals)? in
            guard let source = host.source, source.today != nil, let reading = readings[host.id],
                reading.request == Request(identity: source.identity, end: window.toMs, zone: zone),
                case .success(let totals) = reading.result else { return nil }
            return (source.identity, totals)
        }
        let spending = complete.reduce(into: [String: PhoneToday.Spend]()) { result, item in
            result[item.id.recordID] = .init(id: item.id, window: window, totals: item.totals)
        }
        if let total = PhoneToday.Totals.sum(complete.map(\.totals)) {
            tiles(total, compare: complete.count == hosts.count)
        } else if !complete.isEmpty {
            note("The combined totals are too large to show.")
        }
        VStack(alignment: .leading, spacing: PhoneTheme.Chat.toolStatusGap) {
            ForEach(hosts) { host in
                if let source = host.source, let query = source.today {
                    let request = Request(identity: source.identity, end: window.toMs, zone: zone)
                    status(host, request, window.now)
                        .task(id: request) {
                            guard !Task.isCancelled else { return }
                            readings[host.id] = nil
                            let result: Result<PhoneToday.Totals, PhoneCreateError>
                            do {
                                let report = try await query(window)
                                if let total = PhoneToday.Totals(report, window: window) {
                                    result = .success(total)
                                } else {
                                    let reason = report.cut ? "Incomplete report" : "Invalid usage report"
                                    result = .failure(PhoneCreateError(message: reason))
                                }
                            } catch {
                                result = .failure(PhoneCreateError.of(error))
                            }
                            guard !Task.isCancelled, self.window?.toMs == request.end, self.window?.zone == request.zone else { return }
                            readings[host.id] = Reading(request: request, result: result)
                        }
                } else {
                    let reason = host.unavailable.isEmpty ? "Not available" : host.unavailable
                    note(host.name + " · Not included · " + reason)
                        .accessibilityIdentifier("home.today.mac." + host.id)
                }
            }
        }
        .onChange(of: spending, initial: true) { _, value in publish(value) }
        .onDisappear { publish([:]) }
    }

    private func status(_ host: PhoneToolActivity.Host, _ request: Request, _ date: Date) -> some View {
        let item = readings[host.id]
        let description: String
        switch item?.request == request ? item?.result : nil {
        case .success(let total):
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = zone
            description = "Through " + date.formatted(style) + (total.turns == 0 ? " · No turns" : "")
        case .failure(let failure): description = "Not included · " + failure.message
        case nil: description = "Loading…"
        }
        return note(host.name + " · " + description)
            .accessibilityIdentifier("home.today.mac." + host.id)
    }

    private func tiles(_ totals: PhoneToday.Totals, compare: Bool) -> some View {
        let layout = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: H.gap))
            : AnyLayout(HStackLayout(alignment: .top, spacing: H.gap))
        let tokens = totals.tokens.map { $0.formatted() + " reported tokens" } ?? "Tokens not reported"
        return layout {
            tile("Agent time", totals.timeText, totals.partialTime ? "Partial time · " + tokens : tokens, id: "time")
            tile("Reported spend", totals.spendText, totals.partialSpend ? "Partial cost report" : (compare ? totals.comparison : nil), id: "spend")
        }
    }

    private func tile(_ title: String, _ amount: String, _ detail: String?, id: String) -> some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Chat.toolStatusGap) {
            Text(verbatim: title).phoneFont(H.detailSize, .medium).foregroundStyle(C.soft)
            Text(verbatim: amount).phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
            if let detail { note(detail) }
        }
        .monospacedDigit()
        .padding(M.cardInside)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(C.surface, in: RoundedRectangle(cornerRadius: H.cardRadius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [title, amount, detail].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityIdentifier("home.today." + id)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.detailSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: text))
    }
}
