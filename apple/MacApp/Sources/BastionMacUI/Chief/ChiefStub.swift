import BastionKit
import SwiftUI

// Card A3000. What a screen of Chief shows until its card builds it: Chief's
// mark, "Chief (card A30xx)" and one line on what comes there. Each screen
// card of part 30 puts its own view in the place of one of these, and the
// last one removes this file.

/// The IDs that the tests and the pictures find a stub by.
enum ChiefStubID {
    static func stub(_ card: String) -> String { "chief.stub.\(card)" }
    static func title(_ card: String) -> String { "chief.stub.\(card).title" }
}

struct ChiefStub: View {
    /// The card that builds the screen: "A3001".
    let card: String
    /// What the screen will hold, in one sentence.
    let words: String
    let tokens: StyleTokens

    /// "Chief (card A3001)".
    static func title(_ card: String) -> String { "Chief (card \(card))" }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ChiefMark(color: Color(tokens.accent), size: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(card))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(tokens.text))
                    .accessibilityIdentifier(ChiefStubID.title(card))
                Text(words)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(tokens.text, alpha: 0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ChiefStubID.stub(card))
    }
}
