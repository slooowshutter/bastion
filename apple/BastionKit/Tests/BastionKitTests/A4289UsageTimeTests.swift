import Foundation
import Testing
@testable import BastionKit

@Test func a4289_onlyAnExplicitIndividualMeasurementCanClaimZeroDuration() {
    #expect(WorkspaceBreakdown.groupedDuration(0, exact: true) == nil)
    #expect(WorkspaceBreakdown.groupedDuration(0, exact: false) == nil)
    #expect(AgentTurnChartState.duration(0) == "0 ms")
    for exact in [true, false] {
        #expect(WorkspaceBreakdown.groupedDuration(1, exact: exact) == "1 ms")
        #expect(WorkspaceBreakdown.groupedDuration(999, exact: exact) == "999 ms")
    }
    #expect(WorkspaceBreakdown.groupedDuration(1_000, exact: false) == "1s")
    #expect(WorkspaceBreakdown.groupedDuration(61_025, exact: false) == "1m 1s")
    for time in [UInt64(1_000), 61_025, UInt64.max] {
        #expect(WorkspaceBreakdown.groupedDuration(time, exact: true) == "\(ChatRows.duration(time)) (\(time.formatted()) ms)")
    }
}
