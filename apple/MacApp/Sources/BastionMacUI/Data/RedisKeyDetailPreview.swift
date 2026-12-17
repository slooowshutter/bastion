import BastionKit
import Foundation

struct RedisStringPreview {
    let bytes: Data
    let text: String?
    let cut: Bool

    init(_ key: BNRedisKey) {
        self.init(bytes: key.value, cut: key.cut)
    }

    init(bytes: Data, cut: Bool = false) {
        self.bytes = bytes
        text = Self.utf8(bytes)
        self.cut = cut
    }

    static func utf8(_ bytes: Data) -> String? {
        let value = String(decoding: bytes, as: UTF8.self)
        return value.utf8.elementsEqual(bytes) ? value : nil
    }

    static func section(_ value: String, at index: Int) -> String {
        String(value[sectionRange(value, at: index)])
    }

    /// A section boundary inside a displayed character belongs to the
    /// following section. Keep a match that crosses the boundary together.
    static func sectionRange(
        _ value: String, at index: Int, revealing hit: Range<String.Index>? = nil
    ) -> Range<String.Index> {
        let bytes = value.utf8
        func boundary(_ offset: Int) -> String.Index {
            var end = bytes.index(bytes.startIndex, offsetBy: offset, limitedBy: bytes.endIndex) ?? bytes.endIndex
            while end > bytes.startIndex && String.Index(end, within: value) == nil {
                bytes.formIndex(before: &end)
            }
            return end
        }
        let size = Limits.dataCellMaxBytes
        guard index >= 0, index <= bytes.count / size else { return bytes.endIndex..<bytes.endIndex }
        let end = boundary((index + 1) * size)
        if let hit, hit.upperBound > end {
            let next = boundary(bytes.distance(from: bytes.startIndex, to: hit.lowerBound) + size)
            return hit.lowerBound..<max(next, value.index(after: hit.lowerBound))
        }
        return boundary(index * size)..<end
    }

    var size: String {
        let count = "\(bytes.count) \(bytes.count == 1 ? "byte" : "bytes")"
        return cut ? "Partial string · \(count) received · total unknown" : count
    }

    var number: String? {
        guard !cut, let text, Self.numeric(text) else { return nil }
        return text
    }

    private static func numeric(_ value: String) -> Bool {
        value.wholeMatch(of: /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/) != nil
    }

    static func escaped(_ value: String, key: Bool) -> String {
        var result = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\" where key: result += "\\\\"
            case "\"" where key: result += "\\\""
            case "\n": result += key ? "\\n" : "\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator:
                    result += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
                default:
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    func hex(section: Int) -> String {
        guard section >= 0, section <= bytes.count / Limits.dataCellMaxBytes else { return "" }
        let start = section * Limits.dataCellMaxBytes
        let end = min(start + Limits.dataCellMaxBytes, bytes.count)
        // The prototype places sixteen octets beside their printable ASCII.
        return stride(from: start, to: end, by: 16).map { offset in
            let row = bytes.dropFirst(offset).prefix(16)
            let hex = row.map { String(format: "%02x", $0) }.joined(separator: " ")
            let ascii = row.map { (32...126).contains($0) ? $0 : UInt8(ascii: ".") }
            return String(format: "%08x  ", offset) + hex + "  " + String(decoding: ascii, as: UTF8.self)
        }.joined(separator: "\n")
    }

    /// Keep the original tokens, including duplicate fields and the spelling of
    /// numbers. Re-encoding a Foundation object could silently change both.
    var json: String? {
        guard !cut, text != nil else { return nil }
        var output = [UInt8]()
        var depth = 0
        func newline() {
            output.append(10)
            // Bound decorative whitespace even for adversarial nesting.
            if output.count + depth * 2 <= Limits.dataResultBytes {
                output.append(contentsOf: repeatElement(32, count: depth * 2))
            }
        }
        let valid = BNRedisKey.validateJSON(bytes) { token, value in
            if token == .close { depth -= 1; newline() }
            output += value
            switch token {
            case .open: depth += 1; newline()
            case .comma: newline()
            case .colon: output.append(32)
            default: break
            }
        }
        guard valid else { return nil }
        return Self.escaped(String(decoding: output, as: UTF8.self), key: false)
    }
}
