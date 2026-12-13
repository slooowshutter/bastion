import CoreGraphics
import CoreText
import Foundation
import ImageIO
import BastionKit

// Card A1002. The fixture's ideas and feedback (`BastionApp --fixture`): a
// host in memory that answers `list_ideas`, `read_idea`, `list_feedback` and
// `update_feedback` as an engine does (CONTRACTS-10.md 2.2), at once, so
// Accept and Drop work in the fixture and a picture shows its sample. The
// ideas are a founder's, said while walking or typed on the phone; the
// feedback comes from the fixture's own chats (one of them is gone), at the
// fixture's moment, 2:23 PM on 12 November 2026 in UTC.
// Card A1503 (CONTRACTS-15.md 6): the host also answers `read_idea_photo`.
// The newest idea, said this morning, was edited on the phone since: two
// screenshots added, drawn here in code (a summary on the lock screen, the
// digest as a page), and a link. One idea came from the share sheet.

@MainActor
final class DashboardSampleHost {
    /// Each host's ideas, whole, and its feedback.
    private(set) var ideas: [String: [BNIdea]]
    private(set) var feedback: [String: [BNFeedback]]
    /// Card A1503. Each host's photos, with their bytes.
    private(set) var photos: [String: [BNIdeaPhotoData]]

    init(ideas: [String: [BNIdea]], feedback: [String: [BNFeedback]], photos: [String: [BNIdeaPhotoData]] = [:]) {
        self.ideas = ideas
        self.feedback = feedback
        self.photos = photos
    }

    /// The answer of an engine to `command` on `hostID`.
    func answer(_ command: BNCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer {
        switch command {
        case .saveIdea(let request):
            if let saved = ideas[hostID]?.first(where: { $0.ideaID == request.ideaID }) { return .success(.idea(saved)) }
            guard request.source == "typed", !request.title.isEmpty,
                  request.title.utf8.count <= Limits.ideaTitleMaxBytes, request.body.utf8.count <= Limits.ideaTextMaxBytes,
                  BastionID.isValid(request.ideaID), request.createdMs > 0 else {
                return .failure(DashboardCommandFailure("Invalid typed idea."))
            }
            let idea = BNIdea.with {
                $0.ideaID = request.ideaID
                $0.title = request.title
                $0.body = request.body
                $0.source = request.source
                $0.createdMs = request.createdMs
                $0.deviceID = "fixture"
            }
            ideas[hostID, default: []].append(idea)
            return .success(.idea(idea))
        case .listIdeas:
            var list = BNIdeaList()
            list.ideas = (ideas[hostID] ?? []).sorted { ($0.createdMs, $0.ideaID) > ($1.createdMs, $1.ideaID) }.map { idea in
                var listed = idea
                listed.transcript = ""
                return listed
            }
            return .success(.ideas(list))
        case .readIdea(let read):
            guard let idea = ideas[hostID]?.first(where: { $0.ideaID == read.ideaID }) else { return .failure(DashboardCommandFailure("No idea has this ID.")) }
            return .success(.idea(idea))
        case .listFeedback:
            var list = BNFeedbackList()
            list.feedback = (feedback[hostID] ?? []).sorted { ($0.createdMs, $0.feedbackID) > ($1.createdMs, $1.feedbackID) }
            return .success(.feedbackList(list))
        case .updateFeedback(let update):
            guard update.state != .unspecified else { return .failure(DashboardCommandFailure("A state is needed.")) }
            guard let index = feedback[hostID]?.firstIndex(where: { $0.feedbackID == update.feedbackID }) else {
                return .failure(DashboardCommandFailure("No feedback has this ID."))
            }
            feedback[hostID]?[index].state = update.state
            return feedback[hostID].map { .success(.feedback($0[index])) } ?? .failure(DashboardCommandFailure("No feedback has this ID."))
        case .readIdeaPhoto(let read):
            guard let photo = photos[hostID]?.first(where: { $0.photoID == read.photoID }) else { return .failure(DashboardCommandFailure("No photo has this ID.")) }
            return .success(.ideaPhotoData(photo))
        default:
            return .failure(DashboardCommandFailure("The fixture answers only the commands of ideas and feedback."))
        }
    }

    /// The fixture's host in memory: its ideas, their photos and its feedback on the host "home" of `fixture.json`.
    static func fixture() -> DashboardSampleHost {
        DashboardSampleHost(
            ideas: [Fixture.workHostID: DashboardSamples.ideas], feedback: [Fixture.workHostID: DashboardSamples.feedback],
            photos: [Fixture.workHostID: DashboardSamples.photos])
    }
}

/// The samples themselves.
enum DashboardSamples {
    /// The fixture's moment, in milliseconds.
    static let nowMs: Int64 = 1_794_493_380_000
    private static let minute: Int64 = 60_000
    private static let hour: Int64 = 3_600_000
    private static let day: Int64 = 86_400_000

    private static func idea(
        _ id: String, at ms: Int64, _ source: String, title: String, body: String, summary: String, transcript: [String] = [], editedMs: Int64 = 0,
        url: String = "", photos: [BNIdeaPhotoData] = []
    ) -> BNIdea {
        var idea = BNIdea()
        idea.ideaID = id
        idea.title = title
        idea.body = body
        idea.summary = summary
        idea.transcript = transcript.joined(separator: "\n")
        idea.source = source
        idea.createdMs = ms
        idea.deviceID = "device-iphone"
        idea.editedMs = editedMs
        idea.url = url
        idea.photos = photos.map { data in
            var photo = BNIdeaPhoto()
            photo.photoID = data.photoID
            photo.mediaType = data.mediaType
            let size = DashboardSamplePhotos.size(of: data.data)
            photo.width = UInt32(size.width)
            photo.height = UInt32(size.height)
            photo.bytes = UInt32(data.data.count)
            return photo
        }
        return idea
    }

    /// Card A1503. The photos of the sample, with their bytes: the two screenshots of the morning digest.
    static let photos: [BNIdeaPhotoData] = [
        DashboardSamplePhotos.photo("b7e2c4a1-5d3f-4e8a-9c61-2f0a7d9e4b12", width: 390, height: 844, DashboardSamplePhotos.lockScreenSummary),
        DashboardSamplePhotos.photo("d1f8a3c6-0b2e-4f7d-8a95-6c3e1b4d7f20", width: 800, height: 600, DashboardSamplePhotos.digestPage),
    ].compactMap { $0 }

    static let ideas: [BNIdea] = [
        idea(
            "6c1f0a52-3a8e-4d7b-9a51-0f2d8c4b7e11", at: nowMs - 31 * minute, "voice", title: "A morning digest of what the agents did overnight",
            body: """
                - One short read at 8 when I wake up, not a stream of notifications.
                - What finished, what failed, what waits for me, with one line each.
                - A failed run says what it tried before it gave up.
                - Approvals that waited all night come first.
                - One card, as the iPhone's own summary does it: see the two screenshots.
                """,
            summary: "A single digest at a set hour that sums up the night's work: finished, failed and waiting items, approvals first.",
            transcript: [
                "Owner: I keep waking up to forty notifications from the agents and I read none of them.",
                "Agent: So the problem is volume, not missing information?",
                "Owner: Exactly. I want one read, at eight, with coffee.",
                "Agent: What has to be in it for you to trust it and skip the rest?",
                "Owner: What finished, what failed and why, and what waits for me. One line each.",
                "Agent: And the approvals that waited all night?",
                "Owner: Those first. If an agent sat blocked for six hours I want to see that before anything else.",
                "Agent: Saved.",
            ],
            // Card A1503. Edited on the phone after the walk: the two screenshots, and the page they come from.
            editedMs: nowMs - 12 * minute, url: "https://developer.apple.com/design/human-interface-guidelines/notifications", photos: photos),
        idea(
            "c8d2e5f1-7a3b-4c96-8e14-5b9f0a2d6c3e", at: nowMs - 2 * hour - 47 * minute, "shared", title: "Usage-based billing for the price per Mac",
            body: "Stripe can meter the Macs that run the engine each month. Read it before Friday's pricing call.",
            summary: "", url: "https://docs.stripe.com/billing/subscriptions/usage-based"),
        idea(
            "0b9e7d3c-55f1-4b2a-8c64-2e7a9d1f3c20", at: nowMs - 6 * hour - 12 * minute, "typed", title: "Ask Strava for a partner key before their terms change",
            body: "Email the Strava partner team this week. The new terms start in January and the tie-break feature reads segment efforts.",
            summary: ""),
        idea(
            "9f2a4c61-7b3d-4e58-a1c9-6d0e8f2b5a33", at: nowMs - 7 * hour - 40 * minute, "voice", title: "Challenge leagues by city for Fitfight",
            body: """
                - Weekly leagues of 20 people from the same city.
                - The top three move up, the last three move down, like Duolingo.
                - A city badge on the profile.
                """,
            summary: "Weekly city leagues with promotion and relegation to keep casual users coming back.",
            transcript: [
                "Owner: Fitfight retention drops after week two. People finish one challenge and leave.",
                "Agent: What brings them back in the apps you use?",
                "Owner: Duolingo leagues, honestly. You don't want to drop down.",
                "Agent: Leagues of whom? Friends, or strangers?",
                "Owner: Strangers from the same city. Twenty people, weekly.",
                "Agent: That needs enough users in each city from day one. What happens in a small town?",
                "Owner: Fall back to the region. Good point.",
                "Agent: Saved.",
            ]),
        idea(
            "4d8b2e90-1c7a-4f36-b5e2-8a3f6c9d0e44", at: nowMs - 18 * hour - 43 * minute, "voice", title: "Price Bastion per Mac, not per seat",
            body: """
                - Solo founders run three or four Macs, not three people.
                - Free for one Mac, paid from the second.
                - The phone is always free.
                """,
            summary: "Charge by the number of machines the engine runs on: one free, each extra Mac paid, the iPhone app included.",
            transcript: [
                "Owner: Per-seat pricing makes no sense for us. My customers are one person.",
                "Agent: What grows with the value they get, then?",
                "Owner: The machines. The more Macs run agents, the more work gets done.",
                "Agent: Would someone with a single Mac ever pay?",
                "Owner: No, and that's fine. One Mac free, you pay from the second.",
                "Agent: And the phone?",
                "Owner: Always free. It sells the rest.",
                "Agent: Saved.",
            ]),
        idea(
            "e3a7c5b1-9d2f-4a68-8e01-3b6d4f7a2c55", at: nowMs - day - 2 * hour - 18 * minute, "typed", title: "Show the branch in every notification",
            body: "When two workspaces run the same task the notification is ambiguous. Put the branch name under the title.",
            summary: ""),
        idea(
            "7a5e1d24-6b9c-4f03-92d8-5c1e8b3a6f66", at: nowMs - 3 * day - 4 * hour, "voice", title: "Head to head first in the tie-break",
            body: """
                - When two teams tie on points, look at their own matches first.
                - Goal difference only after that.
                - Explain the rule in one sentence under the table.
                """,
            summary: "Order tied teams by their head-to-head record before goal difference, and say so under the standings.",
            transcript: [
                "Owner: Users keep asking why a team with fewer wins is above them.",
                "Agent: Because the table uses goal difference right after points?",
                "Owner: Yes. Most leagues they know use head to head first.",
                "Agent: Then the fix is the rule and one sentence that explains it. Do you want both?",
                "Owner: Both. Saved, please.",
                "Agent: Saved.",
            ]),
        idea(
            "2c6f9b83-4e1a-4d75-b3f0-7e2a5c8d1b77", at: nowMs - 5 * day - 9 * hour, "voice", title: "Let the voice agent read me the day's pull requests",
            body: """
                - On the walk home, the agent reads each open PR in two sentences.
                - I say merge, wait or ask, and it remembers my answer for the desk.
                """,
            summary: "A spoken review of open pull requests on the walk home, with the owner's decision kept for later.",
            transcript: [
                "Owner: The walk home is twenty minutes of nothing. I could review PRs.",
                "Agent: By ear? A diff doesn't read well out loud.",
                "Owner: Not the diff. What it changes and why, two sentences.",
                "Agent: And you decide on the spot?",
                "Owner: I say merge, wait or ask, and it waits for me at the desk.",
                "Agent: Saved.",
            ]),
        idea(
            "8e4b6a17-2d5c-4b91-a7f3-9c0d2e6b4a88", at: nowMs - 12 * day - 3 * hour, "typed", title: "Pit window predictions on the F1 dashboard",
            body: "Use tyre age and lap delta to show when each car is likely to pit. Shade the window on the timing tower.",
            summary: ""),
        idea(
            "5b3d8f40-9a6e-4c27-b1d5-4f8e2a7c3d99", at: nowMs - 24 * day - 5 * hour, "voice", title: "A slower voice for the glossary quiz",
            body: """
                - New officers learn the glossary on the train.
                - The current voice reads the definitions too fast.
                - Let them pick the pace.
                """,
            summary: "Add a speed setting to the spoken glossary quiz.",
            transcript: [
                "Owner: The officers say the quiz voice is too fast on the train.",
                "Agent: Too fast to follow, or too fast to repeat after it?",
                "Owner: To repeat. They practise out loud.",
                "Agent: Then a pace setting, not a new voice.",
                "Owner: Right. Saved.",
                "Agent: Saved.",
            ]),
        idea(
            "1a9c7e52-3f8b-4d16-9e24-6b5a0d3c8eaa", at: nowMs - 45 * day - 2 * hour, "voice", title: "Group image sizes in the admin by aspect",
            body: "Group the image variants by aspect ratio first, then by width. It halves the list.",
            summary: "Sort image variants by aspect, then width.",
            transcript: [
                "Owner: The image sizes list in the admin is endless.",
                "Agent: Most of it is the same shape at different widths?",
                "Owner: Yes. Group by aspect, then width.",
                "Agent: Saved.",
            ]),
        idea(
            "3e7d1b96-8c4a-4f52-a6e9-2d1f7b5c9ebb", at: nowMs - 76 * day, "typed", title: "Replace Blend with a local image pipeline",
            body: "Blend costs more each month than the rest of the stack. Try a local pipeline on the Mac mini for the batch jobs.",
            summary: ""),
    ]

    private static func report(
        _ id: String, at ms: Int64, _ kind: BNFeedbackKind, _ state: BNFeedbackState, title: String, details: String, chat: String,
        workspace: String, project: String, agent: String = "claude", model: String = "opus"
    ) -> BNFeedback {
        var feedback = BNFeedback()
        feedback.feedbackID = id
        feedback.kind = kind
        feedback.title = title
        feedback.details = details
        feedback.state = state
        feedback.chatID = chat
        feedback.workspaceID = workspace
        feedback.projectID = project
        feedback.agent = agent
        feedback.model = model
        feedback.createdMs = ms
        return feedback
    }

    static let feedback: [BNFeedback] = [
        report(
            "f0e1a2b3-0001-4c5d-8e9f-a0b1c2d3e401", at: nowMs - 18 * minute, .missingTool, .new, title: "A tool to read PDF files",
            details: """
                I tried to read the Strava API terms in docs/legal/strava-api-agreement.pdf to check what the tie-break may store. \
                Read returned binary data, and pdftotext is not installed on Home Mac.

                I expected a tool that gives the text of a PDF, page by page. I stopped and asked the owner to paste the section instead.
                """,
            chat: "chat-ws-strava", workspace: "ws-strava", project: "p-fitfight"),
        report(
            "f0e1a2b3-0002-4c5d-8e9f-a0b1c2d3e402", at: nowMs - 52 * minute, .badDesign, .new, title: "workspace_info gives no port for the dev server",
            details: """
                I needed the port of this workspace to open the app in the browser. workspace_info lists the branch and the folder but not the port base, \
                so I guessed 3000 and reached another workspace's server.

                I expected the ports of this workspace in its answer.
                """,
            chat: "chat-ws-ide-rebuild", workspace: "ws-ide-rebuild", project: "p-fitfight", model: "sonnet"),
        report(
            "f0e1a2b3-0003-4c5d-8e9f-a0b1c2d3e403", at: nowMs - 2 * hour - 6 * minute, .error, .new, title: "pnpm install times out on Home Mac",
            details: """
                pnpm install stopped after 120 seconds at "Resolving: total 1873, reused 1702". I ran it twice with the same result.

                The registry answers from Terminal on this Mac, so the agent's shell may be missing the proxy settings of the login shell.
                """,
            chat: "chat-ws-admin", workspace: "ws-admin", project: "p-ide"),
        report(
            "f0e1a2b3-0004-4c5d-8e9f-a0b1c2d3e404", at: nowMs - 3 * hour - 31 * minute, .error, .new, title: "Supabase local reset fails: port 54322 is in use",
            details: """
                supabase db reset --local failed with "port 54322 is already allocated". Another workspace runs its own Supabase on the same port.

                I expected each workspace to get its own ports, as the web servers do.
                """,
            chat: "chat-ws-cap", workspace: "ws-cap", project: "p-voice"),
        report(
            "f0e1a2b3-0005-4c5d-8e9f-a0b1c2d3e405", at: nowMs - 4 * hour - 15 * minute, .error, .new, title: "pnpm install times out on Home Mac",
            details: "Same as earlier today: pnpm install hangs while resolving and stops at the timeout. npm install of the same project works.",
            chat: "chat-ws-images", workspace: "ws-images", project: "p-ide", model: "sonnet"),
        report(
            "f0e1a2b3-0006-4c5d-8e9f-a0b1c2d3e406", at: nowMs - 20 * hour, .missingTool, .new, title: "A tool to read PDF files",
            details: """
                The glossary source is a scanned PDF from the Police Nationale. I could not read it: Read gives binary data and no OCR tool is installed.

                A tool that returns the text of a PDF, with OCR for a scan, would let me check the 340 terms against the source.
                """,
            chat: "chat-ws-glossary", workspace: "ws-glossary", project: "p-voice"),
        report(
            "f0e1a2b3-0007-4c5d-8e9f-a0b1c2d3e407", at: nowMs - day - 5 * hour, .missingTool, .new, title: "A way to read the iOS Simulator's logs",
            details: """
                The call screen crashes in the Simulator after the second ring. I can build and launch the app, but I cannot read its log, \
                so I only see that the process ended.

                I expected a tool that streams the log of an app in the Simulator, or xcrun simctl spawn allowed without asking.
                """,
            chat: "chat-ws-voice-calls", workspace: "ws-voice-calls", project: "p-fitfight"),
        report(
            "f0e1a2b3-0008-4c5d-8e9f-a0b1c2d3e408", at: nowMs - 2 * day - 3 * hour, .error, .accepted, title: "git push is refused: the token expired",
            details: "git push origin bern/standings-tie-break answered 403. The Fitfight login of this organization needs a new token before the branch can go up.",
            chat: "chat-review", workspace: "ws-standings", project: "p-fitfight"),
        report(
            "f0e1a2b3-0009-4c5d-8e9f-a0b1c2d3e409", at: nowMs - 6 * day - 2 * hour, .missingTool, .new, title: "A tool to read PDF files",
            details: "The onboarding copy brief is a PDF export from Figma. I asked for the text instead.",
            chat: "chat-onboarding", workspace: "ws-onboarding", project: "p-fitfight", agent: "codex", model: "gpt-5.6-sol"),
        report(
            "f0e1a2b3-0010-4c5d-8e9f-a0b1c2d3e410", at: nowMs - 4 * day - 7 * hour, .missingTool, .accepted, title: "Search the team's Notion from a chat",
            details: "The race calendar lives in Notion. I copied it by hand from a screenshot the owner sent; a Notion search tool would avoid mistakes.",
            chat: "chat-ws-f1", workspace: "ws-f1", project: "p-pitlane"),
        report(
            "f0e1a2b3-0011-4c5d-8e9f-a0b1c2d3e411", at: nowMs - 8 * day, .badDesign, .dropped, title: "Tool output is cut before the failing test",
            details: "The test run prints 4,000 lines and the output I get stops before the first failure. I reran with a filter to see it.",
            chat: "chat-ws-scaleway", workspace: "ws-scaleway", project: "p-pitlane"),
    ]
}

/// Card A1503. The sample's photos, drawn in code at their size in pixels and kept as JPEG, as the phone sends them:
/// the iPhone's own summary on a lock screen, and the digest as the owner sees it, as a page.
enum DashboardSamplePhotos {
    /// A photo of `width` by `height` pixels painted by `paint` (the origin at the top left), as `read_idea_photo`
    /// gives it; nil when the system cannot draw it.
    static func photo(_ id: String, width: Int, height: Int, _ paint: (Painter) -> Void) -> BNIdeaPhotoData? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        paint(Painter(context: context, size: CGSize(width: width, height: height)))
        let data = NSMutableData()
        guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        var photo = BNIdeaPhotoData()
        photo.photoID = id
        photo.mediaType = "image/jpeg"
        photo.data = data as Data
        return photo
    }

    /// The size in pixels of a photo's bytes; zero when they are not an image.
    static func size(of data: Data) -> CGSize {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return .zero }
        return CGSize(width: width, height: height)
    }

    /// The colors of the two screenshots.
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let amber = CGColor(srgbRed: 1.0, green: 0.72, blue: 0.30, alpha: 1)
    private static let red = CGColor(srgbRed: 1.0, green: 0.42, blue: 0.38, alpha: 1)
    private static let green = CGColor(srgbRed: 0.36, green: 0.82, blue: 0.52, alpha: 1)
    private static let blue = CGColor(srgbRed: 0.40, green: 0.62, blue: 1.0, alpha: 1)

    private static func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
    private static func ink(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: alpha) }

    /// An iPhone's lock screen at 8:00 with the summary of the night as one card, at the phone's size in points.
    static func lockScreenSummary(_ paint: Painter) {
        let width = paint.size.width
        paint.gradient(
            [CGColor(srgbRed: 0.10, green: 0.13, blue: 0.25, alpha: 1), CGColor(srgbRed: 0.22, green: 0.17, blue: 0.36, alpha: 1),
             CGColor(srgbRed: 0.06, green: 0.07, blue: 0.14, alpha: 1)])
        // The status bar.
        paint.text("8:00", x: 52, baseline: 36, size: 16, bold: true, color: white, align: .center)
        for bar in 0..<4 {
            let height = CGFloat(4 + bar * 2)
            paint.fill(CGRect(x: 292 + CGFloat(bar) * 6, y: 34 - height, width: 4, height: height), radius: 1, color: white)
        }
        paint.stroke(CGRect(x: 324, y: 22, width: 26, height: 13), radius: 4, color: white(0.5))
        paint.fill(CGRect(x: 326.5, y: 24.5, width: 17, height: 8), radius: 2, color: white)
        paint.fill(CGRect(x: 351.5, y: 26, width: 2, height: 5), radius: 1, color: white(0.5))
        // The date and the time.
        paint.text("Friday 13 November", x: width / 2, baseline: 124, size: 19, bold: true, color: white(0.86), align: .center)
        paint.text("8:00", x: width / 2, baseline: 214, size: 92, bold: true, color: white(0.94), align: .center)
        // The card of the summary, a stack under it.
        paint.fill(CGRect(x: 30, y: 650, width: width - 60, height: 22), radius: 18, color: white(0.07))
        paint.fill(CGRect(x: 20, y: 640, width: width - 40, height: 22), radius: 20, color: white(0.11))
        paint.fill(CGRect(x: 12, y: 286, width: width - 24, height: 364), radius: 24, color: CGColor(srgbRed: 0.30, green: 0.30, blue: 0.42, alpha: 0.92))
        paint.fill(CGRect(x: 28, y: 304, width: 38, height: 38), radius: 9, color: blue)
        paint.text("B", x: 47, baseline: 331, size: 21, bold: true, color: white, align: .center)
        paint.text("Bastion", x: 78, baseline: 318, size: 13, bold: true, color: white(0.62))
        paint.text("8:00", x: width - 30, baseline: 318, size: 13, bold: false, color: white(0.55), align: .right)
        paint.text("Your night, in one read", x: 78, baseline: 340, size: 17, bold: true, color: white)
        let rows: [(CGColor, String, String)] = [
            (amber, "2 approvals waited all night", "Standings tie-break, since 1:12 AM"),
            (red, "1 run failed", "pnpm install timed out after 120 s"),
            (green, "6 runs finished", "Tie badge copy, glossary quiz and 4 more"),
            (blue, "3 pull requests to review", "#412, #415 and #418"),
        ]
        for (index, row) in rows.enumerated() {
            let top = 364 + CGFloat(index) * 68
            if index > 0 { paint.fill(CGRect(x: 78, y: top, width: width - 108, height: 1), radius: 0, color: white(0.12)) }
            paint.circle(center: CGPoint(x: 47, y: top + 27), radius: 6, color: row.0)
            paint.text(row.1, x: 78, baseline: top + 30, size: 16, bold: true, color: white)
            paint.text(row.2, x: 78, baseline: top + 51, size: 13.5, bold: false, color: white(0.66))
        }
        // The two buttons and the bar of the lock screen.
        paint.circle(center: CGPoint(x: 70, y: 762), radius: 25, color: white(0.14))
        paint.circle(center: CGPoint(x: width - 70, y: 762), radius: 25, color: white(0.14))
        paint.fill(CGRect(x: width / 2 - 67, y: 826, width: 134, height: 5), radius: 2.5, color: white(0.86))
    }

    /// The digest as a page on the Mac: what waits, what failed, what finished, each counted. Its three columns sit in
    /// the middle square, which the page's thumbnail shows.
    static func digestPage(_ paint: Painter) {
        let width = paint.size.width
        paint.gradient([CGColor(srgbRed: 0.965, green: 0.957, blue: 0.94, alpha: 1), CGColor(srgbRed: 0.94, green: 0.93, blue: 0.91, alpha: 1)])
        paint.text("FRIDAY 13 NOVEMBER · 8:00", x: width / 2, baseline: 70, size: 12, bold: true, color: ink(0.45), align: .center)
        paint.text("While you slept", x: width / 2, baseline: 112, size: 32, bold: true, color: ink(1), align: .center)
        paint.text("11 runs on 3 Macs. 2 things wait for you.", x: width / 2, baseline: 142, size: 15.5, bold: false, color: ink(0.6), align: .center)
        let columns: [(CGColor, String, String, [(String, String)])] = [
            (amber, "2", "Waiting for you", [("Approve git push", "Tie-break · 1:12 AM"), ("Answer a question", "Glossary quiz · 3:40 AM")]),
            (red, "1", "Failed", [("Install timed out", "Admin · tried twice"), ("Cleared the cache", "then stopped, asked")]),
            (green, "6", "Finished", [("Tie badge copy", "PR #412 opened"), ("Glossary quiz pace", "PR #415 opened")]),
        ]
        let gap: CGFloat = 14
        let side = (width - paint.size.height) / 2 + 6
        let column = (width - 2 * side - 2 * gap) / 3
        for (index, item) in columns.enumerated() {
            let left = side + CGFloat(index) * (column + gap)
            let card = CGRect(x: left, y: 178, width: column, height: 334)
            paint.fill(card.offsetBy(dx: 0, dy: 2), radius: 14, color: ink(0.05))
            paint.fill(card, radius: 14, color: white)
            paint.fill(CGRect(x: left, y: 178, width: column, height: 5), radius: 2.5, color: item.0)
            paint.text(item.1, x: left + 16, baseline: 238, size: 40, bold: true, color: item.0)
            paint.text(item.2, x: left + 16, baseline: 264, size: 14, bold: true, color: ink(0.78))
            for (row, line) in item.3.enumerated() {
                let top = 292 + CGFloat(row) * 62
                paint.fill(CGRect(x: left + 16, y: top, width: column - 32, height: 1), radius: 0, color: ink(0.08))
                paint.text(line.0, x: left + 16, baseline: top + 26, size: 13, bold: true, color: ink(0.9))
                paint.text(line.1, x: left + 16, baseline: top + 45, size: 12, bold: false, color: ink(0.52))
            }
            if index == 2 { paint.text("and 4 more", x: left + 16, baseline: 440, size: 12.5, bold: false, color: ink(0.45)) }
        }
        paint.text("Approvals that waited come first.", x: width / 2, baseline: 556, size: 13, bold: false, color: ink(0.45), align: .center)
    }

    /// The few strokes the two screenshots need, on a context whose origin is at the top left.
    struct Painter {
        enum Align {
            case left, center, right
        }

        let context: CGContext
        let size: CGSize

        func gradient(_ colors: [CGColor]) {
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil) else { return }
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }

        func fill(_ rect: CGRect, radius: CGFloat, color: CGColor) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setFillColor(color)
            context.fillPath()
        }

        func stroke(_ rect: CGRect, radius: CGFloat, color: CGColor) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setStrokeColor(color)
            context.setLineWidth(1)
            context.strokePath()
        }

        func circle(center: CGPoint, radius: CGFloat, color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }

        func text(_ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat, bold: Bool, color: CGColor, align: Align = .left) {
            guard let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let left = align == .left ? x : align == .center ? x - width / 2 : x - width
            context.textPosition = CGPoint(x: left, y: baseline)
            CTLineDraw(line, context)
        }
    }
}
