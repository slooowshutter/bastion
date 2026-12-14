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

    /// Keep a full reply out of a single Text layout. A section boundary
    /// inside a multibyte scalar belongs to the following section.
    static func section(_ value: String, at index: Int) -> String {
        let bytes = value.utf8
        func boundary(_ position: Int) -> String.Index {
            let offset = position * Limits.dataCellMaxBytes
            var end = bytes.index(bytes.startIndex, offsetBy: offset, limitedBy: bytes.endIndex) ?? bytes.endIndex
            while end < bytes.endIndex && bytes[end] & 0xC0 == 0x80 {
                bytes.formIndex(before: &end)
            }
            return end
        }
        guard index >= 0, index <= bytes.count / Limits.dataCellMaxBytes else { return "" }
        return String(decoding: bytes[boundary(index)..<boundary(index + 1)], as: UTF8.self)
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
        guard !cut, let text else { return nil }
        enum Need { case value, key, colon, separator }
        var need = Need.value
        var stack = [UInt8]()
        let inputBacking = Array(text.utf8)
        var input = inputBacking[...]
        var output = [UInt8]()
        func space(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }
        func newline() {
            output.append(10)
            // Bound decorative whitespace even for adversarial nesting.
            if output.count + stack.count * 2 <= Limits.dataResultBytes {
                output.append(contentsOf: repeatElement(32, count: stack.count * 2))
            }
        }
        func codeUnit() -> UInt16? {
            guard input.count >= 4, input.prefix(4).allSatisfy({ UnicodeScalar($0).properties.isASCIIHexDigit }),
                  let unit = UInt16(String(decoding: input.prefix(4), as: UTF8.self), radix: 16) else { return nil }
            input.removeFirst(4)
            return unit
        }
        func string() -> Bool {
            let start = input.startIndex
            input.removeFirst()
            while let byte = input.popFirst() {
                guard byte >= 32 else { return false }
                if byte == UInt8(ascii: "\"") {
                    output += inputBacking[start..<input.startIndex]
                    return true
                }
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
        while true {
            while let byte = input.first, space(byte) { input.removeFirst() }
            guard let byte = input.first else { break }
            switch need {
            case .value:
                if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                    output.append(input.removeFirst())
                    let end = byte == UInt8(ascii: "{") ? UInt8(ascii: "}") : UInt8(ascii: "]")
                    while let next = input.first, space(next) { input.removeFirst() }
                    if input.first == end {
                        output.append(input.removeFirst())
                    } else {
                        stack.append(end)
                        need = byte == UInt8(ascii: "{") ? .key : .value
                        newline()
                        continue
                    }
                } else if byte == UInt8(ascii: "\"") {
                    guard string() else { return nil }
                } else {
                    let token = input.prefix { !space($0) && $0 != UInt8(ascii: ",") && $0 != UInt8(ascii: "]") && $0 != UInt8(ascii: "}") }
                    let word = String(decoding: token, as: UTF8.self)
                    guard ["true", "false", "null"].contains(word) || Self.numeric(word) else { return nil }
                    output += token
                    input.removeFirst(token.count)
                }
                need = .separator
            case .key:
                guard byte == UInt8(ascii: "\""), string() else { return nil }
                need = .colon
            case .colon:
                guard byte == UInt8(ascii: ":") else { return nil }
                output.append(input.removeFirst())
                output.append(32)
                need = .value
            case .separator:
                guard let end = stack.last else { return nil }
                if byte == end {
                    stack.removeLast()
                    newline()
                    output.append(input.removeFirst())
                } else {
                    guard byte == UInt8(ascii: ",") else { return nil }
                    output.append(input.removeFirst())
                    newline()
                    need = end == UInt8(ascii: "}") ? .key : .value
                }
            }
        }
        guard stack.isEmpty, need == .separator else { return nil }
        return Self.escaped(String(decoding: output, as: UTF8.self), key: false)
    }
}
