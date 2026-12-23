import Foundation
import Testing
@testable import BastionKit

private func a4516Request(_ value: String, header: String, adding label: String?) -> BNMcpHeaderKeys {
    .with {
        $0.target.serverID = BastionID.make()
        $0.target.createdMs = 1
        $0.target.url = "https://example.invalid/tools"
        $0.target.headerName = header
        $0.expectedRevision = BastionID.make()
        if let label {
            $0.action = .add(.with { $0.name = label; $0.value = value })
        } else {
            $0.action = .replace(.with { $0.keyID = "primary"; $0.value = value })
        }
    }
}

@Test func a4516_completeValuesAndRecognizedCredentialsUseTheScalarBoundary() {
    let short = "é" + String(BastionID.make().prefix(Limits.vaultMaskMinChars - 2))
    let long = short + "\u{301}"
    let cases = [
        ("X-Auth", short, short.uppercased(), false),
        ("X-Auth", short, "Old \(short) entry", true),
        ("X-Auth", long, "Old \(long.uppercased()) entry", false),
        ("X-Auth", "bEaReR   " + long, "Old \(long.uppercased()) entry", false),
        ("X-Auth", "Opaque " + long, "Old \(long) entry", true),
        ("X-Auth", "Opaque " + long, "Old OPAQUE \(long) entry", false),
        ("Authorization", "Scheme+App    " + long, "Old \(long) entry", false),
        ("Proxy-Authorization", "Scheme+App   " + short, "scheme+app " + short.uppercased(), false),
        ("X-Auth", "Token  " + short, "New \(short) entry", true),
    ]
    for (header, value, name, expected) in cases {
        let accepted = a4516Request(value, header: header, adding: name).validAction
        #expect(accepted == expected)
    }
}

@Test func a4516_anotherRowsLabelCannotEchoAnAdditionOrReplacement() {
    let key = BastionID.make()
    for value in [key, "Bearer  " + key] {
        for name: String? in ["New", nil] {
            let request = a4516Request(value, header: "Authorization", adding: name)
            var reply = BNMcpHeaderList.with {
                $0.target = request.target
                $0.revision = BastionID.make()
                $0.keys = [.with { $0.keyID = "primary"; $0.name = "Original" },
                           .with { $0.keyID = BastionID.make(); $0.name = "Other" }]
            }
            if let name { reply.keys.append(.with { $0.keyID = BastionID.make(); $0.name = name }) }
            let safe = request.validAction && request.accepts(reply)
            #expect(safe)
            reply.keys[1].name = "Office \(key.uppercased()) old"
            let exposed = request.accepts(reply)
            #expect(!exposed)
            reply.keys[1].name = "Other"
            reply.revision = request.expectedRevision
            let stale = request.accepts(reply)
            #expect(!stale)
            reply.revision = BastionID.make()
            reply.keys[1].keyID = "primary"
            let duplicate = request.accepts(reply)
            #expect(!duplicate)
        }
    }
}
