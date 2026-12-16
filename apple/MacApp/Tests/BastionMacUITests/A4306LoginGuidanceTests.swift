import Foundation
import Testing
@testable import BastionMacUI

@Test func a4306_codexStartsLoginWithoutAnotherReturn() {
    let offered = GetStartedText.detail(.codex, .signedOut, mac: "Office")
    let waiting = GetStartedText.detail(.codex, .inTerminal, mac: "Office")
    #expect(offered == "Log in starts codex login in a terminal on Office.")
    #expect(waiting == "Follow the prompts for codex login in the terminal on Office. Close the terminal when you finish.")
}

@Test func a4306_manualLoginsStillTellTheOwnerWhatToType() throws {
    for tool in [GetStartedToolID.claude, .gh] {
        let offered = try #require(GetStartedText.detail(tool, .signedOut, mac: "Office"))
        let waiting = try #require(GetStartedText.detail(tool, .inTerminal, mac: "Office"))
        #expect(offered.contains("Type \(tool.login) there."))
        #expect(waiting.contains("Type \(tool.login) in the terminal on Office."))
        #expect(waiting.contains("close the terminal"))
    }
}
