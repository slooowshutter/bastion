import BastionKit
import SwiftUI

#if os(iOS)
// AVFoundation is not marked for Swift 6: its session is handed to a
// queue of its own for `startRunning`, as Apple says.
@preconcurrency import AVFoundation
import Combine
import UIKit
import os
#endif

// Card A709. The pairing screens of the phone (CONTRACTS-7.md 5.2, 5.3), in
// the look of the three screens of card A701 (`PhoneTheme`): the first
// screen, the typed fields, the link screen, the scanner, "Connecting to
// <name>…", "Click Allow on your Mac.", "Pair again", and the rows 1 to 14
// and 16 to 18. Every text comes from `PairingTexts`.

/// The pairing screens, drawn from `flow`. `PhoneRoot` (card A708) shows it
/// when there is no host record, for a link that opens the app, and for
/// "Pair again". Each button calls the function of `PairingFlow` that holds
/// its rule; the view holds no rule of its own. Simulator tests of card
/// A718: `a718_simAsksWithLink`, `a718_simTypesCode`, `a718_simWaitsForAllow`,
/// `a718_simPairingCancelGoesBack`.
struct PairingScreen: View {
    let flow: PairingFlow

    @FocusState private var focus: PairingField?

    var body: some View {
        Group {
            if showsFields {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        PairingHead(flow: flow, anchored: true)
                        fieldsStage
                            .padding(.horizontal, M.side)
                            .padding(.top, W.groupTopFirst)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentMargins(.bottom, W.listBottom, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
            } else {
                PairingMessageLayout(flow: flow, buttons: messageButtons) {
                    PairingMessageView(flow: flow, focus: $focus)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .onChange(of: flow.stage) { old, new in
            // "Type the code" of rows 16 to 18 puts the cursor in the
            // address field (5.3).
            if case .row(let number) = old, number >= 16, new == .fields { focus = .address }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.pairing")
    }

    /// The first screen with its fields (and the rows of the camera and the
    /// link over them) and the scanner. Every other stage is a message.
    private var showsFields: Bool {
        switch flow.stage {
        case .fields, .row, .scanning: return true
        default: return false
        }
    }

    @ViewBuilder private var fieldsStage: some View {
        if flow.stage == .scanning {
            PairingScanView(flow: flow)
        } else {
            PairingFieldsView(flow: flow, focus: $focus)
        }
    }

    /// The buttons of a message screen, at the bottom, the way on first.
    private var messageButtons: [PairingChoice] {
        let cancel = PairingChoice(title: PairingTexts.cancel) { flow.cancelTapped() }
        switch flow.stage {
        case .confirmLink:
            return [
                PairingChoice(title: PairingTexts.pair, filled: flow.pairEnabled, enabled: flow.pairEnabled) {
                    focus = nil
                    Task { await flow.pairTapped() }
                },
                cancel,
            ]
        case .unresolved:
            // "Try again" resolves again: it shows that it works, and takes
            // no second tap meanwhile.
            return [
                PairingChoice(title: PairingTexts.tryAgain, filled: true, enabled: !flow.isResolving, working: flow.isResolving) {
                    Task { await flow.rowButtonAction() }
                },
                cancel,
            ]
        case .pairFailed:
            return PairingChoice.row(PairingTexts.buttons(.secureStorage), flow: flow)
        case .session(.dialing), .session(.waiting), .session(.redialing), .session(.finishing):
            return [cancel]
        case .session(.otherHost):
            return [
                PairingChoice(title: PairingTexts.pair, filled: true) { flow.answerOtherHost(true) },
                PairingChoice(title: PairingTexts.cancel) { flow.answerOtherHost(false) },
            ]
        case .session(.row(let row)):
            return PairingChoice.row(PairingTexts.buttons(row), flow: flow)
        default:
            // `canceling` ends by itself; the ends leave at once.
            return []
        }
    }
}

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias A = PhoneTheme.Approval
private typealias M = PhoneTheme.Metric
private typealias T = PhoneTheme.Chat

/// The fields of the first screen that take the keyboard.
private enum PairingField: Hashable {
    case name, address, code
}

/// A screen that holds a message: the head and the message in the upper
/// part, scrolling at a large text size, and the buttons at the bottom,
/// above the safe area, where a thumb reaches them.
private struct PairingMessageLayout<Message: View>: View {
    let flow: PairingFlow
    var buttons: [PairingChoice]
    @ViewBuilder var message: Message

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PairingHead(flow: flow, anchored: false)
                    message
                        .padding(.horizontal, M.side)
                        .padding(.top, W.groupTop)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentMargins(.bottom, W.groupTop, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            if !buttons.isEmpty {
                PairingButtonStack(buttons: buttons)
                    .padding(.horizontal, M.side)
                    .padding(.top, A.buttonsTop)
                    .padding(.bottom, A.buttonGap)
                    .background(C.bg)
            }
        }
    }
}

// MARK: Head

/// The head of every pairing screen: the title of the flow ("Add this phone
/// to your Mac" or "Pair again with <record name>"), and "Cancel" on the
/// first screen when there is a record to go back to. On the screens with
/// fields the mark of the app stands before the title; on a message the
/// sign of the message is the one anchor, and the title stands alone.
private struct PairingHead: View {
    let flow: PairingFlow
    var anchored: Bool

    @Environment(\.dynamicTypeSize) private var setting

    private var showsCancel: Bool {
        switch flow.stage {
        case .fields, .row: return flow.fieldsHaveCancel
        default: return false
        }
    }

    var body: some View {
        // The square grows with the text, as the one of the workspaces.
        let factor = PhoneTheme.factor(setting)
        HStack(alignment: .center, spacing: W.orgGap) {
            if anchored {
                RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                    .fill(C.text)
                    .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                    .overlay {
                        Image(systemName: "iphone")
                            .phoneFont(W.orgLetterSize, .semibold)
                            .foregroundStyle(C.bg)
                    }
                    .accessibilityHidden(true)
            }
            Text(flow.title)
                .phoneFont(W.orgNameSize, .semibold)
                .foregroundStyle(anchored ? C.text : C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("pairing.title")
            if showsCancel {
                Button { flow.cancelTapped() } label: {
                    Text(PairingTexts.cancel)
                        .phoneFont(W.pillSize, .medium)
                        .foregroundStyle(C.text)
                        .padding(.horizontal, W.pillSide)
                        .phoneMinHeight(W.pillHeight, text: W.pillSize)
                        .background(Capsule().fill(C.raised))
                        .fixedSize()
                        .tapTarget(height: W.pillHeight)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(PairingTexts.cancel)
                .accessibilityIdentifier("pairing.close")
            }
        }
        .padding(.horizontal, M.side)
        // At a large text size the title takes two lines: room above and
        // under it, as a row of the workspaces has.
        .padding(.vertical, W.rowVertical)
        .frame(minHeight: W.headHeight)
    }
}

// MARK: The first screen (5.2 steps 1 to 3)

/// The name, the scanner, and the typed fields. Rows 14, 16, 17 and 18 show
/// in place of the scan button: each says to type what the Mac shows below.
private struct PairingFieldsView: View {
    let flow: PairingFlow
    var focus: FocusState<PairingField?>.Binding

    var body: some View {
        @Bindable var flow = flow
        VStack(alignment: .leading, spacing: 0) {
            if !flow.hasRecords {
                Text(PairingTexts.connectionHelp)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, W.groupTopFirst)
            }
            PairingTextField(
                label: PairingTexts.nameField, placeholder: "", text: $flow.phoneName, field: .name, focus: focus,
                hint: flow.nameHint, id: "pairing.name"
            ) { focus.wrappedValue = nil }
            Group {
                if case .row(let number) = flow.stage, let row = PairingTexts.rows[number] {
                    PairingNotice(number: number, row: row) { flow.rowButtonTapped() }
                } else {
                    // Off while a typed name resolves: one way at a time.
                    PairingButton(
                        title: PairingTexts.scan, symbol: "qrcode.viewfinder", filled: !flow.isResolving,
                        enabled: !flow.isResolving, id: "pairing.scan"
                    ) { flow.scanTapped() }
                }
            }
            .padding(.top, W.groupTop)
            PairingSectionHead(title: PairingTexts.typeHeading)
                .padding(.top, W.groupTop)
            PairingTextField(
                label: PairingTexts.addressField, placeholder: PairingTexts.addressPlaceholder, text: $flow.address,
                field: .address, focus: focus, hint: flow.addressHint, id: "pairing.address"
            ) { focus.wrappedValue = .code }
            .padding(.top, W.groupBottom * 2)
            PairingTextField(
                label: PairingTexts.codeField, placeholder: PairingTexts.codePlaceholder, text: $flow.code, field: .code,
                focus: focus, hint: flow.codeHint, mono: true, id: "pairing.code"
            ) { pair() }
            .padding(.top, A.buttonsTop)
            PairingButton(
                title: PairingTexts.pair, filled: flow.pairEnabled, enabled: flow.pairEnabled, working: flow.isResolving,
                id: "pairing.pair"
            ) { pair() }
            .padding(.top, W.groupTop)
        }
    }

    private func pair() {
        guard flow.pairEnabled else { return }
        focus.wrappedValue = nil
        Task { await flow.pairTapped() }
    }
}

/// A row of 5.3 about the camera or a link, on the first screen: its text
/// and its one button, on a card. The button has a line, so that it stands
/// out from the card.
private struct PairingNotice: View {
    var number: Int
    var row: PairingTexts.Row
    var action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: A.buttonsTop) {
            HStack(alignment: .firstTextBaseline, spacing: A.titleGap) {
                Image(systemName: PairingMark.row(number).symbol)
                    .phoneFont(A.titleSize, .semibold)
                    .foregroundStyle(PairingMark.row(number).color)
                    .accessibilityHidden(true)
                Text(row.text)
                    .phoneFont(A.titleSize)
                    .foregroundStyle(C.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("pairing.row.\(number)")
            }
            ForEach(row.buttons, id: \.self) { title in
                PairingButton(title: title, filled: false, outlined: true, id: PairingButton.identifier(title), action: action)
            }
        }
        .padding(A.inside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: A.radius, style: .continuous).fill(C.surface))
        .overlay(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: M.hairline)
        )
        .accessibilityElement(children: .contain)
    }
}

/// "Or type what your Mac shows": the head of a group, as on the workspaces,
/// with a line that runs to the edge.
private struct PairingSectionHead: View {
    var title: String

    var body: some View {
        HStack(spacing: A.buttonGap) {
            Text(title)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            PhoneHairline()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Parts

/// A field with its label over it and its hint under it, in the look of the
/// composer: `surface`, a strong line, the text of the composer.
private struct PairingTextField: View {
    var label: String
    var placeholder: String
    @Binding var text: String
    var field: PairingField
    var focus: FocusState<PairingField?>.Binding
    var hint: String?
    var mono = false
    var id: String
    var submit: () -> Void

    private typealias Z = PhoneTheme.Composer

    var body: some View {
        VStack(alignment: .leading, spacing: A.titleGap) {
            Text(label)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .phoneFont(Z.textSize, mono: mono)
                        .foregroundStyle(C.placeholder)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .phoneFont(Z.textSize, mono: mono)
                    .foregroundStyle(C.text)
                    .tint(C.text)
                    .focused(focus, equals: field)
                    .pairingKeyboard(field)
                    .onSubmit(submit)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(id)
            }
            .padding(.horizontal, Z.textSide)
            .phoneMinHeight(A.buttonHeight, text: Z.textSize, mono: mono)
            .background(RoundedRectangle(cornerRadius: W.washRadius, style: .continuous).fill(C.surface))
            .overlay(
                RoundedRectangle(cornerRadius: W.washRadius, style: .continuous)
                    .strokeBorder(focus.wrappedValue == field ? C.mute : C.lineStrong, lineWidth: M.hairline)
            )
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = field }
            if let hint {
                Text(hint)
                    .phoneFont(A.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(id).hint")
            }
        }
    }
}

extension View {
    /// The keyboard of each field (5.2): the code in upper case with no
    /// autocorrection, the address as typed.
    @ViewBuilder fileprivate func pairingKeyboard(_ field: PairingField) -> some View {
        #if os(iOS)
        switch field {
        case .name:
            self.textInputAutocapitalization(.words).submitLabel(.done)
        case .address:
            self.autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL).submitLabel(.next)
        case .code:
            self.autocorrectionDisabled().textInputAutocapitalization(.characters).keyboardType(.asciiCapable)
                .submitLabel(.go)
        }
        #else
        if field == .name { self } else { self.autocorrectionDisabled() }
        #endif
    }
}

/// One choice of a screen: its title, and what it does.
private struct PairingChoice: Identifiable {
    var title: String
    var filled = false
    var enabled = true
    var working = false
    var action: () -> Void
    var id: String { PairingButton.identifier(title) }

    /// The buttons of a row by their titles (`PairingTexts.buttons`): the
    /// first is the row's own (`rowButtonTapped`), "Cancel" cancels.
    @MainActor static func row(_ titles: [String], flow: PairingFlow) -> [PairingChoice] {
        titles.enumerated().map { index, title in
            title == PairingTexts.cancel
                ? PairingChoice(title: title) { flow.cancelTapped() }
                : PairingChoice(title: title, filled: index == 0) { flow.rowButtonTapped() }
        }
    }
}

/// Buttons one under the other, the full width.
private struct PairingButtonStack: View {
    var buttons: [PairingChoice]

    var body: some View {
        VStack(spacing: A.buttonGap) {
            ForEach(buttons) { choice in
                PairingButton(
                    title: choice.title, filled: choice.filled, enabled: choice.enabled, working: choice.working,
                    id: choice.id, action: choice.action)
            }
        }
    }
}

/// A button of the pairing screens, in the look of the buttons of the
/// approval card: a capsule 48 points high, `text` on `bg` when it is the
/// way on ("Allow"), `body` on `raised` otherwise ("Deny"). An off button,
/// and one on a card, has a clear line around it, so that it still reads
/// as a button.
private struct PairingButton: View {
    var title: String
    var symbol: String?
    var filled: Bool
    var outlined = false
    var enabled = true
    /// The button works (a name resolves): an activity mark beside its title.
    var working = false
    var id: String
    var action: () -> Void

    private var lined: Bool { !filled && (outlined || !enabled) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: A.titleGap) {
                if working {
                    PairingActivity(color: filled ? C.bg : C.soft)
                } else if let symbol {
                    Image(systemName: symbol)
                        .phoneFont(A.buttonSize, .semibold)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .phoneFont(A.buttonSize, filled ? .semibold : .medium)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(filled ? C.bg : (enabled ? C.body : C.mute))
            .padding(.horizontal, A.inside)
            .padding(.vertical, A.titleGap)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(A.buttonHeight, text: A.buttonSize)
            .background {
                Capsule().fill(filled ? C.text : C.raised)
                Capsule().strokeBorder(lined ? C.faint : .clear, lineWidth: M.hairline)
            }
            // Nothing is drawn outside the capsule.
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    /// The identifier of a button by its title: "Try again" is
    /// `pairing.tryAgain`.
    nonisolated static func identifier(_ title: String) -> String {
        let words = title.split(separator: " ").enumerated().map { index, word in
            index == 0 ? word.lowercased() : word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }
        return "pairing." + words.joined()
    }
}

/// The system's small activity mark, in a color of the theme. In a still
/// picture it draws still.
private struct PairingActivity: View {
    var color: Color

    var body: some View {
        ProgressView()
            .progressViewStyle(.circular)
            .controlSize(.small)
            .tint(color)
            .accessibilityHidden(true)
    }
}

/// The sign at the head of a message: a symbol in a color of the theme.
private struct PairingMark {
    var symbol: String
    var color: Color

    /// The sign of row `number` of 5.3.
    static func row(_ number: Int) -> PairingMark {
        switch number {
        case 1, 12: return PairingMark(symbol: "wifi.exclamationmark", color: C.amber)
        case 2: return PairingMark(symbol: "network.slash", color: C.amber)
        case 3: return PairingMark(symbol: "person.crop.circle.badge.exclamationmark", color: C.amber)
        case 4, 5, 17: return PairingMark(symbol: "arrow.down.circle", color: C.blue)
        case 6, 11: return PairingMark(symbol: "xmark.circle", color: C.del)
        case 7: return PairingMark(symbol: "exclamationmark.shield", color: C.del)
        case 8: return PairingMark(symbol: "hand.raised", color: C.del)
        case 9: return PairingMark(symbol: "clock", color: C.amber)
        case 10: return PairingMark(symbol: "stop.circle", color: C.soft)
        case 13: return PairingMark(symbol: "lock", color: C.amber)
        case 14, 16: return PairingMark(symbol: "camera", color: C.amber)
        case 18: return PairingMark(symbol: "link", color: C.del)
        default: return PairingMark(symbol: "info.circle", color: C.soft)
        }
    }
}

// MARK: The messages: a row, a question, a wait

/// What a message screen says, by the stage of the flow. The buttons are
/// the layout's (`PairingScreen.messageButtons`).
private struct PairingMessageView: View {
    let flow: PairingFlow
    var focus: FocusState<PairingField?>.Binding

    var body: some View {
        switch flow.stage {
        case .confirmLink(let link):
            PairingLinkView(flow: flow, link: link, focus: focus)
        case .unresolved:
            PairingSignedText(
                mark: .row(1), text: Text(PairingTexts.text(.unreachable, name: flow.shownName, address: flow.addressText)))
        case .pairFailed:
            PairingSignedText(
                mark: .row(13), text: Text(PairingTexts.text(.secureStorage, name: flow.shownName, address: flow.addressText)))
        case .session(.dialing):
            PairingActivityLine(text: PairingTexts.fill(PairingTexts.connecting, ["name": flow.shownName]))
        case .session(.canceling):
            // No button: it tells the host when it can and ends by itself
            // (4.6), then the first screen shows.
            PairingActivityLine(text: PairingTexts.canceling)
        case .session(.waiting), .session(.redialing), .session(.finishing):
            PairingWaitView(flow: flow, reconnecting: flow.stage != .session(.waiting))
        case .session(.otherHost(let name)):
            PairingSignedText(
                mark: PairingMark(symbol: "questionmark", color: C.amber),
                text: Text(PairingTexts.fill(
                    PairingTexts.otherHost,
                    ["record name": flow.progress?.recordName ?? flow.pairAgainRecord?.name ?? "", "name": name])))
        case .session(.row(let row)):
            PairingSignedText(
                mark: .row(row.rawValue), text: Text(PairingTexts.text(row, name: flow.shownName, address: flow.addressText)))
        default:
            // The ends leave at once (`follow`); the fields are not messages.
            EmptyView()
        }
    }
}

/// A sign over a text: the one anchor of a message.
private struct PairingSignedText: View {
    var mark: PairingMark
    var text: Text

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: W.groupTop / 2) {
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.raised)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay {
                    Image(systemName: mark.symbol)
                        .phoneFont(W.orgLetterSize, .semibold)
                        .foregroundStyle(mark.color)
                }
                .accessibilityHidden(true)
            text
                .phoneFont(T.ownerSize, .medium, lineHeight: T.ownerLine)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("pairing.text")
        }
    }
}

/// An activity mark beside a text whose first line it sits in the middle
/// of, at any text size.
private struct PairingActivityLine: View {
    var text: String
    var size: CGFloat = T.ownerSize
    var color: Color = C.text
    var id = "pairing.text"

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        HStack(alignment: .top, spacing: A.titleGap) {
            PairingActivity(color: color)
                .frame(height: PhoneTheme.naturalLine(size, factor: PhoneTheme.factor(setting)))
            Text(text)
                .phoneFont(size, size == T.ownerSize ? .medium : .regular, lineHeight: size == T.ownerSize ? T.ownerLine : nil)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(id)
        }
    }
}

/// Step 6: "Click Allow on your Mac.", the name that the Mac shows, the time
/// left until `ends_at`, and "Reconnecting to <name>…" while the phone
/// redials. Each part keeps its identifier for the Simulator tests.
private struct PairingWaitView: View {
    let flow: PairingFlow
    var reconnecting: Bool

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: A.detailTop) {
                HStack(alignment: .top, spacing: A.dotGap * 2) {
                    PhoneDot(color: C.amber, size: W.rowDot, pulses: true)
                        .frame(height: PhoneTheme.naturalLine(T.ownerSize, factor: PhoneTheme.factor(setting)))
                    Text(PairingTexts.waitTitle)
                        .phoneFont(T.ownerSize, .semibold, lineHeight: T.ownerLine)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("pairing.text")
                }
                Text(PairingTexts.fill(PairingTexts.waitDetail, ["phone name": flow.progress?.phoneName ?? flow.phoneName]))
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("pairing.detail")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(flow.timeLeft(now: context.date) ?? "")
                        .phoneFont(W.groupSize, .medium)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("pairing.timeLeft")
                }
                .padding(.top, A.detailTop)
            }
            .padding(A.inside)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: A.radius, style: .continuous).fill(C.surface))
            .overlay(
                RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                    .strokeBorder(C.lineStrong, lineWidth: M.hairline)
            )
            .accessibilityElement(children: .contain)
            if reconnecting {
                PairingActivityLine(
                    text: PairingTexts.fill(PairingTexts.reconnecting, ["name": flow.shownName]), size: W.detailSize,
                    color: C.mute, id: "pairing.reconnecting"
                )
                .padding(.top, A.buttonsTop)
                .padding(.horizontal, A.inside)
            }
        }
    }
}

// MARK: The link screen (step 4) and the scanner (step 2)

/// "Pair with <name> at <address>? Continue only if your Mac shows the code
/// <code> right now." and the name field; "Pair" and "Cancel" are the
/// layout's, at the bottom.
private struct PairingLinkView: View {
    let flow: PairingFlow
    var link: PairLink
    var focus: FocusState<PairingField?>.Binding

    var body: some View {
        @Bindable var flow = flow
        VStack(alignment: .leading, spacing: 0) {
            PairingSignedText(
                mark: PairingMark(symbol: "link", color: C.blue),
                text: PairingTemplate.text(
                    PairingTexts.linkAsk,
                    ["name": flow.shownName, "address": flow.addressText, "code": PairingTexts.groups(link.code)]))
            PairingTextField(
                label: PairingTexts.nameField, placeholder: "", text: $flow.phoneName, field: .name, focus: focus,
                hint: flow.nameHint, id: "pairing.name"
            ) { focus.wrappedValue = nil }
            .padding(.top, W.groupTop)
        }
    }
}

/// A template of `PairingTexts` filled in, each value in `text` and
/// semibold on `body` text, so that the name, the address and the code
/// stand out. The code is monospaced, never breaks in its middle (its
/// groups are joined with U+2011, a hyphen that does not break), and
/// VoiceOver reads it character by character. Values are plain text: never
/// read as Markdown (9.4).
private enum PairingTemplate {
    static func text(_ template: String, _ values: [String: String]) -> Text {
        var result = Text(verbatim: "")
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let key = String(rest[rest.index(after: open)..<close])
            let plain = Text(verbatim: String(rest[..<open])).foregroundStyle(C.body)
            var shown = PairingTexts.fill("<\(key)>", values)
            if key == "code" { shown = shown.replacingOccurrences(of: "-", with: "\u{2011}") }
            var value = Text(verbatim: shown).foregroundStyle(C.text).fontWeight(.semibold)
            if key == "code" { value = value.monospaced().speechSpellsOutCharacters() }
            result = Text("\(result)\(plain)\(value)")
            rest = rest[rest.index(after: close)...]
        }
        return Text("\(result)\(Text(verbatim: String(rest)).foregroundStyle(C.body))")
    }
}

/// The camera, square, under "Scan the code on your Mac", and "Cancel".
private struct PairingScanView: View {
    let flow: PairingFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PairingTexts.scan)
                .phoneFont(T.ownerSize, .medium, lineHeight: T.ownerLine)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("pairing.text")
            camera
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(C.surface)
                .clipShape(RoundedRectangle(cornerRadius: A.radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                        .strokeBorder(C.lineStrong, lineWidth: M.hairline)
                )
                .padding(.top, W.groupTop / 2)
                .accessibilityIdentifier("pairing.camera")
            PairingButtonStack(buttons: [PairingChoice(title: PairingTexts.cancel) { flow.cancelTapped() }])
                .padding(.top, W.groupTop)
        }
    }

    @ViewBuilder private var camera: some View {
        #if os(iOS)
        PairingScanner(onCode: { flow.scanned($0) }, onRefused: { flow.cameraRefused() })
        #else
        // macOS has no scanner: its tests give `CameraAccess` by hand.
        Image(systemName: "qrcode.viewfinder")
            .phoneFont(T.ownerSize)
            .foregroundStyle(C.mute)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}

#if os(iOS)
/// The camera of 5.2 step 2 (`AVCaptureMetadataOutput` for QR codes). Each
/// code that reads as a URL goes to `onCode` (`PairingFlow.scanned`); the
/// scanner never starts a request by itself. Only on iOS: macOS has no
/// scanner, and its tests give `CameraAccess` by hand. A "no" in the system
/// prompt of the camera goes to `onRefused` (`PairingFlow.cameraRefused`:
/// row 14).
struct PairingScanner: UIViewControllerRepresentable {
    var onCode: @MainActor (URL) -> Void
    var onRefused: @MainActor () -> Void = {}

    func makeUIViewController(context: Context) -> UIViewController {
        PairingScannerController(onCode: onCode, onRefused: onRefused)
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    /// What the camera allows now: `AVCaptureDevice.authorizationStatus(for: .video)`
    /// and whether a camera exists.
    @MainActor
    static func access() -> CameraAccess {
        guard AVCaptureDevice.default(for: .video) != nil else { return .none }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: return .denied
        // Not asked yet: the scanner asks when it opens, after the tap.
        default: return .allowed
        }
    }
}

/// The capture session and its one serial queue (Apple's pattern): every
/// start and stop runs there, in order. It runs while the scanner shows and
/// the app is in front; it stops when either ends, and when it goes away.
private final class PairingCaptureSession {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.marclamy.bastion.scanner")
    /// The scanner shows (it appeared and did not disappear).
    var wanted = false
    /// The camera input and the QR output are in the session.
    var configured = false

    func start() {
        guard wanted, configured else { return }
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    deinit {
        queue.async { [session] in session.stopRunning() }
    }
}

/// The scanner's view: the preview of the back camera. It asks for the
/// permission when it first opens (after the tap on the scan button).
private final class PairingScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onCode: @MainActor (URL) -> Void
    private let onRefused: @MainActor () -> Void
    private let capture = PairingCaptureSession()
    private let preview = AVCaptureVideoPreviewLayer()
    private var watchers: [AnyCancellable] = []
    private let log = Logger(subsystem: "com.marclamy.bastion", category: "pairing")

    init(onCode: @escaping @MainActor (URL) -> Void, onRefused: @escaping @MainActor () -> Void) {
        self.onCode = onCode
        self.onRefused = onRefused
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.session = capture.session
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        let capture = capture
        watchers = [
            NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
                .sink { _ in capture.stop() },
            NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
                .sink { _ in capture.start() },
        ]
        Task { [weak self] in
            // The `async` form: its answer comes back on the main actor.
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self else { return }
            if granted {
                self.configure()
            } else {
                self.log.info("pairing scanner: the camera permission was refused")
                self.onRefused()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        capture.wanted = true
        capture.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        capture.wanted = false
        capture.stop()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
    }

    private func configure() {
        guard let camera = AVCaptureDevice.default(for: .video) else { return }
        let session = capture.session
        do {
            let input = try AVCaptureDeviceInput(device: camera)
            let output = AVCaptureMetadataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else {
                log.error("pairing scanner: the camera session takes no input or output")
                return
            }
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        } catch {
            log.error("pairing scanner: the camera did not open: \(String(describing: error), privacy: .public)")
            return
        }
        capture.configured = true
        capture.start()
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        // Called on the main queue (`setMetadataObjectsDelegate`). The text of
        // a code is never logged: it may be a pairing link.
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let url = texts.lazy.compactMap({ URL(string: $0) }).first else { return }
        Task { @MainActor [weak self] in self?.onCode(url) }
    }
}
#endif
