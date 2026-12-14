#if DEBUG || targetEnvironment(simulator)
import BastionKit
import Foundation

actor FixtureMachineLoad {
    static var enabled: FixtureMachineLoad? {
        ProcessInfo.processInfo.arguments.contains("--fixture-machine-load") ? FixtureMachineLoad() : nil
    }

    private(set) var reads = 0
    private var available = true
    private var held = false
    private var waiting: CheckedContinuation<Void, Never>?

    func setAvailable(_ value: Bool) { available = value }

    func hold(_ value: Bool) {
        held = value
        if !value {
            waiting?.resume()
            waiting = nil
        }
    }

    func read() async -> BNMachineLoad? {
        reads += 1
        guard available, waiting == nil else { return nil }
        if held { await withCheckedContinuation { waiting = $0 } }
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
