import CoreGraphics
import CoreText
import Foundation
import BastionKit

// Card A1802. The fixture's posts from X and its asks (`BastionApp
// --fixture`): a host in memory that answers the commands of part 18 as an
// engine does (CONTRACTS-18.md 4 and 5), at once. The host "home" is signed
// in to X as @bern_builds and keeps the seven posts of `XFixtures`, dated
// in the fixture's day (2:23 PM on 12 November 2026, in UTC), in three
// folders, with their photos and the stills of their video and GIF drawn
// here in code. The first sync brings its two newest posts; the ones after
// find nothing new. Five asks show each state: two started from a post and an
// idea, one started long ago, one starting, one failed. Build it adds an ask,
// starting. The other host of the fixture is not signed in.
// Card A1804 (CONTRACTS-18.md 11): three of the older posts are read, and
// four are filed in three categories; the two that the sync brings are not
// read and have none. It marks a post as the engine does, and lists with
// the filters Unread and a category.

@MainActor
final class DashboardXSampleHost {
    /// The host that keeps the posts and the asks.
    let hostID: String
    /// Every post, newest first; the first sync brings the first `waiting` ones. Card A1804: their marks change.
    private(set) var posts: [BNXPost]
    private(set) var waiting: Int
    let folders: [(id: String, name: String)]
    private(set) var asks: [BNAsk]
    /// Each medium's bytes, by its key; a video's still by `<key>-preview`.
    let media: [String: Data]
    let nowMs: Int64

    init(hostID: String, posts: [BNXPost], waiting: Int, folders: [(String, String)], asks: [BNAsk], media: [String: Data], nowMs: Int64) {
        self.hostID = hostID
        self.posts = posts
        self.waiting = waiting
        self.folders = folders.map { (id: $0.0, name: $0.1) }
        self.asks = asks
        self.media = media
        self.nowMs = nowMs
    }

    /// The account of `hostID`: the sample's on its host, none on the others.
    func account(onHost hostID: String) -> BNXAccount {
        var account = BNXAccount()
        guard hostID == self.hostID else { return account }
        account.clientIDSet = true
        account.signedIn = true
        account.userID = "1600000000000000001"
        account.username = "bern_builds"
        account.name = "Bern"
        account.profileImageURL = "https://pbs.twimg.com/profile_images/1600000000000000001/Bern0001_normal.jpg"
        account.lastSyncMs = nowMs - 4 * 60_000
        account.postCount = UInt32(posts.count - waiting)
        return account
    }

    /// The answer of an engine of part 18 to `command` on `hostID`; nil for a command of another part.
    func answer(_ command: BNCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer? {
        let mine = hostID == self.hostID
        switch command {
        case .readXAccount:
            return .success(.xAccount(account(onHost: hostID)))
        case .syncX:
            guard mine else { return .failure(DashboardCommandFailure("Sign in to X in Settings → Vault.")) }
            var sync = BNXSync()
            sync.newPosts = UInt32(waiting)
            sync.reads = UInt32(waiting + 1)
            waiting = 0
            sync.account = account(onHost: hostID)
            return .success(.xSync(sync))
        case .listXPosts(let list):
            var page = BNXPosts()
            page.account = account(onHost: hostID)
            guard mine else { return .success(.xPosts(page)) }
            var filter = DashboardXFilter()
            filter.category = list.category
            filter.unread = list.unread
            page.posts = held.filter {
                (list.beforeSeq == 0 || $0.seq < list.beforeSeq) && (list.folderID.isEmpty || $0.folderIds.contains(list.folderID)) && filter.keeps($0)
            }
            fillCounts(&page)
            return .success(.xPosts(page))
        case .markXPost(let mark):
            // Card A1804. As an engine marks a post (CONTRACTS-18.md 11.3).
            guard mine, let index = held.firstIndex(where: { $0.postID == mark.postID }) else {
                return .failure(DashboardCommandFailure("This post is not on this Mac."))
            }
            switch mark.mark {
            case .read(let read)?:
                if !read {
                    posts[index].readMs = 0
                } else if posts[index].readMs == 0 {
                    posts[index].readMs = nowMs
                }
            case .category(let typed)?:
                let name = DashboardX.trimmed(typed)
                if let refusal = DashboardXWords.refusal(name) { return .failure(DashboardCommandFailure(refusal)) }
                posts[index].category = DashboardX.category(name, among: categories().map(\.name))
            case nil:
                return .failure(DashboardCommandFailure("Say what to mark."))
            }
            var page = BNXPosts()
            page.posts = [posts[index]]
            page.account = account(onHost: hostID)
            fillCounts(&page)
            return .success(.xPosts(page))
        case .readXMedia(let read):
            let key = read.preview ? "\(read.mediaKey)-preview" : read.mediaKey
            guard mine, let data = media[key] else { return .failure(DashboardCommandFailure("This media is not on the host.")) }
            guard read.offset <= UInt64(data.count) else { return .failure(DashboardCommandFailure("The offset is past the end of this media.")) }
            var chunk = BNXMediaChunk()
            chunk.mediaKey = read.mediaKey
            chunk.offset = read.offset
            chunk.totalBytes = UInt64(data.count)
            chunk.mediaType = "image/jpeg"
            chunk.data = data.subdata(in: Int(read.offset)..<min(data.count, Int(read.offset) + Limits.xMediaChunk))
            return .success(.xMediaChunk(chunk))
        case .startBuild(let start):
            if let stored = asks.first(where: { $0.askID == start.askID }) { return .success(.ask(stored)) }
            var ask = BNAsk()
            ask.askID = start.askID
            switch start.source {
            case .xPostID(let id)?:
                guard let post = posts.first(where: { $0.postID == id }) else { return .failure(DashboardCommandFailure("This post is not on the host.")) }
                ask.door = "x_post"
                ask.sourceID = id
                ask.sourceTitle = Self.title(of: post)
            case .ideaID(let id)?:
                guard let idea = DashboardSamples.ideas.first(where: { $0.ideaID == id }) else { return .failure(DashboardCommandFailure("This idea is not on the host.")) }
                ask.door = "idea"
                ask.sourceID = id
                ask.sourceTitle = idea.title
            case nil:
                return .failure(DashboardCommandFailure("Build it needs a post or an idea."))
            }
            ask.projectID = start.projectID
            ask.agent = start.agent
            ask.model = start.model
            ask.note = start.note
            ask.deviceID = "device-mac"
            ask.deviceName = "MacBook Pro"
            ask.createdMs = nowMs
            ask.state = "starting"
            asks.append(ask)
            return .success(.ask(ask))
        case .listAsks:
            var list = BNAsks()
            list.asks = mine ? asks.sorted { ($0.createdMs, $0.askID) > ($1.createdMs, $1.askID) } : []
            return .success(.asks(list))
        default:
            return nil
        }
    }

    /// The posts the host holds: the ones the first sync brings wait until it runs.
    private var held: ArraySlice<BNXPost> { posts.dropFirst(waiting) }

    /// What every answer of `x_posts` says of the whole host: its folders, its categories, its posts not read.
    private func fillCounts(_ page: inout BNXPosts) {
        page.folders = folders.map { folder in
            var out = BNXFolder()
            out.folderID = folder.id
            out.name = folder.name
            out.count = UInt32(held.filter { $0.folderIds.contains(folder.id) }.count)
            return out
        }
        page.categories = categories()
        page.unread = UInt32(held.filter { $0.readMs == 0 }.count)
    }

    /// Every category in use, by name with its case ignored (the newest post's spelling), with its posts and its posts
    /// not read.
    private func categories() -> [BNXCategory] {
        var out: [BNXCategory] = []
        for post in held where !post.category.isEmpty {
            let unread: UInt32 = post.readMs == 0 ? 1 : 0
            if let index = out.firstIndex(where: { $0.name.caseInsensitiveCompare(post.category) == .orderedSame }) {
                out[index].count += 1
                out[index].unread += unread
            } else {
                var category = BNXCategory()
                category.name = post.category
                category.count = 1
                category.unread = unread
                out.append(category)
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The title of a post as an engine makes it (CONTRACTS-18.md 5.3): "@username: " and its first 60 characters, cut
    /// at a word.
    static func title(of post: BNXPost) -> String {
        guard let content = XPostContent(json: post.json) else { return "" }
        let text = content.text.replacingOccurrences(of: "\n", with: " ")
        guard text.count > 60 else { return "@\(content.username): \(text)" }
        let cut = text.prefix(61)
        let words = cut.last == " " ? String(cut.dropLast()) : String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)])
        return "@\(content.username): \(words)…"
    }

    // MARK: The sample

    static func fixture() -> DashboardXSampleHost {
        let now = DashboardSamples.nowMs
        let minute: Int64 = 60_000
        let hour = 60 * minute
        let folders = [("1590000000000000001", "Agent workflows"), ("1590000000000000002", "Design"), ("1590000000000000003", "Ship it")]
        // Newest bookmark first: when it was saved, its folders, and the owner's marks (card A1804): read how long
        // after it was saved, and its category.
        let saved: [(json: String, ago: Int64, folders: [Int], readAfter: Int64?, category: String)] = [
            (XFixtures.quotePostOldNames, 47 * minute, [1], nil, ""),
            (XFixtures.text, hour + 52 * minute, [0], nil, ""),
            (XFixtures.onePhoto, 4 * hour + 5 * minute, [1], 25 * minute, "Design system"),
            (XFixtures.fourPhotos, 6 * hour + 30 * minute, [1], nil, "Fitfight"),
            (XFixtures.video, 15 * hour + 13 * minute, [0, 2], 2 * hour, "To try"),
            (XFixtures.gif, 17 * hour + 21 * minute, [2], 3 * hour, ""),
            (XFixtures.longPost, 20 * hour + 3 * minute, [0], nil, "To try"),
        ]
        let posts = saved.enumerated().compactMap { index, item -> BNXPost? in
            let json = redated(item.json)
            guard let content = XPostContent(json: json) else { return nil }
            var post = BNXPost()
            post.postID = content.id
            post.json = json
            post.savedMs = now - item.ago
            post.seq = Int64(saved.count - index)
            post.folderIds = item.folders.map { folders[$0].0 }
            post.readMs = item.readAfter.map { post.savedMs + $0 } ?? 0
            post.category = item.category
            post.media = content.media.map { medium in
                var stored = BNXMedia()
                stored.mediaKey = medium.key
                stored.state = "stored"
                stored.bytes = UInt64(SamplePictures.all[medium.key]?.count ?? 0)
                return stored
            }
            return post
        }
        let asks = [
            ask("0f3c9a1e-6b2d-4e7a-9c14-8d5f2a6b3e01", post: XFixtures.longPost, project: "p-fitfight", agent: "claude",
                note: "Split the work into cards that own their files, and run the gate on a 30-minute train.", device: "MacBook Pro",
                at: now - hour - 12 * minute, state: "started", workspace: "ws-ide-rebuild"),
            ask("5a8e2d47-1c9b-4f36-a2e8-7b4d0c9e5f02", post: XFixtures.text, project: "p-ide", agent: "claude", note: "",
                device: "iPhone", at: now - 2 * minute, state: "starting"),
            ask("9d1b6f38-4e7c-4a25-b9d3-2f8a1c6e7d03", idea: 2, project: "p-fitfight", agent: "codex", note: "", device: "iPhone",
                at: now - 5 * hour - 50 * minute, state: "started", workspace: "ws-strava"),
            ask("c2e7a4b9-8f3d-4d61-a5c7-1e9b3d8f2a04", post: XFixtures.onePhoto, project: "p-fitfight", agent: "claude",
                note: "Try it on the Fitfight design tokens, not on Bastion's.", device: "MacBook Pro", at: now - 21 * hour - 43 * minute,
                state: "failed", problem: "The workspace was not ready after 10 minutes."),
            ask("6b4f1c83-2a9e-4b57-8d16-3c7e5a9b1f05", idea: 10, project: "p-ide", agent: "claude", note: "Keep the upload flow as it is: only the admin's grid changes.",
                device: "MacBook Pro", at: now - 44 * 24 * hour, state: "started", workspace: "ws-images"),
        ]
        return DashboardXSampleHost(hostID: Fixture.workHostID, posts: posts, waiting: 2, folders: folders, asks: asks, media: SamplePictures.all, nowMs: now)
    }

    private static func ask(
        _ id: String, post json: String? = nil, idea: Int? = nil, project: String, agent: String, note: String, device: String,
        at ms: Int64, state: String, workspace: String = "", problem: String = ""
    ) -> BNAsk {
        var ask = BNAsk()
        ask.askID = id
        if let json, let content = XPostContent(json: json) {
            var post = BNXPost()
            post.json = json
            ask.door = "x_post"
            ask.sourceID = content.id
            ask.sourceTitle = title(of: post)
        } else if let idea, DashboardSamples.ideas.indices.contains(idea) {
            ask.door = "idea"
            ask.sourceID = DashboardSamples.ideas[idea].ideaID
            ask.sourceTitle = DashboardSamples.ideas[idea].title
        }
        ask.projectID = project
        ask.agent = agent
        ask.note = note
        ask.deviceID = device == "iPhone" ? "device-iphone" : "device-mac"
        ask.deviceName = device
        ask.createdMs = ms
        ask.state = state
        ask.problem = problem
        ask.workspaceID = workspace
        ask.chatID = workspace.isEmpty ? "" : "chat-\(workspace)"
        return ask
    }

    /// The JSON of a post of `XFixtures` (posted on 23 and 24 November) moved twelve days back, into the fixture's
    /// day: its own date and its quoted post's.
    static func redated(_ json: String) -> String {
        guard let data = json.data(using: .utf8), var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return json }
        func moved(_ post: [String: Any]) -> [String: Any] {
            var post = post
            if let text = post["created_at"] as? String, let date = ISO8601DateFormatter().date(from: text.replacingOccurrences(of: ".000Z", with: "Z")) {
                post["created_at"] = ISO8601DateFormatter().string(from: date.addingTimeInterval(-12 * 86_400))
            }
            return post
        }
        if let post = root["data"] as? [String: Any] { root["data"] = moved(post) }
        if var includes = root["includes"] as? [String: Any] {
            for name in ["posts", "tweets"] {
                if let list = includes[name] as? [[String: Any]] { includes[name] = list.map(moved) }
            }
            root["includes"] = includes
        }
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return json }
        return String(decoding: out, as: UTF8.self)
    }
}

// MARK: - The pictures, drawn

/// The photos of the sample's posts and the stills of its video and GIF, drawn in code at the shape X gave them.
private enum SamplePictures {
    typealias Painter = DashboardSamplePhotos.Painter

    static let all: [String: Data] = {
        var out: [String: Data] = [:]
        func put(_ key: String, width: Int, height: Int, _ paint: (Painter) -> Void) {
            out[key] = DashboardSamplePhotos.photo(key, width: width, height: height, paint)?.data
        }
        put("3_2124160430001112223", width: 960, height: 600, figmaToTailwind)
        put("3_2124118300000000001", width: 390, height: 844) { onboarding($0, step: 0) }
        put("3_2124118300000000002", width: 390, height: 844) { onboarding($0, step: 1) }
        put("3_2124118300000000003", width: 390, height: 844) { onboarding($0, step: 2) }
        put("3_2124118300000000004", width: 390, height: 844) { onboarding($0, step: 3) }
        put("13_2124099887766554433-preview", width: 960, height: 540, review)
        put("16_2124088776655443322-preview", width: 480, height: 270, checksPassed)
        put("3_2124050000000000009", width: 960, height: 540, trains)
        return out
    }()

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        DashboardXMetrics.picture(hex, alpha)
    }

    /// Figma's variables panel beside a `tailwind.config.ts`.
    static func figmaToTailwind(_ p: Painter) {
        p.gradient([rgb(0x2C2C2C), rgb(0x252525)])
        p.text("Variables", x: 28, baseline: 46, size: 17, bold: true, color: rgb(0xFFFFFF))
        p.text("Brand · 12 variables", x: 28, baseline: 70, size: 12.5, bold: false, color: rgb(0xFFFFFF, 0.5))
        let rows: [(UInt32, String, String)] = [
            (0x0F766E, "color/brand/700", "#0F766E"), (0x14B8A6, "color/brand/500", "#14B8A6"), (0x99F6E4, "color/brand/200", "#99F6E4"),
            (0xF97316, "color/accent/500", "#F97316"), (0x111827, "color/ink/900", "#111827"), (0xF3F4F6, "color/paper/100", "#F3F4F6"),
            (0x6366F1, "color/focus/500", "#6366F1"),
        ]
        for (index, row) in rows.enumerated() {
            let top = 96 + CGFloat(index) * 58
            if index == 1 { p.fill(CGRect(x: 14, y: top - 6, width: 400, height: 50), radius: 8, color: rgb(0x0C8CE9, 0.28)) }
            p.fill(CGRect(x: 28, y: top + 6, width: 26, height: 26), radius: 6, color: rgb(row.0))
            p.stroke(CGRect(x: 28, y: top + 6, width: 26, height: 26), radius: 6, color: rgb(0xFFFFFF, 0.18))
            p.text(row.1, x: 70, baseline: top + 25, size: 14, bold: false, color: rgb(0xFFFFFF, 0.9))
            p.text(row.2, x: 396, baseline: top + 25, size: 13, bold: false, color: rgb(0xFFFFFF, 0.5), align: .right)
        }
        p.fill(CGRect(x: 430, y: 0, width: 530, height: 600), radius: 0, color: rgb(0x0D1117))
        p.fill(CGRect(x: 430, y: 0, width: 530, height: 40), radius: 0, color: rgb(0x161B22))
        p.text("tailwind.config.ts", x: 454, baseline: 26, size: 13, bold: false, color: rgb(0xE6EDF3, 0.85))
        let code: [(String, UInt32)] = [
            ("import tokens from \"./figma/variables.json\"", 0xFF7B72), ("", 0), ("export default {", 0xE6EDF3), ("  theme: {", 0xE6EDF3),
            ("    colors: {", 0xE6EDF3), ("      brand: tokens.brand,", 0x79C0FF), ("      accent: tokens.accent,", 0x79C0FF),
            ("      ink: tokens.ink,", 0x79C0FF), ("    },", 0xE6EDF3), ("  },", 0xE6EDF3), ("}", 0xE6EDF3), ("", 0),
            ("// 12 variables, 0 plugins, 1 script", 0x8B949E),
        ]
        for (index, line) in code.enumerated() where !line.0.isEmpty {
            let baseline = 82 + CGFloat(index) * 30
            p.code("\(index + 1)", x: 470, baseline: baseline, size: 13, color: rgb(0x6E7681), align: .right)
            p.code(line.0, x: 488, baseline: baseline, size: 13.5, color: rgb(line.1))
        }
    }

    /// One of four screens of an onboarding: a question, then the app. What matters sits in the middle of the screen,
    /// which X's grid of four shows.
    static func onboarding(_ p: Painter, step: Int) {
        let width = p.size.width
        let green = rgb(0x16A34A)
        let ink = rgb(0x111111)
        p.gradient([rgb(0xFAFAF7), rgb(0xF2F1EC)])
        p.text("9:41", x: 46, baseline: 34, size: 15, bold: true, color: ink, align: .center)
        p.fill(CGRect(x: 318, y: 22, width: 26, height: 12), radius: 4, color: ink)
        p.text("FITFIGHT", x: width / 2, baseline: 96, size: 13, bold: true, color: green, align: .center)
        if step < 3 {
            for dot in 0..<3 {
                p.fill(CGRect(x: width / 2 - 46 + CGFloat(dot) * 32, y: 254, width: 28, height: 5), radius: 2.5, color: dot <= step ? green : rgb(0x111111, 0.12))
            }
        }
        switch step {
        case 0:
            p.text("What do you train for?", x: width / 2, baseline: 330, size: 25, bold: true, color: ink, align: .center)
            p.text("One answer. You can change it later.", x: width / 2, baseline: 360, size: 14, bold: false, color: rgb(0x111111, 0.55), align: .center)
            for (index, choice) in ["Run a 10K", "Get stronger", "Lose weight", "Just move more"].enumerated() {
                let top = 384 + CGFloat(index) * 66
                let on = index == 0
                p.fill(CGRect(x: 24, y: top, width: width - 48, height: 56), radius: 16, color: on ? rgb(0xDCFCE7) : rgb(0xFFFFFF))
                p.stroke(CGRect(x: 24, y: top, width: width - 48, height: 56), radius: 16, color: on ? green : rgb(0x111111, 0.1))
                p.text(choice, x: 48, baseline: top + 35, size: 18, bold: on, color: ink)
                if on { p.circle(center: CGPoint(x: width - 54, y: top + 28), radius: 10, color: green) }
            }
        case 1:
            p.text("How many days a week?", x: width / 2, baseline: 330, size: 25, bold: true, color: ink, align: .center)
            for (index, day) in ["2", "3", "4", "5"].enumerated() {
                let left = 24 + CGFloat(index) * 86
                let on = day == "4"
                p.fill(CGRect(x: left, y: 364, width: 74, height: 96), radius: 18, color: on ? green : rgb(0xFFFFFF))
                p.text(day, x: left + 37, baseline: 426, size: 38, bold: true, color: on ? rgb(0xFFFFFF) : ink, align: .center)
            }
            p.text("Four days leaves room to rest.", x: width / 2, baseline: 500, size: 15, bold: false, color: rgb(0x111111, 0.55), align: .center)
        case 2:
            p.text("Your plan is ready", x: width / 2, baseline: 196, size: 25, bold: true, color: ink, align: .center)
            p.context.setLineWidth(20)
            p.context.setStrokeColor(rgb(0x111111, 0.08))
            p.context.strokeEllipse(in: CGRect(x: 105, y: 330, width: 180, height: 180))
            p.context.setStrokeColor(green)
            p.context.setLineCap(.round)
            p.context.addArc(center: CGPoint(x: 195, y: 420), radius: 90, startAngle: -.pi / 2, endAngle: .pi * 0.95, clockwise: false)
            p.context.strokePath()
            p.text("10K", x: 195, baseline: 424, size: 38, bold: true, color: ink, align: .center)
            p.text("in 8 weeks", x: 195, baseline: 450, size: 14, bold: false, color: rgb(0x111111, 0.55), align: .center)
            p.text("4 workouts a week · 32 min each", x: width / 2, baseline: 572, size: 16, bold: true, color: ink, align: .center)
        default:
            p.text("Today", x: 32, baseline: 204, size: 32, bold: true, color: ink)
            p.text("Thursday · Week 1 of 8", x: 32, baseline: 232, size: 15, bold: false, color: rgb(0x111111, 0.55))
            p.fill(CGRect(x: 24, y: 318, width: width - 48, height: 206), radius: 24, color: ink)
            p.text("TEMPO RUN", x: 48, baseline: 356, size: 13, bold: true, color: rgb(0x4ADE80))
            p.text("32 min", x: 48, baseline: 404, size: 44, bold: true, color: rgb(0xFFFFFF))
            p.text("10 easy · 15 at tempo · 7 easy", x: 48, baseline: 434, size: 15, bold: false, color: rgb(0xFFFFFF, 0.65))
            p.fill(CGRect(x: 48, y: 460, width: width - 96, height: 42), radius: 21, color: rgb(0x4ADE80))
            p.text("Start", x: width / 2, baseline: 487, size: 16, bold: true, color: ink, align: .center)
            p.text("This week", x: 32, baseline: 590, size: 18, bold: true, color: ink)
            for (index, day) in ["M", "T", "W", "T", "F", "S", "S"].enumerated() {
                let center = CGPoint(x: 48 + CGFloat(index) * 49, y: 634)
                p.circle(center: center, radius: 18, color: index < 3 ? green : rgb(0x111111, 0.07))
                p.text(day, x: center.x, baseline: center.y + 5, size: 14, bold: true, color: index < 3 ? rgb(0xFFFFFF) : rgb(0x111111, 0.5), align: .center)
            }
        }
        if step < 3 {
            p.fill(CGRect(x: 24, y: 760, width: width - 48, height: 56), radius: 28, color: ink)
            p.text("Continue", x: width / 2, baseline: 794, size: 17, bold: true, color: rgb(0xFFFFFF), align: .center)
        }
    }

    /// A pull request under review: the diff, and the second agent saying what it would reject.
    static func review(_ p: Painter) {
        p.gradient([rgb(0x0D1117), rgb(0x0A0D12)])
        p.fill(CGRect(x: 0, y: 0, width: 960, height: 56), radius: 0, color: rgb(0x161B22))
        p.text("Retry the push when the remote moved", x: 28, baseline: 36, size: 18, bold: true, color: rgb(0xE6EDF3))
        p.text("#418", x: 372, baseline: 36, size: 18, bold: false, color: rgb(0x8B949E))
        p.fill(CGRect(x: 840, y: 16, width: 92, height: 26), radius: 13, color: rgb(0x238636))
        p.text("Open", x: 886, baseline: 34, size: 13, bold: true, color: rgb(0xFFFFFF), align: .center)
        let diff: [(String, UInt32)] = [
            ("  func push() async throws {", 0x0), ("-   try await git(\"push\")", 0xF85149), ("+   while true {", 0x3FB950),
            ("+     do { return try await git(\"push\") }", 0x3FB950), ("+     catch GitError.rejected { try await pull() }", 0x3FB950),
            ("+   }", 0x3FB950), ("  }", 0x0),
        ]
        for (index, line) in diff.enumerated() {
            let top = 84 + CGFloat(index) * 34
            if line.1 != 0 { p.fill(CGRect(x: 24, y: top, width: 560, height: 32), radius: 0, color: rgb(line.1, 0.15)) }
            p.code(line.0, x: 36, baseline: top + 22, size: 15, color: line.1 == 0 ? rgb(0xE6EDF3, 0.8) : rgb(line.1))
        }
        p.fill(CGRect(x: 612, y: 84, width: 324, height: 232), radius: 14, color: rgb(0x161B22))
        p.stroke(CGRect(x: 612, y: 84, width: 324, height: 232), radius: 14, color: rgb(0xF0883E, 0.6))
        p.circle(center: CGPoint(x: 642, y: 116), radius: 14, color: rgb(0xF0883E))
        p.text("R", x: 642, baseline: 122, size: 15, bold: true, color: rgb(0x0D1117), align: .center)
        p.text("Reviewer agent", x: 666, baseline: 121, size: 15, bold: true, color: rgb(0xE6EDF3))
        for (index, line) in ["I would reject this:", "the loop never ends when", "the token expired. Stop after", "3 tries and say why."].enumerated() {
            p.text(line, x: 632, baseline: 166 + CGFloat(index) * 28, size: 16, bold: false, color: rgb(0xE6EDF3, 0.88))
        }
        p.fill(CGRect(x: 632, y: 274, width: 128, height: 28), radius: 8, color: rgb(0xF0883E, 0.2))
        p.text("Changes asked", x: 696, baseline: 293, size: 13, bold: true, color: rgb(0xF0883E), align: .center)
        p.text("Agent A wrote it · Agent B reviewed it · Agent A fixed it in 41 s", x: 28, baseline: 372, size: 15, bold: false, color: rgb(0x8B949E))
        p.fill(CGRect(x: 24, y: 398, width: 560, height: 44), radius: 10, color: rgb(0x238636, 0.18))
        p.circle(center: CGPoint(x: 46, y: 420), radius: 7, color: rgb(0x3FB950))
        p.text("14 checks passed after the fix", x: 64, baseline: 425, size: 15, bold: true, color: rgb(0x3FB950))
    }

    /// The gate, green on the first try: the check above, the words under, the middle left to X's play button.
    static func checksPassed(_ p: Painter) {
        p.gradient([rgb(0x0B3B24), rgb(0x062416)])
        p.circle(center: CGPoint(x: 240, y: 66), radius: 34, color: rgb(0x22C55E))
        p.context.setStrokeColor(rgb(0xFFFFFF))
        p.context.setLineWidth(7)
        p.context.setLineCap(.round)
        p.context.setLineJoin(.round)
        p.context.move(to: CGPoint(x: 224, y: 67))
        p.context.addLine(to: CGPoint(x: 236, y: 79))
        p.context.addLine(to: CGPoint(x: 258, y: 54))
        p.context.strokePath()
        p.text("All checks passed", x: 240, baseline: 208, size: 24, bold: true, color: rgb(0xFFFFFF), align: .center)
        p.text("14 of 14 · 3m 12s · first try", x: 240, baseline: 236, size: 15, bold: false, color: rgb(0xFFFFFF, 0.7), align: .center)
    }

    /// Eight builders, and the train that leaves every 30 minutes with one gate.
    static func trains(_ p: Painter) {
        p.gradient([rgb(0xFBFAF7), rgb(0xF3F1EB)])
        p.text("8 builders, one train every 30 minutes", x: 40, baseline: 58, size: 24, bold: true, color: rgb(0x17171A))
        p.text("Each card owns its files. Builders never wait for the gate.", x: 40, baseline: 88, size: 15, bold: false, color: rgb(0x17171A, 0.55))
        let left: CGFloat = 130
        let right: CGFloat = 920
        for (index, time) in ["09:00", "09:30", "10:00", "10:30"].enumerated() {
            let x = left + CGFloat(index) * (right - left) / 3
            p.fill(CGRect(x: x - 1, y: 120, width: 2, height: 370), radius: 1, color: rgb(0x7C3AED, 0.35))
            p.fill(CGRect(x: x - 28, y: 470, width: 56, height: 24), radius: 12, color: rgb(0x7C3AED))
            p.text("Gate", x: x, baseline: 487, size: 12.5, bold: true, color: rgb(0xFFFFFF), align: .center)
            p.text(time, x: x, baseline: 516, size: 13, bold: false, color: rgb(0x17171A, 0.55), align: .center)
        }
        let colors: [UInt32] = [0x2563EB, 0x0891B2, 0x16A34A, 0xCA8A04, 0xEA580C, 0xDB2777, 0x9333EA, 0x4B5563]
        for lane in 0..<8 {
            let top = 128 + CGFloat(lane) * 41
            p.text("Builder \(lane + 1)", x: 40, baseline: top + 21, size: 13, bold: false, color: rgb(0x17171A, 0.6))
            var x = left + CGFloat((lane * 37) % 90)
            var piece = 0
            while x < right - 40 {
                let width = CGFloat(90 + ((lane + 3) * (piece + 5) * 29) % 140)
                p.fill(CGRect(x: x, y: top + 4, width: min(width, right - x), height: 24), radius: 6, color: rgb(colors[lane], piece % 2 == 0 ? 0.85 : 0.5))
                x += width + 14
                piece += 1
            }
        }
    }
}

extension DashboardSamplePhotos.Painter {
    /// A line of code, in the system's fixed-width face.
    func code(_ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat, color: CGColor, align: Align = .left) {
        guard let font = CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil) else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: align == .left ? x : align == .center ? x - width / 2 : x - width, y: baseline)
        CTLineDraw(line, context)
    }
}
