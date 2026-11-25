import Darwin
import Foundation
import Testing

@testable import PitwallMacUI

// Card A7. The startup check of the Local engine puts the socket path in a
// `sockaddr_un`. It copies only the bytes of the path, and refuses a path
// that leaves no room for the terminator.

private struct SocketFailed: Error {
    var what: String
}

private let capacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

private func sunPath(_ address: sockaddr_un) -> [UInt8] {
    withUnsafeBytes(of: address.sun_path) { Array($0) }
}

/// A new empty folder in /tmp with a short name, removed by the caller.
private func shortFolder() throws -> String {
    let folder = "/tmp/pw-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    return folder
}

/// A path in `folder` whose UTF-8 is exactly `count` bytes.
private func path(ofBytes count: Int, in folder: String) -> String {
    let head = folder + "/"
    return head + String(repeating: "s", count: count - head.utf8.count)
}

/// A socket that listens at `path`. Its address is built here, not by the
/// code under test.
private func listening(at path: String) throws -> Int32 {
    let bytes = Array(path.utf8)
    guard bytes.count < capacity else { throw SocketFailed(what: "\(path) is too long") }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw SocketFailed(what: "socket: \(String(cString: strerror(errno)))") }
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard bound == 0, listen(fd, 1) == 0 else {
        let cause = String(cString: strerror(errno))
        close(fd)
        throw SocketFailed(what: "bind or listen at \(path): \(cause)")
    }
    return fd
}

/// A plain connect to `address`.
private func connects(to address: sockaddr_un) -> Bool {
    var address = address
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    return result == 0
}

@Test func a07_aShortMultibytePathIsCopiedAndTheRestStaysZero() throws {
    let path = "/tmp/pw-é漢🙂.sock"
    let address = try #require(LocalEngine.socketAddress(path))
    let bytes = Array(path.utf8)
    #expect(bytes.count > path.count)
    #expect(address.sun_family == sa_family_t(AF_UNIX))
    let copied = sunPath(address)
    #expect(Array(copied.prefix(bytes.count)) == bytes)
    #expect(copied.dropFirst(bytes.count).allSatisfy { $0 == 0 })
}

@Test func a07_aPathOfCapacityLessOneBytesFitsAndOneOfCapacityBytesDoesNot() throws {
    let longest = "/" + String(repeating: "a", count: capacity - 2)
    #expect(longest.utf8.count == capacity - 1)
    let address = try #require(LocalEngine.socketAddress(longest))
    let copied = sunPath(address)
    #expect(Array(copied.prefix(capacity - 1)) == Array(longest.utf8))
    #expect(copied[capacity - 1] == 0)

    #expect(LocalEngine.socketAddress(longest + "a") == nil)
    // A character of two bytes that crosses the end is refused as well.
    #expect(LocalEngine.socketAddress(String(longest.dropLast()) + "é") == nil)
}

@Test func a07_theAddressReachesAListeningSocketAtAMultibytePathAndAtTheBoundary() throws {
    let folder = try shortFolder()
    defer { try? FileManager.default.removeItem(atPath: folder) }
    for path in [folder + "/é漢.sock", path(ofBytes: capacity - 1, in: folder)] {
        let listener = try listening(at: path)
        defer { close(listener) }
        let address = try #require(LocalEngine.socketAddress(path))
        #expect(connects(to: address), "no connection at \(path)")
    }
    #expect(LocalEngine.socketAddress(path(ofBytes: capacity, in: folder)) == nil)
}
