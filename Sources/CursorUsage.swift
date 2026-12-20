import AppKit
import WebKit

// The isolated WebKit integration test supplies an in-memory store and a local
// HTTP server. The shipped application only permits HTTPS and its own store.
#if !CURSOR_WEBKIT_TEST
private enum CursorBrowser {
    static let defaults = UserDefaults.standard
    static let store = WKWebsiteDataStore.default()
    static let origin = URL(string: "https://cursor.com")!

    static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        return config
    }

    static func present(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
#endif

/// Only WebKit handles sign-in. The dashboard is never scripted or inspected.
/// The second view can load just the usage JSON, with page scripts disabled.
final class CursorUsage: NSObject, NSWindowDelegate, WKNavigationDelegate {
    static let shared = CursorUsage()
    private let optIn = "cursorUsageConnected"
    private let summary = CursorBrowser.origin.appendingPathComponent("api/usage-summary")
    private var window: NSWindow?
    private var dashboard: WKWebView?
    private var hint: NSTextField?
    private var probe: WKWebView?
    private var callbacks: [(Data?) -> Void] = []
    private var clearing = false

    var connected: Bool { CursorBrowser.defaults.bool(forKey: optIn) }

    func connect(_ completion: @escaping (Data?) -> Void) {
        guard !clearing else { completion(nil); return }
        callbacks.append(completion)
        if let window {
            CursorBrowser.present(window)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 660, height: 400)
        w.title = L("ReTerm • Connect Cursor", "ReTerm • 连接 Cursor")
        w.delegate = self
        let button = NSButton(title: L("Check usage", "检查用量"), target: self, action: #selector(check))
        button.frame = NSRect(x: 758, y: 641, width: 150, height: 32)
        button.autoresizingMask = [.minXMargin, .minYMargin]
        let label = NSTextField(labelWithString: L("Sign in to Cursor, then click Check usage.", "请登录 Cursor，然后点击「检查用量」。"))
        label.frame = NSRect(x: 16, y: 646, width: 735, height: 20)
        label.autoresizingMask = [.width, .minYMargin]
        label.lineBreakMode = .byTruncatingTail
        let config = CursorBrowser.configuration()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 920, height: 634), configuration: config)
        view.autoresizingMask = [.width, .height]
        view.navigationDelegate = self
        w.contentView?.addSubview(button)
        w.contentView?.addSubview(label)
        w.contentView?.addSubview(view)
        window = w
        dashboard = view
        hint = label
        w.center()
        CursorBrowser.present(w)
        view.load(URLRequest(url: CursorBrowser.origin.appendingPathComponent("dashboard/spending")))
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, weak w] in
            if let w, self?.window === w { self?.finish(nil) }
        }
    }

    func refresh(_ completion: @escaping (Data?) -> Void) {
        guard connected, window == nil, !clearing else { completion(nil); return }
        callbacks.append(completion)
        check()
    }

    func cancelSignIn() {
        if window != nil { finish(nil) }
    }

    func disconnect() {
        CursorBrowser.defaults.removeObject(forKey: optIn)
        finish(nil)
    }

    @objc private func check() {
        guard probe == nil, window != nil || connected, !clearing else { return }
        hint?.stringValue = L("Checking Cursor usage…", "正在检查 Cursor 用量…")
        let config = CursorBrowser.configuration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        probe = view
        view.load(URLRequest(url: summary, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak view] in
            if let view { self?.failed(view) }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if webView === dashboard {
            // Some login flows use blank child frames. Keep the visible page on HTTPS.
            let blankFrame = action.targetFrame?.isMainFrame == false && url?.absoluteString == "about:blank"
            decisionHandler(url?.scheme == CursorBrowser.origin.scheme || blankFrame ? .allow : .cancel)
            return
        }
        let allow = webView === probe && action.targetFrame?.isMainFrame == true && url == summary
        decisionHandler(allow ? .allow : .cancel)
        if !allow { failed(webView) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if webView === dashboard {
            if response.isForMainFrame { window?.subtitle = response.response.url?.host ?? "" }
            decisionHandler(.allow)
            return
        }
        guard webView === probe, response.isForMainFrame,
              let http = response.response as? HTTPURLResponse, http.url == summary,
              http.statusCode == 200, http.mimeType == "application/json", http.expectedContentLength < 512_000 else {
            decisionHandler(.cancel)
            failed(webView)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === dashboard {
            if webView.url?.host == CursorBrowser.origin.host, webView.url?.path.hasPrefix("/dashboard") == true { check() }
            return
        }
        guard webView === probe, webView.url == summary else { return }
        webView.evaluateJavaScript("document.body.innerText", in: nil, in: .defaultClient) { [weak self, weak webView] result in
            guard let self, let webView, webView === self.probe else { return }
            guard webView.url == self.summary, case .success(let value) = result,
                  let json = value as? String, json.utf8.count < 512_000,
                  let data = json.data(using: .utf8), UsageParser.cursor(data) != nil else {
                self.failed(webView)
                return
            }
            self.finish(data)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed(webView) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed(webView) }

    private func failed(_ view: WKWebView) {
        if view === dashboard { finish(nil); return }
        guard view === probe else { return }
        guard window != nil else { finish(nil); return }
        stopProbe()
        hint?.stringValue = L("No usage yet. Finish signing in and try again, or close to cancel.",
                              "暂时无法读取用量。请登录后重试，或关闭窗口取消。")
    }

    private func stopProbe() {
        probe?.navigationDelegate = nil
        probe?.stopLoading()
        probe = nil
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        finish(nil)
    }

    private func finish(_ data: Data?) {
        stopProbe()
        dashboard?.navigationDelegate = nil
        dashboard?.stopLoading()
        dashboard = nil
        window?.delegate = nil
        window?.close()
        window = nil
        hint = nil
        if data != nil { CursorBrowser.defaults.set(true, forKey: optIn) }
        if !connected && !clearing {
            clearing = true
            CursorBrowser.store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                    modifiedSince: .distantPast) { self.clearing = false }
        }
        let pending = callbacks
        callbacks.removeAll()
        pending.forEach { $0(data) }
    }
}
