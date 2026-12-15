import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4123_homeHighlightsTheVerifiedCurrentChatWithoutChangingNewChatOrder() {
    let names = ["First", "Second", "Current"]
    let org = BNOrganization.with { org in
        org.name = "Studio"
        org.accounts = names.map { name in
            BNAgentAccount.with {
                $0.agent = AgentKinds.claude.id
                $0.name = name
            }
        }
    }
    let now = Date()
    var report = PhoneUsageReport()
    report.limits = names.map {
        .init(id: .init(kind: AgentKinds.claude.id, account: $0, name: "session"),
              percent: 21, reset: now.addingTimeInterval(3600), expired: false)
    }
    let accounts = PhoneHomeUsageAccount.rows(report, organizations: [org])
    func page(_ active: String?, _ choice: PhoneAccountWindow = .five, owners: [BNOrganization]? = nil,
              rows: [PhoneHomeUsageAccount]? = nil) -> PhoneAccountWindows {
        let host = PhoneUsageSource(now: now, organizations: owners ?? [org], activeClaude: active,
                                    limits: { _ in BNLimitSamples() }, tokens: { _ in BNUsageReport() })
        return PhoneAccountWindows(accounts: rows ?? accounts, host: host, scope: PhoneHomeUsageMeter.homeScope,
                                   choice: .constant(choice), settings: {})
    }
    let home = page("Current")
    let ordered = ["Current", "First", "Second"]
    #expect(home.display.rows.map(\.id.name) == ordered)
    #expect(home.display.highlighted == report.limits.last?.id)
    #expect(home.accounts.map(\.id.name) == names)
    #expect(home.host.organizations == [org])
    let week = page("Current", .week)
    #expect(week.display.rows.map(\.id.name) == ordered)
    #expect(week.display.highlighted == nil)
    var settings = home
    settings.settings = nil
    #expect(settings.display.rows.map(\.id.name) == names)
    #expect(settings.display.highlighted == nil)
    var disputed = accounts
    disputed[2].usageNote = "Unavailable"
    for other in [page(nil), page("Missing"), page("Current", owners: [org, org]), page("Current", rows: disputed)] {
        #expect(other.display.rows.map(\.id.name) == names)
        #expect(other.display.highlighted == nil)
    }
}

@MainActor @Test func a4123_homeBarsUseTheSharedThresholdsEvenWithAnAllowance() {
    let now = Date()
    let reset = now.addingTimeInterval(3600)
    let red = Double(UsageMeterThresholds.redFrom)
    for used in [Double(UsageMeterThresholds.orangeFrom), red.nextDown, red, red.nextUp, 100] {
        let limit = PhoneUsageReport.Limit(
            id: .init(kind: AgentKinds.claude.id, account: "Studio", name: "session"),
            percent: used, reset: reset, expired: false)
        let warning = UsageAllowance(percent: used, reset: reset, now: now)
        var meter = PhoneHomeUsageMeter(limit: limit, now: now, allowance: warning)
        #expect(meter.meterColor(used) == PhoneHomeUsageMeter.tint(used))
        meter.scope = "usage.accounts"
        if case .low = warning {
            #expect(meter.meterColor(used) == PhoneTheme.Color.amber)
        }
    }
}
