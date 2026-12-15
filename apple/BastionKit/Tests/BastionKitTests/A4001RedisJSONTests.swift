import Foundation
import Testing
@testable import BastionKit

private func a4001Reply(_ bytes: Data) -> BNRedisKey {
    .with {
        $0.request.target.workspaceID = BastionID.make()
        $0.request.target.workspaceCreatedMs = 7
        $0.request.target.sourceID = BastionID.make()
        $0.request.key = Data([0, 0xff])
        $0.kind = "ReJSON-RL"
        $0.ttlMs = -1
        $0.value = bytes
    }
}

@Test func a4001_onlyAnExactTypeAndCompleteVerifiedDocumentCanCarryJSONBytes() throws {
    let source = Data(#"{"n":9007199254740993,"n":[-0.00E+02,"\uD83C\uDFBF","\/"]}"#.utf8)
    let reply = a4001Reply(source)
    let request = reply.request
    var scan = BNScanRedis.with { $0.target = request.target; $0.pattern = "*"; $0.kind = reply.kind }
    #expect(scan.validRedisRequest)
    #expect(try reply.confirms(request))
    #expect(reply.value == source)
    for wrong in ["JSON", "rejson-rl", "ReJSON-RL ", "ReJSON", "custom-type"] {
        scan.kind = wrong
        #expect(!scan.validRedisRequest)
        var other = reply
        other.kind = wrong
        #expect(try !other.confirms(request))
    }
    var key = reply
    key.cut = true
    #expect(try !key.confirms(request))
    key = reply
    key.clearValue()
    #expect(try !key.confirms(request))
    key = reply
    key.ttlMs = -2
    #expect(try !key.confirms(request))
    key = reply
    key.request.key.append(0)
    #expect(try !key.confirms(request))
    var unknown = try reply.serializedData()
    unknown.append(contentsOf: [0xf8, 0x07, 0x01])
    key = try BNRedisKey(serializedBytes: unknown)
    #expect(try !key.confirms(request))
    key = reply
    key.kind = "string"
    key.value = Data([0, 0xff])
    #expect(try key.confirms(request))
    key.kind = "ReJSON-RL"
    #expect(try !key.confirms(request))
}

@Test func a4001_JSONSyntaxPreservesBytesAndRejectsBrokenNumbersUnicodeAndTrailingValues() throws {
    for text in [#"{"x":true,"x":null}"#, " [ ]\r\n", "[{},false, -1.02e-02]", "0", "1E+09", "1e9999",
                 #""\uD83C\uDFBF""#, #""\n\\\/\u0000""#, #""é""#, "null", "\"\""] {
        let reply = a4001Reply(Data(text.utf8))
        #expect(try reply.confirms(reply.request))
    }
    for text in ["", "\r\n", "\u{feff}null", "true false", "truefalse", "[", "]", "{]", "[0,]", "[,]", "{\"a\":}", "{\"a\":0,}",
                 #"{"a" 0}"#, "[1 2]", "NaN", "01", ".5", "1.", "1e", "-.0", "1e+-1", "-+1", "3e--4", "+2",
                 #""\uD800""#, #""\uDC01""#, #""\uD800\u0000""#, #""\u202""#, #""\u---1""#, #""\q""#, "\"\t\""] {
        let reply = a4001Reply(Data(text.utf8))
        #expect(try !reply.confirms(reply.request))
    }
    var embedded = a4001Reply(Data([34, 0xff, 34]))
    #expect(try !embedded.confirms(embedded.request))
    embedded.value = Data([34, 0, 34])
    #expect(try !embedded.confirms(embedded.request))
}

@Test func a4001_oversizedEvenWhenValidAndDeeplyNestedDocumentsRespectTheExactByteLimit() throws {
    let half = Limits.dataCellFullMaxBytes / 2
    var payload = Data(repeating: UInt8(ascii: "["), count: half)
    payload.append(Data(repeating: UInt8(ascii: "]"), count: half))
    var reply = a4001Reply(payload)
    #expect(reply.value.count == Limits.dataCellFullMaxBytes)
    #expect(try reply.confirms(reply.request))
    reply.value.append(UInt8(ascii: " "))
    #expect(try !reply.confirms(reply.request))
    payload.removeLast()
    #expect(!BNRedisKey.validateJSON(payload))
}
