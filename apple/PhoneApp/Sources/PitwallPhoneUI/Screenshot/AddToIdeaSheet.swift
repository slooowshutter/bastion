import PitwallKit
import SwiftUI

// Card A1501 (CONTRACTS-15.md 4.6, "Add to an idea"). The ideas of the list,
// newest first, with a search field at the top. A tap opens the editor of
// that idea with the screenshot added at the end; an idea that has
// `Limits.ideaPhotosMax` photos already says "Full" and cannot be picked.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias S = PhoneTheme.Screenshot
private typealias W = PhoneTheme.Workspaces
private typealias E = PhoneTheme.Editor

/// One idea that the sheet offers.
struct AddToIdeaRow: Identifiable, Equatable, Sendable {
    var row: IdeaRow
    /// Today, Yesterday, Previous 7 days or Earlier.
    var section: String
    /// The title, body, summary and link, folded, for the search.
    var text: String
    /// It has `Limits.ideaPhotosMax` photos: it cannot take the screenshot.
    var full: Bool

    var id: String { row.id }
}

/// What the sheet shows.
struct AddToIdeaValues: Equatable, Sendable {
    var rows: [AddToIdeaRow]
    /// The screenshot, small, at the top.
    var shot: PhotoPicture?

    /// The rows of `ideas`, newest first, each with its first photo from
    /// `tile`.
    static func of(
        _ ideas: [PhoneIdea], now: Date, shot: PhotoPicture?, calendar: Calendar = .current,
        tile: (PhoneIdeaPhoto) -> IdeaPhotoTile = { IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height) }
    ) -> AddToIdeaValues {
        let byID = Dictionary(ideas.map { ($0.ideaID, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = IdeasScreen.sections(ideas, pending: [], now: now, calendar: calendar, tile: tile).flatMap { section in
            section.rows.map { row in
                let idea = byID[row.id]
                let text = [row.title, idea?.body ?? "", idea?.summary ?? "", idea?.url ?? ""].joined(separator: "\n")
                return AddToIdeaRow(
                    row: row, section: section.title, text: AddToIdeaSheet.fold(text), full: row.photoCount >= Limits.ideaPhotosMax)
            }
        }
        return AddToIdeaValues(rows: rows, shot: shot)
    }
}

struct AddToIdeaSheet: View {
    var values: AddToIdeaValues
    /// The idea picked: its editor opens with the screenshot at the end.
    var pick: @MainActor (_ ideaID: String) -> Void = { _ in }
    var cancel: @MainActor () -> Void = {}
    var loadPhoto: @MainActor (_ photoID: String) async -> Void = { _ in }
    /// What the field holds at first: the pictures.
    var query = ""

    @State private var typed: String
    @FocusState private var searching: Bool

    init(
        values: AddToIdeaValues, pick: @escaping @MainActor (String) -> Void = { _ in }, cancel: @escaping @MainActor () -> Void = {},
        loadPhoto: @escaping @MainActor (String) async -> Void = { _ in }, query: String = ""
    ) {
        self.values = values
        self.pick = pick
        self.cancel = cancel
        self.loadPhoto = loadPhoto
        self.query = query
        _typed = State(initialValue: query)
    }

    var body: some View {
        let shown = Self.filter(values.rows, typed)
        VStack(spacing: 0) {
            head
            search
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, W.groupBottom)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if shown.isEmpty {
                        Text(values.rows.isEmpty ? "No ideas yet. Tap New idea on the card to start one." : "No idea matches “\(typed)”.")
                            .phoneFont(W.detailSize)
                            .foregroundStyle(C.mute)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, W.groupTopFirst)
                            .accessibilityIdentifier("addToIdea.empty")
                    }
                    ForEach(Array(Self.grouped(shown).enumerated()), id: \.element.title) { index, group in
                        WorkspaceGroupHead(title: group.title, count: group.rows.count, first: index == 0, overCard: false)
                        ForEach(group.rows) { row in
                            Button { pick(row.id) } label: { AddToIdeaRowView(row: row, load: loadPhoto) }
                                .buttonStyle(WorkspaceRowStyle())
                                .disabled(row.full)
                                .accessibilityLabel(IdeasScreen.spoken(row.row) + (row.full ? ", full" : ""))
                                .accessibilityHint(row.full ? "This idea has as many photos as it can hold" : "Adds the screenshot to this idea")
                                .accessibilityIdentifier("addToIdea.\(row.id)")
                        }
                    }
                }
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.addToIdea")
    }

    private var head: some View {
        HStack(spacing: S.thumbGap) {
            if let shot = values.shot {
                shot.swiftUI
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: (36 * CGFloat(shot.width) / CGFloat(max(1, shot.height))).rounded(), height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Add to an idea")
                    .phoneFont(N.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                Text("The screenshot goes after its photos.")
                    .phoneFont(W.ageSize)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
            }
            Spacer(minLength: N.gap)
            Button("Cancel") { cancel() }
                .phoneFont(N.cancelSize)
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("addToIdea.cancel")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .padding(.bottom, 4)
        .frame(minHeight: N.headHeight)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .phoneFont(S.searchIcon, .medium)
                .foregroundStyle(C.mute)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if typed.isEmpty {
                    Text("Search your ideas")
                        .phoneFont(S.searchSize)
                        .foregroundStyle(C.placeholder)
                        .accessibilityHidden(true)
                }
                TextField("", text: $typed)
                    .textFieldStyle(.plain)
                    .phoneFont(S.searchSize)
                    .foregroundStyle(C.text)
                    .tint(C.text)
                    .focused($searching)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Search your ideas")
                    .accessibilityIdentifier("addToIdea.search")
            }
            if !typed.isEmpty {
                Button { typed = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .phoneFont(S.searchIcon + 1)
                        .foregroundStyle(C.mute)
                        .tapTarget(width: 20, height: 20)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 12)
        .phoneMinHeight(S.searchHeight, text: S.searchSize)
        .background(RoundedRectangle(cornerRadius: S.searchRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: S.searchRadius, style: .continuous)
                .strokeBorder(searching ? C.lineStrong : C.line, lineWidth: PhoneTheme.Metric.hairline))
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
    }

    /// The rows whose text holds every word of `query`, ignoring case and
    /// accents; every row for an empty query.
    nonisolated static func filter(_ rows: [AddToIdeaRow], _ query: String) -> [AddToIdeaRow] {
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return rows }
        return rows.filter { row in words.allSatisfy { row.text.contains($0) } }
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Consecutive rows of one section, under its head.
    nonisolated static func grouped(_ rows: [AddToIdeaRow]) -> [(title: String, rows: [AddToIdeaRow])] {
        var groups: [(title: String, rows: [AddToIdeaRow])] = []
        for row in rows {
            if groups.last?.title == row.section {
                groups[groups.count - 1].rows.append(row)
            } else {
                groups.append((row.section, [row]))
            }
        }
        return groups
    }
}

/// One idea of the sheet: its title and first line, then "Full" or its
/// first photo.
private struct AddToIdeaRowView: View {
    var row: AddToIdeaRow
    var load: @MainActor (_ photoID: String) async -> Void

    var body: some View {
        HStack(spacing: E.thumbGap) {
            lines
                .opacity(row.full ? S.dimmed : 1)
            if row.full {
                Text("Full")
                    .phoneFont(S.fullSize, .semibold)
                    .foregroundStyle(C.amber)
                    .padding(.horizontal, S.fullSide)
                    .phoneMinHeight(S.fullHeight, text: S.fullSize)
                    .background(Capsule().fill(C.amber.opacity(0.14)))
                    .fixedSize()
                    .accessibilityIdentifier("addToIdea.\(row.id).full")
            }
            if let thumb = row.row.thumb {
                IdeaPhotoSquare(tile: thumb, side: E.thumb, radius: E.thumbRadius)
                    .opacity(row.full ? S.dimmed : 1)
                    .task(id: thumb.id) {
                        if thumb.picture == nil { await load(thumb.id) }
                    }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }

    private var lines: some View {
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                    Text(verbatim: row.row.title)
                        .phoneFont(W.nameSize, .medium)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(row.row.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .fixedSize()
                }
                Text(verbatim: row.row.line.isEmpty ? (row.row.site ?? row.row.source) : row.row.line)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(row.row.line.isEmpty ? C.mute : C.soft)
                    .lineLimit(1)
            }
    }
}
