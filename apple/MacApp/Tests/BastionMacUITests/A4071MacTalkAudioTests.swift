import AVFoundation
import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor @Test func a4071_signedMonoSamplesAndIncomingLimitsAreCheckedBeforeScheduling() throws {
    var queue = MacTalkAudioQueue()
    for data in [Data(), Data([1]), Data(count: Limits.maxMessageFrame + MemoryLayout<Int16>.size)] {
        #expect(throws: MacTalkAudioError.self) { try queue.append(data, at: 0) }
    }
    #expect(queue.pending.isEmpty)
    let data = Data([0, 128, 0, 0, 255, 127, 0, 64])
    let piece = try #require(try queue.append(data, at: 0))
    #expect(piece.buffer.format.sampleRate == Double(Limits.talkSampleHz))
    #expect(piece.buffer.format.channelCount == 1 && piece.buffer.frameLength == 4)
    let samples = try #require(piece.buffer.floatChannelData?[0])
    #expect(samples[0] == -1 && samples[1] == 0)
    #expect(samples[2] == Float(Int16.max) / -Float(Int16.min) && samples[3] == 0.5)
    let larger = try #require(try queue.append(Data(count: Limits.talkAudioMaxBytes + MemoryLayout<Int16>.size), at: 0))
    #expect(larger.start == piece.end)
}

@MainActor @Test func a4071_queueDropsNewOverflowAndIgnoresLateCallbacksAfterInterruption() throws {
    var queue = MacTalkAudioQueue()
    var ids: [UUID] = []
    for _ in 0..<Limits.talkAudioQueue {
        let piece = try #require(try queue.append(Data([0, 64]), at: 0))
        ids.append(piece.id)
    }
    let dropped = try queue.append(Data([0, 0]), at: 0)
    #expect(dropped == nil && queue.pending.map(\.id) == ids)
    queue.completed(ids[0])
    let latest = try #require(try queue.append(Data([0, 0]), at: 0))
    #expect(queue.pending.map(\.id) == Array(ids.dropFirst()) + [latest.id])
    queue.clear()
    let fresh = try #require(try queue.append(Data([0, 0]), at: 0))
    queue.completed(latest.id)
    #expect(queue.pending.map(\.id) == [fresh.id])
    queue.completed(fresh.id)
    #expect(queue.pending.isEmpty)
}

@MainActor @Test func a4071_releasingTheMicrophoneTransfersOnlyUnrenderedFrames() throws {
    var queue = MacTalkAudioQueue()
    _ = try queue.append(Data([0, 0]), at: 0)
    let during = try #require(try queue.append(Data([0, 64, 0, 128]), at: 0))
    let last = try #require(try queue.append(Data([0, 32]), at: 0))
    try queue.resume(after: during.start + 1)
    queue.completed(during.id)
    queue.completed(last.id)
    #expect(queue.pending.map(\.start) == [0, 1])
    let first = try #require(queue.pending.first?.buffer)
    #expect(first.frameLength == 1 && first.floatChannelData?[0][0] == -1)
    #expect(queue.pending.last?.buffer === last.buffer)
    try queue.resume(after: 2)
    #expect(queue.pending.isEmpty)
}

@Test func a4071_lateMicrophoneCallbacksAndMalformedInputCannotEscapeTheirTap() {
    let sent = Shared<[Data]>([])
    let failures = Shared(0)
    func input() -> MacTalkAudioInput {
        MacTalkAudioInput(send: { data in sent.change { $0.append(data) } }, failed: { failures.change { $0 += 1 } })
    }
    let old = input()
    let first = Data(count: Limits.talkAudioMaxBytes)
    old.receive(first)
    old.close()
    let next = input()
    old.receive(Data([1, 0]))
    old.receive(nil)
    next.receive(Data([2, 0]))
    next.close()
    #expect(sent.value == [first, Data([2, 0])] && failures.value == 0)
    let malformed: [Data?] = [nil, Data(), Data([0]), Data(count: Limits.talkAudioMaxBytes + MemoryLayout<Int16>.size)]
    for data in malformed {
        let broken = input()
        broken.receive(data)
        broken.receive(nil)
        broken.receive(first)
    }
    #expect(failures.value == malformed.count && sent.value.count == 2)
}

@MainActor @Test func a4071_stoppedSoundNeverOpensAnOutputGraphForAStrayPacket() throws {
    let sound = MacTalkAudio()
    try sound.finishListening()
    sound.stop()
    sound.stop()
    sound.flush()
    #expect(throws: MacTalkAudioError.self) { try sound.play(Data([0, 0])) }
}
