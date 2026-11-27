import PitwallKit

// Fix wave "mac" (25 Nov 2026). What the app gives each controller of its
// window: the work, chat, review and archive controllers had the same
// closures, wired one by one in `AppModel`. `AppModel.join` wires them in
// one place; a test still sets any of them on its own controller.

/// A controller of the window that reads the hosts and tells the app.
@MainActor
protocol AppPart: AnyObject {
    /// The hosts in their order, with their work.
    var hosts: @MainActor () -> [WorkHost] { get set }
    /// The connection to a host. `nil`: there is none.
    var connection: @MainActor (String) -> Connection? { get set }
    /// Called after a change that the window shows: the app draws again.
    var changed: @MainActor () -> Void { get set }
    /// A notice for the owner.
    var notice: @MainActor (String) -> Void { get set }
    /// One host, by its record ID. `nil`: no such host.
    func workHost(_ hostID: String) -> WorkHost?
}

extension AppPart {
    func workHost(_ hostID: String) -> WorkHost? {
        hosts().first { $0.chip.id == hostID }
    }

    /// The work of one host. `nil`: no such host.
    func work(ofHost hostID: String) -> WorkState? { workHost(hostID)?.work }

    /// The chip of one host. `nil`: no such host.
    func chip(ofHost hostID: String) -> HostChip? { workHost(hostID)?.chip }
}

/// A controller that follows the selected workspace and has sheets of its
/// own, which a sheet of another controller holds back.
@MainActor
protocol SelectionPart: AppPart {
    /// The selected workspace.
    var selection: @MainActor () -> WorkSelection? { get set }
    /// True while a sheet of another controller is over the window.
    var otherSheetIsOpen: @MainActor () -> Bool { get set }
    /// The name of the record whose `Welcome.host_id` is `hostID`: where a
    /// workspace moves or moved. `nil`: no record has it.
    var nameOfHostID: @MainActor (_ hostID: String) -> String? { get set }
}

extension SelectionPart {
    /// Why a workspace takes nothing from the app: it moves or moved
    /// (`WorkspaceHeader.movedReason`). `nil`: it does neither.
    func movedReason(ofWorkspace workspaceID: String, onHost hostID: String) -> String? {
        guard let workspace = work(ofHost: hostID)?.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return nil }
        return WorkspaceHeader.movedReason(workspace, nameOfHostID: nameOfHostID)
    }
}

extension WorkController: AppPart {}
extension ChatController: SelectionPart {}
extension ReviewController: SelectionPart {}
extension ArchiveController: SelectionPart {}
