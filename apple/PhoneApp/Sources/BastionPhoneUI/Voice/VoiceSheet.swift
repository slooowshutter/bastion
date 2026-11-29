import SwiftUI

// Card A1101 (CONTRACTS-11.md 7.3 and 7.6). The Voice sheet, opened from the
// row under the Talk button: how far your music goes down while someone
// speaks, and the voice of the agent. Both are settings of the host; while it
// cannot be reached the sheet shows the last ones read, dimmed.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias T = PhoneTheme.Talks
private typealias W = PhoneTheme.Workspaces

/// What the Voice sheet shows.
struct VoiceSheetValues: Equatable, Sendable {
    var music: MusicDuck
    /// The chosen voice.
    var voiceID: String
    var voiceName: String
    var voices: [PhoneVoice]
    /// Where the list of voices stands.
    var list: IdeasListState
    /// The host is ready: changes go to it.
    var ready: Bool
    var host: String
    /// Why the last change was not stored.
    var failure: String?
}

/// What the Voice sheet does.
struct VoiceSheetActions: Sendable {
    var music: @MainActor @Sendable (MusicDuck) -> Void
    var choose: @MainActor @Sendable (PhoneVoice) -> Void
    /// The voices, asked when the sheet opens and by "Try again".
    var load: @MainActor @Sendable () async -> Void
    /// The sheet closed: a preview that plays stops.
    var closed: @MainActor @Sendable () -> Void

    static let none = VoiceSheetActions(music: { _ in }, choose: { _ in }, load: {}, closed: {})
}

struct VoiceSheet: View {
    var values: VoiceSheetValues
    var actions: VoiceSheetActions = .none

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !values.ready {
                        Text(verbatim: "Changes need \(values.host.isEmpty ? "your Mac" : values.host).")
                            .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                            .foregroundStyle(C.amber)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.bottom, N.introBottom)
                            .accessibilityIdentifier("voice.offline")
                    } else if let failure = values.failure {
                        Text(verbatim: "Not saved: \(failure)")
                            .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.bottom, N.introBottom)
                            .accessibilityIdentifier("voice.failure")
                    }
                    Group {
                        music
                        voices
                    }
                    .disabled(!values.ready)
                    .opacity(values.ready ? 1 : T.dimmed)
                }
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .preferredColorScheme(.dark)
        // Asked when the sheet opens, and again when the host becomes ready while it shows.
        .task(id: values.ready) {
            if values.ready { await actions.load() }
        }
        .onDisappear { actions.closed() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.voice")
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("Voice")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Done") { dismiss() }
                .phoneFont(N.cancelSize, .semibold)
                .foregroundStyle(C.text)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("voice.done")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private var music: some View {
        VStack(alignment: .leading, spacing: 0) {
            groupHead("Your music while talking", first: true)
            ForEach(MusicDuck.allCases, id: \.self) { step in
                row(title: step.title, detail: nil, chosen: step == values.music, id: "voice.music.\(step.rawValue)") {
                    actions.music(step)
                }
            }
            Text("Only while you or Bastion speak. The step applies at once, also during a talk.")
                .phoneFont(W.ageSize, lineHeight: N.lineHeight)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, W.groupBottom)
        }
    }

    @ViewBuilder private var voices: some View {
        groupHead("Voice", first: false)
        Text("Tap a voice to hear it. Your next talk uses it.")
            .phoneFont(W.ageSize, lineHeight: N.lineHeight)
            .foregroundStyle(C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.bottom, W.groupBottom)
        switch values.list {
        case .loaded where !values.voices.isEmpty:
            ForEach(values.voices) { voice in
                row(title: voice.name, detail: voice.description, chosen: voice.voiceID == values.voiceID, id: "voice.\(voice.voiceID)") {
                    actions.choose(voice)
                }
            }
        case .failed(let reason):
            chosenOnly
            IdeasNoteLine(text: "The voices could not be loaded. \(reason)", failed: true, refresh: actions.load)
        default:
            chosenOnly
            if values.list == .loading || values.list == .notLoaded, values.ready {
                Text("Loading the voices…")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.top, W.groupBottom)
            }
        }
    }

    /// The voice in use, while the list is not there.
    private var chosenOnly: some View {
        row(title: values.voiceName, detail: nil, chosen: true, id: "voice.\(values.voiceID)") {}
    }

    private func groupHead(_ title: String, first: Bool) -> some View {
        Text(title)
            .phoneFont(W.groupSize, .medium)
            .foregroundStyle(C.mute)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, first ? W.groupTopFirst / 2 : T.groupTop)
            .padding(.bottom, W.groupBottom)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(title: String, detail: String?, chosen: Bool, id: String, tap: @escaping @MainActor () -> Void) -> some View {
        Button { tap() } label: {
            HStack(spacing: N.rowGap) {
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    Text(verbatim: title)
                        .phoneFont(W.nameSize, chosen ? .medium : .regular)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .phoneFont(W.detailSize)
                            .foregroundStyle(C.mute)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .phoneFont(T.checkSize, .semibold)
                    .foregroundStyle(C.text)
                    .opacity(chosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: T.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceRowStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier(id)
    }
}

/// The Voice sheet as the pictures draw it (`--screen voice`): over the
/// Ideas tab, which darkens behind it, as iOS presents a sheet.
struct PhoneVoiceSheetPicture: View {
    var body: some View {
        ZStack(alignment: .top) {
            IdeasScreen(values: PhoneIdeasSample.values()).phoneTabBar(.ideas)
            Color.black.opacity(0.55).ignoresSafeArea()
            VoiceSheet(values: PhoneVoicesSample.sheet)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: N.radius, topTrailingRadius: N.radius, style: .continuous))
                .padding(.top, N.headTop)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
