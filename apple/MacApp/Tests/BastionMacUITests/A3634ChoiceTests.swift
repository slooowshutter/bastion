import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3634_aVerifiedWarningGivesTheAccountActionASolidFill() throws {
    let now = Date()
    for theme in ["graphite", "notion"] {
        let look = DashboardLook(StyleTokens.of(theme))
        func image(_ percent: Double?, reset: Date, emphasized: Bool) throws -> Data {
            let allowance = UsageAllowance(percent: percent, reset: reset, now: now)
            let label = DashboardClaudeChoiceLabel(action: "Use first for new chats", allowance: allowance, look: look)
            #expect(label.emphasized == emphasized)
            let view = NSHostingView(rootView: label.font(look.ui(DashboardMetrics.bodyFont)))
            return try Snapshotter.png(of: view, size: NSSize(width: 174, height: 52), scale: 1)
        }
        let later = now.addingTimeInterval(60)
        let normal = try image(79.9, reset: later, emphasized: false)
        let low = try image(80, reset: later, emphasized: true)
        #expect(low != normal)
        #expect(try image(100, reset: later, emphasized: true) == low)
        #expect(try image(100, reset: now, emphasized: false) == normal)
        #expect(try image(nil, reset: later, emphasized: false) == normal)
        Attachment.record(low, named: "a3634-\(theme).png")
    }
}
