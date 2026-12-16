import BastionKit
import Testing
@testable import BastionMacUI

private let payment4553 = "The provider requires payment for this key."

@Test func a4553_onlyTheExactPaymentDiagnosticShowsScopedBillingGuidance() {
    let billing = VaultKeyCheck.Problem.reason(payment4553)
    #expect(billing == .paymentRequired)
    let privateText = BastionID.make()
    for (provider, scope) in [
        ("azure", "Azure’s token service"),
        ("openrouter", "OpenRouter key access"),
        ("elevenlabs", "ElevenLabs Text to Speech only")
    ] {
        let check = VaultKeyCheck(providerID: provider, keyID: privateText)
        let message = check.message(billing)
        #expect(message.contains(scope) && message.contains("billing") && message.contains("last"))
        #expect(!message.contains(privateText))
        for text in [privateText, payment4553 + privateText, " " + payment4553, "OpenRouter answered HTTP 402."] {
            let problem = VaultKeyCheck.Problem.reason(text)
            #expect(problem == .unconfirmed)
            #expect(!check.message(problem).contains(privateText))
        }
    }
}

@MainActor @Test func a4553_onePaymentCheckKeepsTheOrderAndLateRepliesCannotFollowTheRow() throws {
    let pool = BNVaultPool.with {
        $0.providerID = "openrouter"
        $0.name = "OpenRouter"
        $0.checkedEdits = true
        $0.keys = [
            .with { $0.keyID = "primary"; $0.builtin = true; $0.name = "Main"; $0.masked = "••••"; $0.setMs = 1 },
            .with { $0.keyID = BastionID.make(); $0.name = "Backup"; $0.masked = "••••"; $0.setMs = 2 }
        ]
    }
    let vault = BNVault.with { $0.pools = [pool] }
    var requests = [BNChangeVaultPool]()
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?
    let feed = VaultFeed(source: VaultSource(hosts: {
        [VaultHost(id: "one", name: "First", isReady: true), VaultHost(id: "two", name: "Second", isReady: true)]
    }, current: { "one" }, send: { host, body, done in
        switch body {
        case .listVault: done(.success(.vault(vault)))
        case .readXAccount: done(.success(.xAccount(.init())))
        case .changeVaultPool(let change):
            #expect(host == "one" && pending == nil)
            requests.append(change)
            pending = done
        default:
            Issue.record("Unexpected Vault command")
            done(.failure(.unexpected))
        }
    }, canCheck: { _ in true }))
    feed.appeared()
    let check = VaultKeyCheck(providerID: pool.providerID, keyID: "primary")
    let visit = feed.facts.listing
    let refusal = DashboardCommandFailure(payment4553)
    feed.checkKey(check.keyID, in: pool, hostID: "one", listing: visit)
    let first = try #require(pending)
    pending = nil
    first(.failure(refusal))
    #expect(requests.count == 1)
    #expect(requests.first?.verify.keyID == check.keyID && requests.first?.verify.expected == pool)
    #expect(feed.facts.checks == [check: .failed(.paymentRequired)])
    #expect(feed.facts.pools == [pool])
    feed.checkKey(check.keyID, in: pool, hostID: "one", listing: visit)
    let late = try #require(pending)
    feed.chooseHost("two")
    feed.chooseHost("one")
    late(.failure(refusal))
    #expect(feed.facts.checks.isEmpty)
    #expect(feed.facts.pools == [pool] && requests.count == 2)
}
