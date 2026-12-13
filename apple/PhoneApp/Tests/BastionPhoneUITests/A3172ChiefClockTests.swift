import Foundation
import Observation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3172_clockSnapshotKeepsAdvancingOnTheSelectedMac() {
    let local = Date(timeIntervalSince1970: 1_795_000_000)
    let remote = local.addingTimeInterval(-15)
    let offset = PhoneModel.hostClockOffset(hostTimeMs: RetryTicks.ms(remote), now: local)
    let home = PhoneModel.HostClock(recordID: "home", offset: offset)
    let work = PhoneModel.HostClock(recordID: "work", offset: offset)
    let corrected = PhoneModel.HostClock(recordID: "home", offset: 0)
    #expect(home != work && home != corrected)
    let tick: @Sendable (Date) -> Date = { home.now(at: $0) }
    #expect(tick(local) == remote)
    let created = RetryTicks.ms(remote)
    let until = RetryTicks.ms(remote.addingTimeInterval(Limits.chiefUndoWait))
    #expect(ChiefStripRow.left(createdMs: created, runsAtMs: until, at: tick(local)).share == 1)
    let later = local.addingTimeInterval(Limits.chiefUndoWait)
    #expect(ChiefStripRow.left(createdMs: created, runsAtMs: until, at: tick(later)).seconds == 0)
    let failed = ChiefStripRow(id: "failed", kind: .failed(problem: "Unavailable", endedMs: created), place: "", shortPlace: "", line: "")
    #expect(ChiefStripRow.shown([failed], at: tick(local)) == [failed])
    #expect(ChiefStripRow.shown([failed], at: tick(local.addingTimeInterval(Limits.chiefFailedShown))).isEmpty)
    #expect(PhoneModel.hostClockOffset(hostTimeMs: 0, now: local) == 0)
    #expect(PhoneModel.hostClockOffset(hostTimeMs: .max, now: local) == 0)
}

@MainActor @Test func a3172_unknownRecordsUseLocalTimeAndAWelcomeUpdatesTheObservedClock() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let model = phoneModel(folder, host: host, keys: keys)
    let date = PhoneChiefSample.now
    let missing = model.hostClock(of: "unknown")
    #expect(missing.now(at: date) == date)
    model.start()
    model.add(record)
    await phoneEventually("first welcome") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    await model.stop()
    await confirmation("a fresh welcome invalidates the strip clock") { updated in
        let clock = withObservationTracking {
            model.hostClock(of: record.id)
        } onChange: {
            updated()
        }
        #expect(clock.recordID == record.id)
        model.start(recordID: record.id)
        await phoneEventually("second welcome") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    }
    let live = model.hostClock(of: record.id)
    #expect(live.now(at: date) == model.hostNow(of: record.id, at: date))
    #expect(missing == model.hostClock(of: "unknown"))
    await model.stop()
}

@MainActor @Test func a3172_previewKeepsItsPinnedTimeWithoutALiveClock() {
    #expect(EnvironmentValues().chiefStripClock == nil)
    #expect(ChiefThreadScreen().stripNow() == PhoneChiefSample.now)
    let fixed = PhoneChiefSample.now.addingTimeInterval(Limits.chiefUndoWait)
    #expect(ChiefThreadScreen(stripNow: { fixed }).stripNow() == fixed)
}
