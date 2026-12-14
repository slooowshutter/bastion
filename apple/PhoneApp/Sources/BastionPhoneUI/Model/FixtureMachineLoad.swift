#if DEBUG || targetEnvironment(simulator)
import BastionKit
import Foundation

actor FixtureMachineLoad {
    static var enabled: FixtureMachineLoad? {
        let flags = ProcessInfo.processInfo.arguments
        let facts = flags.contains("--fixture-machine-facts")
        return facts || flags.contains("--fixture-machine-load") ? FixtureMachineLoad(factsEnabled: facts) : nil
    }

    let factsEnabled: Bool
    private(set) var factReads = 0
    private(set) var reads = 0
    private var available = true
    private var held = false
    private var waiting: CheckedContinuation<Void, Never>?

    init(factsEnabled: Bool = false) { self.factsEnabled = factsEnabled }

    func setAvailable(_ value: Bool) { available = value }

    func hold(_ value: Bool) {
        held = value
        if !value {
            waiting?.resume()
            waiting = nil
        }
    }

    private func ready() async -> Bool {
        guard available, waiting == nil else { return false }
        if held { await withCheckedContinuation { waiting = $0 } }
        return true
    }

    func readFacts() async -> BNMachineFacts? {
        factReads += 1
        guard factsEnabled, await ready() else { return nil }
        var report = BNMachineFacts()
        report.measuredMs = UInt64(Date().timeIntervalSince1970 * 1_000)
        report.modelIdentifier = "MacBookPro18,3"
        report.processor = "Apple M1 Pro"
        report.physicalCores = 8
        report.memoryBytes = 16 << 30
        report.osVersion = "15.5"
        report.onBattery = factReads == 1
        report.batteryPercent = 62
        return report
    }

    func read() async -> BNMachineLoad? {
        reads += 1
        guard await ready() else { return nil }
        var report = BNMachineLoad()
        report.measuredMs = UInt64(Date().timeIntervalSince1970 * 1_000)
        let tick = UInt64(Limits.hotSampleEvery * 1_000)
        for index: UInt64 in [21, 6, 5, 2, 1, 0] {
            var sample = BNMachineLoadSample()
            sample.atMs = report.measuredMs - tick * index
            sample.processes = UInt32(400 + index)
            sample.agents = 1
            sample.memoryPercent = UInt32(50 + index)
            if index == 5 || index <= 1 { sample.processorPercent = UInt32(22 + index * 6) }
            report.samples.append(sample)
        }
        return report
    }
}
#endif
