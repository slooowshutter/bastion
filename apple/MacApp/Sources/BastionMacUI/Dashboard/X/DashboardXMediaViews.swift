import AVKit
import Combine
import BastionKit
import SwiftUI

// Card A1802 (CONTRACTS-18.md 6.2). The media of a post as X lays them out:
// one photo in its own shape; two side by side; three, one tall at the left
// and two at the right; four in a square; with 2 points between them, in a
// box of rounded corners. A click on a photo opens it large. A video or a GIF
// shows its still and a play button, and plays with AVKit in place: from X's
// address first; when X does not give it, from the host, read into a
// temporary file. A GIF loops, silent, with no controls, as on X.

/// The media of a post, laid out.
struct DashboardXMediaGrid: View {
    @ObservedObject var media: DashboardXMedia
    /// The post whose host holds the media.
    let row: DashboardXRow
    let items: [XPostContent.Media]
    let look: DashboardLook
    /// A photo clicked, by its place.
    let open: (Int) -> Void

    static let gap: CGFloat = 2
    /// The tallest a photo alone may be.
    static let tallest: CGFloat = 460

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let photos = items.filter { $0.kind == .photo }
        Group {
            switch DashboardXMediaLayout.of(items) {
            case .none:
                EmptyView()
            case .one:
                let ratio = Self.ratio(photos[0])
                if ratio < 0.75 {
                    // A tall photo stands at its own shape, as high as X lets it be.
                    HStack(spacing: 0) {
                        cell(photos, 0).frame(width: (Self.tallest * ratio).rounded(), height: Self.tallest).clipShape(shape)
                            .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
                        Spacer(minLength: 0)
                    }
                } else {
                    cell(photos, 0).aspectRatio(min(ratio, 2.4), contentMode: .fit).frame(maxWidth: .infinity).clipShape(shape)
                        .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
                }
            case .two:
                HStack(spacing: Self.gap) {
                    cell(photos, 0)
                    cell(photos, 1)
                }
                .aspectRatio(16 / 9, contentMode: .fit).clipShape(shape).overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
            case .three:
                HStack(spacing: Self.gap) {
                    cell(photos, 0)
                    VStack(spacing: Self.gap) {
                        cell(photos, 1)
                        cell(photos, 2)
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit).clipShape(shape).overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
            case .four:
                VStack(spacing: Self.gap) {
                    HStack(spacing: Self.gap) {
                        cell(photos, 0)
                        cell(photos, 1)
                    }
                    HStack(spacing: Self.gap) {
                        cell(photos, 2)
                        cell(photos, 3)
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit).clipShape(shape).overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
            case .video, .gif:
                DashboardXVideo(media: media, row: row, medium: items[0], look: look)
                    .aspectRatio(min(max(Self.ratio(items[0]), 0.75), 2.4), contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardXID.media)
    }

    /// Width over height, from X's sizes; a square when X gave none.
    static func ratio(_ medium: XPostContent.Media) -> CGFloat {
        medium.width > 0 && medium.height > 0 ? CGFloat(medium.width) / CGFloat(medium.height) : 1
    }

    /// One photo, filling its place.
    private func cell(_ photos: [XPostContent.Media], _ index: Int) -> some View {
        let medium = photos[index]
        let key = DashboardXMedia.key(medium, of: row)
        let state = media.pictures[key]
        return Rectangle().fill(look.wash)
            .overlay {
                switch state {
                case .shown(let picture)?:
                    // The large drawing once made; the small one until then.
                    Image(decorative: media.large[key]?.image ?? picture.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                case .failed(let why)?:
                    VStack(spacing: 6) {
                        Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(look.faint)
                        Text(DashboardIdeasWords.couldNotLoad).font(look.ui(12)).foregroundStyle(look.soft)
                    }
                    .help(PairSheetModel.shown(why))
                case .reading?, nil:
                    ProgressView().controlSize(.small)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { open(index) }
            .onAppear { media.wantLarge(medium, of: row) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(medium.altText.isEmpty ? "Photo \(index + 1) of \(photos.count)" : PairSheetModel.shown(medium.altText))
            .accessibilityAddTraits(.isButton)
            .help(medium.altText.isEmpty ? "Open the photo" : PairSheetModel.shown(medium.altText))
    }
}

/// A video or a GIF: its still and a play button, then the player in place.
private struct DashboardXVideo: View {
    @ObservedObject var media: DashboardXMedia
    let row: DashboardXRow
    let medium: XPostContent.Media
    let look: DashboardLook
    @StateObject private var playback = DashboardXPlayback()
    /// Where it plays from: X's address, then the host's copy.
    @State private var fromHost = false
    /// Why X's address did not play.
    @State private var xFailed: String?

    private var key: DashboardXPictureKey { DashboardXMedia.key(medium, of: row) }
    private var isGIF: Bool { medium.kind == .gif }

    var body: some View {
        ZStack {
            Rectangle().fill(DashboardXMetrics.video)
            if let player = playback.player {
                DashboardXPlayerView(player: player, controls: !isGIF)
            } else {
                still
                if let problem {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(look.amber)
                        Text(problem).font(look.ui(12.5)).foregroundStyle(DashboardXMetrics.onPicture.opacity(0.9)).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DashboardXMetrics.video.opacity(0.7)))
                    .padding(20)
                } else if case .reading(let share)? = media.videos[key] {
                    VStack(spacing: 8) {
                        ProgressView(value: share).progressViewStyle(.linear).frame(width: 160).tint(DashboardXMetrics.onPicture)
                        Text("Reading the video from \(hostName)… \(Int(share * 100))%").font(look.ui(12)).foregroundStyle(DashboardXMetrics.onPicture.opacity(0.9))
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DashboardXMetrics.video.opacity(0.6)))
                } else {
                    Button(action: play) {
                        Image(systemName: "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(DashboardXMetrics.onPicture)
                            .offset(x: 2)
                            .frame(width: 58, height: 58)
                            .background(Circle().fill(DashboardXMetrics.blue))
                            .overlay(Circle().strokeBorder(DashboardXMetrics.onPicture.opacity(0.9), lineWidth: 2.5))
                            .shadow(color: DashboardXMetrics.video.opacity(0.35), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .help(isGIF ? "Play the GIF" : "Play the video")
                    .accessibilityLabel(isGIF ? "Play the GIF" : "Play the video")
                }
                VStack {
                    Spacer()
                    HStack {
                        Text(isGIF ? "GIF" : DashboardXWords.duration(medium.durationMs))
                            .font(look.ui(11.5, .semibold)).monospacedDigit().foregroundStyle(DashboardXMetrics.onPicture)
                            .padding(.horizontal, 6).frame(height: 20)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(DashboardXMetrics.video.opacity(0.65)))
                        Spacer()
                    }
                }
                .padding(10)
            }
        }
        .onAppear { media.wantLarge(medium, of: row) }
        .onChange(of: playback.failure) { _, failure in
            guard let failure, !fromHost else { return }
            xFailed = failure
            playFromHost()
        }
        .onChange(of: media.videos[key]) { _, state in
            if fromHost, case .ready(let file)? = state, playback.player == nil { playback.play(file, loops: isGIF) }
        }
        .onDisappear { playback.stop() }
    }

    private var still: some View {
        Group {
            if let image = media.large[key]?.image ?? media.picture(key)?.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var hostName: String { media.hostName(row.id.hostID) }

    /// Why it does not play: X and the host both failed, or the host's copy did not play.
    private var problem: String? {
        guard fromHost else { return nil }
        let host: String
        if case .failed(let why)? = media.videos[key] {
            host = PairSheetModel.shown(why)
        } else if let failure = playback.failure {
            host = PairSheetModel.shown(failure)
        } else {
            return nil
        }
        guard let xFailed else { return "This video could not be played: \(host)" }
        return "This video could not be played. X: \(PairSheetModel.shown(xFailed)). \(hostName): \(host)"
    }

    private func play() {
        if media.reachesX, let url = DashboardXMedia.xAddress(medium.bestVideoURL) {
            fromHost = false
            playback.play(url, loops: isGIF)
        } else {
            playFromHost()
        }
    }

    private func playFromHost() {
        fromHost = true
        playback.stop()
        if case .ready(let file)? = media.videos[key] {
            playback.play(file, loops: isGIF)
        } else {
            media.readVideo(medium, of: row)
        }
    }
}

/// The player of a video: AVKit's, its failure told.
@MainActor
final class DashboardXPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    /// Why the last address did not play.
    @Published private(set) var failure: String?
    private var watches: Set<AnyCancellable> = []

    /// Plays `url`; a GIF (`loops`) again and again, silent.
    func play(_ url: URL, loops: Bool) {
        stop()
        failure = nil
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = loops
        item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak item] status in
                guard status == .failed else { return }
                MainActor.assumeIsolated {
                    self?.failure = item?.error.map { AppModel.text(of: $0) } ?? "it could not be played"
                    self?.stop()
                }
            }
            .store(in: &watches)
        if loops {
            NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                .receive(on: RunLoop.main)
                .sink { [weak player] _ in
                    MainActor.assumeIsolated {
                        player?.seek(to: .zero)
                        player?.play()
                    }
                }
                .store(in: &watches)
        }
        self.player = player
        player.play()
    }

    func stop() {
        player?.pause()
        player = nil
        watches.removeAll()
    }
}

/// AVKit's player view: inline controls for a video, none for a GIF.
private struct DashboardXPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let controls: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = controls ? .inline : .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = controls
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

// MARK: - A photo, large

/// A photo of a post, large, in a sheet over the window: as large as the window lets it be, never past its own pixels,
/// under a bar with its author and its place. Esc closes it; ← and → go through the photos.
struct DashboardXPhotoSheet: View {
    @ObservedObject var media: DashboardXMedia
    let row: DashboardXRow
    let values: DashboardXPostValues
    let look: DashboardLook
    let room: CGSize
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    init(media: DashboardXMedia, row: DashboardXRow, values: DashboardXPostValues, look: DashboardLook, room: CGSize, index: Int) {
        self.media = media
        self.row = row
        self.values = values
        self.look = look
        self.room = room
        _index = State(initialValue: index)
    }

    var body: some View {
        let photos = values.media.filter { $0.kind == .photo }
        let place = min(max(0, index), max(0, photos.count - 1))
        let medium = photos.indices.contains(place) ? photos[place] : nil
        let key = medium.map { DashboardXMedia.key($0, of: row) }
        let picture = key.flatMap { media.large[$0] ?? media.picture($0) }
        let pixels = picture?.pixels ?? medium.map { CGSize(width: max(1, $0.width), height: max(1, $0.height)) } ?? CGSize(width: 800, height: 800)
        let box = DashboardIdeaPhotoSheet.box(pixels: pixels, room: room)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text([values.name, values.username].filter { !$0.isEmpty }.joined(separator: " "))
                        .font(look.ui(13, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    Text("Photo \(place + 1) of \(photos.count)").font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft)
                }
                Spacer(minLength: 12)
                if photos.count > 1 {
                    sheetButton(glyph: "chevron.left", help: "Previous photo (←)", key: .leftArrow, isOn: place > 0) { index = place - 1 }
                    sheetButton(glyph: "chevron.right", help: "Next photo (→)", key: .rightArrow, isOn: place < photos.count - 1) { index = place + 1 }
                }
                Button("Close") { dismiss() }
                    .buttonStyle(.plain)
                    .font(look.ui(12.5, .medium)).foregroundStyle(look.strong)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            ZStack {
                Rectangle().fill(look.wash)
                if let image = picture?.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: box.width, height: box.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .onAppear { if let medium { media.wantLarge(medium, of: row) } }
            .onChange(of: place) { _, _ in if let medium { media.wantLarge(medium, of: row) } }
        }
        .frame(width: max(box.width + 32, DashboardIdeaPhotoSheet.minWidth))
        .background(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
    }

    private func sheetButton(glyph: String, help: String, key: KeyEquivalent, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26)
                .foregroundStyle(isOn ? look.strong : look.faint)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [])
        .disabled(!isOn)
        .help(help)
    }
}
