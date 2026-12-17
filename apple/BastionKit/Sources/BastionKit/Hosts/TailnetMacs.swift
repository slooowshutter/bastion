import Foundation

extension BNTailnet {
    /// Use only the answering host's report. No name lookups or peer probes.
    func selectableMacs(endpoint: URL?) -> [BNTailnetDevice]? {
        distinctPeers(endpoint: endpoint)?.filter { $0.os == "macOS" }
    }

    func distinctPeers(endpoint: URL?) -> [BNTailnetDevice]? {
        guard Self.validLabel(host) else { return nil }
        let endpointHost = endpoint?.host
        let ownAddress = endpointHost.flatMap(TailnetCheck.address)
        var names = [host.lowercased(): 1]
        if let endpointHost, ownAddress == nil, let label = endpointHost.split(separator: ".").first {
            names[label.lowercased()] = 1
        }
        var addresses = [Data: Int]()
        // Even a non-Mac or a noncanonical spelling can make a choice ambiguous.
        for peer in devices {
            names[peer.name.lowercased(), default: 0] += 1
            if let address = TailnetCheck.address(peer.address) {
                addresses[address, default: 0] += 1
            }
        }
        return devices.filter { peer in
            guard Self.validLabel(peer.name), names[peer.name.lowercased()] == 1,
                  let address = TailnetCheck.address(peer.address), address != ownAddress, addresses[address] == 1,
                  TailnetCheck.isTailnet(address), TailnetCheck.canonical(address) == peer.address else { return false }
            return true
        }
    }

    private static func validLabel(_ name: String) -> Bool {
        PairLink.nameProblem(name) == nil && !name.hasPrefix("-") && !name.hasSuffix("-")
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
