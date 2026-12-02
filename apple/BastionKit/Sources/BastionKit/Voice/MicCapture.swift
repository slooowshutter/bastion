@preconcurrency import AVFoundation
import Foundation
import os

// Part 28 (CONTRACTS-28.md 4.4). The mic as the host takes it: 16 kHz 16-bit
// mono PCM, 100 ms a piece. `MicConverter` is the phone's of a talk (card
// A1001), moved here so that the Mac uses the same one. `MicCapture` is the
// Mac's mic of a dictation; the phone uses the sound of a talk.

private let micLog = Logger(subsystem: "com.marclamy.bastion", category: "mic")

/// The converter of the mic. Only the audio thread of the tap uses it.
public final class MicConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let ulaw: Bool

    /// From the format of the hardware to 16-bit mono PCM at `rate`, or
    /// μ-law at 8 kHz with `ulaw`. Nil when no converter goes there.
    public init?(from hardware: AVAudioFormat, rate: Int, ulaw: Bool = false) {
        guard
            let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: hardware, to: target)
        else { return nil }
        converter.downmix = true
        self.converter = converter
        self.target = target
        self.ulaw = ulaw
    }

    /// One buffer of the hardware as 16-bit mono PCM at the rate (little
    /// endian, as the device stores it), or μ-law.
    public func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let given = Given(buffer)
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            guard let buffer = given.take() else {
                state.pointee = .noDataNow
                return nil
            }
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0, let channel = out.int16ChannelData else { return nil }
        let count = Int(out.frameLength)
        if ulaw {
            return Data((0..<count).map { MicConverter.ulaw(channel[0][$0]) })
        }
        return Data(bytes: channel[0], count: count * 2)
    }

    /// One 16-bit sample as μ-law (ITU-T G.711).
    public static func ulaw(_ sample: Int16) -> UInt8 {
        let bias = 0x84
        let clip = 32_635
        var value = Int(sample)
        let sign: UInt8 = value < 0 ? 0x80 : 0
        if value < 0 { value = -value }
        value = min(value, clip) + bias
        var exponent = 7
        var mask = 0x4000
        while exponent > 0, value & mask == 0 {
            exponent -= 1
            mask >>= 1
        }
        let mantissa = (value >> (exponent + 3)) & 0x0f
        return ~(sign | UInt8(exponent << 4) | UInt8(mantissa))
    }

    /// The one buffer that a conversion takes, given once. The converter
    /// calls its input block on the thread of the tap, in the call.
    private final class Given: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) {
            self.buffer = buffer
        }

        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}

/// Why the mic did not start.
public enum MicError: Error, CustomStringConvertible {
    case noMicrophone
    case noConverter

    public var description: String {
        switch self {
        case .noMicrophone: "This Mac gives no microphone."
        case .noConverter: "The sound of the microphone cannot be converted."
        }
    }
}

/// The mic of the Mac for a dictation, on `AVAudioEngine`. A change of the
/// input (a headset in or out) starts it again on the new one.
@MainActor
public final class MicCapture: DictationMic {
    private let engine = AVAudioEngine()
    private var chunk: (@Sendable (Data) -> Void)?
    private var ended: (@MainActor (String?) -> Void)?
    private var observer: (any NSObjectProtocol)?
    private var running = false

    public init() {}

    public func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws {
        self.chunk = chunk
        self.ended = ended
        running = true
        do {
            try wire()
        } catch {
            stop()
            throw error
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.inputChanged() }
        }
    }

    public func stop() {
        guard running else { return }
        running = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// The tap in the format of the hardware now, and the engine started.
    private func wire() throws {
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw MicError.noMicrophone }
        guard let mic = MicConverter(from: hardware, rate: 16_000) else { throw MicError.noConverter }
        guard let chunk else { return }
        engine.inputNode.installTap(
            onBus: 0, bufferSize: AVAudioFrameCount(hardware.sampleRate / 10), format: hardware, block: Self.tap(mic, chunk))
        engine.prepare()
        try engine.start()
    }

    nonisolated private static func tap(_ mic: MicConverter, _ chunk: @escaping @Sendable (Data) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let data = mic.convert(buffer) { chunk(data) }
        }
    }

    private func inputChanged() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            try wire()
        } catch {
            micLog.error("the mic did not start again after a change of input: \(String(describing: error), privacy: .public)")
            let ended = ended
            stop()
            ended?("The microphone stopped when the input changed.")
        }
    }
}
