import AVFoundation
import Foundation
import SoundAnalysis
import os

/// A pocket press can be noisy. Check for speech, not just microphone level.
/// The classifier sees only the opening of a shortcut talk, off the audio thread.
final class OpeningSpeech: NSObject, SNResultsObserving, Sendable {
    private let heard = OSAllocatedUnfairLock(initialState: false)

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let label = (result as? SNClassificationResult)?.classifications.first?.identifier,
              label == "speech" || label == "whispering" else { return }
        heard.withLock { $0 = true }
    }

    func request(_ request: any SNRequest, didFailWithError error: any Error) {
        voiceLog.error("opening speech detection failed: \(VoiceLog.cause(error), privacy: .public)")
    }

    static func detected(in chunks: AsyncStream<Data>) async -> Bool {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceAudioFormat.standard.sampleRate),
            channels: 1, interleaved: false)
        else {
            voiceLog.error("opening speech detection has no audio format")
            return false
        }
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = OpeningSpeech()
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            if case .durationRange(let range) = request.windowDurationConstraint {
                request.windowDuration = range.start
            }
            try analyzer.add(request, withObserver: observer)
        } catch {
            voiceLog.error("opening speech detection could not start: \(VoiceLog.cause(error), privacy: .public)")
            return false
        }
        defer { analyzer.removeAllRequests() }
        var position: AVAudioFramePosition = 0
        for await pcm in chunks {
            if Task.isCancelled || observer.heard.withLock({ $0 }) { break }
            let count = pcm.count / MemoryLayout<Int16>.size
            guard count > 0, let frames = AVAudioFrameCount(exactly: count),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let samples = buffer.int16ChannelData?[0] else { continue }
            buffer.frameLength = frames
            _ = pcm.copyBytes(to: UnsafeMutableBufferPointer(start: samples, count: count))
            analyzer.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(frames)
        }
        if !Task.isCancelled { analyzer.completeAnalysis() }
        return observer.heard.withLock { $0 }
    }
}
