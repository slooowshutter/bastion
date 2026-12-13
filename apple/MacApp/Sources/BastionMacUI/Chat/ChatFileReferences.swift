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
        guard let (name, line) = ChatRows.relativeFile(text), entries[Data(name.utf8)] == true else { return nil }
        var prefix = ""
        for part in name.components(separatedBy: "/") {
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
    static let chatFileGlyph = NSAttributedString.Key("BastionChatFileGlyph")
}

extension InlineRun {
    var chatFileSource: String? { link == nil ? fileReference ?? (style.contains(.code) ? text : nil) : nil }
}

extension ChatRow {
    /// Only changes in link availability affect Notion's line breaks. A new
    /// snapshot with the same files can still use the measured rows.
    func fileGlyphsChanged(from old: ChatFileListing?, to new: ChatFileListing?) -> Bool {
        func changed(_ source: String?) -> Bool {
            guard let source else { return false }
            return (old?.reference(source) == nil) != (new?.reference(source) == nil)
        }
        func blockChanged(_ block: ChatTextBlock) -> Bool {
            switch block {
            case .paragraph(let runs), .quote(let runs), .heading(_, let runs), .listItem(_, _, let runs):
                runs.contains { changed($0.chatFileSource) }
            default: false
            }
        }
        switch self {
        case .text(let text): return blockChanged(text.block)
        case .user(let user):
            return user.blocks.contains(where: blockChanged) || user.events.contains { $0.contains(where: blockChanged) }
        case .tools(let tools): return tools.lines.contains { changed($0.fileReference) }
        default: return false
        }
    }
}

extension NSMutableAttributedString {
    /// Put the mark in the advance of the final character, so it travels
    /// with the link as it wraps and contributes no characters to a copy.
    @MainActor func reserveFileGlyphs(_ files: ChatFileListing) {
        let text = string as NSString
        enumerateAttribute(.chatFileSource, in: NSRange(location: 0, length: length)) { value, range, _ in
            guard let source = value as? String, files.reference(source) != nil else { return }
            let last = text.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1)
            guard NSMaxRange(last) == NSMaxRange(range), last.location >= range.location,
                  let font = attribute(.font, at: last.location, effectiveRange: nil) as? NSFont else { return }
            let side = min(Theme.Bar.fileGlyph, font.ascender - font.descender)
            addAttribute(.foregroundColor, value: Theme.Color.text, range: range)
            addAttributes([.chatFileGlyph: side, .kern: side + 2 * Theme.Chat.codeSideSpace], range: last)
        }
    }
}

extension ChatTextView {
    /// Only an installed internal link may paint an icon. Its geometry is
    /// taken from the same layout manager as selection and hit testing.
    func fileGlyphs() -> [(rect: CGRect, file: ChatFileReference, index: Int)] {
        guard drawsFileGlyphs, let layout = layoutManager, let container = textContainer, let storage = textStorage else { return [] }
        var result: [(CGRect, ChatFileReference, Int)] = []
        storage.enumerateAttribute(.chatFileGlyph, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let side = value as? CGFloat, let file = storage.attribute(.link, at: range.location, effectiveRange: nil) as? ChatFileReference else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            let span = layout.boundingRect(forGlyphRange: glyphs, in: container)
            let x = isStepName ? 0 : span.maxX - Theme.Chat.codeSideSpace - side
            let line = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let baseline = line.minY + layout.location(forGlyphAt: glyphs.location).y
            let middle = isStepName ? bounds.midY : baseline - (font.ascender + font.descender) / 2
            // A compact bubble can round its top or bottom inside the font's
            // ascender or descender. Keep the mark on its visible line.
            let visible = line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y).intersection(bounds)
            guard visible.height >= side else { return }
            let y = max(visible.minY, min(visible.maxY - side, (middle + textContainerOrigin.y - side / 2).rounded()))
            let rect = CGRect(x: x + textContainerOrigin.x, y: y, width: side, height: side)
            if bounds.contains(rect) { result.append((rect, file, range.location)) }
        }
        return result
    }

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
