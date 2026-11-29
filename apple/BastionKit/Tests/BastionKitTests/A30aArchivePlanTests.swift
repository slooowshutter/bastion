import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A30a, the pure part: `ArchivePlan`. The rules
// are in the doc comments of `Review/ArchivePlan.swift`.

/// The preview of test 18, and some more.
let a30SampleLost: [LostEntry] = [
    LostEntry(path: ".env", bytes: 412, reason: .changedCopy),
    LostEntry(path: "data/cache/", bytes: 52_000_000, reason: .ignored),
    LostEntry(path: "data/big.bin", bytes: 1_073_741_824, reason: .tooLarge),
    LostEntry(path: "tools/vendored/", bytes: 3_400_000, reason: .nestedRepo),
    LostEntry(path: "config/local.json", bytes: 90, reason: .changedCopy),
    LostEntry(path: "config/secrets/", bytes: 1_200, reason: .ignored),
    LostEntry(path: "…", bytes: 7_000, reason: .ignored, count: 12),
]

@Test func a30a_everyEntryStartsAsKept() {
    let plan = ArchivePlan(entries: a30SampleLost)
    #expect(plan.entries == a30SampleLost)
    #expect(plan.choices == a30SampleLost.map { ChosenEntry(path: $0.path, choice: .keep) })
    #expect(plan.choice(for: "data/big.bin") == .keep && plan.choice(for: "no such entry") == .keep)
    #expect(plan.deleted.count == 0 && plan.deleted.bytes == 0)
    #expect(ArchivePlan.restPath == "…")
}

@Test func a30a_whatEachEntryMayChoose() {
    let plan = ArchivePlan(entries: a30SampleLost)
    #expect(plan.allowed(for: "…") == [.keep])
    #expect(plan.allowed(for: ".env") == [.keep, .delete])
    #expect(plan.allowed(for: "data/cache/") == [.moveToShared, .keep, .delete])
    #expect(plan.allowed(for: "data/big.bin") == [.moveToShared, .keep, .delete])
    #expect(plan.allowed(for: "tools/vendored/") == [.moveToShared, .keep, .delete])
    // "config" holds a changed copy: nothing under it moves to a shared folder.
    #expect(plan.allowed(for: "config/secrets/") == [.keep, .delete])
    #expect(plan.allowed(for: "config/local.json") == [.keep, .delete])
    #expect(plan.allowed(for: "no such entry").isEmpty)
}

@Test func a30a_theTopOfAPath() {
    #expect(ArchivePlan.top(of: "data/") == "data" && ArchivePlan.top(of: "data/cache/") == "data" && ArchivePlan.top(of: "data/big.bin") == "data")
    #expect(ArchivePlan.top(of: ".env") == ".env" && ArchivePlan.top(of: "") == "")
}

@Test func a30a_aTopFolderMovesWhole() {
    var plan = ArchivePlan(entries: a30SampleLost)
    plan.choose(.moveToShared, for: "data/cache/")
    #expect(plan.choice(for: "data/cache/") == .moveToShared && plan.choice(for: "data/big.bin") == .moveToShared)
    #expect(plan.choice(for: "tools/vendored/") == .keep)
    // One of them leaves: the other one cannot move alone.
    plan.choose(.delete, for: "data/big.bin")
    #expect(plan.choice(for: "data/big.bin") == .delete && plan.choice(for: "data/cache/") == .keep)
    #expect(plan.deleted.count == 1 && plan.deleted.bytes == 1_073_741_824)
    // A delete beside a delete stays.
    plan.choose(.delete, for: "data/cache/")
    plan.choose(.keep, for: "data/big.bin")
    #expect(plan.choice(for: "data/cache/") == .delete && plan.choice(for: "data/big.bin") == .keep)
    plan.choose(.moveToShared, for: "data/big.bin")
    #expect(plan.choice(for: "data/cache/") == .moveToShared && plan.choice(for: "data/big.bin") == .moveToShared)
}

@Test func a30a_aChoiceThatIsNotAllowedChangesNothing() {
    var plan = ArchivePlan(entries: a30SampleLost)
    let before = plan
    plan.choose(.delete, for: "…")
    plan.choose(.moveToShared, for: "…")
    plan.choose(.moveToShared, for: ".env")
    plan.choose(.moveToShared, for: "config/secrets/")
    plan.choose(.delete, for: "no such entry")
    #expect(plan == before)
    plan.choose(.delete, for: ".env")
    #expect(plan.choice(for: ".env") == .delete && plan != before)
}

@Test func a30a_theChoicesForTheHostAreInTheOrderOfThePreview() {
    var plan = ArchivePlan(entries: a30SampleLost)
    plan.choose(.delete, for: "tools/vendored/")
    plan.choose(.moveToShared, for: "data/big.bin")
    #expect(
        plan.choices == [
            ChosenEntry(path: ".env", choice: .keep), ChosenEntry(path: "data/cache/", choice: .moveToShared),
            ChosenEntry(path: "data/big.bin", choice: .moveToShared), ChosenEntry(path: "tools/vendored/", choice: .delete),
            ChosenEntry(path: "config/local.json", choice: .keep), ChosenEntry(path: "config/secrets/", choice: .keep),
            ChosenEntry(path: "…", choice: .keep),
        ])
    // Of two entries with the same path the first counts.
    let twice = ArchivePlan(entries: [LostEntry(path: "a", bytes: 1, reason: .ignored), LostEntry(path: "a", bytes: 2, reason: .tooLarge)])
    #expect(twice.entries.count == 1 && twice.entries.first?.bytes == 1 && twice.choices.count == 1)
}

@Test func a30a_theWordsOfTheSheet() {
    #expect(LostReason.tooLarge.text == "Too large for a checkpoint" && LostReason.ignored.text == "Ignored by git")
    #expect(LostReason.changedCopy.text == "A changed copy of a project file" && LostReason.nestedRepo.text == "A git repository of its own")
    #expect(LostChoice.allCases.map(\.title) == ["Move to a shared folder", "Keep with the archive", "Delete"])
    #expect(ArchivePlan.name(of: a30SampleLost[1]) == "data/cache/")
    #expect(ArchivePlan.name(of: a30SampleLost[6]) == "12 more entries")
    #expect(ArchivePlan.name(of: LostEntry(path: "…", bytes: 1, reason: .ignored, count: 1)) == "1 more entry")
    #expect(ArchivePlan.bytesText(1_073_741_824) == ByteCountFormatter.string(fromByteCount: 1_073_741_824, countStyle: .file))
}

@Test func a30a_theSummary() {
    var plan = ArchivePlan(entries: a30SampleLost)
    // Six entries and the twelve of "…".
    #expect(plan.summary == "18 kept with the archive")
    plan.choose(.moveToShared, for: "data/cache/")
    plan.choose(.delete, for: "tools/vendored/")
    plan.choose(.delete, for: ".env")
    let size = ByteCountFormatter.string(fromByteCount: 3_400_412, countStyle: .file)
    #expect(plan.summary == "14 kept with the archive · 2 moved to a shared folder · 2 deleted for good (\(size))")
    #expect(ArchivePlan(entries: []).summary == "Nothing is lost: the checkpoint keeps every file.")
}
