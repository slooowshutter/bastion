import Foundation
import Testing
@testable import BastionKit

@Test func a4039_onlyCollectionsCanCarryAValidSizeAtInspection() throws {
    let request = BNReadRedisKey.with {
        $0.target.workspaceID = BastionID.make()
        $0.target.workspaceCreatedMs = 7
        $0.target.sourceID = BastionID.make()
        $0.key = Data([0, 0xff])
    }
    for kind in ["hash", "list", "set", "zset", "stream", "custom", "none", "string", "ReJSON-RL"] {
        var key = BNRedisKey.with {
            $0.request = request
            $0.kind = kind
            $0.ttlMs = kind == "none" ? -2 : -1
            if kind == "string" || kind == "ReJSON-RL" { $0.value = Data("{}".utf8) }
        }
        let collection = ["hash", "list", "set", "zset", "stream"].contains(kind)
        #expect(try key.confirms(request))
        for size in [UInt64(0), 1, UInt64(Int64.max)] {
            key.elementCount = size
            #expect(try key.confirms(request) == collection)
        }
        key.elementCount = UInt64(Int64.max) + 1
        #expect(try !key.confirms(request))
        key.clearElementCount()
        #expect(try key.confirms(request))
    }
}
