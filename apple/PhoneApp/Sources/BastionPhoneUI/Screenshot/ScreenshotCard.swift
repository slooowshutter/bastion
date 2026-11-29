import SwiftUI

// Card A1501 (CONTRACTS-15.md 4.6). The card of a screenshot, from the
// bottom, above the tab bar, in the raised surface of the theme: the
// screenshot small on the left, "Screenshot" and "Keep it with an idea", a
// cross, and three buttons: New idea, Add to an idea, Share.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Screenshot

extension PhoneTheme {
    /// Card A1501: the screenshot card and the Add to an idea sheet.
    enum Screenshot {
        static let side: CGFloat = 12
        static let bottom: CGFloat = 10
        static let radius: CGFloat = 20
        static let inside: CGFloat = 14
        static let thumbHeight: CGFloat = 64
        static let thumbRadius: CGFloat = 7
        static let thumbGap: CGFloat = 12
        static let titleSize: CGFloat = 16
        static let lineSize: CGFloat = 13.5
        static let lineGap: CGFloat = 2
        static let buttonsTop: CGFloat = 14
        static let buttonHeight: CGFloat = 40
        static let buttonRadius: CGFloat = 12
        static let buttonGap: CGFloat = 8
        static let buttonSize: CGFloat = 14
        static let buttonIcon: CGFloat = 12.5
        static let buttonInside: CGFloat = 11
        static let close: CGFloat = 13
        static let shadow: CGFloat = 24
        // The Add to an idea sheet.
        static let searchHeight: CGFloat = 40
        static let searchRadius: CGFloat = 12
        static let searchIcon: CGFloat = 14
        static let searchSize: CGFloat = 16
        static let fullSize: CGFloat = 11.5
        static let fullSide: CGFloat = 8
        static let fullHeight: CGFloat = 20
        static let dimmed: Double = 0.45
    }
}

/// What the card does.
struct ScreenshotCardActions: Sendable {
    /// The editor of a new idea, the screenshot as its first photo.
    var newIdea: @MainActor @Sendable () -> Void = {}
    /// The sheet of the ideas, to add the screenshot to one.
    var addToIdea: @MainActor @Sendable () -> Void = {}
    /// The owner touched the card: it stays.
    var touch: @MainActor @Sendable () -> Void = {}
    var close: @MainActor @Sendable () -> Void = {}
}

struct ScreenshotCard: View {
    var shot: Screenshot
    var actions = ScreenshotCardActions()

    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: S.thumbGap) {
                thumb
                VStack(alignment: .leading, spacing: S.lineGap) {
                    Text("Screenshot")
                        .phoneFont(S.titleSize, .semibold)
                        .foregroundStyle(C.text)
                    Text("Keep it with an idea")
                        .phoneFont(S.lineSize)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button { actions.close() } label: {
                    Image(systemName: "xmark")
                        .phoneFont(S.close, .bold)
                        .foregroundStyle(C.soft)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(C.hover))
                        .tapTarget(width: 28, height: 28)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("screenshot.close")
            }
            // At the large text sizes the three go one under the other, each as wide as the card.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: S.buttonGap) { buttons(stacked: false) }
                VStack(spacing: S.buttonGap) { buttons(stacked: true) }
            }
            .padding(.top, S.buttonsTop)
        }
        .padding(S.inside)
        // The shadow is the card's alone: its buttons cast none on it.
        .background(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .fill(C.raised)
                .shadow(color: .black.opacity(0.6), radius: S.shadow, y: 8))
        .overlay(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .offset(y: max(0, drag))
        .contentShape(RoundedRectangle(cornerRadius: S.radius, style: .continuous))
        .onTapGesture { actions.touch() }
        // A swipe down puts it away, as the system's own.
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    actions.touch()
                    drag = value.translation.height
                }
                .onEnded { value in
                    if value.translation.height > 40 || value.predictedEndTranslation.height > 120 {
                        actions.close()
                    } else {
                        withAnimation(.spring(duration: 0.25)) { drag = 0 }
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screenshot.card")
    }

    private var thumb: some View {
        let height = S.thumbHeight
        let width = (height * CGFloat(shot.picture.width) / CGFloat(max(1, shot.picture.height))).rounded()
        return shot.picture.swiftUI
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: S.thumbRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: S.thumbRadius, style: .continuous)
                    .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
            .accessibilityHidden(true)
    }

    @ViewBuilder private func buttons(stacked: Bool) -> some View {
        button("New idea", symbol: "square.and.pencil", primary: true, wide: true, id: "screenshot.newIdea") { actions.newIdea() }
        button("Add to an idea", symbol: "plus.rectangle.on.rectangle", primary: false, wide: stacked, id: "screenshot.addToIdea") {
            actions.addToIdea()
        }
        ShareLink(item: SharablePhoto(picture: shot.picture), preview: SharePreview("Screenshot", image: shot.picture.swiftUI)) {
            label("Share", symbol: "square.and.arrow.up", primary: false, wide: stacked)
        }
        .buttonStyle(PhonePlainStyle())
        .simultaneousGesture(TapGesture().onEnded { actions.touch() })
        .accessibilityIdentifier("screenshot.share")
    }

    private func button(
        _ title: String, symbol: String, primary: Bool, wide: Bool, id: String, tap: @escaping @MainActor () -> Void
    ) -> some View {
        Button { tap() } label: { label(title, symbol: symbol, primary: primary, wide: wide) }
            .buttonStyle(PhonePlainStyle())
            .accessibilityIdentifier(id)
    }

    /// `wide`: as wide as the room. New idea always is: it is the one to tap.
    private func label(_ title: String, symbol: String, primary: Bool, wide: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .phoneFont(S.buttonIcon, .semibold)
                .accessibilityHidden(true)
            Text(title)
                .phoneFont(S.buttonSize, .semibold)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(primary ? C.bg : C.text)
        .padding(.horizontal, S.buttonInside)
        .frame(maxWidth: wide ? .infinity : nil)
        .phoneMinHeight(S.buttonHeight, text: S.buttonSize)
        .background {
            RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous).fill(primary ? C.text : C.hover)
            if !primary {
                RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous)
                    .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous))
    }
}
