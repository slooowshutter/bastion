import BastionKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A hold owns one run of the shared dictation. A call, permission denial
/// or an explicit stop may retire that run before the finger lifts.
@MainActor @Observable
final class PhoneHoldDictation {
    struct Target: Hashable {
        let editor: UUID
        let chat: PhoneAgentCalls.ID
        let mic: ObjectIdentifier

        @MainActor init?(_ live: ChatLive, editor: UUID, model: PhoneModel?, blocked: Bool, hasFiles: Bool) {
            let values = live.values
            guard !blocked, !hasFiles, !values.thread, !values.running, values.retry == nil,
                  values.tabs.first(where: \.selected)?.state == .idle, !live.actions.talking(),
                  let dictation = live.actions.dictation, let model, let watch = model.chat,
                  let shown = PhoneAgentCalls(model, values: values), shown.id.epoch != nil,
                  live.actions.dictationHost() === shown.connection, watch.holdsCurrentTranscript(on: shown.connection),
                  watch.state.sessionState == .idle, watch.state.approvals.isEmpty, watch.state.queue.isEmpty,
                  watch.state.chat.queued == 0, watch.state.retry == nil, !watch.state.chat.hasRetry,
                  watch.state.startSteps == nil else { return nil }
            self.editor = editor
            chat = shown.id
            mic = ObjectIdentifier(dictation)
        }
    }

    private struct Run {
        let id = UUID()
        let target: Target
        let dictation: Dictation
        var cancelling = false
    }

    private var run: Run?
    @ObservationIgnored private weak var active: Dictation?

    func finish(chat: String) {
        if active?.key == chat { active?.finish() }
    }

    var target: Target? { run?.target }
    var feedback: String? {
        guard let run, run.dictation.phase != .finishing else { return nil }
        return run.cancelling ? "Release to cancel" : "Release to keep · Slide away to cancel"
    }

    func available(_ live: ChatLive, composer: ChatComposer) -> Bool {
        run == nil && ChatScreen.micOff(values: live.values, actions: live.actions) == nil
            && composer.ordinaryText(chat: live.values.chatID, hasFiles: false) == ""
    }

    /// The tap recognizer and the system long press are mutually exclusive.
    /// A tap retains the ordinary Done and Cancel controls without a release token.
    func start(_ shown: Target?, current: @escaping @MainActor () -> Target?, live: ChatLive,
               composer: Binding<ChatComposer>, held: Bool, drafts: PhoneChatDrafts? = nil,
               visit: PhoneChatDrafts.Visit? = nil) -> UUID? {
        let key = live.values.chatID
        guard current() == shown, run == nil, ChatScreen.micOff(values: live.values, actions: live.actions) == nil,
              let dictation = live.actions.dictation else { return nil }
        if let visit {
            let route = visit.files.route
            guard drafts != nil, route.chatID == key, route.recordID == live.values.recordID,
                  route.workspaceID == live.values.workspace.id else { return nil }
        }
        let field = ChatComposer.dictationTarget(chat: key, in: composer)
        @MainActor func begin(_ actions: ChatActions) {
            @MainActor func start(_ target: DictationTarget) {
                composer.wrappedValue.dictationStarted(chat: key)
                var checked = actions
                if let visit {
                    checked.dictationHost = { [weak drafts, connect = actions.dictationHost] in
                        guard drafts?.isEditing(visit) == true else { return nil }
                        return connect()
                    }
                }
                ChatScreen.dictate(values: live.values, actions: checked, target: target)
                active = dictation
                dictation.onIdle { [weak self] in self?.active = nil }
            }
            if let drafts, let visit {
                drafts.dictate(visit, on: dictation, field: field, start: start)
            } else {
                start(field)
            }
        }
        guard held else {
            begin(live.actions)
            return nil
        }
        guard let shown, shown.chat.ref.chatID == key, available(live, composer: composer.wrappedValue),
              ObjectIdentifier(dictation) == shown.mic, visit == nil || visit?.id == shown.editor,
              let host = live.actions.dictationHost(), ObjectIdentifier(host) == shown.chat.connection else { return nil }

        let started = Run(target: shown, dictation: dictation)
        run = started
        let id = started.id
        var actions = live.actions
        actions.dictationHost = { [weak self] in
            // Permission may arrive after a release, a chat switch or a reconnect.
            guard self?.run?.id == id, current() == shown else { return nil }
            return host
        }
        begin(actions)
        dictation.onIdle { [weak self] in
            if self?.run?.id == id { self?.run = nil }
        }
        return run?.id
    }

    func move(_ id: UUID, by motion: CGSize) {
        guard run?.id == id else { return }
        let away = hypot(motion.width, motion.height) >= PhoneTheme.Metric.tap
        if run?.cancelling != away { run?.cancelling = away }
    }

    func release(_ id: UUID, interrupted: Bool = false) {
        guard let current = run, current.id == id else { return }
        run = nil
        guard current.dictation.phase == .starting || current.dictation.phase == .listening else { return }
        if current.cancelling && !interrupted { current.dictation.cancel() }
        else { current.dictation.finish() }
    }
}

#if os(iOS)
/// The composer replaces the button row with the meter on start. Keep the
/// recognizers above both rows so the same touch also owns the release.
struct PhoneHoldMic: UIViewRepresentable {
    let hold: PhoneHoldDictation
    let start: @MainActor (Bool) -> UUID?

    func makeUIView(context: Context) -> Surface { Surface(hold: hold, start: start) }
    func updateUIView(_ view: Surface, context: Context) { view.start = start }
    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.start = { _ in nil }
        view.interrupt()
    }

    final class Surface: UIView {
        let hold: PhoneHoldDictation
        var start: @MainActor (Bool) -> UUID?
        private var token: UUID?
        private var origin = CGPoint.zero

        init(hold: PhoneHoldDictation, start: @escaping @MainActor (Bool) -> UUID?) {
            self.hold = hold
            self.start = start
            super.init(frame: .zero)
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.require(toFail: press)
            addGestureRecognizer(press)
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { nil }

        @objc private func tapped() {
            if window?.isKeyWindow == true, token == nil { _ = start(false) }
        }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            let point = press.location(in: window)
            switch press.state {
            case .began:
                guard window?.isKeyWindow == true, token == nil else { return }
                origin = point
                token = start(true)
            case .changed, .ended:
                guard let token else { return }
                hold.move(token, by: CGSize(width: point.x - origin.x, height: point.y - origin.y))
                if press.state == .ended {
                    self.token = nil
                    hold.release(token)
                }
            case .failed, .cancelled: interrupt()
            default: break
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { interrupt() }
        }

        func interrupt() {
            guard let token else { return }
            self.token = nil
            hold.release(token, interrupted: true)
        }
    }
}
#endif
