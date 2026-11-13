import AppKit
import PitwallKit

// Card A35 (lead). The usage sheet joined to a host: what it asks
// (`usage_query` and `limit_history`, CONTRACTS-6.md section 10) and the
// model that the sheet of card A32b draws. The numbers are `UsageBoard`
// (card A32a).
//
// The view of card A32b is not merged yet: `AppModel.usageIsBuilt` is
// false, the menu item "Usage" is off, and `open` does nothing. The data
// path below is whole and tested; when A32b merges, the flag turns and the
// sheet shows.

@MainActor
public final class UsageController {
    private let shell: FocusShellView

    /// The host that the sheet asks, with its connection. `nil`: none.
    var host: @MainActor () -> (id: String, connection: Connection)? = { nil }
    /// The names of the workspaces, organizations and chats of that host, by ID.
    var names: @MainActor (_ hostID: String) -> [String: String] = { _ in [:] }
    /// A click on a turn: show its chat.
    var openChat: @MainActor (_ chatID: String) -> Void = { _ in }
    var changed: @MainActor () -> Void = {}
    public var now: @MainActor () -> Date = { Date() }
    public var timeZone = TimeZone.current

    /// What the sheet shows. `nil`: it is closed.
    public private(set) var model: UsageSheetModel?
    /// Grows with each ask: an older answer changes nothing.
    private var asked = 0
    private var overlay: SheetOverlay?

    public init(shell: FocusShellView) {
        self.shell = shell
    }

    public var hasSheet: Bool { model != nil }

    /// The menu item "Usage". Nothing while the view is not built.
    public func open() {
        guard AppModel.usageIsBuilt, model == nil else { return }
        model = UsageSheetModel()
        load()
        changed()
    }

    public func send(_ action: UsageSheetAction) {
        guard var next = model else { return }
        switch action {
        case .selectView(let view): next.view = view
        case .selectSplit(let split): next.split = split
        case .selectGrain(let grain): next.grain = grain
        case .selectRange(let range): next.range = range
        case .selectGridSource(let source):
            // The same answers, counted another way: nothing is asked.
            model?.gridSource = source
            render()
            return
        case .openChat(let chatID):
            model = nil
            changed()
            openChat(chatID)
            return
        case .close:
            model = nil
            changed()
            return
        }
        model = next
        load()
        render()
    }

    /// Asks the host for what the view of the model needs.
    private func load() {
        guard let wanted = model else { return }
        asked += 1
        let mine = asked
        guard let host = host() else {
            model?.isLoading = false
            model?.error = "No host is connected."
            return
        }
        model?.isLoading = true
        model?.error = ""
        let names = names(host.id)
        let (now, timeZone) = (now(), timeZone)
        Task {
            let answer = await Self.load(wanted, now: now, timeZone: timeZone, names: names, connection: host.connection)
            guard mine == self.asked, self.model != nil else { return }
            // What the owner picked while the host worked stays.
            var next = answer
            next.gridSource = self.model?.gridSource ?? answer.gridSource
            self.model = next
            self.render()
        }
    }

    /// The model of a view with the answers of a host: the rows of
    /// `usage_query` for the keys of `UsageBoard.groupBy`, and the samples
    /// of `limit_history` for the views that `UsageBoard.needsLimits`
    /// names, both for the span that ends at `now`.
    public static func load(_ wanted: UsageSheetModel, now: Date, timeZone: TimeZone, names: [String: String], connection: Connection) async -> UsageSheetModel {
        var model = wanted
        model.toMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        model.fromMs = model.toMs > wanted.range.milliseconds ? model.toMs - wanted.range.milliseconds : 0
        model.utcOffsetMinutes = timeZone.secondsFromGMT(for: now) / 60
        model.names = names
        model.rows = []
        model.points = []
        model.cut = false
        model.error = ""
        do {
            let keys = UsageBoard.groupBy(view: wanted.view, split: wanted.split, grain: wanted.grain)
            if !keys.isEmpty {
                let report = try await connection.usageQuery(fromMs: model.fromMs, toMs: model.toMs, groupBy: keys, utcOffsetMinutes: model.utcOffsetMinutes)
                model.rows = report.rows.map(UsageRowValue.init)
                model.cut = report.cut
            }
            if UsageBoard.needsLimits(wanted.view) {
                let samples = try await connection.limitHistory(fromMs: model.fromMs, toMs: model.toMs)
                model.points = samples.samples.map(LimitPoint.init)
                model.cut = model.cut || samples.cut
            }
        } catch let error as CommandError {
            model.error = error.message
        } catch {
            model.error = "\(error)"
        }
        model.isLoading = false
        return model
    }

    /// Puts the sheet into the shell, as the state says now.
    public func render() {
        guard AppModel.usageIsBuilt, let model else {
            if overlay != nil {
                overlay = nil
                shell.setSheet(nil)
            }
            return
        }
        if let sheet = overlay?.content as? UsageSheet {
            if sheet.model != model { sheet.model = model }
            return
        }
        let sheet = UsageSheet(model: model)
        sheet.onAction = { [weak self] action in self?.send(action) }
        let view = SheetOverlay(content: sheet, size: Theme.Usage.size)
        view.onCancel = { [weak self] in self?.send(.close) }
        overlay = view
        shell.setSheet(view)
        shell.window?.makeFirstResponder(view)
    }
}
