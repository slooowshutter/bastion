import BastionKit
import SwiftUI

/// One presentation of Mac details. Hardware and Tailscale checks are independent.
@MainActor @Observable
final class PhoneMachineApps {
    enum Status: Equatable {
        case checking
        case checked([String], Date)
        case unavailable
    }

    private let mac: PhoneMachineRow
    private let record: HostRecord
    private let store: PhoneMachineHealth
    private let target: PhoneMachineHealth.LoadTarget
    private let presented: @MainActor () -> Bool
    private var closed = false
    private var result: Status?
    private var task: Task<Void, Never>?

    init?(_ mac: PhoneMachineRow, store: PhoneMachineHealth, target: PhoneMachineHealth.LoadTarget,
          presented: @escaping @MainActor () -> Bool) {
        guard store.loadTarget(mac) == target, let link = store.detailsLink(mac), link.id == target.link,
              PhoneAlertPreferences.Pair(link.host.record) != nil else { return nil }
        self.mac = mac
        self.record = link.host.record
        self.store = store
        self.target = target
        self.presented = presented
    }

    private var link: PhoneMachineLink? {
        guard !closed, presented(), store.loadTarget(mac) == target,
              let live = store.detailsLink(mac), live.id == target.link, live.host.record == record,
              live.host.record.name.utf8.elementsEqual(record.name.utf8) else { return nil }
        return live
    }

    var current: Bool { link != nil }
    var status: Status? { current ? result : nil }
    var name: String {
        TailnetApps.safeName(record.name) && record.name != mac.address ? record.name : "Selected Mac"
    }

    func check() {
        guard task == nil, current else { return }
        result = .checking
        task = Task {
            defer { task = nil }
            guard !Task.isCancelled, let live = link else { return }
            do {
                let apps = try await live.connection.tailnetApps(
                    generation: live.id.commandGeneration, expectedHostID: live.id.source.hostID)
                guard !Task.isCancelled, link?.connection === live.connection else { return }
                result = .checked(apps.names, store.clock())
            } catch {
                guard !Task.isCancelled, current else { return }
                result = .unavailable
            }
        }
    }

    func close() {
        closed = true
        task?.cancel()
        task = nil
        result = nil
    }
}

struct PhoneMachineAppsPanel: View {
    let apps: PhoneMachineApps
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if phase == .active, apps.current {
                VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    Text("Bastion apps over Tailscale")
                        .phoneFont(PhoneTheme.Home.rowSize, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    switch apps.status {
                    case .checking:
                        ProgressView("Checking connected apps…")
                            .accessibilityIdentifier("machines.apps.checking")
                    case .checked(let names, let time):
                        Text(verbatim: "\(apps.name) · Checked \(time.formatted(date: .abbreviated, time: .standard))")
                            .foregroundStyle(PhoneTheme.Color.soft)
                            .accessibilityIdentifier("machines.apps.checked")
                        if names.isEmpty {
                            Text("No apps reported over Tailscale.")
                                .accessibilityIdentifier("machines.apps.empty")
                        }
                        ForEach(names.indices, id: \.self) { index in
                            Text(verbatim: names[index]).accessibilityIdentifier("machines.apps.name.\(index)")
                        }
                        check("Refresh connected apps")
                    case .unavailable:
                        Text("This Mac couldn’t report connected apps over Tailscale.")
                            .accessibilityIdentifier("machines.apps.problem")
                        check("Try connected apps again")
                    case nil:
                        check("Check connected apps")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: apps.current) { if !apps.current { apps.close() } }
        .onChange(of: phase) { if phase != .active { apps.close() } }
        .onDisappear { apps.close() }
    }

    private func check(_ title: String) -> some View {
        Button {
            guard phase == .active else { return }
            apps.check()
        } label: {
            Text(verbatim: title)
                .foregroundStyle(PhoneTheme.Color.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(title) for \(apps.name)"))
        .accessibilityIdentifier("machines.apps.check")
    }
}
