import BastionKit
import SwiftUI

// Card A1804 (CONTRACTS-18.md 11.4). The owner's marks on a post from X,
// as the Ideas page draws them: the dot of a post not read, as Mail's, in
// the leading gutter of its row; its category as a small label; the
// Category menu (None, each category of its host, New category…) of the
// post in front and of a row's right click; the field of a new category,
// which Return keeps and Escape closes; a mark that failed; and the two
// filters of the bar, Unread and Category, drawn as the folder menu is.
// Flat, as the rest of the page: colors, washes and hairlines only.

/// The lengths of a row of the list that make room for the dot.
enum DashboardXRowMetrics {
    /// The row's leading inset, ideas' too, so their badges line up: the dot's gutter is in it.
    static let lead: CGFloat = 20
    static let dot: CGFloat = 7
    /// The dot from the row's leading edge, and from its top: on the middle of the first line, as Mail sets it.
    static let dotLead: CGFloat = 7
    static let dotTop: CGFloat = 14
}

/// The dot of a post not read, in the accent color.
struct DashboardXUnreadDot: View {
    let look: DashboardLook

    var body: some View {
        Circle().fill(look.accent)
            .frame(width: DashboardXRowMetrics.dot, height: DashboardXRowMetrics.dot)
            .padding(.leading, DashboardXRowMetrics.dotLead)
            .padding(.top, DashboardXRowMetrics.dotTop)
            .accessibilityLabel(DashboardXWords.unread)
            .accessibilityIdentifier(DashboardXID.unreadDot)
    }
}

/// A post's category in its row: a small label beside its folders.
struct DashboardXCategoryLabel: View {
    let name: String
    let look: DashboardLook

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        HStack(spacing: 3) {
            Image(systemName: "tag").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(look.muted)
            Text(name).font(look.ui(11, .medium)).foregroundStyle(look.body).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 5)
        .frame(height: 17)
        .frame(maxWidth: 180, alignment: .leading)
        .background(shape.fill(look.wash))
        .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(DashboardXWords.category): \(name)")
        .accessibilityIdentifier(DashboardXID.categoryLabel)
    }
}

/// The items of a post's Category menu: None, each category of its host, then New category…, which opens its field
/// in the pane of the post in front. The post's own is checked.
struct DashboardXCategoryItems: View {
    let x: DashboardX
    let ideas: DashboardIdeas
    let row: DashboardXRow

    var body: some View {
        let current = row.post.category
        Button {
            x.mark(row.id, .category(""))
        } label: {
            if current.isEmpty { Label(DashboardXWords.noCategory, systemImage: "checkmark") } else { Text(DashboardXWords.noCategory) }
        }
        let names = x.categoryNames(onHost: row.id.hostID)
        if !names.isEmpty {
            Divider()
            ForEach(names, id: \.self) { name in
                Button {
                    x.mark(row.id, .category(name))
                } label: {
                    let words = PairSheetModel.shown(name)
                    if name.caseInsensitiveCompare(current) == .orderedSame { Label(words, systemImage: "checkmark") } else { Text(words) }
                }
            }
        }
        Divider()
        Button(DashboardXWords.newCategory) {
            ideas.pickPost(row.id)
            x.naming = row.id
        }
    }
}

/// The Category menu of the post in front: its category, or "Category" while it has none.
struct DashboardXCategoryMenu: View {
    let x: DashboardX
    let ideas: DashboardIdeas
    let row: DashboardXRow
    let look: DashboardLook
    @State private var hovering = false

    var body: some View {
        Menu {
            DashboardXCategoryItems(x: x, ideas: ideas, row: row)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: row.category == nil ? "tag" : "tag.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft)
                Text(row.category ?? DashboardXWords.category).lineLimit(1).truncationMode(.tail).frame(maxWidth: 160, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(look.muted)
            }
            .font(look.ui(12.5, .medium)).foregroundStyle(look.strong)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? look.tint : look.wash))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("File this post in a category of yours")
        .accessibilityIdentifier(DashboardXID.category)
    }
}

/// The field of a new category, under the bar of the post in front: Return keeps the name, Escape closes it. A name the
/// engine would refuse stays in the field, with the engine's words under it.
struct DashboardXNewCategory: View {
    let x: DashboardX
    let key: DashboardRowKey
    let look: DashboardLook
    @State private var typed = ""
    @State private var refusal: String?
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "tag").font(.system(size: 11, weight: .medium)).foregroundStyle(look.soft)
                TextField(DashboardXWords.newCategoryPrompt, text: $typed)
                    .textFieldStyle(.plain)
                    .font(look.ui(13))
                    .foregroundStyle(look.strong)
                    .focused($focused)
                    .onSubmit { refusal = x.keep(category: typed, for: key) }
                    .onExitCommand { x.naming = nil }
                    .onChange(of: typed) { _, _ in refusal = nil }
                    .accessibilityIdentifier(DashboardXID.newCategory)
                Text(DashboardXWords.newCategoryHint).font(look.ui(11.5)).foregroundStyle(look.muted).lineLimit(1).fixedSize()
                Button {
                    x.naming = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(look.muted)
                }
                .buttonStyle(.plain)
                .help("Close without a new category")
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(shape.fill(look.card))
            .overlay(shape.strokeBorder(refusal == nil ? look.hairlineStrong : look.red, lineWidth: refusal == nil ? 0.5 : 1))
            if let refusal {
                Text(refusal).font(look.ui(12)).foregroundStyle(look.red).padding(.leading, 2)
            }
        }
        .onAppear { focused = true }
    }
}

/// A mark that did not take, under the bar of its post.
struct DashboardXMarkError: View {
    let why: String
    let look: DashboardLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold))
            Text(DashboardXWords.notMarked(why)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.red)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous).fill(look.wash))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(DashboardXID.markError)
    }
}

/// A filter of the bar, as the folder menu is drawn: its mark, its words, its count, and a chevron when it opens a
/// menu. Chosen, it takes the accent's wash and an accent edge: a card alone hardly shows on a dark theme.
struct DashboardXFilterChip: View {
    let look: DashboardLook
    let glyph: String
    var glyphSize: CGFloat = 11
    var glyphColor: Color?
    let title: String
    let count: Int?
    let isOn: Bool
    var isMenu = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: glyph).font(.system(size: glyphSize, weight: .medium)).foregroundStyle(glyphColor ?? look.soft)
            Text(title).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.strong).lineLimit(1)
            if let count { Text("\(count)").font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.muted) }
            if isMenu { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted) }
        }
        .padding(.horizontal, 10)
        .frame(height: DashboardMetrics.filterHeight + 4)
        .background(shape.fill(isOn ? look.accentWash : look.wash))
        .overlay(shape.strokeBorder(isOn ? look.accent.opacity(0.5) : look.hairline, lineWidth: isOn ? 1 : 0.5))
        .contentShape(Rectangle())
    }
}

/// The Unread filter: on, the lists hold only the posts not read; its count is every post not read.
struct DashboardXUnreadFilter: View {
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    let look: DashboardLook

    var body: some View {
        let on = x.filter.unread
        Button {
            ideas.show(unread: !on)
        } label: {
            DashboardXFilterChip(
                look: look, glyph: "circle.fill", glyphSize: 7, glyphColor: look.accent, title: DashboardXWords.unread, count: x.unreadCount, isOn: on,
                isMenu: false)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(on ? "Show every post again" : "Show only the posts you have not read")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(DashboardXID.unread)
    }
}

/// The Category filter: "All categories", then each category of the hosts with its count.
struct DashboardXCategoryFilter: View {
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    let look: DashboardLook

    var body: some View {
        let categories = x.categories
        let chosen = categories.first { $0.name.caseInsensitiveCompare(x.filter.category) == .orderedSame }
        Menu {
            Button {
                ideas.show(category: "")
            } label: {
                if x.filter.category.isEmpty { Label(DashboardXWords.allCategories, systemImage: "checkmark") } else { Text(DashboardXWords.allCategories) }
            }
            Divider()
            ForEach(categories, id: \.name) { category in
                Button {
                    ideas.show(category: category.name)
                } label: {
                    let words = "\(PairSheetModel.shown(category.name))  \(category.count)"
                    if category.name == chosen?.name { Label(words, systemImage: "checkmark") } else { Text(words) }
                }
            }
        } label: {
            DashboardXFilterChip(
                look: look, glyph: "tag", title: x.filter.category.isEmpty ? DashboardXWords.allCategories : PairSheetModel.shown(chosen?.name ?? x.filter.category),
                count: chosen.map { Int($0.count) }, isOn: !x.filter.category.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Show the posts of one of your categories")
        .accessibilityIdentifier(DashboardXID.categories)
    }
}
