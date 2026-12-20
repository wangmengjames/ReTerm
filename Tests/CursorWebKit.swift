// Build with -D CURSOR_WEBKIT_TEST and app sources except main.swift.
// WebKit renders both pages, with loopback-only HTTP, in-memory storage and no UI.
#if CURSOR_WEBKIT_TEST
import AppKit
import WebKit
import Network

enum CursorBrowser {
    static let suite = "ReTerm.CursorFixture." + UUID().uuidString
    static let defaults = UserDefaults(suiteName: suite)!
    static let store = WKWebsiteDataStore.nonPersistent()
    static var origin: URL { URL(string: "http://127.0.0.1:\(handler.server.port!.rawValue)")! }
    static let handler = CursorPages()
    static weak var window: NSWindow?

    static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        return config
    }

    static func present(_ w: NSWindow) { window = w }
}

final class CursorPages {
    enum Response { case signedOut, valid, invalid }
    var response = Response.signedOut
    var summaries = 0
    var dashboards = 0

    // WKURLSchemeHandler maps HTTP responses to URLResponse, losing status.
    // Loopback exercises the HTTP status and MIME checks in real WebKit.
    let server: NWListener
    init() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        server = try! NWListener(using: params)
        server.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                guard let self, let data, let request = String(data: data, encoding: .utf8),
                      let path = request.split(separator: " ").dropFirst().first else {
                    connection.cancel()
                    return
                }
                connection.send(content: self.reply(String(path)), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        server.start(queue: .main)
    }

    private func reply(_ path: String) -> Data {
        let mime: String
        let code: Int
        let body: String
        switch path {
        case "/dashboard/spending":
            dashboards += 1
            code = 200
            mime = "text/html"
            body = "<!doctype html><title>Fixture dashboard</title><p>Sign in</p>"
        case "/api/usage-summary":
            summaries += 1
            mime = "application/json"
            code = response == .signedOut ? 401 : 200
            switch response {
            case .signedOut: body = #"{"error":"sign in"}"#
            case .valid: body = #"{"membershipType":"free","individualUsage":{"plan":{"totalPercentUsed":37}}}"#
            case .invalid: body = #"{"membershipType":"pro","individualUsage":{"plan":{"totalPercentUsed":-1}}}"#
            }
        default: preconditionFailure("Unexpected fixture URL")
        }
        let status = code == 200 ? "200 OK" : "401 Unauthorized"
        let headers = ["HTTP/1.1 \(status)", "Content-Type: \(mime)", "Content-Length: \(body.utf8.count)",
                       "Cache-Control: no-store", "Connection: close", "", body]
        return Data(headers.joined(separator: "\r\n").utf8)
    }
}

@main
enum CursorWebKitTest {
    static func wait(for label: String, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(12)
        while !condition() {
            guard Date() < deadline else {
                print("Cursor fixture timed out at \(label)")
                exit(1)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
    }

    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Lang.override = .english
        let defaults = CursorBrowser.defaults
        defer { defaults.removePersistentDomain(forName: CursorBrowser.suite) }
        precondition(!CursorBrowser.store.isPersistent)
        let monitor = UsageMonitor(defaults: defaults)
        let pages = CursorBrowser.handler
        defer { pages.server.cancel() }
        wait(for: "loopback server") { (pages.server.port?.rawValue ?? 0) != 0 }
        let browser = CursorUsage.shared
        precondition(!browser.connected && !monitor.displayed.contains(.cursor))
        monitor.connectCursor()
        let controls = CursorBrowser.window!.contentView!.subviews
        let label = controls.compactMap { $0 as? NSTextField }.first!
        wait(for: "initial sign-in required") { label.stringValue.contains("No usage yet") }
        precondition(!browser.connected && monitor.current(.cursor) == nil && monitor.label(.cursor) == nil)
        precondition(pages.dashboards == 1 && pages.summaries > 0 && CursorBrowser.window?.isVisible == false)
        let firstCount = pages.summaries
        pages.response = .valid
        controls.compactMap { $0 as? NSButton }.first!.performClick(nil)
        wait(for: "manual dashboard check") { !monitor.busy.contains(.cursor) }
        precondition(browser.connected && monitor.current(.cursor)?.lowest?.percent == "63%")
        precondition(monitor.label(.cursor) == "Free")
        let success = monitor.lastSuccess[.cursor]
        pages.response = .invalid
        monitor.refresh(.cursor)
        wait(for: "failed refresh") { !monitor.busy.contains(.cursor) }
        precondition(monitor.status(.cursor) == .failed && monitor.label(.cursor) == nil)
        precondition(success != nil && monitor.lastSuccess[.cursor] == success)
        pages.response = .valid
        monitor.refresh(.cursor)
        wait(for: "retry") { !monitor.busy.contains(.cursor) }
        precondition(monitor.current(.cursor)?.lowest?.percent == "63%" && pages.summaries == firstCount + 3)
        monitor.disconnectCursor()
        monitor.refresh(.cursor)
        precondition(!monitor.displayed.contains(.cursor) && !browser.connected && monitor.lastSuccess[.cursor] == nil)
        precondition(monitor.current(.cursor) == nil && monitor.busy.isEmpty && pages.summaries == firstCount + 3)
        print("Cursor WebKit fixture passed · 401, login retry, valid JSON, invalid JSON, refresh, disconnect")
    }
}
#endif
