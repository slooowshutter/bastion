import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

@Test func a3505_onlyKnownStepsAndConfirmedReferences() throws {
    let stages: [BNWorkspaceStage] = [.building, .readyForPr, .inReview, .readyToMerge, .merged]
    for (index, stage) in stages.enumerated() {
        let progress = try #require(PhoneCompactProgress(stage, number: 212))
        #expect(progress.current == index)
        #expect(progress.labels.count == PhoneShip.trackLabels.count)
        #expect(progress.labels[1] == (index >= 2 ? "PR #212" : "PR"))
        #expect(!progress.waiting)
        #expect(progress.action == ["Ship", "Create PR", "Review", "Merge", "Merged"][index])
    }
    for stage: BNWorkspaceStage? in [nil, .idea, .closed, .unspecified, .UNRECOGNIZED(123)] {
        #expect(PhoneCompactProgress(stage, number: 212) == nil)
    }
    let working = try #require(PhoneCompactProgress(.inReview, number: 0, checksRunning: true))
    #expect(working.action == "Checks")
    #expect(working.labels == PhoneShip.trackLabels)
    let waiting = try #require(PhoneCompactProgress(.readyForPr, number: nil, waiting: true))
    #expect(waiting.spoken.contains("PR waiting for you"))
    #expect(PhoneCompactProgress(.merged, number: 3, waiting: true)?.waiting == false)
}

@MainActor @Test func a3505_trackLeavesRoomForKeyboardAndScalesWithoutWidening() throws {
    #expect(!PhoneCompactProgress.fits(height: 320))
    #expect(PhoneCompactProgress.fits(height: 720))
    let progress = try #require(PhoneCompactProgress(.inReview, number: .max))
    let view = PhoneTrackButton(progress: progress) {}
        .environment(\.dynamicTypeSize, .xxLarge)
        .frame(width: 320)
    let renderer = ImageRenderer(content: view)
    let image = try #require(renderer.cgImage)
    #expect(image.width == 320)
    #expect(CGFloat(image.height) >= PhoneTheme.Metric.tap)
}
