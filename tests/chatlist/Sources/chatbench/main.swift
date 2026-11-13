import AppKit
import CandidateA
import CandidateB
import CandidateC
import ChatBenchCore
import Darwin

// The bench of test D2. The lead runs it, one candidate for each run:
//
//   chatbench <a|b|c> [--seconds <n>] [--out <folder>]
//
// It opens a window at the bottom right of the screen WITHOUT taking the
// focus (frame times are real only for a window that is on the screen), opens
// the chat of 5,000 messages, streams 100 events each second for <n> seconds
// (default 10), and prints one JSON object. With --out it also writes
// open.png and end.png there.
//
// Pass (research/03-client-stack.md section 5, prototype 3): open under
// 100 ms, no dropped frame in the stream, at the bottom at the end, under
// 300 MB, and the copy of the last block is right.

@MainActor
final class FrameClock: NSObject {
    private(set) var times: [Double] = []
    private var link: CADisplayLink?

    func start(on view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    // The time when the main thread got the frame, not the time of the
    // screen: a busy main thread shows as a long step.
    @objc private func tick(_ link: CADisplayLink) {
        times.append(CACurrentMediaTime())
    }
}

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

/// The memory of every web content process of this Mac, in MB. A web view
/// draws in such a process, so the bench reports how much this number grew.
// ponytail: it counts the web views of other apps too, if one grows in the
// same seconds. A run is short, and the lead runs it more than one time.
func webContentMB() -> Double {
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axo", "rss=,comm="]
    let pipe = Pipe()
    ps.standardOutput = pipe
    do { try ps.run() } catch { return -1 }
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    ps.waitUntilExit()
    var kilobytes = 0.0
    for line in text.split(separator: "\n") where line.contains("com.apple.WebKit.WebContent") {
        kilobytes += Double(line.split(separator: " ").first ?? "") ?? 0
    }
    return kilobytes / 1024
}

@MainActor
func run<C: ChatListCandidate>(_ type: C.Type, seconds: Int, out: URL?) async -> [String: Any] {
    let webBefore = webContentMB()
    let candidate = C()
    let window = Harness.window(for: candidate)
    if let screen = NSScreen.main?.visibleFrame {
        window.setFrameOrigin(NSPoint(x: screen.maxX - window.frame.width - 20, y: screen.minY + 20))
    }
    window.orderFrontRegardless()
    try? await Task.sleep(for: .milliseconds(500))

    var chat = Fixture.chat()
    let clock = ContinuousClock()
    let openStart = clock.now
    await candidate.open(chat)
    let openTime = clock.now - openStart
    let atBottomAfterOpen = candidate.isAtBottom
    let openImage = await candidate.snapshot()
    _ = await candidate.frameTimes()

    let frames = FrameClock()
    frames.start(on: candidate.view)
    let events = Fixture.stream(count: seconds * 100)
    var longestApply = Duration.zero
    let streamStart = clock.now
    for (index, event) in events.enumerated() {
        let due = streamStart + .milliseconds(10 * index)
        if clock.now < due { try? await clock.sleep(until: due) }
        let before = clock.now
        candidate.apply(event)
        longestApply = max(longestApply, clock.now - before)
        chat.apply(event)
    }
    let streamTime = clock.now - streamStart
    await candidate.settle()
    frames.stop()
    let own = await candidate.frameTimes()
    let times = own.isEmpty ? frames.times : own

    var steps: [Double] = []
    for index in times.indices.dropFirst() { steps.append((times[index] - times[index - 1]) * 1000) }
    let sorted = steps.sorted()
    let period = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    let dropped = steps.filter { $0 > period * 1.5 }.count
    let longest = sorted.last ?? 0

    let atBottom = candidate.isAtBottom
    let endImage = await candidate.snapshot()
    let copied = await candidate.selectLastBlockAndCopy()
    let expected = chat.messages.last?.blocks.last?.text ?? ""
    let copyRight = copied.trimmingCharacters(in: .whitespacesAndNewlines) == expected.trimmingCharacters(in: .whitespacesAndNewlines)
    let memory = footprintMB()
    let web = max(0, webContentMB() - webBefore)

    if let out {
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            if let openImage { try Harness.png(openImage, to: out.appendingPathComponent("open.png")) }
            if let endImage { try Harness.png(endImage, to: out.appendingPathComponent("end.png")) }
        } catch {
            FileHandle.standardError.write(Data("chatbench: cannot write the snapshots: \(error)\n".utf8))
        }
    }
    window.close()

    func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
    let openMS = ms(openTime)
    let pass = openMS < 100 && dropped == 0 && !steps.isEmpty && atBottomAfterOpen && atBottom && memory + web < 300 && copyRight
        && (endImage.map(Harness.colorCount) ?? 0) > 8
    return [
        "candidate": C.name,
        "open_ms": (openMS * 10).rounded() / 10,
        "at_bottom_after_open": atBottomAfterOpen,
        "stream_events": events.count,
        "stream_seconds": (ms(streamTime) / 100).rounded() / 10,
        "longest_apply_ms": (ms(longestApply) * 100).rounded() / 100,
        "frames": times.count,
        "frames_from": own.isEmpty ? "display link of the bench" : "the candidate",
        "frame_ms": (period * 100).rounded() / 100,
        "longest_frame_ms": (longest * 100).rounded() / 100,
        "dropped_frames": dropped,
        "at_bottom_at_end": atBottom,
        "copy_right": copyRight,
        "memory_mb": memory.rounded(),
        "web_content_mb": web.rounded(),
        "pass": pass,
    ]
}

let arguments = CommandLine.arguments
func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}
let seconds = value(after: "--seconds").flatMap(Int.init) ?? 10
let out = value(after: "--out").map { URL(fileURLWithPath: $0) }
guard arguments.count > 1, ["a", "b", "c"].contains(arguments[1]), seconds > 0 else {
    FileHandle.standardError.write(Data("usage: chatbench <a|b|c> [--seconds <n>] [--out <folder>]\n".utf8))
    exit(2)
}

let app = NSApplication.shared
// No Dock icon, and the app never becomes the active one.
app.setActivationPolicy(.accessory)
Task { @MainActor in
    let result: [String: Any]
    switch arguments[1] {
    case "a": result = await run(CandidateA.self, seconds: seconds, out: out)
    case "b": result = await run(CandidateB.self, seconds: seconds, out: out)
    default: result = await run(CandidateC.self, seconds: seconds, out: out)
    }
    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
        print(String(decoding: data, as: UTF8.self))
    }
    exit(result["pass"] as? Bool == true ? 0 : 1)
}
app.run()
