import XCTest
import Combine
import JavaScriptCore
import UIKit
import SwiftUI
import WebKit
import AVFoundation
import Photos
@testable import VigilSocial

// Unsigned simulator fixtures cannot read the device Keychain. Keep fixture
// commitments isolated while production always defaults to persistent Keychain storage.
final class FixtureSocialCommitmentStorage: SocialCommitmentStorage {
    private var data: Data?
    func load() throws -> Data? { data }
    func save(_ data: Data) throws { self.data = data }
}

final class VigilSocialTests: XCTestCase {
    @MainActor
    func testServiceArtworkReusesDecodedThumbnailsWithinDisplayBudget() throws {
        // The standalone YouTube test host omits Snapchat/LinkedIn artwork.
        // Exercise all eight names with a bundle of full-size image fixtures.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).bundle")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "tech.caseline.vigil.artwork-fixture"],
                                           format: .xml, options: 0).write(to: directory.appendingPathComponent("Info.plist"))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let fallback = UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }
        for service in SocialService.allCases {
            let data = try Bundle.main.url(forResource: service.rawValue, withExtension: "png")
                .map { try Data(contentsOf: $0) } ?? fallback
            try data.write(to: directory.appendingPathComponent("\(service.rawValue).png"))
        }
        let bundle = try XCTUnwrap(Bundle(url: directory))
        var decodedBytes = 0
        for service in SocialService.allCases {
            let first = try XCTUnwrap(SocialServiceArtwork.image(for: service, scale: 3, bundle: bundle))
            XCTAssertTrue(first === SocialServiceArtwork.image(for: service, scale: 3, bundle: bundle))
            let bitmap = try XCTUnwrap(first.cgImage)
            XCTAssertLessThanOrEqual(max(bitmap.width, bitmap.height), 312)
            decodedBytes += bitmap.bytesPerRow * bitmap.height
        }
        XCTAssertLessThan(decodedBytes, 3 * 1024 * 1024)
    }

    @MainActor
    func testReusedSharedLedgerSessionHasNoCookieCredentialOrResponseCaches() {
        let configuration = YouTubeLimitsConnection.sharedSessionConfiguration()
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
    }

    @MainActor
    func testUnchangedPlaybackSamplesDoNotInvalidateViews() {
        let store = SocialWebViewStore(fixedService: .youtube, loadInitialPages: false)
        var notifications = 0
        let observation = store.objectWillChange.sink { notifications += 1 }
        for _ in 0..<100 { store.setYouTubeExternalPlaybackAvailable(false) }
        XCTAssertEqual(notifications, 0)
        store.setYouTubeExternalPlaybackAvailable(true)
        XCTAssertEqual(notifications, 1)
        for _ in 0..<100 { store.setYouTubeExternalPlaybackAvailable(true) }
        XCTAssertEqual(notifications, 1)
        store.setYouTubeExternalPlaybackAvailable(false)
        XCTAssertEqual(notifications, 2, "A revoked permission must still publish immediately")
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testServicesKeepTheirCanvasesWithoutHiddenCornerControls() async throws {
        let suite = "VigilCornerRegression.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false,
                                             commitmentStorage: FixtureSocialCommitmentStorage())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        defer { window.isHidden = true }

        func homeButton(in view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == "social-return-home" { return button }
            return view.subviews.lazy.compactMap { homeButton(in: $0) }.first
        }

        for service in SocialService.allCases {
            container.select(service)
            let store = container.store(for: service)
            let page = store.webView(for: service)
            // Measure the established service canvas without any launcher UI.
            let standalone = UIHostingController(rootView: RootView(store: store, isServiceVisible: false)
                .environment(\.scenePhase, .inactive))
            window.rootViewController = standalone
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(200))
            window.layoutIfNeeded()
            standalone.view.layoutIfNeeded()
            let originalCanvas = page.convert(page.bounds, to: window)
            XCTAssertGreaterThan(originalCanvas.height, 300)

            let combined = UIHostingController(rootView: SocialContainerView(container: container)
                .environment(\.scenePhase, .inactive))
            window.rootViewController = combined
            try await Task.sleep(for: .milliseconds(200))
            window.layoutIfNeeded()
            combined.view.layoutIfNeeded()
            let canvas = page.convert(page.bounds, to: window)
            XCTAssertEqual(canvas, originalCanvas, "\(service) must keep its full service viewport")
            XCTAssertNil(homeButton(in: combined.view), "There must be no target behind the status bar")
            XCTAssertFalse(window.gestureRecognizers?.contains(where: {
                ($0 as? UITapGestureRecognizer)?.numberOfTouchesRequired == 3
            }) == true, "The removed three-finger gesture must not intercept service interaction")

        }
    }

    @MainActor
    func testYouTubeHeaderKeepsShortDocumentViewportStable() async throws {
        try await verifyYouTubeViewportStability(scrollable: false)
    }

    @MainActor
    func testYouTubeTimerUpdatesRetainWebViewAndScrollPosition() async throws {
        try await verifyYouTubeViewportStability(scrollable: true)
    }

    @MainActor
    func testYouTubeAccessibleHeaderRetainsStableScrollableViewport() async throws {
        try await verifyYouTubeViewportStability(scrollable: true, dynamicType: .accessibility3)
    }

    @MainActor
    func testCachedServicesRetainStableViewportsWhileYouTubeScrolls() async throws {
        try await verifyYouTubeViewportStability(scrollable: true, cachedServices: [.facebook, .x, .tiktok, .reddit])
    }

    @MainActor
    private func verifyYouTubeViewportStability(scrollable: Bool, dynamicType: DynamicTypeSize = .large,
                                               cachedServices: [SocialService] = []) async throws {
        let suite = "VigilViewportRegression.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        container.select(.youtube)
        let store = container.store(for: .youtube), page = store.webView(for: .youtube)
        let cachedPages = cachedServices.map { service in
            let view = container.store(for: service).webView(for: service)
            view.loadHTMLString("<html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body><p>Benign scenery text</p></body></html>", baseURL: service.homeURL)
            return view
        }
        let host = UIHostingController(rootView: SocialContainerView(container: container).environment(\.scenePhase, .active).dynamicTypeSize(dynamicType))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.loadViewIfNeeded()
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(page.bounds.height, 300, "The regression requires a scene-backed, laid-out WebKit view")
        page.loadHTMLString("""
        <html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>
        body{margin:0}ytm-comment-renderer,ytm-comment-view-model{display:block;height:100px}
        #allowance{position:fixed;bottom:8px}
        </style></head><body><div id='thread-list'></div><aside id='allowance'>120 min left</aside></body></html>
        """, baseURL: URL(string: "https://m.youtube.com/watch?v=abcdefghijk"))
        try await waitForJavaScriptCondition("document.readyState==='complete'&&!!document.getElementById('thread-list')", in: page)
        // Only the isolated access probe is stubbed; all shipped page guards and
        // scripts remain installed. No network or protected user state is used.
        _ = try await page.callAsyncJavaScript("globalThis.fetch=async()=>({status:200,url:'https://m.youtube.com/robots.txt'});return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
        _ = try await page.callAsyncJavaScript("""
        const list=document.getElementById('thread-list');
        for(let i=0;i<count;i++){
          const row=document.createElement('ytm-comment-renderer');
          row.textContent='A benign scenery comment '+i; list.append(row);
        }
        return true;
        """, arguments: ["count": scrollable ? 100 : 0], in: nil, contentWorld: .page)
        try await Task.sleep(for: .seconds(2))
        _ = try await page.callAsyncJavaScript("""
        window.viewportRegression={resizes:0,ticks:0,comments:0,replies:0};
        visualViewport.addEventListener('resize',()=>viewportRegression.resizes++);
        if(scrollable)scrollTo(0,1200);
        return true;
        """, arguments: ["scrollable": scrollable], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(100))
        let before = page.scrollView.contentOffset
        let parent = try XCTUnwrap(page.superview)
        let originalFrame = page.frame
        let originalInsets = page.scrollView.adjustedContentInset
        let cachedFrames = cachedPages.map(\.frame)
        let cachedInsets = cachedPages.map { $0.scrollView.adjustedContentInset }
        for cached in cachedPages {
            _ = try await cached.evaluateJavaScript("window.cachedViewportResizes=0;visualViewport.addEventListener('resize',()=>window.cachedViewportResizes++);true")
        }
        let panelBottom = try await page.evaluateJavaScript("document.getElementById('allowance').getBoundingClientRect().bottom") as? Double
        if scrollable { XCTAssertGreaterThan(before.y, 1000, "Synthetic content must actually scroll") }
        // The active scene also runs the production one-second native clock.
        // Repeated publishes and appended comments/replies exercise hydration
        // without replacing the hosting root or manually changing contentSize.
        for index in 0..<30 {
            store.setSurface(SocialSurfaceState(route: "watch", refreshEligible: false, blocksRefresh: true), for: .youtube)
            container.objectWillChange.send()
            _ = try await page.callAsyncJavaScript("""
            const state=window.viewportRegression;
            if(index%5===0){state.ticks++;document.getElementById('allowance').textContent=(120-state.ticks)+' min left';}
            if(scrollable){
              const reply=index%2===0;
              const row=document.createElement(reply?'ytm-comment-view-model':'ytm-comment-renderer');
              row.textContent=reply?'A benign scenery reply':'Another scenery comment';
              document.getElementById('thread-list').append(row);
              if(reply)state.replies++;else state.comments++;
            }
            return true;
            """, arguments: ["index": index, "scrollable": scrollable], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(container.store(for: .youtube) === store)
            XCTAssertTrue(store.webView(for: .youtube) === page)
            XCTAssertTrue(page.superview === parent)
            XCTAssertEqual(page.frame, originalFrame)
            XCTAssertEqual(page.scrollView.adjustedContentInset, originalInsets)
            XCTAssertEqual(page.scrollView.contentOffset.y, before.y, accuracy: 1)
            for index in cachedPages.indices {
                XCTAssertEqual(cachedPages[index].frame, cachedFrames[index])
                XCTAssertEqual(cachedPages[index].scrollView.adjustedContentInset, cachedInsets[index])
            }
        }
        let measured = try await page.evaluateJavaScript("({...viewportRegression,height:innerHeight,scrollHeight:document.scrollingElement.scrollHeight,offset:scrollY,panel:document.getElementById('allowance').getBoundingClientRect().bottom})")
        let result = try XCTUnwrap(measured as? [String: Any])
        var cachedResizeCounts = [Int]()
        for cached in cachedPages {
            let count = try await cached.evaluateJavaScript("window.cachedViewportResizes") as? Int ?? Int.max
            cachedResizeCounts.append(count)
            XCTAssertLessThanOrEqual(count, 2, "A retained service must not drive repeated viewport rescans while hidden")
        }
        if !cachedPages.isEmpty { print("VIGIL_CACHED_VIEWPORT_REGRESSION \(cachedResizeCounts)") }
        print("VIGIL_VIEWPORT_REGRESSION scrollable=\(scrollable) \(result)")
        XCTAssertLessThanOrEqual(result["resizes"] as? Int ?? Int.max, 2, "A stable native frame must not generate a viewport resize loop")
        XCTAssertEqual(result["ticks"] as? Int, 6)
        XCTAssertEqual(result["panel"] as? Double, panelBottom)
        if scrollable {
            XCTAssertEqual(result["comments"] as? Int, 15)
            XCTAssertEqual(result["replies"] as? Int, 15)
            XCTAssertGreaterThan(result["scrollHeight"] as? Double ?? 0, 10_000)
            XCTAssertEqual(result["offset"] as? Double ?? 0, 1200, accuracy: 1)
        }
        // A genuine host resize still reaches WebKit instead of freezing a
        // cached viewport size. The persistent document and engine survive.
        window.frame.size.height = 744
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertLessThan(page.frame.height, originalFrame.height - 50)
        XCTAssertTrue(page.superview === parent)
        XCTAssertTrue(store.webView(for: .youtube) === page)
    }

    func testSharedVideoLinksKeepTimestampsAndRejectRestrictedRoutes() throws {
        for address in ["https://youtu.be/abcdefghijk?t=90", "https://www.youtube.com/live/abcdefghijk?t=90",
                        "https://www.youtube.com/watch?v=abcdefghijk&t=90"] {
            let link = try XCTUnwrap(SocialIncomingLink(XCTUnwrap(URL(string: address))))
            XCTAssertEqual(link.service, .youtube)
            XCTAssertEqual(link.destination.absoluteString, "https://m.youtube.com/watch?v=abcdefghijk&t=90")
            XCTAssertTrue(link.grantsExternalPlayback)
        }
        for address in ["https://www.youtube.com/shorts/abcdefghijk?v=abcdefghijk",
                        "https://www.snapchat.com/spotlight/123", "https://youtube.com.evil.example/watch?v=abcdefghijk",
                        "https://user:pass@www.instagram.com/p/abc", "http://www.youtube.com/watch?v=abcdefghijk"] {
            XCTAssertNil(SocialIncomingLink(try XCTUnwrap(URL(string: address))), address)
        }
    }

    func testSharedLinkHandoffPreservesDestinationAndDiscoveryRequirement() throws {
        var handoff = try XCTUnwrap(URLComponents(string: "vigilsocial://open"))
        handoff.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=abcdefghijk&t=30"),
                              URLQueryItem(name: "source", value: "discovery")]
        let link = try XCTUnwrap(SocialIncomingLink(XCTUnwrap(handoff.url)))
        XCTAssertFalse(link.grantsExternalPlayback)
        XCTAssertEqual(link.destination.absoluteString, "https://m.youtube.com/watch?v=abcdefghijk&t=30")
        handoff.queryItems = [URLQueryItem(name: "url", value: "vigilsocial://youtube")]
        XCTAssertNil(SocialIncomingLink(try XCTUnwrap(handoff.url)))
        handoff.queryItems = [URLQueryItem(name: "url", value: "https://www.instagram.com/p/abc?igsh=123")]
        let instagram = try XCTUnwrap(SocialIncomingLink(XCTUnwrap(handoff.url)))
        XCTAssertEqual(instagram.destination.absoluteString, "https://www.instagram.com/p/abc?igsh=123")
    }

    @MainActor
    func testSharedLinkReusesSignedInServiceEngine() throws {
        let container = SocialContainerStore(combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        let instagram = container.store(for: .instagram)
        let page = instagram.webView(for: .instagram)
        let youtube = container.store(for: .youtube)
        youtube.openSocialLink?(try XCTUnwrap(URL(string: "https://www.instagram.com/p/abc/")))
        XCTAssertEqual(container.selectedService, .instagram)
        XCTAssertTrue(container.store(for: .instagram) === instagram)
        XCTAssertTrue(instagram.webView(for: .instagram) === page)
        container.showHome()
        container.open(try XCTUnwrap(URL(string: "vigilsocial://open?url=https%3A%2F%2Fwww.youtube.com%2Fshorts%2Fabcdefghijk")))
        XCTAssertNil(container.selectedService)
    }

    func testAccessReceiptsPersistTransitionsAndFreshLaunchesWithoutPollingWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("vigil-social-access-linkedin.json")
        var receipt = SocialServiceAccessReceipt()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try receipt.write(confirmed: true, service: .linkedin, directory: directory, now: start)
        let initial = try Data(contentsOf: path)
        for poll in 1...12 {
            try receipt.write(confirmed: true, service: .linkedin, directory: directory,
                              now: start.addingTimeInterval(Double(poll * 5)))
        }
        XCTAssertEqual(try Data(contentsOf: path), initial)
        try receipt.write(confirmed: false, service: .linkedin, directory: directory,
                          now: start.addingTimeInterval(65))
        let denied = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        XCTAssertEqual(denied["accessConfirmed"] as? Bool, false)
        receipt.invalidate()
        let nextLaunch = start.addingTimeInterval(70)
        try receipt.write(confirmed: false, service: .linkedin, directory: directory, now: nextLaunch)
        let refreshed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        XCTAssertEqual(refreshed["checkedAt"] as? String, ISO8601DateFormatter().string(from: nextLaunch))
    }

    func testAccessReceiptRetriesAfterPersistenceFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var receipt = SocialServiceAccessReceipt()
        XCTAssertThrowsError(try receipt.write(confirmed: true, service: .linkedin, directory: directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try receipt.write(confirmed: true, service: .linkedin, directory: directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("vigil-social-access-linkedin.json").path))
    }

    @MainActor
    func testRepeatedSurfaceReportsDoNotPublishButStillRepairRefreshControls() {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        let surface = SocialSurfaceState(route: "profile", refreshEligible: true, blocksRefresh: false)
        var notifications = 0
        let observation = store.objectWillChange.sink { notifications += 1 }
        store.setSurface(surface, for: .instagram)
        XCTAssertEqual(notifications, 1)
        webView.scrollView.refreshControl?.isEnabled = false
        store.setSurface(surface, for: .instagram)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(webView.scrollView.refreshControl?.isEnabled, true)
        store.setSurface(.unknown, for: .instagram)
        XCTAssertEqual(notifications, 2)
        XCTAssertEqual(webView.scrollView.refreshControl?.isEnabled, false)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testInstagramReelViewerLocksNativeScrollingAndReleasesTheChat() {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        XCTAssertTrue(webView.scrollView.isScrollEnabled)

        store.setSurface(
            SocialSurfaceState(route: "reels", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertFalse(webView.scrollView.isScrollEnabled,
                       "The native WebView pan must be disabled on a full-screen Reel route.")

        store.setSurface(
            SocialSurfaceState(route: "modal", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertFalse(webView.scrollView.isScrollEnabled,
                       "A Reel comments modal must not re-enable the recommendation rail.")

        store.setSurface(
            SocialSurfaceState(route: "directThread", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertFalse(webView.scrollView.isScrollEnabled,
                       "Direct surface refreshes must not unlock a shared Reel still open in the thread.")

        store.setInstagramReelScrollLocked(false, in: webView)
        XCTAssertTrue(webView.scrollView.isScrollEnabled,
                      "The Reel guard's explicit close report restores native scrolling in the Direct thread.")

        store.setSurface(
            SocialSurfaceState(route: "reels", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        store.setSurface(
            SocialSurfaceState(route: "feed", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertTrue(webView.scrollView.isScrollEnabled,
                      "Navigating away from the Reel restores native scrolling.")

        store.setInstagramReelScrollLocked(true, in: webView)
        for route in ["feed", "unknown", "post", "modal", "directThread"] {
            store.setSurface(SocialSurfaceState(route: route, refreshEligible: false, blocksRefresh: true), for: .instagram)
            XCTAssertFalse(webView.scrollView.isScrollEnabled,
                           "An open shared viewer must survive an underlying \(route) surface report.")
        }
        store.setInstagramReelScrollLocked(false, in: webView)
        XCTAssertTrue(webView.scrollView.isScrollEnabled)
    }

    @MainActor
    func testInstagramNativePanGuardOwnsNestedScrollDecisionsAndPreservesControls() {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        guard let boundary = webView.gestureRecognizers?.compactMap({ $0 as? InstagramSharedItemPanGuard }).first else {
            return XCTFail("Every Instagram WebView needs a native pan boundary")
        }
        XCTAssertFalse(boundary.isEnabled)
        store.setInstagramReelScrollLocked(true, in: webView)
        let nested = UIScrollView(frame: webView.bounds)
        webView.scrollView.addSubview(nested)
        XCTAssertTrue(boundary.isEnabled)
        XCTAssertTrue(boundary.gestureRecognizer(boundary, shouldBeRequiredToFailBy: nested.panGestureRecognizer))
        XCTAssertTrue(boundary.canPrevent(nested.panGestureRecognizer))
        XCTAssertFalse(boundary.canBePrevented(by: nested.panGestureRecognizer))
        XCTAssertFalse(boundary.canPrevent(UITapGestureRecognizer()))
        XCTAssertFalse(boundary.canPrevent(UIPinchGestureRecognizer()))
        XCTAssertFalse(boundary.delaysTouchesBegan)
        XCTAssertFalse(boundary.delaysTouchesEnded)
        XCTAssertEqual(boundary.maximumNumberOfTouches, 1)
        boundary.scrollingRegions = [CGRect(x: 0, y: 0.6, width: 1, height: 0.4)]
        boundary.carouselRegions = [CGRect(x: 0, y: 0.1, width: 1, height: 0.4)]
        XCTAssertTrue(boundary.blocksPan(from: CGPoint(x: 100, y: 200), translation: CGPoint(x: 0, y: -100)))
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 200), translation: CGPoint(x: -100, y: 0)))
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 700), translation: CGPoint(x: 0, y: -100)))
        XCTAssertTrue(boundary.blocksPan(from: CGPoint(x: 100, y: 470), translation: CGPoint(x: -100, y: 0)))
        store.setInstagramReelScrollLocked(false, in: webView)
        XCTAssertFalse(boundary.isEnabled)
        XCTAssertTrue(boundary.scrollingRegions.isEmpty)
        XCTAssertTrue(boundary.carouselRegions.isEmpty)
    }

    @MainActor
    func testInstagramRecipientTouchYieldsBeforeKeyboardMovesThePicker() throws {
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let boundary = InstagramSharedItemPanGuard(in: page)
        boundary.isEnabled = true
        boundary.scrollingRegions = [CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        let touch = FixtureLocatedTouch()
        touch.point = CGPoint(x: 100, y: 700)
        XCTAssertFalse(boundary.gestureRecognizer(boundary, shouldReceive: touch),
                       "The recipient input must retain its touch before the pan threshold and keyboard animation")
        // The same touch has not ended. The keyboard raises the sheet and
        // shrinks the native canvas before a slight finger movement arrives.
        boundary.scrollingRegions = [CGRect(x: 0, y: 0.1, width: 1, height: 0.3)]
        page.frame.size.height = 500
        XCTAssertFalse(boundary.blocksCurrentTouch(translation: CGPoint(x: 1, y: -12)),
                       "Changed geometry must never turn the search press into a cancelling pan")
    }

    @MainActor
    func testInstagramBackgroundAndCarouselGesturesKeepTheirTouchDownBoundary() throws {
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let boundary = InstagramSharedItemPanGuard(in: page)
        boundary.isEnabled = true
        boundary.scrollingRegions = [CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        let touch = FixtureLocatedTouch()
        touch.point = CGPoint(x: 100, y: 200)
        XCTAssertTrue(boundary.gestureRecognizer(boundary, shouldReceive: touch))
        boundary.scrollingRegions = [CGRect(x: 0, y: 0.1, width: 1, height: 0.3)]
        XCTAssertTrue(boundary.blocksCurrentTouch(translation: CGPoint(x: 0, y: -40)),
                      "A picker moving over an existing Reel swipe must not authorize that swipe")
        let secondTouch = FixtureLocatedTouch()
        secondTouch.point = touch.point
        XCTAssertFalse(boundary.gestureRecognizer(boundary, shouldReceive: secondTouch))
        XCTAssertTrue(boundary.blocksCurrentTouch(translation: CGPoint(x: 0, y: -40)),
                      "A second touch in the picker must not release the original background swipe")
        boundary.reset()
        boundary.scrollingRegions = []
        boundary.carouselRegions = [CGRect(x: 0, y: 0.1, width: 1, height: 0.3)]
        XCTAssertTrue(boundary.gestureRecognizer(boundary, shouldReceive: touch))
        boundary.carouselRegions = []
        XCTAssertFalse(boundary.blocksCurrentTouch(translation: CGPoint(x: -40, y: 0)),
                       "The original post carousel keeps horizontal panning while its layout moves")
        XCTAssertTrue(boundary.blocksCurrentTouch(translation: CGPoint(x: 0, y: -40)), "Vertical carousel swipes stay contained")
        boundary.reset()
        XCTAssertTrue(boundary.gestureRecognizer(boundary, shouldReceive: touch))
        XCTAssertTrue(boundary.blocksCurrentTouch(translation: CGPoint(x: -40, y: 0)),
                      "The next gesture cannot reuse the previous carousel's permission")
    }

    func testInstagramNativeGestureRegionsRejectMalformedGeometry() {
        XCTAssertEqual(SocialWebViewStore.instagramGestureRegions([[0.0, 0.5, 1.0, 0.5]]), [CGRect(x: 0, y: 0.5, width: 1, height: 0.5)])
        XCTAssertEqual(SocialWebViewStore.instagramGestureRegions([[-0.5, 0.0, 1.0, 1.0]]), [CGRect(x: 0, y: 0, width: 0.5, height: 1)])
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions([[0.0, Double.nan, 1.0, 1.0]]).isEmpty)
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions([[0.0, 0.0, -1.0, 1.0]]).isEmpty)
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions([[0.0, 0.0, 1.0]]).isEmpty)
    }

    @MainActor
    func testInstagramNewTouchesKeepCSSCoordinatesAfterNativeKeyboardResize() throws {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false)
        let page = store.webView(for: .instagram)
        page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let boundary = try XCTUnwrap(page.gestureRecognizers?.compactMap { $0 as? InstagramSharedItemPanGuard }.first)
        store.setInstagramReelScrollLocked(true, in: page,
            scrollingRegions: [CGRect(x: 0, y: 300.0 / 844, width: 1, height: 60.0 / 844)],
            viewportSize: CGSize(width: 390, height: 844))
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 320), translation: CGPoint(x: 0, y: -30)))
        page.frame.size.height = 500
        store.setSurface(SocialSurfaceState(route: "modal", refreshEligible: false, blocksRefresh: true), for: .instagram)
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 320), translation: CGPoint(x: 0, y: -30)),
                       "A new touch in the same CSS-positioned input stays exempt after native height changes")
        XCTAssertTrue(boundary.blocksPan(from: CGPoint(x: 100, y: 200), translation: CGPoint(x: 0, y: -30)),
                      "Native height changes cannot move the input exception over an exposed Reel")
        let inputTouch = FixtureLocatedTouch()
        inputTouch.point = CGPoint(x: 100, y: 320)
        XCTAssertFalse(boundary.gestureRecognizer(boundary, shouldReceive: inputTouch))
        let backgroundTouch = FixtureLocatedTouch()
        backgroundTouch.point = CGPoint(x: 100, y: 200)
        XCTAssertTrue(boundary.gestureRecognizer(boundary, shouldReceive: backgroundTouch))
        XCTAssertTrue(boundary.blocksCurrentTouch(translation: CGPoint(x: 0, y: -30)))
        store.setInstagramReelScrollLocked(false, in: page)
        XCTAssertNil(boundary.viewportSize)
    }

    func testInstagramGestureViewportRejectsInvalidCoordinateSpaces() {
        XCTAssertEqual(SocialWebViewStore.instagramGestureViewport([390.0, 844.0]), CGSize(width: 390, height: 844))
        for value in [[0.0, 844.0], [390.0, Double.nan], [Double.infinity, 844.0], [390.0], [390.0, 20000.0]] {
            XCTAssertNil(SocialWebViewStore.instagramGestureViewport(value))
        }
        XCTAssertNil(SocialWebViewStore.instagramGestureViewport("390,844"))
    }

    @MainActor
    func testInstagramCommentsCanUseRootScrollingWhileBackgroundPansStayBlocked() {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let boundary = webView.gestureRecognizers?.compactMap { $0 as? InstagramSharedItemPanGuard }.first
        store.setInstagramReelScrollLocked(true, in: webView,
            scrollingRegions: [CGRect(x: 0, y: 0.5, width: 1, height: 0.5)])
        XCTAssertTrue(webView.scrollView.isScrollEnabled, "Comments must be able to use WebKit's root scroll recognizer")
        XCTAssertEqual(boundary?.isEnabled, true)
        XCTAssertEqual(boundary?.blocksPan(from: CGPoint(x: 100, y: 700), translation: CGPoint(x: 0, y: -100)), false)
        XCTAssertEqual(boundary?.blocksPan(from: CGPoint(x: 100, y: 200), translation: CGPoint(x: 0, y: -100)), true)
        for route in ["modal", "reels", "directThread"] {
            store.setSurface(SocialSurfaceState(route: route, refreshEligible: false, blocksRefresh: true), for: .instagram)
            XCTAssertTrue(webView.scrollView.isScrollEnabled, "A \(route) refresh cannot disable comments scrolling")
            XCTAssertEqual(boundary?.isEnabled, true)
        }
        store.setInstagramReelScrollLocked(true, in: webView)
        XCTAssertFalse(webView.scrollView.isScrollEnabled, "Closing comments restores the strict root lock")
        XCTAssertEqual(boundary?.blocksPan(from: CGPoint(x: 100, y: 700), translation: CGPoint(x: 0, y: -100)), true)
    }

    @MainActor
    func testInstagramNativeGestureStateReplaysAfterDocumentBinding() async throws {
        let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
        controller.add(bridge, name: "vigil")
        controller.addUserScript(WKUserScript(source: "window.__vigilDocumentID='native-gesture-fixture';" + DOMAdapters.instagramSingleReelGuard,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Native gesture bridge")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>
          <video style="width:390px;height:700px"></video></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 50_000_000)
        let initialCount = bridge.messages.filter { $0["type"] as? String == "reelScrollLock" }.count
        _ = try await webView.evaluateJavaScript("window.__vigilInstagramSharedItem.synchronizeNativeGestureGuard();window.__vigilInstagramSharedItem.synchronizeNativeGestureGuard();true;")
        try await Task.sleep(nanoseconds: 50_000_000)
        let replayed = bridge.messages.filter { $0["type"] as? String == "reelScrollLock" }
        XCTAssertEqual(replayed.count, initialCount + 2, "The host can recover an early lock message rejected before document binding")
        XCTAssertEqual(replayed.last?["locked"] as? Bool, true)
        XCTAssertEqual(replayed.last?["documentID"] as? String, "native-gesture-fixture")
        _ = try await webView.evaluateJavaScript(#"""
          document.body.insertAdjacentHTML('beforeend','<section data-vigil-instagram-comments-sheet="true" style="position:fixed;left:0;top:500px;width:390px;height:300px;overflow:auto"><div style="height:1500px">Comments</div></section>');true;
          """#)
        try await Task.sleep(nanoseconds: 50_000_000)
        let message = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        XCTAssertEqual(message?["locked"] as? Bool, true)
        XCTAssertEqual(SocialWebViewStore.instagramGestureRegions(message?["scrollingRegions"]).count, 1,
                       "Only the comments rectangle yields native panning; the underlying Reel stays locked")
        _ = try await webView.evaluateJavaScript(#"""
          document.querySelector('[data-vigil-instagram-comments-sheet]').style.top='200px';
          Object.defineProperty(window,'visualViewport',{configurable:true,value:{width:innerWidth,height:300,offsetTop:0,offsetLeft:0}});
          window.__vigilInstagramSharedItem.synchronizeNativeGestureGuard();true;
          """#)
        try await Task.sleep(nanoseconds: 50_000_000)
        let keyboardMessage = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        let keyboardRegion = try XCTUnwrap(SocialWebViewStore.instagramGestureRegions(keyboardMessage?["scrollingRegions"]).first)
        XCTAssertEqual(keyboardRegion.minY, 200.0 / 844.0, accuracy: 0.01,
                       "A shorter visual viewport must not stretch comments exceptions over the native view")
        webView.navigationDelegate = nil
        controller.removeScriptMessageHandler(forName: "vigil")
    }

    @MainActor
    func testInstagramCommentsWithoutTextareaKeepScrollingAndExternalCloseControl() async throws {
        let webView = try await instagramRepairFixture(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
          html,body{margin:0}body{min-height:2000px}#viewer{position:fixed;inset:0}video{width:390px;height:320px}
          #comments{position:absolute;bottom:0;width:390px;height:360px}
          #list{height:240px;overflow-y:auto}#rows{height:1500px}
          #close{position:fixed;top:330px;right:8px}
          </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});window.commentMoves=0;window.closes=0;</script>
          </head><body><div role="dialog" id="viewer"><video id="video"></video>
          <section id="comments"><h2>Comments</h2><div id="list" role="list"><div id="rows">Comments list</div></div>
          <div role="textbox" contenteditable="true">Add a comment</div></section>
          <button id="close" aria-label="Close comments">Close</button>
          <button id="next" aria-label="Next reel">Next</button></div>
          <script>
          document.getElementById('list').onpointermove=()=>window.commentMoves++;
          document.getElementById('close').onpointerup=()=>{window.closes++;document.getElementById('comments').hidden=true;};
          </script></body></html>
          """#, path: "/reel/Shared123/")
        try await waitForJavaScriptCondition("document.getElementById('comments').dataset.vigilInstagramCommentsSheet === 'true'", in: webView)
        let state = try await webView.evaluateJavaScript(#"""
          (()=>{
            const fire=(target,type,y)=>{const event=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:y});target.dispatchEvent(event);return event.defaultPrevented;};
            const comments=document.getElementById('list');
            fire(comments,'pointerdown',650);const commentsBlocked=fire(comments,'pointermove',500);fire(comments,'pointerup',500);
            const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
            const video=document.getElementById('video');fire(video,'pointerdown',200);const reelBlocked=fire(video,'pointermove',50);fire(video,'pointerup',50);
            fire(comments,'pointerdown',650);fire(comments,'pointerup',650);
            document.scrollingElement.scrollTop=120;document.dispatchEvent(new Event('scroll'));
            const backgroundStayedLocked=document.scrollingElement.scrollTop===0;
            let commentsPanAllowed=true;
            for(let node=comments;node;node=node.parentElement){
              const action=getComputedStyle(node).touchAction;
              if(action!=='auto'&&!action.includes('pan-y')&&!action.includes('manipulation'))commentsPanAllowed=false;
            }
            const listScrolls=getComputedStyle(document.getElementById('list')).overflowY==='auto';
            const close=document.getElementById('close');fire(close,'pointerdown',350);fire(close,'pointerup',350);
            fire(video,'pointerdown',200);document.dispatchEvent(new Event('scroll'));fire(video,'pointerup',200);
            return {commentsWork:!commentsBlocked&&window.commentMoves===1,reelBlocked,nextBlocked:next.defaultPrevented,
              backgroundStayedLocked,commentsPanAllowed,listScrolls,backgroundRestored:document.scrollingElement.scrollTop===0,
              closed:window.closes===1&&document.getElementById('comments').hidden,
              visible:getComputedStyle(video).visibility==='visible'};
          })()
          """#) as? [String: Bool]
        for key in ["commentsWork", "commentsPanAllowed", "listScrolls", "backgroundStayedLocked", "backgroundRestored", "reelBlocked", "nextBlocked", "closed", "visible"] {
            XCTAssertEqual(state?[key], true, key)
        }
    }

    @MainActor
    func testInstagramPlainCommentsHeadersOverrideSiteTouchLocksAndKeepAccessibleClose() async throws {
        for heading in ["<h2>Comments</h2>", "<div><span>Comments</span></div>"] {
            let webView = try await instagramRepairFixture("""
              <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
              html,body{margin:0;height:100%;touch-action:none}
              #viewer{position:fixed;inset:0;touch-action:pan-x}video{width:390px;height:700px}
              #comments{position:absolute;bottom:0;width:390px;height:400px}
              #list{height:270px;overflow-y:auto}#rows{height:1800px}
              </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});window.closes=0;window.moves=0;window.presses=0;</script>
              </head><body><div role="dialog" id="viewer"><video id="media" src="/original.mp4"></video>
              <button aria-label="Comments">Comments</button>
              <section id="comments">\(heading)<div id="list"><div id="rows">Comments list</div></div>
              <div role="textbox" contenteditable="true">Add a comment</div></section>
              <span id="close-label" hidden>Close comments</span><button id="close" aria-labelledby="close-label">×</button>
              <button id="next" aria-label="Next reel">Next</button></div>
              <script>
              document.getElementById('close').onpointerup=()=>{window.closes++;document.getElementById('comments').remove();};
              document.getElementById('list').onpointermove=()=>window.moves++;
              document.getElementById('media').onpointerdown=()=>window.presses++;
              </script></body></html>
              """, path: "/reel/Shared123/")
            let state = try await webView.evaluateJavaScript(#"""
              (()=>{
                const fire=(target,type,y)=>{const event=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:y});target.dispatchEvent(event);return event.defaultPrevented;};
                const comments=document.getElementById('comments'),list=document.getElementById('list');
                const marked=comments.dataset.vigilInstagramCommentsSheet==='true';
                let touchPath=true;
                for(let node=list;node;node=node.parentElement){
                  const action=getComputedStyle(node).touchAction;
                  if(action!=='auto'&&!action.includes('pan-y')&&!action.includes('manipulation'))touchPath=false;
                }
                fire(list,'pointerdown',650);const commentsMove=fire(list,'pointermove',500);fire(list,'pointerup',500);
                const media=document.getElementById('media');
                fire(media,'pointerdown',200);const backgroundBlocked=fire(media,'pointermove',50);fire(media,'pointerup',50);
                const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
                history.pushState({},'','/reel/Other456/');
                const close=document.getElementById('close');fire(close,'pointerdown',300);fire(close,'pointerup',300);
                return {marked,touchPath,commentsMove:!commentsMove&&window.moves===1,
                  narrow:!document.getElementById('viewer').hasAttribute('data-vigil-instagram-comments-sheet'),
                  backgroundBlocked:backgroundBlocked&&window.presses===0,nextBlocked:next.defaultPrevented,
                  routeContained:location.pathname==='/reel/Shared123/',closed:window.closes===1};
              })()
              """#) as? [String: Bool]
            for key in ["marked", "touchPath", "commentsMove", "narrow", "backgroundBlocked", "nextBlocked", "routeContained", "closed"] {
                XCTAssertEqual(state?[key], true, "\(heading): \(key)")
            }
        }
    }

    @MainActor
    func testInstagramAnonymousCommentsPortalKeepsScrollAndDismissal() async throws {
        let webView = try await instagramRepairFixture(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
          html,body{margin:0;height:100%}#viewer{position:fixed;inset:0}video{width:390px;height:700px}
          #comments{position:fixed;bottom:0;width:390px;height:400px;background:white}
          #rows{height:1600px}#list{height:270px;overflow-y:auto}
          </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});window.moves=0;window.closes=0;</script>
          </head><body><div role="dialog" id="viewer"><video id="media" src="/original.mp4"></video>
          <button id="open-comments" aria-label="Comments">Comments</button>
          <button id="next" aria-label="Next reel">Next</button><button id="close" aria-label="Close comments">Close</button></div>
          <section id="comments" hidden><h2>Comments</h2><div id="list"><div id="rows">Comment rows</div></div>
          <textarea placeholder="Add a comment…"></textarea></section>
          <article id="caption"><h2>Comments</h2><textarea placeholder="Add a comment…"></textarea></article>
          <script>
          document.getElementById('open-comments').onclick=()=>document.getElementById('comments').hidden=false;
          document.getElementById('list').onpointermove=()=>window.moves++;
          document.getElementById('close').onpointerup=()=>{window.closes++;document.getElementById('comments').remove();};
          </script></body></html>
          """#, path: "/reel/Shared123/")
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer { fixtureWindow.isHidden = true }
        func evaluate(_ script: String, stage: String) async throws -> Any? {
            do { return try await evaluateJavaScriptWithCompletion(script, in: webView) }
            catch { throw NSError(domain: "CommentsPortalFixture", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "\(stage): \(error)"]) }
        }
        _ = try await evaluate("document.getElementById('comments').hidden=false;document.body.append(document.createElement('i'));true;", stage: "unrequested reveal")
        try await Task.sleep(nanoseconds: 50_000_000)
        let unrequested = try await evaluate("document.getElementById('comments').hasAttribute('data-vigil-instagram-comments-sheet')", stage: "unrequested check") as? Bool
        XCTAssertEqual(unrequested, false, "Anonymous markup needs an explicit Comments activation before becoming a pan exception")
        _ = try await evaluate("document.getElementById('comments').hidden=true;true;", stage: "reset drawer")
        _ = try await evaluate("document.getElementById('open-comments').click();true;", stage: "Comments activation")
        try await waitForJavaScriptCondition("document.getElementById('comments').dataset.vigilInstagramCommentsSheet === 'true'", in: webView)
        let state = try await evaluate(#"""
          (()=>{
            const fire=(target,type,y)=>{const event=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:y});target.dispatchEvent(event);return event.defaultPrevented;};
            const sheet=document.getElementById('comments'),list=document.getElementById('list');
            const marked=sheet.dataset.vigilInstagramCommentsSheet==='true';
            fire(list,'pointerdown',650);const scrolling=fire(list,'pointermove',500);fire(list,'pointerup',500);
            const media=document.getElementById('media');fire(media,'pointerdown',200);const background=fire(media,'pointermove',50);fire(media,'pointerup',50);
            const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
            const close=document.getElementById('close');fire(close,'pointerdown',300);fire(close,'pointerup',300);
            return {marked,scrolling:!scrolling&&window.moves===1,background,nextBlocked:next.defaultPrevented,
              closed:window.closes===1,captionExcluded:!document.getElementById('caption').hasAttribute('data-vigil-instagram-comments-sheet'),
              viewerExcluded:!document.getElementById('viewer').hasAttribute('data-vigil-instagram-comments-sheet')};
          })()
          """#, stage: "comments interaction") as? [String: Bool]
        for key in ["marked", "scrolling", "background", "nextBlocked", "closed", "captionExcluded", "viewerExcluded"] {
            XCTAssertEqual(state?[key], true, key)
        }
    }

    @MainActor
    func testInstagramCommentsNativeRegionRefreshesAfterPortalFade() async throws {
        let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
        controller.add(bridge, name: "vigil")
        controller.addUserScript(WKUserScript(source: "window.__vigilDocumentID='comments-fade';" + DOMAdapters.instagramSingleReelGuard,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer { fixtureWindow.isHidden = true; controller.removeScriptMessageHandler(forName: "vigil") }
        let loaded = expectation(description: "Comments opening animation")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
          html,body{margin:0;height:100%}video{width:390px;height:700px}
          #portal{position:fixed;inset:0;opacity:0;transition:opacity 120ms linear}
          #comments{position:absolute;bottom:0;width:390px;height:360px;background:white}
          </style></head><body><video src="/original.mp4"></video><div id="portal">
          <section id="comments" data-vigil-instagram-comments-sheet="true"><div style="height:1500px">Comments</div></section>
          </div></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions(bridge.messages.last?["scrollingRegions"]).isEmpty)
        _ = try await webView.evaluateJavaScript("document.getElementById('portal').style.opacity='1';true;")
        try await Task.sleep(nanoseconds: 450_000_000)
        let opened = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        XCTAssertEqual(SocialWebViewStore.instagramGestureRegions(opened?["scrollingRegions"]).count, 1,
                       "A fade changes presentation without another DOM mutation; native scrolling must be refreshed at completion")
        XCTAssertEqual(opened?["locked"] as? Bool, true)
        _ = try await webView.evaluateJavaScript("document.getElementById('portal').style.opacity='0';true;")
        try await Task.sleep(nanoseconds: 450_000_000)
        let closed = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions(closed?["scrollingRegions"]).isEmpty,
                      "A retained invisible portal must lose its native scrolling exception after fading out")
        XCTAssertEqual(closed?["locked"] as? Bool, true)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramTransformedCommentsDrawerPreservesLayoutHandleAndFullScroll() async throws {
        for dialogAttributes in ["", "role='dialog' aria-label='Comments'"] {
            let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
            controller.add(bridge, name: "vigil")
            controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(for: .instagram,
                unclassifiedMediaPolicy: .conceal, audioEnabled: true, contentSafetyEnabled: false),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.script(for: .instagram,
                audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            configuration.websiteDataStore = .nonPersistent()
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let fixtureWindow = UIWindow(frame: webView.frame)
            fixtureWindow.rootViewController = UIViewController()
            fixtureWindow.rootViewController?.view.addSubview(webView)
            fixtureWindow.makeKeyAndVisible()
            defer { fixtureWindow.isHidden = true; controller.removeScriptMessageHandler(forName: "vigil") }
            let loaded = expectation(description: "Transformed Instagram comments drawer")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString("""
              <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
              html,body{margin:0;height:100%;background:#122334;color:white;font:16px -apple-system}
              #viewer{position:fixed;inset:0}video{display:block;width:390px;height:700px;background:#234455}
              #portal{position:fixed;inset:0;pointer-events:none;background:rgba(0,0,0,.4)}
              #drawer{position:absolute;top:220px;left:0;width:390px;height:624px;transform:translate3d(0,0,0);
                background:#202225;border-radius:18px 18px 0 0;display:flex;flex-direction:column;overflow:hidden;pointer-events:auto}
              #drawer[hidden]{display:none}
              #handle{height:36px;flex:none;touch-action:none;display:grid;place-items:center}
              #handle i{width:44px;height:4px;background:#50545a;border-radius:4px}
              #content{flex:1;min-height:0;display:flex;flex-direction:column;overflow:hidden}
              h2{margin:0;height:44px;flex:none;font-size:18px;text-align:center}
              #list{flex:1;min-height:0;overflow-y:auto;overscroll-behavior:contain}
              #list>div{height:90px;box-sizing:border-box;padding:12px;border-top:1px solid #50545a}
              textarea{height:42px;box-sizing:border-box;flex:none;background:#30343a;color:white}
              </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});</script></head><body>
              <div id="viewer" role="dialog"><video id="media" src="/original.mp4"></video>
              <button id="open-comments" aria-label="Comments">Comments</button><button id="next" aria-label="Next reel">Next</button>
              <div id="portal"><section id="drawer" \(dialogAttributes) hidden><div id="handle"><i></i></div>
              <div id="content"><h2 id="heading">Comments</h2><div id="list">\((1...12).map { "<div id='row-\($0)'>Comment \($0)</div>" }.joined())</div>
              <textarea placeholder="Add a comment…"></textarea></div></section></div></div>
              <script>
              window.closes=0;window.starts=0;
              window.geometry=()=>{
                const ids=['drawer','handle','heading','content','list'];
                return Object.fromEntries(ids.map(id=>{const node=document.getElementById(id),box=node.getBoundingClientRect();
                  return [id,{top:box.top,height:box.height,width:box.width,overflow:getComputedStyle(node).overflowY,transform:getComputedStyle(node).transform}];}));
              };
              document.getElementById('open-comments').onclick=()=>{document.getElementById('drawer').hidden=false;window.baseline=geometry();};
              const handle=document.getElementById('handle');
              handle.onpointerdown=event=>{window.dragStart=event.clientY;window.starts++;};
              handle.onpointermove=event=>{if(window.dragStart!=null)document.getElementById('drawer').style.transform='translate3d(0,'+(event.clientY-window.dragStart)+'px,0)';};
              handle.onpointerup=event=>{
                if(window.dragStart==null)return;
                const dy=event.clientY-window.dragStart,drawer=document.getElementById('drawer');
                if(dy>=150){window.closes++;drawer.hidden=true;}
                else if(dy<0){drawer.style.top=(220+dy)+'px';drawer.style.height=(624-dy)+'px';drawer.style.transform='translate3d(0,0,0)';}
                window.dragStart=null;
              };
              </script></body></html>
              """, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
            await fulfillment(of: [loaded], timeout: 5)
            _ = try await evaluateJavaScriptWithCompletion("document.getElementById('open-comments').click();true;", in: webView)
            try await waitForJavaScriptCondition("document.querySelector('[data-vigil-instagram-comments-sheet]') !== null", in: webView)
            let state = try await evaluateJavaScriptWithCompletion(#"""
              (()=>{
                const now=geometry(),same=(id,key)=>Math.abs(now[id][key]-baseline[id][key])<1;
                const list=document.getElementById('list');list.scrollTop=999999;
                const last=document.getElementById('row-12').getBoundingClientRect();
                return {layout:['drawer','handle','heading','content','list'].every(id=>['top','height','width'].every(key=>same(id,key))),
                  transform:now.drawer.transform===baseline.drawer.transform,
                  scrollContract:now.drawer.overflow===baseline.drawer.overflow&&now.content.overflow===baseline.content.overflow&&now.list.overflow==='auto',
                  entireDrawer:document.getElementById('drawer').dataset.vigilInstagramCommentsSheet==='true',
                  noNestedSheet:!document.getElementById('content').hasAttribute('data-vigil-instagram-comments-sheet'),
                  handleTouch:getComputedStyle(document.getElementById('handle')).touchAction==='none',
                  lastComment:Math.abs(last.bottom-list.getBoundingClientRect().bottom)<2,
                  gripY:(document.getElementById('handle').getBoundingClientRect().top+18)/innerHeight};
              })()
              """#, in: webView) as? [String: Any]
            for key in ["layout", "transform", "scrollContract", "entireDrawer", "noNestedSheet", "handleTouch", "lastComment"] {
                XCTAssertEqual(state?[key] as? Bool, true, "\(dialogAttributes): \(key)")
            }
            let gripY = try XCTUnwrap(state?["gripY"] as? Double)
            try await Task.sleep(nanoseconds: 50_000_000)
            let regions = SocialWebViewStore.instagramGestureRegions(bridge.messages.last { $0["type"] as? String == "reelScrollLock" }?["scrollingRegions"])
            XCTAssertTrue(regions.contains { $0.contains(CGPoint(x: 0.5, y: gripY)) }, "The top handle must be inside the native pan exception")
            XCTAssertFalse(regions.contains { $0.contains(CGPoint(x: 0.5, y: 0.12)) }, "The exposed Reel stays outside that exception")
            let expanded = try await evaluateJavaScriptWithCompletion(#"""
              (()=>{
                const handle=document.getElementById('handle');
                for(const [type,y] of [['pointerdown',240],['pointermove',20],['pointerup',20]]){
                  handle.dispatchEvent(new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:190,clientY:y}));
                }
                const now=geometry(),list=document.getElementById('list');
                list.insertAdjacentHTML('beforeend','<div id="row-13">Newly loaded comment</div>');list.scrollTop=999999;
                return now.drawer.top===0&&now.drawer.height===844&&now.list.height>baseline.list.height
                  &&Math.abs(document.getElementById('row-13').getBoundingClientRect().bottom-list.getBoundingClientRect().bottom)<2;
              })()
              """#, in: webView) as? Bool
            XCTAssertEqual(expanded, true, "A top-handle drag can expand the drawer to full height and reach newly loaded comments")
            try await Task.sleep(nanoseconds: 50_000_000)
            let expandedRegions = SocialWebViewStore.instagramGestureRegions(bridge.messages.last { $0["type"] as? String == "reelScrollLock" }?["scrollingRegions"])
            XCTAssertTrue(expandedRegions.contains { $0.contains(CGPoint(x: 0.5, y: 18.0 / 844)) },
                          "The opaque expanded drawer retains its top-handle exception after comments load")
            let gestures = try await evaluateJavaScriptWithCompletion(#"""
              (()=>{
                const fire=(target,type,y)=>{const event=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:190,clientY:y});target.dispatchEvent(event);return event.defaultPrevented;};
                const media=document.getElementById('media');fire(media,'pointerdown',20);const blocked=fire(media,'pointermove',0);fire(media,'pointerup',0);
                const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
                const handle=document.getElementById('handle');fire(handle,'pointerdown',18);fire(handle,'pointermove',218);fire(handle,'pointerup',218);
                return {background:blocked,next:next.defaultPrevented,closed:window.starts===2&&window.closes===1&&document.getElementById('drawer').hidden};
              })()
              """#, in: webView) as? [String: Bool]
            for key in ["background", "next", "closed"] { XCTAssertEqual(gestures?[key], true, key) }
            try await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertTrue(SocialWebViewStore.instagramGestureRegions(bridge.messages.last { $0["type"] as? String == "reelScrollLock" }?["scrollingRegions"]).isEmpty)
            webView.navigationDelegate = nil
        }
    }

    @MainActor
    func testInstagramSharedViewerContainsCaptionPullsWithoutChangingPlayerLayout() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.instagramSingleReelGuard,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Shared viewer scroll boundaries")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
          body{margin:0}#stack{height:780px;overflow-y:scroll;scroll-snap-type:y mandatory}
          article{height:780px;scroll-snap-align:start}video{display:block;width:390px;height:600px}
          #caption,button{height:80px}#comments{position:fixed;top:400px;height:300px;width:390px;overflow-y:auto}
          </style></head><body><main id="stack"><article>Prefetch</article><article>
          <video id="player"></video><div id="caption">Sent item caption</div><button id="like">Like</button>
          </article><article>Recommendation</article></main></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/reel/Sent123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let state = try await webView.evaluateJavaScript(#"""
          (() => {
            const stack=document.getElementById('stack'), player=document.getElementById('player');
            stack.scrollTop=780;
            const start=stack.scrollTop, height=player.getBoundingClientRect().height;
            let presses=0, taps=0, pauses=0, siteMoves=0;
            player.pause=()=>pauses++;
            player.addEventListener('pointerdown',()=>presses++);
            player.addEventListener('click',()=>taps++);
            const move=(target,delta)=>{
              target.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,clientX:100,clientY:600}));
              const event=new PointerEvent('pointermove',{bubbles:true,cancelable:true,clientX:100,clientY:600+delta});
              target.dispatchEvent(event);
              target.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,clientX:100,clientY:600+delta}));
              return event.defaultPrevented;
            };
            const targets=[player,document.getElementById('caption'),document.getElementById('like')];
            targets.forEach(target=>target.addEventListener('pointermove',()=>siteMoves++));
            const styles=targets.every(node=>getComputedStyle(node).touchAction==='pinch-zoom');
            const contained=targets.every(target=>[1,-1,300,-300].every(delta=>move(target,delta)===(Math.abs(delta)>6)))&&siteMoves===0;
            stack.scrollTop=1400;stack.dispatchEvent(new Event('scroll'));
            player.src='blob:https://www.instagram.com/remounted-player';
            player.dispatchEvent(new Event('loadedmetadata'));player.click();
            document.body.insertAdjacentHTML('beforeend','<section id="comments" data-vigil-instagram-comments-sheet="true"><div style="height:1500px">Comments</div></section>');
            const comments=document.getElementById('comments');comments.scrollTop=200;
            const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});comments.dispatchEvent(wheel);
            const result={styles,contained,start,restored:stack.scrollTop===start,
              layout:getComputedStyle(stack).overflowY==='scroll'&&getComputedStyle(stack).scrollSnapType==='y mandatory'
                &&player.getBoundingClientRect().height===height,
              playback:getComputedStyle(player).visibility==='visible'&&pauses===0&&taps===1&&presses===0,
              comments:!wheel.defaultPrevented&&comments.scrollTop===200&&getComputedStyle(comments).touchAction==='auto',
              background:getComputedStyle(document.getElementById('caption')).touchAction==='pinch-zoom'};
            history.pushState({},'','/direct/t/123/');
            result.closed=!document.documentElement.hasAttribute('data-vigil-single-reel')
              &&getComputedStyle(document.getElementById('caption')).touchAction==='auto';
            return result;
          })()
          """#) as? [String: Any]
        XCTAssertEqual(state?["start"] as? Int, 780)
        for key in ["styles", "contained", "restored", "layout", "playback", "comments", "background", "closed"] {
            XCTAssertEqual(state?[key] as? Bool, true, key)
        }
        webView.navigationDelegate = nil
    }

    @MainActor
    func testCombinedContainerKeepsEightIndependentEnginesAndPages() throws {
        let suite = "VigilSocial.expanded-container.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        XCTAssertNil(container.selectedService)
        XCTAssertTrue(container.stores.isEmpty, "The picker must not load eight websites in the background")
        for service in SocialService.allCases {
            container.select(service)
            XCTAssertEqual(container.selectedService, service)
            XCTAssertEqual(container.store(for: service).fixedService, service)
        }
        XCTAssertEqual(container.stores.count, 8)
        let engines = Dictionary(uniqueKeysWithValues: SocialService.allCases.map { ($0, container.store(for: $0)) })
        let pages = Dictionary(uniqueKeysWithValues: SocialService.allCases.map { ($0, container.store(for: $0).webView(for: $0)) })
        for service in SocialService.allCases {
            container.showHome()
            container.select(service)
            XCTAssertTrue(container.store(for: service) === engines[service])
            XCTAssertTrue(container.store(for: service).webView(for: service) === pages[service])
        }
        let instagram = container.store(for: .instagram)
        let page = instagram.webView(for: .instagram)
        container.showHome()
        XCTAssertNil(container.selectedService)
        container.open(try XCTUnwrap(URL(string: "vigilsocial://instagram")))
        XCTAssertTrue(container.store(for: .instagram) === instagram)
        XCTAssertTrue(container.store(for: .instagram).webView(for: .instagram) === page)
        XCTAssertFalse(page === container.store(for: .youtube).webView(for: .youtube))
        XCTAssertEqual(page.configuration.websiteDataStore.identifier, nil)
        let identifiers = SocialService.allCases.filter { $0 != .instagram }.compactMap {
            container.store(for: $0).webView(for: $0).configuration.websiteDataStore.identifier
        }
        XCTAssertEqual(Set(identifiers).count, 7)
    }

    @MainActor
    func testCombinedLauncherRejectsRestrictedAndUnrelatedURLs() throws {
        let container = SocialContainerStore(combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        for address in ["https://example.com/", "https://www.linkedin.com/video/", "https://www.youtube.com/shorts/abcdefghijk"] {
            container.open(try XCTUnwrap(URL(string: address)))
            XCTAssertNil(container.selectedService, address)
        }
        for service in SocialService.allCases {
            container.open(try XCTUnwrap(URL(string: "vigilsocial://\(service.rawValue)")))
            XCTAssertEqual(container.selectedService, service)
        }
        container.open(try XCTUnwrap(URL(string: "vigilsocial://home")))
        XCTAssertNil(container.selectedService)
    }

    @MainActor
    func testNativeLauncherRetainsColdRequestsAndExistingServiceSessions() throws {
        let suite = "VigilNativeLauncher.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let launcher = SocialLauncherShortcut()
        launcher.open(.youtube)
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false,
                                             commitmentStorage: FixtureSocialCommitmentStorage())
        launcher.consumeService(in: container)
        XCTAssertEqual(container.selectedService, .youtube)
        XCTAssertNil(launcher.pendingService)
        let youtube = container.store(for: .youtube)
        let page = youtube.webView(for: .youtube)
        for service in SocialService.allCases {
            launcher.open(service)
            launcher.consumeService(in: container)
            XCTAssertEqual(container.selectedService, service)
            XCTAssertNil(launcher.pendingService)
        }
        launcher.open(.youtube)
        launcher.consumeService(in: container)
        XCTAssertTrue(container.store(for: .youtube) === youtube)
        XCTAssertTrue(youtube.webView(for: .youtube) === page)
    }

    @MainActor
    func testNativeLauncherCannotBypassCommitmentsOrFixedServiceScope() throws {
        let suite = "VigilNativeLauncherRestrictions.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let launcher = SocialLauncherShortcut()
        let combined = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false,
                                            commitmentStorage: FixtureSocialCommitmentStorage())
        XCTAssertTrue(combined.preferences.beginSocialLock(instagramOnly: false, until: nil))
        for service in SocialService.allCases {
            launcher.open(service)
            launcher.consumeService(in: combined)
            XCTAssertNil(combined.selectedService)
            XCTAssertNil(launcher.pendingService)
        }
        XCTAssertTrue(combined.stores.isEmpty)
        let fixed = SocialContainerStore(defaults: defaults, combined: false, loadInitialPages: false,
                                         commitmentStorage: FixtureSocialCommitmentStorage())
        let other = try XCTUnwrap(SocialService.allCases.first { $0 != fixed.initialService })
        launcher.open(other)
        launcher.consumeService(in: fixed)
        XCTAssertEqual(fixed.selectedService, fixed.initialService)
        XCTAssertNil(fixed.stores[other])
    }

    @MainActor
    func testAppsShortcutReturnsToLauncherAndPreservesServiceSessions() throws {
        let suite = "VigilShortcutRegression.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false,
                                             commitmentStorage: FixtureSocialCommitmentStorage())
        let shortcut = SocialLauncherShortcut()
        let apps = UIApplicationShortcutItem(type: SocialLauncherShortcut.type, localizedTitle: "Apps")
        let unknown = UIApplicationShortcutItem(type: "unrelated", localizedTitle: "Unknown")
        XCTAssertFalse(shortcut.handle(unknown))
        XCTAssertFalse(shortcut.pending)
        // A request received before a view exists must survive until it subscribes.
        XCTAssertTrue(shortcut.handle(apps))
        XCTAssertTrue(shortcut.pending)
        shortcut.consume(in: container)
        XCTAssertNil(container.selectedService)
        XCTAssertFalse(shortcut.pending)
        for service in SocialService.allCases {
            container.select(service)
            let store = container.store(for: service)
            let page = store.webView(for: service)
            XCTAssertTrue(shortcut.handle(apps))
            shortcut.consume(in: container)
            XCTAssertNil(container.selectedService)
            XCTAssertFalse(shortcut.pending)
            XCTAssertTrue(container.store(for: service) === store)
            XCTAssertTrue(container.store(for: service).webView(for: service) === page)
        }
    }

    @MainActor
    func testContainerAccessCheckFailsClosedAndCannotBeForgedByPageScripts() async throws {
        let store = SocialWebViewStore(fixedService: .linkedin, loadInitialPages: false)
        let view = store.webView(for: .linkedin)
        let loaded = expectation(description: "Policy probe fixture")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        view.navigationDelegate = delegate
        view.loadHTMLString("<html><body>Sign in</body></html>", baseURL: SocialService.linkedin.homeURL)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await view.callAsyncJavaScript("globalThis.fetch = async () => { throw new Error('blocked'); }; return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
        _ = try await view.evaluateJavaScript("globalThis.fetch = async () => ({status:200,url:'https://www.linkedin.com/robots.txt'}); true;")
        let denied = await store.confirmServiceAccess()
        XCTAssertFalse(denied, "A page must not forge the system-policy check")
        XCTAssertNil(store.connectionIssue, "A denied policy probe must not appear offline on a connected device")
        _ = try await view.callAsyncJavaScript("globalThis.fetch = async () => { throw new TypeError('Load failed'); }; return true;",
                                               arguments: [:], in: nil, contentWorld: .defaultClient)
        let unreachable = await store.confirmServiceAccess()
        XCTAssertFalse(unreachable, "A connection failure still denies access")
        XCTAssertEqual(store.connectionIssue, .unreachable)
        _ = try await view.callAsyncJavaScript("globalThis.fetch = async () => ({status:405,url:'https://www.linkedin.com/robots.txt'}); return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
        let permitted = await store.confirmServiceAccess()
        XCTAssertTrue(permitted, "A server declining HEAD must not strand the sign-in form")
        XCTAssertNil(store.connectionIssue)
        _ = try await view.callAsyncJavaScript("""
            globalThis.fetch = async () => ({type:'opaqueredirect',status:0,url:''});
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let redirected = await store.confirmServiceAccess()
        XCTAssertFalse(redirected)
        XCTAssertNil(store.connectionIssue, "A redirect is a rejection, even though Fetch conceals its destination")
    }

    @MainActor
    func testOfflineReloadRecoversPermittedDestinationsWithoutReplayingRestrictedRoutesOrTickets() async throws {
        let cases: [(SocialService, String, URL)] = [
            (.linkedin, "https://www.linkedin.com/messaging/thread/example/", URL(string: "https://www.linkedin.com/messaging/thread/example/")!),
            (.youtube, "https://m.youtube.com/shorts/example", SocialService.youtube.homeURL),
            (.snapchat, "https://www.snapchat.com/web/?ticket=consumed-fixture", SnapchatWebCompatibility.loginURL)
        ]
        for (service, attempted, expected) in cases {
            let store = SocialWebViewStore(fixedService: service, loadInitialPages: false,
                                          websiteDataStore: .nonPersistent())
            let view = store.webView(for: service)
            XCTAssertNil(view.url)
            store.webView(view, didFailProvisionalNavigation: nil,
                          withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                                             userInfo: [NSURLErrorFailingURLErrorKey: URL(string: attempted)!]))
            XCTAssertEqual(store.connectionIssue, .offline)
            let allowed = await store.confirmServiceAccess()
            XCTAssertFalse(allowed, "An offline page cannot produce an access receipt")
            XCTAssertFalse(store.serviceAccessIsSettling)

            store.accessRestriction = { true }
            store.reloadAfterConnectionFailure()
            XCTAssertFalse(view.isLoading)
            XCTAssertEqual(store.connectionIssue, .offline)

            store.accessRestriction = { false }
            let reloaded = expectation(description: "Offline reload for \(service)")
            let retry = RoutePolicyNavigationDelegate(expectedHost: expected.host!, expectedPath: expected.path,
                                                       expectation: reloaded)
            view.navigationDelegate = retry
            store.reloadAfterConnectionFailure()
            await fulfillment(of: [reloaded], timeout: 5)
            XCTAssertEqual(retry.matchedURL, expected)
        }
    }

    func testTikTokLaunchUsesFirstPartyAuthenticationAndKeepsForYouBlocked() {
        XCTAssertTrue(SocialService.tiktok.usesUnmodifiedAuthenticationDocument(TikTokWebCompatibility.loginURL))
        XCTAssertFalse(SocialService.tiktok.isRestrictedSurface(TikTokWebCompatibility.loginURL))
        let redirect = URLComponents(url: TikTokWebCompatibility.loginURL, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "redirect_url" }?.value
        XCTAssertEqual(redirect, SocialService.tiktok.homeURL.absoluteString)
        XCTAssertTrue(SocialService.tiktok.isRestrictedSurface(URL(string: "https://www.tiktok.com/foryou")!))
        XCTAssertTrue(SocialService.tiktok.isRestrictedSurface(URL(string: "https://www.tiktok.com/")!))
    }

    @MainActor
    func testXBrowserCompatibilityKeepsSafariHandoffsUnavailable() {
        let store = SocialWebViewStore(fixedService: .x, loadInitialPages: false)
        XCTAssertEqual(store.webView(for: .x).configuration.applicationNameForUserAgent,
                       XWebCompatibility.safariApplicationNameSuffix)
        XCTAssertFalse(SocialService.x.allowsNavigation(to: URL(string: "x-safari-https://redirect.x.com/messages")!))
        XCTAssertFalse(SocialService.x.allowsNavigation(to: URL(string: "https://example.com/")!))
        XCTAssertTrue(SocialService.x.isRestrictedSurface(URL(string: "https://x.com/home")!))
    }

    func testXMessagingRedirectSupportsExactNewSignInPathAndKeepsFeedsBlocked() throws {
        let login = try XCTUnwrap(URL(string: "https://x.com/i/jf/onboarding/web?redirect_after_login=%2Fi%2Fchat&mode=login"))
        XCTAssertTrue(SocialService.x.usesUnmodifiedAuthenticationDocument(login))
        XCTAssertFalse(SocialService.x.isRestrictedSurface(login))
        XCTAssertTrue(SocialService.x.focusedRoutePolicy?.isAuthentication(login) == true)
        XCTAssertFalse(SocialService.x.isRestrictedSurface(URL(string: "https://x.com/i/chat")!))
        for address in ["https://x.com/", "https://x.com/home", "https://x.com/explore",
                        "https://x.com/i/jf/onboarding/other", "https://x.com/i/jf/onboarding/web/feed",
                        "https://x.com/i/videos", "https://x.com/i/immersive"] {
            XCTAssertTrue(SocialService.x.isRestrictedSurface(URL(string: address)!), address)
        }
        for address in ["http://x.com/i/jf/onboarding/web", "https://x.com.evil.example/i/jf/onboarding/web"] {
            XCTAssertFalse(SocialService.x.usesUnmodifiedAuthenticationDocument(URL(string: address)!), address)
        }
    }

    @MainActor
    func testLaunchHandoffConcealsPickerUntilURLSelectionOrDirectLaunchSettles() throws {
        let suite = "VigilLaunchHandoff.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = SocialContainerStore(defaults: defaults, combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        XCTAssertTrue(container.isResolvingLaunch)
        XCTAssertNil(container.selectedService)
        container.open(URL(string: "vigilsocial://youtube")!)
        XCTAssertEqual(container.selectedService, .youtube)
        XCTAssertFalse(container.isResolvingLaunch)
        container.showHome()
        container.beginLaunchHandoff()
        XCTAssertTrue(container.isResolvingLaunch)
        container.open(URL(string: "vigilsocial://x")!)
        XCTAssertEqual(container.selectedService, .x)
        XCTAssertFalse(container.isResolvingLaunch)
        container.showHome()
        container.beginLaunchHandoff()
        container.finishLaunchHandoff()
        XCTAssertNil(container.selectedService)
        XCTAssertFalse(container.isResolvingLaunch)
    }

    @MainActor
    func testAccessProbeFallsBackToExactDocumentWithoutAcceptingRedirects() async throws {
        for service in [SocialService.youtube, .x] {
            let store = SocialWebViewStore(fixedService: service, loadInitialPages: false)
            let view = store.webView(for: service)
            let loaded = expectation(description: "Access fallback fixture \(service)")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            view.navigationDelegate = delegate
            view.loadHTMLString("<html><body>Sign in</body></html>", baseURL: service.homeURL)
            await fulfillment(of: [loaded], timeout: 5)
            _ = try await view.callAsyncJavaScript("""
                globalThis.probeMethods = [];
                globalThis.cancelledProbeBodies = 0;
                globalThis.fetch = async (url, options) => {
                    probeMethods.push(options.method);
                    if (options.method === 'HEAD') throw new Error('HEAD unavailable');
                    return {status: 200, url, body: {cancel: async () => { cancelledProbeBodies++; }}};
                };
                return true;
                """, arguments: [:], in: nil, contentWorld: .defaultClient)
            let allowed = await store.confirmServiceAccess()
            XCTAssertTrue(allowed, "A failed robots check must not strand a permitted document")
            let methods = try await view.callAsyncJavaScript("return probeMethods;", arguments: [:], in: nil, contentWorld: .defaultClient)
            XCTAssertEqual(methods as? [String], ["HEAD", "GET"])
            let cancelled = try await view.callAsyncJavaScript("return cancelledProbeBodies;", arguments: [:], in: nil, contentWorld: .defaultClient)
            XCTAssertEqual(cancelled as? Int, 1, "Stop the fallback page body after checking its response headers")
            _ = try await view.callAsyncJavaScript("globalThis.fetch = async () => ({status:200,url:'https://blocked.example/'}); return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
            let redirected = await store.confirmServiceAccess()
            XCTAssertFalse(redirected)
            store.accessRestriction = { true }
            _ = try await view.callAsyncJavaScript("globalThis.fetch = async url => ({status:200,url}); return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
            let restricted = await store.confirmServiceAccess()
            XCTAssertFalse(restricted, "The fallback must not override routines or permanent restrictions")
            withExtendedLifetime(delegate) {}
        }
    }

    @MainActor
    func testNavigationInvalidatesInFlightPolicyProbe() async throws {
        let store = SocialWebViewStore(fixedService: .x, loadInitialPages: false)
        let view = store.webView(for: .x)
        let loaded = expectation(description: "Navigation race fixture")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        view.navigationDelegate = delegate
        view.loadHTMLString("<html><body>Sign in</body></html>", baseURL: SocialService.x.homeURL)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await view.callAsyncJavaScript("""
            globalThis.fetch = async url => {
                history.replaceState(null, '', '/settings');
                return {status:200,url};
            };
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess()
        XCTAssertFalse(allowed, "A result for the previous URL must not unlock a new page")
        XCTAssertTrue(store.serviceAccessIsSettling)
        withExtendedLifetime(delegate) {}
    }

    @MainActor
    private static var retainedCompanionValidationFixtures: [(UIWindow, WKWebView)] = []

    @MainActor
    private static var retainedYouTubeMiniplayerFixtures: [(UIWindow, WKWebView)] = []

    // The simulator's native media/gesture bridge can fail during immediate
    // teardown after real video playback. Keep these three fixtures alive for
    // the test process, as with the existing miniplayer fixtures above.
    @MainActor
    private static var retainedInstagramReferenceFixtures: [(UIWindow, SocialWebViewStore)] = []

    func testInstagramSharedReelNativeNavigation() throws {
        let source = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/AbC123/"))
        for path in ["/reel/other/", "/reel/abc123/", "/creator/reel/other/", "/reels/Other/", "/reels/", "/p/Other456/"] {
            XCTAssertTrue(InstagramSingleReelPolicy.blocksNavigation(from: source, to: URL(string: "https://www.instagram.com\(path)")!), path)
        }
        for path in ["/reel/AbC123/?utm_source=share", "/creator/reel/AbC123/", "/reels/AbC123/", "/p/AbC123/", "/creator/p/AbC123/", "/direct/t/123/", "/creator/", "/"] {
            XCTAssertFalse(InstagramSingleReelPolicy.blocksNavigation(from: source, to: URL(string: "https://www.instagram.com\(path)")!), path)
        }
        XCTAssertFalse(InstagramSingleReelPolicy.blocksNavigation(from: URL(string: "https://www.instagram.com/direct/t/123/"), to: source))
        let sharedPost = URL(string: "https://www.instagram.com/p/AbC123/")!
        XCTAssertTrue(InstagramSingleReelPolicy.blocksNavigation(from: sharedPost, to: URL(string: "https://www.instagram.com/reel/Other456/")!))
        XCTAssertTrue(InstagramSingleReelPolicy.blocksNavigation(from: sharedPost, to: URL(string: "https://www.instagram.com/p/Other456/")!))
        XCTAssertFalse(InstagramSingleReelPolicy.blocksNavigation(from: sharedPost, to: sharedPost))
        XCTAssertFalse(InstagramSingleReelPolicy.blocksNavigation(from: sharedPost, to: URL(string: "https://www.instagram.com/creator/reel/AbC123/")!))
        let story = URL(string: "https://www.instagram.com/stories/stranger/123/")!
        XCTAssertTrue(InstagramSingleReelPolicy.blocksNavigation(from: story, to: URL(string: "https://www.instagram.com/stories/stranger/456/")!, sharedStory: story))
        XCTAssertFalse(InstagramSingleReelPolicy.blocksNavigation(from: story, to: URL(string: "https://www.instagram.com/stories/stranger/456/")!))
    }

    @MainActor
    func testInstagramSentPhotosAndStoriesStayWithinSharedItem() async throws {
        for kind in ["post", "story", "direct-story"] {
            let storyURL = URL(string: "https://www.instagram.com/stories/stranger/123/")!
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
                for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false,
                sharedContentURL: kind == "story" ? storyURL : nil),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .instagram),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let loaded = expectation(description: "Sent \(kind) fixture")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            let post = kind == "post"
            let initialURL = post ? URL(string: "https://www.instagram.com/p/Dump123/")!
                : kind == "story" ? storyURL : URL(string: "https://www.instagram.com/direct/t/123/")!
            let body = (post ? #"""
                <main id="stack"><article id="item" data-vigil-instagram-home-relationship="other">
                  <a href="/p/Dump123/">Sent post</a><div id="carousel">
                    <img id="media" src="https://www.instagram.com/one.jpg"><video src="https://www.instagram.com/clip.mp4"></video><img src="https://www.instagram.com/two.jpg">
                  </div><button id="next" aria-label="Next photo" onclick="window.advances++">Next photo</button>
                </article><article><a href="/p/Other/">Other</a><img id="other" src="https://www.instagram.com/other.jpg"></article></main>
                """# : #"""
                <div id="item" role="dialog"><a href="/stranger/"><img alt="stranger's profile picture" style="width:30px;height:30px" src="https://www.instagram.com/avatar.jpg"></a>
                <img id="media" src="https://www.instagram.com/story.jpg">
                <button id="next" aria-label="Next story" onclick="window.advances++">Next</button></div>
                """#).replacingOccurrences(
                    of: #"https://www\.instagram\.com/[a-z]+\.(?:jpg|mp4)"#,
                    with: "data:image/svg+xml,%3Csvg%20xmlns='http://www.w3.org/2000/svg'%20width='390'%20height='600'%3E%3C/svg%3E",
                    options: .regularExpression)
            let encodedBody = String(data: try JSONEncoder().encode(body), encoding: .utf8)!
            webView.loadHTMLString("""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                body{margin:0}article{width:390px;height:700px}img,video{display:block;width:390px;height:600px}
                #stack{height:700px;overflow-y:scroll}#carousel{display:flex;width:390px;overflow-x:auto}#carousel :is(img,video){flex:none}
                </style><script>
                window.advances=0;
                window.fetch=async()=>({ok:true,json:async()=>({user:{username:'viewer',friendship_status:{following:false,followed_by:false}}})});
                </script></head><body>\(kind == "direct-story" ? "<a id='share' href='/stories/stranger/123/'>Sent story</a>" : body)
                <script>if(document.getElementById('share'))document.getElementById('share').onclick=event=>{
                    event.preventDefault();history.pushState({},'','/stories/stranger/123/');
                    document.body.insertAdjacentHTML('beforeend',\(encodedBody));document.getElementById('share').remove();};</script>
                </body></html>
                """, baseURL: initialURL)
            await fulfillment(of: [loaded], timeout: 5)
            if kind == "direct-story" { _ = try await webView.evaluateJavaScript("document.getElementById('share').click()") }
            try await Task.sleep(nanoseconds: 200_000_000)
            let state = try await webView.evaluateJavaScript(#"""
                (()=>{
                  const media=document.getElementById('media');
                  const swipe=(x,y)=>{media.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,pointerType:'touch',clientX:100,clientY:300}));
                    const move=new PointerEvent('pointermove',{bubbles:true,cancelable:true,pointerType:'touch',clientX:x,clientY:y});
                    media.dispatchEvent(move);media.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerType:'touch'}));return move.defaultPrevented;};
                  document.getElementById('next').click();
                  const isPost=location.pathname.startsWith('/p/');
                  const path=location.pathname;
                  history.pushState({},'',isPost?'/p/Other/':'/stories/stranger/456/');
                  const result={visible:getComputedStyle(media).visibility==='visible'&&getComputedStyle(document.getElementById('item')).display!=='none',
                    vertical:swipe(100,100),horizontal:swipe(300,300),advances:window.advances,
                    contained:location.pathname===path,storyGate:document.documentElement.dataset.vigilInstagramStoryGate||'',
                    otherHidden:!isPost||getComputedStyle(document.getElementById('other')).visibility==='hidden'};
                  if(!isPost){media.src='https://www.instagram.com/another-story.jpg';media.dispatchEvent(new Event('load'));
                    result.replacementHidden=getComputedStyle(media).visibility==='hidden';}
                  else result.replacementHidden=true;
                  return result;
                })()
                """#) as? [String: Any]
            for key in ["visible", "vertical", "contained", "otherHidden", "replacementHidden"] {
                XCTAssertEqual(state?[key] as? Bool, true, "\(kind): \(key)")
            }
            XCTAssertEqual(state?["horizontal"] as? Bool, !post, kind)
            XCTAssertEqual(state?["advances"] as? Int, post ? 1 : 0, kind)
            XCTAssertEqual(state?["storyGate"] as? String, "", kind)
            webView.navigationDelegate = nil
        }
    }

    @MainActor
    func testInstagramSharedViewerAliasesAndAnonymousPortals() async throws {
        for path in ["/reels/Sent123/", "/direct/t/123/"] {
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
                for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .instagram),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let loaded = expectation(description: "Anonymous viewer \(path)")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(#"""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                body{margin:0}#portal{position:fixed;inset:0;overflow-y:auto}.card{height:700px}
                video,#other{display:block;width:390px;height:600px}
                </style></head><body><a id="share" href="/reel/Sent123/" onclick="event.preventDefault()">Sent item</a><main id="portal">
                <div class="card"><a href="/reel/Sent123/">Sent</a><video id="media" src="https://www.instagram.com/sent.mp4"></video></div>
                <div class="card"><img id="other" src="https://www.instagram.com/recommendation.jpg"></div>
                <button id="next"><svg aria-label="Next reel"></svg></button></main></body></html>
                """#, baseURL: URL(string: "https://www.instagram.com\(path)")!)
            await fulfillment(of: [loaded], timeout: 5)
            if path.hasPrefix("/direct/") {
                // The viewer must open from this share. Existing fullscreen
                // panels belong to the retained conversation and are excluded.
                _ = try await webView.evaluateJavaScript("""
                    const portal = document.getElementById('portal');
                    portal.remove();
                    const share = document.getElementById('share');
                    share.addEventListener('click', () => document.body.appendChild(portal), { once: true });
                    share.click();
                    """)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            let state = try await webView.evaluateJavaScript(#"""
                (()=>{
                  const media=document.getElementById('media');
                  const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});media.dispatchEvent(wheel);
                  const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.querySelector('#next svg').dispatchEvent(next);
                  const direct=location.pathname.startsWith('/direct/');
                  if(!direct)history.replaceState({},'','/reel/Sent123/?share=1');
                  const path=location.pathname;history.pushState({},'','/reels/Other/');history.pushState({},'','/reels/');
                  return {visible:getComputedStyle(media).visibility==='visible',other:getComputedStyle(document.getElementById('other')).visibility==='visible',
                    wheel:wheel.defaultPrevented,next:next.defaultPrevented,contained:location.pathname===path,
                    gate:document.documentElement.dataset.vigilRoutePolicyBlocked||'',path};
                })()
                """#) as? [String: Any]
            for key in ["visible", "other", "wheel", "next", "contained"] { XCTAssertEqual(state?[key] as? Bool, true, "\(path): \(key)") }
            XCTAssertEqual(state?["gate"] as? String, "", path)
            XCTAssertEqual(state?["path"] as? String, path.hasPrefix("/direct") ? path : "/reel/Sent123/")
            webView.navigationDelegate = nil
        }
    }

    @MainActor
    func testInstagramSharedReelBlocksScrollingAndRecycledMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
            for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
            audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Shared reel containment fixture")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body { margin: 0; } #stack { height: 700px; overflow-y: scroll; }
            article, video { display: block; width: 390px; height: 700px; }
          </style></head><body>
            <main id="stack">
              <article><a href="/reel/AbC123/">Shared item</a><video id="shared" src="https://www.instagram.com/fixture-one.mp4"></video></article>
              <article><a href="/reel/Other456/">Recommendation</a><video id="next" src="https://www.instagram.com/fixture-two.mp4"></video></article>
            </main>
            <div data-vigil-instagram-comments-sheet="true"><textarea id="comment"></textarea></div>
            <button id="next-button" aria-label="Next reel">Next</button>
            <script>
              window.siteMoves = 0;
              document.addEventListener('pointermove', () => window.siteMoves++);
            </script>
          </body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/reel/AbC123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let state = try await webView.evaluateJavaScript(#"""
          (() => {
            const video = document.getElementById('shared');
            const next = document.getElementById('next');
            const wheel = new WheelEvent('wheel', {bubbles:true,cancelable:true,deltaY:100});
            video.dispatchEvent(wheel);
            video.dispatchEvent(new PointerEvent('pointerdown', {bubbles:true,pointerType:'touch',clientX:100,clientY:300}));
            const move = new PointerEvent('pointermove', {bubbles:true,cancelable:true,pointerType:'touch',clientX:100,clientY:100});
            video.dispatchEvent(move);
            const up = new PointerEvent('pointerup', {bubbles:true,cancelable:true,pointerType:'touch',clientX:100,clientY:100});
            video.dispatchEvent(up);
            const touch = (type, y) => {
              const event = new Event(type, {bubbles:true,cancelable:true});
              Object.defineProperty(event, 'touches', {value: type === 'touchend' ? [] : [{clientX:100,clientY:y}]});
              video.dispatchEvent(event);
              return event;
            };
            touch('touchstart', 300);
            const touchMove = touch('touchmove', 100);
            const touchEnd = touch('touchend', 100);
            const tap = new MouseEvent('click', {bubbles:true,cancelable:true});
            video.dispatchEvent(tap);
            const key = new KeyboardEvent('keydown', {bubbles:true,cancelable:true,key:'ArrowDown'});
            document.body.dispatchEvent(key);
            const commentWheel = new WheelEvent('wheel', {bubbles:true,cancelable:true,deltaY:100});
            document.getElementById('comment').dispatchEvent(commentWheel);
            const commentKey = new KeyboardEvent('keydown', {bubbles:true,cancelable:true,key:' '});
            document.getElementById('comment').dispatchEvent(commentKey);
            const nextClick = new MouseEvent('click', {bubbles:true,cancelable:true});
            document.getElementById('next-button').dispatchEvent(nextClick);
            history.pushState({}, '', '/reel/Other456/');
            history.replaceState({}, '', '/reel/abc123/');
            const result = {
              originalVisible: getComputedStyle(video).visibility === 'visible',
              nextUntouched: getComputedStyle(next).visibility === 'visible',
              wheelBlocked: wheel.defaultPrevented,
              swipeBlocked: move.defaultPrevented && up.defaultPrevented && window.siteMoves === 0,
              touchBlocked: touchMove.defaultPrevented && touchEnd.defaultPrevented,
              playbackTapAllowed: !tap.defaultPrevented,
              keyBlocked: key.defaultPrevented,
              commentsWork: !commentWheel.defaultPrevented && !commentKey.defaultPrevented,
              nextBlocked: nextClick.defaultPrevented,
              path: location.pathname
            };
            const stack = document.getElementById('stack');
            stack.scrollTop = 500;
            stack.dispatchEvent(new Event('scroll'));
            result.scrollRestored = stack.scrollTop === 0;
            video.src = 'https://www.instagram.com/fixture-recycled.mp4';
            video.dispatchEvent(new Event('loadedmetadata'));
            result.recycledVisible = getComputedStyle(video).visibility === 'visible';
            const remount = video.cloneNode();
            remount.src = 'https://www.instagram.com/fixture-one.mp4';
            video.replaceWith(remount);
            remount.dispatchEvent(new Event('loadedmetadata'));
            result.originalRemountAllowed = getComputedStyle(remount).visibility === 'visible';
            history.pushState({}, '', '/direct/t/123/');
            const directWheel = new WheelEvent('wheel', {bubbles:true,cancelable:true,deltaY:100});
            document.body.dispatchEvent(directWheel);
            result.exited = !document.documentElement.hasAttribute('data-vigil-single-reel') && !directWheel.defaultPrevented;
            history.pushState({}, '', '/reel/SecondShared/');
            result.secondSharedAllowed = location.pathname === '/reel/SecondShared/';
            return result;
          })()
          """#) as? [String: Any]
        for key in ["originalVisible", "nextUntouched", "wheelBlocked", "swipeBlocked", "touchBlocked", "playbackTapAllowed", "keyBlocked", "commentsWork", "nextBlocked", "scrollRestored", "recycledVisible", "originalRemountAllowed", "exited", "secondSharedAllowed"] {
            XCTAssertEqual(state?[key] as? Bool, true, key)
        }
        XCTAssertEqual(state?["path"] as? String, "/reel/AbC123/")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramLandscapeDirectSharesPinOnlyTheirNewViewer() async throws {
        for media in ["video", "img"] {
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(source: DOMAdapters.instagramSingleReelGuard,
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let loaded = expectation(description: "Landscape \(media) share")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(#"""
              <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
              body{margin:0}#thread{position:fixed;inset:0;overflow-y:auto}img{width:390px;height:300px}
              </style></head><body><main id="thread" role="dialog"><input placeholder="Search"><a id="profile" href="/friend/">Friend</a><div id="share"><img></div>
              <p style="height:1500px">Messages</p></main></body></html>
              """#, baseURL: URL(string: "https://www.instagram.com/direct/t/123/")!)
            await fulfillment(of: [loaded], timeout: 5)
            let initiallyPinned = try await webView.evaluateJavaScript("document.documentElement.hasAttribute('data-vigil-single-reel')") as? Bool
            XCTAssertEqual(initiallyPinned, false)
            _ = try await webView.evaluateJavaScript(#"""
              document.getElementById('profile').onclick=event=>{
                event.preventDefault();const profile=document.createElement('div');profile.id='profile-modal';
                profile.setAttribute('role','dialog');profile.style='position:fixed;inset:0';profile.innerHTML='<img>';
                document.body.append(profile);
              };document.getElementById('profile').click();true;
              """#)
            try await Task.sleep(nanoseconds: 50_000_000)
            let profilePinned = try await webView.evaluateJavaScript("document.documentElement.hasAttribute('data-vigil-single-reel')") as? Bool
            XCTAssertEqual(profilePinned, false, "An ordinary profile link must not arm shared-media containment")
            _ = try await webView.evaluateJavaScript("document.getElementById('profile-modal').remove();true;")
            _ = try await webView.evaluateJavaScript("""
              document.getElementById('share').onclick=()=>{
                const viewer=document.createElement('div');viewer.id='viewer';viewer.style='position:absolute;inset:0;overflow-y:auto';
                viewer.innerHTML='<\(media) id="media" style="display:block;width:390px;height:300px"></\(media)><p style="height:1500px">Caption</p>';
                document.getElementById('thread').append(viewer);
              };document.getElementById('share').click();true;
              """)
            try await Task.sleep(nanoseconds: 50_000_000)
            let state = try await webView.evaluateJavaScript(#"""
              (()=>{
                const media=document.getElementById('media');
                const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});media.dispatchEvent(wheel);
                return {pinned:document.documentElement.hasAttribute('data-vigil-single-reel'),blocked:wheel.defaultPrevented,
                  visible:getComputedStyle(media).visibility==='visible'};
              })()
              """#) as? [String: Bool]
            for key in ["pinned", "blocked", "visible"] { XCTAssertEqual(state?[key], true, "\(media): \(key)") }
            _ = try await webView.evaluateJavaScript("document.getElementById('viewer').replaceWith(document.getElementById('viewer').cloneNode(true));true;")
            try await Task.sleep(nanoseconds: 50_000_000)
            let remounted = try await webView.evaluateJavaScript("document.documentElement.hasAttribute('data-vigil-single-reel')") as? Bool
            XCTAssertEqual(remounted, true, "Replacing a Direct portal preserves its item lock")
            _ = try await webView.evaluateJavaScript("document.getElementById('viewer').hidden=true;true;")
            // During initial hydration the viewer may remount for up to 1.5 seconds.
            try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
            webView.navigationDelegate = nil
        }
    }

    func testInstagramInformationalAccountInput() {
        XCTAssertEqual(InstagramInformationalAccounts.normalizedUsername(" @WLUDining "), "wludining")
        XCTAssertEqual(InstagramInformationalAccounts.normalizedUsername("https://www.instagram.com/wludining/?igsh=share"), "wludining")
        for invalid in ["*", "", "a/b", "x';alert(1)//", "https://instagram.com.evil.test/wludining", "https://www.instagram.com/p/123/", "reels", ".abc", "abc..def", String(repeating: "a", count: 31)] {
            XCTAssertNil(InstagramInformationalAccounts.normalizedUsername(invalid), invalid)
        }
    }

    @MainActor
    func testInstagramInformationalAccountsPersistAndReplaceAdapter() throws {
        let suite = "VigilInformationalTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SocialWebViewStore(defaults: defaults, fixedService: .instagram, loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        let initialScriptCount = webView.configuration.userContentController.userScripts.count
        XCTAssertTrue(store.addInstagramInformationalAccount("@Useful_Gym"))
        XCTAssertTrue(store.addInstagramInformationalAccount("useful_gym"))
        XCTAssertEqual(store.instagramInformationalAccounts.filter { $0 == "useful_gym" }.count, 1)
        XCTAssertFalse(store.addInstagramInformationalAccount("*"))
        XCTAssertTrue(webView.configuration.userContentController.userScripts.contains { $0.source.contains("\"useful_gym\"") })
        store.removeInstagramInformationalAccount("useful_gym")
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, initialScriptCount)
        XCTAssertFalse(webView.configuration.userContentController.userScripts.contains { $0.source.contains("\"useful_gym\"") })
        for account in store.instagramInformationalAccounts { store.removeInstagramInformationalAccount(account) }
        let relaunched = SocialWebViewStore(defaults: defaults, fixedService: .instagram, loadInitialPages: false)
        XCTAssertEqual(relaunched.instagramInformationalAccounts, [])
    }

    func testLinkedInAppleAuthenticationStaysConfined() throws {
        let authorization = URL(string: "https://appleid.apple.com/auth/authorize?client_id=com.linkedin.LinkedIn.service&redirect_uri=https%3A%2F%2Fwww.linkedin.com%2Fredirect&response_mode=web_message")!
        let login = URL(string: "https://www.linkedin.com/login")!
        XCTAssertTrue(LinkedInAppleAuthentication.isAuthorizationURL(authorization))
        XCTAssertTrue(LinkedInAppleAuthentication.allowsPopupStart(authorization, from: login))
        XCTAssertTrue(LinkedInAppleAuthentication.allowsPopupStart(URL(string: "about:blank")!, from: login))
        XCTAssertFalse(SocialService.linkedin.allowsNavigation(to: authorization), "Apple must remain popup-only")
        for source in ["https://www.linkedin.com/feed/", "https://www.linkedin.com/video/", "https://www.linkedin.com.evil.test/login", "http://www.linkedin.com/login", "https://user@www.linkedin.com/login"] {
            XCTAssertFalse(LinkedInAppleAuthentication.allowsPopupStart(authorization, from: URL(string: source)), source)
        }
        for address in [
            authorization.absoluteString.replacingOccurrences(of: "com.linkedin.LinkedIn.service", with: "another.client"),
            authorization.absoluteString.replacingOccurrences(of: "www.linkedin.com%2Fredirect", with: "evil.test%2Fredirect"),
            authorization.absoluteString + "&client_id=another.client",
            authorization.absoluteString + "&redirect_uri=https%3A%2F%2Fevil.test",
            authorization.absoluteString.replacingOccurrences(of: "appleid.apple.com", with: "appleid.apple.com.evil.test"),
            authorization.absoluteString.replacingOccurrences(of: "https://", with: "http://"),
            authorization.absoluteString.replacingOccurrences(of: "https://", with: "https://user@"),
            authorization.absoluteString.replacingOccurrences(of: "/auth/authorize", with: "/auth/%61uthorize"),
            "https://appleid.apple.com/auth/authorize/", "https://appleid.apple.com/auth/../account",
            "https://appleid.apple.com/auth/%2e%2e/account", "https://appleid.apple.com/account",
            "https://www.linkedin.com/feed/", "https://www.linkedin.com/video/", "https://example.com/"
        ] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertFalse(LinkedInAppleAuthentication.isAuthorizationURL(url), address)
            XCTAssertFalse(LinkedInAppleAuthentication.allowsNavigation(url, authorized: true, isMainFrame: true), address)
        }
        for address in ["https://appleid.apple.com/auth/signin", "https://www.linkedin.com/redirect"] {
            let url = URL(string: address)!
            XCTAssertFalse(LinkedInAppleAuthentication.allowsNavigation(url, authorized: false, isMainFrame: true))
            XCTAssertTrue(LinkedInAppleAuthentication.allowsNavigation(url, authorized: true, isMainFrame: true))
        }
        for path in ["/appleauth/appleauth", "/IDMSWebAuth/acsignin", "/appleauth/auth/signin"] {
            let url = URL(string: "https://idmsa.apple.com\(path)")!
            XCTAssertFalse(LinkedInAppleAuthentication.allowsNavigation(url, authorized: false, isMainFrame: false))
            XCTAssertTrue(LinkedInAppleAuthentication.allowsNavigation(url, authorized: true, isMainFrame: false))
            XCTAssertFalse(LinkedInAppleAuthentication.allowsNavigation(url, authorized: true, isMainFrame: true))
        }
    }

    @MainActor
    func testLinkedInApplePopupPreservesOpenerAndContentProtection() async throws {
        let store = SocialWebViewStore(fixedService: .linkedin, loadInitialPages: false,
                                      websiteDataStore: .nonPersistent())
        let opener = store.webView(for: .linkedin)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let root = UIViewController()
        window.rootViewController = root
        root.view.addSubview(opener)
        opener.frame = window.bounds
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, opener))
        opener.loadHTMLString("<html><body id='loginReady'>LinkedIn login</body></html>", baseURL: URL(string: "https://www.linkedin.com/login"))
        try await waitForJavaScriptCondition("document.readyState === 'complete' && !!document.getElementById('loginReady')", in: opener)
        let scriptCount = opener.configuration.userContentController.userScripts.count
        _ = try await opener.evaluateJavaScript("""
            window.addEventListener('message', event => { window.popupReply = event.data; });
            window.authPopup = window.open('about:blank', '_blank'); true;
            """)
        try await waitForJavaScriptCondition("!!window.authPopup", in: opener)
        let popup = try XCTUnwrap(store.linkedInApplePopup)
        XCTAssertTrue(popup.webView.configuration.userContentController.userScripts.isEmpty)
        XCTAssertEqual(opener.configuration.userContentController.userScripts.count, scriptCount)
        _ = try await popup.webView.evaluateJavaScript("window.opener.postMessage('auth-popup-connected', '*'); true;")
        try await waitForJavaScriptCondition("window.popupReply === 'auth-popup-connected'", in: opener)
        popup.webView.load(URLRequest(url: URL(string: "https://www.linkedin.com/video/")!))
        // A delegate round trip makes the denied navigation observable.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(popup.webView.url?.absoluteString, "about:blank")
        _ = try await popup.webView.evaluateJavaScript("window.close(); true;")
        try await waitForJavaScriptCondition("window.authPopup.closed", in: opener)
        XCTAssertEqual(opener.url?.path, "/login")
    }

    func testLinkedInNavigationPolicy() throws {
        for path in ["/video", "/video/123", "/shorts/1", "/feed/video/123", "/feed/immersive/"] {
            XCTAssertTrue(SocialService.linkedin.isRestrictedSurface(try XCTUnwrap(URL(string: "https://www.linkedin.com\(path)"))), path)
        }
        for path in ["/feed/", "/messaging/", "/jobs/", "/in/member/", "/feed/update/urn:li:activity:123", "/login", "/checkpoint/challenge/"] {
            XCTAssertFalse(SocialService.linkedin.isRestrictedSurface(try XCTUnwrap(URL(string: "https://www.linkedin.com\(path)"))), path)
        }
        for value in ["https://www.linkedin.com.evil.test/", "https://example.com/", "http://www.linkedin.com/", "https://www.linkedin.com:444/"] {
            XCTAssertFalse(SocialService.linkedin.allowsNavigation(to: try XCTUnwrap(URL(string: value))))
        }
        XCTAssertTrue(SocialService.linkedin.usesUnmodifiedAuthenticationDocument(URL(string: "https://www.linkedin.com/checkpoint/challenge/")))
        XCTAssertFalse(SocialService.linkedin.usesUnmodifiedAuthenticationDocument(URL(string: "https://www.linkedin.com/feed/")))
    }

    @MainActor
    func testLinkedInCaptchaFramesStayConfinedToAuthentication() throws {
        let authenticationPages = ["/login", "/login/", "/checkpoint/challenge/", "/passwordReset/"]
        for host in ["www.google.com", "recaptcha.google.com", "www.recaptcha.net"] {
            for path in ["api2/anchor", "api2/bframe", "enterprise/anchor", "enterprise/bframe"] {
                let frame = try XCTUnwrap(URL(string: "https://\(host)/recaptcha/\(path)?k=test-key"))
                for path in authenticationPages {
                    let parent = try XCTUnwrap(URL(string: "https://www.linkedin.com\(path)"))
                    XCTAssertTrue(SocialService.linkedin.allowsEmbeddedNavigation(to: frame, mainDocumentURL: parent))
                }
                XCTAssertTrue(SocialService.linkedin.usesUnmodifiedAuthenticationDocument(frame))
                XCTAssertFalse(SocialService.linkedin.allowsNavigation(to: frame))
                XCTAssertNil(SocialWebViewStore.validatedPopupRequest(URLRequest(url: frame), for: .linkedin))
                XCTAssertFalse(SocialService.linkedin.allowsEmbeddedNavigation(to: frame))
                for address in [
                    "https://www.linkedin.com/feed/", "https://www.linkedin.com/video/",
                    "https://www.linkedin.com/login-extra", "https://www.linkedin.com/%6cogin",
                    "https://www.linkedin.com.evil.test/login", "https://www.linkedin.com:444/login",
                    "http://www.linkedin.com/login", "https://user@www.linkedin.com/login",
                    "https://accounts.snapchat.com/v2/login", frame.absoluteString
                ] {
                    XCTAssertFalse(SocialService.linkedin.allowsEmbeddedNavigation(to: frame, mainDocumentURL: URL(string: address)), address)
                }
            }
        }
        let login = URL(string: "https://www.linkedin.com/login")!
        for address in [
            "https://www.google.com/search?q=test", "https://www.google.com/recaptcha/",
            "https://www.google.com/recaptcha/api2/anchor/extra",
            "https://www.google.com/recaptcha/api2/%61nchor",
            "https://www.google.com/recaptcha/api2/anchor%2F..%2F..%2Fsearch",
            "https://www.google.com.evil.test/recaptcha/api2/anchor",
            "https://www.google.com:444/recaptcha/api2/anchor",
            "http://www.google.com/recaptcha/api2/anchor",
            "https://user@www.google.com/recaptcha/api2/anchor"
        ] {
            let frame = try XCTUnwrap(URL(string: address))
            XCTAssertFalse(SocialService.linkedin.allowsEmbeddedNavigation(to: frame, mainDocumentURL: login), address)
            XCTAssertFalse(SocialService.linkedin.usesUnmodifiedAuthenticationDocument(frame), address)
        }
    }

    @MainActor
    func testLinkedInPasswordAuthenticationRemainsUnmodified() async throws {
        for path in ["/login", "/checkpoint/challenge/", "/passwordReset/"] {
            let store = SocialWebViewStore(fixedService: .linkedin, loadInitialPages: false,
                                          unclassifiedMediaPolicy: .conceal, websiteDataStore: .nonPersistent())
            let view = store.webView(for: .linkedin)
            view.loadHTMLString("""
                <html><body><form id="login"><input type="email"><input type="password">
                <button>Sign in</button><img id="challenge" src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"></form></body></html>
                """, baseURL: URL(string: "https://www.linkedin.com\(path)"))
            try await waitForJavaScriptCondition("document.readyState === 'complete' && !!document.getElementById('login')", in: view)
            let result = try await view.evaluateJavaScript("""
                [getComputedStyle(document.body).visibility === 'visible',
                 getComputedStyle(document.getElementById('challenge')).visibility === 'visible',
                 !window.__vigilCommonInstalled, !window.__vigilLinkedInInstalled,
                 !!window.__vigilLinkedInAuthenticationWatchdog]
                """) as? [Bool]
            XCTAssertEqual(result, [true, true, true, true, true], path)
        }
    }

    @MainActor
    func testLinkedInFeedCapsVerifiedConnectionsAndKeepsSafeInsets() async throws {
        let store = SocialWebViewStore(fixedService: .linkedin, loadInitialPages: false)
        XCTAssertEqual(store.webView(for: .linkedin).scrollView.contentInsetAdjustmentBehavior, .never)
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(for: .linkedin, unclassifiedMediaPolicy: .revealUnclassified, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 760), configuration: configuration)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let host = UIViewController()
        window.rootViewController = host
        host.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        let posts = (1...25).map { id in
            """
            <article data-urn="urn:li:activity:\(id)"><div class="update-components-actor">
              <a href="/in/person-\(id)/">Person \(id)</a>
              <span class="update-components-actor__supplementary-actor-info"><span aria-hidden="true"> • \(id == 1 ? "2nd" : "1st")</span><span class="visually-hidden">\(id == 1 ? "2nd" : "1st") degree connection</span></span>
            </div><p>Post \(id)</p></article>
            """
        }.joined()
        webView.loadHTMLString("""
            <html><body><nav><a href="/jobs/">Jobs</a></nav><main><div role="feed">\(posts)</div></main>
            <div role="dialog" id="upsell"><button>Open in app</button></div></body></html>
            """, baseURL: URL(string: "https://www.linkedin.com/feed/"))
        try await waitForJavaScriptCondition("document.querySelectorAll('[data-vigil-linkedin-post=allowed]').length === 20", in: webView)
        let hidden = try await evaluateJavaScriptRetryingKnownGestureTransition("""
            ['[data-urn="urn:li:activity:1"]', '[data-urn="urn:li:activity:22"]', '#upsell']
              .every(selector => !document.querySelector(selector).getClientRects().length)
            """, in: webView) as? Bool
        XCTAssertEqual(hidden, true)
        _ = try await evaluateJavaScriptRetryingKnownGestureTransition("""
            document.querySelector('[role=feed]').innerHTML = '<article data-urn="urn:li:activity:99"><div class="update-components-actor"><a href="/in/person-99/">Person</a><span class="dist-value">1st</span></div></article>'; true;
            """, in: webView)
        try await waitForJavaScriptCondition("document.querySelectorAll('[data-vigil-linkedin-post=allowed]').length === 0", in: webView)
    }

    @MainActor
    func testLinkedInRemovesVideoDiscoveryAndUnverifiedHomePosts() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(for: .linkedin, unclassifiedMediaPolicy: .revealUnclassified, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString("""
            <html><body>
              <nav><a id="video" href="/video/">Video</a><a id="jobs" href="/jobs/">Jobs</a></nav>
              <main><article id="post">Ordinary post</article>
                <button id="upload">Video</button><a id="message" href="/messaging/">Messages</a>
                <section class="video-discovery" id="discovery">Videos for you</section>
              </main>
            </body></html>
            """, baseURL: URL(string: "https://www.linkedin.com/feed/"))
        try await waitForJavaScriptCondition("Boolean(document.querySelector('#post') && window.__vigilLinkedInInstalled)", in: webView)
        let result = try await evaluateJavaScriptRetryingKnownGestureTransition("""
            ['video','discovery','jobs','post','upload','message'].map(id => getComputedStyle(document.getElementById(id)).display !== 'none')
            """, in: webView) as? [Bool]
        XCTAssertEqual(result, [false, false, true, false, false, false])
        _ = try await evaluateJavaScriptRetryingKnownGestureTransition("""
            const link = document.createElement('a'); link.id = 'dynamic'; link.href='/feed/immersive/1'; link.textContent='Watch'; document.body.appendChild(link); true;
            """, in: webView)
        try await waitForJavaScriptCondition("getComputedStyle(document.getElementById('dynamic')).display === 'none'", in: webView)
    }

    @MainActor
    func testSnapchatCaptchaFramesStayConfinedToLogin() throws {
        let login = URL(string: "https://accounts.snapchat.com/v2/login")!
        for host in ["www.google.com", "recaptcha.google.com", "www.recaptcha.net"] {
            for path in ["api2/anchor", "api2/bframe", "enterprise/anchor", "enterprise/bframe"] {
                let url = try XCTUnwrap(URL(string: "https://\(host)/recaptcha/\(path)?k=test-key"))
                XCTAssertTrue(SocialService.snapchat.allowsEmbeddedNavigation(to: url, mainDocumentURL: login))
                XCTAssertTrue(SocialService.snapchat.usesUnmodifiedAuthenticationDocument(url))
                XCTAssertFalse(SocialService.snapchat.allowsNavigation(to: url))
                XCTAssertFalse(SocialService.snapchat.allowsEmbeddedNavigation(to: url))
                XCTAssertFalse(SocialService.snapchat.allowsEmbeddedNavigation(to: url, mainDocumentURL: SocialService.snapchat.homeURL))
                XCTAssertFalse(SocialService.snapchat.allowsEmbeddedNavigation(to: url, mainDocumentURL: URL(string: "https://accounts.snapchat.com.evil.test/")))
                XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: url, mainDocumentURL: login))
                XCTAssertNil(SocialWebViewStore.validatedPopupRequest(URLRequest(url: url), for: .snapchat))
            }
        }
        for value in [
            "https://www.google.com/search?q=test", "https://www.google.com/recaptcha/",
            "https://www.google.com/recaptcha/api2/anchor/extra",
            "https://www.google.com/recaptcha/api2/%61nchor",
            "https://www.google.com/recaptcha/api2/anchor%2F..%2F..%2Fsearch",
            "https://www.google.com.evil.test/recaptcha/api2/anchor",
            "https://www.google.com:444/recaptcha/api2/anchor",
            "http://www.google.com/recaptcha/api2/anchor",
            "https://user@www.google.com/recaptcha/api2/anchor"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(SocialService.snapchat.allowsEmbeddedNavigation(to: url, mainDocumentURL: login), value)
            XCTAssertFalse(SocialService.snapchat.usesUnmodifiedAuthenticationDocument(url), value)
        }
        for path in ["spotlight/123", "discover/123"] {
            let url = URL(string: "https://www.snapchat.com/\(path)")!
            XCTAssertTrue(SocialService.snapchat.isRestrictedSurface(url))
            XCTAssertFalse(SocialService.snapchat.allowsEmbeddedNavigation(to: url, mainDocumentURL: login))
        }
    }

    @MainActor
    func testSnapchatLoginDocumentRemainsUnmodified() async throws {
        let controller = WKUserContentController()
        for script in [
            DOMAdapters.documentStartScript(for: .snapchat, unclassifiedMediaPolicy: .conceal, audioEnabled: true),
            DOMAdapters.installedFrameSafetyScript(for: .snapchat, audioEnabled: true),
            DOMAdapters.installedFrameRoutePolicyGuard(for: .snapchat),
            DOMAdapters.installedControlsScript(for: .snapchat)
        ] {
            controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        webView.loadHTMLString("<html><body><form id='login'>Log in<input name='username'></form></body></html>", baseURL: URL(string: "https://accounts.snapchat.com/v2/login"))
        try await waitForJavaScriptCondition("Boolean(document.getElementById('login'))", in: webView)
        let untouched = try await webView.evaluateJavaScript("""
            !window.__vigilDocumentID && !window.__vigilCommonInstalled
              && !document.querySelector('style[id^="vigil-"]')
              && getComputedStyle(document.getElementById('login')).visibility === 'visible'
            """) as? Bool
        XCTAssertEqual(untouched, true)
    }

    @MainActor
    func testSnapchatChatReadinessTracksLateUIAndKeepsConversationControls() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: """
            window.healthReports = [];
            window.__vigilBridge = value => { if (value.type === 'health') healthReports.push(value); };
            window.fetch = async () => { throw new Error('offline fixture'); };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString("<html><body><main id='stage'></main></body></html>", baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.healthReports?.at(-1)?.state === 'loading'", in: webView)

        _ = try await webView.evaluateJavaScript("""
            document.getElementById('stage').innerHTML = `
              <input data-testid="app.feed.Search" placeholder="Search friends">
              <div role="textbox" contenteditable="true" id="composer" style="min-height:40px">hello</div>
              <button id="send" onclick="window.fixtureSent = document.getElementById('composer').textContent">Send</button>
              <button id="camera" onclick="window.fixtureCameraOpened = true">Camera</button>
              <button aria-label="Spotlight" id="spotlight">Spotlight</button>
              <a href="/discover/test" id="discover">Discover</a>
              <p>My friend wrote: Browser not supported. Download Snapchat. Open Snapchat.</p>`;
            """)
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
        try await waitForJavaScriptCondition("getComputedStyle(document.getElementById('spotlight')).display === 'none'", in: webView)
        let result = try await webView.evaluateJavaScript("""
            document.getElementById('send').click();
            document.getElementById('camera').click();
            [window.fixtureSent === 'hello', window.fixtureCameraOpened === true,
             getComputedStyle(document.getElementById('send')).display !== 'none',
             getComputedStyle(document.getElementById('discover')).display === 'none',
             location.pathname === '/web/']
            """) as? [Bool]
        XCTAssertEqual(result, [true, true, true, true, true])

        _ = try await webView.evaluateJavaScript("document.getElementById('stage').innerHTML = '<h1>Something went wrong</h1><button>Retry</button>'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'degraded'", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('stage').innerHTML = '<h1>Browser not supported</h1>'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'unsupported'", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('stage').innerHTML = '<div role=dialog><h1>Welcome to Snapchat</h1><button>Continue</button></div>'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
    }

    @MainActor
    func testSnapchatMobileShellPreservesControlsAndRestrictions() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-search').click()")
        let feed = try await webView.evaluateJavaScript("""
            (() => {
              const shown = s => getComputedStyle(document.querySelector(s)).display !== 'none';
              return [shown('.BbZFb'), shown('.yC1EG'), !shown('.Vbjsg'),
                !shown('#restricted'), !shown('#discover'),
                Math.abs(document.querySelector('.BL7do').getBoundingClientRect().width - innerWidth) < 1,
                Math.abs(document.querySelector('.O4POs').getBoundingClientRect().height - 60) < 1];
            })()
            """) as? [Bool]
        XCTAssertEqual(feed, Array(repeating: true, count: 7))
        _ = try await webView.evaluateJavaScript("fixtureSwipe('.O4POs', [[5, 180], [160, 180]])")
        let feedGesture = try await webView.evaluateJavaScript("document.querySelector('#shell').dataset.vigilSnapLayout") as? String
        XCTAssertEqual(feedGesture, "feed", "A feed half-swipe must never open a conversation")
        _ = try await webView.evaluateJavaScript("document.querySelector('[title=\"View friend requests\"]').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=dialog]') !== null", in: webView)
        let friends = try await webView.evaluateJavaScript("""
            (() => {
              const input = document.querySelector('[aria-label="Find friends"]');
              const rect = input.getBoundingClientRect();
              const toggle = document.querySelector('[title="View friend requests"]');
              const header = toggle.getBoundingClientRect();
              input.value = 'fixture.friend';
              document.querySelector('.JB8Z3 button').click();
              return [friendAdded === 'fixture.friend', rect.left >= 0 && rect.right <= innerWidth,
                document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2) === input,
                toggle.contains(document.elementFromPoint(header.left + header.width / 2, header.top + header.height / 2))];
            })()
            """) as? [Bool]
        XCTAssertEqual(friends, [true, true, true, true])
        _ = try await webView.evaluateJavaScript("document.querySelector('[title=\"View friend requests\"]').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.O4POs').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=detail]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("""
            document.querySelector('[contenteditable]').textContent = 'fixture draft';
            document.querySelector('[aria-label=Send]').click();
            document.querySelector('[aria-label="Audio call"]').click();
            """)
        let controls = try await webView.evaluateJavaScript("""
            [fixtureSent === 'fixture draft', callOpened === true,
             getComputedStyle(document.querySelector('.BL7do')).display === 'none',
             document.querySelector('[contenteditable]').getBoundingClientRect().bottom <= innerHeight]
            """) as? [Bool]
        XCTAssertEqual(controls, [true, true, true, true])
        let cancelledGestures = try await webView.evaluateJavaScript("""
            [
              [[[5,180],[65,180]], {}],
              [[[5,180],[40,260],[180,265]], {}],
              [[[5,180],[160,180]], {startCount:2}],
              [[[5,180],[160,180]], {moveCount:2}],
              [[[5,180],[160,180]], {cancel:true}]
            ].map(([points, options]) => {
              fixtureSwipe('.messages', points, options);
              return document.querySelector('.aXEpU') !== null;
            })
            """) as? [Bool]
        XCTAssertEqual(cancelledGestures, Array(repeating: true, count: 5))
        _ = try await webView.evaluateJavaScript("fixtureSwipe('.messages', [[5,180],[110,182]])")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('[title=\"New Chat\"]').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=dialog]') !== null", in: webView)
        let newChat = try await webView.evaluateJavaScript("""
            (() => {
              const rect = document.querySelector('.c9yiB').getBoundingClientRect();
              const input = document.querySelector('.c9yiB input');
              const field = input.getBoundingClientRect();
              return [rect.left >= 0 && rect.right <= innerWidth && rect.bottom <= innerHeight,
                document.elementFromPoint(field.left + field.width / 2, field.top + field.height / 2) === input];
            })()
            """) as? [Bool]
        XCTAssertEqual(newChat, [true, true])
        _ = try await webView.evaluateJavaScript("closeChat(); document.getElementById('shell').className = 'future-layout'")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout]') === null", in: webView)
    }

    @MainActor
    func testSnapchatMobileReplyPanelsRemainOpaqueAndReachable() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.O4POs').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=detail]') !== null", in: webView)
        for theme in ["light", "dark"] {
            for width in [320, 390, 430] {
                webView.frame.size = CGSize(width: width, height: 780)
                try await waitForJavaScriptCondition("innerWidth === \(width) && innerHeight === 780", in: webView)
                _ = try await webView.evaluateJavaScript("document.documentElement.setAttribute('theme','\(theme)'); fixtureOpenMessageMenu(innerWidth - 15, 765)")
                webView.frame.size.height = 420
                try await waitForJavaScriptCondition("innerHeight === 420", in: webView)
                let menu = try await webView.callAsyncJavaScript("""
                    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                    const panel = document.querySelector('.IxaB_');
                    const rect = panel.getBoundingClientRect();
                    const reply = document.getElementById('fixture-reply');
                    const button = reply.getBoundingClientRect();
                    const opaque = ['.IxaB_', '.DPxkw', '.c6OV2'].every(s =>
                      getComputedStyle(document.querySelector(s)).backgroundColor.startsWith('rgb('));
                    fixtureSwipe('.messages', [[5,180],[160,180]]);
                    const stayed = !!document.querySelector('.aXEpU');
                    const target = document.elementFromPoint(button.left + button.width/2, button.top + button.height/2);
                    const reachable = reply.contains(target);
                    target.click();
                    return [opaque, rect.left >= 0 && rect.right <= innerWidth && rect.top >= 0 && rect.bottom <= innerHeight,
                      reachable, button.height >= 44, stayed, !document.querySelector('.MOJCa') && !!document.querySelector('.Hts9j')];
                    """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
                XCTAssertEqual(menu, Array(repeating: true, count: 6), "\(theme), \(width)px")
                let preview = try await webView.callAsyncJavaScript("""
                    document.querySelector('#fixture-quote').innerHTML = '<div>Quoted fixture text</div>'.repeat(40);
                    document.querySelector('[contenteditable]').textContent = 'fixture draft\\n'.repeat(12);
                    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                    const preview = document.querySelector('.Hts9j');
                    const composer = document.querySelector('[contenteditable]').getBoundingClientRect();
                    const cancel = document.querySelector('.ZvWBE');
                    const rect = cancel.getBoundingClientRect();
                    const target = document.elementFromPoint(rect.left + rect.width/2, rect.top + rect.height/2);
                    const reachable = cancel.contains(target);
                    const result = [getComputedStyle(preview).backgroundColor.startsWith('rgb('),
                      preview.scrollHeight > preview.clientHeight, composer.bottom <= innerHeight,
                      reachable, rect.width >= 44 && rect.height >= 44];
                    target.click();
                    result.push(!document.querySelector('.Hts9j') && window.replyCancelled === true);
                    return result;
                    """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
                XCTAssertEqual(preview, Array(repeating: true, count: 6), "\(theme), \(width)px")
            }
        }
    }

    @MainActor
    func testSnapchatDoesNotReserveAPermanentPhotoSaveBar() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            websiteDataStore: .nonPersistent())
        let host = UIHostingController(rootView: RootView(store: store, isServiceVisible: false)
            .environment(\.scenePhase, .inactive))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        func saveBar(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "snapchat-save-camera-roll" { return view }
            return view.subviews.lazy.compactMap { saveBar(in: $0) }.first
        }
        XCTAssertNil(saveBar(in: host.view), "Saving belongs on the opened photo, without a permanent native bar")
        let scripts = store.webView(for: .snapchat).configuration.userContentController.userScripts
        XCTAssertFalse(scripts.contains { $0.source.contains("__vigilSnapchatNativeSaveControl") },
            "The photo's own save button must remain visible")
    }

    @MainActor
    func testSnapchatMirrorAndOutgoingPhotoUseDecodedFrameDimensionsAcrossSwitches() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatCameraInstalled === true", in: webView)
        _ = try await webView.callAsyncJavaScript(#"""
            // Reduced from the public client's hidden mirror path: its canvas
            // uses initial track settings and a three-argument mirrored draw.
            // Generated moving pixels reproduce that algorithm, not a sensor.
            fixtureOpenSnap(); fixtureOpenReplyCamera();
            document.documentElement.dataset.vigilPageVerdict='safe';
            window.fixtureSource=document.createElement('canvas');
            window.fixturePaint=(width,height)=>{
              fixtureSource.width=width;fixtureSource.height=height;
              const g=fixtureSource.getContext('2d');
              g.fillStyle='#1256ab';g.fillRect(0,0,width,height);
              g.fillStyle='#ffee00';g.fillRect(0,0,12,height);
              g.fillStyle='#df635d';g.fillRect(width-12,0,12,height);
              g.fillStyle='#27b87b';g.fillRect(12,height-12,width-24,12);
            };
            fixturePaint(160,90);
            window.fixtureRawStream=fixtureSource.captureStream(20);
            const track=fixtureRawStream.getVideoTracks()[0];
            const settings=track.getSettings.bind(track);
            track.getSettings=()=>({...settings(),width:90,height:160,deviceId:'generated-local-camera'});
            window.fixtureMirror=document.createElement('canvas');fixtureMirror.width=90;fixtureMirror.height=160;
            fixtureMirror.style.cssText='position:absolute;opacity:0;pointer-events:none';
            window.fixtureMirrorSource=document.createElement('video');
            fixtureMirrorSource.muted=true;fixtureMirrorSource.autoplay=true;fixtureMirrorSource.playsInline=true;
            fixtureMirrorSource.style.cssText='position:absolute;opacity:0;pointer-events:none;left:0;top:0';
            fixtureMirrorSource.srcObject=fixtureRawStream;
            document.body.append(fixtureMirror,fixtureMirrorSource);
            window.fixtureMirrorContext=fixtureMirror.getContext('2d');fixtureMirrorContext.scale(-1,1);
            window.fixtureDrawMirror=()=>fixtureMirrorContext.drawImage(fixtureMirrorSource,-fixtureMirror.width,0);
            window.fixtureFrameTimer=setInterval(()=>{
              fixtureSource.getContext('2d').fillStyle='#1256ab';
              fixtureSource.getContext('2d').fillRect(12,0,fixtureSource.width-24,fixtureSource.height-12);
              if(fixtureMirrorSource.readyState>=2)fixtureDrawMirror();
            },50);
            window.fixtureMirrorStream=fixtureMirror.captureStream(20);
            const preview=document.getElementById('local-video');preview.dataset.vigilMediaVerdict='safe';
            preview.srcObject=fixtureMirrorStream;
            await fixtureMirrorSource.play();await preview.play();
            """#, arguments: [:], in: nil, contentWorld: .page)
        defer {
            webView.evaluateJavaScript("clearInterval(fixtureFrameTimer);[fixtureRawStream,fixtureMirrorStream].forEach(s=>s.getTracks().forEach(t=>t.stop()))")
        }
        for (width, height) in [(160, 90), (90, 160), (120, 120), (160, 90)] {
            _ = try await webView.evaluateJavaScript("fixturePaint(\(width),\(height))")
            try await waitForJavaScriptCondition("fixtureMirrorSource.videoWidth===\(width) && fixtureMirrorSource.videoHeight===\(height)", in: webView)
            _ = try await webView.evaluateJavaScript("fixtureDrawMirror()")
            try await waitForJavaScriptCondition("document.getElementById('local-video').videoWidth===\(width) && document.getElementById('local-video').videoHeight===\(height)", in: webView)
            let result = try await webView.callAsyncJavaScript(#"""
                fixtureDrawMirror();
                // Snapchat's actual shutter copies the mirror canvas when it
                // exists, using that canvas's intrinsic dimensions, not CSS.
                const outgoing=document.createElement('canvas');
                outgoing.width=fixtureMirror.width;outgoing.height=fixtureMirror.height;
                outgoing.getContext('2d').drawImage(fixtureMirror,0,0,outgoing.width,outgoing.height);
                const blob=await new Promise(resolve=>outgoing.toBlob(resolve,'image/jpeg',.95));
                const image=new Image();image.src=URL.createObjectURL(blob);await image.decode();
                const encoded=document.createElement('canvas');encoded.width=image.naturalWidth;encoded.height=image.naturalHeight;
                const g=encoded.getContext('2d');g.drawImage(image,0,0);URL.revokeObjectURL(image.src);
                const pixel=(x,y)=>[...g.getImageData(x,y,1,1).data];
                const near=(actual,expected)=>actual.every((v,i)=>Math.abs(v-expected[i])<=12);
                return [encoded.width===fixtureMirrorSource.videoWidth,encoded.height===fixtureMirrorSource.videoHeight,
                  near(pixel(2,2),[223,99,93,255]),near(pixel(encoded.width-3,2),[255,238,0,255]),
                  near(pixel(encoded.width/2,encoded.height-3),[39,184,123,255]),
                  fixtureRawStream.getVideoTracks()[0].readyState==='live'];
                """#, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
            XCTAssertEqual(result, Array(repeating: true, count: 6), "\(width)x\(height): outgoing encoded photo must retain both edges and the bottom")
        }
    }

    @MainActor
    func testSnapchatCameraSwitchErrorDoesNotReplaceAnInteractiveCameraWithALoadFailure() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: """
            window.healthReports=[];
            window.__vigilBridge=value=>{if(value.type==='health')healthReports.push(value)};
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration();configuration.userContentController=controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds);let host=UIViewController()
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController=host;host.view.addSubview(webView);window.makeKeyAndVisible()
        defer {window.isHidden=true}
        Self.retainedCompanionValidationFixtures.append((window,webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.healthReports?.at(-1)?.state==='ready'", in: webView)
        _ = try await webView.evaluateJavaScript("""
            fixtureOpenReplyCamera();document.getElementById('shell').style.display='none';
            document.querySelector('.BN1L1').insertAdjacentHTML('beforeend','<p id="camera-error">Failed to load the selected camera</p>');
            """)
        let cameraHealth = try await webView.callAsyncJavaScript("""
            await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
            return healthReports.at(-1)?.state;
            """, arguments: [:], in: nil, contentWorld: .page) as? String
        XCTAssertEqual(cameraHealth,"ready","A local camera-switch error must not become a whole-page load failure")
        let localErrorRetained = try await webView.evaluateJavaScript("document.getElementById('camera-error').textContent==='Failed to load the selected camera'") as? Bool
        XCTAssertEqual(localErrorRetained,true,"Snapchat's real camera error must remain visible")
        _ = try await webView.evaluateJavaScript("document.body.innerHTML='<h1>Something went wrong</h1><button>Try again</button>'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state==='degraded'", in: webView)
    }

    func testSnapchatCameraDiagnosticsOnlyKeepBoundedGeometry() {
        let result = SocialWebViewStore.sanitizedSnapchatCameraDiagnostics([
            "phase": "ready", "pipeline": "direct", "sourceWidth": 720, "sourceHeight": 1280,
            "previewWidth": -1, "previewHeight": 99_999, "modeAttempts": 3,
            "minimumZoom": 0.5, "actualZoom": Double.infinity, "deferred": true,
            "deviceId": "must-not-be-recorded", "pixels": "must-not-be-recorded",
            "message": "must-not-be-recorded", "conversationURL": "must-not-be-recorded"
        ])
        XCTAssertEqual(Set(result.keys), Set(["phase", "pipeline", "sourceWidth", "sourceHeight", "minimumZoom", "deferred"]))
        XCTAssertEqual(result["sourceHeight"] as? Int, 1280)
        XCTAssertEqual(result["minimumZoom"] as? Double, 0.5)
    }

    @MainActor
    func testSnapchatManagedPortraitCaptureKeepsVerticalFieldAndDoesNotSendLandscape() async throws {
        try await verifySnapchatPortraitCapture(cameraMounted: true, mirrored: true, primaryWidths: [0, 1280, 1920, 640, -1, -2])
    }

    @MainActor
    func testSnapchatWarmCameraStartedBeforeMountStillNegotiatesPortrait() async throws {
        try await verifySnapchatPortraitCapture(cameraMounted: false, mirrored: true, primaryWidths: [1280], wideStartup: true)
    }

    @MainActor
    func testSnapchatDirectCameraKitStreamNegotiatesPortraitWithoutAMirrorConsumer() async throws {
        try await verifySnapchatPortraitCapture(cameraMounted: false, mirrored: false, primaryWidths: [0, 1280, 1920, 640, -1])
    }

    @MainActor
    private func verifySnapchatPortraitCapture(cameraMounted: Bool, mirrored: Bool, primaryWidths: [Int], wideStartup: Bool = false) async throws {
        // Generated native mode responses verify both real WebKit pipelines,
        // including acquisition before React mounts its camera controls.
        for primaryWidth in primaryWidths {
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(source: #"""
                window.fixtureClock=0;window.fixtureAdvanceClock=false;
                performance.now=()=>fixtureClock;
                window.fixtureRequests=[];window.fixtureModes=[];
                Object.defineProperty(navigator,'mediaDevices',{value:{
                  getSupportedConstraints:()=>({resizeMode:true}),
                  enumerateDevices:async()=>[{kind:'videoinput',deviceId:'selected-front-ultra-wide'}],
                  getUserMedia:async request=>{fixtureRequests.push(request);return fixtureRawStream;}
                }});
                """#, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = []
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: wideStartup ? 900 : 390, height: 780), configuration: configuration)
            let window = UIWindow(frame: webView.bounds)
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let host = UIViewController();window.rootViewController=host
            host.view.addSubview(webView);window.makeKeyAndVisible()
            defer {window.isHidden=true}
            Self.retainedCompanionValidationFixtures.append((window,webView))
            webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
            try await waitForJavaScriptCondition("window.__vigilSnapchatCameraInstalled === true", in: webView)
            _ = try await webView.callAsyncJavaScript(#"""
                if(cameraMounted)fixtureOpenReplyCamera();document.documentElement.dataset.vigilPageVerdict='safe';
                window.fixtureSource=document.createElement('canvas');
                window.fixturePaint=(width,height)=>{
                  fixtureSource.width=width;fixtureSource.height=height;
                  const g=fixtureSource.getContext('2d');
                  g.fillStyle='#1256ab';g.fillRect(0,0,width,height);
                  g.fillStyle='#ffee00';g.fillRect(0,0,width,12);
                  g.fillStyle='#df635d';g.fillRect(0,height-12,width,12);
                  g.fillStyle='#27b87b';g.fillRect(width/2-10,12,20,height-24);
                };
                fixturePaint(primaryWidth===0?120:160,primaryWidth===0?160:90);
                window.fixtureRawStream=fixtureSource.captureStream(20);
                const track=fixtureRawStream.getVideoTracks()[0];
                const settings=track.getSettings.bind(track);
                track.getSettings=()=>({...settings(),deviceId:'selected-front-ultra-wide',zoom:.5});
                track.getCapabilities=()=>({zoom:{min:.5,max:4}});
                track.applyConstraints=async mode=>{
                  fixtureModes.push(mode);
                  if(primaryWidth===-2)return new Promise(()=>{});
                  if(primaryWidth===1920&&mode.width?.ideal===1280)throw new DOMException('Mode unsupported','OverconstrainedError');
                  if(mode.width?.ideal===primaryWidth || primaryWidth===640&&!mode.width)fixturePaint(120,160);
                };
                const stream=await navigator.mediaDevices.getUserMedia({audio:false,video:{
                  deviceId:{exact:'selected-front-ultra-wide'},width:{ideal:406},height:{ideal:720},aspectRatio:{exact:9/16}
                }});
                window.fixtureStreamIdentity=stream===fixtureRawStream;
                if(!cameraMounted)fixtureOpenReplyCamera();
                window.fixtureMirrorStream=null;
                let previewStream=stream;
                if(mirrored){
                  window.fixtureMirror=document.createElement('canvas');fixtureMirror.width=160;fixtureMirror.height=90;
                  fixtureMirror.style.cssText='position:absolute;opacity:0;pointer-events:none';
                  window.fixtureMirrorSource=document.createElement('video');
                  fixtureMirrorSource.muted=true;fixtureMirrorSource.autoplay=true;fixtureMirrorSource.playsInline=true;
                  fixtureMirrorSource.style.cssText='position:absolute;opacity:0;pointer-events:none;left:0;top:0';
                  fixtureMirrorSource.srcObject=stream;document.body.append(fixtureMirror,fixtureMirrorSource);
                  window.fixtureMirrorContext=fixtureMirror.getContext('2d');fixtureMirrorContext.scale(-1,1);
                  window.fixtureDraw=()=>fixtureMirrorContext.drawImage(fixtureMirrorSource,-fixtureMirror.width,0);
                  window.fixtureMirrorStream=fixtureMirror.captureStream(20);previewStream=fixtureMirrorStream;
                }
                window.fixtureFrameTimer=setInterval(()=>{
                  if(fixtureAdvanceClock)fixtureClock+=100;
                  const g=fixtureSource.getContext('2d');g.fillStyle='#1256ab';g.fillRect(0,12,10,fixtureSource.height-24);
                  if(mirrored&&fixtureMirrorSource.readyState>=2)fixtureDraw();
                },50);
                const preview=document.getElementById('local-video');preview.srcObject=previewStream;
                preview.dataset.vigilMediaVerdict='safe';
                window.fixtureCaptures=0;document.getElementById('fixture-capture').addEventListener('click',()=>fixtureCaptures++);
                if(mirrored)await fixtureMirrorSource.play();await preview.play();
                """#, arguments: ["primaryWidth": primaryWidth, "cameraMounted": cameraMounted, "mirrored": mirrored], in: nil, contentWorld: .page)
            if wideStartup {
                webView.frame.size.width = 390
                try await waitForJavaScriptCondition("innerWidth===390", in: webView)
            }
            try await waitForJavaScriptCondition("!!document.querySelector('.vigil-snap-portrait-status')", in: webView)
            _ = try await webView.evaluateJavaScript("document.getElementById('fixture-capture').click();document.getElementById('fixture-switch-camera').click()")
            let pending = try await webView.evaluateJavaScript("fixtureCaptures===0 && fixtureCameraSwitched===true") as? Bool
            XCTAssertEqual(pending,true,"Preparing portrait must guard the shutter while keeping camera selection usable")
            _ = try await webView.evaluateJavaScript("fixtureAdvanceClock=true")
            if primaryWidth < 0 {
                try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-portrait-status')?.textContent.includes('could not provide portrait')", in: webView)
                _ = try await webView.evaluateJavaScript("document.getElementById('fixture-capture').click();document.getElementById('fixture-close-camera').click()")
                let closed = try await webView.evaluateJavaScript("fixtureCaptures===0 && !document.getElementById('local-video') && fixtureModes.length===3") as? Bool
                XCTAssertEqual(closed,true,"Never silently send a wide frame when native portrait modes failed")
            } else {
                try await waitForJavaScriptCondition("!document.querySelector('.vigil-snap-portrait-status') && document.getElementById('local-video').videoWidth===\(mirrored ? 90 : 120) && document.getElementById('local-video').videoHeight===160", in: webView)
                let result = try await webView.callAsyncJavaScript(#"""
                    document.getElementById('fixture-capture').click();
                    const source=mirrored?fixtureMirror:document.getElementById('local-video');
                    const out=document.createElement('canvas');out.width=mirrored?source.width:source.videoWidth;out.height=mirrored?source.height:source.videoHeight;
                    out.getContext('2d').drawImage(source,0,0,out.width,out.height);
                    const blob=await new Promise(resolve=>out.toBlob(resolve,'image/jpeg',.95));
                    const image=new Image();image.src=URL.createObjectURL(blob);await image.decode();
                    const decoded=document.createElement('canvas');decoded.width=image.naturalWidth;decoded.height=image.naturalHeight;
                    const g=decoded.getContext('2d');g.drawImage(image,0,0);URL.revokeObjectURL(image.src);
                    const near=(x,y,expected)=>[...g.getImageData(x,y,1,1).data].every((v,i)=>Math.abs(v-expected[i])<=16);
                    const mid=out.width/2;
                    return [image.naturalWidth===(mirrored?90:120) && image.naturalHeight===160,fixtureCaptures===1,
                      near(mid,2,[255,238,0,255]),near(mid,157,[223,99,93,255]),
                      near(mid,80,[39,184,123,255]),near(mid-15,80,[18,86,171,255]),near(mid+15,80,[18,86,171,255]),
                      fixtureStreamIdentity && fixtureRawStream.getVideoTracks()[0].readyState==='live',
                      fixtureRequests.length===1 && fixtureRequests[0].audio===false,
                      cameraMounted ? !('aspectRatio' in fixtureRequests[0].video) : fixtureRequests[0].video.aspectRatio.exact===9/16,
                      fixtureRequests[0].video.deviceId.exact==='selected-front-ultra-wide',
                      fixtureModes.every(mode=>mode.zoom.exact===.5 && mode.resizeMode==='none')];
                    """#, arguments: ["cameraMounted": cameraMounted, "mirrored": mirrored], in: nil, contentWorld: .page) as? [Bool]
                XCTAssertEqual(result,Array(repeating:true,count:12),"Primary width \(primaryWidth): JPEG must be portrait with all vertical field and no digital enlargement")
                let attempts = try await webView.evaluateJavaScript("fixtureModes.length") as? Int
                XCTAssertEqual(attempts,primaryWidth==0 || primaryWidth==1280 ? 1 : primaryWidth==1920 ? 2 : 3)
            }
            _ = try await webView.evaluateJavaScript("clearInterval(fixtureFrameTimer);[fixtureRawStream,fixtureMirrorStream].filter(Boolean).forEach(s=>s.getTracks().forEach(t=>t.stop()))")
        }
    }

    @MainActor
    func testSnapchatCameraPermissionIsRememberedAndConfinedToChat() async throws {
        for host in ["www.snapchat.com", "snapchat.com", "web.snapchat.com"] {
            let url = URL(string: "https://\(host)/web/fixture-conversation")!
            XCTAssertTrue(SnapchatMediaPolicy.isTrustedCapture(originHost: host, frameURL: url, topURL: url))
            XCTAssertFalse(SnapchatMediaPolicy.isTrustedCapture(originHost: "accounts.snapchat.com", frameURL: url, topURL: url))
        }
        for string in ["https://accounts.snapchat.com/web/", "http://www.snapchat.com/web/",
                       "https://www.snapchat.com:444/web/", "https://www.snapchat.com/spotlight/",
                       "https://www.snapchat.com/webcam", "https://www.snapchat.com.evil.example/web/"] {
            XCTAssertFalse(SnapchatMediaPolicy.isTrustedDocument(URL(string: string)), string)
        }
        var permissions: [AVMediaType: AVAuthorizationStatus] = [:]
        var requests: [AVMediaType] = []
        for _ in 0..<4 {
            let granted = await SnapchatMediaPolicy.authorizeCapture(.cameraAndMicrophone,
                status: { permissions[$0] ?? .notDetermined }, request: {
                    requests.append($0); permissions[$0] = .authorized; return true
                })
            XCTAssertTrue(granted)
        }
        XCTAssertEqual(requests, [.video, .audio], "Reopening must reuse both system decisions")
        for status in [AVAuthorizationStatus.denied, .restricted] {
            let granted = await SnapchatMediaPolicy.authorizeCapture(.camera,
                status: { _ in status }, request: { _ in XCTFail("Never reprompt after denial"); return true })
            XCTAssertFalse(granted)
        }
        let denied = await SnapchatMediaPolicy.authorizeCapture(.cameraAndMicrophone,
            status: { _ in .notDetermined }, request: { _ in false })
        XCTAssertFalse(denied)
        requests = []
        let cameraOnly = await SnapchatMediaPolicy.authorizeCapture(.camera,
            status: { _ in .notDetermined }, request: { requests.append($0); return true })
        XCTAssertTrue(cameraOnly)
        XCTAssertEqual(requests, [.video], "A photo must not ask for microphone permission")
    }

    @MainActor
    func testSnapchatCameraRollWritesARealPortraitPhotoWithAddOnlyPermission() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            throw XCTSkip("Grant photos-add to the simulator fixture app before this test")
        }
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription"))
        let data = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120)).pngData { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 90, height: 120))
            UIColor.yellow.setFill(); context.fill(CGRect(x: 0, y: 0, width: 10, height: 120))
        }
        try await SnapchatMediaPolicy.writeToPhotoLibrary(data, mimeType: "image/png")
    }

    @MainActor
    func testSnapchatStickerLibraryPersistsTransparentImagesAndEnforcesBounds() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SnapchatStickerLibrary(directory: directory)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let png = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).pngData { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 8, y: 8, width: 8, height: 8))
        }
        let id = try library.save(png)
        XCTAssertEqual(try library.save(png), id, "Duplicate saves must not fill the drawer")
        let reopened = SnapchatStickerLibrary(directory: directory)
        XCTAssertEqual(try reopened.data(for: id), png, "Persist original PNG bytes and transparency across launches")
        XCTAssertEqual(try reopened.entries().map { $0["id"] }, [id])
        XCTAssertEqual(try SnapchatStickerLibrary(directory: directory.appendingPathComponent("other-account")).entries().count, 0)
        XCTAssertThrowsError(try library.data(for: "../../outside"))
        XCTAssertThrowsError(try library.remove("../outside"))
        XCTAssertThrowsError(try library.save(Data("not an image".utf8)))
        XCTAssertThrowsError(try library.save(Data(repeating: 0, count: SnapchatStickerLibrary.maximumBytes + 1)))
        let oversized = UIGraphicsImageRenderer(size: CGSize(width: 2049, height: 1), format: format).pngData { _ in }
        XCTAssertFalse(SnapchatStickerLibrary.validImage(oversized))
        try reopened.remove(id)
        XCTAssertEqual(try library.entries().count, 0)
        for index in 0..<SnapchatStickerLibrary.maximumCount {
            let unique = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).pngData { context in
                UIColor(red: CGFloat(index) / 255, green: 0, blue: 0, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
            _ = try library.save(unique)
        }
        XCTAssertThrowsError(try library.save(png), "Never silently evict saved stickers")
    }

    @MainActor
    func testSnapchatStickersSaveReloadStageThroughComposerAndKeepPrivacyGates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SnapchatStickerLibrary(directory: directory)
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent(), snapchatStickerLibrary: library)
        let webView = store.webView(for: .snapchat)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 780)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatStickersInstalled === true", in: webView)
        _ = try await webView.callAsyncJavaScript("globalThis.fetch=async url=>({status:200,url}); return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess(); XCTAssertTrue(allowed)
        await store.handleSceneActivity(true, isServiceVisible: true)
        await store.prepareForegroundInteraction()
        _ = try await webView.evaluateJavaScript("""
            openChat('Alex');
            const canvas=document.createElement('canvas');canvas.width=96;canvas.height=96;
            canvas.getContext('2d').fillStyle='#ff0000';canvas.getContext('2d').fillRect(32,32,32,32);
            window.fixtureStickerPNG=canvas.toDataURL('image/png');
            document.querySelector('.messages').innerHTML='<div class="KB4Aq"><div class="p8r1z"><img id="fixture-sticker" class="qHVR1" width="72" height="72"></div></div>';
            document.getElementById('fixture-sticker').src=fixtureStickerPNG;
            // Real Snapchat's onPaste uses preventDefault, accepts image files
            // and stages its preview. This fixture records that public boundary.
            document.querySelector('[contenteditable]').addEventListener('paste', event=>{
              event.preventDefault();window.fixturePasted=[...event.clipboardData.files].map(file=>({name:file.name,type:file.type,size:file.size}));
            });
            void 0;
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-sticker-save') && document.getElementById('fixture-sticker').dataset.vigilMediaVerdict==='safe' && document.documentElement.dataset.vigilPageVerdict==='safe'", in: webView)
        webView.becomeFirstResponder()
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-sticker-save').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-sticker-save').textContent==='Sticker saved'", in: webView)
        let entries = try library.entries(); XCTAssertEqual(entries.count, 1)
        let id = try XCTUnwrap(entries.first?["id"])
        let originalValue = try await webView.evaluateJavaScript("fixtureStickerPNG.split(',')[1]") as? String
        let original = try XCTUnwrap(originalValue)
        XCTAssertEqual(try library.data(for: id), Data(base64Encoded: original))
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-sticker-toggle').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-sticker-item img')?.dataset.vigilMediaVerdict==='safe' && document.documentElement.dataset.vigilPageVerdict==='safe'", in: webView)
        let drawerSnapshot = XCTAttachment(image: try await webView.takeSnapshot(configuration: nil))
        drawerSnapshot.name = "Snapchat saved stickers drawer"; drawerSnapshot.lifetime = .keepAlways; add(drawerSnapshot)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-sticker-item button').click()")
        try await waitForJavaScriptCondition("window.fixturePasted?.length===1", in: webView)
        let type = try await webView.evaluateJavaScript("fixturePasted[0].type") as? String
        XCTAssertEqual(type, "image/png")
        let sent = try await webView.evaluateJavaScript("window.fixtureSent===undefined") as? Bool
        XCTAssertEqual(sent, true, "Reusing a sticker must not send a message")
        for protection in ["sensitive", "unknown", "blur", "shield", "screenshot", "restricted"] {
            _ = try await webView.evaluateJavaScript("""
                {
                const image=document.getElementById('fixture-sticker');image.dataset.vigilMediaVerdict='safe';image.style.filter='none';
                document.querySelectorAll('.fixture-sticker-shield').forEach(node=>node.remove());
                document.documentElement.dataset.vigilPageVerdict='safe';
                if ('\(protection)'==='sensitive'||'\(protection)'==='unknown')image.dataset.vigilMediaVerdict='\(protection)';
                if ('\(protection)'==='blur')image.style.filter='blur(10px)';
                if ('\(protection)'==='restricted')document.documentElement.dataset.vigilPageVerdict='sensitive';
                if ('\(protection)'==='shield'||'\(protection)'==='screenshot'){
                  const shield=document.createElement('div');shield.className='fixture-sticker-shield '+('\(protection)'==='shield'?'ejVI4':'eNF_J');
                  shield.style.cssText='position:absolute;inset:0;background:gray';document.querySelector('.aXEpU').append(shield);
                }
                document.querySelector('.vigil-snap-sticker-save').click();
                }
                """)
            let denied = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-sticker-save').textContent==='Sticker unavailable or blocked'") as? Bool
            XCTAssertEqual(denied, true, protection)
            XCTAssertEqual(try library.entries().count, 1)
        }
        _ = try await webView.evaluateJavaScript("""
            document.querySelectorAll('.fixture-sticker-shield').forEach(node=>node.remove());
            document.getElementById('fixture-sticker').style.filter='none';document.getElementById('fixture-sticker').dataset.vigilMediaVerdict='safe';
            document.documentElement.dataset.vigilPageVerdict='safe';
            document.querySelector('.vigil-snap-sticker-toggle').click();
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-sticker-item')!==null", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelectorAll('.vigil-snap-sticker-item button')[1].click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-sticker-grid').children.length===0", in: webView)
        XCTAssertEqual(try library.entries().count, 0)
        await store.handleSceneActivity(false, isServiceVisible: false)
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatCameraRollBridgeSavesTheOpenedPhoto() async throws {
        guard PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized else {
            throw XCTSkip("Grant photos-add to the simulator fixture app before this test")
        }
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 780)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilPageVerdict === 'safe'", in: webView)
        let feedHasSaveButton = try await webView.evaluateJavaScript("!!document.querySelector('.vigil-snap-export')") as? Bool
        XCTAssertEqual(feedHasSaveButton, false)
        _ = try await webView.callAsyncJavaScript("globalThis.fetch=async url=>({status:200,url}); return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess()
        XCTAssertTrue(allowed)
        await store.handleSceneActivity(true, isServiceVisible: true)
        await store.prepareForegroundInteraction()
        _ = try await webView.evaluateJavaScript("""
            fixtureOpenSnap();
            const c=document.createElement('canvas');c.width=90;c.height=120;
            const g=c.getContext('2d');g.fillStyle='#84b4d4';g.fillRect(0,0,90,120);
            document.getElementById('fixture-snap-image').src=c.toDataURL('image/png');
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-export') && document.getElementById('fixture-snap-image').dataset.vigilMediaVerdict === 'safe'", in: webView)
        let saveButtonVisible = try await webView.evaluateJavaScript("""
            (()=>{const b=document.querySelector('.vigil-snap-export'),r=b.getBoundingClientRect();
              return r.width>0 && r.height>=44 && b.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));})()
            """) as? Bool
        XCTAssertEqual(saveButtonVisible, true, "The photo-specific save button must remain tappable")
        webView.becomeFirstResponder()
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-export').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-export').textContent === 'Saved to Camera Roll'", in: webView)
        await store.handleSceneActivity(false, isServiceVisible: false)
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatCameraRollExportKeepsPixelsAndRejectsShieldedOrChangedMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let host = UIViewController(); window.rootViewController = host
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatMobileInstalled === true", in: webView)
        _ = try await webView.evaluateJavaScript("""
            window.fixtureExports = [];
            window.__vigilBridge = payload => { if (payload.type === 'snapchatExport') fixtureExports.push(payload); };
            document.documentElement.dataset.vigilPageVerdict = 'safe';
            fixtureOpenSnap();
            const canvas = document.createElement('canvas'); canvas.width=90; canvas.height=120;
            const context=canvas.getContext('2d'); context.fillStyle='#1256ab'; context.fillRect(0,0,90,120);
            context.fillStyle='#ffee00'; context.fillRect(0,0,10,120);
            const photo=document.getElementById('fixture-snap-image');
            photo.src=canvas.toDataURL('image/png'); photo.dataset.vigilMediaVerdict='safe';
            window.fixtureOriginalPNG=photo.src;
            const sticker=document.createElement('canvas');sticker.width=90;sticker.height=120;
            sticker.getContext('2d').fillStyle='#ff00ff';sticker.getContext('2d').fillRect(40,55,10,10);
            const overlay=document.createElement('img');overlay.id='fixture-caption-layer';
            overlay.src=sticker.toDataURL('image/png');overlay.dataset.vigilMediaVerdict='safe';
            overlay.style.cssText='position:absolute;inset:0;width:100%;height:100%';
            document.querySelector('.b2f4R').appendChild(overlay);
            void 0;
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-export') && document.getElementById('fixture-snap-image').complete && document.getElementById('fixture-caption-layer').complete", in: webView)
        let buttonReachable = try await webView.evaluateJavaScript("""
            (()=>{ const b=document.querySelector('.vigil-snap-export'),r=b.getBoundingClientRect();
              return b.textContent==='Save to Camera Roll' && b.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)); })()
            """) as? Bool
        XCTAssertEqual(buttonReachable, true)
        webView.becomeFirstResponder()
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-export').click()")
        try await waitForJavaScriptCondition("fixtureExports.length === 1", in: webView)
        let exported = try await webView.evaluateJavaScript("fixtureExports[0].base64") as? String
        let data = try XCTUnwrap(exported.flatMap { Data(base64Encoded: $0) })
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size, CGSize(width: 90, height: 120))
        var pixels = [UInt8](repeating: 0, count: 90 * 120 * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: 90, height: 120, bitsPerComponent: 8,
            bytesPerRow: 360, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try XCTUnwrap(decoded.cgImage), in: CGRect(x: 0, y: 0, width: 90, height: 120))
        XCTAssertEqual(Array(pixels[0..<4]), [255, 238, 0, 255], "Export retains the left sensor edge")
        XCTAssertEqual(Array(pixels[356..<360]), [18, 86, 171, 255], "Export retains the right sensor edge")
        XCTAssertEqual(Array(pixels[21780..<21784]), [255, 0, 255, 255], "Export includes Snapchat's separate caption/sticker layer")
        let valid = try await webView.evaluateJavaScript("window.__vigilValidateSnapchatExport(fixtureExports[0].requestID)") as? Bool
        XCTAssertEqual(valid, true)
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('fixture-snap-image').src=fixtureMediaImage(100,100);
            window.fixtureStaleExport=window.__vigilValidateSnapchatExport(fixtureExports[0].requestID);
            window.__vigilCompleteSnapchatExport(fixtureExports[0].requestID,false,'Allow adding photos in Settings');
            """)
        let stale = try await webView.evaluateJavaScript("fixtureStaleExport") as? Bool
        let failure = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-export').textContent") as? String
        XCTAssertEqual(stale, false)
        XCTAssertEqual(failure, "Allow adding photos in Settings")
        for protection in ["shield", "screenshot", "blur", "sensitive", "unknown", "page", "overlay"] {
            _ = try await webView.evaluateJavaScript("""
                document.getElementById('fixture-snap-image').src=fixtureOriginalPNG;
                document.getElementById('fixture-snap-image').dataset.vigilMediaVerdict='safe';
                document.getElementById('fixture-caption-layer').dataset.vigilMediaVerdict='safe';
                document.documentElement.dataset.vigilPageVerdict='safe';
                document.querySelector('.ecBYF').classList.remove('ATeie');
                document.querySelector('.ecBYF>.ejVI4').style.display='none';
                document.querySelector('.ecBYF>.eNF_J').style.display='none';
                if ('\(protection)'==='shield') document.querySelector('.ecBYF>.ejVI4').style.display='grid';
                if ('\(protection)'==='screenshot') document.querySelector('.ecBYF>.eNF_J').style.display='grid';
                if ('\(protection)'==='blur') document.querySelector('.ecBYF').classList.add('ATeie');
                if (['sensitive','unknown'].includes('\(protection)')) document.getElementById('fixture-snap-image').dataset.vigilMediaVerdict='\(protection)';
                if ('\(protection)'==='page') document.documentElement.dataset.vigilPageVerdict='sensitive';
                if ('\(protection)'==='overlay') document.getElementById('fixture-caption-layer').dataset.vigilMediaVerdict='unknown';
                document.querySelector('.vigil-snap-export').click();
                """)
            let count = try await webView.evaluateJavaScript("fixtureExports.length") as? Int
            XCTAssertEqual(count, 1, protection)
        }
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('fixture-caption-layer').dataset.vigilMediaVerdict='safe';
            document.querySelector('.vigil-snap-export').click();
            """)
        try await waitForJavaScriptCondition("fixtureExports.length === 2", in: webView)
        _ = try await webView.evaluateJavaScript("window.__vigilCompleteSnapchatExport(fixtureExports[1].requestID,true,'')")
        let completed = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-export').textContent === 'Saved to Camera Roll' && !document.querySelector('.vigil-snap-export').disabled") as? Bool
        XCTAssertEqual(completed, true, "A failed save must be retryable and successful writes confirmed")
    }

    private static let snapchatPhotoGroupFixtureScript = #"""
    window.fixtureMountPhotoGroup = (count, approved=true) => {
      openChat('Alex');
      const group=document.createElement('div');group.className='ET_CR';group.id='fixture-photo-group';
      group.style.cssText='display:flex;flex-flow:row wrap;max-width:300px';
      for(let i=0;i<count;i++) {
        const item=document.createElement('div');item.style.cssText='position:relative;width:90px;height:120px;margin:4px';
        const canvas=document.createElement('canvas');canvas.width=90;canvas.height=120;
        const context=canvas.getContext('2d');context.fillStyle=`rgb(${i+1},80,160)`;context.fillRect(0,0,90,120);
        context.fillStyle='#ffee00';context.fillRect(0,0,10,120);
        const photo=document.createElement('img');photo.src=canvas.toDataURL('image/png');
        photo.style.cssText='width:90px;height:120px';
        if(approved)photo.dataset.vigilMediaVerdict='safe';
        item.appendChild(photo);
        const overlay=document.createElement('canvas');overlay.width=90;overlay.height=120;
        overlay.getContext('2d').fillStyle='#ff00ff';overlay.getContext('2d').fillRect(40,55,10,10);
        const caption=document.createElement('img');caption.src=overlay.toDataURL('image/png');
        caption.style.cssText='position:absolute;inset:0;width:90px;height:120px';
        if(approved)caption.dataset.vigilMediaVerdict='safe';
        item.appendChild(caption);group.appendChild(item);
      }
      document.querySelector('.messages').appendChild(group);
      window.fixtureExports=[];
    };
    void 0;
    """#

    @MainActor
    private func snapchatGroupExportFixture() async throws -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration(); configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatMobileInstalled === true", in: webView)
        _ = try await webView.evaluateJavaScript(Self.snapchatPhotoGroupFixtureScript)
        _ = try await webView.evaluateJavaScript("document.documentElement.dataset.vigilPageVerdict='safe';window.__vigilBridge=()=>{};void 0")
        webView.becomeFirstResponder()
        return webView
    }

    @MainActor
    func testSnapchatPhotoGroupExports64SeparatePhotosAndTheirOwnLayers() async throws {
        let webView = try await snapchatGroupExportFixture()
        _ = try await webView.evaluateJavaScript("""
            fixtureMountPhotoGroup(64);
            const videoItem=document.createElement('div');videoItem.innerHTML='<video src="data:video/mp4;base64,AA==" style="width:90px;height:120px"></video>';
            document.getElementById('fixture-photo-group').appendChild(videoItem);
            window.__vigilBridge=payload=>{
              if(payload.type!=='snapchatExport')return;
              if(!window.__vigilValidateSnapchatExport(payload.requestID))throw new Error('Invalid group photo');
              fixtureExports.push(payload);
              queueMicrotask(()=>window.__vigilCompleteSnapchatExport(payload.requestID,true,''));
            };
            void 0;
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export') && [...document.querySelectorAll('.ET_CR img')].every(i=>i.complete)", in: webView)
        let label = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').textContent") as? String
        XCTAssertEqual(label, "Save 64 photos to Camera Roll", "Videos are excluded from the photo count")
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export [role=status]').textContent==='64 of 64 photos saved to Camera Roll'", in: webView)
        let rawPayloads = try await webView.evaluateJavaScript("fixtureExports")
        let payloads = try XCTUnwrap(rawPayloads as? [[String: Any]])
        XCTAssertEqual(payloads.count, 64)
        for (index, payload) in payloads.enumerated() {
            let data = try XCTUnwrap((payload["base64"] as? String).flatMap { Data(base64Encoded: $0) })
            let image = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(image.size, CGSize(width: 90, height: 120))
            var pixels = [UInt8](repeating: 0, count: 90 * 120 * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: 90, height: 120, bitsPerComponent: 8,
                bytesPerRow: 360, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: 90, height: 120))
            XCTAssertEqual(Array(pixels[0..<4]), [255, 238, 0, 255])
            XCTAssertEqual(Array(pixels[356..<360]), [UInt8(index + 1), 80, 160, 255], "Photo attachments must stay separate")
            XCTAssertEqual(Array(pixels[21780..<21784]), [255, 0, 255, 255], "Each photo retains its own caption/sticker")
        }
        _ = try await webView.evaluateJavaScript("closeChat()")
        try await waitForJavaScriptCondition("!document.querySelector('.vigil-snap-group-export')", in: webView)
    }

    @MainActor
    func testSnapchatPhotoGroupRetriesOnlyUnwrittenPhotosAndStopsOnPrivacyChanges() async throws {
        let webView = try await snapchatGroupExportFixture()
        _ = try await webView.evaluateJavaScript("""
            fixtureMountPhotoGroup(6);
            window.__vigilBridge=payload=>{
              if(payload.type!=='snapchatExport')return;
              fixtureExports.push(payload);
              queueMicrotask(()=>window.__vigilCompleteSnapchatExport(payload.requestID,fixtureExports.length!==3,'Allow adding photos in Settings'));
            };
            void 0;
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export') && [...document.querySelectorAll('.ET_CR img')].every(i=>i.complete)", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export [role=status]').textContent.includes('2 of 6 photos saved')", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export [role=status]').textContent==='6 of 6 photos saved to Camera Roll'", in: webView)
        let attempts = try await webView.evaluateJavaScript("fixtureExports.length") as? Int
        XCTAssertEqual(attempts, 7, "The first two successful photos must not be written again")
        for protection in ["shield", "screenshot", "source", "membership", "caption", "page", "stop", "away", "route", "background"] {
            _ = try await webView.evaluateJavaScript("""
                fixtureMountPhotoGroup(4);
                window.__vigilBridge=payload=>{if(payload.type==='snapchatExport')fixtureExports.push(payload)};
                void 0;
                """)
            try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export') && [...document.querySelectorAll('.ET_CR img')].every(i=>i.complete)", in: webView)
            _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').click()")
            try await waitForJavaScriptCondition("fixtureExports.length===1", in: webView)
            _ = try await webView.evaluateJavaScript("""
                if('\(protection)'==='shield')document.querySelector('.aXEpU').insertAdjacentHTML('beforeend','<div class="ejVI4" style="width:50px;height:50px">Away</div>');
                if('\(protection)'==='screenshot')document.querySelector('.aXEpU').insertAdjacentHTML('beforeend','<div class="eNF_J" style="width:50px;height:50px">Privacy</div>');
                if('\(protection)'==='source')document.querySelector('.ET_CR img').src=fixtureMediaImage(100,100);
                if('\(protection)'==='membership')document.querySelector('.ET_CR > div:last-of-type').remove();
                if('\(protection)'==='caption')document.querySelector('.ET_CR img:last-child').dataset.vigilMediaVerdict='unknown';
                if('\(protection)'==='page')document.documentElement.dataset.vigilPageVerdict='sensitive';
                if('\(protection)'==='stop')document.querySelector('.vigil-snap-group-export button:nth-child(2)').click();
                if('\(protection)'==='away')document.querySelector('.aXEpU').classList.add('ATeie');
                if('\(protection)'==='route'){history.pushState({},'', '/web/other-chat');document.dispatchEvent(new Event('__vigilRouteChanged'));}
                if('\(protection)'==='background'){
                  Object.defineProperty(document,'visibilityState',{configurable:true,value:'hidden'});document.dispatchEvent(new Event('visibilitychange'));
                  Object.defineProperty(document,'visibilityState',{configurable:true,value:'visible'});document.dispatchEvent(new Event('visibilitychange'));
                }
                window.fixtureGroupValid=window.__vigilValidateSnapchatExport(fixtureExports[0].requestID);
                window.__vigilCompleteSnapchatExport(fixtureExports[0].requestID,'\(protection)'==='stop','Save stopped');
                """)
            let valid = try await webView.evaluateJavaScript("fixtureGroupValid") as? Bool
            XCTAssertEqual(valid, false, protection)
            try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export button:nth-child(2)').hidden", in: webView)
            let count = try await webView.evaluateJavaScript("fixtureExports.length") as? Int
            XCTAssertEqual(count, 1, protection)
            if protection == "stop" {
                let status = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export [role=status]').textContent") as? String
                XCTAssertTrue(status?.contains("1 of 4 photos saved") == true, "An already-committed write is still counted when stopping")
            }
            _ = try await webView.evaluateJavaScript("document.documentElement.dataset.vigilPageVerdict='safe'")
        }
    }

    @MainActor
    func testSnapchatPhotoGroupUsesRealClassificationAndPhotosBridgeOffscreen() async throws {
        guard PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized else {
            throw XCTSkip("Grant photos-add to the simulator fixture app before this test")
        }
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 780)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilPageVerdict==='safe'", in: webView)
        _ = try await webView.callAsyncJavaScript("globalThis.fetch=async url=>({status:200,url});return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess(); XCTAssertTrue(allowed)
        await store.handleSceneActivity(true, isServiceVisible: true)
        await store.prepareForegroundInteraction()
        _ = try await webView.evaluateJavaScript(Self.snapchatPhotoGroupFixtureScript)
        _ = try await webView.evaluateJavaScript("""
            fixtureMountPhotoGroup(20,false);
            document.getElementById('fixture-photo-group').style.flexDirection='column';
            """)
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export') && [...document.querySelectorAll('.ET_CR img')].every(i=>i.complete)", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export').scrollIntoView({block:'end'})")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export button').getBoundingClientRect().bottom<=innerHeight", in: webView)
        let firstIsOffscreen = try await webView.evaluateJavaScript("document.querySelector('.ET_CR img').getBoundingClientRect().bottom<0") as? Bool
        XCTAssertEqual(firstIsOffscreen, true)
        let buttonReachable = try await webView.evaluateJavaScript("""
            (()=>{const b=document.querySelector('.vigil-snap-group-export button'),r=b.getBoundingClientRect();
              return b.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));})()
            """) as? Bool
        XCTAssertEqual(buttonReachable, true, "The group action stays with the actual pictures and remains tappable")
        webView.becomeFirstResponder()
        store.requestFreshServiceAccessReceipt()
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export button').click()")
        try await waitForJavaScriptCondition("document.querySelector('.vigil-snap-group-export [role=status]').textContent==='20 of 20 photos saved to Camera Roll'", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('.vigil-snap-group-export').scrollIntoView({block:'end'})")
        let attachment = XCTAttachment(image: try await webView.takeSnapshot(configuration: nil))
        attachment.name = "Snapchat photo-specific group save completion"; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertFalse(store.serviceAccessIsSettling, "A stale receipt must be refreshed through live policy before saving")
        await store.handleSceneActivity(false, isServiceVisible: false)
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatGeneratedPortraitStreamKeepsTheWholeFrame() async throws {
        let controller = WKUserContentController()
        let obsoleteBridge = FixtureScriptMessageHandler()
        controller.add(obsoleteBridge, name: "vigilSnapchatCamera")
        controller.addUserScript(WKUserScript(source: #"""
            window.fixtureSensorStreams=[];window.fixtureSensorTimers=[];
            window.fixtureCameras=[{kind:'videoinput',deviceId:'webkit-front'},
              {kind:'videoinput',deviceId:'webkit-back'}];
            Object.defineProperty(navigator, 'mediaDevices', { value: {
              enumerateDevices: async () => fixtureCameras,
              getSupportedConstraints: () => ({ resizeMode: true }),
              getUserMedia: async constraints => {
                window.fixtureCameraRequest=constraints;
                // Generated-stream layout fixture. Physical camera framing must
                // be checked on a phone; this does not emulate its sensor.
                const canvas=document.createElement('canvas');canvas.width=900;canvas.height=1200;
                const g=canvas.getContext('2d');g.fillStyle='#1256ab';g.fillRect(0,0,900,1200);
                g.fillStyle='#ffee00';g.fillRect(0,0,108,1200);
                g.fillStyle='#df635d';g.fillRect(792,0,108,1200);
                window.fixtureSensorCanvas=canvas;
                window.fixtureSensorStream=canvas.captureStream(5);
                // A physical camera keeps delivering frames when the first
                // consumer detaches. Keep this generated stream moving too.
                fixtureSensorTimers.push(setInterval(()=>{g.fillStyle='#1256ab';g.fillRect(108,0,684,1200)},100));
                fixtureSensorStreams.push(fixtureSensorStream);
                return fixtureSensorStream;
              }
            }});
            window.fixtureCaptureAPI=navigator.mediaDevices.getUserMedia;
            window.fixtureEnumerateAPI=navigator.mediaDevices.enumerateDevices;
            """#, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let host = UIViewController(); window.rootViewController = host
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        host.view.addSubview(webView); window.makeKeyAndVisible()
        defer { window.isHidden = true }
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatCameraInstalled === true", in: webView)
        _ = try await webView.callAsyncJavaScript("""
            fixtureOpenSnap();fixtureOpenReplyCamera();
            document.documentElement.dataset.vigilPageVerdict='safe';
            const [preflight,stream]=await Promise.all([
              navigator.mediaDevices.getUserMedia({audio:false,video:true}),
              navigator.mediaDevices.getUserMedia({audio:false,video:{deviceId:{exact:'webkit-back'},width:{ideal:406},height:{ideal:720}}})
            ]);
            preflight.getTracks().forEach(track=>track.stop());
            const video=document.getElementById('local-video');video.dataset.vigilMediaVerdict='safe';
            video.srcObject=stream;await video.play();
            """, arguments: [:], in: nil, contentWorld: .page)
        try await waitForJavaScriptCondition("document.getElementById('local-video').videoHeight === 1200", in: webView)
        let originalCapture = try await webView.callAsyncJavaScript("""
            return [navigator.mediaDevices.getUserMedia!==fixtureCaptureAPI,
              navigator.mediaDevices.enumerateDevices===fixtureEnumerateAPI,
              await navigator.mediaDevices.enumerateDevices()===fixtureCameras,
              document.getElementById('local-video').srcObject===fixtureSensorStreams[1],
              fixtureSensorStreams[1].getVideoTracks()[0].readyState==='live',
              fixtureCameraRequest.video.deviceId.exact==='webkit-back'];
            """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
        XCTAssertEqual(originalCapture, Array(repeating: true, count: 6))
        XCTAssertTrue(obsoleteBridge.messages.isEmpty, "Camera startup must never wait for the removed native backend")
        for width in [320, 390, 430] {
            webView.frame.size.width = CGFloat(width)
            try await waitForJavaScriptCondition("innerWidth === \(width)", in: webView)
            let result = try await webView.callAsyncJavaScript("""
                await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
                fixtureCaptureReply();
                const box=document.querySelector('.AEZEl').getBoundingClientRect();
                return [fixtureCapturedDimensions[0]===900,fixtureCapturedDimensions[1]===1200,
                  Math.abs(box.width-innerWidth)<1,Math.abs(box.height-innerHeight)<1,
                  getComputedStyle(document.getElementById('local-video')).objectFit==='contain',
                  fixtureCapturedPixels.every((v,i)=>Math.abs(v-[255,238,0,255,223,99,93,255][i])<=3),
                  getComputedStyle(document.getElementById('local-video')).visibility==='visible'];
                """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
            XCTAssertEqual(result, Array(repeating: true, count: 7), "\(width)px must retain both portrait camera edges")
            if width == 390 {
                let snapshot = try await webView.takeSnapshot(configuration: nil)
                let attachment = XCTAttachment(image: snapshot)
                attachment.name = "Snapchat generated portrait stream full frame"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        _ = try await webView.evaluateJavaScript("fixtureSensorTimers.forEach(clearInterval);fixtureSensorStreams.forEach(stream=>stream.getTracks().forEach(track=>track.stop()))")
    }

    @MainActor
    func testSnapchatSnapViewerAndReplyCameraUsePhoneFrame() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: #"""
            Object.defineProperty(navigator, 'mediaDevices', { value: {
              getSupportedConstraints: () => ({ resizeMode: true }),
              getUserMedia: async constraints => {
                window.fixtureCameraRequest = constraints;
                return { getVideoTracks: () => [] };
              }
            }});
            """#, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.__vigilSnapchatCameraInstalled && document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        // The real lightbox footer was missing from this fixture. Its flex-grow
        // consumed half the phone despite the outer lightbox filling the screen.
        _ = try await webView.evaluateJavaScript(#"""
            const footerStyle = document.createElement('style');
            footerStyle.textContent = `.P5ZpW{flex:1 0 auto;display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:36px;width:310px;align-self:center;padding:8px 8px 0;background:var(--sigMain)}.P5ZpW>.oEzkH{position:relative;flex:content;display:flex;align-items:center;justify-content:space-around;min-height:36px;width:100%;gap:3px}.IHkYr{display:flex;margin-bottom:6px}`;
            void document.head.appendChild(footerStyle);
            """#)
        for width in [320, 390, 430] {
            webView.frame.size = CGSize(width: width, height: 780)
            try await waitForJavaScriptCondition("innerWidth === \(width)", in: webView)
            for split in ["rows", "columns"] {
                _ = try await webView.evaluateJavaScript("""
                    fixtureOpenSnap('\(split)');
                    document.querySelector('.ecBYF').insertAdjacentHTML('beforeend',
                      '<div class="P5ZpW"><div class="IHkYr"><button>❤️</button><button>👍</button></div><div class="oEzkH"><div role="textbox" contenteditable="true" aria-label="Reply to Snap">Reply to Snap</div><button>Save</button></div></div>');
                    """)
                try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-media=viewer]') !== null", in: webView)
                let viewer = try await webView.callAsyncJavaScript("""
                    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                    const player = document.querySelector('.b2f4R').getBoundingClientRect();
                    const reply = document.getElementById('fixture-reply-snap');
                    const r = reply.getBoundingClientRect();
                    const target = document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);
                    const footer = document.querySelector('.P5ZpW').getBoundingClientRect();
                    return [player.width >= innerWidth-1, player.height >= innerHeight-1,
                      getComputedStyle(document.querySelector('.ChLAv')).display === 'none',
                      reply.contains(target), document.documentElement.scrollWidth <= innerWidth,
                      footer.height <= 132 && footer.bottom <= innerHeight+1];
                    """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
                XCTAssertEqual(viewer, Array(repeating: true, count: 6), "\(width)px, \(split)")
            }
        }
        let privacy = try await webView.evaluateJavaScript("""
            (() => {
              document.querySelector('.ecBYF').classList.add('ATeie');
              const shield = document.querySelector('.ecBYF > .ejVI4');
              shield.style.display = 'grid';
              const image = document.getElementById('fixture-snap-image');
              const r = image.getBoundingClientRect();
              const result = [getComputedStyle(image).filter.includes('blur'),
                document.elementFromPoint(r.left+r.width/2,r.top+r.height/2) === shield];
              shield.style.display = 'none';
              document.querySelector('.ecBYF').classList.remove('ATeie');
              document.querySelector('.ecBYF > .eNF_J').style.display = 'grid';
              result.push(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2).classList.contains('eNF_J'));
              document.querySelector('.ecBYF > .eNF_J').style.display = 'none';
              return result;
            })()
            """) as? [Bool]
        XCTAssertEqual(privacy, [true, true, true])
        _ = try await webView.evaluateJavaScript("document.getElementById('fixture-reply-snap').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-media=camera]') !== null", in: webView)
        for height in [780, 420] {
            webView.frame.size.height = CGFloat(height)
            try await waitForJavaScriptCondition("innerHeight === \(height)", in: webView)
            let camera = try await webView.callAsyncJavaScript("""
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                await navigator.mediaDevices.getUserMedia({ audio:false, video: {
                  width:{ideal:406}, height:{ideal:720}, aspectRatio:{exact:9/16}, deviceId:{exact:'selected-camera'}
                }});
                const box = document.querySelector('.AEZEl').getBoundingClientRect();
                const video = document.getElementById('local-video');
                const close = document.getElementById('fixture-close-camera');
                const r = close.getBoundingClientRect();
                return [Math.abs(box.width-innerWidth)<1 && Math.abs(box.height-innerHeight)<1,
                  getComputedStyle(video).objectFit === 'contain',
                  !('aspectRatio' in fixtureCameraRequest.video) && fixtureCameraRequest.video.width.ideal === 1280
                    && fixtureCameraRequest.video.height.ideal === 720 && fixtureCameraRequest.audio === false,
                  fixtureCameraRequest.video.deviceId.exact === 'selected-camera',
                  close.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2))];
                """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
            XCTAssertEqual(camera, Array(repeating: true, count: 5), "\(height)px")
        }
        _ = try await webView.evaluateJavaScript("document.getElementById('fixture-close-camera').click()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-media=viewer]') !== null", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('fixture-close-snap').click()")
        try await waitForJavaScriptCondition("!document.querySelector('[data-vigil-snap-media]') && getComputedStyle(document.querySelector('.ChLAv')).visibility === 'visible'", in: webView)
    }


    @MainActor
    func testSnapchatIncomingAndOngoingCallsAndLoadingSnapsFillPhone() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture + Self.snapchatCallFixture,
            baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-layout=feed]') !== null", in: webView)
        for width in [320, 390, 430] {
            webView.frame.size.width = CGFloat(width)
            try await waitForJavaScriptCondition("innerWidth === \(width)", in: webView)
            for kind in ["hpge3", "Rnl06", "PvwWu"] {
                _ = try await webView.evaluateJavaScript("fixtureOpenCall('\(kind)')")
                let state = try await webView.callAsyncJavaScript("""
                    await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
                    return fixtureCallGeometry();
                    """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
                XCTAssertGreaterThanOrEqual(state?["width"] as? Double ?? 0, Double(width - 1), kind)
                XCTAssertGreaterThanOrEqual(state?["height"] as? Double ?? 0, 779, kind)
                XCTAssertEqual(state?["inline"] as? Bool, true, kind)
                XCTAssertEqual(state?["covered"] as? Bool, false, kind)
                XCTAssertEqual(state?["overflow"] as? Bool, false, kind)
                if kind != "hpge3" {
                    XCTAssertGreaterThanOrEqual(state?["remoteWidth"] as? Double ?? 0, Double(width - 30), kind)
                    XCTAssertGreaterThanOrEqual(state?["remoteHeight"] as? Double ?? 0, 600, kind)
                }
                _ = try await webView.evaluateJavaScript("fixtureCloseCall()")
            }
        }
        _ = try await webView.evaluateJavaScript("fixtureOpenLoadingSnap()")
        let loading = try await webView.callAsyncJavaScript("""
            await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
            const r = document.querySelector('.ecBYF').getBoundingClientRect();
            return r.width >= 429 && r.height >= 779
              && getComputedStyle(document.querySelector('.ChLAv')).display === 'none';
            """, arguments: [:], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(loading, true, "Loading/away Snap must not wait for the inner player before filling the phone")
        _ = try await webView.evaluateJavaScript("fixtureCloseSnap();fixtureOpenCall('Rnl06');fixtureOpenSnap('rows')")
        try await waitForJavaScriptCondition("""
            document.querySelector('[data-vigil-snap-media=viewer]') !== null
              && document.querySelector('.ecBYF').getBoundingClientRect().height >= 779
              && getComputedStyle(document.getElementById('fixture-call')).display === 'none'
            """, in: webView)
        _ = try await webView.evaluateJavaScript("fixtureCloseSnap()")
        try await waitForJavaScriptCondition("document.querySelector('[data-vigil-snap-media=call]') !== null && fixtureCallGeometry().height >= 779", in: webView)
        _ = try await webView.evaluateJavaScript("fixtureOpenCall('PvwWu',true)")
        try await waitForJavaScriptCondition("fixtureCallGeometry().height >= 779 && fixtureHangupReachable()", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('fixture-hangup').click()")
        try await waitForJavaScriptCondition("!document.getElementById('fixture-call')", in: webView)
    }

    func testSnapchatCallDiagnosticsExcludePrivateContentAndUnboundedValues() {
        let result = SocialWebViewStore.sanitizedSnapchatCallDiagnostics([
            "presentation": "call", "session": "play-and-record", "shells": 1,
            "audio": 2, "playing": 1, "muted": -1, "live": 1000,
            "caller": "Private name", "conversationURL": "https://example.com/private",
            "deviceId": "private-device", "pixels": "private-frame"
        ])
        XCTAssertEqual(Set(result.keys), Set(["presentation", "session", "shells", "audio", "playing"]))
        XCTAssertTrue(SocialWebViewStore.sanitizedSnapchatCallDiagnostics([
            "presentation": "private", "session": "private", "audio": Double.nan
        ]).isEmpty)
    }

    @MainActor
    func testSnapchatRealWebRTCCallAudioRespectsPreferenceAndSuspension() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 780)
        let window = UIWindow(frame: webView.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIViewController(); window.rootViewController = host
        host.view.addSubview(webView); window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString(Self.snapchatMobileShellFixture + Self.snapchatCallFixture,
            baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilPageVerdict === 'safe'", in: webView)
        _ = try await webView.callAsyncJavaScript("globalThis.fetch=async url=>({status:200,url}); return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess()
        XCTAssertTrue(allowed)
        await store.handleSceneActivity(true, isServiceVisible: true)
        await store.prepareForegroundInteraction()
        let result = try await webView.callAsyncJavaScript("""
            fixtureOpenCall('Rnl06');
            await fixtureStartLoopback();
            return await fixtureLoopbackResult();
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        XCTAssertGreaterThan(result?["energy"] as? Double ?? 0, 0.005, "Real WebRTC must deliver non-silent remote audio")
        XCTAssertEqual(result?["paused"] as? Bool, false)
        XCTAssertEqual(result?["muted"] as? Bool, false)
        XCTAssertEqual(result?["videoWidth"] as? Int, 320)
        XCTAssertEqual(result?["videoHeight"] as? Int, 480)
        _ = try await webView.evaluateJavaScript("window.__vigilSetAudioPreference(false)")
        try await waitForJavaScriptCondition("fixtureLoopback.media.muted && fixtureLoopback.context.state === 'suspended'", in: webView)
        _ = try await webView.evaluateJavaScript("window.__vigilSetAudioPreference(true)")
        try await waitForJavaScriptCondition("!fixtureLoopback.media.muted && fixtureLoopback.context.state === 'running'", in: webView)
        store.suspendAllMedia(relinquishExternalPlayback: false)
        // Native WebKit suspension can interrupt an AudioContext before the
        // page's suspend() resolves. Verify that both tracks and audio time stop.
        try await waitForJavaScriptCondition("""
            fixtureLoopback.media.paused && fixtureLoopback.video.paused &&
              ['interrupted','suspended'].includes(fixtureLoopback.context.state)
            """, in: webView)
        let stopped = try await webView.callAsyncJavaScript("""
            const {context, media, video} = fixtureLoopback;
            const time = context.currentTime;
            await new Promise(resolve => setTimeout(resolve, 150));
            return media.paused && video.paused && context.currentTime === time;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(stopped as? Bool, true)
        _ = try await webView.callAsyncJavaScript("await fixtureStopLoopback(); return true;",
            arguments: [:], in: nil, contentWorld: .page)
        withExtendedLifetime(store) {}
    }

    // Selectors and desktop geometry verified against public client 02365173.
    // Fictional peers; generated media never contacts Snapchat or uses hardware.
    private static let snapchatCallFixture = #"""
    <style>
    .Rnl06{grid-area:secondary}.PvwWu{grid-area:main}.hpge3{position:fixed;width:300px;height:528px;right:0;align-self:center;z-index:103}
    .WcgH9{grid-template-rows:60px minmax(0,1fr)}.wUTRn{display:flex;align-items:center;justify-content:flex-end;padding:8px}.wUTRn button{min-height:44px;background:#d12c4c;color:#fff;padding:8px 16px}
    .OJ_8M{display:flex;flex-direction:column;width:100%;height:100%;background:#121212;color:#fff}
    .TptKW{display:flex;flex-direction:column;border-radius:10px;padding:12px;box-sizing:border-box;background:#1e1e1e;border:1px solid #333;padding-bottom:70px}.TptKW>*{margin-bottom:10px}
    .Nmv1s{flex:1;max-height:100%;overflow:hidden;position:relative;background:transparent;border:none}.TaVJ0{height:100%}
    .aflHs{display:flex;height:100%;align-items:center;justify-content:center;padding:5px;overflow:hidden}
    .oZElr{max-width:100%;height:100%;box-sizing:border-box;display:grid;align-items:center}
    .rhTUy{position:relative;align-items:center;aspect-ratio:.6111111111}
    .BS_OD{display:grid;align-items:flex-end}.oKUDa{aspect-ratio:1.1111111111;grid-template:'p1 user' 1fr/2fr 1fr}
    .BS_OD>div{box-sizing:border-box;width:100%;max-height:100%;padding:.5vw;position:relative}.BS_OD>div>div{border-radius:10px;display:flex;justify-content:center;align-items:center;height:100%;flex:1}
    .BS_OD>div:nth-child(2){grid-area:p1}.BS_OD .XGsyQ{grid-area:user;z-index:1}
    .c9EV9,.GKDy4{width:100%;height:100%;position:relative;overflow:hidden;background:#28485b;border-radius:15px}.BS_OD video{width:100%;height:100%;object-fit:cover}
    .fixture-call-controls{display:flex;flex:0 0 48px;gap:12px;justify-content:center}.fixture-call-controls button{min-width:80px;min-height:44px;background:#48535b;color:#fff}.fixture-call-controls button:last-child{background:#d12c4c}
    </style><script>
    function fixtureCloseCall(){document.querySelectorAll('#fixture-call,.Vbjsg>.wUTRn').forEach(e=>e.remove());document.querySelector('.Vbjsg').classList.remove('WcgH9');document.querySelector('._XMCw').style.cssText=''}
    function fixtureOpenCall(kind='Rnl06',externalHeader=false){
      fixtureCloseSnap();fixtureCloseCall();
      const call=document.createElement('div');call.id='fixture-call';call.className=kind;
      call.innerHTML=`<div class="OJ_8M"><div class="${kind==='hpge3'?'TaVJ0':'Nmv1s'} TptKW">${kind==='hpge3'?'<div>Alex is calling…</div>':''}<div class="aflHs" data-bp="compact"><div class="oZElr XZxfd rhTUy"><div class="BS_OD oKUDa"><div class="XGsyQ"><div><div class="c9EV9"><div class="GKDy4">You</div></div></div></div><div><div><div class="c9EV9"><div class="GKDy4"><video id="fixture-call-video" autoplay muted></video></div></div></div></div></div></div></div><div class="fixture-call-controls"><button id="fixture-call-action" onclick="window.fixtureCallAction=true">${kind==='hpge3'?'Join':'Mute'}</button><button onclick="fixtureCloseCall()">${kind==='hpge3'?'Not Now':'End'}</button></div></div></div>`;
      document.querySelector('._XMCw').style.cssText='grid-template-areas:"secondary" "main";grid-template-columns:minmax(0,1fr);grid-template-rows:minmax(0,1fr) minmax(0,1fr);gap:8px';
      document.querySelector('._XMCw').appendChild(call);
      if(externalHeader){document.querySelector('.Vbjsg').classList.add('WcgH9');
        document.querySelector('.Vbjsg').insertAdjacentHTML('afterbegin','<div class="wUTRn"><button id="fixture-hangup" onclick="fixtureCloseCall()">Hang up</button></div>');
        call.querySelector('.fixture-call-controls button:last-child').remove();}
    }
    function fixtureHangupReachable(){const b=document.getElementById('fixture-hangup'),r=b.getBoundingClientRect();return r.width>0 && r.height>=44 && b.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2));}
    function fixtureCallGeometry(){
      const root=document.getElementById('fixture-call'),box=root.getBoundingClientRect(),remote=root.querySelector('.BS_OD>div:nth-child(2)').getBoundingClientRect();
      const control=document.getElementById('fixture-call-action'),r=control.getBoundingClientRect();
      return {width:box.width,height:box.height,remoteWidth:remote.width,remoteHeight:remote.height,
        inline:document.getElementById('fixture-call-video').playsInline,
        covered:!control.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)),
        overflow:document.documentElement.scrollWidth>innerWidth};
    }
    function fixtureOpenLoadingSnap(){fixtureOpenSnap('rows');document.querySelector('.RdKti').remove();}
    async function fixtureStartLoopback(){
      const context=new AudioContext();await context.resume();
      const oscillator=context.createOscillator();oscillator.frequency.value=440;
      const gain=context.createGain();gain.gain.value=.1;oscillator.connect(gain);
      const send=context.createMediaStreamDestination();gain.connect(send);oscillator.start();
      const canvas=document.createElement('canvas');canvas.width=320;canvas.height=480;
      const paint=()=>{const g=canvas.getContext('2d');g.fillStyle='#84b4d4';g.fillRect(0,0,320,480);
        g.fillStyle='#f4b942';g.fillRect(0,0,40,480);g.fillStyle='#df635d';g.fillRect(280,0,40,480)};
      paint();const videoStream=canvas.captureStream(5),videoTimer=setInterval(paint,200);
      for(const track of videoStream.getTracks())send.stream.addTrack(track);
      const a=new RTCPeerConnection({iceServers:[]}),b=new RTCPeerConnection({iceServers:[]});
      a.onicecandidate=e=>{if(e.candidate)b.addIceCandidate(e.candidate).catch(()=>{})};
      b.onicecandidate=e=>{if(e.candidate)a.addIceCandidate(e.candidate).catch(()=>{})};
      const received=new Promise(resolve=>b.ontrack=e=>resolve(e.streams[0]));
      for(const track of send.stream.getTracks())a.addTrack(track,send.stream);
      await a.setLocalDescription(await a.createOffer());await b.setRemoteDescription(a.localDescription);
      await b.setLocalDescription(await b.createAnswer());await a.setRemoteDescription(b.localDescription);
      const stream=await received,media=document.createElement('audio');media.id='fixture-remote-audio';media.autoplay=true;
      document.getElementById('fixture-call').prepend(media);media.srcObject=stream;
      // React mounts/ref-assigns before its media effects. Let the insertion
      // hold and asynchronous classification finish before explicit play().
      await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));await media.play();
      const video=document.getElementById('fixture-call-video');video.srcObject=stream;await video.play();
      const analyser=context.createAnalyser();context.createMediaStreamSource(stream).connect(analyser);
      window.fixtureLoopback={context,oscillator,a,b,media,analyser,video,videoStream,videoTimer};
    }
    async function fixtureLoopbackResult(){
      // WebRTC can deliver audio before the first decoded video frame.
      // Keep the existing audio warm-up and bound the metadata wait.
      await new Promise(r=>setTimeout(r,1000));
      for(let i=0;i<60 && !fixtureLoopback.video.videoWidth;i++)await new Promise(r=>setTimeout(r,50));
      const {media,analyser}=fixtureLoopback,values=new Float32Array(analyser.fftSize);analyser.getFloatTimeDomainData(values);
      return {energy:Math.sqrt(values.reduce((s,x)=>s+x*x,0)/values.length),paused:media.paused,muted:media.muted,
        videoWidth:fixtureLoopback.video.videoWidth,videoHeight:fixtureLoopback.video.videoHeight};
    }
    async function fixtureStopLoopback(){const f=fixtureLoopback;f.oscillator.stop();clearInterval(f.videoTimer);
      f.videoStream.getTracks().forEach(t=>t.stop());f.a.close();f.b.close();f.media.remove();await f.context.close();}
    </script>
    """#

    private static let snapchatMobileShellFixture = #"""
    <!doctype html><html theme="light"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
    /* Structural fixture from Snapchat Web client 9a9dc856. Fictional contacts;
       original selectors and 74px virtual-list geometry, with no network/account. */
    :root{--sigMain:#fff;--sigSurface:#fff;--sigTextPrimary:#16191c;--sigTextSecondary:#656d78;--sigDivider:#eee;--sigTextField:#f2f3f5;font-family:-apple-system,BlinkMacSystemFont,sans-serif;color:var(--sigTextPrimary);background:var(--sigMain)}
    :root[theme=dark]{--sigMain:#121212;--sigSurface:#161616;--sigTextPrimary:#eee;--sigTextSecondary:#999;--sigDivider:#292929;--sigTextField:#252525;color-scheme:dark}
    *{box-sizing:border-box}body{margin:0}button,input{font:inherit;color:inherit}button{cursor:pointer;border:0;background:transparent;border-radius:24px}button:focus-visible{outline:2px solid #0fadff}button svg{width:24px;height:24px}input{border:0;border-radius:24px;padding:10px 14px;background:var(--sigTextField);width:100%}
    .Fpg8t{position:absolute;inset:0;display:grid;grid-template-columns:340px minmax(0,1fr);overflow:hidden}.BL7do{width:100%;height:100%;display:flex;flex-direction:column;background:var(--sigMain);z-index:1}.XlW_1{display:flex;justify-content:space-between;height:60px;gap:8px;padding:12px;border-bottom:1px solid var(--sigDivider)}.AbUJt,.toJ1p{display:flex;align-items:center;gap:8px}.JM4Qm{display:flex}.yC1EG{display:flex;height:60px;gap:8px;padding:12px;border-bottom:1px solid var(--sigDivider)}nav{flex:1;min-height:0;overflow:auto}.O4POs{display:flex;align-items:center;justify-content:space-between;padding:0 12px;cursor:pointer;height:74px;width:340px;border-bottom:.5px solid var(--sigDivider);background:var(--sigSurface)}.LNwMF{width:54px;height:54px;border-radius:50%;background:#eee6ff;display:grid;place-items:center;font-size:28px;flex-shrink:0}.BbZFb{display:flex;flex-direction:column;flex:1;height:54px;width:0;margin-inline-start:10px;justify-content:space-evenly}.BbZFb strong{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.status{display:flex;align-items:center;gap:6px;font-size:13px;color:var(--sigTextSecondary)}.status i{width:9px;height:9px;border:1.5px solid #0fadff;border-radius:2px}.status.unread{color:#0fadff}.status.unread i{background:#0fadff}.w15C2{display:flex;flex-shrink:0;margin-inline-start:12px}.Vbjsg{display:grid;min-height:0;padding:0 10px 10px;grid-template-rows:minmax(0,1fr)}._XMCw{display:grid;grid-template-rows:minmax(0,1fr);padding-inline-end:10px;max-height:100vh}.ChLAv{grid-area:1/1;min-height:0}.aXEpU{height:100%;display:flex;flex-direction:column}.k1IaM{display:flex;align-items:center;justify-content:space-between;height:60px;padding:12px}.iLVEm{display:flex;align-items:center;gap:8px;min-width:0}.NvRM8{height:100%;border:1px solid var(--sigDivider);border-radius:12px;display:flex;flex-direction:column;overflow:hidden;background:var(--sigSurface)}.messages{flex:1;min-height:0;overflow:auto;padding:18px 16px}.message{padding-left:12px;border-left:2px solid #0fadff;margin:14px 0;line-height:1.5}.message.me{border-color:#f23c57}.message b{font-size:11px;letter-spacing:.6px;color:#0fadff}.message.me b{color:#f23c57}.sT7ta{padding:8px 10px 20px;background:var(--sigMain)}.composer-row{display:flex;align-items:center;gap:8px}.composer-row button{flex-shrink:0;width:36px;height:44px}.euyIb{font-size:16px;min-height:38px;max-height:100px;overflow:auto;flex:1;border-radius:24px;background:var(--sigTextField);padding:10px 14px}.euyIb:empty:before{content:'Send a chat';color:var(--sigTextSecondary)}.landing{display:grid;place-items:center;height:100%;background:#f4f4f4;color:#333}
    .LtQF8{position:fixed;align-self:flex-start;top:8px;z-index:102}.sjdIo{position:relative;z-index:200}.c9yiB{height:95vh;width:327px;background:var(--sigMain);border:1px solid var(--sigDivider);border-radius:12px;display:flex;flex-direction:column;padding:12px}.tZiHC{width:100%}.buksD{overflow-x:hidden;scrollbar-width:none}.zYgGl{z-index:200;width:320px}.JB8Z3{display:flex;flex-direction:column;gap:12px;padding:12px;width:100%;max-height:90vh;background:var(--sigMain);border:1px solid var(--sigDivider);border-radius:12px}.Vbjsg{z-index:1}
    @media(max-width:850px){.LtQF8{top:44px;left:98px}.BL7do{z-index:3}.Fpg8t{grid-template-columns:82px minmax(0,1fr)}.BbZFb,.w15C2,.yC1EG,.KcY9t{display:none}.O4POs{width:100%}.LsbRg{position:absolute;right:-18px}.k1IaM{padding-inline-start:34px}}
    .aXEpU{will-change:transform}
    /* Current client b00815e2 message actions: the menu wrapper and quoted preview
       have no background; only the small desktop action groups paint a surface. */
    .NvRM8{position:relative}.MOJCa{position:absolute;inset:0;z-index:1;width:100%;height:100%;background:transparent}.MOJCa .IxaB_{position:absolute;display:flex;flex-direction:column;gap:8px}.MOJCa :is(.DPxkw,.c6OV2){background:var(--sigMain);border-radius:10px;box-shadow:0 0 8px #0002}.DPxkw ul{display:flex;gap:2px;margin:3px;padding:0;list-style:none}.DPxkw button{padding:0;width:28px;height:32px}.lF7xe{display:flex;align-items:center;gap:10px;padding:12px;color:var(--sigTextSecondary);cursor:pointer}.Hts9j{border-bottom:.5px solid var(--sigDivider)}.oqVsN{margin:14px;padding:12px;border:1px solid var(--sigDivider);border-radius:10px;position:relative}.ZvWBE{position:absolute;top:-6px;right:-6px;min-width:22px;min-height:22px;padding:0;background:var(--sigMain)}.gFryU{height:36px;display:flex;background:var(--sigMain);border-radius:30px;padding:0 8px;gap:3px}.gPAXk{height:36px}.NcaQH{height:36px;border:0;background:none;padding:2px;display:flex;align-items:center}
    /* Media shell observed in client a4b70008: the secondary grid track and
       desktop lightbox gutters are deliberately retained to reproduce the bug. */
    .S4e9r{position:relative;z-index:98;border-top:12px solid var(--sigMain);background:var(--sigMain)}.Mn1n9{grid-area:secondary}.ecBYF{box-sizing:border-box;width:100%;height:100%;display:flex;flex-direction:column;position:absolute;inset:0;gap:12px;align-items:stretch}.RdKti{display:flex;justify-content:center;min-height:0;height:100%;width:auto}.vDdE2{position:relative;display:flex;justify-content:center;align-items:center;margin:0 40px;padding:20px 0 40px;max-height:100%;min-width:0;overflow:hidden}.b2f4R{width:100%;height:100%;min-width:0}.b2f4R img{object-fit:contain}.IbYNR{position:relative;display:flex;overflow:hidden;max-height:100%;justify-content:center;width:100%;height:unset}.IbYNR .dCE9D{position:relative;height:auto;margin:0;width:fit-content;max-height:100%}.QQxLo{height:100%;display:flex;width:36px;align-items:center;flex-shrink:0}.Z8KwB{margin-inline-start:2vh}.fOsry{margin-inline-end:2vh}.hRnph{background:#3338;color:#fff;border-radius:50%;width:36px;height:36px}.ATeie img,.ATeie video{filter:blur(10px)}.ecBYF>.ejVI4,.ecBYF>.eNF_J{position:absolute;inset:0;z-index:10;background:#888;display:grid;place-items:center}.fixture-snap-toolbar{display:flex;justify-content:space-between;color:#fff;background:#222;flex-shrink:0;height:48px}.fixture-snap-toolbar button{min-width:60px}
    .fixture-camera-backdrop{position:fixed;inset:0;z-index:210;display:flex;align-items:center;justify-content:center;background:#0008}.AEZEl{height:90%;display:flex;align-items:center;justify-content:center;padding:0;aspect-ratio:9/16}.acEGc{height:100%;max-width:100%;display:flex;align-items:center;justify-content:center;aspect-ratio:9/16}.aTkGG{width:100%;aspect-ratio:9/16}.VZx_k{display:flex;align-items:center;justify-content:center;width:100%;height:100%}.BN1L1{position:relative;display:flex;align-items:center;justify-content:center;width:100%;height:100%;background:#000;border-radius:15px}.Nuu9e{display:flex;position:relative;width:100%;height:100%;aspect-ratio:9/16}.CYQZP{position:relative;width:100%;height:100%}.lnAeT{width:100%;height:100%;object-fit:cover}.MQv99{position:absolute;top:0;width:100%;z-index:1;display:flex;justify-content:space-between}.MQv99 button,.ph8Kn button{min-width:48px;min-height:48px;color:white;background:#2229}.ph8Kn{position:absolute;bottom:0;width:100%;height:90px;display:flex;justify-content:center;align-items:center;gap:12px}
    </style></head><body>
    <div class="Fpg8t" id="shell"><aside class="BL7do">
    <header class="XlW_1"><div class="AbUJt"><button aria-label="Profile" onclick="window.profileOpened=true" style="background:#fffc00;width:40px;height:40px;color:#16191c">☺</button></div><div class="JM4Qm">Snapchat</div><div class="toJ1p"><div class="KcY9t"><button title="View friend requests" onclick="toggleFriends()">♧</button></div><div class="LsbRg"><button title="New Chat" onclick="openNewChat()">✎</button></div></div></header>
    <div class="yC1EG"><input role="searchbox" data-testid="app.feed.Search" placeholder="Search" aria-label="Search"></div>
    <nav aria-label="Chat feed"><div role="list" id="friends"></div></nav>
    <button aria-label="Spotlight" id="restricted">Spotlight</button><a href="/discover/test" id="discover">Discover</a>
    </aside><main class="Vbjsg"><div class="_XMCw"><div class="ChLAv" id="conversation"><div class="landing">Snapchat for Web</div></div></div></main></div><div id="portal-container"></div>
    <script>
    const contacts=[['Alex','New Chat','👩🏻','unread'],['Jordan','Received · 12m','🧑🏽',''],['Sam','Opened · 1h','👨🏼',''],['Weekend plans','Received · 2h','👥',''],['Taylor','Delivered · 3h','👩🏾',''],['Morgan','Opened · 5h','🧑🏻',''],['Casey','Received · 1d','👨🏽',''],['Riley','Opened · 1d','👩🏼','']];
    document.getElementById('friends').innerHTML=contacts.map(([name,status,avatar,unread],i)=>`<div role="listitem" style="height:74px"><div class="O4POs" role="button" tabindex="0" aria-labelledby="title-${i}" onclick="openChat('${name}')"><div class="LNwMF">${avatar}</div><div class="BbZFb"><strong id="title-${i}">${name}</strong><span class="status ${unread}"><i></i>${status}</span></div><div class="w15C2"><button aria-label="Camera" onclick="event.stopPropagation(); window.cameraOpened=true">◎</button></div></div></div>`).join('');
    function openChat(name){history.pushState({},'', '/web/fixture-conversation');document.getElementById('conversation').innerHTML=`<div class="aXEpU"><header class="k1IaM"><div class="iLVEm"><button class="enQRR" title="Close Chat" aria-label="Back to chats" onclick="closeChat()">❮</button><b>${name}</b></div><div><button aria-label="Audio call" onclick="window.callOpened=true">♧</button><button aria-label="Video call" onclick="window.videoOpened=true">▣</button></div></header><div class="NvRM8"><div class="IBqK8 messages"><p style="text-align:center;font-size:11px;color:var(--sigTextSecondary)">TODAY</p><div class="message"><b>${name.toUpperCase()}</b><div>Want to grab coffee later?</div></div><div class="message me"><b>ME</b><div>Sounds good! Around 3?</div></div><div class="message"><b>${name.toUpperCase()}</b><div>Perfect, see you there ☕</div></div></div><div class="sT7ta"><div class="composer-row"><button aria-label="Camera" onclick="window.cameraOpened=true">◎</button><div class="euyIb" role="textbox" contenteditable="true" aria-label="Send a chat"></div><button aria-label="Send" onclick="window.fixtureSent=document.querySelector('[contenteditable]').textContent">➤</button></div></div></div></div>`}
    function closeChat(){closeDialog();history.pushState({},'', '/web/');document.getElementById('conversation').innerHTML='<div class="landing">Snapchat for Web</div>'}
    function closeDialog(){document.querySelector('.LtQF8')?.remove()}
    function openDialog(content){closeDialog();const panel=document.createElement('div');panel.className='LtQF8';panel.innerHTML=content;document.querySelector('._XMCw').appendChild(panel)}
    function fixtureAddFriend(){window.friendAdded=document.querySelector('.JB8Z3 input').value}
    function toggleFriends(){if(document.querySelector('.zYgGl')){closeDialog();return}window.friendsOpened=true;openDialog('<div class="zYgGl"><div class="JB8Z3"><span>Add Friends</span><input aria-label="Find friends" placeholder="Search by username"><div class="tZiHC"><div class="buksD" style="max-height:65vh;overflow-y:auto"><button onclick="fixtureAddFriend()">Add</button><div style="height:600px">Other matching friends</div></div></div></div></div>')}
    function openNewChat(){if(document.querySelector('.c9yiB')){closeDialog();return}openDialog('<div class="sjdIo"><div class="c9yiB"><button onclick="closeDialog()">Cancel</button><input data-testid="app.users.chooseUsers.CreateConversation.Search" placeholder="To:"></div></div>')}
    function fixtureOpenMessageMenu(left=innerWidth-15,top=innerHeight-15,portalled=true){
      document.querySelector('.MOJCa')?.remove();
      const backdrop=document.createElement('div');backdrop.className='MOJCa';
      backdrop.onclick=()=>{window.menuDismissed=true;backdrop.remove()};
      backdrop.innerHTML=`<div class="IxaB_" style="left:${left}px;top:${top}px"><div class="DPxkw"><ul>${['❤️','😂','😮','😢','😡','👍'].map(emoji=>`<li><button aria-label="React ${emoji}" onclick="window.fixtureReaction='${emoji}'">${emoji}</button></li>`).join('')}</ul></div><div class="c6OV2"><div class="lF7xe" onclick="window.fixtureSaved=true">Save in Chat</div><div class="lF7xe" id="fixture-reply" onclick="fixtureShowReply()">Reply</div><div class="lF7xe" onclick="window.fixtureCopied=true">Copy Text</div></div></div>`;
      (portalled ? document.getElementById('portal-container') : document.querySelector('.NvRM8')).appendChild(backdrop);
    }
    function fixtureShowReply(){
      document.querySelector('.Hts9j')?.remove();
      const preview=document.createElement('div');preview.className='Hts9j';
      preview.innerHTML='<div class="oqVsN"><button class="ZvWBE" aria-label="Cancel reply" onclick="this.closest(\'.Hts9j\').remove();window.replyCancelled=true">×</button><b>ALEX</b><div id="fixture-quote">Want to grab coffee later?</div></div>';
      document.querySelector('.sT7ta').prepend(preview);
      document.querySelector('[contenteditable]').focus();
    }
    function fixtureMediaImage(width,height){return 'data:image/svg+xml,'+encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}"><rect width="100%" height="100%" fill="#84b4d4"/><rect x="0" y="0" width="12%" height="100%" fill="#f4b942"/><rect x="88%" y="0" width="12%" height="100%" fill="#df635d"/><circle cx="50%" cy="42%" r="18%" fill="#d5e6ef"/><text x="50%" y="75%" text-anchor="middle" font-family="sans-serif" font-size="${width/22}">COMPLETE FRAME</text></svg>`)}
    function fixtureOpenSnap(split='rows',width=900,height=1600){
      if(!document.querySelector('.aXEpU'))openChat('Alex');
      fixtureCloseSnap();
      const grid=document.querySelector('._XMCw');
      grid.style.cssText=split==='rows'?'grid-template-areas:"secondary" "main";grid-template-columns:minmax(0,1fr);grid-template-rows:minmax(0,1fr) minmax(0,1fr);gap:8px':'grid-template-areas:"main secondary";grid-template-columns:minmax(0,500px) minmax(60%,1fr);grid-template-rows:minmax(0,1fr);gap:8px';
      document.querySelector('.ChLAv').style.gridArea='main';
      grid.insertAdjacentHTML('beforeend',`<div class="S4e9r Mn1n9"><div class="ecBYF"><div class="fixture-snap-toolbar eox9R"><button id="fixture-close-snap" onclick="fixtureCloseSnap()">Back</button><span>Alex</span><button id="fixture-reply-snap" onclick="fixtureOpenReplyCamera()">Reply</button></div><div class="RdKti" aria-label="media content"><div class="QQxLo Z8KwB"><button class="hRnph" aria-label="previous" onclick="window.fixturePrevious=true">❮</button></div><div class="vDdE2 hJysT" style="aspect-ratio:${width}/${height}"><div class="b2f4R IbYNR zsqlD" style="aspect-ratio:9/16"><img id="fixture-snap-image" class="dCE9D" style="width:180px;height:320px" alt="Fictional snap" src="${fixtureMediaImage(width,height)}"></div></div><div class="QQxLo fOsry"><button class="hRnph" aria-label="next" onclick="window.fixtureNext=true">❯</button></div></div><div class="ejVI4" style="display:none">Click to view media</div><div class="eNF_J" style="display:none">Screenshot privacy screen</div></div></div>`);
    }
    function fixtureCloseSnap(){document.querySelector('._XMCw > .S4e9r')?.remove();document.querySelector('._XMCw').style.cssText='';document.querySelector('.ChLAv').style.gridArea='1/1'}
    function fixtureOpenReplyCamera(){
      fixtureCloseCamera();
      const backdrop=document.createElement('div');backdrop.className='fixture-camera-backdrop';
      backdrop.innerHTML=`<div class="AEZEl xmrlf"><div class="acEGc" style="aspect-ratio:9/16"><div class="aTkGG" style="aspect-ratio:9/16"><div class="VZx_k"><div class="BN1L1"><div class="Nuu9e"><div class="MQv99"><button id="fixture-close-camera" onclick="fixtureCloseCamera()">Back</button><button id="fixture-switch-camera" onclick="window.fixtureCameraSwitched=true">Flip</button></div><div class="CYQZP"><video id="local-video" class="lnAeT" muted autoplay playsinline poster="${fixtureMediaImage(1200,900)}"></video></div><div class="ph8Kn"><button id="fixture-capture" onclick="fixtureCaptureReply()">Capture</button><button id="fixture-send-camera" onclick="window.fixtureCameraSent=true">Send</button></div></div></div></div></div></div></div>`;
      document.getElementById('portal-container').appendChild(backdrop);
    }
    function fixtureCloseCamera(){document.querySelector('.fixture-camera-backdrop')?.remove()}
    function fixtureCaptureReply(){const video=document.getElementById('local-video'),canvas=document.createElement('canvas');canvas.width=video.videoWidth;canvas.height=video.videoHeight;canvas.getContext('2d').drawImage(video,0,0);window.fixtureCapturedDimensions=[canvas.width,canvas.height];window.fixtureCapturedPixels=[...canvas.getContext('2d').getImageData(0,0,1,1).data,...canvas.getContext('2d').getImageData(canvas.width-1,0,1,1).data]}
    // Synthetic DOM gesture dispatch checks the adapter state machine only; it does
    // not claim to simulate WKWebView's physical scrolling or OS back gesture.
    function fixtureSwipe(selector,points,options={}){const target=document.querySelector(selector);const fire=(type,point,count)=>{const touches=Array.from({length:count},(_,i)=>({identifier:i,target,clientX:point[0]+i,clientY:point[1],pageX:point[0]+i,pageY:point[1]}));const event=new Event(type,{bubbles:true,cancelable:true});Object.defineProperties(event,{touches:{value:type==='touchend'?[]:touches},changedTouches:{value:touches}});target.dispatchEvent(event)};fire('touchstart',points[0],options.startCount||1);for(const point of points.slice(1))fire('touchmove',point,options.moveCount||1);fire(options.cancel?'touchcancel':'touchend',points.at(-1),1)}
    </script></body></html>
    """#

    @MainActor
    func testInstagramReadSurfacesRecoverRealFocusWithoutResettingSession() async throws {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false,
                                      websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .instagram)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = UIViewController()
        window.rootViewController = controller
        webView.frame = window.bounds
        controller.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        // Fictional local state, with no Instagram account or read-ack requests.
        // Recover native document focus; leave all unread decisions to the site.
        webView.loadHTMLString("""
            <html><body><main>
              <h1>Messages</h1><div id="unread">2 new messages</div>
              <textarea id="draft">Unsent reply</textarea>
            </main><script>
              window.fixtureFocusEvents = 0;
              window.addEventListener('focus', () => fixtureFocusEvents++);
              window.fixtureReady = true;
            </script></body></html>
            """, baseURL: URL(string: "https://www.instagram.com/direct/inbox/")!)
        try await waitForJavaScriptCondition("window.fixtureReady === true && document.readyState === 'complete'", in: webView)
        _ = try await webView.callAsyncJavaScript(
            "globalThis.fetch = async url => ({status:200,url}); return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)

        let otherResponder = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        controller.view.addSubview(otherResponder)
        for path in ["/direct/inbox/", "/direct/t/123/", "/accounts/activity/"] {
            _ = try await webView.evaluateJavaScript("history.replaceState({}, '', '\(path)')")
            XCTAssertTrue(otherResponder.becomeFirstResponder())
            try await waitForJavaScriptCondition("!document.hasFocus()", in: webView)
            let allowed = await store.confirmServiceAccess()
            XCTAssertTrue(allowed)
            // Hidden, backgrounded and restricted companions cannot take focus.
            await store.handleSceneActivity(true, isServiceVisible: false)
            await store.prepareForegroundInteraction()
            XCTAssertTrue(otherResponder.isFirstResponder)
            await store.handleSceneActivity(false, isServiceVisible: true)
            await store.prepareForegroundInteraction()
            XCTAssertTrue(otherResponder.isFirstResponder)
            store.accessRestriction = { true }
            await store.handleSceneActivity(true, isServiceVisible: true)
            await store.prepareForegroundInteraction()
            XCTAssertTrue(otherResponder.isFirstResponder)
            store.accessRestriction = nil
            store.requestFreshServiceAccessReceipt()
            await store.prepareForegroundInteraction()
            XCTAssertTrue(otherResponder.isFirstResponder, "An unverified session must not take focus")

            let reconfirmed = await store.confirmServiceAccess()
            XCTAssertTrue(reconfirmed)
            store.suspendAllMedia(relinquishExternalPlayback: false)
            await store.prepareForegroundInteraction()
            let focused = try await webView.evaluateJavaScript("document.hasFocus()") as? Bool
            XCTAssertEqual(focused, true, "Instagram's visible \(path) needs real WebKit focus before interaction")
            let unchanged = try await webView.evaluateJavaScript("""
                document.getElementById('unread').textContent === '2 new messages'
                  && document.getElementById('draft').value === 'Unsent reply'
                """) as? Bool
            XCTAssertEqual(unchanged, true, "Focus recovery must preserve unread state and unsent replies")
            let events = try await webView.evaluateJavaScript("fixtureFocusEvents") as? Int
            await store.prepareForegroundInteraction()
            let repeatedEvents = try await webView.evaluateJavaScript("fixtureFocusEvents") as? Int
            XCTAssertEqual(repeatedEvents, events, "Periodic access checks must not keep refocusing the page")
        }
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatGroupChatRecoversRealFocusWithoutRemovingPrivacyScreen() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = controller
        webView.frame = window.bounds
        controller.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        // Client b00815e2 renders ejVI4 when real document focus is lost.
        // Fictional group members and no account, message or network requests.
        webView.loadHTMLString(Self.snapchatMobileShellFixture, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilPageVerdict === 'safe'", in: webView)
        _ = try await webView.callAsyncJavaScript(
            "globalThis.fetch = async url => ({status:200,url}); return true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let allowed = await store.confirmServiceAccess()
        XCTAssertTrue(allowed)
        await store.handleSceneActivity(true, isServiceVisible: true)
        _ = try await webView.evaluateJavaScript("""
            // Match the client's presence states, including the stale/initial
            // away timestamp that requires a real click AFTER focus returns.
            window.fixturePresence = 'away';
            window.fixtureLastPresentBlur = 0;
            window.updatePrivacy = () => {
              const chat = document.querySelector('.NvRM8');
              if (!chat) return;
              chat.querySelector('.ejVI4')?.remove();
              if (fixturePresence !== 'present') {
                const shield = document.createElement('div');
                shield.className = 'ejVI4';
                shield.style.cssText = 'position:absolute;inset:0;background:#ddd;display:grid;place-items:center';
                shield.innerHTML = '<div class="RZoOk">Jordan, Sam<h3>You are no longer present.</h3></div>';
                chat.querySelector('.IBqK8').appendChild(shield);
              }
            };
            window.addEventListener('focus', () => {
              fixturePresence = Date.now() - fixtureLastPresentBlur < 60000 ? 'present' : 'awaiting-reactivation';
              updatePrivacy();
            });
            window.addEventListener('blur', () => {
              if (document.hasFocus()) return;
              if (fixturePresence === 'present') fixtureLastPresentBlur = Date.now();
              fixturePresence = 'away';
              updatePrivacy();
            });
            window.addEventListener('click', () => {
              fixturePresence = 'present';
              updatePrivacy();
            }, true);
            """)
        // A retained native control can own focus while a chat mounts. Only
        // actual WebKit focus may reactivate the client's own privacy screen.
        let otherResponder = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        controller.view.addSubview(otherResponder)
        XCTAssertTrue(otherResponder.becomeFirstResponder())
        try await waitForJavaScriptCondition("!document.hasFocus()", in: webView)
        window.makeKeyAndVisible()
        XCTAssertTrue(window.isKeyWindow)
        // Match the production gate: focus reaches WebKit while access is
        // confirmed but media/taps remain suspended, then the user opens chat.
        store.suspendAllMedia(relinquishExternalPlayback: false)
        await store.handleSceneActivity(true, isServiceVisible: false)
        await store.prepareForegroundInteraction()
        XCTAssertTrue(otherResponder.isFirstResponder, "An invisible child must not take focus")
        // The parent reaffirmation happens only after its live access check.
        await store.handleSceneActivity(true, isServiceVisible: true)
        await store.prepareForegroundInteraction()
        try await waitForJavaScriptCondition("document.hasFocus() && fixturePresence === 'awaiting-reactivation'", in: webView)
        store.resumeSuspendedMedia()
        _ = try await webView.evaluateJavaScript("document.querySelector('.O4POs').click(); updatePrivacy()")
        try await waitForJavaScriptCondition("document.hasFocus()", in: webView)
        let presence = try await webView.evaluateJavaScript("fixturePresence") as? String
        XCTAssertEqual(presence, "present", "Restoring focus after the chat click can leave Snapchat awaiting reactivation")
        try await waitForJavaScriptCondition("fixturePresence === 'present' && !document.querySelector('.ejVI4')", in: webView)
        XCTAssertFalse(otherResponder.isFirstResponder)
        let usable = try await webView.evaluateJavaScript("""
            getComputedStyle(document.querySelector('.message')).visibility === 'visible'
              && getComputedStyle(document.querySelector('[contenteditable]')).visibility === 'visible'
              && getComputedStyle(document.getElementById('restricted')).display === 'none'
            """) as? Bool
        XCTAssertEqual(usable, true)
        let diagnosticURL = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
            .appendingPathComponent("vigil-snapchat-render-state.json")
        let diagnosticData = try Data(contentsOf: diagnosticURL)
        let diagnostic = try XCTUnwrap(JSONSerialization.jsonObject(with: diagnosticData) as? [String: Any])
        let states = try XCTUnwrap(diagnostic["states"] as? [[String: Any]])
        XCTAssertFalse(states.isEmpty)
        XCTAssertLessThanOrEqual(states.count, 16)
        let diagnosticText = String(decoding: diagnosticData, as: UTF8.self)
        for privateValue in ["Jordan", "Sam", "Want to grab coffee", "fixture-conversation"] {
            XCTAssertFalse(diagnosticText.contains(privateValue), "Render diagnostics must not include private chat content")
        }
        // Background/hidden services must retain the genuine privacy shield.
        await store.handleSceneActivity(true, isServiceVisible: false)
        XCTAssertTrue(otherResponder.becomeFirstResponder())
        _ = try await webView.evaluateJavaScript("updatePrivacy(); document.querySelector('.aXEpU').classList.add('fixture-background')")
        try await Task.sleep(for: .milliseconds(500))
        let concealed = try await webView.evaluateJavaScript("!document.hasFocus() && Boolean(document.querySelector('.ejVI4'))") as? Bool
        XCTAssertEqual(concealed, true)
        let controlsReachable = try await webView.evaluateJavaScript("""
            (() => {
              const shield = document.querySelector('.ejVI4').getBoundingClientRect();
              const messages = document.querySelector('.IBqK8').getBoundingClientRect();
              const header = document.querySelector('.k1IaM').getBoundingClientRect();
              const composer = document.querySelector('.sT7ta').getBoundingClientRect();
              return shield.top >= header.bottom && shield.bottom <= composer.top
                && Math.abs(shield.height - messages.height) < 1;
            })()
            """) as? Bool
        XCTAssertEqual(controlsReachable, true, "The original privacy screen must keep Back and the composer reachable")
        // A foreground routine restriction must also reject focus recovery.
        store.accessRestriction = { true }
        await store.handleSceneActivity(true, isServiceVisible: true)
        _ = try await webView.evaluateJavaScript("document.querySelector('.aXEpU').classList.add('fixture-restricted')")
        try await Task.sleep(for: .milliseconds(500))
        let restricted = try await webView.evaluateJavaScript("!document.hasFocus() && Boolean(document.querySelector('.ejVI4'))") as? Bool
        XCTAssertEqual(restricted, true)
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatNotificationListenerDoesNotCrashChatOrEnableWorkers() async throws {
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "WKAppBoundDomains"))
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
                                      websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        webView.loadHTMLString("""
            <html><body><input data-testid="app.feed.Search" placeholder="Search friends">
              <a id="spotlight" href="/spotlight/test">Spotlight</a>
              <script>
                const listener = () => {};
                navigator.serviceWorker.addEventListener('message', listener);
                navigator.serviceWorker.removeEventListener('message', listener);
                window.chatStartupCompleted = true;
                navigator.serviceWorker.register('/service-worker.js').then(
                  () => window.registrationResult = 'registered',
                  error => window.registrationResult = error.name
                );
                navigator.serviceWorker.getRegistrations().then(items => window.workerCount = items.length);
              </script>
            </body></html>
            """, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.chatStartupCompleted === true && window.__vigilSnapchatInstalled === true && window.registrationResult === 'NotSupportedError' && window.workerCount === 0", in: webView)
        let protected = try await webView.evaluateJavaScript("""
            navigator.serviceWorker.controller === null
              && window.__vigilCommonInstalled === true
              && getComputedStyle(document.getElementById('spotlight')).display === 'none'
            """) as? Bool
        XCTAssertEqual(protected, true)
    }

    @MainActor
    func testSnapchatWarmConversationTransitionKeepsItsOwnHealthDeadline() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: """
            window.healthReports = [];
            window.__vigilBridge = value => { if (value.type === 'health') healthReports.push(value); };
            window.fixtureClock = 0;
            performance.now = () => window.fixtureClock;
            window.healthChecks = [];
            window.setTimeout = callback => healthChecks.push(callback);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString("""
            <html><body><div id="shell"><aside class="BL7do"><nav><div role="list">Chats</div></nav></aside></div></body></html>
            """, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.healthReports?.at(-1)?.state === 'ready'", in: webView)
        _ = try await webView.evaluateJavaScript("fixtureClock = 60000; document.getElementById('shell').style.display = 'none'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'loading'", in: webView)
        _ = try await webView.evaluateJavaScript("fixtureClock = 76000; healthChecks.splice(0).forEach(check => check());")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'degraded'", in: webView)
        _ = try await webView.evaluateJavaScript("""
            document.body.innerHTML = '<main class="aXEpU"><header class="k1IaM"><button title="Close Chat">Back</button></header><div class="NvRM8"><p>Something went wrong. Failed to load the photo.</p><div class="sT7ta"><div class="euyIb" contenteditable="true"></div></div></div></main>';
            """)
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
        _ = try await webView.evaluateJavaScript("document.querySelector('[contenteditable]').remove()")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
        _ = try await webView.evaluateJavaScript("document.body.innerHTML = '<h1>Something went wrong</h1><button>Try again</button>'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'degraded'", in: webView)
    }

    @MainActor
    func testSnapchatRecoversAfterTimeoutWhenExistingChatBecomesVisible() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: """
            window.healthReports = [];
            window.__vigilBridge = value => { if (value.type === 'health') healthReports.push(value); };
            window.fixtureClock = 0;
            performance.now = () => window.fixtureClock;
            window.healthChecks = [];
            window.setTimeout = callback => healthChecks.push(callback);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedControlsScript(for: .snapchat),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.bounds)
        let viewController = UIViewController()
        window.rootViewController = viewController
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        webView.loadHTMLString("""
            <html><head><style>.pending { visibility: hidden; }</style></head><body>
              <main id="chat" class="pending">
                <input data-testid="app.feed.Search" placeholder="Search friends">
                <button id="send" onclick="window.fixtureSent = true">Send</button>
                <a id="discover" href="/discover/test">Discover</a>
              </main>
            </body></html>
            """, baseURL: SocialService.snapchat.homeURL)
        try await waitForJavaScriptCondition("window.healthReports?.at(-1)?.state === 'loading'", in: webView)
        _ = try await webView.evaluateJavaScript("fixtureClock = 16000; healthChecks.splice(0).forEach(check => check());")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'degraded'", in: webView)
        // No new node, navigation, or remaining timeout can clear this error.
        _ = try await webView.evaluateJavaScript("document.getElementById('chat').classList.remove('pending')")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
        let usable = try await webView.evaluateJavaScript("""
            document.getElementById('send').click();
            window.fixtureSent === true && getComputedStyle(document.getElementById('discover')).display === 'none'
            """) as? Bool
        XCTAssertEqual(usable, true)

        _ = try await webView.evaluateJavaScript("""
            document.body.innerHTML = '<h1 id="status">Something went wrong</h1><button>Continue</button>';
            """)
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'degraded'", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('status').firstChild.data = 'Welcome to Snapchat'")
        try await waitForJavaScriptCondition("healthReports.at(-1)?.state === 'ready'", in: webView)
    }

    @MainActor
    func testSnapchatAuthenticationHandoffInstallsChatProtectionAndPreservesInput() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
            mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .conceal,
            websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let viewController = UIViewController()
        window.rootViewController = viewController
        webView.frame = window.bounds
        viewController.view.addSubview(webView)
        window.makeKeyAndVisible()
        Self.retainedCompanionValidationFixtures.append((window, webView))
        // Real store, delegates and injected scripts; only the server documents
        // are fixtures. No credential, account or message is sent to Snapchat.
        for (index, path) in ["/v2/login", "/accounts/challenge", "/accounts/two_factor"].enumerated() {
            webView.loadHTMLString("<html><body><form id='auth-\(index)'><input name='code'><button>Continue</button></form></body></html>",
                baseURL: URL(string: "https://accounts.snapchat.com\(path)"))
            try await waitForJavaScriptCondition("Boolean(document.getElementById('auth-\(index)'))", in: webView)
            let untouched = try await webView.evaluateJavaScript("!window.__vigilCommonInstalled && !window.__vigilSnapchatInstalled") as? Bool
            XCTAssertEqual(untouched, true)
        }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }.base64EncodedString()
        webView.loadHTMLString("""
            <html><body><main>
              <input data-testid="app.feed.Search" placeholder="Search friends">
              <p>Hello, how are you?</p>
              <div role="textbox" contenteditable="true" id="composer" style="min-height:40px"></div>
              <button id="send" onclick="window.fixtureMessage = document.getElementById('composer').textContent">Send</button>
              <a id="spotlight" href="/spotlight/test">Spotlight</a>
              <img id="photo" width="64" height="64" src="data:image/png;base64,\(photo)">
            </main></body></html>
            """, baseURL: URL(string: "https://www.snapchat.com/web/?ticket=fixture-only"))
        try await waitForJavaScriptCondition("Boolean(window.__vigilCommonInstalled && window.__vigilSnapchatInstalled && document.documentElement.dataset.vigilPageVerdict === 'safe')", in: webView)
        try await waitForJavaScriptCondition("document.getElementById('photo').dataset.vigilMediaVerdict === 'safe'", in: webView)
        _ = try await webView.evaluateJavaScript("""
            const composer = document.getElementById('composer');
            composer.textContent = 'Hello friend';
            composer.dispatchEvent(new InputEvent('input', {bubbles:true, inputType:'insertText', data:'Hello friend'}));
            document.getElementById('send').click();
            """)
        let usable = try await webView.evaluateJavaScript("""
            window.fixtureMessage === 'Hello friend'
              && getComputedStyle(document.getElementById('send')).visibility === 'visible'
              && getComputedStyle(document.getElementById('spotlight')).display === 'none'
            """) as? Bool
        XCTAssertEqual(usable, true)
        withExtendedLifetime(store) {}
    }

    @MainActor
    func testSnapchatRetryRestartsFailedAuthenticationHandoffWithoutReplayingTicket() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false,
                                      websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        let ticketURL = try XCTUnwrap(URL(string: "https://www.snapchat.com/web/?ticket=consumed-fixture"))
        webView.loadHTMLString("<html><body><h1>Something went wrong</h1></body></html>", baseURL: ticketURL)
        try await waitForJavaScriptCondition("document.readyState === 'complete'", in: webView)
        store.webView(webView, didFailProvisionalNavigation: nil,
                      withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut))
        XCTAssertEqual(store.connectionIssue, .unreachable)
        guard case .degraded = store.health[.snapchat] else {
            return XCTFail("The failed handoff must offer recovery")
        }
        let restarted = expectation(description: "retry starts fresh first-party authentication")
        let probe = RoutePolicyNavigationDelegate(expectedHost: "accounts.snapchat.com", expectedPath: "/v2/login", expectation: restarted)
        webView.navigationDelegate = probe
        store.retry(.snapchat)
        await fulfillment(of: [restarted], timeout: 5)
        XCTAssertEqual(probe.matchedURL, SnapchatWebCompatibility.loginURL)
    }

    @MainActor
    func testSnapchatCrashRecoveryRestartsLoginWithoutReplayingChallenge() async throws {
        let store = SocialWebViewStore(fixedService: .snapchat, loadInitialPages: false, websiteDataStore: .nonPersistent())
        let webView = store.webView(for: .snapchat)
        let challenge = URL(string: "https://accounts.snapchat.com/accounts/challenge?one_time=expired")!
        webView.loadHTMLString("<html><body><form id='challenge'>Verify sign-in</form></body></html>", baseURL: challenge)
        try await waitForJavaScriptCondition("Boolean(document.getElementById('challenge'))", in: webView)
        let restarted = expectation(description: "fresh Snapchat sign-in requested")
        let probe = RoutePolicyNavigationDelegate(expectedHost: "accounts.snapchat.com", expectedPath: "/v2/login", expectation: restarted)
        webView.navigationDelegate = probe
        store.webViewWebContentProcessDidTerminate(webView)
        await fulfillment(of: [restarted], timeout: 5)
        XCTAssertEqual(probe.matchedURL, SnapchatWebCompatibility.loginURL)
        XCTAssertEqual(SocialWebViewStore.safeRecoveryURL(challenge, for: .snapchat), SnapchatWebCompatibility.loginURL)
        let conversation = URL(string: "https://www.snapchat.com/web/conversation/test")!
        XCTAssertEqual(SocialWebViewStore.safeRecoveryURL(conversation, for: .snapchat), conversation)
    }

    @MainActor
    func testSnapchatSessionStoreSurvivesWebViewRecreationAndStaysIsolated() async throws {
        let first = SocialContainerStore(combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        let firstView = first.store(for: .snapchat).webView(for: .snapchat)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "accounts.snapchat.com", .path: "/", .name: "vigil-regression-session",
            .value: "fixture-only", .secure: "TRUE", .expires: Date().addingTimeInterval(3600)
        ]))
        await firstView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        let second = SocialContainerStore(combined: true, loadInitialPages: false, commitmentStorage: FixtureSocialCommitmentStorage())
        let snapStore = second.store(for: .snapchat).webView(for: .snapchat).configuration.websiteDataStore
        let cookies = await snapStore.httpCookieStore.allCookies()
        XCTAssertTrue(cookies.contains { $0.name == cookie.name && $0.value == cookie.value })
        for service in [SocialService.instagram, .youtube, .linkedin] {
            let other = second.store(for: service).webView(for: service).configuration.websiteDataStore
            let otherCookies = await other.httpCookieStore.allCookies()
            XCTAssertFalse(otherCookies.contains { $0.name == cookie.name })
        }
        await snapStore.httpCookieStore.deleteCookie(cookie)
    }

    func testGeneratedJavaScriptParses() throws {
        let context = try XCTUnwrap(JSContext())
        let scripts = [
            DOMAdapters.contentFilterBootstrap,
            DOMAdapters.contentFilterBootstrap(for: .revealUnclassified),
            DOMAdapters.earlyMediaGate(audioEnabled: true),
            DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: false
            ),
            DOMAdapters.script(for: .instagram, audioEnabled: true),
            DOMAdapters.script(for: .youtube, audioEnabled: false),
            DOMAdapters.script(for: .linkedin, audioEnabled: true),
            DOMAdapters.documentStartScript(for: .linkedin, unclassifiedMediaPolicy: .revealUnclassified, audioEnabled: true),
            DOMAdapters.script(for: .snapchat, audioEnabled: true)
        ]
        for script in scripts {
            context.exception = nil
            context.setObject(script, forKeyedSubscript: "source" as NSString)
            context.evaluateScript("new Function(source)")
            XCTAssertNil(context.exception, context.exception?.toString() ?? "Generated JavaScript did not parse")
        }
    }

    @MainActor
    func testDynamicVisualMutationsReturnToFailClosedState() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.contentFilterBootstrap,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: true),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <style>.themed #class-child { background-image: url('data:image/gif;base64,R0lGODlhAQABAAAAACw='); }</style>
            </head><body>
              <div id="target" style="width:200px;height:200px;background-image:url('data:image/gif;base64,R0lGODlhAQABAAAAACw=')"></div>
              <div id="empty" style="width:200px;height:200px"></div>
              <div id="gradient" style="width:200px;height:200px;background-image:linear-gradient(red, blue)"></div>
              <div id="class-root"><div id="class-child" style="width:200px;height:200px"></div></div>
              <img id="image" width="64" height="64" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">
            </body></html>
            """#,
            baseURL: URL(string: "https://www.instagram.com/")
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 750_000_000)

        let initialEmptyVerdict = try await webView.evaluateJavaScript(
            "document.getElementById('empty').dataset.vigilBackgroundVerdict"
        ) as? String
        XCTAssertEqual(initialEmptyVerdict, "none")

        let gradientState = try await webView.evaluateJavaScript(
            "[document.getElementById('gradient').dataset.vigilBackgroundVerdict, getComputedStyle(document.getElementById('gradient')).backgroundImage]"
        ) as? [String]
        XCTAssertEqual(gradientState?.first, "safe")
        XCTAssertTrue(gradientState?.last?.contains("gradient") == true)

        _ = try await webView.evaluateJavaScript(
            "document.getElementById('target').style.backgroundImage = \"url('data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==')\""
        )
        try await Task.sleep(nanoseconds: 750_000_000)
        let changedBackgroundVerdict = try await webView.evaluateJavaScript(
            "document.getElementById('target').dataset.vigilBackgroundVerdict"
        ) as? String
        XCTAssertEqual(changedBackgroundVerdict, "unknown")

        _ = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const style = document.createElement('style');
              style.textContent = "#empty { background-image: url('data:image/gif;base64,R0lGODlhAQABAAAAACw='); }";
              document.head.appendChild(style);
            })()
            """#
        )
        try await Task.sleep(nanoseconds: 750_000_000)
        let stylesheetBackgroundVerdict = try await webView.evaluateJavaScript(
            "document.getElementById('empty').dataset.vigilBackgroundVerdict"
        ) as? String
        XCTAssertEqual(stylesheetBackgroundVerdict, "unknown")

        _ = try await webView.evaluateJavaScript(
            "document.getElementById('class-root').classList.add('themed')"
        )
        try await Task.sleep(nanoseconds: 750_000_000)
        let classDescendantState = try await webView.evaluateJavaScript(
            "[document.getElementById('class-child').dataset.vigilBackgroundVerdict, document.getElementById('class-root').hasAttribute('data-vigil-background-subtree-pending')]"
        ) as? [Any]
        XCTAssertEqual(classDescendantState?.first as? String, "unknown")
        XCTAssertEqual(classDescendantState?.last as? Bool, false)

        _ = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const image = document.getElementById('image');
              image.dataset.vigilMediaVerdict = 'safe';
              image.src = 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==';
            })()
            """#
        )
        let changedImageVerdict = try await webView.evaluateJavaScript(
            "document.getElementById('image').dataset.vigilMediaVerdict"
        ) as? String
        XCTAssertEqual(changedImageVerdict, "unknown")
    }

    @MainActor
    func testOpenClosedAndDynamicShadowRootsStayFailClosedAndClassified() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let controller = WKUserContentController()
        controller.add(messageHandler, name: "vigil")
        controller.addUserScript(WKUserScript(
            source: "Object.defineProperty(window, 'IntersectionObserver', { value: undefined, configurable: true });",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: true),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "shadow fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><body>
              <script>
                const imageURL = 'data:image/svg+xml;base64,' + btoa(
                  '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64">'
                    + '<rect width="64" height="64" fill="red"/></svg>'
                );
                const populate = (root, prefix) => {
                  root.innerHTML = `
                    <style>
                      .fixture-background {
                        width:64px;height:64px;background-image:url("${imageURL}");
                      }
                    </style>
                    <div id="${prefix}-background" class="fixture-background"></div>
                    <img id="${prefix}-image" width="64" height="64" src="${imageURL}">
                    <video id="${prefix}-video" autoplay muted></video>
                  `;
                };
                const openHost = document.createElement('div');
                document.body.appendChild(openHost);
                const openRoot = openHost.attachShadow({ mode: 'open' });
                populate(openRoot, 'open');

                const closedHost = document.createElement('div');
                document.body.appendChild(closedHost);
                const closedRoot = closedHost.attachShadow({ mode: 'closed' });
                populate(closedRoot, 'closed');
                window.__vigilFixtureRoots = { openRoot, closedRoot };

                setTimeout(() => {
                  closedHost.remove();
                  let registered = false;
                  window.__vigilShadowDOM.forEach((root) => {
                    if (root === closedRoot) registered = true;
                  });
                  window.__vigilFixtureDetachedRootProtected = registered
                    && window.__vigilEarlyMediaGate.isHeld(closedRoot.getElementById('closed-video'));
                  document.body.appendChild(closedHost);
                }, 200);

                setTimeout(() => {
                  const dynamicHost = document.createElement('div');
                  document.body.appendChild(dynamicHost);
                  const dynamicRoot = dynamicHost.attachShadow({ mode: 'closed' });
                  populate(dynamicRoot, 'dynamic');
                  window.__vigilFixtureRoots.dynamicRoot = dynamicRoot;
                }, 150);
                setTimeout(() => {
                  Object.values(window.__vigilFixtureRoots).forEach((root) => {
                    root.adoptedStyleSheets = [];
                  });
                }, 300);
              </script>
            </body></html>
            """#,
            baseURL: URL(string: "https://www.instagram.com/")
        )
        await fulfillment(of: [loaded], timeout: 5)

        try await waitForJavaScriptCondition(
            #"""
            (() => {
              const roots = window.__vigilFixtureRoots;
              if (!roots?.dynamicRoot || !window.__vigilFixtureDetachedRootProtected) return false;
              return Object.entries(roots).every(([prefix, root]) => {
                prefix = prefix.replace('Root', '');
                const image = root.getElementById(`${prefix}-image`);
                const video = root.getElementById(`${prefix}-video`);
                const background = root.getElementById(`${prefix}-background`);
                const safetySheetPresent = [...root.adoptedStyleSheets].some((sheet) =>
                  [...sheet.cssRules].some((rule) => rule.cssText.includes('blur(32px)'))
                );
                return safetySheetPresent
                  && Boolean(image?.dataset.vigilMediaId)
                  && getComputedStyle(image).filter.includes('blur')
                  && Boolean(video?.dataset.vigilMediaId)
                  && video.muted
                  && video.paused
                  && window.__vigilEarlyMediaGate.isHeld(video)
                  && background?.dataset.vigilBackgroundVerdict === 'unknown'
                  && getComputedStyle(background).backgroundImage === 'none';
              });
            })()
            """#,
            in: webView
        )

        let identifiers = try await webView.evaluateJavaScript(
            #"""
            Object.fromEntries(Object.entries(window.__vigilFixtureRoots).map(([prefix, root]) => {
              prefix = prefix.replace('Root', '');
              return [prefix, root.getElementById(`${prefix}-image`).dataset.vigilMediaId];
            }))
            """#
        ) as? [String: String]
        let expectedIdentifiers = Set(try XCTUnwrap(identifiers).values)
        for _ in 0..<120 {
            let candidateIdentifiers = Set(messageHandler.messages.compactMap { message in
                message["type"] as? String == "mediaCandidate" ? message["id"] as? String : nil
            })
            if expectedIdentifiers.isSubset(of: candidateIdentifiers) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let candidateIdentifiers = Set(messageHandler.messages.compactMap { message in
            message["type"] as? String == "mediaCandidate" ? message["id"] as? String : nil
        })
        XCTAssertTrue(expectedIdentifiers.isSubset(of: candidateIdentifiers))
    }

    @MainActor
    func testResponsiveCSSOMContentURLsAndAnimationCompletionFailClosed() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: true),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "visual CSS fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style id="fixture-style">
                #ordinary::before { content: "ordinary-icon"; }
                #content-url::before { content: url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }
                #responsive { width:64px;height:64px;background-image:linear-gradient(red, blue); }
                @media (min-width: 451px) {
                  #responsive { background-image:url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }
                }
                @keyframes delayed-image {
                  from { background-image:linear-gradient(red, blue); }
                  to { background-image:url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }
                }
                #animated {
                  width:64px;height:64px;
                  animation: delayed-image 120ms steps(1, end) 120ms forwards;
                }
              </style>
            </head><body>
              <div id="ordinary"></div>
              <div id="content-url"></div>
              <div id="responsive"></div>
              <div id="animated"></div>
              <div id="cssom">preserved fallback text</div>
              <div id="shadow-host"></div>
              <script>
                document.documentElement.dataset.vigilPageVerdict = 'safe';
                setTimeout(() => {
                  const sheet = document.getElementById('fixture-style').sheet;
                  sheet.insertRule(
                    '#cssom { width:64px;height:64px;'
                      + 'background-image:url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }'
                  );
                  sheet.cssRules[0].style.setProperty(
                    'content',
                    'url("data:image/gif;base64,R0lGODlhAQABAAAAACw=")'
                  );
                  const cssom = document.getElementById('cssom');
                  const fallbackRange = document.createRange();
                  fallbackRange.selectNodeContents(cssom);
                  window.__vigilImmediateNonEmptyContentState = {
                    content: getComputedStyle(cssom).content,
                    fallbackWidth: fallbackRange.getBoundingClientRect().width
                  };
                  const host = document.getElementById('shadow-host');
                  const root = host.attachShadow({ mode: 'open' });
                  root.innerHTML = '<div class="adopted"></div>';
                  const adopted = new CSSStyleSheet();
                  adopted.replaceSync(
                    '.adopted { width:64px;height:64px;'
                      + 'background-image:url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }'
                      + '.adopted::before {'
                      + 'content:url("data:image/gif;base64,R0lGODlhAQABAAAAACw="); }'
                  );
                  root.adoptedStyleSheets = [...root.adoptedStyleSheets, adopted];
                  window.__vigilAdoptedRoot = root;
                }, 300);
              </script>
            </body></html>
            """#,
            baseURL: URL(string: "https://m.youtube.com/")
        )
        await fulfillment(of: [loaded], timeout: 5)

        try await waitForJavaScriptCondition(
            #"""
            (() => {
              const ordinary = document.getElementById('ordinary');
              const content = document.getElementById('content-url');
              const cssom = document.getElementById('cssom');
              const animated = document.getElementById('animated');
              const adopted = window.__vigilAdoptedRoot?.querySelector('.adopted');
              return window.__vigilImmediateNonEmptyContentState?.content === 'normal'
                && window.__vigilImmediateNonEmptyContentState?.fallbackWidth > 0
                && ordinary.dataset.vigilContentBeforeVerdict === 'none'
                && getComputedStyle(ordinary, '::before').content.includes('ordinary-icon')
                && content.dataset.vigilContentBeforeVerdict === 'unknown'
                && getComputedStyle(content, '::before').content === 'none'
                && cssom.dataset.vigilBackgroundVerdict === 'unknown'
                && cssom.dataset.vigilContentVerdict === 'unknown'
                && getComputedStyle(cssom).backgroundImage === 'none'
                && getComputedStyle(cssom).content === 'normal'
                && cssom.innerText === 'preserved fallback text'
                && animated.dataset.vigilBackgroundVerdict === 'unknown'
                && !animated.hasAttribute('data-vigil-visual-effect-pending')
                && getComputedStyle(animated).backgroundImage === 'none'
                && adopted?.dataset.vigilBackgroundVerdict === 'unknown'
                && adopted?.dataset.vigilContentBeforeVerdict === 'unknown'
                && getComputedStyle(adopted).backgroundImage === 'none'
                && getComputedStyle(adopted, '::before').content === 'none';
            })()
            """#,
            in: webView
        )

        webView.frame = CGRect(x: 0, y: 0, width: 520, height: 844)
        webView.setNeedsLayout()
        webView.layoutIfNeeded()
        _ = try await webView.evaluateJavaScript("window.dispatchEvent(new Event('resize'))")
        try await waitForJavaScriptCondition(
            #"""
            (() => {
              const responsive = document.getElementById('responsive');
              return matchMedia('(min-width: 451px)').matches
                && responsive.dataset.vigilBackgroundVerdict === 'unknown'
                && getComputedStyle(responsive).backgroundImage === 'none';
            })()
            """#,
            in: webView
        )
    }

    @MainActor
    func testResponsiveImageSourceChangeInvalidatesSafeVerdictAndRequeues() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeResponsiveImageFixture(messageHandler: messageHandler)
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let initialCandidate = try await waitForMediaCandidate(in: messageHandler)
        try await resolve(initialCandidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            "document.getElementById('image').dataset.vigilMediaVerdict === 'safe'",
            in: webView
        )

        webView.frame = CGRect(x: 0, y: 0, width: 520, height: 844)
        webView.setNeedsLayout()
        webView.layoutIfNeeded()
        _ = try await webView.evaluateJavaScript("window.dispatchEvent(new Event('resize'))")

        try await waitForJavaScriptCondition(
            "document.getElementById('image').currentSrc === window.__vigilFixtureWideURL",
            in: webView
        )
        let initialToken = try XCTUnwrap(initialCandidate["token"] as? String)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const image = document.getElementById('image');
              return image.dataset.vigilMediaVerdict === 'unknown'
                && image.dataset.vigilMediaToken !== \(try javaScriptLiteral(initialToken))
                && Boolean(image.dataset.vigilMediaInFlight);
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testPendingResponsiveImageVerdictCannotResolveOntoNewSource() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeResponsiveImageFixture(messageHandler: messageHandler)
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let initialCandidate = try await waitForMediaCandidate(in: messageHandler)
        webView.frame = CGRect(x: 0, y: 0, width: 520, height: 844)
        webView.setNeedsLayout()
        webView.layoutIfNeeded()
        _ = try await webView.evaluateJavaScript("window.dispatchEvent(new Event('resize'))")
        try await waitForJavaScriptCondition(
            "document.getElementById('image').currentSrc === window.__vigilFixtureWideURL",
            in: webView
        )

        try await resolve(initialCandidate, as: .safe, in: webView)
        let initialToken = try XCTUnwrap(initialCandidate["token"] as? String)
        let staleResolutionApplied = try await webView.evaluateJavaScript(
            "document.getElementById('image').dataset.vigilMediaVerdict === 'safe'"
        ) as? Bool
        XCTAssertEqual(staleResolutionApplied, false)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const image = document.getElementById('image');
              return image.dataset.vigilMediaVerdict === 'unknown'
                && image.dataset.vigilMediaToken !== \(try javaScriptLiteral(initialToken))
                && Boolean(image.dataset.vigilMediaInFlight);
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testChangedVideoPosterInvalidatesSafeFrameAndRequiresPosterVerdict() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeVideoFixture(
            messageHandler: messageHandler,
            body: #"""
            <video id="video" width="320" height="180" style="display:block;width:320px;height:180px"></video>
            <script>
              const video = document.getElementById('video');
              window.__vigilFixtureFrameReady = true;
              video.src = 'https://media.example.invalid/classified-frame.mp4';
              Object.defineProperties(video, {
                readyState: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 2 : 0
                },
                videoWidth: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 320 : 0
                },
                videoHeight: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 180 : 0
                }
              });
              window.__vigilInstallPoster = () => {
                window.__vigilFixtureFrameReady = false;
                const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="180">'
                  + '<rect width="320" height="180" fill="rgb(27, 91, 147)"/></svg>';
                window.__vigilFixturePosterURL = URL.createObjectURL(
                  new Blob([svg], { type: 'image/svg+xml' })
                );
                video.poster = window.__vigilFixturePosterURL;
              };
            </script>
            """#
        )
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let frameCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            kind: "videoFrame"
        )
        try await resolve(frameCandidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.dataset.vigilMediaVerdict === 'safe'
                && video.dataset.vigilVideoFrameVerdict === 'safe';
            })()
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilInstallPoster()")
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.paused
                && video.readyState === 0
                && video.dataset.vigilMediaVerdict === 'unknown'
                && video.dataset.vigilVideoPosterPending === 'true';
            })()
            """,
            in: webView
        )

        let initialToken = try XCTUnwrap(frameCandidate["token"] as? String)
        let posterCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            excludingToken: initialToken,
            kind: "videoPoster"
        )
        XCTAssertEqual(posterCandidate["captureFailed"] as? Bool, false)
        XCTAssertTrue((posterCandidate["dataURL"] as? String)?.hasPrefix("data:image/jpeg") == true)

        let pendingState = try await webView.evaluateJavaScript(
            """
            (() => {
              const video = document.getElementById('video');
              return [
                video.dataset.vigilMediaVerdict,
                video.dataset.vigilVideoFrameVerdict,
                video.dataset.vigilMediaCaptureKind
              ];
            })()
            """
        ) as? [String]
        XCTAssertEqual(pendingState, ["unknown", "safe", "videoPoster"])

        try await resolve(posterCandidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.dataset.vigilMediaVerdict === 'safe'
                && video.dataset.vigilVideoPosterVerdict === 'safe'
                && !video.dataset.vigilVideoPosterPending;
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testPosterOnlyVideoIsClassifiedWithoutLoadedVideoData() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeVideoFixture(
            messageHandler: messageHandler,
            body: #"""
            <video id="video" width="320" height="180" style="display:block;width:320px;height:180px"></video>
            <script>
              const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="180">'
                + '<rect width="320" height="180" fill="rgb(191, 63, 47)"/></svg>';
              window.__vigilFixturePosterURL = URL.createObjectURL(
                new Blob([svg], { type: 'image/svg+xml' })
              );
              document.getElementById('video').poster = window.__vigilFixturePosterURL;
            </script>
            """#
        )
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let candidate = try await waitForMediaCandidate(
            in: messageHandler,
            kind: "videoPoster"
        )
        XCTAssertEqual(candidate["captureFailed"] as? Bool, false)
        XCTAssertTrue((candidate["dataURL"] as? String)?.hasPrefix("data:image/jpeg") == true)

        try await resolve(candidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.readyState === 0
                && video.dataset.vigilMediaVerdict === 'safe'
                && video.dataset.vigilVideoPosterVerdict === 'safe'
                && video.dataset.vigilVideoFrameVerdict !== 'safe'
                && window.__vigilEarlyMediaGate.isHeld(video);
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testUnclassifiablePosterIsSuppressedWithoutStarvingReadyFrameInspection() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeVideoFixture(
            messageHandler: messageHandler,
            body: #"""
            <video id="video" width="320" height="180" style="display:block;width:320px;height:180px"></video>
            <script>
              const video = document.getElementById('video');
              video.src = 'https://media.example.invalid/classifiable-frame.mp4';
              video.poster = 'data:image/png;base64,AAAA';
              Object.defineProperties(video, {
                readyState: { configurable: true, get: () => 2 },
                videoWidth: { configurable: true, get: () => 320 },
                videoHeight: { configurable: true, get: () => 180 }
              });
            </script>
            """#
        )
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let posterCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            kind: "videoPoster"
        )
        XCTAssertEqual(posterCandidate["captureFailed"] as? Bool, true)
        try await resolve(posterCandidate, as: .unknown, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.poster === ''
                && video.dataset.vigilVideoPosterSuppressed === 'true'
                && video.dataset.vigilVideoPosterVerdict === 'unknown';
            })()
            """,
            in: webView
        )

        let posterToken = try XCTUnwrap(posterCandidate["token"] as? String)
        let frameCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            excludingToken: posterToken,
            kind: "videoFrame"
        )
        try await resolve(frameCandidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.poster === ''
                && video.dataset.vigilVideoPosterSuppressed === 'true'
                && video.dataset.vigilVideoPosterVerdict === 'unknown'
                && video.dataset.vigilVideoFrameVerdict === 'safe'
                && video.dataset.vigilMediaVerdict === 'safe';
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testSensitivePosterStaysSuppressedAfterSourceChangeAndSafeFrameVerdict() async throws {
        let messageHandler = FixtureScriptMessageHandler()
        let fixture = makeVideoFixture(
            messageHandler: messageHandler,
            body: #"""
            <video id="video" width="320" height="180" style="display:block;width:320px;height:180px"></video>
            <script>
              const video = document.getElementById('video');
              window.__vigilFixtureFrameReady = false;
              const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="180">'
                + '<rect width="320" height="180" fill="rgb(107, 41, 119)"/></svg>';
              window.__vigilFixtureSensitivePosterURL = URL.createObjectURL(
                new Blob([svg], { type: 'image/svg+xml' })
              );
              video.poster = window.__vigilFixtureSensitivePosterURL;
              Object.defineProperties(video, {
                readyState: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 2 : 0
                },
                videoWidth: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 320 : 0
                },
                videoHeight: {
                  configurable: true,
                  get: () => window.__vigilFixtureFrameReady ? 180 : 0
                }
              });
              window.__vigilInstallSafeFrameSource = () => {
                window.__vigilFixtureFrameReady = true;
                video.src = 'https://media.example.invalid/replacement-frame.mp4';
              };
              window.__vigilReattachSensitivePoster = () => {
                video.poster = window.__vigilFixtureSensitivePosterURL;
              };
            </script>
            """#
        )
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        let posterCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            kind: "videoPoster"
        )
        try await resolve(posterCandidate, as: .sensitive, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.poster === ''
                && video.dataset.vigilVideoPosterSuppressed === 'true'
                && video.dataset.vigilVideoPosterVerdict === 'sensitive'
                && video.dataset.vigilMediaVerdict === 'unknown';
            })()
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilInstallSafeFrameSource()")
        let posterToken = try XCTUnwrap(posterCandidate["token"] as? String)
        let frameCandidate = try await waitForMediaCandidate(
            in: messageHandler,
            excludingToken: posterToken,
            kind: "videoFrame"
        )
        try await resolve(frameCandidate, as: .safe, in: webView)
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.poster === ''
                && video.dataset.vigilVideoPosterSuppressed === 'true'
                && video.dataset.vigilVideoPosterVerdict === 'sensitive'
                && video.dataset.vigilVideoFrameVerdict === 'safe'
                && video.dataset.vigilMediaVerdict === 'safe';
            })()
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilReattachSensitivePoster()")
        try await waitForJavaScriptCondition(
            """
            (() => {
              const video = document.getElementById('video');
              return video.poster === ''
                && video.dataset.vigilVideoPosterSuppressed === 'true'
                && video.dataset.vigilMediaVerdict === 'safe';
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testMutedPreferenceAppliesImmediatelyToExistingMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: false),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "audio fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString("<html><body><audio id='audio'></audio></body></html>", baseURL: URL(string: "https://m.youtube.com/"))
        await fulfillment(of: [loaded], timeout: 5)

        let muted = try await webView.evaluateJavaScript("document.getElementById('audio').muted") as? Bool
        XCTAssertEqual(muted, true)
    }

    @MainActor
    func testInstagramMigratesLegacyMutedPreferenceToAudioEnabled() throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(false, forKey: "VigilSocial.audio.instagram")

        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .instagram,
            loadInitialPages: false
        )

        XCTAssertTrue(store.audioEnabled(for: .instagram))
        XCTAssertTrue(defaults.bool(forKey: "VigilSocial.audio.instagram"))
    }

    @MainActor
    func testInstagramUsesNativeMediaWithoutContentClassification() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.installedFrameSafetyScript(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "Instagram startup mute fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            "<html><body><video id='video' muted></video></body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        let mediaState = try await webView.evaluateJavaScript(
            """
            (() => {
              const video = document.getElementById('video');
              return {
                muted: video.muted,
                defaultMuted: video.defaultMuted,
                compatibilityInstalled: window.__vigilInstagramCompatibilityInstalled === true,
                contentBootstrapInstalled: window.__vigilContentBootstrapInstalled === true,
                earlyMediaGateInstalled: Boolean(window.__vigilEarlyMediaGate),
                mediaCandidateHookInstalled: typeof window.__vigilResolveMedia === 'function'
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(mediaState?["muted"] as? Bool, false)
        XCTAssertEqual(mediaState?["defaultMuted"] as? Bool, false)
        XCTAssertEqual(mediaState?["compatibilityInstalled"] as? Bool, true)
        XCTAssertEqual(mediaState?["contentBootstrapInstalled"] as? Bool, false)
        XCTAssertEqual(mediaState?["earlyMediaGateInstalled"] as? Bool, false)
        XCTAssertEqual(mediaState?["mediaCandidateHookInstalled"] as? Bool, false)
    }

    @MainActor
    func testInstagramAudioOnDefaultSynchronizesItsMuteControl() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.installedFrameSafetyScript(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram audio indicator fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><body>
              <article>
                <video id="video" muted></video>
                <button id="mute" aria-label="Unmute">Unmute</button>
              </article>
              <script>
                const video = document.getElementById('video');
                const mute = document.getElementById('mute');
                let interfaceMuted = true;
                window.__vigilFixtureMuteClicks = 0;
                mute.addEventListener('click', () => {
                  window.__vigilFixtureMuteClicks += 1;
                  interfaceMuted = !interfaceMuted;
                  video.muted = interfaceMuted;
                  mute.setAttribute('aria-label', interfaceMuted ? 'Unmute' : 'Mute');
                  mute.textContent = interfaceMuted ? 'Unmute' : 'Mute';
                });
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        var state = try await webView.evaluateJavaScript(
            """
            ({
              muted: document.getElementById('video').muted,
              label: document.getElementById('mute').getAttribute('aria-label'),
              muteClicks: window.__vigilFixtureMuteClicks
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["muted"] as? Bool, false)
        XCTAssertEqual(state?["label"] as? String, "Mute")
        XCTAssertEqual(state?["muteClicks"] as? Int, 1)

        _ = try await webView.evaluateJavaScript("document.getElementById('mute').click()")
        state = try await webView.evaluateJavaScript(
            """
            ({
              muted: document.getElementById('video').muted,
              label: document.getElementById('mute').getAttribute('aria-label'),
              muteClicks: window.__vigilFixtureMuteClicks
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["muted"] as? Bool, true)
        XCTAssertEqual(state?["label"] as? String, "Unmute")
        XCTAssertEqual(state?["muteClicks"] as? Int, 2)
    }

    @MainActor
    func testInstagramSuspendsOnlyPlayingMediaAndResumesOnlyVisibleConnectedMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.installedFrameSafetyScript(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Instagram media lifecycle fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%}
                video{display:block;width:160px;height:100px}
                #hidden{display:none}
                #host{display:block;width:160px;height:100px}
              </style>
            </head><body>
              <video id="visible"></video>
              <video id="hidden"></video>
              <video id="removed"></video>
              <video id="already-paused"></video>
              <div id="host"></div>
              <script>
                window.__vigilStubMedia = (media, playing) => {
                  let isPlaying = Boolean(playing);
                  Object.defineProperty(media, 'paused', {
                    configurable: true,
                    get: () => !isPlaying
                  });
                  media.__vigilPauseCount = 0;
                  media.__vigilPlayCount = 0;
                  media.pause = () => {
                    media.__vigilPauseCount += 1;
                    isPlaying = false;
                  };
                  media.play = () => {
                    media.__vigilPlayCount += 1;
                    isPlaying = true;
                    return Promise.resolve();
                  };
                };
                ['visible', 'hidden', 'removed'].forEach((id) =>
                  window.__vigilStubMedia(document.getElementById(id), true));
                window.__vigilStubMedia(document.getElementById('already-paused'), false);
                const shadowRoot = document.getElementById('host').attachShadow({ mode: 'open' });
                shadowRoot.innerHTML = '<video id="shadow"></video>';
                window.__vigilStubMedia(shadowRoot.getElementById('shadow'), true);
                window.__vigilFixtureShadowRoot = shadowRoot;
                window.__vigilShadowDOM = {
                  subscribe(callback) {
                    callback(shadowRoot);
                    return () => {};
                  }
                };
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        let state = try await webView.evaluateJavaScript(
            """
            (() => {
              const visible = document.getElementById('visible');
              const hidden = document.getElementById('hidden');
              const removed = document.getElementById('removed');
              const alreadyPaused = document.getElementById('already-paused');
              const shadow = window.__vigilFixtureShadowRoot.getElementById('shadow');
              const hooksInstalled = typeof window.__vigilSuspendAllMedia === 'function'
                && typeof window.__vigilResumeSuspendedMedia === 'function';
              window.__vigilSuspendAllMedia();
              window.__vigilSuspendAllMedia();
              removed.remove();
              window.__vigilResumeSuspendedMedia();
              window.__vigilResumeSuspendedMedia();
              return {
                hooksInstalled,
                visiblePauses: visible.__vigilPauseCount,
                visiblePlays: visible.__vigilPlayCount,
                hiddenPauses: hidden.__vigilPauseCount,
                hiddenPlays: hidden.__vigilPlayCount,
                removedPauses: removed.__vigilPauseCount,
                removedPlays: removed.__vigilPlayCount,
                pausedPauses: alreadyPaused.__vigilPauseCount,
                pausedPlays: alreadyPaused.__vigilPlayCount,
                shadowPauses: shadow.__vigilPauseCount,
                shadowPlays: shadow.__vigilPlayCount
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["hooksInstalled"] as? Bool, true)
        XCTAssertEqual(state?["visiblePauses"] as? Int, 1)
        XCTAssertEqual(state?["visiblePlays"] as? Int, 1)
        XCTAssertEqual(state?["hiddenPauses"] as? Int, 1)
        XCTAssertEqual(state?["hiddenPlays"] as? Int, 0)
        XCTAssertEqual(state?["removedPauses"] as? Int, 1)
        XCTAssertEqual(state?["removedPlays"] as? Int, 0)
        XCTAssertEqual(state?["pausedPauses"] as? Int, 0)
        XCTAssertEqual(state?["pausedPlays"] as? Int, 0)
        XCTAssertEqual(state?["shadowPauses"] as? Int, 1)
        XCTAssertEqual(state?["shadowPlays"] as? Int, 1)
    }

    @MainActor
    func testHeadAutoplayIsHeldUntilSafeWithAudioEnabled() async throws {
        let webView = try await loadHeadAutoplayFixture(audioEnabled: true)

        let heldState = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('early-audio');
              return {
                attemptedInHead: window.__vigilHeadPlayAttempted === true,
                muted: window.__vigilHeadMediaState?.muted,
                paused: window.__vigilHeadMediaState?.paused,
                held: window.__vigilHeadMediaState?.held,
                stillMuted: media.muted,
                stillPaused: media.paused,
                stillHeld: window.__vigilEarlyMediaGate.isHeld(media)
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(heldState?["attemptedInHead"] as? Bool, true)
        XCTAssertEqual(heldState?["muted"] as? Bool, true)
        XCTAssertEqual(heldState?["paused"] as? Bool, true)
        XCTAssertEqual(heldState?["held"] as? Bool, true)
        XCTAssertEqual(heldState?["stillMuted"] as? Bool, true)
        XCTAssertEqual(heldState?["stillPaused"] as? Bool, true)
        XCTAssertEqual(heldState?["stillHeld"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              document.getElementById('early-audio').play().catch(() => {});
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            (() => {
              const media = document.getElementById('early-audio');
              return !window.__vigilEarlyMediaGate.isHeld(media)
                && media.muted === false
                && media.paused === false;
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testHeadAutoplayStaysMutedAfterSafeWhenAudioPreferenceIsDisabled() async throws {
        let webView = try await loadHeadAutoplayFixture(audioEnabled: false)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              document.getElementById('early-audio').play().catch(() => {});
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            (() => {
              const media = document.getElementById('early-audio');
              return !window.__vigilEarlyMediaGate.isHeld(media)
                && media.muted === true
                && media.paused === false;
            })()
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilSetAudioPreference(true)")
        try await waitForJavaScriptCondition(
            """
            (() => {
              const media = document.getElementById('early-audio');
              return media.muted === false && media.paused === false;
            })()
            """,
            in: webView
        )
    }

    @MainActor
    func testHeldMediaPreservesDynamicMutedAttributeIntent() async throws {
        let webView = try await loadHeadAutoplayFixture(audioEnabled: true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const removed = document.createElement('audio');
              removed.id = 'removed-muted';
              document.body.appendChild(removed);
              removed.setAttribute('muted', '');
              removed.removeAttribute('muted');

              const retained = document.createElement('audio');
              retained.id = 'retained-muted';
              document.body.appendChild(retained);
              retained.setAttribute('muted', '');
            })()
            """
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              document.getElementById('removed-muted').play().catch(() => {});
              document.getElementById('retained-muted').play().catch(() => {});
            })()
            """
        )

        let muteState = try await webView.evaluateJavaScript(
            """
            (() => {
              const removed = document.getElementById('removed-muted');
              const retained = document.getElementById('retained-muted');
              return {
                removedHeld: window.__vigilEarlyMediaGate.isHeld(removed),
                removedMuted: removed.muted,
                removedDefaultMuted: removed.defaultMuted,
                retainedHeld: window.__vigilEarlyMediaGate.isHeld(retained),
                retainedMuted: retained.muted,
                retainedDefaultMuted: retained.defaultMuted
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(muteState?["removedHeld"] as? Bool, false)
        XCTAssertEqual(muteState?["removedMuted"] as? Bool, false)
        XCTAssertEqual(muteState?["removedDefaultMuted"] as? Bool, false)
        XCTAssertEqual(muteState?["retainedHeld"] as? Bool, false)
        XCTAssertEqual(muteState?["retainedMuted"] as? Bool, true)
        XCTAssertEqual(muteState?["retainedDefaultMuted"] as? Bool, true)
    }

    @MainActor
    func testHeadWebAudioIsHeldUntilSafeAndPausePathsDiscardResumeIntent() async throws {
        let fixture = try await loadHeadWebAudioFixture(audioEnabled: true)
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        try await waitForJavaScriptCondition(
            """
            (() => {
              const context = window.__vigilHeadAudioContext;
              return Boolean(context)
                && context.state === 'suspended'
                && window.__vigilEarlyMediaGate.isAudioContextHeld(context)
                && window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(context);
            })()
            """,
            in: webView
        )
        let constructorState = try await webView.evaluateJavaScript(
            """
            (() => ({
              available: Boolean(window.__vigilHeadAudioContext),
              attemptedInHead: window.__vigilHeadAudioResumeAttempted === true,
              instancePreserved: window.__vigilHeadAudioInstancePreserved === true,
              constructorPreserved: window.__vigilHeadAudioConstructorPreserved === true
            }))()
            """
        ) as? [String: Any]
        XCTAssertEqual(constructorState?["available"] as? Bool, true)
        XCTAssertEqual(constructorState?["attemptedInHead"] as? Bool, true)
        XCTAssertEqual(constructorState?["instancePreserved"] as? Bool, true)
        XCTAssertEqual(constructorState?["constructorPreserved"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              window.__vigilHeadAudioContext.resume().catch(() => {});
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilHeadAudioContext.state === 'running'",
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'unknown';
              const Constructor = window.AudioContext || window.webkitAudioContext;
              const context = new Constructor();
              const oscillator = context.createOscillator();
              oscillator.frequency.value = 1;
              oscillator.connect(context.destination);
              oscillator.start();
              window.__vigilDynamicAudioContext = context;
              window.__vigilDynamicOscillator = oscillator;
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            window.__vigilDynamicAudioContext.state === 'suspended'
              && window.__vigilEarlyMediaGate.isAudioContextHeld(
                window.__vigilDynamicAudioContext
              )
            """,
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            """
            document.documentElement.dataset.vigilPageVerdict = 'safe';
            window.__vigilDynamicAudioContext.resume().catch(() => {});
            true
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilDynamicAudioContext.state === 'running'",
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            """
            window.dispatchEvent(new MessageEvent('message', {
              source: window.parent,
              data: { channel: '__vigilFrameCommandV1', command: 'pause' }
            }));
            true
            """
        )
        try await waitForJavaScriptCondition(
            """
            window.__vigilHeadAudioContext.state === 'suspended'
              && !window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(
                window.__vigilHeadAudioContext
              )
              && window.__vigilDynamicAudioContext.state === 'suspended'
              && !window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(
                window.__vigilDynamicAudioContext
              )
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            "window.__vigilHeadAudioContext.resume().catch(() => {}); true"
        )
        try await waitForJavaScriptCondition(
            "window.__vigilHeadAudioContext.state === 'running'",
            in: webView
        )
        _ = try await webView.evaluateJavaScript("window.__vigilPauseAllMedia()")
        try await waitForJavaScriptCondition(
            """
            window.__vigilHeadAudioContext.state === 'suspended'
              && !window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(
                window.__vigilHeadAudioContext
              )
            """,
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "window.__vigilEarlyMediaGate.refreshAudioContexts()"
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        let stateAfterRefresh = try await webView.evaluateJavaScript(
            "window.__vigilHeadAudioContext.state"
        ) as? String
        XCTAssertEqual(stateAfterRefresh, "suspended")
    }

    @MainActor
    func testWebAudioPreferenceSuspendsAndOnlyResumesPriorSiteIntent() async throws {
        let fixture = try await loadHeadWebAudioFixture(audioEnabled: false)
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              window.__vigilHeadAudioContext.resume().catch(() => {});
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            window.__vigilHeadAudioContext.state === 'suspended'
              && window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(
                window.__vigilHeadAudioContext
              )
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilSetAudioPreference(true)")
        try await waitForJavaScriptCondition(
            "window.__vigilHeadAudioContext.state === 'running'",
            in: webView
        )

        _ = try await webView.evaluateJavaScript("window.__vigilSetAudioPreference(false)")
        try await waitForJavaScriptCondition(
            "window.__vigilHeadAudioContext.state === 'suspended'",
            in: webView
        )
    }

    @MainActor
    func testWebAudioContextInheritsAssociatedVideoSafetyVerdict() async throws {
        let fixture = try await loadHeadWebAudioFixture(
            audioEnabled: true,
            associatesVideo: true
        )
        let webView = fixture.webView
        defer { fixture.window.isHidden = true }

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.dataset.vigilPageVerdict = 'safe';
              window.__vigilHeadAudioContext.resume().catch(() => {});
              return true;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            window.__vigilHeadAudioContext.state === 'suspended'
              && window.__vigilEarlyMediaGate.hasAudioContextResumeIntent(
                window.__vigilHeadAudioContext
              )
            """,
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const video = document.getElementById('web-audio-video');
              const fingerprint = JSON.stringify({
                current: String(video.currentSrc || video.src || ''),
                declared: String(video.getAttribute('src') || ''),
                sources: []
              });
              video.dataset.vigilMediaVerdict = 'safe';
              video.dataset.vigilVideoFrameVerdict = 'safe';
              video.dataset.vigilVideoFrameFingerprint = fingerprint;
              window.__vigilEarlyMediaGate.refreshAudioContexts();
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilHeadAudioContext.state === 'running'",
            in: webView
        )
    }

    func testDocumentStartGateFailClosesPlaybackBeforeTheCommonAdapter() {
        let early = DOMAdapters.earlyMediaGate(audioEnabled: true)
        let common = DOMAdapters.frameSafetyScript(audioEnabled: true)

        XCTAssertTrue(early.contains("vigilGuardedPlay"))
        XCTAssertTrue(early.contains("setPhysicalMute(media, state, true)"))
        XCTAssertTrue(early.contains("new MutationObserver"))
        XCTAssertTrue(early.contains("['play', 'playing']"))
        XCTAssertTrue(early.contains("setEligibilityResolver"))
        XCTAssertTrue(early.contains("record.attributeName === 'muted'"))
        XCTAssertTrue(early.contains("vigilGuardedAudioContextResume"))
        XCTAssertTrue(early.contains("installAudioContextConstructor('AudioContext')"))
        XCTAssertTrue(early.contains("installAudioContextConstructor('webkitAudioContext')"))
        XCTAssertTrue(early.contains("vigilGuardedCreateMediaElementSource"))
        XCTAssertTrue(early.contains("suspendAllAudioContexts"))
        XCTAssertTrue(common.contains("earlyMediaGate?.setEligibilityResolver"))
        XCTAssertTrue(common.contains("earlyMediaGate?.setAudioContextEligibilityResolver"))
        XCTAssertTrue(common.contains("earlyMediaGate?.suspendAudioContexts(true)"))
        XCTAssertTrue(common.contains("pageAllowsPlayback() && mediaAllowsPlayback(media)"))
        XCTAssertTrue(common.contains("earlyMediaGate?.hold(media, rememberIntent, permanentlyBlocked)"))
        XCTAssertTrue(common.contains("earlyMediaGate?.allow(media, true)"))
    }

    func testContentFilterPreblursAndObservesDynamicMediaAndText() {
        let bootstrap = DOMAdapters.contentFilterBootstrap
        // Exercise the classifier-enabled installation used by YouTube.
        // Instagram deliberately uses its separate compatibility adapter.
        let script = DOMAdapters.script(for: .youtube, audioEnabled: true)
        XCTAssertTrue(bootstrap.contains("filter: blur"))
        XCTAssertTrue(bootstrap.contains("background-image: none"))
        XCTAssertTrue(bootstrap.contains("canvas, object, embed"))
        XCTAssertTrue(bootstrap.contains("svg image, svg foreignObject"))
        XCTAssertTrue(bootstrap.contains("vigilPageVerdict = 'unknown'"))
        XCTAssertTrue(script.contains("mediaCandidate"))
        XCTAssertTrue(script.contains("pageText"))
        XCTAssertTrue(script.contains("MutationObserver"))
        XCTAssertTrue(script.contains("videoFrame"))
        XCTAssertTrue(script.contains("documentID"))
        XCTAssertTrue(script.contains("frame.contentWindow?.postMessage"))
        XCTAssertTrue(script.contains("event.source !== window.parent"))
        XCTAssertTrue(script.contains("__vigilResolveMedia"))
        XCTAssertTrue(script.contains("inspectBackgroundMedia"))
        XCTAssertTrue(bootstrap.contains("data-vigil-background-verdict"))
        XCTAssertFalse(script.contains("sourceURL:"))
    }

    func testMainDocumentBridgeIncludesTheDocumentStartIdentity() {
        let documentStart = DOMAdapters.documentStartScript(
            for: .instagram,
            unclassifiedMediaPolicy: .conceal,
            audioEnabled: true
        )
        let bridge = DOMAdapters.frameSafetyScript(audioEnabled: true)

        XCTAssertTrue(documentStart.contains("Object.defineProperty(window, '__vigilDocumentID'"))
        XCTAssertTrue(bridge.contains("const existing = String(window.__vigilDocumentID || '')"))
        XCTAssertTrue(bridge.contains("postMessage({ ...payload, documentID })"))
        XCTAssertTrue(bridge.contains("bridge({ type: 'documentReady' })"))
    }

    @MainActor
    func testMainDocumentMessageIdentityRejectsStaleDocumentsWithoutBreakingSPARoutes() {
        let currentDocumentID = "document-generation-2"

        XCTAssertTrue(SocialWebViewStore.isCurrentMainDocumentMessage(
            currentDocumentID,
            currentDocumentID: currentDocumentID
        ))
        XCTAssertFalse(SocialWebViewStore.isCurrentMainDocumentMessage(
            "document-generation-1",
            currentDocumentID: currentDocumentID
        ))
        XCTAssertFalse(SocialWebViewStore.isCurrentMainDocumentMessage(
            nil,
            currentDocumentID: currentDocumentID
        ))
    }

    func testAdaptersBoundInspectionWorkAndRetryUnclassifiedMedia() {
        let bootstrap = DOMAdapters.contentFilterBootstrap
        let common = DOMAdapters.frameSafetyScript(audioEnabled: true)
        let youtube = DOMAdapters.script(for: .youtube, audioEnabled: true)

        XCTAssertTrue(bootstrap.contains("data-vigil-background-subtree-pending"))
        XCTAssertTrue(common.contains("rootMargin: '1500px 0px'"))
        XCTAssertTrue(common.contains("typeof window.IntersectionObserver === 'function'"))
        XCTAssertTrue(common.contains("pendingBackgroundTrees"))
        XCTAssertTrue(common.contains("const visualTreeContains = (ancestor, candidate)"))
        XCTAssertTrue(common.contains("pendingJob.dirty = true"))
        XCTAssertTrue(common.contains("document.createTreeWalker"))
        XCTAssertTrue(common.contains("let budget = 80"))
        XCTAssertFalse(common.contains("[node, ...node.querySelectorAll('*')]"))
        XCTAssertTrue(common.contains("if (textInspectionTimer) return"))
        XCTAssertTrue(common.contains("if (element.dataset.vigilMediaInFlight) return"))
        XCTAssertTrue(common.contains("queueMedia(element, true, true)"))
        XCTAssertTrue(common.contains("const mediaRequestFingerprints = new Map()"))
        XCTAssertTrue(common.contains("submittedFingerprint !== mediaFingerprint(element)"))
        XCTAssertTrue(common.contains("root.addEventListener('load', (event) => {"))
        XCTAssertTrue(common.contains("event.target instanceof HTMLImageElement"))
        XCTAssertTrue(common.contains("scheduleResponsiveMediaRefresh"))
        XCTAssertTrue(common.contains("window.visualViewport?.addEventListener("))
        XCTAssertTrue(common.contains("'resize',"))
        XCTAssertTrue(common.contains("armResponsiveDensityChange()"))
        XCTAssertTrue(common.contains("'srcset', 'sizes', 'media', 'type'"))
        XCTAssertTrue(common.contains("__vigilPageVerdictChanged"))
        XCTAssertTrue(youtube.contains("const probe = (requestedFeatures = featureKeys) => Promise.allSettled("))
        XCTAssertTrue(youtube.contains("[...new Set(requestedFeatures)].map(probeFeature)"))
        XCTAssertTrue(youtube.contains("inFlightProbes.get(key)"))
    }

    func testAdaptersPublishRefreshSurfacesAndCurrentYouTubePlaybackHooks() {
        let youtube = DOMAdapters.script(for: .youtube, audioEnabled: true)
        let instagram = DOMAdapters.script(for: .instagram, audioEnabled: true)

        for script in [youtube, instagram] {
            XCTAssertTrue(script.contains("type: 'surface'"))
            XCTAssertTrue(script.contains("refreshEligible"))
            XCTAssertTrue(script.contains("blocksRefresh"))
        }
        XCTAssertTrue(youtube.contains("service: 'youtube'"))
        XCTAssertTrue(youtube.contains("ytm-single-column-watch-next-results-renderer"))
        XCTAssertTrue(youtube.contains("ytm-video-with-context-renderer"))
        XCTAssertTrue(youtube.contains("explicitStartOffset"))
        XCTAssertTrue(youtube.contains("video.addEventListener('pause', pause)"))
        XCTAssertTrue(youtube.contains("addEventListener('pagehide'"))
        XCTAssertTrue(youtube.contains("__vigilPageVerdictChanged"))
        XCTAssertTrue(youtube.contains("const graceMilliseconds = route === 'watch' ? 6000 : 4500"))
        XCTAssertTrue(youtube.contains("setTimeout(() => scheduleHealth(0, true), 7000)"))
        XCTAssertTrue(instagram.contains("service: 'instagram'"))
        XCTAssertTrue(instagram.contains("refreshEligible: route === 'feed'"))
        XCTAssertTrue(instagram.contains("blocksRefresh: route !== 'feed'"))
        XCTAssertTrue(instagram.contains("path.startsWith('/stories/')) return 'story'"))
    }

    func testYouTubeHealthRecognizesCurrentWatchContainers() {
        let youtube = DOMAdapters.script(for: .youtube, audioEnabled: true)

        XCTAssertTrue(youtube.contains(
            #"'ytm-watch, ytd-watch-flexy, [page-subtype="watch"]'"#
        ))
        XCTAssertTrue(youtube.contains(
            "'ytm-player, ytd-player, #player-container-id, #player'"
        ))
        XCTAssertTrue(youtube.contains("firstVisibleYouTubeElement(youtubeWatchSelector)"))
    }

    @MainActor
    func testYouTubeVisibleWatchShellIsUsableBeforeVideoAttaches() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .youtube,
            loadInitialPages: false
        )

        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            """
            <html><body>
              <ytm-watch style="display:block;width:390px;height:700px">
                <h1>Fixture ordinary video</h1>
                <div id="deferred-player">Preparing video</div>
              </ytm-watch>
            </body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=fixture"))
        )

        for _ in 0..<60 where store.health[.youtube] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(
            store.health[.youtube],
            .ready,
            "A visible YouTube watch shell is usable while its video element attaches asynchronously"
        )
    }

    @MainActor
    func testYouTubeLateMediaVerdictClearsBlankWatchOverlay() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SocialWebViewStore(defaults: defaults, fixedService: .youtube, loadInitialPages: false,
                                       unclassifiedMediaPolicy: .conceal)
        let webView = store.webView(for: .youtube)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { webView.navigationDelegate = nil; webView.stopLoading(); window.isHidden = true }
        webView.loadHTMLString("""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>video:not([data-vigil-media-verdict="safe"]) { visibility:hidden!important }</style></head>
            <body><video id="fixture-video" style="width:360px;height:220px"></video></body></html>
            """, baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=fixture")))
        for _ in 0..<180 {
            if case .degraded = store.health[.youtube] { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard case .degraded = store.health[.youtube] else {
            return XCTFail("A player still concealed by its pending verdict must not count as a usable watch surface")
        }
        // Reveal after the adapter's one-time seven-second health check too;
        // that timer must not accidentally make this regression pass.
        try await Task.sleep(for: .milliseconds(1_300))
        // A native verdict changes owned attributes, without changing YouTube's
        // class/style or inserting a new node into its existing player.
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('fixture-video').dataset.vigilMediaVerdict = 'safe'"
        )
        for _ in 0..<60 where store.health[.youtube] != .ready {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(store.health[.youtube], .ready,
                       "The blocking recovery overlay must clear when the checked player becomes visible")
    }

    @MainActor
    func testYouTubeSuggestedRestrictionPreservesWatchDetailsAndControls() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SocialWebViewStore(defaults: defaults, fixedService: .youtube, loadInitialPages: false)
        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { webView.navigationDelegate = nil; webView.stopLoading(); window.isHidden = true }
        webView.loadHTMLString("""
            <html><body><ytm-watch style="display:block;width:390px;height:700px">
              <ytm-single-column-watch-next-results-renderer style="display:block">
                <h1 id="fixture-title">Fixture saved video</h1>
                <button id="fixture-save">Save to Watch Later</button>
                <ytm-video-with-context-renderer id="fixture-suggested" style="display:block;height:120px">
                  Suggested video
                </ytm-video-with-context-renderer>
                <yt-lockup-view-model id="fixture-lockup" style="display:block;height:120px">Suggested video</yt-lockup-view-model>
                <ytm-compact-video-renderer id="fixture-compact" style="display:block;height:120px">Suggested video</ytm-compact-video-renderer>
              </ytm-single-column-watch-next-results-renderer>
            </ytm-watch></body></html>
            """, baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=fixture")))
        try await waitForJavaScriptCondition("window.__vigilYouTubeInstalled === true", in: webView)
        for state in ["pending", "blocked"] {
            let result = try await webView.evaluateJavaScript("""
                document.documentElement.dataset.vigilYoutubeWatch = 'true';
                document.documentElement.dataset.vigilFeatureSuggested = '\(state)';
                document.documentElement.dataset.vigilPageVerdict = 'safe';
                ({ title: document.getElementById('fixture-title').getClientRects().length > 0,
                   save: document.getElementById('fixture-save').getClientRects().length > 0,
                   suggested: document.getElementById('fixture-suggested').getClientRects().length > 0,
                   lockup: document.getElementById('fixture-lockup').getClientRects().length > 0,
                   compact: document.getElementById('fixture-compact').getClientRects().length > 0 });
                """) as? [String: Bool]
            XCTAssertEqual(result?["title"], true)
            XCTAssertEqual(result?["save"], true)
            XCTAssertEqual(result?["suggested"], false, "Suggested videos must stay hidden in both policy states")
            XCTAssertEqual(result?["lockup"], false)
            XCTAssertEqual(result?["compact"], false)
        }
    }

    @MainActor
    func testYouTubeSlowStartupDoesNotFlashADegradedOverlayBeforeContentArrives() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .youtube,
            loadInitialPages: false
        )

        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            """
            <html><body>
              <main id="content" style="display:block;width:390px;height:760px">
                <div id="hidden-ancestor" style="display:block;width:360px;height:220px;opacity:0">
                  <ytm-item-section-renderer style="display:block;width:360px;height:220px">
                    Hidden prerendered content
                  </ytm-item-section-renderer>
                </div>
              </main>
            </body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/"))
        )

        try await waitForJavaScriptCondition("document.getElementById('hidden-ancestor') != null && window.__vigilYouTubeInstalled === true", in: webView)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(
            store.health[.youtube],
            .loading,
            "Content under a transparent ancestor must not end YouTube's loading grace period"
        )
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('hidden-ancestor').style.opacity = '1'"
        )

        for _ in 0..<60 where store.health[.youtube] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(store.health[.youtube], .ready)
    }

    @MainActor
    func testYouTubeLateSignInUIRecoversFromBlankRouteOverlay() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .youtube,
            loadInitialPages: false
        )
        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            "<html><body><main id=\"content\"></main></body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/feed/subscriptions"))
        )

        for _ in 0..<140 {
            if case .degraded = store.health[.youtube] { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case .degraded = store.health[.youtube] else {
            return XCTFail("The blank YouTube route should expose recovery after its grace period")
        }

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const topbar = document.createElement('ytm-mobile-topbar-renderer');
              topbar.style.cssText = 'display:block;width:390px;height:56px';
              topbar.textContent = 'YouTube';
              document.getElementById('content').appendChild(topbar);
              const navigation = document.createElement('ytm-pivot-bar-renderer');
              navigation.style.cssText = 'display:block;width:390px;height:64px';
              navigation.textContent = 'Home You';
              document.getElementById('content').appendChild(navigation);
              const link = document.createElement('a');
              link.href = 'https://accounts.google.com/ServiceLogin';
              link.textContent = 'Sign in';
              link.style.cssText = 'display:block;width:140px;height:44px';
              document.getElementById('content').appendChild(link);
            })()
            """
        )
        for _ in 0..<60 {
            if case .advisory = store.health[.youtube] { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case let .advisory(detail) = store.health[.youtube] else {
            return XCTFail("Late usable sign-in UI should replace the blocking blank-route overlay")
        }
        XCTAssertTrue(detail.contains("signed out"))
    }

    @MainActor
    func testYouTubeEmptySubscriptionsShellIsUsable() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .youtube,
            loadInitialPages: false
        )
        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            "<html><body><main id=\"content\"></main></body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/feed/subscriptions"))
        )

        for _ in 0..<140 {
            if case .degraded = store.health[.youtube] { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case .degraded = store.health[.youtube] else {
            return XCTFail("The blank subscriptions route should expose recovery before chrome appears")
        }
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const topbar = document.createElement('ytm-mobile-topbar-renderer');
              topbar.style.cssText = 'display:block;width:390px;height:56px';
              topbar.textContent = 'YouTube';
              const navigation = document.createElement('ytm-pivot-bar-renderer');
              navigation.style.cssText = 'display:block;width:390px;height:64px';
              navigation.innerHTML = '<a href="/">Home</a><a href="/feed/you">You</a>';
              document.body.prepend(topbar);
              document.body.appendChild(navigation);
            })()
            """
        )
        for _ in 0..<60 where store.health[.youtube] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(
            store.health[.youtube],
            .ready,
            "An intentionally empty subscriptions page remains usable through its visible YouTube chrome"
        )
    }

    @MainActor
    func testYouTubeEmptyHomeShellWaitsForHomeAvailability() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .youtube,
            loadInitialPages: false
        )
        let webView = store.webView(for: .youtube)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            """
            <html>
              <head><script>window.fetch = () => new Promise(() => {});</script></head>
              <body>
                <ytm-header style="display:block;width:390px;height:56px">YouTube</ytm-header>
                <main style="display:block;width:390px;height:700px"></main>
                <ytm-pivot-bar-renderer style="display:block;width:390px;height:64px">
                  <a href="/">Home</a><a href="/feed/you">You</a>
                </ytm-pivot-bar-renderer>
              </body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/"))
        )

        for _ in 0..<140 {
            if case .degraded = store.health[.youtube] { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case .degraded = store.health[.youtube] else {
            return XCTFail("A Home shell must not become usable while Home availability is unresolved")
        }
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.setAttribute('data-vigil-feature-home', 'available');
              document.dispatchEvent(new CustomEvent('__vigilPolicyFeaturesChanged', {
                detail: { key: 'home', blocked: false, tier: 'normal' }
              }));
            })()
            """
        )
        for _ in 0..<60 where store.health[.youtube] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(
            store.health[.youtube],
            .ready,
            "A verified available Home shell should recover without a reload"
        )
    }

    @MainActor
    func testInstagramSlowTextShellAndTransparentContentRemainLoadingUntilUsable() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .instagram,
            loadInitialPages: false
        )
        let webView = store.webView(for: .instagram)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }
        webView.loadHTMLString(
            """
            <html><body>
              <main id="content" style="display:block;width:390px;height:760px">Loading…</main>
            </body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )

        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(
            store.health[.instagram],
            .loading,
            "A generic text shell must not end Instagram's loading grace period"
        )
        _ = try await webView.evaluateJavaScript(
            """
            document.getElementById('content').innerHTML = `
              <div id="transparent-content" style="display:block;width:360px;height:240px;opacity:0">
                <article style="display:block;width:360px;height:220px">
                  <a href="/p/audit/" style="display:block;width:120px;height:44px">Post</a>
                </article>
              </div>
            `;
            """
        )
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertEqual(
            store.health[.instagram],
            .loading,
            "Content under a transparent ancestor must not publish Instagram ready"
        )

        _ = try await webView.evaluateJavaScript(
            "document.getElementById('transparent-content').style.opacity = '1'"
        )
        for _ in 0..<60 where store.health[.instagram] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(store.health[.instagram], .ready)
    }

    @MainActor
    func testInstagramKeepsUsableSurfaceVisibleDuringWarmDocumentNavigation() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SocialWebViewStore(
            defaults: defaults,
            fixedService: .instagram,
            loadInitialPages: false
        )
        let webView = store.webView(for: .instagram)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }

        webView.loadHTMLString(
            """
            <html><body><main><article style="display:block;width:360px;height:220px">
              <a href="/p/audit/" style="display:block;width:120px;height:44px">Post</a>
            </article></main></body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        for _ in 0..<80 where store.health[.instagram] != .ready {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(store.health[.instagram], .ready)

        webView.loadHTMLString(
            "<html><body><main>Loading…</main></body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))
        )
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(
            store.health[.instagram],
            .ready,
            "A warm protected navigation must not replace Instagram with the full-screen loading overlay"
        )
    }

    func testInstagramHealthWaitsForUsableRouteContentAndDetectsBrokenChallenges() {
        let instagram = DOMAdapters.script(for: .instagram, audioEnabled: true)

        XCTAssertTrue(instagram.contains("return 'login'"))
        XCTAssertTrue(instagram.contains("return 'challenge'"))
        XCTAssertTrue(instagram.contains("const instagramHealthSelectors = Object.freeze"))
        XCTAssertTrue(instagram.contains("const boundedPageText = (maximumNodes = 160, maximumCharacters = 16_000)"))
        XCTAssertTrue(instagram.contains("const hasStrongInstagramContent = (route, pageText)"))
        XCTAssertTrue(instagram.contains("const hasUsableChallengeControls = ()"))
        XCTAssertTrue(instagram.contains("const healthElementIsActionableOrMedia"))
        XCTAssertTrue(instagram.contains("const firstActionableHealthElement"))
        XCTAssertTrue(instagram.contains("const hasSemanticInstagramContent"))
        XCTAssertTrue(instagram.contains("if (modal && firstActionableHealthElement("))
        XCTAssertTrue(instagram.contains("route === 'feed' || route === 'login' || route === 'other'"))
        XCTAssertTrue(instagram.contains("route === 'login' || route === 'challenge'"))
        XCTAssertTrue(instagram.contains("? 6000"))
        XCTAssertTrue(instagram.contains("route === 'story'"))
        XCTAssertTrue(instagram.contains("? 5000"))
        XCTAssertTrue(instagram.contains("challengeSignalPattern.test(pageText)"))
        XCTAssertTrue(instagram.contains("route !== 'challenge' && !challengeSignaled && !failureSignaled"))
        XCTAssertTrue(instagram.contains("&& hasSemanticInstagramContent(route)"))
        XCTAssertFalse(instagram.contains(
            "|| firstUsableHealthElement(['main', '[role=\"main\"]', 'section'])"
        ))
        XCTAssertTrue(instagram.contains("did not provide usable verification controls"))
        XCTAssertTrue(instagram.contains("has not loaded a usable ${healthRouteLabel(route)} surface yet"))
        XCTAssertTrue(instagram.contains("if (healthRelevant) scheduleHealth(450)"))
        XCTAssertTrue(instagram.contains("__vigilPageVerdictChanged"))
        XCTAssertTrue(instagram.contains("scheduleHealth(0);"))
        XCTAssertTrue(instagram.contains("setTimeout(() => scheduleHealth(0, true), 7000)"))
        XCTAssertFalse(instagram.contains(
            "window.__vigilBridge({ type: 'health', state: 'ready', detail: '' });"
        ))
    }

    func testWarmInstagramHealthGapsStayNonBlocking() {
        XCTAssertTrue(SocialWebViewStore.isRecoverableInstagramHealthReport(
            "Instagram has not loaded a usable story surface yet.",
            service: .instagram,
            hadUsableContent: true
        ))
        XCTAssertTrue(SocialWebViewStore.isRecoverableInstagramHealthReport(
            "Instagram reported an error instead of a usable Reels surface.",
            service: .instagram,
            hadUsableContent: true
        ))
        XCTAssertFalse(SocialWebViewStore.isRecoverableInstagramHealthReport(
            "Instagram has not loaded a usable story surface yet.",
            service: .instagram,
            hadUsableContent: false
        ))
        XCTAssertFalse(SocialWebViewStore.isRecoverableInstagramHealthReport(
            "YouTube has not loaded a usable watch surface yet.",
            service: .youtube,
            hadUsableContent: true
        ))
    }

    func testWarmInstagramPreservesItsSurfaceThroughTransientNetworkFailures() {
        XCTAssertTrue(SocialWebViewStore.shouldPreserveInstagramSurface(
            after: NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost),
            service: .instagram,
            hadUsableContent: true
        ))
        XCTAssertFalse(SocialWebViewStore.shouldPreserveInstagramSurface(
            after: NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost),
            service: .instagram,
            hadUsableContent: false
        ))
        XCTAssertFalse(SocialWebViewStore.shouldPreserveInstagramSurface(
            after: NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed),
            service: .instagram,
            hadUsableContent: true
        ))
    }

    @MainActor
    func testInstagramAuthenticationSurfacesStayVisibleWithoutContentHooks() async throws {
        let fixtures: [(name: String, path: String, html: String)] = [
            (
                "challenge",
                "/challenge/",
                """
                <html><body>
                  <main style="display:block;width:320px;height:480px">
                    <form style="display:block;width:300px;height:240px">challenge_required</form>
                  </main>
                </body></html>
                """
            ),
            (
                "challenge-help-only",
                "/challenge/",
                """
                <html><body>
                  <main style="display:block;width:320px;height:480px">
                    <form style="display:block;width:300px;height:240px">
                      challenge_required
                      <a href="/help/" style="display:block;width:120px;height:44px">Help</a>
                    </form>
                  </main>
                </body></html>
                """
            ),
            (
                "challenge-unrelated-control",
                "/challenge/",
                """
                <html><body>
                  <nav style="display:block;width:320px;height:60px">
                    <div role="button" style="display:block;width:80px;height:44px">Menu</div>
                  </nav>
                  <main style="display:block;width:320px;height:420px">
                    <div>challenge_required</div>
                  </main>
                </body></html>
                """
            ),
            (
                "login-error",
                "/accounts/login/",
                """
                <html><body>
                  <main style="display:block;width:320px;height:480px">
                    <form style="display:block;width:300px;height:240px">
                      Sorry, something went wrong. There was a problem loading this page.
                    </form>
                  </main>
                </body></html>
                """
            ),
            (
                "login",
                "/accounts/login/",
                """
                <html><body>
                  <main style="display:block;width:320px;height:480px">
                    <form action="/accounts/login/" style="display:block;width:300px;height:240px">
                      <input name="username" aria-label="Username">
                      <input name="password" type="password" aria-label="Password">
                      <button type="submit">Log in</button>
                    </form>
                  </main>
                </body></html>
                """
            ),
            (
                "story",
                "/stories/audit/1/",
                """
                <html><body>
                  <main style="display:block;width:390px;height:760px">
                    <video style="display:block;width:360px;height:640px"></video>
                    <button aria-label="Next">Next</button>
                  </main>
                </body></html>
                """
            )
        ]
        var stores: [SocialWebViewStore] = []
        for fixture in fixtures {
            let suite = "\(#function).\(fixture.name)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defaults.removePersistentDomain(forName: suite)
            let store = SocialWebViewStore(
                defaults: defaults,
                fixedService: .instagram,
                loadInitialPages: false
            )
            store.webView(for: .instagram).loadHTMLString(
                fixture.html,
                baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com\(fixture.path)"))
            )
            stores.append(store)
        }

        let reachedExpectedStates = {
            guard stores.count == 6 else { return false }
            return stores.allSatisfy { $0.health[.instagram] == .ready }
        }
        for _ in 0..<180 where !reachedExpectedStates() {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertTrue(reachedExpectedStates(), "Meta's authentication UI must remain visible, including its own errors")
        for store in stores.prefix(5) {
            let hooks = try await store.webView(for: .instagram).evaluateJavaScript(
                "[Boolean(window.__vigilContentBootstrapInstalled), Boolean(window.__vigilEarlyMediaGate), Boolean(window.__vigilInstagramInstalled)]"
            ) as? [Bool]
            XCTAssertEqual(hooks, [false, false, false])
        }
        let storyHooks = try await stores[5].webView(for: .instagram).evaluateJavaScript(
            "[Boolean(window.__vigilContentBootstrapInstalled), Boolean(window.__vigilEarlyMediaGate), Boolean(window.__vigilInstagramInstalled)]"
        ) as? [Bool]
        // Unlike the authentication routes, Stories get Instagram's own
        // guards. The service intentionally uses the compatibility adapter
        // instead of the generic classifier and early media gate.
        XCTAssertEqual(storyHooks, [false, false, true])
        let installed = try await stores[5].webView(for: .instagram).evaluateJavaScript(
            DOMAdapters.mainFrameInstallationProbe(for: .instagram)
        )
        XCTAssertEqual(installed as? Bool, true)
    }

    func testConservativeTextClassifierStillChecksBoundedTextWhenPageIsLong() async {
        let policy = ExplicitContentTextPolicy.load()
        XCTAssertNotNil(policy, "The generated explicit-content policy must be bundled with the app target")
        let classifier = ConservativePageTextClassifier(policy: policy)
        let truncated = await classifier.classify(pageText: "ordinary page", wasTruncated: true)
        let explicit = await classifier.classify(pageText: "contains explicit sexual content", wasTruncated: false)
        let blockedBrand = await classifier.classify(pageText: "Continue reading on ToonGod", wasTruncated: false)
        let contextual = await classifier.classify(pageText: "A mature webtoon series", wasTruncated: false)
        let ordinary = await classifier.classify(pageText: "ordinary page", wasTruncated: false)
        let unrelatedAdult = await classifier.classify(pageText: "Adult learning and professional development", wasTruncated: false)
        XCTAssertEqual(truncated, .safe)
        XCTAssertEqual(explicit, .sensitive)
        XCTAssertEqual(blockedBrand, .sensitive)
        XCTAssertEqual(contextual, .sensitive)
        XCTAssertEqual(ordinary, .safe)
        XCTAssertEqual(unrelatedAdult, .safe)
    }

    func testTextClassifierFailsClosedWhenGeneratedPolicyIsUnavailableOrIncomplete() async {
        let missing = ConservativePageTextClassifier(policy: nil)
        let incompletePolicy = ExplicitContentTextPolicy(
            schemaVersion: ExplicitContentTextPolicy.currentSchemaVersion,
            terms: ["porn"],
            phrases: ["explicit sexual content"],
            contextualRules: []
        )

        XCTAssertFalse(incompletePolicy.isUsable)
        let missingVerdict = await missing.classify(pageText: "ordinary page", wasTruncated: false)
        let incompleteVerdict = await ConservativePageTextClassifier(policy: incompletePolicy)
            .classify(pageText: "ordinary page", wasTruncated: false)
        XCTAssertEqual(missingVerdict, .unknown)
        XCTAssertEqual(incompleteVerdict, .unknown)
    }

    func testInjectedMediaClassifierCanBeUsedWithoutAProductionModel() async {
        let classifier = StubMediaClassifier(verdict: .sensitive)
        let verdict = await classifier.classify(imageData: Data([1, 2, 3]))
        XCTAssertEqual(verdict, .sensitive)
    }

    func testUnclassifiedMediaPolicyDefaultsRestrictiveAndOnlyRelaxesUnknown() {
        let defaultPolicy = UnclassifiedMediaPolicy(infoDictionaryValue: nil)
        let invalidPolicy = UnclassifiedMediaPolicy(infoDictionaryValue: "allow")
        let personalTeamPolicy = UnclassifiedMediaPolicy(infoDictionaryValue: "reveal-unclassified")

        XCTAssertEqual(defaultPolicy, .conceal)
        XCTAssertEqual(invalidPolicy, .conceal)
        XCTAssertEqual(personalTeamPolicy, .revealUnclassified)
        XCTAssertEqual(personalTeamPolicy.resolve(.unknown), .safe)
        XCTAssertEqual(personalTeamPolicy.resolve(.safe), .safe)
        XCTAssertEqual(personalTeamPolicy.resolve(.sensitive), .sensitive)
        XCTAssertEqual(defaultPolicy.resolve(.unknown), .unknown)
    }

    func testPersonalTeamBootstrapAllowsUnclassifiedVisualsButKeepsInspection() {
        let bootstrap = DOMAdapters.contentFilterBootstrap(for: .revealUnclassified)
        let script = DOMAdapters.script(for: .youtube, audioEnabled: true)

        XCTAssertTrue(bootstrap.contains("filter: blur"))
        XCTAssertFalse(bootstrap.contains("background-image: none"))
        XCTAssertFalse(bootstrap.contains("canvas, object, embed"))
        XCTAssertTrue(bootstrap.contains("vigilUnclassifiedMediaPolicy = 'reveal-unclassified'"))
        XCTAssertTrue(script.contains("mediaCandidate"))
        XCTAssertTrue(script.contains("pageText"))
        XCTAssertTrue(script.contains("/shorts"))
    }

    func testDeepLinksResolveServices() throws {
        XCTAssertEqual(SocialService.resolve(try XCTUnwrap(URL(string: "vigilsocial://open/youtube"))), .youtube)
        XCTAssertEqual(SocialService.resolve(try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))), .instagram)
        XCTAssertEqual(SocialService.allCases, [.instagram, .youtube, .snapchat, .linkedin, .facebook, .x, .tiktok, .reddit])
        XCTAssertNil(SocialService.resolve(try XCTUnwrap(URL(string: "http://www.instagram.com/"))))
        XCTAssertNil(SocialService.resolve(try XCTUnwrap(URL(string: "https://example.com/"))))
    }

    func testServicesOnlyAllowTheirRequiredHTTPSNavigationHosts() throws {
        XCTAssertTrue(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(URL(string: "https://accounts.google.com/"))))
        XCTAssertTrue(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://consent.youtube.com/m")
        )))
        XCTAssertTrue(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID?ssdc=opaque")
        )))
        XCTAssertTrue(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID/")
        )))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/%53etSID")
        )))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/CheckConnection")
        )))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/RotateCookiesPage")
        )))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com:8443/accounts/SetSID")
        )))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(URL(string: "https://music.youtube.com/"))))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(URL(string: "https://example.com/"))))
        XCTAssertFalse(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(URL(string: "https://m.youtube.com:8443/watch?v=abc"))))
        XCTAssertTrue(SocialService.youtube.allowsNavigation(to: try XCTUnwrap(URL(string: "https://m.youtube.com:443/watch?v=abc"))))
        XCTAssertFalse(SocialService.instagram.allowsNavigation(to: try XCTUnwrap(URL(string: "http://www.instagram.com/"))))
        XCTAssertFalse(SocialService.instagram.allowsNavigation(to: try XCTUnwrap(URL(string: "https://www.instagram.com:8443/"))))
        XCTAssertTrue(SocialService.instagram.allowsNavigation(to: try XCTUnwrap(URL(string: "https://www.facebook.com/login.php"))))
        XCTAssertTrue(SocialService.instagram.allowsNavigation(to: try XCTUnwrap(URL(string: "https://www.facebook.com/v21.0/dialog/oauth?client_id=1"))))
        XCTAssertFalse(SocialService.instagram.allowsNavigation(to: try XCTUnwrap(URL(string: "https://www.facebook.com/"))))
        XCTAssertTrue(SocialService.instagram.isCanonicalAppHost("www.instagram.com"))
        XCTAssertFalse(SocialService.instagram.isCanonicalAppHost("help.instagram.com"))
        XCTAssertTrue(SocialService.youtube.isCanonicalAppHost("m.youtube.com"))
        XCTAssertFalse(SocialService.youtube.isCanonicalAppHost("accounts.google.com"))
    }

    func testAuthenticationDocumentsBypassContentInjection() throws {
        for path in [
            "/accounts/login/",
            "/accounts/password/reset/",
            "/accounts/account_recovery/",
            "/accounts/onetap/",
            "/accounts/challenge/",
            "/accounts/verification/",
            "/challenge/",
            "/checkpoint/",
            "/accounts/two_factor/"
        ] {
            XCTAssertTrue(SocialService.instagram.usesUnmodifiedAuthenticationDocument(
                try XCTUnwrap(URL(string: "https://www.instagram.com\(path)"))
            ))
        }
        XCTAssertTrue(SocialService.instagram.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://www.facebook.com/dialog/oauth?client_id=1"))
        ))
        XCTAssertFalse(SocialService.instagram.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        ))
        XCTAssertFalse(SocialService.instagram.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))
        ))
        XCTAssertFalse(SocialService.instagram.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://www.facebook.com/"))
        ))
        XCTAssertTrue(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.google.com/ServiceLogin"))
        ))
        XCTAssertTrue(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://consent.youtube.com/m"))
        ))
        XCTAssertTrue(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.youtube.com/accounts/SetSID?ssdc=opaque"))
        ))
        XCTAssertTrue(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.youtube.com/accounts/CheckConnection"))
        ))
        XCTAssertTrue(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.youtube.com/RotateCookiesPage"))
        ))
        XCTAssertFalse(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.youtube.com/RotateCookies"))
        ))
        for encodedPath in [
            "/accounts/%53etSID",
            "/accounts/Check%43onnection",
            "/RotateCookies%50age"
        ] {
            XCTAssertFalse(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
                try XCTUnwrap(URL(string: "https://accounts.youtube.com\(encodedPath)"))
            ))
        }
        XCTAssertFalse(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://accounts.google.com.example.com/ServiceLogin"))
        ))
        XCTAssertFalse(SocialService.youtube.usesUnmodifiedAuthenticationDocument(
            try XCTUnwrap(URL(string: "https://m.youtube.com/signin"))
        ))

        let instagramStart = DOMAdapters.documentStartScript(
            for: .instagram,
            unclassifiedMediaPolicy: .conceal,
            audioEnabled: true
        )
        let youtubeStart = DOMAdapters.documentStartScript(
            for: .youtube,
            unclassifiedMediaPolicy: .conceal,
            audioEnabled: true
        )
        let instagramEndScripts = [
            DOMAdapters.installedFrameSafetyScript(for: .instagram, audioEnabled: true),
            DOMAdapters.installedFrameRoutePolicyGuard(for: .instagram),
            DOMAdapters.installedControlsScript(for: .instagram)
        ]
        XCTAssertTrue(instagramStart.contains("Keep Meta's authentication and security-check environment pristine"))
        XCTAssertTrue(instagramStart.contains("__vigilAuthenticationTransitionWatchdogInstalled"))
        XCTAssertTrue(instagramStart.contains("location.reload()"))
        XCTAssertTrue(instagramEndScripts.allSatisfy {
            $0.contains("Keep Meta's authentication and security-check environment pristine")
        })
        XCTAssertTrue(youtubeStart.contains("host === 'accounts.google.com'"))
        XCTAssertTrue(youtubeStart.contains("host === 'consent.youtube.com'"))
        XCTAssertTrue(youtubeStart.contains("host === 'accounts.youtube.com'"))
        XCTAssertTrue(youtubeStart.contains("'/accounts/SetSID'"))
        XCTAssertTrue(youtubeStart.contains("'/accounts/CheckConnection'"))
        XCTAssertTrue(youtubeStart.contains("'/RotateCookiesPage'"))
        XCTAssertTrue(youtubeStart.contains("first-party auth/session frames completely outside Vigil's"))
    }

    func testEmbeddedNavigationRestoresRequiredServiceFramesWithoutBecomingABrowser() throws {
        XCTAssertTrue(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "about:blank"))))
        XCTAssertTrue(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID?ssdc=opaque")
        )))
        XCTAssertTrue(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/CheckConnection")
        )))
        XCTAssertTrue(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/RotateCookiesPage/")
        )))
        XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/RotateCookies")
        )))
        for encodedPath in [
            "/accounts/%53etSID",
            "/accounts/Check%43onnection",
            "/RotateCookies%50age"
        ] {
            XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(
                URL(string: "https://accounts.youtube.com\(encodedPath)")
            )))
        }
        XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "https://m.youtube.com/shorts/abc"))))
        XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "blob:https://m.youtube.com/player"))))
        XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "https://www.youtube-nocookie.com/embed/abc"))))
        XCTAssertFalse(SocialService.youtube.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "https://example.com/embed/abc"))))
        XCTAssertFalse(SocialService.instagram.allowsEmbeddedNavigation(to: try XCTUnwrap(URL(string: "data:text/html,hello"))))
    }

    func testYouTubeShortsIsARestrictedNavigationSurface() throws {
        XCTAssertTrue(SocialService.youtube.isRestrictedSurface(try XCTUnwrap(URL(string: "https://m.youtube.com/shorts/abc"))))
        XCTAssertFalse(SocialService.youtube.isRestrictedSurface(try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=abc"))))
        XCTAssertTrue(SocialService.youtube.isRestrictedSurface(try XCTUnwrap(URL(string: "https://example.com/shorts/abc"))))
    }

    func testEveryServiceHasAnHTTPSHomeURL() {
        for service in SocialService.allCases {
            XCTAssertEqual(service.homeURL.scheme, "https")
        }
        XCTAssertEqual(SocialService.instagram.homeURL.path, "/")
        XCTAssertEqual(SocialService.youtube.homeURL.path, "/")
    }

    func testYouTubeAdapterBlocksShortsAndPersistsPlayback() {
        let script = DOMAdapters.script(for: .youtube, audioEnabled: true)
        XCTAssertTrue(script.contains("/shorts"))
        XCTAssertTrue(script.contains("enforceRestrictedLocation"))
        XCTAssertTrue(script.contains("/feed/recommended"))
        XCTAssertTrue(script.contains("/feed/explore"))
        XCTAssertTrue(script.contains("searchParams.get('search_query')"))
        XCTAssertTrue(script.contains("if (window !== window.top) return"))
        XCTAssertTrue(script.contains("'yt-navigate-start', 'yt-navigate-finish'"))
        XCTAssertTrue(script.contains("if (location.href !== lastPolicyRouteURL) scheduleRoutePolicyCheck()"))
        XCTAssertTrue(script.contains("html[data-vigil-route-policy-blocked] body"))
        XCTAssertTrue(script.contains("['home', 'explore', 'suggested', 'ads']"))
        XCTAssertTrue(script.contains("__vigil_feature"))
        XCTAssertTrue(script.contains("response.ok"))
        XCTAssertTrue(script.contains("response.status >= 200"))
        XCTAssertTrue(script.contains("responseURL.protocol === 'https:'"))
        XCTAssertTrue(script.contains("allowedHosts.includes(responseHost)"))
        XCTAssertTrue(script.contains("responseURL.searchParams.get('__vigil_feature') === key"))
        XCTAssertTrue(script.contains("method: 'HEAD'"))
        XCTAssertTrue(script.contains("cache: 'no-store'"))
        XCTAssertTrue(script.contains("credentials: 'include'"))
        XCTAssertTrue(script.contains("new Map(featureKeys.map((key) => [key, null]))"))
        XCTAssertTrue(script.contains("data-vigil-feature-${key}`, 'pending'"))
        XCTAssertFalse(script.contains("!response.redirected"))
        XCTAssertFalse(script.contains("responseURL.search === requestedURL.search"))
        XCTAssertFalse(script.contains("ALLOWED_HOSTS"))
        XCTAssertTrue(script.contains("data-vigil-feature-home=\"blocked\""))
        XCTAssertTrue(script.contains("data-vigil-feature-suggested=\"blocked\""))
        XCTAssertTrue(script.contains("removeAttribute('data-vigil-hidden-feature')"))
        XCTAssertFalse(script.contains("data-vigil-policy-tier=\"soft\""))
        XCTAssertTrue(script.contains("playbackRequest"))
        XCTAssertTrue(script.contains("__vigilRestorePlayback"))
        XCTAssertTrue(script.contains("videoHasActiveAd(video)"))
        XCTAssertTrue(script.contains("ytm-open-app-button"))
        XCTAssertTrue(script.contains("disallowed_useragent"))
        XCTAssertTrue(script.contains("YouTube is signed out"))
    }

    @MainActor
    func testYouTubeCachedNativePushStateCannotBypassShortsPolicy() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .youtube),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )

        let loaded = expectation(description: "YouTube cached-history fixture loaded")
        let initialDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = initialDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <script>
                  window.__vigilFixtureNativePushState = history.pushState;
                  window.__vigilFixtureMessages = [];
                  window.__vigilBridge = (payload) => window.__vigilFixtureMessages.push(payload);
                </script>
              </head>
              <body><main id="fixture">YouTube route fixture</main></body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=audit"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "window.__vigilYouTubeInstalled === true",
            in: webView
        )

        let redirected = expectation(description: "Shorts redirected to YouTube subscriptions")
        let routeDelegate = RoutePolicyNavigationDelegate(
            expectedHost: "m.youtube.com",
            expectedPath: "/feed/subscriptions",
            expectation: redirected
        )
        webView.navigationDelegate = routeDelegate
        _ = try? await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureUsedCachedHistory =
                window.__vigilFixtureNativePushState !== history.pushState;
              window.__vigilFixtureNativePushState.call(history, {}, '', '/shorts/audit');
              document.dispatchEvent(new Event('yt-navigate-finish'));
              const mutation = document.createElement('ytm-reel-item-renderer');
              document.getElementById('fixture').appendChild(mutation);
              return true;
            })()
            """
        )
        await fulfillment(of: [redirected], timeout: 3)

        XCTAssertEqual(routeDelegate.matchedURL?.host, "m.youtube.com")
        XCTAssertEqual(routeDelegate.matchedURL?.path, "/feed/subscriptions")
        let rawState = try await webView.evaluateJavaScript(
            """
            ({
              usedCachedHistory: window.__vigilFixtureUsedCachedHistory === true,
              policy: document.documentElement.dataset.vigilRoutePolicyBlocked || '',
              hidden: getComputedStyle(document.body).visibility === 'hidden',
              reported: window.__vigilFixtureMessages.some((message) =>
                String(message.detail || '').includes('Shorts is intentionally unavailable')
              )
            })
            """
        )
        let state = try XCTUnwrap(rawState as? [String: Any])
        XCTAssertEqual(state["usedCachedHistory"] as? Bool, true)
        XCTAssertEqual(state["policy"] as? String, "shorts")
        XCTAssertEqual(state["hidden"] as? Bool, true)
        XCTAssertEqual(state["reported"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            window.__vigilFixtureNativePushState.call(history, {}, '', '/watch?v=recovered');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            """
        )
        try await waitForJavaScriptCondition(
            """
            !document.documentElement.hasAttribute('data-vigil-route-policy-blocked')
              && getComputedStyle(document.body).visibility !== 'hidden'
            """,
            in: webView
        )
    }

    @MainActor
    func testYouTubeCachedNativePushStateCannotBypassDynamicRoutePolicy() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .youtube),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )

        let loaded = expectation(description: "YouTube dynamic-route fixture loaded")
        let initialDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = initialDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <script>
                  window.__vigilFixtureNativePushState = history.pushState;
                  window.__vigilFixtureMessages = [];
                  window.__vigilBridge = (payload) => window.__vigilFixtureMessages.push(payload);
                  window.fetch = () => new Promise(() => {});
                </script>
              </head>
              <body><main id="fixture">YouTube dynamic route fixture</main></body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=audit"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "window.__vigilYouTubeInstalled === true",
            in: webView
        )

        let blockedRoutes = [
            (feature: "explore", route: "/feed/explore"),
            (feature: "home", route: "/feed/recommended"),
            (feature: "home", route: "/"),
            (feature: "suggested", route: "/results?search_query=shorts+audit")
        ]
        for blockedRoute in blockedRoutes {
            _ = try await webView.evaluateJavaScript(
                """
                window.__vigilFixtureNativePushState.call(history, {}, '', '/watch?v=recovered');
                document.dispatchEvent(new Event('yt-navigate-finish'));
                """
            )
            try await waitForJavaScriptCondition(
                "!document.documentElement.hasAttribute('data-vigil-route-policy-blocked')",
                in: webView
            )

            let redirected = expectation(
                description: "\(blockedRoute.feature) redirected to YouTube subscriptions"
            )
            let routeDelegate = RoutePolicyNavigationDelegate(
                expectedHost: "m.youtube.com",
                expectedPath: "/feed/subscriptions",
                expectation: redirected
            )
            webView.navigationDelegate = routeDelegate
            webView.callAsyncJavaScript(
                """
                document.documentElement.setAttribute(
                  `data-vigil-feature-${feature}`,
                  'blocked'
                );
                document.dispatchEvent(new CustomEvent('__vigilPolicyFeaturesChanged', {
                  detail: { key: feature, blocked: true, tier: 'soft' }
                }));
                window.__vigilFixtureNativePushState.call(history, {}, '', route);
                document.dispatchEvent(new Event('yt-navigate-finish'));
                """,
                arguments: [
                    "feature": blockedRoute.feature,
                    "route": blockedRoute.route
                ],
                in: nil,
                in: .page
            )
            await fulfillment(of: [redirected], timeout: 3)

            XCTAssertEqual(routeDelegate.matchedURL?.path, "/feed/subscriptions")
            let rawState = try await webView.evaluateJavaScript(
                """
                ({
                  policy: document.documentElement.dataset.vigilRoutePolicyBlocked || '',
                  hidden: getComputedStyle(document.body).visibility === 'hidden'
                })
                """
            )
            let state = try XCTUnwrap(rawState as? [String: Any])
            XCTAssertEqual(state["policy"] as? String, blockedRoute.feature)
            XCTAssertEqual(state["hidden"] as? Bool, true)
        }
    }

    func testInstagramAdapterPreservesSiteLayoutAndMatchesIndependentNativeControls() {
        let script = DOMAdapters.script(for: .instagram, audioEnabled: true)
        XCTAssertFalse(script.contains("body { max-width: none"))
        XCTAssertFalse(script.contains("touch-action: pan-x pan-y"))
        XCTAssertTrue(script.contains("['reels', 'explore', 'suggested', 'shopping', 'ads']"))
        XCTAssertTrue(script.contains("a[href=\"/reels/\"]"))
        XCTAssertTrue(script.contains("data-vigil-feature-shopping=\"available\""))
        XCTAssertTrue(script.contains("exactLeafLabel(card, ['sponsored'])"))
        XCTAssertFalse(script.contains("navigation.insertBefore(reelsItem, directItem)"))
        XCTAssertTrue(script.contains("feature === 'suggested'"))
        XCTAssertFalse(script.contains("data-vigil-instagram-route-feature=\"reels\""))
        XCTAssertTrue(script.contains("html[data-vigil-route-policy-blocked] body"))
        XCTAssertTrue(script.contains("const enforceRoute = () =>"))
        XCTAssertTrue(script.contains("featureState('suggested') !== 'available'"))
        XCTAssertFalse(script.contains("location.replace('/accounts/login/')"))
        XCTAssertTrue(script.contains("removeAttribute('data-vigil-hidden-feature')"))
        XCTAssertTrue(script.contains("__vigilAudioPreferred = configuredAudioPreference"))
        XCTAssertTrue(script.contains("vigilMutedByPreference"))
        XCTAssertFalse(script.contains("window.__vigilAudioPreferred && hasGesture"))
        XCTAssertTrue(script.contains("data-vigil-instagram-comments-sheet=\"true\""))
        XCTAssertFalse(script.contains("height: 52dvh !important"))
        XCTAssertTrue(script.contains("const isInstagramCommentsDialog"))
        XCTAssertTrue(script.contains("normalizeCommentSheets()"))
        XCTAssertTrue(script.contains("const instagramCommentSheetFor"))
        XCTAssertTrue(script.contains("const nestedCommentPanel"))
        XCTAssertTrue(script.contains("const rememberCommentPlayback"))
        XCTAssertTrue(script.contains("window.__vigilEarlyMediaGate?.isHeld?.(media)"))
        XCTAssertFalse(script.contains("const minimumReelsNormalizationInterval = 320"))
        XCTAssertFalse(script.contains("link.rel = 'prefetch'"))
        XCTAssertFalse(script.contains("const reconcileRepostControl"))
        XCTAssertFalse(script.contains("scrollBy({"))
        XCTAssertFalse(script.contains("scrollTop = target"))
    }

    @MainActor
    func testInstagramCommentsPreserveNativeSheetAndPlayingMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Instagram comments fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>html,body{margin:0;width:100%;height:100%}</style>
            </head><body>
              <main><article>
                <video id="media" src="https://www.instagram.com/fixture-selected.mp4" style="display:block;width:390px;height:520px"></video>
                <button id="open-comments" aria-label="Comments">Open comments</button>
              </article></main>
              <script>
                const media = document.getElementById('media');
                let playing = true;
                window.__vigilFixturePlayCalls = 0;
                Object.defineProperty(media, 'paused', {
                  configurable: true,
                  get: () => !playing
                });
                Object.defineProperty(media, 'ended', {
                  configurable: true,
                  get: () => false
                });
                media.play = () => {
                  playing = true;
                  window.__vigilFixturePlayCalls += 1;
                  return Promise.resolve();
                };
                document.getElementById('open-comments').addEventListener('click', () => {
                  playing = false;
                  const dialog = document.createElement('section');
                  dialog.id = 'post-dialog';
                  dialog.setAttribute('role', 'dialog');
                  dialog.setAttribute('aria-label', 'Post');
                  dialog.style.cssText = 'position:fixed;inset:0;width:390px;height:844px';
                  const comments = document.createElement('section');
                  comments.id = 'comments';
                  comments.style.cssText = 'position:absolute;left:0;bottom:0;width:390px;height:420px;transform:translate3d(0,0,0);background:white';
                  comments.innerHTML = '<h2>Comments</h2><textarea placeholder="Add a comment…"></textarea>';
                  dialog.append(media, comments);
                  document.body.append(dialog);
                });
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/p/fixture/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await evaluateJavaScriptRetryingKnownGestureTransition("if(!document.getElementById('comments'))document.getElementById('open-comments').click();true;", in: webView)
        try await waitForJavaScriptCondition(
            "document.getElementById('comments')?.dataset.vigilInstagramCommentsSheet === 'true' && !document.getElementById('media').paused",
            in: webView
        )

        let geometry = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const rect = document.getElementById('comments').getBoundingClientRect();
              const outer = document.getElementById('post-dialog');
              return {
                top: rect.top,
                bottom: rect.bottom,
                viewport: innerHeight,
                outerHeight: outer.getBoundingClientRect().height,
                outerSheet: outer.dataset.vigilInstagramCommentsSheet || '',
                playCalls: window.__vigilFixturePlayCalls,
                playing: !document.getElementById('media').paused,
                visible: getComputedStyle(document.getElementById('media')).visibility === 'visible'
              };
            })()
            """, in: webView
        ) as? [String: Any]
        let top = try XCTUnwrap(geometry?["top"] as? Double)
        let bottom = try XCTUnwrap(geometry?["bottom"] as? Double)
        let viewport = try XCTUnwrap(geometry?["viewport"] as? Double)
        XCTAssertEqual(bottom, viewport, accuracy: 2)
        XCTAssertEqual(top, viewport - 420, accuracy: 2)
        XCTAssertGreaterThan(try XCTUnwrap(geometry?["outerHeight"] as? Double), 700)
        XCTAssertEqual(geometry?["outerSheet"] as? String, "")
        XCTAssertEqual(geometry?["playCalls"] as? Int, 1)
        XCTAssertEqual(geometry?["playing"] as? Bool, true)
        XCTAssertEqual(geometry?["visible"] as? Bool, true, "Opening comments preserves the selected video's source and visibility")
        _ = try await evaluateJavaScriptWithCompletion("document.querySelector('main article').append(document.getElementById('media'));document.getElementById('post-dialog').remove();true;", in: webView)
        try await waitForJavaScriptCondition("document.getElementById('media').dataset.vigilSingleReelMedia === 'allowed' && getComputedStyle(document.getElementById('media')).visibility === 'visible'", in: webView)
        _ = try await evaluateJavaScriptWithCompletion("document.getElementById('media').src='https://www.instagram.com/fixture-next.mp4';true;", in: webView)
        try await waitForJavaScriptCondition("getComputedStyle(document.getElementById('media')).visibility === 'hidden'", in: webView)
    }

    @MainActor
    func testInstagramFullScreenReelIsNotMistakenForCommentsSheet() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "full-screen Reel fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>html,body{margin:0;width:100%;height:100%;background:black;color:white}</style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilFixtureMessages = [];
                window.__vigilBridge = (payload) => window.__vigilFixtureMessages.push(payload);
              </script>
            </head><body>
              <section id="reel" role="dialog" aria-label="Reel"
                style="position:fixed;inset:0;width:390px;height:780px">
                <video id="reel-video" style="display:block;width:390px;height:650px"></video>
                <div id="description" style="position:absolute;left:12px;bottom:20px;width:280px;height:72px">
                  <span>Comments</span><a href="/royaluser/">royaluser</a><span> The complete Reel description stays visible.</span>
                  <textarea aria-label="Add a comment" placeholder="Add a comment…"></textarea>
                </div>
              </section>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reel/fixture/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "document.documentElement.dataset.vigilFeatureReels === 'available'",
            in: webView
        )
        try await Task.sleep(nanoseconds: 250_000_000)

        let state = try await webView.evaluateJavaScript(
            """
            (() => {
              const reel = document.getElementById('reel');
              const description = document.getElementById('description');
              const reelRect = reel.getBoundingClientRect();
              const descriptionRect = description.getBoundingClientRect();
              return {
                commentsSheet: reel.dataset.vigilInstagramCommentsSheet || '',
                reelHeight: reelRect.height,
                descriptionVisible: getComputedStyle(description).display !== 'none'
                  && descriptionRect.bottom <= reelRect.bottom,
                reportedReels: window.__vigilFixtureMessages.some((message) =>
                  message.type === 'surface' && message.route === 'reels' && message.fullBleedTop === false
                )
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["commentsSheet"] as? String, "")
        XCTAssertGreaterThan(try XCTUnwrap(state?["reelHeight"] as? Double), 700)
        XCTAssertEqual(state?["descriptionVisible"] as? Bool, true)
        XCTAssertEqual(state?["reportedReels"] as? Bool, true)
    }

    @MainActor
    func testInstagramDirectSurfacesSplitInboxAndThreadSynchronouslyOnRouteChange() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram Direct route fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            """
            <html><head><script>
              window.__vigilFixtureMessages = [];
              window.__vigilBridge = (payload) => window.__vigilFixtureMessages.push(payload);
            </script></head><body>
              <main><a href="/direct/t/fixture/">Conversation</a><textarea></textarea></main>
            </body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "window.__vigilFixtureMessages.some((message) => message.route === 'directInbox')",
            in: webView
        )

        let synchronousRoute = try await webView.evaluateJavaScript(
            """
            (() => {
              history.pushState({}, '', '/direct/t/fixture/');
              document.dispatchEvent(new Event('__vigilRouteChanged'));
              return window.__vigilFixtureMessages.filter((message) => message.type === 'surface').at(-1)?.route;
            })()
            """
        ) as? String
        XCTAssertEqual(synchronousRoute, "directThread")
        let directFullBleed = try await webView.evaluateJavaScript(
            "window.__vigilFixtureMessages.filter((message) => message.type === 'surface').at(-1)?.fullBleedTop"
        ) as? Bool
        XCTAssertEqual(directFullBleed, false)
    }

    @MainActor
    func testInstagramDirectQuickTapActivatesOnceAndLongHoldKeepsTheMessageMenu() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram Direct touch fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            """
            <html><body>
              <div id="message-row">
                <a id="conversation" href="/direct/t/friend/">
                  <span id="conversation-label">Friend</span>
                </a>
                <button id="message-menu" hidden>React · More</button>
              </div>
              <script>
                window.__vigilDirectFixture = {
                  clicks: 0,
                  menuClicks: 0,
                  pointerUps: 0,
                  holdTimer: 0,
                  pointer(type, id, x = 80, y = 120) {
                    document.getElementById('conversation-label').dispatchEvent(
                      new PointerEvent(type, {
                        bubbles: true,
                        cancelable: true,
                        pointerId: id,
                        pointerType: 'touch',
                        isPrimary: true,
                        clientX: x,
                        clientY: y,
                        button: 0
                      })
                    );
                  }
                };
                const fixture = window.__vigilDirectFixture;
                const conversation = document.getElementById('conversation');
                conversation.addEventListener('click', (event) => {
                  event.preventDefault();
                  fixture.clicks += 1;
                  document.getElementById('message-menu').hidden = true;
                });
                document.getElementById('message-menu').addEventListener('click', () => {
                  fixture.menuClicks += 1;
                });
                conversation.addEventListener('pointerdown', () => {
                  clearTimeout(fixture.holdTimer);
                  fixture.holdTimer = setTimeout(() => {
                    document.getElementById('message-menu').hidden = false;
                  }, 320);
                });
                conversation.addEventListener('pointerup', () => {
                  fixture.pointerUps += 1;
                  clearTimeout(fixture.holdTimer);
                });
                conversation.addEventListener('pointercancel', () => {
                  clearTimeout(fixture.holdTimer);
                });
              </script>
            </body></html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const fixture = window.__vigilDirectFixture;
              fixture.pointer('pointerdown', 51);
              fixture.pointer('pointerup', 51);
              // Model the hover menu appearing beneath the touch before
              // WebKit's compatibility click. It must not steal activation.
              document.getElementById('message-menu').hidden = false;
              document.getElementById('message-menu').dispatchEvent(
                new MouseEvent('click', {
                  bubbles: true,
                  cancelable: true,
                  clientX: 80,
                  clientY: 120
                })
              );
            })()
            """
        )
        try await Task.sleep(nanoseconds: 50_000_000)
        let quickTap = try await webView.evaluateJavaScript(
            """
            ({
              clicks: window.__vigilDirectFixture.clicks,
              menuClicks: window.__vigilDirectFixture.menuClicks,
              pointerUps: window.__vigilDirectFixture.pointerUps,
              menuVisible: !document.getElementById('message-menu').hidden
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(quickTap?["clicks"] as? Int, 1)
        XCTAssertEqual(quickTap?["menuClicks"] as? Int, 0)
        XCTAssertEqual(quickTap?["pointerUps"] as? Int, 1)
        XCTAssertEqual(quickTap?["menuVisible"] as? Bool, false)

        _ = try await webView.evaluateJavaScript(
            "window.__vigilDirectFixture.pointer('pointerdown', 52)"
        )
        try await Task.sleep(nanoseconds: 500_000_000)
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilDirectFixture.pointer('pointerup', 52);
              document.getElementById('conversation-label').dispatchEvent(
                new MouseEvent('click', {
                  bubbles: true,
                  cancelable: true,
                  clientX: 80,
                  clientY: 120
                })
              );
            })()
            """
        )
        try await Task.sleep(nanoseconds: 50_000_000)
        let longHold = try await webView.evaluateJavaScript(
            """
            ({
              clicks: window.__vigilDirectFixture.clicks,
              menuClicks: window.__vigilDirectFixture.menuClicks,
              pointerUps: window.__vigilDirectFixture.pointerUps,
              menuVisible: !document.getElementById('message-menu').hidden
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(longHold?["clicks"] as? Int, 1)
        XCTAssertEqual(longHold?["menuClicks"] as? Int, 0)
        XCTAssertEqual(longHold?["pointerUps"] as? Int, 2)
        XCTAssertEqual(longHold?["menuVisible"] as? Bool, true)
    }

    @MainActor
    func testInstagramReelsSnapPrimeHighDensityMediaAndProtectCaptionHitTarget() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.isHidden = true
        }

        let loaded = expectation(description: "Reels geometry fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%;overflow:hidden;background:black;color:white}
                #reels-scroll{position:fixed;inset:0 0 64px 0;overflow-y:scroll;scroll-snap-type:y mandatory}
                .card{position:relative;width:390px;height:780px;scroll-snap-align:start}
                .visual{display:block;width:390px;height:620px}
                .metadata{position:absolute;left:12px;bottom:0;width:280px;height:96px}
                .actions{position:absolute;right:8px;bottom:72px;width:52px;height:240px;display:flex;flex-direction:column}
                .actions button{display:block;width:48px;height:48px}
                #bottom-nav{position:fixed;left:0;right:0;bottom:0;height:64px;background:#111}
              </style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilBridge = () => {};
                window.__vigilFixtureCaptionClicks = 0;
                window.__vigilFixtureMediaClicks = 0;
              </script>
            </head><body>
              <main id="reels-scroll">
                <article id="first" class="card">
                  <video id="video" class="visual" preload="none"></video>
                  <div id="metadata" class="metadata">
                    <a href="/royaluser/">royaluser</a>
                    <span> Full-resolution description text.</span>
                    <button id="read-caption" aria-expanded="false">Read caption</button>
                  </div>
                  <div id="actions" class="actions">
                    <button aria-label="Like">Like</button>
                    <button aria-label="Comment">Comment</button>
                    <button id="share" aria-label="Share">Share</button>
                  </div>
                </article>
                <article id="second" class="card">
                  <picture>
                    <source id="source" srcset="https://scontent.test.cdninstagram.com/low.jpg 320w, https://scontent.test.cdninstagram.com/high.jpg 1080w">
                    <img id="image" class="visual" src="https://scontent.test.cdninstagram.com/low.jpg"
                      srcset="https://scontent.test.cdninstagram.com/low.jpg 320w, https://scontent.test.cdninstagram.com/high.jpg 1080w"
                      sizes="100px">
                  </picture>
                </article>
              </main>
              <nav id="bottom-nav"><a href="/direct/inbox/">Direct</a><a href="/reels/">Reels</a></nav>
              <script>
                document.getElementById('first').addEventListener('click', () => {
                  window.__vigilFixtureMediaClicks += 1;
                  const video = document.getElementById('video');
                  video.muted = !video.muted;
                });
                document.getElementById('read-caption').addEventListener('click', () => {
                  window.__vigilFixtureCaptionClicks += 1;
                  document.getElementById('read-caption').setAttribute('aria-expanded', 'true');
                });
                window.__vigilFixtureRepostClicks = 0;
                document.getElementById('share').addEventListener('click', () => {
                  const dialog = document.createElement('div');
                  dialog.id = 'share-sheet';
                  dialog.setAttribute('role', 'dialog');
                  dialog.style.cssText = 'position:fixed;left:20px;top:80px;width:300px;height:300px';
                  const repost = document.createElement('button');
                  repost.setAttribute('aria-label', 'Repost');
                  repost.style.cssText = 'display:block;width:120px;height:48px';
                  repost.addEventListener('click', () => {
                    window.__vigilFixtureRepostClicks += 1;
                    const state = document.createElement('button');
                    state.setAttribute('aria-label', 'Remove repost');
                    state.style.cssText = 'display:block;width:48px;height:48px';
                    document.getElementById('actions').insertBefore(
                      state,
                      document.getElementById('share')
                    );
                    dialog.remove();
                  });
                  dialog.appendChild(repost);
                  document.body.appendChild(dialog);
                });
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "document.getElementById('first')?.dataset.vigilInstagramReelsCard === 'true' && Boolean(document.querySelector('[data-vigil-instagram-repost-proxy=\"true\"]'))",
            in: webView
        )

        let initial = try await webView.evaluateJavaScript(
            """
            (() => {
              const scroller = document.getElementById('reels-scroll');
              const card = document.getElementById('first');
              const metadata = document.getElementById('metadata');
              const image = document.getElementById('image');
              const video = document.getElementById('video');
              const nav = document.getElementById('bottom-nav');
              const metadataRect = metadata.getBoundingClientRect();
              const cardRect = card.getBoundingClientRect();
              return {
                scrollMarked: scroller.dataset.vigilInstagramReelsScroll === 'true',
                snapType: getComputedStyle(scroller).scrollSnapType,
                snapStop: getComputedStyle(card).scrollSnapStop,
                snapAlign: getComputedStyle(card).scrollSnapAlign,
                scrollBehavior: getComputedStyle(scroller).scrollBehavior,
                overscrollY: getComputedStyle(scroller).overscrollBehaviorY,
                overflowAnchor: getComputedStyle(scroller).overflowAnchor,
                cardHeight: cardRect.height,
                navTop: nav.getBoundingClientRect().top,
                metadataMarked: metadata.dataset.vigilInstagramReelsMetadata === 'true',
                metadataInside: metadataRect.bottom <= cardRect.bottom,
                imageSizes: image.sizes,
                sourceSizes: document.getElementById('source').sizes,
                imageLoading: image.loading,
                imagePriority: image.getAttribute('fetchpriority') || '',
                videoPreload: video.preload,
                repostProxy: Boolean(document.querySelector('[data-vigil-instagram-repost-proxy="true"]')),
                preconnected: [...document.querySelectorAll('link[rel="preconnect"]')].some((link) =>
                  link.href === 'https://scontent.test.cdninstagram.com/'
                )
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(initial?["scrollMarked"] as? Bool, true, "Reels scroller was not marked")
        XCTAssertTrue((initial?["snapType"] as? String)?.contains("mandatory") == true)
        XCTAssertEqual(initial?["snapStop"] as? String, "always")
        XCTAssertEqual(initial?["snapAlign"] as? String, "start")
        XCTAssertEqual(initial?["scrollBehavior"] as? String, "auto")
        XCTAssertEqual(initial?["overscrollY"] as? String, "contain")
        XCTAssertEqual(initial?["overflowAnchor"] as? String, "none")
        XCTAssertEqual(
            try XCTUnwrap(initial?["cardHeight"] as? Double),
            try XCTUnwrap(initial?["navTop"] as? Double),
            accuracy: 2
        )
        XCTAssertEqual(initial?["metadataMarked"] as? Bool, true, "Reel metadata was not identified")
        XCTAssertEqual(initial?["metadataInside"] as? Bool, true, "Fixture metadata escaped its card")
        XCTAssertEqual(initial?["imageSizes"] as? String, "390px")
        XCTAssertEqual(initial?["sourceSizes"] as? String, "390px")
        XCTAssertEqual(initial?["imageLoading"] as? String, "eager")
        XCTAssertEqual(initial?["videoPreload"] as? String, "auto")
        XCTAssertEqual(initial?["repostProxy"] as? Bool, true, "Repost fallback was not installed")
        XCTAssertEqual(initial?["preconnected"] as? Bool, true, "Reel CDN was not preconnected")

        _ = try await webView.evaluateJavaScript(
            "document.querySelector('[data-vigil-instagram-repost-proxy=\"true\"] > button').click()"
        )
        try await waitForJavaScriptCondition(
            "window.__vigilFixtureRepostClicks === 1",
            in: webView
        )
        let preCaptionInteractions = try await webView.evaluateJavaScript(
            "({ captionClicks: window.__vigilFixtureCaptionClicks, mediaClicks: window.__vigilFixtureMediaClicks })"
        ) as? [String: Any]
        XCTAssertEqual(
            preCaptionInteractions?["captionClicks"] as? Int,
            0,
            "Repost must not activate the caption"
        )

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const caption = document.getElementById('read-caption');
              const options = {
                bubbles: true, cancelable: true, composed: true,
                clientX: 80, clientY: 730, pointerId: 11,
                pointerType: 'touch', isPrimary: true, button: 0
              };
              caption.dispatchEvent(new PointerEvent('pointerdown', options));
              caption.dispatchEvent(new PointerEvent('pointerup', options));
              document.getElementById('reels-scroll').scrollTop =
                document.getElementById('second').offsetTop;
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('reels-scroll').scrollTop > 600 && document.getElementById('metadata').dataset.vigilInstagramReelsMetadataExpanded === 'true'",
            in: webView
        )
        let interactions = try await webView.evaluateJavaScript(
            """
            ({
              captionClicks: window.__vigilFixtureCaptionClicks,
              mediaClicks: window.__vigilFixtureMediaClicks,
              videoMuted: document.getElementById('video').muted,
              metadataOverflow: getComputedStyle(document.getElementById('metadata')).overflowY
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(interactions?["captionClicks"] as? Int, 1)
        XCTAssertEqual(interactions?["mediaClicks"] as? Int, 1)
        XCTAssertEqual(interactions?["videoMuted"] as? Bool, false)
        XCTAssertEqual(interactions?["metadataOverflow"] as? String, "visible")
    }

    @MainActor
    func testInstagramReelsClearLiveOverflowingMetadataWithoutChangingNativeSnap() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 402, height: 874),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "live-shaped native Reel geometry fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%;overflow:hidden;background:black;color:white}
                #reels-scroll{
                  position:fixed;inset:0 0 79px 0;overflow-y:scroll;
                  scroll-snap-type:y mandatory;scroll-padding-block:0
                }
                .card{position:relative;width:402px;height:795px;scroll-snap-align:start;scroll-snap-stop:always}
                .native-shell{position:relative;width:402px;height:874px}
                .visual{display:block;width:402px;height:874px;background:#111}
                .metadata{position:absolute;left:16px;top:752px;width:342.8px;height:102px}
                .username{position:absolute;left:44px;top:10.5px;width:120px;height:11px;line-height:11px}
                .caption{position:absolute;left:0;top:40px;width:260px;height:18px;line-height:18px}
                .audio{position:absolute;left:27px;top:80px;width:220px;height:16px;line-height:16px}
                .metadata-more-wrapper{position:absolute;right:0;top:38px;width:32px;height:32px}
                .metadata-more{position:absolute;inset:0;width:32px;height:32px;padding:0}
                .sponsor{position:absolute;left:16px;top:714px;width:96px;height:18px;line-height:18px}
                .right-action{position:absolute;right:12px;top:600px;width:48px;height:48px}
                #bottom-nav{position:fixed;z-index:10;left:0;right:0;top:795px;height:79px;background:#111}
              </style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilBridge = () => {};
              </script>
            </head><body>
              <main id="reels-scroll">
                <article id="first" class="card">
                  <div class="native-shell">
                    <video id="video" class="visual"></video>
                    <a id="sponsor" class="sponsor" href="/sponsor/">Sponsor</a>
                    <div id="metadata" class="metadata">
                      <span id="username" class="username">royaluser</span>
                      <span id="caption" class="caption">#porsche <span>… more</span></span>
                      <span id="audio" class="audio">Original audio</span>
                      <span class="metadata-more-wrapper" role="button" aria-label="More">
                        <button id="metadata-more" class="metadata-more" aria-label="More">⋯</button>
                      </span>
                    </div>
                    <button id="right-action" class="right-action" aria-label="Me gusta">♥</button>
                  </div>
                </article>
                <article id="second" class="card">
                  <div class="native-shell">
                    <video class="visual"></video>
                    <div id="metadata-2" class="metadata">
                      <span class="username">seconduser</span>
                      <span id="caption-2" class="caption">Second complete description</span>
                      <span id="audio-2" class="audio">Second original audio</span>
                    </div>
                  </div>
                </article>
              </main>
              <!-- The live rollout has no semantically markable common nav root. -->
              <nav id="bottom-nav"><span>Home</span><span>Search</span><span>Reels</span></nav>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "document.getElementById('metadata')?.dataset.vigilInstagramReelsMetadata === 'true'",
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const scroller = document.getElementById('reels-scroll');
              window.__vigilFixtureScrollByCalls = 0;
              scroller.scrollBy = (options) => {
                window.__vigilFixtureScrollByCalls += 1;
                scroller.scrollTop += Number(options?.top || 0);
              };
            })()
            """
        )
        try await Task.sleep(nanoseconds: 180_000_000)

        let state = try await webView.evaluateJavaScript(
            """
            (() => {
              const scroller = document.getElementById('reels-scroll');
              const card = document.getElementById('first');
              const metadata = document.getElementById('metadata');
              const caption = document.getElementById('caption');
              const audio = document.getElementById('audio');
              const navigation = document.getElementById('bottom-nav');
              const rightAction = document.getElementById('right-action');
              const username = document.getElementById('username');
              const shell = document.querySelector('#first .native-shell');
              const cardRect = card.getBoundingClientRect();
              const metadataRect = metadata.getBoundingClientRect();
              const captionRect = caption.getBoundingClientRect();
              const navigationRect = navigation.getBoundingClientRect();
              return {
                cardHeight: cardRect.height,
                cardTop: cardRect.top,
                metadataBottom: metadataRect.bottom,
                metadataWidth: metadataRect.width,
                metadataHeight: metadataRect.height,
                metadataMarked: metadata.dataset.vigilInstagramReelsMetadata === 'true',
                shellMarked: shell.dataset.vigilInstagramReelsMetadata === 'true',
                rightActionMarked: rightAction.dataset.vigilInstagramReelsMetadata === 'true',
                usernameTag: username.tagName,
                usernameInsideAnchor: Boolean(username.closest('a')),
                captionBottom: captionRect.bottom,
                audioBottom: audio.getBoundingClientRect().bottom,
                navigationTop: navigationRect.top,
                navigationMarked: navigation.dataset.vigilInstagramBottomNavigation === 'true',
                snapType: getComputedStyle(scroller).scrollSnapType,
                snapAlign: getComputedStyle(card).scrollSnapAlign,
                metadataOffset: metadata.style.getPropertyValue('--vigil-instagram-reels-metadata-offset'),
                rightActionTop: rightAction.getBoundingClientRect().top,
                forcedContainerHeight: scroller.style.getPropertyValue('--vigil-instagram-reels-card-height'),
                forcedCardHeight: card.style.getPropertyValue('--vigil-instagram-reels-card-height'),
                scrollByCalls: window.__vigilFixtureScrollByCalls
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(try XCTUnwrap(state?["cardHeight"] as? Double), 795, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(state?["cardTop"] as? Double), 0, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(state?["metadataWidth"] as? Double), 342.8, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(state?["metadataHeight"] as? Double), 102, accuracy: 0.2)
        XCTAssertEqual(state?["metadataMarked"] as? Bool, true)
        XCTAssertEqual(state?["shellMarked"] as? Bool, false)
        XCTAssertEqual(state?["rightActionMarked"] as? Bool, false)
        XCTAssertEqual(state?["usernameTag"] as? String, "SPAN")
        XCTAssertEqual(state?["usernameInsideAnchor"] as? Bool, false)
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(state?["metadataBottom"] as? Double),
            try XCTUnwrap(state?["navigationTop"] as? Double)
        )
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(state?["captionBottom"] as? Double),
            try XCTUnwrap(state?["navigationTop"] as? Double) - 8
        )
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(state?["audioBottom"] as? Double),
            try XCTUnwrap(state?["navigationTop"] as? Double) - 8
        )
        XCTAssertEqual(state?["navigationMarked"] as? Bool, false)
        XCTAssertTrue((state?["snapType"] as? String)?.contains("mandatory") == true)
        XCTAssertEqual(state?["snapAlign"] as? String, "start")
        XCTAssertEqual(state?["metadataOffset"] as? String, "-61px")
        XCTAssertEqual(try XCTUnwrap(state?["rightActionTop"] as? Double), 600, accuracy: 1)
        XCTAssertEqual(state?["forcedContainerHeight"] as? String, "")
        XCTAssertEqual(state?["forcedCardHeight"] as? String, "")
        XCTAssertEqual(state?["scrollByCalls"] as? Int, 0)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const scroller = document.getElementById('reels-scroll');
              scroller.scrollTop = document.getElementById('second').offsetTop;
              scroller.dispatchEvent(new Event('scroll'));
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('metadata-2').dataset.vigilInstagramReelsMetadataClearance === 'true'",
            in: webView
        )
        let nextReel = try await webView.evaluateJavaScript(
            """
            ({
              captionBottom: document.getElementById('caption-2').getBoundingClientRect().bottom,
              audioBottom: document.getElementById('audio-2').getBoundingClientRect().bottom,
              navigationTop: document.getElementById('bottom-nav').getBoundingClientRect().top,
              scrollByCalls: window.__vigilFixtureScrollByCalls
            })
            """
        ) as? [String: Any]
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(nextReel?["captionBottom"] as? Double),
            try XCTUnwrap(nextReel?["navigationTop"] as? Double) - 8
        )
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(nextReel?["audioBottom"] as? Double),
            try XCTUnwrap(nextReel?["navigationTop"] as? Double) - 8
        )
        XCTAssertEqual(nextReel?["scrollByCalls"] as? Int, 0)
    }

    @MainActor
    func testInstagramReelEdgeHoldUsesTemporaryTwoTimesAndRestoresEveryExit() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 402, height: 874),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Instagram temporary 2x hold fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%;overflow:hidden;background:black;color:white}
                #scroll{position:fixed;inset:0 0 79px;overflow-y:scroll}
                article{position:relative;width:402px;height:795px}
                #media-wrapper{display:block;width:402px;height:795px}
                video{display:block;width:402px;height:795px;background:#111}
                #metadata{position:absolute;left:12px;bottom:16px;width:270px;height:54px;display:flex;flex-direction:column;gap:8px}
                #metadata a,#metadata span{display:block;height:18px;line-height:18px}
                #mute{position:absolute;right:12px;bottom:80px;width:48px;height:48px}
              </style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilBridge = () => {};
                window.__vigilFixtureGateHeld = false;
                window.__vigilEarlyMediaGate = {
                  isHeld: () => window.__vigilFixtureGateHeld
                };
              </script>
            </head><body>
              <main id="scroll">
                <article>
                  <a id="media-wrapper" href="/reels/current/"><video id="media"></video></a>
                  <div id="metadata">
                    <a href="/royaluser/">royaluser</a>
                    <span id="caption">A caption must win over the edge hold.</span>
                  </div>
                  <button id="mute" aria-label="Mute">Mute</button>
                </article>
                <article><video></video></article>
              </main>
              <script>
                const media = document.getElementById('media');
                let playing = true;
                window.__vigilFixturePlayCalls = 0;
                window.__vigilFixturePauseCalls = 0;
                window.__vigilFixtureNativePointerUps = 0;
                Object.defineProperty(media, 'paused', { configurable: true, get: () => !playing });
                media.play = () => {
                  window.__vigilFixturePlayCalls += 1;
                  playing = true;
                  return Promise.resolve();
                };
                media.pause = () => {
                  window.__vigilFixturePauseCalls += 1;
                  playing = false;
                };
                document.getElementById('media-wrapper').addEventListener('pointerup', () => {
                  window.__vigilFixtureNativePointerUps += 1;
                  media.muted = !media.muted;
                  media.pause();
                });
                window.__vigilFixtureSetPlaying = (value) => { playing = Boolean(value); };
                media.playbackRate = 1.25;
                window.__vigilFixturePointer = (target, type, id, x, y) => target.dispatchEvent(
                  new PointerEvent(type, {
                    bubbles: true, cancelable: true, composed: true,
                    clientX: x, clientY: y, pointerId: id,
                    pointerType: 'touch', isPrimary: true, button: 0
                  })
                );
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "typeof window.__vigilRestoreReelHold === 'function' && document.getElementById('metadata').dataset.vigilInstagramReelsMetadata === 'true'",
            in: webView
        )

        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixturePointer(document.getElementById('media-wrapper'), 'pointerdown', 31, 20, 300)"
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('media').playbackRate === 2 && Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]'))",
            in: webView
        )
        var state = try await webView.evaluateJavaScript(
            """
            (() => {
              const feedback = document.querySelector('[data-vigil-instagram-reels-speed-feedback]');
              return {
                rate: document.getElementById('media').playbackRate,
                defaultRate: document.getElementById('media').defaultPlaybackRate,
                feedback: feedback?.textContent || '',
                feedbackBottom: feedback?.getBoundingClientRect().bottom || 9999,
                captionTop: document.getElementById('caption').getBoundingClientRect().top,
                playCalls: window.__vigilFixturePlayCalls,
                pauseCalls: window.__vigilFixturePauseCalls
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 2)
        XCTAssertEqual(state?["defaultRate"] as? Double, 1)
        XCTAssertTrue((state?["feedback"] as? String)?.contains("2× speed") == true)
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(state?["feedbackBottom"] as? Double),
            try XCTUnwrap(state?["captionTop"] as? Double)
        )
        XCTAssertEqual(state?["playCalls"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)

        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixturePointer(document.getElementById('media-wrapper'), 'pointerup', 31, 20, 300)"
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('media').playbackRate === 1.25 && !document.querySelector('[data-vigil-instagram-reels-speed-feedback]')",
            in: webView
        )
        state = try await webView.evaluateJavaScript(
            "({ nativePointerUps: window.__vigilFixtureNativePointerUps, muted: document.getElementById('media').muted, pauseCalls: window.__vigilFixturePauseCalls })"
        ) as? [String: Any]
        XCTAssertEqual(state?["nativePointerUps"] as? Int, 0)
        XCTAssertEqual(state?["muted"] as? Bool, false)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 32, 382, 300);
              setTimeout(() => window.__vigilFixturePointer(media, 'pointercancel', 32, 382, 300), 380);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 470_000_000)
        var restoredRate = try await webView.evaluateJavaScript(
            "document.getElementById('media').playbackRate"
        ) as? Double
        XCTAssertEqual(restoredRate, 1.25)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 33, 20, 300);
              setTimeout(() => document.dispatchEvent(new Event('touchcancel', { bubbles: true })), 380);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 470_000_000)
        restoredRate = try await webView.evaluateJavaScript(
            "document.getElementById('media').playbackRate"
        ) as? Double
        XCTAssertEqual(restoredRate, 1.25)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 34, 20, 300);
              setTimeout(() => window.__vigilRestoreReelHold(), 380);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 470_000_000)
        restoredRate = try await webView.evaluateJavaScript(
            "document.getElementById('media').playbackRate"
        ) as? Double
        XCTAssertEqual(restoredRate, 1.25)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 35, 20, 300);
              window.__vigilFixturePointer(media, 'pointermove', 35, 22, 345);
              window.__vigilFixturePointer(media, 'pointerup', 35, 22, 345);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 380_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              rate: document.getElementById('media').playbackRate,
              feedback: Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]')),
              playCalls: window.__vigilFixturePlayCalls,
              pauseCalls: window.__vigilFixturePauseCalls
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 1.25)
        XCTAssertEqual(state?["feedback"] as? Bool, false)
        XCTAssertEqual(state?["playCalls"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)

        // iOS reuses numeric pointer IDs. A movement-canceled hold must consume
        // only its own release, then allow the same ID's next center tap.
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 35, 201, 300);
              window.__vigilFixturePointer(media, 'pointerup', 35, 201, 300);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 390_000_000)
        state = try await webView.evaluateJavaScript(
            "({ nativePointerUps: window.__vigilFixtureNativePointerUps, pauseCalls: window.__vigilFixturePauseCalls, paused: document.getElementById('media').paused })"
        ) as? [String: Any]
        XCTAssertEqual(state?["nativePointerUps"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 1)
        XCTAssertEqual(state?["paused"] as? Bool, true)
        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixtureSetPlaying(true); window.__vigilFixturePauseCalls = 0"
        )

        // A full-media role=button wrapper is still the media surface, not a
        // small control exclusion, and must retain the official edge hold.
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const wrapper = document.getElementById('media-wrapper');
              wrapper.setAttribute('role', 'button');
              window.__vigilFixturePointer(wrapper, 'pointerdown', 40, 382, 300);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('media').playbackRate === 2",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixturePointer(document.getElementById('media-wrapper'), 'pointerup', 40, 382, 300)"
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('media').playbackRate === 1.25",
            in: webView
        )
        state = try await webView.evaluateJavaScript(
            "({ nativePointerUps: window.__vigilFixtureNativePointerUps, pauseCalls: window.__vigilFixturePauseCalls })"
        ) as? [String: Any]
        XCTAssertEqual(state?["nativePointerUps"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixtureGateHeld = true;
              window.__vigilFixturePointer(media, 'pointerdown', 36, 20, 300);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 380_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              rate: document.getElementById('media').playbackRate,
              feedback: Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 1.25)
        XCTAssertEqual(state?["feedback"] as? Bool, false)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureGateHeld = false;
              window.__vigilFixtureSetPlaying(false);
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 39, 20, 300);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 380_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              rate: document.getElementById('media').playbackRate,
              feedback: Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]')),
              playCalls: window.__vigilFixturePlayCalls
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 1.25)
        XCTAssertEqual(state?["feedback"] as? Bool, false)
        XCTAssertEqual(state?["playCalls"] as? Int, 0)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureSetPlaying(true);
              const caption = document.getElementById('caption');
              window.__vigilFixturePointer(caption, 'pointerdown', 37, 20, 300);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 380_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              rate: document.getElementById('media').playbackRate,
              feedback: Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 1.25)
        XCTAssertEqual(state?["feedback"] as? Bool, false)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const media = document.getElementById('media');
              window.__vigilFixturePointer(media, 'pointerdown', 38, 20, 300);
              setTimeout(() => {
                history.pushState({}, '', '/p/fixture/');
                document.dispatchEvent(new Event('__vigilRouteChanged'));
              }, 380);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 470_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              rate: document.getElementById('media').playbackRate,
              feedback: Boolean(document.querySelector('[data-vigil-instagram-reels-speed-feedback]')),
              playCalls: window.__vigilFixturePlayCalls,
              pauseCalls: window.__vigilFixturePauseCalls
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["rate"] as? Double, 1.25)
        XCTAssertEqual(state?["feedback"] as? Bool, false)
        XCTAssertEqual(state?["playCalls"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)
    }

    @MainActor
    func testInstagramMediaDoubleTapLikesOnceWithoutChangingVideoTapStateOrLaunchingApp() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Instagram double-tap fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%}
                article{position:relative;width:390px;height:700px}
                video{display:block;width:390px;height:620px;background:black}
                #like{position:absolute;right:12px;top:440px;width:48px;height:48px}
              </style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilBridge = () => {};
              </script>
            </head><body>
              <article id="current-reel">
                <video id="media" muted></video>
                <button id="like"><svg id="heart" aria-label="Like"></svg></button>
                <button id="mute"><svg id="speaker" aria-label="Mute"></svg></button>
              </article>
              <article id="adjacent-reel">
                <video id="other-media"></video>
                <button id="other-like"><svg aria-label="Unlike"></svg></button>
              </article>
              <a id="native-app" href="instagram://reel/fixture">Open Instagram</a>
              <script>
                window.__vigilFixtureLikeClicks = 0;
                window.__vigilFixtureMediaPointerUps = 0;
                window.__vigilFixtureMediaClicks = 0;
                window.__vigilFixtureNativeClicks = 0;
                window.__vigilFixtureNativeDoubleClicks = 0;
                window.__vigilFixtureOtherLikeClicks = 0;
                window.__vigilFixtureMuteClicks = 0;
                window.__vigilFixturePlayCalls = 0;
                window.__vigilFixturePauseCalls = 0;
                const media = document.getElementById('media');
                const heart = document.getElementById('heart');
                const speaker = document.getElementById('speaker');
                let playing = true;
                Object.defineProperty(media, 'paused', { configurable: true, get: () => !playing });
                media.play = () => {
                  window.__vigilFixturePlayCalls += 1;
                  playing = true;
                  return Promise.resolve();
                };
                media.pause = () => {
                  window.__vigilFixturePauseCalls += 1;
                  playing = false;
                };
                document.getElementById('like').addEventListener('click', () => {
                  window.__vigilFixtureLikeClicks += 1;
                  heart.setAttribute('aria-label',
                    heart.getAttribute('aria-label') === 'Like' ? 'Unlike' : 'Like');
                });
                media.addEventListener('pointerup', () => {
                  window.__vigilFixtureMediaPointerUps += 1;
                  media.muted = !media.muted;
                });
                media.addEventListener('click', () => {
                  window.__vigilFixtureMediaClicks += 1;
                  media.muted = !media.muted;
                });
                media.addEventListener('dblclick', () => {
                  window.__vigilFixtureNativeDoubleClicks += 1;
                  media.muted = !media.muted;
                });
                document.getElementById('mute').addEventListener('click', () => {
                  window.__vigilFixtureMuteClicks += 1;
                  media.muted = !media.muted;
                  speaker.setAttribute('aria-label', media.muted ? 'Unmute' : 'Mute');
                });
                document.getElementById('native-app').addEventListener('click', () => {
                  window.__vigilFixtureNativeClicks += 1;
                });
                document.getElementById('other-like').addEventListener('click', () => {
                  window.__vigilFixtureOtherLikeClicks += 1;
                });
                window.__vigilFixtureTap = (detail = 1) => {
                  const options = {
                    bubbles: true, cancelable: true, composed: true,
                    clientX: 195, clientY: 280, pointerId: 7,
                    pointerType: 'touch', isPrimary: true, button: 0
                  };
                  media.dispatchEvent(new PointerEvent('pointerdown', options));
                  media.dispatchEvent(new PointerEvent('pointerup', options));
                  media.dispatchEvent(new MouseEvent('click', {
                    bubbles: true, cancelable: true, composed: true,
                    clientX: 195, clientY: 280, detail
                  }));
                  if (detail >= 2) window.__vigilFixtureDoubleClick();
                };
                window.__vigilFixtureDoubleClick = () => media.dispatchEvent(new MouseEvent('dblclick', {
                  bubbles: true, cancelable: true, clientX: 195, clientY: 280, detail: 2
                }));
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/reels/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.setAttribute('data-vigil-feature-reels', 'available');
              const media = document.getElementById('media');
              media.muted = false;
              window.__vigilFixtureTap(1);
              setTimeout(() => window.__vigilFixtureTap(2), 90);
              setTimeout(() => document.getElementById('native-app').click(), 120);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilFixtureLikeClicks === 1",
            in: webView
        )
        try await Task.sleep(nanoseconds: 180_000_000)

        var state = try await webView.evaluateJavaScript(
            """
            ({
              likeClicks: window.__vigilFixtureLikeClicks,
              label: document.getElementById('heart').getAttribute('aria-label'),
              pointerUps: window.__vigilFixtureMediaPointerUps,
              mediaClicks: window.__vigilFixtureMediaClicks,
              muted: document.getElementById('media').muted,
              paused: document.getElementById('media').paused,
              playCalls: window.__vigilFixturePlayCalls,
              pauseCalls: window.__vigilFixturePauseCalls,
              nativeClicks: window.__vigilFixtureNativeClicks,
              nativeDoubleClicks: window.__vigilFixtureNativeDoubleClicks,
              otherLikeClicks: window.__vigilFixtureOtherLikeClicks
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["likeClicks"] as? Int, 1)
        XCTAssertEqual(state?["label"] as? String, "Unlike")
        XCTAssertEqual(state?["pointerUps"] as? Int, 0)
        XCTAssertEqual(state?["mediaClicks"] as? Int, 0)
        XCTAssertEqual(state?["muted"] as? Bool, false)
        XCTAssertEqual(state?["paused"] as? Bool, false)
        XCTAssertEqual(state?["playCalls"] as? Int, 0)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)
        XCTAssertEqual(state?["nativeClicks"] as? Int, 0)
        XCTAssertEqual(state?["nativeDoubleClicks"] as? Int, 0)
        XCTAssertEqual(state?["otherLikeClicks"] as? Int, 0)

        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try await webView.evaluateJavaScript(
            """
            document.getElementById('media').dispatchEvent(new MouseEvent('dblclick', {
              bubbles: true, cancelable: true, clientX: 195, clientY: 280, detail: 2
            }))
            """
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              likeClicks: window.__vigilFixtureLikeClicks,
              label: document.getElementById('heart').getAttribute('aria-label'),
              heartFeedback: Boolean(document.querySelector('[data-vigil-instagram-like-heart="true"]'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["likeClicks"] as? Int, 1)
        XCTAssertEqual(state?["label"] as? String, "Unlike")
        XCTAssertEqual(state?["heartFeedback"] as? Bool, true)

        // A later manual unlike must clear the practical suppression window so
        // the same mounted control can be liked again on a subsequent double tap.
        _ = try await webView.evaluateJavaScript("document.getElementById('like').click()")
        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureTap(1);
              setTimeout(() => window.__vigilFixtureTap(2), 90);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilFixtureLikeClicks === 3",
            in: webView
        )
        try await Task.sleep(nanoseconds: 160_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              likeClicks: window.__vigilFixtureLikeClicks,
              label: document.getElementById('heart').getAttribute('aria-label'),
              muted: document.getElementById('media').muted,
              paused: document.getElementById('media').paused
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["likeClicks"] as? Int, 3)
        XCTAssertEqual(state?["label"] as? String, "Unlike")
        XCTAssertEqual(state?["muted"] as? Bool, false)
        XCTAssertEqual(state?["paused"] as? Bool, false)

        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try await webView.evaluateJavaScript("window.__vigilFixtureTap()")
        try await Task.sleep(nanoseconds: 390_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              pointerUps: window.__vigilFixtureMediaPointerUps,
              paused: document.getElementById('media').paused,
              muted: document.getElementById('media').muted,
              pauseCalls: window.__vigilFixturePauseCalls
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["pointerUps"] as? Int, 0)
        XCTAssertEqual(state?["paused"] as? Bool, true)
        XCTAssertEqual(state?["muted"] as? Bool, false)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 1)

        _ = try await webView.evaluateJavaScript("document.getElementById('mute').click()")
        state = try await webView.evaluateJavaScript(
            """
            ({
              muteClicks: window.__vigilFixtureMuteClicks,
              muted: document.getElementById('media').muted,
              speaker: document.getElementById('speaker').getAttribute('aria-label'),
              paused: document.getElementById('media').paused
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["muteClicks"] as? Int, 1)
        XCTAssertEqual(state?["muted"] as? Bool, true)
        XCTAssertEqual(state?["speaker"] as? String, "Unmute")
        XCTAssertEqual(state?["paused"] as? Bool, true)

        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try await webView.evaluateJavaScript("window.__vigilFixtureTap()")
        try await Task.sleep(nanoseconds: 390_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              paused: document.getElementById('media').paused,
              muted: document.getElementById('media').muted,
              playCalls: window.__vigilFixturePlayCalls,
              pointerUps: window.__vigilFixtureMediaPointerUps
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["paused"] as? Bool, false)
        XCTAssertEqual(state?["muted"] as? Bool, true)
        XCTAssertEqual(state?["playCalls"] as? Int, 1)
        XCTAssertEqual(state?["pointerUps"] as? Int, 0)
    }

    @MainActor
    func testInstagramMediaGesturesCoverFeedAndPostModalWithoutTakingOverStories() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Instagram multi-surface media fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html,body{margin:0;width:100%;height:100%}
                .surface{display:none;position:relative;width:390px;height:700px}
                .surface.active{display:block}
                .media{display:block;width:390px;height:620px;background:#111}
                .like{position:absolute;right:12px;top:440px;width:48px;height:48px}
              </style>
              <script>
                window.fetch = async (value) => ({ ok: true, status: 200, url: String(value) });
                window.__vigilBridge = () => {};
              </script>
            </head><body>
              <article id="feed" class="surface active">
                <video id="feed-media" class="media" muted></video>
                <button id="feed-like" class="like">
                  <svg id="feed-heart" aria-label="Like" viewBox="0 0 24 24">
                    <path d="M12 21s-8-4.8-8-11a4.5 4.5 0 0 1 8-3 4.5 4.5 0 0 1 8 3c0 6.2-8 11-8 11Z"></path>
                  </svg>
                </button>
              </article>
              <div id="post" class="surface" role="dialog" aria-hidden="true">
                <img id="post-media" class="media" alt="Post fixture">
                <button id="post-like" class="like"><svg id="post-heart" aria-label="Like"></svg></button>
              </div>
              <section id="story" class="surface">
                <video id="story-media" class="media" muted></video>
                <button id="story-like" class="like"><svg aria-label="Like"></svg></button>
              </section>
              <script>
                window.__vigilFixture = {
                  pointerId: 20,
                  feedLikeClicks: 0,
                  postLikeClicks: 0,
                  storyLikeClicks: 0,
                  feedNativePointerUps: 0,
                  feedNativeClicks: 0,
                  storyNativePointerUps: 0,
                  feedPlayCalls: 0,
                  feedPauseCalls: 0
                };
                const fixture = window.__vigilFixture;
                const feedMedia = document.getElementById('feed-media');
                let feedPlaying = true;
                Object.defineProperty(feedMedia, 'paused', {
                  configurable: true, get: () => !feedPlaying
                });
                feedMedia.play = () => {
                  fixture.feedPlayCalls += 1;
                  feedPlaying = true;
                  feedMedia.dispatchEvent(new Event('play'));
                  return Promise.resolve();
                };
                feedMedia.pause = () => {
                  fixture.feedPauseCalls += 1;
                  feedPlaying = false;
                  feedMedia.dispatchEvent(new Event('pause'));
                };
                fixture.setFeedPlaying = (value) => { feedPlaying = Boolean(value); };
                feedMedia.addEventListener('pointerup', () => {
                  fixture.feedNativePointerUps += 1;
                  feedMedia.pause();
                });
                feedMedia.addEventListener('click', () => {
                  fixture.feedNativeClicks += 1;
                  feedMedia.pause();
                });
                document.getElementById('feed-like').addEventListener('click', () => {
                  fixture.feedLikeClicks += 1;
                  const heart = document.getElementById('feed-heart');
                  heart.setAttribute('aria-label',
                    heart.getAttribute('aria-label') === 'Like' ? 'Unlike' : 'Like');
                });
                document.getElementById('post-like').addEventListener('click', () => {
                  fixture.postLikeClicks += 1;
                  const heart = document.getElementById('post-heart');
                  heart.setAttribute('aria-label',
                    heart.getAttribute('aria-label') === 'Like' ? 'Unlike' : 'Like');
                });
                document.getElementById('story-like').addEventListener('click', () => {
                  fixture.storyLikeClicks += 1;
                });
                document.getElementById('story-media').addEventListener('pointerup', () => {
                  fixture.storyNativePointerUps += 1;
                });
                fixture.tap = (target, x, y, detail = 1) => {
                  fixture.pointerId += 1;
                  const pointer = {
                    bubbles: true, cancelable: true, composed: true,
                    clientX: x, clientY: y, pointerId: fixture.pointerId,
                    pointerType: 'touch', isPrimary: true, button: 0
                  };
                  target.dispatchEvent(new PointerEvent('pointerdown', pointer));
                  target.dispatchEvent(new PointerEvent('pointerup', pointer));
                  target.dispatchEvent(new MouseEvent('click', {
                    bubbles: true, cancelable: true, composed: true,
                    clientX: x, clientY: y, detail
                  }));
                };
                fixture.show = (name, path) => {
                  document.querySelectorAll('.surface').forEach((surface) => {
                    surface.classList.toggle('active', surface.id === name);
                  });
                  document.getElementById('post').setAttribute(
                    'aria-hidden', name === 'post' ? 'false' : 'true'
                  );
                  history.pushState({}, '', path);
                  document.dispatchEvent(new Event('__vigilRouteChanged'));
                };
              </script>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)

        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixture.tap(document.getElementById('feed-media'), 195, 280)"
        )
        try await Task.sleep(nanoseconds: 140_000_000)
        var state = try await webView.evaluateJavaScript(
            """
            ({
              paused: document.getElementById('feed-media').paused,
              pauseCalls: window.__vigilFixture.feedPauseCalls,
              nativePointerUps: window.__vigilFixture.feedNativePointerUps,
              nativeClicks: window.__vigilFixture.feedNativeClicks
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["paused"] as? Bool, false, "tap one must not cause a half-pause")
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)
        XCTAssertEqual(state?["nativePointerUps"] as? Int, 0)
        XCTAssertEqual(state?["nativeClicks"] as? Int, 0)

        try await Task.sleep(nanoseconds: 300_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              paused: document.getElementById('feed-media').paused,
              pauseCalls: window.__vigilFixture.feedPauseCalls,
              feedback: document.querySelector('[data-vigil-instagram-playback-feedback]')?.dataset.state || '',
              feedbackHasSVG: Boolean(document.querySelector('[data-vigil-instagram-playback-feedback] svg'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["paused"] as? Bool, true)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 1)
        XCTAssertEqual(state?["feedback"] as? String, "paused")
        XCTAssertEqual(state?["feedbackHasSVG"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const fixture = window.__vigilFixture;
              fixture.setFeedPlaying(true);
              fixture.feedPauseCalls = 0;
              fixture.feedPlayCalls = 0;
              fixture.tap(document.getElementById('feed-media'), 170, 280, 1);
              setTimeout(() => fixture.tap(document.getElementById('feed-media'), 218, 280, 2), 350);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilFixture.feedLikeClicks === 1",
            in: webView
        )
        state = try await webView.evaluateJavaScript(
            """
            (() => {
              const feedback = document.querySelector('[data-vigil-instagram-like-heart="true"]');
              const feedbackPath = feedback?.querySelector('path');
              const sourcePath = document.querySelector('#feed-heart path');
              return {
                paused: document.getElementById('feed-media').paused,
                pauseCalls: window.__vigilFixture.feedPauseCalls,
                playCalls: window.__vigilFixture.feedPlayCalls,
                likeClicks: window.__vigilFixture.feedLikeClicks,
                label: document.getElementById('feed-heart').getAttribute('aria-label'),
                heartHasSVG: Boolean(feedback?.querySelector('svg')),
                heartPathMatches: feedbackPath?.getAttribute('d') === sourcePath?.getAttribute('d'),
                heartFill: feedbackPath ? getComputedStyle(feedbackPath).fill : ''
              };
            })()
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["paused"] as? Bool, false)
        XCTAssertEqual(state?["pauseCalls"] as? Int, 0)
        XCTAssertEqual(state?["playCalls"] as? Int, 0)
        XCTAssertEqual(state?["likeClicks"] as? Int, 1)
        XCTAssertEqual(state?["label"] as? String, "Unlike")
        XCTAssertEqual(state?["heartHasSVG"] as? Bool, true)
        XCTAssertEqual(state?["heartPathMatches"] as? Bool, true)
        XCTAssertEqual(state?["heartFill"] as? String, "rgb(255, 48, 64)")

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const fixture = window.__vigilFixture;
              fixture.show('post', '/p/fixture/');
              const media = document.getElementById('post-media');
              fixture.tap(media, 195, 280, 1);
              setTimeout(() => fixture.tap(media, 195, 280, 2), 90);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            "window.__vigilFixture.postLikeClicks === 1",
            in: webView
        )
        state = try await webView.evaluateJavaScript(
            """
            ({
              postLikeClicks: window.__vigilFixture.postLikeClicks,
              label: document.getElementById('post-heart').getAttribute('aria-label'),
              heartHasSVG: Boolean(document.querySelector('[data-vigil-instagram-like-heart="true"] svg'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["postLikeClicks"] as? Int, 1)
        XCTAssertEqual(state?["label"] as? String, "Unlike")
        XCTAssertEqual(state?["heartHasSVG"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              const fixture = window.__vigilFixture;
              fixture.show('story', '/stories/fixture/1/');
              const media = document.getElementById('story-media');
              fixture.tap(media, 195, 280, 1);
              fixture.tap(media, 195, 280, 2);
            })()
            """
        )
        try await Task.sleep(nanoseconds: 120_000_000)
        state = try await webView.evaluateJavaScript(
            """
            ({
              nativePointerUps: window.__vigilFixture.storyNativePointerUps,
              storyLikeClicks: window.__vigilFixture.storyLikeClicks,
              vigilHeart: Boolean(document.querySelector('[data-vigil-instagram-like-heart="true"]'))
            })
            """
        ) as? [String: Any]
        XCTAssertEqual(state?["nativePointerUps"] as? Int, 2)
        XCTAssertEqual(state?["storyLikeClicks"] as? Int, 0)
        XCTAssertEqual(state?["vigilHeart"] as? Bool, false)
    }

    @MainActor
    func testInstagramCachedNativePushStateCannotBypassBlockedRoutePolicy() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )

        let loaded = expectation(description: "Instagram cached-history fixture loaded")
        let initialDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = initialDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <script>
                  window.__vigilFixtureNativePushState = history.pushState;
                  window.__vigilFixtureMessages = [];
                  window.__vigilBridge = (payload) => window.__vigilFixtureMessages.push(payload);
                </script>
              </head>
              <body><main id="fixture">Instagram route fixture</main></body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/accounts/login/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition(
            "window.__vigilInstagramInstalled === true",
            in: webView
        )

        let redirected = expectation(description: "Blocked Instagram route redirected to Direct")
        let routeDelegate = RoutePolicyNavigationDelegate(
            expectedHost: "www.instagram.com",
            expectedPath: "/direct/inbox",
            expectation: redirected
        )
        webView.navigationDelegate = routeDelegate
        _ = try? await webView.evaluateJavaScript(
            """
            (() => {
              document.documentElement.setAttribute('data-vigil-feature-reels', 'blocked');
              document.dispatchEvent(new CustomEvent('__vigilPolicyFeaturesChanged', {
                detail: { key: 'reels', blocked: true, tier: 'soft' }
              }));
              window.__vigilFixtureUsedCachedHistory =
                window.__vigilFixtureNativePushState !== history.pushState;
              // The destination feed is always blocked. A single shared item
              // with an ID has a separate containment policy.
              window.__vigilFixtureNativePushState.call(history, {}, '', '/reels/');
              const mutation = document.createElement('article');
              mutation.textContent = 'router mutation';
              document.getElementById('fixture').appendChild(mutation);
              return true;
            })()
            """
        )
        await fulfillment(of: [redirected], timeout: 3)

        XCTAssertEqual(routeDelegate.matchedURL?.host, "www.instagram.com")
        XCTAssertEqual(routeDelegate.matchedURL?.path, "/direct/inbox")
        let rawState = try await webView.evaluateJavaScript(
            """
            ({
              usedCachedHistory: window.__vigilFixtureUsedCachedHistory === true,
              policy: document.documentElement.dataset.vigilRoutePolicyBlocked || '',
              hidden: getComputedStyle(document.body).visibility === 'hidden',
              reported: window.__vigilFixtureMessages.some((message) =>
                String(message.detail || '').includes('reels surface is intentionally unavailable')
              )
            })
            """
        )
        let state = try XCTUnwrap(rawState as? [String: Any])
        XCTAssertEqual(state["usedCachedHistory"] as? Bool, true)
        XCTAssertEqual(state["policy"] as? String, "reels")
        XCTAssertEqual(state["hidden"] as? Bool, true)
        XCTAssertEqual(state["reported"] as? Bool, true)

        _ = try await webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureNativePushState.call(history, {}, '', '/accounts/login/');
              const mutation = document.createElement('div');
              mutation.textContent = 'safe route mutation';
              document.getElementById('fixture').appendChild(mutation);
            })()
            """
        )
        try await waitForJavaScriptCondition(
            """
            !document.documentElement.hasAttribute('data-vigil-route-policy-blocked')
              && getComputedStyle(document.body).visibility !== 'hidden'
            """,
            in: webView
        )
    }

    func testServicesUseDifferentNavigationGesturePolicies() {
        XCTAssertFalse(SocialService.instagram.allowsBackForwardNavigationGestures)
        XCTAssertFalse(SocialService.instagram.usesDirectionalScrollLock)
        XCTAssertTrue(SocialService.youtube.allowsBackForwardNavigationGestures)
        XCTAssertTrue(SocialService.youtube.usesDirectionalScrollLock)
    }

    func testAppDeclaresSupportedBackgroundAudioAndLocalLiveActivitiesWithoutPrivilegedEntitlements() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String], ["audio"])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool, true)
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription"))
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription"))
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription"))
        let entitlementURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("VigilSocial/VigilSocial.entitlements")
        let entitlements = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: entitlementURL), options: [], format: nil) as? [String: Any])
        for entitlement in ["aps-environment", "com.apple.developer.family-controls",
                            "com.apple.developer.networking.networkextension",
                            "com.apple.developer.web-browser-engine.rendering",
                            "com.apple.developer.web-browser-engine.networking",
                            "com.apple.developer.web-browser-engine.webcontent",
                            "com.apple.runningboard.assertions.webkit"] {
            XCTAssertNil(entitlements[entitlement], entitlement)
        }
    }

    func testInstagramSuspensionClearsPageNowPlayingMetadata() {
        let adapter = DOMAdapters.installedFrameSafetyScript(
            for: .instagram,
            audioEnabled: true,
            contentSafetyEnabled: false
        )
        XCTAssertTrue(adapter.contains("navigator.mediaSession.metadata = null"))
        XCTAssertTrue(adapter.contains("navigator.mediaSession.setPositionState?.();"))
    }

    func testSafetyBootstrapKeepsVectorInterfaceChromeUsable() {
        let bootstrap = DOMAdapters.contentFilterBootstrap
        let adapter = DOMAdapters.script(for: .instagram, audioEnabled: true)
        XCTAssertFalse(bootstrap.contains("canvas, svg, object"))
        XCTAssertTrue(bootstrap.contains("content: normal !important"))
        XCTAssertTrue(bootstrap.contains("data-vigil-content-inspecting"))
        XCTAssertFalse(bootstrap.contains("mask-image: none"))
        XCTAssertTrue(bootstrap.contains("svg image, svg foreignObject"))
        XCTAssertTrue(bootstrap.contains("[data-vigil-background-verdict=\"unknown\"]"))
        XCTAssertTrue(adapter.contains("static.cdninstagram.com"))
        XCTAssertTrue(adapter.contains("getComputedStyle(element, '::before')"))
        XCTAssertTrue(adapter.contains("attributeFilter: ['class', 'style']"))
        XCTAssertTrue(adapter.contains("markBackgroundPending"))
        XCTAssertTrue(adapter.contains("backgroundInspectionRoots"))
        XCTAssertTrue(adapter.contains("roots.forEach(inspectBackgroundMedia)"))
        XCTAssertFalse(adapter.contains("scheduleInspection = () => {\n              document.documentElement.dataset.vigilPageVerdict = 'unknown'"))
    }

    @MainActor
    private func serviceScripts(_ installed: [WKUserScript], service: SocialService) throws -> [WKUserScript] {
        // Notification setup precedes each service's document guards.
        let serviceTag = try XCTUnwrap(installed.first)
        let permission = try XCTUnwrap(installed.dropFirst().first)
        XCTAssertTrue(serviceTag.source.contains("window.__vigilNotificationService = '\(service.rawValue)'"))
        XCTAssertTrue(permission.source.contains("__vigilWebNotificationBridgeInstalled"))
        for script in [serviceTag, permission] {
            XCTAssertEqual(script.injectionTime, .atDocumentStart)
            XCTAssertTrue(script.isForMainFrameOnly)
        }
        return Array(installed.dropFirst(2))
    }

    @MainActor
    func testFixedAppKeepsOnePersistentServiceWebView() throws {
        let store = SocialWebViewStore(defaults: UserDefaults(suiteName: #function)!, fixedService: .youtube, loadInitialPages: false)
        let youtube = store.webView(for: .youtube)
        XCTAssertTrue(youtube === store.webView(for: .youtube))
        XCTAssertTrue(youtube === store.webView(for: .instagram))
        XCTAssertEqual(youtube.configuration.defaultWebpagePreferences.preferredContentMode, .mobile)
        XCTAssertTrue(youtube.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(youtube.configuration.allowsPictureInPictureMediaPlayback)
        XCTAssertFalse(youtube.configuration.allowsAirPlayForMediaPlayback)
        XCTAssertTrue(store.youtubePictureInPictureEnabled)
        for service in SocialService.allCases where service != .youtube {
            let other = SocialWebViewStore(fixedService: service, loadInitialPages: false)
            XCTAssertFalse(other.webView(for: service).configuration.allowsPictureInPictureMediaPlayback, service.rawValue)
        }
        XCTAssertEqual(
            youtube.configuration.applicationNameForUserAgent,
            YouTubeWebCompatibility.unsupportedSafariApplicationNameSuffix
        )
        XCTAssertNotNil(youtube.scrollView.refreshControl)
        XCTAssertEqual(youtube.scrollView.keyboardDismissMode, .interactive)
        let installedScripts = try serviceScripts(youtube.configuration.userContentController.userScripts, service: .youtube)
        let limitScripts = installedScripts.filter { $0.source.contains("window.__vigilYouTubeLimits = true") }
        XCTAssertEqual(limitScripts.count, 1)
        XCTAssertEqual(limitScripts.first?.injectionTime, .atDocumentStart)
        XCTAssertEqual(limitScripts.first?.isForMainFrameOnly, false)
        let externalPlaybackScripts = installedScripts.filter { $0.source == YouTubeExternalPlaybackScript.source }
        XCTAssertEqual(externalPlaybackScripts.count, 1)
        XCTAssertEqual(externalPlaybackScripts.first?.injectionTime, .atDocumentStart)
        XCTAssertEqual(externalPlaybackScripts.first?.isForMainFrameOnly, true)
        XCTAssertTrue(externalPlaybackScripts.first?.source.contains("vigilVideoFrameFingerprint") == true)
        XCTAssertTrue(externalPlaybackScripts.first?.source.contains("disablePictureInPicture") == true)
        let scripts = installedScripts.filter {
            !$0.source.contains("window.__vigilYouTubeLimits = true")
                && $0.source != YouTubeExternalPlaybackScript.source
                && $0.source != SocialWebViewStore.youtubeOrientationScript
        }
        guard scripts.count == 5 else { return XCTFail("Expected five YouTube guards, found \(scripts.count)") }
        XCTAssertFalse(scripts[0].isForMainFrameOnly)
        XCTAssertFalse(scripts[1].isForMainFrameOnly)
        XCTAssertFalse(scripts[2].isForMainFrameOnly)
        XCTAssertTrue(scripts[3].isForMainFrameOnly)
        XCTAssertTrue(scripts[0].source.contains("vigil-content-safety-style"))
        XCTAssertTrue(scripts[0].source.contains("__vigilEarlyMediaGate"))
        XCTAssertTrue(scripts[0].source.contains("vigilGuardedPlay"))
        XCTAssertTrue(scripts[1].source.contains("mediaCandidate"))
        XCTAssertTrue(scripts[2].source.contains("__vigilFrameRoutePolicyInstalled"))
        XCTAssertTrue(scripts[2].source.contains("window === window.top"))
        XCTAssertTrue(scripts[2].source.contains("mode: 'conceal'"))
        XCTAssertTrue(scripts[2].source.contains("/shorts"))
        XCTAssertTrue(scripts[2].source.contains("/feed/recommended"))
        XCTAssertFalse(scripts[2].source.contains("__vigilPolicyProbeInstalled"))
        XCTAssertTrue(scripts[3].source.contains("__vigilPolicyProbeInstalled"))
        XCTAssertTrue(scripts[4].isForMainFrameOnly)
        XCTAssertEqual(scripts[4].injectionTime, .atDocumentStart)
        XCTAssertTrue(scripts[4].source.contains("__vigilYouTubeParityInstalled"))
        XCTAssertTrue(scripts[4].source.contains("enterFullscreen"))
        XCTAssertFalse(scripts[4].source.contains("youtubeMinimize"))
        XCTAssertFalse(scripts[4].source.localizedCaseInsensitiveContains("miniplayer"))
        XCTAssertTrue(scripts[4].source.contains("recoverFromShorts"))
        let authHostGate = try? XCTUnwrap(scripts[4].source.range(of: "allowedHosts.has"))
        let firstDOMAccess = try? XCTUnwrap(scripts[4].source.range(of: "document.createElement"))
        XCTAssertNotNil(authHostGate)
        XCTAssertNotNil(firstDOMAccess)
        if let authHostGate, let firstDOMAccess {
            XCTAssertLessThan(authHostGate.lowerBound, firstDOMAccess.lowerBound)
        }
    }

    @MainActor
    func testYouTubeRecoversMissingAllowanceAndAdScriptInjections() async throws {
        let store = SocialWebViewStore(fixedService: .youtube, loadInitialPages: false)
        let page = store.webView(for: .youtube)
        let controller = page.configuration.userContentController
        let retained = controller.userScripts.filter {
            !$0.source.contains("window.__vigilYouTubeLimits = true")
                && !$0.source.contains("window.__vigilYouTubeResponseGuard = true")
        }
        controller.removeAllUserScripts()
        retained.forEach(controller.addUserScript)
        page.loadHTMLString("<html><body><ytm-app>Benign fixture</ytm-app></body></html>",
            baseURL: URL(string: "https://m.youtube.com/feed/subscriptions"))
        try await waitForJavaScriptCondition(SocialWebViewStore.youtubeProtectionProbe, in: page)
        for _ in 0..<100 where page.isHidden { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(page.isHidden)
        XCTAssertNotEqual(store.health[.youtube], .unsupported("YouTube’s playback protections could not start. Reload or update Vigil to retry."))
    }

    @MainActor
    func testYouTubeDoesNotTrustPartialInstallationFlagsOrGenericPageHealth() async throws {
        let store = SocialWebViewStore(fixedService: .youtube, loadInitialPages: false)
        let page = store.webView(for: .youtube)
        let controller = page.configuration.userContentController
        // WKUserContentController can bridge a live NSArray. Snapshot it before
        // replacing scripts so iteration cannot keep appending to its own input.
        let scripts = controller.userScripts.map { $0 }
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(
            source: "window.__vigilYouTubeLimits = true; window.__vigilYouTubeParityInstalled = true;",
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        scripts.forEach(controller.addUserScript)
        page.loadHTMLString("<html><body><ytm-app>Benign fixture</ytm-app></body></html>",
            baseURL: URL(string: "https://m.youtube.com/feed/subscriptions"))
        for _ in 0..<100 {
            if case .unsupported = store.health[.youtube] { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(page.isHidden)
        _ = try await page.evaluateJavaScript("window.__vigilBridge?.({type:'health', state:'ready'}); true")
        try await Task.sleep(for: .milliseconds(100))
        if case .unsupported = store.health[.youtube] {} else { XCTFail("Unprotected YouTube became usable") }
        XCTAssertTrue(page.isHidden)
    }

    @MainActor
    func testYouTubeRefusesBuildsMissingBundledPlaybackProtections() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("bundle")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "tech.caseline.vigil.missing-youtube-fixture"],
            format: .xml, options: 0).write(to: directory.appendingPathComponent("Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: directory))
        let store = SocialWebViewStore(fixedService: .youtube, bundle: bundle)
        let page = store.webView(for: .youtube)
        XCTAssertNil(page.url)
        XCTAssertTrue(page.isHidden)
        if case .unsupported = store.health[.youtube] {} else { XCTFail("Missing YouTube resources were accepted") }
    }

    func testContentBlockerReloadCacheInvalidatesForEveryAppBuild() {
        let firstBuild = YouTubeContentBlockerReloadPolicy.buildFingerprint(
            bundleIdentifier: "tech.caseline.vigil.instagram",
            version: "0.3.27",
            build: "30"
        )
        let nextBuild = YouTubeContentBlockerReloadPolicy.buildFingerprint(
            bundleIdentifier: "tech.caseline.vigil.instagram",
            version: "0.3.27",
            build: "31"
        )

        XCTAssertEqual(firstBuild, "tech.caseline.vigil.instagram:0.3.27:30")
        XCTAssertNotEqual(firstBuild, nextBuild)
        XCTAssertNotEqual(
            YouTubeContentBlockerReloadPolicy.reloadKey(for: "filter.one"),
            YouTubeContentBlockerReloadPolicy.reloadKey(for: "filter.two")
        )
    }

    @MainActor
    func testInstagramShellMatchesYouTubeRestrictionLevelWithoutMediaClassifier() throws {
        let store = SocialWebViewStore(
            defaults: UserDefaults(suiteName: #function)!,
            fixedService: .instagram,
            loadInitialPages: false
        )
        let configuration = store.webView(for: .instagram).configuration
        let scripts = try serviceScripts(configuration.userContentController.userScripts, service: .instagram)
        guard scripts.count == 4 else { return XCTFail("Expected four Instagram guards, found \(scripts.count)") }
        XCTAssertEqual(configuration.applicationNameForUserAgent, WKWebViewConfiguration().applicationNameForUserAgent)
        XCTAssertFalse(scripts[0].source.contains("vigil-content-safety-style"))
        XCTAssertFalse(scripts[0].source.contains("__vigilEarlyMediaGate"))
        XCTAssertTrue(scripts[1].source.contains("__vigilInstagramCompatibilityInstalled"))
        XCTAssertFalse(scripts[1].source.contains("mediaCandidate"))
        XCTAssertFalse(scripts[1].source.contains("pageText"))
        XCTAssertTrue(scripts[2].source.contains("__vigilFrameRoutePolicyInstalled"))
        XCTAssertTrue(scripts[2].source.contains("/reels"))
        XCTAssertTrue(scripts[3].source.contains("__vigilPolicyProbeInstalled"))
        XCTAssertTrue(scripts[3].source.contains("const priorityFeature = 'reels'"))
        XCTAssertTrue(scripts[3].source.contains("getAttribute(`data-vigil-feature-${feature}`) || 'pending'"))
    }

    func testDocumentFinishUsesACompactAdapterInstallationProbe() {
        let instagram = DOMAdapters.mainFrameInstallationProbe(for: .instagram)
        let youtube = DOMAdapters.mainFrameInstallationProbe(for: .youtube)

        XCTAssertLessThan(instagram.utf8.count, 256)
        XCTAssertLessThan(youtube.utf8.count, 256)
        XCTAssertTrue(instagram.contains("__vigilInstagramCompatibilityInstalled"))
        XCTAssertTrue(instagram.contains("__vigilPolicyProbeInstalled"))
        XCTAssertTrue(instagram.contains("__vigilInstagramInstalled"))
        XCTAssertTrue(youtube.contains("__vigilCommonInstalled"))
        XCTAssertTrue(youtube.contains("__vigilYouTubeInstalled"))
    }

    func testPolicyProbePrioritizesPrimaryNavigationAndBoundsBackgroundTraffic() {
        let script = DOMAdapters.controlsScript(for: .instagram)

        XCTAssertTrue(script.contains(
            "document.documentElement.setAttribute(`data-vigil-feature-${key}`, 'pending')"
        ))
        XCTAssertTrue(script.contains("const priorityFeature = 'reels'"))
        XCTAssertTrue(script.contains("probe([priorityFeature]);"))
        XCTAssertTrue(script.contains("addEventListener('load', scheduleInitialProbe, { once: true })"))
        XCTAssertTrue(script.contains("requestIdleCallback(runInitialProbe, { timeout: 1200 })"))
        XCTAssertTrue(script.contains("setTimeout(scheduleInitialProbe, 5000)"))
        XCTAssertTrue(script.contains("probe([featureKeys[periodicProbeIndex]])"))
        XCTAssertFalse(script.contains("setInterval(probe, 15000)"))
        XCTAssertTrue(script.contains("getAttribute(`data-vigil-feature-${feature}`) || 'pending'"))
        XCTAssertTrue(script.contains("feature && featureState(feature) !== 'available' ? feature : ''"))
    }

    @MainActor
    func testNativeShellUsesFailClosedRefreshAndRouteGatedInteractiveBack() {
        let store = SocialWebViewStore(
            defaults: UserDefaults(suiteName: #function)!,
            fixedService: .instagram,
            loadInitialPages: false
        )
        let webView = store.webView(for: .instagram)
        let refreshControl = webView.scrollView.refreshControl

        XCTAssertFalse(webView.allowsLinkPreview)
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)
        XCTAssertEqual(refreshControl?.isEnabled, false)
        XCTAssertFalse(webView.scrollView.alwaysBounceVertical)
        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .never)

        store.setSurface(
            SocialSurfaceState(route: "feed", refreshEligible: true, blocksRefresh: false),
            for: .instagram
        )
        XCTAssertEqual(refreshControl?.isEnabled, true)
        XCTAssertTrue(webView.scrollView.alwaysBounceVertical)
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)

        store.setSurface(
            SocialSurfaceState(route: "story", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertEqual(refreshControl?.isEnabled, false)
        XCTAssertFalse(webView.scrollView.alwaysBounceVertical)
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)
        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .never)

        store.setSurface(
            SocialSurfaceState(
                route: "reels",
                refreshEligible: false,
                blocksRefresh: true,
                fullBleedTop: true
            ),
            for: .instagram
        )
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)
        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .never)
        XCTAssertTrue(store.usesFullBleedTop(for: .instagram))

        store.setSurface(
            SocialSurfaceState(route: "post", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertTrue(webView.allowsBackForwardNavigationGestures)
        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .never)
        XCTAssertFalse(store.usesFullBleedTop(for: .instagram))

        store.setSurface(
            SocialSurfaceState(route: "directThread", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertTrue(webView.allowsBackForwardNavigationGestures)

        store.setSurface(
            SocialSurfaceState(route: "modal", refreshEligible: false, blocksRefresh: true),
            for: .instagram
        )
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)
    }

    @MainActor
    func testInstagramStableAdapterLeavesSiteLayoutAndAppearanceAlone() {
        let script = DOMAdapters.script(
            for: .instagram,
            audioEnabled: true,
            contentSafetyEnabled: false
        )

        XCTAssertTrue(script.contains("window.__vigilInstagramInstalled = true"))
        XCTAssertTrue(script.contains("a[href=\"/reels/\"]"))
        XCTAssertTrue(script.contains(":has(> :is(a[href=\"/reels/\"]"))
        XCTAssertTrue(script.contains("'suggested reels'"))
        XCTAssertTrue(script.contains("path.startsWith('/reel/')"))
        XCTAssertTrue(script.contains("const isSingularReelRoute"))
        XCTAssertTrue(script.contains("let sharedReelPath = ''"))
        XCTAssertTrue(script.contains("location.replace('/direct/inbox/')"))
        XCTAssertTrue(script.contains("data-vigil-instagram-account-search=\"true\""))
        XCTAssertTrue(script.contains("data-vigil-instagram-search-discovery=\"true\""))
        XCTAssertTrue(script.contains("const isAccountSearchRoute"))
        XCTAssertTrue(script.contains("const markAccountOnlySearch"))
        XCTAssertFalse(script.contains("return { feature: 'explore', mode: 'redirect'"))
        XCTAssertTrue(script.contains("attributeFilter: ['href', 'aria-label', 'placeholder', 'alt', 'role', 'src', 'srcset', 'poster', 'aria-hidden', 'data-testid']"))
        XCTAssertTrue(script.contains("fullBleedTop: false"))
        XCTAssertTrue(script.contains("object-fit: contain !important"))
        XCTAssertTrue(script.contains("object-position: center center !important"))
        XCTAssertTrue(script.contains("max-width: 100% !important"))
        XCTAssertFalse(script.contains("max-width: 100vw !important"))
        XCTAssertFalse(script.contains("video {\n            width: 100% !important;"))
        XCTAssertFalse(script.contains("video {\n            height: 100% !important;"))
        XCTAssertFalse(script.contains("data-vigil-instagram-bottom-chrome"))
        XCTAssertFalse(script.contains("data-vigil-instagram-direct-header"))
        XCTAssertFalse(script.contains("data-vigil-instagram-direct-back"))
        XCTAssertFalse(script.contains("data-vigil-instagram-fit-ready"))
        XCTAssertFalse(script.contains("viewport-fit=cover"))
        XCTAssertFalse(script.contains("article a[href*=\"/reel/\"]"))
        // Shared reels now deliberately capture swipes; other surfaces retain
        // native gestures through the guard's route check.
        XCTAssertTrue(script.contains("window.addEventListener('touchmove'"))
        XCTAssertTrue(script.contains("if (!syncRoute() || !gesture"))
        XCTAssertFalse(script.contains("normalizeReelSurface"))
        XCTAssertFalse(script.contains("normalizeBottomNavigation"))
        XCTAssertTrue(script.contains("normalizeCommentSheets"))
        XCTAssertFalse(script.contains("vigilInstagramRepostProxy"))
        XCTAssertFalse(script.contains("attributeFilter: ['class', 'style']"))
        XCTAssertTrue(script.contains("attributeFilter: ['muted', 'src', 'aria-label']"))
        XCTAssertTrue(script.contains("const fetchMutualFriendship = async (username)"))
        XCTAssertTrue(script.contains("instagramLookupTimeoutMilliseconds = 4000"))
        XCTAssertTrue(script.contains("maxConcurrentFriendshipLookups = 3"))
        XCTAssertTrue(script.contains("return viewerFollows && followsViewer"))
        XCTAssertTrue(script.contains("homeCardStableRelationships"))
        XCTAssertTrue(script.contains("data-vigil-instagram-home-relationship=\"refreshing\""))
        XCTAssertTrue(script.contains("homeFeedRegionRefreshTimers"))
        XCTAssertTrue(script.contains("storyRailViewportStates"))
        XCTAssertTrue(script.contains("window.require('PolarisInstapi')"))
        XCTAssertTrue(script.contains("/api/v1/web/search/topsearch/"))
        XCTAssertTrue(script.contains("/api/v1/friendships/show_many/"))
        XCTAssertTrue(script.contains("/api/v1/friendships/show/"))
        XCTAssertTrue(script.contains("return null"))
        XCTAssertFalse(script.contains("instagramFriendsFeedRefresh"))
        XCTAssertFalse(script.contains("homeDigestLimit"))
        XCTAssertTrue(script.contains("slot.before(state)"))
        XCTAssertTrue(script.contains("renderFriendsState('empty')"))
        XCTAssertTrue(script.contains("friendshipCacheTTL = 6 * 60 * 60 * 1000"))
        XCTAssertTrue(script.contains("a[href^=\"/stories/\"]:not("))
        XCTAssertTrue(script.contains(":is(main, [role=\"main\"]) :is(button, [role=\"button\"]):has(img)"))
        XCTAssertTrue(script.contains("const homeStoryControls"))
        XCTAssertTrue(script.contains("const classifyHomeStory"))
        XCTAssertTrue(script.contains("fetchMutualFriendship(username)"))
        XCTAssertTrue(script.contains("isOwnStoryControl(control)"))
        XCTAssertTrue(script.contains("vigilInstagramStoryRelationship = 'self'"))
        XCTAssertTrue(script.contains("controls.forEach(classifyHomeStory)"))
        XCTAssertTrue(script.contains("const removeStoryPlaceholders"))
        XCTAssertFalse(script.contains("placeholders.append"))
        XCTAssertTrue(script.contains("const reconcileStoryRoute"))
        XCTAssertTrue(script.contains("vigilInstagramStoryGate = 'pending'"))
        XCTAssertTrue(script.contains("control.closest('li, [role=\"listitem\"]')"))
        XCTAssertFalse(script.contains("background: Canvas"))
        XCTAssertFalse(script.contains("querySelector('main') || document.body)?.prepend(state)"))
        XCTAssertTrue(script.contains("main [role=\"progressbar\"]"))
        XCTAssertTrue(script.contains("window.__vigilRecoverEmptyFriendsFeed"))
        XCTAssertTrue(script.contains("window.__vigilResetFriendsFeedForRefresh"))
        XCTAssertTrue(script.contains("renderFriendsState('refreshing')"))
        XCTAssertTrue(script.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(script.contains("color: #f5f5f5 !important"))
    }

    @MainActor
    func testInstagramHomeMotionStabilityGuards() {
        let script = DOMAdapters.script(
            for: .instagram,
            audioEnabled: true,
            contentSafetyEnabled: false
        )

        XCTAssertFalse(script.contains(
            "html[data-vigil-instagram-route-transition=\"true\"] body"
        ))
        XCTAssertTrue(script.contains("const prepareRouteTransition"))
        XCTAssertTrue(script.contains("if (routeKey(url) === routeKey(source)) return"))
        XCTAssertTrue(script.contains("const sourceIsStory"))
        XCTAssertTrue(script.contains("prepareRouteTransition(link.href)"))
        XCTAssertTrue(script.contains("data-vigil-instagram-story-rail=\"true\""))
        XCTAssertTrue(script.contains("overscroll-behavior-x: none !important"))
        XCTAssertTrue(script.contains("const clampStoryRail"))
        XCTAssertTrue(script.contains("rail.scrollLeft = clamped"))
        XCTAssertTrue(script.contains("const stagedHomeStoryRelationships"))
        XCTAssertTrue(script.contains("const flushHomeStoryRelationships"))
        XCTAssertTrue(script.contains("flushHomeStoryRelationships(true)"))
    }

    @MainActor
    func testInstagramHomeIgnoresSameRouteNoiseAndBoundsFilteredStories() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram stable Home motion fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <style>
                #rail { width: 120px; overflow-x: auto; }
                #stories { display: flex; width: max-content; margin: 0; padding: 0; }
                #stories > li { flex: 0 0 100px; list-style: none; }
              </style>
              <script>
                window.fetch = async (input) => {
                  const url = new URL(input, location.href);
                  let payload = {};
                  if (url.pathname.includes('/accounts/current_user/')) {
                    payload = { user: { username: 'viewer' } };
                  } else if (url.pathname.includes('/users/web_profile_info/')) {
                    const username = url.searchParams.get('username');
                    const mutual = username === 'friend';
                    payload = { data: { user: {
                      id: username,
                      username,
                      friendship_status: { following: true, followed_by: mutual }
                    } } };
                  }
                  return { ok: true, status: 200, url: url.href, json: async () => payload };
                };
              </script>
            </head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <a id="same" href="/">Home</a>
              <main><div id="rail"><ul id="stories">
                <li id="self-item"><a id="self" href="/stories/viewer/1/" aria-label="Your story"><img alt="viewer's profile picture"></a></li>
                <li id="friend-item"><a id="friend" href="/stories/friend/1/"><img alt="friend's profile picture"></a></li>
                <li id="other-item"><a id="other" href="/stories/other/1/"><img alt="other's profile picture"></a></li>
              </ul></div></main>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 300_000_000)

        _ = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const same = document.getElementById('same');
              same.addEventListener('click', (event) => event.preventDefault(), { once: true });
              same.click();
              history.replaceState(history.state, '');
              const rail = document.getElementById('rail');
              rail.scrollLeft = rail.scrollWidth;
              rail.dispatchEvent(new Event('scroll'));
            })()
            """#
        )
        try await Task.sleep(nanoseconds: 100_000_000)

        let state = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const rail = document.getElementById('rail');
              return {
                bodyVisible: getComputedStyle(document.body).visibility !== 'hidden',
                transitionArmed: document.documentElement.dataset.vigilInstagramRouteTransition === 'true',
                railMarked: rail.dataset.vigilInstagramStoryRail === 'true',
                railPosition: rail.scrollLeft,
                railMaximum: Math.max(0, rail.scrollWidth - rail.clientWidth),
                friendVisible: document.getElementById('friend-item').getBoundingClientRect().width > 0,
                otherCollapsed: getComputedStyle(document.getElementById('other-item')).display === 'none'
              };
            })()
            """#
        ) as? [String: Any]
        XCTAssertEqual(state?["bodyVisible"] as? Bool, true)
        XCTAssertEqual(state?["transitionArmed"] as? Bool, false)
        XCTAssertEqual(state?["railMarked"] as? Bool, true)
        XCTAssertEqual(state?["friendVisible"] as? Bool, true)
        XCTAssertEqual(state?["otherCollapsed"] as? Bool, true)
        XCTAssertEqual(state?["railPosition"] as? Double, state?["railMaximum"] as? Double)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramCurrentRelationshipAPIRevealsFriendPostsAndStories() async throws {
        try await verifyInstagramAccountVisibility(informationalAccounts: [])
    }

    @MainActor
    func testInstagramInformationalAccountsRevealPostsButRequireMutualStories() async throws {
        try await verifyInstagramAccountVisibility(informationalAccounts: ["other"])
    }

    @MainActor
    private func verifyInstagramAccountVisibility(informationalAccounts: [String]) async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false,
                informationalAccounts: informationalAccounts
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Current Instagram relationship API fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head><script>
              window.fixtureRelationshipPosts = 0;
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return { ok: true, status: 200, json: async () => ({ user: { username: 'viewer' } }) };
                }
                if (url.pathname.includes('/web/search/topsearch/')) {
                  const username = url.searchParams.get('query');
                  return { ok: true, status: 200, json: async () => ({ users: [{ user: {
                    pk: `id-${username}`,
                    username,
                    friendship_status: { following: true }
                  } }] }) };
                }
                if (url.pathname.includes('/friendships/show/')) {
                  window.fixtureRelationshipPosts += 1;
                  const id = url.pathname.split('/').filter(Boolean).at(-1);
                  return { ok: true, status: 200, json: async () => ({
                    following: true,
                    followed_by: id === 'id-friend'
                  }) };
                }
                if (url.pathname.includes('/users/web_profile_info/')) {
                  return { ok: false, status: 429, json: async () => ({}) };
                }
                throw new Error(`unexpected request: ${url.pathname}`);
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main>
                <div role="list">
                  <a id="friend-story" href="/stories/friend/1/"><img alt="friend's profile picture"></a>
                  <a id="other-story" href="/stories/other/1/"><img alt="other's profile picture"></a>
                </div>
                <article id="friend-post"><a href="/friend/">friend</a><p>Friend post</p></article>
                <article id="stranger-post"><a href="/stranger/">stranger</a><p>Stranger post</p></article>
                <article id="other-post"><a href="/other/">other</a><p>Other post</p></article>
              </main>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 750_000_000)

        let state = try await webView.evaluateJavaScript(
            #"""
            (() => ({
              strangerPostHidden: getComputedStyle(document.getElementById('stranger-post')).display === 'none',
              friendPostVisible: getComputedStyle(document.getElementById('friend-post')).display !== 'none',
              otherPostHidden: getComputedStyle(document.getElementById('other-post')).display === 'none',
              friendStoryVisible: document.getElementById('friend-story').getBoundingClientRect().width > 0,
              otherStoryHidden: getComputedStyle(document.getElementById('other-story')).display === 'none',
              friendStoryRelationship: document.getElementById('friend-story').dataset.vigilInstagramStoryRelationship,
              relationshipPosts: window.fixtureRelationshipPosts
            }))()
            """#
        ) as? [String: Any]
        XCTAssertEqual(state?["friendPostVisible"] as? Bool, true)
        XCTAssertEqual(state?["otherPostHidden"] as? Bool, informationalAccounts.isEmpty)
        XCTAssertEqual(state?["strangerPostHidden"] as? Bool, true)
        XCTAssertEqual(state?["friendStoryVisible"] as? Bool, true)
        XCTAssertEqual(state?["otherStoryHidden"] as? Bool, true)
        XCTAssertEqual(state?["friendStoryRelationship"] as? String, "friend")
        XCTAssertGreaterThanOrEqual(state?["relationshipPosts"] as? Int ?? 0, 2)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramTransientCarouselMutationPreservesVerifiedPostLayoutAndPosition() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer {
            webView.removeFromSuperview()
            fixtureWindow.isHidden = true
        }
        let loaded = expectation(description: "Instagram transient carousel mutation fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head><style>
              body { margin: 0; }
              #before { height: 500px; }
              #stream { min-height: 2400px; }
              #post { height: 520px; }
              #carousel { width: 360px; overflow-x: auto; }
              #slides { width: 1200px; height: 420px; }
            </style><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return { ok: true, status: 200, json: async () => ({ user: { username: 'viewer' } }) };
                }
                if (url.pathname.includes('/web/search/topsearch/')) {
                  const username = url.searchParams.get('query');
                  return { ok: true, status: 200, json: async () => ({ users: [{ user: {
                    pk: `id-${username}`, username, friendship_status: { following: true }
                  } }] }) };
                }
                if (url.pathname.includes('/friendships/show/')) {
                  return { ok: true, status: 200, json: async () => ({ following: true, followed_by: true }) };
                }
                throw new Error(`unexpected request: ${url.pathname}`);
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main><div id="before"></div><div id="stream">
                <article id="post">
                  <header><a id="author" href="/friend/">friend</a></header>
                  <div id="carousel"><div id="slides"><img id="media" alt="carousel item one"></div></div>
                </article>
              </div></main>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 600_000_000)

        _ = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const post = document.getElementById('post');
              if (post.dataset.vigilInstagramHomeRelationship !== 'friend') {
                throw new Error(`post was not verified: ${post.dataset.vigilInstagramHomeRelationship}`);
              }
              const carousel = document.getElementById('carousel');
              carousel.scrollLeft = 420;
              scrollTo(0, 700);
              post.insertAdjacentHTML(
                'afterbegin',
                '<a id="tagged" href="/tagged/" style="position:absolute">tagged</a>'
              );
              document.getElementById('author').removeAttribute('href');
              document.getElementById('media').setAttribute('alt', 'carousel item two');
            })()
            """#
        )
        try await Task.sleep(nanoseconds: 50_000_000)

        let refreshing = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const post = document.getElementById('post');
              const carousel = document.getElementById('carousel');
              return {
                relationship: post.dataset.vigilInstagramHomeRelationship,
                display: getComputedStyle(post).display,
                visibility: getComputedStyle(post).visibility,
                height: post.getBoundingClientRect().height,
                carousel: carousel.scrollLeft,
                vertical: scrollY
              };
            })()
            """#
        ) as? [String: Any]
        XCTAssertEqual(refreshing?["relationship"] as? String, "refreshing")
        XCTAssertNotEqual(refreshing?["display"] as? String, "none")
        XCTAssertEqual(refreshing?["visibility"] as? String, "hidden")
        XCTAssertEqual(refreshing?["height"] as? Double, 520)
        XCTAssertEqual(refreshing?["carousel"] as? Double, 420)
        XCTAssertEqual(refreshing?["vertical"] as? Double, 700)

        _ = try await webView.evaluateJavaScript(
            "document.getElementById('author').setAttribute('href', '/friend/')"
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        let restored = try await webView.evaluateJavaScript(
            #"""
            (() => ({
              relationship: document.getElementById('post').dataset.vigilInstagramHomeRelationship,
              visible: getComputedStyle(document.getElementById('post')).visibility !== 'hidden',
              carousel: document.getElementById('carousel').scrollLeft,
              vertical: scrollY
            }))()
            """#
        ) as? [String: Any]
        XCTAssertEqual(restored?["relationship"] as? String, "friend")
        XCTAssertEqual(restored?["visible"] as? Bool, true)
        XCTAssertEqual(restored?["carousel"] as? Double, 420)
        XCTAssertEqual(restored?["vertical"] as? Double, 700)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramVirtualFeedRecyclingPreservesOpenRegionAndVerticalPosition() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer { fixtureWindow.isHidden = true }
        let loaded = expectation(description: "Instagram virtual feed recycling fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head><style>
              body { margin: 0; }
              #before { height: 500px; }
              #stream { min-height: 2400px; }
              article { height: 520px; }
            </style><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return { ok: true, status: 200, json: async () => ({ user: { username: 'viewer' } }) };
                }
                if (url.pathname.includes('/web/search/topsearch/')) {
                  const username = url.searchParams.get('query');
                  return { ok: true, status: 200, json: async () => ({ users: [{ user: {
                    pk: `id-${username}`, username, friendship_status: { following: true }
                  } }] }) };
                }
                if (url.pathname.includes('/friendships/show/id-friend2/')) {
                  return new Promise(resolve => {
                    window.releaseFriend2 = () => resolve({
                      ok: true, status: 200,
                      json: async () => ({ following: true, followed_by: true })
                    });
                  });
                }
                if (url.pathname.includes('/friendships/show/')) {
                  return { ok: true, status: 200, json: async () => ({ following: true, followed_by: true }) };
                }
                throw new Error(`unexpected request: ${url.pathname}`);
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main><div id="before"></div><div id="stream">
                <article id="post"><a href="/friend/">friend</a></article>
              </div></main>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 600_000_000)

        _ = try await webView.evaluateJavaScript(#"""
            (() => {
              const stream = document.getElementById('stream');
              if (stream.dataset.vigilInstagramFeedRegion !== 'open') {
                throw new Error(`stream was not open: ${stream.dataset.vigilInstagramFeedRegion}`);
              }
              scrollTo(0, 700);
              stream.innerHTML = '<article id="post2"><a href="/friend2/">friend2</a></article>';
            })()
            """#)
        try await Task.sleep(nanoseconds: 50_000_000)
        let refreshing = try await webView.evaluateJavaScript(#"""
            (() => {
              const stream = document.getElementById('stream');
              return {
                state: stream.dataset.vigilInstagramFeedRegion,
                display: getComputedStyle(stream).display,
                visibility: getComputedStyle(stream).visibility,
                height: stream.getBoundingClientRect().height,
                vertical: scrollY,
                releasable: typeof window.releaseFriend2 === 'function'
              };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(refreshing?["state"] as? String, "refreshing")
        XCTAssertNotEqual(refreshing?["display"] as? String, "none")
        XCTAssertEqual(refreshing?["visibility"] as? String, "hidden")
        XCTAssertEqual(refreshing?["height"] as? Double, 2400)
        XCTAssertEqual(refreshing?["vertical"] as? Double, 700)
        XCTAssertEqual(refreshing?["releasable"] as? Bool, true)

        _ = try await webView.evaluateJavaScript("window.releaseFriend2()")
        try await Task.sleep(nanoseconds: 120_000_000)
        let reopened = try await webView.evaluateJavaScript(#"""
            (() => ({
              state: document.getElementById('stream').dataset.vigilInstagramFeedRegion,
              post: document.getElementById('post2').dataset.vigilInstagramHomeRelationship,
              visible: getComputedStyle(document.getElementById('stream')).visibility !== 'hidden',
              vertical: scrollY
            }))()
            """#) as? [String: Any]
        XCTAssertEqual(reopened?["state"] as? String, "open")
        XCTAssertEqual(reopened?["post"] as? String, "friend")
        XCTAssertEqual(reopened?["visible"] as? Bool, true)
        XCTAssertEqual(reopened?["vertical"] as? Double, 700)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramStoryPaginationPreservesVisibleAccountAnchor() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram Story pagination anchor fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head><style>
              #rail { width: 200px; overflow-x: auto; }
              #stories { display: flex; width: max-content; margin: 0; padding: 0; }
              #stories > li { flex: 0 0 100px; width: 100px; list-style: none; }
              a { display: block; width: 100px; height: 90px; }
            </style><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return { ok: true, status: 200, json: async () => ({ user: { username: 'viewer' } }) };
                }
                if (url.pathname.includes('/web/search/topsearch/')) {
                  const username = url.searchParams.get('query');
                  return { ok: true, status: 200, json: async () => ({ users: [{ user: {
                    pk: `id-${username}`, username, friendship_status: { following: true }
                  } }] }) };
                }
                if (url.pathname.includes('/friendships/show/id-newfriend/')) {
                  return new Promise(resolve => {
                    window.releaseNewStory = () => resolve({
                      ok: true, status: 200,
                      json: async () => ({ following: true, followed_by: true })
                    });
                  });
                }
                if (url.pathname.includes('/friendships/show/')) {
                  return { ok: true, status: 200, json: async () => ({ following: true, followed_by: true }) };
                }
                throw new Error(`unexpected request: ${url.pathname}`);
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main><div id="rail"><ul id="stories" role="list">
                <li><a href="/stories/viewer/1/" aria-label="Your story"><img alt="viewer's profile picture"></a></li>
                <li id="friend-a"><a href="/stories/frienda/1/"><img alt="frienda's profile picture"></a></li>
                <li><a href="/stories/friendb/1/"><img alt="friendb's profile picture"></a></li>
              </ul></div></main>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 600_000_000)

        _ = try await webView.evaluateJavaScript(#"""
            (() => {
              const rail = document.getElementById('rail');
              rail.scrollLeft = 100;
              rail.dispatchEvent(new Event('scroll'));
            })()
            """#)
        try await Task.sleep(nanoseconds: 30_000_000)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('friend-a').insertAdjacentHTML(
              'beforebegin',
              '<li id="new-friend"><a href="/stories/newfriend/1/"><img alt="newfriend\'s profile picture"></a></li>'
            )
            """#)
        try await Task.sleep(nanoseconds: 50_000_000)
        let pending = try await webView.evaluateJavaScript(#"""
            (() => {
              const rail = document.getElementById('rail');
              const offset = document.getElementById('friend-a').getBoundingClientRect().left
                - rail.getBoundingClientRect().left;
              return { scroll: rail.scrollLeft, offset,
                releasable: typeof window.releaseNewStory === 'function' };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(pending?["scroll"] as? Double, 100)
        XCTAssertEqual(pending?["offset"] as? Double, 0)
        XCTAssertEqual(pending?["releasable"] as? Bool, true)

        _ = try await webView.evaluateJavaScript("window.releaseNewStory(); true;")
        try await Task.sleep(nanoseconds: 120_000_000)
        let settled = try await webView.evaluateJavaScript(#"""
            (() => {
              const rail = document.getElementById('rail');
              const offset = document.getElementById('friend-a').getBoundingClientRect().left
                - rail.getBoundingClientRect().left;
              return {
                scroll: rail.scrollLeft,
                offset,
                relationship: document.querySelector('#new-friend a').dataset.vigilInstagramStoryRelationship
              };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(settled?["relationship"] as? String, "friend")
        XCTAssertEqual(settled?["scroll"] as? Double, 200)
        XCTAssertEqual(settled?["offset"] as? Double, 0)

        // Reproduce a compositor scroll whose event has not reached the adapter
        // when a DOM mutation causes another normalization pass.
        _ = try await webView.evaluateJavaScript(#"""
            window.holdStoryScroll = event => {
              if (event.target.id === 'rail') event.stopImmediatePropagation();
            };
            window.addEventListener('scroll', window.holdStoryScroll, true);
            document.getElementById('rail').scrollLeft = 40;
            document.getElementById('friend-a').appendChild(document.createElement('span'));
            true;
            """#)
        try await Task.sleep(nanoseconds: 250_000_000)
        let swiped = try await webView.evaluateJavaScript("document.getElementById('rail').scrollLeft") as? Double
        XCTAssertEqual(swiped, 40, "A pending scroll event must not let anchoring undo the user's swipe")
        _ = try await webView.evaluateJavaScript("window.removeEventListener('scroll', window.holdStoryScroll, true)")
        _ = try await webView.evaluateJavaScript(#"""
            const rail = document.getElementById('rail');
            rail.dispatchEvent(new Event('touchstart'));
            rail.scrollLeft = 0;
            document.getElementById('friend-a').appendChild(document.createElement('span'));
            true;
            """#)
        try await Task.sleep(nanoseconds: 80_000_000)
        let leading = try await webView.evaluateJavaScript(#"""
            ({scroll:document.getElementById('rail').scrollLeft,
              ownLeft:document.querySelector('#stories li').getBoundingClientRect().left
                - document.getElementById('rail').getBoundingClientRect().left})
            """#) as? [String: Double]
        XCTAssertEqual(leading?["scroll"], 0)
        XCTAssertEqual(leading?["ownLeft"], 0, "The user's face remains reachable at the leading edge")
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('rail').dispatchEvent(new Event('touchend'));
            history.pushState({}, '', '/stories/frienda/1/');
            """#)
        try await Task.sleep(nanoseconds: 80_000_000)
        let retained = try await webView.evaluateJavaScript("document.getElementById('rail').dataset.vigilInstagramStoryRail") as? String
        XCTAssertEqual(retained, "true", "Opening Stories must not dismantle the retained Home row")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramVirtualStorySlotsCollapseWithoutBlankScrolling() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Virtualized story slots loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>
              #rail { width: 300px; overflow-x: auto; }
              #track { width: 1600px; height: 100px; display: flex; position: relative; }
              .slot { position: absolute; width: 100px; height: 100px; flex: 0 0 100px; overflow-x: hidden; overflow-y: auto; }
              button { width: 80px; height: 90px; }
            </style><script>
              sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session', JSON.stringify({
                unread: { mutual: true, checkedAt: Date.now() },
                other: { mutual: false, checkedAt: Date.now() }
              }));
              window.fetch = async input => {
                const url = new URL(input, location.href);
                const username = url.searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following: true, followed_by: ['friend', 'unread'].includes(username) } };
                if (username === 'pending') return new Promise(() => {});
                return { ok: true, json: async () => ({ user, data: { user } }) };
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main><div id="rail"><div id="track" role="list">
                <div class="slot" id="own-slot"><div role="button">
                  <div><img alt=""><svg aria-label="Plus icon"><title>Plus icon</title></svg></div>
                  <span>Your story</span><form role="presentation"></form>
                </div></div>
                <div class="slot" id="other-slot" style="transform:translateX(100px)"><div><button aria-label="other's story"><img alt="other's profile picture"></button></div></div>
                <div class="slot" id="unread-slot" style="transform:translateX(200px)"><div><button aria-label="unread's story"><img alt="unread's profile picture"></button></div></div>
                <div id="spacer" style="width:1300px;flex-shrink:0"></div>
              </div></div></main>
            <script>
              const rail = document.getElementById('rail');
              rail.addEventListener('scroll', () => {
                if (rail.scrollLeft <= 0 || document.getElementById('friend-slot')) return;
                window.mountedByScroll = true;
                window.deniedConcealedDuringScroll =
                  getComputedStyle(document.querySelector('#other-slot img')).visibility === 'hidden';
                document.getElementById('spacer').insertAdjacentHTML('beforebegin', `<div class="slot" id="friend-slot" style="transform:translateX(300px)"><div><button aria-label="friend's story"><img alt="friend's profile picture"></button></div></div>`);
              });
            </script></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 250_000_000)
        let layout = try await webView.evaluateJavaScript(#"""
            (() => {
              const unread = document.getElementById('unread-slot').getBoundingClientRect();
              const friend = document.getElementById('friend-slot')?.getBoundingClientRect();
              const rail = document.getElementById('rail');
              rail.scrollLeft = 9999;
              return { gap: friend ? friend.left - unread.right : -1, scroll: rail.scrollLeft,
                overflow: rail.scrollWidth - rail.clientWidth, mountedByScroll: Number(window.mountedByScroll === true),
                deniedConcealed: Number(window.deniedConcealedDuringScroll === true),
                ownClassified: Number(document.querySelector('#own-slot [role=button]').dataset.vigilInstagramStoryRelationship === 'self') };
            })()
            """#) as? [String: Double]
        XCTAssertEqual(layout?["ownClassified"], 1, "The native add-story button has an empty avatar alt and a separate plus icon")
        XCTAssertEqual(layout?["mountedByScroll"], 1, "The watched batch must mount without a user swipe")
        XCTAssertEqual(layout?["deniedConcealed"], 1, "Pagination must not expose a denied portrait")
        XCTAssertEqual(layout?["gap"], 0, "Hidden outer slots must not leave gaps between visible Stories")
        XCTAssertEqual(layout?["scroll"], 0, "The own, unread, and watched portraits fill the viewport without blank scrolling")
        XCTAssertEqual(layout?["overflow"], 0)

        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('friend-slot').remove();
            document.getElementById('unread-slot').remove();
            document.getElementById('track').insertAdjacentHTML('beforeend', '<div class="slot" style="transform:translateX(600px)"><div><button aria-label="pending\'s story"><img alt="pending\'s profile picture"></button></div></div>');
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let ownOnly = try await webView.evaluateJavaScript(#"""
            (() => {
              const rail = document.getElementById('rail');
              rail.scrollLeft = 9999;
              const own = document.getElementById('own-slot').getBoundingClientRect();
              return { scroll: rail.scrollLeft, overflow: rail.scrollWidth - rail.clientWidth,
                ownVisible: own.width > 0 && own.left >= rail.getBoundingClientRect().left };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(ownOnly?["scroll"] as? Double, 0)
        XCTAssertEqual(ownOnly?["overflow"] as? Double, 0, "Unresolved Stories must not create blank scrollable slots")
        XCTAssertEqual(ownOnly?["ownVisible"] as? Bool, true)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramVerifiedStoryDoesNotWaitForStalledPeerLookup() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Story tray with a stalled peer lookup loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><style>
              #rail { width: 300px; overflow-x: auto; }
              #stories { display: flex; width: max-content; margin: 0; padding: 0; }
              #stories > li { flex: 0 0 100px; list-style: none; }
            </style><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return { ok: true, json: async () => ({ user: { username: 'viewer' } }) };
                }
                const username = url.searchParams.get('username');
                if (username === 'stalled') return new Promise(() => {});
                const user = {
                  id: username,
                  username,
                  friendship_status: { following: true, followed_by: username === 'friend' }
                };
                return { ok: true, json: async () => ({ data: { user } }) };
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
              <main><div id="rail"><ul id="stories">
                <li id="self-item"><a href="/stories/viewer/1/" aria-label="Your story"><img alt="viewer's profile picture"></a></li>
                <li id="friend-item"><a href="/stories/friend/1/"><img alt="friend's profile picture"></a></li>
                <li id="stalled-item"><a href="/stories/stalled/1/"><img alt="stalled's profile picture"></a></li>
              </ul></div></main>
            </body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 500_000_000)

        let state = try await webView.evaluateJavaScript(#"""
            (() => ({
              friendVisible: document.getElementById('friend-item').getBoundingClientRect().width > 0,
              friendRelationship: document.querySelector('#friend-item a')?.dataset.vigilInstagramStoryRelationship,
              stalledVisible: document.getElementById('stalled-item').getBoundingClientRect().width > 0,
              stalledRelationship: document.querySelector('#stalled-item a')?.dataset.vigilInstagramStoryRelationship
            }))()
            """#) as? [String: Any]
        XCTAssertEqual(state?["friendVisible"] as? Bool, true)
        XCTAssertEqual(state?["friendRelationship"] as? String, "friend")
        XCTAssertEqual(state?["stalledVisible"] as? Bool, false)
        XCTAssertEqual(state?["stalledRelationship"] as? String, "pending")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramEmptyFeedConcealsPaginatedRoleArticlesBeforePaint() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Role-based paginated feed loaded")
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer {
            webView.removeFromSuperview()
            fixtureWindow.isHidden = true
        }
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>
              body { margin:0; }
              #header { height:28px; }
              #feed { display:flex; flex-direction:column; justify-content:center; min-height:calc(100dvh - 28px); }
              #bottom { position:fixed; bottom:0; width:100%; height:48px; }
              #story-rail { width:350px; overflow-x:auto; }
              #story-track { display:flex; width:max-content; margin:0; padding:0; }
              #story-track > li { width:96px; height:100px; list-style:none; }
            </style><script>
              Object.defineProperty(document, 'cookie', {get: () => 'ds_user_id=100'});
              localStorage.setItem('vigil.instagram.mutual-friendships.v1:100', JSON.stringify({
                other:{mutual:false,checkedAt:Date.now()}, unrelated:{mutual:false,checkedAt:Date.now()}
              }));
              window.fetch = async input => {
                const url = new URL(input, location.href);
                const username = url.searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following: true, followed_by: username === 'friend' } };
                return { ok: true, json: async () => ({ user, data: { user } }) };
              };
            </script></head><body>
              <nav id="header"><a href="/viewer/" aria-label="Profile">Profile</a><a href="/notifications/">Notifications</a></nav>
              <div role="main" id="feed">
                <div id="story-rail"><ul id="story-track">
                  <li><a href="/stories/viewer/1/" aria-label="Your story"><img alt="viewer's profile picture"></a></li>
                  <li><a href="/stories/friend/2/"><img alt="friend's profile picture"></a></li>
                </ul></div>
                <article><a href="/other/">other</a>Hidden post</article>
              </div>
              <nav id="bottom"><a href="/direct/inbox/">Messages</a></nav>
            </body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 500_000_000)
        let pagination = try await webView.evaluateJavaScript(#"""
            (() => {
              const feed = document.getElementById('feed');
              let exposed = 0;
              for (let i = 0; i < 30; i++) {
                const post = document.createElement(i % 2 ? 'article' : 'div');
                post.setAttribute('role', 'article');
                post.innerHTML = '<a href="/other/">other</a><p>New paginated post</p>';
                feed.append(post);
                if (getComputedStyle(post).display !== 'none') exposed++;
              }
              const status = document.getElementById('vigil-instagram-friends-empty');
              const rail = document.getElementById('story-rail').getBoundingClientRect();
              const header = document.getElementById('header').getBoundingClientRect();
              const bottom = document.getElementById('bottom').getBoundingClientRect();
              const card = status.getBoundingClientRect();
              const media = status.firstElementChild.getBoundingClientRect();
              const empty = status.dataset.vigilState;
              const decorative = !status.textContent.trim() && !status.querySelector('button, [role="button"], a, [tabindex]')
                && status.getAttribute('aria-hidden') === 'true';
              const postShape = Math.abs(media.width / media.height - 4 / 5) < 0.01
                && getComputedStyle(status, '::before').height === '48px'
                && getComputedStyle(status, '::after').height === '62px' && card.bottom <= bottom.top;
              window.__vigilResetFriendsFeedForRefresh();
              window.placeholderFrame = { top: card.top, left: card.left, width: card.width };
              return { exposed, empty, decorative, postShape,
                sameSlotWhileChecking: status.getBoundingClientRect().top === card.top
                  && status.getBoundingClientRect().height === card.height && status.dataset.vigilState === 'refreshing',
                storiesAtTop: rail.top >= header.bottom && rail.top <= header.bottom + 8,
                statusBelowStories: Math.abs(card.top - rail.bottom) < 2,
                ownVisible: document.querySelector('[aria-label="Your story"]').getBoundingClientRect().width > 0 };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(pagination?["exposed"] as? Int, 0, "CSS must conceal inserted posts before the observer gets a turn")
        XCTAssertEqual(pagination?["empty"] as? String, "empty")
        XCTAssertEqual(pagination?["storiesAtTop"] as? Bool, true, "An empty feed must not center the Stories tray")
        XCTAssertEqual(pagination?["statusBelowStories"] as? Bool, true, "The empty status must not cover Stories")
        XCTAssertEqual(pagination?["decorative"] as? Bool, true)
        XCTAssertEqual(pagination?["postShape"] as? Bool, true)
        XCTAssertEqual(pagination?["sameSlotWhileChecking"] as? Bool, true)
        XCTAssertEqual(pagination?["ownVisible"] as? Bool, true, "Keep the original viewer control accessible")
        try await Task.sleep(nanoseconds: 150_000_000)
        let settled = try await webView.evaluateJavaScript(#"""
            document.getElementById('vigil-instagram-friends-empty').dataset.vigilState === 'refreshing'
              && [...document.querySelectorAll('#feed > :is(article, [role="article"])')]
                .every(post => getComputedStyle(post).display === 'none')
            """#) as? Bool
        XCTAssertEqual(settled, true)
        let canRetry = try await webView.evaluateJavaScript(#"""
            window.__vigilRestoreFriendsFeedAfterRefreshFailure();
            document.getElementById('vigil-instagram-friends-empty').dataset.vigilState === 'empty'
            """#) as? Bool
        XCTAssertEqual(canRetry, true, "A failed refresh should leave the feed ready for another pull")
        let fallback = try await webView.callAsyncJavaScript(#"""
            const result = window.__vigilRecoverEmptyFriendsFeed();
            const duplicate = await window.__vigilRecoverEmptyFriendsFeed();
            const handled = await result;
            const saved = JSON.parse(localStorage.getItem('vigil.instagram.mutual-friendships.v1:100'));
            return [!handled, duplicate, !saved.other, saved.unrelated?.mutual === false,
              document.getElementById('vigil-instagram-friends-empty').dataset.vigilState === 'empty',
              getComputedStyle(document.querySelector('#feed article')).display === 'none'];
            """#, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
        XCTAssertEqual(fallback, [true, true, true, true, true, true],
                       "An empty retry requests one origin reload and rechecks relevant denials while keeping posts concealed")
        _ = try await webView.evaluateJavaScript(#"""
            window.__vigilResetFriendsFeedForRefresh();
            document.getElementById('feed').insertAdjacentHTML('beforeend', '<div id="friend-post" role="article"><a href="/friend/">friend</a>Allowed post</div>');
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let replacement = try await webView.evaluateJavaScript(#"""
            (() => {
              const post = document.getElementById('friend-post');
              const frame = post.getBoundingClientRect();
              const placeholder = window.placeholderFrame;
              return getComputedStyle(post).display !== 'none'
                && Math.abs(frame.top - placeholder.top) < 2
                && Math.abs(frame.left - placeholder.left) < 2
                && Math.abs(frame.width - placeholder.width) < 2
                && !document.getElementById('vigil-instagram-friends-empty');
            })()
            """#) as? Bool
        XCTAssertEqual(replacement, true, "The first verified post takes the placeholder's slot")
        let populatedPull = try await webView.callAsyncJavaScript("return await window.__vigilRecoverEmptyFriendsFeed();",
            arguments: [:], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(populatedPull, false, "Pulling a populated Home still fetches the latest feed")

        _ = try await webView.evaluateJavaScript(#"""
            window.recycledPostExposed = false;
            const post = document.getElementById('friend-post');
            post.querySelector('a').setAttribute('href', '/other/');
            post.querySelector('a').textContent = 'other';
            requestAnimationFrame(() => {
              window.recycledPostExposed = getComputedStyle(post).display !== 'none';
              window.recycledPostSampled = true;
            });
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let recycled = try await webView.evaluateJavaScript(#"""
            ({ sampled: window.recycledPostSampled === true, exposed: window.recycledPostExposed })
            """#) as? [String: Bool]
        XCTAssertEqual(recycled?["sampled"], true)
        XCTAssertEqual(recycled?["exposed"], false, "Recycled verified cards must lose old permissions before the next frame")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramStoryAdvanceSkipsFilteredAccountsInsteadOfClosingViewer() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Filtered story sequence loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><script>
              window.cachedStoryPushState = history.pushState;
              window.fetch = async input => {
                const url = new URL(input, location.href);
                const username = url.searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following: true, followed_by: username.startsWith('friend') } };
                return { ok: true, json: async () => ({ user, data: { user } }) };
              };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
            <main><div role="list" style="overflow-x:auto;width:300px;display:flex">
              <button aria-label="Your story"><img alt="viewer's profile picture"></button>
              <a href="/stories/friendone/1/"><img alt="friendone's profile picture"></a>
              <a href="/stories/other/1/"><img alt="other's profile picture"></a>
              <a href="/stories/friendtwo/1/"><img alt="friendtwo's profile picture"></a>
            </div></main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 250_000_000)
        let probe = StoryAdvanceNavigationProbe()
        webView.navigationDelegate = probe
        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({}, '', '/stories/friendone/1/');
            document.querySelector('main').innerHTML = '<button id="next" aria-label="Next">Next</button>';
            document.getElementById('next').onclick = () => history.pushState({}, '', '/stories/friendone/2/');
            document.getElementById('next').click();
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let sameCreator = try await webView.evaluateJavaScript(#"""
            ({ path: location.pathname, visible: getComputedStyle(document.body).visibility !== 'hidden' })
            """#) as? [String: Any]
        XCTAssertEqual(sameCreator?["path"] as? String, "/stories/friendone/2/")
        XCTAssertEqual(sameCreator?["visible"] as? Bool, true)
        XCTAssertTrue(probe.paths.isEmpty)
        let advanced = try await webView.evaluateJavaScript(#"""
            (() => {
              const next = document.getElementById('next');
              next.onclick = () => {
                if (location.pathname.startsWith('/stories/friendone/')) {
                  window.cachedStoryPushState.call(history, {}, '', '/stories/other/1/');
                  window.deniedHidden = getComputedStyle(document.body).visibility === 'hidden';
                } else history.pushState({}, '', '/stories/friendtwo/1/');
              };
              next.click();
              return true;
            })()
            """#) as? Bool
        XCTAssertEqual(advanced, true)
        try await Task.sleep(nanoseconds: 250_000_000)
        let forward = try await webView.evaluateJavaScript(
            "({path: location.pathname, deniedHidden})"
        ) as? [String: Any]
        XCTAssertEqual(forward?["path"] as? String, "/stories/friendtwo/1/")
        XCTAssertEqual(forward?["deniedHidden"] as? Bool, true, "Cached History must conceal the rejected creator before paint")
        XCTAssertTrue(probe.paths.isEmpty)

        _ = try await webView.evaluateJavaScript(#"""
            (() => {
              const previous = document.createElement('button');
              previous.setAttribute('aria-label', 'Previous story');
              previous.textContent = 'Previous';
              previous.onclick = () => history.pushState({}, '', '/stories/friendone/3/');
              document.querySelector('main').appendChild(previous);
              history.pushState({}, '', '/stories/other/2/');
              return true;
            })()
            """#)
        try await Task.sleep(nanoseconds: 250_000_000)
        let backward = try await webView.evaluateJavaScript("location.pathname") as? String
        XCTAssertEqual(backward, "/stories/friendone/3/")
        XCTAssertTrue(probe.paths.isEmpty)

        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('next').onclick = () => {
              history.pushState({}, '', '/');
              document.querySelector('main').insertAdjacentHTML('beforeend',
                '<a id="mounted" href="/stories/friendtwo/42/">Friend Story</a>');
              document.getElementById('mounted').onclick = (event) => {
                event.preventDefault();
                history.pushState({}, '', '/stories/friendtwo/42/');
              };
            };
            document.getElementById('next').click();
            true;
            """#)
        try await Task.sleep(nanoseconds: 800_000_000)
        let continued = try await webView.evaluateJavaScript("location.pathname") as? String
        XCTAssertEqual(continued, "/stories/friendtwo/42/")
        XCTAssertTrue(probe.paths.isEmpty, "A Home continuation must use Instagram's exact mounted Story")
        let beforeClose = probe.paths.count
        _ = try await webView.evaluateJavaScript(#"""
            const close = document.createElement('button');
            close.setAttribute('aria-label', 'Close');
            close.onclick = () => history.pushState({}, '', '/');
            document.body.appendChild(close);
            close.click();
            true;
            """#)
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(probe.paths.count, beforeClose, "Explicit Close must stay on Home")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramNativeStoryControlsKeepAppearanceProfileAndActivation() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Native Instagram story controls loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>
              #rail { width:300px;overflow-x:auto; }
              #track { width:1600px;display:flex;position:relative; }
              .slot { width:108px;flex:0 0 108px;position:absolute; }
              .portrait { width:88px;height:88px;border-radius:50%;border:3px solid magenta; }
              .decoration { width:8px;height:8px; }
              .native { font:15px sans-serif;background:transparent;border:0;padding:4px; }
            </style><script>
              window.fetch = async input => {
                const username = new URL(input, location.href).searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following:true, followed_by:username === 'friend' } };
                return { ok:true,json:async()=>({user,data:{user}}) };
              };
              window.nativeStoryOpens = 0;
              window.nativeProfileOpens = 0;
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
              <div id="rail"><div id="track" role="list">
                <div class="slot" id="profile-slot"><a class="native" id="profile" href="/viewer/" aria-label="Your profile"><img class="portrait" alt="viewer's profile picture"><span>viewer</span></a></div>
                <div class="slot" id="friend-slot" style="transform:translateX(216px)"><button class="native" id="friend" aria-label="friend's story"><img class="decoration" alt=""><img class="portrait" alt="friend's profile picture"><span>friend</span></button></div>
                <div class="slot" id="other-slot" style="transform:translateX(324px)"><button class="native" aria-label="other's story"><img class="portrait" alt="other's profile picture"></button></div>
                <div style="width:1300px" id="spacer"></div>
              </div></div>
            </main><script>
              window.originalFriend = document.getElementById('friend');
              window.originalProfile = document.getElementById('profile');
              window.avatarAppearance = () => {
                const image = document.querySelector('#friend .portrait');
                const style = getComputedStyle(image);
                return [style.width,style.height,style.borderRadius,style.borderColor,
                  getComputedStyle(originalFriend).fontSize].join('|');
              };
              window.originalAppearance = avatarAppearance();
              originalFriend.addEventListener('click', () => {
                nativeStoryOpens++;
                history.pushState({}, '', '/stories/friend/321/');
              });
              originalProfile.addEventListener('click', event => {
                event.preventDefault();
                nativeProfileOpens++;
                history.pushState({}, '', '/viewer/');
              });
            </script></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 300_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (() => {
              const rail = document.getElementById('rail');
              rail.scrollLeft = 99999;
              return {
                sameFriend: originalFriend === document.getElementById('friend'),
                sameProfile: originalProfile === document.getElementById('profile'),
                sameAppearance: avatarAppearance() === originalAppearance,
                ringUnclipped: getComputedStyle(document.getElementById('friend-slot')).overflow === 'visible',
                ownVisible: originalProfile.getBoundingClientRect().width > 0,
                friendVisible: originalFriend.getBoundingClientRect().width > 0,
                otherHidden: document.getElementById('other-slot').getBoundingClientRect().width === 0,
                generatedRows: document.querySelectorAll('#vigil-instagram-stable-stories').length,
                portraits: document.querySelectorAll('#track .portrait').length,
                scroll: rail.scrollLeft
              };
            })()
            """#) as? [String: Any]
        for key in ["sameFriend", "sameProfile", "sameAppearance", "ringUnclipped", "ownVisible", "friendVisible", "otherHidden"] {
            XCTAssertEqual(state?[key] as? Bool, true, key)
        }
        XCTAssertEqual(state?["generatedRows"] as? Int, 0, "Never replace Instagram's native row")
        XCTAssertEqual(state?["portraits"] as? Int, 3, "Keep original images, including decorative assets, in their native controls")
        XCTAssertEqual(state?["scroll"] as? Double, 0, "Filtered slots and spacers must not add blank space")

        let probe = StoryAdvanceNavigationProbe()
        webView.navigationDelegate = probe
        _ = try await webView.evaluateJavaScript("originalFriend.click();")
        try await Task.sleep(nanoseconds: 150_000_000)
        let activation = try await webView.evaluateJavaScript("({count:nativeStoryOpens,path:location.pathname})") as? [String: Any]
        XCTAssertEqual(activation?["count"] as? Int, 1)
        XCTAssertEqual(activation?["path"] as? String, "/stories/friend/321/")
        XCTAssertTrue(probe.paths.isEmpty, "Opening a story must retain Instagram's native SPA handler, not force a new document")

        _ = try await webView.evaluateJavaScript(#"""
            history.replaceState({}, '', '/');
            document.getElementById('friend-slot').remove();
            document.getElementById('other-slot').remove();
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let ownOnly = try await webView.evaluateJavaScript(#"""
            ({visible:originalProfile.getBoundingClientRect().width > 0,
              label:originalProfile.textContent, scroll:document.getElementById('rail').scrollLeft})
            """#) as? [String: Any]
        XCTAssertEqual(ownOnly?["visible"] as? Bool, true, "Your profile stays visible with no friend stories")
        XCTAssertEqual(ownOnly?["label"] as? String, "viewer")
        XCTAssertEqual(ownOnly?["scroll"] as? Double, 0)
        _ = try await webView.evaluateJavaScript("originalProfile.click();")
        let profileActivation = try await webView.evaluateJavaScript("({count:nativeProfileOpens,path:location.pathname})") as? [String: Any]
        XCTAssertEqual(profileActivation?["count"] as? Int, 1)
        XCTAssertEqual(profileActivation?["path"] as? String, "/viewer/")
        XCTAssertTrue(probe.paths.isEmpty)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramStorySkipUsesNativeRouterAndConcealsDepartingAuthor() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
            for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
            audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.script(
            for: .instagram, audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Native Story skip loaded")
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer { fixtureWindow.isHidden = true }
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><script>
            const key = 'vigil.instagram.mutual-friendships.v1:session';
            sessionStorage.setItem(key, JSON.stringify({friendone:{mutual:true,checkedAt:Date.now()},
              friendtwo:{mutual:true,checkedAt:Date.now()},other:{mutual:false,checkedAt:Date.now()}}));
            sessionStorage.setItem(key+':story-order', JSON.stringify({viewer:'viewer',
              order:['friendone','other','friendtwo'],active:'friendone',savedAt:Date.now()}));
            window.fetch = async () => ({ok:true,json:async()=>({user:{username:'viewer'}})});
          </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
          <div id="viewer" role="dialog"><a id="author" href="/friendone/"><img id="portrait" alt="friendone's profile picture"></a>
            <img id="media" style="width:390px;height:650px" alt="Story">
            <button id="next" aria-label="Next">Next</button>
          </div><script>
            window.advances=0;window.leaks=0;
            const hidden = () => getComputedStyle(document.body).visibility==='hidden'
              || getComputedStyle(document.getElementById('media')).visibility==='hidden';
            document.getElementById('next').onclick=()=>{
              advances++;
              if(advances===1){
                document.getElementById('author').href='/other/';
                document.getElementById('portrait').alt="other's profile picture";
                history.pushState({},'', '/stories/other/1/');
                window.deniedHidden=hidden();
              }else{
                history.pushState({},'', '/stories/friendtwo/1/');
                requestAnimationFrame(()=>{window.staleHidden=hidden();});
                setTimeout(()=>{
                  document.getElementById('author').href='/friendtwo/';
                  document.getElementById('portrait').alt="friendtwo's profile picture";
                },120);
              }
            };
            const sample=()=>{if(document.getElementById('author').getAttribute('href')==='/other/'&&!hidden())leaks++;
              requestAnimationFrame(sample);};requestAnimationFrame(sample);
          </script></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/stories/friendone/1/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 150_000_000)
        let probe = StoryAdvanceNavigationProbe()
        webView.navigationDelegate = probe
        _ = try await webView.evaluateJavaScript(#"""
            document.body.insertAdjacentHTML('beforeend','<section id="preload"><video style="width:390px;height:650px;visibility:visible"></video></section>');
            """#)
        try await Task.sleep(for: .milliseconds(40))
        let unlabelled = try await webView.evaluateJavaScript(#"""
            getComputedStyle(document.querySelector('#preload video')).opacity==='0'
              && getComputedStyle(document.getElementById('media')).visibility!=='hidden'
            """#) as? Bool
        XCTAssertEqual(unlabelled, true, "A verified URL cannot reveal an adjacent headerless Story")
        _ = try await webView.evaluateJavaScript("document.getElementById('next').click(); true;")
        try await Task.sleep(nanoseconds: 800_000_000)
        let state = try await webView.evaluateJavaScript("({path:location.pathname,advances,leaks,deniedHidden,staleHidden,visible:getComputedStyle(document.getElementById('media')).visibility!=='hidden'})") as? [String: Any]
        XCTAssertEqual(state?["path"] as? String, "/stories/friendtwo/1/")
        XCTAssertEqual(state?["advances"] as? Int, 2)
        XCTAssertEqual(state?["leaks"] as? Int, 0)
        XCTAssertEqual(state?["deniedHidden"] as? Bool, true)
        XCTAssertEqual(state?["staleHidden"] as? Bool, true)
        XCTAssertEqual(state?["visible"] as? Bool, true)
        XCTAssertTrue(probe.paths.isEmpty, "Skipping must retain the SPA viewer without loading a new document")
        _ = try await webView.evaluateJavaScript(#"""
            const viewer = document.getElementById('viewer');
            document.getElementById('next').remove();
            const close = document.createElement('button');
            close.innerHTML = '<svg aria-label="Close"></svg>';
            close.onclick = () => {
              history.pushState({}, '', '/');
              viewer.removeAttribute('role');
              viewer.innerHTML = '<article id="home-friend"><header><a href="/friendtwo/">friendtwo</a></header>Friend</article><article id="home-other"><header><a href="/other/">other</a></header>Other</article>';
            };
            viewer.appendChild(close);
            // Autoplay from the final allowed Story enters a denied author.
            history.pushState({}, '', '/stories/other/2/');
            true;
            """#)
        try await Task.sleep(nanoseconds: 250_000_000)
        let home = try await webView.evaluateJavaScript(#"""
            (() => {
              const friend = document.getElementById('home-friend');
              const other = document.getElementById('home-other');
              return { onHome: location.pathname === '/',
                friend: !!friend && getComputedStyle(friend).visibility !== 'hidden',
                other: !!other && getComputedStyle(other).display === 'none' };
            })()
            """#) as? [String: Bool]
        XCTAssertEqual(home?["onHome"], true)
        XCTAssertTrue(probe.paths.isEmpty, "Ending the allowed queue must close via Instagram's router")
        XCTAssertEqual(home?["friend"], true)
        XCTAssertEqual(home?["other"], true, "A reused viewer must resume Home filtering without exposing non-friends")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramRecycledPostCannotBorrowCaptionFriendship() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.script(for: .instagram,
            audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Recycled author loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><script>
            window.fetch=async input=>{const url=new URL(input,location.href);
              const username=url.searchParams.get('query')||url.searchParams.get('username')||'viewer';
              const user={username,friendship_status:{following:true,followed_by:username==='friend'}};
              return {ok:true,json:async()=>({user,users:[{user}],data:{user}})};};
          </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div id="stream"><article id="post"><header><a id="author" href="/friend/">friend</a></header>
              <img alt="Post"><p>With <a href="/friend/">friend</a></p></article></div>
          </main></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = try await webView.evaluateJavaScript("document.getElementById('author').href='/other/';document.getElementById('author').textContent='other';")
        try await Task.sleep(nanoseconds: 50_000_000)
        let refreshing = try await webView.evaluateJavaScript("getComputedStyle(document.getElementById('post')).visibility==='hidden'") as? Bool
        XCTAssertEqual(refreshing, true, "Recycled content stays concealed while its new author is checked")
        try await Task.sleep(nanoseconds: 300_000_000)
        let denied = try await webView.evaluateJavaScript("document.getElementById('post').dataset.vigilInstagramHomeRelationship") as? String
        XCTAssertEqual(denied, "other", "The caption's old friend must not authorize the new author")
        _ = try await webView.evaluateJavaScript("history.pushState({},'', '/stories/friend/1/');document.getElementById('stream').innerHTML='<div id=leak>Non-friend recycled media</div>';")
        try await Task.sleep(nanoseconds: 50_000_000)
        let retained = try await webView.evaluateJavaScript("getComputedStyle(document.getElementById('stream')).display==='none'") as? Bool
        XCTAssertEqual(retained, true, "Retained Home regions stay closed even without article semantics")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramSharedPostVideoContainsAnonymousCardsAndRemuting() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
            for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
            audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DOMAdapters.installedFrameSafetyScript(
            for: .instagram, audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Shared post video loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0}#stack{height:700px;overflow-y:scroll}.card,video{height:700px;width:390px;display:block}
          </style></head><body><main id="stack">
            <div class="card"><video id="shared" muted src="https://www.instagram.com/fixture-one.mp4"></video></div>
            <div class="card" id="recommendation"><video src="https://www.instagram.com/fixture-two.mp4"></video><p id="caption">Recommended content</p></div>
            <div class="card"><img id="recommended-photo" style="width:390px;height:700px" alt="Recommended photo"></div>
          </main></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/p/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let state = try await webView.evaluateJavaScript(#"""
          (()=>{const shared=document.getElementById('shared');shared.muted=true;
            shared.dispatchEvent(new Event('volumechange'));
            const move=new PointerEvent('pointermove',{bubbles:true,cancelable:true,clientX:100,clientY:100});
            shared.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,clientX:100,clientY:300}));shared.dispatchEvent(move);
            history.pushState({},'', '/p/Recommended456/');
            return {muted:shared.muted,blocked:move.defaultPrevented,path:location.pathname,
              captionHidden:getComputedStyle(document.getElementById('caption')).visibility==='hidden',
              photoHidden:getComputedStyle(document.getElementById('recommended-photo')).visibility==='hidden'};})()
          """#) as? [String: Any]
        XCTAssertEqual(state?["muted"] as? Bool, false, "Delayed framework muting must respect the audio preference")
        XCTAssertEqual(state?["blocked"] as? Bool, true)
        XCTAssertEqual(state?["path"] as? String, "/p/Shared123/")
        XCTAssertEqual(state?["captionHidden"] as? Bool, true)
        XCTAssertEqual(state?["photoHidden"] as? Bool, true)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramSharedReelDirectModalCannotScrollIntoRecommendations() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
            for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
            audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Shared Direct modal loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><a id="share" href="/reel/Shared123/">Shared Reel</a><script>
            document.getElementById('share').onclick=event=>{event.preventDefault();
              document.body.insertAdjacentHTML('beforeend','<div id="modal" role="dialog" style="height:700px;overflow-y:auto"><div><video style="width:390px;height:700px" src="https://www.instagram.com/one.mp4"></video></div><div><video style="width:390px;height:700px" src="https://www.instagram.com/two.mp4"></video></div></div>');};
          </script></body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/direct/t/123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await webView.evaluateJavaScript("document.getElementById('share').click()")
        try await Task.sleep(nanoseconds: 100_000_000)
        let state = try await webView.evaluateJavaScript(#"""
          (()=>{const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});
            document.querySelector('#modal video').dispatchEvent(wheel);
            const blocked=wheel.defaultPrevented;document.getElementById('modal').remove();
            return {blocked,path:location.pathname};})()
          """#) as? [String: Any]
        XCTAssertEqual(state?["blocked"] as? Bool, true)
        XCTAssertEqual(state?["path"] as? String, "/direct/t/123/")
        // During initial hydration the viewer may remount for up to 1.5 seconds.
        try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('share').removeAttribute('href');document.getElementById('share').click();true;")
        try await Task.sleep(nanoseconds: 100_000_000)
        let anonymous = try await webView.evaluateJavaScript(#"""
            (() => { const wheel = new WheelEvent('wheel', {bubbles:true,cancelable:true,deltaY:100});
              document.querySelector('#modal video').dispatchEvent(wheel);return wheel.defaultPrevented; })()
            """#) as? Bool
        XCTAssertEqual(anonymous, true, "A button-only Direct preview must have the same single-item guard")
        _ = try await webView.evaluateJavaScript("document.getElementById('modal').hidden=true")
        try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
        let hiddenModalReset = try await webView.evaluateJavaScript(#"""
            (()=>{const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});
            document.body.dispatchEvent(wheel);return !wheel.defaultPrevented&&!document.documentElement.hasAttribute('data-vigil-single-reel');})()
            """#) as? Bool
        XCTAssertEqual(hiddenModalReset, true, "A retained hidden modal must release message scrolling")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramSharedReelPosterRefreshAndRetainedPortal() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.instagramSingleReelGuard,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Shared reel portal loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0} video,img{display:block;width:390px;height:700px}#portal{position:fixed;inset:0}
          </style></head><body>
            <main><article id="message"><a href="/reel/Shared123/"><img src="/preview.svg"></a></article></main>
            <div id="portal"><div role="dialog"><article id="selected"><a href="/reel/Shared123/">
              <video id="opened" src="/original.mp4"></video></a><img id="poster" src="/poster.svg"></article>
              <article><video id="suggested" src="/suggested.mp4"></video></article>
            </div></div>
          </body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await webView.evaluateJavaScript("document.getElementById('poster').src='/sharper-poster.svg'; true;")
        try await Task.sleep(nanoseconds: 50_000_000)
        let visible = try await webView.evaluateJavaScript(#"""
          ({selected:getComputedStyle(document.getElementById('opened')).visibility,
            suggested:getComputedStyle(document.getElementById('suggested')).visibility,
            message:getComputedStyle(document.getElementById('message')).visibility})
          """#) as? [String: String]
        XCTAssertEqual(visible?["selected"], "visible", "Poster hydration cannot hide the unchanged reel")
        XCTAssertEqual(visible?["suggested"], "visible", "Containment must not classify Reel player sources")
        XCTAssertEqual(visible?["message"], "visible", "The underlying thread is outside the viewer's classifications")
        _ = try await webView.evaluateJavaScript(#"""
          document.getElementById('portal').style.display='none';history.pushState({},'', '/direct/t/123/');true;
          """#)
        try await Task.sleep(nanoseconds: 50_000_000)
        let closed = try await webView.evaluateJavaScript(#"""
          !document.documentElement.hasAttribute('data-vigil-single-reel')
            && !document.querySelector('[data-vigil-single-reel-card]')
            && getComputedStyle(document.getElementById('message')).visibility==='visible'
          """#) as? Bool
        XCTAssertEqual(closed, true, "Hiding a retained portal must release the thread")
        _ = try await webView.evaluateJavaScript("document.getElementById('portal').style.display='';true;")
        try await Task.sleep(nanoseconds: 50_000_000)
        let reopened = try await webView.evaluateJavaScript(#"""
          getComputedStyle(document.getElementById('opened')).visibility==='visible'
            && getComputedStyle(document.getElementById('suggested')).visibility==='visible'
          """#) as? Bool
        XCTAssertEqual(reopened, true, "Reopening the same share retains single-item containment")
        webView.navigationDelegate = nil
    }

    static let instagramChatMediaRoundtripHTML = #"""
    <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
    <style>
    body{margin:0;background:#111;color:white}#thread{height:844px;overflow:auto}
    article{height:220px;position:relative}article video{width:300px;height:180px;display:block}
    .reel-poster{position:absolute;inset:0;width:300px;height:180px;display:block}
    #photo{display:block;width:240px;height:180px}#viewer{position:fixed;inset:0;background:#111;z-index:5}
    #viewer img{display:block;width:390px;height:600px}#viewer article{height:650px}
    </style><script>
    window.fetch=async()=>({ok:true,json:async()=>({user:{username:'viewer',friendship_status:{following:false,followed_by:false}}})});
    window.fixtureFailures=[];window.fixtureReady=false;window.fixtureMode='route-first';
    const photoSource='data:image/svg+xml,%3Csvg xmlns="http://www.w3.org/2000/svg" width="390" height="600"%3E%3Crect width="390" height="600" fill="purple"/%3E%3C/svg%3E';
    const fixtureReels=()=>[...document.querySelectorAll('#thread video')];
    const fixtureAudit=phase=>{
      if(!window.fixtureReady)return;
      for(const video of document.querySelectorAll('#thread video,#thread img')){
        const css=getComputedStyle(video),box=video.getBoundingClientRect();
        if(video.paused||css.visibility!=='visible'||css.display==='none'||box.width<1||box.height<1)
          fixtureFailures.push({phase,id:video.id,path:location.pathname,paused:video.paused,visibility:css.visibility,display:css.display});
      }
    };
    window.fixtureStart=async()=>{
      try { await Promise.all(fixtureReels().map(video=>video.play())); }
      catch(error){fixtureFailures.push({phase:'start playback',error:String(error)});return;}
      fixtureReels().forEach(video=>video.addEventListener('pause',()=>fixtureAudit('pause event')));
      window.fixtureReady=true;fixtureAudit('started');
      const auditFrame=()=>{fixtureAudit('animation frame');requestAnimationFrame(auditFrame);};
      requestAnimationFrame(auditFrame);
    };
    window.fixtureDecodedFrames=()=>fixtureReels().every(video=>{
      if(video.paused||video.readyState<2||video.videoWidth!==64||video.currentTime<=0)return false;
      const canvas=document.createElement('canvas');canvas.width=1;canvas.height=1;
      const context=canvas.getContext('2d');context.drawImage(video,0,0,1,1);
      const pixel=context.getImageData(0,0,1,1).data;
      return pixel[0]<60&&pixel[1]>50&&pixel[2]>180;
    });
    window.fixtureOpen=()=>{
      window.fixtureReturnPath=location.pathname;
      const mount=()=>{
        const viewer=document.createElement('div');viewer.id='viewer';viewer.setAttribute('role','dialog');
        viewer.innerHTML='<article id="selected-photo"><a href="/p/Photo123/"><img id="opened-photo"></a></article>'
          +'<article id="suggested-photo"><a href="/p/Other456/"><img></a></article><button id="close-photo">Back</button>';
        viewer.querySelectorAll('img').forEach(image=>image.src=photoSource);
        document.body.append(viewer);fixtureAudit('photo mounted');
        document.getElementById('close-photo').onclick=()=>{
          if(fixtureMode==='same-url'){viewer.remove();fixtureAudit('photo removed');return;}
          if(fixtureMode==='portal-first'){history.pushState({},'',fixtureReturnPath);viewer.remove();fixtureAudit('route closed first');return;}
          viewer.remove();fixtureAudit('viewer removed before history');
          if(fixtureMode==='chat-switch'){fixtureReturnPath='/direct/t/other/';history.pushState({},'',fixtureReturnPath);fixtureAudit('switched chats');return;}
          setTimeout(()=>{history.pushState({},'',fixtureReturnPath);fixtureAudit('history closed');},80);
        };
      };
      if(fixtureMode==='same-url'){mount();return;}
      if(fixtureMode==='portal-first'){mount();history.pushState({},'','/p/Photo123/');fixtureAudit('route after mount');return;}
      history.pushState({},'','/p/Photo123/');fixtureAudit('route before mount');
      setTimeout(mount,80);
    };
    </script></head><body>
    <main id="thread" role="dialog">
      <article id="reel-message-one"><a href="/reel/ReelOne/"><video id="reel-one" muted loop playsinline src="VIGIL_TEST_VIDEO"></video><img class="reel-poster" id="poster-one"></a></article>
      <a id="photo-link" href="/p/Photo123/" onclick="event.preventDefault();fixtureOpen()"><img id="photo"></a>
      <article id="reel-message-two"><a href="/reel/ReelTwo/"><video id="reel-two" muted loop playsinline src="VIGIL_TEST_VIDEO"></video><img class="reel-poster" id="poster-two"></a></article>
    </main><script>document.querySelectorAll('#thread img').forEach(image=>image.src=photoSource);</script>
    </body></html>
    """#

    @MainActor
    func testInstagramPhotoRoundtripsPreserveDecodedChatReels() async throws {
        let video = try await makeReferenceSearchPlayableVideo(color: true)
        let html = Self.instagramChatMediaRoundtripHTML.replacingOccurrences(of: "VIGIL_TEST_VIDEO", with: video)
        for audio in [true, false] {
            for dialog in [true, false] {
                for mode in ["route-first", "portal-first", "same-url", "chat-switch"] {
                    let controller = WKUserContentController()
                    controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
                        for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                        audioEnabled: audio, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
                    controller.addUserScript(WKUserScript(source: DOMAdapters.script(for: .instagram,
                        audioEnabled: audio, contentSafetyEnabled: false), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                    let configuration = WKWebViewConfiguration()
                    configuration.userContentController = controller
                    configuration.mediaTypesRequiringUserActionForPlayback = []
                    configuration.allowsInlineMediaPlayback = true
                    let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
                    let window = UIWindow(frame: page.frame)
                    window.rootViewController = UIViewController()
                    window.rootViewController?.view.addSubview(page)
                    window.isHidden = false
                    defer { window.isHidden = true; page.navigationDelegate = nil }
                    let loaded = expectation(description: "Real chat media loaded: \(mode), audio=\(audio), dialog=\(dialog)")
                    let delegate = FixtureNavigationDelegate { loaded.fulfill() }
                    page.navigationDelegate = delegate
                    page.loadHTMLString(html, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
                    await fulfillment(of: [loaded], timeout: 5)
                    _ = try await page.evaluateJavaScript("""
                        \(dialog ? "" : "document.getElementById('thread').removeAttribute('role');")
                        \(mode == "same-url" ? "document.getElementById('photo-link').removeAttribute('href');" : "")
                        fixtureMode='\(mode)';void fixtureStart();true;
                        """)
                    try await waitForJavaScriptCondition("fixtureReady&&fixtureDecodedFrames()", in: page)
                    for _ in 0..<3 {
                        _ = try await page.evaluateJavaScript("document.getElementById('photo-link').click()")
                        try await waitForJavaScriptCondition("!!document.getElementById('opened-photo')", in: page)
                        try await waitForJavaScriptCondition("""
                            getComputedStyle(document.getElementById('opened-photo')).visibility==='visible'
                              &&getComputedStyle(document.getElementById('suggested-photo')).visibility==='hidden'
                            """, in: page)
                        let failures = try await page.evaluateJavaScript("JSON.stringify(fixtureFailures)") as? String
                        XCTAssertEqual(failures, "[]", "Opening the photo must never hide or pause chat Reels")
                        _ = try await page.evaluateJavaScript("document.getElementById('close-photo').click()")
                        try await waitForJavaScriptCondition("""
                            !document.getElementById('viewer')&&location.pathname===fixtureReturnPath
                              &&!document.documentElement.hasAttribute('data-vigil-single-reel')
                            """, in: page)
                        try await waitForJavaScriptCondition("fixtureDecodedFrames()", in: page)
                        _ = try await page.evaluateJavaScript("window.fixtureTimes=fixtureReels().map(video=>video.currentTime);true;")
                        try await Task.sleep(nanoseconds: 100_000_000)
                        try await waitForJavaScriptCondition("fixtureReels().every((video,index)=>video.currentTime!==fixtureTimes[index])", in: page)
                        let closedFailures = try await page.evaluateJavaScript("JSON.stringify(fixtureFailures)") as? String
                        XCTAssertEqual(closedFailures, "[]", "Closing a photo preserves real Reel frames and playback without reload")
                    }
                }
            }
        }
    }

    @MainActor
    func testInstagramMessagePhotoDismissalAndChatNavigationReleaseMedia() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.instagramSingleReelGuard,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Message photo lifecycle loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0}img,video{display:block;width:300px;height:240px}
            #viewer{position:fixed;inset:0;background:black}#opened{width:390px;height:600px}
          </style></head><body>
            <main id="thread" role="dialog"><button id="preview"><img src="/preview.svg"></button>
              <article id="chat"><video id="chat-video" src="/chat.mp4"></video><span>A message</span></article>
            </main><script>
              document.getElementById('preview').onclick=()=>{
                const viewer=document.createElement('div');viewer.id='viewer';viewer.setAttribute('role','dialog');
                viewer.innerHTML='<article id="selected"><img id="opened" src="/photo.svg"></article>'
                  +'<article id="suggestion"><img src="/other.svg"></article>';
                document.body.append(viewer);
              };
            </script>
          </body></html>
          """#, baseURL: URL(string: "https://www.instagram.com/direct/t/123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        defer { webView.navigationDelegate = nil }
        _ = try await webView.evaluateJavaScript("document.getElementById('preview').click()")
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilSingleReelKind==='p'", in: webView)
        let opened = try await webView.evaluateJavaScript(#"""
          ({photo:getComputedStyle(document.getElementById('opened')).visibility,
            chat:getComputedStyle(document.getElementById('chat-video')).visibility,
            other:getComputedStyle(document.getElementById('suggestion')).visibility})
          """#) as? [String: String]
        XCTAssertEqual(opened, ["photo": "visible", "chat": "visible", "other": "hidden"])
        _ = try await webView.evaluateJavaScript("document.getElementById('thread').append(document.getElementById('suggestion'))")
        try await waitForJavaScriptCondition("!document.getElementById('suggestion').hasAttribute('data-vigil-single-reel-card')", in: webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('viewer').style.transform='translateX(110vw)'")
        try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
          document.getElementById('viewer').remove();document.getElementById('suggestion').remove();
          document.getElementById('preview').click();true;
          """#)
        try await waitForJavaScriptCondition("document.documentElement.dataset.vigilSingleReelKind==='p'", in: webView)
        _ = try await webView.evaluateJavaScript("history.pushState({},'', '/direct/t/456/')")
        let closed = try await webView.evaluateJavaScript(#"""
          !document.documentElement.hasAttribute('data-vigil-single-reel')
            && !document.querySelector('[data-vigil-single-reel-card], [data-vigil-single-reel-media], [data-vigil-single-reel-scroll], [data-vigil-single-reel-scope]')
            && getComputedStyle(document.getElementById('chat-video')).visibility==='visible'
          """#) as? Bool
        XCTAssertEqual(closed, true, "Chat changes release retained photo portals and every classification")
    }

    @MainActor
    func testInstagramRightStoryTouchActivatesNativeNextExactlyOnce() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "Story touch fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>
              body { margin:0; } #media, #background-media { width:390px;height:700px;display:block; }
              #viewer { position:fixed;inset:0;background:black; }
              #background-next { position:absolute;left:340px;top:300px;width:45px;height:60px; }
              #next { position:absolute;left:340px;top:300px;width:45px;height:60px; }
              #reply { position:absolute;left:250px;top:500px;width:120px;height:40px; }
            </style><script>
              sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session', JSON.stringify({friend: {mutual:true,checkedAt:Date.now()}}));
              window.fetch = async () => ({ok:true,json:async()=>({user:{username:'viewer'}})});
              window.nextCount = 0;
              window.sendTouch = (type, x=300, y=350, target=document.getElementById('media')) => target.dispatchEvent(new PointerEvent(type, {
                bubbles:true,cancelable:true,pointerId:7,pointerType:'touch',isPrimary:true,clientX:x,clientY:y
              }));
            </script></head><body><main>
              <img id="background-media" alt="Background post" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">
              <button id="background-next" aria-label="Next" onclick="window.backgroundAdvances=(window.backgroundAdvances||0)+1">Next post</button>
            </main><div id="viewer" role="dialog">
              <header><a href="/friend/">friend</a></header>
              <img id="media" alt="Story" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">
              <button id="next" aria-label="Next" onclick="window.nextCount++;window.nextX=event.clientX;if(window.advanceOnlyMedia){document.getElementById('media').src='data:image/gif;base64,R0lGODlhAQABAAAAACw=#'+nextCount;}else{history.replaceState({},'', '/stories/friend/' + (nextCount+1) + '/');}">Next</button>
              <button id="reply">Reply</button>
            </div></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/stories/friend/1/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 150_000_000)
        _ = try await webView.evaluateJavaScript(#"""
            sendTouch('pointerdown'); sendTouch('pointerup');
            document.getElementById('media').dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true,clientX:300,clientY:350}));
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let first = try await webView.evaluateJavaScript("({count:nextCount, x:nextX})") as? [String: Double]
        XCTAssertEqual(first?["count"], 1)
        XCTAssertGreaterThan(first?["x"] ?? 0, 195, "The native Next receives real right-side coordinates, not synthetic (0,0)")
        _ = try await webView.evaluateJavaScript(#"""
            sendTouch('pointerdown',50); sendTouch('pointerup',50);
            sendTouch('pointerdown',300,520,document.getElementById('reply'));
            sendTouch('pointerup',300,520,document.getElementById('reply'));
            sendTouch('pointerdown'); sendTouch('pointermove',200); sendTouch('pointerup',200);
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let afterOtherGestures = try await webView.evaluateJavaScript("nextCount") as? Int
        XCTAssertEqual(afterOtherGestures, 1)
        _ = try await webView.evaluateJavaScript("sendTouch('pointerdown');")
        try await Task.sleep(nanoseconds: 400_000_000)
        _ = try await webView.evaluateJavaScript("sendTouch('pointerup');")
        try await Task.sleep(nanoseconds: 100_000_000)
        let afterHold = try await webView.evaluateJavaScript("nextCount") as? Int
        XCTAssertEqual(afterHold, 1, "Long presses must not advance")
        _ = try await webView.evaluateJavaScript(#"""
            window.advanceOnlyMedia = true;
            document.getElementById('media').addEventListener('pointerup', () => document.getElementById('next').click(), {once:true});
            sendTouch('pointerdown'); sendTouch('pointerup');
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let afterNativeAdvance = try await webView.evaluateJavaScript("nextCount") as? Int
        XCTAssertEqual(afterNativeAdvance, 2, "Native pointerup advancement without a URL change must not be doubled")
        let backgroundAdvances = try await webView.evaluateJavaScript("window.backgroundAdvances || 0") as? Int
        XCTAssertEqual(backgroundAdvances, 0, "Forward taps belong to the foreground Story, not the post behind it")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramColdStoryWithoutNativeControlsReturnsHome() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Full document Story without Home navigation loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><script>
              const key = 'vigil.instagram.mutual-friendships.v1:session';
              sessionStorage.setItem(key, JSON.stringify({
                friendone: { mutual: true, checkedAt: Date.now() },
                friendtwo: { mutual: true, checkedAt: Date.now() },
                other: { mutual: false, checkedAt: Date.now() }
              }));
              sessionStorage.setItem(key + ':story-order', JSON.stringify({
                viewer: 'viewer', order: ['friendone', 'other', 'friendtwo'], active: '', savedAt: Date.now()
              }));
              window.fetch = async () => ({ ok: true, json: async () => ({ user: { username: 'viewer' } }) });
            </script></head><body><main>Friend story</main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/stories/friendone/1/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 150_000_000)
        let probe = StoryAdvanceNavigationProbe()
        webView.navigationDelegate = probe
        _ = try await webView.evaluateJavaScript("history.pushState({}, '', '/stories/other/1/');")
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(probe.paths.last, "/", "A cold denied viewer must not guess a creator URL")
        let hidden = try await webView.evaluateJavaScript("getComputedStyle(document.body).visibility === 'hidden'") as? Bool
        XCTAssertEqual(hidden, true)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramEmptyFeedContainerStaysClosedDuringScrollRecycling() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let fixtureWindow = UIWindow(frame: webView.frame)
        fixtureWindow.rootViewController = UIViewController()
        fixtureWindow.rootViewController?.view.addSubview(webView)
        fixtureWindow.isHidden = false
        defer { fixtureWindow.isHidden = true }
        let loaded = expectation(description: "Empty virtual feed container loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                const username = url.searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following: true, followed_by: username === 'friend' } };
                return { ok: true, json: async () => ({ user, data: { user } }) };
              };
            </script></head><body><main>
              <header><button id="profile" aria-label="Profile"><img alt="Profile picture"></button></header>
              <div role="list"><button id="own" aria-label="Your story"><img alt="viewer's profile picture"></button></div>
              <div id="stream" style="min-height:12000px;transform:translateZ(0)">
                <div><article><a href="/other/">other</a>Hidden post</article></div>
                <div style="height:4000px" id="spacer"></div>
              </div>
            </main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 500_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (() => {
              const stream = document.getElementById('stream');
              stream.insertAdjacentHTML('beforeend', '<div id="recycled" style="height:400px;background:red">Recycled post before article semantics</div>');
              window.scrollTo(0, 4000);
              window.scrollTo(0, 0);
              return {
                recycledVisible: document.getElementById('recycled').getBoundingClientRect().height > 0,
                streamHeight: stream.getBoundingClientRect().height,
                profileVisible: document.getElementById('profile').getBoundingClientRect().height > 0,
                ownVisible: document.getElementById('own').getBoundingClientRect().height > 0
              };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(state?["recycledVisible"] as? Bool, false)
        XCTAssertEqual(state?["streamHeight"] as? Double, 0)
        XCTAssertEqual(state?["profileVisible"] as? Bool, true)
        XCTAssertEqual(state?["ownVisible"] as? Bool, true)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('stream').innerHTML = '<article id="allowed"><a href="/friend/">friend</a>Friend post</article>';
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let reopened = try await webView.evaluateJavaScript("document.getElementById('allowed').getBoundingClientRect().height > 0") as? Bool
        XCTAssertEqual(reopened, true, "A real verified friend post must reopen the feed")
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('stream').innerHTML = '<article><a href="/other/">other</a>Hidden post</article>';
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({}, '', '/viewer/');
            document.getElementById('stream').innerHTML = '<div id="my-profile">My profile content</div>';
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let profileVisible = try await webView.evaluateJavaScript("document.getElementById('my-profile').getBoundingClientRect().height > 0") as? Bool
        XCTAssertEqual(profileVisible, true, "Reusing the feed container for Profile must restore its layout")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramDepartingHomeStaysFilteredAndProfileRemainsVisible() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true, contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Delayed Instagram route fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(
            #"""
            <html><head><script>
              window.fetch = async (input) => {
                const url = new URL(input, location.href);
                const username = url.searchParams.get('username') || 'viewer';
                const user = { username, friendship_status: { following: true, followed_by: username === 'friend' } };
                return { ok: true, status: 200, url: url.href, json: async () => ({ user, data: { user } }) };
              };
            </script></head><body>
              <nav><a href="/viewer/" aria-label="Profile">Profile</a><a id="home" href="/">Home</a></nav>
              <main>
                <div id="profile-wrapper"><button id="profile" aria-label="Profile"><img alt="Profile picture"></button></div>
                <div id="tray" role="list" style="display:flex;overflow-x:auto;width:180px">
                  <button id="own" aria-label="Your story"><img alt="viewer's profile picture"></button>
                  <button id="other" aria-label="other's story"><img alt="other's profile picture"></button>
                </div>
                <article id="nonfriend"><a href="/other/">other</a><p>Filtered feed card</p></article>
                <article id="friend-post"><a href="/friend/">friend</a><p>Friend post</p></article>
              </main>
            </body></html>
            """#,
            baseURL: URL(string: "https://www.instagram.com/")!
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 300_000_000)
        let home = try await webView.evaluateJavaScript(#"""
            (() => {
              const visible = id => {
                let element = document.getElementById(id);
                for (; element; element = element.parentElement) {
                  const style = getComputedStyle(element);
                  if (style.display === 'none' || style.visibility === 'hidden') return false;
                }
                return true;
              };
              return { profile: visible('profile'), own: visible('own'), other: visible('other'),
                placeholders: document.querySelectorAll('[data-vigil-instagram-story-placeholders]').length };
            })()
            """#) as? [String: Any]
        XCTAssertEqual(home?["profile"] as? Bool, true, "A profile button is not an unverified Story")
        XCTAssertEqual(home?["own"] as? Bool, true, "Filtering a sibling Story must never hide the shared tray")
        XCTAssertEqual(home?["other"] as? Bool, false)
        XCTAssertEqual(home?["placeholders"] as? Int, 0, "An own-only tray needs no fake Stories")

        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('other').setAttribute('aria-label', "friend's story");
            document.querySelector('#other img').setAttribute('alt', "friend's profile picture");
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let recycledFriend = try await webView.evaluateJavaScript(
            "document.getElementById('other').dataset.vigilInstagramStoryRelationship"
        ) as? String
        XCTAssertEqual(recycledFriend, "friend", "Recycled avatar controls must follow their current identity")

        _ = try await webView.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/');")
        try await Task.sleep(nanoseconds: 100_000_000)
        let oldCardHidden = try await webView.evaluateJavaScript(
            "getComputedStyle(document.getElementById('nonfriend')).display === 'none'"
        ) as? Bool
        XCTAssertEqual(oldCardHidden, true, "Old Home cards must stay concealed while the new route's DOM loads")

        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({}, '', '/viewer/');
            document.querySelector('main').innerHTML = '<article id="grid"><a href="/viewer/">My profile</a></article>';
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let profileVisible = try await webView.evaluateJavaScript(#"""
            (() => {
            document.getElementById('home').addEventListener('click', event => event.preventDefault());
            document.getElementById('home').click();
            return getComputedStyle(document.getElementById('grid')).display !== 'none';
            })()
            """#) as? Bool
        XCTAssertEqual(profileVisible, true, "A canceled Home tap must not apply feed filtering to the visible profile")
        let knownStoryVisible = try await webView.evaluateJavaScript(#"""
            (() => {
              history.pushState({}, '', '/stories/friend/1/');
              return getComputedStyle(document.body).visibility !== 'hidden';
            })()
            """#) as? Bool
        XCTAssertEqual(knownStoryVisible, true, "Already-verified friend Stories should not reblank the entire page")
        let unknownStoryHidden = try await webView.evaluateJavaScript(#"""
            (() => {
              window.fetch = () => new Promise(() => {});
              history.pushState({}, '', '/stories/unverified/1/');
              return getComputedStyle(document.body).visibility === 'hidden';
            })()
            """#) as? Bool
        XCTAssertEqual(unknownStoryHidden, true, "Unverified Story authors must still be fail-closed")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramLateHomeIdentityDoesNotClassifyProfile() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Late Home identity fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><script>
              window.fetch = async input => {
                const url = new URL(input, location.href);
                if (url.pathname.includes('/accounts/current_user/')) {
                  return new Promise(resolve => {
                    window.resolveIdentity = () => resolve({ ok: true, json: async () => ({ user: { username: 'viewer' } }) });
                  });
                }
                return { ok: true, status: 200, url: url.href, json: async () => ({ user: { friendship_status: { following: false, followed_by: false } } }) };
              };
            </script></head><body><main><p>Home</p></main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({}, '', '/viewer/');
            document.querySelector('main').innerHTML = '<section id="profile-shell"><button id="avatar" aria-label="Profile"><img alt="Profile picture"></button><article id="my-grid">My photos</article></section>';
            window.resolveIdentity();
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (() => ({
              avatarClassified: document.getElementById('avatar').hasAttribute('data-vigil-instagram-story-relationship'),
              shellClassified: document.getElementById('profile-shell').hasAttribute('data-vigil-instagram-story-relationship'),
              gridVisible: getComputedStyle(document.getElementById('my-grid')).display !== 'none'
            }))()
            """#) as? [String: Bool]
        XCTAssertEqual(state?["avatarClassified"], false)
        XCTAssertEqual(state?["shellClassified"], false)
        XCTAssertEqual(state?["gridVisible"], true)
        webView.navigationDelegate = nil
    }

    func testInstagramReferenceSearchNativeRouteBoundaries() {
        for value in ["https://www.instagram.com/explore/", "https://www.instagram.com/explore/search/keyword/?q=basketball"] {
            XCTAssertTrue(InstagramReferenceSearchPolicy.isSearch(URL(string: value)))
        }
        for value in ["https://www.instagram.com/explore/tags/topic/", "https://www.instagram.com/explore/people/suggested/", "https://instagram.com.evil.test/explore/", "http://instagram.com/explore/"] {
            XCTAssertFalse(InstagramReferenceSearchPolicy.isSearch(URL(string: value)))
        }
        for value in ["https://www.instagram.com/p/Reference123/", "https://www.instagram.com/reel/Reference123/", "https://www.instagram.com/creator/reels/Reference123/"] {
            XCTAssertTrue(InstagramReferenceSearchPolicy.isMediaResult(URL(string: value)!))
        }
        XCTAssertFalse(InstagramReferenceSearchPolicy.isMediaResult(URL(string: "https://www.instagram.com/reels/")!))
        XCTAssertFalse(InstagramReferenceSearchPolicy.isMediaResult(URL(string: "https://evil.test/p/Reference123/")!))
    }

    @MainActor
    func testInstagramReferenceSearchPopularityAndQueryBoundaries() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "reference-search fixture loaded")
        let initialNavigation = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = initialNavigation
        let cases = ["likes", "below", "views", "missing", "followers", "sensitive", "wrongaccount", "wrongpost", "strings"]
        let tiles = stride(from: 0, to: cases.count, by: 3).map { offset in
            "<div class='row' id='row-\(offset)'>" + cases[offset..<offset + 3].map {
                "<div class='tile' id='tile-\($0)'><div class='thumb'><a id='\($0)' href='/p/Reference\($0)/'>Reference</a></div></div>"
            }.joined() + "</div>"
        }.joined()
        webView.loadHTMLString("<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>body{margin:0}#grid{display:flex;flex-direction:column}.row{display:grid;grid-template-columns:repeat(3,1fr);column-gap:1px}.thumb{width:100%;aspect-ratio:1}a{display:block}</style></head><body><main><input aria-label='Search'><div id='grid'>\(tiles)</div><a id='tag' href='/explore/tags/topic/'>Tag</a><button id='posts' role='tab'>Posts</button></main></body></html>",
            baseURL: URL(string: "https://www.instagram.com/explore/search/keyword/?q=basketball"))
        await fulfillment(of: [loaded], timeout: 5)
        try await webView.evaluateJavaScript(#"""
            window.__vigilDocumentID='reference-fixture';window.referenceOpened=[];window.referenceVerdict='safe';
            window.referenceFetches=0;window.referenceTextRequests=0;window.referenceLikeCount=1000;
            const response=(url,text)=>({ok:true,url:url.href,headers:{get:key=>key==='content-type'?'application/json':null},
              clone(){return this},text:async()=>text});
            window.fetch=async value=>{
              window.referenceFetches++;
              const url=new URL(value,location.href), scenario=url.pathname.match(/Reference([a-z]+)/)?.[1];
              if(url.pathname.includes('/web_profile_info/')){
                const name=url.searchParams.get('username');
                return response(url,JSON.stringify({data:{user:{
                  username:name==='creatorwrongaccount'?'lookalike':name,
                  follower_count:name==='creatorfollowers'||name==='creatorwrongaccount'?10000:10}}}));
              }
              let item={shortcode:'Reference'+scenario,like_count:0,play_count:0,owner:{username:'creator'+scenario},caption:{text:'basketball reference'}};
              if(scenario==='likes'||scenario==='sensitive')item.like_count=window.referenceLikeCount;
              if(scenario==='views')item.play_count=10000;
              if(scenario?.startsWith('more'))item.play_count=10000;
              if(scenario==='below'){item.like_count=999;item.play_count=9999;}
              if(scenario==='missing')item={};
              if(scenario==='wrongpost')item={shortcode:'Other456',like_count:999999};
              if(scenario==='strings')item.like_count='999999';
              if(scenario==='sensitive')item.caption.text='sensitive_reference';
              return response(url,url.searchParams.has('metrics')?JSON.stringify(item):'<script type="application/json">'+JSON.stringify(item)+'</script>');
            };
            Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{vigil:{postMessage:body=>{
              if(body.type==='instagramSearchText'){window.referenceTextRequests++;setTimeout(()=>window.__vigilResolveInstagramSearchText(body.documentID,body.requestID,
                body.text.includes('sensitive_reference')?'sensitive':window.referenceVerdict),0);}
              if(body.type==='instagramSearchOpen'){
                window.referenceOpened.push(body.destination);
                setTimeout(()=>window.__vigilResolveInstagramSearchOpen(body.documentID,body.requestID),0);
              }
            }}}}});window.__vigilBridge=()=>{};void 0;
            """#)
        _ = try await webView.evaluateJavaScript(DOMAdapters.installedControlsScript(for: .instagram))
        try await waitForJavaScriptCondition(#"""
            window.__vigilInstagramReferenceSearch?.hasQuery()===true &&
            [...document.querySelectorAll('#grid a')].every(link=>['allowed','denied'].includes(link.dataset.vigilInstagramReferenceResult))
            """#, in: webView)
        for scenario in cases {
            let state = try await webView.callAsyncJavaScript(#"""
                const link=document.getElementById(scenario), tile=document.getElementById('tile-'+scenario);
                return {shown:getComputedStyle(link).display!=='none'&&link.getClientRects().length>0,tileShown:getComputedStyle(tile).display!=='none',
                  approved:window.__vigilInstagramReferenceSearch.allowsResult(link.href)};
                """#, arguments: ["scenario": scenario], in: nil, contentWorld: .page) as? [String: Bool]
            let allowed = ["likes", "views", "followers"].contains(scenario)
            XCTAssertEqual(state, ["shown": allowed, "tileShown": allowed, "approved": allowed], scenario)
            _ = try await webView.callAsyncJavaScript("document.getElementById(scenario).click(); return true;",
                arguments: ["scenario": scenario], in: nil, contentWorld: .page)
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let opened = try await webView.evaluateJavaScript("window.referenceOpened") as? [String]
        XCTAssertEqual(opened, ["/p/Referencelikes/", "/p/Referenceviews/", "/p/Referencefollowers/"])
        let layout = try await webView.evaluateJavaScript(#"""
            (()=>{const grid=document.getElementById('grid').getBoundingClientRect();
              const tiles=['likes','views','followers'].map(id=>document.getElementById('tile-'+id).getBoundingClientRect());
              const width=(grid.width-2)/3;
              return {consistent:tiles.every(r=>Math.abs(r.width-width)<1&&Math.abs(r.height-r.width)<1),
                packed:tiles.every(r=>Math.abs(r.top-tiles[0].top)<1)&&Math.abs(tiles[2].right-grid.right)<1,
                sourceRowsRetained:document.getElementById('followers').closest('.row').id==='row-3',
                empty:getComputedStyle(document.getElementById('row-6')).display==='none'};})()
            """#) as? [String: Bool]
        XCTAssertEqual(layout, ["consistent": true, "packed": true, "sourceRowsRetained": true, "empty": true],
            "approved tiles must pack across retained source rows into three equal square columns")
        webView.frame.size.width = 430
        try await waitForJavaScriptCondition("Math.abs(document.getElementById('grid').getBoundingClientRect().width-430)<1", in: webView)
        let resized = try await webView.evaluateJavaScript(#"""
            (()=>{const grid=document.getElementById('grid').getBoundingClientRect();
              return ['likes','views','followers'].every(id=>{
                const r=document.getElementById('tile-'+id).getBoundingClientRect();
                return Math.abs(r.width-(grid.width-2)/3)<1&&Math.abs(r.height-r.width)<1;
              });})()
            """#) as? Bool
        XCTAssertEqual(resized, true, "a wider phone keeps three equally sized square tiles")
        let checksBefore = try await webView.evaluateJavaScript("window.referenceTextRequests") as? Int
        _ = try await webView.evaluateJavaScript("window.referenceLikeCount=1001;void fetch('/p/Referencelikes/?metrics=1');")
        try await Task.sleep(nanoseconds: 100_000_000)
        let checksAfter = try await webView.evaluateJavaScript("window.referenceTextRequests") as? Int
        XCTAssertEqual(checksAfter, checksBefore, "ordinary counter updates must not re-hide and reclassify an approved tile")
        _ = try await webView.evaluateJavaScript(#"""
            for(const [index,group] of [['morea','moreb','morec'],['mored']].entries()){
              const row=document.createElement('div');row.className='row';row.id='lazy-row-'+index;
              row.innerHTML=group.map(id=>'<div class="tile" id="tile-'+id+'"><div class="thumb"><a id="'+id+'" href="/p/Reference'+id+'/">Reference</a></div></div>').join('');
              document.getElementById('grid').append(row);
            }true;
            """#)
        try await waitForJavaScriptCondition("['morea','moreb','morec','mored'].every(id=>document.getElementById(id).dataset.vigilInstagramReferenceResult==='allowed')", in: webView)
        let lazyLayout = try await webView.evaluateJavaScript(#"""
            (()=>{const grid=document.getElementById('grid'), width=(grid.getBoundingClientRect().width-2)/3;
              const tiles=[...grid.querySelectorAll('[data-vigil-instagram-reference-tile="allowed"]')];
              return tiles.length===7&&tiles.every(tile=>{
                const r=tile.getBoundingClientRect();return Math.abs(r.width-width)<1&&Math.abs(r.height-width)<1;
              })&&getComputedStyle(document.getElementById('lazy-row-1')).display==='contents';})()
            """#) as? Bool
        XCTAssertEqual(lazyLayout, true, "newly loaded rows and a one-result final row keep the same compact tile size")
        _ = try await webView.evaluateJavaScript("document.getElementById('morea').href='/p/Referencebelow/';document.getElementById('lazy-row-1').remove();true;")
        try await waitForJavaScriptCondition("document.getElementById('morea').dataset.vigilInstagramReferenceResult==='denied'", in: webView)
        let recycledLayout = try await webView.evaluateJavaScript(#"""
            (()=>{const grid=document.getElementById('grid'), tiles=[...grid.querySelectorAll('[data-vigil-instagram-reference-tile="allowed"]')];
              return grid.dataset.vigilInstagramReferenceGrid==='true'&&tiles.length===5&&tiles.every(tile=>{
                const r=tile.getBoundingClientRect();return Math.abs(r.width-(grid.clientWidth-2)/3)<1;
              });})()
            """#) as? Bool
        XCTAssertEqual(recycledLayout, true, "recycling a denied tile and retiring a row preserve the remaining grid")
        _ = try await webView.evaluateJavaScript("document.getElementById('grid').insertAdjacentHTML('beforeend','<input id=grid-control aria-label=Account>');true;")
        try await waitForJavaScriptCondition("!document.getElementById('grid').hasAttribute('data-vigil-instagram-reference-grid')", in: webView)
        let controlVisible = try await webView.evaluateJavaScript("document.getElementById('grid-control').getClientRects().length>0") as? Bool
        XCTAssertEqual(controlVisible, true, "a newly inserted account/search control must not become part of the media grid")
        _ = try await webView.evaluateJavaScript("document.getElementById('grid-control').remove();true;")
        try await waitForJavaScriptCondition("document.getElementById('grid').dataset.vigilInstagramReferenceGrid==='true'", in: webView)
        let popup = try await webView.evaluateJavaScript("document.getElementById('vigil-instagram-reference-status')!==null") as? Bool
        XCTAssertEqual(popup, false, "denied results disappear without a per-result popup")
        _ = try await webView.evaluateJavaScript("document.getElementById('likes').href='/p/Referencebelow/'; true;")
        try await waitForJavaScriptCondition("document.getElementById('likes').dataset.vigilInstagramReferenceResult==='denied'", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            document.querySelector('input').value='';document.querySelector('input').dispatchEvent(new Event('input',{bubbles:true}));true;
            """#)
        let cleared = try await webView.evaluateJavaScript("window.__vigilInstagramReferenceSearch.hasQuery()") as? Bool
        XCTAssertEqual(cleared, false)
        let allHidden = try await webView.evaluateJavaScript("[...document.querySelectorAll('#grid a')].every(link=>getComputedStyle(link).display==='none')") as? Bool
        XCTAssertEqual(allHidden, true)
        _ = try await webView.evaluateJavaScript("history.pushState({},'', '/');true;")
        let clearedLayout = try await webView.evaluateJavaScript("!document.documentElement.hasAttribute('data-vigil-instagram-reference-search') && document.querySelectorAll('[data-vigil-instagram-reference-grid], [data-vigil-instagram-reference-row], [data-vigil-instagram-reference-tile]').length===0") as? Bool
        XCTAssertEqual(clearedLayout, true, "leaving an empty Search must release its retained layout markers")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramReferenceSearchOpensVisiblePhotoAndVideoDocuments() async throws {
        let playableVideo: String
        do { playableVideo = try await makeReferenceSearchPlayableVideo() }
        catch { throw NSError(domain: "ReferenceSearchVideoEncoding", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Encoding the local playback fixture: \(error)"]) }
        for kind in ["photo", "video", "reel"] {
            var stage = "loading Search"
            do {
                let destination = kind == "reel" ? "/reel/Popular123/" : "/p/Popular123/"
                let svg = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='390' height='520'%3E%3Crect width='390' height='520' fill='purple'/%3E%3C/svg%3E"
                let media = kind == "photo" ? "<img id='opened-media' src=\"\(svg)\" width='390' height='520'>"
                    : "<video id='opened-media' playsinline preload='auto' poster=\"\(svg)\" style='width:0;height:0'></video>"
                let hydration = kind == "photo" ? "" : "<script>setTimeout(()=>{const v=document.getElementById('opened-media');v.style.cssText='width:390px;height:520px';v.src='\(playableVideo)';},200)</script>"
                let page = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>body{margin:0}</style></head><body><main><article id='selected'><a href='\(destination)liked_by/'>Likes</a>\(media)<a href='/creator/reel/Popular123/'>Original video</a></article></main>\(hydration)</body></html>"
                let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false,
                    mediaClassifier: StubMediaClassifier(verdict: .safe), unclassifiedMediaPolicy: .revealUnclassified,
                    websiteDataStore: .nonPersistent())
                let webView = store.webView(for: .instagram)
                webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                let window = UIWindow(frame: webView.frame)
                let viewController = UIViewController()
                viewController.view.addSubview(webView)
                window.rootViewController = viewController
                window.isHidden = false
                Self.retainedInstagramReferenceFixtures.append((window, store))
                defer { window.isHidden = true }
                let bridge = ReferenceSearchDocumentServer(store: store, page: page, destination: destination)
                webView.navigationDelegate = bridge
                webView.loadHTMLString("<html><body><main><input aria-label='Search'><a id='result' href='\(destination)'>Popular result</a></main><script type='application/json'>{\"shortcode\":\"Popular123\",\"like_count\":1000,\"caption\":{\"text\":\"a basketball highlight\"}}</script></body></html>",
                    baseURL: URL(string: "https://www.instagram.com/explore/search/keyword/?q=highlights"))
                try await waitForJavaScriptCondition("document.getElementById('result')?.dataset.vigilInstagramReferenceResult==='allowed'", in: webView)
                stage = "opening the approved result"
                _ = try await evaluateJavaScriptRetryingKnownGestureTransition("document.getElementById('result')?.click(); true;", in: webView)
                try await waitForJavaScriptCondition("document.getElementById('opened-media')!==null && document.readyState==='complete'", in: webView)
                if kind != "photo" {
                    stage = "hydrating the video"
                    try await waitForJavaScriptCondition("document.getElementById('opened-media').clientWidth>0", in: webView)
                    stage = "starting playback"
                    _ = try await evaluateJavaScriptRetryingKnownGestureTransition("document.getElementById('opened-media').load();void document.getElementById('opened-media').play();", in: webView)
                    try await waitForJavaScriptCondition("document.getElementById('opened-media').currentTime>0", in: webView)
                    let playback = try await evaluateJavaScriptRetryingKnownGestureTransition(#"""
                        (()=>{const video=document.getElementById('opened-media');
                          return !video.paused && video.currentTime>0 && video.videoWidth>0;})()
                        """#, in: webView) as? Bool
                    XCTAssertEqual(playback, true, "\(kind): a real decoded video must advance after opening")
                }
                stage = "checking visibility and containment"
                let state = try await evaluateJavaScriptRetryingKnownGestureTransition(#"""
                    (()=>{
                      const media=document.getElementById('opened-media');
                      history.pushState({},'', '/p/Other456/');
                      const start=new Event('touchstart',{bubbles:true,cancelable:true});
                      Object.defineProperty(start,'touches',{value:[{clientX:100,clientY:300}]});media.dispatchEvent(start);
                      const move=new Event('touchmove',{bubbles:true,cancelable:true});
                      Object.defineProperty(move,'touches',{value:[{clientX:100,clientY:100}]});media.dispatchEvent(move);
                      return {shown:getComputedStyle(media).display!=='none'&&getComputedStyle(media).visibility==='visible',
                        cardShown:getComputedStyle(document.getElementById('selected')).visibility==='visible',
                        searchCSS:document.documentElement.hasAttribute('data-vigil-instagram-reference-search'),
                        pinned:document.documentElement.dataset.vigilSingleReel==='Popular123',swipeBlocked:move.defaultPrevented,
                        path:location.pathname};
                    })()
                    """#, in: webView) as? [String: Any]
                XCTAssertEqual(bridge.openedCount, 1, kind)
                XCTAssertEqual(state?["shown"] as? Bool, true, kind)
                XCTAssertEqual(state?["cardShown"] as? Bool, true, kind)
                XCTAssertEqual(state?["searchCSS"] as? Bool, false, kind)
                XCTAssertEqual(state?["pinned"] as? Bool, true, kind)
                XCTAssertEqual(state?["swipeBlocked"] as? Bool, true, kind)
                XCTAssertEqual(state?["path"] as? String, destination, kind)
                webView.navigationDelegate = nil
            } catch {
                throw NSError(domain: "ReferenceSearchPlayback", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "\(kind), \(stage): \(error)"])
            }
        }
    }

    private func makeReferenceSearchPlayableVideo(color: Bool = false) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "ReferenceVideo", code: 1) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<60 {
            for _ in 0..<1000 where !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer)
            guard status == kCVReturnSuccess, let buffer else { throw NSError(domain: "ReferenceVideo", code: 2) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if color {
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                let stride = CVPixelBufferGetBytesPerRow(buffer)
                for y in 0..<64 { for x in 0..<64 {
                    let offset = y * stride + x * 4
                    base[offset] = 255; base[offset + 1] = 32
                    base[offset + 2] = UInt8(80 + (frame % 30) * 5); base[offset + 3] = 220
                } }
            } else {
                memset(CVPixelBufferGetBaseAddress(buffer), Int32(96 + frame), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else {
                throw writer.error ?? NSError(domain: "ReferenceVideo", code: 3)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? NSError(domain: "ReferenceVideo", code: 4) }
        return "data:video/mp4;base64," + (try Data(contentsOf: url)).base64EncodedString()
    }

    @MainActor
    func testInstagramSearchPostHydratesBeforePlayerLayout() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: DOMAdapters.documentStartScript(
            for: .instagram, unclassifiedMediaPolicy: .revealUnclassified,
            audioEnabled: true, contentSafetyEnabled: false), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Post shell before player layout")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
              body{margin:0}#player{width:0;height:0}video{display:block;width:100%;height:100%}
            </style></head><body><main><article id="selected"><div id="player"><video id="video"></video></div>
              <a href="/p/Hydrated123/liked_by/">Likes</a><a href="/p/Hydrated123/comments/">Comments</a>
              <a href="/creator/reel/Hydrated123/">Original video</a>
            </article><article id="next"><a href="/p/Other456/">Next</a><video src="data:video/mp4;base64,AA=="></video></article></main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/p/Hydrated123/"))
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('player').style.cssText='width:390px;height:500px';
            document.getElementById('video').src='data:video/mp4;base64,AA==';true;
            """#)
        try await Task.sleep(nanoseconds: 150_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (()=>{const video=document.getElementById('video');
              const move=new Event('touchmove',{bubbles:true,cancelable:true});
              Object.defineProperty(move,'touches',{value:[{clientX:100,clientY:100}]});
              const start=new Event('touchstart',{bubbles:true,cancelable:true});
              Object.defineProperty(start,'touches',{value:[{clientX:100,clientY:300}]});
              video.dispatchEvent(start);video.dispatchEvent(move);history.pushState({},'', '/p/Other456/');
              return {visible:getComputedStyle(video).visibility==='visible',allowed:video.dataset.vigilSingleReelMedia==='allowed',
                nextHidden:getComputedStyle(document.querySelector('#next video')).visibility==='hidden',
                swipeBlocked:move.defaultPrevented,path:location.pathname};})()
            """#) as? [String: Any]
        XCTAssertEqual(state?["visible"] as? Bool, true)
        XCTAssertEqual(state?["allowed"] as? Bool, true)
        XCTAssertEqual(state?["nextHidden"] as? Bool, true)
        XCTAssertEqual(state?["swipeBlocked"] as? Bool, true)
        XCTAssertEqual(state?["path"] as? String, "/p/Hydrated123/")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramSearchStaysAvailableButOnlyShowsAccounts() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram account-only search fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><body>
              <main>
                <input aria-label="Search" value="fixture">
                <a id="account" href="/fixture-account/">Fixture Account</a>
                <a id="post" href="/p/discovery-post/">Discovery post</a>
                <a id="reel" href="/reel/discovery-reel/">Discovery Reel</a>
                <a id="tag" href="/explore/tags/discovery/">Discovery tag</a>
                <button id="places" role="tab">Places</button>
              </main>
              <nav>
                <a id="search" href="/explore/">Search</a>
                <a id="reels" href="/reels/">Reels</a>
              </nav>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/explore/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 150_000_000)

        let levelOne = try await webView.evaluateJavaScript(
            #"""
            (() => {
              document.documentElement.setAttribute('data-vigil-feature-reels', 'available');
              document.documentElement.setAttribute('data-vigil-feature-explore', 'available');
              document.dispatchEvent(new Event('__vigilPolicyFeaturesChanged'));
              const shown = (id) => getComputedStyle(document.getElementById(id)).display !== 'none';
              return {
                account: shown('account'), post: shown('post'), reel: shown('reel'),
                tag: shown('tag'), places: shown('places'), search: shown('search'),
                reels: shown('reels')
              };
            })()
            """#
        ) as? [String: Bool]
        XCTAssertEqual(levelOne?["account"], true)
        XCTAssertEqual(levelOne?["post"], false)
        XCTAssertEqual(levelOne?["reel"], false)
        XCTAssertEqual(levelOne?["tag"], false)
        XCTAssertEqual(levelOne?["places"], false)
        XCTAssertEqual(levelOne?["search"], true)
        XCTAssertEqual(levelOne?["reels"], false, "Level 1 permanently removes the Reels destination")

        let levelTwo = try await webView.evaluateJavaScript(
            #"""
            (() => {
              document.documentElement.setAttribute('data-vigil-feature-reels', 'blocked');
              document.documentElement.setAttribute('data-vigil-feature-explore', 'blocked');
              document.dispatchEvent(new Event('__vigilPolicyFeaturesChanged'));
              const shown = (id) => getComputedStyle(document.getElementById(id)).display !== 'none';
              return { account: shown('account'), search: shown('search'), reels: shown('reels') };
            })()
            """#
        ) as? [String: Bool]
        XCTAssertEqual(levelTwo?["account"], true)
        XCTAssertEqual(levelTwo?["search"], true, "account search remains available to the companion")
        XCTAssertEqual(levelTwo?["reels"], false, "the Reels destination stays permanently removed")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramSafeAreaAdapterPreservesReelStackAndDirectControls() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .revealUnclassified,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(
                for: .instagram,
                audioEnabled: true,
                contentSafetyEnabled: false
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "Instagram safe-area fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html><head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                html, body { margin: 0; width: 100%; height: 100%; }
                main { width: 100%; }
                article { width: 100%; height: 760px; overflow: hidden; }
                video { display: block; width: 430px; height: 760px; opacity: 1; }
                header { height: 52px; }
                #back { display: block; width: 44px; height: 44px; }
                nav { height: 52px; display: flex; }
                nav a { flex: 1; }
              </style>
            </head><body>
              <header><button id="back" aria-label="Back">Back</button></header>
              <main>
                <article><video id="first"></video></article>
                <article><video id="second"></video></article>
              </main>
              <nav>
                <a href="/">Home</a>
                <a href="/reels/">Reels</a>
                <a href="/direct/inbox/">Direct</a>
                <a href="/explore/">Search</a>
                <a href="/fixture-profile/">Profile</a>
              </nav>
            </body></html>
            """#,
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        try await Task.sleep(nanoseconds: 120_000_000)

        let state = try await webView.evaluateJavaScript(
            #"""
            (() => {
              const first = document.getElementById('first');
              const second = document.getElementById('second');
              const back = document.getElementById('back');
              const navigation = document.querySelector('nav');
              const firstStyle = getComputedStyle(first);
              const firstRect = first.getBoundingClientRect();
              const secondRect = second.getBoundingClientRect();
              const backRect = back.getBoundingClientRect();
              return {
                viewport: document.querySelector('meta[name="viewport"]')?.content || '',
                navigationMarked: [...navigation.attributes]
                  .some((attribute) => attribute.name.startsWith('data-vigil-instagram')),
                backMarked: [...back.attributes]
                  .some((attribute) => attribute.name.startsWith('data-vigil-instagram')),
                backTop: backRect.top,
                videoWidth: firstStyle.width,
                videoHeight: firstStyle.height,
                videoMaxWidth: firstStyle.maxWidth,
                videoFit: firstStyle.objectFit,
                videoOpacity: firstStyle.opacity,
                reelSpacing: secondRect.top - firstRect.top
              };
            })()
            """#
        ) as? [String: Any]
        XCTAssertFalse((state?["viewport"] as? String)?.contains("viewport-fit=cover") == true)
        XCTAssertEqual(state?["navigationMarked"] as? Bool, false)
        XCTAssertEqual(state?["backMarked"] as? Bool, false)
        XCTAssertEqual(state?["backTop"] as? Double, 0)
        XCTAssertEqual(state?["videoWidth"] as? String, "390px")
        XCTAssertEqual(state?["videoHeight"] as? String, "760px")
        XCTAssertEqual(state?["videoMaxWidth"] as? String, "100%")
        XCTAssertEqual(state?["videoFit"] as? String, "contain")
        XCTAssertEqual(state?["videoOpacity"] as? String, "1")
        XCTAssertEqual(state?["reelSpacing"] as? Double, 760)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramNavigationKeepsAStableSafeAreaBeforeDocumentMeasurement() {
        let reel = SocialWebViewStore.provisionalInstagramSurface(
            for: URL(string: "https://www.instagram.com/reels/example/")!
        )
        XCTAssertEqual(reel.route, "reels")
        XCTAssertFalse(reel.fullBleedTop)
        XCTAssertTrue(reel.blocksRefresh)
        XCTAssertFalse(reel.refreshEligible)

        let story = SocialWebViewStore.provisionalInstagramSurface(
            for: URL(string: "https://www.instagram.com/stories/example/123/")!
        )
        XCTAssertEqual(story.route, "story")
        XCTAssertFalse(story.fullBleedTop)

        let feed = SocialWebViewStore.provisionalInstagramSurface(
            for: URL(string: "https://www.instagram.com/")!
        )
        XCTAssertEqual(feed.route, "unknown")
        XCTAssertFalse(feed.fullBleedTop)
        XCTAssertTrue(feed.blocksRefresh)
    }

    @MainActor
    func testInstagramPullRunsFriendRecoveryAndRearmsWithoutNavigating() async throws {
        let store = SocialWebViewStore(defaults: UserDefaults(suiteName: #function)!, fixedService: .instagram,
                                      loadInitialPages: false)
        let webView = store.webView(for: .instagram)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        webView.frame = window.bounds
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        window.layoutIfNeeded()
        defer { webView.removeFromSuperview(); window.isHidden = true }

        let loaded = expectation(description: "Home loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<main></main>", baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        _ = try await webView.evaluateJavaScript("""
            window.pulls = 0;
            window.__vigilRecoverEmptyFriendsFeed = async () => {
              window.pulls++;
              await new Promise(resolve => setTimeout(resolve, 30));
              return true;
            };
            true;
            """)
        let control = try XCTUnwrap(webView.scrollView.refreshControl)
        store.setSurface(SocialSurfaceState(route: "feed", refreshEligible: true, blocksRefresh: false), for: .instagram)
        for expected in 1...2 {
            control.beginRefreshing()
            control.sendActions(for: .valueChanged)
            control.sendActions(for: .valueChanged)
            for _ in 0..<100 where control.isRefreshing { try await Task.sleep(for: .milliseconds(20)) }
            let pulls = try await webView.evaluateJavaScript("window.pulls") as? Int
            XCTAssertEqual(pulls, expected)
            XCTAssertFalse(control.isRefreshing)
            XCTAssertTrue(control.isEnabled)
            XCTAssertTrue(webView.scrollView.alwaysBounceVertical)
        }
        webView.navigationDelegate = nil
    }

    @MainActor
    func testActivePullToRefreshKeepsBounceAndSpinnerUntilNavigationFinishes() {
        let store = SocialWebViewStore(
            defaults: UserDefaults(suiteName: #function)!,
            fixedService: .instagram,
            loadInitialPages: false
        )
        let webView = store.webView(for: .instagram)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        webView.frame = window.bounds
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        window.layoutIfNeeded()
        defer { webView.removeFromSuperview(); window.isHidden = true }

        let refreshControl = webView.scrollView.refreshControl
        store.setSurface(
            SocialSurfaceState(route: "feed", refreshEligible: true, blocksRefresh: false),
            for: .instagram
        )

        refreshControl?.beginRefreshing()
        refreshControl?.sendActions(for: .valueChanged)

        XCTAssertEqual(refreshControl?.isRefreshing, true)
        XCTAssertEqual(refreshControl?.isEnabled, true)
        XCTAssertTrue(webView.scrollView.alwaysBounceVertical)
        store.setSurface(.unknown, for: .instagram)
        XCTAssertEqual(refreshControl?.isRefreshing, true)
        XCTAssertTrue(webView.scrollView.alwaysBounceVertical)

        store.webView(webView, didFinish: nil)
        XCTAssertEqual(refreshControl?.isRefreshing, false)
        store.setSurface(.unknown, for: .instagram)
        XCTAssertFalse(webView.scrollView.alwaysBounceVertical)
    }

    @MainActor
    func testPopupValidationPreservesTheOriginalRequestAndRecoveryFailsClosed() throws {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: "https://www.instagram.com/direct/inbox/"))
        )
        request.httpMethod = "POST"
        request.httpBody = Data("payload".utf8)
        request.setValue("audit", forHTTPHeaderField: "X-Vigil-Test")

        let validated = try XCTUnwrap(
            SocialWebViewStore.validatedPopupRequest(request, for: .instagram)
        )
        XCTAssertEqual(validated.httpMethod, "POST")
        XCTAssertEqual(validated.httpBody, Data("payload".utf8))
        XCTAssertEqual(validated.value(forHTTPHeaderField: "X-Vigil-Test"), "audit")

        let watchURL = try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=audit"))
        XCTAssertEqual(
            SocialWebViewStore.safeRecoveryURL(watchURL, for: .youtube),
            watchURL
        )
        XCTAssertNil(SocialWebViewStore.safeRecoveryURL(
            try XCTUnwrap(URL(string: "https://m.youtube.com/shorts/audit")),
            for: .youtube
        ))
        for authenticationURL in [
            "https://accounts.google.com/ServiceLogin",
            "https://consent.youtube.com/m",
            "https://accounts.youtube.com/accounts/SetSID?ssdc=opaque",
            "https://accounts.youtube.com/accounts/CheckConnection",
            "https://accounts.youtube.com/RotateCookiesPage/"
        ] {
            XCTAssertEqual(
                SocialWebViewStore.safeRecoveryURL(
                    try XCTUnwrap(URL(string: authenticationURL)),
                    for: .youtube
                ),
                SocialService.youtube.homeURL,
                "Authentication helpers must restart from YouTube home after a content-process crash"
            )
        }
        XCTAssertNil(SocialWebViewStore.validatedPopupRequest(
            URLRequest(url: try XCTUnwrap(URL(string: "https://example.com/"))),
            for: .instagram
        ))
        let setSID = URLRequest(url: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID?ssdc=opaque")
        ))
        XCTAssertEqual(
            SocialWebViewStore.validatedPopupRequest(setSID, for: .youtube)?.url,
            setSID.url
        )
        XCTAssertNil(SocialWebViewStore.validatedPopupRequest(
            URLRequest(url: try XCTUnwrap(
                URL(string: "https://accounts.youtube.com/accounts/CheckConnection")
            )),
            for: .youtube
        ))
    }

    func testAllowedAuthenticationPagesDoNotRemainInLoadingHealth() throws {
        let facebook = try XCTUnwrap(URL(string: "https://www.facebook.com/dialog/oauth?client_id=1"))
        let google = try XCTUnwrap(URL(string: "https://accounts.google.com/ServiceLogin"))
        guard case .advisory = SocialService.instagram.auxiliaryPageHealth(for: facebook) else {
            return XCTFail("Facebook authorization must remain usable outside the loading overlay")
        }
        guard case .advisory = SocialService.youtube.auxiliaryPageHealth(for: google) else {
            return XCTFail("Google authorization must remain usable outside the loading overlay")
        }
        guard case .advisory = SocialService.youtube.auxiliaryPageHealth(for: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID")
        )) else {
            return XCTFail("YouTube's exact session handoff must remain usable outside the loading overlay")
        }
        XCTAssertNil(SocialService.youtube.auxiliaryPageHealth(
            for: try XCTUnwrap(URL(string: "https://m.youtube.com/"))
        ))
    }

    @MainActor
    func testMediaBackpressureResolvesEveryCandidateBeyondQueueCapacity() async throws {
        let store = SocialWebViewStore(
            defaults: UserDefaults(suiteName: #function)!,
            fixedService: .instagram,
            loadInitialPages: false,
            mediaClassifier: DelayedMediaClassifier(),
            unclassifiedMediaPolicy: .conceal
        )
        let webView = store.webView(for: .instagram)
        let loaded = expectation(description: "backpressure fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            "<html><body>backpressure fixture</body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = store

        var documentID: String?
        for _ in 0..<20 where documentID == nil {
            let documentIDs = Mirror(reflecting: store).children.first {
                $0.label == "mainDocumentIDs"
            }?.value as? [SocialService: String]
            documentID = documentIDs?[.instagram]
            if documentID == nil {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        let registeredDocumentID = try XCTUnwrap(documentID)

        _ = try await webView.callAsyncJavaScript(
            #"""
            window.__vigilBackpressureResolutions = [];
            window.__vigilResolveMedia = (documentID, id, token, verdict) => {
              window.__vigilBackpressureResolutions.push({ documentID, id, token, verdict });
            };
            for (let index = 0; index < 30; index += 1) {
              window.webkit.messageHandlers.vigil.postMessage({
                type: 'mediaCandidate',
                documentID,
                id: `media-${index}`,
                token: `token-${index}`,
                dataURL: 'data:image/png;base64,AQID'
              });
            }
            return true;
            """#,
            arguments: ["documentID": registeredDocumentID],
            in: nil,
            contentWorld: .page
        )
        try await Task.sleep(nanoseconds: 1_350_000_000)

        let resolvedValue = try await webView.evaluateJavaScript(
            "window.__vigilBackpressureResolutions.map((item) => String(item.id))"
        )
        let resolvedIDs = try XCTUnwrap(resolvedValue as? [String])
        XCTAssertEqual(Set(resolvedIDs), Set((16..<30).map { "media-\($0)" }))
    }

    @MainActor
    func testHangingMediaClassifierTimesOutCurrentTokensAndQueueKeepsProgressing() async throws {
        let store = SocialWebViewStore(
            defaults: UserDefaults(suiteName: #function)!,
            fixedService: .instagram,
            loadInitialPages: false,
            mediaClassifier: HangingFirstFourMediaClassifier(),
            unclassifiedMediaPolicy: .conceal,
            mediaClassificationDeadlineNanoseconds: 100_000_000
        )
        let webView = store.webView(for: .instagram)
        let loaded = expectation(description: "classifier deadline fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            "<html><body>classifier deadline fixture</body></html>",
            baseURL: try XCTUnwrap(URL(string: "https://www.instagram.com/"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = store

        var documentID: String?
        for _ in 0..<20 where documentID == nil {
            let documentIDs = Mirror(reflecting: store).children.first {
                $0.label == "mainDocumentIDs"
            }?.value as? [SocialService: String]
            documentID = documentIDs?[.instagram]
            if documentID == nil {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        let registeredDocumentID = try XCTUnwrap(documentID)

        _ = try await webView.callAsyncJavaScript(
            #"""
            window.__vigilDeadlineResolutions = [];
            window.__vigilResolveMedia = (documentID, id, token, verdict) => {
              window.__vigilDeadlineResolutions.push({ documentID, id, token, verdict });
            };
            for (let index = 0; index < 4; index += 1) {
              window.webkit.messageHandlers.vigil.postMessage({
                type: 'mediaCandidate',
                documentID,
                id: `media-${index}`,
                token: `token-${index}`,
                dataURL: 'data:image/png;base64,AQID'
              });
            }
            window.webkit.messageHandlers.vigil.postMessage({
              type: 'mediaCandidate',
              documentID,
              id: 'media-0',
              token: 'replacement-0',
              dataURL: 'data:image/png;base64,AQID'
            });
            for (let index = 4; index < 6; index += 1) {
              window.webkit.messageHandlers.vigil.postMessage({
                type: 'mediaCandidate',
                documentID,
                id: `media-${index}`,
                token: `token-${index}`,
                dataURL: 'data:image/png;base64,AQID'
              });
            }
            return true;
            """#,
            arguments: ["documentID": registeredDocumentID],
            in: nil,
            contentWorld: .page
        )

        var deadlineRows: [[String: Any]] = []
        for _ in 0..<40 {
            let value = try await webView.evaluateJavaScript(
                "window.__vigilDeadlineResolutions"
            )
            deadlineRows = value as? [[String: Any]] ?? []
            if deadlineRows.count == 6 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        XCTAssertEqual(deadlineRows.count, 6)
        XCTAssertFalse(deadlineRows.contains { $0["token"] as? String == "token-0" })
        XCTAssertEqual(
            deadlineRows.first { $0["token"] as? String == "replacement-0" }?["verdict"] as? String,
            ContentSafetyVerdict.unknown.rawValue
        )
        XCTAssertEqual(
            Set(deadlineRows.compactMap { $0["id"] as? String }),
            Set((0..<6).map { "media-\($0)" })
        )
        XCTAssertEqual(
            Set(deadlineRows.compactMap { $0["token"] as? String }),
            Set(["replacement-0"] + (1..<6).map { "token-\($0)" })
        )
        XCTAssertTrue(deadlineRows.allSatisfy {
            $0["verdict"] as? String == ContentSafetyVerdict.unknown.rawValue
        })

        // The first four native calls finish later despite cancellation. Once
        // retired, the bounded execution pool must admit fresh classification.
        try await Task.sleep(nanoseconds: 550_000_000)
        _ = try await webView.callAsyncJavaScript(
            #"""
            window.webkit.messageHandlers.vigil.postMessage({
              type: 'mediaCandidate',
              documentID,
              id: 'media-recovery',
              token: 'token-recovery',
              dataURL: 'data:image/png;base64,AQID'
            });
            return true;
            """#,
            arguments: ["documentID": registeredDocumentID],
            in: nil,
            contentWorld: .page
        )

        var recoveryRows: [[String: Any]] = []
        for _ in 0..<20 {
            let value = try await webView.evaluateJavaScript(
                "window.__vigilDeadlineResolutions"
            )
            recoveryRows = value as? [[String: Any]] ?? []
            if recoveryRows.contains(where: { $0["token"] as? String == "token-recovery" }) {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(
            recoveryRows.first { $0["token"] as? String == "token-recovery" }?["verdict"] as? String,
            ContentSafetyVerdict.safe.rawValue
        )
    }

    @MainActor
    func testConfiguredAppCannotSwitchIntoAnotherService() {
        let store = SocialWebViewStore(defaults: UserDefaults(suiteName: #function)!, fixedService: .instagram, loadInitialPages: false)
        store.select(.youtube)
        XCTAssertEqual(store.selectedService, .instagram)
        XCTAssertEqual(store.fixedService, .instagram)
    }

    @MainActor
    func testUnconfiguredLegacyBundleStillDefaultsToAFixedService() {
        let defaults = UserDefaults(suiteName: #function)!
        defaults.removePersistentDomain(forName: #function)
        let store = SocialWebViewStore(defaults: defaults, loadInitialPages: false)
        store.select(.instagram)
        XCTAssertEqual(store.fixedService, .youtube)
        XCTAssertEqual(store.selectedService, .youtube)
    }

    @MainActor
    private func loadHeadAutoplayFixture(audioEnabled: Bool) async throws -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: audioEnabled
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: audioEnabled),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let loaded = expectation(description: "head autoplay fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            #"""
            <html>
              <head>
                <script>
                  const sampleRate = 8000;
                  const sampleCount = sampleRate * 5;
                  const bytes = new ArrayBuffer(44 + sampleCount * 2);
                  const view = new DataView(bytes);
                  const writeASCII = (offset, value) => {
                    [...value].forEach((character, index) => {
                      view.setUint8(offset + index, character.charCodeAt(0));
                    });
                  };
                  writeASCII(0, 'RIFF');
                  view.setUint32(4, 36 + sampleCount * 2, true);
                  writeASCII(8, 'WAVE');
                  writeASCII(12, 'fmt ');
                  view.setUint32(16, 16, true);
                  view.setUint16(20, 1, true);
                  view.setUint16(22, 1, true);
                  view.setUint32(24, sampleRate, true);
                  view.setUint32(28, sampleRate * 2, true);
                  view.setUint16(32, 2, true);
                  view.setUint16(34, 16, true);
                  writeASCII(36, 'data');
                  view.setUint32(40, sampleCount * 2, true);

                  const media = document.createElement('audio');
                  media.id = 'early-audio';
                  media.autoplay = true;
                  media.muted = false;
                  media.src = URL.createObjectURL(new Blob([bytes], { type: 'audio/wav' }));
                  document.documentElement.appendChild(media);
                  window.__vigilHeadPlayAttempted = true;
                  media.play().catch(() => {});
                  window.__vigilHeadMediaState = {
                    muted: media.muted,
                    paused: media.paused,
                    held: window.__vigilEarlyMediaGate.isHeld(media)
                  };
                </script>
              </head>
              <body></body>
            </html>
            """#,
            baseURL: URL(string: "https://m.youtube.com/")
        )
        await fulfillment(of: [loaded], timeout: 5)
        return webView
    }

    @MainActor
    private func loadHeadWebAudioFixture(
        audioEnabled: Bool,
        associatesVideo: Bool = false
    ) async throws -> (webView: WKWebView, window: UIWindow) {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: audioEnabled
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: audioEnabled),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false

        let loaded = expectation(description: "head Web Audio fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        let associatesVideoLiteral = associatesVideo ? "true" : "false"
        let html = #"""
        <html>
          <head>
            <script>
              const AudioContextConstructor = window.AudioContext || window.webkitAudioContext;
              if (AudioContextConstructor) {
                const context = new AudioContextConstructor();
                window.__vigilHeadAudioContext = context;
                window.__vigilHeadAudioInstancePreserved =
                  context instanceof AudioContextConstructor;
                window.__vigilHeadAudioConstructorPreserved =
                  context.constructor === AudioContextConstructor;
                if (ASSOCIATES_VIDEO) {
                  const video = document.createElement('video');
                  video.id = 'web-audio-video';
                  document.documentElement.appendChild(video);
                  const source = context.createMediaElementSource(video);
                  source.connect(context.destination);
                  window.__vigilHeadAudioSource = source;
                } else {
                  const oscillator = context.createOscillator();
                  oscillator.frequency.value = 1;
                  oscillator.connect(context.destination);
                  oscillator.start();
                  window.__vigilHeadOscillator = oscillator;
                }
                window.__vigilHeadAudioResumeAttempted = true;
                context.resume().catch(() => {});
              }
            </script>
          </head>
          <body></body>
        </html>
        """#.replacingOccurrences(
            of: "ASSOCIATES_VIDEO",
            with: associatesVideoLiteral
        )
        webView.loadHTMLString(
            html,
            baseURL: URL(string: "https://m.youtube.com/")
        )
        await fulfillment(of: [loaded], timeout: 5)
        return (webView, window)
    }

    @MainActor
    private func makeResponsiveImageFixture(
        messageHandler: FixtureScriptMessageHandler
    ) -> (webView: WKWebView, window: UIWindow) {
        let controller = WKUserContentController()
        controller.add(messageHandler, name: "vigil")
        controller.addUserScript(WKUserScript(
            source: "Object.defineProperty(window, 'IntersectionObserver', { value: undefined, configurable: true });",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: true),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        webView.loadHTMLString(
            #"""
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
              </head>
              <body>
                <picture>
                  <source id="narrow" media="(max-width: 450px)">
                  <source id="wide" media="(min-width: 451px)">
                  <img id="image" width="64" height="64" style="display:block;width:64px;height:64px">
                </picture>
                <script>
                  const fixtureImageURL = (color) => URL.createObjectURL(new Blob([
                    `<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64">`
                      + `<rect width="64" height="64" fill="${color}"/></svg>`
                  ], { type: 'image/svg+xml' }));
                  window.__vigilFixtureNarrowURL = fixtureImageURL('rgb(16, 32, 48)');
                  window.__vigilFixtureWideURL = fixtureImageURL('rgb(240, 224, 208)');
                  document.getElementById('narrow').srcset = window.__vigilFixtureNarrowURL;
                  document.getElementById('wide').srcset = window.__vigilFixtureWideURL;
                  document.getElementById('image').src = window.__vigilFixtureNarrowURL;
                </script>
              </body>
            </html>
            """#,
            baseURL: URL(string: "https://www.instagram.com/")
        )
        return (webView, window)
    }

    @MainActor
    private func makeVideoFixture(
        messageHandler: FixtureScriptMessageHandler,
        body: String
    ) -> (webView: WKWebView, window: UIWindow) {
        let controller = WKUserContentController()
        controller.add(messageHandler, name: "vigil")
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: .instagram,
                unclassifiedMediaPolicy: .conceal,
                audioEnabled: true
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.frameSafetyScript(audioEnabled: true),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        webView.loadHTMLString(
            """
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
              </head>
              <body>\(body)</body>
            </html>
            """,
            baseURL: URL(string: "https://m.youtube.com/")
        )
        return (webView, window)
    }

    #if RETIRED_YOUTUBE_MINIPLAYER_TESTS
    @MainActor
    func testYouTubeInteractionExtensionMiniplayerLifecycle() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: #"""
            (() => {
              const fixturePayload = () => ({
                videoDetails: { videoId: 'ordinary-video', title: 'Ordinary video' },
                streamingData: { formats: [{ itag: 18, url: 'https://media.example/video' }] },
                adPlacements: [{ adPlacementRenderer: { config: 'fixture' } }],
                playerAds: [{ playerLegacyDesktopWatchAdsRenderer: { config: 'fixture' } }],
                adSlots: [{ adSlotRenderer: { slotId: 'fixture-slot' } }],
                playerResponse: {
                  videoDetails: { videoId: 'nested-video' },
                  playabilityStatus: { status: 'OK' },
                  adPlacements: [{ nested: true }],
                  playerAds: [{ nested: true }],
                  adSlots: [{ nested: true }]
                },
                metadata: {
                  adPlacements: 'ordinary nested metadata must remain',
                  playerAds: 'ordinary nested metadata must remain'
                }
              });
              window.fetch = input => {
                const url = new URL(input instanceof Request ? input.url : String(input), location.href);
                if (url.searchParams.get('malformed') === 'true') {
                  return Promise.resolve(new Response('not-json', {
                    status: 200,
                    headers: { 'content-type': 'application/json' }
                  }));
                }
                const payload = fixturePayload();
                if (url.searchParams.get('schema') === 'drift') {
                  payload.adPlacements = { unexpected: true };
                }
                const response = new Response(JSON.stringify(payload), {
                  status: url.searchParams.get('partial') === 'true' ? 206 : 200,
                  statusText: 'Fixture response',
                  headers: {
                    'content-encoding': 'gzip',
                    'content-length': '999',
                    'content-type': url.searchParams.get('plain') === 'true'
                      ? 'text/plain'
                      : 'application/json',
                    'etag': 'stale-fixture',
                    'x-vigil-fixture': 'true'
                  }
                });
                Object.defineProperty(response, 'url', { value: url.href });
                return Promise.resolve(response);
              };
              window.XMLHttpRequest = class {
                constructor() {
                  this.readyState = 0;
                  this.responseType = '';
                  this.responseURL = '';
                  this.status = 0;
                  this.fixturePayload = fixturePayload();
                }
                open(_method, url) {
                  this.fixtureURL = new URL(String(url), location.href);
                  this.responseURL = this.fixtureURL.href;
                  this.status = 200;
                  this.readyState = 1;
                }
                send() { this.readyState = 4; }
                getResponseHeader(name) {
                  return String(name).toLowerCase() === 'content-type' ? 'application/json' : null;
                }
                get response() { return JSON.stringify(this.fixturePayload); }
                get responseText() { return JSON.stringify(this.fixturePayload); }
              };
            })();
            """#,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: try youtubeInteractionExtensionSource(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            window.isHidden = true
            Self.retainedYouTubeMiniplayerFixtures.append((window, webView))
        }

        let loaded = expectation(description: "YouTube interaction fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <meta name="title" content="Fixture ordinary video">
                <style>
                  html, body { margin: 0; min-height: 100%; }
                  [hidden] { display: none !important; }
                  ytm-player, #player-container-id, #player, video { display: block; width: 390px; height: 220px; background: black; }
                  #player { position: relative; }
                  .ytp-fullscreen-grid, .ytp-pause-overlay-container {
                    position: absolute;
                    z-index: 20;
                    inset: 0 0 52px;
                    display: block;
                    background: rgba(20, 20, 20, .92);
                  }
                  .ytp-more-videos-view, .ytp-pause-overlay {
                    display: block;
                    width: 220px;
                    height: 90px;
                  }
                  .ytp-fullscreen-grid-expand-button {
                    position: absolute;
                    z-index: 21;
                    left: 160px;
                    top: 120px;
                    width: 48px;
                    height: 48px;
                  }
                  ytm-fullscreen-related-videos-entry-point-view-model,
                  .fullscreen-recommendations-wrapper,
                  .ytFullscreenVideoRecommendationsHost {
                    position: absolute;
                    z-index: 40;
                    right: 0;
                    bottom: 0;
                    display: block;
                    width: 240px;
                    height: 96px;
                    background: rgba(20, 20, 20, .92);
                  }
                  .fullscreen-more-videos-endpoint {
                    display: block;
                    width: 180px;
                    height: 48px;
                  }
                  player-fullscreen-controls .fullscreen-controls {
                    position: absolute;
                    z-index: 35;
                    left: 0;
                    top: 60px;
                    display: block;
                    width: 80px;
                    height: 104px;
                  }
                  #fixture-fullscreen-ordinary-control {
                    position: absolute;
                    z-index: 45;
                    left: 0;
                    top: 0;
                    width: 44px;
                    height: 44px;
                  }
                  .ytp-fullscreen-button {
                    position: absolute;
                    z-index: 30;
                    right: 4px;
                    bottom: 4px;
                    width: 104px;
                    height: 44px;
                  }
                  .ytp-ad-player-overlay { display: block; width: 240px; height: 72px; }
                  .ytp-ad-skip-button, .ytp-ad-skip-button-modern { display: block; width: 96px; height: 44px; }
                  ytm-single-column-watch-next-results-renderer { display: block; height: 1200px; }
                  #fixture-below-recommendation { display: block; width: 180px; height: 44px; }
                  #fixture-home-content, #fixture-other-content { min-height: 1100px; padding: 72px 20px 100px; }
                  #fixture-home-action { width: 160px; height: 44px; }
                  #fixture-navigation {
                    position: fixed;
                    z-index: 100;
                    left: 0;
                    right: 0;
                    bottom: 0;
                    height: 52px;
                    display: flex;
                    align-items: center;
                    justify-content: center;
                    background: white;
                  }
                  #fixture-navigation a, #fixture-navigation button {
                    width: 96px;
                    height: 44px;
                    display: grid;
                    place-items: center;
                  }
                </style>
              </head>
              <body>
                <nav id="fixture-navigation" aria-label="YouTube navigation">
                  <button id="fixture-home-control" role="link" aria-label="YouTube Home">Home</button>
                  <a id="fixture-other-control" href="/results?search_query=fixture">Search</a>
                  <a id="fixture-watch-control" href="/watch?v=ordinary-video">Watch</a>
                </nav>
                <main id="fixture-home-content" hidden>
                  <h1>Home</h1>
                  <button id="fixture-home-action" type="button">Open home content</button>
                  <a id="fixture-encoded-shorts" href="/s%68orts/encoded-fixture">Encoded Shorts</a>
                  <a id="fixture-double-encoded-shorts" href="/%2573horts/double-encoded-fixture">Double-encoded Shorts</a>
                </main>
                <main id="fixture-other-content" hidden><h1>Search results</h1></main>
                <ytm-watch id="fixture-watch-content">
                  <ytm-player id="fixture-player">
                    <div id="player-container-id">
                      <div id="player" class="html5-video-player">
                        <video playsinline></video>
                        <input id="seek" type="range" aria-label="Seek">
                        <div id="fixture-more-videos-grid" class="ytp-fullscreen-grid">
                          <button class="ytp-more-videos-button">More videos</button>
                          <div class="ytp-more-videos-view">Suggested videos</div>
                          <button
                            id="fixture-grid-expand"
                            class="ytp-fullscreen-grid-expand-button"
                          >Expand</button>
                        </div>
                        <div id="fixture-pause-overlay" class="ytp-pause-overlay-container">
                          <div class="ytp-pause-overlay">More videos while paused</div>
                        </div>
                        <div class="fullscreen-watch-next-entrypoint-wrapper">
                          <ytm-fullscreen-related-videos-entry-point-view-model
                            id="fixture-mobile-more-videos"
                            class="ytmFullscreenRelatedVideosEntryPointViewModelHost"
                          >
                            <button class="ytmFullscreenRelatedVideosEntryPointViewModelButton fullscreen-more-videos-endpoint">More videos</button>
                          </ytm-fullscreen-related-videos-entry-point-view-model>
                        </div>
                        <button id="fixture-fullscreen" class="ytp-fullscreen-button" aria-label="Full screen">Full screen</button>
                      </div>
                    </div>
                  </ytm-player>
                  <div id="fixture-portaled-more-videos" class="fullscreen-recommendations-wrapper">
                    Portaled fullscreen recommendations
                  </div>
                  <player-fullscreen-controls>
                    <div class="fullscreen-controls expanded">
                      <button id="fixture-fullscreen-ordinary-control">Settings</button>
                      <div id="fixture-fullscreen-recommendations" class="ytFullscreenVideoRecommendationsHost">
                        <div class="ytFullscreenVideoRecommendationsRecommendation fullscreen-recommendation">
                          Expanded fullscreen recommendation
                        </div>
                      </div>
                    </div>
                  </player-fullscreen-controls>
                  <h1>Fixture ordinary video</h1>
                  <ytm-single-column-watch-next-results-renderer id="fixture-watch-next">
                    <ytm-compact-video-renderer>
                      <a id="fixture-below-recommendation" href="/watch?v=recommended-video">
                        Recommended video
                      </a>
                    </ytm-compact-video-renderer>
                  </ytm-single-column-watch-next-results-renderer>
                </ytm-watch>
                <script>
                  window.__vigilFixtureFullscreenClicks = 0;
                  window.__vigilFixtureGridExpandClicks = 0;
                  window.__vigilFixtureFullscreenOrdinaryControlClicks = 0;
                  window.__vigilFixtureRecommendationClicks = 0;
                  window.__vigilFixtureHomeControlClicks = 0;
                  window.__vigilFixtureHomeContentClicks = 0;
                  window.__vigilFixturePauseCalls = 0;
                  window.__vigilFixturePlayCalls = 0;
                  window.__vigilFixtureAdSkipClicks = 0;
                  window.__vigilFixturePlayerTeardowns = 0;
                  window.__vigilFixturePopRoutes = [];
                  window.__vigilFixtureGoCalls = [];
                  window.__vigilFixtureShellClicks = 0;
                  window.__vigilFixtureFallbackClicks = 0;
                  window.__vigilFixtureFallbackStateInput = '';
                  window.__vigilFixtureRestoreRouteIndex = 0;
                  window.__vigilFixtureDuplicateWatchActive = false;
                  window.__vigilFixtureDuplicateWatchAccepted = false;

                  const fixtureNativeHistoryReplaceState = history.replaceState.bind(history);
                  const fixtureVideo = document.querySelector('video');
                  let fixturePaused = false;
                  Object.defineProperty(fixtureVideo, 'paused', {
                    configurable: true,
                    get: () => fixturePaused
                  });
                  fixtureVideo.play = () => {
                    window.__vigilFixturePlayCalls += 1;
                    fixturePaused = false;
                    fixtureVideo.dispatchEvent(new Event('play'));
                    return Promise.resolve();
                  };
                  fixtureVideo.pause = () => {
                    window.__vigilFixturePauseCalls += 1;
                    fixturePaused = true;
                    fixtureVideo.dispatchEvent(new Event('pause'));
                  };
                  new MutationObserver(() => {
                    if (window.__vigilFixtureDuplicateWatchActive
                        && window.__vigilFixtureFallbackClicks === 0
                        && document.getElementById('fixture-watch-content').contains(
                          document.getElementById('fixture-player')
                        )) {
                      window.__vigilFixtureDuplicateWatchAccepted = true;
                    }
                  }).observe(document.getElementById('fixture-watch-content'), {
                    childList: true,
                    subtree: true
                  });

                  document.querySelector('.ytp-fullscreen-button').addEventListener('click', () => {
                    window.__vigilFixtureFullscreenClicks += 1;
                  });
                  document.getElementById('fixture-grid-expand').addEventListener('click', () => {
                    window.__vigilFixtureGridExpandClicks += 1;
                    document.getElementById('fixture-more-videos-grid')
                      .toggleAttribute('data-fixture-expanded');
                  });
                  document.getElementById('fixture-fullscreen-ordinary-control').addEventListener('click', () => {
                    window.__vigilFixtureFullscreenOrdinaryControlClicks += 1;
                  });
                  document.getElementById('fixture-below-recommendation').addEventListener('click', event => {
                    event.preventDefault();
                    window.__vigilFixtureRecommendationClicks += 1;
                  });

                  const renderFixtureRoute = () => {
                    const isHome = location.pathname === '/';
                    const isWatch = location.pathname === '/watch';
                    document.getElementById('fixture-home-content').hidden = !isHome;
                    document.getElementById('fixture-other-content').hidden = isHome || isWatch;
                    document.getElementById('fixture-watch-content').hidden = !isWatch;
                    document.documentElement.dataset.fixtureRoute = isHome
                      ? 'home'
                      : (isWatch ? 'watch' : 'other');
                  };
                  const announceFixtureRoute = () => {
                    document.dispatchEvent(new Event('yt-navigate-finish'));
                  };

                  document.getElementById('fixture-home-control').addEventListener('click', event => {
                    event.preventDefault();
                    window.__vigilFixtureHomeControlClicks += 1;
                    if (location.pathname !== '/') {
                      // The live mobile router pauses the same media element
                      // more than once and can do so well after navigation
                      // begins. Reproduce that sequence instead of the old
                      // single synchronous pause fixture.
                      fixtureVideo.pause();
                      setTimeout(() => fixtureVideo.pause(), 450);
                      setTimeout(() => {
                        window.__vigilFixturePlayerTeardowns += 1;
                        document.getElementById('fixture-player')?.remove();
                      }, 120);
                      history.pushState({ fixture: 'home' }, '', '/');
                    }
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  document.getElementById('fixture-home-action').addEventListener('click', () => {
                    window.__vigilFixtureHomeContentClicks += 1;
                  });
                  const installFixtureRoute = (controlID, state, destination) => {
                    document.getElementById(controlID).addEventListener('click', event => {
                      event.preventDefault();
                      history.pushState({ fixture: state }, '', destination);
                      renderFixtureRoute();
                      announceFixtureRoute();
                    });
                  };
                  installFixtureRoute(
                    'fixture-other-control',
                    'other',
                    '/results?search_query=fixture'
                  );
                  installFixtureRoute(
                    'fixture-watch-control',
                    'watch',
                    '/watch?v=ordinary-video'
                  );
                  document.addEventListener('click', event => {
                    const link = event.target instanceof Element
                      ? event.target.closest('a.yt-simple-endpoint[href]')
                      : null;
                    if (!(link instanceof HTMLAnchorElement) || !link.hidden) return;
                    const destination = new URL(link.href, location.href);
                    if (destination.pathname !== '/watch') return;
                    event.preventDefault();
                    window.__vigilFixtureDuplicateWatchActive = false;
                    window.__vigilFixtureFallbackClicks += 1;
                    window.__vigilFixtureFallbackStateInput = 'fallback-watch';
                    history.pushState(
                      { fixture: window.__vigilFixtureFallbackStateInput },
                      '',
                      `${destination.pathname}${destination.search}`
                    );
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  addEventListener('popstate', () => {
                    window.__vigilFixturePopRoutes.push(`${location.pathname}${location.search}`);
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  window.__vigilFixturePopTo = (destination, state = null) => {
                    fixtureNativeHistoryReplaceState(
                      state || {
                        fixture: destination.startsWith('/watch') ? 'watch' : 'home'
                      },
                      '',
                      destination
                    );
                    dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
                  };
                  window.__vigilFixtureBackToHome = () => {
                    const state = { fixture: 'home' };
                    const marker = history.state?.__vigilYouTubeMiniplayer;
                    if (marker && typeof marker === 'object') {
                      state.__vigilYouTubeMiniplayer = { ...marker, index: 1 };
                    }
                    window.__vigilFixturePopTo('/', state);
                  };
                  const fixtureNativeHistoryGo = history.go.bind(history);
                  history.go = delta => {
                    window.__vigilFixtureGoCalls.push(delta);
                    if (delta < 0) {
                      const state = { fixture: 'watch' };
                      const marker = history.state?.__vigilYouTubeMiniplayer;
                      if (marker && typeof marker === 'object') {
                        state.__vigilYouTubeMiniplayer = {
                          ...marker,
                          index: window.__vigilFixtureRestoreRouteIndex
                        };
                      }
                      window.__vigilFixtureDuplicateWatchActive =
                        window.__vigilFixtureRestoreRouteIndex !== 0;
                      window.__vigilFixturePopTo('/watch?v=ordinary-video', state);
                      return;
                    }
                    fixtureNativeHistoryGo(delta);
                  };
                  history.replaceState({ fixture: 'watch' }, '', location.href);
                  window.__vigilFixtureWatchHistoryState = history.state?.fixture || '';
                  renderFixtureRoute();
                </script>
              </body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=ordinary-video"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = nil
        try await waitForJavaScriptCondition(
            "window.__vigilYouTubeParityTest != null",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('vigil-youtube-parity-style')?.remove(); true"
        )
        try await waitForJavaScriptCondition(
            "document.getElementById('vigil-youtube-parity-style') != null",
            in: webView
        )

        let portraitMoreVideos = try await evaluateJavaScriptRetryingKnownGestureTransition(
            #"""
            (() => {
              const player = document.getElementById('player');
              const grid = document.getElementById('fixture-more-videos-grid');
              const gridExpand = document.getElementById('fixture-grid-expand');
              const pauseOverlay = document.getElementById('fixture-pause-overlay');
              const mobileMoreVideos = document.getElementById('fixture-mobile-more-videos');
              const portaledMoreVideos = document.getElementById('fixture-portaled-more-videos');
              const fullscreenRecommendations =
                document.getElementById('fixture-fullscreen-recommendations');
              const fullscreen = document.getElementById('fixture-fullscreen');
              const ordinaryFullscreenControl =
                document.getElementById('fixture-fullscreen-ordinary-control');
              const recommendation = document.getElementById('fixture-below-recommendation');
              const visible = element => {
                const style = getComputedStyle(element);
                const rect = element.getBoundingClientRect();
                return element.isConnected && style.display !== 'none'
                  && style.visibility !== 'hidden' && rect.width > 0 && rect.height > 0;
              };
              const hit = element => {
                const rect = element.getBoundingClientRect();
                const target = document.elementFromPoint(
                  rect.left + rect.width / 2,
                  rect.top + rect.height / 2
                );
                return target === element || element.contains(target);
              };
              player.classList.remove('ytp-fullscreen');
              const inlineAllowed = window.__vigilYouTubeParityTest.updateMoreVideosAvailability();
              const suppressedGridRetainsGeometry = grid.getBoundingClientRect().width > 0
                && grid.getBoundingClientRect().height > 0;
              const suppressedGridExpandHidden = !visible(gridExpand) && !hit(gridExpand);
              const fullscreenHittable = hit(fullscreen);
              if (fullscreenHittable) fullscreen.click();
              const ordinaryFullscreenControlHittable = hit(ordinaryFullscreenControl);
              if (ordinaryFullscreenControlHittable) ordinaryFullscreenControl.click();
              const recommendationHittable = hit(recommendation);
              if (recommendationHittable) recommendation.click();

              player.classList.add('ytp-fullscreen');
              const portraitFullscreenAllowed =
                window.__vigilYouTubeParityTest.updateMoreVideosAvailability();
              const portraitFullscreenHidden = !visible(grid) && !visible(pauseOverlay)
                && !visible(mobileMoreVideos) && !visible(portaledMoreVideos)
                && !visible(fullscreenRecommendations);
              player.classList.remove('ytp-fullscreen');
              window.__vigilYouTubeParityTest.updateMoreVideosAvailability();

              return {
                portrait: innerWidth < innerHeight,
                inlineAllowed,
                inlineHidden: !visible(grid) && !visible(pauseOverlay)
                  && !visible(mobileMoreVideos) && !visible(portaledMoreVideos)
                  && !visible(fullscreenRecommendations),
                suppressedGridRetainsGeometry,
                suppressedGridExpandHidden,
                portraitFullscreenAllowed,
                portraitFullscreenHidden,
                fullscreenHittable,
                fullscreenClicks: window.__vigilFixtureFullscreenClicks,
                ordinaryFullscreenControlVisible: visible(ordinaryFullscreenControl),
                ordinaryFullscreenControlHittable,
                ordinaryFullscreenControlClicks:
                  window.__vigilFixtureFullscreenOrdinaryControlClicks,
                recommendationVisible: visible(recommendation),
                recommendationHittable,
                recommendationClicks: window.__vigilFixtureRecommendationClicks,
                normalRecommendationsConnected:
                  document.getElementById('fixture-watch-next').contains(recommendation),
                classifierMatrix:
                  !window.__vigilYouTubeParityTest.moreVideosAllowedForState(false, 844, 390)
                  && !window.__vigilYouTubeParityTest.moreVideosAllowedForState(true, 390, 844)
                  && window.__vigilYouTubeParityTest.moreVideosAllowedForState(true, 844, 390)
              };
            })()
            """#,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(portraitMoreVideos?["portrait"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["inlineAllowed"] as? Bool, false)
        XCTAssertEqual(portraitMoreVideos?["inlineHidden"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["suppressedGridRetainsGeometry"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["suppressedGridExpandHidden"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["portraitFullscreenAllowed"] as? Bool, false)
        XCTAssertEqual(portraitMoreVideos?["portraitFullscreenHidden"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["fullscreenHittable"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["fullscreenClicks"] as? Int, 1)
        XCTAssertEqual(portraitMoreVideos?["ordinaryFullscreenControlVisible"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["ordinaryFullscreenControlHittable"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["ordinaryFullscreenControlClicks"] as? Int, 1)
        XCTAssertEqual(portraitMoreVideos?["recommendationVisible"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["recommendationHittable"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["recommendationClicks"] as? Int, 1)
        XCTAssertEqual(portraitMoreVideos?["normalRecommendationsConnected"] as? Bool, true)
        XCTAssertEqual(portraitMoreVideos?["classifierMatrix"] as? Bool, true)

        webView.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        try await waitForJavaScriptCondition(
            "(window.visualViewport?.width || innerWidth) > (window.visualViewport?.height || innerHeight)",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('player').classList.remove('ytp-fullscreen'); true"
        )
        try await waitForJavaScriptCondition(
            "document.documentElement.getAttribute('data-vigil-youtube-more-videos') === 'suppressed'",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('player').classList.add('ytp-fullscreen'); true"
        )
        try await waitForJavaScriptCondition(
            "document.documentElement.getAttribute('data-vigil-youtube-more-videos') === 'allowed'",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('player').classList.remove('ytp-fullscreen'); true"
        )
        try await waitForJavaScriptCondition(
            "document.documentElement.getAttribute('data-vigil-youtube-more-videos') === 'suppressed'",
            in: webView
        )
        let landscapeMoreVideos = try await evaluateJavaScriptRetryingKnownGestureTransition(
            #"""
            (() => {
              const player = document.getElementById('player');
              const grid = document.getElementById('fixture-more-videos-grid');
              const gridExpand = document.getElementById('fixture-grid-expand');
              const pauseOverlay = document.getElementById('fixture-pause-overlay');
              const mobileMoreVideos = document.getElementById('fixture-mobile-more-videos');
              const portaledMoreVideos = document.getElementById('fixture-portaled-more-videos');
              const fullscreenRecommendations =
                document.getElementById('fixture-fullscreen-recommendations');
              const recommendation = document.getElementById('fixture-below-recommendation');
              const visible = element => {
                const style = getComputedStyle(element);
                const rect = element.getBoundingClientRect();
                return element.isConnected && style.display !== 'none'
                  && style.visibility !== 'hidden' && rect.width > 0 && rect.height > 0;
              };
              player.classList.remove('ytp-fullscreen');
              const inlineAllowed = window.__vigilYouTubeParityTest.updateMoreVideosAvailability();
              const inlineHidden = !visible(grid) && !visible(pauseOverlay)
                && !visible(mobileMoreVideos) && !visible(portaledMoreVideos)
                && !visible(fullscreenRecommendations);
              player.classList.add('ytp-fullscreen');
              const fullscreenAllowed = window.__vigilYouTubeParityTest.updateMoreVideosAvailability();
              const fullscreenVisible = visible(grid) && visible(pauseOverlay)
                && visible(mobileMoreVideos) && visible(portaledMoreVideos)
                && visible(fullscreenRecommendations);
              const gridExpandVisible = visible(gridExpand);
              const gridExpandInteractive = getComputedStyle(grid).pointerEvents !== 'none'
                && getComputedStyle(gridExpand).pointerEvents !== 'none';
              if (gridExpandVisible && gridExpandInteractive) gridExpand.click();
              const gridExpandWorked = grid.hasAttribute('data-fixture-expanded')
                && window.__vigilFixtureGridExpandClicks === 1;
              const recommendationsPreserved = visible(recommendation)
                && document.getElementById('fixture-watch-next').contains(recommendation);
              player.classList.remove('ytp-fullscreen');
              const exitAllowed = window.__vigilYouTubeParityTest.updateMoreVideosAvailability();
              const hiddenAfterExit = !visible(grid) && !visible(pauseOverlay)
                && !visible(mobileMoreVideos) && !visible(portaledMoreVideos)
                && !visible(fullscreenRecommendations);

              return {
                landscape: (window.visualViewport?.width || innerWidth)
                  > (window.visualViewport?.height || innerHeight),
                inlineAllowed,
                inlineHidden,
                fullscreenAllowed,
                fullscreenVisible,
                gridExpandVisible,
                gridExpandInteractive,
                gridExpandWorked,
                recommendationsPreserved,
                exitAllowed,
                hiddenAfterExit,
                overlaysRemainConnected: grid.isConnected && pauseOverlay.isConnected
                  && mobileMoreVideos.isConnected && portaledMoreVideos.isConnected
                  && fullscreenRecommendations.isConnected
              };
            })()
            """#,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(landscapeMoreVideos?["landscape"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["inlineAllowed"] as? Bool, false)
        XCTAssertEqual(landscapeMoreVideos?["inlineHidden"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["fullscreenAllowed"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["fullscreenVisible"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["gridExpandVisible"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["gridExpandInteractive"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["gridExpandWorked"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["recommendationsPreserved"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["exitAllowed"] as? Bool, false)
        XCTAssertEqual(landscapeMoreVideos?["hiddenAfterExit"] as? Bool, true)
        XCTAssertEqual(landscapeMoreVideos?["overlaysRemainConnected"] as? Bool, true)

        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        try await waitForJavaScriptCondition(
            "(window.visualViewport?.width || innerWidth) < (window.visualViewport?.height || innerHeight)",
            in: webView
        )
        _ = try await webView.evaluateJavaScript(
            "window.__vigilFixtureFullscreenClicks = 0; true"
        )

        let responsePrevention = try await webView.callAsyncJavaScript(
            #"""
            const fetchResponse = await fetch('/youtubei/v1/player?fixture=true');
            const fetchPayload = await fetchResponse.json();
            const ordinaryResponse = await fetch('/youtubei/v1/next?fixture=true');
            const ordinaryPayload = await ordinaryResponse.json();
            const malformedResponse = await fetch('/youtubei/v1/player?malformed=true');
            const malformedText = await malformedResponse.text();
            const driftPayload = await (
              await fetch('/youtubei/v1/player?schema=drift')
            ).json();
            const partialPayload = await (
              await fetch('/youtubei/v1/player?partial=true')
            ).json();
            const plainPayload = await (
              await fetch('/youtubei/v1/player?plain=true')
            ).json();

            const playerXHR = new XMLHttpRequest();
            playerXHR.open('POST', '/youtubei/v1/player?fixture=true');
            playerXHR.send();
            const playerXHRPayload = JSON.parse(playerXHR.responseText);
            const ordinaryXHR = new XMLHttpRequest();
            ordinaryXHR.open('POST', '/youtubei/v1/next?fixture=true');
            ordinaryXHR.send();
            const ordinaryXHRPayload = JSON.parse(ordinaryXHR.responseText);

            const reusedXHR = new XMLHttpRequest();
            reusedXHR.open('POST', '/youtubei/v1/player?fixture=true');
            reusedXHR.send();
            const reusedPlayerPayload = JSON.parse(reusedXHR.responseText);
            reusedXHR.open('POST', '/youtubei/v1/next?fixture=true');
            reusedXHR.send();
            const reusedOrdinaryPayload = JSON.parse(reusedXHR.responseText);

            window.ytInitialPlayerResponse = {
              videoDetails: { videoId: 'initial-video' },
              streamingData: { formats: [{ itag: 18 }] },
              adPlacements: [{ initial: true }],
              playerAds: [{ initial: true }],
              adSlots: [{ initial: true }],
              playerResponse: {
                videoDetails: { videoId: 'nested-initial-video' },
                playabilityStatus: { status: 'OK' },
                adPlacements: [{ nested: true }],
                playerAds: [{ nested: true }],
                adSlots: [{ nested: true }]
              }
            };
            const initialPayload = window.ytInitialPlayerResponse;

            return {
              fetchAdsRemoved: !('adPlacements' in fetchPayload)
                && !('playerAds' in fetchPayload)
                && !('adSlots' in fetchPayload)
                && !('adPlacements' in fetchPayload.playerResponse)
                && !('playerAds' in fetchPayload.playerResponse)
                && !('adSlots' in fetchPayload.playerResponse),
              fetchContentPreserved: fetchPayload.videoDetails.videoId === 'ordinary-video'
                && fetchPayload.streamingData.formats[0].itag === 18
                && fetchPayload.metadata.adPlacements === 'ordinary nested metadata must remain'
                && fetchPayload.metadata.playerAds === 'ordinary nested metadata must remain',
              fetchMetadataPreserved: fetchResponse.status === 200
                && fetchResponse.statusText === 'Fixture response'
                && fetchResponse.headers.get('x-vigil-fixture') === 'true'
                && fetchResponse.headers.get('content-encoding') === null
                && fetchResponse.headers.get('content-length') === null
                && fetchResponse.headers.get('etag') === null,
              ordinaryFetchUntouched: 'adPlacements' in ordinaryPayload
                && 'playerAds' in ordinaryPayload
                && 'adSlots' in ordinaryPayload,
              malformedFailOpen: malformedText === 'not-json',
              schemaDriftFailOpen: !Array.isArray(driftPayload.adPlacements)
                && 'playerAds' in driftPayload
                && 'adSlots' in driftPayload,
              non200FailOpen: 'adPlacements' in partialPayload
                && 'playerAds' in partialPayload
                && 'adSlots' in partialPayload,
              nonJSONFailOpen: 'adPlacements' in plainPayload
                && 'playerAds' in plainPayload
                && 'adSlots' in plainPayload,
              xhrAdsRemoved: !('adPlacements' in playerXHRPayload)
                && !('playerAds' in playerXHRPayload)
                && !('adSlots' in playerXHRPayload)
                && !('adPlacements' in playerXHRPayload.playerResponse)
                && !('playerAds' in playerXHRPayload.playerResponse)
                && !('adSlots' in playerXHRPayload.playerResponse),
              xhrContentPreserved: playerXHRPayload.videoDetails.videoId === 'ordinary-video'
                && playerXHRPayload.streamingData.formats[0].itag === 18,
              ordinaryXHRUntouched: 'adPlacements' in ordinaryXHRPayload
                && 'playerAds' in ordinaryXHRPayload
                && 'adSlots' in ordinaryXHRPayload,
              reusedXHRScoped: !('adPlacements' in reusedPlayerPayload)
                && 'adPlacements' in reusedOrdinaryPayload
                && 'playerAds' in reusedOrdinaryPayload
                && 'adSlots' in reusedOrdinaryPayload,
              initialAdsRemoved: !('adPlacements' in initialPayload)
                && !('playerAds' in initialPayload)
                && !('adSlots' in initialPayload)
                && !('adPlacements' in initialPayload.playerResponse)
                && !('playerAds' in initialPayload.playerResponse)
                && !('adSlots' in initialPayload.playerResponse),
              initialContentPreserved: initialPayload.videoDetails.videoId === 'initial-video'
                && initialPayload.playerResponse.videoDetails.videoId === 'nested-initial-video'
            };
            """#,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? [String: Any]
        XCTAssertEqual(responsePrevention?["fetchAdsRemoved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["fetchContentPreserved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["fetchMetadataPreserved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["ordinaryFetchUntouched"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["malformedFailOpen"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["schemaDriftFailOpen"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["non200FailOpen"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["nonJSONFailOpen"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["xhrAdsRemoved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["xhrContentPreserved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["ordinaryXHRUntouched"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["reusedXHRScoped"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["initialAdsRemoved"] as? Bool, true)
        XCTAssertEqual(responsePrevention?["initialContentPreserved"] as? Bool, true)

        let adSuppression = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const player = document.getElementById('player');
              const video = player.querySelector('video');
              const initialMedia = {
                currentTime: video.currentTime,
                playbackRate: video.playbackRate,
                muted: video.muted,
                playCalls: window.__vigilFixturePlayCalls,
                pauseCalls: window.__vigilFixturePauseCalls
              };
              const overlay = document.createElement('div');
              overlay.className = 'ytp-ad-player-overlay';
              const button = document.createElement('button');
              button.className = 'ytp-ad-skip-button-modern';
              button.textContent = 'Skip ad';
              button.addEventListener('click', () => {
                window.__vigilFixtureAdSkipClicks += 1;
                window.__vigilFixtureAdOverlayConnectedAtClick = overlay.isConnected;
                window.__vigilFixtureAdOverlayVisibleAtClick =
                  getComputedStyle(overlay).display !== 'none'
                  && overlay.getBoundingClientRect().width > 0;
                player.classList.remove('ad-showing');
              });
              overlay.append(button);
              player.classList.add('ad-showing');
              player.append(overlay);
              const suppressed = window.__vigilYouTubeParityTest.suppressYouTubeAds();
              const duplicateSuppressed = window.__vigilYouTubeParityTest.suppressYouTubeAds();
              player.classList.add('ad-showing');
              const reusedControlSuppressed =
                window.__vigilYouTubeParityTest.suppressYouTubeAds();

              overlay.remove();
              const unskippableOverlay = document.createElement('div');
              unskippableOverlay.className = 'ytp-ad-player-overlay';
              unskippableOverlay.textContent = 'Ad playing';
              player.dataset.isAd = 'true';
              player.classList.add('ad-showing');
              player.append(unskippableOverlay);
              const unskippableMedia = {
                currentTime: video.currentTime,
                playbackRate: video.playbackRate,
                muted: video.muted,
                playCalls: window.__vigilFixturePlayCalls,
                pauseCalls: window.__vigilFixturePauseCalls
              };
              const unskippableSuppressed =
                window.__vigilYouTubeParityTest.suppressYouTubeAds();
              window.__vigilYouTubeParityTest.suppressYouTubeAds();
              const unskippablePreserved = unskippableOverlay.isConnected
                && getComputedStyle(unskippableOverlay).display !== 'none'
                && getComputedStyle(player).display !== 'none'
                && video.currentTime === unskippableMedia.currentTime
                && video.playbackRate === unskippableMedia.playbackRate
                && video.muted === unskippableMedia.muted
                && window.__vigilFixturePlayCalls === unskippableMedia.playCalls
                && window.__vigilFixturePauseCalls === unskippableMedia.pauseCalls;

              unskippableOverlay.remove();
              delete player.dataset.isAd;
              const countdownOverlay = document.createElement('div');
              countdownOverlay.className = 'ytp-ad-player-overlay';
              const countdownButton = document.createElement('button');
              countdownButton.className = 'ytp-ad-skip-button';
              countdownButton.textContent = 'Skip ad';
              countdownButton.disabled = true;
              countdownButton.addEventListener('click', () => {
                window.__vigilFixtureAdSkipClicks += 1;
                player.classList.remove('ad-showing');
              });
              countdownOverlay.append(countdownButton);
              player.append(countdownOverlay);
              const disabledSuppressed = window.__vigilYouTubeParityTest.suppressYouTubeAds();
              countdownButton.disabled = false;
              const enabledSuppressed = window.__vigilYouTubeParityTest.suppressYouTubeAds();

              const lookalike = document.createElement('button');
              lookalike.className = 'ytp-ad-skip-button';
              lookalike.textContent = 'Ordinary page control';
              lookalike.addEventListener('click', () => {
                window.__vigilFixtureAdSkipClicks += 100;
              });
              document.body.append(lookalike);
              const lookalikeSuppressed = window.__vigilYouTubeParityTest.suppressYouTubeAds();

              const cosmeticAd = document.createElement('ytm-in-feed-ad-layout-renderer');
              document.body.append(cosmeticAd);
              return {
                suppressed,
                duplicateSuppressed,
                reusedControlSuppressed,
                skipClicks: window.__vigilFixtureAdSkipClicks,
                adEnded: !player.classList.contains('ad-showing'),
                overlayConnectedAtClick: window.__vigilFixtureAdOverlayConnectedAtClick,
                overlayVisibleAtClick: window.__vigilFixtureAdOverlayVisibleAtClick,
                unskippableSuppressed,
                unskippablePreserved,
                disabledSuppressed,
                enabledSuppressed,
                lookalikeSuppressed,
                cosmeticAdHidden: getComputedStyle(cosmeticAd).display === 'none',
                currentTimePreserved: video.currentTime === initialMedia.currentTime,
                mutedPreserved: video.muted === initialMedia.muted,
                speedPreserved: video.playbackRate === initialMedia.playbackRate
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(adSuppression?["suppressed"] as? Bool, true)
        XCTAssertEqual(adSuppression?["duplicateSuppressed"] as? Bool, false)
        XCTAssertEqual(adSuppression?["reusedControlSuppressed"] as? Bool, true)
        XCTAssertEqual(adSuppression?["skipClicks"] as? Int, 3)
        XCTAssertEqual(adSuppression?["adEnded"] as? Bool, true)
        XCTAssertEqual(adSuppression?["overlayConnectedAtClick"] as? Bool, true)
        XCTAssertEqual(adSuppression?["overlayVisibleAtClick"] as? Bool, true)
        XCTAssertEqual(adSuppression?["unskippableSuppressed"] as? Bool, false)
        XCTAssertEqual(adSuppression?["unskippablePreserved"] as? Bool, true)
        XCTAssertEqual(adSuppression?["disabledSuppressed"] as? Bool, false)
        XCTAssertEqual(adSuppression?["enabledSuppressed"] as? Bool, true)
        XCTAssertEqual(adSuppression?["lookalikeSuppressed"] as? Bool, false)
        XCTAssertEqual(adSuppression?["cosmeticAdHidden"] as? Bool, true)
        XCTAssertEqual(adSuppression?["currentTimePreserved"] as? Bool, true)
        XCTAssertEqual(adSuppression?["mutedPreserved"] as? Bool, true)
        XCTAssertEqual(adSuppression?["speedPreserved"] as? Bool, true)

        let unsafePopGrowthIsRejected = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            window.__vigilYouTubeParityTest.reconcilePopRouteIndexForTest({
              currentLength: 3,
              observedLength: 2,
              routeIndex: 1,
              currentURL: 'https://m.youtube.com/',
              routeURLs: [
                'https://m.youtube.com/watch?v=ordinary-video',
                'https://m.youtube.com/'
              ],
              markerIndex: null
            }) === null
              && window.__vigilYouTubeParityTest.reconcilePopRouteIndexForTest({
                currentLength: 2,
                observedLength: 2,
                routeIndex: 1,
                currentURL: 'https://m.youtube.com/',
                routeURLs: [
                  'https://m.youtube.com/watch?v=ordinary-video',
                  'https://m.youtube.com/'
                ],
                markerIndex: 1
              }) === null
            """,
            in: webView
        ) as? Bool
        XCTAssertEqual(
            unsafePopGrowthIsRejected,
            true,
            "Unobserved growth or copied equal-index markers must invalidate Back traversal"
        )

        let blockedEdgeSwipe = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const video = document.querySelector('video');
              const send = (type, x, y) => video.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, pointerId: 7, pointerType: 'touch',
                isPrimary: true, clientX: x, clientY: y
              }));
              send('pointerdown', 5, 60);
              send('pointermove', 5, 160);
              send('pointerup', 5, 160);
              return document.documentElement.dataset.vigilYoutubeMiniplayer === 'true';
            })()
            """,
            in: webView
        ) as? Bool
        XCTAssertEqual(blockedEdgeSwipe, false, "The iOS edge-back region must win over the player gesture")

        let blockedSeekSwipe = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const seek = document.getElementById('seek');
              const send = (type, x, y) => seek.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, pointerId: 8, pointerType: 'touch',
                isPrimary: true, clientX: x, clientY: y
              }));
              send('pointerdown', 190, 190);
              send('pointermove', 190, 290);
              send('pointerup', 190, 290);
              return document.documentElement.dataset.vigilYoutubeMiniplayer === 'true';
            })()
            """,
            in: webView
        ) as? Bool
        XCTAssertEqual(blockedSeekSwipe, false, "Progress scrubbing must not start the miniplayer")

        let diagonalGestureState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const video = document.querySelector('video');
              const swipe = (pointerId, startX, startY, endX, endY) => {
                const send = (type, x, y) => video.dispatchEvent(new PointerEvent(type, {
                  bubbles: true, cancelable: true, pointerId, pointerType: 'touch',
                  isPrimary: true, clientX: x, clientY: y
                }));
                send('pointerdown', startX, startY);
                send('pointermove', endX, endY);
                send('pointerup', endX, endY);
              };
              swipe(82, 100, 70, 275, 150);
              swipe(83, 290, 170, 105, 80);
              return {
                inactive: !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer'),
                fullscreenClicks: window.__vigilFixtureFullscreenClicks,
                route: location.pathname,
                gestureMarkerRemoved: !document.querySelector('[data-vigil-youtube-gesture-player="true"]')
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(diagonalGestureState?["inactive"] as? Bool, true)
        XCTAssertEqual(
            diagonalGestureState?["fullscreenClicks"] as? Int,
            0,
            "Horizontal-dominant player swipes must not minimize or enter fullscreen"
        )
        XCTAssertEqual(diagonalGestureState?["route"] as? String, "/watch")
        XCTAssertEqual(diagonalGestureState?["gestureMarkerRemoved"] as? Bool, true)

        let fullscreenClicks = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const video = document.querySelector('video');
              const send = (type, x, y) => video.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, pointerId: 81, pointerType: 'touch',
                isPrimary: true, clientX: x, clientY: y
              }));
              send('pointerdown', 190, 160);
              send('pointermove', 190, 60);
              send('pointerup', 190, 60);
              return window.__vigilFixtureFullscreenClicks;
            })()
            """,
            in: webView
        ) as? Int
        XCTAssertEqual(fullscreenClicks, 1, "Swipe-up should retain ordinary-video fullscreen parity")

        webView.evaluateJavaScript(
            """
            (() => {
              const video = document.querySelector('video');
              const send = (type, x, y) => video.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, pointerId: 9, pointerType: 'touch',
                isPrimary: true, clientX: x, clientY: y
              }));
              send('pointerdown', 190, 60);
              send('pointermove', 190, 160);
              send('pointerup', 190, 160);
              return true;
            })()
            """,
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
              && location.pathname === '/'
              && document.documentElement.dataset.fixtureRoute === 'home'
              && document.getElementById('vigil-youtube-miniplayer-shell') != null
              && window.__vigilFixturePlayCalls >= 2
              && window.__vigilFixturePlayerTeardowns === 1
              && document.getElementById('vigil-youtube-miniplayer-shell')
                ?.contains(document.getElementById('fixture-player')) === true
              && document.querySelector('video').paused === false
            """,
            in: webView
        )
        let miniState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const shell = document.getElementById('vigil-youtube-miniplayer-shell');
              const player = document.querySelector('[data-vigil-youtube-active-player="true"]');
              const rect = shell?.getBoundingClientRect();
              const viewportWidth = innerWidth || document.documentElement.clientWidth;
              const viewportHeight = innerHeight || document.documentElement.clientHeight;
              const rightGap = rect ? viewportWidth - rect.right : Infinity;
              const bottomGap = rect ? viewportHeight - rect.bottom : Infinity;
              return {
                active: document.documentElement.dataset.vigilYoutubeMiniplayer === 'true',
                route: location.pathname,
                playerConnected: player?.isConnected === true,
                playerInShell: Boolean(shell && player && shell.contains(player)),
                playerTag: player?.tagName || '',
                shell: shell?.getAttribute('aria-label') || '',
                close: shell?.querySelector('.vigil-youtube-mini-close')?.getAttribute('aria-label') || '',
                compact: Boolean(rect && rect.width > 0 && rect.width <= viewportWidth * 0.65),
                rightAnchored: rightGap >= -1 && rightGap <= 24,
                bottomAnchored: bottomGap >= -1 && bottomGap <= 160,
                homeVisible: !document.getElementById('fixture-home-content').hidden,
                watchHidden: document.getElementById('fixture-watch-content').hidden,
                playing: document.querySelector('video').paused === false,
                playbackRecoveries: window.__vigilFixturePlayCalls,
                ownershipRecoveries: window.__vigilFixturePlayerTeardowns
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(miniState?["active"] as? Bool, true)
        XCTAssertEqual(miniState?["route"] as? String, "/", "Swipe-down should return to Home")
        XCTAssertEqual(miniState?["playerConnected"] as? Bool, true)
        XCTAssertEqual(miniState?["playerInShell"] as? Bool, true)
        XCTAssertEqual(miniState?["playerTag"] as? String, "YTM-PLAYER", "The unclipped outer player host must move")
        XCTAssertEqual(miniState?["shell"] as? String, "YouTube miniplayer")
        XCTAssertEqual(miniState?["close"] as? String, "Close miniplayer")
        XCTAssertEqual(miniState?["compact"] as? Bool, true, "The miniplayer must not span the viewport like a bar")
        XCTAssertEqual(miniState?["rightAnchored"] as? Bool, true)
        XCTAssertEqual(miniState?["bottomAnchored"] as? Bool, true)
        XCTAssertEqual(miniState?["homeVisible"] as? Bool, true)
        XCTAssertEqual(miniState?["watchHidden"] as? Bool, true)
        XCTAssertEqual(miniState?["playing"] as? Bool, true)
        XCTAssertGreaterThanOrEqual(miniState?["playbackRecoveries"] as? Int ?? 0, 2)
        XCTAssertEqual(miniState?["ownershipRecoveries"] as? Int, 1)

        let homeInteraction = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const dispatchHitClick = element => {
                const rect = element.getBoundingClientRect();
                const target = document.elementFromPoint(
                  rect.left + rect.width / 2,
                  rect.top + rect.height / 2
                );
                const hit = target === element || element.contains(target);
                target?.dispatchEvent(new MouseEvent('click', {
                  bubbles: true, cancelable: true, view: window
                }));
                return hit;
              };
              const controlClicks = window.__vigilFixtureHomeControlClicks;
              const contentClicks = window.__vigilFixtureHomeContentClicks;
              const controlHit = dispatchHitClick(document.getElementById('fixture-home-control'));
              const contentHit = dispatchHitClick(document.getElementById('fixture-home-action'));
              const player = document.querySelector('[data-vigil-youtube-active-player="true"]');
              return {
                controlHit,
                contentHit,
                controlClicked: window.__vigilFixtureHomeControlClicks === controlClicks + 1,
                contentClicked: window.__vigilFixtureHomeContentClicks === contentClicks + 1,
                active: document.documentElement.dataset.vigilYoutubeMiniplayer === 'true',
                playerConnected: player?.isConnected === true,
                route: location.pathname
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(homeInteraction?["controlHit"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["contentHit"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["controlClicked"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["contentClicked"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["active"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["playerConnected"] as? Bool, true)
        XCTAssertEqual(homeInteraction?["route"] as? String, "/")

        let encodedShortsState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const links = [
                document.getElementById('fixture-encoded-shorts'),
                document.getElementById('fixture-double-encoded-shorts')
              ];
              const blockedClicks = links.map(link => !link.dispatchEvent(new MouseEvent('click', {
                bubbles: true, cancelable: true, composed: true, view: window
              })));
              return {
                blocked: blockedClicks.every(Boolean),
                browseActivated: location.pathname === '/',
                active: document.documentElement.dataset.vigilYoutubeMiniplayer === 'true',
                route: `${location.pathname}${location.search}`
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(encodedShortsState?["blocked"] as? Bool, true)
        XCTAssertEqual(encodedShortsState?["browseActivated"] as? Bool, true)
        XCTAssertEqual(encodedShortsState?["active"] as? Bool, true)
        XCTAssertEqual(
            encodedShortsState?["route"] as? String,
            "/",
            "Encoded Shorts links must be blocked without leaving the browse surface"
        )

        webView.evaluateJavaScript(
            """
            (() => {
              document.getElementById('fixture-other-control').click();
              return `${location.pathname}${location.search}`;
            })()
            """,
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            document.documentElement.dataset.fixtureRoute === 'other'
              && document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
              && document.querySelector('[data-vigil-youtube-active-player="true"]')?.isConnected === true
            """,
            in: webView
        )
        webView.evaluateJavaScript(
            "window.__vigilFixtureBackToHome()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/'
              && document.documentElement.dataset.fixtureRoute === 'home'
              && document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
            """,
            in: webView
        )

        webView.evaluateJavaScript(
            """
            (() => {
              const shell = document.getElementById('vigil-youtube-miniplayer-shell');
              window.__vigilFixtureShellClicks += 1;
              if (!shell) return false;
              window.__vigilYouTubeParityTest.handleMiniTap();
              return true;
            })()
            """,
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/watch'
              && location.search === '?v=ordinary-video'
              && document.documentElement.dataset.fixtureRoute === 'watch'
              && !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('vigil-youtube-miniplayer-shell') == null
              && document.getElementById('fixture-player')?.isConnected === true
              && document.getElementById('fixture-watch-content').contains(document.getElementById('fixture-player'))
            """,
            in: webView
        )
        let watchState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            ({
              route: location.pathname,
              watchVisible: !document.getElementById('fixture-watch-content').hidden,
              homeHidden: document.getElementById('fixture-home-content').hidden,
              playerConnected: document.getElementById('fixture-player')?.isConnected === true,
              playerInWatch: document.getElementById('fixture-watch-content').contains(document.getElementById('fixture-player')),
              playerInactive: !document.getElementById('fixture-player').hasAttribute('data-vigil-youtube-active-player'),
              historyState: history.state?.fixture || '',
              expectedHistoryState: window.__vigilFixtureWatchHistoryState,
              popRoutes: window.__vigilFixturePopRoutes.join('|'),
              fallbackClicks: window.__vigilFixtureFallbackClicks
            })
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(watchState?["route"] as? String, "/watch", "Tapping the miniplayer should restore the watch route")
        XCTAssertEqual(watchState?["watchVisible"] as? Bool, true)
        XCTAssertEqual(watchState?["homeHidden"] as? Bool, true)
        XCTAssertEqual(watchState?["playerConnected"] as? Bool, true)
        XCTAssertEqual(watchState?["playerInWatch"] as? Bool, true)
        XCTAssertEqual(watchState?["playerInactive"] as? Bool, true)
        XCTAssertEqual(
            watchState?["historyState"] as? String,
            watchState?["expectedHistoryState"] as? String
        )
        XCTAssertEqual(
            watchState?["popRoutes"] as? String,
            "/|/watch?v=ordinary-video",
            "Restore must traverse exactly to the Watch origin without overshooting it"
        )
        XCTAssertEqual(
            watchState?["fallbackClicks"] as? Int,
            0,
            "A verified SPA route stack should restore without a duplicate Watch navigation"
        )

        webView.evaluateJavaScript(
            "window.__vigilYouTubeParityTest.enterMiniPlayer()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
              && location.pathname === '/'
            """,
            in: webView
        )
        webView.evaluateJavaScript(
            """
            (() => {
              document.getElementById('fixture-watch-control').click();
              return `${location.pathname}${location.search}`;
            })()
            """,
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/watch'
              && location.search === '?v=ordinary-video'
              && document.documentElement.dataset.fixtureRoute === 'watch'
              && !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('vigil-youtube-miniplayer-shell') == null
              && document.getElementById('fixture-watch-content').contains(document.getElementById('fixture-player'))
            """,
            in: webView
        )
        let sameWatchState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            ({
              playerConnected: document.getElementById('fixture-player')?.isConnected === true,
              playerInactive: !document.getElementById('fixture-player').hasAttribute('data-vigil-youtube-active-player'),
              route: `${location.pathname}${location.search}`,
              historyState: history.state?.fixture || '',
              expectedHistoryState: window.__vigilFixtureWatchHistoryState
            })
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(sameWatchState?["playerConnected"] as? Bool, true)
        XCTAssertEqual(sameWatchState?["playerInactive"] as? Bool, true)
        XCTAssertEqual(sameWatchState?["route"] as? String, "/watch?v=ordinary-video")
        XCTAssertEqual(
            sameWatchState?["historyState"] as? String,
            sameWatchState?["expectedHistoryState"] as? String
        )

        webView.evaluateJavaScript(
            "window.__vigilYouTubeParityTest.enterMiniPlayer()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
              && location.pathname === '/'
            """,
            in: webView
        )
        webView.evaluateJavaScript(
            """
            (() => {
              window.__vigilFixtureRestoreRouteIndex = 2;
              window.__vigilFixtureDuplicateWatchActive = false;
              window.__vigilFixtureDuplicateWatchAccepted = false;
              history.pushState(
                { fixture: 'duplicate-watch' },
                '',
                '/watch?v=ordinary-video'
              );
              history.pushState({ fixture: 'duplicate-home' }, '', '/');
              window.__vigilYouTubeParityTest.restoreMiniPlayer();
            })()
            """,
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/watch'
              && location.search === '?v=ordinary-video'
              && !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('fixture-watch-content').contains(
                document.getElementById('fixture-player')
              )
              && window.__vigilFixtureFallbackClicks === 1
            """,
            in: webView
        )
        let duplicateRestoreState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              window.__vigilFixtureRestoreRouteIndex = 0;
              return {
                duplicateAccepted: window.__vigilFixtureDuplicateWatchAccepted,
                fallbackClicks: window.__vigilFixtureFallbackClicks,
                lastGo: window.__vigilFixtureGoCalls.at(-1),
                route: `${location.pathname}${location.search}`,
                fallbackStateInput: window.__vigilFixtureFallbackStateInput,
                playerInactive: !document.getElementById('fixture-player')
                  .hasAttribute('data-vigil-youtube-active-player')
              };
            })()
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(
            duplicateRestoreState?["duplicateAccepted"] as? Bool,
            false,
            "Tap restore must not accept a newer duplicate entry for the same video"
        )
        XCTAssertEqual(duplicateRestoreState?["fallbackClicks"] as? Int, 1)
        XCTAssertEqual(duplicateRestoreState?["lastGo"] as? Int, -3)
        XCTAssertEqual(
            duplicateRestoreState?["route"] as? String,
            "/watch?v=ordinary-video"
        )
        XCTAssertEqual(
            duplicateRestoreState?["fallbackStateInput"] as? String,
            "fallback-watch"
        )
        XCTAssertEqual(duplicateRestoreState?["playerInactive"] as? Bool, true)

        webView.evaluateJavaScript(
            "window.__vigilYouTubeParityTest.enterMiniPlayer()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
              && location.pathname === '/'
            """,
            in: webView
        )
        let horizontalRoute = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              const shell = document.getElementById('vigil-youtube-miniplayer-shell');
              const rect = shell.getBoundingClientRect();
              const send = (type, x) => shell.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, pointerId: 11, pointerType: 'touch',
                isPrimary: true, clientX: x, clientY: rect.top + rect.height / 2
              }));
              send('pointerdown', rect.left + 24);
              send('pointermove', rect.left + 124);
              send('pointerup', rect.left + 124);
              return location.pathname;
            })()
            """,
            in: webView
        ) as? String
        XCTAssertEqual(horizontalRoute, "/", "Horizontal miniplayer gestures must remain on the browse route")
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/'
              && document.documentElement.hasAttribute('data-vigil-youtube-miniplayer-hidden')
              && document.getElementById('vigil-youtube-miniplayer-handle') != null
            """,
            in: webView
        )
        let hiddenState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            ({
              active: document.documentElement.dataset.vigilYoutubeMiniplayer === 'true',
              hidden: document.documentElement.hasAttribute('data-vigil-youtube-miniplayer-hidden'),
              handle: document.getElementById('vigil-youtube-miniplayer-handle')?.getAttribute('aria-label') || '',
              route: location.pathname,
              homeVisible: !document.getElementById('fixture-home-content').hidden
            })
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(hiddenState?["active"] as? Bool, true)
        XCTAssertEqual(hiddenState?["hidden"] as? Bool, true)
        XCTAssertEqual(hiddenState?["handle"] as? String, "Show miniplayer")
        XCTAssertEqual(hiddenState?["route"] as? String, "/")
        XCTAssertEqual(hiddenState?["homeVisible"] as? Bool, true)

        let closed = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            (() => {
              document.getElementById('vigil-youtube-miniplayer-handle').click();
              window.__vigilFixturePauseCallsBeforeClose = window.__vigilFixturePauseCalls;
              document.querySelector('#vigil-youtube-miniplayer-shell .vigil-youtube-mini-close').click();
              return true;
            })()
            """,
            in: webView
        ) as? Bool
        XCTAssertEqual(closed, true)
        try await waitForJavaScriptCondition(
            """
            !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('vigil-youtube-miniplayer-shell') == null
            """,
            in: webView
        )
        let closedState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            ({
              inactive: !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer'),
              shellRemoved: document.getElementById('vigil-youtube-miniplayer-shell') == null,
              playerInactive: document.querySelector('[data-vigil-youtube-active-player="true"]') == null,
              playerRemoved: document.getElementById('fixture-player') == null,
              paused: window.__vigilFixturePauseCalls > window.__vigilFixturePauseCallsBeforeClose,
              route: location.pathname,
              homeVisible: !document.getElementById('fixture-home-content').hidden
            })
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(closedState?["inactive"] as? Bool, true)
        XCTAssertEqual(closedState?["shellRemoved"] as? Bool, true)
        XCTAssertEqual(closedState?["playerInactive"] as? Bool, true)
        XCTAssertEqual(closedState?["playerRemoved"] as? Bool, true)
        XCTAssertEqual(closedState?["paused"] as? Bool, true)
        XCTAssertEqual(closedState?["route"] as? String, "/", "Close should leave the user browsing Home")
        XCTAssertEqual(closedState?["homeVisible"] as? Bool, true)

        _ = try await evaluateJavaScriptRetryingKnownGestureTransition(
            "window.__vigilYouTubeParityTest.exitMiniPlayer()",
            in: webView
        )
        let restored = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('vigil-youtube-miniplayer-shell') == null
              && document.querySelector('[data-vigil-youtube-active-player="true"]') == null
              && location.pathname === '/'
            """,
            in: webView
        ) as? Bool
        XCTAssertEqual(restored, true)
    }

    @MainActor
    func testYouTubeInteractionExtensionPreservesPlatformNormalizedHistoryState() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: try youtubeInteractionExtensionSource(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            window.isHidden = true
            Self.retainedYouTubeMiniplayerFixtures.append((window, webView))
        }

        let loaded = expectation(description: "YouTube fallback-history fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>
                  [hidden] { display: none !important; }
                  ytm-watch, ytm-player, #player, video {
                    display: block;
                    width: 390px;
                    min-height: 220px;
                    background: black;
                  }
                </style>
              </head>
              <body>
                <button id="fixture-home-control" role="link" aria-label="YouTube Home">Home</button>
                <main id="fixture-home" hidden><h1>Home</h1></main>
                <ytm-watch id="fixture-watch">
                  <ytm-player id="fixture-player"><div id="player"><video playsinline></video></div></ytm-player>
                  <h1>Fallback history fixture</h1>
                </ytm-watch>
                <script>
                  window.__vigilFixtureFallbackClicks = 0;
                  window.__vigilFixturePopRoutes = [];
                  window.__vigilFixtureTraversalCalls = [];
                  window.__vigilFixtureOriginHistoryState = null;

                  const fixtureNativeHistoryGo = history.go.bind(history);
                  const fixtureNativeHistoryBack = history.back.bind(history);
                  const fixtureNativeHistoryReplaceState = history.replaceState.bind(history);
                  history.go = delta => {
                    window.__vigilFixtureTraversalCalls.push(`go:${delta}`);
                    if (delta < 0 && typeof window.__vigilFixturePopTo === 'function') {
                      window.__vigilFixturePopTo('/watch?v=ordinary-video');
                      return;
                    }
                    return fixtureNativeHistoryGo(delta);
                  };
                  history.back = () => {
                    window.__vigilFixtureTraversalCalls.push('back');
                    return fixtureNativeHistoryBack();
                  };

                  const fixtureHistorySignature = state => {
                    if (state === null) return 'null';
                    if (Array.isArray(state)) return `array:${JSON.stringify(state)}`;
                    if (state instanceof Date) return `date:${state.toISOString()}`;
                    if (state instanceof Map) {
                      return `map:${JSON.stringify(Array.from(state.entries()))}`;
                    }
                    return `${typeof state}:${JSON.stringify(state)}`;
                  };
                  const fixtureHistoryFactories = {
                    null: () => null,
                    primitive: () => 'fixture-primitive',
                    array: () => ['fixture', 7, { nested: true }],
                    date: () => new Date('2026-08-04T12:34:56.000Z'),
                    map: () => new Map([
                      ['alpha', 1],
                      ['nested', { ok: true }]
                    ])
                  };

                  const renderFixtureRoute = () => {
                    const isWatch = location.pathname === '/watch';
                    document.getElementById('fixture-home').hidden = isWatch;
                    document.getElementById('fixture-watch').hidden = !isWatch;
                    document.documentElement.dataset.fixtureRoute = isWatch ? 'watch' : 'home';
                  };
                  const announceFixtureRoute = () => {
                    document.dispatchEvent(new Event('yt-navigate-finish'));
                  };
                  document.getElementById('fixture-home-control').addEventListener('click', event => {
                    event.preventDefault();
                    history.pushState({ fixture: 'home' }, '', '/');
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  document.addEventListener('click', event => {
                    const link = event.target instanceof Element
                      ? event.target.closest('a.yt-simple-endpoint[href]')
                      : null;
                    if (!(link instanceof HTMLAnchorElement)) return;
                    const destination = new URL(link.href, location.href);
                    if (destination.pathname !== '/watch') return;
                    event.preventDefault();
                    window.__vigilFixtureFallbackClicks += 1;
                    history.pushState(
                      { fixture: 'fallback-watch' },
                      '',
                      `${destination.pathname}${destination.search}`
                    );
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  addEventListener('popstate', () => {
                    window.__vigilFixturePopRoutes.push(`${location.pathname}${location.search}`);
                    renderFixtureRoute();
                    announceFixtureRoute();
                  });
                  window.__vigilFixturePopTo = destination => {
                    fixtureNativeHistoryReplaceState(
                      window.__vigilFixtureOriginHistoryState,
                      '',
                      destination
                    );
                    dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
                  };
                  window.__vigilFixturePrepareHistoryCase = name => {
                    const state = fixtureHistoryFactories[name]();
                    history.replaceState(state, '', '/watch?v=ordinary-video');
                    window.__vigilFixtureOriginHistoryState = history.state;
                    window.__vigilFixtureExpectedHistorySignature = fixtureHistorySignature(history.state);
                    window.__vigilFixtureFallbackBaseline = window.__vigilFixtureFallbackClicks;
                    window.__vigilFixturePopBaseline = window.__vigilFixturePopRoutes.length;
                    window.__vigilFixtureTraversalCalls = [];
                    renderFixtureRoute();
                    return window.__vigilFixtureExpectedHistorySignature;
                  };
                  window.__vigilFixtureHistoryStateIsPreserved = () =>
                    fixtureHistorySignature(history.state)
                      === window.__vigilFixtureExpectedHistorySignature;
                  renderFixtureRoute();
                </script>
              </body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=ordinary-video"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = nil
        try await waitForJavaScriptCondition(
            "window.__vigilYouTubeParityTest != null",
            in: webView
        )

        // WKWebView currently normalizes these top-level History values to
        // null. Preserve what the platform actually stores while the optional
        // marker falls back to the verified in-memory SPA route stack.
        let cases = ["null", "primitive", "array", "date", "map"]
        for historyCase in cases {
            let preparedSignature = try await evaluateJavaScriptRetryingKnownGestureTransition(
                "window.__vigilFixturePrepareHistoryCase('\(historyCase)')",
                in: webView
            ) as? String
            let platformSignature = try XCTUnwrap(preparedSignature)

            webView.evaluateJavaScript(
                "window.__vigilYouTubeParityTest.enterMiniPlayer()",
                completionHandler: nil
            )
            try await waitForJavaScriptCondition(
                """
                location.pathname === '/'
                  && document.documentElement.dataset.fixtureRoute === 'home'
                  && document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
                """,
                in: webView
            )

            webView.evaluateJavaScript(
                "window.__vigilYouTubeParityTest.restoreMiniPlayer()",
                completionHandler: nil
            )
            try await waitForJavaScriptCondition(
                """
                location.pathname === '/watch'
                  && location.search === '?v=ordinary-video'
                  && document.documentElement.dataset.fixtureRoute === 'watch'
                  && !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
                  && document.getElementById('fixture-watch').contains(document.getElementById('fixture-player'))
                  && window.__vigilFixtureFallbackClicks === window.__vigilFixtureFallbackBaseline
                """,
                in: webView
            )
            let fallbackState = try await evaluateJavaScriptRetryingKnownGestureTransition(
                """
                ({
                  fallbackCount: window.__vigilFixtureFallbackClicks
                    - window.__vigilFixtureFallbackBaseline,
                  traversalCalls: window.__vigilFixtureTraversalCalls.join('|'),
                  popCount: window.__vigilFixturePopRoutes.length
                    - window.__vigilFixturePopBaseline,
                  route: `${location.pathname}${location.search}`,
                  playerConnected: document.getElementById('fixture-player')?.isConnected === true
                })
                """,
                in: webView
            ) as? [String: Any]
            XCTAssertEqual(fallbackState?["fallbackCount"] as? Int, 0)
            XCTAssertEqual(fallbackState?["traversalCalls"] as? String, "go:-1")
            XCTAssertEqual(fallbackState?["popCount"] as? Int, 1)
            XCTAssertEqual(fallbackState?["route"] as? String, "/watch?v=ordinary-video")
            XCTAssertEqual(fallbackState?["playerConnected"] as? Bool, true)

            let preservedState = try await evaluateJavaScriptRetryingKnownGestureTransition(
                """
                ({
                  signature: fixtureHistorySignature(history.state),
                  preserved: window.__vigilFixtureHistoryStateIsPreserved(),
                  markerAbsent: !(history.state && typeof history.state === 'object'
                    && Object.prototype.hasOwnProperty.call(
                      history.state,
                      '__vigilYouTubeMiniplayer'
                    ))
                })
                """,
                in: webView
            ) as? [String: Any]
            XCTAssertEqual(preservedState?["signature"] as? String, platformSignature)
            XCTAssertEqual(preservedState?["preserved"] as? Bool, true)
            XCTAssertEqual(preservedState?["markerAbsent"] as? Bool, true)
        }

    }

    @MainActor
    func testYouTubeInteractionExtensionWaitsForReplacementWatchBeforeRestore() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: try youtubeInteractionExtensionSource(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer {
            window.isHidden = true
            Self.retainedYouTubeMiniplayerFixtures.append((window, webView))
        }

        let loaded = expectation(description: "YouTube replacement-Watch fixture loaded")
        let navigationDelegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString(
            """
            <html>
              <head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>
                  [hidden] { display: none !important; }
                  ytm-watch, ytm-player, #player, video {
                    display: block;
                    width: 390px;
                    min-height: 220px;
                    background: black;
                  }
                </style>
              </head>
              <body>
                <button id="fixture-home-control" role="link" aria-label="YouTube Home">Home</button>
                <main id="fixture-home" hidden><h1>Home</h1></main>
                <main id="fixture-route-root">
                  <ytm-watch id="fixture-outgoing-watch" data-owner="outgoing">
                    <ytm-player id="fixture-player"><div id="player"><video playsinline></video></div></ytm-player>
                    <h1>Outgoing Watch</h1>
                  </ytm-watch>
                </main>
                <script>
                  window.__vigilFixtureNewWatchRendered = false;
                  window.__vigilFixturePlayerEnteredOutgoingDuringRestore = false;
                  window.__vigilFixtureFallbackClicks = 0;
                  window.__vigilFixtureGoCalls = [];
                  window.__vigilFixtureOutgoingWatch = document.getElementById('fixture-outgoing-watch');
                  new MutationObserver(() => {
                    if (document.documentElement.dataset.fixtureRoute === 'watch-outgoing'
                        && window.__vigilFixtureOutgoingWatch.contains(
                          document.getElementById('fixture-player')
                        )) {
                      window.__vigilFixturePlayerEnteredOutgoingDuringRestore = true;
                    }
                  }).observe(window.__vigilFixtureOutgoingWatch, {
                    childList: true,
                    subtree: true
                  });

                  const announceFixtureRoute = () => {
                    document.dispatchEvent(new Event('yt-navigate-finish'));
                  };
                  const fixtureNativeHistoryReplaceState = history.replaceState.bind(history);
                  window.__vigilFixturePopTo = destination => {
                    const state = { fixture: 'watch' };
                    const marker = history.state?.__vigilYouTubeMiniplayer;
                    if (marker && typeof marker === 'object') {
                      state.__vigilYouTubeMiniplayer = { ...marker, index: 0 };
                    }
                    fixtureNativeHistoryReplaceState(state, '', destination);
                    dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
                  };
                  const fixtureNativeHistoryGo = history.go.bind(history);
                  history.go = delta => {
                    window.__vigilFixtureGoCalls.push(delta);
                    if (delta < 0) {
                      window.__vigilFixturePopTo('/watch?v=ordinary-video');
                      return;
                    }
                    fixtureNativeHistoryGo(delta);
                  };
                  document.getElementById('fixture-home-control').addEventListener('click', event => {
                    event.preventDefault();
                    history.pushState({ fixture: 'home' }, '', '/');
                    document.getElementById('fixture-home').hidden = false;
                    window.__vigilFixtureOutgoingWatch.hidden = true;
                    document.documentElement.dataset.fixtureRoute = 'home';
                    announceFixtureRoute();
                  });
                  document.addEventListener('click', event => {
                    const link = event.target instanceof Element
                      ? event.target.closest('a.yt-simple-endpoint[href]')
                      : null;
                    if (!(link instanceof HTMLAnchorElement) || !link.hidden) return;
                    event.preventDefault();
                    window.__vigilFixtureFallbackClicks += 1;
                    const destination = new URL(link.href, location.href);
                    window.__vigilFixturePopTo(`${destination.pathname}${destination.search}`);
                  });
                  addEventListener('popstate', () => {
                    if (location.pathname !== '/watch') return;
                    const outgoingWatch = window.__vigilFixtureOutgoingWatch;
                    document.getElementById('fixture-home').hidden = true;
                    outgoingWatch.hidden = false;
                    document.documentElement.dataset.fixtureRoute = 'watch-outgoing';
                    announceFixtureRoute();
                    setTimeout(() => {
                      const newWatch = document.createElement('ytm-watch');
                      newWatch.id = 'fixture-new-watch';
                      newWatch.dataset.owner = 'new';
                      newWatch.innerHTML = `
                        <ytm-player id="fixture-replacement-player"></ytm-player>
                        <h1>Newly rendered Watch</h1>
                      `;
                      outgoingWatch.replaceWith(newWatch);
                      window.__vigilFixtureNewWatchRendered = true;
                      document.documentElement.dataset.fixtureRoute = 'watch';
                      announceFixtureRoute();
                    }, 80);
                  });
                  history.replaceState({ fixture: 'watch' }, '', location.href);
                  document.documentElement.dataset.fixtureRoute = 'watch';
                </script>
              </body>
            </html>
            """,
            baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=ordinary-video"))
        )
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = nil
        try await waitForJavaScriptCondition(
            "window.__vigilYouTubeParityTest != null",
            in: webView
        )

        webView.evaluateJavaScript(
            "window.__vigilYouTubeParityTest.enterMiniPlayer()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            location.pathname === '/'
              && document.documentElement.dataset.fixtureRoute === 'home'
              && document.documentElement.dataset.vigilYoutubeMiniplayer === 'true'
            """,
            in: webView
        )
        webView.evaluateJavaScript(
            "window.__vigilYouTubeParityTest.restoreMiniPlayer()",
            completionHandler: nil
        )
        try await waitForJavaScriptCondition(
            """
            window.__vigilFixtureNewWatchRendered === true
              && document.documentElement.dataset.fixtureRoute === 'watch'
              && !document.documentElement.hasAttribute('data-vigil-youtube-miniplayer')
              && document.getElementById('fixture-new-watch')?.contains(
                document.getElementById('fixture-player')
              ) === true
              && document.querySelectorAll('ytm-player, ytd-player').length === 1
              && window.__vigilFixtureFallbackClicks === 0
            """,
            in: webView
        )
        let restoredState = try await evaluateJavaScriptRetryingKnownGestureTransition(
            """
            ({
              route: `${location.pathname}${location.search}`,
              outgoingDisconnected: window.__vigilFixtureOutgoingWatch.isConnected === false,
              skippedOutgoing: !window.__vigilFixturePlayerEnteredOutgoingDuringRestore,
              newOwner: document.getElementById('fixture-player')
                ?.closest('ytm-watch, ytd-watch-flexy')?.dataset.owner || '',
              playerConnected: document.getElementById('fixture-player')?.isConnected === true,
              replacementRemoved: document.getElementById('fixture-replacement-player') == null,
              playerCount: document.querySelectorAll('ytm-player, ytd-player').length,
              shellRemoved: document.getElementById('vigil-youtube-miniplayer-shell') == null,
              fallbackClicks: window.__vigilFixtureFallbackClicks,
              goCalls: window.__vigilFixtureGoCalls.join('|')
            })
            """,
            in: webView
        ) as? [String: Any]
        XCTAssertEqual(restoredState?["route"] as? String, "/watch?v=ordinary-video")
        XCTAssertEqual(restoredState?["outgoingDisconnected"] as? Bool, true)
        XCTAssertEqual(restoredState?["skippedOutgoing"] as? Bool, true)
        XCTAssertEqual(restoredState?["newOwner"] as? String, "new")
        XCTAssertEqual(restoredState?["playerConnected"] as? Bool, true)
        XCTAssertEqual(restoredState?["replacementRemoved"] as? Bool, true)
        XCTAssertEqual(restoredState?["playerCount"] as? Int, 1)
        XCTAssertEqual(restoredState?["shellRemoved"] as? Bool, true)
        XCTAssertEqual(restoredState?["fallbackClicks"] as? Int, 0)
        XCTAssertEqual(restoredState?["goCalls"] as? String, "-1")
    }

    #endif

    func testYouTubeInteractionExtensionHasNoMiniplayerPath() throws {
        let source = try youtubeInteractionExtensionSource()
        XCTAssertFalse(source.contains("youtubeMinimize"))
        XCTAssertFalse(source.contains("__vigilExitNativeYouTubeMiniPlayer"))
        XCTAssertFalse(source.localizedCaseInsensitiveContains("miniplayer"))
        XCTAssertTrue(source.contains("enterFullscreen"))
        XCTAssertTrue(source.contains("dy >= 0"))
    }

    @MainActor
    func testYouTubeInteractionExtensionIdentifiersRemainStable() {
        XCTAssertEqual(
            YouTubeSafariSession.contentBlockerIdentifier(appBundleIdentifier: "tech.caseline.vigil.instagram"),
            "tech.caseline.vigil.instagram.shorts-blocker"
        )
        XCTAssertEqual(
            YouTubeSafariSession.interactionExtensionIdentifier(appBundleIdentifier: "tech.caseline.vigil.instagram"),
            "tech.caseline.vigil.instagram.youtube-controls"
        )
    }

    @MainActor
    func testFocusedWebInteractionExtensionKeepsShortsAndMatureRevealsUnavailable() throws {
        let source = try youtubeInteractionExtensionSource()
        let context = try XCTUnwrap(JSContext())
        context.setObject(source, forKeyedSubscript: "source" as NSString)
        context.evaluateScript("new Function(source)")
        XCTAssertNil(context.exception, context.exception?.toString() ?? "YouTube interaction script did not parse")
        XCTAssertTrue(source.contains("recoverFromShorts"))
        XCTAssertTrue(source.contains(
            "const focusedEntryURL = 'https://m.youtube.com/feed/subscriptions'"
        ))
        XCTAssertTrue(source.contains("location.replace(focusedEntryURL)"))
        XCTAssertTrue(source.contains("location.assign(focusedEntryURL)"))
        XCTAssertTrue(source.contains("event.stopImmediatePropagation()"))
        XCTAssertTrue(source.contains("installMatureContentInterlock"))
        XCTAssertTrue(source.contains("data-vigil-mature-control"))
        XCTAssertTrue(source.contains("data-vigil-mature-content"))
        XCTAssertTrue(source.contains("const PLAYER_RESPONSE_PATHS"))
        XCTAssertTrue(source.contains("window.fetch = new Proxy(nativeFetch"))
        XCTAssertTrue(source.contains("window.XMLHttpRequest = class extends NativeXHR"))
        XCTAssertTrue(source.contains("for (const key of ['ytInitialPlayerResponse', 'ytInitialData', 'ytplayer']) installInitialPlayerResponseGuard(key)"))
        XCTAssertTrue(source.contains("'ytInitialPlayerResponse'"))
        XCTAssertTrue(source.contains("const MORE_VIDEOS_ATTRIBUTE"))
        XCTAssertTrue(source.contains(".ytp-more-videos-button"))
        XCTAssertTrue(source.contains(".ytp-more-videos-view"))
        XCTAssertTrue(source.contains(".ytp-fullscreen-grid"))
        XCTAssertTrue(source.contains("ytm-fullscreen-related-videos-entry-point-view-model"))
        XCTAssertTrue(source.contains(".ytmFullscreenRelatedVideosEntryPointViewModelHost"))
        XCTAssertTrue(source.contains(".fullscreen-watch-next-entrypoint-wrapper"))
        XCTAssertTrue(source.contains(".fullscreen-more-videos-endpoint"))
        XCTAssertTrue(source.contains(".fullscreen-recommendations-wrapper"))
        XCTAssertTrue(source.contains(".ytFullscreenVideoRecommendationsHost"))
        XCTAssertFalse(source.contains("player-fullscreen-controls .fullscreen-controls"))
        XCTAssertTrue(source.contains("moreVideosAllowedForState"))
        XCTAssertTrue(source.contains(".ytp-ad-skip-button-modern"))
        XCTAssertTrue(source.contains("ytd-in-feed-ad-layout-renderer"))
        XCTAssertFalse(source.contains("'[data-is-ad=\"true\"]'"))
        XCTAssertFalse(source.contains("'.ytp-ad-overlay-container'"))
        XCTAssertFalse(source.contains("'.ytp-ad-player-overlay'"))
        XCTAssertFalse(source.contains("video.playbackRate = 16"))
        XCTAssertFalse(source.contains("video.currentTime = duration"))
        XCTAssertFalse(source.contains("seekTo("))
        XCTAssertFalse(source.contains("loadVideoById("))
        XCTAssertFalse(source.contains("youtubeMinimize"))
        XCTAssertFalse(source.localizedCaseInsensitiveContains("miniplayer"))
        XCTAssertFalse(source.contains("accounts.google.com"))
        XCTAssertEqual(
            SocialWebViewStore.youtubePlaybackPositionNamespace,
            "VigilSocial.youtube.position.v2"
        )

        let manifestURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("VigilYouTubeInteractionExtension/Resources/manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(
            manifest["host_permissions"] as? [String],
            [
                "https://youtube.com/*",
                "https://www.youtube.com/*",
                "https://m.youtube.com/*",
                "https://reddit.com/*",
                "https://*.reddit.com/*",
                "https://redd.it/*",
                "https://*.redd.it/*",
                "https://x.com/*",
                "https://*.x.com/*",
                "https://twitter.com/*",
                "https://*.twitter.com/*",
                "http://*/*",
                "https://*/*"
            ]
        )
        let contentScripts = try XCTUnwrap(manifest["content_scripts"] as? [[String: Any]])
        let groups = try contentScripts.map { try XCTUnwrap($0["js"] as? [String]) }
        XCTAssertEqual(groups, [
            ["reddit-child-lock.js", "youtube-parity.js"], ["youtube-bridge.js"], ["youtube-limits.js"],
            ["search-guard.js", "media-child-lock.js"], ["reddit-review-guard.js"], ["youtube-player-response.js"]
        ])
        let hosts = try XCTUnwrap(manifest["host_permissions"] as? [String])
        let youtube = Array(hosts.prefix(3)) + ["https://youtube-nocookie.com/*", "https://www.youtube-nocookie.com/*"]
        for (group, scripts) in zip(contentScripts, groups) {
            let parity = scripts.contains("youtube-parity.js")
            let player = scripts.contains("youtube-player-response.js")
            let expected = parity ? Array(hosts.dropLast(2))
                : (player || scripts.contains("youtube-limits.js") ? youtube : Array(hosts.suffix(2)))
            XCTAssertEqual(group["matches"] as? [String], expected)
            XCTAssertEqual(group["run_at"] as? String, "document_start")
            XCTAssertEqual(group["all_frames"] as? Bool, !parity)
            XCTAssertEqual(group["world"] as? String, player ? "MAIN" : nil)
        }
    }

    #if DEBUG
    func testYouTubeWKAuthDiagnosticRequiresExplicitLaunchOptIn() {
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.isRequested(arguments: []))
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.isRequested(arguments: ["VigilSocial"]))
        XCTAssertTrue(YouTubeWKAuthDiagnosticActivation.isRequested(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument
        ]))
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.shouldAutoLoad(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.autoLoadArgument
        ]))
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.shouldAutoLoad(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument
        ]))
        XCTAssertTrue(YouTubeWKAuthDiagnosticActivation.shouldAutoLoad(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument,
            YouTubeWKAuthDiagnosticActivation.autoLoadArgument
        ]))
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.startsAtYouTube(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument,
            YouTubeWKAuthDiagnosticActivation.youtubeEntryArgument
        ]))
        XCTAssertTrue(YouTubeWKAuthDiagnosticActivation.startsAtYouTube(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument,
            YouTubeWKAuthDiagnosticActivation.autoLoadArgument,
            YouTubeWKAuthDiagnosticActivation.youtubeEntryArgument
        ]))
        XCTAssertFalse(YouTubeWKAuthDiagnosticActivation.usesUnsupportedSafariSuffix(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument,
            YouTubeWKAuthDiagnosticActivation.safariSuffixArgument
        ]))
        XCTAssertTrue(YouTubeWKAuthDiagnosticActivation.usesUnsupportedSafariSuffix(arguments: [
            "VigilSocial",
            YouTubeWKAuthDiagnosticActivation.optInArgument,
            YouTubeWKAuthDiagnosticActivation.autoLoadArgument,
            YouTubeWKAuthDiagnosticActivation.safariSuffixArgument
        ]))
    }

    @MainActor
    func testYouTubeWKAuthDiagnosticUsesPristinePersistentScriptlessWebKit() {
        let session = YouTubeWKAuthDiagnosticSession()
        let configuration = session.webView.configuration

        XCTAssertTrue(configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(configuration.userContentController.userScripts.isEmpty)
        XCTAssertEqual(configuration.applicationNameForUserAgent, WKWebViewConfiguration().applicationNameForUserAgent)
        XCTAssertTrue((session.webView.customUserAgent ?? "").isEmpty)

        let suffixSession = YouTubeWKAuthDiagnosticSession(
            useUnsupportedSafariSuffix: true
        )
        XCTAssertEqual(
            suffixSession.webView.configuration.applicationNameForUserAgent,
            "Version/17.0 Safari/605.1.15"
        )
        XCTAssertTrue((suffixSession.webView.customUserAgent ?? "").isEmpty)
    }

    @MainActor
    func testYouTubeWKAuthDiagnosticLogsOnlySanitizedHostsAndKeepsShortsBlocked() throws {
        let sensitive = try XCTUnwrap(URL(
            string: "https://accounts.google.com/ServiceLogin/private/email@example.com?code=secret#token"
        ))
        let label = YouTubeWKAuthDiagnosticSession.safeHostLabel(for: sensitive)

        XCTAssertEqual(label, "accounts.google.com")
        XCTAssertFalse(label.contains("private"))
        XCTAssertFalse(label.contains("email"))
        XCTAssertFalse(label.contains("secret"))
        XCTAssertTrue(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: sensitive))
        XCTAssertTrue(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID?ssdc=private")
        )))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/Other")
        )))
        XCTAssertTrue(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/SetSID/")
        )))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.youtube.com/accounts/%53etSID")
        )))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://m.youtube.com/shorts/audit")
        )))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://example.com/ServiceLogin")
        )))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: try XCTUnwrap(
            URL(string: "https://accounts.google.com:8443/ServiceLogin")
        )))
        let aboutBlank = try XCTUnwrap(URL(string: "about:blank"))
        XCTAssertFalse(YouTubeWKAuthDiagnosticSession.allowsNavigation(to: aboutBlank))
        XCTAssertTrue(YouTubeWKAuthDiagnosticSession.allowsNavigation(
            to: aboutBlank,
            permitsAboutBlankSubframe: true
        ))
    }
    #endif

    @MainActor
    func testYouTubeFlaggedCommentAndVideoCardLeaveChannelUsable() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defer { defaults.removePersistentDomain(forName: #function) }
        let store = SocialWebViewStore(defaults: defaults, fixedService: .youtube, loadInitialPages: false)
        let webView = store.webView(for: .youtube)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = UIWindow(frame: webView.frame)
        let controller = UIViewController()
        controller.view.addSubview(webView)
        window.rootViewController = controller
        window.isHidden = false
        defer { webView.navigationDelegate = nil; webView.stopLoading(); window.isHidden = true }
        webView.loadHTMLString("""
          <style>yt-page-header-view-model {display:block}</style>
          <yt-page-header-view-model>EWU Crime Storytime</yt-page-header-view-model>
          <yt-lockup-view-model id="good">Donut Operator investigates a shooting</yt-lockup-view-model>
          <yt-lockup-view-model id="bad">Pornhub</yt-lockup-view-model>
          <ytm-comment-renderer id="comment">OnlyFans</ytm-comment-renderer>
          <ytm-comment-renderer id="ordinary">Thanks for covering this case.</ytm-comment-renderer>
          """, baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/@channel/videos")))
        for _ in 0..<150 {
            if store.health[.youtube] == .ready,
               try await webView.evaluateJavaScript("!document.getElementById('bad') && !document.getElementById('comment')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        let usable = try await webView.evaluateJavaScript("""
          document.documentElement.dataset.vigilPageVerdict === 'safe'
            && !!document.getElementById('good') && !!document.getElementById('ordinary')
            && !document.getElementById('bad') && !document.getElementById('comment')
          """) as? Bool
        XCTAssertEqual(usable, true)
        XCTAssertEqual(store.health[.youtube], .ready)

        _ = try await webView.evaluateJavaScript("document.querySelector('yt-page-header-view-model').textContent = 'Pornhub'")
        for _ in 0..<100 {
            if try await webView.evaluateJavaScript("document.documentElement.dataset.vigilPageVerdict === 'sensitive'") as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(60))
        }
        XCTFail("Explicit primary channel content must still be concealed")
    }

    @MainActor
    func testYouTubeCommentsScrollWithoutCoveringTheWatchPageOrShowingAds() async throws {
        let suite = #function
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SocialWebViewStore(defaults: defaults, fixedService: .youtube, loadInitialPages: false)
        let webView = store.webView(for: .youtube)
        webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = UIWindow(frame: webView.frame)
        let viewController = UIViewController()
        viewController.view.addSubview(webView)
        window.rootViewController = viewController
        window.isHidden = false
        defer { webView.navigationDelegate = nil; webView.stopLoading(); window.isHidden = true }
        webView.loadHTMLString("""
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          ytm-watch, yt-video-metadata-carousel-view-model, ytm-engagement-panel-section-list-renderer,
          ytm-comment-renderer, ytm-comment-replies-renderer { display: block; }
          [hidden] { display: none !important; }
          #rows { height: 160px; overflow: auto; }
          .long-thread { height: 750px; }
        </style>
        <ytm-watch id="watch">
          <yt-video-metadata-carousel-view-model id="comments-carousel" role="button" aria-label="Commentaires">
            <yt-carousel-item-view-model>
              <yt-comment-teaser-carousel-item-view-model>Commentaires</yt-comment-teaser-carousel-item-view-model>
            </yt-carousel-item-view-model>
          </yt-video-metadata-carousel-view-model>
        </ytm-watch>
        <panel-container><ytm-engagement-panel>
          <ytm-engagement-panel-section-list-renderer id="panel" hidden>
            <button id="close" aria-label="Close comments">Close</button>
            <div id="rows">
              <ytm-compact-promoted-video-renderer id="top-ad">Sponsored</ytm-compact-promoted-video-renderer>
              <yt-lockup-view-model id="marked-ad"><span class="ytBadgeShapePromoted">Publicité</span></yt-lockup-view-model>
              <ytm-comment-renderer id="pinned">
                <ytw-pinned-comment-badge-renderer>Pinned by the author</ytw-pinned-comment-badge-renderer>
                A regular comment about the sponsor.
              </ytm-comment-renderer>
              <ytm-comment-replies-renderer id="replies" class="long-thread">Thread replies</ytm-comment-replies-renderer>
            </div>
          </ytm-engagement-panel-section-list-renderer>
        </ytm-engagement-panel></panel-container>
        <script>
          const watch = document.getElementById('watch'), panel = document.getElementById('panel');
          const push = () => window.dispatchEvent(new CustomEvent('engagement-panel-push', {
            detail: {identifier: 'engagement-panel-comments-section'}
          }));
          document.getElementById('comments-carousel').onclick = push;
          window.addEventListener('engagement-panel-push', () => {
            document.body.setAttribute('engagement-panel-open', '');
            watch.setAttribute('aria-hidden', 'true');
            watch.inert = true;
            panel.hidden = false;
          });
          document.getElementById('close').onclick = () => {
            document.body.removeAttribute('engagement-panel-open');
            watch.removeAttribute('aria-hidden');
            watch.inert = false;
            panel.hidden = true;
          };
        </script>
        """, baseURL: try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=fixture")))

        for _ in 0..<80 where store.health[.youtube] != .ready {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(store.health[.youtube], .ready)
        let result = try await webView.evaluateJavaScript("""
        (() => {
          const hidden = id => getComputedStyle(document.getElementById(id)).display === 'none';
          const carouselVisible = !hidden('comments-carousel');
          document.getElementById('comments-carousel').click();
          const rows = document.getElementById('rows');
          rows.scrollTop = 300;
          rows.insertAdjacentHTML('beforeend', '<ytm-promoted-sparkles-text-search-renderer id="late-ad">Ad</ytm-promoted-sparkles-text-search-renderer><ytm-comment-renderer id="late-comment">Another comment</ytm-comment-renderer>');
          return {
            carouselVisible,
            opened: !hidden('panel') && watch.inert,
            scrollable: rows.scrollTop >= 300,
            adsHidden: ['top-ad', 'marked-ad', 'late-ad'].every(hidden),
            commentsVisible: ['pinned', 'replies', 'late-comment'].every(id => !hidden(id))
          };
        })()
        """)
        let checks = try XCTUnwrap(result as? [String: Bool])
        for key in ["carouselVisible", "opened", "scrollable", "adsHidden", "commentsVisible"] {
            XCTAssertEqual(checks[key], true, key)
        }
        // Keep the background out of the health probe through the watch grace
        // period and the adapter's delayed startup recheck.
        try await Task.sleep(for: .seconds(7))
        XCTAssertEqual(store.health[.youtube], .ready)
        let closed = try await webView.evaluateJavaScript("""
          document.getElementById('close').click();
          panel.hidden && !watch.inert && !watch.hasAttribute('aria-hidden');
        """) as? Bool
        XCTAssertEqual(closed, true)
    }

    @MainActor
    func testYouTubeAdBlockerRulesCompileWithYouTubeScope() async throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VigilYouTubeShortsBlocker/blockerList.json")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(source.utf8)) as? [[String: Any]])
        let adRules = rules.filter {
            guard let filter = ($0["trigger"] as? [String: Any])?["url-filter"] as? String else { return false }
            return ["pagead", "api/stats/ads", "doubleclick", "googlesyndication", "googleadservices"].contains { filter.contains($0) }
        }
        XCTAssertEqual(adRules.count, 5)
        XCTAssertTrue(adRules.allSatisfy { ($0["trigger"] as? [String: Any])?["if-domain"] as? [String] != nil })
        let store = WKContentRuleListStore.default()!
        let identifier = "vigil-youtube-ad-rules-test"
        let compiled = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source)
        XCTAssertEqual(compiled?.identifier, identifier)
        try await store.removeContentRuleList(forIdentifier: identifier)
    }

    @MainActor
    func testYouTubeWatchStartsWithNativeSubtitlesOff() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: try youtubeInteractionExtensionSource(), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Caption fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        web.navigationDelegate = delegate
        defer { withExtendedLifetime(delegate) { web.navigationDelegate = nil } }
        web.loadHTMLString("<div id='movie_player'><video></video></div>",
                           baseURL: URL(string: "https://m.youtube.com/watch?v=abcdefghijk"))
        await fulfillment(of: [loaded], timeout: 5)
        let result = try await web.evaluateJavaScript("""
        (() => {
          const video = document.querySelector('video');
          const cc = video.addTextTrack('subtitles', 'Arabic', 'ar');
          cc.mode = 'showing';
          video.dispatchEvent(new Event('playing'));
          const initial = cc.mode;
          cc.mode = 'showing';
          video.dispatchEvent(new Event('webkitendfullscreen'));
          return [initial, cc.mode, JSON.parse(sessionStorage.getItem('yt-player-caption-persistence')).data];
        })()
        """) as? [String]
        XCTAssertEqual(result, ["disabled", "disabled", "false"])
    }

    private func youtubeInteractionExtensionSource() throws -> String {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("VigilYouTubeInteractionExtension/Resources/youtube-parity.js")
        let responseURL = sourceURL.deletingLastPathComponent()
            .appendingPathComponent("youtube-player-response.js")
        return try String(contentsOf: responseURL, encoding: .utf8) + "\n"
            + String(contentsOf: sourceURL, encoding: .utf8)
    }

    @MainActor
    private func waitForMediaCandidate(
        in messageHandler: FixtureScriptMessageHandler,
        excludingToken: String? = nil,
        kind: String? = nil
    ) async throws -> [String: Any] {
        for _ in 0..<120 {
            if let candidate = messageHandler.messages.first(where: {
                guard $0["type"] as? String == "mediaCandidate" else { return false }
                if let excludingToken, $0["token"] as? String == excludingToken { return false }
                if let kind, $0["kind"] as? String != kind { return false }
                return true
            }) {
                return candidate
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw NSError(
            domain: "VigilSocialTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for a mediaCandidate bridge message"]
        )
    }

    @MainActor
    private func evaluateJavaScriptWithCompletion(
        _ source: String,
        in webView: WKWebView
    ) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(source) { value, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: value)
                }
            }
        }
    }

    @MainActor
    private func evaluateJavaScriptRetryingKnownGestureTransition(
        _ source: String,
        in webView: WKWebView
    ) async throws -> Any? {
        var lastTransientFailure: Error?
        for _ in 0..<120 {
            do {
                return try await evaluateJavaScriptWithCompletion(source, in: webView)
            } catch {
                guard isKnownGestureDeinitTransition(error) else {
                    throw error
                }
                lastTransientFailure = error
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        throw NSError(
            domain: "VigilSocialTests",
            code: 3,
            userInfo: [
                NSLocalizedDescriptionKey: """
                Gesture transition retries were exhausted for JavaScript: \(source). \
                Last failure: \(String(describing: lastTransientFailure))
                """
            ]
        )
    }

    private func isKnownGestureDeinitTransition(_ error: Error) -> Bool {
        let description = String(describing: error)
        return description.contains("InvalidTransition {")
            && description.contains("phase: idle")
            && description.contains("targetPhase: failed(deinit)")
    }

    @MainActor
    private func waitForJavaScriptCondition(
        _ condition: String,
        in webView: WKWebView
    ) async throws {
        var transientFailureCount = 0
        var lastTransientFailure = ""
        for _ in 0..<120 {
            do {
                if try await evaluateJavaScriptWithCompletion(condition, in: webView) as? Bool == true {
                    return
                }
            } catch {
                guard isKnownGestureDeinitTransition(error) else {
                    throw error
                }
                transientFailureCount += 1
                lastTransientFailure = String(describing: error)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let diagnostic = try? await evaluateJavaScriptWithCompletion(
            """
            JSON.stringify({
              href: location.href,
              route: document.documentElement.dataset.fixtureRoute || '',
              mini: document.documentElement.dataset.vigilYoutubeMiniplayer || '',
              historyLength: history.length,
              historyState: history.state,
              popRoutes: window.__vigilFixturePopRoutes || [],
              traversalCalls: window.__vigilFixtureTraversalCalls || [],
              goCalls: window.__vigilFixtureGoCalls || [],
              shellClicks: window.__vigilFixtureShellClicks || 0
            })
            """,
            in: webView
        )
        throw NSError(
            domain: "VigilSocialTests",
            code: 2,
            userInfo: [
                NSLocalizedDescriptionKey: """
                Timed out waiting for JavaScript condition: \(condition). \
                Known transient gesture failures: \(transientFailureCount). \
                Last transient failure: \(lastTransientFailure). \
                Diagnostic: \(String(describing: diagnostic))
                """
            ]
        )
    }

    @MainActor
    private func resolve(
        _ candidate: [String: Any],
        as verdict: ContentSafetyVerdict,
        in webView: WKWebView
    ) async throws {
        let arguments = [
            try XCTUnwrap(candidate["documentID"] as? String),
            try XCTUnwrap(candidate["id"] as? String),
            try XCTUnwrap(candidate["token"] as? String),
            verdict.rawValue
        ]
        let encoded = try JSONSerialization.data(withJSONObject: arguments)
        let literal = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        _ = try await webView.evaluateJavaScript("window.__vigilResolveMedia(...\(literal))")
    }

    private func javaScriptLiteral(_ value: String) throws -> String {
        let encoded = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        return try XCTUnwrap(String(data: encoded, encoding: .utf8))
    }
}

private struct StubMediaClassifier: MediaSafetyClassifying {
    let verdict: ContentSafetyVerdict
    func classify(imageData: Data) async -> ContentSafetyVerdict { verdict }
}

private struct DelayedMediaClassifier: MediaSafetyClassifying {
    func classify(imageData: Data) async -> ContentSafetyVerdict {
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        return .safe
    }
}

private actor HangingFirstFourMediaClassifier: MediaSafetyClassifying {
    private var callCount = 0

    func classify(imageData: Data) async -> ContentSafetyVerdict {
        callCount += 1
        if callCount <= 4 {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(400)) {
                    continuation.resume()
                }
            }
        }
        return .safe
    }
}

private final class FixtureLocatedTouch: UITouch {
    var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
}

private final class FixtureScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private(set) var messages: [[String: Any]] = []

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        messages.append(body)
    }
}


@MainActor
private final class ReferenceSearchDocumentServer: NSObject, WKNavigationDelegate {
    let store: SocialWebViewStore
    let page: String
    let destination: String
    private var serving = false
    private(set) var openedCount = 0
    init(store: SocialWebViewStore, page: String, destination: String) {
        self.store = store; self.page = page; self.destination = destination
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        // Run the real host's native approval check. Only the destination's
        // server document is substituted, after policy permits the load.
        store.webView(webView, decidePolicyFor: action, preferences: preferences) { [self] policy, prefs in
            if policy == .allow, !serving, let url = action.request.url,
               url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == destination.trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
                serving = true; openedCount += 1
                decisionHandler(.cancel, prefs)
                DispatchQueue.main.async { [self] in webView.loadHTMLString(page, baseURL: url) }
            } else { decisionHandler(policy, prefs) }
        }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        store.webView(webView, didStartProvisionalNavigation: navigation)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        store.webView(webView, didCommit: navigation)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        store.webView(webView, didFinish: navigation)
    }
}

private final class FixtureNavigationDelegate: NSObject, WKNavigationDelegate {
    private let completion: () -> Void
    private var completed = false

    init(completion: @escaping () -> Void) {
        self.completion = completion
    }

    private func completeOnce() {
        guard !completed else { return }
        completed = true
        completion()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        completeOnce()
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation?,
        withError error: Error
    ) {
        completeOnce()
    }
}

private final class StoryAdvanceNavigationProbe: NSObject, WKNavigationDelegate {
    private(set) var paths: [String] = []

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url { paths.append(url.path) }
        decisionHandler(.cancel)
    }
}

private final class RoutePolicyNavigationDelegate: NSObject, WKNavigationDelegate {
    private let expectedHost: String
    private let expectedPath: String
    private let expectation: XCTestExpectation
    private(set) var matchedURL: URL?

    init(expectedHost: String, expectedPath: String, expectation: XCTestExpectation) {
        self.expectedHost = expectedHost
        self.expectedPath = expectedPath
        self.expectation = expectation
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url,
              navigationAction.targetFrame?.isMainFrame != false,
              url.host == expectedHost,
              url.path == expectedPath else {
            decisionHandler(.allow)
            return
        }
        if matchedURL == nil {
            matchedURL = url
            expectation.fulfill()
        }
        decisionHandler(.cancel)
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramPhotoZoomAndRecipientKeyboardConfiguration() async throws {
        let instagram = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false,
                                          websiteDataStore: .nonPersistent())
        let webView = instagram.webView(for: .instagram)
        XCTAssertFalse(webView.configuration.ignoresViewportScaleLimits)
        XCTAssertTrue(webView is InstagramWebView)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        webView.frame = window.bounds
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        defer { webView.removeFromSuperview(); window.isHidden = true }
        let loaded = expectation(description: "Instagram zoom configuration fixture")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<html><head><meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=5'></head><body>Photo zoom</body></html>",
                               baseURL: URL(string: "https://www.instagram.com/p/ZoomTest/"))
        await fulfillment(of: [loaded], timeout: 5)
        webView.setNeedsLayout()
        webView.layoutIfNeeded()
        XCTAssertEqual(webView.scrollView.pinchGestureRecognizer?.isEnabled, false,
                       "Post zoom must enlarge the photo without scaling Instagram's viewport")
        webView.navigationDelegate = nil
        XCTAssertEqual(webView.scrollView.keyboardDismissMode, .none,
                       "Recipient sheet layout changes must not interactively dismiss the search keyboard")
        let youtube = SocialWebViewStore(fixedService: .youtube, loadInitialPages: false,
                                        websiteDataStore: .nonPersistent())
        XCTAssertFalse(youtube.webView(for: .youtube).configuration.ignoresViewportScaleLimits)
        XCTAssertEqual(youtube.webView(for: .youtube).scrollView.keyboardDismissMode, .interactive)
    }

    @MainActor
    func testInstagramCurrentRelayFriendshipPathDoesNotDependOnLegacySearch() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Current Instagram client fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><script>
            window.fixtureBatchIDs = [];
            window.require = name => {
              if (name === 'CometRelay') return { fetchQuery: (_environment, query, variables) => ({toPromise: async () => query.fragment.selections[0]?.kind !== 'LinkedField' ? {__id:'client:root',__fragments:{}} : ({
                xdt_api__v1__fbsearch__topsearch_connection: { users: [{user:{
                  username: variables.data.query, pk: 'pk-' + variables.data.query, id: 'opaque-relay-id'
                }}] }
              })}) };
              if (name === 'PolarisRelayEnvironment') return {default:{}};
              if (name === 'PolarisSearchBoxRefetchableQuery.graphql') return {
                params:{id:'fixture-persisted-query'},
                fragment:{selections:[{kind:'FragmentSpread',name:'PolarisSearchBoxContainer_topsearch'}]},
                operation:{selections:[{kind:'LinkedField',name:'xdt_api__v1__fbsearch__topsearch_connection'}]}
              };
              if (name === 'PolarisInstapi') return { apiPost: async (path, options) => {
                const id = options.body.user_ids;
                fixtureBatchIDs.push(id);
                return {data:{friendship_statuses:{[id]:{following:true,followed_by:id==='pk-friend'}}}};
              }};
              throw new Error('Unknown module');
            };
            window.fetch = async () => { throw new Error('Legacy REST is unavailable'); };
            </script></head><body>
            <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
            <main><div role="list">
              <a id="friend-story" href="/stories/friend/1/"><img alt="friend's profile picture"></a>
              <a id="other-story" href="/stories/other/1/"><img alt="other's profile picture"></a>
            </div>
            <article id="friend-post"><a href="/friend/">friend</a></article>
            <article id="other-post"><a href="/other/">other</a></article></main>
            </body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        try await waitForJavaScriptCondition("document.getElementById('friend-post').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
        let state = try await webView.evaluateJavaScript(#"""
            (() => [
              getComputedStyle(document.getElementById('friend-post')).display !== 'none',
              document.getElementById('friend-story').dataset.vigilInstagramStoryRelationship === 'friend',
              getComputedStyle(document.getElementById('other-post')).display === 'none',
              document.getElementById('other-story').dataset.vigilInstagramStoryRelationship === 'other',
              fixtureBatchIDs.includes('pk-friend') && !fixtureBatchIDs.includes('opaque-relay-id')
            ])()
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true, true, true])
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramRecipientSearchWrapperKeepsNativeTouchAndFocus() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.controlsScript(for: .instagram),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        defer { webView.removeFromSuperview(); window.isHidden = true }
        let loaded = expectation(description: "Recipient search fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><body><main><div role="dialog" id="viewer">
            <article><a href="/reel/Shared123/"><video src="/original.mp4"></video></a></article>
            <button aria-label="Next reel" id="next">Next</button>
            <div role="dialog"><div role="button" id="search-wrap"><input placeholder="Search" id="search"></div>
            <button id="recipient">Friend</button></div></div></main>
            <script>window.fixturePresses=[];for(const id of ['search-wrap','recipient','next'])
              document.getElementById(id).addEventListener('pointerdown',()=>fixturePresses.push(id));</script>
            </body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let state = try await webView.evaluateJavaScript(#"""
            (() => {
              for (const id of ['search-wrap','recipient','next']) document.getElementById(id).dispatchEvent(
                new PointerEvent('pointerdown',{bubbles:true,cancelable:true,pointerType:'touch',isPrimary:true}));
              document.getElementById('search').focus();
              document.getElementById('search').value='a distant friend';
              return [fixturePresses.join(',')==='search-wrap,recipient', document.activeElement.id==='search',
                getComputedStyle(document.getElementById('search-wrap')).touchAction==='auto',
                getComputedStyle(document.getElementById('next')).touchAction==='pinch-zoom'];
            })()
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true, true])
        _ = try await webView.evaluateJavaScript("history.pushState({}, '', '/reel/Other/');")
        let route = try await webView.evaluateJavaScript("location.pathname") as? String
        XCTAssertEqual(route, "/reel/Shared123/", "Recipient search must not release shared Reel containment")
        webView.navigationDelegate = nil
    }
}

extension VigilSocialTests {
    @MainActor
    private func instagramRepairFixture(_ html: String, path: String = "/", safetyBootstrap: Bool = false) async throws -> WKWebView {
        let controller = WKUserContentController()
        if safetyBootstrap {
            controller.addUserScript(WKUserScript(source: DOMAdapters.contentFilterBootstrap(for: .conceal),
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Instagram repair fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.instagram.com\(path)")!)
        await fulfillment(of: [loaded], timeout: 5)
        webView.navigationDelegate = nil
        return webView
    }

    @MainActor
    func testInstagramProfileDocumentFallbackVerifiesExactIdentity() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><script>
            window.require = name => {
              if(name !== 'PolarisInstapi') throw new Error('unavailable module');
              return {apiPost:async (_path,options)=>{const id=options.body.user_ids;
                return {data:{friendship_statuses:{[id]:{following:true,followed_by:id==='pk-friend'}}}};}};
            };
            window.fetch = async input => {
              const path = new URL(input, location.href).pathname;
              if(path==='/friend/' || path==='/other/') {
                const username=path.split('/')[1];
                const json={decoy:{username:'lookalike',pk:'wrong',friendship_status:{following:true,followed_by:true}},
                  exact:{username,pk:'pk-'+username}};
                return {ok:true,text:async()=>'<html><script type="application/json">'+JSON.stringify(json)+'</scr'+'ipt></html>'};
              }
              return {ok:false,status:429};
            };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div role="list"><a id="story" href="/stories/friend/1/"><img alt="friend's profile picture"></a></div>
            <article id="friend"><a href="/friend/">Friend</a></article>
            <article id="other"><a href="/other/">Other</a></article></main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('friend').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
        let state = try await webView.evaluateJavaScript("""
            [document.getElementById('story').dataset.vigilInstagramStoryRelationship === 'friend',
             document.getElementById('other').dataset.vigilInstagramHomeRelationship === 'other',
             getComputedStyle(document.getElementById('other')).display === 'none']
            """) as? [Bool]
        XCTAssertEqual(state, [true, true, true])
    }

    @MainActor
    func testInstagramUnavailableRelationshipCannotBorrowLookalikeOrCacheDenial() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><script>
            window.fetch=async input=>{
              if(String(input).includes('web_profile_info')) return {ok:true,json:async()=>({user:{
                username:'lookalike',pk:'wrong',friendship_status:{following:true,followed_by:true}
              }})};
              return {ok:false,status:429};
            };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav>
            <main><article id="post"><a href="/friend/">Friend</a></article></main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('post').dataset.vigilInstagramHomeRelationship === 'unavailable'", in: webView)
        let state = try await webView.evaluateJavaScript("""
            [getComputedStyle(document.getElementById('post')).display === 'none',
             !sessionStorage.getItem('vigil.instagram.mutual-friendships.v1:session')]
            """) as? [Bool]
        XCTAssertEqual(state, [true, true], "Unknown remains hidden and must not be persisted as a nonfriend")
    }

    @MainActor
    func testInstagramPostPinchKeepsSingleFingerSwipeContained() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><body><main><article><a href="/p/Shared123/">Post</a>
            <img id="photo" style="width:300px;height:300px" src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='300' height='300'/%3E">
            </article></main></body></html>
            """#, path: "/p/Shared123/")
        let state = try await webView.evaluateJavaScript(#"""
            (()=>{
              const photo=document.getElementById('photo');
              const fire=(type,id,x,y)=>{const event=new PointerEvent(type,{pointerId:id,pointerType:'touch',
                bubbles:true,cancelable:true,clientX:x,clientY:y});photo.dispatchEvent(event);return event.defaultPrevented;};
              fire('pointerdown',1,100,200);fire('pointerdown',2,200,200);
              const pinch=fire('pointermove',1,50,100)||fire('pointermove',2,250,300);
              fire('pointerup',1,50,100);fire('pointerup',2,250,300);
              fire('pointerdown',3,100,300);const swipe=fire('pointermove',3,100,100);fire('pointerup',3,100,100);
              return [pinch,swipe];
            })()
            """#) as? [Bool]
        XCTAssertEqual(state, [false, true])
    }

    @MainActor
    func testInstagramProfilePhotoViewerUsesDisplayedAvatarAndClosesOnNavigation() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><body><main><header><a href="/stories/friend/1/"><img id="avatar" alt="friend's profile picture"
            src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='300' height='300'/%3E"></a></header>
            <article><img id="post" alt="Post photo"></article></main></body></html>
            """#, path: "/friend/")
        try await waitForJavaScriptCondition("Boolean(document.getElementById('avatar').currentSrc)", in: webView)
        _ = try await webView.evaluateJavaScript("""
            const avatar = document.getElementById('avatar');
            window.storyTaps = 0;
            avatar.parentElement.addEventListener('click', e => { e.preventDefault(); window.storyTaps++; });
            avatar.click();
            """)
        let storyTap = try await webView.evaluateJavaScript("window.storyTaps === 1 && !document.getElementById('vigil-instagram-profile-photo')") as? Bool
        XCTAssertEqual(storyTap, true)
        let pressAvatar = "avatar.dispatchEvent(new PointerEvent('pointerdown', {bubbles:true, pointerId:1, button:0, isPrimary:true, pointerType:'touch'}))"
        _ = try await webView.evaluateJavaScript(pressAvatar)
        try await waitForJavaScriptCondition("Boolean(document.getElementById('vigil-instagram-profile-photo'))", in: webView)
        let matching = try await webView.evaluateJavaScript("""
            document.querySelector('#vigil-instagram-profile-photo img')?.src === document.getElementById('avatar').currentSrc
            """) as? Bool
        XCTAssertEqual(matching, true)
        let appearance = try await webView.evaluateJavaScript("""
            (()=>{const v=document.getElementById('vigil-instagram-profile-photo');
              const photo=v.querySelector('img'),close=v.querySelector('button'),r=photo.getBoundingClientRect();
              return [getComputedStyle(photo).borderRadius==='50%',Math.abs(r.width-r.height)<1,
                getComputedStyle(photo).objectFit==='cover',close.getBoundingClientRect().width<=1,
                document.activeElement===v];})()
            """) as? [Bool]
        XCTAssertEqual(appearance, [true, true, true, true, true])
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('vigil-instagram-profile-photo').click();document.getElementById('post').click();
            """)
        let closed = try await webView.evaluateJavaScript("document.getElementById('vigil-instagram-profile-photo') === null") as? Bool
        XCTAssertEqual(closed, true)
        _ = try await webView.evaluateJavaScript(pressAvatar)
        try await waitForJavaScriptCondition("Boolean(document.getElementById('vigil-instagram-profile-photo'))", in: webView)
        _ = try await webView.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/');")
        try await waitForJavaScriptCondition("document.getElementById('vigil-instagram-profile-photo') === null", in: webView)
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramDeferredModulesResolveMaskedRelaySearchWithoutLegacyREST() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><script>
            window.loadedModules={};window.bootloads=[];window.fixtureNetworkQueries=0;
            const operation={selections:[{kind:'LinkedField',name:'xdt_api__v1__fbsearch__topsearch_connection'}]};
            const params={id:'fixture-persisted-query',operationKind:'query'};
            const modules={
              'PolarisRelayEnvironment':{default:{}},
              'PolarisSearchBoxRefetchableQuery.graphql':{params,operation,fragment:{
                selections:[{kind:'FragmentSpread',name:'PolarisSearchBoxContainer_topsearch'}]}},
              'CometRelay':{fetchQuery:(_environment,request,variables)=>({toPromise:async()=>{
                fixtureNetworkQueries++;
                if(request.params!==params || request.operation!==operation)throw new Error('Network query changed');
                if(request.fragment.selections[0].kind==='FragmentSpread')return {__id:'client:root',__fragments:{}};
                return {xdt_api__v1__fbsearch__topsearch_connection:{users:[{user:{
                  username:variables.data.query,pk:'pk-'+variables.data.query
                }}]}};
              }})},
              'PolarisInstapi':{apiPost:async (_path,options)=>({data:{friendship_statuses:{
                [options.body.user_ids]:{following:true,followed_by:options.body.user_ids==='pk-friend'}
              }}})}
            };
            window.require=name=>{
              if(name==='Bootloader')return {loadModules:(names,callback)=>{
                bootloads.push(...names);setTimeout(()=>{loadedModules[names[0]]=modules[names[0]];callback(modules[names[0]])},0);
              }};
              if(!loadedModules[name])throw new Error('Module not loaded yet');
              return loadedModules[name];
            };
            window.fetch=async()=>{throw new Error('Legacy REST unavailable')};
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div role="list"><a id="story" href="/stories/friend/1/"><img alt="friend's profile picture"></a></div>
            <article id="friend"><a href="/friend/">Friend</a></article>
            <article id="other"><a href="/other/">Other</a></article></main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('friend').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
        let state = try await webView.evaluateJavaScript("""
            [document.getElementById('story').dataset.vigilInstagramStoryRelationship === 'friend',
             document.getElementById('other').dataset.vigilInstagramHomeRelationship === 'other',
             bootloads.length===4 && new Set(bootloads).size===4,
             fixtureNetworkQueries===2,
             !localStorage.getItem('vigil.instagram.friendship-diagnostics.v2').includes('pk-friend')]
            """) as? [Bool]
        XCTAssertEqual(state, [true, true, true, true, true])
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramLateFriendAboveReadingPositionDoesNotJumpTheFeed() async throws {
        for nested in [false, true] {
            let shellStyle = nested ? "#feed{height:600px;overflow-y:auto}" : ""
            let webView = try await instagramRepairFixture(#"""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
                <style>body{margin:0} article{height:500px} #before{height:700px} #after{height:2000px}
                """# + shellStyle + #"""
                </style><script>
                window.fetch=async input=>{
                  const url=new URL(input,location.href);
                  if(url.pathname.includes('/web/search/topsearch/')){
                    const username=url.searchParams.get('query');
                    if(username==='slowfriend')await new Promise(resolve=>window.releaseSlowFriend=resolve);
                    return {ok:true,json:async()=>({users:[{user:{username,friendship_status:{following:true,followed_by:username!=='stranger'}}}]})};
                  }
                  return {ok:false,status:400};
                };
                </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main><div id="feed">
                <div id="before"></div><article id="slow"><a href="/slowfriend/">Slow friend</a></article>
                <article id="reading"><a href="/friend/">Friend</a><div id="carousel" style="width:300px;overflow-x:auto"><div style="width:900px">Current photo</div></div></article><div id="after"></div>
                </div></main></body></html>
                """#)
            try await waitForJavaScriptCondition("document.getElementById('reading').dataset.vigilInstagramHomeRelationship === 'friend' && typeof releaseSlowFriend === 'function'", in: webView)
            let before = try await webView.evaluateJavaScript("""
                (()=>{const reading=document.getElementById('reading');
                  const scroller=\(nested ? "document.getElementById('feed')" : "document.scrollingElement");
                  scroller.scrollTop=reading.offsetTop-100;
                  document.getElementById('carousel').scrollLeft=300;
                  window.fixtureReadingTop=reading.getBoundingClientRect().top;
                  releaseSlowFriend();return fixtureReadingTop;})()
                """) as? Double
            try await waitForJavaScriptCondition("document.getElementById('slow').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
            let after = try await webView.evaluateJavaScript("document.getElementById('reading').getBoundingClientRect().top") as? Double
            XCTAssertEqual(try XCTUnwrap(after), try XCTUnwrap(before), accuracy: 1,
                           "A newly verified post above the current post must not move the reading position (nested=\(nested))")
            _ = try await webView.evaluateJavaScript("document.querySelector('#slow a').href='/stranger/'")
            try await waitForJavaScriptCondition("document.getElementById('slow').dataset.vigilInstagramHomeRelationship === 'other'", in: webView)
            let filteredTop = try await webView.evaluateJavaScript("document.getElementById('reading').getBoundingClientRect().top") as? Double
            XCTAssertEqual(try XCTUnwrap(filteredTop), try XCTUnwrap(before), accuracy: 1,
                           "Removing a recycled nonfriend above the reader must preserve position")
            let carousel = try await webView.evaluateJavaScript("document.getElementById('carousel').scrollLeft") as? Double
            XCTAssertEqual(carousel, 300, "Home filtering must not select another photo")
            let afterUserScroll = try await webView.evaluateJavaScript("""
                (()=>{const scroller=\(nested ? "document.getElementById('feed')" : "document.scrollingElement");
                  scroller.scrollTop+=60;return document.getElementById('reading').getBoundingClientRect().top;})()
                """) as? Double
            XCTAssertEqual(try XCTUnwrap(afterUserScroll), try XCTUnwrap(before)-60, accuracy: 1,
                           "Ordinary feed scrolling must remain under the user's control")


        }
    }

    @MainActor
    func testInstagramStoryPlayerBindsCurrentFrameAndOwnerWithoutAvatarLabel() async throws {
        let webView = try await instagramRepairFixture(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
          <style>img{width:350px;height:600px;visibility:visible}</style>
          <script>
          sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session',
            JSON.stringify({friend:{mutual:true,checkedAt:Date.now()}}));
          const source={get:id=>({username:id})};
          window.require=name=>name==='PolarisRelayEnvironment'?{getStore:()=>({getSource:()=>source})}:null;
          window.fetch=async()=>({ok:true,json:async()=>({user:{username:'viewer'}})});
          </script></head><body><main id="viewer"></main><script>
          function bind(frame, panel, author, id, root){
            const props={reel:{user:{__id:author},__fragments:{PolarisStoriesV3ReelPlayer_reel:{}}},
              media:{pk:id,__fragments:{PolarisStoriesV3ReelPlayer_media:{}}}};
            return {stateNode:frame,return:{stateNode:panel,return:{memoizedProps:props,return:root}}};
          }
          for(const [name,author,id] of [['active','friend','123'],['old','friend','122'],['other','other','123']]){
            const panel=document.createElement('div');
            panel.innerHTML='<a href="/friend/"><img alt="" style="width:32px;height:32px"></a><img id="'+name+'">';
            document.getElementById('viewer').append(panel);
            const img=panel.lastChild,root={stateNode:{}},staleRoot={stateNode:root.stateNode};root.stateNode.current=root;
            img.__reactFiber$test=bind(img,panel,'friend','123',staleRoot);
            img.__reactFiber$test.alternate=bind(img,panel,author,id,root);
          }
          </script></body></html>
          """#, path: "/stories/friend/123/")
        try await Task.sleep(for: .milliseconds(120))
        let visible = try await webView.evaluateJavaScript(#"""
          ['active','old','other'].map(id=>{const style=getComputedStyle(document.getElementById(id));
            return style.visibility==='visible' && style.opacity!=='0'})
          """#) as? [Bool]
        XCTAssertEqual(visible, [true, false, false])
    }

    @MainActor
    func testInstagramFirstStoryResolvesAfterSilentPlayerCommitOnAuthorRoute() async throws {
        let webView = try await instagramRepairFixture(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><script>
          sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session',
            JSON.stringify({friend:{mutual:true,checkedAt:Date.now()}}));
          const source={get:id=>({username:id})};
          window.require=name=>name==='PolarisRelayEnvironment'?{getStore:()=>({getSource:()=>source})}:null;
          window.fetch=async()=>({ok:true,json:async()=>({user:{username:'viewer'}})});
          </script></head><body><button id="open">Story</button><script>
          document.getElementById('open').onclick=()=>{
            history.pushState({},'', '/stories/friend/');
            document.body.innerHTML='<div id="panel"><img id="first" style="width:120px;height:180px"></div>';
            window.first=document.getElementById('first');
            window.visible=()=>getComputedStyle(first).visibility==='visible' && getComputedStyle(first).opacity!=='0';
            setTimeout(()=>{
              window.concealedBeforeProof=!visible();
              const root={stateNode:{}};root.stateNode.current=root;
              first.__reactFiber$test={stateNode:first,return:{stateNode:first.parentElement,return:{
                memoizedProps:{reel:{user:{__id:'friend'},__fragments:{PolarisStoriesV3ReelPlayer_reel:{}}},
                  media:{pk:'123',__fragments:{PolarisStoriesV3ReelPlayer_media:{}}}},return:root}}};
            },140);
          };
          </script></body></html>
          """#)
        _ = try await webView.evaluateJavaScript("document.getElementById('open').click()")
        try await Task.sleep(for: .milliseconds(500))
        let state = try await webView.evaluateJavaScript("[concealedBeforeProof, visible(), location.pathname==='/stories/friend/']") as? [Bool]
        XCTAssertEqual(state, [true, true, true], "The first verified frame opens without advancing, returning or reloading")
    }

    @MainActor
    func testInstagramNativeStoryQueueUsesBothFollowDirectionsBeforeVirtualization() async throws {
        try await checkInstagramStoryQueue(afterExpiry: false)
    }

    @MainActor
    func testInstagramStoryQueueRecoversFromExpiredCacheAndFailedBatchWithoutASwipe() async throws {
        try await checkInstagramStoryQueue(afterExpiry: true)
    }

    @MainActor
    func testInstagramEmptyFeedRefreshImmediatelyResumesInterruptedFriendLists() async throws {
        try await checkInstagramStoryQueue(afterExpiry: true, manualRefresh: true)
    }

    @MainActor
    private func checkInstagramStoryQueue(afterExpiry: Bool, manualRefresh: Bool = false) async throws {
        let webView = try await instagramRepairFixture(#"""
          <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><script>
          Object.defineProperty(document,'cookie',{get:()=> 'ds_user_id=100'});
          const expired=\#(afterExpiry);
          const cacheKey='vigil.instagram.mutual-friendships.v1:100';
          if(expired)localStorage.setItem(cacheKey,JSON.stringify({
            watched:{mutual:true,checkedAt:Date.now()-86400000},
            stranger:{mutual:true,checkedAt:Date.now()-86400000}
          }));
          const names=['unread','stranger','watched','wrongid','oneway'];
          const owners=names.map((username,i)=>({pk:String(i+101),username}));
          const reels=owners.map(user=>({getLinkedRecord:()=>({getValue:key=>user[key]})}));
          const source={get:id=>id==='client:root'?{xdt_api__v1__feed__reels_tray:{__ref:'tray'}}:
            {__typename:'XDTMaterialTray',tray:{__refs:names}}};
          let changes=0, pages=0, secondAttempts=0, followingPages=0;
          function apply(update){
            update.storeUpdater({get:()=>({getLinkedRecords:()=>reels,setLinkedRecords:allowed=>{
              const members=allowed.map(reel=>names[reels.indexOf(reel)]);
              window.queue=members;
              const track=document.querySelector('#track');
              if(track && track.dataset.members!==members.join(',')){
                track.dataset.members=members.join(',');
                track.querySelectorAll('a').forEach(a=>a.remove());
                for(const name of members){
                  const a=document.createElement('a');a.href='/stories/'+name+'/123/';
                  a.innerHTML='<img alt="'+name+String.fromCharCode(39)+'s profile picture">';
                  a.onclick=e=>{e.preventDefault();history.pushState({},'',a.pathname)};
                  track.append(a);
                }
              }
            }})});
            changes++;
          }
          const environment={getStore:()=>({getSource:()=>source}),applyUpdate:apply,replaceUpdate:(_,u)=>apply(u)};
          const api={apiPost:async(path,{body})=>{
            if(expired)throw Error('batch temporarily unavailable');
            if(path!=='/api/v1/friendships/show_many/'||body.user_ids!=='101,102,103,104,105')throw Error('wrong batch');
            return {data:{friendship_statuses:Object.fromEntries(owners.map(u=>[u.pk,{following:u.username!=='oneway'}]))}};
          },apiGet:async path=>{
            if(expired&&path.startsWith('/api/v1/friendships/100/following/?')){
              followingPages++;return {data:{users:[...owners.slice(0,4),{pk:'110',username:'postfriend'}]}}
            }
            if(!path.startsWith('/api/v1/friendships/100/followers/?'))throw Error('wrong viewer');
            pages++;
            if(expired && path.includes('max_id=more') && secondAttempts++===0)throw Error('temporary page failure');
            return {data:path.includes('max_id=more')?{users:[owners[2],owners[4],{pk:'999',username:'wrongid'},{pk:'110',username:'postfriend'}]}:
              {users:[owners[0]],next_max_id:'more'}};
          }};
          window.require=name=>name==='PolarisRelayEnvironment'?environment:name==='PolarisInstapi'?api:null;
          window.fetch=async()=>({ok:false,status:400});
          </script><style>#rail{width:200px;overflow-x:auto}#track{width:max-content;display:flex}
          #track>*{display:block;width:100px;flex:none}</style></head><body>
          <nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
          <div id="rail"><div id="track"><button aria-label="Your story"><img alt=""></button></div></div>
          <script>if(expired)document.write('<article id="postfriend"><header><a href="/postfriend/">postfriend</a></header>Post</article>')</script>
          </main></body></html>
          """#)
        if afterExpiry {
            try await Task.sleep(for: .milliseconds(350))
            let partial = try await webView.evaluateJavaScript("JSON.stringify(window.queue)") as? String
            XCTAssertEqual(partial, #"["unread"]"#, "A failed second page must neither hide the first verified friend nor authorize yesterday's stranger")
        }
        if manualRefresh {
            let handled = try await webView.callAsyncJavaScript(#"""
                const started = performance.now();
                const recovered = await window.__vigilRecoverEmptyFriendsFeed();
                return recovered && performance.now() - started < 1500
                  && !document.getElementById('vigil-instagram-friends-empty');
                """#, arguments: [:], in: nil, contentWorld: .page) as? Bool
            XCTAssertEqual(handled, true, "A refresh resumes the failed page before backoff expires and keeps the recovered document")
        } else {
            try await Task.sleep(for: .milliseconds(afterExpiry ? 2200 : 300))
        }
        let state = try await webView.evaluateJavaScript(#"""
          (()=>{const rail=document.getElementById('rail');rail.scrollLeft=100;const right=rail.scrollLeft;
            rail.scrollLeft=0;const own=rail.querySelector('button');
            return [JSON.stringify(window.queue)===JSON.stringify(['unread','watched']),pages===(expired?3:2),
              !expired || (followingPages===1 && document.getElementById('postfriend').dataset.vigilInstagramHomeRelationship==='friend'),
              right===100, own.getBoundingClientRect().left===rail.getBoundingClientRect().left,
              [...rail.querySelectorAll('a')].every(a=>a.dataset.vigilInstagramStoryRelationship==='friend')];
          })()
          """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true, true, true, true])
        _ = try await webView.evaluateJavaScript("document.querySelector('#track a:last-child').click()")
        let path = try await webView.evaluateJavaScript("location.pathname") as? String
        XCTAssertEqual(path, "/stories/watched/123/")
    }

    @MainActor
    func testInstagramWatchedPortraitsAreVisibleBeforeInteraction() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(source: """
            window.initialWatchedPortrait = {
              relationship: document.getElementById('seen').dataset.vigilInstagramStoryRelationship,
              visible: document.getElementById('seen').getBoundingClientRect().width > 0
            };
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let loaded = expectation(description: "Watched portrait fixture loaded")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            #rail{width:200px;height:108px;overflow-x:hidden}#track{display:flex;width:1600px;height:100px}
            .slot{flex:0 0 100px;width:100px}button{width:90px;height:90px}#seen{filter:grayscale(1)}
            </style><script>
            sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session',JSON.stringify({
              seenfriend:{mutual:true,checkedAt:Date.now()},stranger:{mutual:false,checkedAt:Date.now()}
            }));
            window.fetch=async()=>({ok:false,status:400});window.storyOpens=0;
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div id="rail"><div id="track">
            <div class="slot"><button aria-label="Your story"><img alt="viewer's profile picture"></button></div>
            <div class="slot"><button id="seen" onclick="storyOpens++;history.pushState({},'', '/stories/seenfriend/123/')"><img alt="seenfriend's profile picture"><span>seenfriend</span></button></div>
            <div class="slot"><button id="other"><img alt="stranger's profile picture"><span>stranger</span></button></div>
            </div></div></main></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let initial = try await webView.evaluateJavaScript("initialWatchedPortrait") as? [String: Any]
        XCTAssertEqual(initial?["relationship"] as? String, "friend", "Cached watched Stories must be ready in the first adapter pass")
        XCTAssertEqual(initial?["visible"] as? Bool, true)
        let state = try await webView.evaluateJavaScript(#"""
            [document.getElementById('other').getBoundingClientRect().width === 0,
             getComputedStyle(document.getElementById('seen')).filter === 'grayscale(1)']
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true], "Keep the native watched appearance and conceal nonfriends")
        _ = try await webView.evaluateJavaScript("document.getElementById('seen').click()")
        let activation = try await webView.evaluateJavaScript("[storyOpens === 1, location.pathname === '/stories/seenfriend/123/']") as? [Bool]
        XCTAssertEqual(activation, [true, true], "Keep the native Story activation")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramRecycledStoryKeepsSlotWidthUntilSwipeSettles() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            #rail{width:200px;overflow-x:auto}#track{display:flex;width:1000px}
            .slot{flex:0 0 100px;width:100px}button{width:90px;height:90px}
            </style><script>
            window.fetch=async input=>{
              const url=new URL(input,location.href),username=url.searchParams.get('username')||url.searchParams.get('query')||'viewer';
              if(username==='slowfriend')await new Promise(resolve=>window.releaseSlow=resolve);
              const user={username,friendship_status:{following:true,followed_by:username.endsWith('friend')}};
              return {ok:true,json:async()=>({user,data:{user},users:[{user}]})};
            };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div id="rail"><div id="track" role="list">
            <div class="slot"><button aria-label="Your story"><img alt="viewer's profile picture"></button></div>
            <div class="slot" id="slot"><button id="seen"><img alt="seenfriend's profile picture"><span>seenfriend</span></button></div>
            <div class="slot"><button><img alt="otherfriend's profile picture"><span>otherfriend</span></button></div>
            </div></div></main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('seen').dataset.vigilInstagramStoryRelationship === 'friend'", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('rail').dispatchEvent(new Event('touchstart'));
            window.beforeWidth=document.getElementById('slot').getBoundingClientRect().width;
            document.querySelector('#seen img').alt="slowfriend's profile picture";
            document.querySelector('#seen span').textContent='slowfriend';
            """#)
        try await waitForJavaScriptCondition("typeof releaseSlow === 'function'", in: webView)
        let moving = try await webView.evaluateJavaScript(#"""
            [beforeWidth === 100, document.getElementById('slot').getBoundingClientRect().width === beforeWidth,
             getComputedStyle(document.querySelector('#seen img')).visibility === 'hidden']
            """#) as? [Bool]
        XCTAssertEqual(moving, [true, true, true], "Conceal recycled authors while keeping their slot geometry during touch")
        _ = try await webView.evaluateJavaScript("releaseSlow();document.getElementById('rail').dispatchEvent(new Event('touchend'))")
        try await waitForJavaScriptCondition("document.getElementById('seen').dataset.vigilInstagramStoryRelationship === 'friend'", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('rail').dispatchEvent(new Event('touchstart'));
            document.querySelector('#seen img').alt="stranger's profile picture";
            document.querySelector('#seen span').textContent='stranger';
            """#)
        try await waitForJavaScriptCondition("document.getElementById('seen').dataset.vigilInstagramStoryRelationship === 'refreshing'", in: webView)
        let denied = try await webView.evaluateJavaScript("document.getElementById('slot').getBoundingClientRect().width === beforeWidth") as? Bool
        XCTAssertEqual(denied, true)
        _ = try await webView.evaluateJavaScript("document.getElementById('rail').dispatchEvent(new Event('touchend'))")
        try await waitForJavaScriptCondition("document.getElementById('seen').dataset.vigilInstagramStoryRelationship === 'other'", in: webView)
        let collapsed = try await webView.evaluateJavaScript("document.getElementById('slot').getBoundingClientRect().width === 0") as? Bool
        XCTAssertEqual(collapsed, true, "Remove denied slots once motion settles")
    }

    @MainActor
    func testInstagramFilteredFeedTrimsOnlyTrailingVirtualSpace() async throws {
        for nested in [false, true] {
            let posts = (0..<12).map { index in
                "<div class='wrapper'><article><a href='/\(index < 3 ? "seenfriend" : "stranger")/'>Post</a></article></div>"
            }.joined()
            let webView = try await instagramRepairFixture("""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                body{margin:0}article{height:500px}.wrapper{height:500px;min-height:500px}
                #stream{min-height:16000px}#viewport{\(nested ? "height:600px;overflow-y:auto" : "")}
                </style><script>
                window.fetch=async input=>{
                  const url=new URL(input,location.href),username=url.searchParams.get('username')||url.searchParams.get('query')||'viewer';
                  const user={username,friendship_status:{following:true,followed_by:username.endsWith('friend')}};
                  return {ok:true,json:async()=>({user,data:{user},users:[{user}]})};
                };
                </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
                <div id="viewport"><div id="stream">\(posts)<div id="sentinel" aria-hidden="true" style="height:9000px"></div></div></div>
                </main></body></html>
                """)
            let fixtureWindow = UIWindow(frame: webView.frame)
            fixtureWindow.rootViewController = UIViewController()
            fixtureWindow.rootViewController?.view.addSubview(webView)
            fixtureWindow.isHidden = false
            defer { fixtureWindow.isHidden = true }
            try await waitForJavaScriptCondition("document.getElementById('stream').getBoundingClientRect().height === 1500", in: webView)
            let state = try await webView.evaluateJavaScript("""
                (()=>{const scroller=\(nested ? "document.getElementById('viewport')" : "document.scrollingElement");
                  scroller.scrollTop=999999;
                  const cards=[...document.querySelectorAll('article')].filter(card=>card.getBoundingClientRect().height>0);
                  return [Math.abs(cards.at(-1).getBoundingClientRect().bottom-\(nested ? "scroller.getBoundingClientRect().bottom" : "innerHeight"))<2,
                    document.getElementById('sentinel').isConnected,\(nested ? "scroller.clientHeight === 600" : "true")];})()
                """) as? [Bool]
            XCTAssertEqual(state, [true, true, true], "End at the last allowed post while retaining pagination and viewport (nested=\(nested))")
            _ = try await webView.evaluateJavaScript(#"""
                document.getElementById('sentinel').insertAdjacentHTML('beforeend',
                  '<div class="wrapper"><article id="paginated"><a href="/newfriend/">New friend</a></article></div>')
                """#)
            try await waitForJavaScriptCondition("document.getElementById('paginated').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
            let expanded = try await webView.evaluateJavaScript("document.getElementById('stream').getBoundingClientRect().height") as? Double
            XCTAssertEqual(expanded, 2000, "Native pagination can add a verified post after trimming")
        }
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramPostPhotoPinchKeepsFingerAnchorAndPageStill() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no"></head>
            <body style="margin:0"><main><article><a href="/p/Shared123/">Post</a>
            <div style="position:relative;width:300px;height:300px"><img id="photo" style="display:block;width:300px;height:300px;object-fit:cover"
              src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='300' height='300'%3E%3Crect width='300' height='300' fill='purple'/%3E%3C/svg%3E">
            <div id="photo-hit" style="position:absolute;inset:0"></div></div>
            <p id="caption">An unchanged caption</p></article></main></body></html>
            """#, path: "/p/Shared123/")
        try await waitForJavaScriptCondition("Boolean(document.getElementById('photo').currentSrc)", in: webView)
        let state = try await webView.evaluateJavaScript(#"""
            (()=>{
              const photo=document.getElementById('photo'),box=photo.getBoundingClientRect();
              const caption=document.getElementById('caption').getBoundingClientRect().top,scroll=scrollY;
              window.pinchTouch=(type,points)=>{
                const event=new Event(type,{bubbles:true,cancelable:true});
                Object.defineProperty(event,'touches',{value:points.map(([identifier,x,y])=>({identifier,clientX:box.left+x,clientY:box.top+y}))});
                document.getElementById('photo-hit').dispatchEvent(event);return event.defaultPrevented;
              };
              pinchTouch('touchstart',[[1,80,100]]);
              const started=pinchTouch('touchstart',[[1,80,100],[2,180,100]]);
              // Reverse TouchList order: identity, rather than array order, owns the anchor.
              const moved=pinchTouch('touchmove',[[2,240,150],[1,40,150]]);
              const layer=document.getElementById('vigil-instagram-post-zoom'),copy=layer?.shadowRoot.querySelector('img');
              const matrix=new DOMMatrix(copy?.style.transform);
              return [started,moved,!!copy,Math.abs(matrix.a-2)<.01,Math.abs(matrix.e-10)<.01,Math.abs(matrix.f-50)<.01,
                copy?.src===photo.currentSrc,!copy?.hasAttribute('data-vigil-media-verdict'),
                photo.getBoundingClientRect().top===box.top,document.getElementById('caption').getBoundingClientRect().top===caption,
                scrollY===scroll,visualViewport.scale===1,getComputedStyle(photo).transform==='none'];
            })()
            """#) as? [Bool]
        XCTAssertEqual(state, Array(repeating: true, count: 13))
        _ = try await webView.evaluateJavaScript("pinchTouch('touchend',[])")
        try await waitForJavaScriptCondition("!document.getElementById('vigil-instagram-post-zoom')", in: webView)
        _ = try await webView.evaluateJavaScript("pinchTouch('touchstart',[[1,80,100],[2,180,100]]);document.getElementById('photo').style.filter='blur(32px)';")
        try await waitForJavaScriptCondition("!document.getElementById('vigil-instagram-post-zoom')", in: webView)
        let hidden = try await webView.evaluateJavaScript("pinchTouch('touchstart',[[1,80,100],[2,180,100]]);!document.getElementById('vigil-instagram-post-zoom')") as? Bool
        XCTAssertEqual(hidden, true, "Unclassified or concealed media must never receive an unfiltered zoom copy")
    }

    @MainActor
    func testInstagramRecipientShortlistPreservesSearchActivationAndLayoutBeforeTextboxMounts() async throws {
        let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
        controller.add(bridge, name: "vigil")
        controller.addUserScript(WKUserScript(source: DOMAdapters.controlsScript(for: .instagram),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let window = UIWindow(frame: webView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        defer {
            webView.removeFromSuperview()
            window.isHidden = true
            controller.removeScriptMessageHandler(forName: "vigil")
        }
        let loaded = expectation(description: "Recipient shortlist with a search button")
        let delegate = FixtureNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0}video{width:390px;height:700px}
            #recipients{position:fixed;inset:100px 0 0;background:white;display:flex;flex-direction:column;overflow:hidden}
            #people{flex:1;min-height:0;overflow-y:auto}#people>div{height:1400px}
            </style></head><body><video></video><button id="next" aria-label="Next reel">Next</button>
            <div role="dialog" id="recipients"><button id="open-search"><svg aria-label="Search"></svg></button>
            <div id="field"></div><div id="people"><div><button id="recipient"><img alt="Friend" style="width:40px;height:40px">Friend</button></div></div></div>
            <script>window.searchPresses=[];window.searchClicks=0;
            const opener=document.getElementById('open-search');
            for(const type of ['pointerdown','pointerup','touchstart','touchend'])opener.addEventListener(type,()=>searchPresses.push(type));
            opener.addEventListener('click',()=>{searchClicks++;
              document.getElementById('field').innerHTML='<input id="query" placeholder="Search">';
              document.getElementById('query').focus();});</script></body></html>
            """#, baseURL: URL(string: "https://www.instagram.com/reel/Shared123/")!)
        await fulfillment(of: [loaded], timeout: 5)
        let presses = try await webView.evaluateJavaScript(#"""
            (()=>{const opener=document.getElementById('open-search');
              for(const type of ['pointerdown','pointerup'])opener.dispatchEvent(new PointerEvent(type,{
                bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,isPrimary:true,clientX:20,clientY:110}));
              for(const type of ['touchstart','touchend']){const event=new Event(type,{bubbles:true,cancelable:true});
                Object.defineProperty(event,'touches',{value:type==='touchend'?[]:[{clientX:20,clientY:110}]});opener.dispatchEvent(event);}
              return [searchPresses.join(',')==='pointerdown,pointerup,touchstart,touchend',searchClicks===0,
                getComputedStyle(document.getElementById('recipients')).overflowY==='hidden',
                getComputedStyle(document.getElementById('people')).overflowY==='auto'];})()
            """#) as? [Bool]
        XCTAssertEqual(presses, [true, true, true, true], "Search must keep the site's press lifecycle and original flex scroller")
        try await Task.sleep(nanoseconds: 50_000_000)
        let initialMessage = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        XCTAssertEqual(initialMessage?["locked"] as? Bool, true)
        XCTAssertFalse(SocialWebViewStore.instagramGestureRegions(initialMessage?["scrollingRegions"]).isEmpty,
                       "The shortlist must yield native scrolling before an editable field exists")
        _ = try await webView.evaluateJavaScript("document.getElementById('open-search').click()")
        try await waitForJavaScriptCondition("document.activeElement.id==='query'", in: webView)
        let search = try await webView.evaluateJavaScript(#"""
            (()=>{const query=document.getElementById('query');query.value='a distant friend';
              query.dispatchEvent(new Event('input',{bubbles:true}));window.dispatchEvent(new Event('resize'));
              history.pushState({},'','/reel/Other456/');
              return [document.activeElement===query,query.value==='a distant friend',searchClicks===1,
                getComputedStyle(document.getElementById('recipient')).touchAction==='auto',
                location.pathname==='/reel/Shared123/'];})()
            """#) as? [Bool]
        XCTAssertEqual(search, [true, true, true, true, true])
        _ = try await webView.evaluateJavaScript("document.getElementById('recipients').remove();true")
        try await Task.sleep(nanoseconds: 50_000_000)
        let closedMessage = bridge.messages.last { $0["type"] as? String == "reelScrollLock" }
        XCTAssertEqual(closedMessage?["locked"] as? Bool, true)
        XCTAssertTrue(SocialWebViewStore.instagramGestureRegions(closedMessage?["scrollingRegions"]).isEmpty,
                      "Closing the picker restores the full Reel pan boundary")
        webView.navigationDelegate = nil
    }

    @MainActor
    func testInstagramRecipientSearchButtonUsesSiteActivationBeforeTextboxMounts() async throws {
        for inDialog in [false, true] {
            let wrapper = inDialog ? "<div role='dialog' aria-label='Share'>" : "<div>"
            let webView = try await instagramRepairFixture("""
                <html><body>\(wrapper)<button id="open-search" aria-label="Search people"><span id="search-icon">Search</span></button>
                <div id="field"></div></div><script>
                window.searchClicks=0;
                document.getElementById('open-search').addEventListener('click',()=>{
                  searchClicks++;
                  document.getElementById('field').innerHTML='<input id="recipient-query" placeholder="Search">';
                  document.getElementById('recipient-query').focus();
                });</script></body></html>
                """, path: "/direct/t/friend/")
            _ = try await webView.evaluateJavaScript("""
                for(const type of ['pointerdown','pointerup'])document.getElementById('search-icon').dispatchEvent(
                  new PointerEvent(type,{bubbles:true,cancelable:true,pointerId:1,pointerType:'touch',isPrimary:true,clientX:30,clientY:30}));
                """)
            let prematureClicks = try await webView.evaluateJavaScript("searchClicks") as? Int
            XCTAssertEqual(prematureClicks, 0, "The native search tap must not be replaced by an asynchronous synthetic click")
            _ = try await webView.evaluateJavaScript("document.getElementById('open-search').click();document.getElementById('recipient-query').value='distant friend'")
            let state = try await webView.evaluateJavaScript("[searchClicks===1,document.activeElement.id==='recipient-query',document.activeElement.value==='distant friend']") as? [Bool]
            XCTAssertEqual(state, [true, true, true])
        }
    }

    @MainActor
    func testInstagramPostPhotoZoomKeepsShadowMediaSafetyAndClosesOnRouteChange() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><body><article><a href="/p/Shared123/">Post</a><img id="photo" data-vigil-media-verdict="safe"
              style="display:block;width:300px;height:300px"
              src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='300' height='300'/%3E">
            </article></body></html>
            """#, path: "/p/Shared123/", safetyBootstrap: true)
        try await waitForJavaScriptCondition("Boolean(document.getElementById('photo').currentSrc)", in: webView)
        // Simulate the native classifier accepting this fictional page. The
        // new presentation image still has to pass its independent media gate.
        _ = try await webView.evaluateJavaScript("document.documentElement.dataset.vigilPageVerdict='safe'")
        let safety = try await webView.evaluateJavaScript(#"""
            (()=>{const photo=document.getElementById('photo'),box=photo.getBoundingClientRect();
              const event=new Event('touchstart',{bubbles:true,cancelable:true});
              Object.defineProperty(event,'touches',{value:[{identifier:1,clientX:box.left+80,clientY:box.top+100},
                {identifier:2,clientX:box.left+180,clientY:box.top+100}]});photo.dispatchEvent(event);
              const copy=document.getElementById('vigil-instagram-post-zoom')?.shadowRoot.querySelector('img');
              return [!!copy,!copy?.hasAttribute('data-vigil-media-verdict'),
                !!copy && (getComputedStyle(copy).filter.includes('blur') || getComputedStyle(copy).visibility==='hidden')];})()
            """#) as? [Bool]
        let diagnostic = try await webView.evaluateJavaScript("""
            JSON.stringify([...document.querySelectorAll('html,body,article,#photo')].map(n=>({tag:n.tagName,
              verdict:n.getAttribute('data-vigil-media-verdict'),display:getComputedStyle(n).display,
              visibility:getComputedStyle(n).visibility,filter:getComputedStyle(n).filter,opacity:getComputedStyle(n).opacity,
              box:[n.getBoundingClientRect().width,n.getBoundingClientRect().height]})))
            """) as? String
        XCTAssertEqual(safety, [true, true, true], "The presentation copy must remain under ordinary shadow-DOM media classification: \(diagnostic ?? "")")
        _ = try await webView.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/');")
        try await waitForJavaScriptCondition("!document.getElementById('vigil-instagram-post-zoom')", in: webView)
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramPhotoDumpReceivesNativeSwipeLifecycleAcrossScrollAndVirtualTracks() async throws {
        for virtual in [false, true] {
            let media = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='390' height='500'/%3E"
            let slides = (0..<2).map { index in
                "<li style='\(virtual ? "position:absolute;transform:translateX(\(index * 390)px);" : "flex:none;")width:390px;height:500px'><img src=\"\(media)#\(index)\" style='width:390px;height:500px'></li>"
            }.joined()
            let track = virtual
                ? "<div id='motion'><ul id='track'>\(slides)</ul></div>"
                : "<ul id='track'>\(slides)</ul>"
            let webView = try await instagramRepairFixture("""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                body{margin:0}#stack{height:700px;overflow-y:auto}article{height:700px}
                #viewport{width:390px;height:500px;overflow-x:\(virtual ? "hidden" : "auto");position:relative;display:flex}
                #motion,#track{position:relative;display:flex;flex-direction:row;width:390px;height:500px;padding:0;margin:0;list-style:none}
                </style></head><body><main id="stack"><article><a href="/p/Dump123/">Sent post</a>
                <div id="viewport" role="presentation">\(track)</div></article>
                <article><a href="/p/Other123/">Other post</a><img id="other" src="\(media)#other" style="width:390px;height:500px"></article></main>
                <script>
                window.siteEvents=[];window.photoIndex=0;window.siteStart=null;window.siteLast=null;
                const viewport=document.getElementById('viewport'),motion=document.getElementById('motion')||document.getElementById('track');
                viewport.addEventListener('touchstart',event=>{siteEvents.push('start');siteStart=event.touches[0];siteLast=null;viewport.style.overflowX='hidden'});
                viewport.addEventListener('touchmove',event=>{siteEvents.push('move');siteLast=event.touches[0]});
                viewport.addEventListener('touchend',()=>{siteEvents.push('end');if(siteStart&&siteLast){const dx=siteLast.clientX-siteStart.clientX;
                  if(Math.abs(dx)>30)photoIndex=Math.max(0,Math.min(1,photoIndex+(dx<0?1:-1)))}
                  motion.style.transform='translateX('+(-photoIndex*390)+'px)';siteStart=null;siteLast=null;viewport.style.overflowX='auto'});
                viewport.addEventListener('touchcancel',()=>{siteEvents.push('cancel');siteStart=null;siteLast=null;viewport.style.overflowX='auto'});
                window.fireCarouselTouch=(type,points)=>{const rect=viewport.getBoundingClientRect(),event=new Event(type,{bubbles:true,cancelable:true});
                  Object.defineProperty(event,'touches',{value:points.map(([identifier,x,y])=>({identifier,clientX:rect.left+x,clientY:rect.top+y}))});
                  // Instagram's transparent image hit target can be the swipe area itself.
                  viewport.dispatchEvent(event);return event.defaultPrevented};
                window.swipePhoto=(from,to)=>{fireCarouselTouch('touchstart',[[1,from,200]]);const blocked=fireCarouselTouch('touchmove',[[1,to,200]]);
                  fireCarouselTouch('touchend',[]);return blocked};
                </script></body></html>
                """, path: "/p/Dump123/")
            try await Task.sleep(nanoseconds: 150_000_000)
            let state = try await webView.evaluateJavaScript("""
                (()=>{const leftBlocked=swipePhoto(280,60),forward=photoIndex,rightBlocked=swipePhoto(60,280),back=photoIndex;
                  const chain=[];for(let n=document.getElementById('viewport');n;n=n.parentElement)chain.push(getComputedStyle(n).touchAction);
                  return {leftBlocked,rightBlocked,forward,back,events:siteEvents.join(','),nativePan:chain.every(v=>v==='auto'||v.includes('pan-x')),
                    otherHidden:getComputedStyle(document.getElementById('other')).visibility==='hidden',buttons:document.querySelectorAll('button').length};})()
                """) as? [String: Any]
            XCTAssertEqual(state?["leftBlocked"] as? Bool, false, "virtual=\(virtual)")
            XCTAssertEqual(state?["rightBlocked"] as? Bool, false, "virtual=\(virtual)")
            XCTAssertEqual(state?["forward"] as? Int, 1, "The site must receive a complete left swipe, virtual=\(virtual)")
            XCTAssertEqual(state?["back"] as? Int, 0)
            XCTAssertEqual(state?["events"] as? String, "start,move,end,start,move,end")
            XCTAssertEqual(state?["nativePan"] as? Bool, true, "Every ancestor must permit horizontal native panning")
            XCTAssertEqual(state?["otherHidden"] as? Bool, true)
            XCTAssertEqual(state?["buttons"] as? Int, 0, "Finger swipes need no replacement arrow controls")
            let pinchHandoff = try await webView.evaluateJavaScript("""
                fireCarouselTouch('touchstart',[[1,80,200]]);
                fireCarouselTouch('touchstart',[[1,80,200],[2,180,200]]);
                const zoom=!!document.getElementById('vigil-instagram-post-zoom'),cancelled=siteEvents.at(-1)==='cancel';
                fireCarouselTouch('touchend',[]);swipePhoto(280,60);[zoom,cancelled,photoIndex===1]
                """) as? [Bool]
            XCTAssertEqual(pinchHandoff, [true, true, true], "Pinching must release the site's swipe state for the next one-finger gesture")
            let contained = try await webView.evaluateJavaScript("""
                fireCarouselTouch('touchstart',[[1,100,350]]);
                const vertical=fireCarouselTouch('touchmove',[[1,100,100]]);fireCarouselTouch('touchend',[]);
                history.pushState({},'', '/p/Other123/');[vertical,location.pathname==='/p/Dump123/']
                """) as? [Bool]
            XCTAssertEqual(contained, [true, true], "Photo swipes must not release the next-post boundary")
        }
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramVirtualCarouselAuthorizesLaterSlidesOnlyFromTheExactLoadedPost() async throws {
        for exact in [true, false] {
            let webView = try await instagramRepairFixture("""
                <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                body{margin:0}#viewport{position:relative;display:flex;overflow-x:hidden;width:390px;height:500px}
                ul{position:relative;display:flex;flex-direction:row;width:390px;height:500px;margin:0;padding:0}
                li{position:absolute;width:390px;height:500px}img{width:390px;height:500px}
                </style></head><body><article><a href="/p/Dump123/">Sent post</a><div id="viewport" role="presentation"><div>
                <ul id="track"><li><img src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='390' height='500'/%3E#one"></li>
                <li style="transform:translateX(390px)"><img src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='390' height='500'/%3E#two"></li></ul>
                </div></div></article><script>
                window.laterSource='https://example.com/vigil-fixture-third.jpg';
                document.getElementById('viewport')['__reactProps$fixture']={children:{props:{post:{code:'\(exact ? "Dump123" : "Other123")',isSidecar:true,
                  sidecarChildren:[{id:'first',isVideo:false,src:'https://example.com/vigil-fixture-first.jpg'},
                    {id:'second',isVideo:false,src:'https://example.com/vigil-fixture-second.jpg'},
                    {id:'third',isVideo:false,src:laterSource}]}}}};
                </script></body></html>
                """, path: "/p/Dump123/")
            try await Task.sleep(nanoseconds: 120_000_000)
            _ = try await evaluateJavaScriptRetryingKnownGestureTransition("""
                (()=>{if(document.getElementById('later'))return true;
                  const slot=document.createElement('li');slot.style.transform='translateX(780px)';
                  const image=document.createElement('img');image.id='later';image.src=laterSource;slot.append(image);document.getElementById('track').append(slot);return true;})()
                """, in: webView)
            try await Task.sleep(nanoseconds: 150_000_000)
            let authorized = try await evaluateJavaScriptRetryingKnownGestureTransition("document.querySelector('article').dataset.vigilSingleReelCard==='allowed' && getComputedStyle(document.getElementById('later')).visibility==='visible'", in: webView) as? Bool
            XCTAssertEqual(authorized, exact, "Only the selected post's loaded sidecar source list may authorize a virtual remount")
            _ = try await evaluateJavaScriptRetryingKnownGestureTransition("document.getElementById('later').src='https://example.com/vigil-fixture-recommendation.jpg';true", in: webView)
            try await waitForJavaScriptCondition("getComputedStyle(document.getElementById('later')).visibility==='hidden'", in: webView)
        }
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramRecipientPickerCannotExemptReopenedLandscapeReel() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0}#portal{position:fixed;inset:0;background:white}video{width:390px;height:120px}
            </style></head><body><main><button id="preview">Shared video</button></main><script>
            window.reopened=false;
            document.getElementById('preview').onclick=()=>{
              document.getElementById('portal')?.remove();
              const portal=document.createElement('div');portal.id='portal';portal.setAttribute('role','dialog');
              portal.innerHTML=(reopened?'<div style="display:none"><input placeholder="Search"></div>':'')
                +'<video id="reel"></video><button id="send">Send</button>';
              document.body.append(portal);
            };
            </script></body></html>
            """#, path: "/direct/t/friend/")
        _ = try await webView.evaluateJavaScript("document.getElementById('preview').click()")
        try await waitForJavaScriptCondition("document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            document.getElementById('portal').innerHTML='<input placeholder="Search" id="recipient"><button>Friend</button>';
            """#)
        try await waitForJavaScriptCondition("document.getElementById('portal').dataset.vigilInstagramRecipientSheet === 'true'", in: webView)
        let picker = try await webView.evaluateJavaScript(#"""
            (()=>{const e=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});
              document.getElementById('recipient').dispatchEvent(e);return !e.defaultPrevented;})()
            """#) as? Bool
        XCTAssertEqual(picker, true, "The actual recipient picker stays usable")
        _ = try await webView.evaluateJavaScript("document.getElementById('portal').style.display='none'")
        try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
        _ = try await webView.evaluateJavaScript("reopened=true;document.getElementById('preview').click()")
        try await Task.sleep(nanoseconds: 100_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (()=>{const e=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});
              document.getElementById('reel').dispatchEvent(e);
              return [document.documentElement.hasAttribute('data-vigil-single-reel'),e.defaultPrevented,
                getComputedStyle(document.getElementById('reel')).touchAction==='pinch-zoom',
                !document.getElementById('portal').hasAttribute('data-vigil-instagram-recipient-sheet')];})()
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true, true], "Retained search controls never authorize an opened media viewer")
    }

    @MainActor
    func testInstagramUnavailableFriendsRecoverOnReconnectWithoutReloading() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><script>
            window.available=false;window.lookups=0;
            window.fetch=async input=>{
              lookups++;
              if(!available)return {ok:false,status:503};
              const url=new URL(input,location.href),username=url.searchParams.get('username')||url.searchParams.get('query')||'viewer';
              const user={username,friendship_status:{following:true,followed_by:username==='friend'}};
              return {ok:true,json:async()=>({user,data:{user},users:[{user}]})};
            };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div role="list"><a id="story" href="/stories/friend/">friend's story</a></div>
            <div id="stream"><article id="post"><header><a href="/friend/">friend</a></header>Post</article>
            <article id="stranger"><header><a href="/stranger/">stranger</a></header>Other</article></div>
            </main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('post').dataset.vigilInstagramHomeRelationship === 'unavailable' && document.getElementById('story').dataset.vigilInstagramStoryRelationship === 'unavailable'", in: webView)
        _ = try await webView.evaluateJavaScript("available=true;window.dispatchEvent(new Event('online'))")
        try await Task.sleep(nanoseconds: 400_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            [document.getElementById('post').dataset.vigilInstagramHomeRelationship==='friend',
             document.getElementById('story').dataset.vigilInstagramStoryRelationship==='friend',
             document.getElementById('stranger').dataset.vigilInstagramHomeRelationship==='other']
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true], "Only fresh mutual-follow proof can reveal a previously unavailable account")
    }

    @MainActor
    func testInstagramProfileReusingHomeRegionRevealsOnlyProfilePosts() async throws {
        let webView = try await instagramRepairFixture(#"""
            <html><head><script>
            window.fetch=async input=>{
              const url=new URL(input,location.href),username=url.searchParams.get('username')||url.searchParams.get('query')||'viewer';
              const user={username,friendship_status:{following:true,followed_by:username==='friend'}};
              return {ok:true,json:async()=>({user,data:{user},users:[{user}]})};
            };
            </script></head><body><nav><a href="/viewer/" aria-label="Profile">Profile</a></nav><main>
            <div id="stream"><article id="home-post"><header><a href="/friend/">friend</a></header>Home post</article>
            <article id="other"><header><a href="/stranger/">stranger</a></header>Filtered</article></div>
            </main></body></html>
            """#)
        try await waitForJavaScriptCondition("document.getElementById('home-post').dataset.vigilInstagramHomeRelationship === 'friend'", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({},'', '/profilefriend/');
            document.getElementById('stream').insertAdjacentHTML('beforeend',
              '<article id="profile-post"><header><a href="/profilefriend/">profilefriend</a></header>Profile post</article>');
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let state = try await webView.evaluateJavaScript(#"""
            (()=>{const visible=id=>{for(let n=document.getElementById(id);n;n=n.parentElement){
              const s=getComputedStyle(n);if(s.display==='none'||s.visibility==='hidden')return false;}return true;};
              return [visible('profile-post'),!visible('other'),!visible('home-post')];})()
            """#) as? [Bool]
        XCTAssertEqual(state, [true, true, true], "A reused profile shell must not inherit Home's whole-region concealment or expose the retained feed")
        _ = try await webView.evaluateJavaScript("history.pushState({},'', '/')")
        try await waitForJavaScriptCondition("document.getElementById('home-post').dataset.vigilInstagramHomeRelationship==='friend'", in: webView)
        _ = try await webView.evaluateJavaScript(#"""
            history.pushState({},'', '/anotherprofile/');
            document.getElementById('stream').insertAdjacentHTML('beforeend',
              '<section id="grid"><a href="/p/ProfilePhoto/"><img alt="Profile photo"></a></section>');
            """#)
        try await Task.sleep(nanoseconds: 100_000_000)
        let grid = try await webView.evaluateJavaScript(#"""
            (()=>{for(let n=document.getElementById('grid');n;n=n.parentElement){
              const s=getComputedStyle(n);if(s.display==='none'||s.visibility==='hidden')return false;}
              return getComputedStyle(document.getElementById('home-post')).display==='none';})()
            """#) as? Bool
        XCTAssertEqual(grid, true, "New authorless profile grids stay usable after returning through Home")
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramNativeCarouselLoadsFourthPhotoOnlyFromSelectedPostManifest() async throws {
        for wrapped in [false, true] {
            for exact in [false, true] {
                let slides = (1...3).map { index in
                    let image = "<img src=\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='390' height='500'/%3E#\(index)\">"
                    return wrapped ? "<div class='slide'>\(image)</div>" : image
                }.joined()
                let webView = try await instagramRepairFixture("""
                    <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
                    body{margin:0}#track{display:flex;overflow-x:auto;width:390px;height:500px}
                    .slide,img{flex:none;width:390px;height:500px}
                    </style></head><body><article><a href="/p/Dump123/">Post</a><div id="track">\(slides)</div></article><script>
                    document.getElementById('track')['__reactProps$fixture']={children:{props:{post:{
                      code:'\(exact ? "Dump123" : "Other123")',isSidecar:true,sidecarChildren:[
                        {id:'one',isVideo:false,src:'https://example.com/first.jpg'},
                        {id:'four',isVideo:false,src:'https://example.com/fourth.jpg'}]}}}};
                    </script></body></html>
                    """, path: "/p/Dump123/")
                try await waitForJavaScriptCondition("document.querySelector('article').dataset.vigilSingleReelCard==='allowed'", in: webView)
                _ = try await webView.evaluateJavaScript("""
                    document.getElementById('track').insertAdjacentHTML('beforeend',
                      '\(wrapped ? "<div class=slide>" : "")<img id=fourth src=https://example.com/fourth.jpg>\(wrapped ? "</div>" : "")');
                    """)
                try await Task.sleep(nanoseconds: 100_000_000)
                let allowed = try await webView.evaluateJavaScript("document.querySelector('article').dataset.vigilSingleReelCard==='allowed'") as? Bool
                XCTAssertEqual(allowed, exact, "Lazy photos need the exact selected post's source manifest (wrapped=\(wrapped))")
                _ = try await webView.evaluateJavaScript("document.getElementById('fourth').src='https://example.com/recommendation.jpg'")
                try await waitForJavaScriptCondition("getComputedStyle(document.getElementById('fourth')).visibility==='hidden'", in: webView)
            }
        }
    }
}

extension VigilSocialTests {
    static let instagramSendRoundtripHTML = #"""
    <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
    body{margin:0}#thread{height:844px;overflow:auto}#thread>div{height:1600px}
    #viewer{position:fixed;inset:0;background:white;z-index:2}#reel-stack{height:844px;overflow-y:auto}
    video{display:block;width:390px;height:700px}.reel-card{height:844px}
    #picker{position:fixed;inset:150px 0 0;background:white;z-index:3}
    #recipients{height:400px;overflow:auto}#recipients>div{height:1200px}
    </style></head><body><main id="thread"><button id="preview">Received Reel</button><div>Conversation</div></main><script>
    window.fixtureMode='aria';window.fixtureVideoClicks=0;
    window.fixtureViewer=()=>'<div id="reel-stack"><div class="reel-card"><video id="reel" onclick="fixtureVideoClicks++"></video>'
      +'<button id="send" aria-label="Send post"><svg aria-label="Share Post"></svg></button></div>'
      +'<div class="reel-card"><video></video><button id="next" aria-label="Next reel">Next</button></div></div>';
    window.fixtureHide=()=>{
      const viewer=document.getElementById('viewer');
      if(fixtureMode==='display')viewer.style.display='none';
      else if(fixtureMode==='opacity')viewer.style.opacity='0';
      else viewer.setAttribute('aria-hidden','true');
    };
    window.fixtureDismiss=()=>{
      document.getElementById('picker').remove();
      const restore=()=>{
        let viewer=document.getElementById('viewer');
        if(fixtureMode==='remount'){const replacement=viewer.cloneNode(true);viewer.replaceWith(replacement);viewer=replacement;}
        viewer.removeAttribute('aria-hidden');viewer.style.display='';viewer.style.opacity='';
        document.getElementById('send').onclick=fixtureSend;
      };
      if(fixtureMode==='closing-gap')setTimeout(restore,100);else restore();
    };
    window.fixtureSend=()=>{
      fixtureHide();
      const show=()=>{const picker=document.createElement('div');picker.id='picker';picker.setAttribute('role','dialog');
        picker.innerHTML='<button aria-label="Search people">Search</button><input id="query" placeholder="Search">'
          +'<div id="recipients"><div><button><img style="width:40px;height:40px" alt="Friend">Friend</button></div></div>'
          +'<button id="dismiss" onclick="fixtureDismiss()">Close</button>';
        document.body.append(picker);};
      if(fixtureMode==='opening-gap')setTimeout(show,100);else show();
    };
    document.getElementById('preview').onclick=()=>{
      const viewer=document.createElement('div');viewer.id='viewer';
      if(fixtureMode!=='anonymous')viewer.setAttribute('role','dialog');
      viewer.innerHTML=fixtureViewer();document.body.append(viewer);document.getElementById('send').onclick=fixtureSend;
    };
    window.fixtureContained=()=>{
      const reel=document.getElementById('reel');
      const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:200});reel.dispatchEvent(wheel);
      reel.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:500}));
      const move=new PointerEvent('pointermove',{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:100});reel.dispatchEvent(move);
      reel.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:100}));
      const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
      reel.click();history.pushState({},'', '/reel/Other456/');
      return wheel.defaultPrevented&&move.defaultPrevented&&next.defaultPrevented&&fixtureVideoClicks>0
        &&document.documentElement.hasAttribute('data-vigil-single-reel')
        &&getComputedStyle(reel).touchAction==='pinch-zoom'&&location.pathname==='/direct/t/friend/';
    };
    </script></body></html>
    """#

    @MainActor
    func testInstagramClosingSendPreservesDirectReelContainment() async throws {
        for mode in ["aria", "display", "opacity", "opening-gap", "closing-gap", "remount", "anonymous"] {
            let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
            controller.add(bridge, name: "vigil")
            controller.addUserScript(WKUserScript(source: "window.__vigilDocumentID='send-roundtrip';" + DOMAdapters.instagramSingleReelGuard,
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            configuration.websiteDataStore = .nonPersistent()
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let window = UIWindow(frame: webView.frame)
            window.rootViewController = UIViewController()
            window.rootViewController?.view.addSubview(webView)
            window.isHidden = false
            defer { webView.removeFromSuperview(); window.isHidden = true; controller.removeScriptMessageHandler(forName: "vigil") }
            let loaded = expectation(description: "Send roundtrip \(mode)")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(Self.instagramSendRoundtripHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
            await fulfillment(of: [loaded], timeout: 5)
            _ = try await webView.evaluateJavaScript("fixtureMode='\(mode)';document.getElementById('preview').click()")
            try await waitForJavaScriptCondition("document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
            for _ in 0..<2 {
                _ = try await webView.evaluateJavaScript("document.getElementById('send').click()")
                try await waitForJavaScriptCondition("document.getElementById('picker')?.dataset.vigilInstagramRecipientSheet==='true'", in: webView)
                let picker = try await webView.evaluateJavaScript(#"""
                    (()=>{const e=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});document.getElementById('recipients').dispatchEvent(e);
                      document.getElementById('query').focus();return !e.defaultPrevented&&document.activeElement.id==='query'
                        &&document.documentElement.hasAttribute('data-vigil-single-reel');})()
                    """#) as? Bool
                XCTAssertEqual(picker, true, "Send keeps native input and the original item pin: \(mode)")
                _ = try await webView.evaluateJavaScript("document.getElementById('dismiss').click()")
                try await waitForJavaScriptCondition("!document.getElementById('viewer').hasAttribute('aria-hidden')", in: webView)
                let contained = try await webView.evaluateJavaScript("fixtureContained()") as? Bool
                XCTAssertEqual(contained, true, "Closing Send must preserve the same Reel's swipe and navigation boundary: \(mode)")
                try await Task.sleep(nanoseconds: 50_000_000)
                let locks = bridge.messages.filter { $0["type"] as? String == "reelScrollLock" }
                XCTAssertTrue(locks.allSatisfy { $0["locked"] as? Bool == true }, "A foreground sheet must never emit an unlock: \(mode)")
                XCTAssertTrue(SocialWebViewStore.instagramGestureRegions(locks.last?["scrollingRegions"]).isEmpty,
                              "Closing Send clears every native picker exception: \(mode)")
            }
            _ = try await webView.evaluateJavaScript("document.getElementById('viewer').remove()")
            try await waitForJavaScriptCondition("!document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
            let chat = try await webView.evaluateJavaScript(#"""
                (()=>{const e=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});document.getElementById('thread').dispatchEvent(e);return !e.defaultPrevented;})()
                """#) as? Bool
            XCTAssertEqual(chat, true, "Actually closing the viewer restores Direct scrolling: \(mode)")
            webView.navigationDelegate = nil
        }
    }
}

extension VigilSocialTests {
    static let instagramCommentsInteractionHTML = #"""
    <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
    body{margin:0}#viewer{position:fixed;inset:0;background:white;z-index:1}video{width:390px;height:700px}
    #portal{position:fixed;inset:0;z-index:3;pointer-events:none}#portal[hidden],#portal.concealed{display:none}
    #portal.fading{opacity:0;transition:opacity 400ms}#portal.fading.shown{opacity:1}
    #comments{position:absolute;bottom:0;width:390px;height:500px;background:white;pointer-events:auto}
    #handle{height:40px;touch-action:none}#list{height:300px;overflow:auto}#rows{height:1600px}
    #close{position:absolute;right:10px;bottom:510px;width:80px;height:32px;pointer-events:auto}
    </style><script>
    window.fetch=async()=>({ok:true,json:async()=>({})});window.fixtureMode='external';window.commentMoves=0;window.handleStarts=0;
    window.commentCloses=0;window.commentPresses=0;window.fixtureInitialPath=location.pathname;window.fixtureEarlyReady=false;
    </script></head><body><main><button id="preview">Received Reel</button></main>
    <div id="portal" hidden><section id="comments"><div id="handle" role="button" aria-label="Drag comments">Grip</div>
    <h2>Comments</h2><div id="list"><div id="rows">Comments list<button id="comment-action">Like comment</button></div></div>
    <textarea placeholder="Add a comment" id="composer"></textarea></section>
    <button id="close" aria-label="Close comments">Close</button></div><script>
    window.fixtureClose=()=>{commentCloses++;document.getElementById('portal').hidden=true;
      document.getElementById('viewer').removeAttribute('aria-hidden');document.getElementById('comments').style.transform='';};
    document.getElementById('close').onpointerup=fixtureClose;
    document.getElementById('comment-action').onpointerup=()=>commentPresses++;
    document.getElementById('list').onpointermove=()=>commentMoves++;
    let drag=null;
    document.getElementById('handle').onpointerdown=e=>{handleStarts++;drag=e.clientY;};
    document.getElementById('handle').onpointermove=e=>{if(drag!==null)document.getElementById('comments').style.transform='translateY('+Math.max(0,e.clientY-drag)+'px)';};
    document.getElementById('handle').onpointerup=e=>{if(drag!==null&&e.clientY-drag>100)fixtureClose();drag=null;};
    document.getElementById('preview').onclick=()=>{
      const viewer=document.createElement('div');viewer.id='viewer';viewer.setAttribute('role','dialog');
      viewer.innerHTML='<video id="reel"></video><button id="open-comments" aria-label="Comments">Comments</button><button id="next" aria-label="Next reel">Next</button>';
      document.body.append(viewer);
      document.getElementById('open-comments').onclick=()=>{
        const portal=document.getElementById('portal');fixtureEarlyReady=false;document.getElementById('viewer').setAttribute('aria-hidden','true');
        if(fixtureMode==='external'){portal.hidden=false;return;}
        if(fixtureMode==='hidden'){setTimeout(()=>portal.hidden=false,80);return;}
        portal.hidden=false;
        if(fixtureMode==='class'){portal.className='concealed';setTimeout(()=>portal.className='',80);}
        if(fixtureMode==='style'){portal.style.display='none';setTimeout(()=>portal.style.display='',80);}
        if(fixtureMode==='fade'){portal.className='fading';requestAnimationFrame(()=>requestAnimationFrame(()=>portal.className='fading shown'));}
      };
    };
    window.fixtureFire=(id,type,y)=>{const e=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,clientX:100,clientY:y});
      document.getElementById(id).dispatchEvent(e);return e.defaultPrevented;};
    window.fixtureCommentsWork=()=>{
      const beforeMoves=commentMoves,beforePresses=commentPresses;
      const list=document.getElementById('list'),wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});list.dispatchEvent(wheel);
      fixtureFire('list','pointerdown',540);const blocked=fixtureFire('list','pointermove',500);fixtureFire('list','pointerup',500);
      fixtureFire('comment-action','pointerdown',560);fixtureFire('comment-action','pointerup',560);
      document.getElementById('composer').focus();document.getElementById('composer').value='Reply';
      return !wheel.defaultPrevented&&!blocked&&commentMoves===beforeMoves+1&&commentPresses===beforePresses+1&&document.activeElement.id==='composer';
    };
    window.fixtureNativeAllows=id=>{const box=document.getElementById(id).getBoundingClientRect(),x=(box.left+box.width/2)/innerWidth,y=(box.top+box.height/2)/innerHeight;
      const lock=fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1);return !!lock?.locked&&lock.scrollingRegions.some(r=>x>=r[0]&&x<=r[0]+r[2]&&y>=r[1]&&y<=r[1]+r[3]);};
    window.fixtureObserveNative=message=>{const opacity=Number(getComputedStyle(document.getElementById('portal')).opacity);
      if(message.type==='reelScrollLock'&&opacity>0.02&&opacity<1&&fixtureNativeAllows('handle'))fixtureEarlyReady=true;};
    window.fixtureBackgroundContained=()=>{fixtureFire('reel','pointerdown',200);const blocked=fixtureFire('reel','pointermove',100);fixtureFire('reel','pointerup',100);
      const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
      history.pushState({},'', '/reel/Other456/');const locks=fixtureLocks.filter(p=>p.type==='reelScrollLock'),lock=locks.at(-1);
      const x=100/innerWidth,y=180/innerHeight;
      return blocked&&next.defaultPrevented&&location.pathname===fixtureInitialPath&&lock?.locked&&locks.every(p=>p.locked)
        &&!lock.scrollingRegions.some(r=>x>=r[0]&&x<=r[0]+r[2]&&y>=r[1]&&y<=r[1]+r[3]);};
    </script></body></html>
    """#

    @MainActor
    func testInstagramCachedCommentsKeepInteractionsHandleAndExternalClose() async throws {
        for mode in ["external", "hidden", "class", "style", "fade"] {
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(source: "window.fixtureLocks=[];Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{vigil:{postMessage:p=>{fixtureLocks.push(p);window.fixtureObserveNative?.(p);}}}}});"
                + DOMAdapters.documentStartScript(for: .instagram, unclassifiedMediaPolicy: .revealUnclassified, audioEnabled: true, contentSafetyEnabled: false),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.script(for: .instagram, audioEnabled: true, contentSafetyEnabled: false),
                                                  injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let config = WKWebViewConfiguration()
            config.userContentController = controller
            config.websiteDataStore = .nonPersistent()
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            let window = UIWindow(frame: webView.frame)
            window.rootViewController = UIViewController()
            window.rootViewController?.view.addSubview(webView)
            window.isHidden = false
            defer { webView.removeFromSuperview(); window.isHidden = true }
            let loaded = expectation(description: "Comments interaction \(mode)")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(Self.instagramCommentsInteractionHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
            await fulfillment(of: [loaded], timeout: 5)
            _ = try await webView.evaluateJavaScript("fixtureMode='\(mode)';document.getElementById('preview').click()")
            try await waitForJavaScriptCondition("document.documentElement.hasAttribute('data-vigil-single-reel')", in: webView)
            for viaHandle in [false, true] {
                _ = try await webView.evaluateJavaScript("document.getElementById('open-comments').click()")
                try await waitForJavaScriptCondition("document.getElementById('comments').dataset.vigilInstagramCommentsSheet==='true'", in: webView)
                try await waitForJavaScriptCondition("fixtureNativeAllows('handle')&&fixtureNativeAllows('list')&&fixtureNativeAllows('close')", in: webView)
                let works = try await webView.evaluateJavaScript("fixtureCommentsWork()&&fixtureBackgroundContained()&&(fixtureMode!=='fade'||fixtureEarlyReady)") as? Bool
                XCTAssertEqual(works, true, "Comments retain their own interactions and the underlying Reel stays contained: \(mode)")
                _ = try await webView.evaluateJavaScript(viaHandle
                    ? "fixtureFire('handle','pointerdown',360);fixtureFire('handle','pointermove',560);fixtureFire('handle','pointerup',560)"
                    : "fixtureFire('close','pointerdown',320);fixtureFire('close','pointermove',330);fixtureFire('close','pointerup',330)")
                try await waitForJavaScriptCondition("document.getElementById('portal').hidden", in: webView)
                try await waitForJavaScriptCondition("fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1)?.scrollingRegions.length===0", in: webView)
                let pinned = try await webView.evaluateJavaScript("fixtureBackgroundContained()&&document.documentElement.hasAttribute('data-vigil-single-reel')") as? Bool
                XCTAssertEqual(pinned, true, "Dismissal must not release Reel containment: \(mode)")
            }
            webView.navigationDelegate = nil
        }
    }
}

extension VigilSocialTests {
    static let instagramInteractionBoundariesHTML = #"""
    <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
    body{margin:0}#thread{height:844px;overflow:auto}#thread>div{height:1200px}
    #preview{display:block;width:150px;height:100px}#viewer{position:fixed;inset:0;background:white;z-index:2}
    #stack{height:844px;overflow:auto}video{display:block;width:390px;height:700px}.card{height:844px}
    .sheet{position:fixed;left:0;top:300px;width:390px;height:544px;background:white;z-index:4;overflow:auto}
    #people{display:flex;width:100%;overflow:auto;height:90px}#people>div{min-width:1000px}
    #query,#search{display:block;height:36px}#comment-list{height:280px;overflow:auto}#rows{height:1600px}
    #sheet.animating{top:620px;height:224px;transition:transform 900ms linear}#sheet.raised{transform:translateY(-300px)}
    </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});window.fixtureMode='release';
    </script></head><body><main id="thread"><div><div id="preview">Received Reel</div><input placeholder="Search messages"></div></main><script>
    window.fixtureFire=(id,type,y=60)=>{const e=new PointerEvent(type,{bubbles:true,cancelable:true,pointerType:'touch',pointerId:1,
      isPrimary:true,clientX:100,clientY:y});document.getElementById(id).dispatchEvent(e);return e.defaultPrevented;};
    window.fixtureOpen=()=>{
      if(document.getElementById('viewer'))return;
      const viewer=document.createElement('div');viewer.id='viewer';
      if(!fixtureMode.includes('anonymous-release'))viewer.setAttribute('role','dialog');
      viewer.innerHTML='<div id="stack"><div class="card"><video id="reel"></video>'
        +'<button id="send" aria-label="Send post">Send</button><button id="comments" aria-label="Comments">Comments</button></div>'
        +'<div class="card"><video></video><button id="next" aria-label="Next reel">Next</button></div></div>';
      if(fixtureMode.startsWith('inplace-')){document.getElementById('preview').before(viewer);viewer.append(document.getElementById('preview'));}
      else document.body.append(viewer);
      if(fixtureMode==='moved-preview')viewer.append(document.getElementById('preview'));
      if(fixtureMode.includes('cold')){
        viewer.style.transformOrigin='top left';viewer.style.transform='scale(0)';viewer.style.transition='transform 600ms linear';
        viewer.getBoundingClientRect();fixtureColdEarly=false;const started=performance.now();
        const observe=()=>{if(document.documentElement.hasAttribute('data-vigil-single-reel')&&viewer.getBoundingClientRect().width<innerWidth*.72)fixtureColdEarly=true;
          if(performance.now()-started<1000)requestAnimationFrame(observe);};
        requestAnimationFrame(()=>requestAnimationFrame(()=>{viewer.style.transform='scale(1)';requestAnimationFrame(observe);}));
      }
      if(fixtureMode==='cold-remount-release'){fixtureColdReturned=false;
        setTimeout(()=>{const replacement=viewer.cloneNode(true);viewer.remove();setTimeout(()=>{document.body.append(replacement);fixtureColdReturned=true;},100);},80);}
      document.getElementById('send').onclick=()=>fixtureSheet(false);
      document.getElementById('comments').onclick=()=>fixtureSheet(true);
      if(fixtureMode.endsWith('-press')){const control=document.getElementById(fixtureMode==='comments-press'?'comments':'send');
        control.onclick=null;control.onpointerup=()=>fixtureSheet(fixtureMode==='comments-press');}
    };
    document.getElementById('preview').onpointerup=()=>{if(!['ordinary-chat','cancelled-preview'].includes(fixtureMode))fixtureOpen();};
    window.fixtureSheet=comments=>{
      if(fixtureMode==='comments-retained')for(let i=0;i<36;i++){const cached=document.createElement('div');cached.hidden=true;cached.setAttribute('role','dialog');cached.innerHTML='<textarea placeholder="Add a comment"></textarea>';document.body.prepend(cached);}
      let sheet=document.createElement('section');sheet.id='sheet';sheet.className='sheet';sheet.setAttribute('role','dialog');
      if(fixtureMode.endsWith('-reused')){
        const stack=document.getElementById('stack');document.getElementById('viewer').append(...stack.children);
        sheet=stack;sheet.id='sheet';sheet.className='sheet';sheet.setAttribute('role','dialog');
      }
      sheet.innerHTML=comments?'<div id="handle" role="button" aria-label="Drag comments" style="height:40px;touch-action:none">Grip</div>'
        +'<h2>Comments</h2><div id="comment-list"><div id="rows">Comments</div></div><textarea id="query" placeholder="Add a comment"></textarea>'
        :'<div id="search-box"><button id="search" aria-label="Search people">Search</button><input id="query" placeholder="Search"></div>'
        +'<div id="people"><div><button id="friend"><img width="40" height="40" alt="Friend">Friend</button></div></div><div id="rows">More recipients</div>';
      sheet.innerHTML+='<button id="close" aria-label="Close">Close</button><div style="height:1000px"></div>';
      if(fixtureMode.endsWith('-reused'))document.getElementById('viewer').append(sheet);else document.body.append(sheet);
      document.getElementById('close').onclick=()=>sheet.remove();
      if(['recipient-anonymous','recipient-unrequested','recipient-anonymous-media','recipient-anonymous-backdrop'].includes(fixtureMode))sheet.removeAttribute('role');
      if(fixtureMode==='recipient-anonymous-media'){const video=document.createElement('video');video.style.cssText='width:390px;height:180px';sheet.append(video);}
      if(fixtureMode==='recipient-anonymous-backdrop')sheet.style.cssText='top:0;height:100vh;background:rgba(0,0,0,.4)';
      if(fixtureMode==='recipient-editable')document.getElementById('search-box').innerHTML='<div id="query" role="searchbox" contenteditable="true" aria-label="Search recipients" style="height:36px"></div>';
      if(fixtureMode.endsWith('-offset')){Object.defineProperty(window,'visualViewport',{configurable:true,value:{width:innerWidth,height:300,offsetTop:260,offsetLeft:0}});}
      if(fixtureMode==='recipient-nested')document.getElementById('search-box').setAttribute('role','dialog');
      if(['recipient-backdrop','recipient-retained'].includes(fixtureMode)){const backdrop=document.createElement('div');backdrop.setAttribute('role','dialog');
        backdrop.id='backdrop';backdrop.style.cssText='position:fixed;inset:0;z-index:3;background:rgba(0,0,0,.4)';
        backdrop.innerHTML='<button id="probe" style="position:absolute;top:100px">Backdrop</button>';
        document.body.append(backdrop);backdrop.append(sheet);
        if(fixtureMode==='recipient-retained'){backdrop.style.background='white';const viewer=document.getElementById('viewer');
          viewer.setAttribute('aria-hidden','true');backdrop.prepend(viewer);}}
      if(fixtureMode==='recipient-animation'){
        sheet.classList.add('animating');fixtureAnimationStart=performance.now();fixtureAnimationSamples=0;fixtureAnimationMisses=0;
        const sample=()=>{const elapsed=performance.now()-fixtureAnimationStart;
          if(elapsed>180&&elapsed<650){fixtureAnimationSamples++;if(!fixtureNativeAllows('search'))fixtureAnimationMisses++;}
          if(elapsed<700)requestAnimationFrame(sample);else fixtureAnimationDone=true;};
        requestAnimationFrame(()=>requestAnimationFrame(()=>{sheet.classList.add('raised');requestAnimationFrame(sample);}));
      }
      if(fixtureMode==='keyboard-ancestor'){
        const shell=document.createElement('div');shell.id='shell';shell.style.cssText='height:700px;overflow:auto';
        const spacer=document.createElement('div');spacer.style.height='1600px';
        const viewer=document.getElementById('viewer');shell.append(...viewer.children,sheet,spacer);viewer.append(shell);
        fixtureFire('reel','pointerdown',200);fixtureFire('reel','pointerup',200);
      }
    };
    window.fixtureNativeAllows=id=>{const box=document.getElementById(id).getBoundingClientRect(),v=visualViewport,scale=innerWidth/(v?.width||innerWidth),
      x=(box.left+box.width/2-(v?.offsetLeft||0))*scale/innerWidth,y=(box.top+box.height/2-(v?.offsetTop||0))*scale/innerHeight;
      const lock=fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1);
      return !!lock?.locked&&lock.scrollingRegions.some(r=>x>=r[0]&&x<=r[0]+r[2]&&y>=r[1]&&y<=r[1]+r[3]);};
    window.fixtureBackground=()=>{
      const blocked=fixtureFire('reel','pointerdown',200);const move=fixtureFire('reel','pointermove',100);fixtureFire('reel','pointerup',100);
      const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});document.getElementById('reel').dispatchEvent(wheel);
      const next=new MouseEvent('click',{bubbles:true,cancelable:true});document.getElementById('next').dispatchEvent(next);
      history.pushState({},'', '/reel/Other456/');
      return !blocked&&move&&wheel.defaultPrevented&&next.defaultPrevented&&location.pathname==='/direct/t/friend/'
        &&fixtureLocks.filter(p=>p.type==='reelScrollLock').every(p=>p.locked);
    };
    window.fixtureBegin=()=>{
      if(fixtureMode==='link-release'){const link=document.createElement('a');link.id='preview';link.href='/reel/Shared123/';
        link.textContent='Received Reel';link.onpointerup=fixtureOpen;link.onclick=e=>e.preventDefault();document.getElementById('preview').replaceWith(link);}
      fixtureFire('preview','pointerdown');
      if(fixtureMode==='cancelled-preview'){fixtureFire('preview','pointercancel');fixtureOpen();return;}
      fixtureFire('preview','pointerup');
      // Let the DOM observer run before the final click, as on a quick Direct activation.
      if(fixtureMode.includes('release')||fixtureMode==='moved-preview'||fixtureMode==='ordinary-chat')return;
      document.getElementById('preview').click();
      // The remaining modes isolate sheet behavior from the opening regression.
      history.replaceState({},'', '/reel/Shared123/');
      history.replaceState({},'', '/direct/t/friend/');
      setTimeout(()=>{
        fixtureFire('reel','pointerdown',200);fixtureFire('reel','pointerup',200);
        const id=fixtureMode.startsWith('comments')?'comments':'send';
        if(fixtureMode.endsWith('-press')){fixtureFire(id,'pointerdown',730);fixtureFire(id,'pointerup',730);}
        else if(fixtureMode==='recipient-unrequested')fixtureSheet(false);else document.getElementById(id).click();
      },80);
    };
    window.fixtureReady=()=>{
      if(['ordinary-chat','cancelled-preview'].includes(fixtureMode))return true;
      if(['recipient-unrequested','recipient-anonymous-media','recipient-anonymous-backdrop'].includes(fixtureMode))return !!document.getElementById('sheet');
      if(fixtureMode.includes('release')||fixtureMode==='moved-preview')return document.documentElement.hasAttribute('data-vigil-single-reel')&&(!fixtureMode.includes('cold')||fixtureColdEarly)&&(fixtureMode!=='cold-remount-release'||fixtureColdReturned);
      const sheet=document.getElementById('sheet');
      return !!sheet&&(fixtureMode.startsWith('comments')?sheet.dataset.vigilInstagramCommentsSheet==='true'
        :sheet.dataset.vigilInstagramRecipientSheet==='true')&&(fixtureMode!=='recipient-animation'||window.fixtureAnimationDone);
    };
    window.fixtureVerify=()=>{
      if(['ordinary-chat','cancelled-preview'].includes(fixtureMode)){
        const e=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100});document.getElementById('thread').dispatchEvent(e);
        return !e.defaultPrevented&&!document.documentElement.hasAttribute('data-vigil-single-reel');
      }
      if(fixtureMode.includes('release')||fixtureMode==='moved-preview'){
        document.getElementById('preview').click();return fixtureBackground();
      }
      if(['recipient-unrequested','recipient-anonymous-media','recipient-anonymous-backdrop'].includes(fixtureMode))
        return !document.getElementById('sheet').hasAttribute('data-vigil-instagram-recipient-sheet')&&!fixtureNativeAllows('friend')&&fixtureBackground();
      if(fixtureMode==='recipient-retired'){const sheet=document.getElementById('sheet');
        if(sheet.hasAttribute('role')){sheet.removeAttribute('role');document.getElementById('search-box').remove();return false;}
        return !sheet.hasAttribute('data-vigil-instagram-recipient-sheet')&&!fixtureNativeAllows('friend')&&fixtureBackground();}
      if(fixtureMode==='comments-offset'){const lock=fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1),x=100/innerWidth,y=20/innerHeight;
        return fixtureNativeAllows('handle')&&!lock.scrollingRegions.some(r=>x>=r[0]&&x<=r[0]+r[2]&&y>=r[1]&&y<=r[1]+r[3])&&fixtureBackground();}
      if(fixtureMode==='recipient-animation'&&(!fixtureAnimationSamples||fixtureAnimationMisses))return false;
      if(!fixtureNativeAllows('query')||(fixtureMode==='recipient-nested'&&!fixtureNativeAllows('friend'))
        ||(['recipient-backdrop','recipient-retained'].includes(fixtureMode)&&(fixtureNativeAllows('probe')||document.getElementById('backdrop').hasAttribute('data-vigil-instagram-recipient-sheet'))))return false;
      const query=document.getElementById('query');query.focus();if(query.isContentEditable)query.textContent='A friend';else query.value='A friend';
      const id=fixtureMode.startsWith('comments')?'comment-list':'people';
      const list=document.getElementById(id);const wheel=new WheelEvent('wheel',{bubbles:true,cancelable:true,deltaY:100,deltaX:100});list.dispatchEvent(wheel);
      fixtureFire(id,'pointerdown',450);const move=fixtureFire(id,'pointermove',420);fixtureFire(id,'pointerup',420);
      const sheet=document.getElementById('sheet');sheet.scrollTop=100;
      const shell=document.getElementById('shell');if(shell){shell.scrollTop=120;shell.dispatchEvent(new Event('scroll'));}
      return !wheel.defaultPrevented&&!move&&document.activeElement===query&&fixtureBackground()
        &&sheet.scrollTop===100&&(!shell||shell.scrollTop===120);
    };
    window.fixtureFinish=()=>{document.getElementById('sheet')?.remove();const viewer=document.getElementById('viewer');
      if(fixtureMode==='cold-explicit-close-release'){const close=document.createElement('button');close.setAttribute('aria-label','Close');
        close.onclick=()=>viewer.remove();viewer.append(close);fixtureClosedAt=performance.now();close.click();}
      else viewer?.remove();};
    window.fixtureReleased=()=>!document.documentElement.hasAttribute('data-vigil-single-reel')
      &&!fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1)?.locked
      &&(fixtureMode!=='cold-explicit-close-release'||performance.now()-fixtureClosedAt<300);
    </script></body></html>
    """#

    @MainActor
    func testInstagramInteractionBoundariesAcrossActivationSheetsAndKeyboard() async throws {
        for mode in ["comments-retained", "cold-explicit-close-release", "cold-release", "cold-remount-release", "inplace-cold-release", "inplace-release", "inplace-anonymous-release", "recipient-editable", "recipient-anonymous", "recipient-unrequested", "recipient-anonymous-media", "recipient-anonymous-backdrop", "recipient-offset", "comments-offset", "release", "anonymous-release", "link-release", "moved-preview", "recipient-animation", "recipient-nested", "recipient-backdrop", "recipient-retained", "recipient-retired",
                     "recipient-reused", "comments-reused", "comments-press", "send-press", "keyboard-ancestor", "cancelled-preview", "ordinary-chat"] {
            let controller = WKUserContentController(), bridge = FixtureScriptMessageHandler()
            controller.add(bridge, name: "vigil")
            controller.addUserScript(WKUserScript(source: "window.__vigilDocumentID='interaction-fixture';window.fixtureLocks=[];"
                + "const post=window.webkit.messageHandlers.vigil.postMessage.bind(window.webkit.messageHandlers.vigil);"
                + "window.webkit.messageHandlers.vigil.postMessage=p=>{fixtureLocks.push(p);post(p);};"
                + DOMAdapters.documentStartScript(for: .instagram, unclassifiedMediaPolicy: .conceal, audioEnabled: true, contentSafetyEnabled: false),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            controller.addUserScript(WKUserScript(source: DOMAdapters.controlsScript(for: .instagram),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let configuration = WKWebViewConfiguration()
            configuration.userContentController = controller
            configuration.websiteDataStore = .nonPersistent()
            let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let window = UIWindow(frame: page.frame)
            window.rootViewController = UIViewController()
            window.rootViewController?.view.addSubview(page)
            window.isHidden = false
            defer { page.removeFromSuperview(); window.isHidden = true }
            let loaded = expectation(description: "Interaction boundary \(mode)")
            let delegate = FixtureNavigationDelegate { loaded.fulfill() }
            page.navigationDelegate = delegate
            page.loadHTMLString(Self.instagramInteractionBoundariesHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
            await fulfillment(of: [loaded], timeout: 5)
            _ = try await page.evaluateJavaScript("fixtureMode='\(mode)';fixtureBegin()")
            try await Task.sleep(nanoseconds: 150_000_000)
            try await waitForJavaScriptCondition("fixtureReady()", in: page)
            try await waitForJavaScriptCondition("fixtureVerify()", in: page)
            let works = try await page.evaluateJavaScript("fixtureVerify()") as? Bool
            XCTAssertEqual(works, true, "Combined interaction: \(mode)")
            _ = try await page.evaluateJavaScript("fixtureFinish()")
            try await waitForJavaScriptCondition("fixtureReleased()", in: page)
            page.navigationDelegate = nil
        }
    }

    @MainActor
    func testInstagramProductionBridgeBindsSheetCoordinateSpace() async throws {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false, websiteDataStore: .nonPersistent())
        let page = store.webView(for: .instagram)
        page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let boundary = try XCTUnwrap(page.gestureRecognizers?.compactMap { $0 as? InstagramSharedItemPanGuard }.first)
        let window = UIWindow(frame: page.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(page)
        window.isHidden = false
        defer { page.removeFromSuperview(); window.isHidden = true }
        // Use the real document identity and WK message handler, without the
        // fixture's JavaScript message recorder or a manual native lock call.
        page.loadHTMLString(Self.instagramInteractionBoundariesHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
        try await waitForJavaScriptCondition("typeof fixtureBegin==='function'&&!!window.__vigilDocumentID", in: page)
        _ = try await page.evaluateJavaScript("fixtureMode='recipient-offset';fixtureBegin()")
        try await waitForJavaScriptCondition("fixtureReady()", in: page)
        for _ in 0..<100 {
            if boundary.viewportSize != nil && !boundary.scrollingRegions.isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(boundary.isEnabled)
        XCTAssertEqual(boundary.viewportSize, CGSize(width: 390, height: 844))
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 90), translation: CGPoint(x: 0, y: -30)))
        XCTAssertTrue(boundary.blocksPan(from: CGPoint(x: 100, y: 20), translation: CGPoint(x: 0, y: -30)))
        page.frame.size.height = 500
        XCTAssertFalse(boundary.blocksPan(from: CGPoint(x: 100, y: 90), translation: CGPoint(x: 0, y: -30)))
        XCTAssertTrue(boundary.blocksPan(from: CGPoint(x: 100, y: 20), translation: CGPoint(x: 0, y: -30)))
    }
}

extension VigilSocialTests {
    @MainActor
    func testInstagramActionRegionsDoNotEnableBackgroundScrolling() throws {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false, websiteDataStore: .nonPersistent())
        let page = store.webView(for: .instagram)
        let boundary = try XCTUnwrap(page.gestureRecognizers?.compactMap { $0 as? InstagramSharedItemPanGuard }.first)
        store.setInstagramReelScrollLocked(true, in: page, activationRegions: [CGRect(x: 0, y: 0, width: 0.1, height: 0.1)])
        XCTAssertFalse(page.scrollView.isScrollEnabled, "Action presses must not enable Reel scrolling")
        XCTAssertFalse(boundary.activationRegions.isEmpty)
        store.setInstagramReelScrollLocked(false, in: page)
        XCTAssertTrue(page.scrollView.isScrollEnabled)
        XCTAssertTrue(boundary.activationRegions.isEmpty)
    }

    static let instagramSuggestedReelsHTML = #"""
    <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
    body{margin:0}#viewer{position:fixed;inset:0;background:white;z-index:2}
    video{display:block;width:390px;height:700px}#rail-title{position:absolute;left:12px;top:12px;z-index:3}
    #cover{position:fixed;inset:0;background:white;z-index:8}#chat-message{position:absolute;left:12px;top:12px}
    </style><script>window.fetch=async()=>({ok:true,json:async()=>({})});</script></head><body>
    <main id="chat"><div id="chat-message">Suggested</div><button id="preview">Received Reel</button></main><script>
    window.fixtureCreate=mode=>{
      const viewer=document.createElement(['main-rail','thread-header'].includes(mode)?'main':'div');viewer.id='viewer';
      if(mode!=='anonymous')viewer.setAttribute('role','dialog');
      viewer.innerHTML='<video id="video" muted playsinline></video><header id="rail-title"><span id="label">Suggested</span></header>';
      if(mode==='warm')viewer.querySelector('#label').textContent='Shared';
      if(mode==='suggested-reels')viewer.querySelector('#label').textContent='Suggested Reels';
      if(mode==='suggested-phrase')viewer.querySelector('#label').textContent='You suggested this';
      if(mode==='wrong-position-right')viewer.querySelector('header').style.left='75%';
      if(mode==='wrong-position-bottom')viewer.querySelector('header').style.top='65%';
      if(mode==='editable-header')viewer.querySelector('header').contentEditable='true';
      if(mode==='textbox-header')viewer.querySelector('header').setAttribute('role','textbox');
      if(mode==='message-header')viewer.querySelector('header').setAttribute('data-message-id','message');
      if(mode==='caption-header')viewer.querySelector('header').setAttribute('data-testid','reel-caption');
      if(mode==='caption-button')viewer.innerHTML='<article><video id="video"></video><button id="label" style="position:absolute;top:12px;left:12px">Suggested</button></article>';
      if(mode==='caption')viewer.innerHTML='<article><video id="video"></video><span id="label" style="position:absolute;top:12px;left:12px">Suggested</span></article>';
      if(mode==='thread-header'||mode==='thread-dialog-header')viewer.insertAdjacentHTML('beforeend','<textarea placeholder="Message"></textarea>');
      if(mode==='hidden')viewer.hidden=true;
      if(mode==='pointerless')viewer.querySelector('video').style.pointerEvents='none';
      if(mode==='panned'){viewer.style.top='260px';viewer.style.height='844px';Object.defineProperty(window,'visualViewport',{configurable:true,value:{width:innerWidth,height:300,offsetTop:260,offsetLeft:0}});}
      document.body.append(viewer);
      if(mode==='covered'){const cover=document.createElement('section');cover.id='cover';cover.setAttribute('role','dialog');
        cover.innerHTML='<h2>Comments</h2><textarea placeholder="Add a comment"></textarea>';document.body.append(cover);}
      if(mode==='recipient'){viewer.querySelector('video').remove();viewer.insertAdjacentHTML('beforeend','<input placeholder="Search people"><button><img width="40" height="40">Friend</button>');}
      if(mode==='animated'){viewer.style.transformOrigin='top left';viewer.style.transform='scale(0)';viewer.style.transition='transform 600ms linear';viewer.getBoundingClientRect();
        requestAnimationFrame(()=>requestAnimationFrame(()=>viewer.style.transform='scale(1)'));}
    };
    window.fixtureActivate=mode=>{
      if(mode==='permalink')history.pushState({},'', '/reel/shared/');
      if(mode==='new-chat')history.pushState({},'', '/direct/t/another-friend/');
      if(mode==='chat'||mode==='chat-button'){if(mode==='chat-button')document.getElementById('chat-message').innerHTML='<button>Suggested</button>';document.getElementById('chat').insertAdjacentHTML('beforeend','<video></video>');return;}
      if(mode==='warm'){document.getElementById('preview').onclick=()=>fixtureCreate(mode);document.getElementById('preview').click();}
      else fixtureCreate(mode);
    };
    window.fixtureSuggestedBlocked=()=>document.getElementById('viewer')?.getAttribute('data-vigil-instagram-suggested-reels')==='blocked'
      &&fixtureLocks.some(p=>p.type==='instagramSuggestedReels')&&document.getElementById('video').paused;
    </script></body></html>
    """#

    @MainActor
    func testInstagramSuggestedReelsAutomaticallyReturnToChatWhileQuarantined() async throws {
        let store = SocialWebViewStore(fixedService: .instagram, loadInitialPages: false, websiteDataStore: .nonPersistent())
        let page = store.webView(for: .instagram)
        page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let boundary = try XCTUnwrap(page.gestureRecognizers?.compactMap { $0 as? InstagramSharedItemPanGuard }.first)
        let window = UIWindow(frame: page.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(page)
        window.isHidden = false
        defer { page.removeFromSuperview(); window.isHidden = true }
        page.loadHTMLString(Self.instagramSuggestedReelsHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
        try await waitForJavaScriptCondition("typeof fixtureActivate==='function'&&!!window.__vigilDocumentID", in: page)
        let returned = expectation(description: "Suggested Reels automatically return to the originating chat")
        let returnProbe = RoutePolicyNavigationDelegate(expectedHost: "www.instagram.com",
            expectedPath: URL(string: "https://www.instagram.com/direct/t/friend/")!.path, expectation: returned)
        // Observe and cancel the return request so the quarantined document
        // remains available for the stale-unlock checks below.
        page.navigationDelegate = returnProbe
        _ = try await page.evaluateJavaScript("fixtureActivate('cold')")
        await fulfillment(of: [returned], timeout: 5)
        XCTAssertEqual(returnProbe.matchedURL?.absoluteString, "https://www.instagram.com/direct/t/friend/")
        try await waitForJavaScriptCondition("document.getElementById('viewer')?.getAttribute('data-vigil-instagram-suggested-reels')==='blocked'", in: page)
        for _ in 0..<100 {
            if store.instagramSuggestedReelsBlocked { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(store.instagramSuggestedReelsBlocked)
        store.setInstagramReelScrollLocked(false, in: page, scrollingRegions: [CGRect(x: 0, y: 0, width: 1, height: 1)])
        store.resumeSuspendedMedia()
        XCTAssertTrue(boundary.isEnabled, "A stale viewer-close report cannot unlock the Suggested surface")
        XCTAssertTrue(boundary.scrollingRegions.isEmpty)
        store.webView(page, didFailProvisionalNavigation: nil,
            withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut))
        guard case .degraded = store.health[.instagram] else {
            return XCTFail("A failed return must offer navigation recovery instead of leaving a blank covered page")
        }
        let retried = expectation(description: "Retry returns to the same chat, retaining containment")
        let retryProbe = RoutePolicyNavigationDelegate(expectedHost: "www.instagram.com",
            expectedPath: URL(string: "https://www.instagram.com/direct/t/friend/")!.path, expectation: retried)
        page.navigationDelegate = retryProbe
        store.retry(.instagram)
        await fulfillment(of: [retried], timeout: 5)
        XCTAssertEqual(retryProbe.matchedURL, returnProbe.matchedURL)
        XCTAssertTrue(store.instagramSuggestedReelsBlocked)
        page.navigationDelegate = store
        page.loadHTMLString(Self.instagramSuggestedReelsHTML, baseURL: URL(string: "https://www.instagram.com/direct/t/friend/")!)
        try await waitForJavaScriptCondition("typeof fixtureActivate==='function'", in: page)
        for _ in 0..<100 {
            if !store.instagramSuggestedReelsBlocked { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(store.instagramSuggestedReelsBlocked, "Only a newly bound trusted document releases the block")
    }
}
