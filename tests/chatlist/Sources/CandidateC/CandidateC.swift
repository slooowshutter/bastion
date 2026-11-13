import AppKit
import ChatBenchCore
import WebKit

/// Candidate C of test D2. Card D2c writes it.
///
/// One `WKWebView` shows the whole chat as HTML, driven from Swift. Only the
/// last screens are in the DOM; the messages before them are a spacer, and
/// they are built when the person scrolls up.
@MainActor
public final class CandidateC: ChatListCandidate {
    public static let name = "C"

    private let webView: ChatWebView
    private let bridge = ScriptBridge()

    private var atBottomStore = false
    private var pageLoaded = false

    private var pending: [PendingEvent] = []
    private var flushScheduled = false

    private var generation = 0
    private var navigationFailed = false
    private var navigationContinuation: CheckedContinuation<Void, Never>?
    private var readyContinuation: CheckedContinuation<Void, Never>?
    private var snapshotContinuation: CheckedContinuation<NSImage?, Never>?

    public init() {
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.add(bridge, name: ChatPage.handlerName)
        configuration.userContentController = controller
        webView = ChatWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = bridge
        webView.allowsLinkPreview = false
        bridge.owner = self
    }

    public var view: NSView { webView }

    // MARK: - Opening

    public func open(_ chat: Chat) async {
        cancelWaits()
        generation += 1
        pageLoaded = false
        pending.removeAll(keepingCapacity: true)
        flushScheduled = false
        atBottomStore = false
        navigationFailed = false

        let messages = chat.messages.map { message in
            MessageDTO(
                id: message.id,
                role: message.role == .user ? "user" : "assistant",
                blocks: message.blocks.map { block in
                    BlockDTO(id: block.id, kind: Self.kindName(block.kind), text: block.text)
                })
        }
        guard let data = try? JSONEncoder().encode(messages) else { return }
        let json = String(decoding: data, as: UTF8.self)

        webView.loadHTMLString(ChatPage.html, baseURL: nil)
        await waitForNavigation()
        guard !navigationFailed else { return }

        if let result = try? await webView.callAsyncJavaScript(
            "return window.__openJson(json)", arguments: ["json": json], contentWorld: .page),
            let bottom = result as? Bool
        {
            atBottomStore = bottom
            pageLoaded = true
        }
        await waitForReady()
    }

    public func apply(_ event: StreamEvent) {
        switch event {
        case .beginMessage(let id, let role):
            pending.append(PendingEvent(t: "m", role: role == .user ? "user" : "assistant", id: id, kind: nil, s: nil))
        case .beginBlock(let id, let kind):
            pending.append(PendingEvent(t: "b", role: nil, id: id, kind: Self.kindName(kind), s: nil))
        case .text(let more):
            pending.append(PendingEvent(t: "x", role: nil, id: nil, kind: nil, s: more))
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.async { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard pageLoaded, !pending.isEmpty else { return }
        let events = pending
        pending.removeAll(keepingCapacity: true)
        guard let data = try? JSONEncoder().encode(events) else { return }
        let json = String(decoding: data, as: UTF8.self)
        Task { @MainActor in
            _ = try? await self.webView.callAsyncJavaScript(
                "return window.__applyJson(events)", arguments: ["events": json], contentWorld: .page)
        }
    }

    // MARK: - State

    public var isAtBottom: Bool { atBottomStore }

    public func scrollUp(by points: CGFloat) async {
        guard pageLoaded else { return }
        if let result = try? await webView.callAsyncJavaScript(
            "return window.__scrollBy(points)", arguments: ["points": Double(points)], contentWorld: .page),
            let bottom = result as? Bool
        {
            atBottomStore = bottom
        }
    }

    public func settle() async {
        guard pageLoaded else { return }
        if !pending.isEmpty {
            let events = pending
            pending.removeAll(keepingCapacity: true)
            if let data = try? JSONEncoder().encode(events) {
                let json = String(decoding: data, as: UTF8.self)
                if let result = try? await webView.callAsyncJavaScript(
                    "return window.__applyJson(events)", arguments: ["events": json], contentWorld: .page),
                    let bottom = result as? Bool
                {
                    atBottomStore = bottom
                }
            }
        }
        if let result = try? await webView.callAsyncJavaScript("return window.__atBottom()", contentWorld: .page),
            let bottom = result as? Bool
        {
            atBottomStore = bottom
        }
    }

    public func selectLastBlockAndCopy() async -> String {
        guard pageLoaded else { return "" }
        if let result = try? await webView.callAsyncJavaScript("return window.__select()", contentWorld: .page),
            let text = result as? String
        {
            return text
        }
        return ""
    }

    public func snapshot() async -> NSBitmapImageRep? {
        let image = await snapshotImage()
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep
    }

    public func frameTimes() async -> [Double] {
        guard pageLoaded else { return [] }
        if let result = try? await webView.callAsyncJavaScript("return window.__takeFrames()", contentWorld: .page),
            let frames = result as? [Double]
        {
            return frames
        }
        return []
    }

    // MARK: - Page messages

    fileprivate func handleMessage(_ name: String, _ body: Any) {
        if name == ChatPage.handlerName {
            finishReady()
        }
    }

    fileprivate func pageDidFinishNavigation() {
        finishNavigation(failed: false)
    }

    fileprivate func pageDidFailNavigation() {
        finishNavigation(failed: true)
    }

    private func finishNavigation(failed: Bool) {
        navigationFailed = failed
        guard let continuation = navigationContinuation else { return }
        navigationContinuation = nil
        continuation.resume()
    }

    private func finishReady() {
        guard let continuation = readyContinuation else { return }
        readyContinuation = nil
        continuation.resume()
    }

    private func finishSnapshot(_ image: NSImage?) {
        guard let continuation = snapshotContinuation else { return }
        snapshotContinuation = nil
        continuation.resume(returning: image)
    }

    private func cancelWaits() {
        if let continuation = navigationContinuation {
            navigationContinuation = nil
            continuation.resume()
        }
        if let continuation = readyContinuation {
            readyContinuation = nil
            continuation.resume()
        }
        if let continuation = snapshotContinuation {
            snapshotContinuation = nil
            continuation.resume(returning: nil)
        }
    }

    // MARK: - Bounded waits

    /// The test window is never shown: nothing here may wait forever. Every
    /// wait gives up after 250 ms and goes on.
    private func waitForNavigation() async {
        let gen = generation
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            navigationContinuation = continuation
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard self.generation == gen else { return }
                self.finishNavigation(failed: self.navigationFailed)
            }
        }
    }

    private func waitForReady() async {
        let gen = generation
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            readyContinuation = continuation
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard self.generation == gen else { return }
                self.finishReady()
            }
        }
    }

    private func snapshotImage() async -> NSImage? {
        let gen = generation
        return await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
            snapshotContinuation = continuation
            webView.takeSnapshot(with: nil) { [weak self] image, _ in
                Task { @MainActor in self?.finishSnapshot(image) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard self.generation == gen else { return }
                self.finishSnapshot(nil)
            }
        }
    }

    private static func kindName(_ kind: BlockKind) -> String {
        switch kind {
        case .paragraph: return "paragraph"
        case .code: return "code"
        case .tool: return "tool"
        }
    }
}

private struct BlockDTO: Encodable {
    let id: Int
    let kind: String
    let text: String
}

private struct MessageDTO: Encodable {
    let id: Int
    let role: String
    let blocks: [BlockDTO]
}

private struct PendingEvent: Encodable {
    let t: String
    let role: String?
    let id: Int?
    let kind: String?
    let s: String?
}

/// The page posts its ready message here. The controller keeps the handler
/// alive, so the bridge holds the candidate weakly.
@MainActor
private final class ScriptBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var owner: CandidateC?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.handleMessage(message.name, message.body)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.pageDidFinishNavigation()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        owner?.pageDidFailNavigation()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        owner?.pageDidFailNavigation()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        owner?.pageDidFailNavigation()
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        // The page must not open a link.
        decisionHandler(navigationAction.navigationType == .linkActivated ? .cancel : .allow)
    }
}

/// Stop the page's frame loop when the view leaves its window.
private final class ChatWebView: WKWebView {
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            evaluateJavaScript("window.__stopLoop && window.__stopLoop()") { _, _ in }
        }
    }
}
