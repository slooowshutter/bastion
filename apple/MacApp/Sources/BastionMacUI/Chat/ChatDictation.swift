import AVFoundation
import AppKit
import BastionKit
import Observation

// Part 28 (CONTRACTS-28.md 4.1, 4.2, 4.4). The mic of every chat composer of
// the Mac app: the dictation of Bastion, on the host of the chat, in place
// of the dictation of macOS. One `Dictation` for the whole app; its words go
// to the draft of the chat where the tap was, also when the owner looks at
// another chat meanwhile.

/// What a chat controller keeps of the mic of its composers.
@MainActor
final class ChatMic {
    /// The one dictation of the app. A test gives its own.
    var dictation: Dictation
    /// The chat that this controller dictates into: another controller (the
    /// tour's) may run the same dictation for a chat of its own.
    var chat: ShownChat?
    /// Why the last dictation of a chat ended early, by chat ID, until the
    /// owner edits its text or dictates again.
    var errors: [String: String] = [:]
    var watches = false

    init() {
        dictation = Self.app
    }

    /// The line when the owner refused the microphone to the app.
    static let denied = "Bastion needs the microphone: System Settings, Privacy & Security, Microphone."

    /// The app's dictation: the mic of this Mac. Made with the first chat
    /// controller; it asks for the mic only at the first tap.
    static var app: Dictation {
        if let made = madeApp { return made }
        let made = Dictation(permission: { await askForTheMic() }, denied: denied, makeMic: { MicCapture() })
        madeApp = made
        return made
    }
    private static var madeApp: Dictation?

    /// macOS asks the owner the first time (`NSMicrophoneUsageDescription`)
    /// and keeps the answer: later taps get it at once.
    nonisolated static func askForTheMic() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

extension ChatController {
    /// The dictation bar of a chat's composer: while the dictation of this
    /// controller writes into it.
    func dictationLook(of chatID: String) -> ComposerDictation? {
        let dictation = mic.dictation
        guard mic.chat?.chatID == chatID, dictation.key == chatID, dictation.isRunning else { return nil }
        return ComposerDictation(isFinishing: dictation.phase == .finishing, startedAt: dictation.startedAt ?? now(), level: dictation.level)
    }

    /// True while the mic listens for `chat` (not after ✓).
    func dictates(_ chat: ShownChat) -> Bool {
        dictationLook(of: chat.chatID).map { !$0.isFinishing } ?? false
    }

    /// The mic of a composer: a dictation into its chat, on the host of
    /// that chat. One that runs for another chat ends first, as ✓ does.
    func startDictation(in slot: ChatPaneSlot) {
        let chat = slot.chat
        let dictation = mic.dictation
        guard !(dictation.isRunning && dictation.key == chat.chatID) else { return }
        watchDictation()
        if mic.errors.removeValue(forKey: chat.chatID) != nil { showDictation() }
        if dictation.isRunning { dictation.finish() }
        dictation.onIdle { [weak self] in
            // The owner may have left the chat while the last one ended.
            guard let self, self.slots[chat.chatID]?.chat == chat, self.shown == chat else { return }
            self.mic.chat = chat
            dictation.start(key: chat.chatID, target: self.dictationTarget(of: chat)) { [weak self] in self?.connection(chat.hostID) }
            dictation.onIdle { [weak self] in self?.dictationEnded(chat) }
            self.showDictation()
        }
    }

    /// ✓, Send or Return of the composer of `chat` while its mic listens.
    func finishDictation(of chat: ShownChat) {
        guard dictationLook(of: chat.chatID) != nil else { return }
        mic.dictation.finish()
    }

    /// ✕ or Escape of the composer of `chat`.
    func cancelDictation(of chat: ShownChat) {
        guard dictationLook(of: chat.chatID) != nil else { return }
        mic.dictation.cancel()
    }

    /// The draft of `chat`, as the dictation reads and writes it: the text
    /// of its composer while it has a pane, its kept draft always. So the
    /// words land in that chat when another one is in front.
    func dictationTarget(of chat: ShownChat) -> DictationTarget {
        DictationTarget(
            read: { [weak self] in self?.draft(of: chat.chatID) ?? "" },
            write: { [weak self] text in self?.writeDictated(text, into: chat) })
    }

    private func writeDictated(_ text: String, into chat: ShownChat) {
        setDraft(text, of: chat.chatID)
        guard let slot = slots[chat.chatID], slot.chat == chat else { return }
        var composer = slot.pane.composer.model
        composer.draft = text
        slot.pane.composer.model = composer
        // The box grows with its text.
        slot.pane.needsLayout = true
    }

    /// A dictation of this controller ended: why, under its text, when it ended early.
    private func dictationEnded(_ chat: ShownChat) {
        if mic.chat == chat { mic.chat = nil }
        if let line = mic.dictation.failure(of: chat.chatID) { mic.errors[chat.chatID] = line }
        showDictation()
    }

    /// Card rule 4.2: another chat in front, or the pane of the chat gone,
    /// ends the dictation as ✓ does; its words still go to its chat.
    func finishDictationOutOfFront() {
        guard let chat = mic.chat, dictates(chat) else { return }
        if shown != chat || slots[chat.chatID]?.chat != chat { mic.dictation.finish() }
    }

    /// The dictation bar and the line under the text of each composer, as
    /// the dictation stands now. The level alone moves only the bars.
    func showDictation() {
        for slot in slots.values {
            let pane = slot.pane
            var composer = pane.composer.model
            composer.dictation = dictationLook(of: slot.chat.chatID)
            composer.dictationError = mic.errors[slot.chat.chatID]
            guard composer != pane.composer.model else { continue }
            let resizes = (composer.dictation == nil) != (pane.composer.model.dictation == nil) || composer.dictationError != pane.composer.model.dictationError
            pane.composer.model = composer
            if resizes { pane.needsLayout = true }
        }
    }

    /// Follows the dictation: each change of its phase, its level or its
    /// chat draws the composers again, once, on the main actor.
    func watchDictation() {
        guard !mic.watches else { return }
        mic.watches = true
        followDictation()
    }

    private func followDictation() {
        let dictation = mic.dictation
        withObservationTracking {
            _ = dictation.phase
            _ = dictation.level
            _ = dictation.key
            _ = dictation.startedAt
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.showDictation()
                self.followDictation()
            }
        }
    }

    /// Escape of the window while the mic of the chat in front listens, the
    /// keyboard in its pane or nowhere: ✕. True: the key was used.
    func dictationKey(_ event: NSEvent, in front: ChatPaneSlot) -> Bool {
        guard event.keyCode == 53 else { return false }
        let responder = front.pane.window?.firstResponder
        guard responder == nil || responder === front.pane.window || paneHasKeyboard(front.chat) else { return false }
        if let text = front.pane.composerText, text.hasMarkedText() { return false }
        cancelDictation(of: front.chat)
        return true
    }
}
