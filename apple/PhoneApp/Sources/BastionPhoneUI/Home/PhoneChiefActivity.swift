import BastionKit
import SwiftUI

struct PhoneChiefActivity: View {
    let controls: PhoneAgentControls
    let target: PhoneChiefAgents.Activity
    let expanded: @MainActor () -> Bool

    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    @State private var request: Request?
    @State private var response: Result<ChiefActivity, PhoneCreateError>?

    private struct Request {
        let id = UUID()
        let target: PhoneChiefAgents.Activity
        let now = Date()
        let calendar: Calendar
    }

    private func current(_ read: Request) -> Bool {
        visible && expanded() && phase == .active && read.id == request?.id && read.target == target
            && read.calendar.timeZone == zone && read.calendar.isDateInToday(read.now)
    }

    var body: some View {
        let busy = request != nil && response == nil
        let title = request == nil ? "Check today’s activity" : busy ? "Checking today’s activity…" : "Refresh today’s activity"
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Button(action: check) {
                Text(verbatim: title + " · " + target.machine)
                    .phoneFont(PhoneTheme.Home.rowSize, .medium)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(phase != .active || busy)
            .accessibilityHint("Checks recorded activity across Chief threads on this Mac.")
            .accessibilityIdentifier("agents.chief.activity." + target.recordID)
            if let request, current(request) {
                switch response {
                case .success(let report):
                    if report.isCurrent(now: Date(), calendar: request.calendar) {
                        line(report.summary, id: "summary")
                    }
                case .failure(let issue):
                    line(issue.message, id: "error")
                case nil:
                    EmptyView()
                }
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            clear()
        }
        .onChange(of: target) { clear() }
        .onChange(of: zone) { clear() }
        .onChange(of: phase) { if phase != .active { clear() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clear() }
        .task(id: request?.id) {
            guard let read = request, current(read), response == nil else { return }
            let answer = await controls.chiefActivity(target, now: read.now, calendar: read.calendar) { current(read) }
            guard !Task.isCancelled, self.request?.id == read.id else { return }
            guard let answer, current(read) else { return clear() }
            response = answer
        }
    }

    private func line(_ value: String, id: String) -> some View {
        Text(verbatim: value)
            .phoneFont(PhoneTheme.Home.detailSize)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: target.machine + " · " + value))
            .accessibilityIdentifier("agents.chief.activity." + id + "." + target.recordID)
    }

    private func check() {
        guard visible, expanded(), phase == .active, request == nil || response != nil else { return }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        response = nil
        request = Request(target: target, calendar: calendar)
    }

    private func clear() {
        request = nil
        response = nil
    }
}
