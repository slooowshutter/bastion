import Foundation

extension BNVaultKey {
    /// Only long values are distinctive enough to reject as part of a longer public name.
    public static func isExposed(_ value: String, in names: [String]) -> Bool {
        guard !value.isEmpty else { return false }
        let credential = value.lowercased()
        let embedded = value.unicodeScalars.count >= Limits.vaultMaskMinChars
        return names.contains { name in
            let label = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return label == credential || (embedded && label.range(of: credential, options: .literal) != nil)
        }
    }
}

extension BNMcpHeaderKey {
    public static func validName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= Limits.vaultNameMaxBytes,
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { return false }
        return !name.unicodeScalars.contains {
            $0.properties.isBidiControl || $0.properties.generalCategory == .control
                || $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator
        }
    }

    /// The host ignores ASCII case in public labels, preserving the original spelling.
    public static func foldedName(_ name: String) -> String {
        String(decoding: name.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }

    public static func validValue(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= Limits.secretMaxBytes
            && value.trimmingCharacters(in: .whitespacesAndNewlines) == value
            && !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    static func validID(_ id: String) -> Bool {
        id == "primary" || BastionID.isValid(id)
    }
}

extension BNMcpHeaderTarget {
    public func exposesCredential(_ value: String, in labels: [String]) -> Bool {
        if labels.contains(value) || BNVaultKey.isExposed(value, in: labels) { return true }

        func parts(_ text: String) -> (String, String)? {
            let pair = text.unicodeScalars.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            return (BNMcpHeaderKey.foldedName(String(pair[0])), String(pair[1].drop(while: { $0 == " " })))
        }
        guard let (scheme, key) = parts(value) else { return false }
        // A custom header stays opaque unless its value uses a known scheme.
        switch headerName.lowercased() {
        case "authorization", "proxy-authorization":
            guard !scheme.isEmpty, scheme.utf8.allSatisfy(\.isASCIIHeaderToken) else { return false }
        default:
            guard ["bearer", "basic", "token", "apikey", "api-key", "key"].contains(scheme) else { return false }
        }
        if BNVaultKey.isExposed(key, in: labels) { return true }
        // The scheme and a short credential can be separated by more than one space.
        let sameScheme = labels.compactMap { label -> String? in
            guard let (prefix, rest) = parts(label), prefix == scheme else { return nil }
            return rest
        }
        return BNVaultKey.isExposed(key, in: sameScheme)
    }

    var eligible: Bool {
        guard unknownFields.data.isEmpty, BastionID.isValid(serverID), createdMs > 0, createdMs <= Int64.max,
              url.utf8.count <= Limits.mcpUrlMaxBytes, !url.contains(where: { $0.isWhitespace || $0.isNewline }),
              let parts = URLComponents(string: url), parts.user == nil, parts.password == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(), !host.isEmpty, let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host)),
              !headerName.isEmpty, headerName.utf8.count <= Limits.mcpHeaderNameMax,
              headerName.utf8.allSatisfy({ byte in
                  byte.isASCIIHeaderToken
              }) else { return false }
        return !["host", "content-type", "content-length", "accept", "mcp-session-id", "mcp-protocol-version"].contains(headerName.lowercased())
    }
}

private extension UInt8 {
    var isASCIIHeaderToken: Bool {
        switch self {
        case 48...57, 65...90, 97...122: return true
        default: return "!#$%&'*+-.^_`|~".utf8.contains(self)
        }
    }
}

extension BNMcpHeaderKeys {
    var validAction: Bool {
        guard unknownFields.data.isEmpty, hasTarget, target.eligible, let action else { return false }
        if case .read(let empty) = action { return expectedRevision.isEmpty && empty.unknownFields.data.isEmpty }
        guard BastionID.isValid(expectedRevision) else { return false }
        switch action {
        case .read: return false
        case .add(let add):
            return add.unknownFields.data.isEmpty && add.keyID.isEmpty && BNMcpHeaderKey.validName(add.name)
                && BNMcpHeaderKey.validValue(add.value) && !target.exposesCredential(add.value, in: [add.name])
        case .replace(let value):
            return value.unknownFields.data.isEmpty && BNMcpHeaderKey.validID(value.keyID)
                && value.name.isEmpty && BNMcpHeaderKey.validValue(value.value)
        case .rename(let key):
            return key.unknownFields.data.isEmpty && BNMcpHeaderKey.validID(key.keyID) && BNMcpHeaderKey.validName(key.name)
        case .removeID(let id): return BNMcpHeaderKey.validID(id)
        case .order(let order):
            return order.unknownFields.data.isEmpty && !order.keyIds.isEmpty && order.keyIds.count <= Limits.vaultKeysMax
                && order.keyIds.allSatisfy(BNMcpHeaderKey.validID) && Set(order.keyIds).count == order.keyIds.count
        }
    }

    func accepts(_ response: BNMcpHeaderList) -> Bool {
        guard response.hasTarget, response.target == target,
              response.target.url.utf8.elementsEqual(target.url.utf8),
              response.unknownFields.data.isEmpty, BastionID.isValid(response.revision),
              response.revision != expectedRevision, response.keys.count <= Limits.vaultKeysMax else { return false }
        let ids = response.keys.map(\.keyID)
        var labels = Set<String>()
        guard Set(ids).count == ids.count, response.keys.allSatisfy({ key in
            key.unknownFields.data.isEmpty && BNMcpHeaderKey.validID(key.keyID)
                && BNMcpHeaderKey.validName(key.name) && labels.insert(BNMcpHeaderKey.foldedName(key.name)).inserted
        }) else { return false }
        switch action {
        case .read: return true
        case .add(let entry):
            return response.keys.last?.name.utf8.elementsEqual(entry.name.utf8) == true
                && response.keys.last?.keyID != "primary" && !response.exposes(entry.value)
        case .replace(let entry):
            return ids.contains(entry.keyID) && !response.exposes(entry.value)
        case .rename(let key):
            return response.keys.contains { $0.keyID == key.keyID && $0.name.utf8.elementsEqual(key.name.utf8) }
        case .removeID(let id): return !ids.contains(id)
        case .order(let order): return ids == order.keyIds
        case nil: return false
        }
    }
}

private extension BNMcpHeaderList {
    func exposes(_ value: String) -> Bool {
        revision == value || keys.contains { $0.keyID == value } || target.exposesCredential(value, in: keys.map(\.name))
    }
}
