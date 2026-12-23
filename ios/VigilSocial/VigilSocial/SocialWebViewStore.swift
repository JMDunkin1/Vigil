import AVFoundation
import Combine
import CryptoKit
import Foundation
import ImageIO
import MediaPlayer
import Network
import Photos
import UIKit
import UniformTypeIdentifiers
import WebKit

@MainActor
final class InstagramWebView: WKWebView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        scrollView.pinchGestureRecognizer?.isEnabled = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // WebKit creates this recognizer after navigation, sometimes after
        // the view was attached. Keep webpage zoom out of the photo gesture.
        scrollView.pinchGestureRecognizer?.isEnabled = false
    }
}

// WKWebView's root UIScrollView is not the scroller used by every Instagram
// viewer. Own the pan decision above WebKit's nested recognizers, without
// covering the player with a view or intercepting ordinary taps and pinches.
@MainActor
final class InstagramSharedItemPanGuard: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    var scrollingRegions: [CGRect] = []
    var activationRegions: [CGRect] = []
    var carouselRegions: [CGRect] = []
    var viewportSize: CGSize?
    private weak var trackedTouch: UITouch?
    private var touchAllowsCarousel = false

    init(in webView: WKWebView) {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(containPan))
        delegate = self
        maximumNumberOfTouches = 1
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        isEnabled = false
        webView.addGestureRecognizer(self)
    }

    @objc private func containPan() {}

    override func reset() {
        super.reset()
        trackedTouch = nil
        touchAllowsCarousel = false
    }

    private func normalizedPoint(_ point: CGPoint) -> CGPoint? {
        guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        // CSS pixels scale with width. SwiftUI can change the native height
        // during keyboard avoidance before WebKit changes its layout viewport.
        // Retain the reported coordinate space across that native-only resize.
        let height = viewportSize.map { view.bounds.width * $0.height / $0.width } ?? view.bounds.height
        return CGPoint(x: point.x / view.bounds.width, y: point.y / height)
    }

    func blocksPan(from point: CGPoint, translation: CGPoint) -> Bool {
        guard isEnabled, let normalized = normalizedPoint(point) else { return false }
        if scrollingRegions.contains(where: { $0.contains(normalized) }) { return false }
        if activationRegions.contains(where: { $0.contains(normalized) }) { return false }
        if abs(translation.x) > abs(translation.y),
           carouselRegions.contains(where: { $0.contains(normalized) }) { return false }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isEnabled, let point = normalizedPoint(touch.location(in: view)) else { return false }
        // Yield the whole recipient/comments touch immediately. Waiting for
        // the pan threshold lets a keyboard-driven layout move its exception
        // away from the touch and turn a search tap into a cancelling pan.
        if scrollingRegions.contains(where: { $0.contains(point) })
            || activationRegions.contains(where: { $0.contains(point) }) { return false }
        // An additional finger must not replace the first touch's boundary.
        if trackedTouch == nil {
            trackedTouch = touch
            touchAllowsCarousel = carouselRegions.contains { $0.contains(point) }
        }
        return true
    }

    func blocksCurrentTouch(translation: CGPoint) -> Bool {
        guard isEnabled, trackedTouch != nil else { return false }
        // Both permissions belong to the original touch, even if the picker,
        // carousel, or native WebView bounds change before movement begins.
        return !(touchAllowsCarousel && abs(translation.x) > abs(translation.y))
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        blocksCurrentTouch(translation: translation(in: view))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // A nested scroll recognizer must wait for this boundary decision.
        otherGestureRecognizer is UIPanGestureRecognizer
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventedGestureRecognizer is UIPanGestureRecognizer
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

// Keep one unchanged, fixed-service engine per service. Switching changes only
// which engine is visible; web history, page state, and usage ledgers survive.
@MainActor
final class SocialContainerStore: ObservableObject {
    let isCombined: Bool
    let initialService: SocialService
    @Published private(set) var selectedService: SocialService?
    @Published private(set) var stores: [SocialService: SocialWebViewStore] = [:]
    @Published private(set) var migrationReady = false
    @Published private(set) var isResolvingLaunch = true
    let preferences: SocialPreferences
    private var didApplyStartupPreference = false
    private let bundle: Bundle
    private let defaults: UserDefaults
    private let loadInitialPages: Bool
    private var accountStores: [SocialService: [String: SocialWebViewStore]] = [:]

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard,
         combined: Bool? = nil, loadInitialPages: Bool = true,
         commitmentStorage: SocialCommitmentStorage = KeychainSocialCommitmentStorage()) {
        self.bundle = bundle
        self.defaults = defaults
        self.preferences = SocialPreferences(defaults: defaults, commitmentStorage: commitmentStorage)
        self.loadInitialPages = loadInitialPages
        let configured = bundle.object(forInfoDictionaryKey: "VigilService") as? String
        isCombined = combined ?? (configured == "all")
        initialService = configured.flatMap(SocialService.init(rawValue:)) ?? .youtube
        selectedService = isCombined ? nil : initialService
        refreshMigrationReadiness()
        if !isCombined {
            _ = store(for: initialService)
        }
    }

    func refreshMigrationReadiness() {
        defer { applyStartupPreferenceIfReady() }
        #if targetEnvironment(simulator)
        migrationReady = true
        #else
        guard isCombined else { migrationReady = true; return }
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? Data(contentsOf: directory.appendingPathComponent("vigil-social-migration.json")),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        migrationReady = record["schemaVersion"] as? Int == 1 && record["complete"] as? Bool == true
        if migrationReady, let id = record["id"] as? String,
           defaults.string(forKey: "VigilSocial.migration.v1") != id {
            for (key, value) in record["preferences"] as? [String: Any] ?? [:] {
                if SocialService.allCases.contains(where: { key.hasPrefix("VigilSocial.\($0.rawValue).") }) {
                    defaults.set(value, forKey: key)
                }
            }
            defaults.set(id, forKey: "VigilSocial.migration.v1")
        }
        #endif
    }

    func store(for service: SocialService) -> SocialWebViewStore {
        if let existing = stores[service] { return existing }
        let sessionKey = preferences.selectedAccountID(for: service)?.uuidString ?? "existing"
        if let existing = accountStores[service]?[sessionKey] {
            stores[service] = existing
            return existing
        }
        let store = SocialWebViewStore(defaults: defaults, fixedService: service,
                                      bundle: bundle, loadInitialPages: loadInitialPages,
                                      websiteDataStore: isCombined
                                        ? Self.websiteDataStore(for: service, accountID: preferences.selectedAccountID(for: service)) : nil)
        store.accessRestriction = { [weak preferences] in preferences?.isBlocked(for: service) ?? true }
        stores[service] = store
        accountStores[service, default: [:]][sessionKey] = store
        if isCombined { store.openSocialLink = { [weak self] url in self?.open(url) } }
        return store
    }

    static func websiteDataStore(for service: SocialService, accountID: UUID? = nil) -> WKWebsiteDataStore {
        // Instagram keeps its existing store; other services get persistent,
        // isolated stores, including their third-party authentication cookies.
        if service != .instagram, let accountID { return WKWebsiteDataStore(forIdentifier: accountID) }
        switch service {
        case .instagram: return .default()
        case .youtube: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000002")!)
        case .snapchat: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000003")!)
        case .linkedin: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000004")!)
        case .facebook: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000005")!)
        case .x: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000006")!)
        case .tiktok: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000007")!)
        case .reddit: return WKWebsiteDataStore(forIdentifier: UUID(uuidString: "B1853428-14D1-4532-8F11-000000000008")!)
        }
    }

    func accounts(for service: SocialService) -> [SocialAccount] { preferences.accounts(for: service) }

    func selectedAccountID(for service: SocialService) -> UUID? { preferences.selectedAccountID(for: service) }

    @discardableResult
    func addAccount(for service: SocialService, name: String) -> Bool {
        guard migrationReady, service != .instagram, !preferences.isBlocked(for: service),
              let id = preferences.addAccount(for: service, name: name) else { return false }
        selectAccount(id, for: service)
        return true
    }

    func selectAccount(_ id: UUID?, for service: SocialService) {
        guard migrationReady, service != .instagram, !preferences.isBlocked(for: service),
              id == nil || accounts(for: service).contains(where: { $0.id == id }),
              id != selectedAccountID(for: service) else { return }
        stores[service]?.leaveService(relinquishExternalPlayback: true)
        preferences.selectAccount(id, for: service)
        stores.removeValue(forKey: service)
        // Cookie containers change; the single YouTube ledger remains shared.
        if selectedService == service {
            let replacement = store(for: service)
            replacement.requestFreshServiceAccessReceipt()
            replacement.suspendAllMedia(relinquishExternalPlayback: false)
        }
    }

    func renameAccount(_ id: UUID, for service: SocialService, name: String) {
        preferences.renameAccount(id, for: service, name: name)
    }

    var youtubeBackgroundPlaybackEnabled: Bool {
        defaults.object(forKey: "VigilSocial.youtube.backgroundPlayback") == nil
            || defaults.bool(forKey: "VigilSocial.youtube.backgroundPlayback")
    }

    var youtubePictureInPictureEnabled: Bool {
        defaults.object(forKey: "VigilSocial.youtube.pictureInPicture") == nil
            || defaults.bool(forKey: "VigilSocial.youtube.pictureInPicture")
    }

    func setYouTubeBackgroundPlaybackEnabled(_ enabled: Bool) {
        objectWillChange.send()
        defaults.set(enabled, forKey: "VigilSocial.youtube.backgroundPlayback")
        accountStores[.youtube]?.values.forEach { $0.setYouTubeBackgroundPlaybackEnabled(enabled) }
    }

    func setYouTubePictureInPictureEnabled(_ enabled: Bool) {
        objectWillChange.send()
        defaults.set(enabled, forKey: "VigilSocial.youtube.pictureInPicture")
        accountStores[.youtube]?.values.forEach { $0.setYouTubePictureInPictureEnabled(enabled) }
    }

    func enforceRestrictions(at date: Date = Date()) {
        for (service, sessions) in accountStores where preferences.isBlocked(for: service, at: date) {
            for store in sessions.values {
                store.suspendAllMedia(relinquishExternalPlayback: selectedService == service)
            }
        }
    }

    private func applyStartupPreferenceIfReady() {
        guard isCombined, migrationReady, !didApplyStartupPreference else { return }
        didApplyStartupPreference = true
        if let service = preferences.startupService, !preferences.isBlocked(for: service) { select(service) }
    }

    func select(_ service: SocialService) {
        guard migrationReady else { return }
        guard isCombined || service == initialService else { return }
        guard !preferences.isBlocked(for: service) else { enforceRestrictions(); return }
        if let previous = selectedService, previous != service { stores[previous]?.leaveService() }
        let next = store(for: service)
        next.requestFreshServiceAccessReceipt()
        selectedService = service
        finishLaunchHandoff()
        writeSelectionReceipt()
        // The combined view rechecks the system web policy before resuming.
        if !isCombined { next.resumeSuspendedMedia() }
    }

    func beginLaunchHandoff() {
        guard isCombined else { return }
        isResolvingLaunch = true
    }

    func finishLaunchHandoff() { isResolvingLaunch = false }

    func showHome() {
        guard isCombined else { return }
        stores.values.forEach { $0.leaveService() }
        InstagramExternalPlaybackPolicy.relinquish()
        selectedService = nil
        finishLaunchHandoff()
        writeSelectionReceipt()
    }

    private func writeSelectionReceipt() {
        guard isCombined,
              let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: [
                "combined": true,
                "service": selectedService?.rawValue ?? "home",
                "selectedAt": ISO8601DateFormatter().string(from: Date())
              ]) else { return }
        try? data.write(to: directory.appendingPathComponent("vigil-social-selection.json"), options: .atomic)
    }

    func open(_ url: URL) {
        refreshMigrationReadiness()
        guard migrationReady else { return }
        if isCombined && url.scheme == "vigilsocial" && url.host == "home" {
            showHome()
            return
        }
        if let link = SocialIncomingLink(url), isCombined || link.service == initialService {
            guard !preferences.isBlocked(for: link.service) else { enforceRestrictions(); return }
            select(link.service)
            store(for: link.service).open(link)
            return
        }
        // A malformed handoff must never fall back to a Home Screen launcher.
        if url.scheme == "vigilsocial", url.host == "open",
           URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems != nil { return }
        guard let service = SocialService.resolve(url),
              isCombined || service == initialService else { return }
        let isLauncher = url.scheme == "vigilsocial" || url.scheme == "vigil-\(service.rawValue)"
        // Invalid/restricted URLs must not switch to or load another service.
        guard isLauncher else { return }
        select(service)
        // A Home Screen launch resumes the existing page, like opening the old
        // standalone app. Only an explicit content link changes its location.
    }
}

enum InstagramExternalPlaybackPolicy {
    @MainActor
    static func relinquish() {
        let nowPlayingCenter = MPNowPlayingInfoCenter.default()
        nowPlayingCenter.playbackState = .stopped
        nowPlayingCenter.nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }
}

// This is a launch-verification receipt, not the authority for access. The
// live WebKit probe still runs on every check. Persist transitions and the
// first result after each launcher selection without rewriting every poll.
struct SocialServiceAccessReceipt {
    private var lastConfirmed: Bool?
    private var lastDetail: String?

    mutating func invalidate() { lastConfirmed = nil; lastDetail = nil }

    mutating func write(confirmed: Bool, service: SocialService, directory: URL, now: Date = Date(), detail: String = "") throws {
        guard lastConfirmed != confirmed || lastDetail != detail else { return }
        let data = try JSONSerialization.data(withJSONObject: [
            "service": service.rawValue,
            "accessConfirmed": confirmed,
            "checkedAt": ISO8601DateFormatter().string(from: now),
            "detail": String(detail.prefix(2048))
        ])
        try data.write(to: directory.appendingPathComponent("vigil-social-access-\(service.rawValue).json"), options: .atomic)
        // A failed write must remain retryable on the next check.
        lastConfirmed = confirmed
        lastDetail = detail
    }
}

enum InstagramInformationalAccounts {
    static let storageKey = "VigilSocial.instagram.informationalAccounts.v1"
    static let initialAccounts = ["wludining", "whiterhino.asylumfightteam"]

    static func normalizedUsername(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("https://") {
            guard let url = URLComponents(string: value),
                  ["instagram.com", "www.instagram.com"].contains(url.host ?? ""),
                  url.port == nil, url.user == nil, url.password == nil else { return nil }
            let parts = url.path.split(separator: "/")
            guard parts.count == 1 else { return nil }
            value = String(parts[0])
        } else if value.hasPrefix("@") {
            value.removeFirst()
        }
        let reserved = ["accounts", "direct", "explore", "reels", "reel", "p", "stories", "about", "legal", "shop", "shopping", "live"]
        guard value.range(of: #"^[a-z0-9_](?:[a-z0-9._]{0,28}[a-z0-9_])?$"#, options: .regularExpression) != nil,
              !value.contains(".."), !reserved.contains(value) else { return nil }
        return value
    }
}

@MainActor
final class SocialWebViewStore: NSObject, ObservableObject {
    @Published private(set) var selectedService: SocialService
    @Published private(set) var health: [SocialService: AdapterHealth] = [:]
    @Published private var failedConnection: SocialNavigationConnectionFailure?
    @Published private var serviceAccessConnectionIssue: SocialConnectionIssue?
    @Published private(set) var audioPreferences: [SocialService: Bool] = [:]
    @Published private(set) var darkChromePreferences: [SocialService: Bool] = [:]
    @Published private(set) var snapchatChromeColor: UIColor?
    @Published private(set) var youtubeAllowsLandscape = false
    @Published private(set) var youtubeSafariRequest: YouTubeSafariRequest
    @Published private(set) var youtubeBackgroundPlaybackEnabled = true
    @Published private(set) var youtubePictureInPictureEnabled = true
    @Published private(set) var youtubeExternalPlaybackAvailable = false

    @Published private(set) var instagramInformationalAccounts: [String] = []
    @Published private(set) var instagramSuggestedReelsBlocked = false
    private var instagramSuggestedReelsDocumentID: String?
    private var instagramSuggestedReelsReturnTarget: URL?
    private var instagramLastDirectThreadURL: URL?
    private var instagramControlsUserScript: WKUserScript?
    private var instagramDocumentStartUserScript: WKUserScript?
    private var instagramIncomingSharedURL: URL?
    private var instagramPendingIncomingURL: URL?

    let fixedService: SocialService
    private let defaults: UserDefaults
    private let bundle: Bundle
    private let loadInitialPages: Bool
    private let websiteDataStore: WKWebsiteDataStore?
    private var mediaClassifier: (any MediaSafetyClassifying)?
    private var textClassifier: (any PageTextSafetyClassifying)?
    private let unclassifiedMediaPolicy: UnclassifiedMediaPolicy
    private var webViews: [SocialService: WKWebView] = [:]
    private var serviceByWebView: [ObjectIdentifier: SocialService] = [:]
    private var messageBridges: [SocialService: ScriptMessageBridge] = [:]
    private var textInspections: [SocialService: [TextInspectionKey: TextInspection]] = [:]
    private var mainDocumentIDs: [SocialService: String] = [:]
    private var mainDocumentGenerations: [SocialService: UInt64] = [:]
    private var instagramSharedViewerScrollLocked = false
    private var instagramSharedItemPanGuard: InstagramSharedItemPanGuard?
    private var servicesWithUsableContent: Set<SocialService> = []
    private var youtubeProtectionVerified = false
    private var mediaClassificationTasks: [MediaRequestKey: Task<Void, Never>] = [:]
    private var mediaClassificationDeadlineTasks: [MediaRequestKey: Task<Void, Never>] = [:]
    private var nativeMediaClassificationExecutions: Set<UUID> = []
    private var activeMediaRequests: [MediaRequestKey: MediaClassificationRequest] = [:]
    private var pendingMediaRequests: [MediaRequestKey: MediaClassificationRequest] = [:]
    private var pendingMediaOrder: [MediaRequestKey] = []
    private var latestMediaTokens: [MediaRequestKey: String] = [:]
    private var latestMediaRequestIDs: [MediaRequestKey: UUID] = [:]
    private var mediaRetryTasks: [MediaRequestKey: Task<Void, Never>] = [:]
    @Published private var surfaceStates: [SocialService: SocialSurfaceState] = [:]
    private var webContentRecovery: [SocialService: WebContentRecoveryState] = [:]
    private var activeRefreshIDs: [SocialService: UUID] = [:]
    private var mediaPlaybackIsSuspended = false
    private var externalPlaybackMayRelinquish = false
    private var externalPlaybackRelinquishTask: Task<Void, Never>?
    private var serviceAccessReceipt = SocialServiceAccessReceipt()
    private var snapchatRenderSnapshots: [[String: Any]] = []
    private var snapchatExportInProgress = false
    private var snapchatStickerInProgress = false
    private var snapchatStickerLibrary: SnapchatStickerLibrary?
    private(set) var linkedInApplePopup: LinkedInApplePopupController?
    private var instagramCallPopup: InstagramCallPopupController?
    private var instagramCallAccessMonitor: Task<Void, Never>?
    var openSocialLink: ((URL) -> Void)?
    var accessRestriction: (() -> Bool)?
    private let mediaClassificationDeadlineNanoseconds: UInt64
    private var externalPlaybackAuthorization = YouTubeExternalPlaybackAuthorization()
    private var externalPlaybackMonitor: Task<Void, Never>?
    private var externalPlaybackMonitorGeneration: UInt64 = 0
    private var externalPlaybackPolicyProbe: Task<Void, Never>?
    private var externalPlaybackCreditDeadline: Task<Void, Never>?
    private var lastConfirmedServiceAccess: TimeInterval?
    private var serviceNavigationDiagnostic = ""
    private var instagramLastDiagnosticData: Data?
    private(set) var serviceAccessIsSettling = true
    private(set) var serviceAccessDetail = "The protected page is still opening."
    private var playbackIsBackgrounded = false
    private var playbackServiceIsVisible = false
    private var sceneActivityGeneration: UInt64 = 0
    private var youtubeAudioSessionIsActive = false
    private var permittedYouTubeVideoFrameCheckTimes: [String: TimeInterval] = [:]

    private var managedWebViews: [WKWebView] {
        Array(webViews.values) + (instagramCallPopup?.mediaView.map { [$0] } ?? [])
    }

    private static let maximumConcurrentMediaClassifications = 4
    private static let maximumPendingMediaClassifications = 12
    private static let maximumMediaRetryTasks = 12
    static let networkPath = SocialNetworkPath()
    static let youtubePlaybackPositionNamespace = "VigilSocial.youtube.position.v2"

    var connectionIssue: SocialConnectionIssue? {
        if serviceAccessConnectionIssue == .offline { return .offline }
        return failedConnection?.issue ?? serviceAccessConnectionIssue
    }

    init(
        defaults: UserDefaults = .standard,
        fixedService: SocialService? = nil,
        bundle: Bundle = .main,
        loadInitialPages: Bool = true,
        mediaClassifier: (any MediaSafetyClassifying)? = nil,
        textClassifier: (any PageTextSafetyClassifying)? = nil,
        unclassifiedMediaPolicy: UnclassifiedMediaPolicy? = nil,
        websiteDataStore: WKWebsiteDataStore? = nil,
        snapchatStickerLibrary: SnapchatStickerLibrary? = nil,
        mediaClassificationDeadlineNanoseconds: UInt64 = 5_000_000_000
    ) {
        let configured = fixedService
            ?? (bundle.object(forInfoDictionaryKey: "VigilService") as? String).flatMap(SocialService.init(rawValue:))
            ?? .youtube
        self.fixedService = configured
        self.selectedService = configured
        self.youtubeSafariRequest = YouTubeSafariRequest(url: SocialService.youtube.homeURL)
        self.defaults = defaults
        self.bundle = bundle
        self.loadInitialPages = loadInitialPages
        self.websiteDataStore = websiteDataStore
        self.snapchatStickerLibrary = snapchatStickerLibrary
        self.mediaClassifier = mediaClassifier
        self.textClassifier = textClassifier
        self.unclassifiedMediaPolicy = unclassifiedMediaPolicy ?? UnclassifiedMediaPolicy(bundle: bundle)
        self.mediaClassificationDeadlineNanoseconds = max(1, mediaClassificationDeadlineNanoseconds)
        super.init()
        youtubeBackgroundPlaybackEnabled = defaults.object(forKey: "VigilSocial.youtube.backgroundPlayback") == nil
            || defaults.bool(forKey: "VigilSocial.youtube.backgroundPlayback")
        youtubePictureInPictureEnabled = defaults.object(forKey: "VigilSocial.youtube.pictureInPicture") == nil
            || defaults.bool(forKey: "VigilSocial.youtube.pictureInPicture")
        instagramInformationalAccounts = Array(Set(
            (defaults.stringArray(forKey: InstagramInformationalAccounts.storageKey)
                ?? InstagramInformationalAccounts.initialAccounts)
                .compactMap(InstagramInformationalAccounts.normalizedUsername)
        )).sorted()
        for service in SocialService.allCases {
            let key = audioPreferenceKey(service)
            if service == .instagram {
                // The fixed Instagram shell no longer exposes the old native
                // audio toggle. Do not let a legacy off value strand every
                // future session in a muted state with no way to recover.
                audioPreferences[service] = true
                if defaults.object(forKey: key) == nil || !defaults.bool(forKey: key) {
                    defaults.set(true, forKey: key)
                }
            } else {
                audioPreferences[service] = defaults.object(forKey: key) == nil
                    ? true
                    : defaults.bool(forKey: key)
            }
            health[service] = .loading
            surfaceStates[service] = .unknown
        }
        if loadInitialPages { _ = webView(for: selectedService) }
    }

    func select(_ service: SocialService) {
        guard service == fixedService else { return }
        _ = webView(for: fixedService)
    }

    func requestFreshServiceAccessReceipt() {
        serviceAccessReceipt.invalidate()
        lastConfirmedServiceAccess = nil
        serviceAccessIsSettling = true
    }

    func confirmServiceAccess() async -> Bool {
        var confirmed = false
        var checkingConnection = false
        var connectionIssue: SocialConnectionIssue?
        defer {
            if !Task.isCancelled {
                let issue: SocialConnectionIssue?
                if checkingConnection, !confirmed, accessRestriction?() != true {
                    issue = Self.networkPath.isOffline ? .offline : connectionIssue
                } else {
                    issue = nil
                }
                if serviceAccessConnectionIssue != issue { serviceAccessConnectionIssue = issue }
            }
            if !confirmed, !serviceNavigationDiagnostic.isEmpty {
                serviceAccessDetail += " Last navigation: " + serviceNavigationDiagnostic
            }
            lastConfirmedServiceAccess = confirmed ? ProcessInfo.processInfo.systemUptime : nil
            if !confirmed, playbackIsBackgrounded { suspendAllMedia() }
            if bundle.object(forInfoDictionaryKey: "VigilService") as? String == "all",
               let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? serviceAccessReceipt.write(confirmed: confirmed, service: fixedService, directory: directory, detail: confirmed ? "" : serviceAccessDetail)
            }
        }
        serviceAccessIsSettling = false
        serviceAccessDetail = "Vigil could not confirm access under the current web policy."
        guard accessRestriction?() != true else { return false }
        let view = webView(for: fixedService)
        if let url = view.url {
            guard fixedService.allowsNavigation(to: url), !fixedService.isRestrictedSurface(url) else { return false }
        }
        // The device path can diagnose a failed check. Only the protected
        // WebKit probe below can confirm access.
        checkingConnection = true
        guard !Self.networkPath.isOffline else {
            serviceAccessDetail = "The internet connection is offline."
            return false
        }
        if let failedConnection {
            serviceAccessDetail = failedConnection.detail
            return false
        }
        guard let url = view.url else {
            serviceAccessDetail = "The protected page has not established a document URL."
            switch health[fixedService] {
            case let .degraded(detail), let .unsupported(detail), let .advisory(detail):
                serviceAccessDetail = detail
            default: serviceAccessIsSettling = true
            }
            return false
        }
        guard !view.isLoading else {
            serviceAccessDetail = "The protected document is still loading."
            serviceAccessIsSettling = true
            return false
        }
        if fixedService == .youtube, !fixedService.usesUnmodifiedAuthenticationDocument(url) {
            let generation = mainDocumentGenerations[.youtube, default: 0]
            let intact = (try? await view.evaluateJavaScript(Self.youtubeProtectionProbe)) as? Bool == true
            if !intact || !youtubeProtectionVerified {
                youtubeProtectionVerified = false
                view.isHidden = true
                guard await verifyYouTubeProtection(in: view, generation: generation) else {
                    serviceAccessDetail = "YouTube’s playback protections could not start. Reload or update Vigil to retry."
                    return false
                }
            }
        }
        do {
            let result = try await view.callAsyncJavaScript("""
                const diagnostics = [];
                async function check(target, method, duration) {
                    const controller = new AbortController();
                    const timeout = setTimeout(() => controller.abort(), duration);
                    try {
                        const response = await fetch(target.href, {
                            method, cache: 'no-store', credentials: 'include',
                            redirect: 'manual', signal: controller.signal
                        });
                        // A server declining HEAD still demonstrates reachability.
                        // Redirects, opaque responses and system-filter failures do not.
                        const allowed = response.type !== 'opaqueredirect' && !response.redirected
                            && response.status >= 200 && response.status < 600 && response.url === target.href;
                        // Only headers establish reachability. A fallback GET
                        // must not keep downloading a full social page on every
                        // live policy check after that decision is available.
                        try { response.body?.cancel().catch(() => {}); } catch (_) {}
                        if (!allowed) diagnostics.push(method + ' rejected (HTTP ' + response.status + ', exact URL ' + (response.url === target.href) + ')');
                        return allowed ? 'allowed' : 'rejected';
                    } catch (error) {
                        diagnostics.push(method + ' failed: ' + error.name + ': ' + error.message);
                        return error.name === 'TypeError' || error.name === 'AbortError' ? 'unreachable' : 'rejected';
                    }
                    finally { clearTimeout(timeout); }
                }
                const robots = new URL('/robots.txt', location.origin);
                const head = await check(robots, 'HEAD', 2000);
                if (head === 'allowed') return {allowed: true};
                // Some services reject HEAD or their robots resource in a signed-in
                // session. Probe the exact permitted document through the same
                // policy-filtered WebKit process; never use URLSession or cached DOM.
                const document = new URL(location.href);
                document.hash = '';
                const get = await check(document, 'GET', 4000);
                return {
                    allowed: get === 'allowed',
                    unreachable: head === 'unreachable' && get === 'unreachable',
                    detail: diagnostics.join('; ')
                };
                """, arguments: [:], in: nil, contentWorld: .defaultClient)
            // A navigation or a newly active routine invalidates an in-flight result.
            guard !Task.isCancelled, view.url == url, !view.isLoading,
                  failedConnection == nil, !Self.networkPath.isOffline,
                  accessRestriction?() != true else {
                serviceAccessIsSettling = view.isLoading || view.url != url
                return false
            }
            let reply = result as? [String: Any]
            confirmed = reply?["allowed"] as? Bool == true
            if !confirmed, reply?["unreachable"] as? Bool == true { connectionIssue = .unreachable }
            if !confirmed, let detail = reply?["detail"] as? String, !detail.isEmpty {
                serviceAccessDetail = detail
            }
            return confirmed
        } catch {
            serviceAccessIsSettling = view.isLoading || view.url != url
            serviceAccessDetail = "The protected WebKit access check could not complete: \(error.localizedDescription)"
            return false
        }
    }

    func open(_ url: URL) {
        guard let link = SocialIncomingLink(url) else { return }
        open(link)
    }

    func open(_ link: SocialIncomingLink) {
        guard link.service == fixedService, accessRestriction?() != true else { return }
        let destination = link.destination
        if link.service == .instagram {
            let controller = webView(for: .instagram).configuration.userContentController
            instagramIncomingSharedURL = destination
            instagramPendingIncomingURL = destination
            let replacement = DOMAdapters.documentStartScript(
                for: .instagram, unclassifiedMediaPolicy: unclassifiedMediaPolicy,
                audioEnabled: audioEnabled(for: .instagram), contentSafetyEnabled: false,
                sharedContentURL: destination)
            // Rebuild just the bootstrap, preserving every other protection.
            // The seed binds an incoming story to its exact URL at document
            // start, before the normal mutual-friend gate can reject it.
            let scripts = controller.userScripts.map { script in
                script.source == instagramDocumentStartUserScript?.source
                    ? WKUserScript(source: replacement, injectionTime: script.injectionTime,
                        forMainFrameOnly: script.isForMainFrameOnly) : script
            }
            controller.removeAllUserScripts()
            for script in scripts { controller.addUserScript(script) }
            instagramDocumentStartUserScript = scripts.first { $0.source == replacement }
        }
        if link.service == .youtube, link.grantsExternalPlayback,
           let id = SocialIncomingLink.youtubeVideoID(destination) {
            Task { @MainActor in
                let reply = await YouTubeLimitsConnection.send(["action": "external", "videoId": id], bundle: bundle)
                guard reply["ok"] as? Bool == true else {
                    health[fixedService] = .advisory(reply["message"] as? String ?? "Your watch time could not be checked.")
                    return
                }
                webView(for: fixedService).load(URLRequest(url: destination))
            }
        } else {
            webView(for: fixedService).load(URLRequest(url: destination))
        }
    }

    @discardableResult
    func addInstagramInformationalAccount(_ input: String) -> Bool {
        guard let username = InstagramInformationalAccounts.normalizedUsername(input) else { return false }
        guard !instagramInformationalAccounts.contains(username) else { return true }
        instagramInformationalAccounts.append(username)
        instagramInformationalAccounts.sort()
        saveInstagramInformationalAccounts()
        return true
    }

    func removeInstagramInformationalAccount(_ username: String) {
        instagramInformationalAccounts.removeAll { $0 == username }
        saveInstagramInformationalAccounts()
    }

    private func saveInstagramInformationalAccounts() {
        defaults.set(instagramInformationalAccounts, forKey: InstagramInformationalAccounts.storageKey)
        guard let webView = webViews[.instagram], let previous = instagramControlsUserScript else { return }
        let replacement = WKUserScript(
            source: DOMAdapters.installedControlsScript(for: .instagram, informationalAccounts: instagramInformationalAccounts),
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        )
        let controller = webView.configuration.userContentController
        // Materialize before removal: WebKit can expose a bridged live array
        // and return copies of WKUserScript rather than the original objects.
        let scripts = controller.userScripts.map { script in
            script.source == previous.source && script.isForMainFrameOnly
                ? replacement : script
        }
        controller.removeAllUserScripts()
        for script in scripts { controller.addUserScript(script) }
        instagramControlsUserScript = replacement
        // Reload clears all old author decisions, including in-flight lookups and
        // verified story paths, so removal cannot retain an exception in memory.
        webView.reload()
    }

    func webView(for requestedService: SocialService) -> WKWebView {
        let service = requestedService == fixedService ? requestedService : fixedService
        if let existing = webViews[service] { return existing }

        let controller = WKUserContentController()
        let bridge = ScriptMessageBridge { [weak self] message in
            Task { @MainActor in self?.handle(message, service: service) }
        }
        let youtubeLimitsSource = service == .youtube ? Self.bundledYouTubeLimitsScript(in: bundle) : nil
        controller.add(bridge, name: "vigil")
        if service == .youtube {
            controller.addUserScript(WKUserScript(source: Self.youtubeOrientationScript,
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        if service == .youtube {
            controller.addScriptMessageHandler(YouTubeLimitsMessageBridge(bundle: bundle) { [weak self] body, reply in
                await self?.receivedYouTubePlaybackAuthorization(body: body, reply: reply)
            }, contentWorld: .page, name: "vigilYouTube")
            controller.addUserScript(WKUserScript(source: YouTubeExternalPlaybackScript.source,
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
            if let source = youtubeLimitsSource {
                controller.addUserScript(WKUserScript(source: source,
                    injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
        }
        let documentStartUserScript = WKUserScript(
            source: DOMAdapters.documentStartScript(
                for: service,
                unclassifiedMediaPolicy: unclassifiedMediaPolicy,
                audioEnabled: audioEnabled(for: service),
                contentSafetyEnabled: service != .instagram
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(documentStartUserScript)
        if service == .instagram { instagramDocumentStartUserScript = documentStartUserScript }
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.installedFrameSafetyScript(
                for: service,
                audioEnabled: audioEnabled(for: service),
                contentSafetyEnabled: service != .instagram
            ),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: DOMAdapters.installedFrameRoutePolicyGuard(for: service),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let controlsUserScript = WKUserScript(
            source: DOMAdapters.installedControlsScript(for: service, informationalAccounts: instagramInformationalAccounts),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        controller.addUserScript(controlsUserScript)
        if service == .instagram { instagramControlsUserScript = controlsUserScript }
        let youtubeParitySource = service == .youtube
            ? Self.bundledYouTubeParityScript(in: bundle)
            : nil
        if let youtubeParitySource {
            controller.addUserScript(WKUserScript(
                source: youtubeParitySource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = websiteDataStore ?? .default()
        configuration.allowsAirPlayForMediaPlayback = false
        // Every other service keeps the previous no-external-video behavior.
        // The isolated YouTube script exposes PiP only for classified watch
        // media with a persisted ledger reservation.
        configuration.allowsPictureInPictureMediaPlayback = service == .youtube
        configuration.allowsInlineMediaPlayback = true
        // Instagram's adapter enlarges only the touched post photo. Browser
        // viewport zoom would also move the captions, chrome and touch origin.
        configuration.ignoresViewportScaleLimits = false
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // LinkedIn loads its Apple handler asynchronously after the tap. The
        // native delegate still accepts only the confined authentication popup.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = service == .linkedin
        configuration.defaultWebpagePreferences.preferredContentMode = service == .snapchat
            ? .desktop
            : .mobile
        if service == .youtube {
            configuration.applicationNameForUserAgent =
                YouTubeWebCompatibility.unsupportedSafariApplicationNameSuffix
        } else if service == .x {
            configuration.applicationNameForUserAgent = XWebCompatibility.safariApplicationNameSuffix
        }

        // Keep Instagram's stock iPhone WKWebView identity. Replacing the
        // application token also removes Mobile/, selecting Meta's desktop UI.
        let webView = service == .instagram
            ? InstagramWebView(frame: .zero, configuration: configuration)
            : WKWebView(frame: .zero, configuration: configuration)
        if service == .snapchat {
            webView.customUserAgent = SnapchatWebCompatibility.desktopSafariUserAgent
        }
        // RootView applies the exact SwiftUI environment style once the view
        // is mounted, but the first Instagram navigation begins before that
        // representable callback. Seed WebKit from UIKit's current trait first
        // so its initial media-query/layout paint cannot use light appearance
        // for one frame on a dark device.
        if service == .instagram {
            let initialStyle = UITraitCollection.current.userInterfaceStyle
            if initialStyle == .dark || initialStyle == .light {
                webView.overrideUserInterfaceStyle = initialStyle
            }
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Finalize viewport geometry before the first navigation. RootView
        // keeps Instagram, Snapchat, and LinkedIn inside the safe area, so
        // automatic scroll insets would apply that spacing a second time. One
        // invariant policy also prevents the startup resize/flicker seen when
        // Instagram hydrates its fixed shell.
        webView.scrollView.contentInsetAdjustmentBehavior = service == .instagram || service == .snapchat || service == .linkedin
            ? .never
            : .automatic
        if service == .instagram {
            // Resolve the initial canvas against the seeded appearance; the
            // representable supplies the matching page surface once mounted.
            webView.isOpaque = true
            webView.backgroundColor = .systemBackground
            webView.scrollView.backgroundColor = .systemBackground
        }
        webViews[service] = webView
        serviceByWebView[ObjectIdentifier(webView)] = service
        messageBridges[service] = bridge
        SocialMessageNotificationBridge.install(on: webView, service: service) { [weak self] in
            guard let self else { return false }
            return !self.mediaPlaybackIsSuspended && self.hasRecentConfirmedAccess
                && self.accessRestriction?() != true
        }
        if service == .youtube { webView.isHidden = true }
        if service == .youtube, youtubeParitySource == nil || youtubeLimitsSource == nil {
            health[service] = .unsupported(
                "This YouTube build is missing its playback protections. Update Vigil before using YouTube."
            )
        } else if loadInitialPages {
            // Navigation runs in WebKit's processes. Start it before finishing
            // the local scroll/gesture chrome so those independent setup paths
            // overlap during a cold launch.
            // Snapchat's /web landing can return a mobile download shell before
            // it ever offers login. Begin with first-party authentication;
            // its continue URL returns the persistent session to friend chat.
            let initialURL = service.initialWebURL
            webView.load(URLRequest(url: initialURL))
        }

        webView.allowsBackForwardNavigationGestures = service.allowsBackForwardNavigationGestures
        webView.allowsLinkPreview = false
        if service == .instagram { instagramSharedItemPanGuard = InstagramSharedItemPanGuard(in: webView) }
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.isDirectionalLockEnabled = service.usesDirectionalScrollLock
        // A recipient sheet moves when the keyboard changes the viewport.
        // Interactive dismissal treats that adjustment as a dismiss gesture.
        webView.scrollView.keyboardDismissMode = service == .instagram ? .none : .interactive
        if service == .instagram { webView.scrollView.pinchGestureRecognizer?.isEnabled = false }
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(refreshWebView(_:)), for: .valueChanged)
        refreshControl.isEnabled = false
        webView.scrollView.refreshControl = refreshControl
        // UIKit enables vertical bounce when a refresh control is attached.
        // Reassert the fail-closed state until the page reports a safe route.
        webView.scrollView.alwaysBounceVertical = false
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        // Opt in only for a paired developer-tool launch when diagnosing the
        // installed Personal Team build. Ordinary launches remain unchanged.
        if ProcessInfo.processInfo.environment["VIGIL_WEB_INSPECT"] == "1",
           #available(iOS 16.4, *) { webView.isInspectable = true }
        return webView
    }

    func audioEnabled(for service: SocialService) -> Bool {
        audioPreferences[service] ?? true
    }

    func chromeIsDark(for service: SocialService, fallback: Bool = false) -> Bool {
        darkChromePreferences[service] ?? fallback
    }

    func reportedChromeIsDark(for service: SocialService) -> Bool? {
        darkChromePreferences[service]
    }

    func usesFullBleedTop(for service: SocialService) -> Bool {
        service == .instagram && surfaceStates[service]?.fullBleedTop == true
    }

    func toggleAudio(for service: SocialService) {
        let enabled = !audioEnabled(for: service)
        audioPreferences[service] = enabled
        defaults.set(enabled, forKey: audioPreferenceKey(service))
        let literal = enabled ? "true" : "false"
        webViews[service]?.evaluateJavaScript("window.__vigilSetAudioPreference?.(\(literal));")
        if service == .instagram {
            instagramCallPopup?.mediaView?.evaluateJavaScript("window.__vigilSetAudioPreference?.(\(literal));")
        }
    }

    func reload(_ service: SocialService) {
        health[service] = .loading
        setSurface(.unknown, for: service)
        let webView = webView(for: service)
        if service == .youtube {
            webView.reloadFromOrigin()
        } else {
            webView.reload()
        }
    }

    func retry(_ service: SocialService) {
        if service == .instagram, instagramSuggestedReelsBlocked {
            returnFromInstagramSuggestedReels(returnPath: instagramSuggestedReelsReturnTarget?.absoluteString)
            return
        }
        if service == .snapchat {
            // Restart the first-party handoff with the existing cookie store.
            // Reloading a failed post-login document can replay a consumed
            // ticket, while a download shell has already exhausted recovery.
            cancelDocumentWork(for: service)
            health[service] = .loading
            setSurface(.unknown, for: service)
            webView(for: service).load(URLRequest(url: SnapchatWebCompatibility.loginURL))
            return
        }
        reload(service)
    }

    func reloadAfterConnectionFailure() {
        guard connectionIssue != nil, accessRestriction?() != true else { return }
        let service = fixedService
        let view = webView(for: service)
        let url = failedConnection?.retryURL ?? Self.offlineRecoveryURL(view.url, for: service)
        if failedConnection != nil { failedConnection = nil }
        if serviceAccessConnectionIssue != nil { serviceAccessConnectionIssue = nil }
        if service == .instagram, instagramSuggestedReelsBlocked {
            retry(service)
            return
        }
        health[service] = .loading
        setSurface(.unknown, for: service)
        view.load(URLRequest(url: url))
    }

    func goHome(_ service: SocialService) {
        let webView = webView(for: service)
        cancelDocumentWork(for: service)
        health[service] = .loading
        setSurface(.unknown, for: service)
        webView.load(URLRequest(url: service.homeURL))
    }

    func dismissHealth(for service: SocialService) {
        guard case .advisory = health[service] else { return }
        health[service] = .ready
    }

    func goBack(_ service: SocialService) {
        let webView = webView(for: service)
        if webView.canGoBack { webView.goBack() }
    }

    func goForward(_ service: SocialService) {
        let webView = webView(for: service)
        if webView.canGoForward { webView.goForward() }
    }

    func pauseAllMedia() {
        stopYouTubeExternalPlayback()
        managedWebViews.forEach { $0.evaluateJavaScript("window.__vigilPauseAllMedia?.();") }
    }

    func leaveService(relinquishExternalPlayback: Bool = false) {
        instagramCallPopup?.close()
        suspendAllMedia(relinquishExternalPlayback: relinquishExternalPlayback)
        // Invalidate any scene or focus work waiting on the outgoing page.
        playbackServiceIsVisible = false
        sceneActivityGeneration &+= 1
        for webView in managedWebViews {
            webView.endEditing(true)
            webView.closeAllMediaPresentations(completionHandler: nil)
        }
    }

    func suspendAllMedia(relinquishExternalPlayback: Bool = true) {
        instagramCallPopup?.suspendCapture()
        if accessRestriction?() == true || !playbackServiceIsVisible
            || instagramSuggestedReelsBlocked
            || UIApplication.shared.applicationState == .background {
            instagramCallPopup?.close()
        }
        managedWebViews.forEach { SocialNotifications.shared.invalidateWebAlerts(in: $0) }
        stopYouTubeExternalPlayback()
        externalPlaybackMayRelinquish = SocialMediaSuspensionPolicy.relinquishesGlobalAudio(
            requested: relinquishExternalPlayback, serviceIsVisible: playbackServiceIsVisible)
        externalPlaybackRelinquishTask?.cancel()
        guard !mediaPlaybackIsSuspended else {
            if externalPlaybackMayRelinquish { InstagramExternalPlaybackPolicy.relinquish() }
            return
        }
        mediaPlaybackIsSuspended = true
        externalPlaybackRelinquishTask?.cancel()
        if externalPlaybackMayRelinquish { InstagramExternalPlaybackPolicy.relinquish() }

        managedWebViews.forEach { webView in
            webView.evaluateJavaScript(
                "window.__vigilSuspendAllMedia ? window.__vigilSuspendAllMedia() : window.__vigilPauseAllMedia?.();"
            )
            // Submit the page hook first so it can record site playback intent.
            // Do not wait on its completion: a wedged page must still become
            // externally unplayable as the scene backgrounds.
            webView.setAllMediaPlaybackSuspended(true) { [weak self] in
                guard let self, self.mediaPlaybackIsSuspended else { return }
                if self.externalPlaybackMayRelinquish { InstagramExternalPlaybackPolicy.relinquish() }
            }
        }

        guard externalPlaybackMayRelinquish else { return }
        externalPlaybackRelinquishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled,
                  let self,
                  self.mediaPlaybackIsSuspended,
                  self.externalPlaybackMayRelinquish else { return }
            InstagramExternalPlaybackPolicy.relinquish()
        }
    }

    // Native chrome/service switching can leave a visible document unfocused.
    // Restore real WebKit focus before taps so the site can maintain presence
    // and read acknowledgments. Never synthesize those events or clear badges.
    func prepareForegroundInteraction() async {
        guard let view = eligibleForegroundFocusView(),
              let documentID = mainDocumentIDs[fixedService] else { return }
        let focused = try? await view.evaluateJavaScript("document.hasFocus()")
        guard focused as? Bool == false,
              !Task.isCancelled,
              eligibleForegroundFocusView() === view,
              mainDocumentIDs[fixedService] == documentID,
              view.becomeFirstResponder() else { return }
        // Wait for WebKit to process the real focus event before enabling taps.
        // Do not fake a focus/click event or acknowledge its privacy screen.
        _ = try? await view.evaluateJavaScript("document.hasFocus(); window.__vigilPublishSnapchatRenderState?.();")
    }

    private func eligibleForegroundFocusView() -> WKWebView? {
        guard fixedService == .snapchat || fixedService == .instagram,
              playbackServiceIsVisible, !playbackIsBackgrounded,
              hasRecentConfirmedAccess, accessRestriction?() != true,
              UIApplication.shared.applicationState == .active,
              let view = webViews[fixedService], !view.isLoading,
              view.window?.isKeyWindow == true,
              let url = view.url, fixedService.allowsNavigation(to: url),
              fixedService.isCanonicalAppHost(url.host?.lowercased() ?? ""),
              !fixedService.usesUnmodifiedAuthenticationDocument(url),
              !fixedService.isRestrictedSurface(url) else { return nil }
        if fixedService == .snapchat,
           !(url.path == "/web" || url.path.hasPrefix("/web/")) { return nil }
        return view
    }

    func resumeSuspendedMedia() {
        guard !instagramSuggestedReelsBlocked else { return }
        guard accessRestriction?() != true else { suspendAllMedia(); return }
        guard fixedService != .youtube || youtubeProtectionVerified else { suspendAllMedia(); return }
        guard mediaPlaybackIsSuspended else { return }
        mediaPlaybackIsSuspended = false
        externalPlaybackRelinquishTask?.cancel()
        externalPlaybackRelinquishTask = nil
        managedWebViews.forEach { webView in
            webView.setAllMediaPlaybackSuspended(false) { [weak self, weak webView] in
                guard let self, let webView, !self.mediaPlaybackIsSuspended else { return }
                if self.instagramCallPopup?.webView === webView { self.instagramCallPopup?.resumeCapture() }
                webView.evaluateJavaScript("window.__vigilResumeSuspendedMedia?.();")
            }
        }
    }

    func setYouTubeBackgroundPlaybackEnabled(_ enabled: Bool) {
        guard fixedService == .youtube else { return }
        youtubeBackgroundPlaybackEnabled = enabled
        defaults.set(enabled, forKey: "VigilSocial.youtube.backgroundPlayback")
        if !enabled && playbackIsBackgrounded { suspendAllMedia() }
    }

    func setYouTubePictureInPictureEnabled(_ enabled: Bool) {
        guard fixedService == .youtube else { return }
        youtubePictureInPictureEnabled = enabled
        defaults.set(enabled, forKey: "VigilSocial.youtube.pictureInPicture")
        updateYouTubePictureInPicturePermission()
    }

    func requestYouTubePictureInPicture() async -> Bool {
        guard fixedService == .youtube, youtubePictureInPictureEnabled,
              accessRestriction?() != true,
              let snapshot = await youtubePlaybackSnapshot(),
              hasFreshPermittedVideoFrameCheck(snapshot),
              externalPlaybackAuthorization.permits(snapshot, accessConfirmed: hasRecentConfirmedAccess,
                                                     restricted: false), snapshot.playing,
              let webView = webViews[.youtube] else { return false }
        setYouTubeExternalPlaybackAvailable(true)
        updateYouTubePictureInPicturePermission()
        let result = try? await webView.callAsyncJavaScript(
            "return window.__vigilRequestExternalPictureInPicture?.() === true;",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        let requested = result as? Bool == true
        if !requested { health[.youtube] = .advisory("Picture-in-picture is unavailable for this video on this device.") }
        return requested
    }

    // A scene can become inactive for PiP or for the lock screen. Continue only
    // the already-playing YouTube watch player permitted by the install policy;
    // never resume a paused player or hidden companion to stay alive.
    func handleSceneActivity(_ active: Bool, isServiceVisible: Bool) async {
        sceneActivityGeneration &+= 1
        let generation = sceneActivityGeneration
        playbackServiceIsVisible = isServiceVisible
        playbackIsBackgrounded = !active
        if active {
            externalPlaybackPolicyProbe?.cancel()
            externalPlaybackPolicyProbe = nil
            if !isServiceVisible || accessRestriction?() == true {
                suspendAllMedia(relinquishExternalPlayback: isServiceVisible)
            }
            return
        }
        guard isServiceVisible, fixedService == .youtube,
              accessRestriction?() != true,
              !mediaPlaybackIsSuspended,
              let snapshot = await youtubePlaybackSnapshot(),
              generation == sceneActivityGeneration else {
            if generation == sceneActivityGeneration {
                suspendAllMedia(relinquishExternalPlayback: isServiceVisible)
            }
            return
        }
        externalPlaybackAuthorization.sample(snapshot)
        guard snapshot.playing,
              hasFreshPermittedVideoFrameCheck(snapshot),
              youtubeBackgroundPlaybackEnabled || (youtubePictureInPictureEnabled && snapshot.pictureInPicture),
              externalPlaybackAuthorization.permits(snapshot, accessConfirmed: hasRecentConfirmedAccess,
                                                     restricted: false) else { suspendAllMedia(); return }
        guard activateYouTubeAudioSession() else { suspendAllMedia(); return }
        scheduleYouTubeCreditDeadline(snapshot)
        ensureYouTubeExternalPlaybackMonitor()
        externalPlaybackPolicyProbe?.cancel()
        externalPlaybackPolicyProbe = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.playbackIsBackgrounded,
                      self.playbackServiceIsVisible, !self.mediaPlaybackIsSuspended else { return }
                guard await self.confirmServiceAccess() else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private var hasRecentConfirmedAccess: Bool {
        guard let lastConfirmedServiceAccess else { return false }
        let age = ProcessInfo.processInfo.systemUptime - lastConfirmedServiceAccess
        return age >= 0 && age < 10
    }

    private func receivedYouTubePlaybackAuthorization(body: [String: Any], reply: [String: Any]) async {
        guard fixedService == .youtube,
              let action = body["action"] as? String,
              ["start", "renew", "settle"].contains(action) else { return }
        if let lease = reply["lease"] as? [String: Any], let id = lease["videoId"] as? String {
            guard let url = webViews[.youtube]?.url,
                  ["/watch", "/watch/"].contains(url.path),
                  SocialIncomingLink.youtubeVideoID(url) == id else { return }
        }
        externalPlaybackAuthorization.receive(request: body, reply: reply)
        if let snapshot = await youtubePlaybackSnapshot() {
            // Capture a paused baseline before a new ledger reply reaches the
            // page and starts playback. Renewals retain accumulated progress.
            externalPlaybackAuthorization.sample(snapshot)
            setYouTubeExternalPlaybackAvailable(externalPlaybackAuthorization.permits(
                snapshot, accessConfirmed: hasRecentConfirmedAccess, restricted: accessRestriction?() == true)
                && hasFreshPermittedVideoFrameCheck(snapshot))
            if youtubeExternalPlaybackAvailable { scheduleYouTubeCreditDeadline(snapshot) }
        } else { setYouTubeExternalPlaybackAvailable(false) }
        updateYouTubePictureInPicturePermission()
        ensureYouTubeExternalPlaybackMonitor()
    }

    private func ensureYouTubeExternalPlaybackMonitor() {
        guard fixedService == .youtube, externalPlaybackAuthorization.hasLease,
              externalPlaybackMonitor == nil else { return }
        externalPlaybackMonitorGeneration &+= 1
        let generation = externalPlaybackMonitorGeneration
        externalPlaybackMonitor = Task { @MainActor [weak self] in
            defer {
                if self?.externalPlaybackMonitorGeneration == generation { self?.externalPlaybackMonitor = nil }
            }
            while !Task.isCancelled {
                guard let self, self.externalPlaybackAuthorization.hasLease else { return }
                guard let snapshot = await self.youtubePlaybackSnapshot() else {
                    guard !Task.isCancelled, self.externalPlaybackMonitorGeneration == generation else { return }
                    self.setYouTubeExternalPlaybackAvailable(false)
                    self.updateYouTubePictureInPicturePermission()
                    // Foreground playback already has the page's ledger and
                    // safety gates. A busy WebKit process must not let this
                    // auxiliary PiP probe suspend the entire visible player.
                    // External playback still fails closed on a missing probe.
                    if self.playbackIsBackgrounded { self.suspendAllMedia(); return }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }
                guard !Task.isCancelled, self.externalPlaybackMonitorGeneration == generation else { return }
                self.externalPlaybackAuthorization.sample(snapshot)
                let allowed = self.externalPlaybackAuthorization.permits(
                    snapshot, accessConfirmed: self.hasRecentConfirmedAccess,
                    restricted: self.accessRestriction?() == true) && self.hasFreshPermittedVideoFrameCheck(snapshot)
                self.setYouTubeExternalPlaybackAvailable(allowed)
                self.updateYouTubePictureInPicturePermission()
                if allowed { self.scheduleYouTubeCreditDeadline(snapshot) }
                if allowed, snapshot.playing,
                   self.youtubeBackgroundPlaybackEnabled || snapshot.pictureInPicture,
                   !self.activateYouTubeAudioSession() {
                    self.suspendAllMedia()
                    return
                }
                if self.accessRestriction?() == true
                    || ((self.playbackIsBackgrounded || snapshot.pictureInPicture) && !allowed)
                    || (self.playbackIsBackgrounded && !snapshot.playing) {
                    self.suspendAllMedia()
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    private func youtubePlaybackSnapshot() async -> YouTubeExternalPlaybackSnapshot? {
        guard let webView = webViews[.youtube] else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<YouTubeExternalPlaybackSnapshot?, Never>) in
            var completed = false
            let timeout = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard !Task.isCancelled, !completed else { return }
                completed = true
                continuation.resume(returning: nil)
            }
            webView.callAsyncJavaScript("return window.__vigilExternalPlaybackSnapshot?.();",
                                       arguments: [:], in: nil, in: .defaultClient) { result in
                Task { @MainActor in
                    guard !completed else { return }
                    completed = true
                    timeout.cancel()
                    switch result {
                    case .success(let value): continuation.resume(returning: YouTubeExternalPlaybackSnapshot(result: value))
                    case .failure: continuation.resume(returning: nil)
                    }
                }
            }
        }
    }

    // The authorization monitor samples five times per second. Only a change
    // needs to invalidate SwiftUI; policy checks and WebKit updates still run.
    func setYouTubeExternalPlaybackAvailable(_ available: Bool) {
        guard youtubeExternalPlaybackAvailable != available else { return }
        youtubeExternalPlaybackAvailable = available
    }

    private func updateYouTubePictureInPicturePermission() {
        guard fixedService == .youtube, let webView = webViews[.youtube] else { return }
        let id = youtubeExternalPlaybackAvailable ? externalPlaybackAuthorization.videoID : nil
        webView.callAsyncJavaScript("window.__vigilExternalPlaybackPermission?.(videoID, enabled);",
            arguments: ["videoID": id as Any? ?? NSNull(), "enabled": youtubePictureInPictureEnabled],
            in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func stopYouTubeExternalPlayback() {
        guard fixedService == .youtube else { return }
        externalPlaybackAuthorization.reset()
        setYouTubeExternalPlaybackAvailable(false)
        externalPlaybackMonitor?.cancel()
        externalPlaybackMonitor = nil
        externalPlaybackMonitorGeneration &+= 1
        externalPlaybackPolicyProbe?.cancel()
        externalPlaybackPolicyProbe = nil
        externalPlaybackCreditDeadline?.cancel()
        externalPlaybackCreditDeadline = nil
        if youtubeAudioSessionIsActive {
            youtubeAudioSessionIsActive = false
            InstagramExternalPlaybackPolicy.relinquish()
        }
        webViews[.youtube]?.callAsyncJavaScript("window.__vigilStopExternalPlayback?.();",
            arguments: [:], in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func activateYouTubeAudioSession() -> Bool {
        guard !youtubeAudioSessionIsActive else { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            youtubeAudioSessionIsActive = true
            return true
        } catch { return false }
    }

    private func scheduleYouTubeCreditDeadline(_ snapshot: YouTubeExternalPlaybackSnapshot) {
        externalPlaybackCreditDeadline?.cancel()
        externalPlaybackCreditDeadline = nil
        guard snapshot.playing, playbackIsBackgrounded || snapshot.pictureInPicture else { return }
        let milliseconds = min(5_000, externalPlaybackAuthorization.remainingPlaybackMilliseconds)
        guard milliseconds > 0 else { suspendAllMedia(); return }
        let lease = externalPlaybackAuthorization.leaseID
        externalPlaybackCreditDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(milliseconds * 1_000_000))
            guard !Task.isCancelled, let self, self.externalPlaybackAuthorization.leaseID == lease else { return }
            // A wedged WebKit sample must not keep playing past the persisted
            // reservation. Successful progress samples and renewals re-arm it.
            self.suspendAllMedia()
        }
    }

    private func hasFreshPermittedVideoFrameCheck(_ snapshot: YouTubeExternalPlaybackSnapshot) -> Bool {
        guard let id = snapshot.mediaID else { return false }
        return YouTubeExternalPlaybackFramePolicy.isFresh(
            completedAt: permittedYouTubeVideoFrameCheckTimes[id],
            uptime: ProcessInfo.processInfo.systemUptime)
    }

    private func recordYouTubeVideoFrameCheck(_ request: MediaClassificationRequest,
                                             verdict: ContentSafetyVerdict,
                                             completedValidFrameCheck: Bool) {
        guard request.key.service == .youtube, request.frame.isMainFrame,
              request.kind == "videoFrame",
              request.key.documentID == mainDocumentIDs[.youtube] else { return }
        let permitted = YouTubeExternalPlaybackFramePolicy.permitsCompletedFrameCheck(
            verdict: verdict, policy: unclassifiedMediaPolicy,
            completedValidFrameCheck: completedValidFrameCheck)
        permittedYouTubeVideoFrameCheckTimes[request.key.id] = permitted ? ProcessInfo.processInfo.systemUptime : nil
    }

    @objc private func refreshWebView(_ sender: UIRefreshControl) {
        guard let webView = webViews.values.first(where: { $0.scrollView.refreshControl === sender }),
              let service = service(for: webView) else { sender.endRefreshing(); return }
        guard activeRefreshIDs[service] == nil else { return }
        guard let surface = surfaceStates[service], surface.allowsRefresh,
              service != .instagram || (selectedService == service && !instagramSuggestedReelsBlocked && !instagramSharedViewerScrollLocked)
        else { sender.endRefreshing(); return }
        let refreshID = UUID()
        activeRefreshIDs[service] = refreshID
        guard service == .instagram else {
            setSurface(.unknown, for: service)
            webView.reload()
            return
        }

        setSurface(surface, for: service)
        let url = webView.url
        let documentID = mainDocumentIDs[service]
        let generation = mainDocumentGenerations[service]
        Task { [weak self, weak webView] in
            guard let self, let webView else { return }
            let recovered = try? await webView.callAsyncJavaScript(
                "return await window.__vigilRecoverEmptyFriendsFeed?.();",
                arguments: [:], in: nil, contentWorld: .page)
            guard self.webViews[service] === webView, self.activeRefreshIDs[service] == refreshID else { return }
            guard recovered as? Bool != true, self.selectedService == service, webView.url == url,
                  let url, url.path.isEmpty || url.path == "/",
                  self.mainDocumentIDs[service] == documentID, self.mainDocumentGenerations[service] == generation,
                  self.surfaceStates[service]?.allowsRefresh == true,
                  !self.instagramSuggestedReelsBlocked, !self.instagramSharedViewerScrollLocked else {
                self.finishWebViewRefresh(webView, for: service)
                return
            }
            self.setSurface(.unknown, for: service)
            webView.evaluateJavaScript("window.__vigilResetFriendsFeedForRefresh?.();", completionHandler: nil)
            if webView.reloadFromOrigin() == nil {
                self.finishWebViewRefresh(webView, for: service, restoreInstagramFeed: true)
            }
        }
    }

    private func finishWebViewRefresh(_ webView: WKWebView, for service: SocialService,
                                      restoreInstagramFeed: Bool = false) {
        let wasRefreshing = activeRefreshIDs.removeValue(forKey: service) != nil
        webView.scrollView.refreshControl?.endRefreshing()
        if wasRefreshing, let surface = surfaceStates[service] { setSurface(surface, for: service) }
        if wasRefreshing, service == .instagram, restoreInstagramFeed {
            webView.evaluateJavaScript("window.__vigilRestoreFriendsFeedAfterRefreshFailure?.();")
        }
    }

    // Watch pages only: feed previews must never unlock browsing rotation.
    static let youtubeOrientationScript = """
    (() => {
      let previous;
      const update = () => {
        const watch = location.pathname === '/watch' && new URLSearchParams(location.search).has('v');
        const video = document.querySelector('video');
        const fullscreen = Boolean(document.fullscreenElement || document.webkitFullscreenElement || video?.webkitDisplayingFullscreen);
        const allowed = Boolean(watch && video && !video.ended &&
          ((!video.paused && video.readyState >= 2) || fullscreen));
        if (allowed === previous) return;
        previous = allowed;
        window.webkit.messageHandlers.vigil.postMessage({type: 'videoOrientation', allowed});
      };
      for (const event of ['playing', 'pause', 'ended', 'emptied', 'loadeddata',
        'fullscreenchange', 'webkitfullscreenchange', 'webkitbeginfullscreen',
        'webkitendfullscreen', 'popstate', 'yt-navigate-finish']) {
        document.addEventListener(event, update, true);
        window.addEventListener(event, update, true);
      }
      setInterval(update, 250);
      update();
    })();
    """

    private func handle(_ message: WKScriptMessage, service: SocialService) {
        let frame = message.frameInfo
        let url = frame.isMainFrame ? (frame.request.url ?? message.webView?.url) : frame.request.url
        guard let url else { return }
        let permitted = frame.isMainFrame
            ? service.allowsNavigation(to: url)
            : service.allowsEmbeddedNavigation(to: url)
        guard permitted else { return }
        if !frame.isMainFrame, url.scheme?.lowercased() == "https" {
            let origin = frame.securityOrigin
            let requestedPort = url.port ?? 443
            guard origin.protocol.lowercased() == "https",
                  origin.host.lowercased() == url.host?.lowercased(),
                  origin.port == 0 || origin.port == requestedPort else { return }
        }
        let payload = message.body
        guard let body = payload as? [String: Any], let type = body["type"] as? String else { return }
        if !frame.isMainFrame && type != "mediaCandidate" && type != "pageText" { return }
        if frame.isMainFrame, ["health", "surface", "reelScrollLock"].contains(type) {
            guard Self.isCurrentMainDocumentMessage(
                body["documentID"],
                currentDocumentID: mainDocumentIDs[service]
            ) else { return }
        }
        switch type {
        case "instagramCallOptions":
            guard service == .instagram, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let opener = message.webView, opener === webViews[.instagram],
                  let thread = Self.instagramDirectThreadURL(opener.url?.absoluteString),
                  let path = body["path"] as? String, thread.path == URL(string: path)?.path,
                  InstagramCallPolicy.allowsPopupStart(URL(string: "about:blank")!, from: opener.url) else { return }
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = opener.configuration.websiteDataStore
            _ = makeInstagramCallPopup(configuration: configuration, opener: opener, thread: thread)
        case "instagramSearchOpen":
            guard service == .instagram, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let documentID = body["documentID"] as? String,
                  let requestID = body["requestID"] as? String, UUID(uuidString: requestID) != nil,
                  let destination = body["destination"] as? String, destination.utf8.count <= 2048,
                  let webView = message.webView, let sourceURL = webView.url,
                  InstagramReferenceSearchPolicy.isSearch(sourceURL),
                  let url = URL(string: destination, relativeTo: sourceURL)?.absoluteURL,
                  InstagramReferenceSearchPolicy.isMediaResult(url), service.allowsNavigation(to: url),
                  url.query == nil, url.fragment == nil, url.host?.lowercased() == sourceURL.host?.lowercased() else { return }
            Task { [weak self, weak webView] in
                guard let self, let webView else { return }
                let allowed = (try? await webView.callAsyncJavaScript(
                    "return window.__vigilInstagramReferenceSearch?.allowsResult(destination) === true;",
                    arguments: ["destination": url.absoluteString], in: frame, contentWorld: .page)) as? Bool == true
                guard webView.url == sourceURL,
                      Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: self.mainDocumentIDs[service]) else { return }
                if allowed {
                    // A native document load avoids Instagram intercepting an
                    // assigned URL into its retained, concealed Search viewer.
                    // The navigation delegate independently checks the same
                    // approval and the destination installs the single-item guard.
                    webView.load(URLRequest(url: url))
                }
                _ = try? await webView.callAsyncJavaScript(
                    "window.__vigilResolveInstagramSearchOpen?.(documentID, requestID);",
                    arguments: ["documentID": documentID, "requestID": requestID],
                    in: frame, contentWorld: .page)
            }
        case "instagramSearchText":
            guard service == .instagram, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let documentID = body["documentID"] as? String,
                  let requestID = body["requestID"] as? String, UUID(uuidString: requestID) != nil,
                  let text = body["text"] as? String, !text.isEmpty, text.utf8.count <= 96_000,
                  let webView = message.webView else { return }
            Task { [weak self, weak webView] in
                guard let self, let webView else { return }
                let verdict = await self.resolvedTextClassifier().classify(pageText: text, wasTruncated: false)
                guard Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: self.mainDocumentIDs[service]) else { return }
                _ = try? await webView.callAsyncJavaScript(
                    "window.__vigilResolveInstagramSearchText?.(documentID, requestID, verdict);",
                    arguments: ["documentID": documentID, "requestID": requestID, "verdict": verdict.rawValue],
                    in: frame, contentWorld: .page)
            }
        case "videoOrientation":
            guard service == .youtube, frame.isMainFrame else { return }
            let allowed = body["allowed"] as? Bool == true
            if youtubeAllowsLandscape != allowed { youtubeAllowsLandscape = allowed }
        case "reelScrollLock":
            guard service == .instagram, frame.isMainFrame,
                  let locked = body["locked"] as? Bool,
                  let webView = message.webView else { return }
            if ProcessInfo.processInfo.environment["VIGIL_WEB_INSPECT"] == "1",
               Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
               let diagnostics = body["diagnostics"] as? [String: Any],
               JSONSerialization.isValidJSONObject(diagnostics),
               let diagnosticData = try? JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys]),
               diagnosticData.count <= 16_384, diagnosticData != instagramLastDiagnosticData,
               let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                instagramLastDiagnosticData = diagnosticData
                let receipt: [String: Any] = ["capturedAt": ISO8601DateFormatter().string(from: Date()),
                    "path": webView.url?.path ?? "", "diagnostics": diagnostics]
                if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) {
                    try? data.write(to: directory.appendingPathComponent("vigil-instagram-diagnostics.json"), options: .atomic)
                }
            }
            let viewport = Self.instagramGestureViewport(body["viewportSize"])
            let validViewport = body["viewportSize"] == nil || viewport != nil
            setInstagramReelScrollLocked(locked, in: webView,
                scrollingRegions: validViewport ? Self.instagramGestureRegions(body["scrollingRegions"]) : [],
                carouselRegions: validViewport ? Self.instagramGestureRegions(body["carouselRegions"]) : [],
                activationRegions: validViewport ? Self.instagramGestureRegions(body["activationRegions"]) : [],
                viewportSize: viewport)
        case "instagramSuggestedReels":
            guard service == .instagram, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let webView = message.webView, webViews[.instagram] === webView else { return }
            if !instagramSuggestedReelsBlocked {
                instagramSuggestedReelsDocumentID = mainDocumentIDs[service]
                instagramSuggestedReelsBlocked = true
                setInstagramReelScrollLocked(true, in: webView)
                suspendAllMedia(relinquishExternalPlayback: false)
                returnFromInstagramSuggestedReels(returnPath: body["returnPath"] as? String)
            }
        case "documentReady":
            guard frame.isMainFrame,
                  let documentID = body["documentID"] as? String,
                  !documentID.isEmpty,
                  documentID.utf8.count <= 128 else { return }
            if let currentDocumentID = mainDocumentIDs[service] {
                guard currentDocumentID == documentID else { return }
            } else {
                mainDocumentIDs[service] = documentID
            }
            if service == .instagram, instagramSuggestedReelsBlocked, instagramSuggestedReelsDocumentID != documentID {
                if let webView = message.webView { clearInstagramSuggestedReelsBlock(in: webView) }
            }
            if service == .instagram { synchronizeInstagramSharedItem(in: message.webView) }
        case "health":
            if service == .instagram, instagramSuggestedReelsBlocked { return }
            let detail = body["detail"] as? String ?? ""
            let nextHealth: AdapterHealth
            switch body["state"] as? String {
            case "ready":
                servicesWithUsableContent.insert(service)
                nextHealth = .ready
            case "unsupported": nextHealth = .unsupported(detail)
            case "degraded":
                nextHealth = isAdvisoryHealthMessage(detail)
                    || Self.isRecoverableInstagramHealthReport(
                        detail,
                        service: service,
                        hadUsableContent: servicesWithUsableContent.contains(service)
                    )
                    ? .advisory(detail)
                    : .degraded(detail)
            default: nextHealth = .loading
            }
            // A usable YouTube DOM does not prove that the separate allowance
            // and ad scripts installed. Never let that report clear a failed check.
            if service == .youtube, !youtubeProtectionVerified { return }
            if health[service] != nextHealth { health[service] = nextHealth }
        case "audio":
            guard let enabled = body["enabled"] as? Bool,
                  audioPreferences[service] != enabled else { return }
            audioPreferences[service] = enabled
            defaults.set(enabled, forKey: audioPreferenceKey(service))
        case "snapchatRenderState":
            guard service == .snapchat, frame.isMainFrame, playbackServiceIsVisible,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]) else { return }
            recordSnapchatRenderState(body)
        case "snapchatFocus":
            guard service == .snapchat, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  playbackServiceIsVisible, !playbackIsBackgrounded,
                  !mediaPlaybackIsSuspended, hasRecentConfirmedAccess,
                  accessRestriction?() != true,
                  UIApplication.shared.applicationState == .active,
                  let webView = webViews[service], !webView.isLoading,
                  webView.window?.isKeyWindow == true else { return }
            // Only the foreground, policy-verified chat can acquire the native
            // responder. Background services keep Snapchat's real away shield.
            webView.becomeFirstResponder()
        case "snapchatExport":
            guard service == .snapchat, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let webView = message.webView,
                  SnapchatMediaPolicy.isTrustedDocument(webView.url),
                  !snapchatExportInProgress,
                  let requestID = body["requestID"] as? String, UUID(uuidString: requestID) != nil,
                  let documentID = body["documentID"] as? String,
                  let mimeType = body["mimeType"] as? String,
                  SnapchatMediaPolicy.exportMIMETypes.contains(mimeType),
                  let encoded = body["base64"] as? String,
                  encoded.utf8.count <= SnapchatMediaPolicy.maximumEncodedBytes,
                  let data = Data(base64Encoded: encoded), !data.isEmpty,
                  data.count <= SnapchatMediaPolicy.maximumMediaBytes else { return }
            // saveSnapchatMedia checks foreground access and the live policy
            // before classification and again before writing. Refresh stale
            // receipts there for each photo, including a long-running group.
            snapchatExportInProgress = true
            Task { [weak self, weak webView] in
                guard let self else { return }
                guard let webView else { self.snapchatExportInProgress = false; return }
                await self.saveSnapchatMedia(data, mimeType: mimeType, requestID: requestID,
                                            documentID: documentID, in: webView)
            }
        case "snapchatSticker":
            guard service == .snapchat, frame.isMainFrame,
                  Self.isCurrentMainDocumentMessage(body["documentID"], currentDocumentID: mainDocumentIDs[service]),
                  let webView = message.webView, SnapchatMediaPolicy.isTrustedDocument(webView.url),
                  let documentID = body["documentID"] as? String,
                  let requestID = body["requestID"] as? String, UUID(uuidString: requestID) != nil,
                  let action = body["action"] as? String, ["save", "list", "use", "remove"].contains(action),
                  !snapchatStickerInProgress else { return }
            snapchatStickerInProgress = true
            Task { [weak self, weak webView] in
                guard let self else { return }
                guard let webView else { self.snapchatStickerInProgress = false; return }
                await self.handleSnapchatSticker(body, action: action, requestID: requestID,
                                                documentID: documentID, in: webView)
            }
        case "chromeColor":
            guard service == .snapchat, frame.isMainFrame,
                  let rgb = body["rgb"] as? [Double], rgb.count == 3,
                  rgb.allSatisfy({ $0.isFinite && (0...255).contains($0) }) else { return }
            let color = UIColor(red: CGFloat(rgb[0] / 255), green: CGFloat(rgb[1] / 255),
                                blue: CGFloat(rgb[2] / 255), alpha: 1)
            if snapchatChromeColor != color { snapchatChromeColor = color }
        case "appearance":
            guard let dark = body["dark"] as? Bool,
                  darkChromePreferences[service] != dark else { return }
            darkChromePreferences[service] = dark
        case "surface":
            guard let reportedService = body["service"] as? String,
                  reportedService == service.rawValue,
                  let route = body["route"] as? String,
                  !route.isEmpty,
                  route.utf8.count <= 64,
                  let refreshEligible = body["refreshEligible"] as? Bool,
                  let blocksRefresh = body["blocksRefresh"] as? Bool else {
                setSurface(.unknown, for: service)
                return
            }
            if service == .instagram, let thread = Self.instagramDirectThreadURL(body["directThreadPath"] as? String)
                ?? Self.instagramDirectThreadURL(message.webView?.url?.absoluteString) {
                instagramLastDirectThreadURL = thread
            }
            setSurface(
                SocialSurfaceState(
                    route: route,
                    refreshEligible: refreshEligible,
                    blocksRefresh: blocksRefresh,
                    fullBleedTop: body["fullBleedTop"] as? Bool ?? false
                ),
                for: service
            )
        case "playback":
            guard service == .youtube,
                  let key = body["key"] as? String,
                  !key.isEmpty,
                  let position = body["position"] as? Double,
                  position.isFinite else { return }
            defaults.set(position, forKey: playbackKey(key))
        case "playbackRequest":
            guard service == .youtube,
                  let key = body["key"] as? String,
                  !key.isEmpty else { return }
            let position = defaults.double(forKey: playbackKey(key))
            guard position > 1 else { return }
            let encodedKey = javascriptString(key)
            webViews[service]?.evaluateJavaScript("window.__vigilRestorePlayback?.(\(encodedKey), \(position));")
        case "mediaCandidate":
            handleMediaCandidate(body, service: service, frame: frame)
        case "pageText":
            handlePageText(body, service: service, frame: frame)
        default:
            break
        }
    }

    nonisolated static func sanitizedSnapchatCameraDiagnostics(_ raw: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, allowed) in [
            "phase": ["idle", "untracked", "preparing", "ready", "unavailable"],
            "pipeline": ["none", "untracked", "direct", "mirror"]
        ] {
            if let value = raw[key] as? String, allowed.contains(value) { result[key] = value }
        }
        for key in ["sourceWidth", "sourceHeight", "previewWidth", "previewHeight", "modeAttempts"] {
            if let value = raw[key] as? Int, (0...(key == "modeAttempts" ? 2 : 8192)).contains(value) { result[key] = value }
        }
        for key in ["minimumZoom", "actualZoom"] {
            if let value = raw[key] as? Double, value.isFinite, value > 0, value <= 10 { result[key] = value }
        }
        for key in ["deferred", "trackProcessor", "trackGenerator"] {
            if let value = raw[key] as? Bool { result[key] = value }
        }
        return result
    }

    nonisolated static func sanitizedSnapchatCallDiagnostics(_ raw: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        if let value = raw["presentation"] as? String, ["none", "call", "viewer", "camera"].contains(value) {
            result["presentation"] = value
        }
        if let value = raw["session"] as? String,
           ["unsupported", "auto", "playback", "play-and-record", "ambient", "transient", "transient-solo"].contains(value) {
            result["session"] = value
        }
        for key in ["shells", "audio", "playing", "muted", "live"] {
            if let value = raw[key] as? Int, (0...16).contains(value) { result[key] = value }
        }
        return result
    }

    private func recordSnapchatRenderState(_ body: [String: Any]) {
        // A bounded local receipt contains only fixed render flags. Never save
        // chat text, names, conversation URLs/IDs, credentials or raw payloads.
        var snapshot: [String: Any] = [
            "checkedAt": ISO8601DateFormatter().string(from: Date()),
            "nativeForeground": UIApplication.shared.applicationState == .active,
            "nativeServiceVisible": playbackServiceIsVisible,
            "nativeAccessFresh": hasRecentConfirmedAccess,
            "nativeMediaSuspended": mediaPlaybackIsSuspended,
            "nativeKeyWindow": webViews[.snapchat]?.window?.isKeyWindow == true
        ]
        for key in ["focused", "visible", "chatMounted", "awayShield", "reactivationPrompt", "screenshotShield", "headerVisible", "composerVisible", "bodyVisible"] {
            if let value = body[key] as? Bool { snapshot[key] = value }
        }
        if let value = body["layout"] as? String, ["feed", "detail", "dialog", "camera", "none"].contains(value) {
            snapshot["layout"] = value
        }
        if let value = body["pageVerdict"] as? String, ["safe", "sensitive", "unknown", "none"].contains(value) {
            snapshot["pageVerdict"] = value
        }
        if let camera = body["camera"] as? [String: Any] {
            snapshot["camera"] = Self.sanitizedSnapchatCameraDiagnostics(camera)
        }
        if let call = body["call"] as? [String: Any] {
            snapshot["call"] = Self.sanitizedSnapchatCallDiagnostics(call)
        }
        snapchatRenderSnapshots.append(snapshot)
        snapchatRenderSnapshots = Array(snapchatRenderSnapshots.suffix(16))
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "states": snapchatRenderSnapshots]) else { return }
        try? data.write(to: directory.appendingPathComponent("vigil-snapchat-render-state.json"), options: .atomic)
    }

    private func handleMediaCandidate(_ body: [String: Any], service: SocialService, frame: WKFrameInfo) {
        guard let documentID = body["documentID"] as? String,
              !documentID.isEmpty, documentID.utf8.count <= 128,
              let id = body["id"] as? String, !id.isEmpty, id.utf8.count <= 64,
              let token = body["token"] as? String,
              !token.isEmpty, token.utf8.count <= 64 else { return }
        if frame.isMainFrame {
            guard Self.isCurrentMainDocumentMessage(
                documentID,
                currentDocumentID: mainDocumentIDs[service]
            ) else { return }
        }
        let requestKey = MediaRequestKey(service: service, documentID: documentID, id: id)
        let request = MediaClassificationRequest(
            requestID: UUID(),
            key: requestKey,
            token: token,
            kind: body["kind"] as? String,
            dataURL: body["dataURL"] as? String,
            frame: frame
        )
        latestMediaTokens[requestKey] = token
        latestMediaRequestIDs[requestKey] = request.requestID

        if pendingMediaRequests[requestKey] != nil {
            pendingMediaRequests[requestKey] = request
            return
        }

        if pendingMediaRequests.count >= Self.maximumPendingMediaClassifications,
           activeMediaRequests[requestKey] == nil {
            scheduleMediaRetry(for: request)
            return
        }

        if activeMediaRequests[requestKey] != nil {
            pendingMediaRequests[requestKey] = request
            pendingMediaOrder.append(requestKey)
            return
        }

        pendingMediaRequests[requestKey] = request
        pendingMediaOrder.append(requestKey)
        pumpMediaClassifications()
    }

    nonisolated private static func decodeInlineMedia(_ dataURL: String?) -> Data? {
        guard let dataURL,
              dataURL.utf8.count <= 5_900_000,
              let comma = dataURL.firstIndex(of: ","),
              dataURL.prefix(upTo: comma).contains(";base64"),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              data.count <= 4 * 1024 * 1024 else { return nil }
        return data
    }

    private func pumpMediaClassifications() {
        while activeMediaRequests.count < Self.maximumConcurrentMediaClassifications {
            guard let nextIndex = pendingMediaOrder.firstIndex(where: {
                pendingMediaRequests[$0] != nil && activeMediaRequests[$0] == nil
            }) else { return }
            let key = pendingMediaOrder.remove(at: nextIndex)
            guard let request = pendingMediaRequests.removeValue(forKey: key) else { continue }

            // A classifier implementation is allowed to ignore cancellation. Keep
            // those native executions bounded and fail closed instead of spawning
            // an unbounded number of stale tasks after their logical slots expire.
            guard nativeMediaClassificationExecutions.count
                    < Self.maximumConcurrentMediaClassifications else {
                resolveCurrentMediaWithoutClassification(request)
                continue
            }

            activeMediaRequests[key] = request
            nativeMediaClassificationExecutions.insert(request.requestID)
            let classifier = resolvedMediaClassifier()
            let requestID = request.requestID
            let dataURL = request.dataURL
            let isYouTubeVideoFrame = key.service == .youtube && request.frame.isMainFrame && request.kind == "videoFrame"
            let task = Task { [weak self] in
                guard !Task.isCancelled else {
                    self?.retireNativeMediaClassification(requestID)
                    return
                }
                let captured = await Task.detached(priority: .userInitiated) {
                    let data = Self.decodeInlineMedia(dataURL)
                    return (data: data, validFrame: isYouTubeVideoFrame && YouTubeExternalPlaybackFramePolicy.isValidCapturedFrame(data))
                }.value
                guard !Task.isCancelled else {
                    self?.retireNativeMediaClassification(requestID)
                    return
                }
                let verdict = if let inlineData = captured.data {
                    await classifier.classify(imageData: inlineData)
                } else {
                    ContentSafetyVerdict.unknown
                }
                let wasCancelled = Task.isCancelled
                await self?.nativeMediaClassificationReturned(
                    for: key,
                    requestID: requestID,
                    verdict: verdict,
                    completedValidFrameCheck: captured.validFrame,
                    wasCancelled: wasCancelled
                )
            }
            mediaClassificationTasks[key] = task
            let deadline = mediaClassificationDeadlineNanoseconds
            mediaClassificationDeadlineTasks[key] = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: deadline)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.expireMediaClassification(for: key, requestID: requestID)
            }
        }
    }

    private func nativeMediaClassificationReturned(
        for key: MediaRequestKey,
        requestID: UUID,
        verdict: ContentSafetyVerdict,
        completedValidFrameCheck: Bool,
        wasCancelled: Bool
    ) async {
        nativeMediaClassificationExecutions.remove(requestID)
        guard !wasCancelled,
              let request = activeMediaRequests[key],
              request.requestID == requestID else {
            pumpMediaClassifications()
            return
        }
        await finishMediaClassification(request, verdict: verdict,
                                        completedValidFrameCheck: completedValidFrameCheck)
    }

    private func retireNativeMediaClassification(_ requestID: UUID) {
        nativeMediaClassificationExecutions.remove(requestID)
        pumpMediaClassifications()
    }

    private func finishMediaClassification(
        _ request: MediaClassificationRequest,
        verdict: ContentSafetyVerdict,
        completedValidFrameCheck: Bool
    ) async {
        guard activeMediaRequests[request.key]?.requestID == request.requestID else { return }
        activeMediaRequests.removeValue(forKey: request.key)
        mediaClassificationTasks.removeValue(forKey: request.key)
        mediaClassificationDeadlineTasks.removeValue(forKey: request.key)?.cancel()

        let shouldResolve = retireLatestMediaRequestIfCurrent(request)
        pumpMediaClassifications()

        guard shouldResolve else { return }
        recordYouTubeVideoFrameCheck(request, verdict: verdict,
                                    completedValidFrameCheck: completedValidFrameCheck)
        await resolveMedia(
            documentID: request.key.documentID,
            id: request.key.id,
            token: request.token,
            verdict: verdict,
            service: request.key.service,
            frame: request.frame
        )
    }

    private func expireMediaClassification(
        for key: MediaRequestKey,
        requestID: UUID
    ) async {
        guard let request = activeMediaRequests[key],
              request.requestID == requestID else { return }
        mediaClassificationTasks.removeValue(forKey: key)?.cancel()
        mediaClassificationDeadlineTasks.removeValue(forKey: key)
        activeMediaRequests.removeValue(forKey: key)

        let shouldResolve = retireLatestMediaRequestIfCurrent(request)
        pumpMediaClassifications()

        guard shouldResolve else { return }
        recordYouTubeVideoFrameCheck(request, verdict: .unknown, completedValidFrameCheck: false)
        await resolveMedia(
            documentID: request.key.documentID,
            id: request.key.id,
            token: request.token,
            verdict: .unknown,
            service: request.key.service,
            frame: request.frame
        )
    }

    private func resolveCurrentMediaWithoutClassification(_ request: MediaClassificationRequest) {
        guard retireLatestMediaRequestIfCurrent(request) else { return }
        recordYouTubeVideoFrameCheck(request, verdict: .unknown, completedValidFrameCheck: false)
        resolveMediaWithoutWaiting(request, verdict: .unknown)
    }

    private func retireLatestMediaRequestIfCurrent(
        _ request: MediaClassificationRequest
    ) -> Bool {
        guard latestMediaRequestIDs[request.key] == request.requestID,
              latestMediaTokens[request.key] == request.token else {
            return false
        }
        latestMediaRequestIDs.removeValue(forKey: request.key)
        latestMediaTokens.removeValue(forKey: request.key)
        return true
    }

    private func scheduleMediaRetry(for request: MediaClassificationRequest) {
        mediaRetryTasks[request.key]?.cancel()
        mediaRetryTasks.removeValue(forKey: request.key)
        guard mediaRetryTasks.count < Self.maximumMediaRetryTasks else {
            resolveCurrentMediaWithoutClassification(request)
            return
        }

        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self, !Task.isCancelled else { return }
            self.mediaRetryTasks.removeValue(forKey: request.key)
            guard self.retireLatestMediaRequestIfCurrent(request) else { return }
            self.recordYouTubeVideoFrameCheck(request, verdict: .unknown, completedValidFrameCheck: false)
            await self.resolveMedia(
                documentID: request.key.documentID,
                id: request.key.id,
                token: request.token,
                verdict: .unknown,
                service: request.key.service,
                frame: request.frame
            )
        }
        mediaRetryTasks[request.key] = task
    }

    private func cancelDocumentWork(for service: SocialService) {
        if service == .youtube { permittedYouTubeVideoFrameCheckTimes.removeAll() }
        let activeKeys = Set(
            mediaClassificationTasks.keys.filter { $0.service == service }
                + mediaClassificationDeadlineTasks.keys.filter { $0.service == service }
                + activeMediaRequests.keys.filter { $0.service == service }
        )
        activeKeys.forEach {
            mediaClassificationTasks[$0]?.cancel()
            mediaClassificationTasks.removeValue(forKey: $0)
            mediaClassificationDeadlineTasks[$0]?.cancel()
            mediaClassificationDeadlineTasks.removeValue(forKey: $0)
            activeMediaRequests.removeValue(forKey: $0)
        }

        let pendingKeys = pendingMediaRequests.keys.filter { $0.service == service }
        pendingKeys.forEach {
            pendingMediaRequests.removeValue(forKey: $0)
        }
        pendingMediaOrder.removeAll { $0.service == service }

        let retryKeys = mediaRetryTasks.keys.filter { $0.service == service }
        retryKeys.forEach {
            mediaRetryTasks[$0]?.cancel()
            mediaRetryTasks.removeValue(forKey: $0)
        }
        latestMediaTokens.keys.filter { $0.service == service }.forEach {
            latestMediaTokens.removeValue(forKey: $0)
        }
        latestMediaRequestIDs.keys.filter { $0.service == service }.forEach {
            latestMediaRequestIDs.removeValue(forKey: $0)
        }
        textInspections[service] = [:]
        mainDocumentIDs.removeValue(forKey: service)
        pumpMediaClassifications()
    }

    private func resolveMedia(
        documentID: String,
        id: String,
        token: String,
        verdict: ContentSafetyVerdict,
        service: SocialService,
        frame: WKFrameInfo
    ) async {
        let resolvedVerdict = unclassifiedMediaPolicy.resolve(verdict)
        guard let webView = webViews[service] else { return }
        _ = try? await webView.callAsyncJavaScript(
            "window.__vigilResolveMedia?.(documentID, id, token, verdict);",
            arguments: [
                "documentID": documentID,
                "id": id,
                "token": token,
                "verdict": resolvedVerdict.rawValue
            ],
            in: frame,
            contentWorld: .page
        )
    }

    private func resolveMediaWithoutWaiting(
        _ request: MediaClassificationRequest,
        verdict: ContentSafetyVerdict
    ) {
        let resolvedVerdict = unclassifiedMediaPolicy.resolve(verdict)
        guard let webView = webViews[request.key.service] else { return }
        webView.callAsyncJavaScript(
            "window.__vigilResolveMedia?.(documentID, id, token, verdict);",
            arguments: [
                "documentID": request.key.documentID,
                "id": request.key.id,
                "token": request.token,
                "verdict": resolvedVerdict.rawValue
            ],
            in: request.frame,
            in: .page
        )
    }

    private func handlePageText(_ body: [String: Any], service: SocialService, frame: WKFrameInfo) {
        guard let documentID = body["documentID"] as? String,
              !documentID.isEmpty, documentID.utf8.count <= 128,
              let revision = body["revision"] as? String,
              !revision.isEmpty, revision.utf8.count <= 64,
              let index = body["index"] as? Int,
              let total = body["total"] as? Int,
              let text = body["text"] as? String,
              text.utf8.count <= 96_000,
              total > 0, total <= 32, index >= 0, index < total else { return }
        if frame.isMainFrame {
            guard Self.isCurrentMainDocumentMessage(
                documentID,
                currentDocumentID: mainDocumentIDs[service]
            ) else { return }
        }
        let truncated = body["wasTruncated"] as? Bool ?? true
        let youtubeItems = service == .youtube && frame.isMainFrame && body["youtubeItems"] as? Bool == true
        let inspectionKey = TextInspectionKey(documentID: documentID, revision: revision)
        var serviceInspections = textInspections[service] ?? [:]
        serviceInspections = serviceInspections.filter {
            $0.key.documentID != documentID || $0.key == inspectionKey
        }
        var inspection = serviceInspections[inspectionKey]
            ?? TextInspection(chunks: [:], total: total, wasTruncated: truncated, youtubeItems: youtubeItems, byteCount: 0)
        guard inspection.total == total, inspection.youtubeItems == youtubeItems else { return }
        let previousByteCount = inspection.chunks[index]?.utf8.count ?? 0
        let updatedByteCount = inspection.byteCount - previousByteCount + text.utf8.count
        guard updatedByteCount <= 2_100_000 else { return }
        inspection.chunks[index] = text
        inspection.byteCount = updatedByteCount
        serviceInspections[inspectionKey] = inspection
        if serviceInspections.count > 64 {
            serviceInspections = [inspectionKey: inspection]
        }
        textInspections[service] = serviceInspections
        guard inspection.chunks.count == total else { return }
        textInspections[service]?.removeValue(forKey: inspectionKey)
        let completeText = (0..<total).compactMap { inspection.chunks[$0] }.joined()
        let classifier = resolvedTextClassifier()
        Task { [weak self] in
            guard let self else { return }
            var verdict: ContentSafetyVerdict
            var rejectedItems: [Int] = []
            if youtubeItems {
                guard let parts = try? JSONDecoder().decode([String].self, from: Data(completeText.utf8)),
                      (2...8193).contains(parts.count) else { return }
                verdict = await classifier.classify(pageText: parts[0], wasTruncated: inspection.wasTruncated)
                if verdict == .safe {
                    // Most threads contain only ordinary comments. Inspect them
                    // in batches and narrow a match to its individual renderer.
                    for start in stride(from: 1, to: parts.count, by: 32) {
                        let range = start..<min(start + 32, parts.count)
                        let batch = parts[range].joined(separator: "\n")
                        if await classifier.classify(pageText: batch, wasTruncated: inspection.wasTruncated) == .safe { continue }
                        for index in range {
                            if await classifier.classify(pageText: parts[index], wasTruncated: inspection.wasTruncated) != .safe {
                                rejectedItems.append(index - 1)
                            }
                        }
                    }
                }
            } else {
                verdict = await classifier.classify(pageText: completeText, wasTruncated: inspection.wasTruncated)
            }
            _ = try? await self.webViews[service]?.callAsyncJavaScript(
                "window.__vigilResolvePageText?.(documentID, revision, verdict, rejectedItems);",
                arguments: [
                    "documentID": documentID,
                    "revision": revision,
                    "verdict": verdict.rawValue,
                    "rejectedItems": rejectedItems
                ],
                in: frame,
                contentWorld: .page
            )
        }
    }

    private func resolvedMediaClassifier() -> any MediaSafetyClassifying {
        if let mediaClassifier { return mediaClassifier }
        let classifier = AppleSensitiveMediaClassifier()
        mediaClassifier = classifier
        return classifier
    }

    private func resolvedTextClassifier() -> any PageTextSafetyClassifying {
        if let textClassifier { return textClassifier }
        let classifier = ConservativePageTextClassifier.bundled
        textClassifier = classifier
        return classifier
    }

    private func service(for webView: WKWebView) -> SocialService? {
        serviceByWebView[ObjectIdentifier(webView)]
    }

    static func bundledYouTubeParityScript(in bundle: Bundle) -> String? {
        guard let url = bundle.url(forResource: "youtube-parity", withExtension: "js"),
              let responseURL = bundle.url(forResource: "youtube-player-response", withExtension: "js"),
              let controls = try? String(contentsOf: url, encoding: .utf8),
              let responseGuard = try? String(contentsOf: responseURL, encoding: .utf8) else { return nil }
        return responseGuard + "\n" + controls
    }

    static func bundledYouTubeLimitsScript(in bundle: Bundle) -> String? {
        guard let url = bundle.url(forResource: "youtube-limits", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let snapshot = YouTubeLimitsConnection.statusSnapshot(bundle: bundle)
        let seed = (try? JSONSerialization.data(withJSONObject: snapshot))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        return "window.__vigilYouTubeInitialStatus = \(seed);\n" + source
    }

    static let youtubeProtectionProbe = """
    Boolean(window.__vigilYouTubeLimitsHealth?.() && window.__vigilYouTubeParityReady
      && window.__vigilYouTubeResponseGuardReady && document.getElementById('vigil-youtube-parity-style'))
    """

    private func verifyYouTubeProtection(in webView: WKWebView, generation: UInt64) async -> Bool {
        let isCurrent = {
            self.webViews[.youtube] === webView && self.mainDocumentGenerations[.youtube, default: 0] == generation
        }
        guard isCurrent() else { return false }
        var installed = (try? await webView.evaluateJavaScript(Self.youtubeProtectionProbe)) as? Bool == true
        if !installed, let limits = Self.bundledYouTubeLimitsScript(in: bundle),
           let parity = Self.bundledYouTubeParityScript(in: bundle) {
            // These guards are idempotent. Recover a missed document-start
            // injection using the exact bundled scripts and the existing ledger.
            guard isCurrent() else { return false }
            _ = try? await webView.evaluateJavaScript(limits)
            guard isCurrent() else { return false }
            _ = try? await webView.evaluateJavaScript(parity)
            guard isCurrent() else { return false }
            installed = (try? await webView.evaluateJavaScript(Self.youtubeProtectionProbe)) as? Bool == true
        }
        // A shared ledger has no synchronous seed. Give the existing bounded
        // status request time to finish without opening an unverified page.
        let scriptsStarted = (try? await webView.evaluateJavaScript(
            "Boolean(window.__vigilYouTubeLimitsHealth && window.__vigilYouTubeParityReady && window.__vigilYouTubeResponseGuardReady)"
        )) as? Bool == true
        if !installed, scriptsStarted {
            for _ in 0..<65 {
                guard isCurrent(), !Task.isCancelled else { return false }
                try? await Task.sleep(for: .milliseconds(100))
                installed = (try? await webView.evaluateJavaScript(Self.youtubeProtectionProbe)) as? Bool == true
                if installed { break }
            }
        }
        guard isCurrent() else { return false }
        youtubeProtectionVerified = installed
        webView.isHidden = !installed
        if !installed {
            suspendAllMedia()
            health[.youtube] = .unsupported("YouTube’s playback protections could not start. Reload or update Vigil to retry.")
        } else if servicesWithUsableContent.contains(.youtube) {
            health[.youtube] = .ready
        }
        return installed
    }

    static func isCurrentMainDocumentMessage(
        _ documentID: Any?,
        currentDocumentID: String?
    ) -> Bool {
        guard let documentID = documentID as? String,
              !documentID.isEmpty,
              documentID.utf8.count <= 128 else { return false }
        return documentID == currentDocumentID
    }

    private func bindCommittedMainDocument(for service: SocialService, in webView: WKWebView) {
        let generation = mainDocumentGenerations[service, default: 0]
        webView.evaluateJavaScript("window.__vigilDocumentID") { [weak self, weak webView] value, _ in
            Task { @MainActor in
                guard let self, let webView,
                      self.webViews[service] === webView,
                      self.mainDocumentGenerations[service, default: 0] == generation,
                      let documentID = value as? String,
                      !documentID.isEmpty,
                      documentID.utf8.count <= 128 else { return }
                self.mainDocumentIDs[service] = documentID
                if service == .instagram { self.synchronizeInstagramSharedItem(in: webView) }
            }
        }
    }

    private func verifyInstalledAdapter(for service: SocialService, in webView: WKWebView) {
        let generation = mainDocumentGenerations[service, default: 0]
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            if service == .youtube,
               !(await self.verifyYouTubeProtection(in: webView, generation: generation)) { return }
            let installed = try? await webView.evaluateJavaScript(
                DOMAdapters.mainFrameInstallationProbe(for: service)
            ) as? Bool
            guard self.webViews[service] === webView,
                  self.mainDocumentGenerations[service, default: 0] == generation,
                  installed != true else { return }
            // Registered document-end scripts are the normal installation
            // path. Send the full adapter only as a recovery fallback; doing
            // it after every successful navigation made WebKit parse the
            // large Instagram adapter twice during cold launch.
            _ = try? await webView.evaluateJavaScript(DOMAdapters.script(
                for: service,
                audioEnabled: self.audioEnabled(for: service),
                contentSafetyEnabled: service != .instagram,
                informationalAccounts: self.instagramInformationalAccounts
            ))
        }
    }

    private func scheduleNavigationHealthTimeout(for service: SocialService, generation: UInt64) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self,
                  self.mainDocumentGenerations[service, default: 0] == generation,
                  self.health[service] == .loading else { return }
            self.health[service] = .degraded(
                "\(service.displayName) is taking too long to finish loading. Your session is still available; try again or return Home."
            )
        }
    }

    func setSurface(_ surface: SocialSurfaceState, for service: SocialService) {
        if surfaceStates[service] != surface { surfaceStates[service] = surface }
        guard let webView = webViews[service] else { return }
        if service == .instagram {
            // The item guard owns an open Direct viewer even if the underlying
            // adapter briefly reports feed/unknown while React remounts it.
            if instagramSuggestedReelsBlocked || instagramSharedViewerScrollLocked || surface.route == "reels" {
                updateInstagramPanBoundary(locked: true, in: webView)
            } else if !["modal", "directThread"].contains(surface.route) {
                updateInstagramPanBoundary(locked: false, in: webView)
            }
            // WebKit supplies the same interactive back/forward transition as
            // Safari. Route-gating it keeps center-screen carousels, Stories,
            // Reels, feed swipes, and modals entirely owned by Instagram.
            webView.allowsBackForwardNavigationGestures = surface.allowsInstagramEdgeBack
        }
        let scrollView = webView.scrollView
        let allowsRefresh = surface.allowsRefresh
        let isRefreshing = activeRefreshIDs[service] != nil
        // A reload temporarily reports an unknown surface. Keep the active
        // refresh presentation alive until navigation completes, while
        // UIKit stops its spinner when disabled. The active refresh ID
        // coalesces additional pulls until the current one completes.
        scrollView.refreshControl?.isEnabled = (service == .instagram && isRefreshing) || (allowsRefresh && !isRefreshing)
        scrollView.alwaysBounceVertical = allowsRefresh || isRefreshing
        if !allowsRefresh && !isRefreshing {
            scrollView.refreshControl?.endRefreshing()
        }
    }

    func setInstagramReelScrollLocked(_ locked: Bool, in webView: WKWebView,
                                      scrollingRegions: [CGRect] = [], carouselRegions: [CGRect] = [],
                                      activationRegions: [CGRect] = [], viewportSize: CGSize? = nil) {
        guard webViews[.instagram] === webView else { return }
        let enforcedLock = locked || instagramSuggestedReelsBlocked
        instagramSharedViewerScrollLocked = enforcedLock
        instagramSharedItemPanGuard?.scrollingRegions = locked && !instagramSuggestedReelsBlocked ? scrollingRegions : []
        instagramSharedItemPanGuard?.carouselRegions = locked && !instagramSuggestedReelsBlocked ? carouselRegions : []
        instagramSharedItemPanGuard?.activationRegions = locked && !instagramSuggestedReelsBlocked ? activationRegions : []
        instagramSharedItemPanGuard?.viewportSize = enforcedLock ? viewportSize : nil
        updateInstagramPanBoundary(locked: enforcedLock, in: webView)
    }

    private func returnFromInstagramSuggestedReels(returnPath: String?) {
        guard instagramSuggestedReelsBlocked, let webView = webViews[.instagram] else { return }
        let target = Self.instagramSuggestedReelsReturnURL(returnPath: returnPath, currentURL: webView.url,
            history: webView.backForwardList.backList.reversed().map(\.url), originURL: instagramLastDirectThreadURL)
        instagramSuggestedReelsReturnTarget = target
        health[.instagram] = .loading
        // Leave immediately; quarantine and media suspension remain in force
        // until the returning chat's trusted document binds.
        webView.load(URLRequest(url: target))
    }

    nonisolated static func instagramDirectThreadURL(_ value: String?) -> URL? {
        guard let value, !value.isEmpty, value.utf8.count <= 2048,
              let url = URL(string: value, relativeTo: URL(string: "https://www.instagram.com")!)?.absoluteURL,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              ["instagram.com", "www.instagram.com"].contains(parts.host?.lowercased() ?? ""),
              parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil,
              parts.path.range(of: #"^/direct/t/[A-Za-z0-9_-]+/?$"#, options: .regularExpression) != nil else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    nonisolated static func instagramSuggestedReelsReturnURL(returnPath: String?, currentURL: URL?, history: [URL], originURL: URL? = nil) -> URL {
        instagramDirectThreadURL(returnPath) ?? instagramDirectThreadURL(currentURL?.absoluteString)
            ?? instagramDirectThreadURL(originURL?.absoluteString)
            ?? history.lazy.compactMap { instagramDirectThreadURL($0.absoluteString) }.first
            ?? URL(string: "https://www.instagram.com/direct/inbox/")!
    }

    private func clearInstagramSuggestedReelsBlock(in webView: WKWebView) {
        instagramSuggestedReelsBlocked = false
        instagramSuggestedReelsDocumentID = nil
        instagramSuggestedReelsReturnTarget = nil
        setInstagramReelScrollLocked(false, in: webView)
        resumeSuspendedMedia()
    }

    private func updateInstagramPanBoundary(locked: Bool, in webView: WKWebView) {
        instagramSharedItemPanGuard?.isEnabled = locked
        if !locked {
            instagramSharedItemPanGuard?.scrollingRegions = []
            instagramSharedItemPanGuard?.carouselRegions = []
            instagramSharedItemPanGuard?.activationRegions = []
            instagramSharedItemPanGuard?.viewportSize = nil
        }
        // Comments can use the root WK scroll view. Keep it available when a
        // foreground exception exists; the parent pan boundary still rejects
        // every swipe that starts in the Reel behind that exception.
        let allowsForegroundScrolling = instagramSharedItemPanGuard.map {
            // Button presses must not re-enable the underlying Reel scroller.
            !$0.scrollingRegions.isEmpty || !$0.carouselRegions.isEmpty
        } ?? false
        webView.scrollView.isScrollEnabled = !locked || allowsForegroundScrolling
    }

    private func synchronizeInstagramSharedItem(in webView: WKWebView?) {
        webView?.evaluateJavaScript("window.__vigilInstagramSharedItem?.synchronizeNativeGestureGuard?.()", completionHandler: nil)
    }

    nonisolated static func instagramGestureRegions(_ value: Any?) -> [CGRect] {
        guard let values = value as? [[Double]], values.count <= 24 else { return [] }
        return values.compactMap { values in
            guard values.count == 4, values.allSatisfy(\.isFinite),
                  values[2] > 0, values[3] > 0 else { return nil }
            let rectangle = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return rectangle.isNull || rectangle.isEmpty ? nil : rectangle
        }
    }

    nonisolated static func instagramGestureViewport(_ value: Any?) -> CGSize? {
        guard let values = value as? [Double], values.count == 2,
              values.allSatisfy({ $0.isFinite && $0 >= 1 && $0 <= 16384 }) else { return nil }
        return CGSize(width: values[0], height: values[1])
    }

    static func provisionalInstagramSurface(for url: URL) -> SocialSurfaceState {
        let path = url.path.lowercased()
        let isReels = path == "/reel" || path.hasPrefix("/reel/")
            || path == "/reels" || path.hasPrefix("/reels/")
        let isStory = path == "/stories" || path.hasPrefix("/stories/")
        return SocialSurfaceState(
            route: isReels ? "reels" : isStory ? "story" : "unknown",
            refreshEligible: false,
            blocksRefresh: true,
            // The stable Instagram wrapper never changes the WKWebView frame
            // during navigation. Instagram's own mobile layout stays inside
            // the ordinary iOS safe area on every route.
            fullBleedTop: false
        )
    }

    private func recordNavigationFailure(_ error: Error, for service: SocialService, in webView: WKWebView) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKit reports policy-driven frame replacements through its private
        // compatibility domain/code rather than the public WKError.Code enum.
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 {
            return
        }
        let issue = Self.navigationConnectionIssue(for: nsError, pathOffline: Self.networkPath.isOffline)
        if issue != .offline, !instagramSuggestedReelsBlocked, Self.shouldPreserveInstagramSurface(
            after: nsError,
            service: service,
            hadUsableContent: servicesWithUsableContent.contains(service)
        ) {
            health[service] = .advisory(
                "Instagram briefly lost its connection. The page you were using is still open."
            )
            return
        }
        if let issue {
            let failedURL = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            lastConfirmedServiceAccess = nil
            failedConnection = SocialNavigationConnectionFailure(
                issue: issue,
                retryURL: Self.offlineRecoveryURL(failedURL ?? webView.url, for: service),
                detail: error.localizedDescription
            )
        }
        if issue != .offline { health[service] = .degraded(error.localizedDescription) }
        setSurface(.unknown, for: service)
    }

    nonisolated static func isRecoverableInstagramHealthReport(
        _ detail: String,
        service: SocialService,
        hadUsableContent: Bool
    ) -> Bool {
        guard service == .instagram, hadUsableContent else { return false }
        return detail.localizedCaseInsensitiveContains("has not loaded a usable")
            || detail.localizedCaseInsensitiveContains("reported an error instead of a usable")
    }

    nonisolated static func shouldPreserveInstagramSurface(
        after error: NSError,
        service: SocialService,
        hadUsableContent: Bool
    ) -> Bool {
        service == .instagram && hadUsableContent && navigationConnectionIssue(for: error, pathOffline: false) != nil
    }

    private nonisolated static func navigationConnectionIssue(for error: NSError, pathOffline: Bool) -> SocialConnectionIssue? {
        guard error.domain == NSURLErrorDomain else { return nil }
        switch error.code {
        case NSURLErrorNotConnectedToInternet: return .offline
        case NSURLErrorNetworkConnectionLost where pathOffline: return .offline
        case NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
             NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed, NSURLErrorResourceUnavailable: return .unreachable
        default: return nil
        }
    }

    private func isAdvisoryHealthMessage(_ detail: String) -> Bool {
        detail.localizedCaseInsensitiveContains("intentionally unavailable")
            || detail.localizedCaseInsensitiveContains("signed out")
    }

    static func validatedPopupRequest(
        _ request: URLRequest,
        for service: SocialService
    ) -> URLRequest? {
        guard let url = request.url,
              service.allowsNavigation(to: url),
              !service.isRestrictedSurface(url) else { return nil }
        return request
    }

    static func safeRecoveryURL(_ url: URL?, for service: SocialService) -> URL? {
        guard let url else { return nil }
        // Authentication helper URLs may carry one-time session state. Never
        // replay them after WebKit terminates its content process; return to
        // the service-owned entry point and let the site restart auth safely.
        if service.usesUnmodifiedAuthenticationDocument(url) {
            if service == .snapchat { return SnapchatWebCompatibility.loginURL }
            return service.homeURL
        }
        guard
              service.allowsNavigation(to: url),
              !service.isRestrictedSurface(url) else { return nil }
        return url
    }

    private static func offlineRecoveryURL(_ url: URL?, for service: SocialService) -> URL {
        // A failed Snapchat handoff may carry a consumed ticket, including on /web.
        if service == .snapchat, SnapchatWebCompatibility.isTicketHandoff(url) {
            return SnapchatWebCompatibility.loginURL
        }
        return safeRecoveryURL(url, for: service) ?? service.initialWebURL
    }

    private func restoreWebContentPositionIfNeeded(for service: SocialService, in webView: WKWebView) {
        guard let recovery = webContentRecovery.removeValue(forKey: service),
              webView.url == recovery.url else { return }
        Task { @MainActor [weak webView] in
            var expectedOffset = webView?.scrollView.contentOffset
            // The second delay is relative to the first, so the restores occur
            // approximately 180 ms and 850 ms after navigation completion.
            for delay in [180_000_000, 670_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                guard let webView, webView.url == recovery.url else { return }
                let scrollView = webView.scrollView
                guard !scrollView.isTracking,
                      !scrollView.isDragging,
                      !scrollView.isDecelerating else { return }
                if let expectedOffset {
                    let distance = hypot(
                        scrollView.contentOffset.x - expectedOffset.x,
                        scrollView.contentOffset.y - expectedOffset.y
                    )
                    guard distance <= 12 else { return }
                }
                let minimumX = -scrollView.adjustedContentInset.left
                let maximumX = max(
                    minimumX,
                    scrollView.contentSize.width - scrollView.bounds.width
                        + scrollView.adjustedContentInset.right
                )
                let minimumY = -scrollView.adjustedContentInset.top
                let maximumY = max(
                    minimumY,
                    scrollView.contentSize.height - scrollView.bounds.height
                        + scrollView.adjustedContentInset.bottom
                )
                let restoredX = min(max(recovery.contentOffset.x, minimumX), maximumX)
                let restoredY = min(max(recovery.contentOffset.y, minimumY), maximumY)
                scrollView.setContentOffset(
                    CGPoint(x: restoredX, y: restoredY),
                    animated: false
                )
                expectedOffset = CGPoint(x: restoredX, y: restoredY)
            }
        }
    }

    private func updateAuxiliaryPageHealthIfNeeded(
        for service: SocialService,
        in webView: WKWebView
    ) {
        guard let url = webView.url,
              let auxiliaryHealth = service.auxiliaryPageHealth(for: url) else { return }
        health[service] = auxiliaryHealth
        setSurface(.unknown, for: service)
    }

    private func audioPreferenceKey(_ service: SocialService) -> String {
        "VigilSocial.audio.\(service.rawValue)"
    }

    private func playbackKey(_ videoID: String) -> String {
        "\(Self.youtubePlaybackPositionNamespace).\(videoID)"
    }

    private func javascriptString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }

    static func shouldHandoffContentLink(from service: SocialService, to url: URL) -> Bool {
        // Existing first-party authentication exceptions stay in their original
        // session even when that authentication host is also a new service.
        guard !service.allowsNavigation(to: url), let link = SocialIncomingLink(url) else { return false }
        return link.service != service
    }
}

private struct TextInspection {
    var chunks: [Int: String]
    let total: Int
    let wasTruncated: Bool
    let youtubeItems: Bool
    var byteCount: Int
}

private struct TextInspectionKey: Hashable {
    let documentID: String
    let revision: String
}

private struct MediaRequestKey: Hashable {
    let service: SocialService
    let documentID: String
    let id: String
}

private struct MediaClassificationRequest {
    let requestID: UUID
    let key: MediaRequestKey
    let token: String
    let kind: String?
    let dataURL: String?
    let frame: WKFrameInfo
}

struct SocialSurfaceState: Equatable {
    let route: String
    let refreshEligible: Bool
    let blocksRefresh: Bool
    let fullBleedTop: Bool

    init(
        route: String,
        refreshEligible: Bool,
        blocksRefresh: Bool,
        fullBleedTop: Bool = false
    ) {
        self.route = route
        self.refreshEligible = refreshEligible
        self.blocksRefresh = blocksRefresh
        self.fullBleedTop = fullBleedTop
    }

    static let unknown = SocialSurfaceState(
        route: "unknown",
        refreshEligible: false,
        blocksRefresh: true
    )

    var allowsRefresh: Bool {
        refreshEligible && !blocksRefresh
    }

    var allowsInstagramEdgeBack: Bool {
        // Instagram owns horizontal gestures on feeds, carousels, Stories,
        // Reels, modals, and unclassified pages. Only routes with an explicit
        // history-backed detail surface opt in to the native edge recognizer.
        switch route {
        case "post", "profile", "directThread": true
        default: false
        }
    }
}

private struct WebContentRecoveryState {
    let url: URL
    let contentOffset: CGPoint
}

extension SocialWebViewStore: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        guard let service = service(for: webView), let url = navigationAction.request.url else {
            decisionHandler(.cancel, preferences)
            return
        }

        if navigationAction.targetFrame?.isMainFrame != false {
            // Keep URLs without queries/fragments in local diagnostic receipts;
            // authentication credentials and redirect parameters stay private.
            serviceNavigationDiagnostic = "\(url.scheme ?? "")://\(url.host ?? "")\(url.path)"
        }
        preferences.preferredContentMode = service == .snapchat ? .desktop : .mobile
        let isIncomingInstagramShare = service == .instagram
            && navigationAction.navigationType == .other && instagramPendingIncomingURL == url

        if service == .instagram, navigationAction.targetFrame == nil,
           navigationAction.sourceFrame.isMainFrame,
           InstagramCallPolicy.allowsPopupStart(url, from: webView.url) {
            decisionHandler(.allow, preferences)
            return
        }

        if service == .linkedin, navigationAction.targetFrame == nil,
           navigationAction.sourceFrame.isMainFrame,
           LinkedInAppleAuthentication.allowsPopupStart(url, from: webView.url) {
            decisionHandler(.allow, preferences)
            return
        }

        if navigationAction.targetFrame?.isMainFrame == false {
            guard service.allowsEmbeddedNavigation(to: url, mainDocumentURL: webView.url) else {
                decisionHandler(.cancel, preferences)
                return
            }
        } else {
            if navigationAction.navigationType == .linkActivated,
               Self.shouldHandoffContentLink(from: service, to: url),
               let openSocialLink {
                decisionHandler(.cancel, preferences)
                openSocialLink(url)
                return
            }
            guard service.allowsNavigation(to: url) else {
                decisionHandler(.cancel, preferences)
                return
            }
            if isIncomingInstagramShare { instagramPendingIncomingURL = nil }
            if service == .instagram, !isIncomingInstagramShare,
               InstagramSingleReelPolicy.blocksNavigation(from: webView.url, to: url, sharedStory: instagramIncomingSharedURL) {
                decisionHandler(.cancel, preferences)
                return
            }
            if service == .instagram, webView.url?.path.hasPrefix("/direct/") == true,
               url.path.hasPrefix("/stories/") { instagramIncomingSharedURL = url }
            if service == .tiktok,
               TikTokSingleItemPolicy.blocksNavigation(from: webView.url, to: url) {
                decisionHandler(.cancel, preferences)
                return
            }
            if service.isRestrictedSurface(url) {
                health[service] = .advisory("That short-form surface is intentionally unavailable.")
                decisionHandler(.cancel, preferences)
                return
            }
            // Establish the host frame before Instagram measures a new main
            // document. Waiting for the document-end surface report made the
            // same WKWebView grow beneath an already-snapped Reel, leaving its
            // account and caption one navigation-bar height too low.
            if service == .instagram {
                if let thread = Self.instagramDirectThreadURL(webView.url?.absoluteString) {
                    instagramLastDirectThreadURL = thread
                }
                setSurface(Self.provisionalInstagramSurface(for: url), for: service)
            }
        }

        if service == .instagram, !isIncomingInstagramShare, navigationAction.targetFrame?.isMainFrame != false,
           InstagramReferenceSearchPolicy.isSearch(webView.url),
           InstagramReferenceSearchPolicy.isMediaResult(url) {
            let sourceURL = webView.url
            let documentID = mainDocumentIDs[service]
            Task { [weak self, weak webView] in
                guard let self, let webView else { decisionHandler(.cancel, preferences); return }
                let allowed = (try? await webView.callAsyncJavaScript(
                    "return window.__vigilInstagramReferenceSearch?.allowsResult(destination) === true;",
                    arguments: ["destination": url.absoluteString], in: nil, contentWorld: .page)) as? Bool == true
                guard allowed, webView.url == sourceURL, let documentID,
                      self.mainDocumentIDs[service] == documentID else {
                    decisionHandler(.cancel, preferences)
                    return
                }
                decisionHandler(.allow, preferences)
            }
            return
        }

        // SocialService has already confined this request to the companion's
        // HTTPS host/path allowlist. No general-purpose adult-domain index is
        // needed for an app that cannot navigate to arbitrary sites.
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        youtubeAllowsLandscape = false
        guard let service = service(for: webView) else { return }
        if failedConnection != nil { failedConnection = nil }
        if service == .youtube {
            stopYouTubeExternalPlayback(); lastConfirmedServiceAccess = nil
            youtubeProtectionVerified = false
            webView.isHidden = true
            health[service] = .loading
        }
        if service == .instagram { instagramSharedViewerScrollLocked = false }
        mainDocumentGenerations[service, default: 0] &+= 1
        let generation = mainDocumentGenerations[service, default: 0]
        cancelDocumentWork(for: service)
        // Once a protected page has been presented, keep the web surface visible
        // during ordinary Instagram document navigations. The document-start
        // policy still hides unclassified page/media content fail-closed, while
        // avoiding a full-screen loading takeover for stories and Direct.
        if activeRefreshIDs[service] == nil,
           !servicesWithUsableContent.contains(service) {
            health[service] = .loading
        }
        let provisionalFullBleedTop = service == .instagram
            ? surfaceStates[service]?.fullBleedTop ?? false
            : false
        setSurface(
            SocialSurfaceState(
                route: "unknown",
                refreshEligible: false,
                blocksRefresh: true,
                fullBleedTop: provisionalFullBleedTop
            ),
            for: service
        )
        scheduleNavigationHealthTimeout(for: service, generation: generation)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard let service = service(for: webView) else { return }
        if service == .instagram, instagramSuggestedReelsBlocked, let url = webView.url,
           service.allowsNavigation(to: url), service.usesUnmodifiedAuthenticationDocument(url) {
            // Authentication documents intentionally omit the page bridge.
            // A committed trusted login must remain usable if Back redirects
            // there after the Instagram session expires.
            clearInstagramSuggestedReelsBlock(in: webView)
        }
        guard !service.usesUnmodifiedAuthenticationDocument(webView.url) else { return }
        bindCommittedMainDocument(for: service, in: webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard let service = service(for: webView) else { return }
        finishWebViewRefresh(webView, for: service)
        updateAuxiliaryPageHealthIfNeeded(for: service, in: webView)
        if let url = webView.url, service.usesUnmodifiedAuthenticationDocument(url) {
            if service == .youtube { webView.isHidden = false }
            if service.auxiliaryPageHealth(for: url) == nil {
                servicesWithUsableContent.insert(service)
                health[service] = .ready
            }
            setSurface(.unknown, for: service)
            restoreWebContentPositionIfNeeded(for: service, in: webView)
            return
        }
        verifyInstalledAdapter(for: service, in: webView)
        restoreWebContentPositionIfNeeded(for: service, in: webView)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: Error
    ) {
        guard let service = service(for: webView) else { return }
        finishWebViewRefresh(webView, for: service, restoreInstagramFeed: true)
        serviceNavigationDiagnostic += " (\((error as NSError).domain) \((error as NSError).code): \(error.localizedDescription))"
        recordNavigationFailure(error, for: service, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        guard let service = service(for: webView) else { return }
        finishWebViewRefresh(webView, for: service)
        serviceNavigationDiagnostic += " (\((error as NSError).domain) \((error as NSError).code): \(error.localizedDescription))"
        recordNavigationFailure(error, for: service, in: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let service = service(for: webView) else { return }
        cancelDocumentWork(for: service)
        setSurface(.unknown, for: service)
        health[service] = .loading
        if service == .instagram, instagramSuggestedReelsBlocked {
            returnFromInstagramSuggestedReels(returnPath: instagramSuggestedReelsReturnTarget?.absoluteString)
            return
        }
        let safeURL = Self.safeRecoveryURL(webView.url, for: service)
        if let safeURL {
            webContentRecovery[service] = WebContentRecoveryState(
                url: safeURL,
                contentOffset: webView.scrollView.contentOffset
            )
            if webView.url != safeURL || webView.reload() == nil {
                webView.load(URLRequest(url: safeURL))
            }
        } else {
            webContentRecovery.removeValue(forKey: service)
            webView.load(URLRequest(url: service.homeURL))
        }
    }
}

enum SocialConnectionIssue: Equatable {
    case offline
    case unreachable
}

private struct SocialNavigationConnectionFailure {
    let issue: SocialConnectionIssue
    let retryURL: URL
    let detail: String
}

@MainActor
final class SocialNetworkPath: ObservableObject {
    private let monitor = NWPathMonitor()
    private(set) var isOffline = false
    @Published private(set) var usesWiFi = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let isOffline = path.status == .unsatisfied
            let usesWiFi = path.status == .satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in
                guard let self else { return }
                self.isOffline = isOffline
                if self.usesWiFi != usesWiFi { self.usesWiFi = usesWiFi }
            }
        }
        monitor.start(queue: DispatchQueue(label: "tech.caseline.vigil.social.network-path"))
    }
}

// A phone-local collection, isolated by the same website-data-store identity as
// the Snapchat account. It never calls Snapchat's private Favorites APIs.
@MainActor
final class SnapchatStickerLibrary {
    static let maximumBytes = 4 * 1024 * 1024
    static let maximumCount = 64
    private let directory: URL

    init(directory: URL) { self.directory = directory }

    enum Failure: LocalizedError {
        case invalidImage, full
        var errorDescription: String? {
            switch self {
            case .invalidImage: "Sticker unavailable"
            case .full: "Saved stickers is full. Remove a sticker first"
            }
        }
    }

    static func validImage(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return (1...2048).contains(width) && (1...2048).contains(height)
    }

    private func file(_ id: String) throws -> URL {
        guard id.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else { throw Failure.invalidImage }
        return directory.appendingPathComponent(id).appendingPathExtension("png")
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "png" && (try? file($0.deletingPathExtension().lastPathComponent)) != nil }
            .sorted { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                > ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
    }

    func save(_ data: Data) throws -> String {
        guard Self.validImage(data) else { throw Failure.invalidImage }
        let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let target = try file(id)
        if FileManager.default.fileExists(atPath: target.path) { return id }
        let existing = try files()
        let size = existing.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard existing.count < Self.maximumCount, size + data.count <= 32 * 1024 * 1024 else { throw Failure.full }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return id
    }

    func data(for id: String) throws -> Data {
        let data = try Data(contentsOf: file(id))
        guard Self.validImage(data), SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == id else {
            throw Failure.invalidImage
        }
        return data
    }

    func remove(_ id: String) throws { try FileManager.default.removeItem(at: file(id)) }

    func entries() throws -> [[String: String]] {
        try files().prefix(Self.maximumCount).compactMap { url in
            let id = url.deletingPathExtension().lastPathComponent
            guard let data = try? data(for: id),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 128
                  ] as CFDictionary), let png = UIImage(cgImage: thumbnail).pngData() else { return nil }
            return ["id": id, "thumbnail": "data:image/png;base64," + png.base64EncodedString()]
        }
    }
}

enum SnapchatMediaPolicy {
    static let maximumMediaBytes = 32 * 1024 * 1024
    static let maximumEncodedBytes = ((maximumMediaBytes + 2) / 3) * 4
    static let exportMIMETypes: Set<String> = ["image/png"]

    static func isTrustedDocument(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              let host = url.host, SocialService.snapchat.isCanonicalAppHost(host) else { return false }
        return url.path == "/web" || url.path.hasPrefix("/web/")
    }

    static func isTrustedCapture(originHost: String, frameURL: URL?, topURL: URL?) -> Bool {
        isTrustedDocument(frameURL) && isTrustedDocument(topURL)
            && frameURL?.host?.lowercased() == originHost.lowercased()
            && topURL?.host?.lowercased() == originHost.lowercased()
    }

    @MainActor
    static func authorizeCapture(_ type: WKMediaCaptureType,
        status: (AVMediaType) -> AVAuthorizationStatus,
        request: (AVMediaType) async -> Bool) async -> Bool {
        let mediaTypes: [AVMediaType]
        switch type {
        case .camera: mediaTypes = [.video]
        case .microphone: mediaTypes = [.audio]
        case .cameraAndMicrophone: mediaTypes = [.video, .audio]
        @unknown default: return false
        }
        for mediaType in mediaTypes {
            switch status(mediaType) {
            case .authorized: break
            case .notDetermined:
                guard await request(mediaType) else { return false }
            default: return false
            }
        }
        return true
    }

    static func writeToPhotoLibrary(_ data: Data, mimeType: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = UTType(mimeType: mimeType)?.identifier
            PHAssetCreationRequest.forAsset().addResource(
                with: .photo, data: data, options: options)
        }
    }
}

extension SocialWebViewStore {
    private func handleSnapchatSticker(_ body: [String: Any], action: String, requestID: String,
                                       documentID: String, in webView: WKWebView) async {
        func stillAllowed() async -> Bool {
            guard playbackServiceIsVisible, !playbackIsBackgrounded, accessRestriction?() != true,
                  SnapchatMediaPolicy.isTrustedDocument(webView.url),
                  Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: mainDocumentIDs[.snapchat]) else { return false }
            if !hasRecentConfirmedAccess, !(await confirmServiceAccess()) { return false }
            guard playbackServiceIsVisible, !playbackIsBackgrounded, accessRestriction?() != true,
                  Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: mainDocumentIDs[.snapchat]) else { return false }
            return (try? await webView.callAsyncJavaScript(
                "return window.__vigilValidateSnapchatSticker?.(id) === true;",
                arguments: ["id": requestID], in: nil, contentWorld: .page)) as? Bool == true
        }
        func complete(_ result: [String: Any]) async {
            snapchatStickerInProgress = false
            guard Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: mainDocumentIDs[.snapchat]) else { return }
            _ = try? await webView.callAsyncJavaScript(
                "window.__vigilCompleteSnapchatSticker?.(id, result);",
                arguments: ["id": requestID, "result": result], in: nil, contentWorld: .page)
        }
        guard await stillAllowed() else { await complete(["error": "Sticker unavailable or blocked"]); return }
        if snapchatStickerLibrary == nil {
            let store = webView.configuration.websiteDataStore
            let scope = store.identifier?.uuidString ?? (store.isPersistent ? "default" : UUID().uuidString)
            let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            snapchatStickerLibrary = SnapchatStickerLibrary(directory: root.appendingPathComponent("SnapchatStickers").appendingPathComponent(scope))
        }
        guard let library = snapchatStickerLibrary else { await complete(["error": "Sticker unavailable"]); return }
        do {
            switch action {
            case "save", "use":
                let data: Data
                if action == "save" {
                    guard let encoded = body["base64"] as? String,
                          encoded.utf8.count <= ((SnapchatStickerLibrary.maximumBytes + 2) / 3) * 4,
                          let decoded = Data(base64Encoded: encoded), SnapchatStickerLibrary.validImage(decoded) else {
                        throw SnapchatStickerLibrary.Failure.invalidImage
                    }
                    data = decoded
                } else {
                    guard let id = body["stickerID"] as? String else { throw SnapchatStickerLibrary.Failure.invalidImage }
                    data = try library.data(for: id)
                }
                let verdict = await resolvedMediaClassifier().classify(imageData: data)
                guard unclassifiedMediaPolicy.resolve(verdict) == .safe, await stillAllowed() else {
                    await complete(["error": "Sticker unavailable or blocked"]); return
                }
                if action == "save" { await complete(["id": try library.save(data)]) }
                else { await complete(["base64": data.base64EncodedString()]) }
            case "list": await complete(["entries": try library.entries()])
            case "remove":
                guard let id = body["stickerID"] as? String else { throw SnapchatStickerLibrary.Failure.invalidImage }
                try library.remove(id)
                await complete(["removed": true])
            default: throw SnapchatStickerLibrary.Failure.invalidImage
            }
        } catch { await complete(["error": (error as? SnapchatStickerLibrary.Failure)?.errorDescription ?? "Could not load stickers. Try again"]) }
    }

    private func saveSnapchatMedia(_ data: Data, mimeType: String, requestID: String,
                                   documentID: String, in webView: WKWebView) async {
        func complete(_ success: Bool, _ detail: String = "Could not save. Try again") async {
            // Release before acknowledging: a group can immediately submit its
            // next photo from the JavaScript completion promise.
            snapchatExportInProgress = false
            _ = try? await webView.callAsyncJavaScript(
                "window.__vigilCompleteSnapchatExport?.(id, success, detail);",
                arguments: ["id": requestID, "success": success, "detail": detail], in: nil, contentWorld: .page)
        }
        func stillAllowed() async -> Bool {
            guard playbackServiceIsVisible, !playbackIsBackgrounded,
                  accessRestriction?() != true, SnapchatMediaPolicy.isTrustedDocument(webView.url),
                  Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: mainDocumentIDs[.snapchat]) else { return false }
            // The first Photos authorization sheet can outlive the normal
            // ten-second access receipt. Recheck the real policy when needed.
            if !hasRecentConfirmedAccess, !(await confirmServiceAccess()) { return false }
            guard playbackServiceIsVisible, !playbackIsBackgrounded, accessRestriction?() != true,
                  Self.isCurrentMainDocumentMessage(documentID, currentDocumentID: mainDocumentIDs[.snapchat]) else { return false }
            return (try? await webView.callAsyncJavaScript(
                "return window.__vigilValidateSnapchatExport?.(id) === true;",
                arguments: ["id": requestID], in: nil, contentWorld: .page)) as? Bool == true
        }
        guard await stillAllowed() else { await complete(false); return }
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0,
              image.size.width * image.size.height <= 80_000_000 else { await complete(false); return }
        let verdict = await resolvedMediaClassifier().classify(imageData: data)
        guard unclassifiedMediaPolicy.resolve(verdict) == .safe else { await complete(false); return }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let authorization = status == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : status
        guard authorization == .authorized || authorization == .limited else {
            await complete(false, "Allow adding photos in Settings"); return
        }
        guard await stillAllowed() else { await complete(false); return }
        do {
            try await SnapchatMediaPolicy.writeToPhotoLibrary(data, mimeType: mimeType)
            await complete(true)
        } catch { await complete(false) }
    }
}

extension SocialWebViewStore: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        guard let service = service(for: webView),
              service.isCanonicalAppHost(origin.host),
              origin.protocol.lowercased() == "https",
              origin.port == 0 || origin.port == 443,
              frame.isMainFrame else {
            decisionHandler(.deny)
            return
        }
        guard service == .snapchat else { decisionHandler(.prompt); return }
        guard SnapchatMediaPolicy.isTrustedCapture(originHost: origin.host,
                frameURL: frame.request.url, topURL: webView.url),
              playbackServiceIsVisible, !playbackIsBackgrounded,
              accessRestriction?() != true else { decisionHandler(.deny); return }
        // iOS remembers each system authorization. Asking WebKit to .prompt
        // instead repeats the separate website alert on every camera reopen.
        Task { [weak self, weak webView] in
            guard await SnapchatMediaPolicy.authorizeCapture(type,
                status: { AVCaptureDevice.authorizationStatus(for: $0) },
                request: { await AVCaptureDevice.requestAccess(for: $0) }) else {
                decisionHandler(.deny); return
            }
            guard let self, let webView,
                  self.playbackServiceIsVisible, !self.playbackIsBackgrounded,
                  self.accessRestriction?() != true,
                  SnapchatMediaPolicy.isTrustedCapture(originHost: origin.host,
                    frameURL: frame.request.url, topURL: webView.url) else {
                decisionHandler(.deny); return
            }
            decisionHandler(.grant)
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if service(for: webView) == .instagram, navigationAction.targetFrame == nil,
           navigationAction.sourceFrame.isMainFrame,
           let url = navigationAction.request.url,
           InstagramCallPolicy.allowsPopupStart(url, from: webView.url) {
            return makeInstagramCallPopup(configuration: configuration, opener: webView)
        }
        if service(for: webView) == .linkedin, navigationAction.targetFrame == nil,
           navigationAction.sourceFrame.isMainFrame,
           let url = navigationAction.request.url,
           LinkedInAppleAuthentication.allowsPopupStart(url, from: webView.url) {
            return makeLinkedInApplePopup(configuration: configuration, opener: webView, url: url)
        }
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, let currentService = service(for: webView),
           Self.shouldHandoffContentLink(from: currentService, to: url), let openSocialLink {
            openSocialLink(url)
            return nil
        }
        guard let service = service(for: webView),
              let request = Self.validatedPopupRequest(
                  navigationAction.request,
                  for: service
              ) else { return nil }
        webView.load(request)
        return nil
    }

    private func makeInstagramCallPopup(configuration: WKWebViewConfiguration, opener: WKWebView,
                                        thread: URL? = nil) -> WKWebView? {
        guard fixedService == .instagram, instagramCallPopup == nil,
              instagramCallsAllowed, let origin = opener.url?.host?.lowercased(),
              var presenter = opener.window?.rootViewController else { return nil }
        while let presented = presenter.presentedViewController { presenter = presented }
        let popup = InstagramCallPopupController(configuration: configuration, originHost: origin,
                                               audioEnabled: audioEnabled(for: .instagram), thread: thread)
        popup.accessAllowed = { [weak self] in self?.instagramCallsAllowed == true }
        popup.onClose = { [weak self] in
            self?.instagramCallAccessMonitor?.cancel()
            self?.instagramCallAccessMonitor = nil
            self?.instagramCallPopup = nil
        }
        instagramCallPopup = popup
        monitorInstagramCall(popup)
        presenter.present(popup, animated: true)
        // Return the actual child window: Meta asynchronously assigns its call
        // URL and exchanges initialization with window.opener.
        return popup.webView
    }

    private func monitorInstagramCall(_ popup: InstagramCallPopupController) {
        instagramCallAccessMonitor?.cancel()
        instagramCallAccessMonitor = Task { @MainActor [weak self, weak popup] in
            while !Task.isCancelled {
                guard let self, let popup, self.instagramCallPopup === popup else { return }
                guard self.playbackServiceIsVisible, self.accessRestriction?() != true,
                      !self.instagramSuggestedReelsBlocked,
                      UIApplication.shared.applicationState != .background else {
                    popup.close(); return
                }
                if UIApplication.shared.applicationState == .active {
                    if self.playbackIsBackgrounded {
                        await self.handleSceneActivity(true, isServiceVisible: true)
                    }
                    // A full-screen UIKit child may cover the SwiftUI view
                    // that normally refreshes access. Keep that same live
                    // policy probe fresh throughout the call independently.
                    let age = ProcessInfo.processInfo.systemUptime - (self.lastConfirmedServiceAccess ?? 0)
                    if self.mediaPlaybackIsSuspended || age >= 5 {
                        let allowed = await self.confirmServiceAccess()
                        guard !Task.isCancelled, self.instagramCallPopup === popup else { return }
                        guard UIApplication.shared.applicationState == .active,
                              self.playbackServiceIsVisible, !self.playbackIsBackgrounded else {
                            self.suspendAllMedia(relinquishExternalPlayback: false)
                            continue
                        }
                        guard allowed, self.accessRestriction?() != true else {
                            self.suspendAllMedia(relinquishExternalPlayback: false)
                            popup.close(); return
                        }
                        self.resumeSuspendedMedia()
                    }
                } else {
                    self.suspendAllMedia(relinquishExternalPlayback: false)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var instagramCallsAllowed: Bool {
        fixedService == .instagram && playbackServiceIsVisible && !playbackIsBackgrounded
            && !mediaPlaybackIsSuspended && hasRecentConfirmedAccess
            && !instagramSuggestedReelsBlocked && accessRestriction?() != true
    }

    func makeLinkedInApplePopup(configuration: WKWebViewConfiguration, opener: WKWebView, url: URL) -> WKWebView? {
        guard fixedService == .linkedin, linkedInApplePopup == nil,
              LinkedInAppleAuthentication.allowsPopupStart(url, from: opener.url),
              var presenter = opener.window?.rootViewController else { return nil }
        while let presented = presenter.presentedViewController { presenter = presented }
        let popup = LinkedInApplePopupController(configuration: configuration)
        popup.onClose = { [weak self] in self?.linkedInApplePopup = nil }
        linkedInApplePopup = popup
        presenter.present(popup, animated: true)
        // WebKit loads the supplied request itself and retains window.opener.
        // Replaying it in the main web view loses Apple's web_message reply.
        return popup.webView
    }
}

@MainActor
final class InstagramCallPopupController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private(set) var webView: WKWebView
    private let thread: URL?
    private var desktopOpener: WKWebView?
    // The hidden thread should never receive a media resume or audio preference.
    var mediaView: WKWebView? { webView === desktopOpener ? nil : webView }
    private let bar = UINavigationBar()
    private let status = UILabel()
    private var optionsCheck: Task<Void, Never>?
    private let audioEnabled: Bool
    private let originHost: String
    var accessAllowed: (() -> Bool)?
    var onClose: (() -> Void)?
    private var closing = false
    private var enteredCall = false
    private var documentGeneration: UInt64 = 0
    private var resumeMicrophone = false
    private var resumeCamera = false

    init(configuration: WKWebViewConfiguration, originHost: String, audioEnabled: Bool, thread: URL? = nil) {
        self.originHost = originHost
        self.thread = thread
        self.audioEnabled = audioEnabled
        if thread != nil {
            configuration.defaultWebpagePreferences.preferredContentMode = .desktop
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.allowsAirPlayForMediaPlayback = false
            configuration.allowsPictureInPictureMediaPlayback = false
            configuration.userContentController.addUserScript(WKUserScript(source: DOMAdapters.instagramCallOptionsScript,
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            webView = WKWebView(frame: .zero, configuration: configuration)
            webView.customUserAgent = SnapchatWebCompatibility.desktopSafariUserAgent
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            webView.scrollView.isScrollEnabled = false
            webView.isOpaque = false
            webView.backgroundColor = .clear
            webView.alpha = 0
            desktopOpener = webView
        } else {
            webView = Self.callView(configuration, audioEnabled: audioEnabled)
        }
        super.init(nibName: nil, bundle: nil)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        modalPresentationStyle = .fullScreen
        isModalInPresentation = true
    }

    private static func callView(_ configuration: WKWebViewConfiguration, audioEnabled: Bool) -> WKWebView {
        // Use WebKit's configuration and data store to retain the opener and
        // signed-in session. This confined window has no native message bridge.
        let scripts = WKUserContentController()
        scripts.addUserScript(WKUserScript(source: DOMAdapters.instagramCallAudioBootstrap
            + DOMAdapters.instagramCallPresentation + DOMAdapters.instagramCallMediaControls(audioEnabled: audioEnabled),
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController = scripts
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = SnapchatWebCompatibility.desktopSafariUserAgent
        return view
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor), bar.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        mountWebView()
        if let thread {
            status.text = "Checking call options…"
            status.textAlignment = .center
            status.numberOfLines = 0
            status.textColor = .secondaryLabel
            status.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(status)
            NSLayoutConstraint.activate([
                status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
            ])
            webView.load(URLRequest(url: thread))
            optionsCheck = Task { [weak self] in
                for attempt in 1...80 {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self, !Task.isCancelled, !self.closing, self.webView === self.desktopOpener else { return }
                    let ready = try? await self.webView.evaluateJavaScript("""
                        [...document.querySelectorAll('[data-vigil-dial]')].some(button => {
                          const r = button.getBoundingClientRect();
                          return r.width > 0 && button.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));
                        })
                        """)
                    guard !Task.isCancelled, !self.closing, self.webView === self.desktopOpener else { return }
                    if ready as? Bool == true {
                        self.status.isHidden = true
                        self.webView.alpha = 1
                        return
                    }
                    if attempt == 40 { self.status.text = "Instagram hasn’t offered calls for this chat." }
                }
            }
        }
    }

    private func mountWebView() {
        let choosing = webView === desktopOpener
        let item = UINavigationItem(title: choosing ? "Call options" : "Instagram call")
        item.rightBarButtonItem = UIBarButtonItem(title: choosing ? "Cancel" : "End call",
                                                  style: .plain, target: self, action: #selector(close))
        bar.items = [item]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor), webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor), webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    func webView(_ opener: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !closing, accessAllowed?() == true, opener === desktopOpener, opener === webView,
              opener.alpha == 1, opener.url?.path == thread?.path, action.sourceFrame.isMainFrame,
              action.targetFrame == nil, let url = action.request.url,
              InstagramCallPolicy.allowsPopupStart(url, from: opener.url) else { return nil }
        // Keep the desktop opener alive so Instagram can finish initializing its child.
        opener.isHidden = true
        webView = Self.callView(configuration, audioEnabled: audioEnabled)
        mountWebView()
        return webView
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !closing, accessAllowed?() == true, let url = action.request.url else { decisionHandler(.cancel); return }
        if webView === desktopOpener {
            let popup = action.targetFrame == nil && action.sourceFrame.isMainFrame
                && InstagramCallPolicy.allowsPopupStart(url, from: webView.url)
            let sameThread = action.targetFrame?.isMainFrame == true && url == thread
            decisionHandler((popup || sameThread) && webView === self.webView ? .allow : .cancel)
            return
        }
        guard action.targetFrame?.isMainFrame == true else { decisionHandler(.cancel); return }
        if !enteredCall && url.absoluteString == "about:blank" { decisionHandler(.allow); return }
        guard InstagramCallPolicy.isCallURL(url), url.host?.lowercased() == originHost else {
            decisionHandler(.cancel); return
        }
        enteredCall = true
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        documentGeneration &+= 1
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard webView !== desktopOpener, webView === self.webView else { decisionHandler(.deny); return }
        let document = webView.url
        let generation = documentGeneration
        guard !closing, accessAllowed?() == true, frame.isMainFrame,
              origin.protocol == "https", origin.port == 0 || origin.port == 443,
              origin.host.lowercased() == originHost,
              document?.host?.lowercased() == originHost,
              InstagramCallPolicy.isCallURL(document), frame.request.url == document else {
            decisionHandler(.deny); return
        }
        Task { [weak self, weak webView] in
            let permitted = await SnapchatMediaPolicy.authorizeCapture(type,
                status: { AVCaptureDevice.authorizationStatus(for: $0) },
                request: { await AVCaptureDevice.requestAccess(for: $0) })
            // A system permission sheet temporarily inactivates the scene.
            // Wait for the existing foreground policy check to finish rather
            // than granting while suspended or rejecting a successful prompt.
            if permitted {
                for _ in 0..<50 {
                    guard let self, let webView, !self.closing, webView.url == document,
                          self.documentGeneration == generation,
                          UIApplication.shared.applicationState != .background else { break }
                    if self.accessAllowed?() == true { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            guard permitted, let self, let webView, !self.closing,
                  self.accessAllowed?() == true, webView.url == document,
                  self.documentGeneration == generation else {
                decisionHandler(.deny); return
            }
            decisionHandler(.grant)
        }
    }

    func webViewDidClose(_ webView: WKWebView) { close() }

    func suspendCapture() {
        if webView.microphoneCaptureState == .active {
            resumeMicrophone = true
            webView.setMicrophoneCaptureState(.muted, completionHandler: nil)
        }
        if webView.cameraCaptureState == .active {
            resumeCamera = true
            webView.setCameraCaptureState(.muted, completionHandler: nil)
        }
    }

    func resumeCapture() {
        guard !closing, accessAllowed?() == true else { return }
        if resumeMicrophone, webView.microphoneCaptureState == .muted {
            webView.setMicrophoneCaptureState(.active, completionHandler: nil)
        }
        if resumeCamera, webView.cameraCaptureState == .muted {
            webView.setCameraCaptureState(.active, completionHandler: nil)
        }
        resumeMicrophone = false
        resumeCamera = false
    }

    @objc func close() {
        guard !closing else { return }
        closing = true
        optionsCheck?.cancel()
        if let opener = desktopOpener, opener !== webView {
            opener.navigationDelegate = nil
            opener.uiDelegate = nil
            opener.stopLoading()
            opener.loadHTMLString("", baseURL: nil)
        }
        webView.setMicrophoneCaptureState(.none, completionHandler: nil)
        webView.setCameraCaptureState(.none, completionHandler: nil)
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        webView.stopLoading()
        webView.evaluateJavaScript("window.close()") { [webView] _, _ in
            // Tear down the document even when the site could not close its
            // window. The confined navigation delegate must not cancel this
            // native cleanup and retain the peer connection after dismissal.
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.loadHTMLString("", baseURL: nil)
        }
        dismiss(animated: true)
        onClose?()
    }
}

@MainActor
final class LinkedInApplePopupController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    var onClose: (() -> Void)?
    private var authorized = false

    init(configuration: WKWebViewConfiguration) {
        // Use WebKit's popup configuration to preserve the opener and cookie
        // store, but give auth its own controller with no content scripts or
        // native bridges. Navigation below is confined to authentication.
        configuration.userContentController = WKUserContentController()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        isModalInPresentation = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let bar = UINavigationBar()
        let item = UINavigationItem(title: "Sign in with Apple")
        item.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        bar.items = [item]
        for child in [bar, webView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if !authorized, url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        let mainFrame = action.targetFrame?.isMainFrame == true
        guard action.targetFrame != nil,
              LinkedInAppleAuthentication.allowsNavigation(url, authorized: authorized, isMainFrame: mainFrame) else {
            decisionHandler(.cancel)
            return
        }
        if mainFrame, LinkedInAppleAuthentication.isAuthorizationURL(url) { authorized = true }
        decisionHandler(.allow)
    }

    func webViewDidClose(_ webView: WKWebView) { close() }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    @objc func close() {
        webView.stopLoading()
        dismiss(animated: true) { [weak self] in
            self?.onClose?()
            self?.onClose = nil
        }
    }
}

private final class ScriptMessageBridge: NSObject, WKScriptMessageHandler {
    private let handler: (WKScriptMessage) -> Void

    init(handler: @escaping (WKScriptMessage) -> Void) {
        self.handler = handler
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        handler(message)
    }
}

// WebKit owns the reply channel, including during document-start navigation.
// Do not inject callbacks into a URL that may have changed while awaiting I/O.
@MainActor
private final class YouTubeLimitsMessageBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let bundle: Bundle
    private let observeReply: @MainActor ([String: Any], [String: Any]) async -> Void
    init(bundle: Bundle, observeReply: @escaping @MainActor ([String: Any], [String: Any]) async -> Void) {
        self.bundle = bundle
        self.observeReply = observeReply
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(origin.host.lowercased()),
              let envelope = message.body as? [String: Any],
              var body = envelope["body"] as? [String: Any],
              body["action"] as? String != "external" else {
            replyHandler(["ok": false, "message": "Open YouTube in the Vigil app to use Watch Later."], nil)
            return
        }
        body["client"] = "ios:" + (body["client"] as? String ?? "").prefix(100)
        Task { @MainActor in
            let reply = await YouTubeLimitsConnection.send(body, bundle: bundle)
            await observeReply(body, reply)
            replyHandler(reply, nil)
        }
    }
}
