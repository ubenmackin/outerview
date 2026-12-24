// TabOverview — Single offscreen preview renderer.

import UIKit
import WebKit

struct TabPreviewResult {
    let image: UIImage?
    let url: URL?
    let title: String?
}

@MainActor
final class TabPreviewLoader: NSObject {
    nonisolated static let queueLimit = 10

    static let shared = TabPreviewLoader()

    private struct PendingRequest {
        let url: URL
        let id: UUID
        let isPrivate: Bool
        let completion: @MainActor (TabPreviewResult) -> Void
    }

    private var queue: [PendingRequest] = []
    private var activeWebView: WKWebView?
    private var activeRequest: PendingRequest?

    override init() {
        super.init()
    }

    func enqueue(
        url: URL,
        for id: UUID,
        isPrivate: Bool,
        completion: @escaping @MainActor (TabPreviewResult) -> Void = { @MainActor (_: TabPreviewResult) in }
    ) {
        // Rejected schemes never generate pixels; resolve empty for fallback.
        guard URLNormalizer.isLoadable(url) else {
            Task { @MainActor in completion(TabPreviewResult(image: nil, url: nil, title: nil)) }
            return
        }
        // Bound the backlog so burst opens cannot pin WebContent behind the
        // grid; every evicted request still resolves empty like the other
        // drain paths so callers never wait on a dropped completion.
        while queue.count >= Self.queueLimit {
            let evicted = queue.removeFirst()
            Task { @MainActor in
                evicted.completion(TabPreviewResult(image: nil, url: nil, title: nil))
            }
        }
        queue.append(PendingRequest(url: url, id: id, isPrivate: isPrivate, completion: completion))
        pump()
    }

    private func pump() {
        guard activeRequest == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        activeRequest = next
        // Rejected schemes never generate pixels; finish empty without loading.
        guard URLNormalizer.isLoadable(next.url) else {
            finishActive(with: TabPreviewResult(image: nil, url: nil, title: nil))
            return
        }
        let configuration = WKWebViewConfiguration()
        // Ephemeral store keeps private previews out of the shared disk cache.
        configuration.websiteDataStore = next.isPrivate ? .nonPersistent() : .default()
        let webView = WKWebView(
            frame: CGRect(origin: .zero, size: TabPreviewStore.previewSize),
            configuration: configuration
        )
        // Never added to any view hierarchy; pixels only leave via snapshot.
        webView.navigationDelegate = self
        activeWebView = webView
        webView.load(URLRequest(url: next.url))
    }

    private func finishActive(with result: TabPreviewResult) {
        guard let current = activeRequest else {
            activeWebView = nil
            return
        }
        activeRequest = nil
        let webView = activeWebView
        activeWebView = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        let completion = current.completion
        Task { @MainActor in
            completion(result)
        }
        pump()
    }
}

extension TabPreviewLoader: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        // Rejected schemes never generate pixels; cancel before commit.
        guard URLNormalizer.isLoadable(navigationAction.request.url) else {
            decisionHandler(.cancel)
            if activeWebView === webView {
                finishActive(with: TabPreviewResult(image: nil, url: nil, title: nil))
            }
            return
        }
        guard activeWebView === webView else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        // Redirects can swap schemes post-commit; re-check before pixels.
        guard URLNormalizer.isLoadable(navigationResponse.response.url) else {
            decisionHandler(.cancel)
            if activeWebView === webView {
                finishActive(with: TabPreviewResult(image: nil, url: nil, title: nil))
            }
            return
        }
        guard activeWebView === webView else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        guard activeWebView === webView else { return }
        let finalURL: URL? = if let url = webView.url, URLNormalizer.isLoadable(url) { url } else { nil }
        let trimmed = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trimmed.isEmpty ? nil : trimmed
        // Snapshot after commit so the card shows rendered pixels, not white.
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView, self.activeWebView === webView else { return }
            let configuration = WKSnapshotConfiguration()
            do {
                let image = try await webView.takeSnapshot(configuration: configuration)
                self.finishActive(with: TabPreviewResult(image: image, url: finalURL, title: title))
            } catch {
                self.finishActive(with: TabPreviewResult(image: nil, url: finalURL, title: title))
            }
        }
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError _: Error) {
        // Failed previews resolve empty; the grid falls back to synthesis.
        finishActive(with: TabPreviewResult(image: nil, url: nil, title: nil))
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError _: Error) {
        // Provisional failures never retry here; selection owns the live load.
        finishActive(with: TabPreviewResult(image: nil, url: nil, title: nil))
    }
}
