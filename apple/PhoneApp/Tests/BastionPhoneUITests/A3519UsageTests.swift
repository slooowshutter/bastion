import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3519Now = Date(timeIntervalSince1970: 1_800_000_000)

private func a3519Window(_ name: String, _ reading: Double?) -> PhoneUsageReport.Limit {
    .init(id: .init(kind: AgentKinds.claude.id, account: name, name: "session"),
          percent: reading, reset: a3519Now.addingTimeInterval(3600), expired: false)
}

private func a3519Source(_ names: [String], active: String? = nil) -> PhoneUsageSource {
    var organization = BNOrganization()
    organization.name = "Studio"
    organization.accounts = names.map { name in
        BNAgentAccount.with {
            $0.agent = AgentKinds.claude.id
            $0.name = name
        }
    }
    return PhoneUsageSource(
        now: a3519Now, organizations: [organization], activeClaude: active,
        limits: { _ in BNLimitSamples() }, tokens: { _ in BNUsageReport() })
}

@MainActor @Test func a3519_usesOnlyAnUnambiguousReportedAccountFromTheSelectedMac() {
    let a = a3519Window("Home", 21)
    let b = a3519Window("Office", 89)
    func selected(_ host: PhoneUsageSource, _ limits: [PhoneUsageReport.Limit]) -> PhoneUsageReport.Window? {
        var report = PhoneUsageReport()
        report.limits = limits
        let rows = PhoneHomeUsageAccount.rows(report, organizations: host.organizations)
        return PhoneHomeUsageAccount.highlightedSession(rows, host: host)
    }
    #expect(selected(a3519Source(["Home"]), [a]) == a.id)
    #expect(selected(a3519Source(["Home", "Office"]), [a, b]) == nil)
    #expect(selected(a3519Source(["Home", "Office"], active: "Office"), [a, b]) == b.id)
    #expect(selected(a3519Source(["Office"]), [a]) == nil)
    #expect(selected(a3519Source(["Home", "Office"], active: "Office"), [a]) == nil)
    #expect(selected(a3519Source(["Home", "Home"], active: "Home"), [a]) == nil)
    #expect(selected(a3519Source([""]), [a3519Window("", 50)]) == nil)
}

@MainActor @Test func a3519_neverPromisesAnExpiredOrUnmeasuredBalance() {
    func reading(_ value: PhoneUsageReport.Limit, now: Date = a3519Now) -> String? {
        PhoneHomeUsageMeter(limit: value, now: now).remaining
    }
    var sample = a3519Window("Home", 21)
    #expect(reading(sample) == "79% left")
    #expect(reading(a3519Window("Home", 0)) == "100% left")
    #expect(reading(a3519Window("Home", 100)) == "0% left")
    #expect(reading(a3519Window("Home", 101)) == "0% left")
    for value: Double? in [nil, .infinity, -1, .nan] { #expect(reading(a3519Window("Home", value)) == nil) }
    #expect(reading(sample, now: a3519Now.addingTimeInterval(3600)) == nil)
    sample = .init(id: sample.id, percent: 21, reset: nil, expired: false)
    #expect(reading(sample) == nil)
    let week = PhoneUsageReport.Window(kind: "claude", account: "Home", name: "weekly_all")
    #expect(reading(.init(id: week, percent: 21, reset: .distantFuture, expired: false)) == nil)
}
