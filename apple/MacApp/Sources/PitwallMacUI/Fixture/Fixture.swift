import Foundation

/// The sample data of the fixture mode: the app with no engine, for
/// screenshots and for a look by a person (ARCHITECTURE.md section 10,
/// "Agents verify their own UI work").
public enum Fixture {
    /// The model of `Resources/Fixtures/fixture.json`.
    public static func shellModel() throws -> ShellModel {
        let url = try resource("fixture", "json")
        return try JSONDecoder().decode(ShellModel.self, from: Data(contentsOf: url))
    }

    /// The bytes of a terminal recording and its size in cells.
    public static func recording(_ name: String) throws -> (bytes: Data, cols: Int, rows: Int) {
        struct Meta: Decodable {
            var cols: Int
            var rows: Int
        }
        let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: resource(name, "json")))
        return (try Data(contentsOf: resource(name, "bin")), meta.cols, meta.rows)
    }

    public struct Missing: Error, CustomStringConvertible {
        public var name: String
        public var description: String { "no fixture file \(name)" }
    }

    static func resource(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            throw Missing(name: "\(name).\(ext)")
        }
        return url
    }
}
