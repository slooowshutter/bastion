import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1206, the fix round of part 12's Mac screens: the live
// clock of the steps, their words for VoiceOver and their keyboard ring;
// the app's log of the pages "What each agent loads", "Agents ask before
// they act" and "Files and logs"; the sizes the host sends; what a Delete
// names; a host too old for the Files page; the units of the reader; the
// red and the disabled buttons of a light theme. Never on the screen.

/// A sample state of `StartStepsSamples` whose start has an ID of its own:
/// the list keeps when each step began by start (`StartStepsContainer`).
private func a1206Sample(_ name: String, startID: String) throws -> ChatState {
    var state = try #require(StartStepsSamples.state(name))
    state.startSteps?.startID = startID
    for index in state.entries.indices {
        guard case .start(var steps) = state.entries[index].body else { continue }
        steps.startID = startID
        state.entries[index].body = .start(steps)
        state.entries[index].id = "start-\(startID)"
    }
    return state
}

/// The working row of a sample state and the view of its steps, open, with "Full log".
@MainActor
private func a1206Steps(_ name: String, startID: String) throws -> (start: StartRow, view: NSView) {
    let rows = chatRows(try a1206Sample(name, startID: startID))
    let row = try #require(
        rows.lazy.compactMap { row -> WorkingRow? in
            if case .working(let working) = row, working.start != nil { return working }
            return nil
        }.last)
    let start = try #require(row.start)
    let view = StartStepsView.make(row, start: start, width: 620, open: true, expanded: [], fullLog: ("home", "chat-tie-rule")) { _ in }
    return (start, view)
}

// MARK: - The live clock (fix 1)

@MainActor @Test func a1206_aLiveStepCountsOnWhileTheStepsOfManyOtherStartsCome() throws {
    let begin = Date(timeIntervalSince1970: 1_795_400_000)
    var now = begin
    StartStepsContainer.now = { now }
    defer { StartStepsContainer.now = { Date() } }

    let live = StartStepsContainer()
    var shown = ""
    live.follow(NSTextField(), clock: StartClock(sinceMs: 0, atEventMs: 5_000), start: "a1206-live", step: "mcp") { shown = $0 }
    #expect(shown == "5.0 s")
    // Forty other starts: more than the list keeps.
    for index in 0..<40 {
        StartStepsContainer().follow(NSTextField(), clock: StartClock(sinceMs: 0, atEventMs: 100), start: "a1206-other-\(index)", step: "mcp") { _ in }
    }
    now = begin.addingTimeInterval(1.2)
    live.tick()
    #expect(shown == "6.2 s", "the view on the screen counts on, never from 0.0 s")
    // A view made again at the next event of that step counts from that event's own clock.
    var again = ""
    StartStepsContainer().follow(NSTextField(), clock: StartClock(sinceMs: 0, atEventMs: 6_200), start: "a1206-live", step: "mcp") { again = $0 }
    #expect(again == "6.2 s")
}

@MainActor @Test func a1206_theStepsOfTheStartThatComesAreNeverLetGo() throws {
    let begin = Date(timeIntervalSince1970: 1_795_400_000)
    var now = begin
    StartStepsContainer.now = { now }
    defer { StartStepsContainer.now = { Date() } }
    // More steps of one start than the list keeps (a host that sends many): none of them goes.
    for index in 0..<40 {
        StartStepsContainer().follow(NSTextField(), clock: StartClock(sinceMs: 0, atEventMs: 1_000), start: "a1206-same", step: "s\(index)") { _ in }
    }
    now = begin.addingTimeInterval(2)
    var first = ""
    StartStepsContainer().follow(NSTextField(), clock: StartClock(sinceMs: 0, atEventMs: 9_000), start: "a1206-same", step: "s0") { first = $0 }
    #expect(first == "3.0 s", "goes on from where it was, not from the later event")
}

@MainActor @Test func a1206_aStepWithNoTimeOfItsEventCountsFromItsStartOnTheHostsClock() throws {
    let begin = Date(timeIntervalSince1970: 1_795_400_000)
    StartStepsContainer.now = { begin }
    defer { StartStepsContainer.now = { Date() } }
    var shown = ""
    let since = UInt64(begin.timeIntervalSince1970 * 1000) - 2_500
    StartStepsContainer().follow(NSTextField(), clock: StartClock(sinceMs: since, atEventMs: nil), start: "a1206-no-ts", step: "spawn") { shown = $0 }
    #expect(shown == "2.5 s")
}

// MARK: - VoiceOver and the keyboard (fix 6)

@MainActor @Test func a1206_eachStepSaysItsStateInWords() throws {
    let (failed, view) = try a1206Steps("auth-error", startID: "a1206-words-failed")
    func spoken(_ start: StartRow, _ root: NSView, _ step: String) -> String? {
        guard let row = find(root, StartStepsID.step(start.key, step)), row.isAccessibilityElement() else { return nil }
        return row.accessibilityLabel()
    }
    #expect(spoken(failed, view, "first_reply") == "First reply, failed, 9.4 s")
    #expect(spoken(failed, view, "prepare") == "Prepare workspace, done, 0.1 s")
    #expect(spoken(failed, view, "spawn") == "Start Claude, 2.1.322, done, 0.3 s")
    #expect(spoken(failed, view, "hooks") == "Startup hooks, 5/5, done, 3.4 s")
    // The parts of a row are not read a second time.
    let parts = try #require(find(view, StartStepsID.step(failed.key, "first_reply"))).subviews
    #expect(!parts.isEmpty && parts.allSatisfy { !$0.isAccessibilityElement() })

    // While the start runs: the step that runs with its time, counting; the next one waits.
    let begin = Date(timeIntervalSince1970: 1_795_400_000)
    var now = begin
    StartStepsContainer.now = { now }
    defer { StartStepsContainer.now = { Date() } }
    let (running, live) = try a1206Steps("collapsed", startID: "a1206-words-running")
    #expect(spoken(running, live, "mcp") == "MCP servers, 2 connected, 34 need sign-in, 9 failed, 7 connecting, running, 12 s")
    #expect(spoken(running, live, "first_reply") == "First reply, waiting")
    now = begin.addingTimeInterval(3)
    try #require(live as? StartStepsContainer).tick()
    #expect(spoken(running, live, "mcp")?.hasSuffix("running, 15 s") == true)

    // A start that failed before its last step: that one was not reached.
    var stopped = try #require(failed.steps.last)
    stopped.mark = .pending
    #expect(StartStepsView.spokenStep(stopped, done: true, time: "") == "First reply, not reached")
}

@MainActor @Test func a1206_theControlsOfTheStepsShowTheKeyboardsRing() throws {
    let (start, view) = try a1206Steps("cause", startID: "a1206-ring")
    var ids = [StartStepsID.head(start.key), StartStepsID.fullLog(start.key), StartStepsID.servers(start.key)]
    ids += ["failed", "needs_auth", "connected"].map { StartStepsID.group(start.key, $0) }
    ids.append(StartStepsID.showAll(start.key))
    for id in ids {
        let control = try #require(find(view, id) as? NSButton, "no control \(id)")
        #expect(control.focusRingType != .none, "\(id)")
        #expect(control.focusRingMaskBounds == control.bounds && !control.bounds.isEmpty, "\(id)")
    }
    // Open or closed is said too, not only drawn by a chevron.
    #expect(try #require(find(view, StartStepsID.head(start.key))).isAccessibilityExpanded())
    #expect(try !#require(find(view, StartStepsID.group(start.key, "failed"))).isAccessibilityExpanded())
    #expect(try #require(find(view, StartStepsID.group(start.key, "connected"))).isAccessibilityExpanded())
}

// MARK: - The app's log (fix 3)

/// Every call of a `Logger` in `source`, from its name to its closing parenthesis.
private func a1206LoggerCalls(_ source: String) -> [String] {
    let characters = Array(source)
    var calls: [String] = []
    var index = 0
    let text = source as NSString
    let pattern = try? NSRegularExpression(pattern: #"[A-Za-z]+Logger\.(error|info|notice|debug|warning|fault|log)\("#)
    for match in pattern?.matches(in: source, range: NSRange(location: 0, length: text.length)) ?? [] {
        // The offsets of `NSString` are UTF-16; the sources of these pages hold characters outside ASCII.
        let start = source.distance(from: source.startIndex, to: String.Index(utf16Offset: match.range.location, in: source))
        let open = source.distance(from: source.startIndex, to: String.Index(utf16Offset: match.range.location + match.range.length, in: source))
        guard start >= index else { continue }
        var depth = 1
        var end = open
        while end < characters.count, depth > 0 {
            if characters[end] == "(" { depth += 1 }
            if characters[end] == ")" { depth -= 1 }
            end += 1
        }
        calls.append(String(characters[start..<end]))
        index = end
    }
    return calls
}

/// The interpolations `\(…)` of a call, without their `\(` and `)`.
private func a1206Interpolations(_ call: String) -> [String] {
    let characters = Array(call)
    var found: [String] = []
    var index = 0
    while index + 1 < characters.count {
        guard characters[index] == "\\", characters[index + 1] == "(" else {
            index += 1
            continue
        }
        var depth = 1
        var end = index + 2
        while end < characters.count, depth > 0 {
            if characters[end] == "(" { depth += 1 }
            if characters[end] == ")" { depth -= 1 }
            end += 1
        }
        found.append(String(characters[(index + 2)..<(end - 1)]))
        index = end
    }
    return found
}

@Test func a1206_thePagesLogTheNamesOfTheirCommandsAndKeepTheRestPrivate() throws {
    let pages = repoRoot.appendingPathComponent("apple/MacApp/Sources/PitwallMacUI/Settings/Pages")
    let files = ["AgentLoadsState", "AgentLoadsPage", "AgentLoadsShown", "ApprovalsModes", "ApprovalsModesView", "FilesAndLogsFeed", "FilesAndLogsPage", "FilesAndLogsReader"]
    // What may be public: the name of a command or of an action, the kind of a file.
    let open: Set<String> = ["Self.name(of: command)", "Self.busyText(of: action)", "self.kind"]
    var calls = 0
    for file in files {
        let source = try String(contentsOf: pages.appendingPathComponent("\(file).swift"), encoding: .utf8)
        // NSLog writes every argument in public.
        for word in ["NSLog(", "print(", "os_log("] { #expect(!source.contains(word), "\(file) uses \(word)") }
        for call in a1206LoggerCalls(source) {
            calls += 1
            for part in a1206Interpolations(call) {
                if part.hasSuffix(", privacy: .private") { continue }
                let shown = part.replacingOccurrences(of: ", privacy: .public", with: "")
                #expect(part.hasSuffix(", privacy: .public") && open.contains(shown), "\(file): \(part) is not private")
            }
        }
    }
    // The two pages that wrote with NSLog write with a Logger now.
    #expect(calls >= 11)
    let agents = try String(contentsOf: pages.appendingPathComponent("AgentLoadsState.swift"), encoding: .utf8)
    let approvals = try String(contentsOf: pages.appendingPathComponent("ApprovalsModes.swift"), encoding: .utf8)
    #expect(a1206LoggerCalls(agents).count == 6 && a1206LoggerCalls(approvals).count == 2)
}

// MARK: - The Files page

private func a1206File(_ kind: String, _ path: String, size: UInt64, writing: Bool = false, files: UInt32 = 1, chat: String = "") -> PWLogFile {
    var file = PWLogFile()
    file.kind = kind
    file.id = "\(kind):\(path)"
    file.path = "/opt/pitwall/\(path)"
    file.size = size
    file.modifiedMs = 1_795_357_380_000
    file.writing = writing
    file.files = files
    file.chatID = chat
    file.deletable = kind == "claude_debug"
    file.clearable = FilesKind.logs.contains(kind)
    return file
}

private let a1206Host = FilesHost(id: "home", name: "Home Mac", isLocal: false, isReady: true)

@MainActor @Test func a1206_theSizesOfTheHostAddUpToTheLargestNeverTrap() throws {
    var list = PWLogFiles()
    list.files = [
        a1206File("claude_debug", "state/chats/c1/claude-3.txt", size: .max, files: 3, chat: "c1"),
        a1206File("claude_debug", "state/chats/c2/claude-1.txt", size: .max, chat: "c2"),
        a1206File("engine_log", "state/pitwalld.log", size: .max - 1),
        a1206File("engine_log", "state/pitwalld.log.1", size: 2),
    ]
    let facts = FilesPageFacts.make(
        hosts: [a1206Host], hostID: "home", list: list, listError: nil, reading: false, titles: [:], nowMs: 1_795_357_380_000, pending: .init())
    #expect(facts.groups.first { $0.id == "claude_debug" }?.total == .max)
    #expect(facts.groups.first { $0.id == "engine_log" }?.total == .max)
    #expect(facts.groups.first { $0.id == "claude_debug" }?.summary.isEmpty == false)
}

@MainActor @Test func a1206_aDeleteNamesOnlyWhatGoes() throws {
    func entry(writing: Bool, files: UInt32, title: String? = "Fix the login redirect") -> FilesEntry {
        FilesPageFacts.entry(
            of: a1206File("claude_debug", "state/chats/c1/claude-3.txt", size: 4_381_224, writing: writing, files: files, chat: "c1"),
            kind: FilesKind(raw: "claude_debug"), hostID: "home", isLocal: false, titles: title.map { ["c1": $0] } ?? [:], nowMs: 1_795_357_380_000)
    }
    // While Claude writes the newest file, the host keeps it: the older ones go, with no size (the entry's counts it).
    #expect(
        FilesAndLogsFeed.question(.delete, entry(writing: true, files: 3))
            == "Delete the 2 older Claude debug files of “Fix the login redirect”? The one Claude writes now stays.")
    #expect(
        FilesAndLogsFeed.question(.delete, entry(writing: true, files: 2))
            == "Delete the older Claude debug file of “Fix the login redirect”? The one Claude writes now stays.")
    // No count from the host: none said.
    #expect(
        FilesAndLogsFeed.question(.delete, entry(writing: true, files: 0, title: nil))
            == "Delete the older Claude debug files of chat c1? The one Claude writes now stays.")
    // Nothing written now: all of them, with their size.
    #expect(
        FilesAndLogsFeed.question(.delete, entry(writing: false, files: 3))
            == "Delete the 3 Claude debug files of “Fix the login redirect” (\(FilesFormat.size(4_381_224)))? The chat stays; Claude writes a new file at its next start.")
}

@MainActor @Test func a1206_aHostTooOldForTheFilesPageSaysToUpdateIt() throws {
    var answers: [String] = []
    let source = FilesSource(
        hosts: { [a1206Host] }, current: { "home" }, chatTitles: { _ in [:] },
        send: { _, _, done in done(.failure(DashboardCommandFailure(answers.isEmpty ? "unknown" : answers.removeFirst()))) })
    for (words, outdated) in [("This command needs protocol 2.", true), ("the command has no body", true), ("the disk is full", false)] {
        answers = [words]
        let feed = FilesAndLogsFeed(source: source)
        feed.appeared()
        #expect(feed.facts.phase == (outdated ? .outdated : .failed(words)), "\(words)")
    }
}

@MainActor @Test func a1206_theReaderSaysItsSizesInOneUnit() throws {
    // Of 1024 × 1024 bytes, as the retention's MB and "the last 16 MB" (CONTRACTS-12.md 10.4).
    #expect(FilesFormat.size(24 * 1_048_576) == "24 MB")
    #expect(FilesReading.viewMost == FilesFormat.size(Limits.logViewMaxBytes) && FilesReading.viewMost == "16 MB")
    let size: UInt64 = 24 * 1_048_576
    var asked: [PWReadLogFile] = []
    var done: [@MainActor (FilesSource.Answer) -> Void] = []
    let reading = FilesReading(
        hostID: "home", hostName: "Home Mac", entryID: "engine_log:state/pitwalld.log", kind: "engine_log", name: "pitwalld.log",
        path: "/opt/pitwall/state/pitwalld.log", size: size,
        send: { _, command, answer in
            if case .readLogFile(let read) = command { asked.append(read) }
            done.append(answer)
        })
    reading.start()
    while let answer = done.first, let read = asked.first {
        done.removeFirst()
        asked.removeFirst()
        var chunk = PWLogChunk()
        chunk.id = read.id
        chunk.offset = read.offset
        chunk.size = size
        chunk.data = Data(repeating: 0x0A, count: Int(min(UInt64(Limits.logReadMaxBytes), size - read.offset)))
        answer(.success(.logChunk(chunk)))
    }
    #expect(reading.state == .done && reading.isCut)
    #expect(reading.status == "Showing the last 16 MB of 24 MB, from Home Mac. Read-only.")
}

// MARK: - A light theme (the pictures)

/// The relative luminance of WCAG 2.
private func a1206Luminance(_ rgb: RGB) -> Double {
    func channel(_ value: UInt8) -> Double {
        let c = Double(value) / 255
        return c <= 0.039_28 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(rgb.red) + 0.7152 * channel(rgb.green) + 0.0722 * channel(rgb.blue)
}

private func a1206Contrast(_ a: RGB, _ b: RGB) -> Double {
    let (x, y) = (a1206Luminance(a), a1206Luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

@MainActor @Test func a1206_onALightThemeTheRedAndTheAmberOfATextAreReadable() throws {
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: "pitwall.test.a1206.\(UUID().uuidString)")))
    style.select("graphite")
    let dark = style.tokens
    style.setCustom(
        ThemeCustom(colors: [
            .window: RGB(red: 0xf3, green: 0xf2, blue: 0xef), .sheet: RGB(red: 0xfb, green: 0xfa, blue: 0xf8),
            .raised: RGB(red: 0xe6, green: 0xe4, blue: 0xdf), .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c),
            .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
        ]), for: "graphite")
    let light = style.tokens
    #expect(!AgentsMetrics.isLight(dark) && AgentsMetrics.isLight(light))
    #expect(AgentsMetrics.red(dark) == Color(AgentsMetrics.red) && AgentsMetrics.red(light) == Color(AgentsMetrics.redOnLight))
    // Text on the page and on its sheet, at the contrast of WCAG AA; the web's red was not.
    #expect(AgentsMetrics.amber(dark) == Color(AgentsMetrics.amber) && AgentsMetrics.amber(light) == Color(AgentsMetrics.amberOnLight))
    for page in [light.window, light.sheet] {
        #expect(a1206Contrast(AgentsMetrics.redOnLight, page) >= 4.5 && a1206Contrast(AgentsMetrics.amberOnLight, page) >= 4.5)
        #expect(a1206Contrast(AgentsMetrics.red, page) < 4.5 && a1206Contrast(AgentsMetrics.amber, page) < 4.5)
    }
}

// MARK: - The end of a failed turn, on the Dashboard

@MainActor @Test func a1206_needsYouKeepsTheWordsOfATurnThatSaysFailedItself() throws {
    let box = A959States()
    // The turn's end says "Failed to authenticate: …" alone now: its words still reach the card.
    let (window, dashboard) = try a959Window(box) { chips, box in
        let hosts = a959Hosts(chips, box)
        if case .turn(var turn)? = box.states["c-fail"]?.entries.first?.body {
            turn.completed?.errorMessage = "Failed to authenticate: OAuth session expired and could not be refreshed"
            box.states["c-fail"]?.entries[0].body = .turn(turn)
        }
        return hosts
    }
    let item = try a959Item(dashboard, "c-fail")
    #expect(item.title == "The last turn failed: Failed to authenticate: OAuth session expired and could not be refreshed")
    withExtendedLifetime(window) {}
}
