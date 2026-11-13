import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A30a, the pure part: the equality of two plans that
// the same choices reach, a choice that changes nothing, and the summary of
// a plan that is only "…".

private let a30aExtraLost: [LostEntry] = [
    LostEntry(path: "data/cache/", bytes: 52_000_000, reason: .ignored),
    LostEntry(path: "data/big.bin", bytes: 1_073_741_824, reason: .tooLarge),
    LostEntry(path: "tools/vendored/", bytes: 3_400_000, reason: .nestedRepo),
]

@Test func a30a_twoPlansReachedByDifferentClicksAreEqual() {
    var left = ArchivePlan(entries: a30aExtraLost)
    var right = ArchivePlan(entries: a30aExtraLost)
    // The same choice through the two entries of the same top folder.
    left.choose(.moveToShared, for: "data/big.bin")
    right.choose(.moveToShared, for: "data/cache/")
    #expect(left == right)
    #expect(left.choices == right.choices)
}

@Test func a30a_keepOnAnEntryThatIsAlreadyKeptChangesNothing() {
    var plan = ArchivePlan(entries: a30aExtraLost)
    let before = plan
    plan.choose(.keep, for: "data/cache/")
    #expect(plan == before)
    #expect(plan.choice(for: "data/cache/") == .keep)
}

@Test func a30a_aPlanOfOnlyTheRestHasTheSummaryOfItsCount() {
    let plan = ArchivePlan(entries: [LostEntry(path: ArchivePlan.restPath, bytes: 7_000, reason: .ignored, count: 7)])
    #expect(plan.summary == "7 kept with the archive")
    #expect(ArchivePlan.name(of: plan.entries[0]) == "7 more entries")
    #expect(plan.allowed(for: ArchivePlan.restPath) == [.keep])
}
