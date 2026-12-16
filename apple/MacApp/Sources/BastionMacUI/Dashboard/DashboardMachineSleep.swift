import BastionKit
import SwiftUI

/// Setup and Dashboard have separate visibility and selection lifetimes.
@MainActor
protocol MachineSleepSource: AnyObject {
    var app: AppModel? { get }
    func sleepHost(for row: DashboardMachineSleep) -> AppModel.Host?
    func refreshSleep()
}

/// A visible card owns exactly one report from one live Mac. A replacement
/// card never inherits an action, even if the host file reused its record ID.
@MainActor
final class DashboardMachineSleep: ObservableObject {
    enum Phase: Equatable {
        case reading, ready, saving, saved, unsupported, failed(String)
    }

    private weak var source: (any MachineSleepSource)?
    private let connection: Connection
    private let welcome: String
    private let record: HostRecord
    private let epoch: UInt32?
    let id: String
    let name: String
    private var request: Task<Void, Never>?
    private var health: BNMachineHealth?
    private var generation: Int?
    private var running: Int?
    var onChange: (@MainActor () -> Void)?
    @Published private(set) var phase: Phase = .reading {
        didSet { onChange?() }
    }

    init(host: AppModel.Host, source: any MachineSleepSource) {
        self.source = source
        connection = host.connection
        welcome = host.welcomeHostID
        record = host.record
        epoch = host.state.epoch
        id = host.record.id
        name = PairSheetModel.shown(host.record.name)
        running = source.app.flatMap { Self.running(on: host, in: $0) }
    }

    func matches(_ host: AppModel.Host) -> Bool {
        host.connection === connection && host.welcomeHostID.utf8.elementsEqual(welcome.utf8)
            && host.record == record && host.record.id.utf8.elementsEqual(id.utf8)
            && host.state.epoch == epoch && host.welcomeOS == "macos"
    }

    private var current: AppModel.Host? {
        guard let host = source?.sleepHost(for: self), matches(host) else { return nil }
        return host
    }

    func cancel() {
        request?.cancel()
        request = nil
        health = nil
        generation = nil
    }

    struct Disk: Equatable {
        let free: Int64
        let total: Int64
        let measured: Date

        init?(_ report: BNMachineHealth) {
            guard report.nowMs > 0, report.diskTotalBytes > 0, report.diskFreeBytes <= report.diskTotalBytes,
                  let total = Int64(exactly: report.diskTotalBytes), let free = Int64(exactly: report.diskFreeBytes)
            else { return nil }
            let time = Date(timeIntervalSince1970: Double(report.nowMs) / 1_000)
            guard time < .distantFuture else { return nil }
            self.free = free
            self.total = total
            measured = time
        }

        var space: String {
            let available = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            let capacity = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            return "\(available) of \(capacity) free"
        }
    }

    var disk: Disk? {
        guard let health, current != nil, phase == .ready || phase == .saved else { return nil }
        return Disk(health)
    }

    var status: MachineSleepStatus? {
        guard let health, current != nil else { return nil }
        return MachineSleepStatus(health, running: running)
    }

    func refreshRunning(on host: AppModel.Host) {
        let next = source?.app.flatMap { Self.running(on: host, in: $0) }
        guard next != running else { return }
        objectWillChange.send()
        running = next
        onChange?()
    }

    // Chat dots can be newer than the host list. They are keyed by chat ID,
    // so an ambiguous chat must not produce an exact count for either Mac.
    static func running(on host: AppModel.Host, in app: AppModel) -> Int? {
        guard host.state.epoch != nil else { return nil }
        let workspaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
        var seen = Set<String>()
        var count = 0
        for chat in host.work.chats {
            guard !chat.chatID.isEmpty, !chat.workspaceID.isEmpty,
                  let rows = workspaces[chat.workspaceID], rows.count == 1, let row = rows.first else { return nil }
            if row.state == .moved || WorkController.isArchived(row) { continue }
            guard seen.insert(chat.chatID).inserted else { return nil }
            switch chat.state {
            case .unspecified, .UNRECOGNIZED: return nil
            default: break
            }
            if app.chat.dot(of: chat) == .working { count += 1 }
        }
        for other in app.hosts.values where other.record.id != host.record.id {
            if other.work.chats.contains(where: { seen.contains($0.chatID) }) { return nil }
        }
        return count
    }

    func read() {
        guard request == nil, current != nil else { return }
        switch phase {
        case .reading, .failed: start(nil)
        default: break
        }
    }

    func change(from mode: BNKeepAwake, on: Bool) {
        guard request == nil, current != nil, phase == .ready || phase == .saved,
              status?.mode == mode, generation != nil, (on ? mode == .off : mode == .whileWorkRuns) else { return }
        start(on ? .whileWorkRuns : .off)
    }

    func showSettings() {
        guard current != nil, status?.mode == .always else { return }
        source?.app?.openSettings(.machines)
    }

    private func start(_ setting: BNKeepAwake?) {
        phase = setting == nil ? .reading : .saving
        request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.request = nil }
            await perform(setting)
        }
    }

    private func perform(_ setting: BNKeepAwake?) async {
        let version = await connection.connectionVersion
        let live = await connection.chatActionGeneration
        guard !Task.isCancelled else { return }
        guard current != nil else { source?.refreshSleep(); return }
        guard let live, setting == nil || generation == live else {
            fail("The connection changed. Check this Mac again.")
            return
        }
        guard version == Limits.protocolVersion else {
            phase = .unsupported
            return
        }
        do {
            let report = try await connection.machineHealth(setting: setting, generation: live)
            let active = await connection.chatActionGeneration
            guard !Task.isCancelled else { return }
            guard current != nil else { source?.refreshSleep(); return }
            guard active == live else {
                fail("The connection changed. Check this Mac again.")
                return
            }
            guard MachineSleepStatus(report, running: nil) != nil else {
                fail("This Mac returned an unsupported sleep report.")
                return
            }
            // Drop process, account and other unrelated health information.
            var sleep = BNMachineHealth()
            sleep.os = report.os
            sleep.keepAwake = report.keepAwake
            sleep.awakeHeld = report.awakeHeld
            sleep.comeBack = report.comeBack.filter { $0.id == "sleep" }.map { row in
                .with { $0.id = row.id; $0.state = row.state; $0.good = row.good }
            }
            if source is DashboardMachinesSource, Disk(report) != nil {
                sleep.nowMs = report.nowMs
                sleep.diskFreeBytes = report.diskFreeBytes
                sleep.diskTotalBytes = report.diskTotalBytes
            }
            health = sleep
            generation = live
            phase = setting == nil ? .ready : .saved
        } catch {
            guard !Task.isCancelled else { return }
            guard current != nil else { source?.refreshSleep(); return }
            let reason = (error as? CommandError).map { "The Mac reported \($0.code)." } ?? "Connection error."
            fail(setting == nil ? "Sleep check failed. \(reason)" : "Change unconfirmed. \(reason)")
        }
    }

    private func fail(_ message: String) {
        generation = nil
        health = nil
        phase = .failed(message)
    }
}

struct DashboardMachineSleepView: View {
    @ObservedObject var row: DashboardMachineSleep
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch row.phase {
            case .reading:
                Text("Checking sleep settings…")
            case .unsupported:
                Text("Update this Mac to check sleep settings.")
            case .failed(let reason):
                Text(reason).foregroundStyle(look.amber)
                DashboardSmallButton(title: "Check again", look: look) { row.read() }
                    .accessibilityLabel("Check sleep settings again on \(row.name)")
            case .ready, .saving, .saved:
                if let status = row.status {
                    HStack {
                        Text(status.mode == .always ? "Keep awake · Always" : "Keep awake")
                            .font(look.ui(DashboardMetrics.bodyFont, .medium))
                            .foregroundStyle(look.ink)
                        Spacer(minLength: 0)
                        if row.phase == .saving { Text("Saving…") }
                        if row.phase == .saved { Text("Saved").foregroundStyle(look.green) }
                        ProjectsSwitch(
                            id: "dashboard.machines.awake.\(row.id)", on: status.mode != .off,
                            label: "Keep \(row.name) awake", enabled: status.mode != .always && row.phase != .saving
                        ) { row.change(from: status.mode, on: $0) }
                        .help("Prevent idle sleep during chat turns and terminal commands. The screen can still lock.")
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(status.warning ? look.amber : look.soft)
                            .frame(width: DashboardMachinesMetrics.dot, height: DashboardMachinesMetrics.dot)
                            .accessibilityHidden(true)
                        Text(status.text).foregroundStyle(status.warning ? look.amber : look.soft)
                    }
                    if status.mode == .always {
                        DashboardSmallButton(title: "Change in Settings…", look: look) { row.showSettings() }
                            .accessibilityLabel("Change Keep awake for \(row.name) in Settings")
                    }
                }
            }
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
