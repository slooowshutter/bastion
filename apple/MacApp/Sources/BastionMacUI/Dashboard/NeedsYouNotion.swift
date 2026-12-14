import BastionKit
import SwiftUI

// Keep the card, its controls and the views measuring them in the same places
// in both layouts. Only the paint reaches the existing approval buttons.
extension EnvironmentValues {
    @Entry var needsYouTone: NotionTone? = nil
}

extension NeedsYouEntry {
    var notionTone: NotionTone {
        if case .agent(let item) = self, case .failed = item.kind { return .red }
        return HomeNeedKind(self).tone
    }
}

/// The web's 28-point tile fits in the margins of the existing 20-point mark.
struct NeedsYouNotionTile: View {
    let entry: NeedsYouEntry

    private var symbol: String {
        if entry.notionTone == .red { return "exclamationmark.circle" }
        switch HomeNeedKind(entry) {
        case .decide: return "hand.raised"
        case .test: return "flask"
        case .todo: return "checklist"
        }
    }

    var body: some View {
        let tone = entry.notionTone
        Image(systemName: symbol)
            .font(.system(size: NotionMetrics.buttonIcon, weight: .medium))
            .foregroundStyle(tone.dot.color)
            .frame(width: 20, height: 20)
            .background {
                RoundedRectangle(cornerRadius: 7).fill(tone.wash.color)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel(tone == .red ? "Failed" : HomeNeedKind(entry).label)
    }
}

struct NeedsYouCardSurface: ViewModifier {
    let look: DashboardLook
    @Environment(\.needsYouTone) private var tone

    func body(content: Content) -> some View {
        let radius = tone == nil ? NeedsYouOwnMetrics.cardRadius : NotionMetrics.calloutRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(tone?.wash.color ?? look.card))
            .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
            .shadow(color: tone == nil ? look.shade(0.4) : .clear, radius: 1, y: 1)
    }
}

extension NeedsYouButton.Look {
    @MainActor func colors(_ look: DashboardLook, tone: NotionTone?, hover: Bool) -> (fill: Color, ink: Color) {
        if tone != nil {
            switch self {
            case .solid: return (hover ? look.mark : look.accent, Color(NotionButton<EmptyView>.onAccent(look.tokens)))
            case .soft: return (hover ? look.tint : look.wash, look.strong)
            case .plain: return (hover ? look.tint : .clear, look.strong)
            }
        }
        switch self {
        case .solid: return (hover ? look.strong : look.ink, DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
        case .soft: return (hover ? Color(look.tokens.text, alpha: 0.12) : look.wash, look.strong)
        case .plain: return (look.card, look.strong)
        }
    }
}
