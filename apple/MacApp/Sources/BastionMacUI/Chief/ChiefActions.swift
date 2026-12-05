import AppKit
import BastionKit

// Card A3000 (CONTRACTS-30.md 10.1 point 4), written for the six screen cards
// of part 30. Chief has a place of its own (10.2, card A3001) and its plans
// have a page of the Dashboard (10.5, card A3004). A view asks for either
// through the responder chain, as it asks for Home (`HomeActions`): it calls
// `tryToPerform(_:with:)` with one of these selectors, which walks up to the
// window's controller. So the Sidebar, the strip of a chat, "Needs you" and
// the command bar know neither the place nor the page.

/// What a view asks of its window about Chief. `DockWindowController` answers.
@MainActor
@objc protocol ChiefActions {
    /// Shows Chief's place, or brings it forward (card A3001).
    func showChief(_ sender: Any?)
    /// Shows a plan on the Dashboard's page "Plans" (card A3004). The plan's
    /// ID is the represented object of the sender (`ChiefPlanSender`, a menu
    /// item); a sender that names no plan shows the page as it is.
    func showPlan(_ sender: Any?)
}

/// The sender of `showPlan` for a view that is no menu item: it carries the
/// plan's ID as its represented object.
final class ChiefPlanSender: NSObject {
    @objc let representedObject: Any?

    init(planID: String) {
        representedObject = planID
    }
}

/// How a view sends the two selectors, and how the window reads them.
@MainActor
enum ChiefAsk {
    /// Asks the window of `view` for Chief's place.
    static func showChief(from view: NSView?) {
        start(of: view)?.tryToPerform(#selector(ChiefActions.showChief(_:)), with: view)
    }

    /// Asks the window of `view` for the plan `planID`.
    static func showPlan(_ planID: String, from view: NSView?) {
        start(of: view)?.tryToPerform(#selector(ChiefActions.showPlan(_:)), with: ChiefPlanSender(planID: planID))
    }

    /// The plan that the sender of `showPlan` names: the represented object
    /// of a `ChiefPlanSender`, a menu item or a cell, or the sender itself
    /// when it is the ID. `nil`: it names none.
    static func planID(of sender: Any?) -> String? {
        let named: Any? =
            switch sender {
            case let sender as ChiefPlanSender: sender.representedObject
            case let item as NSMenuItem: item.representedObject
            case let cell as NSCell: cell.representedObject
            case let control as NSControl: control.cell?.representedObject
            default: sender
            }
        guard let id = named as? String, !id.isEmpty else { return nil }
        return id
    }

    /// Where the walk up starts: the view, or the content of its window for
    /// a view that SwiftUI hosts and that is not in the chain itself.
    private static func start(of view: NSView?) -> NSResponder? {
        view?.window?.contentView ?? view
    }
}

extension DockWindowController {
    /// Sends one of the nine commands of part 30 (CONTRACTS-30.md 2.3) to a
    /// host of this window; `done` gets its answer on the main actor. In the
    /// fixture with Chief's sample (`attachChiefSample`) the sample's host
    /// answers at once, and the window draws again. Else the command goes
    /// through the connection of the host, as the commands of a Dashboard
    /// page do (`DashboardCommands.send`).
    func sendChief(_ command: BNCommand.OneOf_Body, toHost hostID: String, done: @escaping @MainActor (DashboardCommands.Answer) -> Void) {
        if let answer = chiefSample?.answer(command, onHost: hostID) { return done(answer) }
        DashboardCommands.send(command, on: work?.connection(hostID), done: done)
    }
}
