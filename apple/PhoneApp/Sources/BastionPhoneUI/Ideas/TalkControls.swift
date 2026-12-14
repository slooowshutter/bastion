import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias I = PhoneTheme.Ideas

struct TalkLevelBars: View {
    let talk: VoiceTalk
    let part: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: Bool { talk.part == part && talk.phase == .talking && !talk.isMuted }

    func animates(reduceMotion: Bool) -> Bool { active && !reduceMotion }

    var body: some View {
        Group {
            if animates(reduceMotion: reduceMotion) {
                DictationWave(level: 0, listening: true) { talk.takeLevel(part: part) }
                    .id(part)
            } else {
                Image(systemName: active ? "mic.fill" : "mic.slash.fill")
                    .phoneFont(I.saveButton, .medium)
                    .foregroundStyle(active ? C.accent : C.mute)
            }
        }
        .frame(height: I.talkHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(active ? "Microphone on" : "Microphone muted")
        .accessibilityIdentifier("talk.level")
    }
}

/// Keeping the part number, even after Stop, separates a receipt from a
/// later Resume of the same talk. Each button carries its own part.
@MainActor
struct TalkControls {
    let talk: VoiceTalk
    let part: Int
    let open: @MainActor @Sendable (String) -> Void

    init?(_ talk: VoiceTalk, open: @escaping @MainActor @Sendable (String) -> Void) {
        guard let part = talk.lastPart else { return nil }
        self.talk = talk
        self.part = part
        self.open = open
    }

    var current: Bool { talk.lastPart == part }
    var running: Bool { current && talk.part == part && talk.phase == .talking }

    func mute(_ value: Bool) {
        guard running else { return }
        talk.setMuted(value, part: part)
    }

    func end() {
        guard current else { return }
        talk.stop(part: part)
    }

    struct Receipt: Equatable {
        let id: String
        let title: String
        let created: Int64
        let edited: Int64
    }

    var receipt: Receipt? {
        guard current, talk.phase == .idle, let id = talk.savedIdeaID, !id.isEmpty,
              let talkID = talk.talkID, !talkID.isEmpty, !talk.store.isPending(id) else { return nil }
        let matches = talk.store.saved.filter { $0.ideaID == id }
        guard matches.count == 1, let idea = matches.first,
              idea.ideaID.utf8.elementsEqual(id.utf8), idea.talkID.utf8.elementsEqual(talkID.utf8),
              idea.source == PhoneIdea.Source.voice else { return nil }
        return Receipt(id: id, title: idea.title, created: idea.createdMs, edited: idea.editedMs)
    }

    func openIdea(_ shown: Receipt) {
        guard let live = receipt, live == shown, live.id.utf8.elementsEqual(shown.id.utf8) else { return }
        open(live.id)
    }
}

struct TalkControlStrip: View {
    let controls: TalkControls
    @State private var expanded = false
    @State private var opening: TalkControls.Receipt?

    var body: some View {
        // The cover must outlive the buttons so End can show the receipt.
        VStack(spacing: 0) {
            if controls.running {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: I.talkGap) { buttons }
                    VStack(spacing: I.talkGap) { buttons }
                }
                .padding(.top, I.noteTop)
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $expanded, onDismiss: {
            if let opening { controls.openIdea(opening) }
            opening = nil
        }) {
            TalkControlsScreen(controls: controls, done: { receipt in
                opening = receipt
                expanded = false
            })
        }
        #endif
        .onChange(of: controls.part) { _, _ in
            opening = nil
            expanded = false
        }
    }

    @ViewBuilder private var buttons: some View {
        MuteControl(controls: controls)
        #if os(iOS)
        Button {
            if controls.running { expanded = true }
        } label: {
            Label("Expand talk", systemImage: "arrow.up.left.and.arrow.down.right")
                .phoneFont(I.stopSize, .medium)
                .foregroundStyle(C.text)
                .phoneMinHeight(I.fieldHeight, text: I.stopSize)
                .frame(maxWidth: .infinity)
                .background(C.raised, in: Capsule())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityIdentifier("talk.expand")
        #endif
    }
}

private struct MuteControl: View {
    let controls: TalkControls

    var body: some View {
        let muted = controls.talk.isMuted
        Button { controls.mute(!muted) } label: {
            Label(muted ? "Unmute" : "Mute", systemImage: muted ? "mic.slash.fill" : "mic.fill")
                .phoneFont(I.stopSize, .semibold)
                .foregroundStyle(muted ? C.accent : C.text)
                .phoneMinHeight(I.fieldHeight, text: I.stopSize)
                .frame(maxWidth: .infinity)
                .background(muted ? C.accentSoft : C.raised, in: Capsule())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityValue(muted ? "Muted" : "Microphone on")
        .accessibilityHint(muted ? "Sends your voice again" : "Sends silence while you keep listening")
        .accessibilityIdentifier("talk.mute")
    }
}

struct TalkControlsScreen: View {
    let controls: TalkControls
    let done: @MainActor (TalkControls.Receipt?) -> Void

    private var talk: VoiceTalk { controls.talk }
    private var live: Bool { controls.running }

    var body: some View {
        VStack(spacing: I.lineGap) {
            if controls.current {
                HStack {
                    Spacer()
                    Button(live ? "Minimize" : "Done") { done(nil) }
                        .buttonStyle(PhonePlainStyle())
                        .phoneFont(I.liveSize, .medium)
                        .foregroundStyle(C.text)
                        .phoneMinHeight(I.fieldHeight, text: I.liveSize)
                        .accessibilityIdentifier("talk.dismiss")
                }
                ScrollView {
                    VStack(spacing: I.liveSide) {
                        if live { status } else { summary }
                        ForEach(Array(talk.transcript.suffix(3).enumerated()), id: \.offset) { _, line in
                            let turn = IdeasScreen.turn(line)
                            TalkLine(who: turn.who, said: turn.said, owner: turn.owner, live: live)
                                .privacySensitive()
                        }
                    }
                    .padding(.vertical, I.liveSide)
                }
                if live {
                    Text(talk.isMuted ? "Muted. The microphone stays on and sends silence." : "Microphone on")
                        .phoneFont(I.noteSize)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: I.talkGap) {
                        MuteControl(controls: controls)
                        Button { controls.end() } label: {
                            Label("End", systemImage: "phone.down.fill")
                                .phoneFont(I.stopSize, .semibold)
                                .foregroundStyle(C.bg)
                                .phoneMinHeight(I.fieldHeight, text: I.stopSize)
                                .frame(maxWidth: .infinity)
                                .background(C.del, in: Capsule())
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityIdentifier("talk.endNow")
                    }
                }
            }
        }
        .padding(.horizontal, I.liveSide)
        .padding(.bottom, I.liveSide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .onChange(of: controls.current) { _, current in
            if !current { done(nil) }
        }
    }

    private var status: some View {
        VStack(spacing: I.talkGap) {
            TalkLevelBars(talk: talk, part: controls.part)
            Text("Talking with Bastion")
                .phoneFont(I.talkSize, .semibold)
                .foregroundStyle(C.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let start = talk.startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let elapsed = max(Duration.zero, start.duration(to: .now))
                    Text(verbatim: "\(talk.settings.settings.voiceName) · \(elapsed.formatted(.time(pattern: .minuteSecond)))")
                        .phoneFont(I.saidSize)
                        .monospacedDigit()
                        .foregroundStyle(C.soft)
                        .accessibilityIdentifier("talk.elapsed")
                }
            }
        }
    }

    @ViewBuilder private var summary: some View {
        if let end = talk.end {
            Text(verbatim: end.text(host: talk.store.hostName))
                .phoneFont(I.liveSize, .medium)
                .foregroundStyle(end.isError ? C.del : C.soft)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Talk ended")
                .phoneFont(I.liveSize, .medium)
                .foregroundStyle(C.text)
        }
        if let receipt = controls.receipt {
            VStack(spacing: I.talkGap) {
                Label("Saved to Ideas", systemImage: "checkmark.circle.fill")
                    .phoneFont(I.liveSize, .semibold)
                    .foregroundStyle(C.add)
                Text(verbatim: receipt.title)
                    .phoneFont(I.talkSize, .medium)
                    .foregroundStyle(C.text)
                    .multilineTextAlignment(.center)
                    .privacySensitive()
                Button("Open the idea") {
                    if receipt == controls.receipt { done(receipt) }
                }
                .buttonStyle(PhonePlainStyle())
                .phoneFont(I.liveSize, .semibold)
                .foregroundStyle(C.accent)
                .phoneMinHeight(I.fieldHeight, text: I.liveSize)
                .accessibilityIdentifier("talk.openSaved")
            }
            .frame(maxWidth: .infinity)
            .padding(I.liveSide)
            .background(C.raised, in: RoundedRectangle(cornerRadius: I.talkRadius))
        }
    }
}
