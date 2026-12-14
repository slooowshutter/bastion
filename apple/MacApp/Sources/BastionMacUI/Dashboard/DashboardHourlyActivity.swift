import AppKit
import BastionKit
import SwiftUI

@MainActor struct DashboardHourlyActivity: View {
    @ObservedObject var model: DashboardModel
    private typealias M = DashboardMetrics

    struct Source: Identifiable, Equatable {
        let target: LiveMachineTarget
        let welcome: Int
        let epoch: UInt32
        let visit: Int
        let placement: UUID
        let zone: TimeZone
        var id: String { target.record.id }
        var name: String { target.record.name }

        @MainActor static func available(_ model: DashboardModel) -> [Self] {
            guard model.page == .overview, model.titleProject == nil, !model.isFixture,
                  let app = model.registeredApp(), let controller = (app.host as? DockAppHost)?.controller,
                  let board = controller.dashboard, board.model === model, board.allowsPresentationAction,
                  board.isInHome || board.isInFront else { return [] }
            let targets = app.order.compactMap { id -> Self? in
                guard let target = LiveMachineTarget.resolve(id, in: app), !target.welcome.isEmpty,
                      !target.record.name.isEmpty, let version = app.dashboardGeneration(id),
                      let epoch = app.hosts[id]?.state.epoch else { return nil }
                return Self(target: target, welcome: version, epoch: epoch, visit: model.forward, placement: board.placement, zone: model.timeZone)
            }
            return targets.filter { item in targets.count(where: { $0.target.welcome == item.target.welcome }) == 1 }
        }

        @MainActor func current(_ model: DashboardModel) -> Bool {
            guard let owner = model.owner, let board = owner.dashboard, let window = board.presentationWindow,
                  board.allowsPresentationAction, !model.needsYou.windowHidden, !PageCover.isCovered(board.view),
                  !owner.palette.isOpen, !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
                  let app = model.registeredApp(), !app.anySheetOpen() else { return false }
            return Self.available(model).contains(self)
        }

        @MainActor func read(_ model: DashboardModel) async throws -> Chart {
            guard current(model), let window = HourlyToolActivity.Window(now: model.clock(), zone: zone),
                  let generation = await target.connection.chatActionGeneration,
                  !Task.isCancelled, current(model) else { throw ConnectionError.stopped }
            let counts = try await target.connection.hourlyToolActivity(window, generation: generation, expectedHostID: target.welcome)
            guard !Task.isCancelled, current(model) else { throw ConnectionError.stopped }
            return Chart(window: window, counts: counts, zone: zone)
        }
    }

    struct Chart {
        let window: HourlyToolActivity.Window
        let counts: HourlyToolActivity.Counts
        let zone: TimeZone

        func stamp(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone))
        }

        func hour(_ index: Int) -> String {
            var format = Date.FormatStyle.dateTime.weekday().hour().minute().timeZone(.specificName(.short))
            format.timeZone = zone
            return window.starts[index].formatted(format) + " · " + HourlyToolActivity.Counts.text(counts.hours[index])
        }

        var midnight: Int? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return window.starts.firstIndex { calendar.startOfDay(for: $0) == $0 }
        }
    }

    @State private var selected: String?
    @State private var read: UUID?
    @State private var requested: Source?
    @State private var chart: Chart?
    @State private var failed = false

    private var look: DashboardLook { model.look }

    var body: some View {
        let sources = Source.available(model)
        if let source = sources.first(where: { $0.id == selected }) ?? sources.first {
            VStack(alignment: .leading, spacing: M.pageItemPadding) {
                Text("Tool calls by hour").font(look.ui(M.blockTitleFont, .medium)).foregroundStyle(look.strong)
                controls(sources, source: source)
                if requested == source, let chart {
                    graph(chart)
                } else if requested == source, failed {
                    Text("No complete report. Check the Mac’s connection and try again.").foregroundStyle(look.amber)
                }
            }
            .font(look.ui(M.smallFont)).foregroundStyle(look.muted)
            .padding(M.gap).dashboardCard(look)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("dashboard.activity")
            .onChange(of: source) { reset() }
            .onDisappear { reset() }
            .task(id: read) {
                guard let ticket = read, requested == source else { return }
                do {
                    let result = try await source.read(model)
                    guard !Task.isCancelled, read == ticket, requested == source else { return }
                    chart = result
                } catch {
                    guard !Task.isCancelled, read == ticket, requested == source else { return }
                    failed = true
                }
                read = nil
            }
        }
    }

    private func reset() {
        read = nil
        requested = nil
        failed = false
        chart = nil
    }

    private func controls(_ sources: [Source], source: Source) -> some View {
        let picker = Group {
            if sources.count > 1 {
                Picker("Mac", selection: Binding(get: { source.id }, set: { id in
                    guard model.owner?.dashboard?.placement == source.placement, model.allowsDashboardAction else { return }
                    reset()
                    selected = id
                })) {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { index, item in
                        let same = sources.count { $0.name == item.name } > 1
                        Text(verbatim: item.name + (same ? " (\(index + 1))" : "")).tag(item.id)
                    }
                }
                .labelsHidden()
            } else {
                Text(verbatim: source.name)
            }
        }
        let action = Button(read != nil ? "Checking…" : (chart == nil ? "Check activity" : "Refresh activity")) {
            guard read == nil, source.current(model) else { return }
            reset()
            requested = source
            read = UUID()
        }
        .disabled(read != nil)
        .accessibilityLabel("Check tool activity on \(source.name)")
        .accessibilityIdentifier("dashboard.activity.check")
        return ViewThatFits(in: .horizontal) {
            HStack { picker.fixedSize(); Spacer(); action.fixedSize() }
            VStack(alignment: .leading) { picker; action }
        }
    }

    private func graph(_ value: Chart) -> some View {
        let counts = value.counts
        let peak = Double(max(1, counts.hours.max() ?? 0))
        let first = value.window.starts.first ?? value.window.now
        return VStack(alignment: .leading, spacing: M.pageItemPadding) {
            Text(verbatim: HourlyToolActivity.Counts.text(counts.total) + " · " + value.stamp(first) + " – " + value.stamp(value.window.now))
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(counts.hours.indices, id: \.self) { i in
                    let current = i == counts.hours.indices.last
                    let fill = current ? look.accent : look.muted
                    let barHeight = M.sincePlot * CGFloat(Double(counts.hours[i]) / peak)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        if counts.hours[i] > 0 {
                            RoundedRectangle(cornerRadius: M.pageMarkHeight)
                                .fill(fill).frame(height: max(M.pageMarkHeight, barHeight))
                        } else {
                            (current ? look.accent : look.hairlineStrong).frame(height: M.pageMarkHeight)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, M.pageMarkHeight)
                    .contentShape(Rectangle())
                    .help(value.hour(i))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(value.hour(i))
                    .accessibilityIdentifier("dashboard.activity.hour.\(i)")
                }
            }
            .frame(height: M.sincePlot)
            .overlay {
                if let midnight = value.midnight {
                    GeometryReader { frame in
                        look.hairlineStrong.frame(width: M.pageMarkHeight)
                            .offset(x: frame.size.width * CGFloat(midnight) / CGFloat(counts.hours.count))
                    }
                    .allowsHitTesting(false)
                }
            }
            HStack {
                Text(first, format: .dateTime.weekday().hour())
                Spacer()
                if value.midnight != nil {
                    HStack { look.hairlineStrong.frame(width: M.pageMarkHeight, height: M.smallFont); Text("Midnight") }
                }
                Spacer()
                Text("Now").foregroundStyle(look.accent)
            }
            .environment(\.timeZone, value.zone)
        }
    }
}
