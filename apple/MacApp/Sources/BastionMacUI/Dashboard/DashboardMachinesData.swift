import AppKit
import Combine
import Darwin
import BastionKit

// Card A965. What the Dashboard's Machines page knows of the hosts, and what
// it does with them: the hosts as A947's feed gives them (`MachinesFeed`,
// `AppModel.machineFacts`), their workspaces from the app's work, their agents
// from the Dashboard's own state, and this Mac's room as this Mac reads it.
// Only an explicit Load history read provides sample percentages. The connection measures its
// own round trip to a remote host. Each action is the app's
// own (the host chip's menu, "Add a phone", "Add a machine…"), bound to the
// host it was drawn for.

/// One host as the page shows it: what the app knows of it, and nothing more.
struct DashboardMachine: Equatable, Identifiable {
    /// A workspace of the host, in the order of the workspaces list.
    struct Workspace: Equatable, Identifiable {
        let id: String
        let name: String
        let branch: String
        /// The first chat of the workspace, whose chat a click opens; nil: no chat yet.
        let lead: DashboardAgent?
        /// The most pressing state of its agents: failed, needs you, running, done, idle. Nil: no chat.
        let status: DashboardAgent.Status?
    }

    let id: String
    let name: String
    let isLocal: Bool
    /// The Settings Machines page's state (A947), in its words and colors.
    let state: MachineEntry.State
    let glyph: MachineGlyph
    /// Its model, "MacBook Pro": this Mac's alone.
    let kind: String?
    /// "macOS 26.1" (this Mac), "macOS", "Linux"; nil before its first connection.
    let system: String?
    /// `Welcome.build`, as text; empty before its first connection.
    let build: String
    /// Its workspaces, neither archived nor moved away; nil before its first snapshot.
    let workspaces: [Workspace]?
    /// Its agents that work, wait for the owner or failed, in the rail's order.
    let alive: [DashboardAgent]
    /// Its chip menu's "Add a phone…" is on.
    let canTakePhone: Bool
    var pingMs: Int?
    var terminals: DashboardMachineTerminals?

    /// Its agents at work.
    var atWork: Int { alive.filter { $0.status == .running }.count }
    /// Its agents that wait for the owner (card A974: as the status bar and the Needs you page count them).
    var waiting: Int { alive.filter { $0.status == .needsYou }.count }
    /// Its agents that failed, named apart.
    var failed: Int { alive.filter { $0.status == .failed }.count }

    func siblings(in workspace: Workspace) -> [DashboardAgent] {
        guard let lead = workspace.lead, lead.hostID == id, lead.workspaceID == workspace.id else { return [] }
        return alive.filter { $0.hostID == id && $0.workspaceID == workspace.id && $0.id != lead.id }
    }

    /// How the app reaches it: the Local engine of this Mac, or a WebSocket on the tailnet (ARCHITECTURE.md 1).
    var link: String { isLocal ? "This computer" : "Tailscale" }
    var latency: String? {
        guard !isLocal, state == .connected, let pingMs else { return nil }
        return AppStatusState.Machine(id: id, name: name, pingMs: pingMs).latency
    }

    var timedLink: String { latency.map { "\(link), \($0)" } ?? link }
    /// The build as the page shows it: never a line break or a control.
    var engine: String? { build.isEmpty ? nil : PairSheetModel.shown(build) }

    /// The hosts of `facts`, this Mac first, then the chip menu's order; their workspaces from `hosts`, their agents
    /// from `state`.
    @MainActor
    static func make(
        facts: [AppModel.MachineFacts], hosts: [WorkHost], state: DashboardState, thisMac: MachinesThisMac,
        roundTrip: (AppModel.MachineFacts) -> Int? = { _ in nil },
        terminalReport: (String) -> DashboardMachineTerminals? = { _ in nil }
    ) -> [DashboardMachine] {
        let works = Dictionary(hosts.map { ($0.chip.id, $0.work) }, uniquingKeysWith: { first, _ in first })
        let agents = state.all
        return (facts.filter(\.isLocal) + facts.filter { !$0.isLocal }).map { fact in
            let mine = agents.filter { $0.hostID == fact.id }
            return DashboardMachine(
                id: fact.id, name: PairSheetModel.shown(fact.name), isLocal: fact.isLocal, state: MachineEntry.state(fact),
                glyph: fact.isLocal ? thisMac.glyph : .machine, kind: fact.isLocal ? thisMac.kind : nil,
                system: fact.isLocal ? thisMac.system : MachineEntry.system(fact.os), build: fact.build,
                workspaces: fact.workspaces == nil ? nil : workspaces(works[fact.id] ?? WorkState(), agents: mine),
                alive: mine.filter { $0.status == .running || $0.status.needsOwner }, canTakePhone: fact.canApprove,
                pingMs: roundTrip(fact), terminals: terminalReport(fact.id))
        }
    }

    /// The workspaces of `work` as the workspaces list orders them, each with its first chat and its most pressing
    /// state. A workspace that moved away lives on its other host: it is left out here, as A947 counts.
    @MainActor
    static func workspaces(_ work: WorkState, agents: [DashboardAgent]) -> [Workspace] {
        let moved = Set(work.workspaces.filter { $0.state == .moved }.map(\.workspaceID))
        let branches = Dictionary(work.workspaces.map { ($0.workspaceID, $0.branch) }, uniquingKeysWith: { first, _ in first })
        let rows = WorkspaceList.sections(WorkController.withoutChief(WorkController.active(work))).flatMap(\.projects).flatMap(\.rows)
        return rows.filter { !moved.contains($0.id) }.map { row in
            let own = agents.filter { $0.workspaceID == row.id }
            return Workspace(
                id: row.id, name: PairSheetModel.shown(row.name), branch: PairSheetModel.shown(branches[row.id] ?? ""),
                lead: own.first, status: pressing(own.map(\.status)))
        }
    }

    /// The state that matters most among `statuses`: a failure, then a question, then work, then what finished.
    static func pressing(_ statuses: [DashboardAgent.Status]) -> DashboardAgent.Status? {
        let order: [DashboardAgent.Status] = [.failed, .needsYou, .running, .done, .idle]
        return order.first { statuses.contains($0) }
    }
}

/// This Mac's memory and home volume, separate from a paired Mac's root volume report.
struct DashboardMachinesRoom: Equatable, Sendable {
    /// Bytes.
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var diskFree: UInt64
    var diskTotal: UInt64

    /// This Mac now: its memory as Activity Monitor counts "Memory Used" (the apps' memory, wired and compressed),
    /// its disk as the volume of the home folder has room for. Nil when the system answers neither.
    static func read() -> DashboardMachinesRoom? {
        let total = ProcessInfo.processInfo.physicalMemory
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let volume = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
            let free = volume.volumeAvailableCapacityForImportantUsage, let size = volume.volumeTotalCapacity, free >= 0, size > 0,
            let used = memoryInUse()
        else { return nil }
        return DashboardMachinesRoom(memoryUsed: used, memoryTotal: total, diskFree: UInt64(free), diskTotal: UInt64(size))
    }

    /// The memory in use, from the kernel's counts of pages: nil when the kernel does not answer.
    private static func memoryInUse() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(max(0, getpagesize()))
        let apps = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        return (apps + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    /// Memory in the Mac's own units (About This Mac's "24 GB"), disk in the Finder's (a thousand millions).
    static let gibibyte = 1_073_741_824.0
    static let gigabyte = 1_000_000_000.0

    /// "13 of 24 GB".
    var memoryText: String {
        "\(Int((Double(memoryUsed) / Self.gibibyte).rounded())) of \(Int((Double(memoryTotal) / Self.gibibyte).rounded())) GB"
    }

    /// "193 GB free".
    var diskText: String { "\(Int((Double(diskFree) / Self.gigabyte).rounded())) GB free" }

    var memoryShare: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) }
    var diskShare: Double { diskTotal == 0 ? 0 : 1 - Double(diskFree) / Double(diskTotal) }
}

/// The first Mac shown can change with the activity list, even without a click.
@MainActor
struct DashboardMachineActivity {
    private let id: String
    private let selected: @MainActor () -> String?
    private let forward: Int
    private let appGeneration: Int
    private let generation: Int?
    private let epoch: UInt32?
    private let record: HostRecord?

    init(_ id: String, model: DashboardModel, source: DashboardMachinesSource, selected: @escaping @MainActor () -> String?) {
        self.id = id
        self.selected = selected
        forward = model.forward
        appGeneration = model.appGeneration
        generation = source.app?.dashboardGeneration(id)
        epoch = source.app?.hosts[id]?.state.epoch
        record = source.app?.hosts[id]?.record
    }

    func includes(_ agent: DashboardAgent, in state: DashboardState, model: DashboardModel,
                  source: DashboardMachinesSource, facts: [AppModel.MachineFacts], hosts: [WorkHost]) -> Bool {
        guard id == agent.hostID, forward == model.forward, appGeneration == model.appGeneration else { return false }
        if !model.isFixture {
            guard let host = source.verifiedHost(id), let generation, source.app?.dashboardGeneration(id) == generation,
                  let epoch, host.state.epoch == epoch, host.record == record,
                  LiveMachineTarget.resolve(id, in: source.app)?.connection === host.connection else { return false }
        }
        guard let host = hosts.first(where: { $0.chip.id == id }),
              let record = host.work.workspaces.first(where: { $0.workspaceID == agent.workspaceID }),
              record.moveID.isEmpty, record.movedMs == 0, record.movedToHostID.isEmpty else { return false }
        let machines = DashboardMachine.make(facts: facts, hosts: hosts, state: state, thisMac: source.thisMac)
        let choice = selected()
        guard let shown = machines.first(where: { $0.id == choice }) ?? DashboardMachinesActions.firstShown(machines),
              shown.id == id, shown.state == .connected || shown.state == .runningHere,
              let workspace = shown.workspaces?.first(where: { $0.id == agent.workspaceID }) else { return false }
        return shown.siblings(in: workspace).contains { $0.id == agent.id }
    }
}

/// Where the page reads the hosts and what its actions do: the app's (A947's feed and the app's work), a test's, or
/// the fixture's sample.
@MainActor
final class DashboardMachinesSource: ObservableObject, MachineSleepSource {
    let facts: @MainActor () -> [AppModel.MachineFacts]
    let hosts: @MainActor () -> [WorkHost]
    let thisMac: MachinesThisMac
    /// This Mac's room now; nil where it is not read.
    let room: @MainActor () -> DashboardMachinesRoom?
    /// The "…" of a host's card: its chip menu under `anchor`, as A947's row opens it.
    let openMenu: @MainActor (_ hostID: String, _ anchor: NSView?) -> Void
    let canAddPhone: @MainActor () -> Bool
    let addPhone: @MainActor (_ anchor: NSView?) -> Void
    /// Nil where there is no "Add a machine…".
    let addMachine: (@MainActor () -> Void)?
    /// Selects a workspace of a host, as a click in the workspaces list does.
    let openWorkspace: @MainActor (_ hostID: String, _ workspaceID: String) -> Void
    /// A page shows the hosts (true) or no longer does: the feed reads them only meanwhile (card A951b).
    private let watchFeed: @MainActor (Bool) -> Void
    private(set) weak var app: AppModel?
    private(set) weak var owner: DashboardModel?
    lazy var load = DashboardMachineLoad()
    private(set) var sleepRows: [String: DashboardMachineSleep] = [:]
    private var viewers = 0
    private var pingChanges: AnyCancellable?
    // Compare values only to avoid redrawing on unrelated app renders.
    // A card always reads the connection again, never this array.
    private var previous: [Int?] = []
    private var previousTerminals: [DashboardMachineTerminals?] = []
    private var previousPhones: DashboardMachinePhones?
    private(set) var phoneVisit = UUID()

    func watch(_ visible: Bool) {
        watchFeed(visible)
        viewers = max(0, viewers + (visible ? 1 : -1))
        refreshSleep()
        guard viewers > 0, app != nil else {
            pingChanges = nil
            previous = []
            previousTerminals = []
            previousPhones = nil
            phoneVisit = UUID()
            load.refresh()
            return
        }
        if pingChanges == nil {
            pingChanges = NotificationCenter.default.publisher(for: Connection.roundTripChanged).sink { [weak self] note in
                guard let self, let connection = note.object as? Connection,
                      self.app?.hosts.values.contains(where: { !$0.record.isLocal && $0.connection === connection }) == true
                else { return }
                // A sample may have expired between renders. A new one with
                // the same number of milliseconds can make the time visible again.
                self.refreshMeasurements(newSample: true)
            }
        }
        refreshMeasurements()
    }

    private func refreshMeasurements(newSample: Bool = false) {
        guard viewers > 0 else { return }
        let machines = facts()
        let readings = machines.map { roundTrip($0) }
        let terminals = machines.map { terminalReport($0.id) }
        let phones = app == nil ? nil : DashboardMachinePhones(in: self)
        guard newSample || readings != previous || terminals != previousTerminals || phones != previousPhones else { return }
        if phones != previousPhones {
            phoneVisit = UUID()
            previousPhones = phones
        }
        previous = readings
        previousTerminals = terminals
        objectWillChange.send()
    }

    private func readyHost(_ fact: AppModel.MachineFacts) -> AppModel.Host? {
        guard viewers > 0, let app, owner == nil || owner?.registeredApp() === app else { return nil }
        return Self.readyHost(fact, in: app)
    }

    static func readyHost(_ fact: AppModel.MachineFacts, in app: AppModel) -> AppModel.Host? {
        guard !fact.failed, fact.connection == .ready, !fact.id.isEmpty,
              let host = app.hosts[fact.id], host.record.isLocal == fact.isLocal, host.record.name == fact.name,
              host.record.id.utf8.elementsEqual(fact.id.utf8), host.connectionState == .ready, host.failure == nil,
              fact.isLocal || (!host.welcomeHostID.isEmpty && host.record.firstHostID?.utf8.elementsEqual(host.welcomeHostID.utf8) == true),
              host.connection === app.chat.connection(fact.id), !app.keychainWaits.contains(where: { $0.id == fact.id })
        else { return nil }
        return host
    }

    func roundTrip(_ fact: AppModel.MachineFacts) -> Int? {
        fact.isLocal ? nil : readyHost(fact)?.connection.roundTripMilliseconds
    }

    /// An action belongs to this page, this app and exactly one current host.
    func verifiedHost(_ id: String) -> AppModel.Host? {
        guard let owner, owner.page == .machines, owner.artifacts == nil, !owner.isFixture, let app, !app.stopping,
              Self.kept[ObjectIdentifier(owner)]?.source === self,
              owner.registeredApp() === app else { return nil }
        if let window = owner.owner {
            guard window.work === app.work, let dashboard = window.dashboard,
                  dashboard.isInFront || dashboard.isInHome else { return nil }
        }
        let matches = facts().filter { $0.id == id }
        guard matches.count == 1, let fact = matches.first, fact.id.utf8.elementsEqual(id.utf8),
              let host = readyHost(fact), host.connection === app.work.connection(id),
              host.welcomeOS == fact.os, host.welcomeBuild == fact.build else { return nil }
        return host
    }

    func sleepHost(for row: DashboardMachineSleep) -> AppModel.Host? {
        guard sleepRows[row.id] === row else { return nil }
        return verifiedHost(row.id)
    }

    func refreshSleep() {
        guard owner != nil || !sleepRows.isEmpty else { return }
        var current: [String: DashboardMachineSleep] = [:]
        if viewers > 0, owner != nil {
            for fact in facts() where fact.os == "macos" {
                guard let host = verifiedHost(fact.id) else { continue }
                if let row = sleepRows[fact.id], row.matches(host) {
                    row.refreshRunning(on: host)
                    current[fact.id] = row
                } else {
                    current[fact.id] = DashboardMachineSleep(host: host, source: self)
                }
            }
        }
        let added = current.filter { sleepRows[$0.key] !== $0.value }
        guard !added.isEmpty || current.count != sleepRows.count else { return }
        for (id, row) in sleepRows where current[id] !== row { row.cancel() }
        sleepRows = current
        objectWillChange.send()
        for row in added.values { row.read() }
    }

    private var follow: AnyCancellable?
    /// Card A974. This Mac's room as last read: on the page's appearing and on its minute tick, never at each draw.
    @Published private(set) var roomNow: DashboardMachinesRoom?
    private var roomRead = false

    /// Reads this Mac's room again (the page shows, or its clock moved a minute); the page draws only on a change.
    func readRoom() {
        let now = room()
        roomRead = true
        if now != roomNow { roomNow = now }
    }

    /// The room last read; read once when none was.
    var cachedRoom: DashboardMachinesRoom? {
        if !roomRead { readRoom() }
        return roomNow
    }

    init(
        facts: @escaping @MainActor () -> [AppModel.MachineFacts], hosts: @escaping @MainActor () -> [WorkHost], thisMac: MachinesThisMac,
        room: @escaping @MainActor () -> DashboardMachinesRoom?, openMenu: @escaping @MainActor (String, NSView?) -> Void,
        canAddPhone: @escaping @MainActor () -> Bool, addPhone: @escaping @MainActor (NSView?) -> Void, addMachine: (@MainActor () -> Void)?,
        openWorkspace: @escaping @MainActor (String, String) -> Void, watch: @escaping @MainActor (Bool) -> Void = { _ in },
        changes: AnyPublisher<Void, Never>? = nil
    ) {
        self.facts = facts
        self.hosts = hosts
        self.thisMac = thisMac
        self.room = room
        self.openMenu = openMenu
        self.canAddPhone = canAddPhone
        self.addPhone = addPhone
        self.addMachine = addMachine
        self.openWorkspace = openWorkspace
        self.watchFeed = watch
        follow = changes?.sink { [weak self] in self?.objectWillChange.send() }
    }

    /// The app's: A947's feed of its hosts (read again at each change of the app while the page shows), its work,
    /// this Mac's room, and the chip menu's actions. `room` and `thisMac`: a test gives its own.
    static func app(_ app: AppModel, thisMac: MachinesThisMac = .current, room: @escaping @MainActor () -> DashboardMachinesRoom? = { .read() })
        -> DashboardMachinesSource
    {
        let feed = MachinesFeed.of(app)
        let source = DashboardMachinesSource(
            facts: { feed.facts }, hosts: { [weak app] in app?.work.hosts() ?? [] }, thisMac: thisMac, room: room,
            openMenu: { feed.openMenu(forHost: $0, under: $1) }, canAddPhone: { feed.canAddPhone }, addPhone: { feed.addPhone(under: $0) },
            addMachine: { feed.addMachine() }, openWorkspace: { [weak app] hostID, workspaceID in app?.work.show(workspaceID: workspaceID, onHost: hostID) },
            watch: { feed.watch($0) }, changes: feed.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        source.app = app
        // A replaced connection can have exactly the same published machine facts.
        app.followChanges { [weak source] in
            source?.refreshMeasurements()
            source?.refreshSleep()
            source?.load.refresh()
        }
        return source
    }

    /// The fixture's: its window's hosts, each connected as the fixture's sample is, its host "this" (fixture.json)
    /// being this Mac. Its "…" and its buttons are drawn and do nothing: the fixture has no app.
    static func sample(work: WorkController) -> DashboardMachinesSource {
        DashboardMachinesSource(
            facts: { [weak work] in
                (work?.hosts() ?? []).map { host in
                    let local = host.chip.id == sampleThisMac
                    return AppModel.MachineFacts(
                        id: host.chip.id, name: host.chip.name, isLocal: local, connection: .ready, reason: "", failed: false,
                        build: local ? "dev" : sampleBuild, os: "macos",
                        workspaces: WorkController.active(host.work).workspaces.filter { $0.state != .moved }.count, canApprove: !local)
                }
            },
            hosts: { [weak work] in work?.hosts() ?? [] }, thisMac: .current, room: { .read() }, openMenu: { _, _ in }, canAddPhone: { true },
            addPhone: { _ in }, addMachine: {},
            openWorkspace: { [weak work] hostID, workspaceID in work?.show(workspaceID: workspaceID, onHost: hostID) })
    }

    /// The fixture's host that is this Mac, and the build its other host says (`fixture.json`'s sample).
    static let sampleThisMac = "this"
    static let sampleBuild = "0a0e1d32ab12"

    // Which source a Dashboard reads.

    private struct Kept {
        weak var model: DashboardModel?
        let source: DashboardMachinesSource
    }

    private static var kept: [ObjectIdentifier: Kept] = [:]

    /// A test's source for `model`'s page.
    static func register(_ source: DashboardMachinesSource, for model: DashboardModel) {
        kept = kept.filter { $0.value.model != nil }
        if let app = source.app, model.registeredApp() === app { source.owner = model }
        kept[ObjectIdentifier(model)] = Kept(model: model, source: source)
    }

    /// The source of `model`'s page: the one registered for it; else, for the window whose Dashboard it is, the
    /// app's when that window is the real app's (`DashboardModel.registeredApp`); else the fixture's sample, only
    /// where the model says it is the fixture's (card A974). Nil until then (the page says "Not connected yet"),
    /// and that nil is never kept: the app may come later.
    static func of(_ model: DashboardModel) -> DashboardMachinesSource? {
        if let kept = kept[ObjectIdentifier(model)], kept.model === model { return kept.source }
        let owner = NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === model }
        guard let work = owner?.work else { return nil }
        let source: DashboardMachinesSource
        if let app = model.registeredApp(), app.work === work {
            source = .app(app)
        } else if model.isFixture {
            source = .sample(work: work)
        } else {
            return nil
        }
        register(source, for: model)
        return source
    }
}
