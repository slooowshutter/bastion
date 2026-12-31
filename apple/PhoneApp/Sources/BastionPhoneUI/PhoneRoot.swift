import Observation
import BastionKit
import SwiftUI
import os

#if os(macOS)
import AppKit
#endif

#if os(iOS)
import UIKit
#endif

/// The log of the root. Never a key, a code, a link or the text of a chat.
private let rootLog = Logger(subsystem: "com.marclamy.bastion", category: "root")

/// The three main screens of the phone (card A701).
public enum PhoneScreen: String, CaseIterable, Sendable {
    /// Every workspace with the state of its agent.
    case workspaces
    /// One chat, with an approval that waits.
    case chat
    /// Card A1901: the same chat while its agent retries a request at an
    /// overloaded Anthropic.
    case chatRetry = "chat-retry"
    /// A chat whose thoughts and tool calls are pills of steps: one closed,
    /// one that still works.
    case chatSteps = "chat-steps"
    /// The pill open, with the output of a run shown.
    case chatStepsOpen = "chat-steps-open"
    /// That output pushed full screen.
    case stepDetail = "step-detail"
    /// One terminal of a workspace.
    case terminal
    /// The Drawer design (1 Dec 2026): the drawer open beside the chat.
    case drawer
    /// The Dashboard, the first screen when no chat was open.
    case home
    /// The sheet of a workspace's chats, from the title of the chat.
    case chats
    /// Card A1001: the Ideas tab with its ideas.
    case ideas
    /// The Ideas tab before the first idea.
    case ideasEmpty = "ideas-empty"
    /// The Ideas tab while a talk runs.
    case ideasTalking = "ideas-talking"
    /// One idea, with the transcript of its talk.
    case idea
    /// Card A1101: the Talks page of the Ideas tab.
    case ideasTalks = "ideas-talks"
    /// The Ideas tab while its host cannot be reached: Talk dimmed, the
    /// lists not up to date.
    case ideasOffline = "ideas-offline"
    /// One talk with two parts.
    case talk
    /// The Voice sheet over the Ideas tab.
    case voice
    /// Card A1501 (CONTRACTS-15.md 4.1): the editor of a new idea.
    case editorNew = "editor-new"
    /// The editor of an idea with three photos and a link.
    case editorPhotos = "editor-photos"
    /// The screen of an idea with photos and a link (4.4).
    case ideaPhotos = "idea-photos"
    /// A photo of an idea full screen (4.4).
    case photoViewer = "photo-viewer"
    /// The Ideas tab with the first photo of each row, and a link (4.5).
    case ideasPhotos = "ideas-photos"
    /// The card of a screenshot over the Ideas tab (4.6).
    case screenshotCard = "screenshot-card"
    /// The Add to an idea sheet (4.6).
    case addToIdea = "add-to-idea"
    /// Card A3101: the machines sheet over the workspaces, one Mac connected
    /// and one that does not answer.
    case machines
    /// Card A1903: charlot in the machines sheet, sick (fseventsd), with
    /// "Restart this Mac".
    case machinesSick = "machines-sick"
    /// charlot gone while it restarts.
    case machinesRestarting = "machines-restarting"
    /// charlot back, with its checks.
    case machinesBack = "machines-back"
    /// Card A1803 (CONTRACTS-18.md 7): ideas and posts of X in one list.
    case ideasX = "ideas-x"
    /// A post with four photos.
    case xPostPhotos = "x-post-photos"
    /// A post with a video.
    case xPostVideo = "x-post-video"
    /// A long post that quotes another.
    case xPostQuote = "x-post-quote"
    /// The Build it sheet over a post.
    case buildIt = "build-it"
    /// The Asks page of the Ideas tab.
    case asks
    /// Part 20: the Network sheet over the Machines sheet, after "Test all".
    case network
    /// The Network sheet while the phone's test runs and the Mac mini's waits.
    case networkTesting = "network-testing"
    /// Card A2803 (CONTRACTS-28.md 4.2): the chat while its mic listens.
    case chatDictating = "chat-dictating"
    /// The chat while the last words of a dictation come.
    case chatTranscribing = "chat-transcribing"
    /// The chat after a dictation that failed, with the words it kept.
    case chatDictateError = "chat-dictate-error"
    /// The Ship sheet of a workspace ready to merge: its checks, its review, its words and its thread.
    case ship
    /// The Ship sheet while a check runs: Merge is off and says why.
    case shipRunning = "ship-running"
    /// The form of a new pull request.
    case shipCreate = "ship-create"
    /// The Ship sheet after the merge.
    case shipMerged = "ship-merged"
    /// The Chats sheet with the row of the workspace's pull request.
    case chatsShip = "chats-ship"
    /// Card A3000 (CONTRACTS-30.md 11): the Chief tab. Card A3011 builds it.
    case chief
    /// A thread of Chief, over its tab (card A3011).
    case chiefThread = "chief-thread"
    /// A plan, over the Chief tab (card A3012).
    case plan
    /// Card A3011: the Chief tab of a host with no thread yet.
    case chiefEmpty = "chief-empty"
    /// Card A3011: a chat of a workspace at "Chief drafts", with the draft
    /// that waits above its message box and prompts of Chief and of the
    /// command line in its list.
    case chiefDrafts = "chief-drafts"
    /// Card A3011: the level sheet over a chat of a workspace that Chief steers.
    case chiefLevel = "chief-level"
    /// Card A3012: the plan that waits for Start.
    case planProposed = "plan-proposed"
    /// Card A3012: a running plan that Chief changed, which waits for "Yes, go on".
    case planChanged = "plan-changed"
    /// Card A3012: Chief's three items first on the Needs you tab.
    case needsYouChief = "needs-you-chief"

    /// The values of the Ideas tab that this screen shows, or nil for a
    /// screen that is not the Ideas tab.
    var ideasSample: IdeasValues? {
        switch self {
        case .ideas: PhoneIdeasSample.values()
        case .ideasEmpty: PhoneIdeasSample.empty
        case .ideasTalking: PhoneIdeasSample.talking
        case .ideasTalks: PhoneIdeasSample.talksPage
        case .ideasOffline: PhoneIdeasSample.offline
        case .ideasPhotos: PhoneIdeaPhotosSample.list
        case .ideasX: PhoneXSample.list()
        case .asks: PhoneXSample.asksPage
        case .workspaces, .chat, .chatRetry, .chatSteps, .chatStepsOpen, .stepDetail, .terminal, .drawer, .home, .chats, .idea, .talk,
            .voice, .editorNew, .editorPhotos, .ideaPhotos, .photoViewer, .screenshotCard, .addToIdea, .machines, .machinesSick,
            .machinesRestarting, .machinesBack, .xPostPhotos, .xPostVideo, .xPostQuote, .buildIt, .network, .networkTesting, .chatDictating,
            .chatTranscribing, .chatDictateError, .ship, .shipRunning, .shipCreate, .shipMerged, .chatsShip, .chief, .chiefThread, .plan,
            .chiefEmpty, .chiefDrafts, .chiefLevel, .planProposed, .planChanged, .needsYouChief:
            nil
        }
    }

    /// The Ship sheet of a picture.
    @MainActor @ViewBuilder var shipSample: some View {
        switch self {
        case .shipRunning: PhoneShipSheet(values: PhoneShipSample.values(of: "ws-f1"), details: PhoneShipSample.details(of: "ws-f1", now: PhoneShipSample.now), now: PhoneShipSample.now)
        case .shipCreate: PhoneShipSheet(values: PhoneShipSample.values(of: "ws-images"), details: BNPullRequestDetails(), now: PhoneShipSample.now, formOpen: true)
        case .shipMerged:
            PhoneShipSheet(values: PhoneShipSample.merged.values, details: PhoneShipSample.merged.details, now: PhoneShipSample.now)
        default:
            PhoneShipSheet(
                values: PhoneShipSample.values(of: PhoneShipSample.readyID), details: PhoneShipSample.details(of: PhoneShipSample.readyID, now: PhoneShipSample.now),
                now: PhoneShipSample.now)
        }
    }

    /// The pictures of the Ship sheet: drawn as they are, with no stack.
    static let shipPictures: [PhoneScreen] = [.ship, .shipRunning, .shipCreate, .shipMerged, .chatsShip]

    /// The pictures of the steps of a chat: drawn as they are, with no stack.
    static let stepsPictures: [PhoneScreen] = [.chatSteps, .chatStepsOpen, .stepDetail]
    /// Card A3000: the pictures of Chief, which `--screen` opens with no tab stack.
    static let chiefPictures: [PhoneScreen] = [.chief, .chiefThread, .plan]
    /// Card A3011: the other pictures of Chief, drawn the same way.
    static let chiefMorePictures: [PhoneScreen] = [.chiefEmpty, .chiefDrafts, .chiefLevel]
    /// Card A3012: the plan in its other states, and Chief's items on Needs you, drawn the same way.
    static let planPictures: [PhoneScreen] = [.planProposed, .planChanged, .needsYouChief]

    /// The pictures of the machines sheet (cards A3101 and A1903).
    static let machinesPictures: [PhoneScreen] = [.machines, .machinesSick, .machinesRestarting, .machinesBack, .network, .networkTesting]

    /// The screens over the Ideas tab that `--screen` opens with no tab.
    static let overIdeas: [PhoneScreen] = [
        .idea, .talk, .voice, .editorNew, .editorPhotos, .ideaPhotos, .photoViewer, .screenshotCard, .addToIdea, .xPostPhotos, .xPostVideo,
        .xPostQuote, .buildIt,
    ]

    /// Card A1803: the post of a screen of one post.
    var xPostID: String? {
        switch self {
        case .xPostPhotos: PhoneXSample.photosPostID
        case .xPostVideo, .buildIt: PhoneXSample.videoPostID
        case .xPostQuote: PhoneXSample.quotePostID
        default: nil
        }
    }
}

extension PhoneScreen {
    /// The screen with the sample data, as the pictures draw it. The two
    /// first screens of the tabs have the tab bar (card A1001).
    @MainActor @ViewBuilder var sampleView: some View {
        switch self {
        case .workspaces: WorkspacesScreen().phoneTabBar(.workspaces)
        // The chat is the first screen of its place: ☰ opens the drawer.
        case .chat: ChatScreen().environment(\.phoneDrawerMenu, {})
        case .drawer:
            PhoneDrawerShell(open: .constant(true)) {
                ChatScreen().environment(\.phoneDrawerMenu, {})
            } drawer: {
                PhoneDrawer(values: PhoneDrawerSample.values, actions: PhoneDrawerActions())
            }
        case .home: PhoneHomeScreen(values: PhoneDrawerSample.home).environment(\.phoneDrawerMenu, {})
        case .chats:
            ChatsSheet(
                workspace: PhoneSample.chatWorkspace, tabs: PhoneChatSample.tabs, select: { _ in }, add: {}, openTerminal: {})
        case .chatsShip:
            ChatsSheet(
                workspace: PhoneSample.chatWorkspace, tabs: PhoneChatSample.tabs, select: { _ in }, add: {}, openTerminal: {},
                ship: PhoneShipSample.entry)
        case .ship, .shipRunning, .shipCreate, .shipMerged:
            PhoneSheetPicture {
                PhoneHomeScreen(values: PhoneDrawerSample.home).environment(\.phoneDrawerMenu, {})
            } sheet: {
                shipSample
            }
        case .chatSteps:
            ChatScreen(blocks: PhoneChatSample.stepsBlocks).environment(\.phoneDrawerMenu, {})
        case .chatStepsOpen:
            ChatScreen(blocks: PhoneChatSample.stepsOpenBlocks, openSteps: PhoneChatSample.stepsOpen).environment(\.phoneDrawerMenu, {})
        case .stepDetail: PhoneStepDetailScreen(detail: PhoneChatSample.stepDetail)
        case .chatRetry:
            ChatScreen(
                tabs: PhoneChatSample.retryTabs, blocks: PhoneChatSample.retryBlocks, retry: PhoneChatSample.retry,
                retryNow: { PhoneChatSample.retryNow })
        case .chatDictating, .chatTranscribing, .chatDictateError:
            if let picture = PhoneDictationSample.picture(of: self) {
                ChatScreen(draft: (picture.text, false), dictationPicture: picture.look).environment(\.phoneDrawerMenu, {})
            }
        case .terminal: TerminalScreen()
        case .ideas, .ideasEmpty, .ideasTalking, .ideasTalks, .ideasOffline, .ideasPhotos, .ideasX, .asks:
            IdeasScreen(values: ideasSample ?? PhoneIdeasSample.empty).phoneTabBar(.ideas, talking: self == .ideasTalking)
        case .xPostPhotos, .xPostVideo, .xPostQuote:
            if let values = xPostID.flatMap({ PhoneXSample.values(ofPost: $0) }) {
                XPostScreen(values: values, build: PhoneXSample.build)
            }
        case .buildIt:
            if let values = xPostID.flatMap({ PhoneXSample.values(ofPost: $0) }) {
                PhoneSheetPicture {
                    XPostScreen(values: values, build: PhoneXSample.build)
                } sheet: {
                    BuildItSheet(
                        source: .post(
                            id: values.post.id, name: values.post.authorName, username: values.post.username, verified: values.post.verified,
                            line: "We stopped merging what one agent wrote alone.", avatar: values.avatar),
                        choices: PhoneXSample.build, start: { _, _ in },
                        draft: "A second agent reviews each diff before the merge, as in this post. Start with its review prompt.")
                }
            }
        case .idea: IdeaScreen(values: PhoneIdeasSample.idea, edit: {})
        case .talk: TalkScreen(values: PhoneTalksSample.talkValues)
        case .voice: PhoneVoiceSheetPicture()
        case .editorNew:
            PhoneSheetPicture {
                IdeasScreen(values: PhoneIdeasSample.values()).phoneTabBar(.ideas)
            } sheet: {
                IdeaEditor(model: IdeaEditorModel(files: PhoneIdeaPhotosSample.files))
            }
        case .editorPhotos:
            PhoneSheetPicture {
                IdeaScreen(values: PhoneIdeaPhotosSample.idea, edit: {})
            } sheet: {
                IdeaEditor(
                    model: IdeaEditorModel(
                        editing: PhoneIdeaPhotosSample.tv, files: PhoneIdeaPhotosSample.files, cache: PhoneIdeaPhotosSample.cache()))
            }
        case .ideaPhotos: IdeaScreen(values: PhoneIdeaPhotosSample.idea, edit: {})
        case .photoViewer: IdeaPhotoViewer(values: PhoneIdeaPhotosSample.viewer)
        case .screenshotCard:
            IdeasScreen(values: PhoneIdeasSample.values())
                .phoneTabBar(.ideas)
                .overlay(alignment: .bottom) {
                    if let shot = PhoneIdeaPhotosSample.screenshot {
                        PhoneScreenshotCardPlace(shot: Screenshot(id: 1, picture: shot), aboveTabBar: true)
                    }
                }
        case .addToIdea:
            PhoneSheetPicture {
                IdeasScreen(values: PhoneIdeasSample.values()).phoneTabBar(.ideas)
            } sheet: {
                AddToIdeaSheet(values: PhoneIdeaPhotosSample.addToIdea)
            }
        case .machines:
            PhoneSheetPicture {
                WorkspacesScreen(machines: PhoneSample.machines).phoneTabBar(.workspaces)
            } sheet: {
                MachinesSheet(machines: PhoneSample.machines)
            }
        case .network, .networkTesting:
            let now = Date()
            PhoneSheetPicture {
                WorkspacesScreen(machines: [PhoneSample.charlot]).phoneTabBar(.workspaces)
            } sheet: {
                VStack(spacing: 0) {
                    NetworkSheetHead {}
                    ScrollView {
                        NetworkSheetList(
                            machines: [PhoneSample.charlot], network: PhoneSample.network(self == .network ? .tested : .testing, now: now),
                            now: now)
                    }
                }
                .background(PhoneTheme.Color.surface)
            }
        case .machinesSick, .machinesRestarting, .machinesBack:
            let kind: MachineHealthSample.Case = self == .machinesSick ? .sick : self == .machinesRestarting ? .restarting : .back
            PhoneSheetPicture {
                WorkspacesScreen(machines: [PhoneSample.charlotRow(kind)]).phoneTabBar(.workspaces)
            } sheet: {
                MachinesSheet(machines: [PhoneSample.charlotRow(kind)], actions: PhoneSample.healthActions(kind))
            }
        // Card A3000: the screens of Chief. Card A3011: the tab, a thread, a chat with a draft, and the level sheet.
        case .chief: ChiefTabScreen().phoneTabBar(.chief, chiefWorking: true)
        case .chiefThread: ChiefThreadScreen()
        case .plan: PlanScreen()
        case .chiefEmpty: ChiefTabScreen(values: PhoneChiefSample.emptyTab).phoneTabBar(.chief)
        case .chiefDrafts: ChatScreen(values: PhoneChiefSample.draftsChat, actions: .none, stripNow: { PhoneChiefSample.now })
        case .chiefLevel:
            PhoneSheetPicture {
                ChatScreen(values: PhoneChiefSample.steeredChat, actions: .none)
            } sheet: {
                LevelSheet(values: PhoneChiefSample.levelSheet, pick: { _ in })
            }
        // Card A3012.
        case .planProposed: PlanScreen(values: PlanSample.proposed)
        case .planChanged: PlanScreen(values: PlanSample.changed)
        case .needsYouChief:
            let values = NeedsYouChiefSample.values()
            NeedsYouScreen(values: values).phoneTabBar(.needsYou, needsYou: values.count)
        }
    }
}

/// A sheet as the pictures draw it (card A1501): over the screen it opens
/// from, which darkens behind it, as iOS presents a sheet at full height.
struct PhoneSheetPicture<Behind: View, Sheet: View>: View {
    @ViewBuilder var behind: Behind
    @ViewBuilder var sheet: Sheet

    private static var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: PhoneTheme.NewWorkspace.radius, topTrailingRadius: PhoneTheme.NewWorkspace.radius, style: .continuous)
    }

    var body: some View {
        ZStack(alignment: .top) {
            behind
            Color.black.opacity(0.6).ignoresSafeArea()
            // The surface goes down under the home indicator, as a sheet does.
            sheet
                .clipShape(Self.shape)
                .background(alignment: .top) { Self.shape.fill(PhoneTheme.Color.surface).ignoresSafeArea(edges: .bottom) }
                .padding(.top, PhoneTheme.NewWorkspace.headTop)
        }
    }
}

/// The card of a screenshot at its place: above the tab bar when one shows,
/// else above the bottom of the screen (card A1501).
struct PhoneScreenshotCardPlace: View {
    var shot: Screenshot
    var aboveTabBar: Bool
    var actions = ScreenshotCardActions()

    var body: some View {
        ScreenshotCard(shot: shot, actions: actions)
            .padding(.horizontal, PhoneTheme.Screenshot.side)
            .padding(.bottom, (aboveTabBar ? PhoneTheme.TabBar.height : 0) + PhoneTheme.Screenshot.bottom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// A screen above the workspaces, and the workspace that it is about.
enum PhoneRoute: Hashable, Sendable {
    case chat(String)
    case terminal(String)

    /// The screen that this route shows.
    var screen: PhoneScreen {
        switch self {
        case .chat: .chat
        case .terminal: .terminal
        }
    }
}

/// How the app starts (CONTRACTS-7.md 9.3).
enum PhoneStart: Equatable, Sendable {
    /// No argument: the product. It reads its host records and opens the
    /// first screen of pairing (5.2) when there is none.
    case live
    /// `--fixture`: the sample data, through the fixture host of card A715.
    case fixture
    /// `--screen <name>` with no `--fixture`: the sample drawn with no
    /// connection and no fixture, as `PhoneSnapshot` and `PhoneShots` draw it.
    case sample
}

/// The whole app.
///
/// `arguments` are those of the program. With no argument the product starts
/// live (9.3); `--fixture` shows the sample data through the fixture host.
/// `--screen <name>` (a raw value of `PhoneScreen`) opens that screen at once,
/// for a screenshot in the Simulator. With no such argument the app opens the
/// workspaces. A tap on a workspace opens its chat, and the terminal button of
/// the chat opens the terminal.
public struct PhoneRoot: View {
    private let workspaces = PhoneSample.workspaces
    @State private var path: [PhoneRoute]
    /// `--screen drawer`: the sample opens with the drawer out.
    @State private var sampleDrawerOpen = false
    @State private var launcher: PhoneLauncher

    /// How this run starts, from its arguments.
    let start: PhoneStart

    /// `--screen` names a screen of the Ideas tab (card A1001).
    private let ideasScreen: PhoneScreen?

    public init(arguments: [String]) {
        start = Self.start(for: arguments)
        ideasScreen = Self.readsArguments ? Self.ideasScreen(for: arguments) : nil
        _path = State(initialValue: Self.readsArguments ? Self.path(for: arguments) : [])
        _sampleDrawerOpen = State(initialValue: Self.readsArguments && arguments.contains("drawer"))
        // Nothing is built here: SwiftUI may make this value again, and the
        // model, its folder and its connections must be made once.
        _launcher = State(initialValue: PhoneLauncher(start: Self.start(for: arguments)))
    }

    /// Whether this build reads `--fixture` and `--screen`: a debug build or
    /// a build for the Simulator (the lead's decision). A release build for a
    /// phone ignores both and starts live.
    static let readsArguments: Bool = {
        #if DEBUG || targetEnvironment(simulator)
            return true
        #else
            return false
        #endif
    }()

    /// `--fixture`: the fixture; else `--screen`: the sample with no
    /// connection; else the product, live. With `readsArguments` false: live.
    static func start(for arguments: [String], readsArguments: Bool = PhoneRoot.readsArguments) -> PhoneStart {
        guard readsArguments else { return .live }
        if arguments.contains("--fixture") { return .fixture }
        return arguments.contains("--screen") ? .sample : .live
    }

    /// The stack that `--screen` asks for. The terminal sits over the chat of
    /// its workspace, as in the app. No argument, or a name that is none of
    /// the screens, gives the workspaces alone.
    static func path(for arguments: [String]) -> [PhoneRoute] {
        guard
            let flag = arguments.firstIndex(of: "--screen"), arguments.indices.contains(flag + 1),
            let screen = PhoneScreen(rawValue: arguments[flag + 1])
        else { return [] }
        let id = PhoneSample.chatWorkspace.id
        switch screen {
        case .workspaces, .home, .chatSteps, .chatStepsOpen, .stepDetail: return []
        case .chat, .chatRetry, .drawer, .chats, .chatDictating, .chatTranscribing, .chatDictateError: return [.chat(id)]
        case .terminal: return [.chat(id), .terminal(id)]
        // The Ideas tab has no workspace: `ideasScreen(for:)` shows it.
        case .ideas, .ideasEmpty, .ideasTalking, .idea, .ideasTalks, .ideasOffline, .talk, .voice, .editorNew, .editorPhotos, .ideaPhotos,
            .photoViewer, .ideasPhotos, .screenshotCard, .addToIdea, .machines, .machinesSick, .machinesRestarting, .machinesBack,
            .ideasX, .xPostPhotos, .xPostVideo, .xPostQuote, .buildIt, .asks, .network, .networkTesting, .ship, .shipRunning, .shipCreate,
            .shipMerged, .chatsShip:
            return []
        // Card A3000: the Chief tab has no workspace either.
        case .chief, .chiefThread, .plan, .chiefEmpty, .chiefDrafts, .chiefLevel, .planProposed, .planChanged, .needsYouChief:
            return []
        }
    }

    /// The screen of the Ideas tab that `--screen` asks for, or nil. Also
    /// the machines sheet (card A3101), the pictures of steps and the
    /// screens of Chief (card A3000), which the root draws the same way.
    static func ideasScreen(for arguments: [String]) -> PhoneScreen? {
        guard let flag = arguments.firstIndex(of: "--screen"), arguments.indices.contains(flag + 1),
            let screen = PhoneScreen(rawValue: arguments[flag + 1])
        else { return nil }
        let alone =
            PhoneScreen.overIdeas.contains(screen) || screen.ideasSample != nil || PhoneScreen.machinesPictures.contains(screen)
            || PhoneScreen.stepsPictures.contains(screen) || PhoneScreen.shipPictures.contains(screen)
            || PhoneScreen.chiefPictures.contains(screen) || PhoneScreen.chiefMorePictures.contains(screen)
            || PhoneScreen.planPictures.contains(screen)
        return alone ? screen : nil
    }

    public var body: some View {
        if start == .sample, let ideasScreen {
            ideasScreen.sampleView
                .background(PhoneTheme.Color.bg.ignoresSafeArea())
                .dynamicTypeSize(...PhoneTheme.largestTextSize)
        } else if start == .sample {
            sampleStack
        } else {
            PhoneLaunchView(launcher: launcher)
        }
    }

    /// `--screen`: the sample with no connection, as `PhoneSnapshot` draws it, under the drawer as the app is. The
    /// first route is the first screen (the chat, with ☰); with none, the Dashboard.
    private var sampleStack: some View {
        PhoneDrawerShell(open: $sampleDrawerOpen, dragOpens: path.count <= 1) {
            NavigationStack(path: Binding(get: { Array(path.dropFirst()) }, set: { path = Array(path.prefix(1)) + $0 })) {
                Group {
                    if let first = path.first {
                        destination(first).id(first)
                    } else {
                        PhoneHomeScreen(values: PhoneDrawerSample.home)
                    }
                }
                .phoneHidesNavigationBar()
                .navigationDestination(for: PhoneRoute.self) { route in
                    destination(route)
                        .environment(\.phoneDrawerMenu, nil)
                        .phoneHidesNavigationBar()
                }
            }
        } drawer: {
            PhoneDrawer(
                values: PhoneDrawerSample.values,
                actions: PhoneDrawerActions(
                    openDashboard: {
                        path = []
                        sampleDrawerOpen = false
                    },
                    openWorkspace: { row, _ in
                        path = [.chat(row.workspace.id)]
                        sampleDrawerOpen = false
                    }))
        }
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        // The whole app follows Dynamic Type up to this size and no further.
        .dynamicTypeSize(...PhoneTheme.largestTextSize)
    }

    @ViewBuilder private func destination(_ route: PhoneRoute) -> some View {
        switch route {
        case .chat(let id):
            if let workspace = workspaces.first(where: { $0.id == id }) {
                ChatScreen(workspace: workspace, onBack: back, onTerminal: { path.append(.terminal(id)) })
            }
        case .terminal(let id):
            if let workspace = workspaces.first(where: { $0.id == id }) {
                TerminalScreen(workspace: workspace, onBack: back)
            }
        }
    }

    private func back() {
        if !path.isEmpty { path.removeLast() }
    }
}

// MARK: The live root (card A708)

/// What the root shows over everything (9.3, 5.2).
enum PhoneRootScreen: Equatable, Sendable {
    /// An explicitly opened setup screen, link or recovery request.
    case pairing
    /// The workspaces, and the chat and terminal above them.
    case workspaces
}

/// A screen above the workspaces of the live app: a chat or a terminal of
/// one workspace on one record. Two records may hold a workspace with the
/// same ID (one Mac paired twice), so a route names both.
enum PhoneLiveRoute: Hashable, Sendable {
    case chat(recordID: String, workspaceID: String)
    case terminal(recordID: String, workspaceID: String)

    var recordID: String {
        switch self {
        case .chat(let recordID, _), .terminal(let recordID, _): recordID
        }
    }

    var workspaceID: String {
        switch self {
        case .chat(_, let workspaceID), .terminal(_, let workspaceID): workspaceID
        }
    }
}

/// Build large views in a separate SwiftUI body. Carrying the whole drawer
/// through every launch modifier overflows the iPhone's main stack.
struct PhoneDeferredView<Content: View>: View {
    let content: () -> Content

    var body: some View { content() }
}

/// The app on a `PhoneModel`, live or fixture: the pairing screens or the
/// stack of the workspaces, the chat and the terminal, each from the values
/// that `PhoneRoot` builds and with the actions that it wires (9.3). It runs
/// `AppLife(model:).run()` (card A721) in its `task`, passes each change of
/// `scenePhase` to `SystemPhoneLife.send`, gives `PairingFlow.follow` the
/// progress of the request at each change (`PairingProgress` from
/// `pairingState`, `pairingName`, `pairingRequest` and the records), calls
/// `PairingFlow.close` when the pairing screens leave, calls
/// `PhoneModel.setActive(true, chatID:)` when the chat on screen changes
/// while the app is active, and holds `onOpenURL`, which goes to
/// `PhoneRoot.open(_:flow:)`. The chat screen's `onAppear` calls
/// `PhoneRoot.chatScreenOpened` (`PhoneModel.watchChat`, unless that chat is
/// watched already) and the chat is unwatched when no chat is in the path any
/// more (`PhoneRoot.pathChanged`), so a terminal pushed over a chat leaves it
/// watched; the same for a terminal with `watchTerminal`. A workspace that
/// goes while its screen is open takes the app back to the list
/// (`PhoneRoot.pruned`).
struct PhoneLiveRoot: View {
    let model: PhoneModel
    let life: SystemPhoneLife
    let flow: PairingFlow
    /// The notifications of the phone (card A710): row 25 and the taps.
    let notifier: LocalNotifier
    /// The Ideas tab (card A1001): the ideas and the talk.
    let ideas: IdeasStore
    let talk: VoiceTalk
    /// Card A2803: the mic of every chat composer.
    let dictation: Dictation
    /// Card A1501: the editor, the viewer, the screenshot card and the
    /// pictures of the photos.
    @State private var ideaFlow: IdeaFlow
    /// Card A1903: the health of each paired Mac, and its restart.
    @State private var machineHealth: PhoneMachineHealth
    @State private var hubRetry: PhoneHubRetry
    /// Part 20: the tailnet of each paired Mac, and its tests.
    @State private var network: PhoneNetwork
    /// Part 26: Phone Bridge manager for live Mac agent queries.
    @State private var phoneBridge: PhoneBridgeManager

    init(
        model: PhoneModel, life: SystemPhoneLife, flow: PairingFlow, notifier: LocalNotifier, ideas: IdeasStore, talk: VoiceTalk,
        dictation: Dictation
    ) {
        _homeStart = State(initialValue: PhoneWorkspaceStart(model: model))
        _agentControls = State(initialValue: PhoneAgentControls(model))
        _chatDrafts = State(initialValue: PhoneChatDrafts(model))
        _machineHealth = State(initialValue: PhoneMachineHealth.live(model))
        _hubRetry = State(initialValue: PhoneHubRetry(model))
        _network = State(initialValue: PhoneNetwork.live(model))
        let bridge = PhoneBridgeManager(deviceName: { model.names.name })
        model.attachPhoneBridge(bridge)
        _phoneBridge = State(initialValue: bridge)
        self.model = model
        self.life = life
        self.flow = flow
        self.notifier = notifier
        self.ideas = ideas
        self.talk = talk
        self.dictation = dictation
        // The card of a screenshot would cover the row of a dictation.
        _ideaFlow = State(initialValue: IdeaFlow(ideas: ideas, talking: { talk.phase != .idle || dictation.isRunning }))
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [PhoneLiveRoute] = []
    @State private var tab = PhoneTab.workspaces
    /// The ideas and talks opened over the Ideas tab.
    @State private var ideaPath: [IdeasRoute] = []
    @State private var buildVisit = UUID()
    /// The filter X Bookmarks and Ideas of the drawer ask the Ideas list for.
    @State private var ideasFilter = IdeasFilterRequest()
    @State private var showingBookmarks = false
    /// `start()` ran: before it the model has no record yet, and the first
    /// screen of pairing must not flash for a phone that has one.
    @State private var loaded = false
    @State private var access = PhoneHomeAccess()
    /// The workspaces made on this phone in this run: their first chat
    /// starts by itself once they are ready.
    @State private var madeHere: Set<PhoneLiveRoute> = []
    /// Card A1713. The chat or the workspace opened over the Needs you tab.
    /// The phone watches one chat at a time: a chat opened in one tab closes
    /// the screens of the other (`onChange` of both paths).
    @State private var needsPath: [PhoneLiveRoute] = []
    @State private var requestedChief: NeedsYouChiefKey?
    /// The answers of the test items sent from this phone.
    @State private var answers = NeedsYouAnswers()
    /// The drawer of the Drawer design, and the sheets it opens.
    private enum DrawerMode: Equatable {
        case menu, commands, rail, project(PhoneRailProject.ID), homePanel(PhoneRailHome.Visit), needsPanel, ideasPanel
    }
    @State private var drawer: DrawerMode?
    private var drawerOpen: Bool {
        get { drawer != nil }
        nonmutating set { drawer = newValue ? .menu : nil }
    }
    @State private var showing: PhoneRootSheet?
    @State private var homeStart: PhoneWorkspaceStart
    @State private var searchStart: PhoneWorkspaceStart?
    @State private var archiveUndo = PhoneArchiveUndo()
    @State private var railRestoring: PhoneArchiveTarget?
    @State private var railDraft = PhoneRailIdeaDraft()
    @State private var railMeter: PhoneUsageLoader?
    @State private var railSpend: [String: PhoneToday.Spend] = [:]
    @State private var usageMachineID: String?
    @State private var agentControls: PhoneAgentControls
    @State private var chatDrafts: PhoneChatDrafts
    @State private var pins = PhonePins()
    /// The chat on screen, kept so the app opens in it again (the Drawer design opens in the last chat).
    @AppStorage("phone.lastChat") private var lastChat = ""
    @AppStorage(PhoneOpening.homeKey) private var opensOnHome: Bool?
    @State private var opening = PhoneOpening()
    /// Card A3000. The thread or the plan opened over the Chief tab.
    @State private var chiefPath: [PhoneChiefRoute] = []
    /// Card A3011. The threads made on this phone in this run: their composer takes the keyboard when they open.
    @State private var threadsMadeHere: Set<String> = []

    private var liveContent: some View {
        let screen = PhoneRoot.liveScreen(model: model, flow: flow, access: access)
        return Group {
            if !loaded {
                PhoneTheme.Color.bg.ignoresSafeArea()
            } else if screen == .pairing {
                PairingScreen(flow: flow)
            } else if opening.pending && !hasOtherData {
                VStack(spacing: PhoneTheme.Home.gap) {
                    ProgressView("Opening last chat…")
                    Button("Go to Home") { opening.cancel() }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .accessibilityIdentifier("opening.home")
                }
            } else {
                VStack(spacing: 0) {
                    PhoneDrawerIdeaToast(notices: ideas.notices, owner: ideas.x.hostVersion, undo: archiveUndo)
                    PhoneDeferredView { stack }
                    PhoneArchiveUndoBar(undo: archiveUndo, actions: .live(model)) {
                        guard showing == nil else { return }
                        drawerOpen = false
                        showing = .archive(nil)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        // The whole app follows Dynamic Type up to this size and no further.
        .dynamicTypeSize(...PhoneTheme.largestTextSize)
        .task {
            notifier.begin()
            notifier.push?.begin()
            flow.canReturnHome = true
            PhoneRoot.began(model: model, flow: flow, access: access)
            opening.begin(home: opensOnHome != false, saved: lastChat, hosts: model.hosts)
            loaded = true
            // A talk or a dictation keeps the app and its connections alive (CONTRACTS-28.md 4.3).
            await AppLife(model: model, talk: PhoneMicUses([talk, dictation])).run()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            archiveUndo.active = phase == .active
            ideas.notices.active = phase == .active
            if phase == .background, talk.shortcutHostID != nil { talk.stop() }
            PhoneRoot.scenePhaseChanged(phase, life: life)
            notifier.sceneChanged(active: phase == .active)
        }
        .onChange(of: loaded && scenePhase == .active ? talk.shortcutHostID : nil, initial: true) { _, hostID in
            guard let hostID, hostID == talk.shortcutHostID else { return }
            opening.cancel()
            showTalk()
            talk.connectShortcut(on: model.hosts.first?.id)
        }
        .onChange(of: ideas.hostReady) { _, ready in
            if loaded && scenePhase == .active && ready { talk.connectShortcut(on: model.hosts.first?.id) }
        }
        .onChange(of: loaded && notifier.morning.openHome && !notifier.morning.busy, initial: true) { _, requested in
            if requested { notifier.morning.takeHome(&opening) }
        }
        .onChange(of: PhoneRoot.notificationRoute(notifier.opening, hosts: model.hosts), initial: true) { _, route in
            if route != .none { opening.cancel() }
            PhoneRoot.openNotification(route, model: model, notifier: notifier) { routes in
                // Card A3011: a thread of Chief opens over the Chief tab, as its chat is shown there.
                if let thread = PhoneRoot.chiefThreadRoute(of: routes, model: model) {
                    chiefPath = [thread]
                    tab = .chief
                } else {
                    path = routes
                }
            }
        }
        .onChange(of: PhoneRoot.progress(of: model), initial: true) { _, progress in
            access.follow(progress, model: model, flow: flow)
        }
        .task(id: access.attempt(model, flow: flow, active: loaded && scenePhase == .active)) {
            guard loaded, scenePhase == .active else { return }
            await access.connect(model, flow: flow)
        }
        .onChange(of: model.hosts.isEmpty, initial: true) { _, none in flow.hasRecords = !none }
        .onChange(of: screen) { old, new in
            if old == .pairing, new == .workspaces { flow.close() }
        }
        .onChange(of: loaded && screen == .workspaces && !model.hosts.isEmpty, initial: true) { _, shown in
            if shown { Task { await notifier.workspacesShown() } }
        }
    }

    private var hasOtherData: Bool {
        model.hosts.contains { $0.id != opening.pendingRecord && $0.state == .ready && !$0.catchingUp && $0.row == nil }
    }

    private var openingDecision: PhoneOpening.Decision? {
        guard opening.pending, !notifier.morning.checkingTap, !notifier.morning.openHome else { return nil }
        let onHome = onDashboard && needsPath.isEmpty && chiefPath.isEmpty && ideaPath.isEmpty
            && !flow.isOpen && opensOnHome == false && scenePhase != .background
        let sheet = showing != nil || ideaFlow.sheet != nil || ideaFlow.viewing != nil || searchStart != nil
        return opening.decision(model.hosts, onHome: onHome, sheet: sheet,
                                drafting: !homeStart.draft.isEmpty, notification: notifier.opening != nil)
    }

    private var liveRoutes: some View {
        liveContent
        .onChange(of: model.chat?.chatID) { _, chatID in
            PhoneRoot.presenceFollows(model: model, phase: scenePhase, chatID: chatID)
        }
        .onChange(of: path) { _, routes in
            // Card A1713: a screen opened here closes those of the Needs you tab.
            let other = routes.isEmpty ? needsPath : []
            if !routes.isEmpty, !needsPath.isEmpty { needsPath = [] }
            // Card A3011: and a thread of Chief, since the phone watches one chat at a time.
            if !routes.isEmpty { chiefPath = PhoneRoot.withoutThreads(chiefPath) }
            PhoneRoot.pathChanged(routes + other + PhoneRoot.chatRoutes(of: chiefPath), model: model)
            // A notification opens a chat: its tab comes forward.
            if !routes.isEmpty { tab = .workspaces }
            if case .chat(let recordID, let workspaceID)? = routes.first {
                let saved = recordID + "\n" + workspaceID
                if lastChat != saved { lastChat = saved }
            }
        }
        .onChange(of: openingDecision, initial: true) {
            guard let decision = openingDecision else { return }
            opening.cancel()
            if case .restore(let route) = decision { path = [route] }
        }
        .onChange(of: needsPath) { _, routes in
            let other = routes.isEmpty ? path : []
            if !routes.isEmpty, !path.isEmpty { path = [] }
            if !routes.isEmpty { chiefPath = PhoneRoot.withoutThreads(chiefPath) }
            PhoneRoot.pathChanged(routes + other + PhoneRoot.chatRoutes(of: chiefPath), model: model)
        }
        .onChange(of: canConfirmTestAnswer, initial: true) { _, shown in answers.testVisit(shown) }
        .onChange(of: answers.staleTestReceipt(in: model)) { _, id in
            if let id { answers.dismissTestReceipt(id) }
        }
        .onDisappear { answers.testVisit(false) }
        // Card A3011: a thread opened over the Chief tab closes the chats of the two other tabs.
        .onChange(of: chiefPath) { _, routes in
            let threads = PhoneRoot.chatRoutes(of: routes)
            if !threads.isEmpty {
                if !path.isEmpty { path = [] }
                if !needsPath.isEmpty { needsPath = [] }
            }
            PhoneRoot.pathChanged(path + needsPath + threads, model: model)
        }
        .onChange(of: tab) { _, shown in
            // The lists of the Ideas tab are read again each time it comes forward (CONTRACTS-11.md 7.7).
            if shown == .ideas { Task { await ideas.refreshAll() } }
            // The composer of a dictation went out of sight: done, the words go to its chat.
            dictation.finish()
        }
        .onChange(of: ideas.x.hostVersion) { old, _ in
            // Detail IDs are local to the Mac selected when the row was opened.
            ideaPath = []
            ideas.notices.clear()
            if old != 0 { railDraft.ownerChanged(pending: ideas.pending) }
        }
    }

    @State private var ideaRequest: PhoneIdeaLink?
    @State private var ideaSource: PhoneIdeaLink.Target?
    @State private var ideaUnavailable = false
    @State private var askUnavailable = false

    private var canShowLinkedIdea: Bool {
        loaded && !flow.isOpen && showing == nil && ideaFlow.sheet == nil && ideaFlow.viewing == nil
            && !talk.isRunning && !dictation.isRunning && !drawerOpen && archiveUndo.confirmation == nil
    }

    private func receive(_ url: URL) {
        guard let link = PhoneIdeaLink(url) else {
            ideaRequest = nil
            ideaSource = nil
            opening.cancel()
            PhoneRoot.open(url, flow: flow)
            return
        }
        guard ideaRequest == nil else { return }
        ideaSource = link.target(model, ideas: ideas)
        ideaRequest = link
    }

    private func confirmIdea(_ link: PhoneIdeaLink) {
        guard scenePhase == .active, canShowLinkedIdea,
              let current = link.target(model, ideas: ideas),
              ideaSource == nil || current == ideaSource else {
            ideaUnavailable = true
            return
        }
        opening.cancel()
        ideasFilter = ideasFilter.next(.all)
        ideaPath = [.idea(link.ideaID)]
        tab = .ideas
    }

    private var linkedContent: some View {
        // Keep the presentation anchor when the launch screen becomes a chat.
        ZStack { liveRoutes }
            .onOpenURL { receive($0) }
            .alert("Open this idea?", isPresented: Binding(
                get: { ideaRequest != nil && loaded && !opening.pending && scenePhase == .active },
                set: { if !$0 { ideaRequest = nil } }
            ), presenting: ideaRequest) { link in
                Button("Cancel", role: .cancel) {}
                if canShowLinkedIdea {
                    Button("Open in Ideas") { confirmIdea(link) }
                }
            } message: { _ in
                Text(canShowLinkedIdea
                    ? "This link can only open a saved idea on the Mac that holds your ideas."
                    : "Finish the open task, then try the link again.")
            }
            .alert("Idea unavailable", isPresented: $ideaUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check your connection and use a link from the Mac that holds your ideas.")
            }
            .alert("Chat unavailable", isPresented: $askUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check your connection to the Mac and pull to refresh Asks.")
            }
    }

    var body: some View {
        linkedContent
        .onChange(of: showing) { _, sheet in
            if sheet != nil { archiveUndo.clear() }
        }
        .onChange(of: PhoneArchiveTarget.pruned(path, hosts: model.hosts, sheet: showing)) { _, kept in
            if kept != path { path = kept }
        }
        .onChange(of: PhoneArchiveTarget.pruned(needsPath, hosts: model.hosts, sheet: showing)) { _, kept in
            if kept != needsPath { needsPath = kept }
        }
        // Card A1903: a Mac that goes away while it restarts, and comes back, is seen with the sheet closed too.
        .onChange(of: values.machines, initial: true) { _, machines in
            machineHealth.follow(machines)
            network.follow(machines)
        }
        // Card A1501 (CONTRACTS-15.md 4.7): what the share extension left comes in each time the app comes to the front.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ideas.takeShared()
                phoneBridge.applyKeepAwake()
            }
        }
        .overlay(alignment: .bottom) { screenshotCard }
        .animation(.spring(duration: 0.35), value: ideaFlow.screenshots.shown?.id)
        .sheet(item: Binding(get: { ideaFlow.sheet }, set: { ideaFlow.sheet = $0 })) { sheet in
            ideaSheet(sheet)
        }
        #if os(iOS)
        .fullScreenCover(item: Binding(get: { ideaFlow.viewing }, set: { ideaFlow.viewing = $0 })) { viewing in
            IdeaPhotoViewer(
                values: IdeaPhotoViewerValues(photos: viewing.photos.map { ideaFlow.pictures.tile($0, .full) }, start: viewing.start),
                close: { [ideaFlow] in ideaFlow.viewing = nil }, load: { [ideaFlow] in await ideaFlow.pictures.load($0, .full) })
        }
        .task { await ideaFlow.screenshots.watch() }
        #endif
    }

    /// The card of a screenshot (CONTRACTS-15.md 4.6), above the tab bar
    /// while one shows.
    @ViewBuilder private var screenshotCard: some View {
        if let shot = ideaFlow.screenshots.shown, ideaFlow.sheet == nil {
            let watch = ideaFlow.screenshots
            PhoneScreenshotCardPlace(
                shot: shot, aboveTabBar: aboveTabBar,
                actions: ScreenshotCardActions(
                    newIdea: { [ideaFlow] in ideaFlow.newIdea(with: shot.picture) },
                    addToIdea: { [ideaFlow] in ideaFlow.addTo(with: shot.picture) }, touch: { watch.touch() }, close: { watch.close() }))
        }
    }

    /// The editor, or the Add to an idea sheet (card A1501).
    @ViewBuilder private func ideaSheet(_ sheet: IdeaSheet) -> some View {
        let pictures = ideaFlow.pictures
        switch sheet {
        case .editor(let model):
            IdeaEditor(
                model: model, save: { [ideas] in ideas.saveFromScreen($0) }, close: { [ideaFlow] in ideaFlow.closeSheet() },
                fullTile: { pictures.tile($0, .full) }, loadPhoto: { await pictures.load($0, $1) })
        case .addTo(let shot):
            AddToIdeaSheet(
                values: AddToIdeaValues.of(
                    ideas.all, now: Date(), shot: shot,
                    tile: { [tiles = PhoneRoot.thumbs(of: ideas.all, pictures: pictures)] in
                        tiles[$0.photoID] ?? IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height)
                    }),
                pick: { [ideaFlow] in ideaFlow.picked($0) }, cancel: { [ideaFlow] in ideaFlow.closeSheet() },
                loadPhoto: { await pictures.load($0, .thumb) })
        }
    }

    /// The tab bar is gone (the drawer replaced it): the card sits at the bottom.
    private var aboveTabBar: Bool { false }

    /// The place in front is on its first screen: a drag to the right opens the drawer. On a pushed screen it goes
    /// back, as iOS does.
    private var atRoot: Bool {
        switch tab {
        case .workspaces: path.count <= 1
        case .needsYou: needsPath.isEmpty
        case .ideas: ideaPath.isEmpty
        case .chief: chiefPath.isEmpty
        }
    }

    /// The four places under the drawer: the workspaces (a chat, or the Dashboard), Chief, Needs you and Ideas. All
    /// stay alive, so that each keeps its place and its stack while another shows. The first route of the
    /// workspaces' path is its first screen, so a chat opens with ☰ and no back button; with no route, the
    /// Dashboard.
    private var stack: some View {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        let askTarget = tab == .ideas ? PhoneAskTarget(model, store: ideas.x) : nil
        let shipping = NeedsYouShipping.live(rows, model: model)
        let needs = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: answers.state, now: Date(),
                                      shipping: shipping, model: model)
        func homeValues() -> PhoneHomeValues {
            PhoneHomeValues.of(
                rows: rows, needsYou: needs, machines: values.machines, talking: talk.phase != .idle,
                projects: PhoneRoot.dashboardProjects(model.hosts), hosts: model.hosts,
                attention: PhoneHomeNeedsChat.live(rows, model: model), shippingTargets: shipping)
        }
        func inspectFailure(_ target: PhoneAgentDetails.Target) {
            opening.cancel()
            showing = .needsAgent(target)
        }
        func workingWhenEmpty() -> Int? {
            guard needsListVisible, needs.isEmpty, !needs.stale else { return nil }
            let home = homeValues()
            return PhoneHomeOverview(home, details: agentControls.details(in: home), available: true).active
        }
        func hasFailedStart() -> Bool {
            !model.previousStarts.isEmpty || model.watchedRetry() != nil
        }
        func hasFailedTurn() -> Bool {
            rows.contains { $0.chats.contains { $0.failureSetAside == false } }
        }
        func failedStarts() -> NeedsYouFailedStarts? {
            guard canReviewAgentFailures, hasFailedStart() else { return nil }
            return NeedsYouFailedStarts(home: homeValues(), controls: agentControls, answers: answers,
                                        available: { canReviewAgentFailures }, inspect: inspectFailure)
        }
        func failedTurns() -> NeedsYouFailedTurns? {
            guard canReviewAgentFailures, hasFailedTurn() else { return nil }
            let route = PhoneAgentApproval.Route(notifier: notifier) { canReviewAgentFailures }
            return NeedsYouFailedTurns(home: homeValues(), controls: agentControls, answers: answers,
                                       route: route, inspect: inspectFailure)
        }
        func machineAgents(_ sheet: PhoneRootSheet) -> PhoneMachineAgents {
            let approval = PhoneAgentApproval.Route(notifier: notifier) {
                loaded && scenePhase == .active && showing == sheet && !drawerOpen
                    && ideaFlow.sheet == nil && ideaFlow.viewing == nil && !flow.isOpen
            }
            return PhoneMachineAgents(controls: agentControls, approval: approval) { row, chat in
                guard approval.visible(), openRow(row, chatID: chat, in: homeValues()) else { return false }
                opening.cancel()
                showing = nil
                return true
            }
        }
        func currentReview(_ ref: PhoneChatRef, _ workspaceID: String) -> PhoneLiveRoute? {
            let route = PhoneLiveRoute.chat(recordID: ref.recordID, workspaceID: workspaceID)
            guard tab == .needsYou, scenePhase == .active, needsPath.isEmpty, !drawerOpen, showing == nil,
                  ideaFlow.sheet == nil, ideaFlow.viewing == nil,
                  path.first == route, model.chatRecordID == ref.recordID, model.chat?.chatID == ref.chatID else { return nil }
            return route
        }
        // Card A3011: a thread of Chief works on a Mac: the mark of Chief's row in the drawer twinkles.
        let working = PhoneRoot.chiefWorking(model.hosts)
        let menuShown = drawer == .menu && scenePhase == .active && showing == nil
        let usage = PhoneDrawerUsage(shown: menuShown, model: model)
        let failedChats = menuShown && loaded && !needs.stale && (hasFailedStart() || hasFailedTurn())
            ? NeedsYouFailedTurns.drawerCount(in: homeValues(), controls: agentControls, hosts: model.hosts) : 0
        let contents = drawerValues(rows: rows, needs: needs, failedChats: failedChats, chiefWorking: working,
                                    shipping: shipping, usage: usage)
        let rail = rail(for: contents, needs: needs, home: homeValues)
        let project = selectedProject(in: rail)
        let railOpen = drawer == .rail || rail?.hasPanel == true
        let inspecting: Bool = if case .needsAgent = showing { true } else { false }
        let menu = Binding(get: { drawer == .menu || rail?.hasPanel == true }, set: { if drawer != .commands { drawerOpen = $0 } })
        let overlay = drawer == .commands
            ? PhoneCommandOverlay(values: contents, actions: drawerActions(for: contents)) { drawer = nil }
            : nil
        return PhoneDrawerShell(open: menu, dragOpens: atRoot, commands: overlay, rail: rail, presentingSheet: showing != nil) {
            ZStack {
                NavigationStack(path: Binding(get: { Array(path.dropFirst()) }, set: { path = Array(path.prefix(1)) + $0 })) {
                    Group {
                        if let first = path.first {
                            destination(first, in: $path).id(first)
                                .environment(\.phoneRailCovered, railOpen || inspecting)
                                .disabled(inspecting)
                        } else {
                            let home = homeValues()
                            let selected = usageMachineID
                            let record = selected ?? home.machines.first(where: { $0.link == .connected })?.id ?? home.machines.first?.id
                            let usageHosts = contents.groupHosts.filter { $0.recordID == record }
                            PhoneHomeScreen(
                                values: home,
                                connection: access.connection(model, flow: flow),
                                actions: PhoneHomeActions(
                                    talk: startTalk, openNeedsYou: { needsPath = []; tab = .needsYou },
                                    openAgent: { openRow($0, chatID: $1, in: home) },
                                    openChief: { target in
                                        guard onDashboard, loaded, scenePhase == .active, showing == nil,
                                              ideaFlow.sheet == nil, ideaFlow.viewing == nil,
                                              agentControls.chiefCurrent(target) else { return false }
                                        opening.cancel()
                                        chiefActions.showThread(target.recordID, target.chat.chatID)
                                        return true
                                    },
                                    current: { [model] in $0.current(model) },
                                    openMachines: { showing = .machines },
                                    ship: { row in
                                        guard onDashboard, let id = row.archive?.id, let target = shipping[id], target.row == row else { return }
                                        showShipping(target)
                                    },
                                    reviewSources: contents.groupHosts,
                                    viewReview: { [versions = model.modelListsConnection] review in
                                        let row = review.row
                                        guard onDashboard, scenePhase == .active, showing == nil,
                                              ideaFlow.sheet == nil, ideaFlow.viewing == nil,
                                              versions[row.recordID] == model.modelListsConnection[row.recordID],
                                              model.hosts.count(where: { $0.record.firstHostID == review.source.hostID }) == 1,
                                              home.organizations.current(row, in: model.hosts),
                                              let host = row.currentHost(review.source, in: model),
                                              let sheet = review.sheet(on: host) else { return }
                                        opening.cancel()
                                        showing = sheet
                                    },
                                    usageSource: { PhoneUsageSource.live(recordID: $0, model: model, home: true) },
                                    measured: { report in
                                        guard onDashboard, scenePhase == .active, showing == nil,
                                              ideaFlow.sheet == nil, ideaFlow.viewing == nil else { return }
                                        railSpend = report
                                    },
                                    openSettings: {
                                        guard loaded, onDashboard, scenePhase == .active, showing == nil,
                                              ideaFlow.sheet == nil, ideaFlow.viewing == nil, !flow.isOpen,
                                              selected == usageMachineID, usageHosts.count == (record == nil ? 0 : 1),
                                              usageHosts == PhoneDrawerGroups.live(model).filter({ $0.recordID == record }),
                                              let sheet = PhoneDrawerValues(groupHosts: usageHosts).settings(on: model.hosts) else { return }
                                        opening.cancel()
                                        showing = sheet
                                    }, interacted: { opening.cancel() }),
                                shown: tab == .workspaces && scenePhase == .active && !drawerOpen && showing == nil
                                    && ideaFlow.sheet == nil && ideaFlow.viewing == nil,
                                approvalSource: loaded ? notifier : nil,
                                workspaceStart: PhoneHomeStart(start: homeStart) {
                                    guard onDashboard, showing == nil, scenePhase == .active else { return }
                                    showing = .homeStart
                                }, memoryModel: model, machineHealth: machineHealth, testAnswers: answers,
                                showTests: {
                                    loaded && onDashboard && scenePhase == .active && showing == nil
                                        && ideaFlow.sheet == nil && ideaFlow.viewing == nil && testAnswerUncovered
                                })
                            .environment(agentControls)
                            .environment(\.phoneAgentApproval, PhoneAgentApproval.Route(notifier: notifier) {
                                loaded && onDashboard && scenePhase == .active && showing == nil
                                    && ideaFlow.sheet == nil && ideaFlow.viewing == nil && !flow.isOpen
                            })
                            .environment(\.phoneUsageMachine, $usageMachineID)
                        }
                    }
                    // Card A1713: the stage chip of each row.
                    .environment(\.phoneStages, PhoneRoot.stages(of: model.hosts, now: Date()))
                    .phoneHidesNavigationBar()
                    .navigationDestination(for: PhoneLiveRoute.self) { route in
                        destination(route, in: $path)
                            .environment(\.phoneDrawerMenu, nil)
                            .phoneHidesNavigationBar()
                    }
                }
                // As in phoneTab, but the rail also covers the active workspace without hiding it visually.
                .opacity(tab == .workspaces ? 1 : 0)
                .allowsHitTesting(tab == .workspaces && !railOpen)
                .accessibilityHidden(tab != .workspaces || railOpen)
                // Card A3000 (CONTRACTS-30.md 11.1): Chief's place, the row of the drawer between the Dashboard and
                // Needs you. Cards A3011 and A3012 build what it shows.
                NavigationStack(path: $chiefPath) {
                    PhoneChiefLive(
                        model: model, open: { [$chiefPath] in $chiefPath.wrappedValue.append($0) },
                        shown: PhoneRoot.chiefRootVisible(tab, loaded: loaded, path: chiefPath),
                        hostRow: actions, made: { [$threadsMadeHere] in $threadsMadeHere.wrappedValue.insert($0) })
                        .phoneHidesNavigationBar()
                        .navigationDestination(for: PhoneChiefRoute.self) { route in
                            chiefDestination(route)
                                .environment(\.phoneDrawerMenu, nil)
                                .phoneHidesNavigationBar()
                        }
                }
                .phoneTab(shown: tab == .chief)
                NavigationStack(path: $needsPath) {
                    NeedsYouScreen(
                        values: needs, actions: needsActions(shipping), answers: answers, failedStarts: failedStarts(),
                        failedTurns: failedTurns(), working: workingWhenEmpty(),
                        requestedChief: $requestedChief,
                        approvalSource: tab == .needsYou && loaded && needsPath.isEmpty && !drawerOpen && showing == nil
                            && ideaFlow.sheet == nil && ideaFlow.viewing == nil ? notifier : nil,
                        review: { ref, workspaceID in
                            guard let route = currentReview(ref, workspaceID) else { return }
                            // Reveal the original chat and composer without asking for another watch.
                            if path.count > 1 { path = [route] }
                            tab = .workspaces
                        }, inspector: { run in
                            guard currentReview(run.ref, run.workspaceID) != nil,
                                  let selected = run.agent(in: homeValues(), model: model, controls: agentControls) else { return nil }
                            return { ref, workspace in
                                guard currentReview(ref, workspace) != nil,
                                      run.agent(in: homeValues(), model: model, controls: agentControls) == selected else { return }
                                opening.cancel()
                                showing = .needsAgent(selected.target)
                            }
                        }, recent: { ask, card, displayed in
                            card.recentSource(for: ask, in: homeValues(), model: model, controls: agentControls) {
                                displayed() && tab == .needsYou && scenePhase == .active && needsPath.isEmpty
                                    && !drawerOpen && showing == nil && ideaFlow.sheet == nil && ideaFlow.viewing == nil
                            }
                        })
                        .phoneHidesNavigationBar()
                        .navigationDestination(for: PhoneLiveRoute.self) { route in
                            destination(route, in: $needsPath)
                                .environment(\.phoneDrawerMenu, nil)
                                .phoneHidesNavigationBar()
                        }
                }
                .phoneTab(shown: tab == .needsYou)
                NavigationStack(path: $ideaPath) {
                    PhoneIdeasLive(
                        model: model, ideas: ideas, talk: talk, dictation: dictation, flow: ideaFlow, open: { ideaPath.append(.idea($0)) },
                        openTalk: { ideaPath.append(.talk($0)) }, filterRequest: ideasFilter, showingBookmarks: $showingBookmarks,
                        openPost: { ideaPath.append(.post($0)) },
                        openAsk: { id in
                            guard tab == .ideas, ideaPath.isEmpty, scenePhase == .active, !drawerOpen, showing == nil,
                                  ideaFlow.sheet == nil, ideaFlow.viewing == nil else { return }
                            guard let choice = askTarget?.selection(id, rows: rows, model: model, store: ideas.x) else {
                                askUnavailable = true
                                return
                            }
                            opening.cancel()
                            openRow(choice.row, chatID: choice.chatID)
                        }
                    )
                    .phoneHidesNavigationBar()
                    .navigationDestination(for: IdeasRoute.self) { route in
                        ideasDestination(route)
                            .environment(\.phoneDrawerMenu, nil)
                            .phoneHidesNavigationBar()
                    }
                }
                .modifier(PhoneIdeaDeleteHost(source: ideaDeletion, path: $ideaPath))
                .environment(\.phoneBuildReceipt, buildReceipt)
                .onChange(of: buildPath) { buildVisit = UUID() }
                .phoneTab(shown: tab == .ideas)
            }
            // Any screen of any place asks for Chief, a thread or a plan through this.
            .environment(\.phoneChief, chiefActions)
            .environment(chatDrafts)
            .onChange(of: chatDrafts.expired) { _, expired in
                if !expired.isEmpty { chatDrafts.removeExpired() }
            }
            .environment(\.phoneCommandOpen, {
                guard !drawerOpen, atRoot, showing == nil, scenePhase == .active else { return }
                drawer = .commands
            })
        } drawer: {
            let actions = drawerActions(for: contents, project: project)
            PhoneDrawer(
                values: project?.scoped(contents) ?? contents, actions: actions,
                usage: drawer == .menu ? usage : nil,
                rail: rail, project: project, archive: { query in
                    PhoneDrawerArchive(model: model, undo: archiveUndo, restoring: $railRestoring, active: {
                        drawer == .menu && contents.place == drawerPlace && showing == nil && atRoot &&
                            scenePhase == .active && query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }, openAll: actions.openArchived)
                })
        }
        .onChange(of: contents.pinTargets.filter { pins.ids.contains($0.key) }, initial: true) { _, targets in
            pins.reconcile(targets, model: model)
        }
        .alert("Couldn’t change workspace pin", isPresented: Binding(
            get: { pins.failure != nil }, set: { if !$0 { pins.failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: pins.failure ?? "")
        }
        .onChange(of: rail?.place) {
            if drawer == .rail || drawer == .needsPanel || drawer == .ideasPanel || project != nil { drawer = nil }
        }
        .onChange(of: project?.id) {
            if case .project = drawer, project == nil { drawer = nil }
        }
        .onChange(of: rail?.home == nil) {
            if case .homePanel = drawer, rail?.home == nil { drawer = nil }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { railSpend = [:] }
            if scenePhase != .active && drawer == .commands { drawer = nil }
        }
        .onChange(of: onDashboard) {
            if !onDashboard && showing == .homeStart {
                homeStart.stop()
                showing = nil
            }
        }
        .sheet(item: $showing, onDismiss: {
            searchStart = nil
            homeStart = homeStart.nextHomeStart()
        }) { shown in
            switch shown {
            case .homeStart:
                NewWorkspaceMessage(start: homeStart, open: { key, chatID in
                    guard onDashboard, showing == .homeStart else { return }
                    openFirstChat(key, chatID)
                }, fromHome: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(PhoneTheme.Color.surface)
                .interactiveDismissDisabled(homeStart.busy)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sheet.homeStart")
            case .newWorkspace:
                if let start = searchStart {
                    NewWorkspaceMessage(start: start, open: { key, chatID in
                        guard showing == .newWorkspace, searchStart === start else { return }
                        tab = .workspaces
                        openFirstChat(key, chatID)
                    })
                    .presentationDetents([.large])
                    .presentationBackground(PhoneTheme.Color.surface)
                    .interactiveDismissDisabled(start.busy || !start.draft.isEmpty)
                } else {
                    NewWorkspaceSheet(
                        projects: values.projects, hostsAway: values.hostRows.map(\.name), hosts: values.machines.map(\.machine.name),
                        make: { [actions] in try await actions.makeWorkspace($0) }, model: model,
                        open: openFirstChat)
                }
            case .machines:
                MachinesSheet(machines: values.machines, actions: actions, terminalModel: model,
                              terminalVisible: { showing == .machines && scenePhase == .active })
                    .environment(\.phoneMachineAgents, machineAgents(shown))
            case .needsAgent(let target):
                let home = homeValues()
                NeedsYouStepsBrowser(target: target, home: home) { row, chatID in
                    guard tab == .needsYou, scenePhase == .active, needsPath.isEmpty, !drawerOpen,
                          showing == .needsAgent(target) else { return false }
                    return openRow(row, chatID: chatID, in: home)
                }
                .environment(agentControls)
                .environment(\.phoneAgentApproval, PhoneAgentApproval.Route(notifier: notifier) {
                    loaded && tab == .needsYou && scenePhase == .active && needsPath.isEmpty && !drawerOpen
                        && showing == .needsAgent(target) && ideaFlow.sheet == nil && ideaFlow.viewing == nil && !flow.isOpen
                })
            case .ship(let key):
                PhoneShipLive(model: model, key: key)
                    .environment(\.phoneReviewRoute, PhoneReviewRoute(
                        showing: { showing == .ship($0) },
                        open: { workspace, chat in
                            guard showing == .ship(workspace) else { return }
                            showing = nil
                            drawerOpen = false
                            tab = .workspaces
                            openFirstChat(workspace, chat)
                        }))
            case .archive(let target):
                archiveSheet(target)
            case .settings(let recordID):
                PhoneSettingsSheet(
                    machines: values.machines, actions: actions,
                    usageSource: { PhoneUsageSource.live(recordID: $0, model: model) },
                    limitsSource: { PhoneUsageSource.live(recordID: $0, model: model, home: true) },
                    tools: { PhoneToolsSnapshot.live(recordID: $0, model: model) },
                    hubRetry: hubRetry,
                    toolsModel: model,
                    voiceSettings: talk.settings,
                    alerts: notifier.alerts,
                    morning: notifier.morning,
                    accountPicker: PhoneAccountPicker(model),
                    shown: scenePhase == .active,
                    terminalVisible: { [route = $showing] in
                        route.wrappedValue == .settings(recordID: recordID) && scenePhase == .active
                    },
                    selectedID: recordID
                ) {
                    VoiceSheet(values: PhoneRoot.voiceSheetValues(talk: talk, ideas: ideas), actions: PhoneRoot.voiceSheetActions(talk: talk))
                }
                .environment(\.phoneMachineAgents, machineAgents(shown))
            }
        }
        .environment(\.phoneShipRoute, { [$showing] sheet in $showing.wrappedValue = sheet })
    }

    private var onDashboard: Bool { tab == .workspaces && path.isEmpty && !drawerOpen }

    private func openFirstChat(_ key: PhoneGitKey, _ chatID: String?) {
        let route = PhoneLiveRoute.chat(recordID: key.recordID, workspaceID: key.workspaceID)
        // The first-message flow manages its own chat, even if a command failed.
        madeHere.remove(route)
        if let chatID { model.watchChat(chatID, on: key.recordID) }
        path = [route]
    }

    private func archiveSheet(_ target: PhoneArchiveTarget?) -> some View {
        PhoneArchiveSheet(target: target, actions: .live(model), completed: { saved, source in
            guard let target, showing == .archive(target) else { return }
            showing = nil
            guard target.accepts(saved, from: source, actions: .live(model)) else {
                archiveUndo.failure = "The Mac or workspace changed. Check Archived on the Mac that confirmed the archive."
                return
            }
            if saved.returnsHome(tab: tab, path: path, needsPath: needsPath) {
                path = []
                needsPath = []
                tab = .workspaces
            }
            if lastChat == saved.id.recordID + "\n" + saved.id.workspaceID { lastChat = "" }
            archiveUndo.show(saved, source: source)
        }, restoring: archiveUndo.restoring ?? railRestoring)
    }

    /// Card A3000. What the screens ask of the root about Chief: its place comes forward, with a thread or a plan
    /// over it. One that is on top already is not pushed again.
    private var chiefActions: PhoneChiefActions {
        let show: @MainActor @Sendable (PhoneChiefRoute?) -> Void = { [$tab, $chiefPath] route in
            $tab.wrappedValue = .chief
            if let route, $chiefPath.wrappedValue.last != route { $chiefPath.wrappedValue.append(route) }
        }
        return PhoneChiefActions(
            showChief: { show(nil) }, showThread: { show(.thread(recordID: $0, chatID: $1)) }, showPlan: { show(.plan(recordID: $0, planID: $1)) })
    }

    /// Card A3000. A screen over Chief's place.
    @ViewBuilder private func chiefDestination(_ route: PhoneChiefRoute) -> some View {
        let back: @MainActor @Sendable () -> Void = { [$chiefPath] in
            if !$chiefPath.wrappedValue.isEmpty { $chiefPath.wrappedValue.removeLast() }
        }
        switch route {
        case .thread(let recordID, let chatID):
            PhoneChiefThreadLive(
                model: model, recordID: recordID, chatID: chatID, back: back, focusOnOpen: threadsMadeHere.contains(chatID),
                hostRow: actions, openWork: { entry in
                    guard chiefPath.last == route, tab == .chief else { return }
                    if entry.link.kind == .item {
                        requestedChief = NeedsYouChiefKey(recordID: recordID, itemID: entry.link.itemID)
                        needsPath = []
                        tab = .needsYou
                    } else if !entry.link.planID.isEmpty {
                        chiefActions.showPlan(recordID, entry.link.planID)
                    } else if PhoneRoot.canOpen(workspaceID: entry.workspaceID, recordID: recordID, in: model.hosts) {
                        if !entry.chatID.isEmpty, let host = model.hosts.first(where: { $0.id == recordID }),
                           host.work.chats(ofWorkspace: entry.workspaceID).contains(where: { $0.chatID == entry.chatID }) {
                            model.watchChat(entry.chatID, on: recordID)
                        }
                        path = [.chat(recordID: recordID, workspaceID: entry.workspaceID)]
                        tab = .workspaces
                    }
                })
        case .plan(let recordID, let planID):
            // Card A3012: a lane's workspace opens as the first screen of the workspaces' place, which comes forward.
            PhonePlanLive(
                model: model, recordID: recordID, planID: planID, back: back,
                openWorkspace: { [model, $path, $tab] recordID, workspaceID in
                    guard PhoneRoot.canOpen(workspaceID: workspaceID, recordID: recordID, in: model.hosts) else { return }
                    $path.wrappedValue = [.chat(recordID: recordID, workspaceID: workspaceID)]
                    $tab.wrappedValue = .workspaces
                })
        }
    }

    private var drawerPlace: PhoneDrawerPlace {
        let place: PhoneDrawerPlace
        switch tab {
        case .chief: place = .chief
        case .needsYou: place = .needsYou
        case .ideas: place = showingBookmarks ? .bookmarks : .ideas
        case .workspaces:
            if case .chat(let recordID, let workspaceID)? = path.first {
                place = .workspace(recordID: recordID, workspaceID: workspaceID, chatID: model.chatRecordID == recordID ? model.chat?.chatID : nil)
            } else {
                place = .dashboard
            }
        }
        return place
    }

    /// What the drawer shows, with the place in front.
    private func drawerValues(rows: [PhoneDrawerRow], needs: NeedsYouValues, failedChats: Int, chiefWorking: Bool,
                              shipping: [PhoneGitKey: NeedsYouShipping], usage: PhoneDrawerUsage?) -> PhoneDrawerValues {
        let place = drawerPlace
        let account = PhoneRoot.drawerAccount(hosts: model.hosts, usage: usage)
        var contents = PhoneDrawerValues(
            rows: rows, place: place, needsYou: needs.count,
            needsDetail: needs.stale ? "\(NeedsYouValues.notUpToDate) · \(needs.summary)" : needs.summary,
            shippingNote: needs.shippingNote, failedChats: failedChats, chiefWorking: chiefWorking, ideasNotSent: ideas.pending.count,
            talking: talk.phase != .idle,
            bookmarksUnread: ideas.x.unread, accountName: account.name, accountDetail: account.detail, usage: nil,
            machines: values.machines, archivedCount: model.hosts.reduce(0) { $0 + PhoneArchiveTarget.archived(on: $1).count },
            groupHosts: PhoneDrawerGroups.live(model), ideasHostVersion: ideas.x.hostVersion, shippingTargets: shipping)
        pins.display(in: &contents, model: model)
        return contents
    }

    private func selectedProject(in rail: PhoneRail?) -> PhoneRailProject? {
        guard case .project(let id) = drawer else { return nil }
        return rail?.projects.first { $0.id == id }
    }

    private func rail(for contents: PhoneDrawerValues, needs: NeedsYouValues,
                      home: () -> PhoneHomeValues) -> PhoneRail? {
        guard atRoot, showing == nil, scenePhase == .active, drawer != .commands else { return nil }
        let projects = PhoneRailProject.list(contents, hosts: model.hosts)
        guard let current = projects.first(where: \.selected) else { return nil }
        let mode = drawer
        let panel: PhoneRailProject?
        if case .project(let id) = mode { panel = projects.first { $0.id == id } } else { panel = nil }
        let selected: PhoneRailProject
        let projectVisible = mode == .rail || panel != nil
        let homeVisible: Bool
        if case .homePanel(let visit) = mode {
            guard visit.current(current, place: contents.place, model: model),
                  let scope = projects.first(where: { $0.id == visit.scope }), scope.current(model) else { return nil }
            selected = scope
            homeVisible = true
        } else {
            selected = panel ?? current
            homeVisible = false
        }
        let visible = projectVisible || homeVisible || mode == .needsPanel || mode == .ideasPanel
        let target = projectVisible ? selected.startTarget(in: model, busy: homeStart.busy || searchStart != nil) : nil
        let usage = visible ? PhoneDrawerUsage(project: selected, model: model) : nil
        let detail = [selected.id.name, selected.source.machine, usage?.id.window.title].compactMap { $0 }.joined(separator: " · ")
        let owner = PhoneDrawerValues(accountName: usage?.organizationName ?? "", accountDetail: detail, machines: contents.machines)
        let active: @MainActor () -> Bool = {
            guard atRoot, showing == nil, scenePhase == .active, drawer == mode,
                  contents.place == drawerPlace, current.current(model), selected.current(model) else { return false }
            if case .homePanel(let visit) = mode { return visit.current(current, place: drawerPlace, model: model) }
            return true
        }
        let pick: @MainActor (PhoneRail.Pick) -> Void = { destination in
            guard active() else { return }
            let actions = drawerActions(for: contents)
            switch destination {
            case .reveal: drawer = .rail
            case .all:
                if panel != nil { drawer = .menu }
            case _ where !visible: return
            case .home:
                drawer = .homePanel(.init(current, place: contents.place, model: model, selected: selected))
            case .dashboard:
                if homeVisible { actions.openDashboard() }
            case .needs:
                if panel != nil || homeVisible || mode == .ideasPanel {
                    drawer = .needsPanel
                    return
                }
                needsPath = []
                actions.openNeedsYou()
            case .ideas:
                if panel != nil || homeVisible || mode == .needsPanel {
                    drawer = .ideasPanel
                    return
                }
                openIdeas(page: .ideas)
            case .settings:
                guard let destination = PhoneDrawerValues(groupHosts: [selected.source]).settings(on: model.hosts) else { return }
                drawerOpen = false
                showing = destination
            case .machines: actions.openMachines()
            case .project(let project):
                guard project.current(model) else { return }
                drawer = project.id == panel?.id ? .rail : .project(project.id)
            case .start(let choice):
                guard choice == target,
                      selected.startTarget(in: model, busy: homeStart.busy || searchStart != nil) == choice else { return }
                actions.searchActions?.start(choice)
            }
        }
        var rail = PhoneRail(
            shown: mode == .rail, place: contents.place, projects: projects, needs: contents.needsYou,
            pick: pick, close: { if drawer == mode && visible { drawer = nil } },
            panel: panel?.id, target: target, owner: owner, usage: usage, meter: $railMeter)
        if let panel, let target, let epoch = panel.id.epoch {
            rail.archive = PhoneRailArchive(project: target, epoch: epoch, model: model, undo: archiveUndo, restoring: $railRestoring) {
                drawer == mode && contents.place == drawerPlace && showing == nil && scenePhase == .active &&
                    atRoot && current.current(model) && panel.current(model)
            }
        } else if case .homePanel(let visit) = mode {
            let values = home()
            rail.home = PhoneRailHome(values: values, details: agentControls.details(in: values),
                                      usage: usage, meter: railMeter, spending: railSpend,
                                      merges: .init(model: model, visit: visit, active: active), pick: pick)
        } else if mode == .needsPanel {
            let cards = PhoneHomeNeedsChat.live(contents.rows, model: model, allWaiting: true)
            rail.attention = PhoneRailNeeds(
                values: needs, cards: cards, waiting: PhoneHomeNeeds(needs, machines: contents.machines, attention: cards),
                source: loaded ? notifier : nil, open: { pick(.needs) }, back: { pick(.reveal) },
                chat: { card in
                    guard drawer == .needsPanel, contents.place == drawerPlace, showing == nil,
                          atRoot, scenePhase == .active, current.current(model), card.current(model, allWaiting: true),
                          PhoneRoot.canOpenAgent(card.row, chatID: card.chatID, in: model.hosts)
                    else { return false }
                    return openRow(card.row, chatID: card.chatID)
                }, active: {
                    loaded && drawer == .needsPanel && contents.place == drawerPlace && showing == nil
                        && atRoot && scenePhase == .active && current.current(model)
                        && ideaFlow.sheet == nil && ideaFlow.viewing == nil
                })
        } else if mode == .ideasPanel {
            let actions = drawerActions(for: contents)
            if let source = actions.searchIdea {
                rail.ideas = PhoneRailIdeas(
                    source: source, draft: railDraft, host: { model.hosts.first },
                    active: {
                        drawer == .ideasPanel && contents.place == drawerPlace && showing == nil
                            && atRoot && scenePhase == .active && current.current(model)
                    },
                    canTalk: { talk.phase == .idle && !dictation.isRunning },
                    talk: startTalk, back: { pick(.reveal) },
                    page: { openIdeas(page: $0) },
                    open: actions.openResult)
            }
        }
        return rail
    }

    private func openIdeas(page: IdeasPage? = nil) {
        ideasFilter = ideasFilter.openingIdeas(showingBookmarks: showingBookmarks, page: page)
        if page != nil { ideaPath = [] }
        tab = .ideas
        drawerOpen = false
    }

    private func drawerActions(for contents: PhoneDrawerValues, project: PhoneRailProject? = nil) -> PhoneDrawerActions {
        PhoneDrawerActions(
            openDashboard: {
                opening.cancel()
                tab = .workspaces
                path = []
                drawerOpen = false
            },
            openChief: {
                tab = .chief
                drawerOpen = false
            },
            openNeedsYou: {
                tab = .needsYou
                drawerOpen = false
            },
            openIdeas: { openIdeas() },
            talk: startTalk,
            openBookmarks: {
                ideasFilter = ideasFilter.next(.x)
                ideaPath = []
                tab = .ideas
                drawerOpen = false
            },
            newWorkspace: {
                drawerOpen = false
                showing = .newWorkspace
            },
            openWorkspace: { row, chatID in
                if let project {
                    guard drawer == .project(project.id), project.current(model),
                          row.projectID == project.id.project, row.currentHost(project.source, in: model) != nil else { return }
                }
                if chatID == nil, row.fromSyncedHost, row.chats.count > 1, row.menu?.ready == true {
                    let owners = contents.groupHosts.filter { $0.recordID == row.recordID }
                    guard owners.count == 1, let owner = owners.first,
                          let target = row.chatForStatus(on: owner, in: model) else { return }
                    openRow(row, chatID: target)
                } else {
                    openRow(row, chatID: chatID)
                }
            },
            workspaceAction: { [mode = drawer] action, row, source in
                guard let host = row.currentHost(source, in: model) else { return }
                switch action {
                case .pin(let pin):
                    guard mode != nil, drawer == mode, contents.place == drawerPlace, showing == nil,
                          scenePhase == .active, atRoot, ideaFlow.sheet == nil, ideaFlow.viewing == nil,
                          project.map({ $0.current(model) && $0.id.record == row.recordID && $0.id.project == row.projectID }) ?? true
                    else { return }
                    Task { [pins, model, target = contents.pinTargets[row.id]] in
                        await pins.change(pin, row: row, source: source, target: target, model: model)
                    }
                case .read:
                    model.markRead(row, on: source)
                    if drawer == .commands { drawer = nil }
                case .terminal:
                    guard let routes = row.terminalPath(on: host), let chatRoute = routes.first else { return }
                    madeHere.remove(chatRoute)
                    if path.first != chatRoute { model.unwatchChat() }
                    tab = .workspaces
                    path = routes
                    drawerOpen = false
                case .ship:
                    guard let sheet = row.shipSheet(on: host) else { return }
                    drawerOpen = false
                    showing = sheet
                case .archive:
                    guard let target = row.archive,
                        let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
                        space.state == .ready, target == PhoneArchiveTarget(space, on: host) else { return }
                    drawerOpen = false
                    showing = .archive(target)
                }
            },
            openSettings: {
                guard let destination = contents.settings(on: model.hosts) else { return }
                drawerOpen = false
                showing = destination
            },
            openMachines: {
                drawerOpen = false
                showing = .machines
            },
            openArchived: {
                drawerOpen = false
                showing = .archive(nil)
            },
            moveGroup: { [model] move in try await move.perform(on: model) },
            searchIdeas: { [ideas] term in PhoneDrawerSearch.find(term, in: ideas) },
            openResult: { result in
                guard let route = result.route(in: ideas) else { return }
                if case .post = route {
                    ideasFilter = ideasFilter.next(.x)
                } else {
                    ideasFilter = ideasFilter.next(.all)
                }
                ideaPath = [route]
                tab = .ideas
                drawerOpen = false
            },
            canOpenPlaces: {
                drawerOpen && showing == nil && scenePhase == .active
                    && (project.map { drawer == .project($0.id) && $0.current(model) } ?? true)
                    && (drawer != .commands || (atRoot && contents.place == drawerPlace))
                    && PhoneRoot.liveScreen(model: model, flow: flow, access: access) == .workspaces
                    && contents.samePlaces(hosts: model.hosts, ideasVersion: ideas.x.hostVersion)
            },
            searchIdea: PhoneDrawerSearchIdea(
                store: ideas, owner: contents.groupHosts.first, version: contents.ideasHostVersion,
                live: { [model] owner in
                    guard let host = model.hosts.first, let connection = model.connection(ofRecord: host.id) else { return false }
                    return owner.isLive(on: host, connection: connection)
                },
                confirm: { idea in
                    drawerOpen = false
                    ideas.notices.confirmed(idea, owner: ideas.x.hostVersion)
                }),
            searchActions: PhoneDrawerActionSearch(
                model: model, talkReady: { talk.phase == .idle && ideas.hostReady && !dictation.isRunning },
                start: { project in
                    let start = PhoneWorkspaceStart(model: model)
                    start.select(project)
                    guard start.target == project else { return }
                    searchStart = start
                    drawerOpen = false
                    showing = .newWorkspace
                }),
            replies: { rows in
                guard loaded, atRoot, scenePhase == .active, !flow.isOpen, contents.place == drawerPlace,
                      drawer == (project.map { DrawerMode.project($0.id) } ?? .menu),
                      showing == nil, ideaFlow.sheet == nil, ideaFlow.viewing == nil, searchStart == nil,
                      archiveUndo.confirmation == nil, archiveUndo.failure == nil, archiveUndo.restoring == nil,
                      railRestoring == nil, !ideaUnavailable, notifier.opening == nil else { return [:] }
                return PhoneDrawerReply.projected(rows, in: contents, project: project, model: model, controls: agentControls)
            })
    }

    /// Talk of the drawer and of the Dashboard: the Ideas place, where the talk shows and stops, and a new talk
    /// unless one runs. With the ideas host not ready nothing starts, and the place says why (7.3).
    private func startTalk() {
        showTalk()
        talk.start()
    }

    private func showTalk() {
        tab = .ideas
        ideaPath = []
        drawerOpen = false
    }

    /// A workspace from the drawer or the Dashboard: its chat (the one given, else the one the phone last watched
    /// there, else its newest) as the first screen.
    @discardableResult
    private func openRow(_ row: PhoneDrawerRow, chatID: String?, in home: PhoneHomeValues? = nil) -> Bool {
        PhoneRoot.openRow(row, chatID: chatID, home: home, model: model) { route in
            tab = .workspaces
            path = [route]
            drawerOpen = false
        }
    }

    private func showShipping(_ target: NeedsYouShipping) {
        guard scenePhase == .active, !drawerOpen, showing == nil,
              ideaFlow.sheet == nil, ideaFlow.viewing == nil, let sheet = target.sheet(in: model) else { return }
        opening.cancel()
        showing = sheet
    }

    private var needsListVisible: Bool {
        tab == .needsYou && loaded && scenePhase == .active && needsPath.isEmpty && !drawerOpen && showing == nil
            && ideaFlow.sheet == nil && ideaFlow.viewing == nil
    }

    private var canConfirmTestAnswer: Bool {
        needsListVisible && testAnswerUncovered
    }

    private var canReviewAgentFailures: Bool {
        canConfirmTestAnswer && !opening.pending && !homeStart.busy && !ideaUnavailable
            && archiveUndo.failure == nil && archiveUndo.restoring == nil && railRestoring == nil
            && model.answersOnTheirWay.isEmpty && answers.state.sending.isEmpty && answers.state.chiefSending.isEmpty
    }

    private var testAnswerUncovered: Bool {
        !flow.isOpen && searchStart == nil && ideaRequest == nil
            && archiveUndo.confirmation == nil && !talk.isRunning && !dictation.isRunning
    }

    /// A chat opens over the Needs you tab, watched first as a notification
    /// opens one; a workspace whose setup failed opens its screen; an answer
    /// goes to the item's Mac.
    private func needsActions(_ shipping: [PhoneGitKey: NeedsYouShipping]) -> NeedsYouActions {
        let inspect: @MainActor @Sendable (NeedsYouShipping) -> Void = { item in
            guard tab == .needsYou, needsPath.isEmpty, shipping[item.id] == item else { return }
            showShipping(item)
        }
        let permits: @MainActor @Sendable (NeedsYouTest) -> Bool = { test in
            needsListVisible && answers.canAnswer(test, model: model)
        }
        return NeedsYouActions(
            openChat: { [model, $needsPath, $chiefPath, $tab] ask in
                guard PhoneRoot.canOpen(workspaceID: ask.workspaceID, recordID: ask.recordID, in: model.hosts) else { return }
                if model.chatRecordID != ask.recordID || model.chat?.chatID != ask.chatID { model.watchChat(ask.chatID, on: ask.recordID) }
                // Card A3011: a Chief thread's approval opens over the Chief tab so it keeps thread chrome and its strip.
                if model.hosts.first(where: { $0.id == ask.recordID })?.work.isChiefWorkspace(ask.workspaceID) == true {
                    $chiefPath.wrappedValue = [.thread(recordID: ask.recordID, chatID: ask.chatID)]
                    $tab.wrappedValue = .chief
                } else {
                    $needsPath.wrappedValue = [.chat(recordID: ask.recordID, workspaceID: ask.workspaceID)]
                }
            },
            openSetup: { [model, $needsPath] setup in
                guard PhoneRoot.canOpen(workspaceID: setup.workspaceID, recordID: setup.recordID, in: model.hosts) else { return }
                $needsPath.wrappedValue = [.chat(recordID: setup.recordID, workspaceID: setup.workspaceID)]
            },
            answer: { [model, answers] test, answer, note in
                guard permits(test) else { return }
                answers.send(answer, note: note, for: test, model: model)
            },
            permitsAnswer: permits,
            // Card A3012: an answer to an item of Chief goes to its Mac; the workspace it names opens over this tab.
            submitChief: { chief, choiceID, note, displayed in
                answers.answerChief(chief, choiceID: choiceID, note: note, model: model) {
                    canConfirmTestAnswer && displayed()
                }
            },
            openWorkspace: { [model, $needsPath] recordID, workspaceID in
                guard PhoneRoot.canOpen(workspaceID: workspaceID, recordID: recordID, in: model.hosts) else { return }
                $needsPath.wrappedValue = [.chat(recordID: recordID, workspaceID: workspaceID)]
            },
            showShip: { row in
                guard tab == .needsYou, needsPath.isEmpty, let target = shipping[row.id], target.row.stage == .readyToMerge,
                      target.row.archive == row.target, target.row.review?.number == row.number else { return }
                showShipping(target)
            },
            showProposal: inspect, showReview: inspect)
    }

    private var buildPath: [IdeasRoute]? {
        guard tab == .ideas, scenePhase == .active, !drawerOpen, showing == nil,
              !flow.isOpen, ideaRequest == nil, searchStart == nil,
              ideaFlow.sheet == nil, ideaFlow.viewing == nil else { return nil }
        return ideaPath
    }

    private var buildReceipt: PhoneBuildReceipt? {
        guard buildPath != nil else { return nil }
        // Subscribe here so a new visit redraws the buttons even if all rows are identical.
        let renderedVisit = buildVisit
        return PhoneBuildReceipt(model: model, ideas: ideas, visit: {
            guard buildVisit == renderedVisit, let path = buildPath else { return nil }
            return (renderedVisit, path)
        }, openChat: { row, chatID in
            opening.cancel()
            openRow(row, chatID: chatID)
        })
    }

    private var ideaDeletion: PhoneIdeaDelete.Source? {
        guard tab == .ideas, scenePhase == .active, !drawerOpen, showing == nil,
              !flow.isOpen, ideaRequest == nil, searchStart == nil,
              talk.phase == .idle, !dictation.isRunning else { return nil }
        return PhoneIdeaDelete.Source(model, flow: ideaFlow, path: ideaPath)
    }

    @ViewBuilder private func ideasDestination(_ route: IdeasRoute) -> some View {
        let back: @MainActor @Sendable () -> Void = { [$ideaPath] in
            if !$ideaPath.wrappedValue.isEmpty { $ideaPath.wrappedValue.removeLast() }
        }
        // Card A1803: the link of "Started in <project>" goes back to the Asks page.
        let showAsks: @MainActor @Sendable () -> Void = { [$ideaPath, ideas] in
            $ideaPath.wrappedValue = []
            ideas.x.showAsks()
        }
        switch route {
        case .idea(let ideaID):
            PhoneIdeaLive(
                model: model, ideas: ideas, flow: ideaFlow, ideaID: ideaID, back: back, openTalk: { [$ideaPath] in $ideaPath.wrappedValue.append(.talk($0)) },
                showAsks: showAsks)
        case .post(let postID):
            if let values = ideas.x.values(ofPost: postID, now: Date()) {
                XPostScreen(values: values, build: ideas.x.buildChoices, actions: ideas.x.postActions(back: back, showAsks: showAsks))
            } else {
                PhoneNothingToShow(text: XStore.postGone, back: back)
            }
        case .talk(let talkID):
            PhoneTalkLive(
                ideas: ideas, talk: talk, dictation: dictation, talkID: talkID, back: back,
                openIdea: { [$ideaPath] in $ideaPath.wrappedValue.append(.idea($0)) },
                resume: { [$ideaPath] title in
                    // Resume goes back to the Ideas tab and takes the talk up there (CONTRACTS-11.md 7.7).
                    $ideaPath.wrappedValue = []
                    talk.resume(talkID: talkID, title: title)
                })
        }
    }

    private var values: WorkspacesValues {
        PhoneRoot.workspacesValues(
            hosts: model.hosts, facts: model.chatFacts, notificationsOff: notifier.notificationsOff, now: Date(), newer: model.newerHosts.shown)
    }

    private var actions: WorkspacesActions {
        WorkspacesActions(
            open: { _ in },
            tryAgain: { [model] in model.start(recordID: $0) },
            pairAgain: { [model, flow] recordID in
                if let record = model.hosts.first(where: { $0.id == recordID })?.record { flow.pairAgain(record) }
            },
            openSettings: { PhoneRoot.openSettings() },
            openOnRecord: { [model] recordID, workspace in
                guard PhoneRoot.canOpen(workspaceID: workspace.id, recordID: recordID, in: model.hosts) else { return }
                path.append(.chat(recordID: recordID, workspaceID: workspace.id))
            },
            makeWorkspace: { [model] project in
                let workspaceID = try await model.newWorkspace(projectID: project.projectID, on: project.recordID)
                let route = PhoneLiveRoute.chat(recordID: project.recordID, workspaceID: workspaceID)
                madeHere.insert(route)
                path = [route]
            },
            closeNewer: { [model] in model.closeNewerBanner($0) },
            machineHealth: machineHealth,
            network: network,
            phoneBridge: phoneBridge)
    }

    /// A screen of `stack`: the path of the Workspaces tab, or of Needs you.
    @ViewBuilder private func destination(_ route: PhoneLiveRoute, in stack: Binding<[PhoneLiveRoute]>) -> some View {
        let back: @MainActor @Sendable () -> Void = {
            if !stack.wrappedValue.isEmpty { stack.wrappedValue.removeLast() }
        }
        switch route {
        case .chat(let recordID, let id):
            PhoneChatLive(
                model: model, talk: talk, dictation: dictation, recordID: recordID, workspaceID: id, back: back,
                openTerminal: { stack.wrappedValue.append(.terminal(recordID: recordID, workspaceID: id)) }, hostRow: actions,
                startsChat: madeHere.contains(route), visible: stack.wrappedValue.last == route,
                canRecover: {
                    loaded && stack.wrappedValue.last == route && scenePhase == .active && !drawerOpen && showing == nil
                        && ideaFlow.sheet == nil && ideaFlow.viewing == nil
                        && ((tab == .workspaces && path.last == route) || (tab == .needsYou && needsPath.last == route))
                })
        case .terminal(let recordID, let id):
            PhoneTerminalLive(model: model, recordID: recordID, workspaceID: id, back: back, hostRow: actions)
        }
    }
}

/// The sheets the drawer opens over every place.
enum PhoneRootSheet: Hashable, Identifiable {
    case newWorkspace, homeStart, machines
    case needsAgent(PhoneAgentDetails.Target)
    case settings(recordID: String?)
    case archive(PhoneArchiveTarget?)
    /// The Ship sheet of a workspace, from a row of Ready to ship.
    case ship(PhoneGitKey)
    var id: Self { self }
}

extension PhoneRoot {
    /// The route of the chat kept in `lastChat` ("record\nworkspace"), once its host has caught up and still holds
    /// it; nil before, and for a workspace that is gone.
    static func lastChatRoute(_ kept: String, hosts: [PhoneHost]) -> PhoneLiveRoute? {
        var opening = PhoneOpening()
        opening.begin(home: false, saved: kept, hosts: hosts)
        guard case .restore(let route) = opening.decision(hosts) else { return nil }
        return route
    }
}

/// A screen over the Ideas tab (card A1101): an idea, or a talk. Card
/// A1803: a post of X.
enum IdeasRoute: Hashable, Sendable {
    case idea(String)
    case talk(String)
    case post(String)
}

/// The Ideas tab on the store and the talk of the app (card A1001). The
/// lists are asked when the tab first shows; the connection of the host asks
/// them again each time it is ready. Card A1101: the Voice sheet.
private struct PhoneIdeasLive: View {
    let model: PhoneModel
    let ideas: IdeasStore
    let talk: VoiceTalk
    /// Card A2803: Talk is dimmed while it runs.
    let dictation: Dictation
    /// Card A1501: the editor, and the photos of the rows.
    let flow: IdeaFlow
    let open: @MainActor @Sendable (String) -> Void
    let openTalk: @MainActor @Sendable (String) -> Void
    /// The filter the drawer asks for.
    let filterRequest: IdeasFilterRequest
    let showingBookmarks: Binding<Bool>
    /// Card A1803: a post's row, and a started ask.
    let openPost: @MainActor @Sendable (String) -> Void
    let openAsk: @MainActor @Sendable (String) -> Void

    @State private var voiceOpen = false

    private var values: IdeasValues {
        var values = PhoneRoot.ideasValues(
            ideas: ideas, talk: talk, hosts: model.hosts, now: Date(), pictures: flow.pictures, dictating: dictation.isRunning)
        values.filterRequest = filterRequest
        return values
    }

    var body: some View {
        IdeasScreen(
            values: values,
            actions: PhoneRoot.ideasActions(
                ideas: ideas, talk: talk, open: open, openTalk: openTalk, voice: { [$voiceOpen] in $voiceOpen.wrappedValue = true },
                compose: { [flow] in flow.compose($0) }, loadPhoto: { [flow] in await flow.pictures.load($0, .thumb) }, openPost: openPost,
                openAsk: openAsk),
            showingBookmarks: showingBookmarks)
            .task { await ideas.refreshAll() }
            .sheet(isPresented: $voiceOpen) {
                VoiceSheet(values: PhoneRoot.voiceSheetValues(talk: talk, ideas: ideas), actions: PhoneRoot.voiceSheetActions(talk: talk))
            }
    }
}

/// One talk (card A1101): what the list has at once, then the whole talk
/// (`read_talk`), asked again when the host becomes ready.
private struct PhoneTalkLive: View {
    let ideas: IdeasStore
    let talk: VoiceTalk
    /// Card A2803: Resume waits while it runs.
    let dictation: Dictation
    let talkID: String
    let back: @MainActor @Sendable () -> Void
    let openIdea: @MainActor @Sendable (String) -> Void
    /// Resume, with the title of the talk.
    let resume: @MainActor @Sendable (String) -> Void

    @State private var full: PhoneTalk?
    @State private var failure: String?
    @State private var attempt = 0

    private struct Load: Equatable {
        var attempt: Int
        var ready: Bool
    }

    var body: some View {
        Group {
            if let shown = full ?? ideas.talks.first(where: { $0.talkID == talkID }) {
                TalkScreen(
                    values: TalkValues.of(
                        shown, content: content, resume: PhoneRoot.talkResume(ideas: ideas, talk: talk, dictating: dictation.isRunning),
                        now: Date()),
                    back: back, retry: { attempt += 1 }, openIdea: openIdea, resume: { resume(shown.title) })
            } else if let failure {
                PhoneNothingToShow(text: "This talk could not be loaded. \(failure)", back: back)
            } else {
                TalkScreen(
                    values: TalkValues(title: "", date: "", detail: "", content: .loading, resume: .talking, now: Date()), back: back)
            }
        }
        .task(id: Load(attempt: attempt, ready: ideas.hostReady)) {
            do {
                full = try await ideas.readTalk(talkID)
                failure = nil
            } catch {
                // The screen went or asks again: the command was dropped, no failure to show.
                if Task.isCancelled { return }
                ideasLog.error("read_talk failed: \(String(describing: error), privacy: .public)")
                failure = IdeasStore.reason(error, host: ideas.hostName)
            }
        }
    }

    private var content: TalkContent {
        if let full { return .parts(full.timeline) }
        return failure.map(TalkContent.failed) ?? .loading
    }
}

/// One idea: what the list has at once, then the whole idea with its
/// transcript (`IdeasStore.read`), asked again when the host becomes ready.
private struct PhoneIdeaLive: View {
    let model: PhoneModel
    let ideas: IdeasStore
    /// Card A1501: Edit, the photos and their viewer.
    let flow: IdeaFlow
    let ideaID: String
    let back: @MainActor @Sendable () -> Void
    /// Card A1101: "From the talk of <date>" opens the talk.
    let openTalk: @MainActor @Sendable (String) -> Void
    /// Card A1803: the link of "Started in <project>".
    let showAsks: @MainActor @Sendable () -> Void
    @Environment(\.phoneDeleteIdea) private var deletion
    @Environment(\.phoneBuildReceipt) private var receipt

    @State private var full: PhoneIdea?
    /// Card A1803: the Build it sheet, and "Started in <project>" after it.
    @State private var building = false
    @State private var started: BuildStartedNote?
    @State private var failure: String?
    @State private var attempt = 0

    private struct Load: Equatable {
        var attempt: Int
        var ready: Bool
    }

    private func copyAction(_ idea: PhoneIdea) -> (@MainActor @Sendable () -> Void)? {
        #if os(iOS)
        guard let target = PhoneIdeaLink.copyTarget(idea, model: model, ideas: ideas) else { return nil }
        return { [model, ideas] in
            PhoneIdeaLink.copy(target, idea: idea, model: model, ideas: ideas, write: PhoneIdeaLink.write)
        }
        #else
        return nil
        #endif
    }

    var body: some View {
        Group {
            // The version that waits, or the newest of the list and the whole idea read (CONTRACTS-15.md 4.3).
            if let idea = IdeaFlow.newest(ideas.version(ideaID), ideas.wasDeleted(ideaID) ? nil : full) {
                IdeaScreen(
                    values: IdeaValues.of(
                        idea, pending: ideas.isPending(ideaID), refused: ideas.refused[ideaID], transcript: transcript(of: idea), now: Date(),
                        talkStarted: ideas.talks.first { $0.talkID == idea.talkID }?.started,
                        photos: idea.photos.map { flow.pictures.tile($0, .large) }),
                    back: back, retry: { attempt += 1 }, openTalk: openTalk,
                    edit: { [flow, full] in flow.edit(ideaID, base: full) },
                    openPhoto: { [flow] index in flow.open(idea.photos, at: index) },
                    loadPhoto: { [flow] in await flow.pictures.load($0, .large) },
                    // An idea that waits is not on the host yet: Build it has nothing to start from.
                    build: ideas.isPending(ideaID) ? nil : { @MainActor @Sendable [$building] in $building.wrappedValue = true },
                    copyLink: copyAction(idea), delete: building ? nil : deletion?.action(idea)?.ask)
                .onChange(of: building) {
                    if building {
                        started = nil
                        deletion?.session.invalidate()
                    }
                }
                .sheet(isPresented: $building) {
                    BuildItSheet(
                        source: .idea(id: ideaID, title: idea.title), choices: ideas.x.buildChoices,
                        start: { [ideas, $started] request, askID in
                            try await BuildStartedNote.start(request, askID, choices: ideas.x.buildChoices, receipt: receipt, in: $started) {
                                try await ideas.x.startBuild(request, askID: askID)
                            }
                        })
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if started != nil {
                        BuildStartedBanner(shown: $started, showAsks: showAsks)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.bottom, PhoneTheme.X.bannerBottom)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else {
                PhoneNothingToShow(text: PhoneRoot.ideaGone, back: back)
            }
        }
        .task(id: Load(attempt: attempt, ready: ideas.hostReady)) {
            guard full == nil else { return }
            do {
                full = try await ideas.read(ideaID)
                failure = nil
            } catch {
                // The screen went or asks again: the command was dropped, no failure to show.
                if Task.isCancelled { return }
                ideasLog.error("read_idea failed: \(String(describing: error), privacy: .public)")
                failure = IdeasStore.reason(error, host: ideas.hostName)
            }
        }
    }

    private func transcript(of idea: PhoneIdea) -> IdeaTranscript {
        if let full { return .lines(IdeaValues.lines(of: full.transcript)) }
        // A typed or shared idea has no talk: nothing to wait for.
        if idea.source != PhoneIdea.Source.voice { return .lines([]) }
        return failure.map(IdeaTranscript.failed) ?? .loading
    }
}

/// The chat of a workspace on a record: the newest chat of it is watched
/// when this screen opens, unless a chat of it is watched already.
private struct PhoneChatLive: View {
    let model: PhoneModel
    /// Card A2803: the mic of the composer, off while the talk runs.
    let talk: VoiceTalk
    let dictation: Dictation
    let recordID: String
    let workspaceID: String
    let back: @MainActor @Sendable () -> Void
    let openTerminal: @MainActor @Sendable () -> Void
    /// The buttons of the row of the host, as the list has them.
    let hostRow: WorkspacesActions
    /// This phone made the workspace: its first chat starts by itself.
    var startsChat = false
    var visible = true
    let canRecover: @MainActor () -> Bool

    @State private var opened = false
    /// The chat on screen was made from the screen of a workspace with no chat.
    @State private var madeFirst = false

    var body: some View {
        Group {
            if let values = PhoneRoot.chatValues(of: model, recordID: recordID, workspaceID: workspaceID) {
                let key = PhoneGitKey(recordID: recordID, workspaceID: workspaceID)
                let chips = PhoneRoot.chatChips(of: model, key, values: values)
                let changes = PhoneChangesEntry.live(model, key)
                ChatScreen(
                    values: values, actions: actions, focusOnOpen: madeFirst,
                    stage: PhoneRoot.chatStage(of: model, key, values: values),
                    ship: chips.ship, changes: changes, counts: chips.counts,
                    preview: visible ? PhoneChangesPreview.live(model, entry: changes, values: values) : nil,
                    agentCalls: { visible ? PhoneAgentCalls(model, values: values) : nil },
                    artifacts: { visible ? PhoneArtifacts(model, calls: $0) : nil },
                    accountWait: PhoneChatLimit(model: model, values: values, active: canRecover))
                    .environment(\.phoneChatCaptions, { [model] calls in
                        PhoneRoot.chatCaptions(for: key, model: model, calls: calls)
                    })
                    .environment(\.phoneWorkspaceFacts, { [model] calls in
                        PhoneWorkspaceFacts(key, model: model, calls: calls)
                    })
            } else if let values = PhoneRoot.startValues(of: model, recordID: recordID, workspaceID: workspaceID) {
                WorkspaceStartScreen(
                    values: values, back: back, openTerminal: openTerminal, hostActions: hostRow,
                    newChat: { [actions] in
                        try await actions.newChat()
                        madeFirst = true
                    },
                    startsChat: startsChat && visible)
            } else if opened {
                PhoneNothingToShow(text: PhoneRoot.nothingToShow(host: PhoneRoot.hostName(of: model, recordID: recordID)), back: back)
            } else {
                PhoneTheme.Color.bg.ignoresSafeArea()
            }
        }
        // A terminal opened from the drawer puts the chat below it. Only watch it once it is shown.
        .onChange(of: visible, initial: true) {
            guard visible else { return }
            PhoneRoot.chatScreenOpened(model: model, recordID: recordID, workspaceID: workspaceID)
            opened = true
        }
        // A chat made elsewhere (the Mac) in a workspace that had none comes on screen.
        .onChange(of: PhoneRoot.chatIDs(of: model, recordID: recordID, workspaceID: workspaceID)) {
            guard visible else { return }
            PhoneRoot.chatScreenOpened(model: model, recordID: recordID, workspaceID: workspaceID)
        }
    }

    private var actions: ChatActions {
        PhoneRoot.chatActions(
            of: model, recordID: recordID, workspaceID: workspaceID, back: back, openTerminal: openTerminal, hostRow: hostRow,
            dictation: dictation, talking: { [talk] in talk.isRunning })
    }
}

/// The terminal of a workspace on a record: its first terminal is watched
/// when this screen opens, unless one of that workspace is watched already.
private struct PhoneTerminalLive: View {
    let model: PhoneModel
    let recordID: String
    let workspaceID: String
    let back: @MainActor @Sendable () -> Void
    /// The buttons of the row of the host, as the list has them.
    let hostRow: WorkspacesActions

    @State private var opened = false

    var body: some View {
        Group {
            if let values = PhoneRoot.terminalValues(of: model, recordID: recordID, workspaceID: workspaceID) {
                TerminalScreen(values: values, actions: PhoneRoot.terminalActions(of: model, recordID: recordID, back: back, hostRow: hostRow))
            } else if opened {
                PhoneNothingToShow(text: PhoneRoot.nothingToShow(host: PhoneRoot.hostName(of: model, recordID: recordID)), back: back)
            } else {
                PhoneTheme.Color.bg.ignoresSafeArea()
            }
        }
        .onAppear {
            PhoneRoot.terminalScreenOpened(model: model, recordID: recordID, workspaceID: workspaceID)
            opened = true
        }
    }
}

/// A screen that has nothing to show, with the way back: a workspace that
/// is gone, or one with no chat or terminal yet. Never a dead end.
struct PhoneNothingToShow: View {
    let text: String
    let back: @MainActor @Sendable () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                PhoneBackButton(action: { back() })
                Spacer(minLength: 0)
            }
            .frame(minHeight: PhoneTheme.Head.height)
            Text(text)
                .phoneFont(PhoneTheme.Workspaces.detailSize)
                .foregroundStyle(PhoneTheme.Color.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, PhoneTheme.Workspaces.groupTopFirst)
                .accessibilityIdentifier("nothing.text")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.nothing")
    }
}

/// What a start made: the live parts, or why there are none.
enum PhoneLaunch {
    case ready(
        model: PhoneModel, life: SystemPhoneLife, flow: PairingFlow, notifier: LocalNotifier, ideas: IdeasStore, talk: VoiceTalk,
        dictation: Dictation)
    /// The model could not be made (no folder for the app, no fixture).
    case failed
}

/// Makes the model of a start once, and again when the owner asks after a
/// failure.
@MainActor
@Observable
final class PhoneLauncher {
    let start: PhoneStart
    private(set) var attempt = 0
    @ObservationIgnored private var built: PhoneLaunch?

    init(start: PhoneStart) {
        self.start = start
    }

    var launch: PhoneLaunch {
        _ = attempt
        if let built { return built }
        // The launch of the process (`PhoneRoot.launchAtStart`), once, when it
        // is for this start and did not fail.
        if attempt == 0, let early = Self.atStart, early.start == start, case .ready = early.launch {
            built = early.launch
            return early.launch
        }
        let made = PhoneRoot.launch(start)
        if Self.atStart?.start == start, case .failed = Self.atStart?.launch {
            Self.atStart = (start, made)
        }
        built = made
        return made
    }

    func retry() {
        built = nil
        attempt += 1
    }

    /// What `PhoneRoot.launchAtStart` made for the whole process, once.
    static var atStart: (start: PhoneStart, launch: PhoneLaunch)?
}

/// The live app, or the screen of a start that failed.
struct PhoneLaunchView: View {
    let launcher: PhoneLauncher

    var body: some View {
        switch launcher.launch {
        case .ready(let model, let life, let flow, let notifier, let ideas, let talk, let dictation):
            PhoneLiveRoot(model: model, life: life, flow: flow, notifier: notifier, ideas: ideas, talk: talk, dictation: dictation)
        case .failed:
            PhoneStartFailed(retry: { launcher.retry() })
        }
    }
}

/// The start failed: the text, and "Try again" (never a dead end).
private struct PhoneStartFailed: View {
    static let text = "Bastion could not open its storage on this phone. Restart the phone, then try again."
    let retry: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Approval.buttonsTop) {
            Text(Self.text)
                .phoneFont(PhoneTheme.Chat.ownerSize, .medium, lineHeight: PhoneTheme.Chat.ownerLine)
                .foregroundStyle(PhoneTheme.Color.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("start.text")
            Button(action: retry) {
                Text(PairingTexts.tryAgain)
                    .phoneFont(PhoneTheme.Approval.buttonSize, .semibold)
                    .foregroundStyle(PhoneTheme.Color.bg)
                    .padding(.horizontal, PhoneTheme.Approval.inside)
                    .frame(maxWidth: .infinity)
                    .phoneMinHeight(PhoneTheme.Approval.buttonHeight, text: PhoneTheme.Approval.buttonSize)
                    .background(Capsule().fill(PhoneTheme.Color.text))
                    .contentShape(Capsule())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel(PairingTexts.tryAgain)
            .accessibilityIdentifier("start.tryAgain")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        .dynamicTypeSize(...PhoneTheme.largestTextSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.start")
    }
}

extension PhoneRoot {
    /// The model of a start. `.live`: `folder.prepare()` (an error is thrown:
    /// the start screen shows its text and "Try again", and no record is read
    /// or written; `launch` logs the cause), the records and `pairing.json` of `folder`,
    /// `KeychainDeviceKeys(service: PhoneFolder.keychainService)`,
    /// `PhoneTheme.nextFreeColor`, the build of the bundle. `.fixture`: the
    /// folder of `FixtureHost.folder(in: folder.url)` (the app passes
    /// `FixtureHost.parent`, a temporary folder), the keys of
    /// `FixtureHost.keys()`, and `FixtureDialer` for every endpoint (card
    /// A715), with `hasTailnet` true; the fixture exists only in a debug or
    /// Simulator build, so that branch is inside the same `#if` as
    /// `FixtureHost`. `.sample` has no model: it throws.
    /// Nothing is started.
    static func model(for start: PhoneStart, folder: PhoneFolder, life: any PhoneLife, names: any DeviceName) throws -> PhoneModel {
        switch start {
        case .live:
            // The data and the keys of a build of the old name move first,
            // so that the hosts stay paired (OldName, 28 Nov 2026).
            try OldName.moveFolder(to: folder.url)
            try OldName.moveKeychainItems(from: OldName.prefix + ".phone.keys", to: PhoneFolder.keychainService, dataProtection: true)
            // Without the mark a record would go into a backup and come back
            // on another phone with no key: so nothing is read or written.
            try folder.prepare()
            // Protected or damaged records need the storage retry screen, never a new pairing.
            _ = try folder.records.load()
            let model = PhoneModel(
                records: folder.records, pairing: folder.pairing, keys: KeychainDeviceKeys(service: PhoneFolder.keychainService), life: life,
                names: names, colorFor: PhoneTheme.nextFreeColor, build: appBuild)
            model.firstLaunchFolder = folder
            model.loadModelPreferences(.standard)
            return model
        case .fixture:
            #if DEBUG || targetEnvironment(simulator)
            // Card A3101: `--away-mac` adds a second Mac that never answers.
            let away = ProcessInfo.processInfo.arguments.contains("--away-mac")
            let fixture = try FixtureHost.folder(in: folder.url, away: away)
            // Card A725: `--newer-host` makes the fixture a host newer than this app.
            let newer = ProcessInfo.processInfo.arguments.contains("--newer-host")
            // Card A3000: `--chief` makes the fixture a host that knows Chief, with the sample of `ChiefSamples`.
            let chief = ProcessInfo.processInfo.arguments.contains("--chief")
            // Card A1713: the progress of the sample workspaces, and with
            // `--setup-failed` a workspace whose setup failed (`NeedsYouFixture`).
            let setupFailed = ProcessInfo.processInfo.arguments.contains("--setup-failed")
            // The fixture forgets the banners closed in a run before: each start shows them.
            UserDefaults.standard.removePersistentDomain(forName: FixtureHost.defaultsSuite)
            return PhoneModel(
                records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: life, names: names,
                colorFor: PhoneTheme.nextFreeColor, build: appBuild,
                makeDialer: { NeedsYouFixture.dialer(FixtureHost.dialer($0, newer: newer, chief: chief), setupFailed: setupFailed) },
                hasTailnet: { true },
                defaults: UserDefaults(suiteName: FixtureHost.defaultsSuite) ?? .standard)
            #else
            throw PhoneStartError.noFixture
            #endif
        case .sample:
            throw PhoneStartError.noModel
        }
    }

    static func liveScreen(model: PhoneModel, flow: PairingFlow, access: PhoneHomeAccess) -> PhoneRootScreen {
        if model.hosts.isEmpty && !flow.isOpen && (pairingState(of: model) == nil || access.ownsRequest(model)) {
            return .workspaces
        }
        return screen(hosts: model.hosts, pairingState: pairingState(of: model), flowOpen: flow.isOpen)
    }

    /// `pairing` when `hosts` is empty, `pairingState` is set, or the flow
    /// is open (`PairingFlow.isOpen`: a link, the scanner, "Pair again");
    /// else `workspaces`.
    static func screen(hosts: [PhoneHost], pairingState: PairingState?, flowOpen: Bool) -> PhoneRootScreen {
        hosts.isEmpty || pairingState != nil || flowOpen ? .pairing : .workspaces
    }

    /// The values of the workspaces screen from the model (9.1): the
    /// workspaces of every host (`WorkspaceList`), each with the machine of
    /// its record (name, short name, color) and its age at `now` (from the
    /// newest `active_ms` of its chats, else the `created_ms` of the
    /// workspace); the dot of
    /// each by `AgentDot.of(chat:seenSeq:lastTurnFailed:)` over its chats, as
    /// the Mac app computes it. Recorded failures show even for an unopened
    /// chat. Older hosts use only facts from a watched session. The organization of the
    /// first host and its account (`WorkspacesValues.account`), the host
    /// pill of the first record; `catchingUp` when any
    /// host catches up; one `PairedHostRow` for each host whose `row` is
    /// set, in the order of the records; `notificationsOff` as given.
    ///
    /// What the Mac app does, which the phone follows (`WorkspaceList`,
    /// `WorkController`, `AgentDot`): the Mac lists a workspace of any state
    /// but `archived` and `restoring`; it has no group of "in progress" or
    /// "done" from data (only organization and project), so the phone shows
    /// one list with no group head, in the order of the screen (the dot, then
    /// the newest first); a name and its line: a workspace that is being
    /// made or failed shows its step text, as `WorkspaceList` has it; a ready
    /// one shows the word of its dot (`AgentDot.label`), and for "needs you"
    /// the tool of the approval, as the Mac's notification says it ("Approve
    /// or deny: <tool>"), only when that chat waits now and its tool is
    /// known. A workspace is known by its record and its ID: `recordIDs`.
    /// The pill of the first record has no color (`hostMuted`) while that host
    /// shows a row; the machine of a workspace keeps its own.
    /// `machines` (card A3101): each host with its state and the count of
    /// its listed workspaces, of those working and of those that need the
    /// owner.
    static func workspacesValues(
        hosts: [PhoneHost], facts: [String: PhoneChatFacts], notificationsOff: Bool, now: Date, newer: Set<String> = []
    ) -> WorkspacesValues {
        let first = hosts.first
        let organization = first?.work.organizations.first
        let named = organization?.name ?? ""
        let account = organization?.accounts.first?.name ?? ""
        // One list, in the order of the screen. The Mac app has no group of
        // work from data, so neither has the phone.
        var rows: [(recordID: String, workspace: PhoneWorkspace)] = []
        for host in hosts {
            let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
            let outcomes = host.displayTurns()
            // Card A3011 (CONTRACTS-30.md 11.1 rule 2): Chief's own workspace is the Chief tab, not a row.
            for space in host.work.workspaces where isListed(space) && !host.work.isChiefWorkspace(space.workspaceID) {
                let own = chats[space.workspaceID] ?? []
                let progress = host.work.progress[space.workspaceID]
                let item = workspace(space, on: host, chats: own, facts: facts, now: now, progress: progress)
                var setAside = false
                let turns = own.compactMap { chat -> BNChatTurnOutcome? in
                    let outcome = outcomes[chat.chatID]
                    if chat.failureFlag(for: outcome, in: space) == true {
                        setAside = true
                        return nil
                    }
                    return outcome
                }
                rows.append((host.id, item.displaying(turns, singleChat: own.count == 1,
                                                      hasNextStep: progress?.next.isEmpty == false, setAside: setAside)))
            }
        }
        rows.sort { before($0, $1) }
        return WorkspacesValues(
            organization: named.isEmpty ? (first?.record.name ?? "") : named,
            account: account.isEmpty ? nil : account,
            host: first.map { machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute),
            hostMuted: first?.row != nil,
            workspaces: rows.map(\.workspace), recordIDs: rows.map(\.recordID),
            // A host that shows its row shows that, not the bar: its model keeps it catching up.
            catchingUp: hosts.contains { $0.catchingUp && $0.row == nil },
            hostRows: hosts.compactMap { host in host.row.map { PairedHostRow(recordID: host.id, name: host.record.name, row: $0) } },
            notificationsOff: notificationsOff, projects: projects(of: hosts),
            newerHosts: hosts.filter { newer.contains($0.id) }.map(newerBanner),
            machines: hosts.map { host in
                let states = rows.filter { $0.recordID == host.id }.map(\.workspace.state)
                return PhoneMachineRow(
                    recordID: host.id, machine: machine(of: host.record), address: PairingAddress.text(of: host.record.endpoint),
                    link: PhoneMachineRow.link(of: host), workspaces: states.count, working: states.filter { $0 == .working }.count,
                    needsYou: states.filter { $0 == .needsYou }.count)
            })
    }

    /// Card A725. The banner of `host`, newer than this app.
    static func newerBanner(_ host: PhoneHost) -> NewerHostBanner {
        NewerHostBanner(recordID: host.id, name: NewerHosts.shownName(host.record.name))
    }

    /// What "New workspace" offers: the git projects of each host that is
    /// connected now (a plain folder has one workspace and gets no more), in
    /// the order of the records, then by name.
    static func projects(of hosts: [PhoneHost]) -> [PhoneProject] {
        hosts.filter { $0.state == .ready && $0.row == nil }.flatMap { host in
            host.work.projects
                // Card A3011: never Chief's project, in any picker (11.1 rule 2).
                .filter { $0.kind == .git && !$0.chief }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map {
                    PhoneProject(
                        recordID: host.id, projectID: $0.projectID, name: $0.name, machine: machine(of: host.record),
                        face: ProjectFace.of($0))
                }
        }
    }

    /// The screen of a workspace with no chat yet, or nil when it has one, is
    /// gone, or its host has not said yet (catching up).
    static func startValues(of model: PhoneModel, recordID: String, workspaceID: String) -> WorkspaceStartValues? {
        guard
            let host = model.hosts.first(where: { $0.id == recordID }), !host.catchingUp,
            let space = host.work.workspaces.first(where: { $0.workspaceID == workspaceID }), isListed(space),
            host.work.chats(ofWorkspace: workspaceID).isEmpty
        else { return nil }
        let row = workspace(space, on: host, chats: [], facts: model.chatFacts, now: Date())
        let phase: WorkspaceStartValues.Phase
        switch space.state {
        case .creating: phase = .settingUp(WorkspaceList.stepText(space.step))
        case .ready: phase = .ready
        case .failed: phase = .failed(row.detail)
        default: phase = .unavailable(PhoneMoveRows.detail(of: space.state) ?? row.detail)
        }
        return WorkspaceStartValues(workspace: row, phase: phase, hostRow: hostRow(of: host), waiting: host.row != nil || host.state != .ready)
    }

    /// The chats of a workspace on a record, by ID: a chat that comes or goes
    /// while its screen shows.
    static func chatIDs(of model: PhoneModel, recordID: String, workspaceID: String) -> [String] {
        model.hosts.first { $0.id == recordID }?.work.chats(ofWorkspace: workspaceID).map(\.chatID) ?? []
    }

    /// The values of the chat screen of the workspace `workspaceID` from the
    /// chat that the model watches (its state, `chatCatchingUp`, `hasOlder`,
    /// `isLoadingOlder`), or nil when the model watches none. Each approval
    /// that waits is a block `.approval` whose `request` is set, with
    /// `answering` from `model.answersOnTheirWay` and `answerFailed` from
    /// `model.failedAnswers` for its chat and request (card A716). `hostRow`
    /// is the row that the host of the chat shows now (section 10).
    static func chatValues(of model: PhoneModel, workspaceID: String) -> ChatValues? {
        chatValues(of: model, recordID: nil, workspaceID: workspaceID)
    }

    /// `chatValues` for the chat of `recordID`: nil when the chat that the
    /// model watches is on another record (two records may hold the same
    /// workspace ID). With no `recordID`, the record of the watched chat.
    static func chatValues(of model: PhoneModel, recordID wanted: String?, workspaceID: String) -> ChatValues? {
        guard
            let chat = model.chat, let recordID = model.chatRecordID, wanted == nil || wanted == recordID,
            let host = model.hosts.first(where: { $0.id == recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == workspaceID })
        else { return nil }
        let chats = host.work.chats(ofWorkspace: workspaceID)
        let listed = host.work.chats.first { $0.chatID == chat.chatID }
        let drawn = drawnState(of: chat, catchingUp: model.chatCatchingUp)
        let record = drawn.chat.chatID == chat.chatID ? drawn.chat : (listed ?? drawn.chat)
        guard record.workspaceID.isEmpty || record.workspaceID == workspaceID else { return nil }
        let facts = model.chatFacts
        let thread = host.work.isChiefWorkspace(workspaceID)
        let content = chatContent(
            of: ChatBlocksInput(
                chatID: chat.chatID, state: drawn, machine: machine(of: host.record), answers: model.answersOnTheirWay,
                failed: model.failedAnswers, timeZone: .current, locale: .current, agents: host.work.agents, thread: thread))
        // The model and the effort come from the host's list first, as on the Mac (`record(of:)`): it takes
        // every `chat_upserted` in order, while the stream's copy misses one that lands before its first snapshot.
        let source = listed ?? record
        let state = record.state
        let clock = model.hostClock(of: recordID)
        let current = !thread && !model.chatCatchingUp && !host.catchingUp && PhoneMachineRow.link(of: host) == .connected
            && drawn.chat.chatID == chat.chatID && drawn.chat.workspaceID == workspaceID
        var values = ChatValues(
            workspace: workspace(space, on: host, chats: chats, facts: facts, now: Date()),
            tabs: chats.map { tab in
                let selected = tab.chatID == chat.chatID
                return PhoneChatTab(
                    id: tab.chatID, title: tab.title.isEmpty ? "New chat" : tab.title, state: PhoneAgentState(dot(of: tab, facts: facts, on: host)),
                    selected: selected, activity: PhoneChatTab.activity(of: tab, clock: clock),
                    preview: current && selected && drawn.lastSeq >= tab.lastSeq ? PhoneChatTab.preview(in: content.blocks) : nil)
            },
            blocks: content.blocks, attachmentNames: content.attachmentNames,
            model: model.modelLists.name(of: source.model, agent: source.agent, host: recordID),
            effort: ModelChoices.effortName(source.effort),
            catchingUp: model.chatCatchingUp, chatID: chat.chatID, running: state == .starting || state == .running || state == .compacting,
            hasOlder: drawn.hasOlder, loadingOlder: chat.isLoadingOlder, hostRow: hostRow(of: host), modelID: source.model,
            effortID: source.effort, newerHost: model.newerHosts.shown.contains(recordID) ? newerBanner(host) : nil,
            retry: retryRow(of: drawn), steers: ChatCapabilities(source.capabilities).canSteer, connected: host.state == .ready)
        values.projectID = space.projectID
        if !space.projectID.isEmpty {
            values.workspace.projectFace = ProjectFace.of(host.work.projects.first { $0.projectID == space.projectID })
        }
        values.recordID = recordID
        if current, state == .running, PhoneWorkingLine.label(for: values) != nil,
           model.hosts.count(where: { $0.id == recordID }) == 1,
           model.connection(ofRecord: recordID) != nil {
            values.workingModel = PhoneWorkingModel.resolve(values, state: drawn, host: host, lists: model.modelLists)
        }
        values.emptyForQuickStart = space.state == .ready && !thread && !host.catchingUp
            && (source.state == .idle || source.state == .exited) && (state == .idle || state == .exited)
            && source.queued == 0 && source.pendingApprovals == 0 && source.lastSeq == 0
            && drawn.lastSeq == 0 && drawn.queue.isEmpty && drawn.approvals.isEmpty && drawn.startSteps == nil
        if current, PhoneChatStarter.shows(values), let listed, listed.workspaceID == workspaceID,
           listed.parentChatID.isEmpty, record.parentChatID.isEmpty, listed.createdMs == record.createdMs,
           listed.nativeSessionID.isEmpty, record.nativeSessionID.isEmpty, !listed.hasRetry, !record.hasRetry,
           record.queued == 0, record.pendingApprovals == 0, record.lastSeq == 0,
           host.work.projects.count(where: { $0.projectID == space.projectID }) == 1,
           let project = host.work.projects.first(where: { $0.projectID == space.projectID }), !project.chief,
           project.kind == .git || project.kind == .folder,
           let source = model.choiceSource(chat.chatID, on: recordID) {
            values.draftSource = source
            values.draftStarters = project.kind == .git && !space.branch.isEmpty ? ChatDraftStarter.allCases : [.tests]
        }
        // Card A3011 (CONTRACTS-30.md 11.1 rules 3 and 5): the level chip of the head, and the drafts of Chief for this chat.
        values.level = levelChip(of: space, in: host.work)
        values.strip = ChiefStripRow.drafts(forChat: chat.chatID, in: host.work)
        return values
    }

    /// The chat that the screen drew last, and the model of the watch it
    /// was drawn from: a new `watchChat` makes a new model.
    private struct DrawnChat {
        weak var model: ChatModel?
        var state: ChatState
    }

    private static var drawnChat: DrawnChat?

    /// What the chat screen draws of `chat`. While it catches up
    /// (`chatCatchingUp`), its stream replays the history one event at a
    /// time: the screen keeps what it drew last in this watch (nothing, for
    /// a chat that just opened), and takes the whole chat at once when it is
    /// current. `chat.state` is not read meanwhile, so an event of the
    /// replay redraws nothing of the list.
    static func drawnState(of chat: ChatModel, catchingUp: Bool) -> ChatState {
        if catchingUp {
            if let drawn = drawnChat, drawn.model === chat { return drawn.state }
            return ChatState()
        }
        let state = chat.state
        drawnChat = DrawnChat(model: chat, state: state)
        return state
    }

    /// Card A1901. The retry line of a chat: its retry while the newest try
    /// shows (`RetryLine.shows`), or nil.
    static func retryRow(of state: ChatState) -> RetryRow? {
        guard let retry = state.retry, RetryLine.shows(retry.newest.retry) else { return nil }
        return RetryLine.row(retry, timeZone: .current, locale: .current)
    }

    /// The values of the terminal screen of the workspace `workspaceID` from
    /// the terminal that the model watches (`.live` content, its size,
    /// `catchingUp`, `notice`, `closed`) and the row of its host (`hostRow`),
    /// or nil when it watches none.
    static func terminalValues(of model: PhoneModel, workspaceID: String) -> TerminalValues? {
        terminalValues(of: model, recordID: nil, workspaceID: workspaceID)
    }

    /// `terminalValues` for the workspace of `recordID`: nil when the host of
    /// that record does not hold the workspace, or lists the watched terminal
    /// under another record only. With no `recordID`, the first record that
    /// holds the workspace.
    static func terminalValues(of model: PhoneModel, recordID wanted: String?, workspaceID: String) -> TerminalValues? {
        guard
            let terminal = model.terminal,
            let host = model.hosts.first(where: { ($0.id == wanted || wanted == nil) && holds($0, workspaceID: workspaceID) }),
            model.terminalRecordID == host.id,
            let space = host.work.workspaces.first(where: { $0.workspaceID == workspaceID })
        else { return nil }
        let listedHere = host.host.terminals.contains { $0.id == terminal.terminalID }
        let listedElsewhere = model.hosts.contains { $0.id != host.id && $0.host.terminals.contains { $0.id == terminal.terminalID } }
        if listedElsewhere && !listedHere { return nil }
        let tabs = terminalTabs(on: host, workspaceID: workspaceID, watched: terminal.terminalID)
        let chats = host.work.chats(ofWorkspace: workspaceID)
        return TerminalValues(
            workspace: workspace(space, on: host, chats: chats, facts: model.chatFacts, now: Date()), tabs: tabs, content: .live(terminal),
            catchingUp: terminal.catchingUp, terminalID: terminal.terminalID, size: terminal.size, notice: terminal.notice,
            closed: terminal.closed, hostRow: hostRow(of: host))
    }

    /// The actions of the chat screen on `model`: `selectChat` to
    /// `watchChat`, `send` to `PhoneModel.send`, `stop` to `interruptChat`,
    /// `answer` to `answer`, `loadOlder` to `loadOlder`. A tap on a tab
    /// watches that chat on `recordID` (the record of the screen); with none
    /// given, on the record of the chat that is watched, else on the one
    /// record that lists the chat; never on a record by its place in the list.
    /// "+" (`newChat`) makes a chat in `workspaceID` on `recordID`; with
    /// either one not given, in the workspace of the chat on screen. Card
    /// A2803: the mic dictates with `dictation` on the connection of that
    /// same record; `talking` turns it off.
    static func chatActions(
        of model: PhoneModel, recordID: String? = nil, workspaceID: String? = nil, back: @escaping @MainActor @Sendable () -> Void,
        openTerminal: @escaping @MainActor @Sendable () -> Void, hostRow: WorkspacesActions = .none, dictation: Dictation? = nil,
        talking: @escaping @MainActor @Sendable () -> Bool = { false }
    ) -> ChatActions {
        var actions = ChatActions(
            back: back, openTerminal: openTerminal,
            selectChat: { [model] chatID in
                let listed = model.hosts.filter { host in host.work.chats.contains { $0.chatID == chatID } }
                let record = recordID ?? model.chatRecordID ?? (listed.count == 1 ? listed[0].id : nil)
                if let record { model.watchChat(chatID, on: record) }
            },
            send: { [model] in try await model.send($0) },
            stop: { [model] in model.interruptChat() },
            answer: { [model] chatID, requestID, decision, choiceID in
                model.answer(chatID: chatID, requestID: requestID, decision: decision, choiceID: choiceID)
            },
            loadOlder: { [model] in model.loadOlder() }, hostRow: hostRow,
            newChat: { [model] in
                guard
                    let record = recordID ?? model.chatRecordID,
                    let workspace = workspaceID ?? model.chat.flatMap({ chat in
                        model.hosts.first { $0.id == record }?.work.chats.first { $0.chatID == chat.chatID }?.workspaceID
                    })
                else { throw PhoneCreateError.notConnected }
                try await model.newChat(inWorkspace: workspace, on: record)
            },
            choices: { [model] chatID in
                guard let record = recordID ?? model.chatRecordID else { return PhoneChoices() }
                return try await model.choices(ofChat: chatID, on: record)
            },
            choicesCurrent: { [model] source in
                let route = source.route
                return model.chatRecordID == route.recordID && model.chat?.chatID == route.chatID && !model.chatCatchingUp
                    && model.choiceSource(route.chatID, on: route.recordID) == source
            },
            pick: { [model] chatID, picked, effort in
                guard let record = recordID ?? model.chatRecordID else { throw PhoneCreateError.notConnected }
                try await model.pick(model: picked, effort: effort, chat: chatID, on: record)
            },
            startModelChat: { [model] choice in
                guard let record = recordID ?? model.chatRecordID,
                    let workspace = workspaceID ?? model.chat.flatMap({ current in
                        model.hosts.first { $0.id == record }?.work.chats.first { $0.chatID == current.chatID }?.workspaceID
                    })
                else { throw PhoneCreateError.notConnected }
                try await model.newChat(inWorkspace: workspace, on: record, choosing: choice)
            },
            defaultModel: { [model] in model.defaultNewChatModel },
            saveDefaultModel: { [model] in model.saveDefaultModel($0) },
            defaultEffort: { [model] in model.defaultNewChatEffort },
            effortChoices: { [model] in model.efforts(for: $0, from: $1) },
            saveDefaultEffort: { [model] in model.saveDefaultEffort($0, for: $1, from: $2) },
            dictation: dictation,
            dictationHost: { [model] in
                guard let record = recordID ?? model.chatRecordID else { return nil }
                return model.connection(ofRecord: record)
            },
            talking: talking)
        if let target = model.attachmentTarget(recordID: recordID, workspaceID: workspaceID) {
            actions.attachmentTarget = target
            actions.slashTarget = { [weak model, weak chat = model.chat, route = target.route] values in
                guard let model, let chat, model.chat === chat else { return nil }
                return PhoneSlashTarget.current(model, route: route, values: values)
            }
            actions.send = { try await target.send($0, []) }
            let welcome: @MainActor @Sendable () -> ChatValues? = { [weak model, weak chat = model.chat, route = target.route] in
                guard let model, let chat, model.chat === chat,
                    let current = PhoneRoot.chatValues(of: model, recordID: route.recordID, workspaceID: route.workspaceID),
                    current.chatID == route.chatID, PhoneChatStarter.shows(current) else { return nil }
                return current
            }
            actions.canStartPrompt = { choice in
                guard let current = welcome() else { return false }
                return PhoneChatStarter.choices(current).contains(choice)
            }
            actions.canDraftPrompt = { shown, choice in
                guard let source = shown.draftSource, let current = welcome(), current.draftSource == source,
                      current.projectID == shown.projectID, current.workspace.created == shown.workspace.created,
                      current.workspace.branch == shown.workspace.branch else { return false }
                return current.draftStarters.contains(choice)
            }
        }
        // Card A3011: the strip and the level chip, on the record of the screen, else of the chat on screen.
        actions.decide = { [model] actionID, decision, text in
            guard let record = recordID ?? model.chatRecordID else { throw PhoneCreateError.notConnected }
            try await model.decideChiefAction(actionID, decision, text: text, on: record)
        }
        actions.setLevel = { [model] level in
            guard let record = recordID ?? model.chatRecordID,
                let workspace = workspaceID ?? model.chat.flatMap({ current in
                    model.hosts.first { $0.id == record }?.work.chats.first { $0.chatID == current.chatID }?.workspaceID
                })
            else { throw PhoneCreateError.notConnected }
            try await model.setLevel(level, ofWorkspace: workspace, on: record)
        }
        return actions
    }

    /// The actions of the terminal screen on `model`: `selectTerminal` to
    /// `watchTerminal`, `input` and `fit` to the terminal model. A tap on a
    /// tab watches that terminal on `recordID` (the record of the screen);
    /// with none given, on the one record that lists it, else, when it lists
    /// none (a new terminal), on the only record there is. Never on the first
    /// of several.
    static func terminalActions(
        of model: PhoneModel, recordID: String? = nil, back: @escaping @MainActor @Sendable () -> Void,
        hostRow: WorkspacesActions = .none
    ) -> TerminalActions {
        TerminalActions(
            back: back,
            selectTerminal: { [model] terminalID in
                if let record = terminalRecord(of: terminalID, wanted: recordID, hosts: model.hosts) {
                    model.watchTerminal(terminalID, on: record)
                }
            },
            input: { [model] in model.terminal?.input($0) },
            fit: { [model] cols, rows in model.terminal?.fit(cols: cols, rows: rows) }, hostRow: hostRow)
    }

    /// The actions of the pairing screens on `model` (`PairingActions`):
    /// `pair` to `PhoneModel.pair`, `paired` to `PhoneModel.add` (4.7 step 4,
    /// cards A709 and A707), `done` to `endPairing`, `resolve` to
    /// `PairingAddress.resolve`, `camera` to `PairingScanner.access()` on iOS
    /// and `.none` on macOS.
    /// `onPaired` runs after `PhoneModel.add` (the notifier asks for the
    /// permission when the workspaces show, card A718 round two).
    static func pairingActions(of model: PhoneModel, onPaired: @escaping @MainActor @Sendable () -> Void = {}) -> PairingActions {
        PairingActions(
            pair: { [model] ask in
                try model.pair(
                    code: ask.code, phoneName: ask.phoneName, shownName: ask.shownName, host: ask.host, port: ask.port,
                    pairAgainRecordID: ask.pairAgainRecordID)
            },
            cancel: { [model] in model.cancelPairing() },
            tryAgain: { [model] in model.tryAgainPairing() },
            confirmOtherHost: { [model] in model.confirmOtherHost($0) },
            paired: { [model] in
                model.add($0)
                onPaired()
            },
            done: { [model] in model.endPairing() },
            openSettings: { PhoneRoot.openSettings() },
            camera: {
                #if os(iOS)
                PairingScanner.access()
                #else
                .none
                #endif
            },
            resolve: { await PairingAddress.resolve($0) })
    }

    /// A link that opened the app (`onOpenURL`, 5.2 step 4):
    /// `flow.openLink(url)`, which opens the flow and asks first; the
    /// pairing screens show by `screen`. It never starts a request by itself.
    static func open(_ url: URL, flow: PairingFlow) {
        flow.openLink(url)
    }
}

// MARK: The notifications (card A710)

/// Where a tap on a notification takes the app (7.2, 7.6).
enum PhoneNotificationRoute: Equatable, Sendable {
    /// No tap waits.
    case none
    /// The host of the tap is not current yet: wait for it.
    case wait
    /// No record or chat of this phone: the tap changes nothing.
    case drop
    /// The chat, on its record and in its workspace.
    case open(recordID: String, workspaceID: String, chatID: String)
}

extension PhoneRoot {
    /// The launch of the whole process, with no scene (card A710, 7.6): the
    /// app's `init` calls it, before iOS finishes the launch, also when iOS
    /// starts the app in the background for an action of a notification.
    /// Once: it makes the model of the start of `arguments` (`launch`), reads
    /// its records without dialing (`PhoneModel.loadRecords`), makes the
    /// notifier and calls `begin()`, so the one delegate is set. The view
    /// then uses the same model (`PhoneLauncher`). A start with no model
    /// (`--screen`) or one that failed does nothing more here.
    public static func launchAtStart(arguments: [String]) {
        guard PhoneLauncher.atStart == nil else { return }
        let start = start(for: arguments)
        guard start != .sample else { return }
        let made = launch(start)
        PhoneLauncher.atStart = (start, made)
        if case .ready(let model, _, _, let notifier, _, _, _) = made {
            model.loadRecords()
            notifier.begin()
            notifier.push?.begin()
        }
    }

    /// The Action Button uses the talk of the process, including one started in the app.
    public static func toggleVoiceAgent(foreground: @MainActor () async throws -> Void) async throws {
        guard case .ready(let model, _, _, _, _, let talk, _) = PhoneLauncher.atStart?.launch else {
            throw VoiceShortcutError(PhoneStartFailed.text)
        }
        try await talk.toggleFromShortcut(hostID: model.hosts.first?.id, foreground: foreground)
    }

    /// The push of the app (card A719, 7.3). It does nothing unless the key
    /// `BastionPush` of `Info.plist` is `YES` (`NO` in part 7) and the program
    /// has a bundle identifier. It reads the permission from `notifier`, which
    /// is the only place that asks for it.
    @MainActor static func pushHandler(
        model: PhoneModel, notifier: LocalNotifier, remote: @MainActor () -> (any PhoneRemoteRegistration)? = systemRemoteRegistration
    ) -> PushHandler {
        let flag = PushHandler.isEnabled(Bundle.main.object(forInfoDictionaryKey: "BastionPush"))
        let topic = Bundle.main.bundleIdentifier ?? ""
        let on = flag && !topic.isEmpty
        // iOS is not touched, not even made ready, while the flag is off.
        return PushHandler(
            model: model, enabled: on, environment: PushHandler.signedEnvironment(), topic: topic,
            permission: { await notifier.permission() }, remote: on ? remote() : nil)
    }

    /// The registration for remote notifications of iOS; none on macOS.
    @MainActor static func systemRemoteRegistration() -> (any PhoneRemoteRegistration)? {
        #if os(iOS)
        SystemPhoneRemoteRegistration()
        #else
        nil
        #endif
    }

    /// The device token that iOS gave (card A719). The app delegate of the app
    /// target (card A718) calls it from
    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    /// It goes to the handler that began last, whichever launch made it.
    /// Nothing when push is off in this build.
    @MainActor public static func pushTokenArrived(_ token: Data) {
        PushHandler.active?.tokenArrived(token)
    }

    /// iOS could not give a token (`didFailToRegisterForRemoteNotificationsWithError`).
    @MainActor public static func pushRegistrationFailed(_ error: any Error) {
        PushHandler.active?.registrationFailed(error)
    }

    /// The notification center of iOS (card A710); none on macOS.
    @MainActor static func systemNotificationCenter() -> (any PhoneNotificationCenter)? {
        #if os(iOS)
        SystemPhoneNotificationCenter()
        #else
        nil
        #endif
    }

    /// Where `opening` (`LocalNotifier.opening`) takes the app: the record
    /// whose `firstHostID` is `h`, and the chat `c` when that host lists it;
    /// `wait` while no record is read yet or that host is not current; else
    /// `drop`.
    static func notificationRoute(_ opening: PushPayload?, hosts: [PhoneHost]) -> PhoneNotificationRoute {
        guard let opening else { return .none }
        if hosts.isEmpty { return .wait }
        guard let host = hosts.first(where: { $0.record.firstHostID == opening.hostID }) else { return .drop }
        if let chat = host.work.chats.first(where: { $0.chatID == opening.chatID }) {
            return .open(recordID: host.id, workspaceID: chat.workspaceID, chatID: chat.chatID)
        }
        return host.state == .ready && !host.catchingUp ? .drop : .wait
    }

    /// A tap that has its route: that chat is watched and its screen shown
    /// over the workspaces (`setPath`); then the tap is done.
    @MainActor static func openNotification(
        _ route: PhoneNotificationRoute, model: PhoneModel, notifier: LocalNotifier, setPath: ([PhoneLiveRoute]) -> Void
    ) {
        switch route {
        case .none, .wait:
            return
        case .drop:
            notifier.opened()
        case .open(let recordID, let workspaceID, let chatID):
            if model.chatRecordID != recordID || model.chat?.chatID != chatID { model.watchChat(chatID, on: recordID) }
            setPath([.chat(recordID: recordID, workspaceID: workspaceID)])
            notifier.opened()
        }
    }
}

// MARK: The parts of the root (card A708)

/// Why a start has no model.
private enum PhoneStartError: Error, CustomStringConvertible {
    case noFixture, noModel

    var description: String {
        switch self {
        case .noFixture: "this build has no fixture"
        case .noModel: "a picture of the sample has no model"
        }
    }
}

extension PhoneAgentState {
    /// The dot of the chats of a workspace as the list draws it.
    init(_ dot: AgentDot) {
        switch dot {
        case .needsYou: self = .needsYou
        case .working: self = .working
        case .error: self = .failed
        case .unread: self = .unread
        case .idle: self = .idle
        }
    }
}

extension PhoneRoot {
    /// What the screens say when a workspace has no chat or no terminal to
    /// show: with a way back.
    static let nothingToShow = nothingToShow(host: "")

    /// What a workspace of the host `host` with no chat and no terminal shows.
    static func nothingToShow(host: String) -> String {
        "Nothing to show here yet. Open this workspace on \(ChatScreen.hostName(host)) to start a chat or a terminal."
    }

    /// The name of the record `recordID`, for the lines that name its host.
    static func hostName(of model: PhoneModel, recordID: String) -> String {
        model.hosts.first { $0.id == recordID }?.record.name ?? ""
    }

    /// The build of this app, sent in `hello` (information, 2.1).
    static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// The model, the life and the flow of a start; a start that cannot be
    /// made is logged with its cause and shown by `PhoneStartFailed`.
    static func launch(_ start: PhoneStart) -> PhoneLaunch {
        let life = SystemPhoneLife()
        do {
            let folder: PhoneFolder
            switch start {
            case .live:
                folder = try PhoneFolder.standard()
            case .fixture:
                #if DEBUG || targetEnvironment(simulator)
                folder = PhoneFolder(url: FixtureHost.parent)
                #else
                throw PhoneStartError.noFixture
                #endif
            case .sample:
                throw PhoneStartError.noModel
            }
            let model = try model(for: start, folder: folder, life: life, names: SystemDeviceName())
            let notifier = LocalNotifier(model: model, bundleIdentifier: Bundle.main.bundleIdentifier, makeCenter: systemNotificationCenter)
            #if os(iOS) && !targetEnvironment(simulator) && !DEBUG
            notifier.liveMorning = start == .live && NSClassFromString("XCTestCase") == nil
            #endif
            notifier.push = pushHandler(model: model, notifier: notifier)
            let buildDefaults: UserDefaults
            // Card A1803: the fixture host stands in for X's pictures too.
            // FixtureHost exists only in Debug and the Simulator, as above.
            #if DEBUG || targetEnvironment(simulator)
            let xFetch = start == .fixture ? FixtureHost.xPicture : XStore.download
            if start == .fixture {
                guard let suite = UserDefaults(suiteName: FixtureHost.defaultsSuite) else { throw PhoneStartError.noFixture }
                XStore.seedFixtureChoices(in: suite, arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))
                buildDefaults = suite
            } else {
                buildDefaults = .standard
            }
            #else
            let xFetch = XStore.download
            buildDefaults = .standard
            #endif
            let (ideas, talk) = ideasParts(model: model, folder: folder, shared: start == .live ? SharedFolder.standard() : nil,
                                          buildDefaults: buildDefaults, xFetch: xFetch)
            // Card A2803: one mic for the app, beside the talk.
            let dictation = Self.dictation(of: talk)
            return .ready(
                model: model, life: life, flow: PairingFlow(phoneName: model.phoneName, actions: pairingActions(of: model, onPaired: { notifier.paired() })),
                notifier: notifier, ideas: ideas, talk: talk, dictation: dictation)
        } catch {
            rootLog.error("the app cannot start: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// The machine of a record: its name, short name and color.
    static func machine(of record: HostRecord) -> PhoneMachine {
        PhoneMachine(name: record.name, shortName: record.shortName, color: PhoneTheme.color(hex: record.colorHex))
    }

    /// The underlying dot drives actions and read receipts. A host-reported
    /// outcome supersedes the older watched flag and is applied only for display.
    static func dot(of chat: BNChat, facts: [String: PhoneChatFacts], on host: PhoneHost? = nil) -> AgentDot {
        let known = if let host { host.facts(for: chat, fallback: facts) } else { facts[chat.chatID] }
        let marked = host?.drawerReads[chat.chatID].flatMap { $0.matches(chat) ? $0.lastSeq : nil }
        var watchedFailure = known?.lastTurnFailed == true && (!chat.hasLastTurn || chat.recordedTurnOutcome?.status == .failed)
        // A start suppresses the previous badge without claiming a successful completion.
        if watchedFailure, let host, let start = host.sessionTurns[chat.chatID],
           start.completion == nil, !chat.hasLastTurn || start.seq > chat.lastTurn.seq,
           let space = host.work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
           start.matches(chat, space: space, host: host) {
            watchedFailure = false
        }
        if watchedFailure, chat.failureIsSetAside, let host,
           let space = host.work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
           host.work.workspaces.count(where: { $0.workspaceID == chat.workspaceID }) == 1,
           host.work.chats.count(where: { $0.chatID == chat.chatID }) == 1,
           chat.failureFlag(for: host.displayTurn(chat, in: space), in: space) == true {
            watchedFailure = false
        }
        return AgentDot.of(chat: chat, seenSeq: max(known?.seenSeq ?? 0, marked ?? 0), lastTurnFailed: watchedFailure)
    }

    /// The Mac app lists every workspace but an archived one and one that is
    /// being restored (`WorkController.isArchived`).
    static func isListed(_ space: BNWorkspace) -> Bool {
        space.state != .archived && space.state != .restoring
    }

    /// The order of the list: the dot (needs you, failed, working, unread,
    /// idle), then the newest first, then the record and the ID.
    static func before(_ left: (recordID: String, workspace: PhoneWorkspace), _ right: (recordID: String, workspace: PhoneWorkspace)) -> Bool {
        let (a, b) = (left.workspace, right.workspace)
        if a.state != b.state { return a.state.rawValue < b.state.rawValue }
        if a.created != b.created { return a.created > b.created }
        return (left.recordID, a.id) < (right.recordID, b.id)
    }

    /// True when the work of `host` holds the workspace, and the list shows it.
    static func holds(_ host: PhoneHost, workspaceID: String) -> Bool {
        host.work.workspaces.contains { $0.workspaceID == workspaceID && isListed($0) }
    }

    /// The record that a terminal is watched on (`selectTerminal`): `wanted`,
    /// the record of the screen, when given; else the one record that lists the
    /// terminal; else, for a terminal that no record lists (a new one), the
    /// only record there is. Never the first of several.
    static func terminalRecord(of terminalID: String, wanted: String?, hosts: [PhoneHost]) -> String? {
        if let wanted { return wanted }
        let listed = hosts.filter { host in host.host.terminals.contains { $0.id == terminalID } }
        if listed.count == 1 { return listed[0].id }
        return listed.isEmpty && hosts.count == 1 ? hosts[0].id : nil
    }

    /// The tabs of the terminals of a workspace on `host`; the terminal on
    /// screen (`watched`) is one of them, listed or not (a new terminal).
    static func terminalTabs(on host: PhoneHost, workspaceID: String, watched: String) -> [PhoneTerminalTab] {
        let machine = machine(of: host.record)
        var tabs = host.host.terminals.filter { $0.workspaceID == workspaceID }.map { record in
            PhoneTerminalTab(
                id: record.id, title: record.name.isEmpty ? (record.title.isEmpty ? "Terminal" : record.title) : record.name, machine: machine,
                selected: record.id == watched)
        }
        if !tabs.contains(where: { $0.id == watched }) {
            tabs.append(PhoneTerminalTab(id: watched, title: "Terminal", machine: machine, selected: true))
        }
        return tabs
    }

    /// The row of 5.3 that `host` shows now, as the screens draw it, or nil.
    static func hostRow(of host: PhoneHost) -> PairedHostRow? {
        host.row.map { PairedHostRow(recordID: host.id, name: host.record.name, row: $0) }
    }

    /// One workspace of `host` as a row of the list (9.1), with its `chats`
    /// (grouped once for the whole list by the caller). Line counts come from
    /// this host's progress, when available. The detail is the Mac's: the step
    /// text of a workspace that is being made or failed (`WorkspaceList`),
    /// else the word of the dot (`AgentDot.label`), and for "needs you" the
    /// tool of the approval of a chat that waits now and whose tool is known
    /// ("Approve or deny: <tool>", as the Mac's notification says it).
    /// Card A1713 (CONTRACTS-17.md 11.1): when the agent is not working
    /// (the dot is idle or unread), the `next` line of the workspace's
    /// `progress`, when it has one ("next: you test /signup").
    static func workspace(
        _ space: BNWorkspace, on host: PhoneHost, chats: [BNChat], facts: [String: PhoneChatFacts], now: Date,
        progress: BNWorkspaceProgress? = nil
    ) -> PhoneWorkspace {
        let dots = chats.map { dot(of: $0, facts: facts, on: host) }
        let agent = AgentDot.of(workspace: dots)
        var state = PhoneAgentState(agent)
        var detail = agent.label
        switch WorkspaceList.status(space.state) {
        case _ where PhoneMoveRows.detail(of: space.state) != nil:
            // A move stopped its chats: the word of the move wins over any chat line.
            detail = PhoneMoveRows.detail(of: space.state) ?? detail
            // The dot follows the move too: no "Needs you" and no first place in the sort.
            state = space.state == .moving ? .working : .idle
        case .settingUp:
            state = .working
            detail = WorkspaceList.stepText(space.step)
        case .failed:
            state = .failed
            let step = WorkspaceList.stepText(space.step)
            detail = space.error.message.isEmpty ? step : step + ": " + space.error.message
        default:
            if agent == .needsYou {
                // Only a chat that waits now, with an approval, and that the phone watched.
                let tool = chats.lazy.filter { $0.pendingApprovals > 0 }
                    .compactMap { host.facts(for: $0, fallback: facts)?.approvalTool }.first { !$0.isEmpty }
                if let tool { detail = "Approve or deny: \(tool)" }
            } else if state == .idle || state == .unread, let next = progress?.next, !next.isEmpty {
                detail = next
            }
        }
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let activeMs = chats.map(\.activeMs).max() ?? space.createdMs
        let ageSeconds = Int((nowMs > activeMs ? nowMs - activeMs : 0) / 1000)
        let changes = progress ?? host.work.progress[space.workspaceID]
        return PhoneWorkspace(
            id: space.workspaceID, name: space.label, branch: space.branch,
            folder: space.name, group: .inProgress, state: state, detail: detail, ageSeconds: ageSeconds,
            added: Int(changes?.linesAdded ?? 0), removed: Int(changes?.linesRemoved ?? 0),
            machine: machine(of: host.record), created: Int(clamping: space.createdMs), level: WorkspaceLevels.level(space.level))
    }

    /// Card A1713. The stage chip of each listed workspace that has its
    /// progress, by `PhoneStageChip.key`, for the rows (`phoneStages`).
    static func stages(of hosts: [PhoneHost], now: Date) -> [String: PhoneStageChip] {
        var chips: [String: PhoneStageChip] = [:]
        for host in hosts {
            for space in host.work.workspaces where isListed(space) && !host.work.isChiefWorkspace(space.workspaceID) {
                guard let progress = host.work.progress[space.workspaceID], let chip = PhoneStageChip.of(progress, now: now) else { continue }
                chips[PhoneStageChip.key(recordID: host.id, workspaceID: space.workspaceID)] = chip
            }
        }
        return chips
    }

    /// The state of the request for the routing: the model's, and while a
    /// request waits that has no state yet (a `pairing.json` taken up at the
    /// start), `dialing`, so that no other screen shows first.
    static func pairingState(of model: PhoneModel) -> PairingState? {
        model.pairingState ?? (model.pairingRequest == nil ? nil : .dialing)
    }

    /// The progress of the request that runs, for `PairingFlow.follow`
    /// (5.2): nil when no request lives.
    static func progress(of model: PhoneModel) -> PairingProgress? {
        guard let state = pairingState(of: model) else { return nil }
        let request = model.pairingRequest
        let again = request?.pairAgain == true ? request?.recordID : nil
        return PairingProgress(
            state: state, name: model.pairingName.isEmpty ? (request?.shownName ?? "") : model.pairingName,
            host: request?.host ?? "", port: request?.port ?? Limits.portStable,
            endsAt: request?.endsAt ?? Date(), phoneName: request?.phoneName ?? model.phoneName, pairAgainRecordID: again,
            recordName: again.flatMap { id in model.hosts.first { $0.id == id }?.record.name })
    }

    /// The start of the live app: the model starts (it reads its records and
    /// takes up a `pairing.json`), and the flow follows the request at once,
    /// so that the first frame is the right screen.
    static func began(model: PhoneModel, flow: PairingFlow, access: PhoneHomeAccess? = nil) {
        model.start()
        if let access {
            access.follow(progress(of: model), model: model, flow: flow)
        } else {
            flow.follow(progress(of: model))
        }
    }

    /// A change of the scene phase goes to the life of the app (section 10).
    static func scenePhaseChanged(_ phase: ScenePhase, life: SystemPhoneLife) {
        life.send(phase)
    }

    /// The chat on screen changed: while the app is active, the presence
    /// names it (7.4). In the background nothing is sent.
    static func presenceFollows(model: PhoneModel, phase: ScenePhase, chatID: String?) {
        if phase == .active { model.setActive(true, chatID: chatID) }
    }

    /// True when `workspaceID` is a workspace of the host of `recordID`.
    static func canOpen(workspaceID: String, recordID: String, in hosts: [PhoneHost]) -> Bool {
        hosts.contains { $0.id == recordID && holds($0, workspaceID: workspaceID) }
    }

    /// A sheet may dismiss only after the selected row passes the drawer's final chat checks.
    static func openRow(
        _ row: PhoneDrawerRow, chatID: String?, home: PhoneHomeValues?, model: PhoneModel, select: (PhoneLiveRoute) -> Void
    ) -> Bool {
        let hosts = model.hosts
        if let home {
            guard row.fromSyncedHost, home.organizations.current(row, in: hosts),
                  canOpenAgent(row, chatID: chatID, in: hosts),
                  let host = hosts.first(where: { $0.id == row.recordID }),
                  host.record.firstHostID?.isEmpty == false, !host.catchingUp,
                  PhoneMachineRow.link(of: host) == .connected, model.connection(ofRecord: row.recordID) != nil,
                  let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
                  space.label == row.workspace.name, space.branch == row.workspace.branch else { return false }
        }
        guard canOpen(workspaceID: row.workspace.id, recordID: row.recordID, in: hosts) else { return false }
        if let chatID {
            guard row.containsChat(chatID, on: hosts) else { return false }
            if model.chatRecordID != row.recordID || model.chat?.chatID != chatID { model.watchChat(chatID, on: row.recordID) }
        }
        select(.chat(recordID: row.recordID, workspaceID: row.workspace.id))
        return true
    }

    /// The path without the screens of a workspace that is gone: from the
    /// first route whose record or workspace is not there any more. A host
    /// that is still catching up has not said yet: its routes stay.
    static func pruned(_ path: [PhoneLiveRoute], hosts: [PhoneHost]) -> [PhoneLiveRoute] {
        for (index, route) in path.enumerated() {
            guard let host = hosts.first(where: { $0.id == route.recordID }) else { return Array(path[..<index]) }
            if !host.catchingUp && !holds(host, workspaceID: route.workspaceID) { return Array(path[..<index]) }
        }
        return path
    }

    /// The path changed: a chat or a terminal that no route holds any more is
    /// not watched. A terminal pushed over a chat leaves the chat watched.
    static func pathChanged(_ path: [PhoneLiveRoute], model: PhoneModel) {
        if !path.contains(where: { if case .chat = $0 { true } else { false } }) { model.unwatchChat() }
        if !path.contains(where: { if case .terminal = $0 { true } else { false } }) { model.unwatchTerminal() }
    }

    /// The chat screen of a workspace opened (`onAppear`): the newest chat of
    /// it on that record is watched, unless a chat of it is watched already
    /// (the terminal was pushed over the chat and went back): it stays, with
    /// no new "Catching up…".
    static func chatScreenOpened(model: PhoneModel, recordID: String, workspaceID: String) {
        guard let host = model.hosts.first(where: { $0.id == recordID }) else { return }
        let chats = host.work.chats(ofWorkspace: workspaceID)
        if let watched = model.chat, model.chatRecordID == recordID, chats.contains(where: { $0.chatID == watched.chatID }) { return }
        if let newest = chats.first { model.watchChat(newest.chatID, on: recordID) }
    }

    /// The terminal screen of a workspace opened: the first terminal of it on
    /// that record is watched, unless one of it is watched already.
    static func terminalScreenOpened(model: PhoneModel, recordID: String, workspaceID: String) {
        guard let host = model.hosts.first(where: { $0.id == recordID }) else { return }
        let terminals = host.host.terminals.filter { $0.workspaceID == workspaceID }
        if let watched = model.terminal, model.terminalRecordID == recordID, terminals.contains(where: { $0.id == watched.terminalID }) { return }
        if let first = terminals.first { model.watchTerminal(first.id, on: recordID) }
    }

    /// "Open Settings" (rows 14 and 25): the settings of the app.
    @MainActor static func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #endif
    }

    /// What the blocks of the chat on screen are made of.
    struct ChatBlocksInput: Equatable {
        var chatID: String
        var state: ChatState
        var machine: PhoneMachine
        var answers: [PhoneApprovalKey: PhoneApprovalAnswer]
        var failed: Set<PhoneApprovalKey>
        var timeZone: TimeZone
        var locale: Locale
        /// The registry of the host: "Starting Claude Code", "Starting Codex".
        var agents: [BNAgent] = []
        /// Card A3011: the chat is a thread of Chief, where a prompt of Bastion is a wake.
        var thread = false
    }

    typealias ChatContent = (blocks: [PhoneChatEntry], attachmentNames: [String: [String]])

    /// Item IDs can repeat in another chat, so keep the names and blocks together.
    private static var lastChatBlocks: (input: ChatBlocksInput, content: ChatContent)?

    static func chatBlocks(of input: ChatBlocksInput) -> [PhoneChatEntry] {
        chatContent(of: input).blocks
    }

    /// The blocks of `input` (`ChatRows.make`, then `chatBlocks`), made again
    /// only when the input changed. The screen redraws at each event of any
    /// machine; the chat is rebuilt only for an event of its own, or a change
    /// of its answers.
    static func chatContent(of input: ChatBlocksInput) -> ChatContent {
        if let last = lastChatBlocks, last.input == input { return last.content }
        let rows = ChatRows.make(input.state, nestedRuns: [], timeZone: input.timeZone, locale: input.locale, agents: input.agents)
        var names: [String: [String]] = [:]
        for case .user(let user) in rows where user.author == .owner && !user.attachments.isEmpty {
            names[user.id] = user.attachments.map(\.name)
        }
        let blocks = chatBlocks(
            rows, state: input.state, chatID: input.chatID, machine: input.machine, answers: input.answers, failed: input.failed,
            thread: input.thread)
        let content = (blocks, names)
        lastChatBlocks = (input, content)
        return content
    }

    /// The blocks of a chat from its rows (9.1): the parsed text of an agent
    /// (`TextRow.block`, through `ChatText`, never read as Markdown here), the
    /// thoughts and tool groups that follow each other as one pill of steps
    /// (`PhoneStepGroup`), each approval with its request and the answer on
    /// its way. The "Working" row draws nothing on the phone: the stop button
    /// says it. A message of the owner shows its text blocks as they are, one
    /// under the other.
    /// Card A3011 (CONTRACTS-30.md 10.3 rule 4): a prompt of another author
    /// than the owner is `.authored`, with its author over it and without the
    /// engine's first line; in a `thread`, a prompt of Bastion is a wake.
    static func chatBlocks(
        _ rows: [ChatRow], state: ChatState, chatID: String, machine: PhoneMachine,
        answers: [PhoneApprovalKey: PhoneApprovalAnswer], failed: Set<PhoneApprovalKey>, thread: Bool = false
    ) -> [PhoneChatEntry] {
        let owners = ownerTexts(of: rows, in: state)
        let replies = PhoneReplyText.byFooter(rows, state: state, chatID: chatID)
        var blocks: [PhoneChatEntry] = []
        // One item gives the rows `<item>#<k>`, one after the other: its
        // blocks are drawn together, so that its list items make one list.
        var textItem = ""
        var markdown: [ChatTextBlock] = []
        func flushText() {
            guard !markdown.isEmpty else { return }
            for (index, block) in ChatText.blocks(item: textItem, markdown: markdown).enumerated() {
                blocks.append(PhoneChatEntry(id: "\(textItem)#\(index)", block: block))
            }
            markdown = []
        }
        var approvals: [String: ChatCommandApproval] = [:]
        // ChatRows formats even a missing timestamp as a time on January 1, 1970.
        var missingTimes = Set<String>()
        let current = !chatID.isEmpty && state.chat.chatID.utf8.elementsEqual(chatID.utf8)
        if current {
            for entry in state.entries {
                if let approval = entry.commandApproval { approvals[entry.id] = approval }
                if entry.tsMs == 0 { missingTimes.insert(entry.id) }
            }
        }
        var observed: LoadedToolCall.Observations?
        var steps = PhoneStepGroup()
        var outcomes: [String: ChatCommandApproval] = [:]
        func flushSteps() {
            guard !steps.isEmpty else { return }
            var group = steps.entry
            group.commandApprovals = outcomes
            blocks.append(group)
            steps = PhoneStepGroup()
            outcomes = [:]
        }
        for row in rows {
            switch row {
            case .reasoning(let reasoning):
                flushText()
                steps.add(reasoning)
                continue
            case .tools(let tools):
                flushText()
                // A step without a parsed command falls back to JSON for its
                // expanded details. Never carry that fallback into the line.
                for line in tools.lines where !line.command.isEmpty {
                    if let outcome = approvals[line.id] { outcomes[line.id] = outcome }
                }
                if current, observed == nil { observed = .init(in: state) }
                steps.add(tools, observed: observed)
                continue
            case .working:
                continue
            default:
                flushSteps()
            }
            if case .text(let text) = row {
                let itemID = String(text.id[..<(text.id.lastIndex(of: "#") ?? text.id.endIndex)])
                if itemID != textItem { flushText() }
                textItem = itemID
                markdown.append(text.block)
                continue
            }
            flushText()
            switch row {
            case .user(let user) where user.author == .owner:
                blocks.append(PhoneChatEntry(id: user.id, block: .owner(time: user.time, text: owners[user.id] ?? ""),
                                             hasPromptTime: current && !missingTimes.contains(user.id)))
            case .user(let user):
                let prompt = PhoneAuthored.of(user.author, time: user.time, text: owners[user.id] ?? "", thread: thread)
                blocks.append(PhoneChatEntry(id: user.id, block: .authored(prompt),
                                             hasPromptTime: current && !missingTimes.contains(user.id)))
            case .approval(let approval):
                let key = PhoneApprovalKey(chatID: chatID, requestID: approval.requestID)
                let request = approval.engineQuestion ?? state.approvals.first { $0.id == approval.requestID }?.request
                let summary = approval.summary
                let command = summary.body.map { summary.box + "\n" + $0 } ?? summary.box
                blocks.append(PhoneChatEntry(
                    id: approval.id,
                    block: .approval(PhoneApproval(
                        detail: summary.detail ?? summary.title, command: command, machine: machine, request: request,
                        answering: answers[key], answerFailed: failed.contains(key)))))
            case .turnEnd(var end):
                let parts = [end.model, end.time, end.duration, end.status ?? ""].filter { !$0.isEmpty }
                if !current || missingTimes.contains(end.id) { end.time = "" }
                if !current { end.duration = "" }
                let reply = replies[end.id]
                let paths: [String] = thread ? [] : reply.map { WorkspaceArtifact.references(in: $0) } ?? []
                blocks.append(PhoneChatEntry(id: end.id, block: .turnEnd(parts), reply: reply, artifactPaths: paths, turnEnd: end))
            case .notice(let notice):
                blocks.append(PhoneChatEntry(id: notice.id, block: .agentText([.plain(notice.text)])))
            case .restored(let restored):
                blocks.append(PhoneChatEntry(id: restored.id, block: .agentText([.plain(restored.text)])))
            case .text, .reasoning, .tools, .working:
                break
            }
        }
        flushText()
        flushSteps()
        return blocks
    }

    /// The text blocks of each message of the owner among `rows`, one under
    /// the other, by its ID, from the first entry of the item: the chat is
    /// read once for all of them.
    private static func ownerTexts(of rows: [ChatRow], in state: ChatState) -> [String: String] {
        let wanted = Set(rows.compactMap { if case .user(let user) = $0 { user.id } else { nil } })
        var texts: [String: String] = [:]
        guard !wanted.isEmpty else { return texts }
        for entry in state.entries where wanted.contains(entry.id) && texts[entry.id] == nil {
            guard case .item(let item) = entry.body else { continue }
            texts[entry.id] = item.blocks.compactMap { block -> String? in
                if case .text(let text)? = block.block { return text }
                return nil
            }.joined(separator: "\n")
        }
        return texts
    }
}

#if os(macOS)
/// Draws one screen with the sample data into a PNG, with no window on the
/// display. Tests and the tool `PhoneShots` use it. On the Mac only: the
/// pictures of the real app come from the Simulator.
@MainActor
public enum PhoneSnapshot {
    /// The screen of an iPhone 17 Pro, in points.
    public static let points = CGSize(width: 402, height: 874)
    /// Pixels for each point.
    public static let scale: CGFloat = 3
    /// The safe area of that phone: the screens keep clear of it as on the phone.
    public static let safeTop: CGFloat = 62
    public static let safeBottom: CGFloat = 34
    /// Light or Dark, as the iPhone's setting. Dark unless a caller asks:
    /// the tests that read colors off a picture were written in dark.
    public static var colorScheme: ColorScheme = .dark

    public struct Failed: Error, CustomStringConvertible {
        public var description: String
    }

    /// `screen` as PNG data of `points` at `scale`, at the standard text size.
    public static func png(of screen: PhoneScreen) throws -> Data {
        try png(of: screen, dynamicTypeSize: .large)
    }

    /// `screen` as PNG data of `points` at `scale`, with the text at
    /// `dynamicTypeSize`. The app follows sizes up to the cap of the root, and
    /// so does the picture.
    public static func png(of screen: PhoneScreen, dynamicTypeSize: DynamicTypeSize) throws -> Data {
        try png(drawing: sample(screen), dynamicTypeSize: dynamicTypeSize)
    }

    /// A view that the caller makes, drawn as a screen of the phone: the
    /// tests draw a screen with data of their own.
    static func png<Screen: View>(drawing screen: Screen, dynamicTypeSize: DynamicTypeSize = .large) throws -> Data {
        let (window, hosting) = laidOutView(of: screen, dynamicTypeSize: dynamicTypeSize)
        // The view draws only while its window is alive.
        defer { withExtendedLifetime(window) {} }
        let size = hosting.bounds.size
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)
        else { throw Failed(description: "no bitmap of \(size)") }
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try drawTerminals(under: hosting, of: hosting, into: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw Failed(description: "the bitmap did not become a PNG")
        }
        return data
    }

    /// A picture must not depend on the scroll bar setting of the Mac that
    /// draws it. With a mouse connected, macOS shows classic scroll bars, which
    /// take 17 points on the right of every scroll view; a phone has none.
    /// This sets the overlay style for this process only, as the argument
    /// `-AppleShowScrollBars WhenScrolling` does. Nothing is written to disk.
    private static let overlayScrollBars: Void = {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }()

    /// The view of `screen`, laid out at `points` in a window that is never
    /// shown.
    static func laidOutView<Screen: View>(of screen: Screen, dynamicTypeSize: DynamicTypeSize) -> (window: NSWindow, view: NSView) {
        _ = overlayScrollBars
        // The screen itself and not the stack: a stack draws nothing off
        // screen. The safe area is the one of the phone, and there is no
        // status bar.
        let content = screen
            .safeAreaPadding(.top, safeTop)
            .safeAreaPadding(.bottom, safeBottom)
            .environment(\.phoneStillPicture, true)
            .preferredColorScheme(colorScheme)
            .dynamicTypeSize(...PhoneTheme.largestTextSize)
            .environment(\.dynamicTypeSize, dynamicTypeSize)

        let hosting = NSHostingView(rootView: content)
        let size = NSSize(width: points.width, height: points.height)
        // A window that is never shown: SwiftUI lays text and scroll views
        // out only inside a window.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        settle(hosting)

        return (window, hosting)
    }

    /// The screen of `screen` with the sample data.
    private static func sample(_ screen: PhoneScreen) -> some View {
        screen.sampleView
    }

    /// Lets SwiftUI lay the views out until nothing moves: a scroll view and
    /// the terminal finish a pass after the first.
    private static func settle(_ view: NSView) {
        for _ in 0..<6 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        view.layoutSubtreeIfNeeded()
    }

    /// The terminal draws its text only when it is drawn alone, as
    /// `Snapshotter` of the Mac app does: it is drawn on its own and put at
    /// its place.
    private static func drawTerminals(under view: NSView, of root: NSView, into bitmap: NSBitmapImageRep) throws {
        if let surface = view as? PhoneTerminalSurface {
            guard !surface.bounds.isEmpty else { return }
            let frame = surface.convert(surface.bounds, to: root)
            guard let part = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else {
                throw Failed(description: "no bitmap of the terminal")
            }
            surface.cacheDisplay(in: surface.bounds, to: part)
            guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw Failed(description: "no drawing context")
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            // The bitmap counts y from its bottom.
            let y = root.isFlipped ? root.bounds.height - frame.maxY : frame.minY
            part.draw(in: NSRect(x: frame.minX, y: y, width: frame.width, height: frame.height))
            if let cursor = surface.cursorView, !cursor.isHidden {
                // A bitmap capture does not compose the layer of the cursor.
                // The cursor of the sample is a steady block, so the picture
                // fills that block.
                let place = cursor.convert(cursor.bounds, to: root)
                NSColor(PhoneTheme.Terminal.foreground).setFill()
                NSRect(x: place.minX, y: root.isFlipped ? root.bounds.height - place.maxY : place.minY, width: place.width, height: place.height).fill()
            }
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        for child in view.subviews {
            try drawTerminals(under: child, of: root, into: bitmap)
        }
    }
}
#endif
