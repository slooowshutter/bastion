import Testing
@testable import BastionKit

@Test func a4374_reviewComparesEveryLaunchFieldAndKeepsArgumentBoundaries() throws {
    let original = BNAgent.with {
        $0.agentID = "local"
        $0.name = "Café"
        $0.kind = .codex
        $0.command = ["tool", "ab", "c"]
        $0.env = [.with { $0.name = "STYLE"; $0.value = "plain" }]
        $0.modelProvider.provider = "local"
        $0.modelProvider.models = ["first", "second"]
    }
    let reviewed = try #require(AgentKinds.launchFingerprint(original))
    let copy = try BNAgent(serializedBytes: original.serializedData())
    #expect(AgentKinds.launchFingerprint(copy) == reviewed)
    func changed(_ edit: (inout BNAgent) -> Void) {
        var current = original
        edit(&current)
        #expect(AgentKinds.launchFingerprint(current) != reviewed)
    }
    changed { $0.agentID = "another" }
    changed { $0.name = "Cafe\u{301}" }
    changed { $0.command = ["tool", "a", "bc"] }
    changed { $0.command.swapAt(1, 2) }
    changed { $0.kind = .acp }
    changed { $0.env[0].value = "compact" }
    changed { $0.modelProvider.provider = "custom" }
    changed { $0.modelProvider.models.reverse() }
    changed { $0.builtIn = true }
}
