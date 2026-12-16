import ActivityKit
import SwiftUI
import WidgetKit

private extension VoiceActivityState {
    var title: String {
        switch self {
        case .connecting: "Connecting…"
        case .listening: "Microphone on"
        case .muted: "Muted"
        }
    }

    var icon: String {
        switch self {
        case .connecting: "antenna.radiowaves.left.and.right"
        case .listening: "waveform"
        case .muted: "mic.slash.fill"
        }
    }
}

@main
struct BastionVoiceWidgets: WidgetBundle {
    var body: some Widget {
        BastionVoiceActivity()
        if #available(iOS 18, *) {
            BastionVoiceButton()
        }
    }
}

@available(iOS 18, *)
struct BastionVoiceButton: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.marclamy.bastion.voice") {
            ControlWidgetButton(action: VoiceButtonIntent()) {
                Label("Bastion Voice", systemImage: "waveform")
            }
        }
        .displayName("Bastion Voice")
        .description("Start a voice conversation or stop the current one.")
    }
}

private struct StopVoiceButton: View {
    let activityID: String

    var body: some View {
        Button(intent: StopVoiceActivityIntent(activityID: activityID)) {
            Label("Stop", systemImage: "stop.fill")
                .font(.headline)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(.red)
        .foregroundStyle(.white)
        .accessibilityLabel("Stop Bastion Voice")
    }
}

struct BastionVoiceActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceActivityAttributes.self) { context in
            HStack {
                Image(systemName: context.state.microphone.icon)
                    .font(.title)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text("Bastion Voice").font(.headline)
                    Text(context.state.microphone.title).foregroundStyle(.secondary)
                }
                Spacer()
                StopVoiceButton(activityID: context.activityID)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading) {
                        Text("Bastion Voice").font(.headline)
                        Text(context.state.microphone.title).font(.subheadline).foregroundStyle(.orange)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StopVoiceButton(activityID: context.activityID)
                }
            } compactLeading: {
                Image(systemName: context.state.microphone.icon).foregroundStyle(.orange)
            } compactTrailing: {
                Text("Voice").font(.caption)
            } minimal: {
                Image(systemName: context.state.microphone.icon).foregroundStyle(.orange)
            }
        }
    }
}
