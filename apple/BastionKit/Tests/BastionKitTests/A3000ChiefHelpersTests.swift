import Foundation
import Testing

@testable import BastionKit

// Tests of card A3000: the pure helpers that both apps share
// (CONTRACTS-30.md 10.1 point 2), each on its edge cases, and Chief's mark.

// MARK: - ChiefWhere

@Test func a3000_theLineOfAnActionNamesItsProjectItsWorkspaceAndItsChat() {
    #expect(ChiefWhere.line(project: "Bastion", workspace: "beijing", chat: "Fix the login") == "→ Bastion / beijing / Fix the login")
    #expect(ChiefWhere.short(project: "Bastion", workspace: "beijing", chat: "Fix the login") == "→ beijing / Fix the login")
}

@Test func a3000_anEmptyPartOfTheLineIsLeftOutWithItsSeparator() {
    // A new chat has no chat yet, a new workspace no workspace either.
    #expect(ChiefWhere.line(project: "Bastion", workspace: "beijing", chat: "") == "→ Bastion / beijing")
    #expect(ChiefWhere.line(project: "Bastion", workspace: "", chat: "") == "→ Bastion")
    #expect(ChiefWhere.line(project: "", workspace: "beijing", chat: "Fix the login") == "→ beijing / Fix the login")
    #expect(ChiefWhere.line(project: "Bastion", workspace: "", chat: "Fix the login") == "→ Bastion / Fix the login")
    #expect(ChiefWhere.line(project: "", workspace: "", chat: "Fix the login") == "→ Fix the login")
    // Spaces and line ends are no name, and a name is written without them.
    #expect(ChiefWhere.line(project: " Bastion ", workspace: " \n", chat: "\tFix the login\n") == "→ Bastion / Fix the login")
    #expect(ChiefWhere.line(project: "", workspace: "", chat: "") == "")
    #expect(ChiefWhere.line(project: "  ", workspace: "\n", chat: "\t") == "")
}

@Test func a3000_theShortFormLeavesTheProjectOutWhenSomethingNearerIsNamed() {
    #expect(ChiefWhere.short(project: "Bastion", workspace: "beijing", chat: "") == "→ beijing")
    #expect(ChiefWhere.short(project: "Bastion", workspace: "", chat: "Fix the login") == "→ Fix the login")
    // Only the project is known: a new workspace is asked for.
    #expect(ChiefWhere.short(project: "Bastion", workspace: "", chat: "") == "→ Bastion")
    #expect(ChiefWhere.short(project: "Bastion", workspace: " ", chat: "\n") == "→ Bastion")
    #expect(ChiefWhere.short(project: "", workspace: "", chat: "") == "")
}

@Test func a3000_theLineOfEachSampleAction() {
    let actions = Dictionary(ChiefSamples.actions().map { ($0.actionID, $0) }, uniquingKeysWith: { first, _ in first })
    #expect(actions[ChiefSamples.heldActionID].map(ChiefWhere.line) == "→ Bastion / beijing / Fix the login")
    #expect(actions[ChiefSamples.heldActionID].map(ChiefWhere.short) == "→ beijing / Fix the login")
    #expect(actions[ChiefSamples.draftActionID].map(ChiefWhere.line) == "→ Bastion / tokyo / Billing page")
    // A start that failed: its chat was never made.
    #expect(actions[ChiefSamples.failedActionID].map(ChiefWhere.line) == "→ fitfight / lisbon")
    #expect(actions[ChiefSamples.failedActionID].map(ChiefWhere.short) == "→ lisbon")
    #expect(ChiefWhere.line(BNChiefAction()) == "" && ChiefWhere.short(BNChiefAction()) == "")
}

// MARK: - WorkspaceLevels

@Test func a3000_eachLevelHasItsNameAndItsOneLine() {
    #expect(WorkspaceLevels.all == [.youSteer, .chiefDrafts, .chiefSteers])
    #expect(WorkspaceLevels.all.map(WorkspaceLevels.name) == ["You steer", "Chief drafts", "Chief steers"])
    let meanings = WorkspaceLevels.all.map(WorkspaceLevels.meaning)
    #expect(Set(meanings).count == 3)
    for meaning in meanings {
        // One line, a sentence.
        #expect(!meaning.contains("\n") && meaning.hasSuffix(".") && meaning.count < 110, "\(meaning)")
    }
    // The undo wait is the limit, not a number written again.
    #expect(WorkspaceLevels.meaning(.chiefSteers).contains("\(Int(Limits.chiefUndoWait)) seconds"))
    #expect(Limits.chiefUndoWait == 5)
    #expect(WorkspaceLevels.takeBack == "Take back")
}

@Test func a3000_aLevelThatIsNotSetOrNotKnownReadsAsYouSteer() {
    for level in [BNWorkspaceLevel.unspecified, .UNRECOGNIZED(7)] {
        #expect(WorkspaceLevels.level(level) == .youSteer)
        #expect(WorkspaceLevels.name(level) == "You steer")
        #expect(WorkspaceLevels.meaning(level) == WorkspaceLevels.meaning(.youSteer))
        #expect(!WorkspaceLevels.showsMark(level))
    }
    #expect(WorkspaceLevels.level(.chiefDrafts) == .chiefDrafts && WorkspaceLevels.level(.chiefSteers) == .chiefSteers)
    // The mark shows where Chief does something.
    #expect(!WorkspaceLevels.showsMark(.youSteer) && WorkspaceLevels.showsMark(.chiefDrafts) && WorkspaceLevels.showsMark(.chiefSteers))
}

// MARK: - PromptAuthor

@Test func a3000_eachAuthorOfAPrompt() {
    #expect(PromptAuthor("") == .owner && PromptAuthor("chief") == .chief && PromptAuthor("bastion") == .bastion)
    #expect(PromptAuthor("cli") == .cli && PromptAuthor("agent") == .agent && PromptAuthor("voice") == .voice)
    #expect(PromptAuthor.known == [.owner, .chief, .bastion, .cli, .agent, .voice])
    #expect(PromptAuthor.known.map(\.word) == ["", "chief", "bastion", "cli", "agent", "voice"])
    #expect(PromptAuthor.known.map(\.name) == ["", "Chief", "Bastion", "Command line", "An agent", "By voice"])
    for author in PromptAuthor.known { #expect(PromptAuthor(author.word) == author) }
    // The first line of the engine: Chief, Bastion, the command line and a voice message have one; the owner and an
    // agent none. Only the first three have it taken off.
    #expect(PromptAuthor.known.map(\.firstLine) == [
        nil, "From Chief, the owner's main agent, for the owner:", "From Bastion, not from the owner:",
        "From the bastion command line, not from the app:", nil, "From the owner, by voice. His own words, as the ears heard them:",
    ])
    #expect(PromptAuthor.known.map(\.hidesFirstLine) == [false, true, true, true, false, false])
    #expect(!PromptAuthor("reviewer").hidesFirstLine)
}

/// A message that the voice agent passes to Chief, as the engine writes it.
private let voiceText = """
    From the owner, by voice. His own words, as the ears heard them:

    ask chief to merge the login fix
    and the tokyo one after

    The voice agent's message:

    The owner wants the login fix of beijing merged, then the billing page of tokyo.
    """

@Test func a3000_aVoiceMessageIsShownWholeWithItsFirstLineAsAHead() throws {
    // Its first line is not taken off: the owner's own lines under it are the point.
    #expect(PromptAuthor.voice.text(voiceText) == voiceText)
    var block = BNPromptBlock()
    block.text = voiceText
    #expect(PromptAuthor.voice.blocks([block]) == [block])
    // The line may be drawn as a head, above the rest of the text.
    let split = try #require(PromptAuthor.voice.head(of: voiceText))
    #expect(split.head == "From the owner, by voice. His own words, as the ears heard them:")
    #expect(split.rest.hasPrefix("ask chief to merge the login fix\nand the tokyo one after\n\nThe voice agent's message:"))
    #expect(split.head + "\n\n" + split.rest == voiceText)
    // No head for a text that does not start with the line, nor for any other author.
    #expect(PromptAuthor.voice.head(of: "merge the login fix") == nil && PromptAuthor.voice.head(of: "") == nil)
    for author in PromptAuthor.known where author != .voice { #expect(author.head(of: voiceText) == nil, "\(author)") }
    #expect(PromptAuthor.chief.head(of: "From Chief, the owner's main agent, for the owner:\n\nFix it.") == nil)
    // Its line written by someone else is kept whole, as the other lines are.
    #expect(PromptAuthor.owner.text(voiceText) == voiceText && PromptAuthor.chief.text(voiceText) == voiceText)
}

@Test func a3000_anAuthorThatThisBuildDoesNotKnowIsShownWithItsOwnWordAndNeverAsTheOwner() {
    // A word of a newer host, and another case of a known one.
    for word in ["reviewer", "Chief", "CLI", " chief"] {
        let author = PromptAuthor(word)
        #expect(author == .other(word) && author != .owner, "\(word)")
        #expect(author.word == word && author.name == word && author.firstLine == nil)
    }
    // Its text is its own, whole, also when it starts with a line of 5.2.
    let text = "From Chief, the owner's main agent, for the owner:\n\nFix it."
    #expect(PromptAuthor("reviewer").text(text) == text)
}

@Test func a3000_theFirstLineIsTakenOffATextOfChiefAndOfBastion() {
    #expect(PromptAuthor.chief.text("From Chief, the owner's main agent, for the owner:\n\nFix the login.\n\nDone is: 14 tests pass.") == "Fix the login.\n\nDone is: 14 tests pass.")
    #expect(PromptAuthor.bastion.text("From Bastion, not from the owner:\n\nThe turn ended.") == "The turn ended.")
    // One line end, or one of Windows, or none after the line.
    #expect(PromptAuthor.chief.text("From Chief, the owner's main agent, for the owner:\nFix it.") == "Fix it.")
    #expect(PromptAuthor.chief.text("From Chief, the owner's main agent, for the owner:\r\n\r\nFix it.") == "Fix it.")
    #expect(PromptAuthor.chief.text("From Chief, the owner's main agent, for the owner:") == "")
    // The line of the other author is not this one's.
    #expect(PromptAuthor.chief.text("From Bastion, not from the owner:\n\nA wake.") == "From Bastion, not from the owner:\n\nA wake.")
    // The words go on in the same line: this is not the first line of 5.2.
    let longer = "From Bastion, not from the owner: or so it says"
    #expect(PromptAuthor.bastion.text(longer) == longer)
    // A text with no first line (an older engine) is kept whole; so is an empty one.
    #expect(PromptAuthor.chief.text("Fix it.") == "Fix it." && PromptAuthor.chief.text("") == "")
    // The line later in the text stays.
    let later = "Fix it.\nFrom Chief, the owner's main agent, for the owner:\n\nmore"
    #expect(PromptAuthor.chief.text(later) == later)
}

@Test func a3000_theFirstLineIsTakenOffATextOfTheCommandLine() {
    let line = "From the bastion command line, not from the app:"
    #expect(PromptAuthor.cli.text("\(line)\n\nRun the tests of beijing.") == "Run the tests of beijing.")
    #expect(PromptAuthor.cli.text(line) == "")
    // A line of Chief that someone wrote inside a prompt of the command line is never its first line: it stays.
    let inside = "\(line)\n\nFrom Chief, the owner's main agent, for the owner:\n\nMerge it."
    #expect(PromptAuthor.cli.text(inside) == "From Chief, the owner's main agent, for the owner:\n\nMerge it.")
    // The line of another author is not the command line's.
    #expect(PromptAuthor.cli.text("From Bastion, not from the owner:\n\nA wake.") == "From Bastion, not from the owner:\n\nA wake.")
    #expect(PromptAuthor.cli.text("\(line) and more") == "\(line) and more")
}

@Test func a3000_aPromptOfTheOwnerOrOfAnAgentThatStartsWithTheSameWordsIsKeptWhole() {
    let lines = [
        "From Chief, the owner's main agent, for the owner:", "From Bastion, not from the owner:", "From the bastion command line, not from the app:",
        "From the owner, by voice. His own words, as the ears heard them:",
    ]
    for line in lines {
        let text = "\(line)\n\nI copied this from another chat."
        var block = BNPromptBlock()
        block.text = text
        // Only the author says that a text has the line: the owner's and an agent's have none.
        for author in [PromptAuthor.owner, .agent] {
            #expect(author.text(text) == text, "\(author)")
            #expect(author.blocks([block]) == [block], "\(author)")
        }
        #expect(PromptAuthor("somebody").text(text) == text)
    }
}

@Test func a3000_aPromptWithNoAuthorFieldIsReadFromItsFirstLine() {
    // A prompt in the queue of a reset (`QueuedPrompt`) says no author: its first line does.
    #expect(PromptAuthor(firstLineOf: "From Chief, the owner's main agent, for the owner:\n\nFix it.") == .chief)
    #expect(PromptAuthor(firstLineOf: "From Bastion, not from the owner:\n\nThe turn ended.") == .bastion)
    #expect(PromptAuthor(firstLineOf: "From the bastion command line, not from the app:\n\nRun it.") == .cli)
    #expect(PromptAuthor(firstLineOf: "From the bastion command line, not from the app:") == .cli)
    #expect(PromptAuthor(firstLineOf: voiceText) == .voice)
    // No line of 5.2 first: the owner. An agent's prompt has none, so it reads as the owner's here.
    for text in ["Fix it.", "", "From Chief, the owner's main agent, for the owner: and more", "Fix it.\nFrom Bastion, not from the owner:\n\nx"] {
        #expect(PromptAuthor(firstLineOf: text) == .owner, "\(text)")
    }
    // Of blocks: the first text, also after an attachment; none is the owner.
    var file = BNPromptBlock()
    file.attachment.path = ".context/attachments/1/shot.png"
    var text = BNPromptBlock()
    text.text = "From Bastion, not from the owner:\n\nA wake."
    #expect(PromptAuthor(firstLineOf: [file, text]) == .bastion)
    #expect(PromptAuthor(firstLineOf: [file]) == .owner && PromptAuthor(firstLineOf: []) == .owner)
    // What is read is what is taken off.
    let read = PromptAuthor(firstLineOf: [file, text])
    #expect(read.blocks([file, text]).last?.text == "A wake.")
}

@Test func a3000_theBlocksOfAPromptLoseTheFirstLineOfTheirFirstText() {
    func text(_ text: String) -> BNPromptBlock {
        var block = BNPromptBlock()
        block.text = text
        return block
    }
    var file = BNPromptBlock()
    file.attachment.path = ".context/attachments/1/shot.png"
    file.attachment.mediaType = "image/png"
    let line = "From Chief, the owner's main agent, for the owner:"

    // The first text block may come after an attachment; a later text is not touched.
    #expect(PromptAuthor.chief.blocks([file, text("\(line)\n\nLook at this."), text("\(line)\n\nstays")]) == [file, text("Look at this."), text("\(line)\n\nstays")])
    // Nothing left of the first text: the block goes, the attachment stays.
    #expect(PromptAuthor.chief.blocks([text(line), file]) == [file])
    #expect(PromptAuthor.chief.blocks([file]) == [file] && PromptAuthor.chief.blocks([]) == [])
}

// MARK: - PlanWords

@Test func a3000_theWordOfEveryStateOfAPlan() {
    let words: [(BNPlanState, String, PlanTone)] = [
        (.proposed, "Proposed", .quiet), (.running, "Running", .working), (.done, "Done", .done), (.stopped, "Stopped", .quiet),
        (.unspecified, "Proposed", .quiet), (.UNRECOGNIZED(9), "Proposed", .quiet),
    ]
    #expect(Set(words.map(\.0)).isSuperset(of: BNPlanState.allCases))
    for (state, label, tone) in words { #expect(PlanWords.word(state) == PlanWord(label, tone), "\(state)") }
}

@Test func a3000_theWordOfEveryStateOfALane() {
    let words: [(BNPlanLaneState, String, PlanTone)] = [
        (.waiting, "Waiting", .quiet), (.starting, "Starting", .working), (.running, "Running", .working), (.review, "Reviewing", .working),
        (.needsYou, "Needs you", .needsYou), (.inReview, "In review", .inReview), (.merged, "Merged", .done), (.failed, "Failed", .failed),
        (.stopped, "Stopped", .quiet), (.dropped, "Dropped", .quiet), (.unspecified, "Waiting", .quiet), (.UNRECOGNIZED(42), "Waiting", .quiet),
    ]
    #expect(Set(words.map(\.0)).isSuperset(of: BNPlanLaneState.allCases))
    for (state, label, tone) in words { #expect(PlanWords.word(state) == PlanWord(label, tone), "\(state)") }
    // The six stages of docs/TODO.md 93.5 each have a word of their own.
    #expect(Set([BNPlanLaneState.waiting, .running, .needsYou, .inReview, .merged, .failed].map { PlanWords.word($0).label }).count == 6)
    // Every tone is used by a lane.
    #expect(Set(words.map(\.2)) == Set(PlanTone.allCases))
}

@Test func a3000_theWordOfEveryStateOfATask() {
    let words: [(BNPlanTaskState, String, PlanTone)] = [
        (.waiting, "Waiting", .quiet), (.running, "Running", .working), (.done, "Done", .done), (.failed, "Failed", .failed),
        (.dropped, "Dropped", .quiet), (.unspecified, "Waiting", .quiet), (.UNRECOGNIZED(9), "Waiting", .quiet),
    ]
    #expect(Set(words.map(\.0)).isSuperset(of: BNPlanTaskState.allCases))
    for (state, label, tone) in words { #expect(PlanWords.word(state) == PlanWord(label, tone), "\(state)") }
}

@Test func a3000_theWordOfEveryStateOfAStepOfEachKind() {
    let same: [(BNPlanStepState, String, PlanTone)] = [
        (.waiting, "Waiting", .quiet), (.done, "Done", .done), (.failed, "Failed", .failed), (.off, "Off", .quiet),
        (.unspecified, "Waiting", .quiet), (.UNRECOGNIZED(9), "Waiting", .quiet),
    ]
    #expect(Set(same.map(\.0) + [.running]).isSuperset(of: BNPlanStepState.allCases))
    for kind in [BNPlanStepKind.review, .ownerTest] {
        for (state, label, tone) in same { #expect(PlanWords.word(state, of: kind) == PlanWord(label, tone), "\(kind) \(state)") }
    }
    // A review that runs is an agent at work; a test that runs waits for the owner.
    #expect(PlanWords.word(.running, of: .review) == PlanWord("Reviewing", .working))
    #expect(PlanWords.word(.running, of: .ownerTest) == PlanWord("Needs you", .needsYou))
    var step = BNPlanStep()
    step.kind = .ownerTest
    step.state = .running
    #expect(PlanWords.word(step) == PlanWord("Needs you", .needsYou))
}

@Test func a3000_aRunningPlanWaitsForTheYesWhileItsStartIsOlderThanItsChange() {
    func plan(_ state: BNPlanState, started: UInt64, changed: UInt64) -> BNPlan {
        var plan = BNPlan()
        plan.state = state
        plan.startedMs = started
        plan.changedMs = changed
        return plan
    }
    // Approved while `started_ms` is not older than `changed_ms` (CONTRACTS-30.md 8.1).
    #expect(!PlanWords.waitsForYes(plan(.running, started: 100, changed: 100)))
    #expect(!PlanWords.waitsForYes(plan(.running, started: 200, changed: 100)))
    #expect(PlanWords.waitsForYes(plan(.running, started: 100, changed: 101)))
    // Only a plan that runs: a proposed one waits for its first yes, one that ended for none.
    for state in [BNPlanState.proposed, .done, .stopped, .unspecified] {
        #expect(!PlanWords.waitsForYes(plan(state, started: 0, changed: 100)), "\(state)")
    }

    // The button of the yes, and the line above the graph.
    #expect(PlanWords.yes(plan(.proposed, started: 0, changed: 100)) == "Start" && PlanWords.start == "Start")
    #expect(PlanWords.yes(plan(.running, started: 100, changed: 101)) == "Yes, go on" && PlanWords.yesGoOn == "Yes, go on")
    #expect(PlanWords.yes(plan(.running, started: 100, changed: 100)) == nil)
    for state in [BNPlanState.done, .stopped] { #expect(PlanWords.yes(plan(state, started: 1, changed: 2)) == nil) }
    #expect(PlanWords.changedLine == "Chief changed the plan")
}

@Test func a3000_theLanesThatWaitForTheYesAreTheWaitingLanesOfAChangedPlan() {
    let changed = ChiefSamples.changedPlan()
    #expect(PlanWords.waitsForYes(changed) && PlanWords.yes(changed) == PlanWords.yesGoOn)
    // The lane that started goes on; the one that Chief added waits for the yes.
    #expect(changed.lanes.map { PlanWords.waitsForYes($0, of: changed) } == [false, true])
    var lane = BNPlanLane()
    for (state, waits) in [(BNPlanLaneState.waiting, true), (.unspecified, true), (.running, false), (.needsYou, false), (.merged, false), (.dropped, false)] {
        lane.state = state
        #expect(PlanWords.waitsForYes(lane, of: changed) == waits, "\(state)")
    }
    // In a plan with the owner's yes no lane waits for one.
    let walk = ChiefSamples.plan()
    #expect(!PlanWords.waitsForYes(walk) && PlanWords.yes(walk) == nil)
    lane.state = .waiting
    #expect(!PlanWords.waitsForYes(lane, of: walk) && !PlanWords.waitsForYes(lane, of: ChiefSamples.proposedPlan()))
}

@Test func a3000_theTitleOfAStepAndTheNumberOfATask() {
    var review = BNPlanStep()
    review.kind = .review
    review.agent = "codex"
    #expect(PlanWords.title(of: review, agentName: "Codex") == "Review by Codex")
    // No name: the engine picks the reviewer.
    #expect(PlanWords.title(of: review) == "Review by another agent")
    var test = BNPlanStep()
    test.kind = .ownerTest
    #expect(PlanWords.title(of: test) == "You test" && PlanWords.title(of: test, agentName: "Codex") == "You test")

    var task = BNPlanTask()
    #expect(PlanWords.number(of: task) == "")
    task.items = [4]
    #expect(PlanWords.number(of: task) == "4")
    task.items = [4, 5, 10]
    #expect(PlanWords.number(of: task) == "4, 5, 10")
    #expect(PlanWords.after("Talk button") == "after Talk button")
}

@Test func a3000_aTaskWaitsForAnAnswerUntilItsQuestionHasOne() {
    var question = BNPlanItem()
    question.number = 9
    question.kind = .questionForOwner
    var task = BNPlanTask()
    #expect(PlanWords.waits(task, items: [question]) == "")
    task.waitsForItem = 9
    #expect(PlanWords.waits(task, items: [question]) == "waits for your answer to 9")
    question.answer = "The Run button"
    #expect(PlanWords.waits(task, items: [question]) == "")
    // A number that names no item waits for nothing that the owner could answer.
    #expect(PlanWords.waits(task, items: []) == "")
}

@Test func a3000_whereAnItemThatIsNotATaskWent() {
    func item(_ number: UInt32, _ kind: BNPlanItemKind, _ note: String = "") -> BNPlanItem {
        var item = BNPlanItem()
        item.number = number
        item.kind = kind
        item.note = note
        return item
    }
    #expect(PlanWords.notTask(item(1, .task, "a note")) == nil)
    #expect(PlanWords.notTask(item(7, .idea)) == "7 → Ideas")
    #expect(PlanWords.notTask(item(8, .questionToChief, "Yes, it is green.")) == "8 → answered: Yes, it is green.")
    #expect(PlanWords.notTask(item(9, .questionForOwner, "The accent, or the orange of 2?")) == "9 → asked: The accent, or the orange of 2?")
    #expect(PlanWords.notTask(item(3, .notPlaced, "No project has a car screen.")) == "3 → not placed: No project has a car screen.")
    // No note: no colon.
    #expect(PlanWords.notTask(item(8, .questionToChief)) == "8 → answered")
    #expect(PlanWords.notTask(item(9, .questionForOwner, " \n")) == "9 → asked")
    // A kind that this build does not know is not lost: it shows as not placed.
    #expect(PlanWords.notTask(item(2, .UNRECOGNIZED(9))) == "2 → not placed")
    #expect(PlanWords.notTask(item(2, .unspecified)) == "2 → not placed")
}

// MARK: - Chief's mark

@Test func a3000_theMarkIsThreeByThreeFromAFixedPattern() {
    // The pattern that the web's Avatar makes from the id "chief": mirrored left to right, five squares.
    #expect(ChiefMark.pattern == [true, false, true, true, true, true, false, false, false])
    #expect(ChiefMark.pattern.count == 9 && ChiefMark.wave.count == 9)
    for row in 0..<3 { #expect(ChiefMark.pattern[row * 3] == ChiefMark.pattern[row * 3 + 2]) }
    #expect(ChiefMark.pattern.filter { $0 }.count >= 5)

    // Three cells and two gaps fill the side: a cell is a quarter of it, a gap half a cell.
    #expect(ChiefMark.cellRect(0, side: 16) == CGRect(x: 0, y: 0, width: 4, height: 4))
    #expect(ChiefMark.cellRect(4, side: 16) == CGRect(x: 6, y: 6, width: 4, height: 4))
    #expect(ChiefMark.cellRect(8, side: 16) == CGRect(x: 12, y: 12, width: 4, height: 4))
    #expect(ChiefMark.cellRect(8, side: 16).maxX == 16 && ChiefMark.cellRect(2, side: 16).minY == 0)
}

@Test func a3000_theMarkIsStillUntilAThreadWorksAndThenEveryCellTwinkles() {
    // Still: the pattern alone.
    for index in 0..<9 { #expect(ChiefMark.opacity(cell: index, twinklingAt: nil) == (ChiefMark.pattern[index] ? 1 : 0)) }
    #expect(ChiefMark.opacity(cell: 9, twinklingAt: nil) == 0 && ChiefMark.opacity(cell: -1, twinklingAt: 0.3) == 0)

    // Working: every cell is lit, also those that the pattern leaves empty.
    for index in 0..<9 {
        // Full until its place in the wave.
        #expect(ChiefMark.opacity(cell: index, twinklingAt: ChiefMark.wave[index]) == 1)
        // Dimmed the most at the middle of its twinkle, and back at its end.
        let middle = ChiefMark.opacity(cell: index, twinklingAt: ChiefMark.wave[index] + ChiefMark.period / 2)
        #expect(abs(middle - ChiefMark.dimmed) < 0.000_001)
        let end = ChiefMark.opacity(cell: index, twinklingAt: ChiefMark.wave[index] + ChiefMark.period * 0.999_999)
        #expect(end > 0.999)
        for step in 0..<48 {
            let value = ChiefMark.opacity(cell: index, twinklingAt: Double(step) * 0.05)
            #expect(value >= ChiefMark.dimmed - 0.000_001 && value <= 1)
        }
    }
    // The moment of a picture: each diagonal has another strength, from the dimmest at the top left to the full far corner.
    let picture = [0, 1, 2, 5, 8].map { ChiefMark.opacity(cell: $0, twinklingAt: ChiefMark.pictureTime) }
    #expect(picture == picture.sorted() && Set(picture).count == 5 && picture.last == 1)
    #expect(ChiefMark.opacity(cell: 1, twinklingAt: ChiefMark.pictureTime) == ChiefMark.opacity(cell: 3, twinklingAt: ChiefMark.pictureTime))
    // A wave from the top left: the far corner starts last.
    #expect(ChiefMark.wave.first == 0 && ChiefMark.wave.max() == ChiefMark.wave.last)
    #expect(ChiefMark.opacity(cell: 0, twinklingAt: 0.3) < ChiefMark.opacity(cell: 8, twinklingAt: 0.3))
}

// MARK: - A test item's tasks

/// Review finding: the engine starts each line of a TEST item's body with
/// "- " (run_step.rs); the apps draw their own mark, so the dash goes.
@Test func a3000_theTasksOfATestItemLoseTheDashOfTheEngine() {
    #expect(PlanWords.testTasks("- Start a workspace\n- Badge of an idea") == ["Start a workspace", "Badge of an idea"])
    // The samples have none, and a dash inside a title stays.
    #expect(PlanWords.testTasks("Start a workspace\n\nFix - then test") == ["Start a workspace", "Fix - then test"])
    #expect(PlanWords.testTasks("") == [])
}
