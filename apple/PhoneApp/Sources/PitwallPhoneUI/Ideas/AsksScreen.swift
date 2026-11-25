import PitwallKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.Talks

// Card A1803 (CONTRACTS-18.md 7). The third page of the Ideas tab: every
// Build it, from a post of X or an idea, newest first, with its project, its
// agent, when, and its state; a tap on a started one opens its workspace.
// The lead's stub: A1803 builds it.

struct AsksScreen: View {
    var body: some View {
        Text("Asks")
            .phoneFont(T.switchSize, .medium)
            .foregroundStyle(C.mute)
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
            .accessibilityIdentifier("ideas.asks")
    }
}
