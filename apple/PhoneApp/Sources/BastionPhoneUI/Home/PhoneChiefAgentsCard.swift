import BastionKit
import SwiftUI

struct PhoneChiefAgentsCard: View {
    let controls: PhoneAgentControls
    let open: @MainActor (PhoneChiefAgents.Target) -> Void
    @State private var expanded = false

    var body: some View {
        let roots = controls.chiefRoots
        if !roots.isEmpty {
            Button {
                expanded.toggle()
            } label: {
                HStack(alignment: .top, spacing: PhoneTheme.Home.gap) {
                    PhoneChiefMark(size: PhoneTheme.Home.sectionSize, working: roots.contains { $0.working })
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                        Text("Chief").phoneFont(PhoneTheme.Home.rowSize, .semibold)
                        Text("Watch every workspace and sort what needs you")
                            .phoneFont(PhoneTheme.Home.detailSize)
                        ForEach(roots) { root in
                            Text(verbatim: root.machine + " · " + root.status)
                                .phoneFont(PhoneTheme.Home.detailSize).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(.tint)
                }
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("agents.chief")
            if expanded {
                ForEach(roots) { root in
                    ForEach(root.threads) { thread in
                        PhoneChiefAgentThread(controls: controls, thread: thread, open: open)
                    }
                    if let target = root.activity {
                        PhoneChiefActivity(controls: controls, target: target, expanded: { expanded })
                    }
                }
            }
        }
    }
}

private struct PhoneChiefAgentThread: View {
    let controls: PhoneAgentControls
    let thread: PhoneChiefAgents.Thread
    let open: @MainActor (PhoneChiefAgents.Target) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    @State private var visit: Visit?
    @State private var response: Result<RecentToolHistory, PhoneCreateError>?

    private struct Visit: Identifiable {
        let id = UUID()
        let target: PhoneChiefAgents.Target
    }

    var body: some View {
        let target = thread.target
        let key = target.recordID + "." + thread.id
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Button {
                guard visit == nil, current(target) else { return }
                open(target)
            } label: {
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Text(verbatim: thread.row.title).phoneFont(PhoneTheme.Home.rowSize, .semibold)
                    Text(verbatim: target.machine + " · " + thread.row.state.spoken)
                        .phoneFont(PhoneTheme.Home.detailSize)
                    if thread.row.detail != thread.row.state.spoken {
                        Text(verbatim: thread.row.detail).phoneFont(PhoneTheme.Home.detailSize).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agents.chief.open." + key)
            .accessibilityHint("Opens this Chief thread")
            if target.canRead {
                Button("Check recent tool calls") {
                    guard visit == nil, current(target) else { return }
                    response = nil
                    visit = Visit(target: target)
                }
                .buttonStyle(.borderless)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityIdentifier("agents.chief.calls." + key)
            }
        }
        .padding(.leading, PhoneTheme.Home.gap)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            close()
        }
        .onChange(of: target) { close() }
        .onChange(of: phase) { if phase != .active { close() } }
        .sheet(item: $visit) { opened in
            if opened.id == visit?.id, current(opened.target) {
                history.task(id: opened.id) {
                    guard response == nil else { return }
                    let result = await controls.chiefCalls(opened.target) {
                        visit?.id == opened.id && visible && phase == .active
                    }
                    guard !Task.isCancelled, visit?.id == opened.id else { return }
                    guard let result else { return close() }
                    response = result
                }
            }
        }
        .onChange(of: visit?.id) { if visit == nil { response = nil } }
    }

    private func current(_ target: PhoneChiefAgents.Target) -> Bool {
        visible && phase == .active && target == thread.target && controls.chiefCurrent(target)
    }

    private func close() {
        visit = nil
        response = nil
    }

    @ViewBuilder private var history: some View {
        switch response {
        case .success(let report):
            PhoneAgentCallsSheet(calls: report.calls, hasEarlierEvents: report.hasEarlierEvents)
        case .failure(let issue):
            VStack {
                Text(verbatim: issue.message)
                Button("Done", action: close)
            }.padding()
        case nil:
            VStack {
                ProgressView("Checking recorded tool calls…")
                Button("Cancel", action: close)
            }.padding()
        }
    }
}
