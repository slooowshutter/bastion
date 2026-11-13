import ChatBenchCore
import SwiftUI
@preconcurrency import SwiftStreamingMarkdown

/// The chat list: one lazy row for each message. `LazyVStack` builds only the
/// rows near the end that `open` scrolls to, so 5,000 messages stay cheap.
struct ChatListView: View {
    let model: ChatModel
    let config: MarkdownRenderConfig

    @ViewBuilder
    var body: some View {
        if #available(macOS 15.0, *) {
            list.defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.messages) { message in
                    MessageRow(message: message, config: config)
                }
            }
        }
        .defaultScrollAnchor(.bottom)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct MessageRow: View {
    let message: MessageModel
    let config: MarkdownRenderConfig

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if message.role == .user { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: config.blockSpacing) {
                ForEach(message.blocks) { block in
                    BlockView(block: block, config: config)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                if message.role == .user {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.accentColor.opacity(0.16))
                }
            }
            if message.role == .assistant { Spacer(minLength: 60) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
        .id(message.id)
    }
}

struct BlockView: View {
    let block: BlockModel
    let config: MarkdownRenderConfig

    var body: some View {
        switch block.kind {
        case .tool:
            ToolBlockView(text: block.text)
        case .paragraph, .code:
            MarkdownView(text: block.markdownSource, config: config)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A tool call: one line in a box with a border.
struct ToolBlockView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.6), lineWidth: 1)
            )
    }
}
