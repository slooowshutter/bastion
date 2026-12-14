import AVFoundation
import BastionKit
import Foundation
import os
import QuartzCore

@MainActor protocol MacTalkSound: AnyObject {
    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws
    func finishListening() throws
    func play(_ pcm: Data) throws
    func flush()
    func stop()
}

enum MacTalkAudioError: Error {
    case unavailable, invalidPCM, stopped
}

/// One Talk part. Releasing the key tears down the whole duplex engine, including
/// its voice-processing input. A speaker-only engine can finish the reply.
@MainActor final class MacTalkAudio: MacTalkSound {
    private var graph: Graph?
    private var queue = MacTalkAudioQueue()
    private var failure: (@MainActor () -> Void)?
    private var warned = false
    private var stopped = false

    isolated deinit { stop() }

    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws {
        guard !stopped else { throw MacTalkAudioError.stopped }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            stop()
            throw MacTalkAudioError.unavailable
        }
        failure = failed
        try replaceGraph(input: send)
    }

    func finishListening() throws {
        guard graph?.input != nil else { return }
        try replaceGraph(input: nil)
    }

    private func replaceGraph(input: (@Sendable (Data) -> Void)?) throws {
        do {
            if let previous = graph {
                graph = nil
                try queue.resume(after: previous.close())
            }
            let next = Graph()
            graph = next
            let id = next.id
            try next.start(input: input) { [weak self] in
                Task { @MainActor in
                    guard let self, self.graph?.id == id else { return }
                    let failed = self.failure
                    self.stop()
                    failed?()
                }
            }
            for piece in queue.pending { schedule(piece, on: next) }
        } catch {
            stop()
            throw error
        }
    }

    func play(_ pcm: Data) throws {
        guard let graph, graph.engine.isRunning else { throw MacTalkAudioError.stopped }
        guard let piece = try queue.append(pcm, at: graph.cursor) else {
            if !warned {
                warned = true
                Logger(subsystem: "com.marclamy.bastion", category: "talk").warning("Talk playback queue full. Dropping new audio.")
            }
            return
        }
        schedule(piece, on: graph)
    }

    private func schedule(_ piece: MacTalkAudioQueue.Piece, on graph: Graph) {
        let id = piece.id
        graph.player.scheduleBuffer(piece.buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in self?.queue.completed(id) }
        }
        if !graph.player.isPlaying { graph.player.play() }
    }

    func flush() {
        queue.clear()
        graph?.player.stop()
    }

    func stop() {
        stopped = true
        failure = nil
        queue.clear()
        let previous = graph
        graph = nil
        _ = previous?.close()
    }
}

@MainActor private final class Graph {
    let id = UUID()
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    private(set) var input: MacTalkAudioInput?
    private var observer: NSObjectProtocol?

    var cursor: AVAudioFramePosition {
        guard player.isPlaying, let rendered = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: rendered), time.isSampleTimeValid else { return 0 }
        return max(0, time.sampleTime)
    }

    func start(input send: (@Sendable (Data) -> Void)?, failed: @escaping @Sendable () -> Void) throws {
        if let send {
            let node = engine.inputNode
            try node.setVoiceProcessingEnabled(true)
            let hardware = node.outputFormat(forBus: 0)
            guard node.isVoiceProcessingEnabled, !node.isVoiceProcessingBypassed, hardware.channelCount > 0, hardware.sampleRate > 0,
                  let frames = AVAudioFrameCount(exactly: (hardware.sampleRate / 10).rounded(.up)),
                  let converter = MicConverter(from: hardware, rate: Limits.talkSampleHz) else {
                throw MacTalkAudioError.unavailable
            }
            let input = MacTalkAudioInput(send: send, failed: failed)
            self.input = input
            let start = AVAudioTime.hostTime(forSeconds: CACurrentMediaTime())
            node.installTap(onBus: 0, bufferSize: frames, format: hardware) { @Sendable buffer, time in
                guard time.isHostTimeValid else { input.receive(nil); return }
                guard time.hostTime >= start else { return }
                input.receive(converter.convert(buffer))
            }
        }
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.channelCount > 0, output.sampleRate > 0 else { throw MacTalkAudioError.unavailable }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: try MacTalkAudioQueue.format())
        engine.prepare()
        try engine.start()
        guard engine.isRunning else { throw MacTalkAudioError.unavailable }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [input] _ in
            input?.close()
            failed()
        }
    }

    func close() -> AVAudioFramePosition {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let input {
            input.close()
            self.input = nil
            engine.inputNode.removeTap(onBus: 0)
        }
        let rendered = player.engine == nil ? 0 : cursor
        if player.engine != nil { player.stop() }
        engine.stop()
        return rendered
    }
}

/// The audio callback may finish a conversion after the key was released.
/// Serialize only the final check and nonblocking handoff to TalkLink.
final class MacTalkAudioInput: Sendable {
    private let send: OSAllocatedUnfairLock<(@Sendable (Data) -> Void)?>
    private let failed: @Sendable () -> Void

    init(send: @escaping @Sendable (Data) -> Void, failed: @escaping @Sendable () -> Void) {
        self.send = OSAllocatedUnfairLock(initialState: send)
        self.failed = failed
    }

    func close() { send.withLock { $0 = nil } }

    func receive(_ pcm: Data?) {
        let invalid = send.withLock { callback in
            guard let deliver = callback else { return false }
            guard let pcm, !pcm.isEmpty, pcm.count.isMultiple(of: MemoryLayout<Int16>.size),
                  pcm.count <= Limits.talkAudioMaxBytes else {
                callback = nil
                return true
            }
            deliver(pcm)
            return false
        }
        if invalid { failed() }
    }
}
