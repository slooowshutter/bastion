import BastionKit
import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1 rule 4, as 10.3 rule 4). A prompt that
// the owner did not write, in the list of a chat: a bubble at the right as
// the owner's, on the card color with a line round it, and its author over
// it: Chief or Bastion with its mark, the command line, an agent,
// a voice message. The engine's first line is not drawn, except for a voice
// message, whose line is its dimmed head. A wake in a thread is folded to
// its first event, with the count of the others, and opens on a tap.

private typealias C = PhoneTheme.Color
private typealias K = PhoneTheme.Chat
private typealias U = PhoneTheme.Author

struct AuthoredMessage: View {
    var prompt: PhoneAuthored
    var showTime = true

    @State private var open = false

    private var folds: Bool { prompt.events.count > 1 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            AuthorName(author: prompt.author)
                .padding(.bottom, U.nameBottom)
            if folds {
                Button { withAnimation(.snappy(duration: 0.22)) { open.toggle() } } label: { bubble }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint(open ? "Shows the first event only" : "Shows every event")
            } else {
                bubble
            }
            if showTime && !prompt.time.isEmpty {
                Text(prompt.time)
                    .phoneFont(K.ownerHeadSize)
                    .foregroundStyle(C.faint)
                    .padding(.top, K.ownerHeadToText)
            }
        }
        .padding(.leading, K.bubbleLead)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityAddTraits(folds ? .isButton : [])
        .accessibilityIdentifier("chat.authored")
    }

    private var bubble: some View {
        let shape = RoundedRectangle(cornerRadius: K.bubbleRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            if folds {
                events
            } else {
                ForEach(Array(prompt.parts.enumerated()), id: \.offset) { index, part in
                    if let head = part.head {
                        Text(head)
                            .phoneFont(U.headSize, lineHeight: U.headLine)
                            .foregroundStyle(C.mute)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, index > 0 ? U.partGap : 0)
                            .padding(.bottom, U.headBottom)
                    }
                    if !part.text.isEmpty {
                        Text(part.text)
                            .phoneFont(K.ownerSize, lineHeight: K.ownerLine)
                            .foregroundStyle(C.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, K.bubbleSide)
        .padding(.vertical, K.bubbleVertical)
        .background(shape.fill(C.surface))
        .overlay(shape.strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .contentShape(shape)
    }

    /// The first event, then the others once opened, and the line that opens or folds them.
    private var events: some View {
        VStack(alignment: .leading, spacing: U.eventGap) {
            ForEach(Array((open ? prompt.events : [prompt.events[0]]).enumerated()), id: \.offset) { _, event in
                Text(event)
                    .phoneFont(K.ownerSize, lineHeight: K.ownerLine)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: U.nameGap) {
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .phoneFont(U.moreIcon, .bold)
                Text(open ? "Show less" : Self.more(prompt.events.count - 1))
                    .phoneFont(U.moreSize, .medium)
            }
            .foregroundStyle(C.soft)
            .padding(.top, U.moreTop - U.eventGap)
        }
    }

    /// "1 more event", "3 more events".
    nonisolated static func more(_ count: Int) -> String {
        count == 1 ? "1 more event" : "\(count) more events"
    }

    private var spoken: String {
        let name = prompt.author.name
        let text = folds ? (open ? prompt.events.joined(separator: ", ") : prompt.events[0] + ", " + Self.more(prompt.events.count - 1)) : prompt.text
        return [name, showTime ? prompt.time : "", text].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The author over a bubble: its sign and its name.
struct AuthorName: View {
    var author: PromptAuthor

    var body: some View {
        HStack(spacing: U.nameGap) {
            if author == .chief {
                PhoneChiefMark(size: U.nameMark)
            } else if author == .bastion, let mark = bastionMark {
                mark.resizable()
                    .frame(width: U.nameMark, height: U.nameMark)
            } else {
                Image(systemName: Self.symbol(author))
                    .phoneFont(U.nameIcon, .semibold)
                    .foregroundStyle(C.soft)
            }
            Text(author.name)
                .phoneFont(U.nameSize, .medium)
                .foregroundStyle(author == .chief ? C.text : C.soft)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    /// The sign of an author that is not Chief.
    nonisolated static func symbol(_ author: PromptAuthor) -> String {
        switch author {
        case .bastion: "gearshape.fill"
        case .cli: "terminal"
        case .agent: "cpu"
        case .voice: "waveform"
        case .owner, .chief, .other: "questionmark.circle"
        }
    }
}
