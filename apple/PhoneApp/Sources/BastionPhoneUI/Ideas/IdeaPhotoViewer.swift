import CoreGraphics
import CoreTransferable
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Card A1501 (CONTRACTS-15.md 4.4). A photo of an idea full screen, on
// black: pinch and a double tap zoom, a swipe sideways goes to the next one,
// a swipe down closes it, and Share gives the photo to the system share
// sheet.

private typealias C = PhoneTheme.Color
private typealias V = PhoneTheme.Viewer

extension PhoneTheme {
    /// Card A1501: the photo viewer.
    enum Viewer {
        static let barHeight: CGFloat = 52
        static let button: CGFloat = 36
        static let icon: CGFloat = 15
        static let countSize: CGFloat = 14
        static let doubleTapZoom: CGFloat = 2.5
        static let maxZoom: CGFloat = 5
        /// A swipe down this far, or thrown this far, closes the viewer.
        static let closeDrop: CGFloat = 110
        static let closeThrow: CGFloat = 320
    }
}

/// What the viewer shows.
struct IdeaPhotoViewerValues: Equatable, Sendable {
    /// The photos of the idea, each with its largest picture so far.
    var photos: [IdeaPhotoTile]
    /// The photo it opens on.
    var start: Int

    /// "2 of 3"; nothing for one photo.
    func count(at index: Int) -> String? {
        photos.count > 1 ? "\(index + 1) of \(photos.count)" : nil
    }
}

struct IdeaPhotoViewer: View {
    var values: IdeaPhotoViewerValues
    var close: @MainActor () -> Void = {}
    /// Loads a photo at full size.
    var load: @MainActor (_ photoID: String) async -> Void = { _ in }

    @State private var current: Int?
    @State private var zoomed = false
    /// How far a swipe down has taken the photo.
    @State private var drop: CGFloat = 0

    init(values: IdeaPhotoViewerValues, close: @escaping @MainActor () -> Void = {}, load: @escaping @MainActor (String) async -> Void = { _ in }) {
        self.values = values
        self.close = close
        self.load = load
        _current = State(initialValue: min(max(0, values.start), max(0, values.photos.count - 1)))
    }

    private var index: Int { min(max(0, current ?? values.start), max(0, values.photos.count - 1)) }

    var body: some View {
        VStack(spacing: 0) {
            bar
                .opacity(drop > 0 ? max(0, 1 - drop / V.closeDrop) : 1)
            GeometryReader { space in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(Array(values.photos.enumerated()), id: \.element.id) { place, tile in
                                ZoomablePhoto(tile: tile, page: space.size, zoomed: $zoomed, drop: $drop, close: close)
                                    .frame(width: space.size.width, height: space.size.height)
                                    .id(place)
                                    .task(id: tile.id) { await load(tile.id) }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $current)
                    .scrollIndicators(.hidden)
                    .scrollDisabled(zoomed || values.photos.count < 2)
                    // The first value of `scrollPosition` does not move a lazy stack:
                    // the viewer opened on photo 2 said "2 of 4" over photo 1.
                    .onAppear { proxy.scrollTo(index) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.opacity(1 - min(0.8, drop / 400)).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: current) { _, _ in zoomed = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.photo")
    }

    private var bar: some View {
        ZStack {
            if let count = values.count(at: index) {
                Text(count)
                    .phoneFont(V.countSize, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(C.body)
                    .accessibilityIdentifier("photo.count")
            }
            HStack(spacing: 0) {
                Button { close() } label: { circle("xmark") }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("photo.close")
                Spacer(minLength: 0)
                if let picture = values.photos.indices.contains(index) ? values.photos[index].picture : nil {
                    ShareLink(item: SharablePhoto(picture: picture), preview: SharePreview("Photo", image: picture.swiftUI)) {
                        circle("square.and.arrow.up")
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Share the photo")
                    .accessibilityIdentifier("photo.share")
                }
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side - 4)
        .frame(height: V.barHeight)
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .phoneFont(V.icon, .semibold)
            .foregroundStyle(C.text)
            .frame(width: V.button, height: V.button)
            .background(Circle().fill(C.raised))
            .overlay(Circle().strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
            .tapTarget(width: V.button, height: V.button)
    }
}

/// One page: the photo fitted to the page, that pinches and pans, a double
/// tap that zooms in or back, and a swipe down that closes the viewer.
private struct ZoomablePhoto: View {
    var tile: IdeaPhotoTile
    var page: CGSize
    @Binding var zoomed: Bool
    @Binding var drop: CGFloat
    var close: @MainActor () -> Void

    @State private var scale: CGFloat = 1
    @State private var start: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var moved: CGSize = .zero

    var body: some View {
        photo
            .scaleEffect(scale)
            .offset(x: offset.width, y: offset.height + (scale > 1 ? 0 : drop))
            .frame(width: page.width, height: page.height)
            .contentShape(Rectangle())
            .gesture(pinch)
            .gesture(pan, including: scale > 1 ? .all : .none)
            .simultaneousGesture(swipeDown, including: scale > 1 ? .none : .all)
            .onTapGesture(count: 2) {
                withAnimation(.spring(duration: 0.3)) {
                    scale = scale > 1 ? 1 : V.doubleTapZoom
                    offset = .zero
                    moved = .zero
                }
                zoomed = scale > 1
            }
            .accessibilityElement()
            .accessibilityLabel("Photo")
            .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private var photo: some View {
        if let picture = tile.picture {
            picture.swiftUI
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else if tile.failed {
            VStack(spacing: 8) {
                Image(systemName: "photo")
                    .phoneFont(28)
                Text("This photo could not be loaded.")
                    .phoneFont(14)
            }
            .foregroundStyle(C.mute)
        } else {
            ProgressView().tint(C.soft)
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(V.maxZoom, max(0.8, start * value.magnification))
            }
            .onEnded { _ in
                withAnimation(.spring(duration: 0.3)) {
                    if scale < 1 {
                        scale = 1
                        offset = .zero
                        moved = .zero
                    }
                }
                start = scale
                zoomed = scale > 1
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(width: moved.width + value.translation.width, height: moved.height + value.translation.height)
            }
            .onEnded { _ in moved = offset }
    }

    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard value.translation.height > abs(value.translation.width) else { return }
                drop = max(0, value.translation.height)
            }
            .onEnded { value in
                if drop > V.closeDrop || value.predictedEndTranslation.height > V.closeThrow {
                    close()
                } else {
                    withAnimation(.spring(duration: 0.3)) { drop = 0 }
                }
            }
    }
}

/// A photo for the system share sheet, as a JPEG.
struct SharablePhoto: Transferable {
    var picture: PhotoPicture

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { photo in
            guard let data = photo.jpeg() else { throw IdeaPhotoError.unreadable }
            return data
        }
    }

    func jpeg() -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture.image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
