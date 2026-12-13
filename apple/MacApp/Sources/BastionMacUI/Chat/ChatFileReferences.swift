import AppKit
import BastionKit

/// An internal NSTextView link. Neither a URL nor a string that AppKit could open.
final class ChatFileReference: NSObject {
    let workspace: ReviewController.Key
    let path: String
    let line: Int?

    fileprivate init(_ workspace: ReviewController.Key, path: String, line: Int?) {
        self.workspace = workspace
        self.path = path
        self.line = line
    }
}

/// Index the Files drawer's existing snapshot once, in the host's UTF-8 bytes.
final class ChatFileListing {
    let workspace: ReviewController.Key
    private let entries: [Data: Bool]

    init(_ workspace: ReviewController.Key, listing: FileListing) {
        self.workspace = workspace
        entries = Dictionary(listing.items.lazy.map { (Data($0.path.utf8), $0.kind == .file && $0.state != .deleted) },
                             uniquingKeysWith: { _, _ in false })
    }

    func reference(_ text: String) -> ChatFileReference? {
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = parts.first, !path.isEmpty, entries[Data(path.utf8)] == true else { return nil }
        var line: Int?
        if parts.count == 2 {
            let digits = parts[1]
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits), number > 0 else { return nil }
            line = number
        }
        let name = String(path)
        guard !name.hasPrefix("~"), !name.contains(where: { "\\%?#".contains($0) }),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var prefix = ""
        for part in name.components(separatedBy: "/") {
            guard !part.isEmpty, part != ".", part != "..", part.lowercased() != ".git" else { return nil }
            if !prefix.isEmpty {
                // A listed link or submodule cannot also be a directory leading into this file.
                guard entries[Data(prefix.utf8)] == nil else { return nil }
                prefix += "/"
            }
            prefix += part
        }
        return ChatFileReference(workspace, path: name, line: line)
    }
}

extension NSAttributedString.Key {
    /// Retained even while Files has no matching entry, so a refresh needs no new Markdown parse.
    static let chatFileSource = NSAttributedString.Key("BastionChatFileSource")
}

extension ChatTextView {
    /// Repaint links without replacing the view, disturbing selections or invalidating row heights.
    func updateFileLinks(_ files: ChatFileListing?) -> Bool {
        guard let storage = textStorage else { return false }
        var hasSources = false
        storage.enumerateAttribute(.chatFileSource, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let source = value as? String else { return }
            hasSources = true
            if let file = files?.reference(source) {
                storage.addAttributes([.link: file, .toolTip: source, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .underlineColor: Theme.Chat.linkUnderline], range: range)
            } else if storage.attribute(.link, at: range.location, effectiveRange: nil) is ChatFileReference {
                for key in [NSAttributedString.Key.link, .toolTip, .underlineStyle, .underlineColor] {
                    storage.removeAttribute(key, range: range)
                }
            }
        }
        return hasSources
    }
}
