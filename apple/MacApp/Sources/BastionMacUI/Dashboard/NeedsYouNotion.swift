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
        // The quiet design: an agent that waits or failed is a dot of its state, a test or a to-do its small glyph.
        let stops = tone == .orange || tone == .red
        Group {
            if Quiet.on, stops {
                Circle().fill(tone.quietDot).frame(width: Quiet.dot, height: Quiet.dot)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: Quiet.on ? 12 : NotionMetrics.buttonIcon, weight: Quiet.on ? .regular : .medium))
                    .foregroundStyle(Quiet.on ? tone.quietDot.opacity(0.9) : tone.dot.color)
            }
        }
            // In the quiet design the mark sits on the line of the title: a row's words are 13.
            .frame(width: 20, height: Quiet.on ? 14 : 20)
            .background {
                RoundedRectangle(cornerRadius: 7).fill(Quiet.on ? Color.clear : tone.wash.color)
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
            // The quiet design: a card is a hairline on the page.
            .background(shape.fill(Quiet.on ? Color.clear : tone?.wash.color ?? look.card))
            .overlay(shape.strokeBorder(look.hairline, lineWidth: Quiet.on ? 1 : 0.5))
            .shadow(color: tone == nil && !Quiet.on ? look.shade(0.4) : .clear, radius: 1, y: 1)
    }
}

extension NeedsYouButton.Look {
    @MainActor func colors(_ look: DashboardLook, tone: NotionTone?, hover: Bool) -> (fill: Color, ink: Color) {
        // The quiet design: the one answer that counts is light, as every primary button there; the others are washes.
        if Quiet.on, self == .solid {
            return (Color(look.tokens.text, alpha: hover ? 1 : 0.92), Color(look.tokens.window))
        }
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
