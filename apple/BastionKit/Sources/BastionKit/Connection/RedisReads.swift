import Foundation

extension BNListRedisSources {
    var validRedisRequest: Bool {
        unknownFields.data.isEmpty && BastionID.isValid(workspaceID) && workspaceCreatedMs > 0
    }
}

private extension BNRedisTarget {
    var valid: Bool {
        unknownFields.data.isEmpty && BastionID.isValid(workspaceID) && workspaceCreatedMs > 0 && BastionID.isValid(sourceID)
    }
}

extension BNScanRedis {
    var validRedisRequest: Bool {
        guard unknownFields.data.isEmpty, hasTarget, target.valid, !pattern.isEmpty,
              pattern.utf8.count <= Limits.dataFilterValueMaxBytes,
              !pattern.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }
        switch kind {
        case "", "string", "hash", "set", "zset", "list", "stream": return true
        default: return false
        }
    }
}

extension BNReadRedisKey {
    var validRedisRequest: Bool {
        unknownFields.data.isEmpty && hasTarget && target.valid && key.count <= Limits.dataCellMaxBytes
    }
}

extension BNRedisSources {
    func confirms(_ requested: BNListRedisSources) throws -> Bool {
        guard unknownFields.data.isEmpty, workspaceID.utf8.elementsEqual(requested.workspaceID.utf8),
              workspaceCreatedMs == requested.workspaceCreatedMs, sources.count <= Limits.dataConnectionsMax,
              try serializedData().count <= Limits.dataResultBytes else { return false }
        // The finder keeps distinct variables pointing to the same endpoint.
        // Within each file a repeated variable has already been resolved.
        var ids = Set<String>()
        var previous = Data()
        var keys = Set<String>()
        var files = 0
        for item in sources {
            guard item.valid, ids.insert(item.sourceID).inserted else { return false }
            let path = Data(item.source.path.utf8)
            if path != previous {
                files += 1
                guard files <= Limits.dataEnvFilesMax, previous.lexicographicallyPrecedes(path) else { return false }
                previous = path
                keys.removeAll()
            }
            guard keys.insert(item.source.key).inserted else { return false }
        }
        return true
    }
}

private extension BNRedisSource {
    var valid: Bool {
        guard unknownFields.data.isEmpty, BastionID.isValid(sourceID), hasSource, source.validRedisOrigin,
              port != 0, UInt16(exactly: port) != nil else { return false }
        let local = host == "localhost" || host == "127.0.0.1" || host == "::1"
        guard local || (tls && validTLSHost) else { return false }
        let production = source.path.lowercased().contains("prod") || source.key.lowercased().contains("prod")
        return tag == (production ? .production : local ? .local : .remote)
    }

    private var validTLSHost: Bool {
        guard !host.isEmpty, !host.contains("["), !host.contains("]") else { return false }
        if TailnetCheck.address(host) != nil { return true }
        let name = host.hasSuffix(".") ? host.dropLast() : host[...]
        guard name.utf8.count <= Limits.sshNameMax else { return false }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last, !last.allSatisfy(\.isNumber) else { return false }
        return labels.allSatisfy { label in
            // The two high bits of a DNS label's length byte are reserved.
            guard let size = UInt8(exactly: label.utf8.count), size > 0, size.leadingZeroBitCount >= 2,
                  label.first != "-", label.last != "-" else { return false }
            return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}

private extension BNDataSource {
    var validRedisOrigin: Bool {
        guard unknownFields.data.isEmpty, BNWorkspaceDiff.validStepPath(path),
              !path.unicodeScalars.contains(where: { scalar in
                  scalar.properties.generalCategory == .format || scalar.properties.generalCategory == .lineSeparator
                      || scalar.properties.generalCategory == .paragraphSeparator || "\\@:%#?=".unicodeScalars.contains(scalar)
              }),
              let last = path.utf8.split(separator: UInt8(ascii: "/")).last,
              let first = key.first, first == "_" || (first.isASCII && first.isLetter), key.utf8.count <= Limits.fileReadMaxBytes,
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }) else { return false }
        let name = String(decoding: last, as: UTF8.self)
        return (name == ".env" || name.hasPrefix(".env."))
            && ![".example", ".sample", ".template", ".dist"].contains(where: name.hasSuffix)
    }
}

extension BNRedisBatch {
    func confirms(_ sent: BNScanRedis) throws -> Bool {
        // Swift String equality would also accept a canonically equivalent
        // pattern, but Redis matches the exact UTF-8 bytes from the owner.
        guard unknownFields.data.isEmpty, hasRequest, request == sent, request.pattern.utf8.elementsEqual(sent.pattern.utf8),
              !hasDatabaseSize || sent.cursor == 0, keys.count <= Limits.dataSchemaObjectsMax else { return false }
        return try serializedData().count <= Limits.dataResultBytes
    }
}

extension BNRedisKey {
    func confirms(_ sent: BNReadRedisKey) throws -> Bool {
        guard unknownFields.data.isEmpty, hasRequest, request == sent, hasTtlMs,
              !kind.isEmpty, kind.utf8.count <= Limits.dataCellMaxBytes,
              kind.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              try serializedData().count <= Limits.dataResultBytes else { return false }
        if kind == "none" { return ttlMs == -2 && !hasMemoryBytes && !hasValue && !cut }
        guard ttlMs >= -1 else { return false }
        if kind != "string" { return !hasValue && !cut }
        return hasValue && value.count <= Limits.dataCellFullMaxBytes && (!cut || value.count == Limits.dataCellFullMaxBytes)
    }
}
