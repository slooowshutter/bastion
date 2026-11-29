import BastionKit

// Card A1702 (CONTRACTS-17.md 2.4). The fixture's machine that needs an
// update: a Mac mini whose engine answered "update required", in the menu
// of the status bar's machine item (`--fixture --machines-menu`), under
// A3101's Home Mac, this Mac and Work Mac.

extension Fixture {
    /// The Mac mini of the Machines menu: too old for this Mac, as the "+" menu words it.
    @MainActor
    static var a1702NeedsUpdate: AppStatusState.Machine {
        AppStatusState.Machine(id: "mini", name: "Mac mini", state: .needsUpdate(MachineEntry.olderHostLine("Mac mini")))
    }
}
