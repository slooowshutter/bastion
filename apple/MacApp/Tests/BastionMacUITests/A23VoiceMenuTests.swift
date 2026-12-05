import Testing

@testable import BastionMacUI

@Test func a23_voiceMenuCollapsesLargeGroupsAndPreservesOrder() {
    #expect(VoiceMenu.sections(from: []).isEmpty)

    let smallItems = [
        VoiceMenu.Item(id: "claude-haiku-5-5", label: "Haiku 5.5", group: "Claude Code, your plan"),
        VoiceMenu.Item(id: "codex:gpt-5.6-luna", label: "GPT-5.6-Luna", group: "Codex, your plan"),
    ]
    let largeItems = (1 ... (VoiceMenu.submenuThreshold + 1)).map { idx in
        VoiceMenu.Item(id: "opencode:openrouter/m\(idx)", label: "Model \(idx)", group: "OpenCode · openrouter")
    }
    let trailing = [
        VoiceMenu.Item(id: "azure:gpt-oss", label: "gpt-oss", group: "Microsoft Azure, your deployments"),
    ]

    let sections = VoiceMenu.sections(from: smallItems + largeItems + trailing)
    #expect(sections.map(\.group) == [
        "Claude Code, your plan",
        "Codex, your plan",
        "OpenCode · openrouter",
        "Microsoft Azure, your deployments",
    ])
    #expect(sections[0].asSubmenu == false && sections[0].items.count == 1)
    #expect(sections[1].asSubmenu == false && sections[1].items.count == 1)
    #expect(sections[2].asSubmenu == true && sections[2].items.count == VoiceMenu.submenuThreshold + 1)
    #expect(sections[3].asSubmenu == false && sections[3].items.count == 1)
}
