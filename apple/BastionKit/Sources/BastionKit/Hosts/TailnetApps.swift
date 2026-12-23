import Foundation

/// A connected app can report its device name. A connection does not tell us which screen is open.
public struct TailnetApps: Equatable, Sendable {
    public let names: [String]

    /// Device labels are untrusted even when the connection itself is verified.
    public static func safeName(_ name: String) -> Bool {
        PairLink.nameProblem(name) == nil && name.trimmingCharacters(in: .whitespacesAndNewlines) == name
            && !name.unicodeScalars.contains { [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
            && !ToolCallText.sensitive(name)
            && !name.contains(where: { ".:/@\\".contains($0) }) && UUID(uuidString: name) == nil
    }

    init?(_ report: BNTailnet, endpoint: URL?) {
        // Filtering unverified peers here could turn an incomplete report into a false empty result.
        guard report.unknownFields.data.isEmpty, let peers = report.distinctPeers(endpoint: endpoint),
              peers.count == report.devices.count else { return nil }
        var labels = Set<String>()
        var apps = [String]()
        for peer in peers {
            guard peer.unknownFields.data.isEmpty, peer.online || peer.apps.isEmpty,
                  !peer.testable || !peer.apps.isEmpty else { return nil }
            for name in peer.apps {
                guard Self.safeName(name),
                      labels.insert(name.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)).inserted
                else { return nil }
                apps.append(name)
            }
        }
        names = apps
    }
}
