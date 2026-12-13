import BastionKit
import Foundation

enum CodeImportLink {
    /// SyntaxRules has already identified this string, including the quotes.
    static func specifier(before prefix: String, literal: String) -> String? {
        guard let quote = literal.first, quote == "'" || quote == "\"", literal.count > 2, literal.last == quote else { return nil }
        let statement = prefix.trimmingCharacters(in: .whitespaces)
        if statement != "import" {
            let from = #"^(?:import|export)\b[ \t]*+[A-Za-z0-9_$*{},][A-Za-z0-9_$*{}, \t]*[ \t}]from$"#
            guard statement.range(of: from, options: .regularExpression) != nil else { return nil }
        }
        let value = String(literal.dropFirst().dropLast())
        guard !value.contains(quote), !value.contains("\\"), !value.contains(":") else { return nil }
        return value
    }

    static func target(_ specifier: String, from source: String, files: ChatFileListing) -> ChatFileReference? {
        guard source.hasSuffix(".ts") || source.hasSuffix(".tsx"), files.reference(source) != nil else { return nil }

        func resolve(_ path: String) -> ChatFileReference? {
            guard let candidate = ChatRows.relativeFile(path), candidate.line == nil,
                  candidate.path.utf8.elementsEqual(path.utf8), !EnvFile.isEnvFile(path) else { return nil }
            for value in [path, path + ".ts", path + ".tsx", path + "/index.ts"] where !value.utf8.elementsEqual(source.utf8) {
                if let file = files.reference(value + ":1") { return file }
            }
            return nil
        }

        if specifier.hasPrefix("@/") {
            let rest = String(specifier.dropFirst(2))
            let paths = ["web/", "src/"].compactMap { resolve($0 + rest) }
            return paths.count == 1 ? paths.first : nil
        }

        guard specifier.hasPrefix("./") || specifier.hasPrefix("../") else { return nil }
        var parent = source.components(separatedBy: "/")
        parent.removeLast()
        var name = specifier[...]
        while name.hasPrefix("../") || name.hasPrefix("./") {
            if name.hasPrefix("../") {
                guard !parent.isEmpty else { return nil }
                parent.removeLast()
                name = name.dropFirst(3)
            } else {
                name = name.dropFirst(2)
            }
        }
        return resolve((parent + [String(name)]).joined(separator: "/"))
    }
}
