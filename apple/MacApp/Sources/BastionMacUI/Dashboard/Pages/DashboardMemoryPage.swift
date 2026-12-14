import BastionKit
import SwiftUI

extension DashboardPage {
    static let memory = DashboardPage(id: .memory, title: "Memory") { model in
        AnyView(DashboardMemoryPage(model: model, source: DashboardMemory.of(model)))
    }
}

struct DashboardMemoryPage: View {
    @ObservedObject var model: DashboardModel
    let source: DashboardMemory
    private var look: DashboardLook { model.look }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                header
                if let reading = source.reading {
                    DashboardMemoryNotes(model: model, reading: reading, compact: proxy.size.width < NeedsYouMetrics.splitFrom)
                        .id(ObjectIdentifier(reading))
                } else {
                    ContentUnavailableView("Memory unavailable", systemImage: "desktopcomputer",
                                           description: Text("Connect to a trusted Mac to read its saved notes."))
                }
            }
            .font(look.ui(DashboardMetrics.bodyFont))
            .foregroundStyle(look.body)
            .padding(.top, NeedsYouMetrics.top)
            .padding(.bottom, NeedsYouMetrics.bottom)
            .dashboardColumn()
        }
        .background(MemoryWindow(model: model, source: source))
        .onChange(of: model.forward, initial: true) { source.show(model) }
        .onChange(of: model.appGeneration) { source.show(model) }
        .onReceive(model.$page) { if $0 != .memory { source.close() } }
        .onDisappear { source.close() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.page.memory")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Memory").font(look.ui(DashboardMetrics.titleFont, .semibold)).foregroundStyle(look.strong)
                if let book = source.reading?.book, book.loaded {
                    Text("\(book.entries.count) saved").monospacedDigit().foregroundStyle(look.soft)
                        .accessibilityIdentifier("memory.count")
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(source.macs) { mac in
                        Button {
                            source.choose(mac.id)
                        } label: {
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
                .accessibilityIdentifier("memory.mac")
            }
            Text("Only notes you save on this Mac appear here. Agents don’t read or add them automatically.")
                .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A dock tab can leave its window without destroying its hosting view.
private struct MemoryWindow: NSViewRepresentable {
    let model: DashboardModel
    let source: DashboardMemory

    func makeNSView(context: Context) -> AgentsWindowView {
        let view = AgentsWindowView()
        view.left = { [weak source] in source?.close() }
        view.found = { [weak model, weak source] _ in
            if let model, model.page == .memory { source?.show(model) }
        }
        return view
    }

    func updateNSView(_ view: AgentsWindowView, context: Context) {}
}
