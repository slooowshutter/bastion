import Foundation
import DockModel

/// The layout, saved as JSON in one file.
public struct LayoutStore: Sendable {
    /// A file that decodes to a layout no dock can draw.
    public struct Unsound: Error, CustomStringConvertible {
        public let url: URL
        public var description: String { "\(url.path) holds a layout that a dock cannot draw" }
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The spike's own file, in Application Support.
    public static var standard: LayoutStore {
        LayoutStore(url: URL.applicationSupportDirectory.appending(path: "PitwallDockSpike/layout.json"))
    }

    /// The saved layout, or nil when none was saved. Throws when the file
    /// cannot be read, is not a layout, or holds one that is not sound.
    public func load() throws -> Layout? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url))
        guard layout.isSound else { throw Unsound(url: url) }
        return layout
    }

    /// Writes `layout`, replacing the file in one step.
    public func save(_ layout: Layout) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(layout).write(to: url, options: .atomic)
    }
}
