import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private struct Label4005 {
    var source = BNRedisSource.with {
        $0.sourceID = BastionID.make()
        $0.tag = .local
        $0.host = "127.0.0.1"
        $0.port = UInt32(Limits.redisDefaultPort)
        $0.source.key = "REDIS_URL"
        $0.source.path = ".env.development"
    }

    func file(_ name: Data, kind: String = "string", count: UInt64? = nil, cut: Bool = false) throws -> DataAgentFile {
        let read = BNRedisKey.with {
            $0.request.target.sourceID = source.sourceID
            $0.request.key = name
            $0.kind = kind
            $0.ttlMs = -1
            if kind == "string" || kind == "ReJSON-RL" { $0.value = Data("private content".utf8) }
            $0.cut = cut
        }
        return try DataAgentFile(redis: read, count: count, source: source)
    }
}

@Test func a4005_usesOnlyNameTypeAndConfirmedSizeWithoutValuesOrConnectionInfo() throws {
    let source = Label4005()
    let name = Data("photos:featured".utf8)
    let file = try source.file(name)
    #expect(file.text == "photos:featured: string, 15 bytes")
    #expect(file.name == "redis-key.txt" && file.mediaType == "text/plain")
    #expect(try source.file(name, cut: true).text == "photos:featured: string")
    #expect(try source.file(name, kind: "hash", count: 1).text == "photos:featured: hash, 1 field")
    #expect(try source.file(name, kind: "zset", count: 2).text == "photos:featured: sorted set, 2 items")
    #expect(try source.file(name, kind: "ReJSON-RL").text == "photos:featured: JSON, 15 bytes")
    #expect(throws: DataAgentError.changed) { try source.file(name, kind: "none") }
    #expect(throws: DataAgentError.changed) { try source.file(name, kind: "module") }
}

@Test func a4005_rejectsUnverifiedOrProductionEvenWhenTheNameLooksSafe() {
    var fixture = Label4005()
    let key = Data("photos:new".utf8)
    fixture.source.tag = .production
    #expect(throws: DataAgentError.production) { try fixture.file(key) }
    fixture.source.tag = .unspecified
    #expect(throws: DataAgentError.source) { try fixture.file(key) }
    fixture.source.tag = .remote
    fixture.source.source.key = "PROD_REDIS"
    #expect(throws: DataAgentError.production) { try fixture.file(key) }
    fixture.source.source.key = "REDIS_URL"
    fixture.source.source.path = ".env.production.local"
    #expect(throws: DataAgentError.production) { try fixture.file(key) }
}

@Test func a4005_withholdsBinaryHiddenAmbiguousAndPrivateKeyNames() {
    let source = Label4005()
    let names = ["", " ", ":new", "cache::item", "name:", ".hidden", "cache:.internal", "127.0.0.1", "x.sk-example", "name:\u{202e}text", "account\nnext", "name\titem", "secret:one",
                 "users:session:two", "cache:access_token", "x:password", "auth:data", ".env",
                 "image:sk-example", "private_key", "cache:cookie:three", "emoji:📷", "https://example.invalid"]
    for raw in names.map({ Data($0.utf8) }) + [Data([0xff]), Data([0, 1]), Data(repeating: 97, count: Limits.dataCellMaxBytes + 1)] {
        #expect(throws: DataAgentError.redisName) { try source.file(raw) }
    }
}
