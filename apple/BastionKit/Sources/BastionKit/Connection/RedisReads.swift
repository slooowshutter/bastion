import Foundation

extension BNListRedisSources {
    var validRedisRequest: Bool {
        unknownFields.data.isEmpty && BastionID.isValid(workspaceID) && workspaceCreatedMs > 0
    }
}

extension BNRedisTarget {
    var validRedisRequest: Bool {
        unknownFields.data.isEmpty && BastionID.isValid(workspaceID) && workspaceCreatedMs > 0 && BastionID.isValid(sourceID)
    }
}

extension BNScanRedis {
    var validRedisRequest: Bool {
        guard unknownFields.data.isEmpty, hasTarget, target.validRedisRequest, !pattern.isEmpty,
              pattern.utf8.count <= Limits.dataFilterValueMaxBytes,
              !pattern.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }
        switch kind {
        case "", "string", "hash", "set", "zset", "list", "stream", "ReJSON-RL": return true
        default: return false
        }
    }
}

extension BNReadRedisKey {
    var validRedisRequest: Bool {
        unknownFields.data.isEmpty && hasTarget && target.validRedisRequest && key.count <= Limits.dataCellMaxBytes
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

private func validRedisKind(_ kind: String) -> Bool {
    !kind.isEmpty && kind.utf8.count <= Limits.dataCellMaxBytes
        && kind.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
}

extension BNReadRedisMetadata {
    var validRedisRequest: Bool {
        get throws {
            guard unknownFields.data.isEmpty, hasTarget, target.validRedisRequest, !keys.isEmpty,
                  keys.count <= Limits.dataPageRows, keys.allSatisfy({ $0.count <= Limits.dataCellMaxBytes }),
                  Set(keys).count == keys.count else { return false }
            return try serializedData().count <= Limits.dataResultBytes
        }
    }
}

extension BNRedisMetadata {
    func confirms(_ sent: BNReadRedisMetadata) throws -> Bool {
        guard unknownFields.data.isEmpty, hasRequest, request == sent, try sent.validRedisRequest,
              rows.count == sent.keys.count, try serializedData().count <= Limits.dataResultBytes else { return false }
        return rows.allSatisfy { row in
            guard row.unknownFields.data.isEmpty, validRedisKind(row.kind), row.hasTtlMs else { return false }
            if row.kind == "none" { return row.ttlMs == -2 && !row.hasMemoryBytes }
            return row.ttlMs >= -1 && row.memoryBytes <= UInt64(Int64.max)
        }
    }
}

extension BNRedisKey {
    func confirms(_ sent: BNReadRedisKey) throws -> Bool {
        guard unknownFields.data.isEmpty, hasRequest, request == sent, hasTtlMs,
              validRedisKind(kind),
              try serializedData().count <= Limits.dataResultBytes else { return false }
        if hasElementCount {
            guard elementCount <= UInt64(Int64.max), ["hash", "list", "set", "zset", "stream"].contains(kind) else { return false }
        }
        if hasStringBytes {
            guard kind == "string", cut, stringBytes > UInt64(value.count), stringBytes <= UInt64(Int64.max) else { return false }
        }
        if kind == "none" { return ttlMs == -2 && !hasMemoryBytes && !hasValue && !cut }
        guard ttlMs >= -1 else { return false }
        if kind == "ReJSON-RL" {
            return hasValue && !cut && value.count <= Limits.dataCellFullMaxBytes && Self.validateJSON(value)
        }
        if kind != "string" { return !hasValue && !cut }
        return hasValue && value.count <= Limits.dataCellFullMaxBytes && (!cut || value.count == Limits.dataCellFullMaxBytes)
    }
}

extension BNReadRedisEntries {
    var validRedisRequest: Bool {
        guard unknownFields.data.isEmpty, hasSource, source.validRedisRequest else { return false }
        switch kind {
        case "hash", "set": return !reverse
        case "list", "zset": return cursor < UInt64(Int64.max)
        default: return false
        }
    }
}

extension BNRedisEntries {
    func confirms(_ sent: BNReadRedisEntries) throws -> Bool {
        guard unknownFields.data.isEmpty, hasRequest, request == sent, sent.validRedisRequest,
              count > 0, count <= UInt64(Int64.max), entries.count <= Limits.dataSchemaObjectsMax,
              try serializedData().count <= Limits.dataResultBytes else { return false }
        // HSCAN and SSCAN use opaque cursors. Their page can be empty or
        // contain duplicates even when Redis reports more to come.
        if sent.kind == "list" || sent.kind == "zset" {
            guard sent.cursor < count else { return false }
            let size = min(UInt64(Limits.dataPageRows), count - sent.cursor)
            let end = sent.cursor + size
            guard entries.count == Int(size), nextCursor == (end == count ? 0 : end) else { return false }
        }
        return entries.allSatisfy { entry in
            entry.unknownFields.data.isEmpty && entry.hasField == (sent.kind == "hash")
                && entry.hasScore == (sent.kind == "zset") && (!entry.hasScore || Self.validScore(entry.score))
        }
    }

    private static func validScore(_ score: String) -> Bool {
        if score == "inf" || score == "+inf" || score == "-inf" { return true }
        // Double alone also accepts hexadecimal floats.
        return score.utf8.allSatisfy { "0123456789.+-eE".utf8.contains($0) } && Double(score)?.isFinite == true
    }
}

extension BNReadRedisStream {
    var validRedisRequest: Bool {
        guard unknownFields.data.isEmpty, hasSource, source.validRedisRequest else { return false }
        return !hasBefore || before.validMessageID
    }
}

private extension BNRedisStreamId {
    var validMessageID: Bool {
        unknownFields.data.isEmpty && (milliseconds != 0 || sequence != 0)
    }
}

extension BNRedisStreamPage {
    func confirms(_ sent: BNReadRedisStream) throws -> Bool {
        guard unknownFields.data.isEmpty, hasRequest, request == sent, sent.validRedisRequest,
              !sent.hasBefore || groups.isEmpty, groups.count <= Limits.dataSchemaObjectsMax,
              entries.count <= Limits.dataPageRows, try serializedData().count <= Limits.dataResultBytes else { return false }
        var names = Set<Data>()
        for group in groups {
            // A group with no delivered messages has the explicit ID 0-0.
            guard group.unknownFields.data.isEmpty, names.insert(group.name).inserted,
                  group.hasLastDelivered, group.lastDelivered.unknownFields.data.isEmpty,
                  group.consumers <= UInt64(Int64.max), group.pending <= UInt64(Int64.max),
                  !group.hasLag || group.lag <= UInt64(Int64.max) else { return false }
        }
        var before = sent.hasBefore ? sent.before : nil
        var remaining = Limits.dataSchemaObjectsMax
        for entry in entries {
            guard entry.unknownFields.data.isEmpty, entry.hasID, entry.id.validMessageID,
                  !entry.fields.isEmpty, entry.fields.count <= remaining,
                  entry.fields.allSatisfy({ $0.unknownFields.data.isEmpty }) else { return false }
            if let bound = before, (entry.id.milliseconds, entry.id.sequence) >= (bound.milliseconds, bound.sequence) {
                return false
            }
            before = entry.id
            remaining -= entry.fields.count
        }
        return true
    }
}

extension BNRedisSlowLog {
    func confirms(_ sent: BNRedisTarget) throws -> Bool {
        guard unknownFields.data.isEmpty, hasTarget, sent.validRedisRequest, target == sent,
              entries.count <= Limits.dataPageRows else { return false }
        // Redis supplies signed integers. IDs order the log even if the server clock moved.
        var previous: UInt64?
        for entry in entries {
            guard entry.unknownFields.data.isEmpty, entry.id <= UInt64(Int64.max),
                  entry.unixSeconds <= UInt64(Int64.max), entry.durationUs <= UInt64(Int64.max) else { return false }
            if let previous, entry.id >= previous { return false }
            previous = entry.id
        }
        return try serializedData().count <= Limits.dataResultBytes
    }
}

extension BNRedisServerFacts {
    func confirms(_ sent: BNRedisTarget) throws -> Bool {
        guard unknownFields.data.isEmpty, hasTarget, sent.validRedisRequest, target == sent,
              databases.count <= Limits.dataSchemaObjectsMax, try serializedData().count <= Limits.dataResultBytes,
              Self.validVersion(redisVersion), Self.validVersion(valkeyVersion),
              !hasUsedBytes || !hasPeakBytes || usedBytes <= peakBytes,
              !hasConnectedClients || !hasClientLimit || connectedClients <= clientLimit,
              !hasBlockedClients || !hasConnectedClients || blockedClients <= connectedClients,
              !hasBlockedClients || !hasClientLimit || blockedClients <= clientLimit else { return false }
        switch evictionPolicy {
        case "", "noeviction", "allkeys-lru", "allkeys-lfu", "allkeys-random",
             "volatile-lru", "volatile-lfu", "volatile-random", "volatile-ttl": break
        default: return false
        }
        var previous: UInt64?
        for db in databases {
            if let previous, db.database <= previous { return false }
            guard db.unknownFields.data.isEmpty, db.expiring <= db.keys,
                  !db.hasAverageTtlMs || (db.expiring > 0 && db.averageTtlMs > 0) else { return false }
            previous = db.database
        }
        // A reported zero is still a measurement. A target alone is not.
        return !databases.isEmpty || !redisVersion.isEmpty || !valkeyVersion.isEmpty || !evictionPolicy.isEmpty
            || hasUptimeSeconds || hasUsedBytes || hasPeakBytes || hasLimitBytes || hasHits || hasMisses
            || hasCommandsPerSecond || hasConnectedClients || hasClientLimit || hasBlockedClients
    }

    private static func validVersion(_ version: String) -> Bool {
        if version.isEmpty { return true }
        let parts = version.split(separator: ".", maxSplits: 3, omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { part in
            guard let value = UInt64(part) else { return false }
            return String(value).utf8.elementsEqual(part.utf8)
        }
    }
}

extension BNRedisKey {
    public enum JSONToken: Sendable { case open, close, field, colon, comma, value }

    /// Validate without converting numbers or collecting an object graph.
    /// The visitor gets original tokens in order. Discard its work on failure.
    public static func validateJSON(
        _ bytes: Data, visit: (JSONToken, ArraySlice<UInt8>) -> Void = { _, _ in }
    ) -> Bool {
        guard !bytes.isEmpty, bytes.count <= Limits.dataResultBytes,
              String(decoding: bytes, as: UTF8.self).utf8.elementsEqual(bytes) else { return false }
        enum Need { case value, key, colon, separator }
        var need = Need.value
        var stack = [UInt8]()
        let backing = Array(bytes)
        var input = backing[...]
        func space(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }
        func codeUnit() -> UInt16? {
            guard input.count >= 4, input.prefix(4).allSatisfy({ UnicodeScalar($0).properties.isASCIIHexDigit }),
                  let unit = UInt16(String(decoding: input.prefix(4), as: UTF8.self), radix: 16) else { return nil }
            input.removeFirst(4)
            return unit
        }
        func string() -> Bool {
            input.removeFirst()
            while let byte = input.popFirst() {
                guard byte >= 32 else { return false }
                if byte == UInt8(ascii: "\"") { return true }
                if byte == UInt8(ascii: "\\") {
                    guard let next = input.popFirst() else { return false }
                    if next == UInt8(ascii: "u") {
                        guard let unit = codeUnit(), !UTF16.isTrailSurrogate(unit) else { return false }
                        if UTF16.isLeadSurrogate(unit) {
                            guard input.popFirst() == UInt8(ascii: "\\"), input.popFirst() == UInt8(ascii: "u"),
                                  let pair = codeUnit(), UTF16.isTrailSurrogate(pair) else { return false }
                        }
                    } else if !"\"\\/bfnrt".utf8.contains(next) { return false }
                }
            }
            return false
        }
        func digits() -> Bool {
            let start = input.startIndex
            while let byte = input.first, (48...57).contains(byte) { input.removeFirst() }
            return input.startIndex > start
        }
        func number() -> Bool {
            if input.first == UInt8(ascii: "-") { input.removeFirst() }
            if input.first == UInt8(ascii: "0") { input.removeFirst() }
            else if !digits() { return false }
            if input.first == UInt8(ascii: ".") {
                input.removeFirst()
                guard digits() else { return false }
            }
            if input.first == UInt8(ascii: "e") || input.first == UInt8(ascii: "E") {
                input.removeFirst()
                if input.first == UInt8(ascii: "-") || input.first == UInt8(ascii: "+") { input.removeFirst() }
                guard digits() else { return false }
            }
            return true
        }
        while true {
            while let byte = input.first, space(byte) { input.removeFirst() }
            guard let byte = input.first else { break }
            let start = input.startIndex
            switch need {
            case .value:
                if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                    input.removeFirst()
                    let end = byte == UInt8(ascii: "{") ? UInt8(ascii: "}") : UInt8(ascii: "]")
                    while let next = input.first, space(next) { input.removeFirst() }
                    if input.first == end {
                        input.removeFirst()
                        visit(.value, [byte, end][...])
                        need = .separator
                    } else {
                        visit(.open, backing[start...start])
                        stack.append(end)
                        need = byte == UInt8(ascii: "{") ? .key : .value
                    }
                    continue
                } else if byte == UInt8(ascii: "\"") {
                    guard string() else { return false }
                } else if input.starts(with: "true".utf8) || input.starts(with: "null".utf8) {
                    input.removeFirst(4)
                } else if input.starts(with: "false".utf8) {
                    input.removeFirst(5)
                } else if !number() { return false }
                visit(.value, backing[start..<input.startIndex])
                need = .separator
            case .key:
                guard byte == UInt8(ascii: "\""), string() else { return false }
                visit(.field, backing[start..<input.startIndex])
                need = .colon
            case .colon:
                guard byte == UInt8(ascii: ":") else { return false }
                visit(.colon, input.prefix(1))
                input.removeFirst()
                need = .value
            case .separator:
                guard let end = stack.last else { return false }
                if byte == end {
                    stack.removeLast()
                    visit(.close, input.prefix(1))
                } else {
                    guard byte == UInt8(ascii: ",") else { return false }
                    visit(.comma, input.prefix(1))
                    need = end == UInt8(ascii: "}") ? .key : .value
                }
                input.removeFirst()
            }
        }
        return stack.isEmpty && need == .separator
    }
}
