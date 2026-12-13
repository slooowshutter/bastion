import BastionKit
import Foundation

/// A workspace text match is only a candidate. The editor follows a unique
/// top-level declaration, never an arbitrary occurrence of the name.
enum CodeWorkspaceDefinition: Equatable, Sendable {
    case found(path: String, line: Int, declaration: String)
    case unavailable, incomplete, ambiguous, missing
    case failed(BNErrorCode)

    var explanation: String? {
        switch self {
        case .found: nil
        case .failed(let reason): "Workspace search failed (\(reason))."
        case .unavailable: "Workspace definitions are unavailable. Check Files and the host connection."
        case .incomplete: "Too many matches to verify the definition. Use Find in files."
        case .ambiguous: "More than one definition matched. Use Find in files."
        case .missing: "No matching TypeScript declaration found."
        }
    }

    static func match(_ results: BNSearchResults, name: String, source: String) -> Self {
        guard name.utf8.count >= Limits.searchQueryMinChars, results.complete, results.files.count == results.fileCount,
              results.files.reduce(0, { $0 + $1.lines.count }) == results.lineCount else { return .incomplete }
        var found: Self?
        for file in results.files where file.path.hasSuffix(".ts") || file.path.hasSuffix(".tsx") {
            guard !file.path.utf8.elementsEqual(source.utf8) else { continue }
            for line in file.lines {
                guard !line.cut, line.line > 0 else { return .incomplete }
                guard let first = line.text.first, first.isLetter,
                      line.text.utf16.count <= CodeLook.declarationLineMax, !line.text.contains(where: \.isNewline),
                      line.text.range(of: #"^(?:export[ \t]+)?(?:async[ \t]+)?(?:function|type|const|class|let|interface)[ \t]+"#, options: .regularExpression) != nil,
                      CodeDeclarations.definitions(in: line.text)[name] == 1 else { continue }
                guard found == nil else { return .ambiguous }
                found = .found(path: file.path, line: Int(line.line), declaration: line.text)
            }
        }
        return found ?? .missing
    }
}
