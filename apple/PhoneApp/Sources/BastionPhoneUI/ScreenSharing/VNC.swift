import BastionKit
import CommonCrypto
import Foundation

/// RFB messages use network byte order, independently of the negotiated pixel format.
enum VNC {
    enum Failure: LocalizedError, Equatable {
        case invalidMessage, unsupportedVersion, passwordRequired, rejected, encryption(Int32), closed, tooLarge
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .invalidMessage: "The Mac sent an unsupported screen update. Disconnect and try again."
            case .unsupportedVersion: "This server doesn’t support the VNC version Bastion uses."
            case .passwordRequired: "Allow VNC viewers with a password in Screen Sharing settings on your Mac."
            case .refused(let reason): reason.isEmpty ? "The Mac refused the connection." : "The Mac refused the connection. \(reason)"
            case .rejected: "The Mac refused the connection. Check your VNC password and try again."
            case .encryption(let status): "Couldn’t prepare VNC authentication (\(status))."
            case .closed: "The Mac closed the screen connection."
            case .tooLarge: "The desktop is too large. Try a lower display resolution on the Mac."
            }
        }
    }

    static func address(_ endpoint: HostRecord.Endpoint) -> String? {
        guard let host = ScreenSharing.url(for: endpoint)?.host,
              let ip = TailnetCheck.address(host), TailnetCheck.isTailnet(ip) else { return nil }
        return TailnetCheck.canonical(ip)
    }

    // Classic VNC authentication uses one DES key. Never silently truncate a longer password.
    static func accepts(_ password: String) -> Bool {
        !password.isEmpty && password.utf8.count <= kCCKeySizeDES && !password.utf8.contains(0)
    }

    static func response(to challenge: Data, password: String) throws -> Data {
        guard accepts(password), challenge.count == 2 * kCCBlockSizeDES else { throw Failure.invalidMessage }
        var key = [UInt8](repeating: 0, count: kCCKeySizeDES)
        // VNC numbers bits within each key byte in reverse order.
        for (index, byte) in password.utf8.enumerated() {
            for bit in 0..<UInt8.bitWidth {
                key[index] = (key[index] << 1) | ((byte >> bit) & 1)
            }
        }
        var result = [UInt8](repeating: 0, count: challenge.count)
        var written = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                             key, key.count, nil, Array(challenge), challenge.count, &result, challenge.count, &written)
        guard status == kCCSuccess, written == challenge.count else { throw Failure.encryption(status) }
        return Data(result)
    }

    static func word(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    static func long(_ value: UInt32) -> [UInt8] {
        word(Int(value >> 16)) + word(Int(value))
    }

    enum Encoding: UInt32, CaseIterable {
        case copyRect = 1
        case zlib = 6
        case raw = 0
        case desktopSize = 0xffff_ff21
        case richCursor = 0xffff_ff11
    }

    static let encodings = Data([2, 0] + word(Encoding.allCases.count) + Encoding.allCases.flatMap { long($0.rawValue) })

    static func request(width: Int, height: Int, incremental: Bool) -> Data {
        Data([3, incremental ? 1 : 0, 0, 0, 0, 0] + word(width) + word(height))
    }

    static func pointer(at point: CGPoint, buttons: UInt8 = 0) -> Data {
        Data([5, buttons] + word(Int(point.x)) + word(Int(point.y)))
    }

    static func click(at point: CGPoint, buttons: UInt8) -> Data {
        pointer(at: point, buttons: buttons) + pointer(at: point)
    }

    // X11 keysyms. Each chord is a single write, including its modifier release.
    static func key(_ symbol: UInt32, command: Bool = false) -> Data {
        func event(_ value: UInt32, down: Bool) -> Data {
            Data([4, down ? 1 : 0, 0, 0] + long(value))
        }
        let pair = event(symbol, down: true) + event(symbol, down: false)
        guard command else { return pair }
        return event(0xffe7, down: true) + pair + event(0xffe7, down: false)
    }

    static func text(_ text: String, command: Bool) -> Data {
        var result = Data()
        for scalar in text.unicodeScalars {
            let symbol: UInt32 = switch scalar.value {
            case 8, 127: 0xff08
            case 9: 0xff09
            case 10, 13: 0xff0d
            case 27: 0xff1b
            case 0x20...0x7e, 0xa0...0xff: scalar.value
            default: 0x01000000 | scalar.value
            }
            result += key(symbol, command: command && result.isEmpty)
        }
        return result
    }
}
