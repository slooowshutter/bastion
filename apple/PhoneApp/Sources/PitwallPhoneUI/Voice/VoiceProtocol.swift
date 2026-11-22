import Foundation

// Card A1001 (CONTRACTS-10.md 5.3). The messages of ElevenLabs' Agents
// WebSocket that the phone reads and writes, checked against ElevenLabs'
// docs and its JavaScript and Python clients on 21 Nov 2026
// (elevenlabs.io/docs/eleven-agents/api-reference/eleven-agents/websocket).
// Every server message is `{"type": "<name>", "<name>_event": {…}}`; the
// mic chunk is the one client message with no `type`.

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

/// A call of one of the agent's client tools.
struct VoiceToolCall: Equatable, Sendable {
    var name: String
    var callID: String
    /// The arguments, each as text: a number or a yes/no is written out.
    var parameters: [String: String]
    /// False: the agent goes on and wants no `client_tool_result`.
    var expectsResponse: Bool
}

/// One message of the agent's side.
enum VoiceServerMessage: Equatable, Sendable {
    /// The first message: the formats of the talk.
    case metadata(conversationID: String, agentOutput: VoiceAudioFormat, userInput: VoiceAudioFormat)
    /// A piece of the agent's speech, in `agentOutput`.
    case audio(eventID: Int, data: Data)
    /// What the owner said, once a turn of his is final.
    case userTranscript(String)
    /// What the agent says in one turn.
    case agentResponse(String)
    /// The owner cut the agent off: the text of its turn is shorter.
    case agentResponseCorrection(original: String, corrected: String)
    /// The owner spoke over the agent: its speech up to `eventID` stops now.
    case interruption(eventID: Int)
    /// Answered at once with `pong`.
    case ping(eventID: Int)
    case clientToolCall(VoiceToolCall)
    /// A message the phone does not use (`vad_score`, `agent_tool_response`…),
    /// by its type.
    case ignored(String)

    /// Why a text is not a message.
    enum ParseError: Error, Equatable, CustomStringConvertible {
        case notJSON
        case missing(String)

        var description: String {
            switch self {
            case .notJSON: "The voice agent sent something that is not JSON."
            case .missing(let field): "The voice agent sent a message with no \(field)."
            }
        }
    }

    /// One text frame of the socket.
    static func parse(_ frame: String) throws -> VoiceServerMessage {
        guard let object = try? JSONSerialization.jsonObject(with: Data(frame.utf8)), let message = object as? [String: Any] else {
            throw ParseError.notJSON
        }
        guard let type = message["type"] as? String else { throw ParseError.missing("type") }
        func event(_ key: String) throws -> [String: Any] {
            guard let event = message[key] as? [String: Any] else { throw ParseError.missing(key) }
            return event
        }
        func text(_ event: [String: Any], _ key: String) throws -> String {
            guard let value = event[key] as? String else { throw ParseError.missing(key) }
            return value
        }
        switch type {
        case "conversation_initiation_metadata":
            let event = try event("conversation_initiation_metadata_event")
            // A format that is missing or unknown is the standard one, as the
            // official clients take it.
            let output = (event["agent_output_audio_format"] as? String).flatMap(VoiceAudioFormat.init(name:)) ?? .standard
            let input = (event["user_input_audio_format"] as? String).flatMap(VoiceAudioFormat.init(name:)) ?? .standard
            return .metadata(conversationID: event["conversation_id"] as? String ?? "", agentOutput: output, userInput: input)
        case "audio":
            let event = try event("audio_event")
            guard let data = Data(base64Encoded: try text(event, "audio_base_64")) else { throw ParseError.missing("audio_base_64") }
            return .audio(eventID: number(event["event_id"]), data: data)
        case "user_transcript":
            return .userTranscript(try text(try event("user_transcription_event"), "user_transcript"))
        case "agent_response":
            return .agentResponse(try text(try event("agent_response_event"), "agent_response"))
        case "agent_response_correction":
            let event = try event("agent_response_correction_event")
            return .agentResponseCorrection(
                original: try text(event, "original_agent_response"), corrected: try text(event, "corrected_agent_response"))
        case "interruption":
            return .interruption(eventID: number(try event("interruption_event")["event_id"]))
        case "ping":
            return .ping(eventID: number(try event("ping_event")["event_id"]))
        case "client_tool_call":
            let event = try event("client_tool_call")
            let arguments = event["parameters"] as? [String: Any] ?? [:]
            return .clientToolCall(VoiceToolCall(
                name: try text(event, "tool_name"), callID: try text(event, "tool_call_id"),
                parameters: arguments.mapValues(Self.argument), expectsResponse: event["expects_response"] as? Bool ?? true))
        default:
            return .ignored(type)
        }
    }

    private static func number(_ value: Any?) -> Int {
        switch value {
        case let value as Int: value
        case let value as NSNumber: value.intValue
        case let value as String: Int(value) ?? 0
        default: 0
        }
    }

    /// One argument of a tool call as text.
    private static func argument(_ value: Any) -> String {
        switch value {
        case let text as String:
            return text
        case let number as NSNumber:
            // A JSON true or false comes as an NSNumber of the Boolean type.
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
        default:
            guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }
}

/// One message of the phone's side.
enum VoiceClientMessage: Equatable, Sendable {
    /// Sent once, at once after the socket opens, as the official clients
    /// do; the agent then answers `conversation_initiation_metadata`.
    case initiation
    /// A piece of the mic, already in the agent's `user_input_audio_format`.
    case audio(Data)
    case pong(eventID: Int)
    case toolResult(callID: String, result: String, isError: Bool)

    /// The text frame of this message.
    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data?
        switch self {
        case .initiation:
            data = try? encoder.encode(["type": "conversation_initiation_client_data"])
        case .audio(let chunk):
            data = try? encoder.encode(["user_audio_chunk": chunk.base64EncodedString()])
        case .pong(let eventID):
            data = try? encoder.encode(Pong(event_id: eventID))
        case .toolResult(let callID, let result, let isError):
            data = try? encoder.encode(ToolResult(tool_call_id: callID, result: result, is_error: isError))
        }
        // Encoding strings and numbers cannot fail.
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private struct Pong: Encodable {
        var type = "pong"
        var event_id: Int
    }

    private struct ToolResult: Encodable {
        var type = "client_tool_result"
        var tool_call_id: String
        var result: String
        var is_error: Bool
    }
}
