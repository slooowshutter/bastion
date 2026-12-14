import AppKit
import BastionKit
import Foundation
import Observation

@MainActor @Observable
final class MacTalkSession {
    enum Phase { case idle, connecting, listening, waiting }

    private(set) var phase: Phase = .idle
    private(set) var conversation = false
    private(set) var holding = false
    private(set) var message: String?
    private(set) var lines: [BNTalkLine] = []

    private static let unavailable = "Talk disconnected. Check the selected Mac and start again."
    private static let busy = "Finish dictation before starting Talk."
    private static let audioFailed = "Talk stopped. Check the microphone and speakers."

    private let permission: @MainActor () async -> Bool
    private let dictating: @MainActor () -> Bool
    private let makeSound: @MainActor () -> any MacTalkSound
    private let open: @MainActor (LiveMachineTarget, String, Int) async throws -> TalkLink
    private let waitForTail: @MainActor () async throws -> Void

    private(set) var startedAt: ContinuousClock.Instant?
    private(set) var meter: DictationMeter?

    struct Receipt: Equatable {
        fileprivate let target: LiveMachineTarget
        fileprivate let generation: Int
        fileprivate let talk: String
        fileprivate let idea: String
    }

    @ObservationIgnored private var pendingIdea: Receipt?
    private(set) var receipt: Receipt?

    struct MicrophoneAction: Equatable {
        fileprivate let talk: String
        fileprivate let tap: Int
        let mute: Bool
    }

    var microphoneAction: MicrophoneAction? {
        guard conversation, phase == .listening || phase == .waiting, let talkID else { return nil }
        return MicrophoneAction(talk: talkID, tap: tap, mute: phase == .listening)
    }

    @ObservationIgnored private var talkID: String?
    @ObservationIgnored private var target: LiveMachineTarget?
    @ObservationIgnored private var current: (@MainActor () -> Bool)?
    @ObservationIgnored private var generation: Int?
    @ObservationIgnored private var link: TalkLink?
    @ObservationIgnored private var sound: (any MacTalkSound)?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var tap = 0
    @ObservationIgnored private var input: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var capture: Task<Void, Never>?

    private static func subscribe(_ target: LiveMachineTarget, _ id: String, _ generation: Int) async throws -> TalkLink {
        try await target.connection.talk(id, generation: generation, expectedHostID: target.welcome)
    }

    init(
        permission: @escaping @MainActor () async -> Bool = { await ChatMic.askForTheMic() },
        dictating: @escaping @MainActor () -> Bool = { ChatMic.app.isRunning },
        makeSound: @escaping @MainActor () -> any MacTalkSound = { MacTalkAudio() },
        open: @escaping @MainActor (LiveMachineTarget, String, Int) async throws -> TalkLink = MacTalkSession.subscribe,
        waitForTail: @escaping @MainActor () async throws -> Void = {
            try await Task.sleep(for: .milliseconds(Limits.talkHoldTailMs))
        }
    ) {
        self.permission = permission
        self.dictating = dictating
        self.makeSound = makeSound
        self.open = open
        self.waitForTail = waitForTail
    }

    isolated deinit { close() }

    func toggle(on target: LiveMachineTarget, current: @escaping @MainActor () -> Bool) {
        guard phase == .idle else { stopAction(); return }
        start(on: target, current: current, conversation: true)
    }

    func press(on target: LiveMachineTarget, current: @escaping @MainActor () -> Bool) {
        guard let id = talkID else {
            start(on: target, current: current, conversation: false)
            return
        }
        guard self.target == target, current() else { close(); return }
        guard valid(id), !holding, !(conversation && phase == .waiting) else { return }
        tail?.cancel()
        tail = nil
        holding = true
        sound?.flush()
        if phase == .waiting { listen(id) }
    }

    func release() {
        guard holding, let id = talkID, valid(id) else { return }
        holding = false
        guard !conversation else { return }
        tail = Task { [weak self, waitForTail] in
            do {
                try await waitForTail()
            } catch {
                if !Task.isCancelled { self?.end(id, Self.audioFailed) }
                return
            }
            guard !Task.isCancelled, let self, self.valid(id), !self.holding else { return }
            self.tail = nil
            // A late permission or reset must never turn on a released microphone.
            guard self.phase == .listening, let sound = self.sound else { self.close(); return }
            self.silence(id, sound: sound)
        }
    }

    /// A retained Unmute control cannot reopen the mic in a later conversation or tap.
    func perform(_ action: MicrophoneAction) {
        guard action == microphoneAction, valid(action.talk), let sound, let target, let generation else { return }
        if action.mute {
            holding = false
            silence(action.talk, sound: sound)
            return
        }
        Task { [weak self] in
            let live = await target.connection.chatActionGeneration
            guard let self, action == self.microphoneAction, self.valid(action.talk) else { return }
            guard live == generation else { self.end(action.talk, Self.unavailable); return }
            self.listen(action.talk)
        }
    }

    private func silence(_ id: String, sound: any MacTalkSound) {
        stopCapture()
        do {
            try sound.finishListening()
            if valid(id) { phase = .waiting }
        } catch {
            end(id, Self.audioFailed)
        }
    }

    var stopAction: @MainActor () -> Void {
        { [weak self, talkID] in
            if let talkID { self?.finish(talkID) }
        }
    }

    // Unsubscribing is final. No further save or end event is owed to this client.
    private func finish(_ id: String) {
        guard valid(id) else { return }
        let saved = pendingIdea
        close()
        receipt = saved
        message = "Talk ended."
    }

    func openIdea(_ shown: Receipt, on target: LiveMachineTarget,
                  current: () -> Bool, reveal: (DashboardRowKey) -> Void) async {
        guard !Task.isCancelled, receipt == shown, shown.target == target, current() else { return }
        let live = await target.connection.chatActionGeneration
        guard !Task.isCancelled, receipt == shown, current() else { return }
        receipt = nil
        guard live == shown.generation else { message = Self.unavailable; return }
        reveal(DashboardRowKey(hostID: target.record.id, id: shown.idea))
    }

    func close() {
        pendingIdea = nil
        receipt = nil
        startedAt = nil
        talkID = nil
        target = nil
        current = nil
        generation = nil
        reader?.cancel()
        reader = nil
        tail?.cancel()
        tail = nil
        stopCapture()
        link?.stop()
        link = nil
        sound?.stop()
        sound = nil
        lines = []
        message = nil
        conversation = false
        holding = false
        phase = .idle
    }

    private func end(_ id: String, _ reason: String) {
        guard talkID == id else { return }
        close()
        message = reason
    }

    private func valid(_ id: String) -> Bool {
        guard talkID == id else { return false }
        guard current?() == true else { close(); return false }
        guard !dictating() else { end(id, Self.busy); return false }
        return true
    }

    private func start(on target: LiveMachineTarget, current: @escaping @MainActor () -> Bool, conversation: Bool) {
        receipt = nil
        message = nil
        guard current() else { return }
        let id = BastionID.make()
        let busy = withObservationTracking {
            dictating()
        } onChange: { [weak self] in
            Task { @MainActor in self?.end(id, Self.busy) }
        }
        guard !busy else { message = Self.busy; return }
        self.target = target
        self.current = current
        talkID = id
        self.conversation = conversation
        holding = !conversation
        phase = .connecting
        reader = Task { [weak self, permission, open] in
            guard self?.valid(id) == true else { return }
            let generation = await target.connection.chatActionGeneration
            guard self?.valid(id) == true else { return }
            guard let generation else { self?.end(id, Self.unavailable); return }
            let granted = await permission()
            guard self?.valid(id) == true else { return }
            guard granted else { self?.end(id, ChatMic.denied); return }

            let link: TalkLink
            do {
                link = try await open(target, id, generation)
            } catch {
                if self?.valid(id) == true { self?.end(id, Self.unavailable) }
                return
            }
            guard self?.valid(id) == true else { link.stop(); return }
            self?.generation = generation
            self?.link = link
            for await event in link.events {
                guard self?.valid(id) == true else { return }
                let live = await target.connection.chatActionGeneration
                guard let self, self.valid(id) else { return }
                guard live == generation else { self.end(id, Self.unavailable); return }
                self.receive(event, id)
            }
            if self?.valid(id) == true { self?.end(id, Self.unavailable) }
        }
    }

    private func receive(_ event: TalkStreamEvent, _ id: String) {
        switch event {
        case .reset(let reset):
            guard phase == .connecting, reset.talkID == id, reset.part == 1, !reset.conversationID.isEmpty else {
                end(id, Self.unavailable)
                return
            }
            startedAt = .now
            sound = makeSound()
            listen(id)
        case .lost:
            end(id, Self.unavailable)
        case .failed:
            end(id, "Couldn’t start Talk. Check Voice and Vault on the selected Mac.")
        case .event(let event):
            guard let sound else { end(id, Self.unavailable); return }
            switch event {
            case .audio(let pcm):
                guard !holding else { return }
                do {
                    try sound.play(pcm)
                } catch {
                    end(id, Self.audioFailed)
                }
            case .interruption:
                sound.flush()
            case .line(let line):
                guard line.part == 1, line.seq > 0, line.seq <= Limits.talkLinesMax,
                      line.who == "owner" || line.who == "agent", line.text.utf8.count <= Limits.talkLineMaxBytes,
                      !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { end(id, Self.unavailable); return }
                if let index = lines.firstIndex(where: { $0.seq == line.seq }) {
                    guard line.who == "agent", lines[index].who == line.who else { end(id, Self.unavailable); return }
                    lines[index] = line
                } else {
                    lines.insert(line, at: lines.firstIndex { $0.seq > line.seq } ?? lines.endIndex)
                }
            case .ideaSaved(let idea):
                guard let target, let generation, idea.source == "voice", BastionID.isValid(idea.ideaID),
                      idea.talkID.utf8.elementsEqual(id.utf8), idea.title.utf8.count <= Limits.ideaTitleMaxBytes,
                      !idea.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                pendingIdea = Receipt(target: target, generation: generation, talk: id, idea: idea.ideaID)
            case .ended(let ended):
                switch ended.reason {
                case .agent, .stopped: finish(id)
                case .replaced: end(id, "Another Talk started on this Mac.")
                case .failed: end(id, "Talk failed. Check Voice and Vault on the selected Mac.")
                default: end(id, Self.unavailable)
                }
            }
        }
    }

    private func listen(_ id: String) {
        guard valid(id), let sound, let link, let target, let generation else { return }
        // A retired audio tap can finish converting after the next press.
        // Each tap owns a bounded queue and must still be visible before sending.
        tap += 1
        let mine = tap
        // Updating the tap’s own view keeps audio samples out of SwiftUI observation.
        let meter = DictationMeter()
        let (pieces, sender) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(Limits.talkAudioQueue))
        input = sender
        capture = Task { [weak self] in
            for await pcm in pieces {
                guard !Task.isCancelled, self?.valid(id) == true else { return }
                let live = await target.connection.chatActionGeneration
                guard !Task.isCancelled, let self, self.tap == mine, self.valid(id), self.phase == .listening else { return }
                guard live == generation else { self.end(id, Self.unavailable); return }
                guard !pcm.isEmpty, pcm.count.isMultiple(of: MemoryLayout<Int16>.size), pcm.count <= Limits.talkAudioMaxBytes else {
                    self.end(id, Self.audioFailed)
                    return
                }
                meter.level = Dictation.level(of: pcm)
                link.send(pcm)
            }
        }
        do {
            try sound.listen(send: { sender.yield($0) }, failed: { [weak self] in
                guard let self, self.tap == mine else { return }
                self.end(id, Self.audioFailed)
            })
            if valid(id) {
                self.meter = meter
                phase = .listening
            }
        } catch {
            end(id, Self.audioFailed)
        }
    }

    private func stopCapture() {
        meter?.level = 0
        meter?.isHidden = true
        meter = nil
        input?.finish()
        input = nil
        capture?.cancel()
        capture = nil
    }
}
