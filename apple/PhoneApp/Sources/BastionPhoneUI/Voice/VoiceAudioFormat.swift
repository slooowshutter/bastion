import Foundation

// Card A1001, kept by card A1101 (CONTRACTS-11.md 7.1): the audio formats of
// a talk, as ElevenLabs names them. In version 2 the host checks that the
// agent uses `pcm_16000` both ways, so the phone always plays and records
// `standard`.

/// An audio format of a talk, as ElevenLabs names it: `pcm_<rate>` is 16-bit
/// mono PCM, little endian; `ulaw_8000` is μ-law at 8 kHz.
enum VoiceAudioFormat: Equatable, Sendable {
    case pcm(rate: Int)
    case ulaw8000

    /// What both sides use when the agent says nothing else (the default of
    /// `tts.agent_output_audio_format` and `asr.user_input_audio_format`).
    static let standard = VoiceAudioFormat.pcm(rate: 16_000)

    /// `pcm_16000`, `pcm_44100`, `ulaw_8000`…; nil for a name the phone
    /// does not know.
    init?(name: String) {
        if name == "ulaw_8000" {
            self = .ulaw8000
            return
        }
        guard name.hasPrefix("pcm_"), let rate = Int(name.dropFirst(4)), rate > 0 else { return nil }
        self = .pcm(rate: rate)
    }

    var sampleRate: Int {
        switch self {
        case .pcm(let rate): rate
        case .ulaw8000: 8_000
        }
    }

    /// The samples of `data` in this format, as floats from -1 to 1.
    func samples(_ data: Data) -> [Float] {
        switch self {
        case .pcm:
            let count = data.count / 2
            var out = [Float](repeating: 0, count: count)
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    let low = UInt16(raw[2 * index])
                    let high = UInt16(raw[2 * index + 1])
                    out[index] = Float(Int16(bitPattern: low | high << 8)) / 32_768
                }
            }
            return out
        case .ulaw8000:
            return data.map { Float(Self.ulaw($0)) / 32_768 }
        }
    }

    /// One μ-law byte as a 16-bit sample (ITU-T G.711).
    static func ulaw(_ byte: UInt8) -> Int16 {
        let value = ~byte
        let sign = value & 0x80
        let exponent = Int((value >> 4) & 0x07)
        let mantissa = Int(value & 0x0f)
        let magnitude = ((mantissa << 3) + 0x84) << exponent - 0x84
        return Int16(sign != 0 ? -magnitude : magnitude)
    }
}
