import BastionKit
import SwiftUI

// Card A2803 (CONTRACTS-28.md 4.2). The row of the composer while its mic
// dictates: ✕, the level of the mic as bars that move, the time since the
// tap, and ✓ in the place of Send. While the last words come: "Transcribing…",
// and ✓ is off.

private typealias C = PhoneTheme.Color
private typealias Z = PhoneTheme.Composer

/// A dictation as a picture draws it, with no mic and no clock.
struct DictationPicture: Equatable, Sendable {
    var phase: DictationPhase
    /// The bars, oldest first, each a level from 0 to 1.
    var wave: [Float] = []
    /// The time since the tap.
    var seconds = 0
    /// The line under the text after a dictation that failed.
    var failure: String? = nil
}

struct DictationBar: View {
    var phase: DictationPhase
    /// The level of the mic now. Read here, so that only this row draws
    /// again ten times a second.
    var level: @MainActor () -> Float
    /// When the mic started; nil before.
    var startedAt: Date?
    var picture: DictationPicture? = nil
    var feedback: String? = nil
    var cancel: @MainActor () -> Void = {}
    var done: @MainActor () -> Void = {}

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        VStack(spacing: 0) {
            if let feedback {
                Text(verbatim: feedback)
                    .phoneFont(Z.pillSize, .medium)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("composer.dictateHold")
            }
            controls
        }
    }

    private var controls: some View {
        let side = Z.send * PhoneTheme.factor(setting)
        return HStack(spacing: 0) {
            cancelButton
            if phase == .finishing {
                transcribing
            } else {
                DictationWave(level: level(), listening: phase == .listening, picture: picture?.wave)
                    .accessibilityHidden(true)
                clock
                    .padding(.horizontal, Z.dictateGap)
            }
            doneButton(side)
        }
    }

    private var cancelButton: some View {
        Button(action: cancel) {
            Image(systemName: "xmark")
                .phoneFont(Z.cancelIcon, .semibold)
                .foregroundStyle(C.soft)
                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: Z.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Cancel dictation")
        .accessibilityHint("Stops the mic and gives back the text from before")
        .accessibilityIdentifier("composer.dictateCancel")
    }

    /// The time since the tap, "0:12", a second at a time.
    private var clock: some View {
        TimelineView(.periodic(from: startedAt ?? .distantPast, by: 1)) { context in
            let seconds = picture?.seconds ?? Self.seconds(from: startedAt, to: context.date)
            Text(verbatim: Self.time(seconds))
                .monospacedDigit()
                .phoneFont(Z.pillSize, .medium)
                .foregroundStyle(C.soft)
                .fixedSize()
                .accessibilityLabel(Self.spoken(seconds))
                .accessibilityIdentifier("composer.dictateTime")
        }
    }

    private var transcribing: some View {
        HStack(spacing: Z.arrowGap) {
            ProgressView()
                .controlSize(.small)
                .tint(C.soft)
            Text("Transcribing…")
                .phoneFont(Z.pillSize, .medium)
                .foregroundStyle(C.soft)
                .lineLimit(1)
        }
        .padding(.horizontal, Z.pillSide)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Transcribing")
        .accessibilityIdentifier("composer.dictateTranscribing")
    }

    /// ✓ in the place of Send, as large; off while the last words come.
    private func doneButton(_ side: CGFloat) -> some View {
        let on = phase != .finishing
        return Button(action: done) {
            Image(systemName: "checkmark")
                .phoneFont(Z.sendIcon, .bold)
                .foregroundStyle(on ? C.bg : C.mute)
                .frame(width: side, height: side)
                .background(Circle().fill(on ? C.text : C.raised))
                .tapTarget(width: side, height: side)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!on)
        .accessibilityLabel("Done")
        .accessibilityHint("Stops the mic. Your words stay in the text")
        .accessibilityIdentifier("composer.dictateDone")
    }

    /// Whole seconds from `start` to `now`; none before the start.
    static func seconds(from start: Date?, to now: Date) -> Int {
        guard let start else { return 0 }
        return max(0, Int(now.timeIntervalSince(start)))
    }

    /// "0:12", "1:05", "10:00".
    static func time(_ seconds: Int) -> String {
        let rest = seconds % 60
        return "\(seconds / 60):\(rest < 10 ? "0" : "")\(rest)"
    }

    /// What VoiceOver says of the time: "Listening, 12 seconds".
    static func spoken(_ seconds: Int) -> String {
        let (minutes, rest) = (seconds / 60, seconds % 60)
        var parts: [String] = []
        if minutes > 0 { parts.append("\(minutes) minute\(minutes == 1 ? "" : "s")") }
        if rest > 0 || minutes == 0 { parts.append("\(rest) second\(rest == 1 ? "" : "s")") }
        return "Listening, " + parts.joined(separator: " ")
    }
}

/// The level of the mic as bars that move from the right to the left: a new
/// bar each `waveStep`, as high as the voice was loud then. The oldest fade
/// out at the left end.
struct DictationWave: View {
    var level: Float
    /// The host listens: the bars in `text`; before, in `mute`.
    var listening: Bool
    /// The pictures: these bars, oldest first, and no motion.
    var picture: [Float]?

    private struct Bar: Identifiable {
        let id: Int
        let level: Float
    }

    @State private var bars: [Bar]
    /// The level now, where the clock of the bars reads it.
    @State private var latest: Float = 0

    private let sample: (@MainActor () -> Float)?

    init(level: Float, listening: Bool, picture: [Float]? = nil, sample: (@MainActor () -> Float)? = nil) {
        self.sample = sample
        self.level = level
        self.listening = listening
        self.picture = picture
        _bars = State(initialValue: Self.padded(picture ?? []).enumerated().map { Bar(id: $0.offset, level: $0.element) })
    }

    var body: some View {
        HStack(spacing: Z.waveGap) {
            ForEach(bars) { bar in
                Capsule(style: .continuous)
                    .fill(listening ? C.text : C.mute)
                    .frame(width: Z.waveBar, height: Self.height(of: bar.level))
            }
        }
        // As wide as the row lets it be: the newest bar at the right end.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: Z.waveHigh, maxHeight: Z.waveHigh, alignment: .trailing)
        .clipped()
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Z.waveFade)
                Color.black
            }
        }
        .onChange(of: level, initial: true) { latest = level }
        .task {
            guard picture == nil else { return }
            // Discard the interval before the live panel opened.
            _ = sample?()
            while true {
                do { try await Task.sleep(for: .seconds(Z.waveStep)) } catch { return }
                // The bars slide one place as the next step comes: they never stop.
                guard !Task.isCancelled else { return }
                let value = sample?() ?? latest
                withAnimation(.linear(duration: Z.waveStep)) { push(value) }
            }
        }
    }

    private func push(_ level: Float) {
        let next = (bars.last?.id ?? 0) + 1
        bars.append(Bar(id: next, level: level))
        if bars.count > Z.waveBars { bars.removeFirst(bars.count - Z.waveBars) }
    }

    /// `levels` after as many silent bars as make `waveBars`.
    static func padded(_ levels: [Float]) -> [Float] {
        Array(repeating: 0, count: max(0, Z.waveBars - levels.count)) + levels.suffix(Z.waveBars)
    }

    /// Silence is a dot; a loud voice fills the height of the bars.
    static func height(of level: Float) -> CGFloat {
        let loud = min(max((level - Z.waveQuiet) / (Z.waveLoud - Z.waveQuiet), 0), 1)
        return Z.waveLow + (Z.waveHigh - Z.waveLow) * CGFloat(loud)
    }
}
