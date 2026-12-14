import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func entry09(_ ms: UInt64, _ pairs: [(Data, Data)], sequence: UInt64 = 0) -> BNRedisStreamEntry {
    .with {
        $0.id.milliseconds = ms
        $0.id.sequence = sequence
        $0.fields = pairs.map { name, value in .with { $0.name = name; $0.value = value } }
    }
}

@Test func a4009_creationTimePreservesMillisAndDoesNotInventADateForInvalidIDs() {
    #expect(RedisStreamView.created(BNRedisStreamId()) == nil)
    let epoch = entry09(0, [], sequence: 1).id
    #expect(RedisStreamView.created(epoch) == "1970-01-01 00:00:00.000 UTC")
    let recent = entry09(1_767_225_600_007, [], sequence: .max).id
    #expect(RedisStreamView.identifier(recent) == "1767225600007-18446744073709551615")
    #expect(RedisStreamView.created(recent) == "2026-01-01 00:00:00.007 UTC")
    let huge = entry09(.max, [], sequence: .max).id
    #expect(RedisStreamView.created(huge) == nil)
    #expect(RedisStreamView.identifier(huge) == "18446744073709551615-18446744073709551615")
}

@Test func a4009_columnNamesMatchByOrderOccurrenceAndRawBytes() {
    let a = Data("é".utf8), b = Data("e\u{301}".utf8), raw = Data([0xff])
    let first = entry09(4, [(a, raw), (a, raw), (raw, a)])
    #expect(!RedisStreamView.sameFields([]))
    #expect(RedisStreamView.sameFields([first, entry09(3, [(a, b), (a, a), (raw, raw)])]))
    for names in [[b, a, raw], [a, raw], [a, raw, a], [a, a, Data([0xfe])]] {
        #expect(!RedisStreamView.sameFields([first, entry09(2, names.map { ($0, Data()) })]))
    }
}

@MainActor @Test func a4009_groupsPrecedeTheNewestMessagesAndShowOnlyReportedLagAndCreationTime() async throws {
    try await withCollection98("stream") { scene in
        let now = entry09(1_767_225_600_007, [(Data("photo".utf8), Data("Dawn".utf8))])
        let earlier = entry09(1_767_225_600_000, [(Data("photo".utf8), Data("Dusk".utf8))])
        let groups: [BNRedisStreamGroup] = [
            .with {
                $0.name = Data("Editors".utf8); $0.consumers = 2; $0.pending = 1
                $0.lastDelivered = earlier.id; $0.lag = 1
            },
            .with { $0.name = Data([0xff]); $0.lastDelivered = BNRedisStreamId() },
            .with { $0.name = Data(); $0.lastDelivered = now.id; $0.lag = 0 }
        ]
        scene.view.window?.setContentSize(NSSize(width: 720, height: 1080))
        await scene.wire.set { command in
            .redisStreamPage(.with { $0.request = command.readRedisStream; $0.groups = groups; $0.entries = [now, earlier] })
        }
        #expect(await scene.wire.commands.count == 3)
        try await scene.press("read")
        try await a923Until("columns for both loaded messages") { scene.value("stream.column.0") == "photo" }
        #expect(scene.value("stream.group.0") == "Editors")
        #expect(scene.value("stream.group.0.counts") == "2 consumers · 1 not confirmed")
        #expect(scene.value("stream.group.0.lag") == "1 entry behind")
        #expect(scene.value("stream.group.0.last") == "Last delivered ID 1767225600000-0")
        #expect(scene.value("stream.group.0.created") == "Message created 2026-01-01 00:00:00.000 UTC")
        #expect(scene.value("stream.group.1") == "\\xFF")
        #expect(scene.value("stream.group.1.lag") == "Lag unknown")
        #expect(scene.value("stream.group.1.last") == "Last delivered ID 0-0")
        #expect(scene.node("stream.group.1.created") == nil)
        #expect(scene.value("stream.group.2") == "\"\"")
        #expect(scene.value("stream.group.2.lag") == "Up to date")
        #expect(scene.value("stream.row.0") == "2026-01-01 00:00:00.007 UTC")
        #expect(scene.value("stream.row.1") == "2026-01-01 00:00:00.000 UTC")
        #expect(scene.node("next") == nil)
        #expect(await scene.wire.commands.count == 4)
        Attachment.record(try Snapshotter.png(of: scene.view, size: scene.view.bounds.size, scale: 1), named: "a4009-groups.png")
    }
}

@MainActor @Test func a4009_narrowEntryOpensBinaryDuplicateAndEmptyPairsWithoutAnotherRead() async throws {
    try await withCollection98("stream") { scene in
        let event = entry09(1_767_225_600_999, [(Data(), Data([0, 0xff])), (Data(), Data()), (Data([0xfe]), Data("A".utf8))])
        await scene.wire.set { command in
            .redisStreamPage(.with { $0.request = command.readRedisStream; $0.entries = [event] })
        }
        scene.view.window?.setContentSize(NSSize(width: 316, height: 980))
        try await scene.press("read")
        try await scene.press("stream.row.0")
        try await a923Until("three separate field occurrences") { scene.value("stream.value.0.2") == "A" }
        #expect(scene.node("noGroups") != nil)
        #expect(scene.node("stream.column.0") == nil)
        #expect(scene.value("stream.field.0.0") == "\"\"")
        #expect(scene.value("stream.value.0.0") == "\\x00\\xFF")
        #expect(scene.value("stream.field.0.1") == "\"\"")
        #expect(scene.value("stream.value.0.1") == "\"\"")
        #expect(scene.value("stream.field.0.2") == "\\xFE")
        Attachment.record(try Snapshotter.png(of: scene.view, size: scene.view.bounds.size, scale: 1), named: "a4009-entry.png")
        try await scene.press("stream.value.0.0")
        try await a923Until("binary inspection") { scene.value("stream.value.0.0.hex.0")?.contains("00 ff") == true }
        try await scene.press("stream.row.0")
        try await a923Until("the entry is closed") { scene.node("stream.field.0.0") == nil }
        #expect(await scene.wire.commands.count == 4)
    }
}

@MainActor @Test func a4009_moreFallsBackToPairsWhenOlderMessagesDifferAndRefreshStartsOver() async throws {
    try await withCollection98("stream") { scene in
        scene.view.window?.setContentSize(NSSize(width: 660, height: 820))
        let page = (0..<Limits.dataPageRows).map {
            entry09(1_767_225_600_007 - UInt64($0), [(Data("event".utf8), Data("sent".utf8))])
        }
        let older = entry09(1, [(Data("different".utf8), Data())])
        await scene.wire.set { command in
            let read = command.readRedisStream
            return .redisStreamPage(.with { $0.request = read; $0.entries = read.hasBefore ? [older] : page })
        }
        try await scene.press("read")
        try await a923Until("a full page") { scene.value("stream.column.0") == "event" }
        #expect(await scene.wire.commands.count == 4)
        try await scene.press("next")
        try await a923Until("mixed fields") {
            scene.model.streamEntries.last == older && scene.node("stream.column.0") == nil
        }
        #expect(scene.node("next") == nil)
        let commands = await scene.wire.commands
        #expect(commands.last?.command.readRedisStream.before == page.last?.id)
        #expect(commands.count == 5)
        await scene.wire.set { command in .redisStreamPage(.with { $0.request = command.readRedisStream }) }
        try await scene.press("read")
        try await a923Until("an explicitly refreshed empty stream") { scene.node("empty") != nil }
        #expect(scene.node("stream.row.0") == nil)
        let updated = await scene.wire.commands
        #expect(updated.count == 6 && updated.last?.command.readRedisStream.hasBefore == false)
    }
}

@MainActor @Test func a4009_stopWaitingDoesNotRetryOrShowALateReply() async throws {
    try await withCollection98("stream") { scene in
        await scene.wire.hold { if case .readRedisStream = $0.body { true } else { false } }
        await scene.wire.set { command in
            .redisStreamPage(.with {
                $0.request = command.readRedisStream
                $0.entries = [entry09(9, [(Data(), Data())])]
            })
        }
        try await scene.press("read")
        try await a923Until("the held read") { await scene.wire.commands.count == 4 }
        try await scene.press("stop")
        await scene.wire.release()
        try await a923Until("no read in progress") { !scene.model.busy && scene.node("read") != nil }
        #expect(scene.node("stream.row.0") == nil && scene.node("stop") == nil)
        #expect(scene.model.streamEntries.isEmpty && scene.model.streamGroups.isEmpty)
        #expect(await scene.wire.commands.count == 4)
    }
}
