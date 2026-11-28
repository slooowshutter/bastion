import Foundation
import ImageIO
import PitwallKit

// Card A1802 (CONTRACTS-18.md 6.2). The pictures of the posts: a photo, the
// still of a video or a GIF, an author's photo. A medium the host downloaded
// is read from it (`read_x_media`, a chunk at a time); else, or when the host
// cannot give it, from X's address. An author's photo is always X's. Each is
// read once while the page lives, at most four at a time, and decoded off the
// main thread. A row keeps only its small drawing; the bytes of a picture and
// its large drawing, for the post in front, are kept for the pictures used
// last, up to 64 MB, and read again when one comes back in front.
// A video is played from X's address first; when X does not give it, from the
// host, read into a temporary file, one read of a video at a time; the folder
// of those files is emptied when the app starts. The fixture never reaches the
// network: what its host does not hold stays unread.

/// A picture of the page: a medium of a post on its host (`hostID`, its `media_key`), or an author's photo (no host,
/// its address).
struct DashboardXPictureKey: Hashable, Sendable {
    let hostID: String
    let id: String

    static func avatar(_ url: URL) -> DashboardXPictureKey { DashboardXPictureKey(hostID: "", id: url.absoluteString) }
}

/// A picture decoded at one size: its drawing, and the size of the picture it was drawn from.
final class DashboardXPicture: Equatable, @unchecked Sendable {
    let image: CGImage
    /// The picture's own size in pixels.
    let pixels: CGSize

    /// The long edge of a picture in a row, and in the post in front or its sheet (640 points at 2x and more).
    static let small = 200
    static let large = 2048

    private init(image: CGImage, pixels: CGSize) {
        self.image = image
        self.pixels = pixels
    }

    /// `data` drawn with its long edge at most `edge` pixels, turned as it was taken; nil when it is not an image.
    /// ImageIO reads a JPEG at a fraction of its size, so a small one never holds the whole picture in memory. Slow
    /// for a large picture: called off the main thread.
    nonisolated static func decode(_ data: Data, edge: Int) -> DashboardXPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return DashboardXPicture(image: image, pixels: CGSize(width: width, height: height))
    }

    /// The memory its drawing holds.
    var bytes: Int { image.bytesPerRow * image.height }

    static func == (lhs: DashboardXPicture, rhs: DashboardXPicture) -> Bool { lhs === rhs }
}

/// The pictures used last, each with what it holds in bytes, up to a cap: what is used is kept, the oldest go.
struct DashboardXRecent {
    let cap: Int
    private(set) var bytes = 0
    /// The oldest first.
    private(set) var order: [DashboardXPictureKey] = []
    private var costs: [DashboardXPictureKey: Int] = [:]

    init(cap: Int) {
        self.cap = cap
    }

    /// `key` used now, holding `cost` bytes: the keys that no longer fit, the oldest first, which are gone. The one
    /// used now always stays.
    mutating func use(_ key: DashboardXPictureKey, cost: Int) -> [DashboardXPictureKey] {
        remove(key)
        order.append(key)
        costs[key] = cost
        bytes += cost
        var gone: [DashboardXPictureKey] = []
        while bytes > cap, order.count > 1 {
            let oldest = order.removeFirst()
            bytes -= costs.removeValue(forKey: oldest) ?? 0
            gone.append(oldest)
        }
        return gone
    }

    /// `key` used now, at the cost it had.
    mutating func touch(_ key: DashboardXPictureKey) {
        guard let cost = costs[key], order.last != key else { return }
        _ = use(key, cost: cost)
    }

    mutating func remove(_ key: DashboardXPictureKey) {
        guard let cost = costs.removeValue(forKey: key) else { return }
        bytes -= cost
        order.removeAll { $0 == key }
    }

    func holds(_ key: DashboardXPictureKey) -> Bool { costs[key] != nil }
}

enum DashboardXPictureState: Equatable {
    case reading
    case shown(DashboardXPicture)
    /// Why it could not be read or drawn.
    case failed(String)
}

/// A video read from its host into a file.
enum DashboardXVideoState: Equatable {
    /// The share read, 0 to 1.
    case reading(Double)
    case ready(URL)
    case failed(String)
}

@MainActor
final class DashboardXMedia: ObservableObject {
    /// Each picture asked for, drawn small once it came.
    @Published private(set) var pictures: [DashboardXPictureKey: DashboardXPictureState] = [:]
    /// The large drawings of the pictures used last, for the post in front.
    @Published private(set) var large: [DashboardXPictureKey: DashboardXPicture] = [:]
    @Published private(set) var videos: [DashboardXPictureKey: DashboardXVideoState] = [:]
    /// The bytes of the pictures used last, read again for a large drawing once gone; with `large`, at most `cap`.
    private(set) var originals: [DashboardXPictureKey: Data] = [:]
    /// A test gives a smaller cap.
    var recent = DashboardXRecent(cap: DashboardXMedia.cap)
    /// The pictures whose large drawing is wanted, and those drawn now.
    private var wantsLarge: Set<DashboardXPictureKey> = []
    private var drawing: Set<DashboardXPictureKey> = []
    /// Drawings made off the main thread, not back yet.
    private var decoding = 0

    /// The bytes of the originals and the large drawings kept: 64 MB.
    static let cap = 64 << 20

    /// Reads X's address. A test gives its own.
    var fetch: @Sendable (URL) async throws -> Data = { url in
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DashboardCommandFailure("X answered \(http.statusCode)")
        }
        return data
    }

    /// The reads that wait, and how many run: four at a time.
    private var waiting: [(@escaping @MainActor () -> Void) -> Void] = []
    private var running = 0
    static let atOnce = 4

    /// Where the videos read from a host are kept while the app runs.
    static let videoFolder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-x-videos", isDirectory: true)

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardXMedia>.weakToStrongObjects()

    static func of(_ dashboard: DashboardModel) -> DashboardXMedia {
        if let media = kept.object(forKey: dashboard) { return media }
        let media = DashboardXMedia(dashboard: dashboard)
        kept.setObject(media, forKey: dashboard)
        return media
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        _ = Self.clearVideos
    }

    /// The videos of the runs before are gone once this process shows its first post.
    private static let clearVideos: Void = clearVideoFolder()

    /// Empties the folder of the videos read from a host.
    static func clearVideoFolder() {
        try? FileManager.default.removeItem(at: videoFolder)
    }

    private var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    /// A read or a drawing is on its way.
    var isBusy: Bool { running > 0 || !waiting.isEmpty || decoding > 0 }
    /// The fixture's pictures are its host's alone: it never reaches X.
    var reachesX: Bool { !(dashboard?.isFixture ?? true) }

    // MARK: Pictures

    /// The key of the picture of `medium` of `row`.
    static func key(_ medium: XPostContent.Media, of row: DashboardXRow) -> DashboardXPictureKey {
        DashboardXPictureKey(hostID: row.id.hostID, id: medium.key)
    }

    /// Reads the picture of `medium` (the photo, or the still of a video) unless it was asked for: from the host when
    /// it downloaded it, else from X. Drawn small; its bytes kept a while, for its large drawing.
    func want(_ medium: XPostContent.Media, of row: DashboardXRow) {
        let key = Self.key(medium, of: row)
        guard pictures[key] == nil else { return }
        pictures[key] = .reading
        load(medium, of: row) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let data):
                self.draw(data, as: key, keep: true)
            case .failure(let failure):
                self.pictures[key] = .failed(failure.text)
            }
        }
    }

    /// The post in front shows `medium` large: its large drawing is made from its bytes, read again when they are gone.
    func wantLarge(_ medium: XPostContent.Media, of row: DashboardXRow) {
        let key = Self.key(medium, of: row)
        wantsLarge.insert(key)
        if large[key] != nil {
            recent.touch(key)
            return
        }
        guard !drawing.contains(key) else { return }
        if let data = originals[key] {
            drawLarge(data, as: key)
        } else if case .shown? = pictures[key] {
            // Its bytes went for room: read again, the small drawing shown meanwhile.
            drawing.insert(key)
            load(medium, of: row) { [weak self] result in
                guard let self else { return }
                self.drawing.remove(key)
                if case .success(let data) = result { self.drawLarge(data, as: key) }
            }
        } else {
            want(medium, of: row)
        }
    }

    /// Reads an author's photo from X, unless it was asked for. Only its small drawing is kept.
    func want(avatar url: URL?) {
        guard let url = Self.xAddress(url, hosts: ["pbs.twimg.com"]) else { return }
        let key = DashboardXPictureKey.avatar(url)
        guard pictures[key] == nil else { return }
        pictures[key] = .reading
        enqueue { [weak self] done in
            guard let self else { return done() }
            self.fromX(url, why: "This photo is X's.") { [weak self] result in
                switch result {
                case .success(let data): self?.draw(data, as: key, keep: false)
                case .failure(let failure): self?.pictures[key] = .failed(failure.text)
                }
                done()
            }
        }
    }

    /// The bytes of `medium`: from the host when it downloaded it, else from X; in the queue of reads.
    private func load(_ medium: XPostContent.Media, of row: DashboardXRow, then: @escaping @MainActor (Result<Data, DashboardCommandFailure>) -> Void) {
        let onHost = isStored(medium, of: row)
        let web = Self.xAddress(medium.pictureURL)
        enqueue { [weak self] done in
            guard let self else { return done() }
            let finish: @MainActor (Result<Data, DashboardCommandFailure>) -> Void = { result in
                then(result)
                done()
            }
            guard onHost, let commands = self.commands else {
                return self.fromX(web, why: "Neither the host nor X gave this picture.", finish)
            }
            let box = DataBox()
            self.read(medium.key, preview: medium.kind != .photo, on: row.id.hostID, commands, offset: 0, into: { box.data.append($0) }) { [weak self] result in
                guard let self else { return done() }
                switch result {
                case .success: finish(.success(box.data))
                case .failure(let failure): self.fromX(web, why: failure.text, finish)
                }
            }
        }
    }

    /// Draws `data` small off the main thread; then shows it, and keeps its bytes for a large drawing (`keep`).
    private func draw(_ data: Data, as key: DashboardXPictureKey, keep: Bool) {
        decoding += 1
        Task { [weak self] in
            let picture = await Task.detached { DashboardXPicture.decode(data, edge: DashboardXPicture.small) }.value
            guard let self else { return }
            self.decoding -= 1
            guard let picture else {
                self.pictures[key] = .failed("This picture is not an image.")
                return
            }
            self.pictures[key] = .shown(picture)
            guard keep else { return }
            self.originals[key] = data
            self.account(key)
            if self.wantsLarge.contains(key) { self.drawLarge(data, as: key) }
        }
    }

    /// Draws `data` large off the main thread, for the post in front.
    private func drawLarge(_ data: Data, as key: DashboardXPictureKey) {
        guard !drawing.contains(key) else { return }
        drawing.insert(key)
        decoding += 1
        Task { [weak self] in
            let picture = await Task.detached { DashboardXPicture.decode(data, edge: DashboardXPicture.large) }.value
            guard let self else { return }
            self.decoding -= 1
            self.drawing.remove(key)
            guard let picture else { return }
            self.originals[key] = data
            self.large[key] = picture
            self.account(key)
        }
    }

    /// `key` used now, at what its bytes and its large drawing hold; the pictures used longest ago go past the cap.
    private func account(_ key: DashboardXPictureKey) {
        let cost = (originals[key]?.count ?? 0) + (large[key]?.bytes ?? 0)
        for gone in recent.use(key, cost: cost) {
            originals[gone] = nil
            large[gone] = nil
        }
    }

    /// Forgets the pictures and videos that could not be read: Refresh asks for them again.
    func forgetFailed() {
        pictures = pictures.filter { if case .failed = $0.value { false } else { true } }
        videos = videos.filter { if case .failed = $0.value { false } else { true } }
    }

    /// True when the host of `row` downloaded `medium`, for this post or another it lists.
    private func isStored(_ medium: XPostContent.Media, of row: DashboardXRow) -> Bool {
        row.isStored(medium.key) || (dashboard.map { DashboardX.of($0).isStored(medium.key, onHost: row.id.hostID) } ?? false)
    }

    func picture(_ key: DashboardXPictureKey) -> DashboardXPicture? {
        if case .shown(let picture)? = pictures[key] { return picture }
        return nil
    }

    /// X's own address of a medium: `https` on `pbs.twimg.com` or `video.twimg.com` (an author's photo: `pbs` only),
    /// with no user, password or port, as the phone's `XMediaAddress`. Any other address is never loaded: the host's
    /// copy is read, or nothing shows.
    nonisolated static func xAddress(_ url: URL?, hosts: Set<String> = ["pbs.twimg.com", "video.twimg.com"]) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.host?.lowercased(), hosts.contains(host), parts.user == nil, parts.password == nil, parts.port == nil
        else { return nil }
        return url
    }

    /// Reads `url` from X; `why` is what fails when it cannot be asked (none, not X's, or the fixture).
    private func fromX(_ url: URL?, why: String, _ done: @escaping @MainActor (Result<Data, DashboardCommandFailure>) -> Void) {
        guard let url, reachesX else { return done(.failure(DashboardCommandFailure(why))) }
        let fetch = self.fetch
        Task {
            do {
                done(.success(try await fetch(url)))
            } catch {
                done(.failure((error as? DashboardCommandFailure) ?? DashboardCommandFailure(AppModel.text(of: error))))
            }
        }
    }

    private func enqueue(_ job: @escaping (@escaping @MainActor () -> Void) -> Void) {
        waiting.append(job)
        next()
    }

    private func next() {
        while running < Self.atOnce, !waiting.isEmpty {
            let job = waiting.removeFirst()
            running += 1
            let once = DataBox()
            job { [weak self] in
                guard let self, !once.isDone else { return }
                once.isDone = true
                self.running -= 1
                self.next()
            }
        }
    }

    // MARK: Videos

    /// Reads the video `medium` of `row` from its host into a temporary file, a chunk at a time; once read, it plays from
    /// there. Nothing happens while a read runs or once it is read.
    func readVideo(_ medium: XPostContent.Media, of row: DashboardXRow) {
        let key = Self.key(medium, of: row)
        switch videos[key] {
        case .reading?, .ready?: return
        case .failed?, nil: break
        }
        guard isStored(medium, of: row), let commands else {
            videos[key] = .failed("\(hostName(row.id.hostID)) did not download this video.")
            return
        }
        let file = Self.videoFolder.appendingPathComponent("\(Self.safe(row.id.hostID))-\(Self.safe(medium.key)).mp4")
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path), !Self.readingVideos.contains(file) {
            videos[key] = .ready(file)
            return
        }
        // One read of a video at a time, also for the page of another window: the other's file comes in a moment.
        guard Self.readingVideos.insert(file).inserted else {
            videos[key] = .failed("This video is being read for another window. Try again in a moment.")
            return
        }
        do {
            try manager.createDirectory(at: Self.videoFolder, withIntermediateDirectories: true)
            let part = Self.videoFolder.appendingPathComponent("\(UUID().uuidString).part")
            guard manager.createFile(atPath: part.path, contents: nil) else { throw DashboardCommandFailure("no file could be made in \(Self.videoFolder.path)") }
            let handle = try FileHandle(forWritingTo: part)
            videos[key] = .reading(0)
            read(medium.key, preview: false, on: row.id.hostID, commands, offset: 0, into: { try handle.write(contentsOf: $0) }) { [weak self] result in
                try? handle.close()
                Self.readingVideos.remove(file)
                switch result {
                case .success:
                    do {
                        try? manager.removeItem(at: file)
                        try manager.moveItem(at: part, to: file)
                        self?.videos[key] = .ready(file)
                    } catch {
                        self?.videos[key] = .failed(AppModel.text(of: error))
                    }
                case .failure(let failure):
                    try? manager.removeItem(at: part)
                    self?.videos[key] = .failed(failure.text)
                }
            } progress: { [weak self] share in
                self?.videos[key] = .reading(share)
            }
        } catch {
            Self.readingVideos.remove(file)
            videos[key] = .failed(AppModel.text(of: error))
        }
    }

    /// The video files being read now, by any page of this app.
    private static var readingVideos: Set<URL> = []

    // MARK: Reading from a host

    /// Reads `mediaKey` from `offset` on, a chunk at a time, giving each chunk to `into`, until the host has given
    /// it all.
    private func read(
        _ mediaKey: String, preview: Bool, on hostID: String, _ commands: DashboardCommands, offset: UInt64, into: @escaping @MainActor (Data) throws -> Void,
        done: @escaping @MainActor (Result<Void, DashboardCommandFailure>) -> Void, progress: @escaping @MainActor (Double) -> Void = { _ in }
    ) {
        var request = PWReadXMedia()
        request.mediaKey = mediaKey
        request.offset = offset
        request.preview = preview
        commands.send(hostID, .readXMedia(request)) { [weak self] answer in
            switch answer {
            case .success(.xMediaChunk(let chunk)) where chunk.mediaKey == mediaKey && chunk.offset == offset:
                do {
                    try into(chunk.data)
                } catch {
                    return done(.failure(DashboardCommandFailure(AppModel.text(of: error))))
                }
                let read = offset + UInt64(chunk.data.count)
                if chunk.data.isEmpty || read >= chunk.totalBytes { return done(.success(())) }
                progress(Double(read) / Double(max(1, chunk.totalBytes)))
                guard let self else { return done(.failure(DashboardCommandFailure("the page is gone"))) }
                self.read(mediaKey, preview: preview, on: hostID, commands, offset: read, into: into, done: done, progress: progress)
            case .success:
                done(.failure(.unexpected))
            case .failure(let failure):
                done(.failure(failure))
            }
        }
    }

    func hostName(_ hostID: String) -> String {
        commands?.hosts().first { $0.chip.id == hostID }?.chip.name ?? "The Mac"
    }

    /// A name that is safe in a file name: letters, digits, "-" and "_".
    private static func safe(_ text: String) -> String {
        String(text.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "_" })
    }
}

/// The bytes of a picture while its chunks come; and whether a read is over.
@MainActor
private final class DataBox {
    var data = Data()
    var isDone = false
}
