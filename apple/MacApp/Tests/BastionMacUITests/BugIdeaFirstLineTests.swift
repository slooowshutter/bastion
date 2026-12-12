import Testing

@testable import BastionMacUI

@Test func bug_aDecimalAtTheStartOfALineKeepsItsIntegerPart() {
    #expect(DashboardIdeaRow.bare("3.5 million users") == "3.5 million users")
    #expect(DashboardIdeaRow.bare("1.5x faster") == "1.5x faster")
}
