import AVFoundation
import Foundation
import Observation
import PitwallKit
import os

// Card A1001 (CONTRACTS-10.md 5.3). One talk with the voice agent: Talk asks
// the host for a signed address (`start_voice`), opens it, and speaks
// ElevenLabs' Agents WebSocket protocol until Stop, the socket's close, a
// call or an error. The talk keeps its transcript, "Owner: …" and
// "Agent: …", and answers the agent's client tools.

let voiceLog = Logger(subsystem: "dev.pitwall.phone", category: "voice")

/// What the log of the voice code says of an error.
enum VoiceLog {
    /// Only the domain and the code of `error`. Never its description: the
    /// description of a `URLError` holds the address that failed, and for
    /// the socket that is the signed `wss://` address of the talk, which is
    /// a credential while it lives. No log of the voice code holds that
    /// address or its query.
    static func cause(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

/// Where a talk stands.
enum VoiceTalkPhase: Equatable, Sendable {
    /// No talk: the Talk button.
    case idle
    /// Talk was tapped: the host, the mic and the socket are on their way.
    case connecting
    /// The agent listens and speaks.
    case talking
}

/// How the last talk ended, when it was not Stop.
enum VoiceTalkEnd: Equatable, Sendable {
    /// The agent closed the talk (its time ran out, or a long silence).
    case closed
    /// A call, or another app that took the sound (5.5).
    case interrupted
    /// Anything else, in one line.
    case failed(String)

    /// The line under the Talk button.
    var text: String {
        switch self {
        case .closed: "The voice agent ended the talk."
        case .interrupted: "A call ended the talk. What was said is kept."
        case .failed(let reason): reason
        }
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// What a talk drives: the socket. The app gives `VoiceSocket`; tests record.
@MainActor
protocol VoiceLine: AnyObject {
    func send(_ message: VoiceClientMessage)
    /// The same, from the audio thread: the pieces of the mic.
    var sender: @Sendable (VoiceClientMessage) -> Void { get }
    func close()
}

@MainActor
@Observable
final class VoiceTalk {
    private(set) var phase = VoiceTalkPhase.idle
    /// The transcript of the talk on screen, or of the last one: one
    /// "Owner: …" or "Agent: …" line for each turn.
    private(set) var lines: [String] = []
    /// How the last talk ended, when it was not Stop.
    private(set) var end: VoiceTalkEnd?

    @ObservationIgnored let store: IdeasStore
    @ObservationIgnored private let hosts: @MainActor () -> [PhoneHost]
    @ObservationIgnored private let facts: @MainActor () -> [String: PhoneChatFacts]
    @ObservationIgnored private let permission: @MainActor () async -> Bool
    @ObservationIgnored private let makeLine: @MainActor (URL, VoiceTalk, Int) -> any VoiceLine
    @ObservationIgnored private let makeSound: @MainActor () -> any VoiceSound

    @ObservationIgnored private var number = 0
    @ObservationIgnored private var line: (any VoiceLine)?
    @ObservationIgnored private var sound: (any VoiceSound)?
    /// The speech of the agent up to this event was cut off: older audio
    /// that still comes is dropped.
    @ObservationIgnored private var interruptedAt = 0

    /// - `hosts`, `facts`: the phone's model, for `workspaces_status`.
    /// - `permission`: asks for the mic once; false when the owner refused.
    /// - `makeLine`: the socket of a signed address, which hands each text
    ///   frame and its end to the talk of that number.
    /// - `makeSound`: the sound of one talk.
    init(
        store: IdeasStore, hosts: @escaping @MainActor () -> [PhoneHost], facts: @escaping @MainActor () -> [String: PhoneChatFacts],
        permission: @escaping @MainActor () async -> Bool = VoiceTalk.microphonePermission,
        makeLine: @escaping @MainActor (URL, VoiceTalk, Int) -> any VoiceLine = { VoiceSocket(url: $0, talk: $1, number: $2) },
        makeSound: @escaping @MainActor () -> any VoiceSound = { VoiceAudio() }
    ) {
        self.store = store
        self.hosts = hosts
        self.facts = facts
        self.permission = permission
        self.makeLine = makeLine
        self.makeSound = makeSound
    }

    /// The transcript until now, one line for each turn.
    var transcript: String { lines.joined(separator: "\n") }

    /// Talk: the mic, `start_voice`, then the socket. Nothing while a talk runs.
    func start() {
        guard phase == .idle else { return }
        number += 1
        let current = number
        lines = []
        end = nil
        interruptedAt = 0
        phase = .connecting
        Task { await self.open(current) }
    }

    /// Stop: the socket closes, the sound stops; the transcript stays.
    /// The owner picked another step for the music: the talk that runs
    /// takes it at once; the next one reads it from the phone.
    func setMusic(_ music: MusicDuck) {
        sound?.setMusic(music)
    }

    func stop() {
        finish(number, nil)
    }

    private func open(_ current: Int) async {
        guard await permission() else {
            finish(current, .failed("Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone."))
            return
        }
        let url: URL
        do {
            url = try await signedAddress()
        } catch {
            voiceLog.error("start_voice failed: \(VoiceLog.cause(error), privacy: .public)")
            finish(current, .failed(IdeasStore.reason(error, host: store.hostName)))
            return
        }
        guard current == number, phase == .connecting else { return }
        let line = makeLine(url, self, current)
        self.line = line
        line.send(.initiation)
    }

    /// `start_voice` on the host of the ideas: its signed `wss://` address.
    private func signedAddress() async throws -> URL {
        guard store.host.isReady() else { throw IdeasError.notConnected(host: store.hostName) }
        let result = try await store.host.run(.startVoice(PWStartVoice()))
        switch result.result {
        case .voiceSession(let session)?:
            guard let url = URL(string: session.signedURL), url.scheme == "wss" else { throw IdeasError.unexpected }
            return url
        case .error(let error)?:
            throw IdeasError.refused(error.message)
        default:
            throw IdeasError.unexpected
        }
    }

    /// One text frame of the socket of talk `current`.
    func received(_ text: String, talk current: Int) {
        guard current == number, phase != .idle else { return }
        do {
            handle(try VoiceServerMessage.parse(text))
        } catch {
            // One bad frame does not end the talk.
            voiceLog.error("a frame of the voice agent was dropped: \(VoiceLog.cause(error), privacy: .public)")
        }
    }

    /// The socket of talk `current` ended: `nil` when it was closed by the
    /// agent with a normal close, else the reason.
    func closed(talk current: Int, reason: VoiceTalkEnd) {
        finish(current, reason)
    }

    func handle(_ message: VoiceServerMessage) {
        switch message {
        case .metadata(_, let output, let input):
            guard phase == .connecting, let line else { return }
            let sound = makeSound()
            self.sound = sound
            let current = number
            do {
                let send = line.sender
                try sound.start(
                    input: input, output: output, chunk: { send(.audio($0)) },
                    ended: { [weak self] reason in self?.finish(current, reason) })
                phase = .talking
            } catch {
                voiceLog.error("the sound of the talk did not start: \(VoiceLog.cause(error), privacy: .public)")
                finish(current, .failed("The microphone did not start: \(error)"))
            }
        case .audio(let eventID, let data):
            guard eventID == 0 || eventID > interruptedAt else { return }
            sound?.play(data)
        case .userTranscript(let text):
            add("Owner", text)
        case .agentResponse(let text):
            add("Agent", text)
        case .agentResponseCorrection(let original, let corrected):
            if let index = lines.lastIndex(of: "Agent: " + original.trimmingCharacters(in: .whitespacesAndNewlines)) {
                lines[index] = "Agent: " + corrected.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case .interruption(let eventID):
            interruptedAt = max(interruptedAt, eventID)
            sound?.flush()
        case .ping(let eventID):
            line?.send(.pong(eventID: eventID))
        case .clientToolCall(let call):
            let answer = VoiceTools.answer(call, store: store, transcript: transcript, hosts: hosts(), facts: facts(), now: Date())
            if call.expectsResponse {
                line?.send(.toolResult(callID: call.callID, result: answer.text, isError: answer.isError))
            }
        case .ignored:
            break
        }
    }

    private func add(_ who: String, _ text: String) {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        lines.append("\(who): \(said)")
    }

    /// Ends talk `current` once: the socket and the sound stop, the
    /// transcript stays. `reason` nil is Stop.
    private func finish(_ current: Int, _ reason: VoiceTalkEnd?) {
        guard current == number, phase != .idle else { return }
        phase = .idle
        end = reason
        let (line, sound) = (self.line, self.sound)
        self.line = nil
        self.sound = nil
        line?.close()
        sound?.stop()
    }

    /// The permission of the mic: asked once, then the answer of Settings.
    static func microphonePermission() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        false
        #endif
    }
}

/// The socket of one talk, on `URLSessionWebSocketTask`.
@MainActor
final class VoiceSocket: VoiceLine {
    private let task: URLSessionWebSocketTask
    private weak var talk: VoiceTalk?
    private let number: Int
    private var closing = false
    let sender: @Sendable (VoiceClientMessage) -> Void

    init(url: URL, talk: VoiceTalk, number: Int) {
        let task = URLSession.shared.webSocketTask(with: url)
        self.task = task
        self.talk = talk
        self.number = number
        sender = { message in
            task.send(.string(message.json)) { error in
                if let error { voiceLog.error("a message to the voice agent was not sent: \(VoiceLog.cause(error), privacy: .public)") }
            }
        }
        task.resume()
        Task { await self.read() }
    }

    func send(_ message: VoiceClientMessage) {
        sender(message)
    }

    func close() {
        closing = true
        task.cancel(with: .normalClosure, reason: nil)
    }

    private func read() async {
        while true {
            do {
                switch try await task.receive() {
                case .string(let text): talk?.received(text, talk: number)
                case .data(let data): talk?.received(String(decoding: data, as: UTF8.self), talk: number)
                @unknown default: break
                }
            } catch {
                guard !closing else { return }
                let reason = Self.reason(code: task.closeCode, text: task.closeReason, error: error)
                voiceLog.notice("the socket of the voice agent ended: \(VoiceLog.cause(error), privacy: .public)")
                talk?.closed(talk: number, reason: reason)
                return
            }
        }
    }

    /// The end of the socket in one line: a normal close of the agent, its
    /// own reason, or a lost connection.
    static func reason(code: URLSessionWebSocketTask.CloseCode, text: Data?, error: any Error) -> VoiceTalkEnd {
        switch code {
        case .normalClosure, .goingAway: return .closed
        case .invalid:
            return .failed("The connection to the voice agent was lost.")
        default:
            let said = text.map { String(decoding: $0, as: UTF8.self) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .failed("The voice agent closed the talk" + (said.isEmpty ? " (code \(code.rawValue))." : ": \(said)"))
        }
    }
}
