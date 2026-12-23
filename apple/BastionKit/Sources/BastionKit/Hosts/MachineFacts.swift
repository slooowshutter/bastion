import Foundation

/// A one-time reading. It never uses the phone's battery to fill in missing Mac data.
public struct MachineFacts: Equatable, Sendable {
    public let measured: Date
    public let hardware: String?
    public let system: String?
    public let power: String?
    public let onBattery: Bool?

    public let engine: String?

    static func build(_ text: String) -> String? {
        guard text.utf8.count <= Limits.deviceNameMax,
              text == "dev" || text.wholeMatch(of: /v?[0-9]+(?:\.[0-9]+)*/) != nil else { return nil }
        return text
    }

    public init?(_ report: BNMachineFacts, engine: String? = nil) {
        self.engine = engine.flatMap(Self.build)
        let model = report.modelIdentifier
        let cpu = report.processor
        let version = report.osVersion
        guard report.unknownFields.data.isEmpty,
              report.measuredMs > 0, report.measuredMs <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000),
              !report.hasBatteryPercent || report.batteryPercent <= 100,
              [model, cpu, version].allSatisfy({ $0.utf8.count <= Limits.deviceNameMax }),
              model.isEmpty || model.wholeMatch(of: /i?Mac[A-Za-z]*[0-9]+,[0-9]+/) != nil,
              cpu.isEmpty || (cpu.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9 ()@.\-]*/) != nil
                && !ToolCallText.sensitive(cpu)),
              version.isEmpty || version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil else { return nil }

        measured = Date(timeIntervalSince1970: Double(report.measuredMs) / 1_000)
        var parts = [model, cpu].filter { !$0.isEmpty }
        if report.physicalCores > 0 {
            parts.append(report.physicalCores == 1 ? "1 core" : "\(report.physicalCores) cores")
        }
        if report.memoryBytes > 0 {
            guard let bytes = Int64(exactly: report.memoryBytes) else { return nil }
            parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory))
        }
        hardware = parts.isEmpty ? nil : parts.joined(separator: " · ")
        system = version.isEmpty ? nil : "macOS \(version)"
        onBattery = report.hasOnBattery ? report.onBattery : nil
        var energy: [String] = []
        if let onBattery {
            energy.append(onBattery ? "On battery" : "Plugged in")
        }
        if report.hasBatteryPercent {
            energy.append("\(report.batteryPercent)% charge")
        }
        if onBattery == true { energy.append("Plug it in for a long run.") }
        power = energy.isEmpty ? nil : energy.joined(separator: " · ")
        guard hardware != nil || power != nil || system != nil else { return nil }
    }
}
