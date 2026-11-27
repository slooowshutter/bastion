import AVFoundation
import AVKit
import Combine
import PitwallKit
import SwiftUI

// Card A1803 (CONTRACTS-18.md 6.2, 7). The photos, videos and GIFs of a post
// as X lays them out: one alone at its shape, two side by side, three with
// the first one tall, four in a square of four; a video with its still, its
// length and a play button, played inline with AVKit from X's address, else
// from the host's copy.

private typealias C = PhoneTheme.Color
private typealias X = PhoneTheme.X

/// What a grid does with its media.
struct XMediaActions: Sendable {
    /// A photo opens full screen, by its place among the post's media.
    var open: @MainActor @Sendable (_ place: Int) -> Void = { _ in }
    var load: @MainActor @Sendable (_ id: String) async -> Void = { _ in }
    /// The host's copy of a video, as a file, when X's address fails.
    var videoFile: @MainActor @Sendable (_ key: String) async throws -> URL = { _ in throw XMediaError.unknown }
}

struct XMediaGrid: View {
    var media: [XPostContent.Media]
    var tiles: [IdeaPhotoTile]
    var radius: CGFloat = X.mediaRadius
    var actions = XMediaActions()

    @State private var width: CGFloat = 0

    var body: some View {
        let shown = Array(zip(media, tiles).prefix(4).enumerated())
        Group {
            if shown.count == 1, let (medium, tile) = shown.first?.element {
                cell(medium, tile, place: 0)
                    .frame(height: Self.singleHeight(medium, width: width > 0 ? width : 370))
            } else {
                grid(shown.map { ($0.offset, $0.element.0, $0.element.1) })
                    .frame(height: ((width > 0 ? width : 370) * 9 / 16).rounded())
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .background(
            GeometryReader { space in
                Color.clear
                    .onAppear { width = space.size.width }
                    .onChange(of: space.size.width) { width = space.size.width }
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("xPost.media")
    }

    /// One photo or video alone: as wide as the text, at its shape, never
    /// higher than `singleMaxHeight`.
    static func singleHeight(_ medium: XPostContent.Media, width: CGFloat) -> CGFloat {
        guard medium.width > 0, medium.height > 0 else { return (width * 9 / 16).rounded() }
        let aspect = min(3, max(0.5, CGFloat(medium.width) / CGFloat(medium.height)))
        return min(X.singleMaxHeight, (width / aspect).rounded())
    }

    /// Two side by side; three with the first tall at the left; four in a
    /// square of four.
    @ViewBuilder private func grid(_ items: [(Int, XPostContent.Media, IdeaPhotoTile)]) -> some View {
        let gap = X.mediaGap
        switch items.count {
        case 2:
            HStack(spacing: gap) { ForEach(items, id: \.0) { cell($0.1, $0.2, place: $0.0) } }
        case 3:
            HStack(spacing: gap) {
                cell(items[0].1, items[0].2, place: 0)
                VStack(spacing: gap) { ForEach(items.dropFirst(), id: \.0) { cell($0.1, $0.2, place: $0.0) } }
            }
        default:
            VStack(spacing: gap) {
                HStack(spacing: gap) { ForEach(items.prefix(2), id: \.0) { cell($0.1, $0.2, place: $0.0) } }
                HStack(spacing: gap) { ForEach(items.dropFirst(2), id: \.0) { cell($0.1, $0.2, place: $0.0) } }
            }
        }
    }

    @ViewBuilder private func cell(_ medium: XPostContent.Media, _ tile: IdeaPhotoTile, place: Int) -> some View {
        if medium.kind == .photo {
            Button { actions.open(place) } label: { XPicture(tile: tile, fit: false) }
                .buttonStyle(PhonePlainStyle())
                .task(id: tile.id) {
                    if tile.picture == nil, !tile.failed { await actions.load(tile.id) }
                }
                .accessibilityLabel(medium.altText.isEmpty ? "Photo \(place + 1) of \(media.count)" : medium.altText)
                .accessibilityAddTraits(.isImage)
                .accessibilityHint("Opens the photo full screen")
                .accessibilityIdentifier("xPost.photo.\(place)")
        } else {
            XVideo(medium: medium, tile: tile, actions: actions)
                .accessibilityIdentifier("xPost.video.\(place)")
        }
    }
}

/// A picture that fills its frame, on the raised color while it loads.
struct XPicture: View {
    var tile: IdeaPhotoTile
    /// Fitted whole, on black (a video's still), else filling its frame.
    var fit: Bool

    var body: some View {
        Rectangle()
            .fill(fit ? SwiftUI.Color.black : C.raised)
            .overlay {
                if let picture = tile.picture {
                    if fit {
                        picture.swiftUI.resizable().interpolation(.high).scaledToFit()
                    } else {
                        picture.swiftUI.resizable().interpolation(.high).scaledToFill()
                    }
                } else if tile.failed {
                    Image(systemName: "photo")
                        .phoneFont(22)
                        .foregroundStyle(C.faint)
                } else {
                    ProgressView().controlSize(.small).tint(C.mute)
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }
}

/// A video or a GIF: its still with a play button and its length (or
/// "GIF"); a tap plays it inline. X's address first; when it fails, the
/// copy of the host. A GIF loops, muted, as X plays it.
struct XVideo: View {
    var medium: XPostContent.Media
    var tile: IdeaPhotoTile
    var actions: XMediaActions

    @State private var player: AVPlayer?
    /// A GIF goes back to its start at each end.
    @State private var loop: Task<Void, Never>?
    @State private var failure: String?
    @State private var waiting = false

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .background(SwiftUI.Color.black)
                    .onDisappear {
                        player.pause()
                        loop?.cancel()
                    }
            } else {
                Button { start() } label: { still }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel(medium.kind == .gif ? "GIF" : "Video, \(XFormat.duration(ms: medium.durationMs))")
                    .accessibilityHint("Plays it here")
            }
        }
        .task(id: tile.id) {
            if tile.picture == nil, !tile.failed { await actions.load(tile.id) }
        }
    }

    private var still: some View {
        XPicture(tile: tile, fit: true)
            .overlay {
                if waiting {
                    ProgressView().tint(.white)
                } else {
                    Circle()
                        .fill(X.blue)
                        .frame(width: X.play, height: X.play)
                        .overlay(
                            Image(systemName: "play.fill")
                                .font(.system(size: X.playIcon, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 2))
                        .overlay(Circle().strokeBorder(SwiftUI.Color.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(medium.kind == .gif ? "GIF" : XFormat.duration(ms: medium.durationMs))
                    .font(.system(size: X.tagSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, X.tagSide)
                    .frame(height: X.tagHeight)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(SwiftUI.Color.black.opacity(0.7)))
                    .padding(X.tagInset)
            }
            .overlay(alignment: .bottom) {
                if let failure {
                    Text(failure)
                        .phoneFont(12.5)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(SwiftUI.Color.black.opacity(0.7)))
                        .padding(.bottom, X.tagInset + X.tagHeight + 6)
                }
            }
    }

    private func start() {
        guard !waiting else { return }
        failure = nil
        // Only X's own address plays from the network; anything else, the host's copy.
        guard let url = XMediaAddress.allowed(medium.bestVideoURL) else {
            Task { await fromHost() }
            return
        }
        let item = AVPlayerItem(url: url)
        play(item)
        Task {
            // X's address may be gone (a deleted post) or out of reach: the host's copy then.
            for await status in item.publisher(for: \.status).values {
                if status == .failed {
                    ideasLog.notice("video \(medium.key, privacy: .public) from X failed, from the host now")
                    await fromHost()
                    return
                }
                if status == .readyToPlay { return }
            }
        }
    }

    private func fromHost() async {
        waiting = true
        defer { waiting = false }
        do {
            let file = try await actions.videoFile(medium.key)
            play(AVPlayerItem(url: file))
        } catch {
            ideasLog.error("video \(medium.key, privacy: .public) cannot be played: \(String(describing: error), privacy: .public)")
            player = nil
            failure = "This video could not be played."
        }
    }

    private func play(_ item: AVPlayerItem) {
        let next = AVPlayer(playerItem: item)
        loop?.cancel()
        loop = nil
        if medium.kind == .gif {
            next.isMuted = true
            next.actionAtItemEnd = .none
            loop = Task {
                for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                    Self.again(next)
                }
            }
        }
        player = next
        next.play()
    }

    private static func again(_ player: AVPlayer) {
        player.seek(to: .zero)
        player.play()
    }
}
