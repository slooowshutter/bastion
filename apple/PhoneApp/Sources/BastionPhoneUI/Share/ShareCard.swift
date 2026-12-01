import BastionKit
import SwiftUI

// Card A1502 (CONTRACTS-15.md 5.2). The card of the share extension, in the
// dark look of the app: Cancel, "To charlot", Save; what came (the photos, a
// link card, or the text); the title and an optional note. Save turns into
// "Saving to charlot…", then "Saved to charlot"; with no answer in time the
// card says the idea waits on this iPhone, and offers Done.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Share
private typealias W = PhoneTheme.Workspaces

extension PhoneTheme {
    /// The card of the share extension.
    enum Share {
        static let headTop: CGFloat = 6
        static let headHeight: CGFloat = 56
        static let cancelSize: CGFloat = 16
        static let toSize: CGFloat = 13.5
        static let saveSize: CGFloat = 15
        static let saveHeight: CGFloat = 34
        static let saveSide: CGFloat = 16
        /// Each side of the head, so that its middle stays in the middle.
        static let sideWidth: CGFloat = 76
        static let statusHeight: CGFloat = 38
        static let statusSide: CGFloat = 16
        static let statusVertical: CGFloat = 6
        static let statusLines = 2
        static let statusIcon: CGFloat = 15
        /// The status grows in from this size when Save turns into it.
        static let statusGrow: CGFloat = 0.92
        static let spinner: CGFloat = 14
        static let spinnerLine: CGFloat = 2
        /// The part of the circle that the spinner draws, and one turn.
        static let spinnerArc: CGFloat = 0.72
        static let spinnerTurn: Double = 0.9
        static let gap: CGFloat = 8
        static let contentTop: CGFloat = 6
        static let sectionGap: CGFloat = 14
        static let bottom: CGFloat = 32
        static let radius: CGFloat = 14
        static let inside: CGFloat = 14
        // The photos.
        static let photoHeight: CGFloat = 148
        /// The narrowest and the widest shape of a photo, width over height:
        /// a screenshot stays tall, a panorama does not take the row.
        static let photoNarrowest: CGFloat = 0.5
        static let photoWidest: CGFloat = 1.5
        static let photoRadius: CGFloat = 12
        static let photoGap: CGFloat = 8
        // The link.
        static let linkIcon: CGFloat = 40
        static let linkIconRadius: CGFloat = 10
        static let linkSymbol: CGFloat = 16
        static let linkGap: CGFloat = 12
        static let linkTitleSize: CGFloat = 15.5
        static let linkTitleLine: CGFloat = 21
        static let linkTitleLines = 3
        static let siteSize: CGFloat = 13
        static let siteGap: CGFloat = 3
        static let urlSize: CGFloat = 12.5
        static let urlTop: CGFloat = 12
        // The text.
        static let quoteBar: CGFloat = 3
        static let quoteGap: CGFloat = 12
        static let quoteSize: CGFloat = 15
        static let quoteLine: CGFloat = 22
        static let quoteLines = 6
        // The fields.
        static let titleSize: CGFloat = 20
        static let titleLine: CGFloat = 26
        static let titleLines = 4
        static let noteSize: CGFloat = 16
        static let noteLine: CGFloat = 23
        static let noteLines = 12
        /// The note is at least this many lines high, so it reads as a place to write.
        static let noteMinLines: CGFloat = 4
        static let fieldVertical: CGFloat = 14
        static let lineSize: CGFloat = 13
        static let lineHeight: CGFloat = 19
        // The notice of an idea kept on the phone.
        static let noticeIcon: CGFloat = 36
        static let noticeIconRadius: CGFloat = 10
        static let noticeSymbol: CGFloat = 16
        static let noticeSize: CGFloat = 14.5
        static let noticeLine: CGFloat = 20
        /// What is saved shows behind the status at this strength.
        static let dimmed: Double = 0.45
        /// The card closes this long after "Saved to charlot" (5.2).
        static let savedShown: Double = 0.6
        // The picture of the card on its sheet, for `PhoneShots`.
        static let sheetTop: CGFloat = 10
        static let sheetRadius: CGFloat = 20
        static let behindInset: CGFloat = 18
        static let behindTop: CGFloat = 2
        static let behindDim: Double = 0.55
    }
}

// MARK: The values

/// The link of a share as the card shows it.
struct ShareLinkValues: Equatable, Sendable {
    /// The title of the page, once known.
    var pageTitle: String?
    /// "github.com".
    var site: String
    /// The clean link, whole.
    var url: String
}

/// Where the card stands (5.2).
enum ShareCardPhase: Equatable, Sendable {
    case editing
    /// In the inbox, on its way to the host.
    case saving
    /// The host answered: the card closes `savedShown` later.
    case saved
    /// In the inbox, not sent in time: the app sends it when it opens.
    case keptForLater
    /// In the inbox, and the phone has no host record.
    case keptNoHost
}

/// What the card shows.
struct ShareCardValues: Equatable, Sendable {
    /// The name of the first host record; empty with none.
    var host: String
    /// Its color, "#rrggbb"; empty with none.
    var hostColor: String
    var photos: [ShareThumb] = []
    /// Images still being read: a tile waits for each.
    var photosComing = 0
    /// What came is still being read (a link or a text after the last
    /// photo): Save waits for it, so the idea holds all of it.
    var reading = false
    var link: ShareLinkValues? = nil
    var text: String? = nil
    /// The title before the owner touches it.
    var title: String
    var phase = ShareCardPhase.editing
    /// "This photo could not be added." when one could not.
    var photoProblem: String? = nil
    /// Why Save could not keep the idea on the phone.
    var failure: String? = nil

    /// The host in a sentence: "charlot", else "your Mac".
    var hostName: String { host.isEmpty ? "your Mac" : host }
    /// The middle of the head.
    var destination: String { "To \(hostName)" }
    var savingText: String { "Saving to \(hostName)…" }
    var savedText: String { "Saved to \(hostName)" }

    /// The line of an idea that waits on the phone; nil in the other phases.
    var keptText: String? {
        switch phase {
        case .keptForLater: "Saved on this iPhone. It goes to \(hostName) when Bastion opens."
        case .keptNoHost: "Saved on this iPhone. Pair Bastion with your Mac to send it."
        case .editing, .saving, .saved: nil
        }
    }

    /// Save waits for every photo, and for the rest of what came.
    var ready: Bool { photosComing == 0 && !reading }
    var kept: Bool { phase == .keptForLater || phase == .keptNoHost }
}

/// What the card does.
struct ShareCardActions: Sendable {
    var cancel: @MainActor @Sendable () -> Void
    /// Save, with the title and the note as the owner left them.
    var save: @MainActor @Sendable (_ title: String, _ note: String) -> Void
    /// Done, after "Saved on this iPhone…".
    var done: @MainActor @Sendable () -> Void

    static let none = ShareCardActions(cancel: {}, save: { _, _ in }, done: {})
}

// MARK: The card

struct ShareCard: View {
    var values: ShareCardValues
    var actions: ShareCardActions = .none

    @State private var title: String
    @State private var note: String
    /// The owner changed the title: a page title that comes later leaves it.
    @State private var titleTouched = false
    @FocusState private var focus: Field?

    private enum Field { case title, note }

    /// `note`: what the note holds at first (the pictures).
    init(values: ShareCardValues, actions: ShareCardActions = .none, note: String = "") {
        self.values = values
        self.actions = actions
        _title = State(initialValue: values.title)
        _note = State(initialValue: note)
    }

    private var canSave: Bool {
        values.ready && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ShareHead(values: values, canSave: canSave, cancel: actions.cancel, save: save, done: actions.done)
            ScrollView {
                VStack(alignment: .leading, spacing: S.sectionGap) {
                    if let kept = values.keptText {
                        ShareKeptNotice(text: kept, paired: values.phase == .keptForLater)
                    }
                    Group {
                        came
                        fields
                    }
                    .opacity(values.phase == .editing ? 1 : S.dimmed)
                    .disabled(values.phase != .editing)
                    if let failure = values.failure {
                        Text(verbatim: failure)
                            .phoneFont(S.lineSize, lineHeight: S.lineHeight)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("share.failure")
                    }
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, S.contentTop)
                .padding(.bottom, S.bottom)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.snappy(duration: 0.28), value: values.phase)
        .onChange(of: values.title) { _, suggested in
            if !titleTouched { title = suggested }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("share.card")
    }

    private func save() {
        guard canSave else { return }
        focus = nil
        actions.save(title, note)
    }

    // MARK: What came

    @ViewBuilder private var came: some View {
        if !values.photos.isEmpty || values.photosComing > 0 {
            SharePhotoRow(photos: values.photos, coming: values.photosComing)
        }
        if let problem = values.photoProblem {
            Text(verbatim: problem)
                .phoneFont(S.lineSize)
                .foregroundStyle(C.amber)
                .accessibilityIdentifier("share.photoProblem")
        }
        if let link = values.link {
            ShareLinkCard(link: link)
        }
        if let text = values.text {
            ShareQuote(text: text)
        }
    }

    // MARK: Title and note

    private var fields: some View {
        VStack(spacing: 0) {
            field(
                $title, placeholder: "Title", size: S.titleSize, weight: .semibold, line: S.titleLine, color: C.text, lines: 1...S.titleLines,
                id: "share.title"
            )
            .focused($focus, equals: .title)
            .submitLabel(.next)
            .onSubmit { focus = .note }
            .onChange(of: title) { _, typed in
                // One line, and no more than a host takes (CONTRACTS-10.md 1).
                // Return moves to the note, as in the editor of the app (4.1).
                let line = typed.contains(where: \.isNewline) ? typed.split(whereSeparator: \.isNewline).joined(separator: " ") : typed
                let cut = PhoneIdea.start(of: line, maxBytes: Limits.ideaTitleMaxBytes)
                if cut != typed { title = cut }
                if typed.last?.isNewline == true { focus = .note }
            }
            PhoneHairline()
                .padding(.leading, S.inside)
            field(
                $note, placeholder: "Add a note", size: S.noteSize, weight: .regular, line: S.noteLine, color: C.body, lines: 1...S.noteLines,
                id: "share.note"
            )
            .focused($focus, equals: .note)
            .frame(minHeight: S.noteLine * S.noteMinLines + S.fieldVertical * 2, alignment: .top)
            // The empty part under the note is the note too.
            .contentShape(Rectangle())
            .onTapGesture { focus = .note }
        }
        .background(RoundedRectangle(cornerRadius: S.radius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
    }

    private func field(
        _ text: Binding<String>, placeholder: String, size: CGFloat, weight: Font.Weight, line: CGFloat, color: Color,
        lines: ClosedRange<Int>, id: String
    ) -> some View {
        let touched = Binding(
            get: { text.wrappedValue },
            set: { new in
                if id == "share.title", new != text.wrappedValue { titleTouched = true }
                text.wrappedValue = new
            })
        return ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .phoneFont(size, weight, lineHeight: line)
                    .foregroundStyle(C.placeholder)
                    .accessibilityHidden(true)
            }
            TextField("", text: touched, axis: .vertical)
                .textFieldStyle(.plain)
                .phoneFont(size, weight, lineHeight: line)
                .foregroundStyle(color)
                .tint(C.text)
                .lineLimit(lines)
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, S.inside)
        .padding(.vertical, S.fieldVertical)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The head

private struct ShareHead: View {
    var values: ShareCardValues
    var canSave: Bool
    var cancel: @MainActor @Sendable () -> Void
    var save: @MainActor () -> Void
    var done: @MainActor @Sendable () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        Group {
            switch values.phase {
            case .editing:
                sides(left: cancelButton, right: pill("Save", id: "share.save", enabled: canSave, action: save))
            case .saving, .saved:
                ShareStatus(saved: values.phase == .saved, text: values.phase == .saved ? values.savedText : values.savingText)
                    .frame(maxWidth: .infinity)
                    .transition(.scale(scale: S.statusGrow).combined(with: .opacity))
            case .keptForLater, .keptNoHost:
                // An empty side that still takes its width, so the host stays in the middle.
                sides(left: Color.clear.frame(width: 0, height: 0), right: pill("Done", id: "share.done", enabled: true, action: done))
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, S.headTop)
        .frame(minHeight: S.headHeight)
    }

    /// The buttons at the sides and the host in the middle, on one row when
    /// the whole name fits; else the host goes under the buttons (large text,
    /// a long name).
    private func sides(left: some View, right: some View) -> some View {
        // The two sides are as wide as each other, so the middle stays in the middle.
        let side = S.sideWidth * PhoneTheme.factor(setting)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                left.frame(minWidth: side, alignment: .leading)
                destination(cut: false)
                    .padding(.horizontal, S.gap)
                    .frame(maxWidth: .infinity)
                right.frame(minWidth: side, alignment: .trailing)
            }
            VStack(spacing: S.gap) {
                HStack(spacing: 0) {
                    left
                    Spacer(minLength: S.gap)
                    right
                }
                destination(cut: true)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var cancelButton: some View {
        Button { cancel() } label: {
            Text("Cancel")
                .phoneFont(S.cancelSize)
                .foregroundStyle(C.soft)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityIdentifier("share.cancel")
    }

    /// "To" and the pill of the host, as the Ideas tab shows its host. `cut`:
    /// a name too long for the row ends in "…".
    private func destination(cut: Bool) -> some View {
        HStack(spacing: S.gap) {
            Text("To")
                .phoneFont(S.toSize, .medium)
                .foregroundStyle(C.mute)
                .fixedSize()
            HStack(spacing: W.pillGap) {
                PhoneDot(color: values.host.isEmpty ? C.mute : PhoneTheme.color(hex: values.hostColor), size: PhoneTheme.Metric.hostDot)
                Text(verbatim: values.hostName)
                    .phoneFont(W.pillSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: !cut, vertical: false)
            }
            .padding(.horizontal, W.pillSide)
            .phoneMinHeight(W.pillHeight, text: W.pillSize)
            .background(Capsule().fill(C.raised))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(values.destination)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("share.destination")
    }

    /// The white pill of the one action, as the Talk button of the app.
    private func pill(_ title: String, id: String, enabled: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: {
            Text(title)
                .phoneFont(S.saveSize, .semibold)
                .foregroundStyle(C.bg)
                .padding(.horizontal, S.saveSide)
                .phoneMinHeight(S.saveHeight, text: S.saveSize)
                .background(Capsule().fill(C.text))
                .fixedSize()
                .tapTarget(height: S.saveHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : PhoneTheme.Talks.dimmed)
        .accessibilityIdentifier(id)
    }
}

/// "Saving to charlot…" with a spinner, then "Saved to charlot" with a check.
private struct ShareStatus: View {
    var saved: Bool
    var text: String

    /// A capsule on one line, with the same round ends on two.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: S.statusHeight / 2, style: .continuous)
    }

    var body: some View {
        HStack(spacing: S.gap) {
            if saved {
                Image(systemName: "checkmark.circle.fill")
                    .phoneFont(S.statusIcon, .semibold)
                    .foregroundStyle(C.add)
                    .transition(.scale.combined(with: .opacity))
            } else {
                ShareSpinner()
            }
            // A long name at a large text size takes a second line, never a cut in the middle.
            Text(verbatim: text)
                .phoneFont(S.saveSize, .semibold)
                .foregroundStyle(C.text)
                .lineLimit(S.statusLines)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, S.statusSide)
        .padding(.vertical, S.statusVertical)
        .phoneMinHeight(S.statusHeight, text: S.saveSize)
        .background {
            shape.fill(C.raised)
            shape.strokeBorder(saved ? C.add.opacity(0.35) : C.lineStrong, lineWidth: PhoneTheme.Metric.hairline)
        }
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.status")
    }
}

/// An arc that turns, in the colors of the theme: the same on the phone and in the pictures.
private struct ShareSpinner: View {
    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false

    var body: some View {
        Circle()
            .trim(from: 0, to: S.spinnerArc)
            .stroke(C.soft, style: StrokeStyle(lineWidth: S.spinnerLine, lineCap: .round))
            .frame(width: S.spinner, height: S.spinner)
            .rotationEffect(.degrees(turned ? 360 : 0))
            .animation(still || reduceMotion ? nil : .linear(duration: S.spinnerTurn).repeatForever(autoreverses: false), value: turned)
            .onAppear { turned = !still && !reduceMotion }
            .accessibilityHidden(true)
    }
}

/// The idea waits on this iPhone: why, and what happens next.
private struct ShareKeptNotice: View {
    var text: String
    /// A host record exists: the app sends it. Else the phone must pair first.
    var paired: Bool

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let box = S.noticeIcon * PhoneTheme.factor(setting)
        HStack(alignment: .center, spacing: S.linkGap) {
            Image(systemName: paired ? "iphone" : "macbook.and.iphone")
                .phoneFont(S.noticeSymbol, .medium)
                .foregroundStyle(paired ? C.amber : C.soft)
                .frame(width: box, height: box)
                .background(RoundedRectangle(cornerRadius: S.noticeIconRadius, style: .continuous).fill(C.hover))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .phoneFont(S.noticeSize, lineHeight: S.noticeLine)
                .foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(S.inside)
        .background(RoundedRectangle(cornerRadius: S.radius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.kept")
    }
}

// MARK: What came

/// The photos in a row, each in its own shape; a tile for each one still read.
private struct SharePhotoRow: View {
    var photos: [ShareThumb]
    var coming: Int

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: S.photoGap) {
                ForEach(photos) { photo in
                    Image(decorative: photo.image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width(of: photo), height: S.photoHeight)
                        .clipShape(RoundedRectangle(cornerRadius: S.photoRadius, style: .continuous))
                        // A dark screenshot keeps its edge on the dark card.
                        .overlay(
                            RoundedRectangle(cornerRadius: S.photoRadius, style: .continuous)
                                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
                }
                ForEach(0..<coming, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: S.photoRadius, style: .continuous)
                        .fill(C.raised)
                        .frame(width: S.photoHeight * 0.75, height: S.photoHeight)
                        .overlay { ShareSpinner() }
                }
            }
        }
        .scrollClipDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photos.count == 1 ? "1 photo" : "\(photos.count) photos")
        .accessibilityIdentifier("share.photos")
    }

    private func width(of photo: ShareThumb) -> CGFloat {
        let shape = photo.height > 0 ? CGFloat(photo.width) / CGFloat(photo.height) : 1
        return S.photoHeight * min(S.photoWidest, max(S.photoNarrowest, shape))
    }
}

/// The page of a link: its title and its site, then the clean link in grey.
private struct ShareLinkCard: View {
    var link: ShareLinkValues

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let box = S.linkIcon * PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: S.linkGap) {
                Image(systemName: "safari")
                    .phoneFont(S.linkSymbol, .medium)
                    .foregroundStyle(C.soft)
                    .frame(width: box, height: box)
                    .background(RoundedRectangle(cornerRadius: S.linkIconRadius, style: .continuous).fill(C.hover))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: S.siteGap) {
                    // A page title is text of the page: shown as it is, never read as Markdown.
                    Text(verbatim: link.pageTitle ?? link.site)
                        .phoneFont(S.linkTitleSize, .semibold, lineHeight: S.linkTitleLine)
                        .foregroundStyle(C.text)
                        .lineLimit(S.linkTitleLines)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: link.site)
                        .phoneFont(S.siteSize)
                        .foregroundStyle(C.soft)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(verbatim: link.url)
                .phoneFont(S.urlSize)
                .foregroundStyle(C.mute)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, S.urlTop)
                .accessibilityIdentifier("share.url")
        }
        .padding(S.inside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: S.radius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.link")
    }
}

/// A shared text: its first lines, as a quote.
private struct ShareQuote: View {
    var text: String

    var body: some View {
        HStack(alignment: .top, spacing: S.quoteGap) {
            Capsule()
                .fill(C.faint)
                .frame(width: S.quoteBar)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .phoneFont(S.quoteSize, lineHeight: S.quoteLine)
                .foregroundStyle(C.body)
                .lineLimit(S.quoteLines)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(S.inside)
        .background(RoundedRectangle(cornerRadius: S.radius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: S.radius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.text")
    }
}

// MARK: The picture on its sheet

/// The card as iOS shows it: a sheet over the app that shares, pushed back
/// and dimmed behind it.
struct ShareCardPicture: View {
    var values: ShareCardValues
    var note = ""

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            UnevenRoundedRectangle(topLeadingRadius: S.sheetRadius, topTrailingRadius: S.sheetRadius, style: .continuous)
                .fill(C.hover)
                .opacity(1 - S.behindDim)
                .padding(.horizontal, S.behindInset)
                .padding(.top, S.behindTop)
                .ignoresSafeArea(edges: .bottom)
            ShareCard(values: values, note: note)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: S.sheetRadius, topTrailingRadius: S.sheetRadius, style: .continuous))
                .padding(.top, S.sheetTop)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
