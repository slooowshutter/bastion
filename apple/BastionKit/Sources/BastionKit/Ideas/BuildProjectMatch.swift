import Foundation

/// A project explicitly named by the source of a new Build it.
public enum BuildProjectMatch {
    public static func named(in segments: [XPostContent.Segment], projects: [BNProject]) -> BNProject? {
        // A displayed link can read exactly like a project name. Keep a
        // boundary there so words on either side cannot make a name either.
        let text = segments.map { segment in
            if case .text(let words) = segment { return words }
            return "@"
        }.joined()
        guard let line = text.split(whereSeparator: \.isNewline).first else { return nil }
        return named(in: String(line), projects: projects)
    }

    public static func named(in title: String, projects: [BNProject]) -> BNProject? {
        let punctuation = CharacterSet(charactersIn: ".,:;!?“”‘’\"'()\u{60}")
        let plain = title.replacing(/\[[^\]]*\]\([^)]*\)/, with: "@")
        let words = plain.split(whereSeparator: \.isWhitespace).map { token -> String in
            let word = token.trimmingCharacters(in: punctuation)
            return word.contains(where: { "@#/:.\\=".contains($0) }) ? "@" : word.lowercased()
        }
        let text = " " + words.joined(separator: " ") + " "
        var found: BNProject?
        for project in projects where project.kind == .git && !project.chief {
            guard let name = OrganizationAccounts.display(project.name),
                  name == project.name, name.contains(where: { $0.isLetter || $0.isNumber }),
                  text.contains(" " + name.lowercased() + " ") else { continue }
            guard found == nil, !project.projectID.isEmpty,
                  projects.count(where: { $0.projectID == project.projectID }) == 1 else { return nil }
            found = project
        }
        return found
    }
}
