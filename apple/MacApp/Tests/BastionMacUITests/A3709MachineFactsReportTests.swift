import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3709_verifiedReportWrapsInALightOrDarkCardWithoutTruncation() throws {
    let report = BNMachineFacts.with {
        $0.measuredMs = a959NowMs
        $0.modelIdentifier = "MacBookPro18,2"
        $0.processor = "Apple M1 Max"
        $0.physicalCores = 10
        $0.memoryBytes = 32 << 30
        $0.osVersion = "26.1"
        $0.onBattery = true
        $0.batteryPercent = 72
    }
    let facts = try #require(MachineFacts(report, engine: "1.2.3"))
    for light in [true, false] {
        let look = DashboardLook(light ? a3002LightStyle() : Theme.defaultStyle)
        var heights: [CGFloat] = []
        for width: CGFloat in [320, 620] {
            let card = DashboardMachineFactsReport(name: "Travel Mac", facts: facts, look: look)
                .padding(DashboardMachinesMetrics.pad)
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(look.card)
                .environment(\.colorScheme, light ? .light : .dark)
            let root = NSHostingView(rootView: card)
            let size = root.fittingSize
            let window = host(root, size: size)
            defer { window.close() }
            #expect(size.width == width && size.height > 0)
            heights.append(size.height)
            Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1),
                              named: "a3709-\(light ? "light" : "dark")-\(Int(width)).png")
        }
        #expect(heights[0] > heights[1])
    }
}
