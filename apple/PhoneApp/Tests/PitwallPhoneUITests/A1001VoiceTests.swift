import AVFoundation
import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1001 (CONTRACTS-10.md 5.3 to 5.6): the messages of ElevenLabs'
// Agents WebSocket, a talk on a recorded socket and sound, the three client
// tools, and the audio session.

/// A socket that records what the talk sends.
@MainActor
final class A1001Line: VoiceLine {
    var sent: [VoiceClientMessage] = []
    var closed = false
    nonisolated let sender: @Sendable (VoiceClientMessage) -> Void
    private let fromAudio = A1001Box()

    init() {
        let box = fromAudio
        sender = { box.add($0) }
    }

    func send(_ message: VoiceClientMessage) { sent.append(message) }
    func close() { closed = true }
    var audioSent: [VoiceClientMessage] { fromAudio.all }
}

final class A1001Box: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [VoiceClientMessage] = []
    func add(_ item: VoiceClientMessage) { lock.withLock { items.append(item) } }
    var all: [VoiceClientMessage] { lock.withLock { items } }
}

/// A sound that records what the talk plays.
@MainActor
final class A1001Sound: VoiceSound {
    var formats: (input: VoiceAudioFormat, output: VoiceAudioFormat)?
    var played: [Data] = []
    var flushes = 0
    var stopped = false
    var chunk: (@Sendable (Data) -> Void)?
    var ended: (@MainActor (VoiceTalkEnd) -> Void)?
    var fails = false

    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void
    ) throws {
        if fails { throw VoiceAudioError.noMicrophone }
        formats = (input, output)
        self.chunk = chunk
        self.ended = ended
    }

    func play(_ data: Data) { played.append(data) }
    func flush() { flushes += 1 }
    func stop() { stopped = true }
}

// MARK: Recorded messages of the agent

/// Messages as ElevenLabs sends them: the first three are the examples of
/// its AsyncAPI file; the others follow its WebSocket reference.
private let a1001_recorded: [(String, VoiceServerMessage)] = [
    (
        #"{"type":"conversation_initiation_metadata","conversation_initiation_metadata_event":{"conversation_id":"conv_123456789","agent_output_audio_format":"pcm_16000","user_input_audio_format":"pcm_16000"}}"#,
        .metadata(conversationID: "conv_123456789", agentOutput: .pcm(rate: 16_000), userInput: .pcm(rate: 16_000))
    ),
    (#"{"type":"ping","ping_event":{"event_id":12345,"ping_ms":50}}"#, .ping(eventID: 12345)),
    (
        #"{"type":"client_tool_call","client_tool_call":{"tool_name":"check_account_status","tool_call_id":"tool_call_123","parameters":{"user_id":"user_123"},"event_id":44,"expects_response":true}}"#,
        .clientToolCall(VoiceToolCall(name: "check_account_status", callID: "tool_call_123", parameters: ["user_id": "user_123"], expectsResponse: true))
    ),
    (#"{"type":"audio","audio_event":{"audio_base_64":"AQD/fw==","event_id":7,"alignment":null}}"#, .audio(eventID: 7, data: Data([1, 0, 0xff, 0x7f]))),
    (#"{"type":"user_transcript","user_transcription_event":{"user_transcript":"Weekly leagues.","event_id":3}}"#, .userTranscript("Weekly leagues.")),
    (
        #"{"type":"agent_response","agent_response_event":{"agent_response":"Who is it for?","event_id":4,"response_id":"r1"}}"#,
        .agentResponse("Who is it for?")
    ),
    (
        #"{"type":"agent_response_correction","agent_response_correction_event":{"original_agent_response":"Who is it for? And why","corrected_agent_response":"Who is it for?","event_id":5,"response_id":"r1"}}"#,
        .agentResponseCorrection(original: "Who is it for? And why", corrected: "Who is it for?")
    ),
    (#"{"type":"interruption","interruption_event":{"event_id":9}}"#, .interruption(eventID: 9)),
    (#"{"type":"vad_score","vad_score_event":{"vad_score":0.95}}"#, .ignored("vad_score")),
    (
        #"{"type":"agent_tool_response","agent_tool_response":{"tool_name":"end_call","tool_call_id":"t9","tool_type":"system","is_error":false}}"#,
        .ignored("agent_tool_response")
    ),
]

@Test func a1001_parsesEachMessageOfTheAgent() throws {
    for (frame, expected) in a1001_recorded {
        #expect(try VoiceServerMessage.parse(frame) == expected, "\(frame)")
    }
    // Formats the agent may choose; a missing one is the standard one.
    let other = #"{"type":"conversation_initiation_metadata","conversation_initiation_metadata_event":{"conversation_id":"c","agent_output_audio_format":"pcm_44100","user_input_audio_format":"ulaw_8000"}}"#
    #expect(try VoiceServerMessage.parse(other) == .metadata(conversationID: "c", agentOutput: .pcm(rate: 44_100), userInput: .ulaw8000))
    let bare = #"{"type":"conversation_initiation_metadata","conversation_initiation_metadata_event":{"conversation_id":"c"}}"#
    #expect(try VoiceServerMessage.parse(bare) == .metadata(conversationID: "c", agentOutput: .standard, userInput: .standard))
    // Arguments that are not text are written out; no expects_response is a wait.
    let call = #"{"type":"client_tool_call","client_tool_call":{"tool_name":"find_ideas","tool_call_id":"a","parameters":{"query":"","n":3,"exact":true},"event_id":1}}"#
    #expect(
        try VoiceServerMessage.parse(call)
            == .clientToolCall(VoiceToolCall(name: "find_ideas", callID: "a", parameters: ["query": "", "n": "3", "exact": "true"], expectsResponse: true)))
    #expect(throws: VoiceServerMessage.ParseError.notJSON) { try VoiceServerMessage.parse("not json") }
    #expect(throws: VoiceServerMessage.ParseError.missing("type")) { try VoiceServerMessage.parse(#"{"user_audio_chunk":"AA=="}"#) }
    #expect(throws: VoiceServerMessage.ParseError.missing("agent_response_event")) { try VoiceServerMessage.parse(#"{"type":"agent_response"}"#) }
}

@Test func a1001_encodesEachMessageOfThePhone() throws {
    func object(_ message: VoiceClientMessage) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: Data(message.json.utf8)) as? NSDictionary)
    }
    #expect(try object(.initiation) == ["type": "conversation_initiation_client_data"])
    // The one message with no type: the mic, as base64 of 16-bit PCM.
    #expect(try object(.audio(Data([0x01, 0x00, 0xff, 0x7f]))) == ["user_audio_chunk": "AQD/fw=="])
    #expect(VoiceClientMessage.audio(Data(repeating: 0xff, count: 3)).json == #"{"user_audio_chunk":"////"}"#, "no escaped slash")
    #expect(try object(.pong(eventID: 12345)) == ["type": "pong", "event_id": 12345])
    #expect(
        try object(.toolResult(callID: "tool_call_123", result: "Saved.", isError: false))
            == ["type": "client_tool_result", "tool_call_id": "tool_call_123", "result": "Saved.", "is_error": false])
    #expect(try object(.toolResult(callID: "x", result: "No title.", isError: true))["is_error"] as? Bool == true)
}

@Test func a1001_theAudioFormatsOfATalk() {
    #expect(VoiceAudioFormat(name: "pcm_16000") == .pcm(rate: 16_000))
    #expect(VoiceAudioFormat(name: "pcm_22050")?.sampleRate == 22_050)
    #expect(VoiceAudioFormat(name: "ulaw_8000") == .ulaw8000)
    #expect(VoiceAudioFormat(name: "mp3_44100") == nil)
    #expect(VoiceAudioFormat(name: "pcm_") == nil)
    // Little-endian 16-bit samples.
    #expect(VoiceAudioFormat.standard.samples(Data([0x00, 0x40, 0x00, 0xc0, 0xff, 0x7f])) == [0.5, -0.5, 32_767.0 / 32_768])
    // μ-law (G.711): 0xff and 0x7f are silence, 0x00 and 0x80 the loudest.
    #expect(VoiceAudioFormat.ulaw(0xff) == 0 && VoiceAudioFormat.ulaw(0x7f) == 0)
    #expect(VoiceAudioFormat.ulaw(0x80) == 32_124 && VoiceAudioFormat.ulaw(0x00) == -32_124)
}

// MARK: A talk

@MainActor
private func a1001_talk(
    host: A1001Host, line: A1001Line, sound: A1001Sound, permission: Bool = true, hosts: [PhoneHost] = []
) throws -> (VoiceTalk, IdeasStore, PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(
        store: store, hosts: { hosts }, facts: { [:] }, permission: { permission }, makeLine: { _, _, _ in line }, makeSound: { sound })
    return (talk, store, temp)
}

@MainActor @Test func a1001_aTalkFromTalkToStop() async throws {
    let host = A1001Host()
    host.answer = { body in
        if case .startVoice = body {
            var session = PWVoiceSession()
            session.signedURL = "wss://api.elevenlabs.io/v1/convai/conversation?agent_id=agent_x&conversation_signature=sig"
            return .voiceSession(session)
        }
        return A1001Host.stores(body)
    }
    let line = A1001Line()
    let sound = A1001Sound()
    let (talk, store, temp) = try a1001_talk(host: host, line: line, sound: sound)
    defer { temp.remove() }

    talk.start()
    #expect(talk.phase == .connecting)
    await a1001_until("the socket opens") { !line.sent.isEmpty }
    #expect(line.sent == [.initiation], "the client data first, as the official clients do")
    #expect(host.commands.count == 1)
    for (frame, _) in a1001_recorded.prefix(1) { talk.received(frame, talk: 1) }
    #expect(talk.phase == .talking)
    #expect(sound.formats?.input == .pcm(rate: 16_000) && sound.formats?.output == .pcm(rate: 16_000))

    // The mic goes out as user_audio_chunk, from the audio thread.
    sound.chunk?(Data([1, 2]))
    #expect(line.audioSent == [.audio(Data([1, 2]))])

    talk.handle(.ping(eventID: 12345))
    #expect(line.sent.last == .pong(eventID: 12345))
    talk.handle(.userTranscript("  Weekly leagues in FitFight. "))
    talk.handle(.audio(eventID: 4, data: Data([1, 0])))
    talk.handle(.agentResponse("Who is it for? And why now"))
    talk.handle(.interruption(eventID: 5))
    // Speech from before the interruption that still comes is dropped.
    talk.handle(.audio(eventID: 5, data: Data([2, 0])))
    talk.handle(.audio(eventID: 6, data: Data([3, 0])))
    #expect(sound.played == [Data([1, 0]), Data([3, 0])])
    #expect(sound.flushes == 1)
    talk.handle(.agentResponseCorrection(original: "Who is it for? And why now", corrected: "Who is it for?"))
    #expect(talk.lines == ["Owner: Weekly leagues in FitFight.", "Agent: Who is it for?"])

    // save_idea: saved by the rules of the file, with the talk until now.
    talk.handle(.clientToolCall(VoiceToolCall(
        name: "save_idea", callID: "c1", parameters: ["title": "Weekly leagues", "body": "Eight per league.", "summary": "Leagues."],
        expectsResponse: true)))
    #expect(line.sent.last == .toolResult(callID: "c1", result: "Saved.", isError: false))
    let saved = try #require(store.all.first)
    #expect(saved.title == "Weekly leagues" && saved.source == "voice")
    #expect(saved.transcript == "Owner: Weekly leagues in FitFight.\nAgent: Who is it for?")
    await a1001_until("the idea reaches the host") { host.saves.count == 1 }

    // A call that wants no answer gets none.
    let count = line.sent.count
    talk.handle(.clientToolCall(VoiceToolCall(name: "workspaces_status", callID: "c2", parameters: [:], expectsResponse: false)))
    #expect(line.sent.count == count)

    talk.stop()
    #expect(talk.phase == .idle && talk.end == nil)
    #expect(line.closed && sound.stopped)
    #expect(talk.lines.count == 2, "the transcript stays after Stop")
    // A late frame of the old socket changes nothing.
    talk.received(#"{"type":"user_transcript","user_transcription_event":{"user_transcript":"late"}}"#, talk: 1)
    #expect(talk.lines.count == 2)
}

@MainActor @Test func a1001_aTalkEndsOnACallOnTheSocketsCloseOrOnAnError() async throws {
    let host = A1001Host()
    host.answer = { body in
        var session = PWVoiceSession()
        session.signedURL = "wss://example.invalid/v1/convai/conversation?agent_id=a"
        return .voiceSession(session)
    }
    let line = A1001Line()
    let sound = A1001Sound()
    let (talk, _, temp) = try a1001_talk(host: host, line: line, sound: sound)
    defer { temp.remove() }

    // A call: the sound ends the talk; what was said stays.
    talk.start()
    await a1001_until("open") { !line.sent.isEmpty }
    talk.handle(.metadata(conversationID: "c", agentOutput: .standard, userInput: .standard))
    talk.handle(.userTranscript("An idea"))
    sound.ended?(.interrupted)
    #expect(talk.phase == .idle && talk.end == .interrupted && line.closed)
    #expect(talk.lines == ["Owner: An idea"])
    #expect(VoiceTalkEnd.interrupted.text.contains("call"))

    // The agent closes the socket.
    talk.start()
    #expect(talk.lines.isEmpty, "a new talk starts a new transcript")
    await a1001_until("open again") { talk.phase == .connecting && line.sent.count >= 2 }
    talk.closed(talk: 2, reason: .closed)
    #expect(talk.phase == .idle && talk.end == .closed)

    // The sound does not start.
    sound.fails = true
    talk.start()
    await a1001_until("open a third time") { line.sent.count >= 3 }
    talk.handle(.metadata(conversationID: "c", agentOutput: .standard, userInput: .standard))
    #expect(talk.phase == .idle && talk.end?.isError == true)

    // How a socket ends, in one line.
    let lost = URLError(.networkConnectionLost)
    #expect(VoiceSocket.reason(code: .normalClosure, text: nil, error: lost) == .closed)
    #expect(VoiceSocket.reason(code: .invalid, text: nil, error: lost) == .failed("The connection to the voice agent was lost."))
    #expect(
        VoiceSocket.reason(code: .policyViolation, text: Data("Invalid signature".utf8), error: lost)
            == .failed("The voice agent closed the talk: Invalid signature"))
}

@MainActor @Test func a1001_aTalkThatCannotStartSaysWhy() async throws {
    // Voice is off on the host.
    let host = A1001Host()
    var off = PWError()
    off.code = .notFound
    off.message = "Voice is off on this host. Run: pitwall voice key"
    host.answer = { _ in .error(off) }
    let line = A1001Line()
    let (talk, _, temp) = try a1001_talk(host: host, line: line, sound: A1001Sound())
    defer { temp.remove() }
    talk.start()
    await a1001_until("refused") { talk.phase == .idle }
    #expect(talk.end == .failed("Voice is off on this host. Run: pitwall voice key"))
    #expect(line.sent.isEmpty)

    // Not a wss address.
    host.answer = { _ in
        var session = PWVoiceSession()
        session.signedURL = "http://example.invalid/"
        return .voiceSession(session)
    }
    talk.start()
    await a1001_until("refused again") { talk.phase == .idle }
    #expect(talk.end == .failed(IdeasError.unexpected.description))

    // The host is not connected: nothing is asked.
    host.ready = false
    let asked = host.commands.count
    talk.start()
    await a1001_until("not connected") { talk.phase == .idle }
    #expect(talk.end == .failed("Home Mac is not connected."))
    #expect(host.commands.count == asked)

    // No mic.
    let (denied, _, other) = try a1001_talk(host: A1001Host(), line: A1001Line(), sound: A1001Sound(), permission: false)
    defer { other.remove() }
    denied.start()
    await a1001_until("no mic") { denied.phase == .idle }
    #expect(denied.end?.text.contains("microphone") == true)

    // Stop while it connects: the late address opens nothing.
    let slow = A1001Host()
    slow.holding = true
    slow.answer = { _ in
        var session = PWVoiceSession()
        session.signedURL = "wss://example.invalid/"
        return .voiceSession(session)
    }
    let slowLine = A1001Line()
    let (stopped, _, third) = try a1001_talk(host: slow, line: slowLine, sound: A1001Sound())
    defer { third.remove() }
    stopped.start()
    await a1001_until("asked") { slow.commands.count == 1 }
    stopped.stop()
    slow.release()
    try await Task.sleep(for: .milliseconds(50))
    #expect(slowLine.sent.isEmpty && stopped.phase == .idle)
}

// MARK: The client tools

@MainActor @Test func a1001_saveIdeaAndAnUnknownTool() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let call = VoiceToolCall(name: "save_idea", callID: "1", parameters: ["title": " Leagues ", "body": "Eight.", "summary": "S."], expectsResponse: true)
    let answer = VoiceTools.answer(call, store: store, transcript: "Owner: a", hosts: [], facts: [:], now: now, makeID: { "id-1" })
    #expect(answer == VoiceToolAnswer(text: "Saved."))
    #expect(
        store.pending == [
            PhoneIdea(ideaID: "id-1", title: "Leagues", body: "Eight.", summary: "S.", transcript: "Owner: a", source: "voice", createdMs: 1_795_000_000_000)
        ])
    let untitled = VoiceToolCall(name: "save_idea", callID: "2", parameters: ["title": "  "], expectsResponse: true)
    #expect(VoiceTools.answer(untitled, store: store, transcript: "", hosts: [], facts: [:], now: now).isError)
    let unknown = VoiceToolCall(name: "open_pr", callID: "3", parameters: [:], expectsResponse: true)
    #expect(VoiceTools.answer(unknown, store: store, transcript: "", hosts: [], facts: [:], now: now) == VoiceToolAnswer(
        text: "The phone has no tool named open_pr.", isError: true))
}

@MainActor @Test func a1001_findIdeas() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 16, minute: 40)) ?? Date()
    func idea(_ hoursAgo: Double, _ title: String, summary: String = "", body: String = "") -> PhoneIdea {
        PhoneIdea(
            ideaID: title, title: title, body: body, summary: summary, transcript: "", source: "voice",
            createdMs: PhoneIdea.milliseconds(now.addingTimeInterval(-hoursAgo * 3600)))
    }
    let long = String(repeating: "a", count: 250)
    let ideas = [
        idea(1, "Weekly LEAGUES", summary: "Leagues of eight."), idea(20, "Pit stop window", body: "Tyre age and gaps.\nSecond line"),
        idea(72, "Long one!", summary: long), idea(0.5, "Pricing", summary: "Per seat."),
    ]
    #expect(VoiceTools.find("leagues", in: ideas, now: now, calendar: calendar) == "Today at 15:40: Weekly LEAGUES. Leagues of eight.")
    #expect(VoiceTools.find("GAPS", in: ideas, now: now, calendar: calendar) == "Yesterday at 20:40: Pit stop window. Tyre age and gaps. Second line")
    // The words of the query, in any order.
    #expect(VoiceTools.find("window pit", in: ideas, now: now, calendar: calendar).hasSuffix("Pit stop window. Tyre age and gaps. Second line"))
    let cut = VoiceTools.find("long", in: ideas, now: now, calendar: calendar)
    #expect(cut == "Wednesday 18 November 2026: Long one! " + String(repeating: "a", count: 200))
    #expect(VoiceTools.find("nothing like it", in: ideas, now: now, calendar: calendar) == "No idea matches.")
    // An empty query: the newest first.
    let all = VoiceTools.find("", in: ideas, now: now, calendar: calendar).split(separator: "\n")
    #expect(all.count == 4 && all[0].contains("Pricing") && all[1].contains("Weekly"))
    // At most ten.
    let many = (0..<14).map { idea(Double($0), "Idea \($0)", summary: "same") }
    let ten = VoiceTools.find("same", in: many, now: now, calendar: calendar).split(separator: "\n")
    #expect(ten.count == 10 && ten[0].contains("Idea 0.") && ten[9].contains("Idea 9."))
}

@MainActor @Test func a1001_workspacesStatusReadsThePhonesModel() {
    func chat(_ id: String, _ workspace: String, _ state: PWSessionState, approvals: UInt32 = 0) -> PWChat {
        var chat = PWChat()
        chat.chatID = id
        chat.workspaceID = workspace
        chat.state = state
        chat.pendingApprovals = approvals
        return chat
    }
    func space(_ id: String, _ name: String, project: String, _ state: PWWorkspaceState = .ready) -> PWWorkspace {
        var space = PWWorkspace()
        space.workspaceID = id
        space.name = name
        space.projectID = project
        space.state = state
        return space
    }
    var project = PWProject()
    project.projectID = "p1"
    project.name = "FitFight"
    var work = WorkState()
    work.projects = [project]
    work.workspaces = [
        space("w1", "Standings tie-break", project: "p1"), space("w2", "Admin charts", project: "p1"),
        space("w3", "Old", project: "p1", .archived), space("w4", "Empty one", project: "zz"),
    ]
    work.chats = [
        chat("c1", "w1", .running), chat("c2", "w1", .idle, approvals: 1), chat("c3", "w1", .running), chat("c4", "w2", .idle),
    ]
    var record = HostRecord(
        id: "r1", name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .local(socketPath: ""), deviceID: "d")
    record.firstHostID = "h"
    let host = PhoneHost(record: record, state: .ready, row: nil, host: HostState(), work: work, catchingUp: false)
    let facts = ["c4": PhoneChatFacts(seenSeq: 0, lastTurnFailed: true, approvalTool: "")]
    let status = VoiceTools.status(hosts: [host], facts: facts)
    #expect(
        status == """
            Standings tie-break, project FitFight: 1 chat waiting for the owner, 2 chats working.
            Admin charts, project FitFight: 1 chat failed.
            Empty one: no chat yet.
            """)
    #expect(VoiceTools.word(.idle) == "done" && VoiceTools.word(.unread) == "done")

    var away = host
    away.state = .disconnected
    #expect(VoiceTools.status(hosts: [away], facts: [:]).hasPrefix("Home Mac is not connected now"))
    #expect(VoiceTools.status(hosts: [], facts: [:]) == "No Mac is paired with this phone.")
    var bare = host
    bare.work = WorkState()
    #expect(VoiceTools.status(hosts: [bare], facts: [:]) == "No workspaces.")
}

// MARK: The audio session and the app bundle

@Test func a1001_theAudioSessionLetsTheMusicPlay() {
    let plan = VoiceSessionPlan.talk
    #expect(plan.category == .playAndRecord)
    #expect(plan.options == [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
    #expect(plan.voiceProcessing)
    #expect(plan.ducking.enableAdvancedDucking.boolValue == false)
    #expect(plan.ducking.duckingLevel == .min)
}

@Test func a1001_theMusicGoesDownOnlyWhileSomeoneSpeaksAtTheOwnersStep() {
    #expect(MusicDuck.standard == .more)
    #expect(VoiceSessionPlan.talk(.keep) == .talk)
    for (music, level) in [(MusicDuck.little, AVAudioVoiceProcessingOtherAudioDuckingConfiguration.Level.min), (.more, .mid), (.most, .max)] {
        let plan = VoiceSessionPlan.talk(music)
        #expect(plan.options.contains(.mixWithOthers))
        #expect(plan.ducking.enableAdvancedDucking.boolValue)
        #expect(plan.ducking.duckingLevel == level)
    }
}

@Test func a1001_theAppMayRecordAndPlayWithTheScreenOff() throws {
    // apple/PhoneApp/: three folders above this file.
    let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let plist = try #require(
        try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
    let text = "Bastion listens while you talk to your voice agent."
    #expect(plist["NSMicrophoneUsageDescription"] as? String == text)
    #expect(plist["UIBackgroundModes"] as? [String] == ["audio"])
    // project.yml makes the plist: both say the same.
    let yml = try String(contentsOf: app.appendingPathComponent("project.yml"), encoding: .utf8)
    #expect(yml.contains("NSMicrophoneUsageDescription: \(text)"))
    #expect(yml.contains("UIBackgroundModes:\n          - audio"))
}

// MARK: The log (security review of A1001b)

/// A socket that fails carries the signed address in its error: the log of
/// the voice code says only the domain and the code.
@Test func a1001_theVoiceLogNeverHoldsTheSignedAddress() throws {
    let signed = try #require(URL(string: "wss://api.elevenlabs.io/v1/convai/conversation?agent_id=agent_x&conversation_signature=sig_value"))
    let error = URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: signed, NSURLErrorFailingURLStringErrorKey: signed.absoluteString])
    #expect(String(describing: error).contains("sig_value"), "the description holds the address: the reason of the rule")
    let cause = VoiceLog.cause(error)
    #expect(cause == "NSURLErrorDomain -1005")
    #expect(!cause.contains("sig_value") && !cause.contains("wss") && !cause.contains("agent_x"))
    #expect(VoiceLog.cause(VoiceAudioError.noMicrophone).hasSuffix(" 0"))
}

/// Every public field of a log line of the voice code is a cause of
/// `VoiceLog.cause`: no description of an error and no address.
@Test func a1001_noLogOfTheVoiceCodeMakesAnErrorOrAnAddressPublic() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/PitwallPhoneUI/Voice")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
    #expect(files.count >= 4)
    for file in files {
        let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        for line in text.split(separator: "\n") where line.contains("privacy: .public") {
            #expect(line.contains("VoiceLog.cause("), "\(file): \(line)")
            #expect(!line.contains("String(describing"), "\(file): \(line)")
            #expect(!line.lowercased().contains("url"), "\(file): \(line)")
        }
    }
}
