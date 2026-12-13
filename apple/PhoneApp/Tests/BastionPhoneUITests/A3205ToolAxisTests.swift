import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor @Test func a3205_midnightFollowsItsBarWithNoOverlappingCaptions() {
    let count = PhoneActivity.hourCount
    let gap = PhoneTheme.Workspaces.rowLineGap
    for width: CGFloat in [144, 320, 420, 760] {
        for size: CGFloat in [1, 2] {
            let measures = [104, 30, 55].map { CGSize(width: min(width, CGFloat($0) * size), height: 18 * size) }
            for index in 0..<count {
                let frames = PhoneToolAxis(marker: index).frames(width: width, sizes: measures)
                let barWidth = (width - CGFloat(count - 1) * gap) / CGFloat(count)
                let center = CGFloat(index) * (barWidth + gap) + barWidth / 2
                let half = measures[2].width / 2
                #expect(abs(frames[2].midX - max(half, min(center, width - half))) < 0.001)
                #expect(frames[0].minX == 0 && frames[1].maxX == width)
                #expect(!frames[0].intersects(frames[1]))
                #expect(!frames[0].intersects(frames[2]))
                #expect(!frames[1].intersects(frames[2]))
            }
            let ends = PhoneToolAxis(marker: nil).frames(width: width, sizes: Array(measures.prefix(2)))
            #expect(ends.count == 2 && !ends[0].intersects(ends[1]))
        }
    }
}
