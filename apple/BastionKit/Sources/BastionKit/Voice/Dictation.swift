import Foundation
import Observation

// Part 28 (CONTRACTS-28.md 4.2). What the Mac app and the iPhone app share
// of the mic of a composer: the words in the text (`DictationDraft`) and the
// run of one dictation (`Dictation`). The mic itself is each app's.

/// The words of one dictation in the text of a composer. The words go at
/// the end, after a space: `partial` words as a tail that changes, `owner`
/// words that stay. A tail that the owner changed stays as it is.
public struct DictationDraft: Equatable, Sendable {
    /// The text at the tap: ✕ gives it back.
    public let base: String
    /// The text that this draft wrote last.
    public private(set) var shown: String
    /// The partial words at the end of `shown`, with their space.
    public private(set) var tail = ""
    /// The `seq` of `tail`.
    private var tailSeq: UInt32 = 0

    public init(base: String) {
        self.base = base
        shown = base
    }

    /// The text after one line of words; `current` is the text now.
    public mutating func heard(_ words: String, final: Bool, seq: UInt32, in current: String) -> String {
        var text = current
        // A partial line of another phrase leaves the tail where it is.
        if !tail.isEmpty, tailSeq == seq, text.hasSuffix(tail) { text.removeLast(tail.count) }
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let piece = words.isEmpty ? "" : Self.space(after: text) + words
        text += piece
        tail = final ? "" : piece
        tailSeq = seq
        shown = text
        return text
    }

    /// ✕: the text at the tap when the owner typed nothing since; else
    /// `current` without the tail.
    public func cancelled(in current: String) -> String {
        if current == shown { return base }
        if !tail.isEmpty, current.hasSuffix(tail) { return String(current.dropLast(tail.count)) }
        return current
    }

    /// A space between the text and the words, when the text does not end with one.
    static func space(after text: String) -> String {
        guard let last = text.last else { return "" }
        return last.isWhitespace ? "" : " "
    }
}

/// Where one dictation stands.
public enum DictationPhase: Equatable, Sendable {
    case idle
    /// The mic runs; the host opens its speech to text.
    case starting
    /// The host listens.
    case listening
    /// ✓: the mic stopped, the last words are on their way.
    case finishing
}

/// The mic of a dictation: on the phone the sound of a talk, on the Mac its
/// mic. Both give 16 kHz 16-bit mono PCM, little endian, 100 ms a piece.
@MainActor
public protocol DictationMic: AnyObject {
    /// Starts the mic. Each piece goes to `chunk`, on the audio thread.
    /// `ended` when the system ends the sound: a call (nil, kept as ✓) or a
    /// failure (its line for the owner).
    func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws
    func stop()
}

/// The text field that a dictation writes in.
public struct DictationTarget {
    /// The text of the field now.
    public var read: @MainActor () -> String
    /// Puts a new text in the field.
    public var write: @MainActor (String) -> Void

    public init(read: @escaping @MainActor () -> String, write: @escaping @MainActor (String) -> Void) {
        self.read = read
        self.write = write
    }
}

/// One dictation at a time, for the app: the mic, the `dictate:` stream,
/// and the words in the field where the tap was.
@MainActor
@Observable
public final class Dictation {
    public private(set) var phase = DictationPhase.idle
    /// The field of the dictation that runs, as its composer names it (a chat).
    public private(set) var key: String?
    /// The level of the mic now, from 0 to 1.
    public private(set) var level: Float = 0
    /// When the mic started.
    public private(set) var startedAt: Date?
    /// Why the last dictation ended before its words came, for the owner,
    /// with the field it was for.
    public private(set) var failure: (key: String, text: String)?

    @ObservationIgnored private let permission: @MainActor () async -> Bool
    @ObservationIgnored private let denied: String
    @ObservationIgnored private let makeMic: @MainActor () -> any DictationMic
    @ObservationIgnored private let endWait: TimeInterval
    @ObservationIgnored private var number = 0
    @ObservationIgnored private var mic: (any DictationMic)?
    @ObservationIgnored private var link: TalkLink?
    @ObservationIgnored private var target: DictationTarget?
    @ObservationIgnored private var draft = DictationDraft(base: "")
    @ObservationIgnored private var whenIdle: [@MainActor () -> Void] = []

    /// - `permission`: asks for the mic once; false when the owner refused,
    ///   and `denied` is then the line.
    /// - `makeMic`: the mic of one dictation.
    public init(
        permission: @escaping @MainActor () async -> Bool, denied: String, makeMic: @escaping @MainActor () -> any DictationMic,
        endWait: TimeInterval = Limits.dictationEndWait
    ) {
        self.permission = permission
        self.denied = denied
        self.makeMic = makeMic
        self.endWait = endWait
    }

    public var isRunning: Bool { phase != .idle }

    /// The failure of the field `key`, when its last dictation had one.
    public func failure(of key: String) -> String? {
        failure?.key == key ? failure?.text : nil
    }

    /// `action` runs once when no dictation runs: at once when none does.
    public func onIdle(_ action: @escaping @MainActor () -> Void) {
        if phase == .idle { action() } else { whenIdle.append(action) }
    }

    /// The tap of the mic: dictates into `target` on the stream that
    /// `connect` opens (nil: no connection). Nothing while one runs.
    public func start(key: String, target: DictationTarget, connect: @escaping @MainActor () -> Connection?) {
        guard phase == .idle else { return }
        number += 1
        let current = number
        self.key = key
        self.target = target
        failure = nil
        draft = DictationDraft(base: target.read())
        phase = .starting
        startedAt = Date()
        level = 0
        Task { await self.run(current, connect: connect) }
    }

    /// ✓: the mic stops, and the last words come.
    public func finish() {
        guard phase == .starting || phase == .listening else { return }
        // Before the stream opened (the question of the mic): nothing was heard.
        guard let link else { return end(number, failure: nil) }
        stopMic()
        phase = .finishing
        link.finish()
        let current = number
        let wait = endWait
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.end(current, failure: "The last words did not come.")
        }
    }

    /// ✕: everything stops, and the field goes back to its text at the tap.
    public func cancel() {
        guard phase != .idle else { return }
        if let target { target.write(draft.cancelled(in: target.read())) }
        end(number, failure: nil)
    }

    private func run(_ current: Int, connect: @MainActor () -> Connection?) async {
        guard await permission() else {
            end(current, failure: denied)
            return
        }
        guard current == number, phase == .starting else { return }
        guard let connection = connect() else {
            end(current, failure: "No connection to the host of this chat.")
            return
        }
        let link = await connection.dictate()
        guard current == number, phase == .starting else {
            link.stop()
            return
        }
        self.link = link
        let mic = makeMic()
        self.mic = mic
        do {
            try mic.start(
                chunk: Self.chunk(link.send) { [weak self] level in
                    Task { @MainActor in if self?.number == current, self?.mic != nil { self?.level = level } }
                },
                ended: { [weak self] line in
                    guard let self, current == self.number else { return }
                    if let line { self.end(current, failure: line) } else { self.finish() }
                })
        } catch {
            end(current, failure: "The microphone did not start.")
            return
        }
        for await event in link.events {
            received(event, current)
        }
        // The stream ended with no `ended`: the connection is gone.
        end(current, failure: "The connection to the host ended. The words until then are in the text.")
    }

    private func received(_ event: TalkStreamEvent, _ current: Int) {
        guard current == number, phase != .idle else { return }
        switch event {
        case .reset:
            if phase == .starting { phase = .listening }
        case .event(.line(let line)):
            guard let target else { return }
            target.write(draft.heard(line.text, final: line.who != "partial", seq: line.seq, in: target.read()))
        case .event(.ended(let ended)):
            end(current, failure: ended.message.isEmpty ? nil : ended.message)
        case .event:
            break
        case .failed(_, let message):
            end(current, failure: message.isEmpty ? "The host did not take the dictation." : message)
        case .lost:
            end(current, failure: "The connection to the host ended. The words until then are in the text.")
        }
    }

    /// Ends dictation `current` once: the mic and the stream stop.
    private func end(_ current: Int, failure line: String?) {
        guard current == number, phase != .idle else { return }
        stopMic()
        link?.stop()
        link = nil
        if let line, let key { failure = (key, line) }
        phase = .idle
        key = nil
        target = nil
        startedAt = nil
        level = 0
        let waiting = whenIdle
        whenIdle = []
        for action in waiting { action() }
    }

    private func stopMic() {
        mic?.stop()
        mic = nil
        level = 0
    }

    /// What the mic calls on its thread: the piece to the host, its level to the screen.
    nonisolated static func chunk(_ send: @escaping @Sendable (Data) -> Void, level: @escaping @Sendable (Float) -> Void) -> @Sendable (Data) -> Void {
        { pcm in
            send(pcm)
            level(Self.level(of: pcm))
        }
    }

    /// The level of a piece of 16-bit PCM: its loudness from -50 dB (0) to 0 dB (1).
    public nonisolated static func level(of pcm: Data) -> Float {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        var sum: Double = 0
        pcm.withUnsafeBytes { raw in
            for index in 0..<count {
                let sample = Double(Int16(bitPattern: UInt16(raw[2 * index]) | UInt16(raw[2 * index + 1]) << 8)) / 32_768
                sum += sample * sample
            }
        }
        let rms = (sum / Double(count)).squareRoot()
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return Float(min(max((decibels + 50) / 50, 0), 1))
    }
}
