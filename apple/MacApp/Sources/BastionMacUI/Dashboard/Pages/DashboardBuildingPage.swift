import SwiftUI

// Card A955. What a page of the Dashboard shows until its card builds it
// (testing-ui/app/dashboard/pages/building.tsx): one calm line on what it will
// hold, and the way back, in the middle of the tab (affectUI's EmptyState, bare).

/// The ids that the tests find the parts by.
enum DashboardBuildingID {
    static let title = "dashboard.building.title"
    static let text = "dashboard.building.text"
    static let back = "dashboard.building.back"
}

struct DashboardBuildingPage: View {
    @ObservedObject var model: DashboardModel
    let id: DashboardPageID
    let title: String
    let glyph: String
    let words: String

    /// "This page is being built", as the web says it.
    static let heading = "This page is being built"

    /// The line under it: the page's title, then what it will hold.
    static func text(title: String, words: String) -> String { "\(title). \(words)" }

    var body: some View {
        let look = model.look
        VStack(spacing: 0) {
            Image(systemName: glyph)
                .font(.system(size: DashboardMetrics.emptyGlyph - 2, weight: .regular))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .frame(width: DashboardMetrics.emptyIcon, height: DashboardMetrics.emptyIcon)
                .background(RoundedRectangle(cornerRadius: DashboardMetrics.emptyIconRadius, style: .continuous).fill(look.wash))
            Text(Self.heading)
                .font(look.ui(DashboardMetrics.bodyFont, .medium))
                .foregroundStyle(look.strong)
                .padding(.top, 16)
                .accessibilityIdentifier(DashboardBuildingID.title)
            Text(Self.text(title: title, words: words))
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: DashboardMetrics.emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .accessibilityIdentifier(DashboardBuildingID.text)
            Button {
                model.page = .overview
            } label: {
                Text("Back to Overview")
                    .font(look.ui(12, .medium))
                    .foregroundStyle(look.ink)
                    .padding(.horizontal, 8)
                    .frame(height: DashboardMetrics.smallButtonHeight)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.control))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                    .shadow(color: look.shade(0.4), radius: 1, y: 1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 18)
            .accessibilityIdentifier(DashboardBuildingID.back)
        }
        .padding(.horizontal, DashboardMetrics.columnInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, DashboardMetrics.header)
        .accessibilityIdentifier("dashboard.page.\(id.rawValue)")
    }
}
