import BastionKit
import SwiftUI

extension DashboardPage {
    static let habits = DashboardPage(id: .habits, title: "Habits") { model in
        AnyView(DashboardHabitsPage(model: model, source: model.habits))
    }
}

struct DashboardHabitsPage: View {
    @ObservedObject var model: DashboardModel
    let source: DashboardHabits

    var body: some View {
        VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
            HStack(spacing: 8) {
                Text("Habits").font(model.look.ui(DashboardMetrics.titleFont, .semibold)).foregroundStyle(model.look.strong)
                Spacer(minLength: 0)
                Menu {
                    ForEach(source.macs) { mac in
                        Button { source.choose(mac) } label: {
                            if mac.id == source.selected { Label(mac.name, systemImage: "checkmark") }
                            else { Text(verbatim: mac.name) }
                        }
                    }
                } label: {
                    Label(source.macs.first { $0.id == source.selected }?.name ?? "Select Mac", systemImage: "desktopcomputer")
                        .lineLimit(1).truncationMode(.middle)
                }
                .fixedSize(horizontal: false, vertical: true)
                .menuStyle(.borderlessButton)
                .disabled(source.macs.isEmpty)
                .accessibilityIdentifier("habits.mac")
            }
            if let visit = source.visit, let book = source.book {
                let current: @MainActor () -> HabitBook.Target? = { [weak source, weak book] in
                    guard let book else { return nil }
                    return source?.current(book)
                }
                GeometryReader { proxy in
                    HabitBoard(book: book, target: visit.target, machine: visit.name, projects: visit.projects,
                               compact: proxy.size.width < NeedsYouMetrics.splitFrom, current: current)
                }
                .task { await book.load(visit.target, current: current) }
                .id(ObjectIdentifier(book))
            } else {
                ContentUnavailableView("Habits unavailable", systemImage: "desktopcomputer",
                                       description: Text("Connect to a trusted Mac to review project habits."))
                    .accessibilityIdentifier("habits.unavailable")
            }
        }
        .padding(.top, NeedsYouMetrics.top)
        .padding(.bottom, NeedsYouMetrics.bottom)
        .dashboardColumn()
        .background(HabitsWindow(model: model))
        .onChange(of: model.forward, initial: true) { source.show(model) }
        .onChange(of: model.appGeneration) { source.show(model) }
        .onChange(of: model.needsYou.windowHidden) { source.show(model) }
        .onChange(of: model.owner?.dashboard?.placement) { source.show(model) }
        .onDisappear { source.close() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.page.habits")
    }
}

private struct HabitsWindow: NSViewRepresentable {
    let model: DashboardModel

    func makeNSView(context: Context) -> AgentsWindowView {
        let view = AgentsWindowView()
        view.left = { [weak model] in model?.habits.close() }
        view.found = { [weak model] _ in
            if let model, model.page == .habits { model.habits.show(model) }
        }
        return view
    }

    func updateNSView(_ view: AgentsWindowView, context: Context) {}
}
