// Run from the project root with xcrun swift tests/fixtures/ios-in-app-browser.swift.
// Local documents only. A real WKContentRuleList exercises Safari's rule parser
// and selector matching. A third-party WKWebView need not install this list.
import AppKit
import WebKit

@MainActor final class BrowserFixture: NSObject, WKNavigationDelegate {
    let directory = "ios/VigilSocial/"
    let identifier = "vigil-test-" + UUID().uuidString
    var view: WKWebView?
    var loaded: CheckedContinuation<Void, Error>?

    func run() async throws {
        let store = WKContentRuleListStore.default()!
        let json = try String(contentsOfFile: directory + "VigilYouTubeShortsBlocker/blockerList.json", encoding: .utf8)
        let list = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)!
        let guardJS = try String(contentsOfFile: directory + "VigilYouTubeInteractionExtension/Resources/reddit-review-guard.js", encoding: .utf8)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(list)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 840), configuration: config)
        view = web
        web.navigationDelegate = self
        let post = "https://www.reddit.com/r/gardening/comments/abc123/kettle/"
        for url in [post, "https://old.reddit.com/search/", "https://reddit.com/", "https://kalshi.com/markets/reddit", "https://notreddit.com/", "https://x.com/home", "https://twitter.com/home"] {
            try await withCheckedThrowingContinuation { continuation in
                loaded = continuation
                web.loadHTMLString("""
                    <!doctype html><main><article id="ordinary">Gardening</article>
                    <article id="flagged"><span data-testid="sensitiveMedia">Placeholder</span></article></main>
                    """, baseURL: URL(string: url))
            }
            let reddit = ["www.reddit.com", "old.reddit.com", "reddit.com"].contains(URL(string: url)!.host)
            let sensitive = ["x.com", "twitter.com"].contains(URL(string: url)!.host)
            try await check("ordinary", visible: !reddit, url)
            try await check("flagged", visible: !reddit && !sensitive, url)
            if url == post {
                _ = try await web.evaluateJavaScript("""
                    globalThis.browser = {runtime: { getURL: p => 'safari-web-extension://fixture' + p,
                        sendMessage: () => new Promise(resolve => { globalThis.grant = resolve; }) }};
                    \(guardJS)
                    """)
                try await check("ordinary", visible: false, "pending review")
                _ = try await web.evaluateJavaScript("grant({ok:true})")
                try await check("ordinary", visible: true, "approved post")
                _ = try await web.evaluateJavaScript("dispatchEvent(new Event('pagehide'))")
                try await check("ordinary", visible: false, "revoked post")
            }
        }
        try await store.removeContentRuleList(forIdentifier: identifier)
        print("WebKit content blocker, review permission and ordinary pages passed.")
    }

    func check(_ id: String, visible: Bool, _ context: String) async throws {
        let actual = try await view!.evaluateJavaScript("document.getElementById('\(id)').getBoundingClientRect().height > 0")
        if (actual as? Bool) != visible {
            print("Unexpected visibility for \(id) on \(context): \(actual)")
            exit(1)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        do { try await BrowserFixture().run(); exit(0) }
        catch { print(error); exit(1) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("WebKit fixture timed out"); exit(1) }
    app.run()
}
