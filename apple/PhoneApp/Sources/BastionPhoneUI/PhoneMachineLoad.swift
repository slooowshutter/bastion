import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

/// One open detail. Opening Machines or changing the chart window must never start sampling.
@MainActor @Observable
final class PhoneMachineLoad {
    private(set) var details = false
    private var report: PhoneMachineHealth.Report?
    var series: MachineLoadSeries? {
        guard case .history(let value) = report else { return nil }
        return value
    }
    var facts: MachineFacts? {
        guard case .facts(let value) = report else { return nil }
        return value
    }
    private(set) var problem: String?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    func clear() {
        task?.cancel()
        task = nil
        report = nil
        problem = nil
    }

    func read(_ mac: PhoneMachineRow, store: PhoneMachineHealth, target: PhoneMachineHealth.LoadTarget,
              details: Bool = false, visible: @escaping @MainActor () -> Bool) {
        guard !busy, visible(), store.loadTarget(mac) == target else { return }
        let request = details ? nil : store.beginHistory(target)
        self.details = details
        report = nil
        problem = nil
        task = Task {
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { task = nil } }
            guard visible() else { return }
            do {
                let result = try await store.report(mac, target: target, details: details)
                guard !Task.isCancelled, visible(), store.loadTarget(mac) == target else { return }
                if let request, case .history(let series) = result {
                    store.remember(series, for: target, request: request)
                }
                report = result
            } catch {
                guard !Task.isCancelled, visible(), store.loadTarget(mac) == target else { return }
                problem = details
                    ? "Mac details are unavailable. Try again or update Bastion on this Mac."
                    : "Load history is unavailable. Try again or update Bastion on this Mac."
            }
        }
    }
}

struct PhoneMachineLoadButton: View {
    let store: PhoneMachineHealth
    let mac: PhoneMachineRow
    let target: PhoneMachineHealth.LoadTarget
    var details = false
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    @State private var load = PhoneMachineLoad()
    @State private var apps: PhoneMachineApps?

    var body: some View {
        let title = details ? "Check Mac details" : "Load history"
        Button {
            guard phase == .active, !showing, store.loadTarget(mac) == target else { return }
            showing = true
            if details {
                let sheet = $showing
                apps = PhoneMachineApps(mac, store: store, target: target, presented: { sheet.wrappedValue })
            }
            read()
        } label: {
            Label(title, systemImage: details ? "info.circle" : "chart.xyaxis.line")
                .phoneFont(H.rowSize, .medium)
                .foregroundStyle(C.accent)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(title) for \(mac.machine.name)"))
        .accessibilityIdentifier("machines.health.\(mac.recordID).\(details ? "facts" : "load")")
        .sheet(isPresented: $showing, onDismiss: close) {
            if phase == .active, store.loadTarget(mac) == target {
                PhoneMachineLoadDetail(name: mac.machine.name, load: load, refresh: { read() }, apps: apps)
            }
        }
        .onChange(of: target) { close() }
        .onChange(of: phase) { if phase != .active { close() } }
        .onDisappear { close() }
    }

    private func read() {
        load.read(mac, store: store, target: target, details: details, visible: { showing && phase == .active })
    }

    private func close() {
        showing = false
        load.clear()
        apps?.close()
        apps = nil
    }
}

struct PhoneMachineLoadDetail: View {
    let name: String
    let load: PhoneMachineLoad
    var refresh: @MainActor () -> Void
    var apps: PhoneMachineApps? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let prefix = load.details ? "machines.facts" : "machines.load"
        VStack(spacing: H.gap) {
            HStack {
                Text(load.details ? "Mac details" : "Load history")
                    .phoneFont(H.sectionSize, .semibold)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("\(prefix).done")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    Text(verbatim: name)
                        .phoneFont(H.rowSize, .semibold)
                        .accessibilityIdentifier("\(prefix).name")
                    if !load.details {
                        Text("This Mac keeps samples in memory until its engine stops.")
                            .foregroundStyle(C.soft)
                    }
                    if load.busy {
                        ProgressView(load.details ? "Checking Mac details…" : "Reading load history…")
                    } else {
                        if let problem = load.problem {
                            Text(verbatim: problem).accessibilityIdentifier("\(prefix).problem")
                        }
                        Button(load.problem == nil ? "Refresh" : "Try again") { refresh() }
                            .keyboardShortcut("r", modifiers: .command)
                            .foregroundStyle(C.accent)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("\(prefix).refresh")
                        if let series = load.series {
                            MachineLoadChart(series: series, processor: C.blue, memory: C.orange)
                        } else if let facts = load.facts {
                            PhoneMachineFacts(facts: facts)
                        }
                    }
                    if load.details, let apps {
                        Divider()
                        PhoneMachineAppsPanel(apps: apps)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, H.sectionTop)
            }
        }
        .padding(.top, PhoneTheme.Metric.side)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .phoneFont(H.rowSize)
        .foregroundStyle(C.text)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
    }
}
