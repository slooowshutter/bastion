import AppKit
import BastionKit

// Card A940. The tab "Get started" on the fixture's dock window, for the
// pictures (`BastionApp --fixture --get-started <step>`): the tab alone in
// the window, as the first start shows it, on sample facts. Its buttons move
// through the steps; nothing runs, nothing is asked of a host.

extension DockWindowController {
    /// The tab in the chats' group, its group filling the window. `step`:
    /// "welcome" (the default), "machine", "tools" (one tool of each state),
    /// "ready" (every tool ready), "project" or "done" (a project added, the
    /// tour's line).
    public func showGetStartedSample(_ step: String?) {
        let sample = GetStartedSampleHolder(model: GetStartedSample.model(step ?? "welcome"))
        GetStartedSampleHolder.kept = sample
        let panel = DockPanel(id: GetStartedController.panelID, title: GetStartedText.tabTitle, isWork: true, view: sample.view)
        dock.register(panel)
        // The first start of the web's picture: one tab, no workspace yet, so
        // the title bar says only the app's name and holds no pull request.
        dock.use(DockLayout.standard(left: [], middle: [panel.id], right: [], bottom: []))
        root.show(title: "Bastion", branch: "", isBranch: false)
        root.setHeaderRight(nil, width: 0)
    }

    /// Card A962. "Start the tour" of the sample tab plays the tour on this window, from the tab's hand-off.
    public func playTourFromGetStartedSample(_ play: @escaping @MainActor () -> Void) {
        GetStartedSampleHolder.kept?.onStartTour = play
    }
}

/// The sample's view and its model, kept for the life of the fixture.
@MainActor
final class GetStartedSampleHolder: NSObject {
    static var kept: GetStartedSampleHolder?
    let view = GetStartedView()
    private var model: GetStartedModel
    /// Card A962. "Start the tour" of the sample: the tour plays on the fixture's window.
    var onStartTour: (@MainActor () -> Void)? {
        didSet { view.tourIsBuilt = onStartTour != nil }
    }

    init(model: GetStartedModel) {
        self.model = model
        super.init()
        view.show(model)
        view.onAction = { [weak self] action in self?.act(action) }
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: nil)
    }

    @objc private func styleChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.view.applyColors() }
        }
    }

    private func act(_ action: GetStartedAction) {
        switch action {
        case .next: model.next()
        case .skip: model.skip()
        case .back: model.back()
        case .open(let step): model.open(step)
        case .choose(let id): model.choose(id)
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .startTour:
            onStartTour?()
            return
        case .addMachine, .logIn, .checkAgain, .openFolder, .clone, .skipTour: return
        }
        view.show(model)
    }
}

/// The sample facts of each step. Sample names only.
@MainActor
enum GetStartedSample {
    static func model(_ step: String) -> GetStartedModel {
        var facts = GetStartedFacts()
        facts.loaded = true
        facts.machines = [GetStartedFacts.Machine(id: "host-this", name: "This Mac", isLocal: true, isReady: true)]
        facts.tools = [.claude: .ready(detail: "Found on This Mac"), .codex: .signedOut, .gh: .missing(install: GetStartedToolID.gh.install)]
        facts.toolVersions = [.claude: "2.1.322", .codex: "0.58.0"]
        var progress = GetStartedProgress()
        switch step {
        case "machine":
            progress.started = true
            progress.current = .machine
        case "tools":
            progress.started = true
            progress.current = .tools
        case "ready":
            progress.started = true
            progress.current = .tools
            facts.tools = [.claude: .ready(detail: "Found on This Mac"), .codex: .ready(detail: "Logged in"), .gh: .ready(detail: "Logged in, bastion-dev")]
            facts.toolVersions[.gh] = "2.83.0"
        case "project":
            progress.started = true
            progress.current = .project
            facts.tools = [.claude: .ready(detail: "Found on This Mac"), .codex: .ready(detail: "Logged in"), .gh: .ready(detail: "Logged in, bastion-dev")]
        case "done":
            progress.started = true
            progress.current = nil
            facts.tools = [.claude: .ready(detail: "Found on This Mac"), .codex: .ready(detail: "Logged in"), .gh: .ready(detail: "Logged in, bastion-dev")]
            facts.projects = [GetStartedFacts.Project(name: "fitfight", folder: "fitfight", origin: "github.com/owner/fitfight")]
        default:
            break
        }
        return GetStartedModel(facts: facts, progress: progress)
    }
}
