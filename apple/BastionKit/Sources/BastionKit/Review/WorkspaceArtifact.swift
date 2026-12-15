import Foundation

/// A verified read of an untrusted page. Even a verified page needs the viewer's sandbox.
public struct WorkspaceArtifact: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let path: String
    public let revision: String
    public let html: String

    // A saved copy and an archive can have the same path and digest as a live file.
    enum Origin: Equatable, Sendable {
        case workspace, saved, archived(UUID)
    }
    let origin: Origin

    public var description: String { "WorkspaceArtifact(<hidden>)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["content": "<hidden>"], displayStyle: .struct) }

    static let directory = ".context/artifacts/"

    public static func accepts(path: String) -> Bool {
        // Match the host's raw separators even beside a combining mark.
        let prefix = directory.utf8
        let suffix = ".html".utf8
        let name = path.utf8.dropFirst(prefix.count)
        return path.utf8.starts(with: prefix) && name.count > suffix.count
            && name.suffix(suffix.count).elementsEqual(suffix)
            && !name.contains(UInt8(ascii: "/")) && !name.contains(UInt8(ascii: "\\"))
            && BNWorkspaceDiff.validStepPath(path)
            && !path.unicodeScalars.contains { $0 == "\u{2028}" || $0 == "\u{2029}" }
    }

    init(_ file: BNFileContent, expectedPath: String, origin: Origin = .workspace) throws {
        guard Self.accepts(path: expectedPath), file.path.utf8.elementsEqual(expectedPath.utf8),
              file.text, !file.binary, !file.written, file.mode == 0, file.offset == 0,
              !file.data.isEmpty, file.data.count <= Limits.fileReadMaxBytes,
              file.bytes == UInt64(file.data.count), !file.data.contains(0),
              file.revision.utf8.elementsEqual(KeyProofs.fingerprint(file.data).utf8),
              let page = String(data: file.data, encoding: .utf8), page.utf8.elementsEqual(file.data) else {
            throw CommandError(code: .failedPrecondition, message: "This page could not be verified.")
        }
        path = expectedPath
        revision = file.revision
        html = page
        self.origin = origin
    }
}
