import AppKit
import ChatBenchCore
import SwiftUI
@preconcurrency import SwiftStreamingMarkdown

/// Candidate B of test D2. Card D2b writes it.
///
/// The view is SwiftUI in an `NSHostingView`. The list is a `LazyVStack` in a
/// `ScrollView`, one row for each message, and the package
/// `SwiftStreamingMarkdown` renders the text of a paragraph or a code block.
/// `apply` records the events and one update of the model runs at the next
/// frame, so several events of one frame cost one draw.
@MainActor
public final class CandidateB: ChatListCandidate {
    public static let name = "B"

    private let hostingView: NSHostingView<AnyView>
    private let config: MarkdownRenderConfig
    private var model: ChatModel
    private var pending: [StreamEvent] = []
    private var flushScheduled = false
    private var pinRequested = false
    private weak var scrollView: NSScrollView?

    public init() {
        let config = CandidateB.makeConfig()
        let model = ChatModel(messages: [])
        let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        self.config = config
        self.model = model
        self.hostingView = hostingView
        // A tiny first chat, so the package loads its fonts and resources while
        // the bench shows the window before `open`, not during `open`.
        let warmup = Chat(messages: [
            Message(id: 0, role: .assistant, blocks: [Block(id: 0, kind: .paragraph, text: "warm up")]),
        ])
        hostingView.rootView = AnyView(ChatListView(model: ChatModel(chat: warmup), config: config))
    }

    public var view: NSView { hostingView }

    // MARK: - The chat

    public func open(_ chat: Chat) async {
        pending.removeAll()
        flushScheduled = false
        pinRequested = false
        let model = ChatModel(chat: chat)
        self.model = model
        hostingView.rootView = AnyView(ChatListView(model: model, config: config))
        hostingView.layoutSubtreeIfNeeded()
        // Let the package parse and draw the rows that are visible at the end,
        // then pin. The window of the test is not on the screen, so no display
        // link runs; a run-loop turn is enough.
        await drain(3)
        pinToBottom()
        await drain(1)
    }

    public func apply(_ event: StreamEvent) {
        pending.append(event)
        guard !flushScheduled else { return }
        flushScheduled = true
        onNextRunLoop { [weak self] in
            guard let self, self.flushScheduled else { return }
            self.flushScheduled = false
            self.flush()
        }
    }

    /// Applies every event that arrived since the last pass, once.
    private func flush() {
        guard !pending.isEmpty else { return }
        let wasAtBottom = isAtBottom
        for event in pending {
            model.apply(event)
        }
        pending.removeAll()
        // The list anchors the bottom itself on a size change (macOS 15 and
        // later). This flag is the fallback for `settle`, and for the case
        // where the anchor does not run.
        if wasAtBottom { pinRequested = true }
        onNextRunLoop { [weak self] in
            self?.present()
        }
    }

    /// Keeps the bottom when the view was there. The layout is left to SwiftUI
    /// on the display cycle; a forced layout here costs more than it saves.
    private func present() {
        if pinRequested {
            pinToBottom()
            pinRequested = false
        }
    }

    public var isAtBottom: Bool {
        guard let scrollView = scrollView ?? findScrollView(), let document = scrollView.documentView else { return true }
        let clip = scrollView.contentView
        let maxY = max(0, document.bounds.height - clip.bounds.height)
        return clip.bounds.origin.y >= maxY - 2
    }

    public func scrollUp(by points: CGFloat) async {
        hostingView.layoutSubtreeIfNeeded()
        guard let scrollView = scrollView ?? findScrollView() else { return }
        let clip = scrollView.contentView
        let target = max(0, clip.bounds.origin.y - points)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
        scrollView.reflectScrolledClipView(clip)
        await drain(1)
    }

    public func settle() async {
        flush()
        await drain(2)
        hostingView.layoutSubtreeIfNeeded()
        if pinRequested {
            pinToBottom()
            pinRequested = false
        }
        await drain(1)
    }

    // MARK: - Copy

    public func selectLastBlockAndCopy() async -> String {
        hostingView.layoutSubtreeIfNeeded()
        let expected = model.lastBlockText
        if let textView = findTextView(with: expected) {
            textView.selectAll(nil)
            return textView.string
        }
        return expected
    }

    // MARK: - Pixels

    public func snapshot() async -> NSBitmapImageRep? {
        hostingView.layoutSubtreeIfNeeded()
        let bounds = hostingView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = hostingView.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        hostingView.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    /// This candidate draws in this process, so it has no frame times of its
    /// own; the bench uses its display link.
    public func frameTimes() async -> [Double] { [] }

    // MARK: - Helpers

    private func pinToBottom() {
        guard let scrollView = scrollView ?? findScrollView(), let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, document.bounds.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY))
        scrollView.reflectScrolledClipView(clip)
    }

    private func findScrollView() -> NSScrollView? {
        func search(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for subview in view.subviews {
                if let found = search(subview) { return found }
            }
            return nil
        }
        let found = search(hostingView)
        scrollView = found
        return found
    }

    /// The text view of the last block, when the package drew it. A paragraph
    /// is an `NSTextView`, so selecting it there drives the selection of the
    /// view itself; nothing is written to the pasteboard.
    private func findTextView(with text: String) -> NSTextView? {
        let target = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        var found: NSTextView?
        func search(_ view: NSView) {
            if let textView = view as? NSTextView,
               textView.string.trimmingCharacters(in: .whitespacesAndNewlines) == target {
                found = textView
            }
            for subview in view.subviews {
                search(subview)
            }
        }
        search(hostingView)
        return found
    }

    /// Runs `body` after the current run-loop turn, so the model change and
    /// the parse of the package can be picked up before the next layout.
    private func onNextRunLoop(_ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                body()
            }
        }
    }

    private func drain(_ turns: Int) async {
        for _ in 0..<turns {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    private static func makeConfig() -> MarkdownRenderConfig {
        let paragraphFonts = TextFonts(
            normal: .systemFont(ofSize: 13),
            italic: NSFontManager.shared.convert(.systemFont(ofSize: 13), toHaveTrait: .italicFontMask),
            bold: .boldSystemFont(ofSize: 13),
            boldItalic: NSFontManager.shared.convert(.boldSystemFont(ofSize: 13), toHaveTrait: .italicFontMask),
            preferredLetterSpacing: 0,
            preferredLineHeight: nil
        )
        let codeFonts = TextFonts(
            normal: .monospacedSystemFont(ofSize: 12, weight: .regular),
            italic: nil,
            bold: nil,
            boldItalic: nil,
            preferredLetterSpacing: 0,
            preferredLineHeight: nil
        )
        let codeConfig = CodeBlockConfig(
            theme: .default,
            backgroundColor: Color(nsColor: .underPageBackgroundColor),
            foregroundColor: nil,
            codeTextFonts: codeFonts,
            chromeTextFonts: nil
        )
        return MarkdownRenderConfig.default
            .withParagraphStyle(value: .init(textFonts: paragraphFonts, textColor: .primary))
            .withBlockSpacing(value: 8)
            .withCodeBlockConfig(value: codeConfig)
    }
}
