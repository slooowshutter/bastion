import SwiftUI

// Card A1805 (CONTRACTS-18.md 11.5). The owner's marks of a post as the
// iPhone draws them: the unread dot of Mail, the category as a small label,
// the line of a mark that did not hold, the Category menu, and the alert of
// "New category…".

private typealias C = PhoneTheme.Color
private typealias X = PhoneTheme.X

/// The dot of a post not read, in the accent color, as Mail draws it.
struct XUnreadDot: View {
    var body: some View {
        Circle()
            .fill(C.accent)
            .frame(width: X.unreadDot, height: X.unreadDot)
            .accessibilityHidden(true)
    }
}

/// A post's category, as a small label beside its folders.
struct XCategoryLabel: View {
    var name: String

    var body: some View {
        HStack(spacing: X.labelGap) {
            Image(systemName: "tag.fill")
                .phoneFont(X.labelIcon)
                .foregroundStyle(C.mute)
            Text(verbatim: name)
                .phoneFont(X.labelSize, .medium)
                .foregroundStyle(C.body)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, X.labelSide)
        .phoneMinHeight(X.labelHeight, text: X.labelSize)
        .background {
            Capsule().fill(C.raised)
            Capsule().strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline)
        }
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Category: \(name)")
    }
}

/// Why a mark did not hold, under the post; the mark went back.
struct XMarkFailureLine: View {
    var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill")
                .phoneFont(X.footSize - 0.5)
            Text(verbatim: text)
                .phoneFont(X.footSize)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(C.del)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("xMark.failure")
    }
}

/// The items of a Category menu: None, each category, then New category…,
/// the post's own checked.
struct XCategoryItems: View {
    var current: String
    var categories: [PhoneXCategory]
    var choose: @MainActor (String) -> Void
    var new: @MainActor () -> Void

    var body: some View {
        let items = XCategoryItem.items(current: current, categories: categories)
        ForEach(items) { item in
            if item.category == nil { Divider() }
            Button {
                if let category = item.category { choose(category) } else { new() }
            } label: {
                if item.category == nil {
                    Label(item.title, systemImage: "plus")
                } else if item.checked {
                    Label(item.title, systemImage: "checkmark")
                } else {
                    Text(verbatim: item.title)
                }
            }
        }
    }
}

/// Category, as a menu in a menu: the long press of a post's row.
struct XCategoryMenu: View {
    var current: String
    var categories: [PhoneXCategory]
    var choose: @MainActor (String) -> Void
    var new: @MainActor () -> Void

    var body: some View {
        Menu {
            XCategoryItems(current: current, categories: categories, choose: choose, new: new)
        } label: {
            Label(XMarkWords.category, systemImage: "tag")
        }
    }
}

extension View {
    /// "New category…": a name for the post `postID`, in an alert with a
    /// field. `save` gets the name as typed; the store trims it, takes the
    /// spelling of a category in use, and refuses what the host refuses, in
    /// its words.
    func xNewCategoryAlert(postID: Binding<String?>, save: @escaping @MainActor (_ postID: String, _ name: String) -> Void) -> some View {
        modifier(XNewCategoryAlert(postID: postID, save: save))
    }
}

private struct XNewCategoryAlert: ViewModifier {
    @Binding var postID: String?
    var save: @MainActor (_ postID: String, _ name: String) -> Void

    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(
            "New category", isPresented: Binding(get: { postID != nil }, set: { if !$0 { postID = nil } }), presenting: postID
        ) { id in
            TextField("Name", text: $name)
                .accessibilityIdentifier("xCategory.name")
            Button("Cancel", role: .cancel) { name = "" }
            Button("Add") {
                // An empty name would take the post out of its category: Add does nothing then.
                if !XCategoryName.trimmed(name).isEmpty { save(id, name) }
                name = ""
            }
            .disabled(XCategoryName.trimmed(name).isEmpty)
            .accessibilityIdentifier("xCategory.add")
        } message: { _ in
            Text("A category of your own, to find this post again.")
        }
    }
}
