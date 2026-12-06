import BastionKit
import Foundation

// Card A1805 (CONTRACTS-18.md 11.5). The owner's two marks of a post on the
// iPhone, as values: the words, the name of a new category as the host takes
// it, the items of a Category menu, and the actions of a swipe on a row.

enum XMarkWords {
    static let markRead = "Mark as Read"
    static let markUnread = "Mark as Unread"
    static let category = "Category"
    static let none = "None"
    static let newCategory = "New category…"
    static let allCategories = "All categories"
    static let unread = "Unread"

    /// "Mark as Read" for a post not read, else "Mark as Unread".
    static func toggle(unread: Bool) -> String { unread ? markRead : markUnread }

    /// What shows under a post when its mark did not hold.
    static func failed(_ mark: XMark, reason: String) -> String {
        switch mark {
        case .read(true): "Not marked as read. \(reason)"
        case .read(false): "Not marked as unread. \(reason)"
        case .category: "The category did not change. \(reason)"
        }
    }

    /// A host of part 18 that knows no mark (`IdeasStore.isOlderHost`).
    static let olderHost = "Your Mac runs an older Bastion. Update it to mark posts."
}

/// The name of a category as the host keeps it (CONTRACTS-18.md 11.3), so
/// that the phone refuses at once, in the host's words, what it would refuse.
enum XCategoryName {
    static let notOneLine = "A category is one line of text."
    static let tooLong = "This category is too long."

    /// Without the spaces and line ends around it.
    static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why the host refuses `trimmed`, or nil: a control character, then
    /// more than `Limits.xCategoryMaxBytes` bytes.
    static func problem(_ trimmed: String) -> String? {
        // Control characters only (Cc): a joiner inside an emoji is a name.
        if trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return notOneLine }
        if trimmed.utf8.count > Limits.xCategoryMaxBytes { return tooLong }
        return nil
    }

    /// The same category, its case ignored, as the host matches them.
    static func same(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }
}

/// One item of a Category menu (CONTRACTS-18.md 11.4): None, each category,
/// then New category…
struct XCategoryItem: Identifiable, Equatable, Sendable {
    var title: String
    /// What it files the post in: empty for None; nil for New category…,
    /// which asks for a name first.
    var category: String?
    /// The post is in it now.
    var checked: Bool

    var id: String { category.map { "category." + $0 } ?? "new" }

    /// The items for a post in `current`. A category the host has not
    /// listed yet (the answer of a new one is on its way) is still offered.
    static func items(current: String, categories: [PhoneXCategory]) -> [XCategoryItem] {
        var names = categories.map(\.name)
        if !current.isEmpty, !names.contains(where: { XCategoryName.same($0, current) }) { names.append(current) }
        return [XCategoryItem(title: XMarkWords.none, category: "", checked: current.isEmpty)]
            + names.map { XCategoryItem(title: $0, category: $0, checked: XCategoryName.same($0, current)) }
            + [XCategoryItem(title: XMarkWords.newCategory, category: nil, checked: false)]
    }
}

/// What a swipe on a post's row shows at one edge (CONTRACTS-18.md 11.5).
struct XSwipeAction: Equatable, Sendable {
    var title: String
    var symbol: String
    /// What a tap, or a full swipe, does; nil: the Category menu.
    var mark: XMark?

    /// From the leading edge: Read, or Unread for a post read already. A
    /// full swipe does it, as in Mail.
    static func leading(_ row: XPostRow) -> XSwipeAction {
        row.unread
            ? XSwipeAction(title: "Read", symbol: "envelope.open.fill", mark: .read(true))
            : XSwipeAction(title: "Unread", symbol: "envelope.badge.fill", mark: .read(false))
    }

    /// From the trailing edge: the Category menu.
    static let trailing = XSwipeAction(title: XMarkWords.category, symbol: "tag.fill", mark: nil)
}
