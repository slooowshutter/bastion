import SwiftUI

// Share an idea out of Bastion (owner, 24 Nov 2026): the share sheet of iOS
// with the idea as plain text, from Share on the screen of the idea and from
// a long press on its row. Sharing into Ideas is the share extension
// (`Share/`, card A1502).

enum IdeaShare {
    /// The title, the body, the summary and the link, apart by an empty
    /// line; an empty part is left out.
    nonisolated static func text(title: String, body: String, summary: String, url: String) -> String {
        [title, body, summary, url]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}

extension IdeaValues {
    /// What Share sends for this idea.
    var share: String { IdeaShare.text(title: title, body: body, summary: summary, url: link?.url ?? "") }
}

extension View {
    /// A long press on the row of an idea offers Share.
    @ViewBuilder func ideaShareMenu(_ text: String) -> some View {
        if text.isEmpty {
            self
        } else {
            contextMenu {
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }
}
