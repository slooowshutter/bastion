import SwiftUI

private typealias P = PhoneTheme.PullSearch
private typealias C = PhoneTheme.Color

/// One finger-down through lift. A scroll that reaches the top is still a scroll.
struct ChatPullSearch {
    private var start: PhoneSlashTarget?
    private var rejected = false
    private(set) var distance: CGFloat = 0

    static func atTop(_ top: CGFloat) -> Bool { top >= -P.topTolerance }

    mutating func move(_ delta: CGSize, target: PhoneSlashTarget?, atTop: Bool) {
        guard !rejected else { return }
        guard let target, atTop, start == nil || start == target else { return cancel() }
        start = target
        let y = delta.height
        let x = abs(delta.width)
        guard max(x, abs(y)) > P.start else {
            distance = 0
            return
        }
        guard y > P.start, y > x * P.slope else { return cancel() }
        distance = min(P.travel, y * P.resistance)
    }

    mutating func release(_ delta: CGSize, target: PhoneSlashTarget?, atTop: Bool) -> Bool {
        guard start != nil else { return false }
        move(delta, target: target, atTop: atTop)
        defer { cancel() }
        return distance > P.release
    }

    mutating func cancel() {
        rejected = true
        distance = 0
    }
}

/// The composer and the transcript own panels that the chat's head cannot see.
struct ChatPullBlocked: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        let blocked = nextValue()
        value = value || blocked
    }
}

private struct ChatPullTargetKey: EnvironmentKey {
    static let defaultValue: PhoneSlashTarget? = nil
}

extension EnvironmentValues {
    var chatPullTarget: PhoneSlashTarget? {
        get { self[ChatPullTargetKey.self] }
        set { self[ChatPullTargetKey.self] = newValue }
    }
}

struct ChatPullProgress: Equatable, PreferenceKey {
    var distance: CGFloat = 0
    var fromTitle = false

    static let defaultValue = Self()
    static func reduce(value: inout Self, nextValue: () -> Self) {
        let next = nextValue()
        if next.distance > value.distance { value = next }
    }

    var armed: Bool { distance > P.release }
    var label: String { armed ? "Release to search" : "Pull to search" }

    func opacity(reduceMotion: Bool) -> Double {
        if reduceMotion { return distance > 0 ? 1 : 0 }
        if distance <= P.fadeMiddle { return P.middleOpacity * distance / P.fadeMiddle }
        let fraction = min(1, (distance - P.fadeMiddle) / (P.fadeFull - P.fadeMiddle))
        return P.middleOpacity + (1 - P.middleOpacity) * fraction
    }

    func pillY(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? PhoneTheme.Metric.tap : P.pillTravel * distance / P.travel
    }

    func contentY(reduceMotion: Bool) -> CGFloat {
        // The scroll view supplies its own bounce when the finger is on the transcript.
        fromTitle && !reduceMotion ? P.contentTravel * distance / P.travel : 0
    }
}

struct ChatPullGesture: ViewModifier {
    /// Only the transcript reports a position. The title is always reachable.
    var transcriptAtTop: Bool?
    @Environment(\.chatPullTarget) private var target
    @Environment(\.phoneCommandOpen) private var open
    @GestureState private var touching = false
    @State private var pull = ChatPullSearch()

    func body(content: Content) -> some View {
        let title = transcriptAtTop == nil
        let gesture = target == nil ? nil : drag
        Group {
            if title {
                content.highPriorityGesture(gesture)
            } else {
                content.simultaneousGesture(gesture)
            }
        }
        .preference(key: ChatPullProgress.self, value: .init(distance: pull.distance, fromTitle: title))
        .onChange(of: target) { if touching { pull.cancel() } }
        .onChange(of: touching) { if !touching { pull = ChatPullSearch() } }
        .onDisappear { pull = ChatPullSearch() }
    }

    private var drag: some Gesture {
        // Sample the scroll position at touchdown, before the scroll view can move.
        DragGesture(minimumDistance: transcriptAtTop == nil ? P.start : 0, coordinateSpace: .global)
            .updating($touching) { _, down, _ in down = true }
            .onChanged { value in
                pull.move(value.translation, target: target, atTop: transcriptAtTop ?? true)
            }
            .onEnded { value in
                if pull.release(value.translation, target: target, atTop: transcriptAtTop ?? true) { open?() }
            }
    }
}

struct ChatPullPill: View {
    let progress: ChatPullProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: P.gap) {
            Image(systemName: "magnifyingglass").phoneFont(P.icon, .semibold)
            Text(progress.label).phoneFont(P.text, .medium)
        }
        .foregroundStyle(progress.armed ? .white : C.body)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: P.height)
        .background(progress.armed ? C.accent : C.surface, in: Capsule())
        .overlay(Capsule().stroke(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .shadow(color: P.shadow, radius: P.blur, y: P.shadowY)
        .offset(y: progress.pillY(reduceMotion: reduceMotion))
        .opacity(progress.opacity(reduceMotion: reduceMotion))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
