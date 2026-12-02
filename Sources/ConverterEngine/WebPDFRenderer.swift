import AppKit
import WebKit

/// Loads a web page off screen and "prints" it to a PDF with real A4 pages.
/// (WKWebView.createPDF would give one very long page.)
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {

    private var webView: WKWebView!
    private var window: NSWindow!
    private var loading: CheckedContinuation<Void, Error>?
    private var printing: CheckedContinuation<Bool, Never>?

    private let margin: CGFloat = 36
    private let timeout: UInt64 = 45

    /// - Returns: the page's title, if it has one.
    func render(_ url: URL, to output: URL) async throws -> String? {
        let frame = NSRect(origin: .zero, size: PaperSize.a4)
        let configuration = WKWebViewConfiguration()
        // Don't read or leave behind cookies.
        configuration.websiteDataStore = .nonPersistent()
        if #available(macOS 13.3, *) {
            configuration.preferences.shouldPrintBackgrounds = true
        }
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.navigationDelegate = self
        // Printing needs a window, but it is never shown.
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView

        try await load(url)
        // Gives late images and fonts a moment to appear.
        try await Task.sleep(nanoseconds: 700_000_000)

        guard await print(to: output), OutputFile.size(of: output) > 0 else {
            throw ConversionError.cannotWrite
        }
        return webView.title
    }

    /// The page's HTML as the browser sees it, after scripts have run, with links that
    /// still work when saved elsewhere.
    func html(_ url: URL) async throws -> (html: String, title: String?) {
        let frame = NSRect(origin: .zero, size: PaperSize.a4)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.navigationDelegate = self
        try await load(url)
        try await Task.sleep(nanoseconds: 700_000_000)
        guard var html = try await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String,
              !html.isEmpty else {
            throw ConversionError.pageFailed("The page was empty.")
        }
        let base = "<base href=\"\(Markdown.escape(webView.url?.absoluteString ?? url.absoluteString))\">"
        if let head = html.range(of: "<head>", options: .caseInsensitive) {
            html.insert(contentsOf: base, at: head.upperBound)
        } else {
            html = base + html
        }
        return ("<!DOCTYPE html>\n" + html, webView.title)
    }

    private func load(_ url: URL) async throws {
        let timer = Task { [weak self, timeout] in
            try await Task.sleep(nanoseconds: timeout * 1_000_000_000)
            self?.webView.stopLoading()
            self?.finishLoading(ConversionError.pageFailed("It took too long to load."))
        }
        defer { timer.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                loading = continuation
                if url.isFileURL {
                    // Lets the page load pictures and styles stored beside it.
                    webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                } else {
                    webView.load(URLRequest(url: url))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.webView.stopLoading()
                self?.finishLoading(CancellationError())
            }
        }
    }

    private func finishLoading(_ error: Error?) {
        guard let continuation = loading else { return }
        loading = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    private func print(to output: URL) async -> Bool {
        let info = NSPrintInfo(dictionary: [
            .jobDisposition: NSPrintInfo.JobDisposition.save,
            .jobSavingURL: output,
        ])
        info.paperSize = PaperSize.a4
        info.topMargin = margin
        info.bottomMargin = margin
        info.leftMargin = margin
        info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false

        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = webView.bounds

        return await withCheckedContinuation { continuation in
            printing = continuation
            // operation.run() produces blank pages with WKWebView, so run it this way.
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                               contextInfo: nil)
        }
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool,
                                            contextInfo: UnsafeMutableRawPointer?) {
        printing?.resume(returning: success)
        printing = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        navigationFailed(error)
    }

    private func navigationFailed(_ error: Error) {
        // "Cancelled" happens when a page redirects itself. The next load reports the result.
        if (error as? URLError)?.code == .cancelled { return }
        finishLoading(ConversionError.pageFailed(error.localizedDescription))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(ConversionError.pageFailed("It stopped responding."))
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // Don't turn a "page not found" screen into a PDF.
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse,
           http.statusCode >= 400 {
            decisionHandler(.cancel)
            finishLoading(ConversionError.pageFailed("The website replied with error \(http.statusCode)."))
        } else if response.isForMainFrame, !response.canShowMIMEType {
            decisionHandler(.cancel)
            finishLoading(ConversionError.pageFailed("That address is a download, not a web page."))
        } else {
            decisionHandler(.allow)
        }
    }
}
