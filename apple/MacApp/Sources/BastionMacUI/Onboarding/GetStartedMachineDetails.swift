import AppKit
import BastionKit

/// The details read belongs to this visit to setup. The Mac may also be
/// selected in Settings or on the dashboard, each with its own reading.
@MainActor
final class GetStartedMachineDetails: FlippedView, GSSized {
    private weak var setup: GetStartedController?
    private let machine: GetStartedFacts.Machine
    private var content = GSGroup([])

    init(_ machine: GetStartedFacts.Machine, setup: GetStartedController) {
        self.setup = setup
        self.machine = machine
        super.init(frame: .zero)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func refresh() {
        content.removeFromSuperview()
        guard let setup else { return }
        let name = PairSheetModel.shown(machine.name)
        let load = setup.machineDetails
        let state = load.detailsState(for: machine.id)
        var title = "Check Mac details"
        var note = "Hardware, macOS and power"
        var warning = false
        switch state {
        case .unavailable: note = "Connect to a verified Mac to check its details."
        case .unsupported: note = "Mac details need a Mac with a recent Bastion engine."
        case .closed: break
        case .reading: title = "Checking…"
        case .failed(let reason):
            title = "Retry"
            note = reason
            warning = true
        case .report(let facts):
            title = "Refresh"
            let time = facts.measured.formatted(date: .abbreviated, time: .shortened)
            var lines = [facts.hardware, facts.system, facts.engine.map { "Engine \($0)" }, facts.power].compactMap { $0 }
            if !machine.isLocal, let ms = setup.selectedMachineHost?.connection.roundTripMilliseconds {
                lines.append("Round trip · \(ms) ms")
            }
            lines.append("Measured \(time) local time")
            note = lines.joined(separator: "\n")
            warning = facts.onBattery == true
        }
        let heading = gsParagraph(name, 13.5, color: GS.text, line: 20, weight: .medium)
        let detail = gsParagraph(note, 12.5, color: warning ? GS.warm : GS.mute, line: 18)
        detail.identifier = NSUserInterfaceItemIdentifier("getStarted.details.report")
        detail.setAccessibilityLabel(note)
        let button = GSButton(title, kind: .secondary, size: .small, id: "getStarted.details")
        button.isOff = state == .unavailable || state == .unsupported || state == .reading
        button.setAccessibilityLabel("\(title) for \(name)")
        button.onPress = { [weak self, weak button, weak load] in
            guard let self, let button, let load, !button.isOff, let window, window === button.window,
                  !button.isHiddenOrHasHiddenAncestor, button.isDescendant(of: content),
                  self.setup?.model.chosen == machine, self.setup?.machineDetails === load else { return }
            load.readDetails(machine.id, visit: load.detailsVisit)
        }
        content = GSGroup([GSRow(lead: nil, words: [heading, detail], trail: button)])
        addSubview(content)
        needsLayout = true
        superview?.needsLayout = true
    }

    func height(forWidth width: CGFloat) -> CGFloat { content.height(forWidth: width) }

    override func layout() {
        super.layout()
        content.frame = bounds
    }
}
