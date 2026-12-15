import AppKit
import BastionKit

/// The entry gives the change of name. Only a complete git answer can
/// confirm that the contents stayed the same.
enum WorkspaceDiffNote: Equatable {
    case moved(String, unchanged: Bool)
    case deleted
    case added

    init?(_ file: ChangedFile, completeText: String?) {
        switch file.status {
        case .added: self = .added
        case .deleted: self = .deleted
        case .renamed where !file.oldPath.isEmpty:
            var unchanged = false
            if !file.binary, file.added == 0, file.removed == 0, let text = completeText {
                let headers = text.split(separator: "\n")
                unchanged = headers.contains("similarity index 100%")
                    && headers.contains { $0.hasPrefix("rename from ") }
                    && headers.contains { $0.hasPrefix("rename to ") }
            }
            self = .moved(file.oldPath, unchanged: unchanged)
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .added: "New"
        case .deleted: "Deleted"
        case .moved: "Moved"
        }
    }

    var detail: String {
        switch self {
        case .added, .deleted: "on this branch"
        case .moved(let old, let unchanged):
            unchanged ? "from \(old), with nothing changed inside." : "from \(old)"
        }
    }

    static func binary(_ file: ChangedFile, listing: FileListing?) -> String {
        let plain = binary(bytes: nil)
        guard file.status != .deleted, let listing, !listing.cut, listing.skippedNames == 0 else { return plain }
        let matches = listing.items.filter { $0.path.utf8.elementsEqual(file.path.utf8) }
        guard matches.count == 1, let item = matches.first, item.kind == .file, item.state != .deleted else { return plain }
        return binary(bytes: item.bytes)
    }

    static func binary(bytes: UInt64?, notion: Bool = false) -> String {
        var title = "A binary file"
        if let bytes, bytes > 0, Int64(exactly: bytes) != nil { title += ", \(ArchivePlan.bytesText(bytes))" }
        return title + (notion ? ".\n" : ". ") + "There are no lines to show."
    }
}

/// A heading separate from the virtualized diff rows so their numbers,
/// line actions and scroll positions stay the same.
@MainActor
final class WorkspaceDiffHeading: FlippedView {
    /// Only the declaration at the start of Git's context names a place.
    /// A mention in a comment, import or expression stays the original line.
    static func location(_ context: String, compact: Bool) -> NSAttributedString? {
        let modifiers = #/
            (?:(?:export|default|declare|public|private|internal|open|fileprivate|protected|pub|final|abstract|
                  static|async|override|mutating|nonisolated|indirect|class(?=[\x20\t]+(?:func|var)\b))[\x20\t]+)*
            /#
        let declaration = #/
            (function|class|interface|type|enum|struct|trait|impl|fn|def|func|mod|extension|protocol|actor|message|service|const|let|var)
            [\x20\t]+([A-Za-z_$][\w$]*)(?=[\x20\t{(<=:;]|$)
            /#
        guard let prefix = context.prefixMatch(of: modifiers),
              let match = context[prefix.range.upperBound...].prefixMatch(of: declaration) else { return nil }
        let size = Theme.Review.codeSize
        if !compact {
            let label = NSMutableAttributedString(string: context, attributes: [
                .font: Theme.Font.mono(size), .foregroundColor: Theme.Review.faint,
            ])
            let name = match.2
            label.addAttribute(.foregroundColor, value: Theme.Color.soft, range: NSRange(name.startIndex..<name.endIndex, in: context))
            return label
        }
        let label = NSMutableAttributedString(string: String(match.1) + " ", attributes: [
            .font: Theme.Font.ui(size), .foregroundColor: Theme.Review.faint,
        ])
        label.append(NSAttributedString(string: String(match.2), attributes: [
            .font: Theme.Font.ui(size, .medium), .foregroundColor: Theme.Color.soft,
        ]))
        return label
    }

    private let tagLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.chipSize, .medium), color: Theme.Color.soft)
    private let detail = NSTextField(wrappingLabelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        tagLabel.alignment = .center
        tagLabel.wantsLayer = true
        tagLabel.layer?.cornerRadius = Theme.Review.chipRadius
        tagLabel.setAccessibilityElement(false)
        detail.font = Theme.Font.ui(Theme.Review.noteSize)
        detail.maximumNumberOfLines = 0
        addSubview(tagLabel)
        addSubview(detail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ note: WorkspaceDiffNote?) {
        let notion = AppearanceSettings.current.layout == .notion
        isHidden = note == nil || (!notion && note == .added)
        guard let note, !isHidden else {
            detail.stringValue = ""
            tagLabel.stringValue = ""
            return
        }
        let full = note.title + " " + note.detail
        tagLabel.isHidden = !notion
        tagLabel.stringValue = note.title
        switch note {
        case .added:
            tagLabel.textColor = Theme.Color.add
            tagLabel.layer?.backgroundColor = Theme.Review.addWash.cgColor
        case .deleted:
            tagLabel.textColor = Theme.Color.del
            tagLabel.layer?.backgroundColor = Theme.Review.delWash.cgColor
        case .moved:
            tagLabel.textColor = Theme.Color.soft
            tagLabel.layer?.backgroundColor = Theme.Color.raised.cgColor
        }
        detail.textColor = Theme.Review.mute
        detail.stringValue = notion ? note.detail : full
        detail.setAccessibilityLabel(full)
        detail.toolTip = full
    }

    func place(top: CGFloat, width: CGFloat, available: CGFloat) -> CGFloat {
        guard !isHidden else { return 0 }
        let look = Theme.Review.self
        let room = max(0, width - 2 * look.placeLeft)
        let size = fittedSize(tagLabel)
        let tagWidth = tagLabel.isHidden ? 0 : min(room, size.width + 2 * look.chipPaddingX)
        let start = tagLabel.isHidden ? 0 : tagWidth + look.chipGap
        let textWidth = max(0, room - start)
        let box = NSRect(x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)
        let textHeight = ceil(detail.cell?.cellSize(forBounds: box).height ?? look.lineHeight)
        let height = min(max(0, available - look.noteTop - look.placeBelow), max(look.chipHeight, textHeight))
        frame = NSRect(x: look.placeLeft, y: top + look.noteTop, width: room, height: height)
        tagLabel.frame = NSRect(x: 0, y: 0, width: tagWidth, height: min(height, size.height))
        detail.frame = NSRect(x: start, y: 0, width: textWidth, height: height)
        return look.noteTop + height + look.placeBelow
    }
}
