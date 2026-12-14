import CoreGraphics
import Foundation
import WebKit

/// A still preview of one checked local page. The view is never interactive.
@MainActor public enum WorkspaceArtifactPreview {
    public enum Failure: LocalizedError {
        case configuration, loading, snapshot, timedOut

        public var errorDescription: String? {
            switch self {
            case .configuration: "Couldn’t isolate the page for a preview."
            case .loading: "Couldn’t load the page in the offline preview."
            case .snapshot: "Couldn’t draw the preview."
            case .timedOut: "The preview took too long."
            }
        }
    }

    static func scheme(for color: RGB) -> String {
        let scale = Double(UInt8.max)
        let brightness = (0.2126 * Double(color.red) + 0.7152 * Double(color.green) + 0.0722 * Double(color.blue)) / scale
        return brightness < 0.5 ? "dark" : "light"
    }

    public static func image(of page: WorkspaceArtifact, window: RGB) async throws -> CGImage {
        let renderer = Renderer()
        let picture = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                renderer.start(page: page, scheme: scheme(for: window), reply: continuation)
            }
        } onCancel: {
            Task { @MainActor in renderer.finish(.failure(CancellationError())) }
        }
        try Task.checkCancellation()
        return picture
    }
}

@MainActor private final class Renderer: NSObject, WKNavigationDelegate {
    typealias Failure = WorkspaceArtifactPreview.Failure
    private var reply: CheckedContinuation<CGImage, any Error>?
    private var timer: Task<Void, Never>?
    private var view: WKWebView?
    private var initialURL: URL?
    private var admitted = false

    func start(page: WorkspaceArtifact, scheme: String, reply: CheckedContinuation<CGImage, any Error>) {
        self.reply = reply
        timer = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(Limits.artifactPreviewTimeout))
                self?.finish(.failure(Failure.timedOut))
            } catch {
                // Finishing the preview cancels its deadline.
                if !Task.isCancelled { self?.finish(.failure(Failure.timedOut)) }
            }
        }
        // Only this static rule is compiled. No page identifier, path or content goes into the store.
        let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "Bastion.OfflinePreview", encodedContentRuleList: rules
        ) { [weak self] list, error in
            guard let self, self.reply != nil else { return }
            guard error == nil, let list else {
                self.finish(.failure(Failure.configuration))
                return
            }
            self.draw(page: page, scheme: scheme, rules: list)
        }
    }

    private func draw(page: WorkspaceArtifact, scheme: String, rules: WKContentRuleList) {
        let options = WKWebViewConfiguration()
        options.websiteDataStore = .nonPersistent()
        options.defaultWebpagePreferences.allowsContentJavaScript = false
        options.preferences.javaScriptCanOpenWindowsAutomatically = false
        options.userContentController.add(rules)
        let rect = CGRect(x: 0, y: 0, width: Limits.artifactPreviewWidth, height: Limits.artifactPreviewHeight)
        let view = WKWebView(frame: rect, configuration: options)
        self.view = view
        view.navigationDelegate = self
        let header = """
            <!doctype html><html style="color-scheme:\(scheme)"><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; frame-src 'none'; form-action 'none'; base-uri 'none'; object-src 'none'">
            <meta name="color-scheme" content="\(scheme)">
            <style>iframe,frame,frameset,object,embed { display:none !important }</style>
            """
        initialURL = URL(string: "about:blank?scheme=" + scheme)
        guard let initialURL, view.loadHTMLString(header + page.html, baseURL: initialURL) != nil else {
            finish(.failure(Failure.loading))
            return
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard view === webView, !admitted, let url = action.request.url, action.targetFrame?.isMainFrame == true,
              action.navigationType == .other, url == initialURL || url.absoluteString == "about:blank" else { return .cancel }
        admitted = true
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === webView, admitted else { return }
        let options = WKSnapshotConfiguration()
        options.snapshotWidth = NSNumber(value: Limits.artifactPreviewWidth)
        webView.takeSnapshot(with: options) { [weak self] image, error in
            guard let self, self.reply != nil else { return }
            #if os(macOS)
            let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #else
            let picture = image?.cgImage
            #endif
            guard let picture, error == nil else {
                self.finish(.failure(Failure.snapshot))
                return
            }
            self.finish(.success(picture))
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(.failure(Failure.loading))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(.failure(Failure.loading))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(Failure.loading))
    }

    func finish(_ result: Result<CGImage, any Error>) {
        guard let reply else { return }
        self.reply = nil
        timer?.cancel()
        timer = nil
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = nil
        reply.resume(with: result)
    }
}
