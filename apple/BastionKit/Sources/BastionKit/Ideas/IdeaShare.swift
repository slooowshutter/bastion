import Foundation

/// The plain-text parts of an idea that the owner chose to share.
public enum IdeaShare {
    public nonisolated static func text(title: String, body: String, summary: String, url: String) -> String {
        [title, body, summary, url]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}
