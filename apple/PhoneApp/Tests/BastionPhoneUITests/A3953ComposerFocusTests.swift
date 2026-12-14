#if os(macOS)
import SwiftUI
import Testing

@testable import BastionPhoneUI

private struct A3953Screen: View {
    @Environment(\.phoneDrawerVisible) private var covered
    let received: (Bool) -> Void

    var body: some View {
        Color.clear.onChange(of: covered, initial: true) { received(covered) }
    }
}

@MainActor @Test func a3953_screenReceivesOnlyCommittedDrawerRailAndCommandPresentations() {
    func check(open: Bool = false, rail: Bool? = nil, commands: Bool = false, sheet: Bool = false, covered: Bool) {
        var received: Bool?
        let shell = PhoneDrawerShell(
            open: .constant(open),
            commands: commands ? PhoneCommandOverlay(values: PhoneDrawerValues(), actions: PhoneDrawerActions(), cancel: {}) : nil,
            rail: rail.map { PhoneRail(shown: $0, place: .dashboard, projects: [], needs: 0, pick: { _ in }, close: {}) },
            presentingSheet: sheet
        ) {
            A3953Screen { received = $0 }
        } drawer: {
            Color.clear
        }
        let (window, _) = PhoneSnapshot.laidOutView(of: shell, dynamicTypeSize: .large)
        defer { window.orderOut(nil) }
        #expect(received == covered)
    }
    check(covered: false)
    check(open: true, covered: true)
    check(rail: false, covered: false)
    check(rail: true, covered: true)
    check(commands: true, covered: true)
    check(sheet: true, covered: true)
}
#endif
