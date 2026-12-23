import SwiftUI
import WebKit
import ReadCore

struct SelectedQuote {
    let quote: String
    let at: Int
    let clear: @MainActor () -> Void
}

enum HighlightEvent {
    case selection(SelectedQuote?)
    case prompt(SelectedQuote?)
    case edit(Annotation)
}

typealias ReaderImageLoader = @MainActor (String) async throws -> Data

/// The app owns the navigation and controls. WebKit lays out only the article.
struct ArticleWebView: UIViewRepresentable {
    let document: ReaderDocument
    let loadImage: ReaderImageLoader?
    let summary: SummaryCard
    let onSummary: (() -> Void)?
    let revealSummary: Int
    let onHighlight: ((HighlightEvent) -> Void)?
    let highlights: [Annotation]
    let highlightRequest: Int
    let onFocusChange: (Bool) -> Void
    let onNext: (() -> Void)?

    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SelectionWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = []
        let controller = config.userContentController
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "readerSummary")
        controller.addUserScript(WKUserScript(source: SummaryCard.script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "readerSelection")
        controller.addUserScript(WKUserScript(source: HighlightScript.source, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        config.setURLSchemeHandler(context.coordinator, forURLScheme: ReaderDocument.assetScheme)

        let webView = SelectionWebView(frame: .zero, configuration: config)
        webView.lastRequest = highlightRequest
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
        let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.turn(_:)))
        swipe.direction = .left
        swipe.delegate = context.coordinator
        webView.addGestureRecognizer(swipe)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        webView.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: webView.centerYAnchor)
        ])
        context.coordinator.spinner = spinner
        return webView
    }

    func updateUIView(_ webView: SelectionWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        coordinator.onNext = onNext
        coordinator.onFocusChange = onFocusChange
        coordinator.loadImage = loadImage
        coordinator.onSummary = onSummary
        let changed = coordinator.summary != summary
        let reveal = coordinator.revealSummary != revealSummary
        coordinator.summary = summary
        coordinator.revealSummary = revealSummary
        webView.onHighlight = onHighlight
        if webView.lastRequest != highlightRequest {
            webView.lastRequest = highlightRequest
            webView.captureSelection()
        }
        // Saving an article or changing its read state must not reset scrolling.
        let marksChanged = coordinator.highlights != highlights
        coordinator.highlights = highlights
        guard coordinator.lastDocument != document else {
            if (changed || reveal) && coordinator.documentReady {
                coordinator.updateSummary(webView, reveal: reveal)
            }
            if marksChanged && !webView.isLoading { coordinator.paint(webView) }
            return
        }
        coordinator.documentReady = false
        coordinator.lastDocument = document
        coordinator.spinner?.startAnimating()
        webView.loadHTMLString(document.makeHTML(), baseURL: nil)
    }

    static func dismantleUIView(_ webView: SelectionWebView, coordinator: Coordinator) {
        coordinator.onSummary = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "readerSummary", contentWorld: .defaultClient)
        webView.onHighlight = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "readerSelection", contentWorld: .defaultClient)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.scrollView.delegate = nil
        coordinator.onFocusChange = nil
        coordinator.cancelAll()
    }

    @MainActor
    final class SelectionWebView: WKWebView {
        var onHighlight: ((HighlightEvent) -> Void)?
        var lastRequest = 0

        override func buildMenu(with builder: any UIMenuBuilder) {
            super.buildMenu(with: builder)
            guard builder.system == .context, onHighlight != nil else { return }
            let highlight = UIAction(title: String(localized: "Add note"), image: UIImage(systemName: "highlighter")) { [weak self] _ in
                self?.captureSelection()
            }
            builder.insertChild(UIMenu(options: .displayInline, children: [highlight]), atStartOfMenu: .root)
        }

        func selection(_ payload: [String: Any]) -> SelectedQuote? {
            guard let quote = payload["quote"] as? String, !quote.isEmpty,
                  let at = payload["at"] as? Int, at >= 0 else { return nil }
            return SelectedQuote(quote: quote, at: at) { [weak self] in
                self?.evaluateJavaScript("getSelection()?.removeAllRanges()", in: nil, in: .defaultClient, completionHandler: nil)
            }
        }

        func captureSelection() {
            evaluateJavaScript("window.readerHighlights?.selection()", in: nil, in: .defaultClient) { [weak self] result in
                guard let self else { return }
                let payload = (try? result.get()) as? [String: Any] ?? [:]
                self.onHighlight?(.prompt(self.selection(payload)))
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate, WKURLSchemeHandler, UIGestureRecognizerDelegate, WKScriptMessageHandler {
        var highlights: [Annotation] = []
        var onSummary: (() -> Void)?
        var summary: SummaryCard = .idle
        var revealSummary = 0
        var documentReady = false

        func updateSummary(_ webView: WKWebView, reveal: Bool) {
            webView.callAsyncJavaScript("window.readerSummary?.(payload, reveal)",
                arguments: ["payload": summary.payload, "reveal": reveal],
                in: nil, in: .defaultClient, completionHandler: nil)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let webView = message.webView as? SelectionWebView else { return }
            if message.name == "readerSummary" {
                switch message.body as? String {
                case "request": onSummary?()
                case "copy":
                    if case .ready(let text) = summary {
                        UIPasteboard.general.string = text.replacingOccurrences(of: "**", with: "")
                    }
                default: break
                }
                return
            }
            guard let payload = message.body as? [String: Any] else { return }
            if let id = payload["id"] as? String, let mark = highlights.first(where: { String($0.id) == id }) {
                webView.onHighlight?(.edit(mark))
            } else {
                webView.onHighlight?(.selection(webView.selection(payload)))
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            documentReady = true
            if summary != .idle { updateSummary(webView, reveal: false) }
            if !highlights.isEmpty { paint(webView) }
        }

        func paint(_ webView: WKWebView) {
            let marks: [[String: Any]] = highlights.map {
                ["id": String($0.id), "quote": $0.quote, "at": $0.at ?? 0, "hasNote": $0.note?.isEmpty == false]
            }
            webView.callAsyncJavaScript("window.readerHighlights?.paint(marks)", arguments: ["marks": marks],
                                        in: nil, in: .defaultClient, completionHandler: nil)
        }

        var onFocusChange: ((Bool) -> Void)?
        private var anchor: CGFloat = 0

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            anchor = max(0, scrollView.contentOffset.y)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView.isDragging || scrollView.isDecelerating else { return }
            let y = scrollView.contentOffset.y
            let limit = scrollView.contentSize.height - scrollView.bounds.height
            // Ignore bounce and the viewport resize as toolbars move.
            guard scrollView.zoomScale <= 1, y <= max(0, limit) else { return }
            if y <= 4 || anchor - y > 16 {
                onFocusChange?(false)
                anchor = max(0, y)
            } else if limit > 116 && y > 44 && y - anchor > 32 {
                onFocusChange?(true)
                anchor = y
            }
        }

        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            onFocusChange?(false)
        }

        weak var spinner: UIActivityIndicatorView?
        var onNext: (() -> Void)?

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            spinner?.stopAnimating()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = gestureRecognizer.view as? WKWebView, view.scrollView.zoomScale <= 1 else { return false }
            let x = touch.location(in: view).x
            // Leave the interactive navigation edges and horizontally scrolling content alone.
            guard x > 32, x < view.bounds.width - 32 else { return false }
            var child = touch.view
            while let current = child, current !== view {
                if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                child = current.superview
            }
            return true
        }

        @objc func turn(_ gesture: UISwipeGestureRecognizer) {
            onNext?()
        }

        var lastDocument: ReaderDocument?
        var openURL: OpenURLAction?
        var loadImage: ReaderImageLoader?
        private var requests: [ObjectIdentifier: Task<Void, Never>] = [:]

        func webView(
            _ webView: WKWebView,
            decidePolicyFor action: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            let url = action.request.url
            if action.navigationType == .other, action.targetFrame?.isMainFrame == true,
               url?.absoluteString == "about:blank" {
                return .allow
            }
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
               let external = ReaderDocument.externalURL(url) {
                openURL?(external)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            guard let url = urlSchemeTask.request.url,
                  let path = ReaderDocument.imagePath(url), let loadImage else {
                urlSchemeTask.didFailWithError(URLError(.unsupportedURL))
                return
            }
            let identifier = ObjectIdentifier(urlSchemeTask)
            requests[identifier] = Task { @MainActor [weak self] in
                do {
                    let bytes = try await loadImage(path)
                    guard bytes.count <= 10 * 1024 * 1024,
                          let mime = ReaderDocument.rasterMIME(bytes) else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    guard self?.requests.removeValue(forKey: identifier) != nil else { return }
                    let response = URLResponse(
                        url: url, mimeType: mime, expectedContentLength: bytes.count, textEncodingName: nil
                    )
                    urlSchemeTask.didReceive(response)
                    urlSchemeTask.didReceive(bytes)
                    urlSchemeTask.didFinish()
                } catch {
                    guard self?.requests.removeValue(forKey: identifier) != nil else { return }
                    urlSchemeTask.didFailWithError(URLError(.resourceUnavailable))
                }
            }
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
            requests.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
        }

        func cancelAll() {
            for task in requests.values { task.cancel() }
            requests.removeAll()
        }
    }
}
