import SwiftUI

struct MacTalkControls: View {
    let phase: MacTalkSession.Phase
    let reduceMotion: Bool
    let start: @MainActor () -> Void
    let stop: @MainActor () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notionTokens) private var tokens

    private var listening: Bool { phase == .listening }

    var status: String {
        switch phase {
        case .idle: "Ready"
        case .connecting: "Connecting…"
        case .listening: "Listening…"
        case .waiting: "Mic off"
        }
    }

    var body: some View {
        HStack {
            if phase == .idle {
                Button(action: start) { label("Start conversation") }
                    .accessibilityIdentifier("talk.start")
            } else {
                Button(role: .destructive, action: stop) { label("Stop") }
                    .accessibilityIdentifier("talk.stop")
            }
            Spacer()
            Label(status, systemImage: listening ? "waveform" : "mic.slash")
                .font(.headline)
                .accessibilityIdentifier("talk.status")
        }
        .buttonStyle(.plain)
    }

    private func label(_ action: String) -> some View {
        let look = DashboardLook(tokens)
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(listening ? look.accent : look.control)
                Image(systemName: listening ? "mic.fill" : "mic.slash")
                    .font(.title3)
                    .foregroundStyle(listening ? Color(NotionButton<EmptyView>.onAccent(tokens)) : look.strong)
                if listening {
                    Image(systemName: "circle")
                        .resizable()
                        .fontWeight(.light)
                        .padding(-6)
                        .foregroundStyle(look.accent)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && contrast != .increased)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            Text(verbatim: action).font(.headline)
        }
        .contentShape(Rectangle())
    }
}

struct MacTalkMicrophone: View {
    let started: ContinuousClock.Instant
    let action: MacTalkSession.MicrophoneAction?
    var meter: DictationMeter? = nil
    let perform: @MainActor (MacTalkSession.MicrophoneAction) -> Void

    var body: some View {
        HStack {
            if let action {
                Button {
                    perform(action)
                } label: {
                    Label(action.mute ? "Mute" : "Unmute", systemImage: action.mute ? "mic.slash" : "mic")
                }
                .accessibilityIdentifier(action.mute ? "talk.mute" : "talk.unmute")
                if !action.mute { Text("Muted").foregroundStyle(.secondary) }
            }
            if let meter {
                GeometryReader { space in
                    if space.size.width >= Theme.Chat.dictationLevelMinWidth {
                        MacTalkLevel(meter: meter)
                            .id(ObjectIdentifier(meter))
                            .frame(width: space.size.width, height: space.size.height)
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: Theme.Chat.controlRowHeight)
            } else {
                Spacer()
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let elapsed = max(Duration.zero, started.duration(to: .now))
                Text(verbatim: elapsed.formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("talk.elapsed")
            }
        }
    }
}

private struct MacTalkLevel: NSViewRepresentable {
    let meter: DictationMeter

    func makeNSView(context: Context) -> DictationMeter { meter }
    func updateNSView(_ view: DictationMeter, context: Context) {}
}
