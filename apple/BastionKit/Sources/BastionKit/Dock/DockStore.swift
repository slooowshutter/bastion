import Foundation
import os

// Card A903. The saved layout of the dock, one file for each workspace.

/// What a file of the dock holds: the layout and the version of its format.
public struct SavedDock: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var layout: DockLayout

    public init(version: Int = SavedDock.currentVersion, layout: DockLayout) {
        self.version = version
        self.layout = layout
    }
}

/// The layouts of the dock on disk: `<workspace>.dock.json` in one directory.
public struct DockStore: Sendable {
    private static let logger = Logger(subsystem: "bastion", category: "dock")

    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The file of `workspace`: its id with every character outside
    /// `A-Z a-z 0-9 - _` made `_`, then `.dock.json`.
    public func file(workspace: String) -> URL {
        let safe = String(String.UnicodeScalarView(workspace.unicodeScalars.map { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "_": scalar
            default: "_"
            }
        }))
        return directory.appending(path: (safe.isEmpty ? "_" : safe) + ".dock.json", directoryHint: .notDirectory)
    }

    /// The layout saved for this workspace, or nil: no file (nothing is logged),
    /// a file that does not decode, another version, or a layout that is not
    /// `isSound` (each logged with its cause, and the file is kept).
    public func load(workspace: String) -> DockLayout? {
        let url = file(workspace: workspace)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let name = url.lastPathComponent
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            Self.logger.error("\(name, privacy: .public) cannot be read: \(String(describing: error), privacy: .public)")
            return nil
        }
        struct Header: Decodable { var version: Int }
        do {
            let header = try JSONDecoder().decode(Header.self, from: data)
            guard header.version == SavedDock.currentVersion else {
                Self.logger.error("\(name, privacy: .public) has version \(header.version), this build reads \(SavedDock.currentVersion)")
                return nil
            }
            let saved = try JSONDecoder().decode(SavedDock.self, from: data)
            guard saved.layout.isSound else {
                Self.logger.error("\(name, privacy: .public) holds a layout that a dock cannot draw")
                return nil
            }
            return saved.layout
        } catch {
            Self.logger.error("\(name, privacy: .public) does not decode: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Writes atomically, creating the directory if needed.
    public func save(_ layout: DockLayout, workspace: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(SavedDock(layout: layout)).write(to: file(workspace: workspace), options: .atomic)
    }
}
