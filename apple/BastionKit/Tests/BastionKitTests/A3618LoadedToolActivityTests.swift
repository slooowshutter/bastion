import Testing
@testable import BastionKit

@Test func a3618_pendingIsNotActiveAndTheNewestTerminalStateHasNoGuessedDuration() {
    func activity(_ status: ToolLineStatus, pending: Bool = false) -> LoadedToolActivity {
        let line = ToolLine(id: "read", verb: "Read", name: "README", isPath: true, status: status,
                            command: "", output: "", outputCut: false, inputJSON: "")
        return LoadedToolActivity(LoadedToolCall(line: line, when: 1, inputCut: false, pending: pending))
    }
    let pending = activity(.running, pending: true)
    #expect(pending.pending && !pending.running && pending.label == "Pending")
    #expect(pending.summary(running: 0) == "Pending")
    #expect(activity(.running).running)
    #expect(activity(.done).summary(running: 0) == "Done")
    #expect(activity(.done).summary(running: 1) == "Running")
    #expect(activity(.failed).summary(running: 2) == "2 running")
    #expect(activity(.failed).label == "Failed")
    #expect(activity(.declined).failed && activity(.declined).word == "Denied")
    #expect(!activity(.cancelled).failed && activity(.cancelled).word == "Stopped")
}
