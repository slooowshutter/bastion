import Foundation
import ImageIO
import PitwallKit

// Card A1802 (CONTRACTS-18.md 6.2). The pictures of the posts: a photo, the
// still of a video or a GIF, an author's photo. A medium the host downloaded
// is read from it (`read_x_media`, a chunk at a time); else, or when the host
// cannot give it, from X's address. An author's photo is always X's. Each is
// read once while the page lives, at most four at a time, and kept in memory.
// A video is played from X's address first; when X does not give it, from the
// host, read into a temporary file. The fixture never reaches the network:
// what its host does not hold stays unread.

/// A picture of the page: a medium of a post on its host (`hostID`, its `media_key`), or an author's photo (no host,
/// its address).
struct DashboardXPictureKey: Hashable, Sendable {
    let hostID: String
    let id: String

    static func avatar(_ url: URL) -> DashboardXPictureKey { DashboardXPictureKey(hostID: "", id: url.absoluteString) }
}

/// A picture that came: its bytes, and its image at each size drawn, made once.
final class DashboardXPicture: Equatable {
    let data: Data
    /// Its size in pixels.
    let pixels: CGSize
    private var images: [Int: CGImage] = [:]

    /// The long edge of a picture in a row, and in the post in front (640 points at 2x and more).
    static let small = 200
    static let large = 1600

    /// Nil when `data` is not an image.
    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        self.data = data
        pixels = CGSize(width: width, height: height)
    }

    /// The picture with its long edge at most `edge` pixels, turned as it was taken; ImageIO reads a JPEG at a fraction
    /// of its size, so a small one never holds the whole picture in memory.
    func image(edge: Int) -> CGImage? {
        if let image = images[edge] { return image }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceShouldCacheImmediately: true,
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        images[edge] = image
        return image
    }

    static func == (lhs: DashboardXPicture, rhs: DashboardXPicture) -> Bool { lhs === rhs }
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
    @Published private(set) var pictures: [DashboardXPictureKey: DashboardXPictureState] = [:]
    @Published private(set) var videos: [DashboardXPictureKey: DashboardXVideoState] = [:]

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
    }

    private var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }
    /// The fixture's pictures are its host's alone: it never reaches X.
    var reachesX: Bool { !(dashboard?.isFixture ?? true) }

    // MARK: Pictures

    /// The key of the picture of `medium` of `row`.
    static func key(_ medium: XPostContent.Media, of row: DashboardXRow) -> DashboardXPictureKey {
        DashboardXPictureKey(hostID: row.id.hostID, id: medium.key)
    }

    /// Reads the picture of `medium` (the photo, or the still of a video) unless it was asked for: from the host when
    /// it downloaded it, else from X.
    func want(_ medium: XPostContent.Media, of row: DashboardXRow) {
        let key = Self.key(medium, of: row)
        guard pictures[key] == nil else { return }
        pictures[key] = .reading
        let onHost = isStored(medium, of: row)
        let web = Self.xAddress(medium.pictureURL)
        enqueue { [weak self] done in
            guard let self else { return done() }
            guard onHost, let commands = self.commands else {
                return self.fromX(web, key, why: "Neither the host nor X gave this picture.", done)
            }
            let box = DataBox()
            self.read(medium.key, preview: medium.kind != .photo, on: row.id.hostID, commands, offset: 0, into: { box.data.append($0) }) { [weak self] result in
                guard let self else { return done() }
                switch result {
                case .success:
                    if let picture = DashboardXPicture(box.data) {
                        self.pictures[key] = .shown(picture)
                        done()
                    } else {
                        self.fromX(web, key, why: "The host gave a picture that is not an image.", done)
                    }
                case .failure(let failure):
                    self.fromX(web, key, why: failure.text, done)
                }
            }
        }
    }

    /// Reads an author's photo from X, unless it was asked for.
    func want(avatar url: URL?) {
        guard let url = Self.xAddress(url, hosts: ["pbs.twimg.com"]) else { return }
        let key = DashboardXPictureKey.avatar(url)
        guard pictures[key] == nil else { return }
        pictures[key] = .reading
        enqueue { [weak self] done in self?.fromX(url, key, why: "This photo is X's.", done) ?? done() }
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

    /// X's own address of a medium: `https` on `pbs.twimg.com` or `video.twimg.com` (an author's photo: `pbs` only).
    /// Any other address is never loaded: the host's copy is read, or nothing shows.
    nonisolated static func xAddress(_ url: URL?, hosts: Set<String> = ["pbs.twimg.com", "video.twimg.com"]) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), hosts.contains(host) else { return nil }
        return url
    }

    /// Reads `url` from X into `key`; `why` is what fails when it cannot be asked (none, not X's, or the fixture).
    private func fromX(_ url: URL?, _ key: DashboardXPictureKey, why: String, _ done: @escaping @MainActor () -> Void) {
        guard let url, reachesX else {
            pictures[key] = .failed(why)
            return done()
        }
        let fetch = self.fetch
        Task { [weak self] in
            let result: DashboardXPictureState
            do {
                let data = try await fetch(url)
                result = DashboardXPicture(data).map(DashboardXPictureState.shown) ?? .failed("X gave a picture that is not an image.")
            } catch {
                result = .failed((error as? DashboardCommandFailure)?.text ?? AppModel.text(of: error))
            }
            self?.pictures[key] = result
            done()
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
        do {
            try manager.createDirectory(at: Self.videoFolder, withIntermediateDirectories: true)
            let part = file.appendingPathExtension("part")
            try? manager.removeItem(at: part)
            guard manager.createFile(atPath: part.path, contents: nil) else { throw DashboardCommandFailure("no file could be made in \(Self.videoFolder.path)") }
            let handle = try FileHandle(forWritingTo: part)
            videos[key] = .reading(0)
            read(medium.key, preview: false, on: row.id.hostID, commands, offset: 0, into: { try handle.write(contentsOf: $0) }) { [weak self] result in
                try? handle.close()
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
            videos[key] = .failed(AppModel.text(of: error))
        }
    }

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
