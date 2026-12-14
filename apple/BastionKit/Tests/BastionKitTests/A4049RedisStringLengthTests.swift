import Foundation
import Testing
@testable import BastionKit

private func prefix49() -> BNRedisKey {
    .with {
        $0.request.target.workspaceID = BastionID.make()
        $0.request.target.workspaceCreatedMs = 7
        $0.request.target.sourceID = BastionID.make()
        $0.request.key = Data([0, 0xff])
        $0.kind = "string"
        $0.ttlMs = -1
        $0.value = Data(repeating: 0xff, count: Limits.dataCellFullMaxBytes)
        $0.cut = true
    }
}

@Test func a4049_onlyASignedLengthLargerThanTheWholePrefixIsAccepted() throws {
    var key = prefix49()
    let request = key.request
    let received = UInt64(key.value.count)
    // An older host or refused STRLEN can still return a prefix and memory usage.
    key.memoryBytes = received + 1
    #expect(try key.confirms(request))
    #expect(!key.hasStringBytes)
    for count in [0, received - 1, received, UInt64(Int64.max) + 1, UInt64.max] {
        key.stringBytes = count
        #expect(try !key.confirms(request))
    }
    key.clearMemoryBytes()
    for count in [received + 1, UInt64(Int64.max)] {
        key.stringBytes = count
        let wire = try BNRedisKey(serializedBytes: key.serializedData())
        #expect(wire.hasStringBytes && wire.stringBytes == count)
        #expect(try wire.confirms(request))
    }
    key.cut = false
    #expect(try !key.confirms(request))
    key.clearStringBytes()
    #expect(try key.confirms(request))
    key.value = Data()
    #expect(try key.confirms(request))
}

@Test func a4049_lengthCannotOutliveTheKeyOrCrossTypesRequestsOrPrefixBoundaries() throws {
    var key = prefix49()
    let request = key.request
    key.stringBytes = UInt64(key.value.count) + 1
    key.request.key = Data([0xff, 0])
    #expect(try !key.confirms(request))
    key.request = request
    key.ttlMs = -2
    #expect(try !key.confirms(request))
    key.ttlMs = 0
    #expect(try key.confirms(request))
    key.value.removeLast()
    #expect(try !key.confirms(request))
    key.clearValue()
    #expect(try !key.confirms(request))
    key.cut = false
    for kind in ["hash", "list", "set", "zset", "stream", "custom", "none", "ReJSON-RL"] {
        key.kind = kind
        key.ttlMs = kind == "none" ? -2 : -1
        if kind == "ReJSON-RL" { key.value = Data("{}".utf8) }
        #expect(try !key.confirms(request))
        var legacy = key
        legacy.clearStringBytes()
        #expect(try legacy.confirms(request))
    }
}

@Test func a4049_theLengthFieldMustBeAnIntegerOnTheWire() throws {
    let key = prefix49()
    var bytes = try key.serializedData()
    // Field 8 as length-delimited data instead of a varint.
    bytes.append(contentsOf: [0x42, 0x01, 0x01])
    let malformed = try BNRedisKey(serializedBytes: bytes)
    #expect(try !malformed.confirms(key.request))
}
