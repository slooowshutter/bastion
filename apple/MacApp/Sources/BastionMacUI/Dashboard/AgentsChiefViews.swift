import BastionKit
import SwiftUI

struct AgentsChiefCard: View {
    let look: DashboardLook
    let chief: AgentsChief
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    private let task = "Watch every workspace and sort what needs you"

    var body: some View {
        let status = chief.status
        Button(action: select) {
            VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DashboardAgentsMetrics.cardGap) {
                        heading(status)
                        Spacer(minLength: 0)
                        if let status { DashboardBadge(status: status, look: look) }
                    }
                    VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
                        heading(status)
                        if let status { DashboardBadge(status: status, look: look) }
                    }
                }
                Text(verbatim: task)
                    .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DashboardAgentsMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardCard(look, radius: look.innerRadius, lifted: hovering)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
                        .strokeBorder(look.accent, lineWidth: DashboardAgentsMetrics.ring)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Chief. \(task)")
        .accessibilityValue(status?.word ?? "No connected threads")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dashboard.agents.chief")
    }

    private func heading(_ status: DashboardAgent.Status?) -> some View {
        HStack(spacing: DashboardAgentsMetrics.cardGap) {
            ChiefMark(color: look.accent, size: ChiefMetrics.rowGlyph, working: status == .running)
            Text("Chief").font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
        }
        .fixedSize()
    }
}

struct AgentsChiefDetail: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Chief threads").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
            if model.chief.machines.isEmpty {
                Text("No Chief threads are available on a connected Mac.")
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.chief.machines) { machine in
                VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
                    Text(verbatim: machine.name)
                        .font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let work = model.registeredApp()?.work, model.owner?.work === work {
                        AgentsChiefActivity(model: model, link: link, machine: machine, updates: work.objectWillChange)
                    }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DashboardMetrics.gap)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.agents.chief.detail")
    }
}

struct AgentsChiefThread: View {
    @ObservedObject var model: DashboardModel
    let machine: AgentsChief.Machine
    let thread: AgentsChief.Thread
    let visit: AgentsChief.Visit?

    var body: some View {
        let look = model.look
        Button {
            visit?.open(thread, on: machine, in: model)
        } label: {
            VStack(alignment: .leading, spacing: DashboardMetrics.pageItemPadding) {
                Text(verbatim: thread.title).foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DashboardAgentsMetrics.cardGap) {
                    DashboardBadge(status: thread.status, look: look)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right.square").foregroundStyle(look.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(visit == nil)
        .accessibilityLabel("Open Chief thread \(thread.title) on \(machine.name)")
        .accessibilityValue(thread.status.word)
        .accessibilityIdentifier("dashboard.agents.chief.thread.\(thread.id)")
    }
}
