import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

/// One open detail. Opening Machines or changing the chart window must never start sampling.
@MainActor @Observable
final class PhoneMachineLoad {
    private(set) var series: MachineLoadSeries?
    private(set) var problem: String?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    func clear() {
        task?.cancel()
        task = nil
        series = nil
        problem = nil
    }

    func read(_ mac: PhoneMachineRow, store: PhoneMachineHealth, target: PhoneMachineHealth.LoadTarget,
              visible: @escaping @MainActor () -> Bool) {
        guard !busy, visible(), store.loadTarget(mac) == target else { return }
        series = nil
        problem = nil
        task = Task {
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { task = nil } }
            guard visible() else { return }
            do {
                let result = try await store.loadHistory(mac, target: target)
                guard !Task.isCancelled, visible(), store.loadTarget(mac) == target else { return }
                series = result
            } catch {
                guard !Task.isCancelled, visible(), store.loadTarget(mac) == target else { return }
                problem = "Load history is unavailable. Try again or update Bastion on this Mac."
            }
        }
    }
}

struct PhoneMachineLoadButton: View {
    let store: PhoneMachineHealth
    let mac: PhoneMachineRow
    let target: PhoneMachineHealth.LoadTarget
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    @State private var load = PhoneMachineLoad()

    var body: some View {
        Button {
            guard phase == .active, !showing, store.loadTarget(mac) == target else { return }
            showing = true
            read()
        } label: {
            Label("Load history", systemImage: "chart.xyaxis.line")
                .phoneFont(H.rowSize, .medium)
                .foregroundStyle(C.accent)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "Load history for \(mac.machine.name)"))
        .accessibilityIdentifier("machines.health.\(mac.recordID).load")
        .sheet(isPresented: $showing, onDismiss: { load.clear() }) {
            if phase == .active, store.loadTarget(mac) == target {
                PhoneMachineLoadDetail(name: mac.machine.name, load: load, refresh: { read() })
            }
        }
        .onChange(of: target) { close() }
        .onChange(of: phase) { if phase != .active { close() } }
        .onDisappear { close() }
    }

    private func read() {
        load.read(mac, store: store, target: target, visible: { showing && phase == .active })
    }

    private func close() {
        showing = false
        load.clear()
    }
}

struct PhoneMachineLoadDetail: View {
    let name: String
    let load: PhoneMachineLoad
    var refresh: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: H.gap) {
            HStack {
                Text("Load history")
                    .phoneFont(H.sectionSize, .semibold)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("machines.load.done")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    Text(verbatim: name)
                        .phoneFont(H.rowSize, .semibold)
                        .accessibilityIdentifier("machines.load.name")
                    Text("This Mac keeps samples in memory until its engine stops.")
                        .foregroundStyle(C.soft)
                    if load.busy {
                        ProgressView("Reading load history…")
                    } else {
                        if let problem = load.problem {
                            Text(verbatim: problem).accessibilityIdentifier("machines.load.problem")
                        }
                        Button(load.problem == nil ? "Refresh" : "Try again") { refresh() }
                            .keyboardShortcut("r", modifiers: .command)
                            .foregroundStyle(C.accent)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("machines.load.refresh")
                        if let series = load.series {
                            MachineLoadChart(series: series, processor: C.blue, memory: C.orange)
                        }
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
