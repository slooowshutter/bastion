import BastionKit
import SwiftUI

// Card A3000 (CONTRACTS-30.md 10.1 point 4 and section 11), written for the
// two screen cards of the iPhone. The Chief tab has a stack of its own in
// `PhoneLiveRoot`: a thread or a plan opens over it (`PhoneChiefRoute`). Any
// screen of the app asks the root for Chief through the environment
// (`\.phoneChief`), as a view of the Mac asks its window (`ChiefActions`): so
// the strip of a chat and "Needs you" open a plan without knowing the root.
// Until its card, a screen of Chief is `PhoneChiefStub`.

/// A screen over the Chief tab, on one paired Mac.
enum PhoneChiefRoute: Hashable, Sendable {
    /// A thread of Chief: a chat of Chief's workspace (card A3011).
    case thread(recordID: String, chatID: String)
    /// A plan (card A3012).
    case plan(recordID: String, planID: String)

    /// The screen that this route shows.
    var screen: PhoneScreen {
        switch self {
        case .thread: .chiefThread
        case .plan: .plan
        }
    }

    var recordID: String {
        switch self {
        case .thread(let recordID, _), .plan(let recordID, _): recordID
        }
    }
}

/// What a screen asks of the root about Chief. `PhoneLiveRoot` wires it; a
/// screen drawn alone (a picture, a test) gets the empty one.
struct PhoneChiefActions: Sendable {
    /// Brings the Chief tab forward, on what it shows.
    var showChief: @MainActor @Sendable () -> Void = {}
    /// Opens a thread over the Chief tab, which comes forward.
    var showThread: @MainActor @Sendable (_ recordID: String, _ chatID: String) -> Void = { _, _ in }
    /// Opens a plan over the Chief tab, which comes forward.
    var showPlan: @MainActor @Sendable (_ recordID: String, _ planID: String) -> Void = { _, _ in }
}

private struct PhoneChiefActionsKey: EnvironmentKey {
    static let defaultValue = PhoneChiefActions()
}

extension EnvironmentValues {
    /// The way to Chief's tab, to a thread and to a plan, from any screen.
    var phoneChief: PhoneChiefActions {
        get { self[PhoneChiefActionsKey.self] }
        set { self[PhoneChiefActionsKey.self] = newValue }
    }
}

extension PhoneTheme {
    /// Chief's mark, and the stub of a screen of Chief.
    enum Chief {
        /// The mark in the tab bar: as wide as an icon there.
        static let tabMark: CGFloat = 20
        /// The mark of a stub, and the space under it.
        static let stubMark: CGFloat = 36
        static let stubGap: CGFloat = 16
        static let stubTitleSize: CGFloat = 20
        static let stubLineGap: CGFloat = 8
    }
}

/// Chief's mark at a size that follows the text size, still in a picture.
struct PhoneChiefMark: View {
    var size: CGFloat
    var color: Color = PhoneTheme.Color.accent
    var working = false
    var outlined = false

    @Environment(\.dynamicTypeSize) private var setting
    @Environment(\.phoneStillPicture) private var still

    var body: some View {
        ChiefMark(color: color, size: size * PhoneTheme.factor(setting), working: working, outlined: outlined)
            // A picture is the same at each run: the twinkle stands at one moment.
            .environment(\.chiefMarkTime, still ? ChiefMark.pictureTime : nil)
    }
}

/// What a screen of Chief shows until its card builds it: the mark,
/// "Chief (card A30xx)" and what comes there. `back` gives it a head with
/// the way back, as a screen over a tab has.
struct PhoneChiefStub: View {
    /// The card that builds the screen: "A3011".
    let card: String
    /// What the screen will hold.
    let words: String
    var back: (@MainActor @Sendable () -> Void)?

    /// "Chief (card A3011)".
    static func title(_ card: String) -> String { "Chief (card \(card))" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if let back { PhoneBackButton(action: { back() }) }
                Text("Chief")
                    .phoneFont(PhoneTheme.Head.titleSize, .semibold)
                    .foregroundStyle(PhoneTheme.Color.text)
                    .padding(.leading, back == nil ? PhoneTheme.Metric.side : 0)
                Spacer(minLength: 0)
            }
            .frame(minHeight: PhoneTheme.Head.height)
            PhoneHairline()
            // A scroll view, as every screen of the app: the words wrap at the width of the phone at any text size.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PhoneChiefMark(size: PhoneTheme.Chief.stubMark)
                    Text(Self.title(card))
                        .phoneFont(PhoneTheme.Chief.stubTitleSize, .semibold)
                        .foregroundStyle(PhoneTheme.Color.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, PhoneTheme.Chief.stubGap)
                        .accessibilityIdentifier("chief.stub.\(card).title")
                    Text(words)
                        .phoneFont(PhoneTheme.Workspaces.detailSize)
                        .foregroundStyle(PhoneTheme.Color.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, PhoneTheme.Chief.stubLineGap)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, PhoneTheme.Workspaces.groupTopFirst)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chief.stub.\(card)")
    }
}
