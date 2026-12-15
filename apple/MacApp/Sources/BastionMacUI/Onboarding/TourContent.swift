import Foundation

// Card A962. Every word of the one-minute tour, as the web's draft has them
// (testing-ui/app/onboarding/tour/content.ts, card A950). The voice and the
// chapter names are the landing page's, so the site and the app tell one
// story. The tour itself is `TourController`.

/// One step of the tour: the landing chapter it tells, its title and its one
/// sentence, and what the card says while the step waits on something.
public struct TourStep: Equatable, Sendable {
    public let id: TourStepID
    /// The landing page's own name of the chapter ("Approvals", "Review").
    public let chapter: String
    public let title: String
    public let body: String
    /// Said in place of Next while the step waits on its thing.
    public let wait: String?
}

/// The six steps, in their order.
public enum TourStepID: Int, CaseIterable, Sendable {
    case chat, changes, terminal, editor, palette, layout

    /// The number the card and `--tour` give it, from 1.
    public var number: Int { rawValue + 1 }

    /// The step of `--tour <n>` and of the picker: 1 to 6.
    public init?(number: Int) {
        self.init(rawValue: number - 1)
    }
}

public enum TourText {
    public static let steps: [TourStep] = [
        TourStep(
            id: .chat, chapter: "Approvals", title: "Nothing runs until you say Allow.",
            body: "When an agent wants to run a command, it asks first. One click, and it runs on Home Mac.", wait: "Starting it on Home Mac"),
        TourStep(
            id: .changes, chapter: "Review", title: "Read all Changes before you merge.",
            body: "The diff of the branch sits beside the chat: every file the agent touched, with its lines added and removed.", wait: nil),
        TourStep(
            id: .terminal, chapter: "Machines", title: "Your Macs are the cloud.",
            body: "The tests run on Home Mac, the Mac that stays awake. Every terminal says which Mac it is on.", wait: "Running on Home Mac"),
        TourStep(
            id: .editor, chapter: "Editor", title: "A real editor, one click from the chat.",
            body: "Click a line of the diff and the file opens there, as a tab beside the chat.", wait: nil),
        TourStep(
            id: .palette, chapter: "Command bar", title: "Everything is one ⌘P away.",
            body: "A few letters find a file. Type > to run a command or change any setting.", wait: nil),
        TourStep(
            id: .layout, chapter: "Layout", title: "This window is yours now.",
            body: "Every panel is a tab: drag it anywhere, or double-click it to give it the whole window. “Reset the layout” brings this one back.",
            wait: nil),
    ]

    public static func step(_ id: TourStepID) -> TourStep { steps[id.rawValue] }

    /// Step 1's wait after a Deny, in place of "Starting it on Home Mac": nothing starts.
    public static let denied = "Telling the agent no"
    public static let skip = "Skip the tour"
    public static let next = "Next"
    public static let start = "Start your first agent"
    public static let again = "Play the tour again"
    /// Help's item and the Dev menu's.
    public static let menuItem = "Play the Tour"
    public static func of(_ at: Int, _ count: Int) -> String { "\(at) of \(count)" }
    /// Under the end's buttons: where the first agent starts.
    public static func destination(project: String, mac: String?) -> String {
        mac.map { "It starts in \(project), on \($0)." } ?? "It starts in \(project)."
    }
    static func reviewWorkspace(project: String, mac: String?) -> String {
        let whereToStart = mac.map { "\(project) on \($0)" } ?? project
        return "Review a new workspace in \(whereToStart)."
    }
    /// The word the command bar is given, and the file it finds.
    public static let search = "standings"
    /// The command typed in the terminal: the one the agent ran.
    public static let command = "npm test -- lib/scoring"
}
