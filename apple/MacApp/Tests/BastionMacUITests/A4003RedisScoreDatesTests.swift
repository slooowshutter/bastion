import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@Test func a4003_datesRequireExactWholeMillisecondsInCalendarRange() throws {
    for score in ["0", "-0", "0e-8", "000.000"] {
        #expect(RedisCollectionView.scoreDate(score) == Date(timeIntervalSince1970: 0))
    }
    for (score, expected) in [("-1250", -1.25), ("1000e-2",0.01), ("1.5e3",1.5), ("1.798113600001e12",1798113600.001)] {
        let value = try #require(RedisCollectionView.scoreDate(score))
        #expect(value == Date(timeIntervalSince1970: expected))
    }
    for score in ["", "inf", "-inf", "NaN", "1e400", "0x2a", "-3.6", "0.001", "1e-500",
                  "1798113600001.00001", "1.79811360000100000001e12", "9223372036854775807"] {
        #expect(RedisCollectionView.scoreDate(score) == nil)
    }
}

@MainActor @Test func a4003_dateDisplayUsesOnlyTheExistingSortedScores() async throws {
    try await withCollection98("zset") { scene in
        await scene.wire.set { command in
            guard case .readRedisEntries(let read)? = command.body else { return nil }
            return .redisEntries(.with {
                $0.request = read
                $0.count = 2
                $0.entries = [
                    .with { $0.value = Data("a".utf8); $0.score = "1798113600001" },
                    .with { $0.value = Data("b".utf8); $0.score = "inf" }
                ]
            })
        }
        try await scene.press("read")
        try await a923Until("two scores") { scene.node("score.1") != nil }
        #expect(scene.node("date.0") == nil)
        try await scene.press("dates")
        try await a923Until("a timestamp beside the raw score") {
            scene.node("date.0") != nil && scene.node("score.0") != nil
        }
        #expect(scene.value("date.0")?.contains("2026") == true)
        #expect(scene.value("date.1")?.contains("Outside") == true)
        #expect(scene.model.entries.map(\.score) == ["1798113600001", "inf"])
        try await scene.press("reverse")
        try await a923Until("reverse order drops the old dates") { scene.model.reverse && scene.node("date.0") == nil }
        #expect(await scene.requests().count == 1)
        scene.model.closeDetail(revision: scene.model.revision)
        try await a923Until("the controls left with the key") { scene.node("dates") == nil }
    }
}
