import Foundation

enum DOMAdapters {
    // Keep live detached/closed roots protected without making their lifetime
    // equal to the page's. Older engines retain the conservative strong Set.
    private static let rootRegistryFactory = #"""
    ((initial = []) => {
      if (typeof WeakRef !== 'function') return new Set(initial);
      const references = new Set();
      const members = new WeakSet();
      const finalizer = typeof FinalizationRegistry === 'function'
        ? new FinalizationRegistry((reference) => references.delete(reference))
        : null;
      let additions = 0;
      const registry = {
        has(root) { return members.has(root); },
        add(root) {
          if (members.has(root)) return registry;
          members.add(root);
          const reference = new WeakRef(root);
          references.add(reference);
          finalizer?.register(root, reference);
          // Bound dead wrapper accumulation even without finalization support
          // or when no global media/visual reconciliation has run recently.
          if (++additions % 64 === 0) {
            for (const entry of references) {
              if (!entry.deref()) references.delete(entry);
            }
          }
          return registry;
        },
        *[Symbol.iterator]() {
          for (const reference of references) {
            const root = reference.deref();
            if (root) yield root;
            else references.delete(reference);
          }
        },
        forEach(callback, thisArg) {
          for (const root of registry) callback.call(thisArg, root, root, registry);
        }
      };
      for (const root of initial) registry.add(root);
      return Object.freeze(registry);
    })
    """#

    static var contentFilterBootstrap: String {
        contentFilterBootstrap(for: .conceal)
    }

    static func documentStartScript(
        for service: SocialService,
        unclassifiedMediaPolicy: UnclassifiedMediaPolicy,
        audioEnabled: Bool,
        contentSafetyEnabled: Bool = true,
        sharedContentURL: URL? = nil
    ) -> String {
        let safetyBootstrap = contentSafetyEnabled
            ? contentFilterBootstrap(for: unclassifiedMediaPolicy)
                + earlyMediaGate(
                    audioEnabled: audioEnabled,
                    preferAudibleVideo: service == .instagram
                )
            : service == .instagram ? instagramStableDocumentStartStyle : ""
        return authenticationDocumentGuard(for: service, body:
            (service == .snapchat ? earlyMediaGate(audioEnabled: audioEnabled)
                + snapchatDesktopIdentityBootstrap + snapchatCameraBootstrap + snapchatCallBootstrap : "")
            + (service == .linkedin ? linkedin : "")
            + expandedSafetyScript(for: service)
            + expandedServiceScript(for: service)
            + documentIdentityBootstrap
            + (service == .instagram && ProcessInfo.processInfo.environment["VIGIL_WEB_INSPECT"] == "1"
                ? "window.__vigilInstagramDiagnostics = true;" : "")
            + (service == .instagram ? instagramCallingCompatibility + instagramActivityFeedCompatibility + instagramOutgoingUnreadCompatibility + instagramInboxBadgeBootstrap + instagramReferenceSearchGuard + instagramSharedContentSeed(sharedContentURL) + instagramSingleReelGuard : "")
            + safetyBootstrap
        )
    }

    // WebKit owns WKWebView's media audio session. Configure that session in
    // the document, after real microphone capture succeeds, rather than
    // changing the host app's unrelated AVAudioSession or forcing an output.
    private static let snapchatCallBootstrap = #"""
    (() => {
      const trusted = () => window === window.top && location.protocol === 'https:'
        && (!location.port || location.port === '443')
        && ['www.snapchat.com', 'web.snapchat.com', 'snapchat.com'].includes(location.hostname)
        && /^\/web(?:\/|$)/.test(location.pathname);
      if (!trusted() || window.__vigilSnapchatCallsInstalled) return;
      window.__vigilSnapchatCallsInstalled = true;
      const devices = navigator.mediaDevices;
      if (typeof devices?.getUserMedia !== 'function' || !navigator.audioSession) return;
      const session = navigator.audioSession;
      const tracks = new Set();
      let timer = null, previousType = null, owned = false;
      const publish = () => { try { window.__vigilPublishSnapchatRenderState?.(); } catch (_) {} };
      const release = () => {
        if (!owned) return;
        owned = false;
        // Only undo our own value. Preserve an intervening site/user change.
        try {
          if (session.type === 'play-and-record') {
            // WebKit can retain capture gain/routing after the last mic stops.
            // Reset playback before returning normal category selection to it.
            if (previousType === 'auto') session.type = 'playback';
            session.type = previousType;
          }
        } catch (_) {}
        previousType = null;
        publish();
      };
      const reconcile = () => {
        timer = null;
        for (const track of tracks) if (track.readyState === 'ended') tracks.delete(track);
        if (!tracks.size || !trusted() || document.visibilityState === 'hidden') release();
        else if (!owned) {
          try {
            previousType = session.type;
            session.type = 'play-and-record';
            owned = true;
            publish();
          } catch (_) { previousType = null; }
        }
        // stop() deliberately emits no ended event. Observe live track state
        // without replacing stop(), clone(), constraints or stream identity.
        if (tracks.size) timer = setTimeout(reconcile, 500);
      };
      const refresh = () => { clearTimeout(timer); reconcile(); };
      const capture = devices.getUserMedia.bind(devices);
      devices.getUserMedia = async function(request) {
        const stream = await capture(request);
        if (trusted() && request?.audio) {
          for (const track of stream.getAudioTracks()) {
            if (tracks.has(track) || track.readyState === 'ended') continue;
            tracks.add(track);
            track.addEventListener('ended', refresh, { once: true });
          }
          refresh();
        }
        return stream;
      };
      document.addEventListener('visibilitychange', refresh);
      addEventListener('pagehide', () => { clearTimeout(timer); release(); });
    })();
    """#

    static var instagramCallAudioBootstrap: String {
        snapchatCallBootstrap
            .replacingOccurrences(of: "['www.snapchat.com', 'web.snapchat.com', 'snapchat.com']",
                                  with: "['www.instagram.com', 'instagram.com']")
            .replacingOccurrences(of: #"/^\/web(?:\/|$)/"#, with: #"/^\/call\/$/"#)
            .replacingOccurrences(of: "__vigilSnapchatCallsInstalled", with: "__vigilInstagramCallsInstalled")
            .replacingOccurrences(of: "__vigilPublishSnapchatRenderState", with: "__vigilPublishInstagramCallState")
    }

    private static let instagramCallingCompatibility = #"""
    (() => {
      if (window !== window.top || location.protocol !== 'https:'
          || (location.port && location.port !== '443')
          || !['www.instagram.com', 'instagram.com'].includes(location.hostname)
          || window.__vigilInstagramCallWindowsInstalled) return;
      window.__vigilInstagramCallWindowsInstalled = true;
      const open = window.open;
      window.open = function(url, ...args) {
        // Meta's Safari opener uses the bare hostname as a temporary URL.
        // Start blank so its async initializer can navigate the real child
        // window to /call/ while retaining window.opener and the chat.
        const initial = /^\/direct\//.test(location.pathname) && url === location.hostname
          ? 'about:blank' : url;
        return open.call(this, initial, ...args);
      };
    })();
    """#

    static let instagramCallPresentation = #"""
    (() => {
      if (window !== window.top || location.protocol !== 'https:'
          || (location.port && location.port !== '443')
          || !['www.instagram.com', 'instagram.com'].includes(location.hostname)
          || location.pathname !== '/call/') return;
      const install = () => {
        let viewport = document.querySelector('meta[name="viewport"]');
        if (!viewport) { viewport = document.createElement('meta'); viewport.name = 'viewport'; document.head.append(viewport); }
        viewport.content = 'width=device-width,initial-scale=1,viewport-fit=cover';
        const inline = () => document.querySelectorAll('video').forEach(video => {
          if (!video.playsInline) video.playsInline = true;
        });
        new MutationObserver(inline).observe(document.documentElement, {childList:true,subtree:true});
        inline();
      };
      if (document.head) install();
      else document.addEventListener('DOMContentLoaded', install, {once:true});
    })();
    """#

    static func instagramCallMediaControls(audioEnabled: Bool) -> String {
        earlyMediaGate(audioEnabled: audioEnabled) + #"""
        (() => {
          let suspended = false;
          const origin = location.origin;
          const media = () => [...document.querySelectorAll('audio,video')];
          const gate = window.__vigilEarlyMediaGate;
          const trustedCall = () => location.origin === origin && location.protocol === 'https:'
            && (!location.port || location.port === '443')
            && ['www.instagram.com', 'instagram.com'].includes(location.hostname)
            && location.pathname === '/call/';
          const allowed = () => !suspended && trustedCall() && document.visibilityState !== 'hidden';
          gate.setEligibilityResolver(allowed);
          gate.setAudioContextEligibilityResolver(allowed);
          const refresh = () => {
            if (!allowed()) return;
            media().forEach(element => gate.allow(element, true));
            gate.refreshAudioContexts();
          };
          window.__vigilSetAudioPreference = enabled => gate.setAudioPreference(enabled);
          window.__vigilSuspendAllMedia = () => {
            suspended = true;
            media().forEach(element => gate.hold(element, true));
            gate.suspendAudioContexts();
          };
          window.__vigilPauseAllMedia = window.__vigilSuspendAllMedia;
          window.__vigilResumeSuspendedMedia = () => { suspended = false; refresh(); };
          for (const name of ['pushState', 'replaceState']) {
            const original = history[name];
            history[name] = function(state, title, url) {
              if (url != null) {
                const destination = new URL(url, location.href);
                if (destination.origin !== origin || destination.pathname !== '/call/'
                    || destination.username || destination.password) {
                  throw new DOMException('Call window navigation is confined', 'SecurityError');
                }
              }
              return original.apply(this, arguments);
            };
          }
          addEventListener('popstate', () => {
            if (!trustedCall()) { window.__vigilSuspendAllMedia(); window.close(); }
          });
          new MutationObserver(refresh).observe(document, {childList:true,subtree:true});
          document.addEventListener('visibilitychange', refresh);
          refresh();
        })();
        """#
    }

    private static let snapchatDesktopIdentityBootstrap = #"""
    (() => {
      // Snapchat for Web currently gates the chat client on a desktop browser
      // identity. Keep the compatibility surface narrow and deterministic;
      // navigation remains confined independently by SocialService.
      const define = (target, key, value) => {
        try {
          Object.defineProperty(target, key, {
            configurable: true,
            enumerable: true,
            get: () => value
          });
        } catch (_) {}
      };
      const desktopUserAgent = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15';
      define(Navigator.prototype, 'userAgent', desktopUserAgent);
      define(Navigator.prototype, 'appVersion', desktopUserAgent.replace(/^Mozilla\//, ''));
      define(Navigator.prototype, 'platform', 'MacIntel');
      define(Navigator.prototype, 'vendor', 'Apple Computer, Inc.');
      define(Navigator.prototype, 'maxTouchPoints', 0);
      define(Navigator.prototype, 'webdriver', false);

      // Snap installs its optional notification listener unconditionally after
      // login. WKWebView without app-bound domains has no ServiceWorkerContainer,
      // so that listener crashes the entire chat tree. Supply only its inert
      // event surface: registrations explicitly reject and no worker can cache
      // or intercept Vigil's live policy probes. Never replace native support.
      if (!('serviceWorker' in navigator)) {
        const unavailableWorkers = new EventTarget();
        Object.defineProperties(unavailableWorkers, {
          controller: { value: null },
          ready: { value: new Promise(() => {}) },
          register: { value: () => Promise.reject(new DOMException(
            'Service workers are unavailable in this embedded browser.', 'NotSupportedError'
          )) },
          getRegistration: { value: () => Promise.resolve(undefined) },
          getRegistrations: { value: () => Promise.resolve([]) }
        });
        Object.defineProperty(navigator, 'serviceWorker', { value: unavailableWorkers });
      }

      const style = document.createElement('style');
      style.id = 'vigil-snapchat-start-style';
      style.textContent = `
        .bkCIM > .uSkZ8:nth-child(2), .FDMBo, .n8ZwA:has(img.NluRC),
        a[href*="/spotlight" i], a[href*="/discover" i],
        button[aria-label*="Spotlight" i], [role="button"][aria-label*="Spotlight" i],
        button[aria-label*="Discover" i], [role="button"][aria-label*="Discover" i],
        [data-testid*="spotlight" i], [data-testid*="discover" i] {
          display: none !important;
        }
        html[data-vigil-snapchat-restricted="true"] body {
          visibility: hidden !important;
        }
      `;
      document.documentElement.appendChild(style);
    })();
    """#

    private static let snapchatCameraBootstrap = #"""
    (() => {
      const trustedChat = () => location.protocol === 'https:' && (!location.port || location.port === '443')
        && ['www.snapchat.com', 'web.snapchat.com', 'snapchat.com'].includes(location.hostname)
        && /^\/web(?:\/|$)/.test(location.pathname);
      if (window !== window.top || window.__vigilSnapchatCameraInstalled || !trustedChat()) return;
      window.__vigilSnapchatCameraInstalled = true;
      const devices = typeof navigator === 'undefined' ? null : navigator.mediaDevices;
      const captures = new WeakMap();
      const mirrorCaptures = new WeakMap();
      const streamCanvases = new WeakMap();
      let activeCapture = null;
      // Bookkeeping only: retain the original stream and capture semantics.
      // Some WebKit versions do not expose CanvasCaptureMediaStreamTrack.canvas.
      if (typeof HTMLCanvasElement !== 'undefined' && typeof HTMLCanvasElement.prototype.captureStream === 'function') {
        const originalCanvasCapture = HTMLCanvasElement.prototype.captureStream;
        HTMLCanvasElement.prototype.captureStream = function(...args) {
          const stream = originalCanvasCapture.apply(this, args);
          streamCanvases.set(stream, this);
          return stream;
        };
      }
      const phoneChat = () => trustedChat() && matchMedia('(max-width: 600px)').matches;
      const visibleCamera = root => root && root.getClientRects().length > 0
        && getComputedStyle(root).visibility !== 'hidden';
      const cameraRoot = () => {
        const root = document.querySelector('.BN1L1:has(#local-video)');
        return visibleCamera(root) ? root : null;
      };
      const clock = () => performance.now();
      const displayedCapture = root => {
        const stream = root?.querySelector('#local-video')?.srcObject;
        const track = stream?.getVideoTracks?.()[0];
        const canvas = streamCanvases.get(stream) || track?.canvas;
        return captures.get(stream) || (canvas ? mirrorCaptures.get(canvas) : null);
      };
      const shownCapture = root => displayedCapture(root) || activeCapture;
      const portraitPreview = root => {
        const video = root?.querySelector('#local-video');
        return video?.videoWidth > 0 && video.videoHeight > video.videoWidth;
      };
      const syncPortraitStatus = () => {
        const root = cameraRoot(), state = shownCapture(root);
        const existing = root?.querySelector('.vigil-snap-portrait-status');
        if (!root || !state?.observed || state.ready && portraitPreview(root) || state.track?.readyState === 'ended') {
          existing?.remove(); return;
        }
        const note = existing || document.createElement('div');
        if (!existing) {
          note.className = 'vigil-snap-portrait-status';
          note.setAttribute('role', 'status');
          note.style.cssText = 'position:absolute;inset:auto 12px 108px;z-index:3;padding:8px 12px;border-radius:12px;background:#181818e6;color:white;text-align:center;font:14px -apple-system;pointer-events:none';
        }
        const text = state.unavailable
          ? 'This camera could not provide portrait frames. Select another camera to retry.'
          : 'Preparing portrait camera…';
        if (note.textContent !== text) note.textContent = text;
        if (!existing) root.appendChild(note);
      };
      const ownsCapture = state => activeCapture === state && state.track?.readyState === 'live'
        && phoneChat() && document.visibilityState !== 'hidden';
      const applyMode = (state, mode) => {
        if (!ownsCapture(state) || state.busy || typeof state.track.applyConstraints !== 'function') return;
        state.busy = true;
        const revision = ++state.revision;
        const finish = () => {
          if (state.revision !== revision) return;
          ++state.revision; clearTimeout(timer);
          state.busy = false; state.settleUntil = clock() + 250;
          syncPortraitStatus();
        };
        // Never make getUserMedia wait for orientation negotiation or let an
        // unresponsive optional constraint prevent camera selection/closing.
        const timer = setTimeout(finish, 1500);
        try { Promise.resolve(state.track.applyConstraints(mode)).then(finish, finish); }
        catch (_) { finish(); }
      };
      const activateCapture = state => {
        activeCapture = state;
        if (state.initialized) return;
        state.initialized = true;
        let capabilities = {};
        try { capabilities = state.track.getCapabilities?.() || {}; } catch (_) {}
        const minimumZoom = capabilities.zoom?.min;
        const hasMinimumZoom = Number.isFinite(minimumZoom) && minimumZoom > 0;
        state.minimumZoom = hasMinimumZoom ? minimumZoom : null;
        const fullField = { ...state.base,
          ...(hasMinimumZoom ? { zoom: { exact: minimumZoom } } : {}) };
        // Snap's own mobile guidance calls for standard LANDSCAPE camera
        // resolutions, letting the device deliver upright portrait buffers.
        // Portrait-shaped/unconventional requests can cause zoomed fallbacks.
        const standard720p = { ...fullField, width: { ideal: 1280 }, height: { ideal: 720 } };
        state.modes = [
          { ...fullField, width: { ideal: 1920 }, height: { ideal: 1080 } },
          fullField
        ];
        // A warmed camera may have been acquired before any Snap UI existed.
        // Clear its original desktop crop once it is actually displayed here.
        if (!state.initiallyNormalized || hasMinimumZoom) applyMode(state, standard720p);
      };
      const observePortraitFrame = (source, width, height) => {
        const state = captures.get(source.srcObject), root = cameraRoot();
        if (!state || displayedCapture(root) !== state || state.track?.readyState !== 'live'
            || !phoneChat() || document.visibilityState === 'hidden') return false;
        activateCapture(state);
        state.observed = true;
        state.sourceWidth = width; state.sourceHeight = height;
        const signature = `${width}x${height}`;
        if (state.frame !== signature) {
          state.frame = signature; state.stableSince = clock(); state.ready = false;
        }
        if (!state.busy && clock() >= state.settleUntil && clock() - state.stableSince >= 200) {
          if (width < height) {
            state.ready = true; state.unavailable = false;
          } else {
            state.ready = false;
            if (ownsCapture(state) && state.nextMode < state.modes.length) applyMode(state, state.modes[state.nextMode++]);
            else state.unavailable = true;
          }
        }
        syncPortraitStatus();
        return state.ready;
      };
      if (typeof devices?.getUserMedia === 'function') {
        const originalCapture = devices.getUserMedia.bind(devices);
        devices.getUserMedia = async function(request) {
          const video = request?.video;
          if (!trustedChat() || !video) return originalCapture(request);
          const snapCamera = phoneChat() && visibleCamera(document.querySelector('.BN1L1')) && typeof video === 'object'
            && (video.width?.ideal === 406 && video.height?.ideal === 720
              || video.aspectRatio?.exact === 9 / 16);
          const base = typeof video === 'object' ? { ...video } : {};
          for (const key of ['width', 'height', 'aspectRatio', 'zoom']) delete base[key];
          if (Array.isArray(base.advanced)) base.advanced = base.advanced.map(item => {
            const next = { ...item };
            for (const key of ['width', 'height', 'aspectRatio', 'zoom']) delete next[key];
            return next;
          });
          const supports = devices.getSupportedConstraints?.() || {};
          if (supports.resizeMode) base.resizeMode = 'none';
          // Register every real video stream, including permission preflights
          // and warm startup. Defer all changes for non-Snap surfaces until
          // this exact stream is displayed in Snapchat's camera.
          const stream = await originalCapture(snapCamera ? { ...request,
            video: { ...base, width: { ideal: 1280 }, height: { ideal: 720 } } } : request);
          const track = stream.getVideoTracks()[0];
          if (track) captures.set(stream, { base, initiallyNormalized: Boolean(snapCamera), initialized: false,
            ready: false, observed: false, unavailable: false, busy: false, revision: 0,
            nextMode: 0, settleUntil: 0, stableSince: clock(), frame: '', track, modes: [] });
          return stream;
        };
      }
      // Fixed geometry flags only, for the existing bounded local diagnostic
      // receipt. Never include camera IDs, labels, pixels or message content.
      window.__vigilSnapchatCameraState = () => {
        const root = cameraRoot(), video = root?.querySelector('#local-video');
        const state = displayedCapture(root), stream = video?.srcObject;
        let actualZoom;
        try { actualZoom = state?.track.getSettings().zoom; } catch (_) {}
        return {
          phase: !root ? 'idle' : !state ? 'untracked' : state.unavailable ? 'unavailable'
            : state.ready && portraitPreview(root) ? 'ready' : 'preparing',
          pipeline: !root ? 'none' : captures.has(stream) ? 'direct' : state ? 'mirror' : 'untracked',
          sourceWidth: state?.sourceWidth || 0, sourceHeight: state?.sourceHeight || 0,
          previewWidth: video?.videoWidth || 0, previewHeight: video?.videoHeight || 0,
          modeAttempts: state?.nextMode || 0, deferred: Boolean(state && !state.initiallyNormalized),
          ...(Number.isFinite(state?.minimumZoom) ? { minimumZoom: state.minimumZoom } : {}),
          ...(Number.isFinite(actualZoom) ? { actualZoom: Math.round(actualZoom * 100) / 100 } : {}),
          trackProcessor: typeof MediaStreamTrackProcessor !== 'undefined',
          trackGenerator: typeof MediaStreamTrackGenerator !== 'undefined'
        };
      };
      let cameraDiagnosticSignature = '', lastCameraDiagnosticAt = -Infinity;
      const publishCameraGeometry = () => {
        const signature = JSON.stringify(window.__vigilSnapchatCameraState());
        if (signature === cameraDiagnosticSignature || clock() - lastCameraDiagnosticAt < 1000) return;
        cameraDiagnosticSignature = signature; lastCameraDiagnosticAt = clock();
        window.__vigilPublishSnapchatRenderState?.();
      };
      let cameraAuditTimer = 0;
      const auditDisplayedCamera = () => {
        cameraAuditTimer = 0;
        const root = cameraRoot();
        if (!root || !phoneChat() || document.visibilityState === 'hidden') return;
        const video = root.querySelector('#local-video');
        if (!video?.srcObject?.active) { syncPortraitStatus(); return; }
        // Camera Kit supplies the raw stream directly. Its frames never pass
        // through the hidden mirror drawImage hook, so observe the EXISTING
        // visible video too. No extra consumer, stream or camera is created.
        if (captures.has(video?.srcObject) && video.readyState >= 2 && video.videoWidth && video.videoHeight)
          observePortraitFrame(video, video.videoWidth, video.videoHeight);
        syncPortraitStatus(); publishCameraGeometry();
        cameraAuditTimer = setTimeout(auditDisplayedCamera, 100);
      };
      const scheduleCameraAudit = () => {
        if (!cameraAuditTimer) auditDisplayedCamera();
      };
      for (const type of ['loadedmetadata', 'loadeddata', 'playing', 'resize', 'emptied'])
        document.addEventListener(type, scheduleCameraAudit, true);
      document.addEventListener('visibilitychange', scheduleCameraAudit);
      window.addEventListener?.('resize', scheduleCameraAudit);
      if (typeof MutationObserver !== 'undefined') new MutationObserver(scheduleCameraAudit).observe(document, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ['class', 'style', 'hidden', 'data-vigil-page-verdict']
      });
      scheduleCameraAudit();
      // Fail an individual shutter gesture closed while frames are negotiated.
      // Keep the camera menu and close button owned by Snapchat and reachable.
      for (const type of ['pointerdown', 'mousedown', 'touchstart', 'click', 'keydown']) {
        document.addEventListener(type, event => {
          const root = cameraRoot(), state = shownCapture(root);
          if (!phoneChat() || !state?.observed || state.ready && portraitPreview(root) || !root) return;
          const shutter = event.target.closest?.('.BN1L1 .ph8Kn');
          const cameraHotkey = type === 'keydown' && [' ', 'Enter'].includes(event.key)
            && (event.target === document.body || event.target === document.documentElement
              || event.target.matches?.('#local-video'));
          if (!shutter && !cameraHotkey) return;
          event.preventDefault(); event.stopImmediatePropagation(); syncPortraitStatus();
        }, { capture: true, passive: false });
      }
      // Retain WebKit's real streams, track methods, device IDs and audio.
      // Snapchat's Safari mirror canvas uses initial track settings, then draws
      // decoded video at natural size. On iOS those sizes can differ or rotate:
      // the resulting clipped canvas is also the source of the outgoing photo.
      if (typeof CanvasRenderingContext2D === 'undefined') return;
      const originalDraw = CanvasRenderingContext2D.prototype.drawImage;
      CanvasRenderingContext2D.prototype.drawImage = function(source, ...args) {
        const canvas = this.canvas;
        let mirror = false;
        if (trustedChat() && matchMedia('(max-width: 600px)').matches
            && source instanceof HTMLVideoElement && canvas instanceof HTMLCanvasElement
            && args.length === 2 && args[0] === -canvas.width && args[1] === 0
            && source.parentElement === document.body && canvas.parentElement === document.body
            && [source, canvas].every(element => element.style.position === 'absolute'
              && element.style.opacity === '0' && element.style.pointerEvents === 'none')) {
          const transform = this.getTransform();
          const track = source.srcObject instanceof MediaStream ? source.srcObject.getVideoTracks()[0] : null;
          // Match only the client's hidden local-camera mirror, never a remote
          // video, visible preview, overlay, classifier sample or ordinary draw.
          mirror = transform.a === -1 && transform.d === 1 && transform.b === 0 && transform.c === 0
            && transform.e === 0 && transform.f === 0 && this.globalAlpha === 1
            && this.globalCompositeOperation === 'source-over' && Boolean(track?.getSettings().deviceId);
        }
        if (!mirror) return originalDraw.call(this, source, ...args);
        const width = source.videoWidth, height = source.videoHeight;
        if (source.readyState < 2 || !width || !height) return;
        const state = captures.get(source.srcObject);
        if (state) mirrorCaptures.set(canvas, state);
        const portraitReady = observePortraitFrame(source, width, height);
        // A normal 9:16 Snap uses the full HEIGHT of an already-portrait camera
        // frame. Trim only its sides (e.g. 25% for 3:4); never cut a narrow
        // portrait out of landscape pixels or enlarge/rotate someone's face.
        const outputWidth = portraitReady ? Math.min(width, Math.round(height * 9 / 16)) : width;
        if (canvas.width !== outputWidth) canvas.width = outputWidth;
        if (canvas.height !== height) canvas.height = height;
        this.setTransform(-1, 0, 0, 1, 0, 0);
        this.clearRect(-outputWidth, 0, outputWidth, height);
        if (!portraitReady) return originalDraw.call(this, source, -width, 0, width, height);
        return originalDraw.call(this, source, (width - outputWidth) / 2, 0, outputWidth, height,
          -outputWidth, 0, outputWidth, height);
      };
    })();
    """#

    private static let documentIdentityBootstrap = #"""
    (() => {
      if (typeof window.__vigilDocumentID === 'string' && window.__vigilDocumentID) return;
      const documentID = (() => {
        try { return crypto.randomUUID(); } catch (_) {}
        return `${Date.now()}-${Math.random().toString(36).slice(2)}`;
      })();
      try {
        Object.defineProperty(window, '__vigilDocumentID', {
          value: documentID,
          writable: false,
          configurable: false
        });
      } catch (_) {
        window.__vigilDocumentID = documentID;
      }
    })();
    """#

    static func contentFilterBootstrap(for unclassifiedMediaPolicy: UnclassifiedMediaPolicy) -> String {
        let unclassifiedMediaCSS = unclassifiedMediaPolicy.concealsUnclassifiedMedia ? #"""
        canvas, object, embed, input[type="image"],
        svg image, svg foreignObject { visibility: hidden !important; }
        [data-vigil-background-verdict="unknown"],
        [data-vigil-background-verdict="sensitive"],
        [data-vigil-background-verdict="none"],
        [data-vigil-background-verdict="unknown"]::before,
        [data-vigil-background-verdict="unknown"]::after,
        [data-vigil-background-verdict="sensitive"]::before,
        [data-vigil-background-verdict="sensitive"]::after,
        [data-vigil-background-verdict="none"]::before,
        [data-vigil-background-verdict="none"]::after {
          background-image: none !important;
        }
        [data-vigil-background-subtree-pending]:not([data-vigil-background-inspecting]),
        [data-vigil-background-subtree-pending] *:not([data-vigil-background-inspecting]),
        [data-vigil-background-subtree-pending]:not([data-vigil-background-inspecting])::before,
        [data-vigil-background-subtree-pending]:not([data-vigil-background-inspecting])::after,
        [data-vigil-background-subtree-pending] *:not([data-vigil-background-inspecting])::before,
        [data-vigil-background-subtree-pending] *:not([data-vigil-background-inspecting])::after {
          background-image: none !important;
        }
        *, *::before, *::after {
          border-image-source: none !important;
          list-style-image: none !important;
        }
        [data-vigil-content-verdict="unknown"],
        [data-vigil-content-verdict="sensitive"] {
          content: normal !important;
        }
        [data-vigil-content-before-verdict="unknown"]::before,
        [data-vigil-content-before-verdict="sensitive"]::before,
        [data-vigil-content-after-verdict="unknown"]::after,
        [data-vigil-content-after-verdict="sensitive"]::after {
          content: none !important;
        }
        html[data-vigil-content-subtree-pending] body *:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-content-subtree-pending]:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-content-subtree-pending] *:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-visual-effect-pending],
        [data-vigil-visual-effect-pending] *:not(img):not(video) {
          content: normal !important;
        }
        html[data-vigil-content-subtree-pending] body *:not([data-vigil-content-inspecting])::before,
        html[data-vigil-content-subtree-pending] body *:not([data-vigil-content-inspecting])::after,
        [data-vigil-content-subtree-pending]:not([data-vigil-content-inspecting])::before,
        [data-vigil-content-subtree-pending]:not([data-vigil-content-inspecting])::after,
        [data-vigil-content-subtree-pending] *:not([data-vigil-content-inspecting])::before,
        [data-vigil-content-subtree-pending] *:not([data-vigil-content-inspecting])::after,
        [data-vigil-visual-effect-pending] *::before,
        [data-vigil-visual-effect-pending] *::after {
          content: none !important;
        }
        [data-vigil-visual-effect-pending],
        [data-vigil-visual-effect-pending] *,
        [data-vigil-visual-effect-pending]::before,
        [data-vigil-visual-effect-pending]::after,
        [data-vigil-visual-effect-pending] *::before,
        [data-vigil-visual-effect-pending] *::after {
          background-image: none !important;
        }
        """# : ""
        let shadowUnclassifiedMediaCSS = unclassifiedMediaPolicy.concealsUnclassifiedMedia ? #"""
        canvas, object, embed, input[type="image"],
        svg image, svg foreignObject { visibility: hidden !important; }
        *:not([data-vigil-background-verdict="safe"]):not([data-vigil-background-inspecting]),
        *:not([data-vigil-background-verdict="safe"]):not([data-vigil-background-inspecting])::before,
        *:not([data-vigil-background-verdict="safe"]):not([data-vigil-background-inspecting])::after {
          background-image: none !important;
        }
        *, *::before, *::after {
          border-image-source: none !important;
          list-style-image: none !important;
        }
        [data-vigil-content-verdict="unknown"],
        [data-vigil-content-verdict="sensitive"] {
          content: normal !important;
        }
        [data-vigil-content-before-verdict="unknown"]::before,
        [data-vigil-content-before-verdict="sensitive"]::before,
        [data-vigil-content-after-verdict="unknown"]::after,
        [data-vigil-content-after-verdict="sensitive"]::after {
          content: none !important;
        }
        :host([data-vigil-content-subtree-pending]) *:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-content-subtree-pending]:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-content-subtree-pending] *:not(img):not(video):not([data-vigil-content-inspecting]),
        [data-vigil-visual-effect-pending],
        [data-vigil-visual-effect-pending] *:not(img):not(video) {
          content: normal !important;
        }
        :host([data-vigil-content-subtree-pending]) *:not([data-vigil-content-inspecting])::before,
        :host([data-vigil-content-subtree-pending]) *:not([data-vigil-content-inspecting])::after,
        [data-vigil-content-subtree-pending]:not([data-vigil-content-inspecting])::before,
        [data-vigil-content-subtree-pending]:not([data-vigil-content-inspecting])::after,
        [data-vigil-content-subtree-pending] *:not([data-vigil-content-inspecting])::before,
        [data-vigil-content-subtree-pending] *:not([data-vigil-content-inspecting])::after,
        [data-vigil-visual-effect-pending] *::before,
        [data-vigil-visual-effect-pending] *::after {
          content: none !important;
        }
        [data-vigil-visual-effect-pending],
        [data-vigil-visual-effect-pending] *,
        [data-vigil-visual-effect-pending]::before,
        [data-vigil-visual-effect-pending]::after,
        [data-vigil-visual-effect-pending] *::before,
        [data-vigil-visual-effect-pending] *::after {
          background-image: none !important;
        }
        """# : ""
        let policy = unclassifiedMediaPolicy.rawValue
        return #"""
    (() => {
      if (window.__vigilContentBootstrapInstalled) return;
      window.__vigilContentBootstrapInstalled = true;
      const documentSafetyCSS = `
        img, video {
          filter: blur(32px) !important;
        }
        DOCUMENT_UNCLASSIFIED_MEDIA_CSS
        [data-vigil-media-verdict="safe"] { filter: none !important; }
        [data-vigil-media-verdict="sensitive"] {
          filter: blur(48px) !important;
          visibility: hidden !important;
        }
        html[data-vigil-page-verdict="sensitive"] body,
        html[data-vigil-page-verdict="unknown"] body {
          visibility: hidden !important;
        }
      `;
      const shadowSafetyCSS = `
        img, video {
          filter: blur(32px) !important;
        }
        SHADOW_UNCLASSIFIED_MEDIA_CSS
        [data-vigil-media-verdict="safe"] { filter: none !important; }
        [data-vigil-media-verdict="sensitive"] {
          filter: blur(48px) !important;
          visibility: hidden !important;
        }
      `;
      const protectedRoots = ROOT_REGISTRY_FACTORY();
      const hostShadowRoots = new WeakMap();
      const safetyStyles = new WeakMap();
      const safetySheets = new WeakMap();
      const safetySheetRoots = new WeakMap();
      const nativeSheetReplaceSync = typeof CSSStyleSheet === 'function'
        ? CSSStyleSheet.prototype.replaceSync
        : null;
      const rootSubscribers = new Set();
      const visualMutationSubscribers = new Set();
      const isShadowRoot = (value) => (
        typeof ShadowRoot === 'function' && value instanceof ShadowRoot
      );
      const markerForRoot = (root) => root === document
        ? document.documentElement
        : isShadowRoot(root) ? root.host : null;
      const markVisualPending = (root) => {
        const marker = markerForRoot(root);
        if (!marker?.dataset) return;
        marker.dataset.vigilBackgroundSubtreePending = 'true';
        marker.dataset.vigilContentSubtreePending = 'true';
      };
      const ensureSafetyStyle = (root, forceSheetReset = false) => {
        const container = root === document
          ? (document.head || document.documentElement)
          : root;
        if (!container?.appendChild) return null;
        if (root !== document
            && typeof nativeSheetReplaceSync === 'function'
            && 'adoptedStyleSheets' in root) {
          let sheet = safetySheets.get(root);
          if (!sheet) {
            sheet = new CSSStyleSheet();
            nativeSheetReplaceSync.call(sheet, shadowSafetyCSS);
            safetySheets.set(root, sheet);
            safetySheetRoots.set(sheet, root);
          } else if (forceSheetReset) {
            nativeSheetReplaceSync.call(sheet, shadowSafetyCSS);
          }
          const currentSheets = root.adoptedStyleSheets || [];
          if (!currentSheets.includes(sheet)) {
            root.adoptedStyleSheets = [...currentSheets, sheet];
          }
          return sheet;
        }
        let style = safetyStyles.get(root);
        if (!style) {
          style = document.createElement('style');
          if (root === document) style.id = 'vigil-content-safety-style';
          else style.dataset.vigilShadowSafetyStyle = 'true';
          safetyStyles.set(root, style);
        }
        const expected = root === document ? documentSafetyCSS : shadowSafetyCSS;
        if (forceSheetReset || style.textContent !== expected) style.textContent = expected;
        if (style.disabled) style.disabled = false;
        if (style.hasAttribute('media')) style.removeAttribute('media');
        if (style.getRootNode() !== root) container.prepend(style);
        if (style.sheet) safetySheetRoots.set(style.sheet, root);
        return style;
      };
      const notifyRoot = (root) => {
        rootSubscribers.forEach((subscriber) => {
          try { subscriber(root); } catch (_) {}
        });
      };
      const discoverOpenRoots = (node) => {
        if (!(node instanceof Element || node instanceof Document || isShadowRoot(node))) return;
        const elements = node instanceof Element
          ? [node, ...node.querySelectorAll('*')]
          : [...node.querySelectorAll('*')];
        elements.forEach((element) => {
          const captured = hostShadowRoots.get(element);
          if (captured) registerShadowRoot(captured);
          else if (element.shadowRoot) registerShadowRoot(element.shadowRoot);
        });
      };
      const protectRoot = (root) => {
        if (protectedRoots.has(root)) return;
        protectedRoots.add(root);
        markVisualPending(root);
        ensureSafetyStyle(root);
        new MutationObserver((records) => {
          if (root === document || safetyStyles.has(root)) ensureSafetyStyle(root);
          records.forEach((record) => {
            record.addedNodes?.forEach(discoverOpenRoots);
          });
        }).observe(root, {
          childList: true,
          subtree: true,
          characterData: true,
          attributes: true
        });
        discoverOpenRoots(root);
      };
      function registerShadowRoot(root) {
        if (!isShadowRoot(root)) return root;
        hostShadowRoots.set(root.host, root);
        if (protectedRoots.has(root)) {
          ensureSafetyStyle(root);
          notifyRoot(root);
          return root;
        }
        protectRoot(root);
        notifyRoot(root);
        return root;
      }
      const signalVisualMutation = (root = null) => {
        const targets = isShadowRoot(root) || root === document
          ? [root]
          : [...protectedRoots];
        targets.forEach((target) => {
          markVisualPending(target);
          ensureSafetyStyle(target);
        });
        visualMutationSubscribers.forEach((subscriber) => {
          try { subscriber(isShadowRoot(root) || root === document ? root : null); } catch (_) {}
        });
      };
      const shadowDOM = Object.freeze({
        forEach(callback) {
          if (typeof callback !== 'function') return;
          protectedRoots.forEach((root) => {
            if (root !== document) callback(root);
          });
        },
        subscribe(callback) {
          if (typeof callback !== 'function') return () => {};
          rootSubscribers.add(callback);
          protectedRoots.forEach((root) => {
            if (root !== document) callback(root);
          });
          return () => rootSubscribers.delete(callback);
        },
        subscribeVisualMutations(callback) {
          if (typeof callback !== 'function') return () => {};
          visualMutationSubscribers.add(callback);
          return () => visualMutationSubscribers.delete(callback);
        },
        ensureSafetyStyle,
        signalVisualMutation
      });
      try {
        Object.defineProperty(window, '__vigilShadowDOM', {
          configurable: false,
          enumerable: false,
          writable: false,
          value: shadowDOM
        });
      } catch (_) {
        window.__vigilShadowDOM = shadowDOM;
      }

      const attachShadowDescriptor = Object.getOwnPropertyDescriptor(
        Element.prototype,
        'attachShadow'
      );
      const nativeAttachShadow = attachShadowDescriptor?.value;
      if (typeof nativeAttachShadow === 'function') {
        try {
          Object.defineProperty(Element.prototype, 'attachShadow', {
            configurable: attachShadowDescriptor.configurable,
            enumerable: attachShadowDescriptor.enumerable,
            writable: attachShadowDescriptor.writable,
            value: function vigilAttachShadow(...argumentsList) {
              return registerShadowRoot(nativeAttachShadow.apply(this, argumentsList));
            }
          });
        } catch (_) {}
      }

      const wrapMethod = (prototype, name, shouldSignal = () => true) => {
        const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
        const native = descriptor?.value;
        if (typeof native !== 'function' || descriptor.configurable === false) return;
        try {
          Object.defineProperty(prototype, name, {
            ...descriptor,
            value: function vigilVisualMutationMethod(...argumentsList) {
              const previousStyle = typeof CSSStyleDeclaration === 'function' && this instanceof CSSStyleDeclaration
                ? this.cssText : null;
              const result = native.apply(this, argumentsList);
              const styleChanged = previousStyle === null || this.cssText !== previousStyle;
              const safetyRoot = safetySheetRoots.get(this);
              if (safetyRoot) ensureSafetyStyle(safetyRoot, true);
              if (styleChanged && shouldSignal(argumentsList)) {
                const root = safetyRoot
                  || (isShadowRoot(this) || this === document ? this : null);
                signalVisualMutation(root);
                result?.then?.(
                  () => signalVisualMutation(root),
                  () => signalVisualMutation(root)
                );
              }
              return result;
            }
          });
        } catch (_) {}
      };
      if (typeof CSSStyleSheet === 'function') {
        ['insertRule', 'deleteRule', 'replace', 'replaceSync'].forEach((name) => {
          wrapMethod(CSSStyleSheet.prototype, name);
        });
        const disabledDescriptor = Object.getOwnPropertyDescriptor(
          CSSStyleSheet.prototype,
          'disabled'
        );
        if (disabledDescriptor?.get && disabledDescriptor?.set && disabledDescriptor.configurable) {
          try {
            Object.defineProperty(CSSStyleSheet.prototype, 'disabled', {
              ...disabledDescriptor,
              set(value) {
                disabledDescriptor.set.call(this, value);
                signalVisualMutation();
              }
            });
          } catch (_) {}
        }
      }
      if (typeof CSSStyleDeclaration === 'function') {
        const relevantStyleProperty = (argumentsList) => {
          const property = String(argumentsList[0] || '').toLowerCase();
          return property.startsWith('--')
            || property.includes('background')
            || property.includes('content')
            || property.includes('image');
        };
        wrapMethod(CSSStyleDeclaration.prototype, 'setProperty', relevantStyleProperty);
        wrapMethod(CSSStyleDeclaration.prototype, 'removeProperty', relevantStyleProperty);
        ['background', 'backgroundImage', 'content', 'borderImageSource', 'listStyleImage']
          .forEach((name) => {
            let owner = CSSStyleDeclaration.prototype;
            let descriptor = null;
            while (owner && !descriptor) {
              descriptor = Object.getOwnPropertyDescriptor(owner, name);
              owner = Object.getPrototypeOf(owner);
            }
            if (!descriptor?.get || !descriptor?.set || descriptor.configurable === false) return;
            try {
              Object.defineProperty(CSSStyleDeclaration.prototype, name, {
                ...descriptor,
                get() {
                  return descriptor.get.call(this);
                },
                set(value) {
                  const previousStyle = this.cssText;
                  descriptor.set.call(this, value);
                  if (this.cssText !== previousStyle) signalVisualMutation();
                }
              });
            } catch (_) {}
          });
      }
      const patchAdoptedStyleSheets = (prototype) => {
        if (!prototype) return;
        let owner = prototype;
        let descriptor = null;
        while (owner && !descriptor) {
          descriptor = Object.getOwnPropertyDescriptor(owner, 'adoptedStyleSheets');
          owner = Object.getPrototypeOf(owner);
        }
        if (!descriptor?.get || !descriptor?.set || descriptor.configurable === false) return;
        try {
          Object.defineProperty(prototype, 'adoptedStyleSheets', {
            configurable: descriptor.configurable,
            enumerable: descriptor.enumerable,
            get() {
              return descriptor.get.call(this);
            },
            set(value) {
              const required = safetySheets.get(this);
              const requested = Array.from(value || []);
              descriptor.set.call(
                this,
                required && !requested.includes(required) ? [...requested, required] : requested
              );
              if (isShadowRoot(this)) registerShadowRoot(this);
              signalVisualMutation(isShadowRoot(this) || this === document ? this : null);
            }
          });
        } catch (_) {}
      };
      patchAdoptedStyleSheets(Document.prototype);
      if (typeof ShadowRoot === 'function') patchAdoptedStyleSheets(ShadowRoot.prototype);

      protectRoot(document);
      document.documentElement.dataset.vigilUnclassifiedMediaPolicy = 'UNCLASSIFIED_MEDIA_POLICY';
      document.documentElement.dataset.vigilPageVerdict = 'unknown';
    })();
    """#
            .replacingOccurrences(of: "DOCUMENT_UNCLASSIFIED_MEDIA_CSS", with: unclassifiedMediaCSS)
            .replacingOccurrences(of: "SHADOW_UNCLASSIFIED_MEDIA_CSS", with: shadowUnclassifiedMediaCSS)
            .replacingOccurrences(of: "UNCLASSIFIED_MEDIA_POLICY", with: policy)
            .replacingOccurrences(of: "ROOT_REGISTRY_FACTORY", with: rootRegistryFactory)
    }

    static func earlyMediaGate(
        audioEnabled: Bool,
        preferAudibleVideo: Bool = false
    ) -> String {
        let preference = audioEnabled ? "true" : "false"
        let audibleVideoPreference = preferAudibleVideo ? "true" : "false"
        return #"""
    (() => {
      const configuredAudioPreference = AUDIO_PREFERENCE;
      const preferAudibleVideo = PREFER_AUDIBLE_VIDEO;
      if (window.__vigilEarlyMediaGate) {
        window.__vigilEarlyMediaGate.setAudioPreference(configuredAudioPreference);
        return;
      }

      const mediaPrototype = window.HTMLMediaElement?.prototype;
      if (!mediaPrototype) return;
      const nativePlay = mediaPrototype.play;
      const nativePause = mediaPrototype.pause;
      const findProperty = (name) => {
        let owner = mediaPrototype;
        while (owner) {
          const descriptor = Object.getOwnPropertyDescriptor(owner, name);
          if (descriptor) return descriptor;
          owner = Object.getPrototypeOf(owner);
        }
        return null;
      };
      const mutedProperty = findProperty('muted');
      const defaultMutedProperty = findProperty('defaultMuted');
      const states = new WeakMap();
      const mediaRoots = ROOT_REGISTRY_FACTORY();
      const audioContextStates = new WeakMap();
      const audioContexts = new Set();
      const audioContextPrototypeMethods = new WeakMap();
      const audioContextWrappers = new Map();
      let audioPreferred = configuredAudioPreference;
      let audibleVideoSessionRequested = false;
      let eligibilityResolver = null;
      let audioContextEligibilityResolver = null;

      const readProperty = (media, descriptor, fallback) => {
        try {
          return descriptor?.get ? Boolean(descriptor.get.call(media)) : Boolean(fallback());
        } catch (_) {
          return Boolean(fallback());
        }
      };
      const writeProperty = (media, descriptor, value, fallback) => {
        try {
          if (descriptor?.set) descriptor.set.call(media, Boolean(value));
          else fallback(Boolean(value));
        } catch (_) {}
      };
      const stateFor = (media) => {
        let state = states.get(media);
        if (state) return state;
        state = {
          allowed: false,
          resumeWhenSafe: false,
          settingMute: false,
          mutedExplicitlySet: false,
          userMuteIntent: false,
          desiredMuted: readProperty(media, mutedProperty, () => media.hasAttribute('muted')),
          desiredDefaultMuted: readProperty(
            media,
            defaultMutedProperty,
            () => media.hasAttribute('muted')
          )
        };
        states.set(media, state);
        return state;
      };
      const desiredRuntimeMute = (media, state) => {
        if (preferAudibleVideo && media instanceof HTMLVideoElement
            && audibleVideoSessionRequested && !state.userMuteIntent) return false;
        return state.mutedExplicitlySet ? state.desiredMuted : state.desiredDefaultMuted;
      };
      const setPhysicalMute = (media, state, muted) => {
        state.settingMute = true;
        try {
          if (readProperty(media, mutedProperty, () => media.hasAttribute('muted'))
              !== Boolean(muted)) {
            writeProperty(media, mutedProperty, muted, (value) => {
              try { media.muted = value; } catch (_) {}
            });
          }
        } finally {
          state.settingMute = false;
        }
      };
      const hold = (media, rememberIntent = false, discardIntent = false) => {
        if (!(media instanceof HTMLMediaElement)) return;
        const state = stateFor(media);
        state.allowed = false;
        if (discardIntent) {
          state.resumeWhenSafe = false;
          delete media.dataset.vigilPlaybackRequested;
        } else if (rememberIntent || media.autoplay || !media.paused) {
          state.resumeWhenSafe = true;
          media.dataset.vigilPlaybackRequested = 'true';
        }
        setPhysicalMute(media, state, true);
        if (!media.paused) {
          try { nativePause.call(media); } catch (_) {}
        }
        refreshAudioContexts();
      };
      const allow = (media, resumeRememberedIntent = true) => {
        if (!(media instanceof HTMLMediaElement)) return;
        const state = stateFor(media);
        state.allowed = true;
        setPhysicalMute(
          media,
          state,
          audioPreferred ? desiredRuntimeMute(media, state) : true
        );
        const shouldResume = resumeRememberedIntent
          && state.resumeWhenSafe
          && document.visibilityState !== 'hidden';
        state.resumeWhenSafe = false;
        delete media.dataset.vigilPlaybackRequested;
        if (shouldResume) {
          try {
            const result = nativePlay.call(media);
            result?.catch?.(() => {});
          } catch (_) {}
        }
        refreshAudioContexts();
      };
      const isEligible = (media) => {
        try { return Boolean(eligibilityResolver?.(media)); } catch (_) { return false; }
      };
      const audioContextMayRun = (context, state) => {
        if (!audioPreferred || document.visibilityState === 'hidden') return false;
        try {
          if (!audioContextEligibilityResolver?.(context)) return false;
        } catch (_) {
          return false;
        }
        for (const media of state.mediaElements) {
          if (!isEligible(media)) return false;
        }
        return true;
      };
      const suspendAudioContext = (
        context,
        rememberIntent = false,
        discardIntent = false
      ) => {
        const state = audioContextStates.get(context);
        if (!state) return false;
        if (discardIntent) state.resumeWhenSafe = false;
        else if (rememberIntent) state.resumeWhenSafe = true;
        if (context.state === 'closed') {
          audioContexts.delete(context);
          return true;
        }
        if (context.state !== 'suspended' && !state.suspendRequested) {
          state.suspendRequested = true;
          try {
            const result = state.nativeSuspend.call(context);
            const finishSuspension = () => {
              state.suspendRequested = false;
              if (context.state === 'running' && !audioContextMayRun(context, state)) {
                suspendAudioContext(context);
              } else resumeAudioContextIfAllowed(context);
            };
            Promise.resolve(result).then(finishSuspension, finishSuspension);
          } catch (_) {
            state.suspendRequested = false;
          }
        }
        return true;
      };
      const resumeAudioContextIfAllowed = (context) => {
        const state = audioContextStates.get(context);
        if (!state || context.state === 'closed') {
          audioContexts.delete(context);
          return false;
        }
        if (!audioContextMayRun(context, state)) {
          suspendAudioContext(
            context,
            context.state === 'running' && !state.suspendRequested
          );
          return false;
        }
        if (!state.resumeWhenSafe || context.state === 'running') return true;
        // A prior site resume request (or a context constructed during an
        // active browser gesture) is required. This never creates a context or
        // grants WebKit a playback activation that the page did not earn.
        state.resumeWhenSafe = false;
        try {
          const result = state.nativeResume.call(context);
          result?.catch?.(() => {});
        } catch (_) {}
        return true;
      };
      const refreshAudioContexts = () => {
        audioContexts.forEach((context) => {
          resumeAudioContextIfAllowed(context);
        });
      };
      const suspendAllAudioContexts = (
        discardIntent = false,
        rememberRunning = !discardIntent
      ) => {
        audioContexts.forEach((context) => {
          suspendAudioContext(
            context,
            rememberRunning && context.state === 'running',
            discardIntent
          );
        });
      };
      const registerAudioContext = (context, methods) => {
        let state = audioContextStates.get(context);
        if (state) return state;
        state = {
          nativeResume: methods.resume,
          nativeSuspend: methods.suspend,
          nativeClose: methods.close,
          mediaElements: new Set(),
          suspendRequested: false,
          // Construction alone is not permission to replay later. Preserve an
          // initially-running context only when WebKit reports active user
          // activation at construction time.
          resumeWhenSafe: context.state === 'running'
            && Boolean(navigator.userActivation?.isActive)
        };
        audioContextStates.set(context, state);
        audioContexts.add(context);
        try {
          context.addEventListener('statechange', () => {
            if (context.state === 'closed') {
              audioContexts.delete(context);
            } else if (context.state === 'running' && !audioContextMayRun(context, state)) {
              suspendAudioContext(
                context,
                state.resumeWhenSafe && !state.suspendRequested
              );
            }
          });
        } catch (_) {}
        if (!audioContextMayRun(context, state)) suspendAudioContext(context);
        return state;
      };
      const patchAudioContextPrototype = (prototype) => {
        if (!prototype) return null;
        const existing = audioContextPrototypeMethods.get(prototype);
        if (existing) return existing;
        const resumeDescriptor = Object.getOwnPropertyDescriptor(prototype, 'resume');
        const suspendDescriptor = Object.getOwnPropertyDescriptor(prototype, 'suspend');
        const closeDescriptor = Object.getOwnPropertyDescriptor(prototype, 'close');
        const mediaSourceDescriptor = Object.getOwnPropertyDescriptor(
          prototype,
          'createMediaElementSource'
        );
        const methods = {
          resume: resumeDescriptor?.value || prototype.resume,
          suspend: suspendDescriptor?.value || prototype.suspend,
          close: closeDescriptor?.value || prototype.close,
          createMediaElementSource: mediaSourceDescriptor?.value
            || prototype.createMediaElementSource
        };
        if (typeof methods.resume !== 'function' || typeof methods.suspend !== 'function') {
          return null;
        }
        audioContextPrototypeMethods.set(prototype, methods);
        try {
          Object.defineProperty(prototype, 'resume', {
            configurable: resumeDescriptor?.configurable ?? true,
            enumerable: resumeDescriptor?.enumerable ?? false,
            writable: resumeDescriptor?.writable ?? true,
            value: function vigilGuardedAudioContextResume(...argumentsList) {
              const state = registerAudioContext(this, methods);
              state.resumeWhenSafe = true;
              if (!audioContextMayRun(this, state)) {
                suspendAudioContext(this);
                return Promise.resolve();
              }
              state.resumeWhenSafe = false;
              return methods.resume.apply(this, argumentsList);
            }
          });
        } catch (_) {}
        try {
          Object.defineProperty(prototype, 'suspend', {
            configurable: suspendDescriptor?.configurable ?? true,
            enumerable: suspendDescriptor?.enumerable ?? false,
            writable: suspendDescriptor?.writable ?? true,
            value: function vigilGuardedAudioContextSuspend(...argumentsList) {
              const state = registerAudioContext(this, methods);
              state.resumeWhenSafe = false;
              return methods.suspend.apply(this, argumentsList);
            }
          });
        } catch (_) {}
        if (typeof methods.close === 'function') {
          try {
            Object.defineProperty(prototype, 'close', {
              configurable: closeDescriptor?.configurable ?? true,
              enumerable: closeDescriptor?.enumerable ?? false,
              writable: closeDescriptor?.writable ?? true,
              value: function vigilGuardedAudioContextClose(...argumentsList) {
                const state = registerAudioContext(this, methods);
                state.resumeWhenSafe = false;
                const result = methods.close.apply(this, argumentsList);
                Promise.resolve(result).then(
                  () => audioContexts.delete(this),
                  () => {
                    if (this.state === 'closed') audioContexts.delete(this);
                  }
                );
                return result;
              }
            });
          } catch (_) {}
        }
        if (typeof methods.createMediaElementSource === 'function') {
          try {
            Object.defineProperty(prototype, 'createMediaElementSource', {
              configurable: mediaSourceDescriptor?.configurable ?? true,
              enumerable: mediaSourceDescriptor?.enumerable ?? false,
              writable: mediaSourceDescriptor?.writable ?? true,
              value: function vigilGuardedCreateMediaElementSource(
                media,
                ...argumentsList
              ) {
                const result = methods.createMediaElementSource.call(
                  this,
                  media,
                  ...argumentsList
                );
                const state = registerAudioContext(this, methods);
                if (media instanceof HTMLMediaElement) state.mediaElements.add(media);
                resumeAudioContextIfAllowed(this);
                return result;
              }
            });
          } catch (_) {}
        }
        return methods;
      };
      const installAudioContextConstructor = (name) => {
        const NativeAudioContext = window[name];
        if (typeof NativeAudioContext !== 'function') return;
        let GuardedAudioContext = audioContextWrappers.get(NativeAudioContext);
        if (!GuardedAudioContext) {
          const methods = patchAudioContextPrototype(NativeAudioContext.prototype);
          if (!methods) return;
          GuardedAudioContext = new Proxy(NativeAudioContext, {
            construct(target, argumentsList, newTarget) {
              const context = Reflect.construct(target, argumentsList, newTarget);
              registerAudioContext(context, methods);
              return context;
            }
          });
          audioContextWrappers.set(NativeAudioContext, GuardedAudioContext);
          const constructorDescriptor = Object.getOwnPropertyDescriptor(
            NativeAudioContext.prototype,
            'constructor'
          );
          if (constructorDescriptor?.configurable !== false) {
            try {
              Object.defineProperty(NativeAudioContext.prototype, 'constructor', {
                configurable: constructorDescriptor?.configurable ?? true,
                enumerable: constructorDescriptor?.enumerable ?? false,
                writable: constructorDescriptor?.writable ?? true,
                value: GuardedAudioContext
              });
            } catch (_) {}
          }
        }
        const descriptor = Object.getOwnPropertyDescriptor(window, name);
        try {
          Object.defineProperty(window, name, {
            configurable: descriptor?.configurable ?? true,
            enumerable: descriptor?.enumerable ?? false,
            writable: descriptor?.writable ?? true,
            value: GuardedAudioContext
          });
        } catch (_) {
          try { window[name] = GuardedAudioContext; } catch (_) {}
        }
      };
      const applyAudioPreference = (media, enabled) => {
        if (!(media instanceof HTMLMediaElement)) return false;
        audioPreferred = Boolean(enabled);
        const state = stateFor(media);
        if (state.allowed) {
          setPhysicalMute(
            media,
            state,
            audioPreferred ? desiredRuntimeMute(media, state) : true
          );
        } else {
          setPhysicalMute(media, state, true);
        }
        return true;
      };
      const requestAudiblePlayback = (media) => {
        if (!preferAudibleVideo || !audioPreferred
            || !(media instanceof HTMLVideoElement)) return false;
        const state = stateFor(media);
        if (state.userMuteIntent) return false;
        audibleVideoSessionRequested = true;
        state.mutedExplicitlySet = true;
        state.desiredMuted = false;
        if (state.allowed) setPhysicalMute(media, state, false);
        return true;
      };
      const setAudioPreference = (enabled) => {
        audioPreferred = Boolean(enabled);
        mediaRoots.forEach((root) => {
          root.querySelectorAll?.('video, audio').forEach((media) => {
            applyAudioPreference(media, audioPreferred);
          });
        });
        if (audioPreferred) refreshAudioContexts();
        else suspendAllAudioContexts(false, true);
      };
      const scan = (root) => {
        if (!(root instanceof Element
            || root instanceof Document
            || (typeof ShadowRoot === 'function' && root instanceof ShadowRoot))) return;
        const mediaElements = root instanceof HTMLMediaElement
          ? [root]
          : [...root.querySelectorAll('video, audio')];
        mediaElements.forEach((media) => {
          // React can move an existing call player when its layout changes.
          // Preserve its grant only while the live policy/source still agrees;
          // pausing every insertion produces audible gaps in remote speech.
          if (stateFor(media).allowed && isEligible(media)) return;
          hold(media, media.autoplay || !media.paused);
        });
      };
      const observeMediaRoot = (root) => {
        if (!root?.addEventListener || mediaRoots.has(root)) return;
        mediaRoots.add(root);
        ['play', 'playing'].forEach((eventName) => {
          root.addEventListener(eventName, (event) => {
            if (!(event.target instanceof HTMLMediaElement)) return;
            if (!isEligible(event.target)) hold(event.target, true);
          }, true);
        });
        root.addEventListener('volumechange', (event) => {
          if (!(event.target instanceof HTMLMediaElement)) return;
          const state = stateFor(event.target);
          if (!state.allowed) setPhysicalMute(event.target, state, true);
        }, true);
        new MutationObserver((records) => {
          records.forEach((record) => {
            if (record.type === 'attributes' && record.target instanceof HTMLMediaElement) {
              const state = stateFor(record.target);
              if (record.attributeName === 'muted') {
                state.desiredDefaultMuted = record.target.hasAttribute('muted');
              }
              if (!state.allowed) hold(record.target, record.target.autoplay || !record.target.paused);
            }
            record.addedNodes?.forEach((node) => scan(node));
          });
        }).observe(root, {
          childList: true,
          subtree: true,
          attributes: true,
          attributeFilter: ['autoplay', 'muted', 'src']
        });
        scan(root);
      };

      const playDescriptor = Object.getOwnPropertyDescriptor(mediaPrototype, 'play');
      try {
        Object.defineProperty(mediaPrototype, 'play', {
          configurable: playDescriptor?.configurable ?? true,
          enumerable: playDescriptor?.enumerable ?? false,
          writable: playDescriptor?.writable ?? true,
          value: function vigilGuardedPlay(...argumentsList) {
            const state = stateFor(this);
            if (navigator.userActivation?.isActive) requestAudiblePlayback(this);
            // A reused player can receive its next source and call play() in
            // the same task, before the source observer revokes the old grant.
            // Recheck the current fingerprint before invoking native play;
            // otherwise the subsequent inspection pause rejects that pending
            // promise with AbortError and Snapchat discards the whole player.
            if (!isEligible(this)) {
              this.dataset.vigilPlaybackRequested = 'true';
              this.dispatchEvent(new CustomEvent('__vigilPlaybackInspectionRequested'));
              hold(this, true);
              return Promise.resolve();
            }
            if (!state.allowed) allow(this, false);
            applyAudioPreference(this, audioPreferred);
            return nativePlay.apply(this, argumentsList);
          }
        });
      } catch (_) {
        // Capture listeners and the document observer remain as a fail-closed
        // fallback on engines that do not permit patching this prototype.
      }

      const installMutedGuard = () => {
        const descriptor = mutedProperty;
        if (!descriptor?.get || !descriptor?.set || descriptor.configurable === false) return;
        try {
          Object.defineProperty(mediaPrototype, 'muted', {
            configurable: descriptor.configurable,
            enumerable: descriptor.enumerable,
            get: function vigilGuardedMuteGetter() {
              return descriptor.get.call(this);
            },
            set: function vigilGuardedMuteSetter(value) {
              const state = stateFor(this);
              if (state.settingMute) {
                descriptor.set.call(this, Boolean(value));
                return;
              }
              state.mutedExplicitlySet = true;
              state.desiredMuted = Boolean(value);
              if (preferAudibleVideo && this instanceof HTMLVideoElement
                  && state.allowed && navigator.userActivation?.isActive) {
                state.userMuteIntent = Boolean(value);
                audibleVideoSessionRequested = !Boolean(value);
              }
              descriptor.set.call(
                this,
                state.allowed && audioPreferred ? desiredRuntimeMute(this, state) : true
              );
            }
          });
        } catch (_) {}
      };
      const installDefaultMutedRecorder = () => {
        const descriptor = defaultMutedProperty;
        if (!descriptor?.get || !descriptor?.set || descriptor.configurable === false) return;
        try {
          Object.defineProperty(mediaPrototype, 'defaultMuted', {
            configurable: descriptor.configurable,
            enumerable: descriptor.enumerable,
            get: function vigilDefaultMutedGetter() {
              return descriptor.get.call(this);
            },
            set: function vigilDefaultMutedSetter(value) {
              const state = stateFor(this);
              state.desiredDefaultMuted = Boolean(value);
              descriptor.set.call(this, Boolean(value));
            }
          });
        } catch (_) {}
      };
      installMutedGuard();
      installDefaultMutedRecorder();
      installAudioContextConstructor('AudioContext');
      installAudioContextConstructor('webkitAudioContext');

      window.__vigilEarlyMediaGate = {
        hold,
        allow,
        applyAudioPreference,
        requestAudiblePlayback,
        setAudioPreference,
        refreshAudioContexts,
        suspendAudioContexts(discardIntent = false) {
          suspendAllAudioContexts(Boolean(discardIntent), !discardIntent);
        },
        setAudioContextEligibilityResolver(resolver) {
          audioContextEligibilityResolver = typeof resolver === 'function' ? resolver : null;
          refreshAudioContexts();
        },
        setEligibilityResolver(resolver) {
          eligibilityResolver = typeof resolver === 'function' ? resolver : null;
          refreshAudioContexts();
        },
        isHeld(media) {
          return media instanceof HTMLMediaElement && !stateFor(media).allowed;
        },
        isAudioContextHeld(context) {
          const state = audioContextStates.get(context);
          return Boolean(state)
            && context.state !== 'closed'
            && (context.state !== 'running' || !audioContextMayRun(context, state));
        },
        hasAudioContextResumeIntent(context) {
          return Boolean(audioContextStates.get(context)?.resumeWhenSafe);
        },
        get audioPreferred() {
          return audioPreferred;
        }
      };

      observeMediaRoot(document);
      window.__vigilShadowDOM?.subscribe(observeMediaRoot);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden') suspendAllAudioContexts(true, false);
        else refreshAudioContexts();
      });
      addEventListener('pagehide', () => suspendAllAudioContexts(true, false));
    })();
    """#
            .replacingOccurrences(of: "AUDIO_PREFERENCE", with: preference)
            .replacingOccurrences(of: "PREFER_AUDIBLE_VIDEO", with: audibleVideoPreference)
            .replacingOccurrences(of: "ROOT_REGISTRY_FACTORY", with: rootRegistryFactory)
    }

    static func script(
        for service: SocialService,
        audioEnabled: Bool,
        contentSafetyEnabled: Bool = true,
        informationalAccounts: [String] = []
    ) -> String {
        authenticationDocumentGuard(for: service, body:
            (contentSafetyEnabled
                ? frameSafetyScript(audioEnabled: audioEnabled, service: service)
                : instagramStableCompatibilityScript(audioEnabled: audioEnabled))
            + frameRoutePolicyGuard(for: service)
            + controlsScript(for: service, informationalAccounts: informationalAccounts)
        )
    }

    static func mainFrameInstallationProbe(for service: SocialService) -> String {
        switch service {
        case .instagram:
            #"Boolean(window.__vigilInstagramCompatibilityInstalled && window.__vigilPolicyProbeInstalled && window.__vigilInstagramInstalled)"#
        case .youtube:
            #"Boolean(window.__vigilCommonInstalled && window.__vigilPolicyProbeInstalled && window.__vigilYouTubeInstalled)"#
        case .linkedin:
            #"Boolean(window.__vigilCommonInstalled && window.__vigilPolicyProbeInstalled && window.__vigilLinkedInInstalled)"#
        case .snapchat:
            #"Boolean(window.__vigilEarlyMediaGate && window.__vigilCommonInstalled && window.__vigilPolicyProbeInstalled && window.__vigilSnapchatInstalled)"#
        case .facebook, .x, .tiktok, .reddit:
            "Boolean(window.__vigilCommonInstalled && window.__vigilPolicyProbeInstalled && window.__vigilExpandedMediaChildLockInstalled && \(service == .reddit ? "window.__vigilRedditChildLockInstalled && " : "")window.\(service.focusedRoutePolicy!.installationFlag))"
        }
    }

    private static func authenticationDocumentGuard(for service: SocialService, body: String) -> String {
        if let policy = service.focusedRoutePolicy {
            return #"""
            (() => {
              const policy = FOCUSED_POLICY_FACTORY(FOCUSED_POLICY_CONFIGURATION);
              if (!policy) return;
              let url;
              try { url = new URL(location.href); } catch (_) { return; }
              const captchaFrame = window.top !== window && url.protocol === 'https:'
                && (!url.port || url.port === '443') && !url.username && !url.password
                && ['www.google.com', 'recaptcha.google.com', 'www.recaptcha.net'].includes(url.hostname)
                && ['/recaptcha/api2/anchor', '/recaptcha/api2/bframe',
                    '/recaptcha/enterprise/anchor', '/recaptcha/enterprise/bframe'].includes(url.pathname);
              if (captchaFrame) return;
              if (policy.route(location.href) === 'authentication') {
                // A same-document sign-in completion must reload into the
                // document-start media and route protections before content.
                if (window.__vigilFocusedAuthenticationWatchdog) return;
                window.__vigilFocusedAuthenticationWatchdog = true;
                const style = document.createElement('style');
                style.textContent = 'html[data-vigil-focused-auth-transition] body { visibility: hidden !important; }';
                document.documentElement.appendChild(style);
                const completed = () => {
                  if (policy.route(location.href) === 'authentication') return false;
                  document.documentElement.setAttribute('data-vigil-focused-auth-transition', 'true');
                  location.reload();
                  return true;
                };
                const timer = setInterval(() => { if (completed()) clearInterval(timer); }, 100);
                for (const method of ['pushState', 'replaceState']) {
                  const original = history[method];
                  history[method] = function(...args) {
                    const result = original.apply(this, args);
                    if (completed()) clearInterval(timer);
                    return result;
                  };
                }
                addEventListener('popstate', () => { if (completed()) clearInterval(timer); }, true);
                addEventListener('pagehide', () => clearInterval(timer), { once: true });
                return;
              }
              GUARDED_BODY
            })();
            """#
                .replacingOccurrences(of: "FOCUSED_POLICY_FACTORY", with: focusedSocialPolicyFactory)
                .replacingOccurrences(of: "FOCUSED_POLICY_CONFIGURATION", with: policy.javascriptConfiguration)
                .replacingOccurrences(of: "GUARDED_BODY", with: body)
        }
        if service == .linkedin {
            return #"""
            (() => {
              const url = new URL(location.href);
              const secureDocument = url.protocol === 'https:' && (!url.port || url.port === '443')
                && !url.username && !url.password;
              // Native navigation confines these frames to LinkedIn auth pages.
              // Keep challenge DOM, images, audio, and browser APIs untouched.
              const captchaFrame = window.top !== window && secureDocument
                && ['www.google.com', 'recaptcha.google.com', 'www.recaptcha.net'].includes(url.hostname.toLowerCase())
                && ['/recaptcha/api2/anchor', '/recaptcha/api2/bframe',
                    '/recaptcha/enterprise/anchor', '/recaptcha/enterprise/bframe'].includes(url.pathname);
              if (captchaFrame) return;
              const isAuthentication = () => {
                const url = new URL(location.href);
                return url.protocol === 'https:' && (!url.port || url.port === '443')
                  && !url.username && !url.password
                  && ['linkedin.com', 'www.linkedin.com'].includes(url.hostname.toLowerCase())
                  && /^\/(login|uas|checkpoint|signup|start|authwall|passwordreset)(\/|$)/i.test(url.pathname);
              };
              if (isAuthentication()) {
                // A same-document login completion also needs a fresh protected
                // document, just like Instagram's authentication transition.
                if (window.__vigilLinkedInAuthenticationWatchdog) return;
                window.__vigilLinkedInAuthenticationWatchdog = true;
                const timer = setInterval(() => {
                  if (isAuthentication()) return;
                  clearInterval(timer);
                  location.reload();
                }, 250);
                addEventListener('pagehide', () => clearInterval(timer), { once: true });
                return;
              }
              GUARDED_BODY
            })();
            """#.replacingOccurrences(of: "GUARDED_BODY", with: body)
        }
        if service == .snapchat {
            return #"""
            (() => {
              let url;
              try { url = new URL(location.href); } catch (_) { return; }
              // Match SocialService.usesUnmodifiedAuthenticationDocument: Snap's
              // login and security challenges must retain their original DOM
              // and browser environment. Chat gets the full guard on navigation.
              const host = url.hostname.toLowerCase();
              const captchaFrame = window.top !== window
                && !url.username && !url.password
                && ['www.google.com', 'recaptcha.google.com', 'www.recaptcha.net'].includes(host)
                && ['/recaptcha/api2/anchor', '/recaptcha/api2/bframe',
                    '/recaptcha/enterprise/anchor', '/recaptcha/enterprise/bframe'].includes(url.pathname);
              if (url.protocol === 'https:'
                  && (!url.port || url.port === '443')
                  && (host === 'accounts.snapchat.com' || captchaFrame)) return;
              GUARDED_BODY
            })();
            """#.replacingOccurrences(of: "GUARDED_BODY", with: body)
        }
        if service == .youtube {
            return #"""
            (() => {
              let url;
              try { url = new URL(location.href); } catch (_) { return; }
              const host = url.hostname.toLowerCase();
              const defaultHTTPSPort = !url.port || url.port === '443';
              const youtubeAuthenticationFrame = host === 'accounts.youtube.com'
                && [
                  '/accounts/SetSID', '/accounts/SetSID/',
                  '/accounts/CheckConnection', '/accounts/CheckConnection/',
                  '/RotateCookiesPage', '/RotateCookiesPage/'
                ].includes(url.pathname);
              // Keep Google's sign-in, YouTube consent, and the exact
              // first-party auth/session frames completely outside Vigil's
              // DOM, media, route-policy, and player gesture scripts.
              if (url.protocol === 'https:'
                  && defaultHTTPSPort
                  && (host === 'accounts.google.com'
                    || host === 'consent.youtube.com'
                    || youtubeAuthenticationFrame)) return;
              GUARDED_BODY
            })();
            """#.replacingOccurrences(of: "GUARDED_BODY", with: body)
        }
        guard service == .instagram else { return body }
        return #"""
        (() => {
          const vigilAuthenticationPath = (candidate) => {
            let url;
            try { url = new URL(candidate, location.href); } catch (_) { return false; }
            if (url.protocol !== 'https:') return false;
            const host = url.hostname.toLowerCase();
            if (host === 'facebook.com' || host.endsWith('.facebook.com')) return true;
            if (!(host === 'instagram.com' || host.endsWith('.instagram.com'))) return false;
            const path = url.pathname.toLowerCase().replace(/\/+$/, '') || '/';
            return [
              '/accounts/login', '/accounts/emailsignup', '/accounts/signup',
              '/accounts/password', '/accounts/account_recovery', '/accounts/onetap',
              '/accounts/confirm', '/accounts/challenge', '/accounts/two_factor',
              '/accounts/verification', '/challenge', '/checkpoint', '/two_factor',
              '/accounts/suspended', '/accounts/disabled'
            ].some((prefix) => path === prefix || path.startsWith(`${prefix}/`));
          };
          if (vigilAuthenticationPath(location.href)) {
            // Keep Meta's authentication and security-check environment pristine.
            // If it completes with a same-document route change, reload once so the
            // protected document-start policy is present before feed content renders.
            if (window.__vigilAuthenticationTransitionWatchdogInstalled) return;
            window.__vigilAuthenticationTransitionWatchdogInstalled = true;
            const timer = setInterval(() => {
              if (vigilAuthenticationPath(location.href)) return;
              clearInterval(timer);
              location.reload();
            }, 250);
            addEventListener('pagehide', () => clearInterval(timer), { once: true });
            return;
          }
          GUARDED_BODY
        })();
        """#.replacingOccurrences(of: "GUARDED_BODY", with: body)
    }

    static func frameSafetyScript(audioEnabled: Bool, service: SocialService? = nil) -> String {
        // Document-start compatibility can fail before installing the gate.
        // Common inspection must capture a real gate before it can pause an
        // unclassified video; otherwise that pause rejects Snapchat's native
        // play promise and the site immediately removes the received Snap.
        earlyMediaGate(audioEnabled: audioEnabled) + common(audioEnabled: audioEnabled, service: service)
    }

    static func installedFrameSafetyScript(
        for service: SocialService,
        audioEnabled: Bool,
        contentSafetyEnabled: Bool = true
    ) -> String {
        authenticationDocumentGuard(
            for: service,
            body: contentSafetyEnabled
                ? frameSafetyScript(audioEnabled: audioEnabled, service: service)
                : instagramStableCompatibilityScript(audioEnabled: audioEnabled)
        )
    }

    static func controlsScript(for service: SocialService, informationalAccounts: [String] = []) -> String {
        let accounts = informationalAccounts.compactMap(InstagramInformationalAccounts.normalizedUsername)
        let encoded = (try? JSONEncoder().encode(accounts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return (service == .instagram ? instagramReferenceSearchGuard + instagramSingleReelGuard : "")
            + (service == .snapchat ? snapchatCameraBootstrap + snapchatCallBootstrap : "") + lockdownProbe(service) + serviceScript(service)
            .replacingOccurrences(of: "/* VIGIL_INFORMATIONAL_ACCOUNTS */ []", with: encoded)
    }

    static func installedControlsScript(for service: SocialService, informationalAccounts: [String] = []) -> String {
        authenticationDocumentGuard(for: service, body: controlsScript(for: service, informationalAccounts: informationalAccounts))
    }

    static func frameRoutePolicyGuard(for service: SocialService) -> String {
        if service.focusedRoutePolicy != nil {
            // Expanded adapters use the exact native allowlist for every frame,
            // including unknown SPA destinations. They have no temporary unlock.
            return expandedServiceScript(for: service)
        }
        let allowedHosts: String
        let routePolicy: String
        let fallbackPath: String
        switch service {
        case .instagram:
            allowedHosts = "['instagram.com', 'www.instagram.com']"
            fallbackPath = "/"
            routePolicy = #"""
            if ((path === '/reels' || path.startsWith('/reels/'))
                && !/^\/reels\/[A-Za-z0-9_-]+\/?$/i.test(url.pathname)) {
              return { feature: 'reels', mode: 'redirect', permanent: true };
            }
            if (path === '/explore/people/suggested'
                || path.startsWith('/explore/people/suggested/')) {
              return {
                feature: 'suggested',
                features: ['suggested', 'explore'],
                mode: 'redirect',
                permanent: false
              };
            }
            if (/^\/(shop|shopping|live)(\/|$)/.test(path)) {
              return { feature: 'shopping', mode: 'redirect', permanent: false };
            }
            """#
        case .youtube:
            allowedHosts = "['youtube.com', 'www.youtube.com', 'm.youtube.com']"
            fallbackPath = "/feed/subscriptions"
            routePolicy = #"""
            if (path === '/shorts' || path.startsWith('/shorts/')) {
              return { feature: 'shorts', mode: 'redirect', permanent: true };
            }
            if (path === '/feed/explore' || path.startsWith('/feed/explore/')
                || path === '/feed/trending' || path.startsWith('/feed/trending/')) {
              return { feature: 'explore', mode: 'redirect', permanent: false };
            }
            if (path === '/feed/recommended' || path.startsWith('/feed/recommended/')) {
              return { feature: 'home', mode: 'redirect', permanent: false };
            }
            if (path === '/results'
                && String(url.searchParams.get('search_query') || '').toLowerCase().includes('shorts')) {
              return { feature: 'suggested', mode: 'redirect', permanent: false };
            }
            if (path === '/' || path === '') {
              return { feature: 'home', mode: 'conceal', permanent: false };
            }
            """#
        case .linkedin:
            allowedHosts = "['linkedin.com', 'www.linkedin.com']"
            fallbackPath = "/feed/"
            routePolicy = #"""
            if (/^\/(video|shorts|feed\/(video|immersive))(\/|$)/.test(path)) {
              return { feature: 'shorts', mode: 'redirect', permanent: true };
            }
            """#
        case .snapchat:
            allowedHosts = "['snapchat.com', 'www.snapchat.com', 'web.snapchat.com']"
            fallbackPath = "/web/"
            routePolicy = #"""
            if (path === '/spotlight' || path.startsWith('/spotlight/')) {
              return { feature: 'spotlight', mode: 'redirect', permanent: true };
            }
            if (path === '/discover' || path.startsWith('/discover/')) {
              return { feature: 'stories', mode: 'redirect', permanent: true };
            }
            """#
        case .facebook, .x, .tiktok, .reddit:
            return expandedServiceScript(for: service)
        }
        return #"""
        (() => {
          if (window === window.top || window.__vigilFrameRoutePolicyInstalled) return;
          const allowedHosts = ALLOWED_HOSTS;
          if (!allowedHosts.includes(String(location.hostname || '').toLowerCase())) return;
          window.__vigilFrameRoutePolicyInstalled = true;

          const style = document.createElement('style');
          style.id = 'vigil-frame-route-policy-style';
          style.textContent = `
            html[data-vigil-frame-route-policy="pending"] body,
            html[data-vigil-frame-route-policy="blocked"] body {
              visibility: hidden !important;
            }
          `;
          document.documentElement.appendChild(style);

          const routePolicy = (value = location.href) => {
            try {
              const url = new URL(value, location.href);
              if (!allowedHosts.includes(url.hostname.toLowerCase())) return null;
              const path = url.pathname.toLowerCase();
              ROUTE_POLICY
              return null;
            } catch (_) { return null; }
          };
          const featureVerdicts = new Map();
          const inFlightProbes = new Map();
          let redirectedURL = '';
          let lastURL = location.href;
          let checkScheduled = false;

          const clearRoutePolicy = () => {
            redirectedURL = '';
            delete document.documentElement.dataset.vigilFrameRoutePolicy;
            delete document.documentElement.dataset.vigilFrameRouteFeature;
          };
          const redirectBlockedRoute = (policy) => {
            document.documentElement.dataset.vigilFrameRoutePolicy = 'blocked';
            document.documentElement.dataset.vigilFrameRouteFeature = policy.feature;
            if (policy.mode !== 'redirect' || redirectedURL === location.href) return;
            redirectedURL = location.href;
            try { location.replace('FALLBACK_PATH'); } catch (_) {}
          };
          const probeFeature = (feature) => {
            if (inFlightProbes.has(feature)) return;
            const task = (async () => {
              const controller = new AbortController();
              const timeout = setTimeout(() => controller.abort(), 6000);
              let blocked = true;
              try {
                const requestedURL = new URL('/', location.origin);
                requestedURL.searchParams.set('__vigil_feature', feature);
                const response = await fetch(requestedURL.href, {
                  method: 'HEAD',
                  cache: 'no-store',
                  credentials: 'include',
                  redirect: 'follow',
                  signal: controller.signal
                });
                let responseURL = null;
                try { responseURL = response.url ? new URL(response.url) : null; } catch (_) {}
                blocked = !(response.ok
                  && response.status >= 200 && response.status < 300
                  && responseURL !== null
                  && responseURL.protocol === 'https:'
                  && allowedHosts.includes(String(responseURL.hostname || '').toLowerCase())
                  && responseURL.searchParams.get('__vigil_feature') === feature);
              } catch (_) {
                blocked = true;
              } finally {
                clearTimeout(timeout);
              }
              featureVerdicts.set(feature, blocked);
              inFlightProbes.delete(feature);
              scheduleCheck();
            })();
            inFlightProbes.set(feature, task);
          };
          const check = () => {
            lastURL = location.href;
            const policy = routePolicy();
            if (!policy) {
              clearRoutePolicy();
              return;
            }
            document.documentElement.dataset.vigilFrameRouteFeature = policy.feature;
            if (policy.permanent) {
              redirectBlockedRoute(policy);
              return;
            }
            const requiredFeatures = policy.features || [policy.feature];
            const unresolvedFeatures = requiredFeatures.filter(
              (feature) => typeof featureVerdicts.get(feature) !== 'boolean'
            );
            if (unresolvedFeatures.length) {
              document.documentElement.dataset.vigilFrameRoutePolicy = 'pending';
              unresolvedFeatures.forEach(probeFeature);
              return;
            }
            const blockedFeature = requiredFeatures.find(
              (feature) => featureVerdicts.get(feature) === true
            );
            if (blockedFeature) {
              redirectBlockedRoute({ ...policy, feature: blockedFeature });
              return;
            }
            redirectedURL = '';
            document.documentElement.dataset.vigilFrameRoutePolicy = 'available';
          };
          const scheduleCheck = () => {
            if (checkScheduled) return;
            checkScheduled = true;
            queueMicrotask(() => {
              checkScheduled = false;
              check();
            });
          };
          for (const name of ['pushState', 'replaceState']) {
            const original = history[name];
            history[name] = function(...args) {
              const result = original.apply(this, args);
              scheduleCheck();
              return result;
            };
          }
          const routeEvent = () => {
            check();
            scheduleCheck();
          };
          for (const name of [
            'popstate', 'hashchange', 'pageshow',
            'yt-navigate-start', 'yt-navigate-finish', 'yt-navigate-cache',
            'yt-navigate-redirect', 'yt-page-data-updated',
            'state-navigatestart', 'state-navigateend', 'state-navigatecomplete'
          ]) {
            addEventListener(name, routeEvent, true);
          }
          window.navigation?.addEventListener?.('navigate', scheduleCheck);
          addEventListener('focus', () => {
            const policy = routePolicy();
            if (policy && !policy.permanent) {
              (policy.features || [policy.feature]).forEach(
                (feature) => probeFeature(feature)
              );
            }
            check();
          });
          setInterval(() => {
            if (location.href !== lastURL) {
              scheduleCheck();
              return;
            }
            const policy = routePolicy();
            if (!policy || policy.permanent) return;
            (policy.features || [policy.feature]).forEach(
              (feature) => probeFeature(feature)
            );
            check();
          }, 15000);
          check();
        })();
        """#
            .replacingOccurrences(of: "ALLOWED_HOSTS", with: allowedHosts)
            .replacingOccurrences(of: "ROUTE_POLICY", with: routePolicy)
            .replacingOccurrences(of: "FALLBACK_PATH", with: fallbackPath)
    }

    static func installedFrameRoutePolicyGuard(for service: SocialService) -> String {
        authenticationDocumentGuard(for: service, body: frameRoutePolicyGuard(for: service))
    }

    private static func lockdownProbe(_ service: SocialService) -> String {
        let featureKeys: String
        let allowedHosts: String
        let priorityFeature: String
        switch service {
        case .instagram:
            featureKeys = "['reels', 'explore', 'suggested', 'shopping', 'ads']"
            allowedHosts = "['instagram.com', 'www.instagram.com']"
            priorityFeature = "reels"
        case .youtube:
            featureKeys = "['home', 'explore', 'suggested', 'ads']"
            allowedHosts = "['youtube.com', 'www.youtube.com', 'm.youtube.com']"
            priorityFeature = "home"
        case .linkedin:
            featureKeys = "[]"
            allowedHosts = "['linkedin.com', 'www.linkedin.com']"
            priorityFeature = "shorts"
        case .snapchat:
            featureKeys = "['spotlight', 'stories']"
            allowedHosts = "['snapchat.com', 'www.snapchat.com', 'web.snapchat.com']"
            priorityFeature = "spotlight"
        case .facebook, .x, .tiktok, .reddit:
            // Expanded restrictions are permanent and never depend on a
            // successful sentinel response or a policy tier.
            return #"window.__vigilPolicyProbeInstalled = true;"#
        }
        return #"""
        (() => {
          if (window.__vigilPolicyProbeInstalled) return;
          const pageHost = String(location.hostname || '').toLowerCase();
          const allowedHosts = ALLOWED_HOSTS;
          if (!allowedHosts.includes(pageHost)) return;
          window.__vigilPolicyProbeInstalled = true;
          const featureKeys = FEATURE_KEYS;
          const priorityFeature = 'PRIORITY_FEATURE';
          const blockedFeatures = new Map(featureKeys.map((key) => [key, null]));
          const inFlightProbes = new Map();
          const publish = (key, blocked) => {
            if (!blockedFeatures.has(key)) return;
            const normalized = Boolean(blocked);
            if (blockedFeatures.get(key) === normalized
                && document.documentElement.getAttribute(`data-vigil-feature-${key}`)) return;
            blockedFeatures.set(key, normalized);
            document.documentElement.setAttribute(
              `data-vigil-feature-${key}`,
              normalized ? 'blocked' : 'available'
            );
            const tier = [...blockedFeatures.values()].some((value) => value !== false) ? 'soft' : 'normal';
            document.documentElement.dataset.vigilPolicyTier = tier;
            document.dispatchEvent(new CustomEvent('__vigilPolicyFeaturesChanged', {
              detail: { key, blocked: normalized, tier }
            }));
          };
          featureKeys.forEach((key) => {
            document.documentElement.setAttribute(`data-vigil-feature-${key}`, 'pending');
          });
          document.documentElement.dataset.vigilPolicyTier = 'soft';

          const probeFeature = (key) => {
            if (!featureKeys.includes(key)) return Promise.resolve();
            const existing = inFlightProbes.get(key);
            if (existing) return existing;
            if (!navigator.onLine) {
              publish(key, true);
              return Promise.resolve();
            }
            const task = (async () => {
              const controller = new AbortController();
              const timeout = setTimeout(() => controller.abort(), 6000);
              try {
                const requestedURL = new URL('/', location.origin);
                requestedURL.searchParams.set('__vigil_feature', key);
                try {
                  const response = await fetch(requestedURL.href, {
                    method: 'HEAD',
                    cache: 'no-store',
                    credentials: 'include',
                    redirect: 'follow',
                    signal: controller.signal
                  });
                  let responseURL = null;
                  try { responseURL = response.url ? new URL(response.url) : null; } catch (_) {}
                  const responseHost = String(responseURL?.hostname || '').toLowerCase();
                  const isServiceHost = allowedHosts.includes(responseHost);
                  const accepted = response.ok
                    && response.status >= 200 && response.status < 300
                    && responseURL !== null
                    && responseURL.protocol === 'https:'
                    && isServiceHost
                    && responseURL.searchParams.get('__vigil_feature') === key;
                  publish(key, !accepted);
                } catch (_) {
                  publish(key, true);
                }
              } finally {
                clearTimeout(timeout);
              }
            })();
            inFlightProbes.set(key, task);
            task.finally(() => {
              if (inFlightProbes.get(key) === task) inFlightProbes.delete(key);
            });
            return task;
          };
          const probe = (requestedFeatures = featureKeys) => Promise.allSettled(
            [...new Set(requestedFeatures)].map(probeFeature)
          );
          let initialProbeStarted = false;
          let initialProbeRequest = 0;
          const runInitialProbe = () => {
            if (initialProbeStarted) return;
            initialProbeStarted = true;
            if (initialProbeRequest && typeof cancelIdleCallback === 'function') {
              cancelIdleCallback(initialProbeRequest);
            }
            probe(featureKeys.filter((key) => key !== priorityFeature));
          };
          const scheduleInitialProbe = () => {
            if (initialProbeStarted || initialProbeRequest) return;
            if (typeof requestIdleCallback === 'function') {
              initialProbeRequest = requestIdleCallback(runInitialProbe, { timeout: 1200 });
            } else {
              initialProbeRequest = setTimeout(runInitialProbe, 500);
            }
          };
          // Reels/Home is the primary navigation destination and its control is
          // fail-closed while pending. Resolve that one sentinel immediately;
          // waiting for the service's load event made the control disappear for
          // several seconds on an otherwise usable page.
          probe([priorityFeature]);
          if (document.readyState === 'complete') scheduleInitialProbe();
          else addEventListener('load', scheduleInitialProbe, { once: true });
          // A stalled third-party resource must not leave feature availability
          // unresolved forever. Pending features stay hidden fail-closed while
          // this bounded startup grace lets Instagram's own first load win.
          setTimeout(scheduleInitialProbe, 5000);
          addEventListener('online', () => {
            probe([priorityFeature]);
            if (initialProbeStarted) {
              probe(featureKeys.filter((key) => key !== priorityFeature));
            } else scheduleInitialProbe();
          });
          addEventListener('focus', () => {
            probe([priorityFeature]);
            if (!initialProbeStarted) scheduleInitialProbe();
          });
          // Revalidate one feature per tick instead of sending a burst of every
          // sentinel every 15 seconds. The OS deny rules still guard the actual
          // routes, while the companion keeps each DOM toggle fresh without
          // competing continuously with Story and Reel media requests.
          let periodicProbeIndex = featureKeys.length > 1 ? 1 : 0;
          setInterval(() => {
            probe([featureKeys[periodicProbeIndex]]);
            periodicProbeIndex = (periodicProbeIndex + 1) % featureKeys.length;
          }, 15000);
        })();
        """#
            .replacingOccurrences(of: "FEATURE_KEYS", with: featureKeys)
            .replacingOccurrences(of: "ALLOWED_HOSTS", with: allowedHosts)
            .replacingOccurrences(of: "PRIORITY_FEATURE", with: priorityFeature)
    }

    // Instagram is a fast-changing single-page app. Keep the production
    // companion deliberately small: hide restricted entry points before they
    // can paint and identify foreground comments for gesture exceptions, while
    // leaving Instagram's remaining layout, media, and gestures under its control.
    // Shared media is one item, not an entry point into Instagram's snap feed.
    // Install before Instagram so its gesture/router listeners cannot consume
    // a swipe first. The document-end path also installs this in test/recovery.
    private static func instagramSharedContentSeed(_ url: URL?) -> String {
        guard let url else { return "" }
        let encoded = (try? JSONEncoder().encode(url.absoluteString))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        return "window.__vigilInstagramIncomingSharedURL = \(encoded);\n"
    }

    // Instagram's system entry renderer throws when a destination is missing
    // or unparseable. Recover using its own non-link row rendering, keeping
    // the text and timestamp and leaving the rest of the feed intact.
    static let instagramActivityFeedCompatibility = #"""
    (() => {
      if (window !== window.top || location.protocol !== 'https:'
          || !['instagram.com', 'www.instagram.com'].includes(location.hostname)
          || (location.port && location.port !== '443')
          || window.__vigilInstagramActivityFeedCompatibility) return;
      let installed = false, recovered = 0, skipped = 0, registered = false, timer = 0, deadline = 0;
      let releaseFactoryHook = () => {};
      window.__vigilInstagramActivityFeedCompatibility = Object.freeze({
        version: 3,
        get installed() { return installed; },
        get recovered() { return recovered; },
        get skipped() { return skipped; }
      });
      const stop = () => {
        observer.disconnect();
        clearInterval(timer);
        clearTimeout(deadline);
      };
      const isDestinationError = error => error?.message === 'Destination is null for activity feed story';
      const renderWithoutDestination = (render, receiver, args) => {
        const destination = window.importNamespace?.('PolarisStoryDestination')
          ?? window.require?.('PolarisStoryDestination');
        const original = destination?.getDestination;
        if (typeof original !== 'function') return null;
        let removedDestination = false;
        const resolve = function(...params) {
          try { return Reflect.apply(original, this, params); }
          catch (error) {
            if (!isDestinationError(error)) throw error;
            removedDestination = true;
            return null;
          }
        };
        // The native image start element already displays without a link when
        // its destination is null. Scope the substitution to this sync retry.
        try {
          destination.getDestination = resolve;
          if (destination.getDestination !== resolve) return null;
          const result = Reflect.apply(render, receiver, args);
          return removedDestination && result?.startElement?.destination === null ? result : null;
        } finally {
          if (destination.getDestination === resolve) destination.getDestination = original;
        }
      };
      const install = module => {
        const original = module?.getItemTemplateConfigForSystemEntry;
        if (typeof original !== 'function' || installed) return;
        const render = function(...args) {
          try { return Reflect.apply(original, this, args); }
          catch (error) {
            if (/^\/notifications\/?$/.test(location.pathname)
                && isDestinationError(error)) {
              try {
                const result = renderWithoutDestination(original, this, args);
                if (result) {
                  recovered++;
                  return result;
                }
              } catch (_) {
                // Preserve the existing skip if this entry still cannot render.
              }
              skipped++;
              return null;
            }
            throw error;
          }
        };
        try {
          module.getItemTemplateConfigForSystemEntry = render;
          installed = module.getItemTemplateConfigForSystemEntry === render;
          if (installed) { stop(); releaseFactoryHook(); }
        } catch (_) {}
      };
      // requireLazy callbacks and MutationObservers can run after a consumer's
      // first render, even within the loader's own script task. Use the site's
      // module-factory hook to wrap just this renderer before it is published.
      // The accessor survives the loader initializing its hook to null. Keep it
      // until installation succeeds, including a late SPA visit to Notifications.
      const hookName = '__onBeforeModuleFactory';
      const descriptor = Object.getOwnPropertyDescriptor(window, hookName);
      if (!descriptor || (descriptor.configurable && descriptor.writable && 'value' in descriptor)) {
        let previous = descriptor?.value, assigned = !!descriptor, callingPrevious = false;
        const wrappedFactories = new WeakSet();
        const beforeFactory = function(record, ...args) {
          let result;
          if (typeof previous === 'function' && !callingPrevious) {
            callingPrevious = true;
            try { result = Reflect.apply(previous, this, [record, ...args]); }
            finally { callingPrevious = false; }
          }
          if (installed || record?.id !== 'PolarisStoryTemplateConfigForSystemEntry'
              || typeof record.factory !== 'function' || wrappedFactories.has(record.factory)) return result;
          const factory = record.factory;
          // A function proxy preserves factory.length, which the loader uses
          // when deciding how many dependency arguments to supply.
          const wrapped = new Proxy(factory, { apply(original, receiver, parameters) {
            const exported = Reflect.apply(original, receiver, parameters);
            install(exported != null && (typeof exported === 'object' || typeof exported === 'function')
              ? exported : record.exports);
            return exported;
          } });
          try { record.factory = wrapped; wrappedFactories.add(wrapped); } catch (_) {}
          return result;
        };
        const get = () => beforeFactory;
        try {
          Object.defineProperty(window, hookName, { configurable: true, enumerable: descriptor?.enumerable ?? true,
            get, set(value) { previous = value; assigned = true; } });
          releaseFactoryHook = () => {
            if (Object.getOwnPropertyDescriptor(window, hookName)?.get !== get) return;
            if (assigned) Object.defineProperty(window, hookName, descriptor
              ? { ...descriptor, value: previous }
              : { configurable: true, enumerable: true, writable: true, value: previous });
            else delete window[hookName];
          };
        } catch (_) {}
      }
      const register = () => {
        if (registered || typeof window.requireLazy !== 'function') return;
        // Subscribe before the lazily loaded renderer is used. This does not
        // fetch notifications, mutate response data, or install network hooks.
        try {
          window.requireLazy(['PolarisStoryTemplateConfigForSystemEntry'], install);
          registered = true;
          stop();
        } catch (_) {}
      };
      // Fallback for an already initialized renderer or an unfamiliar loader.
      // Only polling expires; the factory hook above has no timing deadline.
      const observer = new MutationObserver(register);
      observer.observe(document, { childList: true, subtree: true });
      timer = setInterval(register, 50);
      deadline = setTimeout(stop, 15000);
      register();
    })();
    """#

    // Slide's unread resolver compares all activity, including our own sends,
    // against the viewer's receipt. Correct only a proven outgoing-only gap in
    // the already loaded message history. Never send a read acknowledgment or
    // infer read state from the inbox preview, a blue dot, or message text.
    static let instagramOutgoingUnreadCompatibility = #"""
    (() => {
      if (window !== window.top || location.protocol !== 'https:'
          || !['instagram.com', 'www.instagram.com'].includes(location.hostname)
          || (location.port && location.port !== '443')
          || window.__vigilInstagramOutgoingUnreadCompatibility) return;
      let installed = false, registered = false, timer = 0, deadline = 0;
      window.__vigilInstagramOutgoingUnreadCompatibility = Object.freeze({
        get installed() { return installed; }
      });
      const connectionNames = ['__IGDInbox__slide_messages_connection', '__IGDMessagesList_slide_messages_connection'];
      const scalar = name => ({ alias: null, args: null, kind: 'ScalarField', name, storageKey: null });
      const connections = connectionNames.map(name => ({
        alias: null, args: null, concreteType: 'XFBIGDirectViewerThreadSlideMessagesConnection',
        kind: 'LinkedField', name, plural: false, storageKey: null, selections: [{
          alias: null, args: null, concreteType: 'XFBIGDirectViewerThreadSlideMessagesEdge',
          kind: 'LinkedField', name: 'edges', plural: true, storageKey: null, selections: [{
            alias: null, args: null, concreteType: 'SlideMessage', kind: 'LinkedField',
            name: 'node', plural: false, storageKey: null,
            selections: ['id', 'sender_fbid', 'timestamp_ms'].map(scalar)
          }]
        }]
      }));
      const integer = value => typeof value === 'string' && /^\d{1,20}$/.test(value)
        ? BigInt(value) : typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? BigInt(value) : null;
      const outgoingOnly = (data, currentUser) => {
        if (data?.marked_as_unread !== false) return false;
        const viewer = integer(currentUser), activity = integer(data.last_activity_timestamp_ms);
        if (viewer === null || viewer <= 0n || activity === null || activity <= 0n
            || !Array.isArray(data.slide_read_receipts)) return false;
        const receipts = data.slide_read_receipts.filter(receipt => integer(receipt?.participant_fbid) === viewer);
        if (receipts.length !== 1) return false;
        const watermark = integer(receipts[0].watermark_timestamp_ms);
        if (watermark === null || watermark <= 0n || watermark >= activity) return false;
        let complete = false;
        for (const name of connectionNames) {
          const result = data[name];
          // A connection not loaded on this screen is normal. If a loaded
          // connection is incomplete, do not use another to mask its errors.
          if (result?.ok !== true) {
            if (result?.ok === false && Array.isArray(result.errors) && result.errors.length
                && result.errors.every(error => error?.path?.length === 1 && error.path[0] === name)) continue;
            return false;
          }
          const connection = result.value;
          if (connection == null) continue;
          if (!Array.isArray(connection.edges) || connection.edges.length > 500) return false;
          let covered = false, latestIsOwn = false;
          for (const edge of connection.edges) {
            const message = edge?.node, sender = integer(message?.sender_fbid), timestamp = integer(message?.timestamp_ms);
            // Unknown/deleted records, history gaps and concurrent new messages
            // retain Instagram's original unread decision.
            if (typeof message?.id !== 'string' || !message.id || sender === null || sender <= 0n
                || timestamp === null || timestamp <= 0n || timestamp > activity) return false;
            if (timestamp <= watermark) covered = true;
            else if (sender !== viewer) return false;
            if (timestamp === activity && sender === viewer) latestIsOwn = true;
          }
          if (covered && latestIsOwn) complete = true;
        }
        return complete;
      };
      const stop = () => { observer.disconnect(); clearInterval(timer); clearTimeout(deadline); };
      const install = (module, fragment, fragments, user, nodes) => {
        const original = module?.client__is_unread;
        if (installed || typeof original !== 'function' || fragment?.kind !== 'Fragment'
            || fragment.name !== 'XFBIGDirectViewerThreadIsUnreadResolver_XFBIGDirectViewerThread'
            || !Array.isArray(fragment.selections) || typeof fragments?.readFragment !== 'function'
            || typeof user?.getEIMU !== 'function' || nodes?.CATCH_FIELD !== 'CatchField') return;
        // Relay caches the first fragment read in a resolver evaluation. Read
        // the expanded fragment first. ClientExtension alone still produces
        // throwing field errors when history is absent on Home. Catch only
        // the extra client fields; native unread inputs retain their semantics.
        const expanded = { ...fragment, selections: [...fragment.selections,
          { kind: 'ClientExtension', selections: connections.map(field => ({
            kind: nodes.CATCH_FIELD, field, to: 'RESULT'
          })) }] };
        const resolve = function(...args) {
          let data;
          try { data = fragments.readFragment(expanded, args[0]); } catch (_) {}
          const result = Reflect.apply(original, this, args);
          if (result !== true) return result;
          try { if (outgoingOnly(data, user.getEIMU())) return false; } catch (_) {}
          return result;
        };
        try { module.client__is_unread = resolve; installed = module.client__is_unread === resolve; } catch (_) {}
      };
      const register = () => {
        if (registered || typeof window.requireLazy !== 'function') return;
        try {
          window.requireLazy(['XFBIGDirectViewerThreadIsUnreadResolver',
            'XFBIGDirectViewerThreadIsUnreadResolver_XFBIGDirectViewerThread.graphql',
            'relay-runtime/store/ResolverFragments', 'CurrentUser', 'relay-runtime/util/RelayConcreteNode'], install);
          registered = true;
          stop();
        } catch (_) {}
      };
      const observer = new MutationObserver(register);
      observer.observe(document, { childList: true, subtree: true });
      timer = setInterval(register, 50);
      deadline = setTimeout(stop, 15000);
      register();
    })();
    """#

    // Hydrate the same Relay connection that Instagram's navigation badge reads
    // on Home, without waiting for an inbox visit. Leave rendering, unread/mute
    // rules and mailbox subscriptions to Instagram. No message is opened/read.
    static let instagramInboxBadgeBootstrap = #"""
    (() => {
      if (window !== window.top || location.protocol !== 'https:'
          || !['instagram.com', 'www.instagram.com'].includes(location.hostname)
          || (location.port && location.port !== '443')
          || window.__vigilInstagramInboxBadgeBootstrap) return;
      const names = ['CometRelay', 'PolarisRelayEnvironment', 'IGDBadgeCountOffMsysQuery.graphql',
        'IGDMqttWebDeviceID', 'CurrentUser'];
      let current = null, timer = 0, lastSuccess = -Infinity, requests = 0, status = 'waiting';
      window.__vigilInstagramInboxBadgeBootstrap = Object.freeze({
        get status() { return status; }, get requests() { return requests; }
      });
      const eligible = () => document.visibilityState === 'visible' && location.pathname === '/'
        && !!document.querySelector('a[href="/direct/inbox/"], a[href="/direct/inbox"], a[href^="/direct/t/"]');
      const stop = () => {
        clearTimeout(timer);
        const attempt = current;
        current = null;
        if (!attempt) return;
        clearTimeout(attempt.round?.timeout);
        try { attempt.round?.subscription?.unsubscribe(); } catch (_) {}
      };
      const loaded = name => {
        try {
          const value = window.require?.(name);
          return value?.default || value;
        } catch (_) { return null; }
      };
      const refresh = () => {
        if (!eligible()) { stop(); return; }
        if (current || Date.now() - lastSuccess < 15000) return;
        // One bounded startup/recovery window. Loader polling does not become
        // a perpetual inbox poll, and failed requests get at most two retries.
        const attempt = { until: Date.now() + 15000, tries: 0, round: null };
        current = attempt;
        const active = round => current === attempt && eligible()
          && (!round || attempt.round === round);
        const fail = round => {
          if (!active(round)) return;
          attempt.round = null;
          clearTimeout(round.timeout);
          try { round.subscription?.unsubscribe(); } catch (_) {}
          status = 'unavailable';
          if (active() && attempt.tries < 3 && Date.now() + 1000 < attempt.until) {
            timer = setTimeout(load, 1000);
          } else stop();
        };
        const hydrate = (values, round) => {
          if (!active(round) || round.started) return;
          round.started = true;
          clearTimeout(round.timeout);
          round.timeout = setTimeout(() => fail(round), Math.min(8000, attempt.until - Date.now()));
          try {
            const [relay, environment, query, device, user] = values.map(value => value?.default || value);
            // Use only the live client's own query, actor environment and device
            // identity; an unknown client version leaves the site's UI untouched.
            if (typeof relay?.fetchQuery !== 'function' || !environment
                || query?.kind !== 'Request' || query.params?.name !== 'IGDBadgeCountOffMsysQuery'
                || query.params?.operationKind !== 'query' || !query.operation || !query.fragment
                || typeof device?.clientId !== 'string' || !device.clientId
                || user?.isLoggedIn?.() !== true) { fail(round); return; }
            status = 'loading'; requests++;
            // subscribe (rather than toPromise) processes every incremental
            // payload and lets hidden/navigated documents cancel their work.
            relay.fetchQuery(environment, query, { device_id_for_iris_subscription: device.clientId },
              { fetchPolicy: 'network-only', networkCacheConfig: { force: true } }).subscribe({
                start(subscription) {
                  if (active(round)) round.subscription = subscription;
                  else subscription.unsubscribe();
                },
                error() { fail(round); },
                complete() {
                  if (!active(round)) return;
                  lastSuccess = Date.now(); status = 'ready'; stop();
                }
              });
          } catch (_) { fail(round); }
        };
        const load = () => {
          if (!active()) { stop(); return; }
          if (Date.now() >= attempt.until) { status = 'unavailable'; stop(); return; }
          const modules = names.map(loaded);
          if (modules.every(Boolean)) {
            attempt.tries++;
            const round = { timeout: 0, subscription: null, started: false };
            attempt.round = round;
            hydrate(modules, round);
            return;
          }
          const bootloader = loaded('Bootloader');
          if (typeof bootloader?.loadModules !== 'function') {
            timer = setTimeout(load, 250);
            return;
          }
          attempt.tries++;
          const round = { timeout: 0, subscription: null, started: false };
          attempt.round = round;
          round.timeout = setTimeout(() => fail(round), Math.min(4000, attempt.until - Date.now()));
          try {
            bootloader.loadModules(names, (...values) => {
              hydrate(values, round);
            }, 'VigilInstagramInboxBadge');
          } catch (_) { fail(round); }
        };
        load();
      };
      // An observer only waits for the real navigation control on first load;
      // later refreshes are explicit foreground/online/Home navigation events.
      const observer = new MutationObserver(() => {
        if (!eligible()) return;
        observer.disconnect(); clearTimeout(observationDeadline); refresh();
      });
      observer.observe(document, { childList: true, subtree: true });
      const observationDeadline = setTimeout(() => observer.disconnect(), 15000);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') refresh(); else stop();
      });
      document.addEventListener('__vigilRouteChanged', refresh);
      document.addEventListener('DOMContentLoaded', refresh, { once: true });
      addEventListener('online', refresh);
      addEventListener('pageshow', refresh);
      addEventListener('pagehide', stop);
      refresh();
    })();
    """#

    // Search is a deliberate reference lookup. It never authorizes Explore's
    // default grid or an immersive feed, and a popular result is still subject
    // to text policy and the independent native/single-item gesture guards.
    static let instagramReferenceSearchGuard = #"""
    (() => {
      if (window.__vigilInstagramReferenceSearch) return;
      if (!['instagram.com', 'www.instagram.com'].includes(location.hostname.toLowerCase())) return;
      const popularity = Object.freeze({ followers: 10000, likes: 1000, views: 10000 });
      const canonicalURL = value => {
        try {
          const url = new URL(value, location.href);
          return url.protocol === 'https:' && (!url.port || url.port === '443')
            && !url.username && !url.password
            && ['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase()) ? url : null;
        } catch (_) { return null; }
      };
      const isSearchURL = (value = location.href) => {
        const path = canonicalURL(value)?.pathname.toLowerCase().replace(/\/+$/, '');
        return path === '/explore' || path === '/explore/search'
          || path?.startsWith('/explore/search/') === true;
      };
      const mediaRoute = value => {
        const url = canonicalURL(value);
        const match = url?.pathname.match(/^\/(?:[a-z0-9._]+\/)?(p|reels?)\/([A-Za-z0-9_-]+)\/?$/i);
        return match ? { code: match[2], path: `/${match[1].toLowerCase() === 'p' ? 'p' : 'reel'}/${match[2]}/` } : null;
      };
      const searchField = node => node instanceof HTMLInputElement
        && node.matches('input[type="search"], input[placeholder*="search" i], input[aria-label*="search" i], input[name="queryBox"]')
        && !node.closest('[data-vigil-instagram-recipient-sheet], [data-vigil-instagram-comments-sheet]');
      let typedQuery = null, currentQuery = '', currentSearch = false, queryReady = false, generation = 0, opening = false;
      const readQuery = () => {
        if (!isSearchURL()) return '';
        const url = canonicalURL(location.href);
        const value = typedQuery ?? url.searchParams.get('q') ?? url.searchParams.get('query') ?? '';
        const query = value.trim().replace(/\s+/g, ' ');
        return query.length <= 240 ? query : '';
      };
      const approvals = new Map(), mediaRecords = new Map(), accountRecords = new Map(), pendingText = new Map();
      const nativeFetch = window.fetch.bind(window);
      const count = value => typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : null;
      const boundedSet = (map, key, value) => {
        map.delete(key);
        map.set(key, value);
        if (map.size > 300) map.delete(map.keys().next().value);
      };
      const username = value => typeof value === 'string' && /^[a-z0-9._]{1,30}$/i.test(value) ? value.toLowerCase() : '';
      const firstCount = (...values) => values.map(count).find(value => value !== null) ?? null;
      const captionText = item => [item.caption?.text, typeof item.caption === 'string' ? item.caption : '',
        item.accessibility_caption, ...(Array.isArray(item.edge_media_to_caption?.edges) ? item.edge_media_to_caption.edges : []).map(edge => edge?.node?.text)]
        .filter(value => typeof value === 'string' && value).join('\n').slice(0, 16000);
      // Only structured Instagram response data supplies counts. Never infer
      // popularity from tile labels, comments, captions, or page storage.
      const collect = payload => {
        const queue = [payload];
        for (let index = 0; index < queue.length && index < 40000; index++) {
          const item = queue[index];
          if (!item || typeof item !== 'object') continue;
          const name = username(item.username);
          const followers = firstCount(item.follower_count, item.edge_followed_by?.count);
          if (name && followers !== null) boundedSet(accountRecords, name, {
            followers, biography: typeof item.biography === 'string' ? item.biography.slice(0, 4000) : '', at: Date.now()
          });
          const code = item.code || item.shortcode;
          if (typeof code === 'string' && /^[A-Za-z0-9_-]+$/.test(code)) {
            const old = mediaRecords.get(code) || {};
            const owner = item.owner || item.user || {};
            boundedSet(mediaRecords, code, {
              author: username(owner.username) || old.author || '',
              likes: firstCount(item.like_count, item.edge_media_preview_like?.count, item.edge_liked_by?.count) ?? old.likes ?? null,
              views: firstCount(item.play_count, item.video_view_count, item.view_count, item.video_play_count) ?? old.views ?? null,
              text: captionText(item) || old.text || '', at: Date.now()
            });
            if (owner && typeof owner === 'object') queue.push(owner);
          }
          for (const value of Object.values(item)) {
            if (queue.length >= 40000) break;
            if (value && typeof value === 'object') queue.push(value);
          }
        }
        if (typeof scheduleResultScan === 'function') scheduleResultScan();
      };
      const parseJSON = text => {
        if (typeof text !== 'string' || text.length > 4000000) return;
        try { collect(JSON.parse(text.replace(/^for\s*\(;;\);\s*/, ''))); } catch (_) {}
      };
      const readDocument = html => {
        if (typeof html !== 'string' || html.length > 8000000) return;
        // Parse inert JSON only; never run a fetched document's scripts.
        const doc = new DOMParser().parseFromString(html, 'text/html');
        for (const script of [...doc.querySelectorAll('script[type="application/json"], script[type="application/ld+json"]')].slice(0, 160)) {
          parseJSON(script.textContent);
        }
      };
      const observeResponse = async response => {
        const url = canonicalURL(response?.url);
        if (!url || !response.ok || Number(response.headers.get('content-length') || 0) > 4000000) return;
        const type = response.headers.get('content-type') || '';
        if (/json|javascript/.test(type)) parseJSON(await response.clone().text());
      };
      window.fetch = async function(...args) {
        const response = await nativeFetch(...args);
        if (isSearchURL()) void observeResponse(response).catch(() => {});
        return response;
      };
      const xhrOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(...args) {
        this.addEventListener('load', () => {
          if (!isSearchURL() || !canonicalURL(this.responseURL) || this.status < 200 || this.status >= 300) return;
          try {
            if (this.responseType === 'json') collect(this.response);
            else if (!this.responseType || this.responseType === 'text') parseJSON(this.responseText);
          } catch (_) {}
        }, { once: true });
        return xhrOpen.apply(this, args);
      };
      const fetchData = async (path, documentResponse = false) => {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 4500);
        try {
          const response = await nativeFetch(path, { credentials: 'same-origin', signal: controller.signal,
            headers: documentResponse ? { Accept: 'text/html' } : { Accept: 'application/json', 'X-IG-App-ID': '936619743392459' } });
          if (!response.ok || !canonicalURL(response.url)) return;
          const text = await response.text();
          if (documentResponse) readDocument(text); else parseJSON(text);
        } catch (_) {} finally { clearTimeout(timeout); }
      };
      const textSafe = text => new Promise(resolve => {
        const id = crypto.randomUUID();
        const timer = setTimeout(() => { pendingText.delete(id); resolve(false); }, 5000);
        pendingText.set(id, verdict => { clearTimeout(timer); resolve(verdict === 'safe'); });
        try {
          window.webkit.messageHandlers.vigil.postMessage({ type: 'instagramSearchText',
            documentID: String(window.__vigilDocumentID || ''), requestID: id, text });
        } catch (_) { clearTimeout(timer); pendingText.delete(id); resolve(false); }
      });
      window.__vigilResolveInstagramSearchText = (documentID, requestID, verdict) => {
        if (documentID !== window.__vigilDocumentID) return;
        const resolve = pendingText.get(requestID);
        pendingText.delete(requestID);
        resolve?.(verdict);
      };
      const fresh = record => record && Date.now() >= record.at && Date.now() - record.at < 300000;
      const decisions = new Map(), resultChecks = new Map();
      const elementStates = new WeakMap();
      const linkTiles = new WeakMap(), layoutTiles = new Set(), layoutRows = new Set(), layoutGrids = new Set();
      const lookupQueue = [];
      let lookupsRunning = 0, scanScheduled = false;
      const fingerprint = route => {
        const media = mediaRecords.get(route.code), account = accountRecords.get(media?.author);
        // A like/view increment is not a new text-safety decision. Compare the
        // eligibility boundary, identity and text; allowsResult independently
        // rechecks the current, fresh counts on every navigation.
        return JSON.stringify([media?.author, media?.text, account?.biography,
          media?.likes >= popularity.likes || media?.views >= popularity.views,
          account?.followers >= popularity.followers]);
      };
      const hasQuery = () => isSearchURL() && queryReady && Boolean(currentQuery) && currentQuery === readQuery();
      const allowsResult = value => {
        const route = mediaRoute(value), decision = route && decisions.get(route.path);
        const media = route && mediaRecords.get(route.code), account = media && accountRecords.get(media.author);
        const popular = fresh(media) && (media.likes >= popularity.likes || media.views >= popularity.views
          || fresh(account) && account.followers >= popularity.followers);
        return Boolean(hasQuery() && route && popular && approvals.get(route.path) === generation
          && decision?.allowed && fresh(decision) && decision.fingerprint === fingerprint(route));
      };
      const pumpLookups = () => {
        while (lookupsRunning < 3 && lookupQueue.length) {
          const job = lookupQueue.shift();
          if (job.epoch !== generation || !hasQuery()) { job.resolve(null); continue; }
          lookupsRunning++;
          void job.run().then(job.resolve, () => job.resolve(null)).finally(() => {
            lookupsRunning--;
            pumpLookups();
          });
        }
      };
      const checkResult = (route, epoch, query) => {
        const saved = decisions.get(route.path);
        if (fresh(saved) && saved.fingerprint === fingerprint(route)) return Promise.resolve(saved);
        const key = `${epoch}:${route.path}`;
        if (resultChecks.has(key)) return resultChecks.get(key);
        const check = new Promise(resolve => {
          lookupQueue.push({ epoch, resolve, run: async () => {
            if (!fresh(mediaRecords.get(route.code))) await fetchData(route.path, true);
            if (epoch !== generation || !hasQuery()) return null;
            const media = mediaRecords.get(route.code);
            let account = media?.author ? accountRecords.get(media.author) : null;
            const popularPost = fresh(media) && (media.likes >= popularity.likes || media.views >= popularity.views);
            if (!popularPost && media?.author && !fresh(account)) {
              // Reuse the same existing profile reader as the mutual-follow gate.
              await fetchData(`/api/v1/users/web_profile_info/?username=${encodeURIComponent(media.author)}`);
              account = accountRecords.get(media.author);
              if (!fresh(account)) { await fetchData(`/${media.author}/`, true); account = accountRecords.get(media.author); }
            }
            if (epoch !== generation || !hasQuery()) return null;
            const popularAccount = fresh(account) && account.followers >= popularity.followers;
            const evidence = fingerprint(route);
            const allowed = Boolean(fresh(media) && (popularPost || popularAccount)
              && await textSafe([query, media.author, media.text, account?.biography || ''].join('\n')));
            if (epoch !== generation || !hasQuery()) return null;
            if (evidence !== fingerprint(route)) return null;
            const decision = { allowed, fingerprint: evidence, at: Date.now() };
            boundedSet(decisions, route.path, decision);
            if (allowed) boundedSet(approvals, route.path, epoch);
            else approvals.delete(route.path);
            return decision;
          } });
        });
        resultChecks.set(key, check);
        void check.finally(() => { if (resultChecks.get(key) === check) resultChecks.delete(key); });
        pumpLookups();
        return check;
      };
      const resultTile = (link, route) => {
        let tile = link;
        for (let node = link.parentElement, depth = 0; node && depth < 6; node = node.parentElement, depth++) {
          if (node.matches('main, [role="main"], nav, [role="navigation"], [role="dialog"], [aria-modal="true"], form')
              || node.querySelector('input, textarea, nav, [role="navigation"]')) break;
          const routes = [...node.querySelectorAll('a[href]')].map(anchor => mediaRoute(anchor.href)).filter(Boolean);
          if (!routes.length || routes.some(candidate => candidate.path !== route.path)) break;
          const siblings = [...node.parentElement?.children || []].filter(sibling =>
            [...sibling.querySelectorAll('a[href]')].some(anchor => mediaRoute(anchor.href)));
          const parent = node.parentElement, display = parent ? getComputedStyle(parent).display : '';
          if (node.matches('li, [role="listitem"]') || parent
              && (siblings.length > 1 || display.includes('grid') || parent.hasAttribute('data-vigil-instagram-reference-row'))
              && (/grid|flex/.test(display) || parent.hasAttribute('data-vigil-instagram-reference-row'))) { tile = node; break; }
        }
        return tile;
      };
      const paintGrid = grid => {
        if (!grid) return;
        if (grid.matches('main, [role="main"], nav, [role="navigation"], form')
            || grid.querySelector('input, textarea, nav, [role="navigation"]')) {
          grid.removeAttribute('data-vigil-instagram-reference-grid');
          layoutGrids.delete(grid);
          return;
        }
        const rows = [...grid.children];
        // Flatten only a proven group of result rows. Keep React's original
        // row/cell nodes in place; headings, account results and controls never
        // become grid cells. Allowed items can then fill holes across rows.
        if (rows.length && rows.every(row => row.hasAttribute('data-vigil-instagram-reference-row'))) {
          grid.dataset.vigilInstagramReferenceGrid = 'true';
          layoutGrids.add(grid);
        } else {
          grid.removeAttribute('data-vigil-instagram-reference-grid');
          layoutGrids.delete(grid);
        }
      };
      const paintRow = row => {
        if (!row) return;
        if (row.matches('main, [role="main"], nav, [role="navigation"], form')
            || row.querySelector('input, textarea, nav, [role="navigation"]')) {
          layoutRows.delete(row);
          row.removeAttribute('data-vigil-instagram-reference-row');
          row.removeAttribute('data-vigil-instagram-reference-empty-row');
          paintGrid(row.parentElement);
          return;
        }
        const cells = [...row.children];
        const ownsOnlyTiles = cells.length > 0 && cells.every(cell => cell.hasAttribute('data-vigil-instagram-reference-tile'))
          && (/grid|flex|contents/.test(getComputedStyle(row).display) || layoutRows.has(row));
        const visible = cells.filter(cell => cell.dataset.vigilInstagramReferenceTile === 'allowed').length;
        if (ownsOnlyTiles) {
          layoutRows.add(row);
          row.dataset.vigilInstagramReferenceRow = String(Math.min(3, visible));
          if (!visible) row.dataset.vigilInstagramReferenceEmptyRow = 'true';
          else row.removeAttribute('data-vigil-instagram-reference-empty-row');
        } else {
          layoutRows.delete(row);
          row.removeAttribute('data-vigil-instagram-reference-row');
          row.removeAttribute('data-vigil-instagram-reference-empty-row');
        }
        paintGrid(row.parentElement);
      };
      const paintResult = (link, route, state) => {
        link.dataset.vigilInstagramReferenceResult = state;
        const tile = resultTile(link, route), previousTile = linkTiles.get(link);
        if (previousTile && previousTile !== tile) {
          previousTile.removeAttribute('data-vigil-instagram-reference-tile');
          layoutTiles.delete(previousTile);
          paintRow(previousTile.parentElement);
        }
        linkTiles.set(link, tile);
        layoutTiles.add(tile);
        tile.dataset.vigilInstagramReferenceTile = state;
        paintRow(tile.parentElement);
      };
      const clearResultLayout = () => {
        for (const tile of layoutTiles) tile.removeAttribute('data-vigil-instagram-reference-tile');
        for (const row of layoutRows) {
          row.removeAttribute('data-vigil-instagram-reference-row');
          row.removeAttribute('data-vigil-instagram-reference-empty-row');
        }
        for (const grid of layoutGrids) grid.removeAttribute('data-vigil-instagram-reference-grid');
        layoutTiles.clear(); layoutRows.clear(); layoutGrids.clear();
      };
      function scanResults() {
        if (!isSearchURL()) return;
        // Instagram virtualizes its rows. Retired DOM must not accumulate in
        // layout ownership while the user scrolls through search results.
        for (const tile of layoutTiles) if (!tile.isConnected) layoutTiles.delete(tile);
        for (const row of layoutRows) if (!row.isConnected) layoutRows.delete(row);
        for (const grid of layoutGrids) if (!grid.isConnected) layoutGrids.delete(grid);
        for (const link of document.querySelectorAll('main a[href], [role="main"] a[href]')) {
          if (link.closest('nav, [role="navigation"]')) continue;
          const route = mediaRoute(link.href);
          if (!route) {
            if (link.hasAttribute('data-vigil-instagram-reference-result')) {
              link.removeAttribute('data-vigil-instagram-reference-result');
              elementStates.delete(link);
              const tile = linkTiles.get(link);
              linkTiles.delete(link);
              if (tile && !tile.querySelector('[data-vigil-instagram-reference-result]')) {
                tile.removeAttribute('data-vigil-instagram-reference-tile');
                layoutTiles.delete(tile);
                paintRow(tile.parentElement);
              }
            }
            continue;
          }
          const signature = fingerprint(route), previous = elementStates.get(link);
          if (previous?.epoch === generation && previous.path === route.path
              && (previous.pending || previous.signature === signature && fresh(previous))) {
            // A retained/reparented anchor needs its new wrapper painted even
            // when its verified evidence did not change.
            paintResult(link, route, previous.pending ? 'pending' : allowsResult(link.href) ? 'allowed' : 'denied');
            continue;
          }
          const state = { epoch: generation, path: route.path, signature, pending: false, at: Date.now() };
          elementStates.set(link, state);
          paintResult(link, route, 'pending');
          if (!hasQuery()) continue;
          state.pending = true;
          const epoch = generation, query = currentQuery, originalHref = link.href;
          void checkResult(route, epoch, query).then(decision => {
            if (epoch !== generation || !hasQuery() || !link.isConnected
                || link.href !== originalHref || elementStates.get(link) !== state) return;
            state.pending = false;
            if (!decision) { elementStates.delete(link); scheduleResultScan(); return; }
            state.signature = decision.fingerprint;
            state.at = decision.at;
            paintResult(link, route, decision.allowed ? 'allowed' : 'denied');
          });
        }
      }
      function scheduleResultScan() {
        if (scanScheduled) return;
        scanScheduled = true;
        queueMicrotask(() => { scanScheduled = false; scanResults(); });
      }
      const updateSearch = async (retry = false) => {
        const query = readQuery();
        const search = isSearchURL();
        if (query === currentQuery && search === currentSearch && !retry) return;
        const epoch = ++generation;
        currentQuery = query;
        currentSearch = search;
        queryReady = false;
        opening = false;
        approvals.clear();
        decisions.clear();
        if (search) document.documentElement.dataset.vigilInstagramReferenceSearch = 'pending';
        else { delete document.documentElement.dataset.vigilInstagramReferenceSearch; clearResultLayout(); }
        scanResults();
        document.dispatchEvent(new Event('__vigilReferenceSearchChanged'));
        if (query && await textSafe(query) && epoch === generation && readQuery() === query) {
          queryReady = true;
          document.documentElement.dataset.vigilInstagramReferenceSearch = 'ready';
          // Pending nodes must be scheduled again after the query's own verdict.
          for (const link of document.querySelectorAll('[data-vigil-instagram-reference-result]')) elementStates.delete(link);
          scanResults();
        }
        if (epoch === generation) document.dispatchEvent(new Event('__vigilReferenceSearchChanged'));
        pumpLookups();
      };
      const blocksDestination = value => isSearchURL() && Boolean(mediaRoute(value)) && !allowsResult(value);
      window.__vigilInstagramReferenceSearch = Object.freeze({
        hasQuery, allowsResult, isSearchURL, isMediaURL: value => Boolean(mediaRoute(value)), blocksDestination
      });
      const style = document.createElement('style');
      style.textContent = `
        html[data-vigil-instagram-reference-search] :is(main, [role="main"]) a:is(
          [href*="/p/"], [href*="/reel/"], [href*="/reels/"]
        ):not([data-vigil-instagram-reference-result="allowed"]),
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-empty-row="true"],
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-tile]:not([data-vigil-instagram-reference-tile="allowed"]),
        html[data-vigil-instagram-reference-search="pending"] [data-vigil-instagram-reference-result],
        html[data-vigil-instagram-reference-search] :is(main, [role="main"]) video { display:none !important; }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-row]:where(:not([data-vigil-instagram-reference-row="0"])) {
          display:grid !important; grid-template-columns:repeat(3,minmax(0,1fr)) !important;
          gap:1px !important; min-width:0 !important; width:100% !important;
        }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-grid="true"] {
          display:grid !important; grid-template-columns:repeat(3,minmax(0,1fr)) !important;
          grid-auto-flow:row !important; align-items:start !important; gap:1px !important;
          min-width:0 !important; width:100% !important;
        }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-grid="true"]
          > [data-vigil-instagram-reference-row]:where(:not([data-vigil-instagram-reference-row="0"])) {
          display:contents !important;
        }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-row] > [data-vigil-instagram-reference-tile="allowed"] {
          width:100% !important; min-width:0 !important; max-width:none !important;
          height:auto !important; min-height:0 !important; aspect-ratio:1 !important; overflow:hidden !important;
          box-sizing:border-box !important;
          grid-column:auto !important; grid-row:auto !important; margin:0 !important;
        }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-row] > [data-vigil-instagram-reference-tile="allowed"] > :first-child,
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-row] > [data-vigil-instagram-reference-tile="allowed"] a[data-vigil-instagram-reference-result="allowed"] {
          display:block !important; width:100% !important; height:100% !important;
        }
        html[data-vigil-instagram-reference-search] [data-vigil-instagram-reference-row] > [data-vigil-instagram-reference-tile="allowed"]
          [data-vigil-instagram-reference-result="allowed"] img {
          width:100% !important; height:100% !important; object-fit:cover !important;
        }
      `;
      document.documentElement.append(style);
      new MutationObserver(scheduleResultScan).observe(document.documentElement, {
        childList: true, subtree: true, attributes: true, attributeFilter: ['href']
      });
      window.addEventListener('input', event => {
        if (!isSearchURL() || !searchField(event.target)) return;
        typedQuery = event.target.value;
        void updateSearch();
      }, true);
      let pendingOpen = '';
      window.__vigilResolveInstagramSearchOpen = (documentID, requestID) => {
        if (documentID !== window.__vigilDocumentID || requestID !== pendingOpen) return;
        pendingOpen = '';
        opening = false;
      };
      window.addEventListener('click', event => {
        if (!isSearchURL()) return;
        const link = event.target?.closest?.('a[href]'), route = link && mediaRoute(link.href);
        if (!route) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (!allowsResult(link.href) || opening) return;
        opening = true;
        pendingOpen = crypto.randomUUID();
        try {
          // Let the native host verify the current approval and load a fresh
          // document. Instagram can intercept location.assign into a retained
          // Search modal whose concealed preview CSS makes the viewer gray.
          window.webkit.messageHandlers.vigil.postMessage({ type: 'instagramSearchOpen',
            documentID: String(window.__vigilDocumentID || ''), requestID: pendingOpen, destination: route.path });
        } catch (_) { pendingOpen = ''; opening = false; }
      }, true);
      document.addEventListener('play', event => {
        if (isSearchURL() && event.target instanceof HTMLVideoElement) event.target.pause();
      }, true);
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          if (blocksDestination(args[2])) return;
          const wasSearch = isSearchURL(), oldQuery = canonicalURL(location.href)?.search;
          const result = original.apply(this, args);
          if (!wasSearch || !isSearchURL() || oldQuery !== canonicalURL(location.href)?.search) typedQuery = null;
          void updateSearch();
          return result;
        };
      }
      window.navigation?.addEventListener('navigate', event => {
        if (blocksDestination(event.destination?.url) && event.cancelable) event.preventDefault();
      });
      for (const type of ['popstate', 'pageshow']) window.addEventListener(type, () => {
        typedQuery = null;
        void updateSearch(true);
      }, true);
      window.addEventListener('online', () => { void updateSearch(true); });
      const initialize = () => {
        for (const script of [...document.querySelectorAll('script[type="application/json"]')].slice(0, 160)) parseJSON(script.textContent);
        // The document-end compatibility bridge binds the native document ID.
        setTimeout(() => { void updateSearch(true); }, 0);
      };
      document.documentElement.dataset.vigilInstagramReferenceSearch = isSearchURL() ? 'pending' : '';
      if (!isSearchURL()) delete document.documentElement.dataset.vigilInstagramReferenceSearch;
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', initialize, { once: true });
      else initialize();
    })();
    """#

    static let instagramSingleReelGuard = #"""
    (() => {
      if (window.__vigilInstagramSingleReelInstalled) return;
      window.__vigilInstagramSingleReelInstalled = true;
      const mediaRoute = (value) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return null;
          const story = url.pathname.match(/^\/stories\/([a-z0-9._]+)\/([0-9]+)\/?$/i);
          if (story) return { kind: 'story', id: `${story[1].toLowerCase()}/${story[2]}` };
          const match = url.pathname.match(/^\/(?:[a-z0-9._]+\/)?(reel|reels|p)\/([A-Za-z0-9_-]+)\/?$/i);
          if (!match) return null;
          const kind = match[1].toLowerCase() === 'p' ? 'p' : 'reel';
          const index = url.searchParams.get('img_index');
          // The Direct target is a decimal media ID plus an optional owner ID.
          // Keep it as a string, since these IDs exceed Number.MAX_SAFE_INTEGER.
          const child = kind === 'p' && url.searchParams.get('carousel_share_child_media_id')
            ?.match(/^([0-9]{1,24})(?:_[0-9]{1,24})?$/)?.[1];
          return { kind, id: match[2], child, slide: kind === 'p' && /^(?:[1-9]\d?|100)$/.test(index) ? Number(index) : 0 };
        } catch (_) { return null; }
      };
      let pinnedID = '';
      let pinnedKind = '';
      // Instagram uses /p/, /reel/ and username-prefixed permalinks for the
      // same shortcode, including inside an opened video's own article.
      const matchesPinnedItem = route => Boolean(route && route.id === pinnedID
        && (route.kind === pinnedKind || ['p', 'reel'].includes(route.kind) && ['p', 'reel'].includes(pinnedKind)));
      let pinnedURL = '';
      const replacePinnedRoute = history.replaceState.bind(history);
      let pinnedVideo = null;
      let pinnedSource = '';
      let pinnedCard = null;
      let pinnedImageSource = '';
      let mediaSources = new WeakMap();
      let postCarousel = null;
      let initialSlide = null;
      // Direct often replaces target_url with a bare permalink before the
      // viewer mounts. Recover only an unambiguous share of this exact post
      // from the already-loaded attachment records. Never read message text.
      const directChildFor = code => {
        try {
          const source = window.require('PolarisRelayEnvironment').getStore().getSource();
          const targets = new Set();
          for (const id of source.getRecordIDs().slice(-12000)) {
            const record = source.get(id);
            if (record?.__typename !== 'SlideMessageStandardXMA' || typeof record.target_url !== 'string'
                || !record.target_url.includes('/p/' + code + '/')) continue;
            const route = mediaRoute(record.target_url);
            if (route?.kind === 'p' && route.id === code) targets.add(route.child || '');
            if (targets.size > 1) return null;
          }
          return targets.values().next().value;
        } catch (_) { return null; }
      };
      const beginPostSelection = route => {
        if (route?.kind !== 'p') return;
        const intent = sharedIntent && Date.now() - sharedIntent.at < 10000 ? sharedIntent : null;
        const shared = intent?.route?.id === route.id ? intent.route : null;
        const index = shared?.slide || route.slide || (incoming?.id === route.id && incoming.slide);
        const child = shared?.child || route.child || (incoming?.id === route.id && incoming.child)
          || (!index && intent && (!intent.route || shared) && directChildFor(route.id));
        const origin = intent?.origin;
        const preview = origin?.closest?.('a[href], [role="button"]')?.querySelector('img') || origin?.closest?.('img');
        if (!child && !index && !preview) return;
        initialSlide = { child, index, preview: preview?.currentSrc || preview?.src, until: performance.now() + 5000 };
      };
      // The sender chooses the opening position only. A real gesture always wins.
      for (const type of ['touchstart','pointerdown','wheel','keydown']) {
        window.addEventListener(type, () => { initialSlide = null; }, { capture: true, passive: true });
      }
      let postLayoutCaptured = false;
      let captionRequest = null;
      let expandedCaption = null;
      let captionViewport = null;
      let captionDrag = null;
      const captionSelector = '[data-testid*="caption" i], [itemprop="caption"], [aria-label="Caption" i]';
      let alignedPermalinkCards = new WeakSet();
      const sharedStoryKey = 'vigil.instagram.shared-story.v1';
      let sharedStory = null;
      try { sharedStory = JSON.parse(sessionStorage.getItem(sharedStoryKey) || 'null'); } catch (_) {}
      const incoming = window.__vigilInstagramIncomingSharedURL
        ? mediaRoute(window.__vigilInstagramIncomingSharedURL) : null;
      if (incoming?.kind === 'story' && mediaRoute(location.href)?.id === incoming.id) {
        sharedStory = { id: incoming.id, at: Date.now() };
      }
      let sharedIntent = null;
      let directPress = null;
      let modalContext = null;
      let viewerOrigin = null;
      let viewerBackground = null;
      let viewerExistingPanels = null;
      let sheetOpeningUntil = 0;
      let sheetClosingUntil = 0;
      let sheetWasVisible = false;
      let sheetTransitionTimer = 0;
      let viewerOpeningUntil = 0;
      let viewerTransitionTimer = 0;
      let directPath = '';
      const directThreadPath = value => {
        if (!value) return '';
        try {
          const url = new URL(value, location.href);
          return url.origin === location.origin && /^\/direct\/t\/[A-Za-z0-9_-]+\/?$/.test(url.pathname) ? url.pathname : '';
        } catch (_) { return ''; }
      };
      let lastDirectThreadPath = directThreadPath(location.href);
      let concealmentScope = null;
      const classifications = new Map();
      const mark = (node, name, value) => {
        if (!classifications.has(node)) classifications.set(node, new Set());
        classifications.get(node).add(name);
        if (node.getAttribute(name) !== value) node.setAttribute(name, value);
      };
      const releaseClassifications = (outside = null) => {
        classifications.forEach((names, node) => {
          if (outside?.contains(node)) return;
          names.forEach(name => node.removeAttribute(name));
          classifications.delete(node);
        });
      };
      const scopeConcealment = () => {
        // A permalink can commit before its portal mounts, or remain in
        // history after the portal closes. Neither interval owns the chat DOM.
        const retainedDirect = directPath && (viewerBackground?.isConnected || viewerOrigin?.isConnected);
        const next = modalContext || (retainedDirect ? null : document.documentElement);
        if (concealmentScope !== next) concealmentScope?.removeAttribute('data-vigil-single-reel-scope');
        concealmentScope = next;
        // A Direct photo overlay must never conceal the retained conversation.
        // Cards recycled out of that overlay lose their viewer classification.
        releaseClassifications(next);
        next?.setAttribute('data-vigil-single-reel-scope', pinnedKind);
      };
      let gesture = null;
      let pointerGesture = null;
      const touchPointers = new Set();
      const lockedScroll = new Map();
      // Cache the complete native gesture state, including scrolling sheets.
      let nativeScrollState = '';
      let suggestedReelsRoot = null;
      const publishSuggestedReelsBlock = () => {
        const returnPath = directThreadPath(directPath) || directThreadPath(sharedIntent?.source)
          || directThreadPath(location.href) || lastDirectThreadPath;
        try { window.webkit?.messageHandlers?.vigil?.postMessage({type: 'instagramSuggestedReels',
          returnPath, documentID: String(window.__vigilDocumentID || '')}); } catch (_) {}
      };
      const nativeGestureRegion = (node, requireForeground = false) => {
        if (!(node instanceof Element) || !activeModal(node)) return null;
        const box = node.getBoundingClientRect(), viewport = window.visualViewport;
        const width = innerWidth, height = innerHeight;
        const offsetLeft = viewport?.offsetLeft || 0, offsetTop = viewport?.offsetTop || 0;
        const visibleWidth = viewport?.width || width, visibleHeight = viewport?.height || height;
        const left = Math.max(box.left, offsetLeft), top = Math.max(box.top, offsetTop);
        const right = Math.min(box.right, offsetLeft + visibleWidth), bottom = Math.min(box.bottom, offsetTop + visibleHeight);
        if (right <= left || bottom <= top) return null;
        if (requireForeground) {
          // elementFromPoint uses layout-viewport client coordinates. A
          // keyboard-panned visual viewport need not begin at (0, 0).
          const foreground = document.elementFromPoint((left + right) / 2, (top + bottom) / 2);
          if (!foreground || (foreground !== node && !node.contains(foreground))) return null;
        }
        const scale = width / visibleWidth;
        return [(left - offsetLeft) * scale / width, (top - offsetTop) * scale / height,
          (right - left) * scale / width, (bottom - top) * scale / height];
      };
      const reportNativeScrollLock = (locked, force = false) => {
        const sheets = locked ? [...document.querySelectorAll(
          '[data-vigil-instagram-comments-sheet="true"]'
        ), ...commentsDismissControls(),
          ...allRecipientSheets(),
          ...document.querySelectorAll('input, textarea, [contenteditable="true"], [role="slider"]')] : [];
        const scrollingRegions = [...new Set(sheets)].map(node => nativeGestureRegion(node, true)).filter(Boolean).slice(0, 24);
        const activationRegions = locked ? [...document.querySelectorAll('button, [role="button"], a[href]')]
          .filter(control => sheetOpeningControl(control) || viewerClosingControl(control))
          .map(control => nativeGestureRegion(control, true)).filter(Boolean).slice(0, 24) : [];
        // Caption gestures only change the text box's offset. An activation
        // region lets WebKit deliver taps and touch events without opening the rail.
        const captionRegion = locked && nativeGestureRegion(captionViewport?.source, true);
        if (captionRegion) activationRegions.unshift(captionRegion);
        activationRegions.length = Math.min(activationRegions.length, 24);
        const carouselRegions = locked && postCarousel && !postCarousel.rejected
          ? [nativeGestureRegion(postCarousel.viewport)].filter(Boolean) : [];
        const diagnostics = window.__vigilInstagramDiagnostics === true ? {
          pinned: Boolean(pinnedID), kind: pinnedKind, layoutCaptured: postLayoutCaptured,
          cardConnected: Boolean(pinnedCard?.isConnected), cardExact: Boolean(pinnedCard && exactPostCard(pinnedCard)),
          cardMarker: pinnedCard?.getAttribute('data-vigil-single-reel-card') || '',
          carousel: postCarousel ? { rejected: postCarousel.rejected, trackConnected: postCarousel.track.isConnected,
            images: postCarousel.manifest?.image.size || 0, videos: postCarousel.manifest?.video.size || 0 } : null,
          media: [...(pinnedCard?.querySelectorAll('img,video') || [])].slice(0, 16).map(media => {
            const remembered = mediaSources.get(media), box = media.getBoundingClientRect();
            return { tag: media.tagName, size: [Math.round(box.width), Math.round(box.height)], content: contentMedia(media),
              inTrack: Boolean(postCarousel?.track.contains(media)), remembered: Boolean(remembered),
              rejected: remembered?.rejected === true, cardMatches: cardFor(media) === pinnedCard,
              rememberedCardMatches: remembered?.card === pinnedCard, sourceMatches: remembered?.source === mediaSource(media) };
          })
        } : undefined;
        const state = JSON.stringify({ locked, scrollingRegions, carouselRegions, activationRegions, viewportSize: [innerWidth, innerHeight],
          ...(diagnostics ? { diagnostics } : {}) });
        if (!force && nativeScrollState === state) return;
        nativeScrollState = state;
        try {
          window.webkit?.messageHandlers?.vigil?.postMessage({
            type: 'reelScrollLock', locked, scrollingRegions, carouselRegions, activationRegions, viewportSize: [innerWidth, innerHeight],
            documentID: String(window.__vigilDocumentID || ''), ...(diagnostics ? { diagnostics } : {})
          });
        } catch (_) {}
      };
      const style = document.createElement('style');
      style.textContent = `
        [data-vigil-instagram-suggested-reels="blocked"] {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        html[data-vigil-single-reel]:not(:has([data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"])),
        html[data-vigil-single-reel] body *:where(:not(
          [data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-comments-sheet="true"] *,
          [data-vigil-instagram-recipient-sheet="true"], [data-vigil-instagram-recipient-sheet="true"] *,
          :has([data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"])
        )) {
          touch-action: pinch-zoom !important;
          overscroll-behavior: none !important;
        }
        :is([data-vigil-single-reel-scope="p"], [data-vigil-single-reel-scope="story"]) video:not([data-vigil-single-reel-media="allowed"]) {
          visibility: hidden !important;
        }
        :is([data-vigil-single-reel-scope="p"], [data-vigil-single-reel-scope="story"]) img[data-vigil-single-reel-media="blocked"] {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        :is([data-vigil-single-reel-scope="p"], [data-vigil-single-reel-scope="story"]) [data-vigil-single-reel-card="blocked"],
        :is([data-vigil-single-reel-scope="p"], [data-vigil-single-reel-scope="story"]) [data-vigil-single-reel-card="blocked"] * {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        html[data-vigil-single-reel] [data-vigil-single-reel-scroll] {
          overflow-y: hidden !important;
          overscroll-behavior-y: none !important;
          scroll-snap-type: none !important;
        }
        /* Instagram's web carousel can add desktop arrow buttons over the
           touch surface. Leave them reachable for keyboard and VoiceOver. */
        :is(
          html[data-vigil-single-reel-kind="p"] [data-vigil-single-reel-card="allowed"]:has([data-vigil-single-reel-carousel]),
          html[data-vigil-single-reel-kind="p"] :is(article,[role="article"]) :has(> [role="presentation"] ul > li img),
          article [aria-roledescription="carousel" i], [role="article"] [aria-roledescription="carousel" i]
        ) :is(button, [role="button"]):is(
          [aria-label="Next" i], [aria-label="Previous" i], [aria-label="Next photo" i], [aria-label="Previous photo" i], [aria-label="Go back" i],
          :has(:is([aria-label="Next" i], [aria-label="Previous" i], [aria-label="Next photo" i], [aria-label="Previous photo" i]))
        ):not(:has(video, button, [role="button"])):not(:focus-visible) {
          opacity: 0 !important;
          pointer-events: none !important;
        }
        html[data-vigil-single-reel-kind="p"]:has([data-vigil-single-reel-carousel]),
        html[data-vigil-single-reel-kind="p"] :is(
          [data-vigil-single-reel-carousel], [data-vigil-single-reel-carousel] *,
          :has([data-vigil-single-reel-carousel])
        ) {
          touch-action: pan-x pinch-zoom !important;
        }
        html[data-vigil-single-reel]:has([data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]),
        html[data-vigil-single-reel] body:has([data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]),
        html[data-vigil-single-reel] body *:has([data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]) {
          /* Instagram can restrict the ancestor path itself. An exception must
             override that path as well as our own rule. Native and event pan
             boundaries still contain every gesture starting in the Reel. */
          touch-action: auto !important;
          overscroll-behavior-y: contain !important;
        }
        html[data-vigil-single-reel] [data-vigil-instagram-comments-sheet="true"],
        html[data-vigil-single-reel] [data-vigil-instagram-comments-sheet="true"] * {
          /* Keep Instagram's own drag-handle touch-action and list scroller.
             Making every descendant a native pan target cancels drawer drags. */
          overscroll-behavior-y: contain !important;
        }
        html[data-vigil-single-reel] [data-vigil-instagram-recipient-sheet="true"],
        html[data-vigil-single-reel] [data-vigil-instagram-recipient-sheet="true"] * {
          touch-action: auto !important;
        }
        html[data-vigil-single-reel] [data-vigil-instagram-recipient-sheet="true"] {
          overscroll-behavior: contain !important;
        }
        html[data-vigil-single-reel] [data-vigil-instagram-caption-viewport] {
          box-sizing: border-box !important;
          display: block !important;
          min-block-size: 0 !important;
          max-block-size: var(--vigil-caption-height) !important;
          overflow-y: auto !important;
          overflow-wrap: anywhere;
          translate: var(--vigil-caption-translate, 0 0) !important;
          overflow-anchor: none !important;
        }
        html[data-vigil-single-reel] [data-vigil-instagram-caption-viewport],
        html[data-vigil-single-reel] [data-vigil-instagram-caption-viewport] * {
          touch-action: none !important;
          overscroll-behavior: none !important;
        }
        [data-vigil-instagram-caption-viewport="post"] {
          background-color: rgb(var(--ig-primary-background, 255, 255, 255));
          color: rgb(var(--ig-primary-text, 0, 0, 0));
        }
        [data-vigil-instagram-caption-viewport="reel"] {
          color: white;
          background-color: rgb(0 0 0 / 62%);
          border-radius: 8px;
          backdrop-filter: blur(10px);
        }
      `;
      document.documentElement.appendChild(style);
      const reset = () => {
        clearCaptionViewport();
        captionRequest = null;
        expandedCaption = null;
        captionDrag = null;
        alignedPermalinkCards = new WeakSet();
        pinnedID = '';
        pinnedKind = '';
        pinnedURL = '';
        pinnedVideo = null;
        pinnedSource = '';
        pinnedCard = null;
        pinnedImageSource = '';
        mediaSources = new WeakMap();
        postCarousel = null;
        initialSlide = null;
        carouselManifestRefreshed = false;
        freshCarouselManifest = null;
        postLayoutCaptured = false;
        modalContext = null;
        viewerOrigin = null;
        viewerBackground = null;
        viewerExistingPanels = null;
        sheetOpeningUntil = sheetClosingUntil = 0;
        sheetWasVisible = false;
        clearTimeout(sheetTransitionTimer);
        sheetTransitionTimer = 0;
        viewerOpeningUntil = 0;
        clearTimeout(viewerTransitionTimer);
        viewerTransitionTimer = 0;
        sharedIntent = null;
        recipientRequestedUntil = 0;
        cancelAnimationFrame(viewerAcquisitionFrame);
        viewerAcquisitionFrame = 0;
        viewerAcquisitionUntil = 0;
        directPath = '';
        concealmentScope?.removeAttribute('data-vigil-single-reel-scope');
        concealmentScope = null;
        releaseClassifications();
        gesture = null;
        pointerGesture = null;
        touchPointers.clear();
        lockedScroll.forEach((_, node) => node.removeAttribute('data-vigil-single-reel-scroll'));
        lockedScroll.clear();
        document.querySelectorAll('[data-vigil-single-reel-carousel]').forEach(node => node.removeAttribute('data-vigil-single-reel-carousel'));
        document.querySelectorAll('[data-vigil-single-reel-media]').forEach(node => node.removeAttribute('data-vigil-single-reel-media'));
        document.querySelectorAll('[data-vigil-single-reel-card]').forEach(node => node.removeAttribute('data-vigil-single-reel-card'));
        delete document.documentElement.dataset.vigilSingleReel;
        delete document.documentElement.dataset.vigilSingleReelKind;
        reportNativeScrollLock(false);
      };
      const activeModal = node => {
        if (!node?.isConnected) return false;
        // React retains the dialog while hiding its portal ancestor on close.
        // A retained viewer must not keep the Direct thread pinned or hidden.
        for (let ancestor = node; ancestor; ancestor = ancestor.parentElement) {
          if (ancestor.hidden || ancestor.getAttribute('aria-hidden') === 'true'
              || getComputedStyle(ancestor).display === 'none'
              || getComputedStyle(ancestor).visibility === 'hidden'
              || Number(getComputedStyle(ancestor).opacity) <= 0.02) return false;
        }
        return true;
      };
      const activeViewer = node => {
        if (!activeModal(node)) return false;
        // Closing animations can retain an otherwise visible portal offscreen.
        const box = node.getBoundingClientRect();
        return box.width > 0 && box.height > 0 && box.right > 0 && box.bottom > 0
          && box.left < innerWidth && box.top < innerHeight;
      };
      const snapRailRoots = new WeakSet();
      const foregroundSnapRail = (onlyRoot = null) => {
        // The live mobile Direct viewer is a deeply nested, static flex rail:
        // y-mandatory snapping, viewport-sized snap cards and a transparent
        // interaction layer beside each video. It has no dialog semantics.
        for (const video of (onlyRoot || document).querySelectorAll('video')) {
          if (!activeViewer(video) || inSheet(video)) continue;
          const box = video.getBoundingClientRect(), viewport = window.visualViewport;
          const x = viewport?.offsetLeft || 0, y = viewport?.offsetTop || 0;
          const width = viewport?.width || innerWidth, height = viewport?.height || innerHeight;
          const left = Math.max(box.left, x), top = Math.max(box.top, y);
          const right = Math.min(box.right, x + width), bottom = Math.min(box.bottom, y + height);
          if (box.width < innerWidth * .72 || box.height < innerHeight * .45 || right <= left || bottom <= top) continue;
          let card = null;
          for (let node = video.parentElement; node && node !== document.body; node = node.parentElement) {
            const style = getComputedStyle(node), bounds = node.getBoundingClientRect();
            if (!card && /(?:start|center|end)/.test(style.scrollSnapAlign)
                && bounds.width >= innerWidth * .72 && bounds.height >= innerHeight * .45) card = node;
            if (!card || !/^(?:y|both)(?:\s|$)/.test(style.scrollSnapType) || !/auto|scroll/.test(style.overflowY)
                || onlyRoot && node !== onlyRoot || !activeViewer(node)
                || bounds.width < innerWidth * .72 || bounds.height < innerHeight * .6
                || node.querySelector('[role="log"], [role="grid"][aria-label*="message" i]')) continue;
            const foreground = [[.5,.1],[.25,.5],[.75,.5]].some(([px, py]) => {
              const hit = document.elementFromPoint(left + (right - left) * px, top + (bottom - top) * py);
              return hit && card.contains(hit) && !inSheet(hit);
            });
            if (foreground) return { root: node, card, video };
          }
        }
        return null;
      };
      const activeSharedViewer = node => activeViewer(node)
        && (!snapRailRoots.has(node) || Boolean(foregroundSnapRail(node)));
      const syncRoute = () => {
        if (pinnedID && directPath && location.pathname.startsWith('/direct/')
            && location.pathname !== directPath) reset();
        const route = mediaRoute(location.href);
        if (route && !pinnedID && sharedIntent) {
          // History wrappers must not discard the activation's chat boundary.
          directPath = sharedIntent.source;
          viewerOrigin = sharedIntent.origin;
          viewerBackground = sharedIntent.background;
          viewerExistingPanels = sharedIntent.existingPanels;
        }
        // Closing a comments/post portal can return the original media to its
        // article without changing the item URL. Keep observing the live page.
        if (route && modalContext && !activeSharedViewer(modalContext)) modalContext = null;
        if (route && !modalContext) {
          const modal = foregroundModal(sharedIntent?.origin || viewerOrigin, sharedIntent?.background || viewerBackground);
          modalContext = modal;
        }
        if (!route && !pinnedID && location.pathname.startsWith('/direct/')) {
          const rail = foregroundSnapRail();
          if (rail) {
            modalContext = rail.root;
            snapRailRoots.add(rail.root);
            pinnedID = sharedIntent?.route?.id || 'direct-modal';
            pinnedKind = 'reel';
            pinnedURL = location.href;
            directPath = sharedIntent?.source || location.pathname;
            viewerOrigin = sharedIntent?.origin || null;
            viewerBackground = sharedIntent?.background || null;
            viewerExistingPanels = sharedIntent?.existingPanels || foregroundModal(null, null, true);
            viewerOpeningUntil = Date.now() + 1500;
            lockedScroll.set(rail.root, rail.root.scrollTop);
            sharedIntent = null;
          }
        }
        const sharedStoryRoute = route?.kind === 'story' && ((pinnedKind === 'story' && pinnedID === route.id)
          || (sharedStory?.id === route.id && Number.isFinite(sharedStory.at)
            && Date.now() >= sharedStory.at && Date.now() - sharedStory.at < 30 * 60 * 1000));
        // Explicitly opened Direct shares may keep the thread URL. Bind only
        // the clicked item once its own fullscreen viewer is present.
        if (!route && location.pathname.startsWith('/direct/') && sharedIntent
            && sharedIntent.source === location.pathname && Date.now() - sharedIntent.at < 10000) {
          const modal = foregroundModal(sharedIntent.origin, sharedIntent.background);
          modalContext = modal && (sharedIntent.route || modal !== sharedIntent.previousModal) ? modal : null;
          if (modalContext) {
            const route = sharedIntent.route || [...modalContext.querySelectorAll('a[href]')]
              .map(link => mediaRoute(link.href)).find(Boolean);
            beginPostSelection(route);
            pinnedID = route?.id || 'direct-modal';
            pinnedKind = route?.kind || (modalContext.querySelector('video') ? 'reel' : 'p');
            pinnedURL = location.href;
            directPath = sharedIntent.source;
            viewerOrigin = sharedIntent.origin;
            viewerBackground = sharedIntent.background;
            viewerExistingPanels = sharedIntent.existingPanels;
            viewerOpeningUntil = Date.now() + 1500;
            sharedIntent = null;
          }
        }
        const sheetContinuation = !route && pinnedID && modalContext && location.pathname.startsWith('/direct/')
          && continueViewerThroughSheet();
        const openingContinuation = !route && pinnedID && modalContext && location.pathname.startsWith('/direct/')
          && !activeSharedViewer(modalContext) && Date.now() < viewerOpeningUntil;
        if (openingContinuation && !viewerTransitionTimer) {
          // Lazy hydration can replace the just-opened portal across render
          // frames. Preserve the existing pin, with an explicit expiry check.
          viewerTransitionTimer = setTimeout(() => { viewerTransitionTimer = 0; reconcile(); }, Math.max(0, viewerOpeningUntil - Date.now()));
        } else if (activeSharedViewer(modalContext)) {
          clearTimeout(viewerTransitionTimer);
          viewerTransitionTimer = 0;
        }
        if (!route && pinnedID && modalContext && (!modalContext.isConnected
            || (sheetContinuation || openingContinuation) && !activeSharedViewer(modalContext)) && location.pathname.startsWith('/direct/')) {
          // React may replace the portal as well as the player. Transfer only
          // to another foreground viewer, never to the retained chat dialog.
          const replacement = foregroundModal(viewerOrigin, viewerBackground);
          // A sheet can cover the rail while leaving one of its positioned
          // video wrappers exposed. That descendant is the same viewer, not
          // a replacement; transferring to it would stop owning the rail.
          if (replacement && (!modalContext.isConnected || !modalContext.contains(replacement))) modalContext = replacement;
        }
        // A player can briefly have no media during a React remount. Its
        // visible viewer, rather than a video URL or dimensions, owns the lock.
        const viewerStillOpen = pinnedID && modalContext && (activeSharedViewer(modalContext) || sheetContinuation || openingContinuation);
        if (!route && viewerStillOpen && location.pathname.startsWith('/direct/')) {
          document.documentElement.dataset.vigilSingleReel = pinnedID;
          document.documentElement.dataset.vigilSingleReelKind = pinnedKind;
          scopeConcealment();
          reportNativeScrollLock(true);
          return true;
        }
        if (route && pinnedID && !matchesPinnedItem(route) && pinnedURL) {
          // History traversal can activate entries created before this viewer
          // opened. Keep the same item even when no pushState call occurs.
          try { replacePinnedRoute(history.state, '', pinnedURL); } catch (_) {}
          return true;
        }
        if (!route || (route.kind === 'story' && !sharedStoryRoute)) {
          if (pinnedID) reset();
          return false;
        }
        if (!pinnedID) {
          beginPostSelection(route);
          pinnedID = route.id;
          pinnedKind = route.kind;
          directPath = sharedIntent?.source || '';
        }
        if (!pinnedURL) pinnedURL = location.href;
        document.documentElement.dataset.vigilSingleReel = pinnedID;
        document.documentElement.dataset.vigilSingleReelKind = pinnedKind;
        scopeConcealment();
        reportNativeScrollLock(true);
        return true;
      };
      const fullScreenMedia = media => {
        const rect = media.getBoundingClientRect();
        return activeModal(media)
          && rect.width >= innerWidth * 0.72
          && rect.height >= innerHeight * 0.72
          && rect.right > innerWidth * 0.12
          && rect.left < innerWidth * 0.88
          && rect.bottom > innerHeight * 0.12
          && rect.top < innerHeight * 0.88;
      };
      const foregroundModal = (origin = null, background = null, collectExisting = false) => {
        if (!collectExisting) {
          const rail = foregroundSnapRail();
          if (rail) {
            snapRailRoots.add(rail.root);
            if (pinnedID && pinnedKind === 'reel' && !lockedScroll.has(rail.root)) lockedScroll.set(rail.root, rail.root.scrollTop);
            return rail.root;
          }
        }
        // React can move the activated preview into its viewer. Only exclude
        // the origin while it still belongs to the captured conversation.
        if (background && !background.contains(origin)) origin = null;
        const containsConversation = node => node === background || background && node.contains(background);
        const conversationRoots = [...document.querySelectorAll('[role="log"], [role="grid"][aria-label*="message" i], textarea, input, [contenteditable="true"], [role="textbox"]')]
          .filter(node => node.matches('[role="log"], [role="grid"][aria-label*="message" i]')
            || node.matches('[role="textbox"][contenteditable="true"]')
              && !node.matches(recipientSearchSelector)
              && !/comment/i.test(node.getAttribute('aria-label') || node.getAttribute('aria-placeholder') || node.getAttribute('data-placeholder') || '')
            || /^message(?:\.{3}|…)?$/i.test(String(node.getAttribute('aria-label') || node.getAttribute('placeholder') || '').trim()));
        const ownsConversation = node => conversationRoots.some(root => node === root || node.contains(root));
        const coversConversation = node => {
          if (!background || background.isConnected && !background.contains(node)) return true;
          const viewport = window.visualViewport;
          const left = viewport?.offsetLeft || 0, top = viewport?.offsetTop || 0;
          const width = viewport?.width || innerWidth, height = viewport?.height || innerHeight;
          if ([.05, .95].every(y => {
            const front = document.elementFromPoint(left + width / 2, top + height * y);
            return front && node.contains(front);
          })) return true;
          // A newly mounted full-viewport fixed portal can still be scaling
          // into view. Its layout covers the chat; an existing or recycled
          // message scroller does not become a viewer by having a transform.
          const style = getComputedStyle(node);
          let scalingIntoView = false;
          try {
            const matrix = new DOMMatrixReadOnly(style.transform);
            scalingIntoView = Math.abs(matrix.a) > 0 && Math.abs(matrix.a) < .999
              && Math.abs(matrix.d) > 0 && Math.abs(matrix.d) < .999;
          } catch (_) {}
          return scalingIntoView && style.position === 'fixed'
            && Math.abs(parseFloat(style.top)) <= 1 && Math.abs(parseFloat(style.left)) <= 1
            && node.clientWidth >= innerWidth * .95 && node.clientHeight >= innerHeight * .95;
        };
        const eligible = node => !ownsConversation(node) && (collectExisting
          || !sharedIntent?.existingPanels?.has(node) && !viewerExistingPanels?.has(node) && coversConversation(node));
        // Snapshot every existing media viewport at press time. A clicked
        // permalink or lazy attachment must never promote that same chat
        // scroller into a viewer, including after the actual overlay closes.
        const existing = collectExisting ? new Set() : null;
        const checkedPortals = new Set();
        const containsUnexpandedOrigin = node => node.contains(origin) && !(background?.contains(node)
          && (/^(fixed|absolute)$/.test(getComputedStyle(node).position) || getComputedStyle(node).transform !== 'none'));
        const viewerSize = node => {
          const box = node.getBoundingClientRect(), style = getComputedStyle(node);
          // A fresh chat's portal can animate from scale(0). Once it paints,
          // its full layout box already identifies the viewer; don't leave the
          // first swipes unguarded until the animation reaches 60–72% size.
          return sharedIntent && style.transform !== 'none' && /^(fixed|absolute)$/.test(style.position)
            ? { width: Math.max(box.width, node.clientWidth), height: Math.max(box.height, node.clientHeight) } : box;
        };
        const dialogs = [...document.querySelectorAll(
          '[role="dialog"]:not([aria-hidden="true"]):has(video, img), [aria-modal="true"]:not([aria-hidden="true"]):has(video, img)'
        )].filter(modal => eligible(modal) && activeViewer(modal) && !inSheet(modal) && !containsUnexpandedOrigin(modal) && !containsConversation(modal)
          && ([...modal.querySelectorAll('video, img')].some(fullScreenMedia)
            || (viewerSize(modal).width >= innerWidth * 0.72
              && viewerSize(modal).height >= innerHeight * 0.6
              && [...modal.querySelectorAll('video, img')].some(media => {
                if (!activeModal(media) || inSheet(media)) return false;
                const box = media.getBoundingClientRect();
                return media instanceof HTMLVideoElement || box.width >= 180 && box.height >= 140;
              }))));
        // Direct itself may be exposed as a dialog and contain every message
        // attachment. Pin the innermost active media dialog so closing its
        // viewer releases the retained chat instead of keeping the whole
        // conversation classified as the selected Reel.
        const depth = node => {
          let value = 0;
          for (; node; node = node.parentElement) value++;
          return value;
        };
        dialogs.sort((a, b) => depth(b) - depth(a));
        if (collectExisting) dialogs.forEach(modal => existing.add(modal));
        else if (dialogs.length) return dialogs[0];
        // Recent Direct viewers use an anonymous fixed portal, without dialog
        // semantics. The message thread itself must remain scrollable.
        const ordinaryPost = !directPath && !sharedIntent && mediaRoute(location.href)?.kind === 'p';
        for (const media of document.querySelectorAll('video, img')) {
          if (!activeModal(media) || inSheet(media)) continue;
          // Tall, absolutely positioned profile carousel slots meet the size
          // heuristic for an anonymous Direct viewer. Start the portal search
          // outside the article, including its positioned viewport wrappers.
          const article = ordinaryPost && media.closest('article,[role="article"]');
          const slot = article && media.closest('ul > li,ol > li');
          const mediaBox = media.getBoundingClientRect();
          if (!(media instanceof HTMLVideoElement) && (mediaBox.width < 180 || mediaBox.height < 140)) continue;
          for (let node = slot && article.contains(slot) ? article.parentElement : media.parentElement; node && node !== document.body; node = node.parentElement) {
            if (checkedPortals.has(node)) continue;
            checkedPortals.add(node);
            const box = node.getBoundingClientRect();
            const position = getComputedStyle(node).position;
            const viewportPortal = position === 'fixed' || (position === 'absolute'
              && box.top <= innerHeight * 0.2 && box.bottom >= innerHeight * 0.8
              && box.height <= innerHeight * 1.25);
            if (viewportPortal && eligible(node) && activeViewer(node) && !inSheet(node) && !containsUnexpandedOrigin(node) && !containsConversation(node)
                && viewerSize(node).width >= innerWidth * 0.72 && viewerSize(node).height >= innerHeight * 0.6) {
              if (collectExisting) existing.add(node); else return node;
            }
          }
        }
        return existing;
      };
      const rememberShare = (value, origin = null) => {
        const route = mediaRoute(value);
        if (!route || !location.pathname.startsWith('/direct/')) return;
        if (sharedIntent?.source === location.pathname && Date.now() - sharedIntent.at < 10000
            && (!origin || origin === sharedIntent.origin || origin.contains(sharedIntent.origin) || sharedIntent.origin?.contains(origin))
            && (!sharedIntent.route || sharedIntent.route.id === route.id)) {
          if ((!sharedIntent.route?.slide && !sharedIntent.route?.child) || route.slide || route.child) sharedIntent.route = route;
        } else {
          const existingPanels = foregroundModal(null, null, true);
          sharedIntent = { route, origin, source: location.pathname, at: Date.now(), previousModal: existingPanels.values().next().value || null,
            existingPanels,
            background: origin?.closest('main, [role="main"], [role="dialog"], [aria-modal="true"]')
              || document.querySelector('main, [role="main"]') };
        }
        if (route.kind === 'story') {
          sharedStory = { id: route.id, at: Date.now() };
          try { sessionStorage.setItem(sharedStoryKey, JSON.stringify(sharedStory)); } catch (_) {}
        }
      };
      const rememberDirectActivation = target => {
        if (pinnedID || !location.pathname.startsWith('/direct/') || !(target instanceof Element)
            || inSheet(target) || target.closest('nav, [role="navigation"]')) return;
        const link = target.closest('a[href]');
        const route = mediaRoute(link?.href);
        if (link && link.getAttribute('href') !== '#' && !route) return;
        // Pointer release may open the viewer before click (including Vigil's
        // Direct quick-tap adapter). Keep the pre-activation portal snapshot.
        if (sharedIntent?.source === location.pathname && Date.now() - sharedIntent.at < 1500
            && (sharedIntent.origin === target || sharedIntent.origin?.contains(target)
              || target.contains(sharedIntent.origin))) {
          if (route && ((!sharedIntent.route?.slide && !sharedIntent.route?.child) || route.slide || route.child || sharedIntent.route.id !== route.id)) sharedIntent.route = route;
          return;
        }
        const existingPanels = foregroundModal(null, null, true);
        sharedIntent = { route, origin: target, source: location.pathname, at: Date.now(),
          previousModal: existingPanels.values().next().value || null,
          existingPanels,
          background: target.closest('main, [role="main"], [role="dialog"], [aria-modal="true"]') };
      };
      const cancelDirectDrag = (x, y) => {
        if (!pinnedID && directPress && Math.max(Math.abs(x - directPress.x), Math.abs(y - directPress.y)) > 6) {
          sharedIntent = null;
          directPress = null;
        }
      };
      window.__vigilInstagramSharedItem = Object.freeze({
        isSharedStory(value = location.href) {
          const route = mediaRoute(value);
          return route?.kind === 'story' && ((pinnedKind === 'story' && pinnedID === route.id)
            || (sharedStory?.id === route.id && Number.isFinite(sharedStory.at)
              && Date.now() >= sharedStory.at && Date.now() - sharedStory.at < 30 * 60 * 1000));
        },
        isPinnedStory() { return syncRoute() && pinnedKind === 'story'; },
        synchronizeNativeGestureGuard(force = true) {
          if (suggestedReelsRoot) { publishSuggestedReelsBlock(); reportNativeScrollLock(true, force); return; }
          // The first document-start message can precede native document-ID
          // binding. Replay the complete current state once the host is ready.
          reportNativeScrollLock(syncRoute(), force);
        },
        containmentState() {
          return { pinned: Boolean(pinnedID), kind: pinnedKind,
            viewer: Boolean(modalContext?.isConnected), awaitingViewer: Boolean(sharedIntent), suggestedBlocked: Boolean(suggestedReelsRoot),
            nativeGestureState: nativeScrollState ? JSON.parse(nativeScrollState) : null };
        },
        blocksDestination(value) { return blocksDestination(value); }
      });
      const blocksDestination = (value) => {
        if (!syncRoute() || value == null || value === '') return false;
        const route = mediaRoute(value);
        let reelsDestination = false;
        try { reelsDestination = /^\/reels\/?$/i.test(new URL(value, location.href).pathname); } catch (_) {}
        if (pinnedKind === 'story') {
          try {
            const url = new URL(value, location.href);
            if (/^\/stories(?:\/|$)/i.test(url.pathname) && (!route || route.id !== pinnedID)) return true;
          } catch (_) {}
        }
        return reelsDestination || Boolean(route && !matchesPinnedItem(route));
      };
      const cancel = event => {
        if (event.cancelable) event.preventDefault();
        event.stopImmediatePropagation();
      };
      const recipientSearchSelector = 'input[type="search"], input[placeholder*="search" i], input[aria-label*="search" i], input[name="queryBox"], [role="searchbox"], [role="textbox"][aria-label*="search" i], [contenteditable="true"][aria-label*="search" i], [contenteditable="true"][aria-placeholder*="search" i]';
      const knownRecipientSheets = new WeakSet();
      let recipientRequestedUntil = 0;
      const verifiedRecipientPanel = dialog => {
        if (!dialog || !activeModal(dialog) || (pinnedCard && dialog.contains(pinnedCard))
            || dialog === viewerBackground || dialog === sharedIntent?.background
            || modalContext && dialog.contains(modalContext)) return null;
        const bounds = dialog.getBoundingClientRect();
        if (bounds.width < 180 || bounds.height < 160) return null;
        if (bounds.top <= 1 && bounds.left <= 1 && bounds.right >= innerWidth - 1 && bounds.bottom >= innerHeight - 1) {
          const color = getComputedStyle(dialog).backgroundColor;
          if (!/^rgb\([^/]*\)$/.test(color) && !/(?:,|\/)\s*(?:1(?:\.0+)?|100%)\s*\)$/.test(color)) return null;
        }
        // Direct's retained thread can itself be a dialog with a Search box.
        // It is not a recipient sheet and must never exempt its opened media.
        if (dialog.matches('main, [role="main"]') || dialog.querySelector('main, [role="main"], article, [role="article"]')
            || [...dialog.querySelectorAll('video, img')].some(media => {
              if (!activeModal(media)) return false;
              // A landscape or not-yet-laid-out player is still a viewer.
              // Its height must never turn a retained Search box into a pan exception.
              if (media instanceof HTMLVideoElement) return true;
              const box = media.getBoundingClientRect();
              return box.width >= 180 && box.height >= 140;
            })) return null;
        // A Search subdialog and the horizontal people list can be siblings
        // inside one picker. The verified media-free outer dialog owns both.
        const owns = node => dialog.contains(node) && activeModal(node) && node.getClientRects().length > 0;
        if ([...dialog.querySelectorAll(recipientSearchSelector)].some(owns)) return dialog;
        // The shortlist initially exposes a Search button, then mounts the
        // real textbox on activation. Preserve that first native press/focus
        // lifecycle and never bind the picker as the shared-media viewer.
        const searchControl = [...dialog.querySelectorAll('button, [role="button"]')].some(control => {
          if (!owns(control)) return false;
          return [control, ...control.querySelectorAll('[aria-label], title')].some(node =>
            /\bsearch\b/i.test(node.getAttribute('aria-label') || node.textContent || ''));
        });
        return searchControl ? dialog : null;
      };
      const recipientSheet = target => {
        const selector = '[role="dialog"], [aria-modal="true"], [data-vigil-instagram-recipient-sheet]';
        for (let panel = target?.closest?.(selector); panel; panel = panel.parentElement?.closest(selector)) {
          if ((panel.matches('[role="dialog"], [aria-modal="true"]') || knownRecipientSheets.has(panel))
              && verifiedRecipientPanel(panel)) return panel;
        }
        return null;
      };
      const allRecipientSheets = () => [...document.querySelectorAll(
        '[role="dialog"], [aria-modal="true"], [data-vigil-instagram-recipient-sheet]'
      )].filter(panel => recipientSheet(panel) === panel);
      const normalizeRecipientSheets = () => {
        for (const dialog of document.querySelectorAll('[role="dialog"], [aria-modal="true"], [data-vigil-instagram-recipient-sheet]')) {
          if (recipientSheet(dialog) === dialog) {
            if (dialog.dataset.vigilInstagramRecipientSheet !== 'true') dialog.dataset.vigilInstagramRecipientSheet = 'true';
          }
          else dialog.removeAttribute('data-vigil-instagram-recipient-sheet');
        }
        // Send can mount an anonymous positioned panel, just as Comments can.
        // Require a real Send/Share activation or this same previously verified
        // root; a Search control in the retained conversation is insufficient.
        for (const search of [...document.querySelectorAll(recipientSearchSelector)].filter(activeViewer).slice(0, 32)) {
          if (recipientSheet(search)) continue;
          for (let panel = search.parentElement, depth = 0; panel && panel !== document.body && depth < 40;
            panel = panel.parentElement, depth++) {
            if (panel.matches('main, [role="main"], article, [role="article"], nav, [role="navigation"]')) break;
            if (Date.now() >= recipientRequestedUntil && !knownRecipientSheets.has(panel)) continue;
            const box = panel.getBoundingClientRect(), style = getComputedStyle(panel);
            const choices = panel.querySelector('input[type="radio"], input[type="checkbox"], [role="radio"], [role="checkbox"]');
            if (box.width < 180 || box.height < 160 || !(choices || /^(fixed|absolute)$/.test(style.position) || style.transform !== 'none')) continue;
            if (!verifiedRecipientPanel(panel)) continue;
            knownRecipientSheets.add(panel);
            if (panel.dataset.vigilInstagramRecipientSheet !== 'true') panel.dataset.vigilInstagramRecipientSheet = 'true';
            break;
          }
        }
      };
      const commentsDismissControl = target => {
        if (!document.querySelector('[data-vigil-instagram-comments-sheet="true"]')) return false;
        const control = target?.closest?.('button, [role="button"], a[href]');
        if (!control) return false;
        return [control, ...control.querySelectorAll('[aria-label], [aria-labelledby], title')].some(node => {
          const labelledBy = String(node.getAttribute('aria-labelledby') || '').trim().split(/\s+/)
            .map(id => document.getElementById(id)?.textContent || '').join(' ');
          const label = node.getAttribute('aria-label') || labelledBy.trim() || node.getAttribute('title')
            || (node === control || node.tagName.toLowerCase() === 'title' ? node.textContent : '') || '';
          return /^(close|dismiss|back)( comments)?$/i.test(String(label).replace(/\s+/g, ' ').trim());
        });
      };
      const commentsDismissControls = () => {
        if (![...document.querySelectorAll('[data-vigil-instagram-comments-sheet="true"]')].some(activeModal)) return [];
        // Some drawers put Close/Back beside the panel. Its existing JS press
        // exception must also reach the native boundary, including tap jitter.
        // Foreground geometry below excludes hidden and covered controls.
        return [...document.querySelectorAll('button, [role="button"], a[href]')].filter(control =>
          !control.closest('[data-vigil-instagram-comments-sheet="true"]') && commentsDismissControl(control));
      };
      const inSheet = target => target instanceof Element && (Boolean(target.closest(
        '[data-vigil-instagram-comments-sheet="true"], input, textarea, [contenteditable="true"], [role="slider"]'
      )) || Boolean(recipientSheet(target)) || commentsDismissControl(target));
      const scheduleSheetTransitionCheck = until => {
        clearTimeout(sheetTransitionTimer);
        sheetTransitionTimer = setTimeout(() => { sheetTransitionTimer = 0; reconcile(); }, Math.max(0, until - Date.now()));
      };
      const sheetOpeningControl = target => {
        const control = target?.closest?.('button, [role="button"], a[href]');
        if (!control || modalContext && !modalContext.contains(control)) return null;
        const labels = [control, ...control.querySelectorAll('[aria-label], title')].map(node =>
          String(node.getAttribute('aria-label') || node.textContent || '').replace(/\s+/g, ' ').trim());
        return labels.some(label => /^(?:(?:send|share)(?: (?:post|reel|video|to))?|comments?|view(?: all)?(?: \d+)? comments?)$/i.test(label)) ? control : null;
      };
      const rememberSheetOpening = target => {
        if (!pinnedID || !modalContext || !activeSharedViewer(modalContext) || inSheet(target) || !sheetOpeningControl(target)) return;
        const control = sheetOpeningControl(target);
        if ([control, ...control.querySelectorAll('[aria-label], title')].some(node =>
          /^(send|share)(?: (post|reel|video|to))?$/i.test(String(node.getAttribute('aria-label') || node.textContent || '').trim()))) {
          recipientRequestedUntil = Date.now() + 5000;
        }
        // A sheet may mount one render after Instagram aria-hides the viewer.
        // Retain this already-pinned item through that bounded presentation gap.
        sheetOpeningUntil = Date.now() + 1500;
        scheduleSheetTransitionCheck(sheetOpeningUntil);
      };
      const viewerClosingControl = target => {
        const control = target?.closest?.('button, [role="button"], a[href]');
        if (!pinnedID || !control || inSheet(target)) return null;
        if (!modalContext && !(pinnedKind === 'p' && control.closest('nav header, header nav'))) return null;
        return [control, ...control.querySelectorAll('[aria-label], title')].some(node =>
          /^(close|back|dismiss)( (reel|post|video))?$/i.test(String(node.getAttribute('aria-label') || node.textContent || '').trim())) ? control : null;
      };
      const rememberViewerClosing = target => {
        // The live viewer's Back control is a sibling of its scrolling rail.
        if (viewerClosingControl(target)) viewerOpeningUntil = 0;
      };
      const continueViewerThroughSheet = () => {
        const sheets = [...document.querySelectorAll('[data-vigil-instagram-comments-sheet="true"]'),
          ...allRecipientSheets()];
        const showing = sheets.some(sheet => sheet !== viewerBackground && !sheet.contains(viewerOrigin)
          && nativeGestureRegion(sheet, true));
        if (showing) {
          sheetWasVisible = true;
          sheetOpeningUntil = sheetClosingUntil = 0;
          clearTimeout(sheetTransitionTimer);
          sheetTransitionTimer = 0;
          return true;
        }
        if (sheetWasVisible) {
          sheetWasVisible = false;
          sheetClosingUntil = Date.now() + 1000;
          scheduleSheetTransitionCheck(sheetClosingUntil);
        }
        if (sheetClosingUntil && activeViewer(modalContext)) {
          sheetClosingUntil = 0;
          clearTimeout(sheetTransitionTimer);
          sheetTransitionTimer = 0;
        }
        // Keep identity and the native lock while a Send/comments portal hides
        // or remounts the Reel. A genuine close with no returning viewer expires
        // on the scheduled check, so the retained chat is never pinned forever.
        return Date.now() < Math.max(sheetOpeningUntil, sheetClosingUntil);
      };
      const restoreScroll = () => {
        const sheets = [...document.querySelectorAll('[data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]')]
          .filter(activeViewer);
        lockedScroll.forEach((position, node) => {
          if (!node.isConnected || (modalContext && !modalContext.contains(node)) || inSheet(node)) {
            node.removeAttribute('data-vigil-single-reel-scroll');
            lockedScroll.delete(node);
            return;
          }
          // Keyboard focus may scroll a shared ancestor to reveal the composer.
          // Freeze the Reel's own scroller, not a foreground sheet's ancestor.
          if (sheets.some(sheet => node.contains(sheet))) return;
          if (node.scrollTop !== position) node.scrollTop = position;
        });
      };
      const captureReelScroll = target => {
        if (pinnedKind !== 'reel') return;
        // Capture at input time, after Instagram has positioned the sent item.
        // Do not rewrite overflow/snap or freeze the player's startup layout.
        for (let node = target instanceof Element ? target : document.scrollingElement; node; node = node.parentElement) {
          if (node !== captionViewport?.source && node.scrollHeight > node.clientHeight && !lockedScroll.has(node)) {
            lockedScroll.set(node, node.scrollTop);
          }
        }
      };
      const allowsCarouselPan = target => pinnedKind === 'p' && postCarousel && !postCarousel.rejected
        && postCarousel.track.isConnected && exactPostCard(pinnedCard) && postCarousel.viewport.contains(target);
      const reelAdvanceControl = target => {
        const control = target?.closest?.('button, [role="button"], a[href]') || target;
        const labels = [control, ...control?.querySelectorAll?.('[aria-label]') || []];
        const advances = labels.some(node => /^(next|previous)( reel| post| story| photo| video)?$/i.test(
          node?.getAttribute?.('aria-label') || ''
        ));
        if (!advances) return null;
        // A photo dump is one post. Its own carousel arrows stay usable;
        // controls outside that card still lead into another item.
        const carouselArrow = labels.some(node => /^(next|previous)( photo)?$/i.test(node?.getAttribute?.('aria-label') || ''));
        return pinnedKind === 'p' && pinnedCard?.contains(control) && carouselArrow ? null : control;
      };
      const containPress = event => {
        if (!syncRoute() || inSheet(event.target)) return false;
        if (reelAdvanceControl(event.target)) { cancel(event); return true; }
        // These controls can open on pointer release rather than click. Keep
        // their complete press lifecycle; movement still meets the Reel guard.
        if (sheetOpeningControl(event.target) || viewerClosingControl(event.target)) return false;
        // Instagram's SwipeArea needs the complete start/move/end lifecycle.
        // Vertical movement and navigation to another post remain contained.
        if (allowsCarouselPan(event.target)) return false;
        if (pinnedKind === 'reel') {
          // Instagram arms its recommendation rail on press-and-hold. Stop the
          // press path before that timer starts; the ordinary click still
          // reaches the player and controls for taps.
          event.stopImmediatePropagation();
          return true;
        }
        const control = event.target?.closest?.('button, a[href], [role="button"]');
        if (control && !control.querySelector('video, img') && !mediaRoute(control.href)) return false;
        // A hold can arm Instagram's recommendation viewer before any move
        // event occurs. Keep press/release listeners away from the media while
        // retaining the browser's ordinary click for playback and pinch zoom.
        event.stopImmediatePropagation();
        return true;
      };
      const mediaSource = media => media.getAttribute('srcset') || media.getAttribute('src')
        || media.querySelector('source')?.getAttribute('srcset') || media.querySelector('source')?.src || media.currentSrc || '';
      const contentMedia = media => {
        if (media.closest('nav, [aria-hidden="true"], [data-vigil-instagram-comments-sheet="true"]')) return false;
        if (media instanceof HTMLVideoElement) return true;
        if (/profile picture/i.test(media.getAttribute('alt') || '')) return false;
        const article = media.closest('article, [role="article"]');
        if (article && [...article.querySelectorAll('a[href]')].some(link => {
          const route = mediaRoute(link.href);
          return matchesPinnedItem(route);
        })) return true;
        const box = media.getBoundingClientRect();
        return box.width >= 180 && box.height >= 140;
      };
      const horizontalCarousel = node => {
        if (pinnedKind !== 'p') return false;
        const css = getComputedStyle(node);
        return (css.display.includes('flex') && css.flexDirection.startsWith('row'))
          || /auto|scroll/.test(css.overflowX) || node.getAttribute('aria-roledescription') === 'carousel';
      };
      const mediaGroups = node => [...node.children].filter(child =>
        (child.matches('video, img') && contentMedia(child))
          || [...child.querySelectorAll('video, img')].some(contentMedia));
      const cardFor = media => {
        const article = media.closest('article, [role="article"]');
        if (article && (!modalContext || article !== modalContext && modalContext.contains(article))) return article;
        let identityCard = null;
        for (let node = media.parentElement; node && node !== modalContext && !node.matches('body, main, [role="main"]'); node = node.parentElement) {
          if (mediaGroups(node).length > 1 && !horizontalCarousel(node)) break;
          const routes = [...node.querySelectorAll('a[href]')].map(link => mediaRoute(link.href)).filter(Boolean);
          if (routes.some(route => !matchesPinnedItem(route))) break;
          if (routes.some(matchesPinnedItem)) identityCard = node;
          if (node === modalContext || node.matches('[role="dialog"], [aria-modal="true"]')) break;
        }
        if (identityCard) return identityCard;
        let card = media;
        for (let node = media.parentElement; node && node !== modalContext
            && !node.matches('body, main, [role="main"], [role="dialog"], [aria-modal="true"]'); node = node.parentElement) {
          card = node;
          const peers = [...node.parentElement.children].filter(sibling =>
            [...sibling.querySelectorAll('video, img')].some(contentMedia));
          if (peers.length > 1 && !horizontalCarousel(node.parentElement)) break;
        }
        return card;
      };
      const cardMatches = card => {
        const routes = [...card.querySelectorAll('a[href]')].map(link => mediaRoute(link.href)).filter(Boolean);
        return !routes.length || routes.some(matchesPinnedItem);
      };
      const emptyMediaSource = source => !source.trim() || /^about:blank(?:[?#]|$)/i.test(source.trim());
      const exactPostCard = card => {
        const routes = [...card.querySelectorAll('a[href]')].map(link => mediaRoute(link.href)).filter(Boolean);
        return routes.length > 0 && routes.every(matchesPinnedItem);
      };
      const selectedPermalinkCard = target => {
        if (directPath || !['p', 'reel'].includes(pinnedKind) || !matchesPinnedItem(mediaRoute(location.href))) return null;
        if (pinnedKind === 'p') return pinnedCard?.contains(target)
          && pinnedCard.dataset.vigilSingleReelCard === 'allowed' ? pinnedCard : null;
        const card = target.closest('article, [role="article"], [data-vigil-instagram-reels-card="true"]');
        return card?.querySelector('video') && (!modalContext || modalContext.contains(card))
          && exactPostCard(card) ? card : null;
      };
      const alignClippedPermalink = card => {
        if (!card || alignedPermalinkCards.has(card) || captionRequest || captionViewport
            || (window.visualViewport?.scale || 1) !== 1 || !activeViewer(card) || inSheet(card)) return;
        const viewportTop = window.visualViewport?.offsetTop || 0;
        // A restored profile scroll offset can align the photo but clip the
        // entire post header. Include the original Back button before locking.
        const rootScroller = document.scrollingElement;
        if (pinnedKind === 'p' && !modalContext && rootScroller?.scrollTop > 0) {
          const header = card.closest('main,[role="main"]')?.querySelector('nav header:has(button [aria-label="Back" i])');
          const headerBox = header?.getBoundingClientRect();
          const offset = headerBox && viewportTop - headerBox.top;
          if (offset > 0 && headerBox.height > 0 && offset <= headerBox.height + 2 && offset <= rootScroller.scrollTop + 1) {
            const previous = rootScroller.scrollTop;
            rootScroller.scrollTo({ top: previous - offset, behavior: 'instant' });
            if (Math.abs(header.getBoundingClientRect().top - viewportTop) <= 2) {
              alignedPermalinkCards.add(card);
              lockedScroll.set(rootScroller, rootScroller.scrollTop);
              return;
            }
            rootScroller.scrollTo({ top: previous, behavior: 'instant' });
          }
        }
        const bounds = card.getBoundingClientRect();
        for (let scroller = card.parentElement; scroller; scroller = scroller.parentElement) {
          if (modalContext && !modalContext.contains(scroller)) return;
          const root = scroller === document.scrollingElement;
          if (!root && !/auto|scroll|hidden/.test(getComputedStyle(scroller).overflowY)) continue;
          if (scroller.scrollHeight <= scroller.clientHeight) continue;
          const top = root ? viewportTop : Math.max(viewportTop, scroller.getBoundingClientRect().top + scroller.clientTop);
          const previous = scroller.scrollTop, clipped = top - bounds.top;
          if (clipped <= 2 || clipped > previous + 1 || bounds.bottom <= top
              || lockedScroll.has(scroller) && Math.abs(lockedScroll.get(scroller) - previous) > 1) return;
          scroller.scrollTo({ top: previous - clipped, behavior: 'instant' });
          // A snap container can reject the requested offset. Keep its old
          // position unless the selected card actually reached the top.
          if (Math.abs(card.getBoundingClientRect().top - top) > 2) {
            scroller.scrollTo({ top: previous, behavior: 'instant' });
            return;
          }
          alignedPermalinkCards.add(card);
          lockedScroll.set(scroller, scroller.scrollTop);
          return;
        }
      };
      const captionMore = /^(?:[.\s…]*(?:(?:see|show|read) )?more|read (?:the )?caption)$/i;
      const controlSelector = 'button, [role="button"], a[href]';
      const captionText = (source, control) => {
        const parts = [];
        const walker = document.createTreeWalker(source, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
          acceptNode(node) {
            if (node.nodeType === Node.TEXT_NODE) return NodeFilter.FILTER_ACCEPT;
            if (node === control || node.matches('button, script, style, [aria-hidden="true"], [hidden]')) return NodeFilter.FILTER_REJECT;
            return node.matches('br') ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
          }
        });
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          parts.push(node.nodeType === Node.TEXT_NODE ? node.textContent : '\n');
        }
        return parts.join('').trim();
      };
      const moreLabel = element => captionMore.test((element.getAttribute('aria-label') || element.textContent).trim());
      const captionOnly = source => !source.matches('article, [role="article"], [role="dialog"], [aria-modal="true"]')
        && !source.querySelector('video, img, iframe, input, textarea, article, [role="article"], [role="dialog"]');
      const requestCaption = target => {
        const card = selectedPermalinkCard(target);
        if (!card || inSheet(target) || target.closest('a[href]')) return;
        const button = target.closest(controlSelector);
        const control = button && moreLabel(button) ? button : moreLabel(target) ? target : null;
        if (!control) return;
        let source = control.parentElement?.closest(captionSelector);
        if (!source) {
          // Mobile Instagram also uses an unlabeled More inside a text row.
          // Limit that fallback to the same small, media-free branch.
          for (source = control.parentElement; source && source !== card; source = source.parentElement) {
            if (!captionOnly(source) || [...source.querySelectorAll('button, [role="button"]')].some(
              action => action !== control && !control.contains(action))) return;
            if (captionText(source, control).length >= 12) break;
          }
        }
        if (!source || source === card || !card.contains(source) || !captionOnly(source)) return;
        const request = { card, source, control, initialText: captionText(source, control) };
        captionRequest = request;
        setTimeout(() => { if (captionRequest === request) captionRequest = null; }, 1200);
      };
      const clearCaptionViewport = () => {
        if (!captionViewport) return;
        const { source, addedTabIndex } = captionViewport;
        source.removeAttribute('data-vigil-instagram-caption-viewport');
        source.style.removeProperty('--vigil-caption-height');
        source.style.removeProperty('--vigil-caption-translate');
        if (addedTabIndex && source.getAttribute('tabindex') === '0') source.removeAttribute('tabindex');
        captionViewport = null;
      };
      const reconcileCaption = card => {
        if (captionRequest?.card === card) {
          const { control, initialText } = captionRequest;
          let { source } = captionRequest;
          const prefix = initialText.replace(/[\s.…]+$/, '');
          if (!card.contains(source) && source.matches(captionSelector) && prefix) {
            const replacements = [...card.querySelectorAll(captionSelector)].filter(candidate =>
              captionOnly(candidate) && captionText(candidate).startsWith(prefix));
            if (replacements.length === 1) source = replacements[0];
          }
          if (card.contains(source) && activeModal(source)
              && (captionText(source, control).length > initialText.length || control.getAttribute('aria-expanded') === 'true')) {
            expandedCaption = source;
            captionRequest = null;
          }
        }
        if (!card?.contains(expandedCaption) || !activeModal(expandedCaption)) expandedCaption = null;
        const source = expandedCaption || (card && [...card.querySelectorAll(captionSelector)].find(node =>
          captionOnly(node) && activeModal(node) && captionText(node)));
        if (captionViewport?.source !== source) clearCaptionViewport();
        if (!source || !activeViewer(card) || inSheet(source)
            || allRecipientSheets().some(activeViewer)
            || [...document.querySelectorAll('[data-vigil-instagram-comments-sheet="true"]')].some(activeViewer)) {
          clearCaptionViewport();
          return;
        }

        // Keep the site's caption in its own card and inside any clipping
        // ancestors. A long caption can scroll locally without moving the rail.
        const viewport = window.visualViewport;
        let top = viewport?.offsetTop || 0, bottom = top + (viewport?.height || innerHeight);
        for (let parent = source.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
          if (parent === card || /hidden|clip|auto|scroll/.test(getComputedStyle(parent).overflowY)) {
            const parentTop = parent.getBoundingClientRect().top + parent.clientTop;
            top = Math.max(top, parentTop);
            bottom = Math.min(bottom, parentTop + parent.clientHeight);
          }
        }
        if (bottom <= top) { clearCaptionViewport(); return; }
        const bounds = source.getBoundingClientRect(), originalTop = bounds.top - (captionViewport?.shift || 0);
        const more = [...source.querySelectorAll('button, [role="button"], span')].find(node =>
          moreLabel(node) && node.getAttribute('aria-expanded') !== 'true' && activeModal(node));
        const fullHeight = Math.max(bounds.height, more ? source.clientHeight : source.scrollHeight);
        if (originalTop >= top - 2 && originalTop + fullHeight <= bottom + 2
            && (more || source.scrollHeight <= source.clientHeight + 2)) {
          clearCaptionViewport();
          return;
        }
        if (!captionViewport) {
          const translate = getComputedStyle(source).translate;
          // Preserve an authored translation. Percentage offsets cannot be
          // composed reliably here because the caption height may change.
          const offsets = translate === 'none' ? ['0px', '0px']
            : translate.match(/^(-?[\d.]+px)(?:\s+(-?[\d.]+px))?$/)?.slice(1);
          if (!offsets) return;
          captionViewport = { source, offsets, shift: 0, addedTabIndex: false };
        }
        const height = Math.floor(Math.min(fullHeight, (bottom - top) * (more ? 1 : .38)));
        const shift = Math.round(Math.max(top, Math.min(originalTop, bottom - height)) - originalTop);
        const [x, y = '0px'] = captionViewport.offsets;
        const translate = `${x} ${parseFloat(y) + shift}px`;
        captionViewport.shift = shift;
        if (source.style.getPropertyValue('--vigil-caption-translate') !== translate) {
          source.style.setProperty('--vigil-caption-translate', translate);
        }
        if (source.style.getPropertyValue('--vigil-caption-height') !== `${height}px`) {
          source.style.setProperty('--vigil-caption-height', `${height}px`);
        }
        const appearance = more ? 'preview' : pinnedKind === 'reel' ? 'reel' : 'post';
        if (source.dataset.vigilInstagramCaptionViewport !== appearance) {
          source.dataset.vigilInstagramCaptionViewport = appearance;
        }
        if (!more && !source.hasAttribute('tabindex')) {
          source.tabIndex = 0;
          captionViewport.addedTabIndex = true;
        }
        lockedScroll.delete(source);
      };
      const captionScrollTarget = target => {
        const source = captionViewport?.source;
        return target instanceof Element && source?.contains(target)
          && source.dataset.vigilInstagramCaptionViewport !== 'preview'
          && source.scrollHeight > source.clientHeight + 1 && !inSheet(target) ? source : null;
      };
      const addCarouselSource = (manifest, position, set, source) => {
        if (typeof source !== 'string' || !source.trim()) return;
        try {
          const url = new URL(source, location.href);
          if (url.protocol !== 'https:') return;
          set.add(url.href);
          // A shared asset cannot identify one slide if it occurs twice.
          const prior = manifest.positions.get(url.href);
          manifest.positions.set(url.href, prior === undefined || prior === position ? position : 0);
        } catch (_) {}
      };
      const loadedRelayCarouselManifest = (reference, value) => {
        // Current Polaris passes fragment references instead of the legacy
        // Sidecar model. Read only already-loaded records; never fetch a new
        // query or treat the DOM's current image sources as membership proof.
        try {
          const environment = window.require('PolarisRelayEnvironment');
          const { getSelector } = window.require('relay-runtime/store/RelayModernSelector');
          const fragment = window.require('PolarisCarouselMedia_media.graphql');
          const itemFragment = window.require('PolarisMediaItemFragment_media.graphql');
          if (typeof environment?.lookup !== 'function' || typeof getSelector !== 'function'
              || fragment?.kind !== 'Fragment' || fragment.name !== 'PolarisCarouselMedia_media'
              || !Array.isArray(fragment.selections) || itemFragment?.kind !== 'Fragment'
              || itemFragment.name !== 'PolarisMediaItemFragment_media') return null;
          const read = (fragment, reference) => {
            const selector = getSelector(fragment, reference);
            return selector?.kind === 'SingularReaderSelector' ? environment.lookup(selector)?.data : null;
          };
          // Independently check the stored parent identity as well as the
          // selected article's reference. This adds a local read, not a query.
          const parent = read({ ...fragment, selections: [...fragment.selections,
            { alias: null, args: null, kind: 'ScalarField', name: 'code', storageKey: null }] }, reference);
          const children = value(parent, 'carousel_media');
          if (value(parent, 'code') !== pinnedID || !Array.isArray(children)
              || children.length < 2 || children.length > 100) return null;
          const manifest = { image: new Set(), video: new Set(), positions: new Map(), childIDs: new Map(), count: children.length };
          let position = 0;
          const add = (set, source) => addCarouselSource(manifest, position, set, source);
          for (const child of children) {
            position++;
            const pk = value(child, 'pk');
            if (typeof pk === 'string') manifest.childIDs.set(pk, position);
            // Polaris exposes pk in the carousel and aliases it as id in the
            // media fragment. Bind both reads to their shared Relay record.
            const id = value(child, '__id');
            if (typeof id !== 'string' || !id) continue;
            const item = read(itemFragment, child);
            if (value(item, '__id') !== id) continue;
            add(manifest.image, value(item, 'display_uri'));
            const candidates = value(value(item, 'image_versions2'), 'candidates');
            for (const image of Array.isArray(candidates) ? candidates.slice(0, 50) : []) add(manifest.image, value(image, 'url'));
            if (!value(value(item, '__fragments'), 'PolarisPostMediaVideoPlayer')) continue;
            try {
              const videoFragment = window.require('PolarisPostMediaVideoPlayer.graphql');
              if (videoFragment?.kind !== 'Fragment' || videoFragment.name !== 'PolarisPostMediaVideoPlayer') continue;
              const video = read(videoFragment, item);
              if (value(video, '__id') !== id) continue;
              const playerFragment = window.require('PolarisMediaVideoPlayerFragment_media.graphql');
              if (playerFragment?.kind !== 'Fragment' || playerFragment.name !== 'PolarisMediaVideoPlayerFragment_media') continue;
              const player = read(playerFragment, video);
              if (value(player, '__id') !== id) continue;
              const versions = value(player, 'video_versions');
              for (const version of Array.isArray(versions) ? versions.slice(0, 50) : []) add(manifest.video, value(version, 'url'));
            } catch (_) { /* Unavailable video evidence cannot revoke proven photos. */ }
          }
          return manifest.image.size || manifest.video.size ? manifest : null;
        } catch (_) { return null; }
      };
      const loadedCarouselManifest = (card, track) => {
        // Read only loaded carousel records for this exact shortcode. React's
        // virtual list unmounts offscreen li nodes; DOM position alone must not
        // authorize newly mounted media or recommendation sources.
        const seen = new WeakSet(), pending = [];
        const value = (object, key) => object && typeof object === 'object'
          ? Object.getOwnPropertyDescriptor(object, key)?.value : undefined;
        // Seed the track's own ancestry first. Large headers/like lists must
        // not push the carousel's reference beyond the bounded DOM scan.
        const ancestors = [];
        for (let node = track; node && card.contains(node); node = node.parentElement) {
          ancestors.push(node);
          if (node === card) break;
        }
        for (const node of [...new Set([...ancestors, card, ...card.querySelectorAll('*')])].slice(0, 128)) {
          for (const key of Object.getOwnPropertyNames(node).filter(key => key.startsWith('__reactProps$'))) {
            pending.push({ object: value(node, key), depth: 0 });
          }
        }
        for (let inspected = 0; pending.length && inspected < 800; inspected += 1) {
          const { object, depth } = pending.shift();
          if (!object || typeof object !== 'object' || seen.has(object) || depth > 10) continue;
          seen.add(object);
          if (value(object, 'code') === pinnedID
              && value(value(object, '__fragments'), 'PolarisCarouselMedia_media')) {
            const manifest = loadedRelayCarouselManifest(object, value);
            if (manifest) return manifest;
          }
          const children = value(object, 'sidecarChildren');
          if (value(object, 'code') === pinnedID && value(object, 'isSidecar') === true
              && Array.isArray(children) && children.length >= 2 && children.length <= 100) {
            const manifest = { image: new Set(), video: new Set(), positions: new Map(), childIDs: new Map(), count: children.length };
            let position = 0;
            for (const child of children) {
              position++;
              if (!value(child, 'id') || typeof value(child, 'isVideo') !== 'boolean') continue;
              manifest.childIDs.set(String(value(child, 'id')).split('_')[0], position);
              const add = (set, source) => addCarouselSource(manifest, position, set, source);
              add(manifest.image, value(child, 'src'));
              const images = value(child, 'displayResources');
              for (const resource of Array.isArray(images) ? images : []) add(manifest.image, value(resource, 'src'));
              if (value(child, 'isVideo') === true) {
                add(manifest.video, value(child, 'videoUrl'));
                const videos = value(child, 'videoResources');
                for (const resource of Array.isArray(videos) ? videos : []) add(manifest.video, value(resource, 'src'));
              }
            }
            return manifest;
          }
          const next = Array.isArray(object) ? object.slice(0, 100)
            : ['props', 'children', 'post', 'mediaFragmentKey', 'queryReference'].map(key => value(object, key));
          next.forEach(object => {
            if (object && typeof object === 'object' && !seen.has(object)) pending.push({ object, depth: depth + 1 });
          });
        }
        return null;
      };
      const capturePostCarousel = card => {
        if (pinnedKind !== 'p' || !exactPostCard(card)) return null;
        for (const track of [card, ...card.querySelectorAll('*')]) {
          if (!horizontalCarousel(track)) continue;
          const slides = mediaGroups(track);
          if (!slides.length) continue;
          let viewport = null;
          if (track.getAttribute('aria-roledescription') === 'carousel'
              || (track.clientWidth > 0 && track.scrollWidth > track.clientWidth + 1
                && /auto|scroll/.test(getComputedStyle(track).overflowX))) viewport = track;
          // PolarisVirtualHSnapScroll puts translated li slots in a flex ul,
          // inside a separate SwipeArea. That area changes overflowX to hidden
          // during touchstart, so the list is not itself a native scroller.
          if (!viewport && track.matches('ul, ol') && slides.every(slide => slide.matches('li'))) {
            for (let parent = track.parentElement; parent && parent !== card; parent = parent.parentElement) {
              if (parent.getAttribute('role') !== 'presentation' || parent.clientWidth <= 0
                  || !/auto|scroll|hidden/.test(getComputedStyle(parent).overflowX)) continue;
              // A small arrow icon belongs to the viewport chrome. It still
              // receives its own media verdict outside the selected track.
              const outside = [...parent.querySelectorAll('video, img')].filter(media => !track.contains(media) && contentMedia(media));
              if (outside.some(media => {
                const box = media.getBoundingClientRect();
                return !(media.matches('img') && box.width <= 48 && box.height <= 48
                  && media.closest('button,[role="button"]'));
              })) break;
              viewport = parent;
              break;
            }
          }
          if (!viewport || !postCardHasLayout(viewport)) continue;
          const boxes = slides.map(slide => slide.getBoundingClientRect()).sort((a, b) => a.left - b.left);
          // A video and its overlaid poster are one slide. Only distinct,
          // substantial horizontal groups can authorize additional videos.
          if (boxes.some((box, index) => box.width < 180 || box.height < 140
              || (index > 0 && box.left < boxes[index - 1].right - 1))) continue;
          const manifest = loadedCarouselManifest(card, track);
          // Virtualized posts can mount just the cover until the first swipe.
          // With no second slot to establish the layout, require exact post
          // source proof for the cover and every subsequently mounted asset.
          if (slides.length === 1) {
            const cover = slides[0];
            const media = cover.matches('img,video') ? [cover] : cover.querySelectorAll('img,video');
            if (![...media].some(node => contentMedia(node) && carouselManifestAllows({ track, manifest }, node))) continue;
            return { track, viewport, manifest, rejected: false, slides: [] };
          }
          return { track, viewport, manifest,
            rejected: false, slides: slides.map(node => ({ node,
            media: [...(node.matches('video, img') ? [node] : node.querySelectorAll('video, img'))]
              .filter(contentMedia).map(media => ({ node: media,
                video: media instanceof HTMLVideoElement,
                source: emptyMediaSource(mediaSource(media)) ? null : mediaSource(media) }))
          })) };
        }
        return null;
      };
      let carouselManifestRefreshed = false;
      let freshCarouselManifest = null;
      const carouselManifestAllows = (carousel, media, manifest = carousel?.manifest) => {
        if (!carousel || !manifest) return false;
        let slot = media;
        while (slot && slot.parentElement !== carousel.track) slot = slot.parentElement;
        if (slot?.parentElement !== carousel.track) return false;
        const srcset = media.getAttribute('srcset');
        const sources = srcset ? srcset.split(',').map(entry => entry.trim().split(/\s+/)[0]) : [mediaSource(media)];
        const listed = manifest[media instanceof HTMLVideoElement ? 'video' : 'image'];
        return sources.length > 0 && sources.every(source => {
          try { return Boolean(source.trim()) && listed.has(new URL(source, location.href).href); }
          catch (_) { return false; }
        });
      };
      const selectSharedSlide = () => {
        const request = initialSlide;
        if (!request || request.waiting || !postCarousel?.manifest || postCarousel.rejected
            || !pinnedCard?.contains(postCarousel.track) || !exactPostCard(pinnedCard)) return;
        const { track, viewport, manifest } = postCarousel;
        const index = request.child ? manifest.childIDs.get(request.child)
          : request.index || manifest.positions.get(request.preview);
        if (!index || index <= 1 || index > manifest.count || performance.now() > request.until) {
          initialSlide = null;
          return;
        }
        // The native Polaris rail virtualizes its children. Its scrollable
        // extent represents all slides, including ones with no DOM node yet.
        const width = viewport.clientWidth;
        if (width > 0 && Math.abs(viewport.scrollWidth - width * manifest.count) <= manifest.count
            && /auto|scroll/.test(getComputedStyle(viewport).overflowX)) {
          initialSlide = null;
          viewport.scrollLeft = (index - 1) * width;
          return;
        }
        const box = viewport.getBoundingClientRect();
        const center = box.left + box.width / 2;
        const current = [...track.querySelectorAll('img, video')].find(media => {
          const rect = media.getBoundingClientRect();
          return rect.left <= center && center < rect.right && carouselManifestAllows(postCarousel, media);
        });
        const position = current && manifest.positions.get(current.currentSrc || current.src || mediaSource(current));
        if (!position || request.last === position) return;
        if (position >= index) { initialSlide = null; return; }
        // Use Instagram's own scoped control for virtualized lists. Never click
        // a viewer-level Next button or synthesize a swipe beyond the post.
        const container = viewport.querySelector('[aria-label="Next" i], [aria-label="Next photo" i]')
          ? viewport : viewport.parentElement;
        const arrow = container?.querySelector('[aria-label="Next" i], [aria-label="Next photo" i]')?.closest('button, [role="button"]');
        if (arrow && pinnedCard.contains(arrow) && !arrow.closest('a') && !arrow.disabled
            && !arrow.contains(viewport) && container.querySelectorAll('ul').length === 1
            && container !== pinnedCard && arrow.getClientRects().length) {
          request.last = position;
          request.waiting = true;
          arrow.click();
          setTimeout(() => {
            if (request !== initialSlide) return;
            request.waiting = false;
            selectSharedSlide();
          }, 350);
        } else if (viewport.scrollWidth >= index * viewport.clientWidth - 1 && viewport.clientWidth > 0) {
          initialSlide = null;
          viewport.scrollLeft = (index - 1) * viewport.clientWidth;
        }
      };
      const refreshCarouselManifest = () => {
        if (!carouselManifestRefreshed) {
          carouselManifestRefreshed = true;
          freshCarouselManifest = loadedCarouselManifest(pinnedCard, postCarousel.track);
          if (freshCarouselManifest) postCarousel.manifest = freshCarouselManifest;
        }
        return freshCarouselManifest;
      };
      const carouselMediaAllowed = (media, source) => {
        if (!postCarousel || postCarousel.rejected || !pinnedCard?.contains(postCarousel.track)) return false;
        if (!postCarousel.track.contains(media)) return false;
        if (!exactPostCard(pinnedCard)) { postCarousel.rejected = true; return false; }
        const slide = postCarousel.slides.find(slide => slide.node.parentElement === postCarousel.track
          && (slide.node === media || slide.node.contains(media)));
        const video = media instanceof HTMLVideoElement;
        const remembered = slide?.media.find(entry => entry.node === media)
          || slide?.media.find(entry => entry.video === video && entry.source !== null && entry.source === source);
        if (remembered?.video === video) {
          if (remembered.source === null && !emptyMediaSource(source)) remembered.source = source;
          if (remembered.source === null ? emptyMediaSource(source) : remembered.source === source) return true;
        }
        // Native scroll carousels also mount later slides lazily, and may use
        // div slots instead of li. The exact post's loaded manifest is proof
        // for either layout; the slot must still belong directly to this track.
        if (carouselManifestAllows(postCarousel, media)) return true;
        // Lazy media fragments can arrive after the original track was bound.
        // Refresh at most once per reconciliation, still requiring this exact
        // post's loaded source list and a direct slot in the original track.
        refreshCarouselManifest();
        return carouselManifestAllows(postCarousel, media);
      };
      const healCarouselMediaRecord = (media, card, source) => {
        const remembered = mediaSources.get(media);
        if (!remembered || (!remembered.rejected && remembered.card === card) || card !== pinnedCard
            || !postCarousel || postCarousel.rejected || !postCarousel.track.contains(media) || !exactPostCard(card)) return;
        const manifest = refreshCarouselManifest();
        if (!manifest || !carouselManifestAllows(postCarousel, media, manifest)) return;
        // A previous React wrapper is not a permanent denial. Only a fresh
        // source proof for this exact post and its bound track can heal it.
        remembered.card = card;
        remembered.source = source;
        remembered.rejected = false;
      };
      const postCardHasLayout = card => {
        if (!card?.isConnected) return false;
        for (let node = card; node; node = node.parentElement) {
          const style = getComputedStyle(node);
          if (node.hidden || node.getAttribute('aria-hidden') === 'true'
              || style.display === 'none' || Number(style.opacity) <= 0.02) return false;
        }
        // Our own visibility rule must not prevent repairing a blocked card.
        const box = card.getBoundingClientRect();
        return box.width > 0 && box.height > 0 && box.bottom > 0 && box.right > 0
          && box.top < innerHeight && box.left < innerWidth;
      };
      const provenPostCarousel = card => {
        if (!postCardHasLayout(card) || !exactPostCard(card)) return null;
        const carousel = capturePostCarousel(card);
        const media = carousel && [...carousel.track.querySelectorAll('img,video')].filter(contentMedia);
        if (!carousel?.manifest || !media.some(node => carouselManifestAllows(carousel, node))) return null;
        // Rebinding is stricter than the initial user-selected layout: keep
        // captured permission only for sources independently proven by the
        // selected post's records. Preloads/other assets remain individually
        // closed, including when their empty shells hydrate later.
        carousel.slides.forEach(slide => {
          slide.media = slide.media.filter(entry => carouselManifestAllows(carousel, entry.node));
        });
        return carousel;
      };
      const recoverPostCarousel = () => {
        if (pinnedKind !== 'p') return;
        if (!postCarousel && postLayoutCaptured) {
          // An article can render one photo before it mounts its real track.
          // A late track must earn source proof rather than inheriting the
          // initial single-image layout's permission for every new slide.
          const late = capturePostCarousel(pinnedCard);
          if (late) { postCarousel = late; postCarousel.rejected = true; }
        }
        const stale = postCarousel && (postCarousel.rejected || !pinnedCard?.contains(postCarousel.track)
          || !postCardHasLayout(postCarousel.viewport) || !postCarousel.track.getClientRects().length
          || ![...postCarousel.track.querySelectorAll('img,video')].some(contentMedia));
        if (!stale && (postCarousel || !postLayoutCaptured)) return;
        const candidates = new Set([pinnedCard, ...(modalContext || document).querySelectorAll('article,[role="article"]')]);
        let inspected = 0;
        for (const card of candidates) {
          if (!card || !exactPostCard(card)) continue;
          if (++inspected > 16) break;
          const next = provenPostCarousel(card);
          if (!next) continue;
          const previous = pinnedCard;
          if (postCarousel) {
            postCarousel.track.removeAttribute('data-vigil-single-reel-carousel');
            postCarousel.viewport.removeAttribute('data-vigil-single-reel-carousel');
          }
          if (previous !== card) {
            mark(previous, 'data-vigil-single-reel-card', 'blocked');
            lockedScroll.forEach((_, node) => {
              if (node === previous || previous.contains(node)) {
                node.removeAttribute('data-vigil-single-reel-scroll');
                lockedScroll.delete(node);
              }
            });
          }
          pinnedCard = card;
          postCarousel = next;
          postLayoutCaptured = true;
          carouselManifestRefreshed = true;
          freshCarouselManifest = next.manifest;
          mark(next.track, 'data-vigil-single-reel-carousel', 'true');
          mark(next.viewport, 'data-vigil-single-reel-carousel', 'true');
          return;
        }
      };
      const blockSuggestedReels = () => {
        if (suggestedReelsRoot) {
          suggestedReelsRoot.querySelectorAll('video, audio').forEach(media => { if (!media.paused) media.pause(); });
          return true;
        }
        if (!location.pathname.startsWith('/direct/') && mediaRoute(location.href)?.kind !== 'reel') return false;
        const quarantine = panel => {
          suggestedReelsRoot = panel;
          panel.setAttribute('data-vigil-instagram-suggested-reels', 'blocked');
          panel.querySelectorAll('video, audio').forEach(media => media.pause());
          publishSuggestedReelsBlock();
          return true;
        };
        const foregroundTitle = label => {
          if (label.childElementCount || !/^(suggested|suggested reels)$/i.test(String(label.textContent || '').trim())
              || !activeViewer(label) || inSheet(label)
              || label.closest('input, textarea, [contenteditable]:not([contenteditable="false"]), [role="textbox"], article, [role="article"], [data-testid*="caption" i], [data-message-id], [role="row"]')) return false;
          const box = label.getBoundingClientRect(), viewport = window.visualViewport;
          const left = box.left - (viewport?.offsetLeft || 0), top = box.top - (viewport?.offsetTop || 0);
          if (left < 0 || left > (viewport?.width || innerWidth) * .5 || top < 0
              || top + box.height > Math.min(160, (viewport?.height || innerHeight) * .22)) return false;
          const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
          return Boolean(hit && (hit === label || label.contains(hit) || hit.contains(label)));
        };
        const rail = foregroundSnapRail();
        if (rail && [...rail.card.querySelectorAll('h1, h2, h3, [role="heading"], [role="tab"], button, span, div')]
            .some(foregroundTitle)) return quarantine(rail.root);
        const videos = [...document.querySelectorAll('video')].filter(media => {
          if (!activeViewer(media) || inSheet(media)) return false;
          const bounds = media.getBoundingClientRect();
          if (Math.max(bounds.width, media.clientWidth) < innerWidth * .72 || Math.max(bounds.height, media.clientHeight) < innerHeight * .45) return false;
          const viewport = window.visualViewport;
          const left = Math.max(bounds.left, viewport?.offsetLeft || 0), top = Math.max(bounds.top, viewport?.offsetTop || 0);
          const right = Math.min(bounds.right, (viewport?.offsetLeft || 0) + (viewport?.width || innerWidth));
          const bottom = Math.min(bounds.bottom, (viewport?.offsetTop || 0) + (viewport?.height || innerHeight));
          if (right <= left || bottom <= top) return false;
          return [[.25,.5],[.75,.5],[.5,.25]].some(([x,y]) => {
            const front = document.elementFromPoint(left + (right-left)*x, top + (bottom-top)*y);
            return front && (front === media || media.contains(front) || front.contains(media));
          });
        });
        if (!videos.length) return false;
        for (const label of document.querySelectorAll('h1, h2, h3, [role="heading"], [role="tab"], button, span, div')) {
          if (!foregroundTitle(label)) continue;
          const header = label.closest('header, nav, h1, h2, h3, [role="tab"], [role="heading"], [role="navigation"], [role="tablist"]');
          for (let panel = label.parentElement, depth = 0; panel && panel !== document.body && depth < 12; panel = panel.parentElement, depth++) {
            const main = panel.matches('main, [role="main"]');
            if (panel.matches('article, [role="article"]') || panel.querySelector('main, [role="main"]')) break;
            if (panel.querySelector('textarea[placeholder*="message" i], [contenteditable="true"][aria-label*="message" i], [role="textbox"][aria-label*="message" i]') || main && !header) break;
            const style = getComputedStyle(panel), box = panel.getBoundingClientRect();
            if (!activeViewer(panel) || !(main || /^(fixed|absolute)$/.test(style.position) || panel.matches('[role="dialog"], [aria-modal="true"]'))
                || Math.max(box.width, panel.clientWidth) < innerWidth * .72 || Math.max(box.height, panel.clientHeight) < innerHeight * .6) continue;
            const video = videos.find(media => panel.contains(media));
            if (!video) continue;
            return quarantine(panel);
          }
        }
        return false;
      };
      const reconcile = () => {
        lastDirectThreadPath = directThreadPath(location.href) || lastDirectThreadPath;
        if (blockSuggestedReels()) { clearCaptionViewport(); return; }
        normalizeRecipientSheets();
        if (!syncRoute() || !concealmentScope) return;
        carouselManifestRefreshed = false;
        freshCarouselManifest = null;
        // Reel playback may change CDN/blob sources and remount its player.
        // Contain input without granting permission to a particular video URL.
        if (pinnedKind === 'reel') {
          let selected = null;
          if (!directPath) for (const video of (modalContext || document).querySelectorAll('video')) {
            const card = selectedPermalinkCard(video);
            if (card && activeViewer(card)) { selected = card; break; }
          }
          alignClippedPermalink(selected);
          reconcileCaption(selected);
          reportNativeScrollLock(true);
          return;
        }
        const videos = [...(modalContext || document).querySelectorAll('video')];
        if (pinnedVideo && !pinnedVideo.isConnected && pinnedSource) {
          // A harmless React remount may replace the node, but only the exact
          // already-authorized media source may inherit playback permission.
          const replacement = videos.find(video => mediaSource(video) === pinnedSource);
          if (replacement) pinnedVideo = replacement;
        }
        if (!pinnedVideo) {
          // Pick the visible item rather than a prefetched neighbour. Require
          // a matching permalink when the item's article exposes one.
          const visible = videos.filter(video => {
            if (video.closest('nav, [aria-hidden="true"], [data-vigil-instagram-feed-region]')) return false;
            const box = video.getBoundingClientRect();
            if (box.width <= 0 || box.height <= 0 || box.bottom <= 0 || box.top >= innerHeight) return false;
            return cardMatches(cardFor(video));
          });
          visible.sort((a, b) => Math.abs(a.getBoundingClientRect().top + a.getBoundingClientRect().height / 2 - innerHeight / 2)
            - Math.abs(b.getBoundingClientRect().top + b.getBoundingClientRect().height / 2 - innerHeight / 2));
          pinnedVideo = visible[0] || null;
        }
        if (!pinnedCard?.isConnected) {
          const candidates = [...(modalContext || document).querySelectorAll('video, img')]
            .filter(contentMedia).filter(media => {
              const box = media.getBoundingClientRect();
              const card = cardFor(media);
              const exact = [...card.querySelectorAll('a[href]')].some(link => {
                const route = mediaRoute(link.href);
                return matchesPinnedItem(route);
              });
              return (exact || (box.bottom > 0 && box.top < innerHeight)) && cardMatches(card);
            });
          const media = pinnedVideo?.isConnected ? pinnedVideo : candidates[0];
          pinnedCard = media ? cardFor(media) : null;
        }
        if (!pinnedCard) {
          clearCaptionViewport();
          reportNativeScrollLock(true);
          // React inserts empty player shells before the post has measurable
          // layout. Keep those cards concealed, but do not bind their sources
          // or permanently reject them before a selected card exists. Doing
          // so stranded the real Search destination in a gray blocked state
          // when its empty video acquired a source after the first layout.
          for (const media of (modalContext || document).querySelectorAll('video, img')) {
            if (!contentMedia(media)) continue;
            mark(cardFor(media), 'data-vigil-single-reel-card', 'blocked');
          }
          return;
        }
        // Opening comments can move the selected video out of its article
        // while retaining the article in the page. Preserve that exact source
        // in a single-media wrapper; never transfer a carousel or authorize
        // another video's source through the move.
        if (pinnedVideo?.isConnected && pinnedCard && !postCarousel
            && pinnedSource && mediaSource(pinnedVideo) === pinnedSource) {
          const remembered = mediaSources.get(pinnedVideo), movedCard = cardFor(pinnedVideo);
          const routes = [...movedCard.querySelectorAll('a[href]')].map(link => mediaRoute(link.href)).filter(Boolean);
          const media = [...(movedCard.matches('video, img') ? [movedCard] : []),
            ...movedCard.querySelectorAll('video, img')].filter(contentMedia);
          if (movedCard !== pinnedCard && remembered && !remembered.rejected && remembered.source === pinnedSource
              && routes.every(matchesPinnedItem)
              && media.length === 1 && media[0] === pinnedVideo) {
            pinnedCard = movedCard;
            remembered.card = movedCard;
          }
        }
        if (pinnedCard && !postLayoutCaptured) {
          postCarousel = capturePostCarousel(pinnedCard);
          // WebKit can observe React's inserted track before its first layout.
          // Wait for that original horizontal layout rather than permanently
          // classifying a not-yet-measurable photo dump as a single image.
          postLayoutCaptured = Boolean(postCarousel)
            || ![pinnedCard, ...pinnedCard.querySelectorAll('*')].some(horizontalCarousel);
          if (postCarousel) mark(postCarousel.track, 'data-vigil-single-reel-carousel', 'true');
          if (postCarousel) mark(postCarousel.viewport, 'data-vigil-single-reel-carousel', 'true');
        }
        if (postCarousel && (!pinnedCard?.contains(postCarousel.track) || !exactPostCard(pinnedCard))) {
          postCarousel.rejected = true;
        }
        recoverPostCarousel();
        // Document-start can bind the track before Relay publishes its props.
        // Initial slides may keep matching their captured sources forever, so
        // waiting for a source mismatch never refreshes that missing manifest.
        if (postCarousel && !postCarousel.manifest && exactPostCard(pinnedCard)) refreshCarouselManifest();
        const cardDecisions = new Map();
        const recordCard = (card, allowed) => {
          if (!card) return;
          const verifiedCarousel = card === pinnedCard && postCarousel?.manifest && !postCarousel.rejected
            && pinnedCard.contains(postCarousel.track) && exactPostCard(card);
          // Each asset keeps its own fail-closed verdict. A verified photo
          // must not disappear because an avatar, preload or another slide
          // has no source proof yet. Unselected/uncertain cards stay closed.
          cardDecisions.set(card, verifiedCarousel
            ? (cardDecisions.get(card) ?? false) || allowed
            : (cardDecisions.get(card) ?? true) && allowed);
        };
        const recordMedia = (media, card, allowed) => {
          mark(media, 'data-vigil-single-reel-media', allowed ? 'allowed' : 'blocked');
          recordCard(card, allowed);
        };
        const isPosterForPinnedReel = media => {
          if (pinnedKind !== 'reel' || !(media instanceof HTMLImageElement)
              || !pinnedVideo?.isConnected) return false;
          const image = media.getBoundingClientRect();
          const video = pinnedVideo.getBoundingClientRect();
          const overlapWidth = Math.max(0, Math.min(image.right, video.right) - Math.max(image.left, video.left));
          const overlapHeight = Math.max(0, Math.min(image.bottom, video.bottom) - Math.max(image.top, video.top));
          const overlap = overlapWidth * overlapHeight;
          const smallerArea = Math.min(image.width * image.height, video.width * video.height);
          return smallerArea > 0 && overlap / smallerArea >= 0.5;
        };
        for (const video of videos) {
          const source = mediaSource(video);
          healCarouselMediaRecord(video, cardFor(video), source);
          if (video === pinnedVideo && !pinnedSource && !emptyMediaSource(source)) pinnedSource = source;
          // React can recycle the same video node without changing history.
          // Carousel permission belongs to the original slide and source,
          // never to every video subsequently inserted into the post.
          const allowed = cardFor(video) === pinnedCard && cardMatches(pinnedCard) && !mediaSources.get(video)?.rejected
            && (postCarousel ? carouselMediaAllowed(video, source)
              : video === pinnedVideo && (!pinnedSource || source === pinnedSource))
            && (activeModal(modalContext) || mediaRoute(location.href)?.id === pinnedID);
          mark(video, 'data-vigil-single-reel-media', allowed ? 'allowed' : 'blocked');
          if (!allowed && !video.paused) video.pause();
          // Use the same item boundary for selection and classification. An
          // anonymous viewer must never promote its portal, body or thread to
          // a media card just because only one video has loaded so far.
          const card = cardFor(video);
          recordMedia(video, card, allowed);
          if (allowed && card?.parentElement) {
            for (const sibling of card.parentElement.children) {
              if (sibling === card || inSheet(sibling)) continue;
              if ([...sibling.querySelectorAll('video, img')].some((media) => {
                const rect = media.getBoundingClientRect();
                return rect.width >= 220 && rect.height >= 280;
              })) mark(sibling, 'data-vigil-single-reel-card', 'blocked');
            }
          }
        }
        for (const media of (modalContext || document).querySelectorAll('video, img')) {
          if (!contentMedia(media)) continue;
          const card = cardFor(media);
          const source = mediaSource(media);
          // Empty media shells may hydrate once while their original card
          // still identifies the selected item. An existing source is frozen.
          const pendingMedia = (media instanceof HTMLVideoElement || pinnedKind === 'p') && emptyMediaSource(source);
          if (!mediaSources.has(media)) mediaSources.set(media, { source: pendingMedia ? null : source, card });
          const remembered = mediaSources.get(media);
          if (card !== remembered.card) remembered.rejected = true;
          if (remembered.source === null) {
            const routes = [...card.querySelectorAll('a[href]')].map(link => mediaRoute(link.href)).filter(Boolean);
            const matches = matchesPinnedItem;
            if (card !== pinnedCard || routes.some(route => !matches(route))) remembered.rejected = true;
            const selectedVideo = media === pinnedVideo && (activeModal(modalContext)
              || mediaRoute(location.href)?.id === pinnedID);
            if (!remembered.rejected && !pendingMedia && (routes.some(matches) || selectedVideo)) remembered.source = source;
          }
          healCarouselMediaRecord(media, card, source);
          if (card === pinnedCard && media instanceof HTMLImageElement && pinnedKind !== 'p' && !pinnedImageSource) {
            pinnedImageSource = source;
          }
          const allowed = card === pinnedCard && cardMatches(card) && !remembered.rejected
            && (postCarousel ? carouselMediaAllowed(media, source) : (media instanceof HTMLImageElement && pinnedKind !== 'p'
              ? source === pinnedImageSource
              : (remembered.source === null ? pendingMedia : remembered.source === source)))
            && (!(media instanceof HTMLVideoElement) || media.dataset.vigilSingleReelMedia === 'allowed');
          // A Reel's poster can hydrate or change resolution independently of
          // the video. Only the selected video's source authorizes playback;
          // a decorative image must not veto that unchanged video and hide it.
          if (!isPosterForPinnedReel(media)) recordMedia(media, card, allowed);
          if (allowed) {
            // Recycled Home classifications belong to the old feed card.
            // Release only the exact pinned item, never the retained stream.
            for (const name of ['data-vigil-instagram-home-relationship', 'data-vigil-instagram-home-author',
              'data-vigil-instagram-story-panel']) card.removeAttribute(name);
          }
        }
        cardDecisions.forEach((allowed, card) => {
          mark(card, 'data-vigil-single-reel-card', allowed ? 'allowed' : 'blocked');
        });
        selectSharedSlide();
        const selected = selectedPermalinkCard(pinnedCard);
        alignClippedPermalink(selected);
        reconcileCaption(selected);
        if (pinnedCard?.isConnected && concealmentScope?.contains(pinnedCard)) {
          for (let node = pinnedCard; node && (!modalContext || modalContext.contains(node)); node = node.parentElement) {
            if (inSheet(node)) continue;
            if (!lockedScroll.has(node)) {
              lockedScroll.set(node, node.scrollTop);
              mark(node, 'data-vigil-single-reel-scroll', 'true');
            }
          }
        }
        restoreScroll();
        reportNativeScrollLock(true);
      };
      let nativeGeometryFrame = 0;
      let nativeGeometryUntil = 0;
      const refreshNativeGeometry = () => {
        nativeGeometryFrame = 0;
        if (blockSuggestedReels()) return;
        normalizeRecipientSheets();
        syncRoute();
        if (performance.now() < nativeGeometryUntil) nativeGeometryFrame = requestAnimationFrame(refreshNativeGeometry);
      };
      const scheduleNativeGeometry = () => {
        // Recipients move during the opening/keyboard animation without DOM
        // changes in every frame. Publish their current boundary before taps.
        nativeGeometryUntil = performance.now() + 1500;
        if (!nativeGeometryFrame) nativeGeometryFrame = requestAnimationFrame(refreshNativeGeometry);
      };
      const sheetLayoutTarget = target => target instanceof Element && (target.closest(
        '[data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]')
        || target.querySelector('[data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]'));
      let viewerAcquisitionFrame = 0;
      let viewerAcquisitionUntil = 0;
      const acquireViewer = () => {
        viewerAcquisitionFrame = 0;
        if (!sharedIntent || pinnedID || Date.now() - sharedIntent.at >= 10000) return;
        // DOM observation runs before first-paint geometry and between CSS
        // animation frames. A pending user activation must follow those frames
        // even when the fresh viewer generates no further DOM/media events.
        reconcile();
        if (!pinnedID && performance.now() < viewerAcquisitionUntil) viewerAcquisitionFrame = requestAnimationFrame(acquireViewer);
      };
      const scheduleViewerAcquisition = () => {
        if (!sharedIntent || pinnedID) return;
        viewerAcquisitionUntil = performance.now() + 1500;
        if (!viewerAcquisitionFrame) viewerAcquisitionFrame = requestAnimationFrame(acquireViewer);
      };
      window.addEventListener('touchstart', event => {
        if (captionDrag) { event.stopImmediatePropagation(); return; }
        const caption = event.touches.length === 1 && captionScrollTarget(event.target);
        if (caption && syncRoute()) {
          captureReelScroll(caption);
          const { identifier, clientY } = event.touches[0];
          captionDrag = { source: caption, id: identifier, y: clientY, moved: false };
          gesture = null;
          event.stopImmediatePropagation();
          return;
        }
        if (event.touches.length === 1) directPress = { x: event.touches[0].clientX, y: event.touches[0].clientY };
        rememberViewerClosing(event.target);
        rememberDirectActivation(event.target);
        rememberSheetOpening(event.target);
        if (!syncRoute() || inSheet(event.target) || event.touches.length !== 1) { gesture = null; return; }
        captureReelScroll(event.target);
        gesture = { x: event.touches[0].clientX, y: event.touches[0].clientY, blocked: false,
          horizontal: allowsCarouselPan(event.target), contained: containPress(event) };
      }, { capture: true, passive: true });
      window.addEventListener('touchmove', event => {
        if (captionDrag) {
          const touch = event.touches.length === 1 && event.touches[0];
          const dy = touch && touch.identifier === captionDrag.id ? captionDrag.y - touch.clientY : 0;
          if (touch && !captionDrag.moved && Math.abs(dy) <= 5) {
            event.stopImmediatePropagation();
            return;
          }
          cancel(event);
          if (dy && captionScrollTarget(captionDrag.source)) {
            captionDrag.source.scrollTop += dy;
            captionDrag.y = touch.clientY;
            captionDrag.moved = true;
          }
          restoreScroll();
          return;
        }
        if (event.touches.length === 1) cancelDirectDrag(event.touches[0].clientX, event.touches[0].clientY);
        if (!syncRoute() || !gesture || event.touches.length !== 1) return;
        const dx = event.touches[0].clientX - gesture.x;
        const dy = event.touches[0].clientY - gesture.y;
        if (gesture.blocked || (Math.max(Math.abs(dx), Math.abs(dy)) > 6
            && (!gesture.horizontal || Math.abs(dy) > Math.abs(dx)))) {
          gesture.blocked = true;
          cancel(event);
          restoreScroll();
        } else if (!gesture.horizontal && (dx || dy)) {
          // CSS already blocks native panning. Keep sub-threshold movement
          // away from Instagram without canceling a slightly unsteady tap.
          event.stopImmediatePropagation();
          restoreScroll();
        }
      }, { capture: true, passive: false });
      for (const type of ['touchend', 'touchcancel']) window.addEventListener(type, event => {
        directPress = null;
        if (captionDrag) {
          if (captionDrag.moved) cancel(event);
          else event.stopImmediatePropagation();
          if (!event.touches.length || type === 'touchcancel') captionDrag = null;
          return;
        }
        if (type === 'touchcancel' && !pinnedID) sharedIntent = null;
        else if (type === 'touchend') scheduleViewerAcquisition();
        if (gesture?.blocked) cancel(event);
        else if (gesture?.contained) event.stopImmediatePropagation();
        gesture = null;
      }, { capture: true, passive: false });
      window.addEventListener('pointerdown', event => {
        directPress = { x: event.clientX, y: event.clientY };
        rememberViewerClosing(event.target);
        rememberDirectActivation(event.target);
        rememberSheetOpening(event.target);
        if (event.pointerType === 'touch') touchPointers.add(event.pointerId);
        if (touchPointers.size > 1) {
          pointerGesture = null;
          if (syncRoute() && !inSheet(event.target)) event.stopImmediatePropagation();
          return;
        }
        if (syncRoute() && !inSheet(event.target)) captureReelScroll(event.target);
        pointerGesture = syncRoute() && !inSheet(event.target) ? {
          x: event.clientX, y: event.clientY, blocked: false,
          horizontal: allowsCarouselPan(event.target), contained: containPress(event)
        } : null;
      }, true);
      window.addEventListener('pointermove', event => {
        cancelDirectDrag(event.clientX, event.clientY);
        if (!syncRoute() || !pointerGesture) return;
        const dx = Math.abs(event.clientX - pointerGesture.x);
        const dy = Math.abs(event.clientY - pointerGesture.y);
        if (pointerGesture.blocked || (Math.max(dx, dy) > 6 && (!pointerGesture.horizontal || dy > dx))) {
          pointerGesture.blocked = true;
          cancel(event);
          restoreScroll();
        } else if (!pointerGesture.horizontal && (dx || dy)) {
          event.stopImmediatePropagation();
          restoreScroll();
        }
      }, true);
      for (const type of ['pointerup', 'pointercancel']) window.addEventListener(type, event => {
        directPress = null;
        if (type === 'pointercancel' && !pinnedID) sharedIntent = null;
        else if (type === 'pointerup') scheduleViewerAcquisition();
        touchPointers.delete(event.pointerId);
        if (pointerGesture?.blocked) cancel(event);
        else if (pointerGesture?.contained) event.stopImmediatePropagation();
        pointerGesture = null;
      }, true);
      for (const type of ['mousedown', 'mouseup', 'contextmenu']) window.addEventListener(type, event => {
        if (type === 'mousedown') { rememberDirectActivation(event.target); rememberSheetOpening(event.target); }
        if (containPress(event) && type === 'contextmenu') cancel(event);
      }, true);
      window.addEventListener('wheel', event => {
        if (syncRoute() && !inSheet(event.target) && (event.deltaY || (!allowsCarouselPan(event.target) && event.deltaX))) {
          captureReelScroll(event.target);
          const caption = captionScrollTarget(event.target);
          if (caption) caption.scrollTop += event.deltaY
            * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? caption.clientHeight : 1);
          cancel(event);
          restoreScroll();
        }
      }, { capture: true, passive: false });
      window.addEventListener('keydown', event => {
        if (!syncRoute() || inSheet(event.target)) return;
        const caption = captionScrollTarget(event.target);
        if (caption && (event.key !== ' ' || event.target === caption)) {
          const distances = { ArrowDown: 40, ArrowUp: -40, PageDown: caption.clientHeight, PageUp: -caption.clientHeight,
            Home: -caption.scrollHeight, End: caption.scrollHeight, ' ': event.shiftKey ? -caption.clientHeight : caption.clientHeight };
          if (Object.hasOwn(distances, event.key)) caption.scrollTop += distances[event.key];
        }
        if (['ArrowDown', 'ArrowUp', 'PageDown', 'PageUp', 'Home', 'End', ' '].includes(event.key)
            || (!allowsCarouselPan(event.target) && ['ArrowLeft', 'ArrowRight'].includes(event.key))) cancel(event);
      }, true);
      window.addEventListener('click', event => {
        rememberViewerClosing(event.target);
        rememberSheetOpening(event.target);
        rememberDirectActivation(event.target);
        const link = event.target?.closest?.('a[href]');
        if (!pinnedID && link) rememberShare(link.href, link);
        scheduleViewerAcquisition();
        const next = reelAdvanceControl(event.target);
        if (blocksDestination(link?.href) || (syncRoute() && next && !inSheet(next))) cancel(event);
        else if (syncRoute() && pinnedKind === 'story' && !inSheet(event.target)
            && !event.target?.closest?.('a[href], button, [role="button"]')) cancel(event);
        else if (pinnedID && event.target instanceof Element) requestCaption(event.target);
      }, true);
      window.addEventListener('scroll', event => {
        if (!syncRoute() || inSheet(event.target)) return;
        if (event.target === captionViewport?.source) event.stopImmediatePropagation();
        restoreScroll();
      }, true);
      for (const type of ['play', 'playing', 'loadedmetadata', 'emptied', 'load']) document.addEventListener(type, () => {
        reconcile(); scheduleViewerAcquisition();
      }, true);
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          if (!pinnedID && args[2]) rememberShare(args[2]);
          if (blocksDestination(args[2])) return;
          const result = original.apply(this, args);
          reconcile();
          return result;
        };
      }
      window.navigation?.addEventListener('navigate', event => {
        if (blocksDestination(event.destination?.url) && event.cancelable) event.preventDefault();
      });
      window.addEventListener('popstate', reconcile, true);
      window.addEventListener('pageshow', reconcile, true);
      window.addEventListener('resize', reconcile, true);
      window.visualViewport?.addEventListener('resize', reconcile);
      window.visualViewport?.addEventListener('scroll', reconcile);
      for (const type of ['transitionrun', 'animationstart', 'focusin']) window.addEventListener(type, event => {
        if (pinnedID && sheetLayoutTarget(event.target)) scheduleNativeGeometry();
        if (sharedIntent && event.target instanceof Element && event.target.querySelector('video, img')) scheduleViewerAcquisition();
        if (location.pathname.startsWith('/direct/') && event.target instanceof Element && event.target.querySelector('video')) scheduleNativeGeometry();
      }, true);
      for (const type of ['transitionend', 'transitioncancel', 'animationend', 'animationcancel']) {
        window.addEventListener(type, event => {
          const target = event.target, sheets = '[data-vigil-instagram-comments-sheet="true"], [data-vigil-instagram-recipient-sheet="true"]';
          // Opacity/transform animations change foreground geometry without a
          // DOM mutation. Never retain an opening or closing frame's exception.
          if (target instanceof Element && (target.closest(sheets) || target.querySelector(sheets)
              || modalContext && (target === modalContext || target.contains(modalContext)))) reconcile();
        }, true);
      }
      new MutationObserver(records => {
        reconcile();
        if (sharedIntent && records.some(record => record.type === 'childList' && [...record.addedNodes].some(node =>
          node instanceof Element && (node.matches('video, img, [role="dialog"], [aria-modal="true"]') || node.querySelector('video, img'))))) scheduleViewerAcquisition();
        if (location.pathname.startsWith('/direct/') && records.some(record => record.type === 'childList' && [...record.addedNodes].some(node =>
          node instanceof Element && node.querySelector('video') && /suggested/i.test(node.textContent || '')))) scheduleNativeGeometry();
        if (pinnedID && records.some(record => sheetLayoutTarget(record.target)
            && (record.type === 'childList' || ['style', 'class', 'hidden', 'aria-hidden'].includes(record.attributeName)))) scheduleNativeGeometry();
      }).observe(document.documentElement, {
        childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['src', 'srcset', 'href', 'style', 'class', 'aria-hidden', 'aria-expanded', 'hidden', 'role', 'aria-modal', 'aria-label', 'placeholder', 'type', 'name', 'data-vigil-instagram-comments-sheet']
      });
      reconcile();
    })();
    """#

    private static let instagramStableDocumentStartStyle = #"""
    (() => {
      if (window.__vigilInstagramStableStartInstalled) return;
      window.__vigilInstagramStableStartInstalled = true;

      // The site may cache History methods while booting. Install this shim
      // before its router so autoplay and taps share the same prepaint guard.
      window.__vigilInstagramEarlyHistoryInstalled = true;
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          if (window.__vigilInstagramSharedItem?.blocksDestination(args[2])) return;
          if (typeof window.__vigilInstagramPrepareRoute === 'function') {
            window.__vigilInstagramPrepareRoute(args[2], true);
          } else {
            try {
              const url = new URL(args[2] || location.href, location.href);
              if (url.origin === location.origin && url.pathname !== location.pathname) {
                if (/^\/stories(?:\/|$)/i.test(url.pathname)) {
                  document.documentElement.dataset.vigilInstagramStoryGate = 'pending';
                } else if (url.pathname === '/') {
                  document.documentElement.dataset.vigilInstagramHomeFilter = 'true';
                }
              }
            } catch (_) {}
          }
          const result = original.apply(this, args);
          document.dispatchEvent(new Event('__vigilInstagramHistoryChanged'));
          return result;
        };
      }

      // WebKit's default document canvas is white. Hold a black canvas from
      // document-start through Instagram's first complete DOM so the native
      // launch screen hands off directly to Instagram's startup mark.
      document.documentElement.dataset.vigilInstagramStarting = 'true';
      const finishStartupCanvas = () => requestAnimationFrame(() => {
        delete document.documentElement.dataset.vigilInstagramStarting;
      });
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', finishStartupCanvas, { once: true });
      } else {
        finishStartupCanvas();
      }

      const style = document.createElement('style');
      style.id = 'vigil-instagram-stable-start-style';
      style.textContent = `
        html[data-vigil-instagram-starting="true"],
        html[data-vigil-instagram-starting="true"] body {
          background-color: #000 !important;
        }
        html :is(
          a[href="/reels/"], a[href="/reels"], [aria-label="Reels" i]
        ),
        html
          :is(nav, [role="navigation"]) :is(li, div):has(> :is(a[href="/reels/"], a[href="/reels"])),
        html
          div[data-visualcompletion="ignore-dynamic"] > div:has(> span > div > :is(a[href="/reels/"], a[href="/reels"])),
        html:not([data-vigil-feature-shopping="available"]) :is(
          a[href^="/shop"], a[href^="/shopping"], a[href^="/live"]
        ),
        html[data-vigil-instagram-account-search="true"] :is(main, [role="main"]) :is(
          a[href^="/p/"], a[href^="/reel/"],
          a[href^="/reels/"]:not([href="/reels/"]),
          a[href^="/explore/tags/"], a[href^="/explore/locations/"],
          a[href^="/audio/"], a[href^="/music/"], a[href^="/effects/"]
        ),
        [data-vigil-hidden-feature],
        [data-vigil-instagram-retained-home="true"],
        [data-vigil-instagram-search-discovery="true"],
        a:is([href^="https://www.threads.net/"], [href^="https://www.threads.com/"],
            [href^="https://threads.net/"], [href^="https://threads.com/"], [href^="barcelona:"]),
          [data-vigil-instagram-promotion="true"],
          [data-vigil-native-app-prompt="true"],
        a[href^="instagram:"] {
          display: none !important;
        }
        html[data-vigil-route-policy-blocked] body {
          visibility: hidden !important;
        }
        html[data-vigil-instagram-home-filter="true"] :is(article, [role="article"]):not(
          nav *, [role="navigation"] *, [role="dialog"] *, [aria-modal="true"] *
        ):not(
          [data-vigil-instagram-home-relationship="friend"]
        ):not([data-vigil-instagram-home-relationship="self"]):not(
          [data-vigil-instagram-home-relationship="refreshing"]
        ),
        [data-vigil-instagram-home-relationship]:not(
          [data-vigil-instagram-home-relationship="friend"]
        ):not([data-vigil-instagram-home-relationship="self"]):not(
          [data-vigil-instagram-home-relationship="refreshing"]
        ) {
          display: none !important;
        }
        [data-vigil-instagram-home-relationship="refreshing"] {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        html[data-vigil-instagram-home-filter="true"] a[href^="/stories/"]:not(
          [data-vigil-instagram-story-relationship="friend"]
        ):not(
          [data-vigil-instagram-story-relationship="self"]
        ) {
          visibility: hidden !important;
        }
        html[data-vigil-instagram-home-filter="true"] :is(main, [role="main"])
          :is(ul, [role="list"], [aria-label="Stories" i], [data-vigil-instagram-story-rail], div:has(> [role="button"] ~ [role="button"]))
          :is(button, [role="button"]):has(img[alt*="profile picture" i]):not(
            article *, nav *, [role="navigation"] *
          ):not([aria-label="Profile" i]):not([aria-label="Your profile" i]):not(
            [data-vigil-instagram-profile-control="true"]
          ):not([aria-label="Your story" i]):not([aria-label="Add to your story" i]):not(
            [data-vigil-instagram-story-relationship="friend"]
          ):not([data-vigil-instagram-story-relationship="self"]) {
          visibility: hidden !important;
        }
        [data-vigil-instagram-story-probing="true"] [data-vigil-instagram-story-relationship]:not(
          [data-vigil-instagram-story-relationship="self"], [data-vigil-instagram-story-relationship="friend"]
        ),
        [data-vigil-instagram-story-probing="true"] [data-vigil-instagram-story-relationship]:not(
          [data-vigil-instagram-story-relationship="self"], [data-vigil-instagram-story-relationship="friend"]
        ) * {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-story-relationship="pending"]:not([data-vigil-instagram-story-probing="true"] *) {
          display: none !important;
        }
        [data-vigil-instagram-story-relationship="refreshing"],
        [data-vigil-instagram-story-relationship="refreshing"] * {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-feed-region="closed"] {
          display: none !important;
          content-visibility: hidden !important;
        }
        [data-vigil-instagram-feed-layout="true"] {
          height: auto !important;
          min-height: 0 !important;
          flex-basis: auto !important;
        }
        [data-vigil-instagram-feed-gap="true"] {
          height: 0 !important;
          min-height: 0 !important;
          max-height: 0 !important;
          margin-block: 0 !important;
          padding-block: 0 !important;
          overflow: hidden !important;
        }
        [data-vigil-instagram-feed-layout="true"][data-vigil-instagram-feed-region="refreshing"] {
          height: var(--vigil-instagram-feed-height, auto) !important;
          min-height: var(--vigil-instagram-feed-height, 0px) !important;
        }
        [data-vigil-instagram-feed-region="refreshing"],
        [data-vigil-instagram-feed-region="refreshing"] * {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-story-relationship="other"]:not([data-vigil-instagram-story-probing="true"] *) {
          display: none !important;
        }
        html[data-vigil-instagram-story-gate="pending"] body {
          visibility: hidden !important;
          opacity: 0 !important;
        }
        html[data-vigil-instagram-story-surface] :is(img, video, canvas, [style*="background-image"]):not([data-vigil-instagram-story-media="allowed"]) {
          visibility: hidden !important;
          opacity: 0 !important;
        }
        [data-vigil-instagram-story-panel="pending"],
        [data-vigil-instagram-story-panel="pending"] * {
          visibility: hidden !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-story-relationship="unavailable"]:not([data-vigil-instagram-story-probing="true"] *) {
          display: none !important;
        }
        [data-vigil-instagram-story-rail="true"] {
          padding-block: 4px !important;
          overscroll-behavior-x: none !important;
          scroll-behavior: auto !important;
          scroll-snap-type: none !important;
          overflow-x: auto !important;
          overflow-anchor: none !important;
        }
        [data-vigil-instagram-story-track="true"]:not([data-vigil-instagram-story-probing="true"], [data-vigil-instagram-story-probing="true"] *) {
          display: flex !important;
          flex-flow: row nowrap !important;
          justify-content: flex-start !important;
          gap: 0 !important;
          position: relative !important;
          inset: auto !important;
          transform: none !important;
          translate: none !important;
          margin: 0 !important;
          padding: 0 !important;
          transition: none !important;
        }
        [data-vigil-instagram-story-track="true"]:not([data-vigil-instagram-story-rail="true"], [data-vigil-instagram-story-probing="true"] *),
        [data-vigil-instagram-story-carrier="true"]:not([data-vigil-instagram-story-probing="true"] *) {
          width: max-content !important;
          min-width: 0 !important;
          max-width: none !important;
          transform: none !important;
          translate: none !important;
        }
        [data-vigil-instagram-story-track="true"] > :not([data-vigil-instagram-story-slot], [data-vigil-instagram-story-probing="true"] *) {
          display: none !important;
        }
        [data-vigil-instagram-story-slot]:not([data-vigil-instagram-story-probing="true"] *) {
          overflow: visible !important;
          position: relative !important;
          inset: auto !important;
          transform: none !important;
          translate: none !important;
          margin: 0 !important;
          flex: 0 0 auto !important;
          order: 0 !important;
          transition: none !important;
        }
        [data-vigil-instagram-story-slot]:is(
          [data-vigil-instagram-story-relationship="self"],
          :has([data-vigil-instagram-story-relationship="self"]),
          :has([data-vigil-instagram-profile-control="true"]),
          :has([aria-label="Your profile" i])
        ) { order: -1 !important; }
        [data-vigil-instagram-story-slot]:not([data-vigil-instagram-story-slot="visible"], [data-vigil-instagram-story-probing="true"] *) {
          display: none !important;
        }
        [data-vigil-instagram-story-slot] img { max-width: 100% !important; }
        html[data-vigil-instagram-home-filter="true"] main [role="progressbar"] {
          display: none !important;
        }
        @media (prefers-color-scheme: dark) {
          html a[href="/"] svg[aria-label="Instagram" i],
          html a[href="/"] svg[aria-label="Instagram" i] * {
            color: #f5f5f5 !important;
            fill: #f5f5f5 !important;
          }
        }
        @media (prefers-color-scheme: light) {
          html a[href="/"] svg[aria-label="Instagram" i],
          html a[href="/"] svg[aria-label="Instagram" i] * {
            color: #050505 !important;
            fill: #050505 !important;
          }
        }
        html[data-vigil-instagram-home-filter="true"] :is(main, [role="main"]):has(
          [data-vigil-instagram-story-rail="true"]
        ) {
          justify-content: flex-start !important;
        }
        video {
          /* Instagram's web Reel/Story surface commonly fills a taller iPhone
             box with object-fit: cover, which discards the left and right of a
             9:16 source. Preserve the source aspect ratio and trade that crop
             for centered letterboxing, matching the user's parity preference. */
          max-width: 100% !important;
          object-fit: contain !important;
          object-position: center center !important;
          background-color: #000 !important;
          /* Instagram recycles video nodes between adjacent Reels. Never set
             their width, height, opacity, or transition here: those properties
             participate in its snap-stack measurements and loading state. */
        }
      `;
      document.documentElement.appendChild(style);
      try {
        const path = new URL(location.href).pathname.toLowerCase().replace(/\/+$/, '') || '/';
        if (path === '/') {
          document.documentElement.dataset.vigilInstagramHomeFilter = 'true';
        } else if (path === '/stories' || path.startsWith('/stories/')) {
          // Story documents start concealed. The document-end verifier opens
          // only the viewer's own Story or a confirmed mutual friend's Story.
          document.documentElement.dataset.vigilInstagramStoryGate = 'pending';
        } else if ((path === '/explore' || path === '/explore/search' || path.startsWith('/explore/search/'))
            && !window.__vigilInstagramReferenceSearch?.hasQuery()) {
          document.documentElement.dataset.vigilInstagramAccountSearch = 'true';
        }
      } catch (_) {}
    })();
    """#

    private static func instagramStableCompatibilityScript(audioEnabled: Bool) -> String {
        let preference = audioEnabled ? "true" : "false"
        return #"""
        (() => {
          const documentID = (() => {
            const existing = String(window.__vigilDocumentID || '');
            if (existing) return existing;
            let generated = '';
            try { generated = crypto.randomUUID(); } catch (_) {}
            if (!generated) generated = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
            try {
              Object.defineProperty(window, '__vigilDocumentID', {
                value: generated,
                writable: false,
                configurable: false
              });
            } catch (_) {
              window.__vigilDocumentID = generated;
            }
            return generated;
          })();
          const bridge = (payload) => {
            try {
              window.webkit.messageHandlers.vigil.postMessage({ ...payload, documentID });
            } catch (_) {}
          };
          window.__vigilBridge = bridge;
          bridge({ type: 'documentReady' });

          if (window.__vigilInstagramCompatibilityInstalled) return;
          window.__vigilInstagramCompatibilityInstalled = true;
          window.__vigilAudioPreferred = AUDIO_PREFERENCE;

          const mediaRoots = new Set([document]);
          window.__vigilShadowDOM?.subscribe((root) => mediaRoots.add(root));
          const allMedia = () => [...mediaRoots].flatMap((root) =>
            [...root.querySelectorAll('video, audio')]);
          const suspendedMedia = new Set();
          const audioState = new WeakMap();
          let synchronizingAudioControl = false;
          const mediaSourceKey = (media) => String(
            media.currentSrc || media.getAttribute('src') || media.querySelector('source')?.src || ''
          );
          const unmuteSelector = '[aria-label="Unmute" i], [aria-label="Unmute audio" i], [aria-label="Turn on sound" i], [aria-label="Audio is muted" i], [aria-label="Unmute music" i]';
          const postSelector = 'article, [role="article"]';
          const mutedPosts = new WeakSet();
          // Photo soundtracks can mount their player only after the speaker
          // button is activated. Let Instagram resolve and play its own track.
          const attemptedSound = new WeakSet();
          const enablePhotoSound = label => {
            const post = label.closest(postSelector);
            const button = label.closest('button, [role="button"]');
            if (!post || !button || !post.contains(button) || !window.__vigilAudioPreferred
                || document.hidden || mutedPosts.has(post) || attemptedSound.has(button)
                || !label.matches(unmuteSelector) || post.querySelector('video, audio')
                || !post.querySelector('img') || button.closest('a, [aria-hidden="true"], [inert]')
                || post.closest('[data-vigil-single-reel-card="blocked"], [data-vigil-instagram-comments-sheet]')) return;
            const rect = button.getBoundingClientRect();
            if (!button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2))) return;
            attemptedSound.add(button);
            synchronizingAudioControl = true;
            try { button.click(); } finally { synchronizingAudioControl = false; }
          };
          const photoControls = new IntersectionObserver(entries => {
            for (const entry of entries) if (entry.isIntersecting) enablePhotoSound(entry.target);
          });
          const watchPhotoSound = root => {
            if (root.matches?.(unmuteSelector)) photoControls.observe(root);
            root.querySelectorAll(unmuteSelector).forEach(label => photoControls.observe(label));
          };
          const instagramUnmuteControlFor = (media) => {
            let container = media?.parentElement || null;
            for (let depth = 0; container && depth < 10; depth += 1) {
              const mediaInContainer = container.querySelectorAll?.('video, audio') || [];
              if (mediaInContainer.length === 1 && mediaInContainer[0] === media) {
                const labelled = container.querySelector?.(unmuteSelector);
                if (labelled) return labelled.closest('button, [role="button"]') || labelled;
              }
              if (container.matches(postSelector)) break;
              container = container.parentElement;
            }
            return null;
          };
          const applyAudioPreference = (media) => {
            if (!(media instanceof HTMLMediaElement)) return;
            const source = mediaSourceKey(media);
            let state = audioState.get(media);
            if (!state || state.source !== source) {
              state = { source, initialized: false, userChoseMute: false };
              audioState.set(media, state);
            }
            if (!window.__vigilAudioPreferred) {
              // defaultMuted writes the observed `muted` attribute even when
              // already true. Rewriting it here starves rendering in a loop.
              if (!media.defaultMuted) media.defaultMuted = true;
              if (!media.muted) media.muted = true;
              return;
            }
            if (state.userChoseMute || mutedPosts.has(media.closest(postSelector))) return;
            const unmuteControl = instagramUnmuteControlFor(media);
            if (unmuteControl && media.muted) {
              // Use Instagram's own control so its icon/framework state agrees
              // with the physical media element. Synthetic clicks are excluded
              // from the user-choice listener below.
              synchronizingAudioControl = true;
              try { unmuteControl.click(); } catch (_) {}
              finally { synchronizingAudioControl = false; }
            }
            if (!state.initialized || media.muted || media.defaultMuted) {
              state.initialized = true;
              media.defaultMuted = false;
              media.muted = false;
            }
          };
          const scanMedia = (root = document) => {
            if (root instanceof HTMLMediaElement) applyAudioPreference(root);
            root.querySelectorAll?.('video, audio').forEach(applyAudioPreference);
          };
          const isVisible = (media) => {
            if (!(media instanceof HTMLMediaElement) || !media.isConnected || media.ended) return false;
            // A soundtrack with no controls has a zero-sized audio element.
            // Resume only when its own photo is still in the foreground.
            if (media instanceof HTMLAudioElement && !media.controls) {
              const post = media.closest(postSelector);
              if (!post || post.querySelector('video') || mutedPosts.has(post)) return false;
              return [...post.querySelectorAll('img')].some(image => {
                const box = image.getBoundingClientRect();
                if (box.width < 180 || box.height < 160) return false;
                const hit = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2);
                return hit && post.contains(hit);
              });
            }
            const rect = media.getBoundingClientRect();
            const viewport = window.visualViewport;
            const width = viewport?.width || innerWidth;
            const height = viewport?.height || innerHeight;
            return rect.width > 1 && rect.height > 1
              && rect.right > 0 && rect.bottom > 0
              && rect.left < width && rect.top < height;
          };
          // Polaris omits the licensed clip from photo fragments. Ask for
          // details only after a permitted photo settles in the foreground.
          const photoMusic = (() => {
            if (window !== window.top || location.hostname !== 'www.instagram.com') return null;
            const cache = new Map();
            let selection = null, timer = 0, suspended = false, cooldown = 0;
            const postCode = path => path.match(/^\/(?:[\w.]+\/)?p\/([\w-]+)\/?$/)?.[1];
            const foreground = () => {
              if (document.hidden || suspended) return null;
              const code = postCode(location.pathname);
              if (!code && location.pathname !== '/') return null;
              const root = document.documentElement;
              if (code && root.dataset.vigilSingleReel !== code) return null;
              if (document.querySelector('[data-vigil-instagram-comments-sheet="true"],[data-vigil-instagram-recipient-sheet="true"]')) return null;
              const cards = code ? document.querySelectorAll('[data-vigil-single-reel-card="allowed"]')
                : document.querySelectorAll('article[data-vigil-instagram-home-relationship="friend"],article[data-vigil-instagram-home-relationship="self"]');
              let best = null;
              for (const card of cards) {
                if (card.closest('[hidden],[inert],[aria-hidden=true]') || card.querySelector('video,audio:not([data-vigil-photo-song])')) continue;
                const box = card.getBoundingClientRect();
                if (box.bottom < 0 || box.top > innerHeight) continue;
                const id = code || [...card.querySelectorAll('a[href]')].map(link => postCode(link.pathname)).find(Boolean);
                if (!id) continue;
                for (const image of card.querySelectorAll(code ? 'img[data-vigil-single-reel-media="allowed"]' : 'img')) {
                  const r = image.getBoundingClientRect();
                  if (r.width < 180 || r.height < 150 || r.right <= innerWidth / 2 || r.left >= innerWidth / 2) continue;
                  const top = Math.max(0, r.top), bottom = Math.min(innerHeight, r.bottom);
                  const score = bottom - top;
                  if (score < Math.min(innerHeight, r.height) * .5 || score <= (best?.score || 0)
                      || !card.contains(document.elementFromPoint(innerWidth / 2, (top + bottom) / 2))) continue;
                  best = { id, card, score, right: Math.min(innerWidth, r.right), bottom: r.bottom };
                }
              }
              return best;
            };
            const stop = () => {
              const previous = selection;
              selection = null;
              clearTimeout(previous?.load);
              previous?.abort.abort();
              if (previous?.audio) {
                previous.audio.pause();
                previous.audio.removeAttribute('src');
                previous.audio.load();
                previous.audio.remove();
                previous.button.remove();
              }
            };
            const details = async item => {
              const saved = cache.get(item.id);
              if (saved && saved.until > Date.now()) return saved.clip;
              if (Date.now() < cooldown) return null;
              const db = window.require('PolarisRelayEnvironment').getStore().getSource();
              let pk;
              for (const key of db.getRecordIDs()) {
                const record = db.get(key);
                if (record?.code === item.id && /^\d{1,24}$/.test(record.pk)) { pk = record.pk; break; }
              }
              if (!pk) return null;
              const response = await fetch('/api/v1/media/' + pk + '/info/', {
                credentials: 'same-origin', redirect: 'error', signal: item.abort.signal,
                headers: { Accept: 'application/json', 'X-IG-App-ID': '936619743392459' }
              });
              if (!response.ok) {
                cooldown = Date.now() + (response.status === 429 ? 600000 : 60000);
                return null;
              }
              const post = (await response.json()).items?.[0];
              if (post?.code !== item.id || String(post.pk) !== String(pk) || ![1,8].includes(post.media_type)) return null;
              const music = post.music_metadata;
              const asset = music?.music_info?.music_asset_info;
              const rules = music?.music_info?.music_consumption_info;
              let clip = null;
              if (music?.audio_type === 'licensed_music' && rules?.should_mute_audio === false
                  && asset?.progressive_download_url && !asset.dark_message) {
                const url = new URL(asset.progressive_download_url);
                const start = rules.audio_asset_start_time_in_ms / 1000;
                const length = rules.overlap_duration_in_ms / 1000;
                if (url.protocol === 'https:' && /\.(cdninstagram\.com|fbcdn\.net)$/.test(url.hostname)
                    && Number.isFinite(start) && start >= 0 && length > 0 && Number.isFinite(length)) {
                  clip = { url: url.href, start, end: start + length, name: [asset.title, asset.display_artist].filter(Boolean).join(' · ') };
                }
              }
              if (cache.size >= 32) cache.delete(cache.keys().next().value);
              cache.set(item.id, { clip, until: Date.now() + 300000 });
              return clip;
            };
            const place = (button, photo) => {
              button.style.left = (photo.right - 50) + 'px';
              button.style.top = (photo.bottom - 50) + 'px';
            };
            const attach = (item, clip) => {
              if (!clip || selection !== item) return;
              const photo = foreground();
              if (photo?.id !== item.id || photo.card !== item.card) return;
              const audio = item.audio = document.createElement('audio');
              audio.dataset.vigilPhotoSong = '';
              audio.hidden = true;
              const button = item.button = document.createElement('button');
              button.type = 'button';
              button.dataset.vigilSongButton = '';
              button.style.cssText = 'position:fixed;z-index:10;border:none;border-radius:50%;background:#111c;color:white;width:36px;height:36px;padding:7px;display:grid;place-items:center';
              place(button, photo);
              const render = () => {
                const quiet = audio.paused || audio.muted;
                button.setAttribute('aria-label', (quiet ? 'Play song ' : 'Pause song ') + clip.name);
                button.innerHTML = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 9h4l5-4v14l-5-4H3Z"/><path d="' +
                  (quiet ? 'M16 9l6 6m0-6-6 6' : 'M16 8q4 4 0 8M19 5q7 7 0 14') + '"/></svg>';
              };
              const play = () => {
                if (selection !== item || !window.__vigilAudioPreferred || mutedPosts.has(item.card) || item.paused) return;
                if (audio.currentTime < clip.start || audio.currentTime >= clip.end) audio.currentTime = clip.start;
                audio.play()?.catch(render);
              };
              item.play = play;
              button.onclick = event => {
                event.stopPropagation();
                if (!window.__vigilAudioPreferred) { item.paused = false; window.__vigilSetAudioPreference(true); return; }
                item.paused = !audio.paused;
                if (item.paused) audio.pause();
                else { mutedPosts.delete(item.card); play(); }
              };
              for (const type of ['play','pause','volumechange']) audio.addEventListener(type, render);
              audio.onloadedmetadata = play;
              audio.ontimeupdate = () => {
                if (!audio.paused && audio.currentTime >= clip.end) audio.currentTime = clip.start;
              };
              audio.onended = play;
              audio.onerror = () => { if (selection === item) button.setAttribute('aria-label', 'Song unavailable'); };
              render();
              item.card.append(audio, button);
              audio.src = clip.url;
              audio.preload = 'metadata';
            };
            const update = () => {
              timer = 0;
              const photo = foreground();
              if (selection && (selection.id !== photo?.id || selection.card !== photo?.card
                  || selection.audio && !selection.audio.isConnected)) stop();
              if (!photo) return;
              if (selection) {
                if (selection.button) place(selection.button, photo);
                return;
              }
              const item = selection = { ...photo, abort: new AbortController() };
              item.load = setTimeout(() => {
                if (selection !== item) return;
                details(item).then(clip => attach(item, clip)).catch(() => {});
              }, 400);
            };
            const schedule = () => { if (!timer) timer = setTimeout(update, 100); };
            document.addEventListener('scroll', schedule, true);
            window.addEventListener('resize', schedule);
            window.addEventListener('pagehide', stop);
            window.addEventListener('pageshow', schedule);
            document.addEventListener('visibilitychange', () => document.hidden ? stop() : schedule());
            document.addEventListener('__vigilInstagramHistoryChanged', schedule);
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true,
              attributes: true, attributeFilter: ['data-vigil-single-reel-card','data-vigil-single-reel-media','data-vigil-instagram-home-relationship','data-vigil-instagram-comments-sheet','data-vigil-instagram-recipient-sheet'] });
            schedule();
            return {
              suspend() { suspended = true; stop(); },
              resume() { suspended = false; schedule(); },
              preference(enabled) { if (!enabled) selection?.audio?.pause(); else selection?.play?.(); }
            };
          })();
          window.__vigilSetAudioPreference = (enabled) => {
            window.__vigilAudioPreferred = Boolean(enabled);
            scanMedia();
            photoMusic?.preference(enabled);
            if (enabled) document.querySelectorAll(unmuteSelector).forEach(enablePhotoSound);
            bridge({ type: 'audio', enabled: window.__vigilAudioPreferred });
          };
          window.__vigilPauseAllMedia = () => {
            photoMusic?.suspend();
            allMedia().forEach((media) => {
              try { media.pause(); } catch (_) {}
            });
          };
          window.__vigilSuspendAllMedia = () => {
            photoMusic?.suspend();
            allMedia().forEach((media) => {
              if (media.paused || media.ended) return;
              suspendedMedia.add(media);
              try { media.pause(); } catch (_) {}
            });
            try {
              if (navigator.mediaSession) {
                navigator.mediaSession.metadata = null;
                navigator.mediaSession.setPositionState?.();
              }
            } catch (_) {}
          };
          window.__vigilResumeSuspendedMedia = () => {
            photoMusic?.resume();
            const pending = [...suspendedMedia];
            suspendedMedia.clear();
            if (document.visibilityState === 'hidden') return;
            pending.forEach((media) => {
              if (!isVisible(media)) return;
              try { media.play()?.catch?.(() => {}); } catch (_) {}
            });
          };
          document.addEventListener('click', (event) => {
            if (synchronizingAudioControl || !(event.target instanceof Element)) return;
            const control = event.target.closest('button, [role="button"]');
            if (!control) return;
            const labels = [control, ...control.querySelectorAll('[aria-label]')]
              .map(node => String(node.getAttribute('aria-label') || '').trim().toLowerCase());
            const choosingMute = labels.some(label => ['mute', 'mute audio', 'mute music', 'turn off sound', 'audio is playing'].includes(label));
            const choosingUnmute = labels.some(label => ['unmute', 'unmute audio', 'unmute music', 'turn on sound', 'audio is muted'].includes(label));
            // Opening/playing a shared Reel is not a request to save the
            // framework's temporary muted autoplay state as a user choice.
            if (!choosingMute && !choosingUnmute) return;
            const post = control.closest(postSelector);
            if (post && !post.querySelector('video')) {
              if (choosingMute) mutedPosts.add(post);
              else mutedPosts.delete(post);
            }
            let media = event.target.closest('video, audio');
            for (let container = control.parentElement, depth = 0; !media && container && depth < 10;
                container = container.parentElement, depth += 1) {
              const candidates = [...container.querySelectorAll('video, audio')];
              if (candidates.length === 1) media = candidates[0];
              if (container === post) break;
            }
            if (!(media instanceof HTMLMediaElement)) return;
            const state = audioState.get(media) || {
              source: mediaSourceKey(media), initialized: true, userChoseMute: false
            };
            state.userChoseMute = choosingMute;
            state.initialized = true;
            audioState.set(media, state);
          }, true);
          for (const type of ['play', 'playing', 'loadedmetadata', 'canplay', 'volumechange']) {
            document.addEventListener(type, (event) => applyAudioPreference(event.target), true);
          }
          new MutationObserver((records) => {
            records.forEach((record) => {
              if (record.attributeName === 'aria-label') {
                photoControls.unobserve(record.target);
                if (record.target.matches(unmuteSelector)) photoControls.observe(record.target);
              } else if (record.type === 'attributes') applyAudioPreference(record.target);
              record.addedNodes?.forEach((node) => {
                if (node instanceof Element) { scanMedia(node); watchPhotoSound(node); }
              });
            });
          }).observe(document.documentElement, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['muted', 'src', 'aria-label']
          });
          scanMedia();
          watchPhotoSound(document);
        })();
        """#.replacingOccurrences(of: "AUDIO_PREFERENCE", with: preference)
    }

    private static func instagramCompatibilityScript(audioEnabled: Bool) -> String {
        let preference = audioEnabled ? "true" : "false"
        return #"""
        (() => {
          const configuredAudioPreference = AUDIO_PREFERENCE;
          const documentID = (() => {
            const existing = String(window.__vigilDocumentID || '');
            if (existing) return existing;
            let generated = '';
            try { generated = crypto.randomUUID(); } catch (_) {}
            if (!generated) generated = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
            try {
              Object.defineProperty(window, '__vigilDocumentID', {
                value: generated,
                writable: false,
                configurable: false
              });
            } catch (_) {
              window.__vigilDocumentID = generated;
            }
            return generated;
          })();
          const bridge = (payload) => {
            try {
              window.webkit.messageHandlers.vigil.postMessage({ ...payload, documentID });
            } catch (_) {}
          };
          window.__vigilBridge = bridge;
          bridge({ type: 'documentReady' });

          if (window.__vigilInstagramCompatibilityInstalled) {
            window.__vigilSetAudioPreference?.(configuredAudioPreference);
            return;
          }
          window.__vigilInstagramCompatibilityInstalled = true;
          window.__vigilAudioPreferred = configuredAudioPreference;

          const mediaRoots = ROOT_REGISTRY_FACTORY();
          const mediaWithin = (root) => {
            if (!root?.querySelectorAll) return [];
            return [
              ...(root instanceof HTMLMediaElement ? [root] : []),
              ...root.querySelectorAll('video, audio')
            ];
          };
          const instagramUnmuteSelector = '[aria-label="Unmute" i]';
          const instagramUnmuteControlFor = (media) => {
            let container = media?.parentElement || null;
            for (let depth = 0; container && depth < 10; depth += 1) {
              const containedMedia = mediaWithin(container);
              if (containedMedia.length === 1 && containedMedia[0] === media) {
                const labelledControl = container.matches?.(instagramUnmuteSelector)
                  ? container
                  : container.querySelector(instagramUnmuteSelector);
                if (labelledControl) {
                  return labelledControl.closest('button, [role="button"]') || labelledControl;
                }
              }
              container = container.parentElement;
            }
            const documentMedia = mediaWithin(document);
            if (documentMedia.length !== 1 || documentMedia[0] !== media) return null;
            const labelledControl = document.querySelector(instagramUnmuteSelector);
            return labelledControl?.closest('button, [role="button"]') || labelledControl;
          };
          const synchronizeInstagramAudioIndicator = (media) => {
            if (media.dataset.vigilInstagramAudioIndicatorSynced === 'true') return false;
            const control = instagramUnmuteControlFor(media);
            if (!control) return false;
            media.dataset.vigilInstagramAudioIndicatorSynced = 'true';
            try {
              // Instagram owns the mute icon in framework state. Recreate the
              // state that icon represents, then use its own control so the UI
              // and the physical media element become audible together.
              media.muted = true;
              control.click();
            } catch (_) {
              delete media.dataset.vigilInstagramAudioIndicatorSynced;
              return false;
            }
            media.defaultMuted = false;
            media.muted = false;
            return true;
          };
          const applyAudioPreference = (media) => {
            if (!(media instanceof HTMLMediaElement)) return;
            if (!window.__vigilAudioPreferred) {
              if (media.dataset.vigilMutedByPreference !== 'true') {
                media.dataset.vigilMutedByPreference = 'true';
                media.dataset.vigilPreviousMuted = String(media.muted);
                media.dataset.vigilPreviousDefaultMuted = String(media.defaultMuted);
              }
              media.defaultMuted = true;
              media.muted = true;
              return;
            }
            if (media.dataset.vigilMutedByPreference === 'true') {
              media.muted = media.dataset.vigilPreviousMuted === 'true';
              media.defaultMuted = media.dataset.vigilPreviousDefaultMuted === 'true';
              delete media.dataset.vigilMutedByPreference;
              delete media.dataset.vigilPreviousMuted;
              delete media.dataset.vigilPreviousDefaultMuted;
            } else if (media.dataset.vigilInstagramAudioInitialized !== 'true') {
              // Match the companion's audio-on default without continuously
              // overriding Instagram's own subsequent tap-to-mute behavior.
              media.dataset.vigilInstagramAudioInitialized = 'true';
              if (!synchronizeInstagramAudioIndicator(media)) {
                media.defaultMuted = false;
                media.muted = false;
              }
            } else {
              // The video and its overlay control can mount in separate React
              // commits. Complete UI synchronization when that control arrives.
              synchronizeInstagramAudioIndicator(media);
            }
          };
          const scanMedia = (root) => mediaWithin(root).forEach(applyAudioPreference);
          const scanMediaNearControl = (control) => {
            let container = control?.parentElement || null;
            for (let depth = 0; container && depth < 10; depth += 1) {
              const containedMedia = mediaWithin(container);
              if (containedMedia.length === 1) {
                applyAudioPreference(containedMedia[0]);
                return;
              }
              container = container.parentElement;
            }
          };
          const installMediaRoot = (root) => {
            if (!root?.addEventListener || mediaRoots.has(root)) return;
            mediaRoots.add(root);
            const target = root === document ? document.documentElement : root;
            if (!target) return;
            new MutationObserver((records) => {
              records.forEach((record) => {
                if (record.type === 'attributes') {
                  if (record.target instanceof Element
                      && record.target.matches(instagramUnmuteSelector)) {
                    scanMediaNearControl(record.target);
                  }
                  return;
                }
                record.addedNodes?.forEach((node) => {
                  if (!(node instanceof Element || node instanceof DocumentFragment)) return;
                  scanMedia(node);
                  const controls = node instanceof Element
                    && node.matches(instagramUnmuteSelector)
                    ? [node, ...node.querySelectorAll(instagramUnmuteSelector)]
                    : [...node.querySelectorAll(instagramUnmuteSelector)];
                  controls.forEach(scanMediaNearControl);
                });
              });
            }).observe(target, {
              attributes: true,
              attributeFilter: ['aria-label'],
              childList: true,
              subtree: true
            });
            scanMedia(root);
          };
          installMediaRoot(document);
          window.__vigilShadowDOM?.subscribe(installMediaRoot);

          window.__vigilSetAudioPreference = (enabled) => {
            window.__vigilAudioPreferred = Boolean(enabled);
            mediaRoots.forEach(scanMedia);
            bridge({ type: 'audio', enabled: Boolean(enabled) });
          };
          window.__vigilPauseAllMedia = () => {
            mediaRoots.forEach((root) => mediaWithin(root).forEach((media) => media.pause()));
          };
          const suspendedMedia = new Set();
          const mediaIsVisible = (media) => {
            if (!(media instanceof HTMLMediaElement)
                || !media.isConnected
                || media.ended
                || document.visibilityState === 'hidden') return false;
            try {
              if (typeof media.checkVisibility === 'function'
                  && !media.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return false;
            } catch (_) {}
            const rect = media.getBoundingClientRect();
            const viewport = window.visualViewport;
            const width = viewport?.width || document.documentElement.clientWidth || window.innerWidth;
            const height = viewport?.height || document.documentElement.clientHeight || window.innerHeight;
            if (rect.width <= 1 || rect.height <= 1
                || rect.right <= 0 || rect.bottom <= 0
                || rect.left >= width || rect.top >= height) return false;
            let element = media;
            while (element instanceof Element) {
              const style = getComputedStyle(element);
              if (style.display === 'none'
                  || style.visibility === 'hidden'
                  || style.visibility === 'collapse'
                  || Number(style.opacity) === 0) return false;
              const root = element.getRootNode?.();
              element = element.parentElement || root?.host || null;
            }
            return true;
          };
          window.__vigilSuspendAllMedia = () => {
            window.__vigilRestoreReelHold?.();
            [...suspendedMedia].forEach((media) => {
              if (!(media instanceof HTMLMediaElement) || !media.isConnected || media.ended) {
                suspendedMedia.delete(media);
              }
            });
            mediaRoots.forEach((root) => mediaWithin(root).forEach((media) => {
              if (!(media instanceof HTMLMediaElement)
                  || !media.isConnected
                  || media.paused
                  || media.ended) return;
              suspendedMedia.add(media);
              try { media.pause(); } catch (_) {}
            }));
            try {
              if (navigator.mediaSession) {
                navigator.mediaSession.metadata = null;
                navigator.mediaSession.setPositionState?.();
              }
            } catch (_) {}
          };
          window.__vigilResumeSuspendedMedia = () => {
            const pending = [...suspendedMedia];
            suspendedMedia.clear();
            pending.forEach((media) => {
              if (!mediaIsVisible(media)) return;
              try {
                const playback = media.play();
                playback?.catch?.(() => {});
              } catch (_) {}
            });
          };

          let lastAppearance = null;
          let appearanceScheduled = false;
          const reportAppearance = () => {
            appearanceScheduled = false;
            const colors = [document.body, document.documentElement]
              .filter(Boolean)
              .map((element) => getComputedStyle(element).backgroundColor)
              .filter((value) => value && value !== 'transparent' && value !== 'rgba(0, 0, 0, 0)');
            let dark = matchMedia('(prefers-color-scheme: dark)').matches;
            for (const value of colors) {
              const match = value.match(/rgba?\(\s*([\d.]+)[, ]+\s*([\d.]+)[, ]+\s*([\d.]+)/i);
              if (!match) continue;
              const red = Number(match[1]);
              const green = Number(match[2]);
              const blue = Number(match[3]);
              dark = (red * 0.2126 + green * 0.7152 + blue * 0.0722) < 128;
              break;
            }
            if (lastAppearance === dark) return;
            lastAppearance = dark;
            bridge({ type: 'appearance', dark });
          };
          const scheduleAppearance = () => {
            if (appearanceScheduled) return;
            appearanceScheduled = true;
            requestAnimationFrame(reportAppearance);
          };
          new MutationObserver(scheduleAppearance).observe(document.documentElement, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['class', 'style', 'data-theme']
          });
          matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change', scheduleAppearance);
          addEventListener('pageshow', scheduleAppearance);
          scheduleAppearance();
        })();
        """#.replacingOccurrences(of: "AUDIO_PREFERENCE", with: preference)
            .replacingOccurrences(of: "ROOT_REGISTRY_FACTORY", with: rootRegistryFactory)
    }

    private static func common(audioEnabled: Bool, service: SocialService?) -> String {
        let preference = audioEnabled ? "true" : "false"
        return #"""
        (() => {
          const earlyMediaGate = window.__vigilEarlyMediaGate || null;
          const configuredAudioPreference = typeof earlyMediaGate?.audioPreferred === 'boolean'
            ? earlyMediaGate.audioPreferred
            : AUDIO_PREFERENCE;
          const documentID = (() => {
            const existing = String(window.__vigilDocumentID || '');
            if (existing) return existing;
            let generated = '';
            try { generated = crypto.randomUUID(); } catch (_) {}
            if (!generated) generated = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
            try {
              Object.defineProperty(window, '__vigilDocumentID', {
                value: generated,
                writable: false,
                configurable: false
              });
            } catch (_) {
              window.__vigilDocumentID = generated;
            }
            return generated;
          })();
          const bridge = (payload) => {
            try {
              window.webkit.messageHandlers.vigil.postMessage({ ...payload, documentID });
            } catch (_) {}
          };
          window.__vigilBridge = bridge;
          // Bind the native store before health, surface, text, or media events
          // can arrive. Fast cache-backed documents can otherwise publish their
          // one deduplicated ready event before didCommit's async identity read.
          bridge({ type: 'documentReady' });

          if (!window.__vigilCommonInstalled) {
            window.__vigilCommonInstalled = true;
            window.__vigilAudioPreferred = configuredAudioPreference;
            earlyMediaGate?.setAudioPreference(window.__vigilAudioPreferred);
            const shadowDOM = window.__vigilShadowDOM || null;
            const inspectionRoots = ROOT_REGISTRY_FACTORY([document]);
            shadowDOM?.forEach((root) => inspectionRoots.add(root));
            const queryAllInspectionRoots = (selector) => {
              const results = [];
              inspectionRoots.forEach((root) => {
                root.querySelectorAll?.(selector).forEach((element) => results.push(element));
              });
              return results;
            };
            const frameCommandChannel = '__vigilFrameCommandV1';
            const sendFrameCommand = (frame, command, value = null) => {
              try {
                frame.contentWindow?.postMessage({ channel: frameCommandChannel, command, value }, '*');
              } catch (_) {}
            };
            const relayFrameCommand = (command, value = null) => {
              queryAllInspectionRoots('iframe').forEach((frame) => {
                sendFrameCommand(frame, command, value);
              });
            };

            const applyAudioPreference = (root = document) => {
              const queryable = root?.querySelectorAll;
              const mediaElements = typeof queryable === 'function'
                ? [
                    ...(root instanceof Element && root.matches('video, audio') ? [root] : []),
                    ...root.querySelectorAll('video, audio')
                  ]
                : [];
              mediaElements.forEach((media) => {
                if (earlyMediaGate?.applyAudioPreference(media, window.__vigilAudioPreferred)) return;
                const shouldMute = !window.__vigilAudioPreferred;
                if (shouldMute) {
                  if (media.dataset.vigilMutedByPreference !== 'true') {
                    media.dataset.vigilMutedByPreference = 'true';
                    media.dataset.vigilPreviousMuted = String(media.muted);
                    media.dataset.vigilPreviousDefaultMuted = String(media.defaultMuted);
                  }
                  media.defaultMuted = true;
                  media.muted = true;
                } else if (media.dataset.vigilMutedByPreference === 'true') {
                  media.muted = media.dataset.vigilPreviousMuted === 'true';
                  media.defaultMuted = media.dataset.vigilPreviousDefaultMuted === 'true';
                  delete media.dataset.vigilMutedByPreference;
                  delete media.dataset.vigilPreviousMuted;
                  delete media.dataset.vigilPreviousDefaultMuted;
                }
              });
            };

            window.__vigilSetAudioPreference = (enabled) => {
              window.__vigilAudioPreferred = Boolean(enabled);
              earlyMediaGate?.setAudioPreference(window.__vigilAudioPreferred);
              inspectionRoots.forEach(applyAudioPreference);
              relayFrameCommand('audio', window.__vigilAudioPreferred);
              bridge({ type: 'audio', enabled: Boolean(enabled) });
            };

            window.__vigilPauseAllMedia = () => {
              queryAllInspectionRoots('video, audio').forEach((media) => {
                earlyMediaGate?.hold(media, false, true);
                media.pause();
              });
              earlyMediaGate?.suspendAudioContexts(true);
              relayFrameCommand('pause');
            };
            addEventListener('message', (event) => {
              if (event.source !== window.parent) return;
              const payload = event.data;
              if (!payload || payload.channel !== frameCommandChannel) return;
              if (payload.command === 'audio' && typeof payload.value === 'boolean') {
                window.__vigilAudioPreferred = payload.value;
                earlyMediaGate?.setAudioPreference(window.__vigilAudioPreferred);
                inspectionRoots.forEach(applyAudioPreference);
                relayFrameCommand('audio', payload.value);
              } else if (payload.command === 'pause') {
                queryAllInspectionRoots('video, audio').forEach((media) => {
                  earlyMediaGate?.hold(media, false, true);
                  media.pause();
                });
                earlyMediaGate?.suspendAudioContexts(true);
                relayFrameCommand('pause');
              }
            });

            let lastAppearance = null;
            let appearanceScheduled = false;
            const reportAppearance = () => {
              appearanceScheduled = false;
              const colors = [document.body, document.documentElement]
                .filter(Boolean)
                .map((element) => getComputedStyle(element).backgroundColor)
                .filter((value) => value && value !== 'transparent' && value !== 'rgba(0, 0, 0, 0)');
              let dark = matchMedia('(prefers-color-scheme: dark)').matches;
              for (const value of colors) {
                const match = value.match(/rgba?\(\s*([\d.]+)[, ]+\s*([\d.]+)[, ]+\s*([\d.]+)/i);
                if (!match) continue;
                const red = Number(match[1]);
                const green = Number(match[2]);
                const blue = Number(match[3]);
                dark = (red * 0.2126 + green * 0.7152 + blue * 0.0722) < 128;
                break;
              }
              if (lastAppearance === dark) return;
              lastAppearance = dark;
              bridge({ type: 'appearance', dark });
            };
            const scheduleAppearance = () => {
              if (appearanceScheduled) return;
              appearanceScheduled = true;
              requestAnimationFrame(reportAppearance);
            };
            new MutationObserver(scheduleAppearance).observe(document.documentElement, {
              childList: true, subtree: true, attributes: true,
              attributeFilter: ['class', 'style', 'data-theme']
            });
            matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change', scheduleAppearance);
            addEventListener('pageshow', scheduleAppearance);
            scheduleAppearance();

            const mediaElements = new Map();
            const mediaRequestFingerprints = new Map();
            const mediaRequestKinds = new Map();
            const pendingMedia = new Set();
            let nextMediaID = 1;
            let nextMediaToken = 1;
            let activeMediaRequests = 0;
            let mediaWorkScheduled = false;
            const maximumConcurrentMedia = window === window.top ? 12 : 4;
            const maximumImageBytes = 4 * 1024 * 1024;
            const videoPosterOverrides = new WeakMap();
            const renderedVideoPoster = (element) => String(
              element.poster || element.getAttribute('poster') || ''
            );
            const videoPosterFingerprint = (element) => {
              const rendered = renderedVideoPoster(element);
              const override = videoPosterOverrides.get(element);
              if (!override?.suppressed) return rendered;
              if (!rendered || rendered === override.url) return override.url;
              videoPosterOverrides.delete(element);
              delete element.dataset.vigilVideoPosterSuppressed;
              return rendered;
            };
            const suppressVideoPoster = (element) => {
              const poster = videoPosterFingerprint(element);
              if (!poster) return;
              videoPosterOverrides.set(element, { url: poster, suppressed: true });
              element.dataset.vigilVideoPosterSuppressed = 'true';
              if (element.hasAttribute('poster')) element.removeAttribute('poster');
            };
            const restoreVideoPoster = (element) => {
              const override = videoPosterOverrides.get(element);
              if (!override?.suppressed) return;
              videoPosterOverrides.delete(element);
              delete element.dataset.vigilVideoPosterSuppressed;
              if (renderedVideoPoster(element) !== override.url) element.poster = override.url;
            };
            const enforceVideoPosterSuppression = (element) => {
              const override = videoPosterOverrides.get(element);
              if (override?.suppressed && renderedVideoPoster(element) === override.url
                  && element.hasAttribute('poster')) {
                element.removeAttribute('poster');
              }
            };
            const videoSourceFingerprint = (element) => JSON.stringify({
              current: String(element.currentSrc || element.src || ''),
              declared: String(element.getAttribute('src') || ''),
              sources: [...element.querySelectorAll('source')].map((source) => [
                String(source.getAttribute('src') || ''),
                String(source.getAttribute('srcset') || ''),
                String(source.getAttribute('media') || ''),
                String(source.getAttribute('type') || '')
              ])
            });
            const mediaFingerprint = (element) => element instanceof HTMLVideoElement
              ? JSON.stringify({
                  source: videoSourceFingerprint(element),
                  poster: videoPosterFingerprint(element)
                })
              : String(element.currentSrc || element.src || '');
            const pageAllowsPlayback = () => document.documentElement.dataset.vigilPageVerdict === 'safe';
            const mediaAllowsPlayback = (media) => !(media instanceof HTMLVideoElement)
              || (
                media.dataset.vigilMediaVerdict !== 'sensitive'
                && media.dataset.vigilVideoFrameVerdict === 'safe'
                && media.dataset.vigilVideoFrameFingerprint === videoSourceFingerprint(media)
              );
            earlyMediaGate?.setEligibilityResolver((media) => (
              pageAllowsPlayback() && mediaAllowsPlayback(media)
            ));
            earlyMediaGate?.setAudioContextEligibilityResolver(() => pageAllowsPlayback());
            const gatePlayback = (media, rememberIntent = false) => {
              if (!(media instanceof HTMLMediaElement)) return true;
              const mediaSafe = mediaAllowsPlayback(media);
              if (pageAllowsPlayback() && mediaSafe) {
                earlyMediaGate?.allow(media, true);
                if (media.dataset.vigilResumeWhenSafe === 'true' && document.visibilityState !== 'hidden') {
                  delete media.dataset.vigilResumeWhenSafe;
                  media.play().catch(() => {});
                }
                return true;
              }
              const permanentlyBlocked = document.documentElement.dataset.vigilPageVerdict === 'sensitive'
                || (media instanceof HTMLVideoElement && media.dataset.vigilMediaVerdict === 'sensitive');
              if (permanentlyBlocked) delete media.dataset.vigilResumeWhenSafe;
              else if (rememberIntent && !media.paused) media.dataset.vigilResumeWhenSafe = 'true';
              earlyMediaGate?.hold(media, rememberIntent, permanentlyBlocked);
              if (!media.paused) media.pause();
              return false;
            };
            const refreshPlaybackGates = () => {
              queryAllInspectionRoots('video, audio').forEach((media) => gatePlayback(media));
              earlyMediaGate?.refreshAudioContexts();
            };
            const stopAllMediaForPage = () => {
              queryAllInspectionRoots('video, audio').forEach((media) => {
                delete media.dataset.vigilResumeWhenSafe;
                earlyMediaGate?.hold(media, false, true);
                if (!media.paused) media.pause();
              });
              earlyMediaGate?.suspendAudioContexts(true);
              relayFrameCommand('pause');
            };
            const currentVideoFrameVerdict = (element) => (
              element.dataset.vigilVideoFrameFingerprint === videoSourceFingerprint(element)
                ? element.dataset.vigilVideoFrameVerdict || 'unknown'
                : 'unknown'
            );
            const currentVideoPosterVerdict = (element) => (
              element.dataset.vigilVideoPosterFingerprint === videoPosterFingerprint(element)
                ? element.dataset.vigilVideoPosterVerdict || 'unknown'
                : 'unknown'
            );
            const applyVideoVisualVerdict = (element) => {
              const frameVerdict = currentVideoFrameVerdict(element);
              const poster = videoPosterFingerprint(element);
              const posterVerdict = poster ? currentVideoPosterVerdict(element) : 'none';
              const posterSuppressed = element.dataset.vigilVideoPosterSuppressed === 'true';
              let verdict = 'unknown';
              if (frameVerdict === 'sensitive') {
                verdict = 'sensitive';
              } else if (!posterSuppressed && poster && posterVerdict === 'sensitive') {
                verdict = 'sensitive';
              } else if (!posterSuppressed && poster && posterVerdict === 'safe') {
                verdict = 'safe';
              } else if ((!poster || posterSuppressed) && frameVerdict === 'safe') {
                verdict = 'safe';
              }
              element.dataset.vigilMediaVerdict = verdict;
              gatePlayback(element);
              return verdict;
            };

            const ensureMediaIdentity = (element) => {
              let id = element.dataset.vigilMediaId;
              if (!id || (mediaElements.has(id) && mediaElements.get(id) !== element)) {
                id = String(nextMediaID++);
                element.dataset.vigilMediaId = id;
                element.dataset.vigilMediaVerdict = 'unknown';
              }
              mediaElements.set(id, element);
              if (element instanceof HTMLVideoElement) {
                enforceVideoPosterSuppression(element);
                const sourceFingerprint = videoSourceFingerprint(element);
                if (element.dataset.vigilVideoSourceFingerprint !== sourceFingerprint) {
                  element.dataset.vigilVideoSourceFingerprint = sourceFingerprint;
                  element.dataset.vigilVideoFrameVerdict = 'unknown';
                  delete element.dataset.vigilVideoFrameFingerprint;
                }
                const posterFingerprint = videoPosterFingerprint(element);
                if (element.dataset.vigilVideoPosterFingerprint !== posterFingerprint) {
                  element.dataset.vigilVideoPosterFingerprint = posterFingerprint;
                  element.dataset.vigilVideoPosterVerdict = 'unknown';
                  element.dataset.vigilVideoPosterRetry = '0';
                  delete element.dataset.vigilVideoPosterDeferred;
                  if (posterFingerprint) element.dataset.vigilVideoPosterPending = 'true';
                  else {
                    delete element.dataset.vigilVideoPosterPending;
                    delete element.dataset.vigilVideoPosterSuppressed;
                  }
                }
              }
              const fingerprint = mediaFingerprint(element);
              if (element.dataset.vigilMediaFingerprint !== fingerprint) {
                element.dataset.vigilMediaFingerprint = fingerprint;
                element.dataset.vigilMediaRetry = '0';
                if (element.dataset.vigilMediaInFlight) element.dataset.vigilMediaSuperseded = 'true';
                if (element instanceof HTMLVideoElement) applyVideoVisualVerdict(element);
                else {
                  element.dataset.vigilMediaVerdict = 'unknown';
                  gatePlayback(element);
                }
              }
              return id;
            };
            const drawMedia = (source, sourceWidth, sourceHeight) => {
              try {
                const width = Math.max(1, Number(sourceWidth) || 1);
                const height = Math.max(1, Number(sourceHeight) || 1);
                if (width < 32 || height < 32) return null;
                const scale = Math.min(1, 640 / Math.max(width, height));
                const canvas = document.createElement('canvas');
                canvas.width = Math.max(1, Math.round(width * scale));
                canvas.height = Math.max(1, Math.round(height * scale));
                canvas.getContext('2d', { alpha: false })?.drawImage(source, 0, 0, canvas.width, canvas.height);
                const dataURL = canvas.toDataURL('image/jpeg', 0.76);
                return dataURL.length <= maximumImageBytes * 1.38 ? dataURL : null;
              } catch (_) { return null; }
            };
            const captureRenderedMedia = (element) => drawMedia(
              element,
              element.naturalWidth || element.videoWidth || element.clientWidth,
              element.naturalHeight || element.videoHeight || element.clientHeight
            );
            const captureImageBlob = async (blob) => {
              if (typeof createImageBitmap === 'function') {
                try {
                  const bitmap = await createImageBitmap(blob);
                  const dataURL = drawMedia(bitmap, bitmap.width, bitmap.height);
                  bitmap.close?.();
                  if (dataURL) return dataURL;
                } catch (_) {}
              }
              return await new Promise((resolve) => {
                const objectURL = URL.createObjectURL(blob);
                const image = new Image();
                const finish = (value) => {
                  clearTimeout(timeout);
                  image.onload = null;
                  image.onerror = null;
                  URL.revokeObjectURL(objectURL);
                  resolve(value);
                };
                const timeout = setTimeout(() => finish(null), 5000);
                image.onload = () => finish(drawMedia(image, image.naturalWidth, image.naturalHeight));
                image.onerror = () => finish(null);
                image.src = objectURL;
              });
            };
            const captureCORSResource = async (value) => {
              let resourceURL;
              try {
                resourceURL = new URL(value, location.href);
                if (!['https:', 'data:', 'blob:'].includes(resourceURL.protocol)) return null;
              } catch (_) { return null; }
              const controller = new AbortController();
              const timeout = setTimeout(() => controller.abort(), 5000);
              try {
                const response = await fetch(resourceURL.href, {
                  cache: 'force-cache',
                  credentials: 'omit',
                  mode: 'cors',
                  redirect: 'follow',
                  signal: controller.signal
                });
                if (!response.ok || !String(response.headers.get('content-type') || '').toLowerCase().startsWith('image/')) {
                  return null;
                }
                const blob = await response.blob();
                if (blob.size < 1 || blob.size > maximumImageBytes) return null;
                return await captureImageBlob(blob);
              } catch (_) {
                return null;
              } finally {
                clearTimeout(timeout);
              }
            };
            const videoFrameReady = (element) => element.readyState >= 2
              && element.videoWidth >= 32 && element.videoHeight >= 32;
            const mediaCaptureKind = (element) => {
              if (element instanceof HTMLImageElement) {
                return element.complete && element.naturalWidth >= 32 && element.naturalHeight >= 32
                  ? 'image'
                  : null;
              }
              if (!(element instanceof HTMLVideoElement)) return null;
              const poster = videoPosterFingerprint(element);
              const posterPending = poster && element.dataset.vigilVideoPosterPending === 'true';
              const posterDeferred = element.dataset.vigilVideoPosterDeferred === 'true';
              if (posterPending && !posterDeferred) return 'videoPoster';
              if (videoFrameReady(element)
                  && (
                    element.dataset.vigilForceMediaInspection === 'true'
                    || !['safe', 'sensitive'].includes(element.dataset.vigilVideoFrameVerdict)
                    || element.dataset.vigilVideoFrameFingerprint !== videoSourceFingerprint(element)
                  )) {
                return 'videoFrame';
              }
              if (posterPending && posterDeferred) return null;
              if (poster
                  && (
                    !['safe', 'sensitive'].includes(element.dataset.vigilVideoPosterVerdict)
                    || element.dataset.vigilVideoPosterFingerprint !== poster
                  )) {
                return 'videoPoster';
              }
              return null;
            };
            const captureMedia = async (element, captureKind) => {
              if (captureKind === 'videoPoster') {
                const poster = videoPosterFingerprint(element);
                return poster ? await captureCORSResource(poster) : null;
              }
              const rendered = captureRenderedMedia(element);
              if (rendered) return rendered;
              if (captureKind !== 'image') return null;
              const resource = String(element.currentSrc || element.src || '');
              return resource ? await captureCORSResource(resource) : null;
            };

            let mediaObserver = null;
            let pendingMediaWorkFlush = null;
            let pendingMediaWorkFrame = 0;
            const scheduleMediaWork = () => {
              if (mediaWorkScheduled) return;
              mediaWorkScheduled = true;
              const flush = () => {
                if (!mediaWorkScheduled) return;
                mediaWorkScheduled = false;
                pendingMediaWorkFlush = null;
                pendingMediaWorkFrame = 0;
                while (activeMediaRequests < maximumConcurrentMedia && pendingMedia.size) {
                  let element = [...pendingMedia].find((candidate) => candidate.dataset.vigilNearViewport === 'true');
                  if (!element) element = pendingMedia.values().next().value;
                  pendingMedia.delete(element);
                  if (!(element instanceof HTMLImageElement || element instanceof HTMLVideoElement)
                      || !element.isConnected || element.dataset.vigilMediaInFlight) continue;
                  const captureKind = mediaCaptureKind(element);
                  if (!captureKind) {
                    if (element.dataset.vigilLoadListener !== 'true') {
                      element.dataset.vigilLoadListener = 'true';
                      element.addEventListener(element instanceof HTMLVideoElement ? 'loadeddata' : 'load', () => {
                        delete element.dataset.vigilLoadListener;
                        queueMedia(element, true);
                      }, { once: true });
                    }
                    continue;
                  }
                  submitMedia(element, captureKind);
                }
              };
              // Hidden WKWebView documents suspend animation frames. Continue
              // the same bounded safety work while authorized audio plays.
              pendingMediaWorkFlush = flush;
              if (document.visibilityState === 'hidden') setTimeout(flush, 0);
              else pendingMediaWorkFrame = requestAnimationFrame(flush);
            };
            document.addEventListener('visibilitychange', () => {
              if (document.visibilityState !== 'hidden' || !pendingMediaWorkFrame || !pendingMediaWorkFlush) return;
              // A frame queued while visible can become parked at backgrounding.
              // Transfer it once so fresh classifications cannot deadlock.
              cancelAnimationFrame(pendingMediaWorkFrame);
              pendingMediaWorkFrame = 0;
              setTimeout(pendingMediaWorkFlush, 0);
            });
            const queueMedia = (element, priority = false, force = false) => {
              if (!(element instanceof HTMLImageElement || element instanceof HTMLVideoElement) || !element.isConnected) return;
              ensureMediaIdentity(element);
              if (force) element.dataset.vigilForceMediaInspection = 'true';
              if (!priority && mediaObserver && element.dataset.vigilNearViewport !== 'true') return;
              if (element.dataset.vigilMediaInFlight) return;
              if (element instanceof HTMLImageElement
                  && element.dataset.vigilMediaVerdict === 'safe'
                  && element.dataset.vigilForceMediaInspection !== 'true') return;
              pendingMedia.add(element);
              scheduleMediaWork();
            };
            // An explicit group export can include attachments outside the
            // viewport. Inspect them through the ordinary classifier without
            // scrolling the chat or changing any verdict/visibility gate.
            document.addEventListener('vigilSnapchatInspectPhoto', event => {
              const photo = event.target;
              if (photo instanceof HTMLImageElement && photo.closest('.aXEpU .ET_CR')
                  && ['www.snapchat.com', 'web.snapchat.com', 'snapchat.com'].includes(location.hostname)
                  && location.protocol === 'https:' && /^\/web(?:\/|$)/.test(location.pathname)
                  && document.hasFocus() && document.visibilityState === 'visible'
                  && document.documentElement.dataset.vigilPageVerdict === 'safe'
                  && photo.dataset.vigilMediaVerdict !== 'sensitive') queueMedia(photo, true);
            });
            const submitMedia = async (element, captureKind) => {
              const id = ensureMediaIdentity(element);
              const fingerprint = mediaFingerprint(element);
              const token = String(nextMediaToken++);
              element.dataset.vigilMediaToken = token;
              element.dataset.vigilMediaInFlight = token;
              mediaRequestFingerprints.set(token, fingerprint);
              mediaRequestKinds.set(token, captureKind);
              element.dataset.vigilMediaCaptureKind = captureKind;
              delete element.dataset.vigilForceMediaInspection;
              activeMediaRequests += 1;
              const dataURL = await captureMedia(element, captureKind);
              if (!element.isConnected || element.dataset.vigilMediaInFlight !== token
                  || mediaFingerprint(element) !== fingerprint) {
                if (element.dataset.vigilMediaInFlight === token) delete element.dataset.vigilMediaInFlight;
                mediaRequestFingerprints.delete(token);
                mediaRequestKinds.delete(token);
                delete element.dataset.vigilMediaSuperseded;
                activeMediaRequests = Math.max(0, activeMediaRequests - 1);
                if (element.isConnected) queueMedia(element, true);
                scheduleMediaWork();
                return;
              }
              bridge({
                type: 'mediaCandidate',
                documentID,
                id,
                token,
                kind: captureKind,
                dataURL: dataURL || '',
                captureFailed: !dataURL
              });
              // A missing native response must not permanently strand the queue.
              setTimeout(() => {
                if (element.dataset.vigilMediaInFlight !== token) return;
                delete element.dataset.vigilMediaInFlight;
                mediaRequestFingerprints.delete(token);
                mediaRequestKinds.delete(token);
                delete element.dataset.vigilMediaSuperseded;
                activeMediaRequests = Math.max(0, activeMediaRequests - 1);
                queueMedia(element, true, true);
                scheduleMediaWork();
              }, 30000);
            };
            const scheduleVideoPosterRetry = (element) => {
              const poster = videoPosterFingerprint(element);
              if (!poster) return;
              const previousRetry = Number(element.dataset.vigilVideoPosterRetry || 0);
              if (previousRetry >= 6) return;
              const retry = previousRetry + 1;
              element.dataset.vigilVideoPosterRetry = String(retry);
              const attempt = () => {
                if (!element.isConnected
                    || videoPosterFingerprint(element) !== poster
                    || currentVideoPosterVerdict(element) !== 'unknown') return;
                if (element.dataset.vigilMediaInFlight) {
                  setTimeout(attempt, 500);
                  return;
                }
                delete element.dataset.vigilVideoPosterDeferred;
                queueMedia(element, true, true);
              };
              setTimeout(attempt, Math.min(30000, 1000 * (2 ** retry)));
            };

            window.__vigilResolveMedia = (resolvedDocumentID, id, token, verdict) => {
              if (String(resolvedDocumentID) !== documentID) return;
              const element = mediaElements.get(String(id));
              if (!element || element.dataset.vigilMediaToken !== String(token)
                  || element.dataset.vigilMediaInFlight !== String(token)
                  || !['safe', 'sensitive', 'unknown'].includes(verdict)) return;
              const submittedFingerprint = mediaRequestFingerprints.get(String(token));
              const submittedKind = mediaRequestKinds.get(String(token));
              const fingerprintChanged = submittedFingerprint === undefined
                || !['image', 'videoPoster', 'videoFrame'].includes(submittedKind)
                || submittedFingerprint !== mediaFingerprint(element)
                || submittedFingerprint !== element.dataset.vigilMediaFingerprint;
              delete element.dataset.vigilMediaInFlight;
              mediaRequestFingerprints.delete(String(token));
              mediaRequestKinds.delete(String(token));
              activeMediaRequests = Math.max(0, activeMediaRequests - 1);
              if (fingerprintChanged || element.dataset.vigilMediaSuperseded === 'true') {
                ensureMediaIdentity(element);
                delete element.dataset.vigilMediaSuperseded;
                queueMedia(element, true, true);
                scheduleMediaWork();
                return;
              }
              if (element instanceof HTMLVideoElement && submittedKind === 'videoPoster') {
                element.dataset.vigilVideoPosterVerdict = verdict;
                element.dataset.vigilVideoPosterFingerprint = videoPosterFingerprint(element);
                if (verdict === 'safe') {
                  element.dataset.vigilVideoPosterRetry = '0';
                  delete element.dataset.vigilVideoPosterPending;
                  delete element.dataset.vigilVideoPosterDeferred;
                  restoreVideoPoster(element);
                } else {
                  suppressVideoPoster(element);
                  if (verdict === 'unknown') {
                    element.dataset.vigilVideoPosterPending = 'true';
                    element.dataset.vigilVideoPosterDeferred = 'true';
                    scheduleVideoPosterRetry(element);
                  } else {
                    element.dataset.vigilVideoPosterRetry = '0';
                    delete element.dataset.vigilVideoPosterPending;
                    delete element.dataset.vigilVideoPosterDeferred;
                  }
                }
                applyVideoVisualVerdict(element);
                if (currentVideoFrameVerdict(element) === 'unknown'
                    && (
                      element.dataset.vigilPlaybackRequested === 'true'
                      || videoFrameReady(element)
                    )) {
                  queueMedia(element, true, true);
                }
                scheduleMediaWork();
                return;
              }
              if (element instanceof HTMLVideoElement && submittedKind === 'videoFrame') {
                if (element.dataset.vigilVideoFrameVerdict !== 'sensitive') {
                  element.dataset.vigilVideoFrameVerdict = verdict;
                }
                element.dataset.vigilVideoFrameFingerprint = videoSourceFingerprint(element);
                applyVideoVisualVerdict(element);
              } else if (element.dataset.vigilMediaVerdict !== 'sensitive') {
                element.dataset.vigilMediaVerdict = verdict;
              }
              if (verdict === 'safe') {
                element.dataset.vigilMediaRetry = '0';
                gatePlayback(element);
                if (element instanceof HTMLVideoElement && !element.paused) {
                  setTimeout(() => queueMedia(element, true, true), 6000);
                }
              } else if (verdict === 'sensitive') {
                delete element.dataset.vigilResumeWhenSafe;
                gatePlayback(element);
              } else {
                gatePlayback(element);
                const retry = Math.min(6, Number(element.dataset.vigilMediaRetry || 0) + 1);
                element.dataset.vigilMediaRetry = String(retry);
                setTimeout(() => queueMedia(element, true, true), Math.min(30000, 1000 * (2 ** retry)));
              }
              scheduleMediaWork();
            };

            const registerMediaTree = (node) => {
              if (!node?.querySelectorAll) return;
              const media = [
                ...(node instanceof Element && node.matches('img, video') ? [node] : []),
                ...node.querySelectorAll('img, video')
              ];
              media.forEach((element) => {
                const previousFingerprint = element.dataset.vigilMediaFingerprint;
                ensureMediaIdentity(element);
                mediaObserver?.observe(element);
                if (!mediaObserver) queueMedia(element, true);
                else if (previousFingerprint !== undefined
                    && previousFingerprint !== element.dataset.vigilMediaFingerprint) {
                  queueMedia(element);
                }
              });
            };
            if (typeof window.IntersectionObserver === 'function') {
              mediaObserver = new IntersectionObserver((entries) => {
                entries.forEach((entry) => {
                  entry.target.dataset.vigilNearViewport = String(entry.isIntersecting);
                  if (entry.isIntersecting) queueMedia(entry.target, true);
                });
              }, { rootMargin: '1500px 0px', threshold: 0.01 });
            }

            let responsiveMediaRefreshScheduled = false;
            let responsiveMediaRefreshDirty = false;
            let responsiveMediaIterator = null;
            const scheduleResponsiveMediaRefresh = () => {
              if (responsiveMediaRefreshScheduled) {
                responsiveMediaRefreshDirty = true;
                return;
              }
              responsiveMediaRefreshScheduled = true;
              responsiveMediaRefreshDirty = false;
              responsiveMediaIterator = mediaElements.values();
              const run = () => {
                let budget = 80;
                while (budget > 0) {
                  const item = responsiveMediaIterator.next();
                  if (item.done) {
                    responsiveMediaIterator = null;
                    responsiveMediaRefreshScheduled = false;
                    if (responsiveMediaRefreshDirty) scheduleResponsiveMediaRefresh();
                    return;
                  }
                  const element = item.value;
                  if (!element.isConnected) {
                    const id = element.dataset.vigilMediaId;
                    mediaObserver?.unobserve(element);
                    if (id && mediaElements.get(id) === element) mediaElements.delete(id);
                    pendingMedia.delete(element);
                  } else {
                    const previousFingerprint = element.dataset.vigilMediaFingerprint;
                    ensureMediaIdentity(element);
                    if (previousFingerprint !== element.dataset.vigilMediaFingerprint) {
                      queueMedia(element);
                    }
                  }
                  budget -= 1;
                }
                requestAnimationFrame(run);
              };
              requestAnimationFrame(run);
            };
            let responsiveDensityQuery = null;
            const handleResponsiveDensityChange = () => {
              armResponsiveDensityChange();
              scheduleResponsiveMediaRefresh();
              rescanAllVisuals();
            };
            const armResponsiveDensityChange = () => {
              responsiveDensityQuery?.removeEventListener?.('change', handleResponsiveDensityChange);
              responsiveDensityQuery?.removeListener?.(handleResponsiveDensityChange);
              responsiveDensityQuery = matchMedia(`(resolution: ${window.devicePixelRatio || 1}dppx)`);
              if (responsiveDensityQuery.addEventListener) {
                responsiveDensityQuery.addEventListener('change', handleResponsiveDensityChange);
              } else {
                responsiveDensityQuery.addListener?.(handleResponsiveDensityChange);
              }
            };
            const refreshSelectedMediaSource = (element) => {
              if (!(element instanceof HTMLImageElement || element instanceof HTMLVideoElement)
                  || !element.isConnected) return;
              const previousFingerprint = element.dataset.vigilMediaFingerprint;
              ensureMediaIdentity(element);
              if (previousFingerprint !== element.dataset.vigilMediaFingerprint) queueMedia(element);
            };

            let textRevision = 0;
            let textInspectionTimer = 0;
            let lastTextInspectionAt = 0;
            // Keep secondary user-generated items separate from the current
            // video and channel. A rejected item can then be removed on its own.
            const youtubeItemSelector = 'ytm-comment-renderer, ytd-comment-renderer, ytm-comment-view-model, '
              + 'ytd-comment-view-model, yt-comment-view-model, yt-comment-teaser-carousel-item-view-model, '
              + 'ytm-comments-entry-point-teaser-renderer, comments-entry-point-teaser-view-model, '
              + 'ytm-comments-entry-point-header-renderer, ytm-rich-item-renderer, ytd-rich-item-renderer, '
              + 'ytm-video-with-context-renderer, ytm-compact-video-renderer, ytd-compact-video-renderer, '
              + 'ytm-playlist-video-renderer, ytd-video-renderer, yt-lockup-view-model';
            const scopeYouTubeItems = YOUTUBE_ITEM_INSPECTION && window === window.top
              && ['m.youtube.com', 'www.youtube.com', 'youtube.com'].includes(location.hostname);
            let inspectedYouTubeItems = [];
            const extractPageText = (limit) => {
              if (!document.body) return { text: '', wasTruncated: false };
              const pieces = [];
              const groups = new Map();
              const page = [];
              inspectedYouTubeItems = [];
              let length = 0;
              let wasTruncated = false;
              for (const inspectionRoot of inspectionRoots) {
                const root = inspectionRoot === document ? document.body : inspectionRoot;
                if (!root || !root.isConnected) continue;
                const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
                  acceptNode: (node) => {
                    const parent = node.parentElement;
                    if (!parent || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE'].includes(parent.tagName)) {
                      return NodeFilter.FILTER_REJECT;
                    }
                    return NodeFilter.FILTER_ACCEPT;
                  }
                });
                for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                  let value = String(node.nodeValue || '').replace(/\s+/g, ' ').trim();
                  if (!value) continue;
                  if (length + value.length + 1 > limit) {
                    value = value.slice(0, Math.max(0, limit - length));
                    wasTruncated = true;
                  }
                  pieces.push(value);
                  if (scopeYouTubeItems) {
                    const item = node.parentElement.closest(youtubeItemSelector);
                    if (item) {
                      if (!groups.has(item)) groups.set(item, []);
                      groups.get(item).push(value);
                    } else page.push(value);
                  }
                  length += value.length + 1;
                  if (wasTruncated) break;
                }
                if (wasTruncated) break;
              }
              if (groups.size && groups.size <= 8192) {
                const parts = [page, ...groups.values()].map(nodes => nodes.join('\n'));
                const encoded = JSON.stringify(parts);
                if (encoded.length <= 32 * 24000) {
                  inspectedYouTubeItems = [...groups.keys()];
                  return { text: encoded, wasTruncated, youtubeItems: true };
                }
              }
              return { text: pieces.join('\n'), wasTruncated };
            };
            const inspectPageText = () => {
              textInspectionTimer = 0;
              lastTextInspectionAt = Date.now();
              const maximumTextLength = 512000;
              const chunkLength = 24000;
              const extracted = extractPageText(maximumTextLength);
              const revision = String(++textRevision);
              const total = Math.max(1, Math.ceil(extracted.text.length / chunkLength));
              for (let index = 0; index < total; index += 1) {
                bridge({
                  type: 'pageText', documentID, revision, index, total,
                  wasTruncated: extracted.wasTruncated, youtubeItems: extracted.youtubeItems === true,
                  text: extracted.text.slice(index * chunkLength, (index + 1) * chunkLength)
                });
              }
            };
            const scheduleTextInspection = (minimumDelay = 320) => {
              if (textInspectionTimer) return;
              const delay = Math.max(minimumDelay, 1500 - (Date.now() - lastTextInspectionAt));
              textInspectionTimer = setTimeout(() => {
                const run = () => inspectPageText();
                if ('requestIdleCallback' in window) requestIdleCallback(run, { timeout: 800 });
                else run();
              }, delay);
            };

            const backgroundURLs = (value) => [...String(value || '').matchAll(/url\((['"]?)(.*?)\1\)/gi)]
              .map((match) => String(match[2] || '').trim())
              .filter(Boolean);
            const isTrustedChromeBackground = (element, urls) => {
              const rect = element.getBoundingClientRect();
              if (rect.width < 1 || rect.height < 1 || rect.width > 144 || rect.height > 144) return false;
              if (!element.closest('button, a, nav, header, [role="button"], [role="tab"], [role="navigation"]')) return false;
              return urls.every((value) => {
                if (/^data:image\/svg\+xml[,;]/i.test(value)) return true;
                try {
                  const url = new URL(value, location.href);
                  const host = url.hostname.toLowerCase();
                  const path = url.pathname.toLowerCase();
                  if ((host === 'www.gstatic.com' || host === 'ssl.gstatic.com') && path.includes('/youtube/')) return true;
                  if (host.endsWith('.fbcdn.net') && path.includes('/rsrc.php')) return true;
                  if (host === 'static.cdninstagram.com' && path.includes('/rsrc.php')) return true;
                  if (['instagram.com', 'www.instagram.com', 'youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(host)
                      && (path.startsWith('/s/') || path.startsWith('/static/'))) return true;
                } catch (_) {}
                return false;
              });
            };
            const pendingBackgrounds = new Set();
            const pendingBackgroundTrees = new Map();
            let backgroundWorkScheduled = false;
            const isShadowInspectionRoot = (value) => (
              typeof ShadowRoot === 'function' && value instanceof ShadowRoot
            );
            const isConnectedInspectionRoot = (root) => (
              root === document || Boolean(root?.isConnected)
            );
            const visualMarkerForTree = (root) => {
              if (root === document) return document.documentElement;
              if (isShadowInspectionRoot(root)) return root.host;
              return root instanceof Element ? root : null;
            };
            const clearVisualTreePending = (root) => {
              const marker = visualMarkerForTree(root);
              if (!marker?.dataset) return;
              delete marker.dataset.vigilBackgroundSubtreePending;
              delete marker.dataset.vigilContentSubtreePending;
            };
            const visualTreeContains = (ancestor, candidate) => {
              if (ancestor === candidate) return true;
              if (ancestor === document) {
                return candidate instanceof Element && candidate.getRootNode() === document;
              }
              if (isShadowInspectionRoot(ancestor)) {
                return candidate === ancestor
                  || (candidate instanceof Element && candidate.getRootNode() === ancestor);
              }
              return ancestor instanceof Element
                && candidate instanceof Element
                && ancestor.contains(candidate);
            };
            const firstVisualTreeElement = (root, walker) => (
              root instanceof Element ? root : walker.nextNode()
            );
            // Incremental successors to the former markBackgroundPending,
            // backgroundInspectionRoots, and roots.forEach(inspectBackgroundMedia)
            // whole-subtree pass. Keep work bounded while preserving fail-closed
            // marking before any newly introduced background can paint.
            const inspectBackgroundElement = (element) => {
              if (!(element instanceof Element) || !element.isConnected || !element.dataset) return;
              // Probe past our own fail-closed CSS synchronously. JavaScript runs
              // to completion before WebKit can paint the temporary probe state.
              element.dataset.vigilBackgroundVerdict = 'inspecting';
              element.dataset.vigilBackgroundInspecting = 'true';
              element.dataset.vigilContentInspecting = 'true';
              element.dataset.vigilContentVerdict = 'inspecting';
              element.dataset.vigilContentBeforeVerdict = 'inspecting';
              element.dataset.vigilContentAfterVerdict = 'inspecting';
              let backgrounds;
              let contents;
              try {
                backgrounds = [
                  getComputedStyle(element).backgroundImage,
                  getComputedStyle(element, '::before').backgroundImage,
                  getComputedStyle(element, '::after').backgroundImage
                ];
                contents = [
                  getComputedStyle(element).content,
                  getComputedStyle(element, '::before').content,
                  getComputedStyle(element, '::after').content
                ];
              } catch (_) {
                element.dataset.vigilBackgroundVerdict = 'unknown';
                element.dataset.vigilContentVerdict = 'unknown';
                element.dataset.vigilContentBeforeVerdict = 'unknown';
                element.dataset.vigilContentAfterVerdict = 'unknown';
              } finally {
                delete element.dataset.vigilBackgroundInspecting;
                delete element.dataset.vigilContentInspecting;
              }
              if (backgrounds) {
                const urls = backgrounds.flatMap(backgroundURLs);
                if (!urls.length) {
                  const generated = backgrounds.some((value) => value && value !== 'none');
                  element.dataset.vigilBackgroundVerdict = generated ? 'safe' : 'none';
                } else {
                  element.dataset.vigilBackgroundVerdict = isTrustedChromeBackground(element, urls)
                    ? 'safe'
                    : 'unknown';
                }
              }
              if (contents) {
                const verdictForContent = (value) => {
                  const urls = backgroundURLs(value);
                  if (!urls.length) return 'none';
                  return isTrustedChromeBackground(element, urls) ? 'safe' : 'unknown';
                };
                element.dataset.vigilContentVerdict = verdictForContent(contents[0]);
                element.dataset.vigilContentBeforeVerdict = verdictForContent(contents[1]);
                element.dataset.vigilContentAfterVerdict = verdictForContent(contents[2]);
              }
            };
            const requestBackgroundWork = () => {
              if (backgroundWorkScheduled) return;
              backgroundWorkScheduled = true;
              const run = () => {
                backgroundWorkScheduled = false;
                let budget = 80;
                let directBudget = Math.min(40, budget);
                for (const element of pendingBackgrounds) {
                  pendingBackgrounds.delete(element);
                  inspectBackgroundElement(element);
                  budget -= 1;
                  directBudget -= 1;
                  if (directBudget <= 0) break;
                }
                if (budget > 0) {
                  for (const [root, job] of pendingBackgroundTrees) {
                    if (!isConnectedInspectionRoot(root)) {
                      pendingBackgroundTrees.delete(root);
                      continue;
                    }
                    while (budget > 0 && job.next) {
                      const element = job.next;
                      job.next = job.walker.nextNode();
                      inspectBackgroundElement(element);
                      budget -= 1;
                    }
                    if (!job.next) {
                      if (job.dirty) {
                        job.walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
                        job.next = firstVisualTreeElement(root, job.walker);
                        job.dirty = false;
                      } else {
                        pendingBackgroundTrees.delete(root);
                        clearVisualTreePending(root);
                      }
                    }
                    if (budget <= 0) break;
                  }
                }
                if (pendingBackgrounds.size || pendingBackgroundTrees.size) requestBackgroundWork();
              };
              if ('requestIdleCallback' in window) requestIdleCallback(run, { timeout: 500 });
              else setTimeout(run, 80);
            };
            const queueBackgroundElement = (element) => {
              if (!(element instanceof Element) || !element.isConnected) return;
              element.dataset.vigilBackgroundVerdict = 'unknown';
              element.dataset.vigilContentVerdict = 'unknown';
              element.dataset.vigilContentBeforeVerdict = 'unknown';
              element.dataset.vigilContentAfterVerdict = 'unknown';
              pendingBackgrounds.add(element);
              requestBackgroundWork();
            };
            const queueBackgroundTree = (node) => {
              if (!(node instanceof Element || node === document || isShadowInspectionRoot(node))
                  || !isConnectedInspectionRoot(node)) return;
              for (const [pendingRoot, pendingJob] of pendingBackgroundTrees) {
                if (!visualTreeContains(pendingRoot, node)) continue;
                // The pending ancestor already conceals this subtree. Mark its
                // pass dirty so a mutation behind the iterator is revisited
                // without scheduling a duplicate descendant walk.
                pendingJob.dirty = true;
                requestBackgroundWork();
                return;
              }
              for (const pendingRoot of [...pendingBackgroundTrees.keys()]) {
                if (!visualTreeContains(node, pendingRoot)) continue;
                pendingBackgroundTrees.delete(pendingRoot);
                clearVisualTreePending(pendingRoot);
              }
              // One ancestor marker fail-closes the complete subtree immediately.
              // A TreeWalker then inspects a bounded number of descendants per
              // idle slice instead of allocating and mutating a full query result.
              const marker = visualMarkerForTree(node);
              if (marker?.dataset) {
                marker.dataset.vigilBackgroundSubtreePending = 'true';
                marker.dataset.vigilContentSubtreePending = 'true';
              }
              const existing = pendingBackgroundTrees.get(node);
              if (existing) {
                existing.dirty = true;
                requestBackgroundWork();
                return;
              }
              const walker = document.createTreeWalker(node, NodeFilter.SHOW_ELEMENT);
              pendingBackgroundTrees.set(node, {
                walker,
                next: firstVisualTreeElement(node, walker),
                dirty: false
              });
              requestBackgroundWork();
            };

            window.__vigilResolvePageText = (resolvedDocumentID, revision, verdict, rejectedItems = []) => {
              if (String(resolvedDocumentID) !== documentID) return;
              if (String(revision) !== String(textRevision)) return;
              if (['safe', 'sensitive', 'unknown'].includes(verdict)) {
                for (const index of rejectedItems) inspectedYouTubeItems[index]?.remove();
                document.documentElement.dataset.vigilPageVerdict = verdict;
                if (verdict === 'sensitive') stopAllMediaForPage();
                else refreshPlaybackGates();
                document.dispatchEvent(new CustomEvent('__vigilPageVerdictChanged', {
                  detail: { verdict }
                }));
              }
            };

            const scheduleContentInspection = (records) => {
              let textChanged = false;
              records.forEach((record) => {
                if (record.type === 'attributes') {
                  registerMediaTree(record.target);
                  if (record.target instanceof HTMLSourceElement) {
                    registerMediaTree(record.target.closest('video, picture') || record.target.parentElement);
                  }
                } else if (record.type === 'childList') {
                  const noisyContainer = record.target instanceof Element
                    && record.target.closest('video, ytm-player, .html5-video-player, [role="slider"], [aria-valuenow]');
                  record.addedNodes?.forEach((node) => {
                    registerMediaTree(node);
                    if (!noisyContainer && node instanceof Element) textChanged = true;
                    else if (!noisyContainer && node.nodeType === Node.TEXT_NODE && String(node.nodeValue || '').trim()) {
                      textChanged = true;
                    }
                  });
                  if (!noisyContainer && record.removedNodes?.length) textChanged = true;
                } else if (record.type === 'characterData') {
                  const container = record.target.parentElement;
                  if (!container?.closest('video, ytm-player, .html5-video-player, [role="slider"], [aria-valuenow]')) {
                    textChanged = true;
                  }
                }
              });
              if (textChanged) scheduleTextInspection();
            };
            const contentMutationObserver = new MutationObserver(scheduleContentInspection);
            const contentObserverOptions = {
              childList: true, subtree: true, characterData: true,
              attributes: true, attributeFilter: ['src', 'srcset', 'sizes', 'media', 'type', 'poster']
            };
            const visualTreeForNode = (node) => {
              const root = node?.getRootNode?.();
              return isShadowInspectionRoot(root) ? root : document;
            };
            const queueStylesheetImpact = (node) => {
              if (!node?.querySelectorAll) return;
              const stylesheets = [
                ...(node instanceof Element && node.matches('style, link[rel~="stylesheet" i]')
                  ? [node]
                  : []),
                ...node.querySelectorAll('style, link[rel~="stylesheet" i]')
              ];
              if (!stylesheets.length) return;
              const affectedTree = visualTreeForNode(node);
              queueBackgroundTree(affectedTree);
              stylesheets.forEach((stylesheet) => {
                if (stylesheet instanceof HTMLLinkElement) {
                  stylesheet.addEventListener('load', () => {
                    queueBackgroundTree(affectedTree);
                  }, { once: true });
                }
              });
            };
            const scheduleBackgroundInspection = (records) => {
              records.forEach((record) => {
                if (record.type === 'attributes') {
                  queueBackgroundElement(record.target);
                  // Inline declarations normally affect only their element.
                  // Revisit descendants only when inherited custom properties
                  // could have changed; class selectors can affect descendants.
                  const customPropertyChanged = record.attributeName === 'style'
                    && /--[\w-]+\s*:/.test(`${record.oldValue || ''};${record.target.getAttribute('style') || ''}`);
                  if (record.attributeName === 'class' || customPropertyChanged) {
                    queueBackgroundTree(record.target);
                  }
                }
                if (record.type === 'childList') {
                  queueBackgroundElement(record.target);
                  if (record.target instanceof Element && record.target.matches('style')) {
                    queueStylesheetImpact(record.target);
                  }
                  record.addedNodes?.forEach((node) => {
                    queueBackgroundTree(node);
                    queueStylesheetImpact(node);
                  });
                }
                if (record.type === 'characterData'
                    && record.target.parentElement?.matches('style')) {
                  queueStylesheetImpact(record.target.parentElement);
                }
              });
            };
            const backgroundMutationObserver = new MutationObserver(scheduleBackgroundInspection);
            const backgroundObserverOptions = {
              childList: true, subtree: true,
              characterData: true,
              attributes: true, attributeOldValue: true, attributeFilter: ['class', 'style']
            };
            const rescanAllVisuals = () => {
              inspectionRoots.forEach((root) => {
                queueBackgroundTree(root);
              });
            };
            const activeVisualEffects = new WeakMap();
            const visualEffectKey = (event) => event.type.startsWith('animation')
              ? `animation:${event.animationName || ''}`
              : `transition:${event.propertyName || ''}`;
            const beginVisualEffect = (event) => {
              const target = event.target;
              if (!(target instanceof Element)) return;
              let active = activeVisualEffects.get(target);
              if (!active) {
                active = new Map();
                activeVisualEffects.set(target, active);
              }
              const key = visualEffectKey(event);
              active.set(key, Number(active.get(key) || 0) + 1);
              target.dataset.vigilVisualEffectPending = 'true';
              queueBackgroundTree(target);
            };
            const continueVisualEffect = (event) => {
              if (event.target instanceof Element) queueBackgroundTree(event.target);
            };
            const finishVisualEffect = (event) => {
              const target = event.target;
              if (!(target instanceof Element)) return;
              // Mark the final computed value unknown before releasing the
              // duration-long animation/transition hold.
              queueBackgroundTree(target);
              const active = activeVisualEffects.get(target);
              const key = visualEffectKey(event);
              const remaining = Number(active?.get(key) || 0) - 1;
              if (remaining > 0) active?.set(key, remaining);
              else active?.delete(key);
              if (!active?.size) {
                activeVisualEffects.delete(target);
                delete target.dataset.vigilVisualEffectPending;
              }
            };
            const installVisualEventListeners = (root) => {
              root.addEventListener('load', (event) => {
                if (event.target instanceof HTMLImageElement) {
                  refreshSelectedMediaSource(event.target);
                }
              }, true);
              root.addEventListener('loadeddata', (event) => {
                if (event.target instanceof HTMLVideoElement) {
                  refreshSelectedMediaSource(event.target);
                  queueMedia(event.target, true);
                }
              }, true);
              root.addEventListener('__vigilPlaybackInspectionRequested', (event) => {
                const video = event.target;
                if (!(video instanceof HTMLVideoElement)) return;
                video.dataset.vigilPlaybackRequested = 'true';
                queueMedia(video, true, true);
              }, true);
              ['animationstart', 'transitionrun'].forEach((eventName) => {
                root.addEventListener(eventName, beginVisualEffect, true);
              });
              root.addEventListener('animationiteration', continueVisualEffect, true);
              ['animationend', 'animationcancel', 'transitionend', 'transitioncancel']
                .forEach((eventName) => {
                  root.addEventListener(eventName, finishVisualEffect, true);
                });
              ['pointerover', 'pointerdown', 'focusin'].forEach((eventName) => {
                root.addEventListener(eventName, (event) => {
                  const target = event.target instanceof Element
                    ? event.target
                    : event.target?.parentElement;
                  queueBackgroundElement(target);
                  const interactive = target?.closest(
                    'button, a, input, textarea, select, label, [role="button"], [role="tab"], [tabindex]'
                  );
                  if (interactive !== target) queueBackgroundElement(interactive);
                }, true);
              });
            };
            const observedVisualRoots = new WeakSet();
            const installVisualRoot = (root) => {
              if (!root?.addEventListener || observedVisualRoots.has(root)) return;
              observedVisualRoots.add(root);
              inspectionRoots.add(root);
              const observationTarget = root === document ? document.documentElement : root;
              if (!observationTarget) return;
              contentMutationObserver.observe(observationTarget, contentObserverOptions);
              backgroundMutationObserver.observe(observationTarget, backgroundObserverOptions);
              installVisualEventListeners(root);
              registerMediaTree(observationTarget);
              queueBackgroundTree(root);
              queueStylesheetImpact(
                root === document ? (document.head || document.documentElement) : root
              );
              scheduleTextInspection();
            };
            inspectionRoots.forEach(installVisualRoot);
            shadowDOM?.subscribe(installVisualRoot);
            shadowDOM?.subscribeVisualMutations((root) => {
              if (root) {
                installVisualRoot(root);
                queueBackgroundTree(root);
              } else {
                rescanAllVisuals();
              }
            });
            const rescanResponsiveVisuals = () => {
              rescanAllVisuals();
              scheduleResponsiveMediaRefresh();
            };
            addEventListener('load', rescanAllVisuals, { once: true });
            addEventListener('pageshow', rescanResponsiveVisuals);
            matchMedia('(prefers-color-scheme: dark)').addEventListener?.(
              'change',
              rescanAllVisuals
            );
            addEventListener('orientationchange', rescanResponsiveVisuals, { passive: true });
            addEventListener('resize', rescanResponsiveVisuals, { passive: true });
            window.visualViewport?.addEventListener(
              'resize',
              rescanResponsiveVisuals,
              { passive: true }
            );
            armResponsiveDensityChange();

            // A bounded visible-area audit is a backstop for CSSOM properties
            // whose engine-native setters cannot be wrapped. Intercepted
            // mutations still fail close synchronously through the bootstrap.
            const auditVisibleVisuals = () => {
              const width = Math.max(1, window.innerWidth || 1);
              const height = Math.max(1, window.innerHeight || 1);
              inspectionRoots.forEach((root) => {
                const elementsFromPoint = root.elementsFromPoint?.bind(root);
                if (!elementsFromPoint || (root !== document && !root.isConnected)) return;
                for (let row = 0; row < 6; row += 1) {
                  for (let column = 0; column < 4; column += 1) {
                    const x = width * (column + 0.5) / 4;
                    const y = height * (row + 0.5) / 6;
                    elementsFromPoint(x, y).slice(0, 4).forEach(queueBackgroundElement);
                  }
                }
              });
            };
            setInterval(auditVisibleVisuals, 5000);
            scheduleTextInspection(0);

            // Re-check only registered near-viewport moving media. A new video
            // sample is never submitted while its prior native verdict is pending.
            setInterval(() => {
              for (const [id, media] of mediaElements) {
                if (!media.isConnected) {
                  mediaObserver?.unobserve(media);
                  mediaElements.delete(id);
                  pendingMedia.delete(media);
                  continue;
                }
                if (media.dataset.vigilNearViewport !== 'true') continue;
                if (media instanceof HTMLVideoElement && !media.paused && media.readyState >= 2) {
                  queueMedia(media, true, true);
                } else if (media instanceof HTMLImageElement && media.complete
                    && /\.(gif|webp)(?:$|[?#])/i.test(media.currentSrc || media.src || '')) {
                  queueMedia(media, true, true);
                }
              }
            }, 6000);

            let audioRefreshScheduled = false;
            const audioRefreshRoots = new Set();
            const scheduleAudioRefresh = (records) => {
              records.forEach((record) => {
                record.addedNodes?.forEach((node) => {
                  if (node instanceof Element) audioRefreshRoots.add(node);
                });
              });
              if (audioRefreshScheduled) return;
              audioRefreshScheduled = true;
              requestAnimationFrame(() => {
                audioRefreshScheduled = false;
                [...audioRefreshRoots].forEach((root) => {
                  applyAudioPreference(root);
                  const mediaElements = root.matches('video, audio')
                    ? [root, ...root.querySelectorAll('video, audio')]
                    : [...root.querySelectorAll('video, audio')];
                  mediaElements.forEach((media) => gatePlayback(media));
                });
                audioRefreshRoots.clear();
              });
            };
            const audioMutationObserver = new MutationObserver(scheduleAudioRefresh);
            const audioObserverOptions = {
              childList: true,
              subtree: true
            };
            const observedAudioRoots = new WeakSet();
            const installAudioRoot = (root) => {
              if (!root?.addEventListener || observedAudioRoots.has(root)) return;
              observedAudioRoots.add(root);
              inspectionRoots.add(root);
              const observationTarget = root === document ? document.documentElement : root;
              if (!observationTarget) return;
              audioMutationObserver.observe(observationTarget, audioObserverOptions);
              root.addEventListener('pointerup', (event) => {
                const media = event.target instanceof Element
                  ? event.target.closest('video, audio')
                  : null;
                if (media) {
                  if (event.isTrusted) {
                    // Let Instagram's own tap-to-mute handler record an explicit
                    // choice before supplying the audible-session fallback.
                    queueMicrotask(() => {
                      earlyMediaGate?.requestAudiblePlayback(media);
                      applyAudioPreference(media);
                    });
                  } else {
                    applyAudioPreference(media);
                  }
                }
              }, true);
              root.addEventListener('play', (event) => {
                const media = event.target;
                applyAudioPreference(media);
                if (media instanceof HTMLVideoElement) queueMedia(media, true);
                gatePlayback(media, true);
              }, true);
              root.addEventListener('load', (event) => {
                if (event.target instanceof HTMLIFrameElement) {
                  sendFrameCommand(event.target, 'audio', window.__vigilAudioPreferred);
                }
              }, true);
              applyAudioPreference(root);
              root.querySelectorAll?.('video, audio').forEach((media) => gatePlayback(media));
            };
            inspectionRoots.forEach(installAudioRoot);
            shadowDOM?.subscribe(installAudioRoot);
            refreshPlaybackGates();
            relayFrameCommand('audio', window.__vigilAudioPreferred);
          } else {
            window.__vigilSetAudioPreference(AUDIO_PREFERENCE);
          }
        })();
        """#.replacingOccurrences(of: "AUDIO_PREFERENCE", with: preference)
            .replacingOccurrences(of: "YOUTUBE_ITEM_INSPECTION", with: service == .youtube ? "true" : "false")
            .replacingOccurrences(of: "ROOT_REGISTRY_FACTORY", with: rootRegistryFactory)
    }

    private static func serviceScript(_ service: SocialService) -> String {
        switch service {
        case .instagram: instagramStable
        case .youtube: youtube
        case .linkedin: linkedin
        case .snapchat: snapchat + snapchatMobileLayout + snapchatStickers
        case .facebook, .x, .tiktok, .reddit:
            expandedSafetyScript(for: service) + expandedServiceScript(for: service)
        }
    }

    private static func expandedSafetyScript(for service: SocialService) -> String {
        guard service.focusedRoutePolicy != nil else { return "" }
        return mediaChildLockScript + (service == .reddit ? redditChildLockScript : "")
    }

    private static let mediaChildLockScript = requiredBundledSafetyScript(
        "media-child-lock", installationFlag: "__vigilExpandedMediaChildLockInstalled"
    )
    private static let redditChildLockScript = requiredBundledSafetyScript(
        "reddit-child-lock", installationFlag: "__vigilRedditChildLockInstalled"
    )

    private static func requiredBundledSafetyScript(_ name: String, installationFlag: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              !source.isEmpty else {
            return #"""
            (() => {
              document.documentElement.setAttribute('data-vigil-focused-safety-unavailable', 'true');
              const style = document.createElement('style');
              style.textContent = 'html[data-vigil-focused-safety-unavailable] body { visibility: hidden !important; }';
              document.documentElement.appendChild(style);
              window.__vigilBridge?.({ type: 'health', state: 'unsupported', detail: 'Required content safety controls could not be loaded.' });
            })();
            """#
        }
        // Safari's blocked.html is an extension resource. WKWebView stays on
        // its focused inbox when Reddit's explicit-query guard rejects content.
        let focusedSource = source.replacingOccurrences(
            of: "catch { return 'about:blank'; }",
            with: "catch { return 'https://www.reddit.com/message/inbox/'; }"
        )
        return #"""
        (() => {
          if (window.INSTALLATION_FLAG) return;
          REQUIRED_SAFETY_SOURCE
          window.INSTALLATION_FLAG = true;
        })();
        """#
            .replacingOccurrences(of: "REQUIRED_SAFETY_SOURCE", with: focusedSource)
            .replacingOccurrences(of: "INSTALLATION_FLAG", with: installationFlag)
    }

    // Shared route factory is used by both auth isolation and the service
    // adapter. Configuration is encoded from SocialService's native policy.
    private static let focusedSocialPolicyFactory = #"""
    ((configuration) => {
      if (!configuration || !Array.isArray(configuration.hosts)) return null;
      const authentication = configuration.authentication.map(pattern => new RegExp(pattern, 'i'));
      const allowed = configuration.allowed.map(pattern => new RegExp(pattern, 'i'));
      const restricted = configuration.restricted.map(pattern => new RegExp(pattern, 'i'));
      const canonical = (value, base = location.href) => {
        try {
          if (String(value).includes('\\') || /(?:^|\/)\.\.?(?:\/|$)/.test(String(value).split(/[?#]/)[0])) return null;
          const url = new URL(value, base);
          if (url.protocol !== 'https:' || (url.port && url.port !== '443')
              || url.username || url.password || !configuration.hosts.includes(url.hostname.toLowerCase())
              || url.pathname.includes('%')) return null;
          return url;
        } catch (_) { return null; }
      };
      const route = (value, base) => {
        const url = canonical(value, base);
        if (!url) return 'blocked';
        if (authentication.some(pattern => pattern.test(url.pathname))) return 'authentication';
        if (restricted.some(pattern => pattern.test(url.pathname))) return 'blocked';
        return allowed.some(pattern => pattern.test(url.pathname)) ? 'content' : 'blocked';
      };
      return Object.freeze({ configuration, canonical, route });
    })
    """#

    private static func expandedServiceScript(for service: SocialService) -> String {
        guard let policy = service.focusedRoutePolicy else { return "" }
        return focusedSocialAdapter
            .replacingOccurrences(of: "FOCUSED_POLICY_FACTORY", with: focusedSocialPolicyFactory)
            .replacingOccurrences(of: "FOCUSED_POLICY_CONFIGURATION", with: policy.javascriptConfiguration)
            .replacingOccurrences(of: "FOCUSED_SERVICE", with: service.rawValue)
            .replacingOccurrences(of: "ROOT_REGISTRY_FACTORY", with: rootRegistryFactory)
    }

    private static let focusedSocialAdapter = #"""
    (() => {
      const policy = FOCUSED_POLICY_FACTORY(FOCUSED_POLICY_CONFIGURATION);
      if (!policy || !policy.configuration.hosts.includes(location.hostname.toLowerCase())) return;
      const configuration = policy.configuration;
      if (window[configuration.installationFlag]) {
        window.__vigilFocusedReportReady?.();
        return;
      }
      window[configuration.installationFlag] = true;
      const service = 'FOCUSED_SERVICE';
      const marker = 'data-vigil-focused-hidden';
      const style = document.createElement('style');
      style.id = `vigil-${service}-focused-style`;
      style.textContent = `
        html[data-vigil-focused-route='blocked'] body { visibility: hidden !important; }
        [${marker}], ${configuration.concealed.join(', ')} { display: none !important; }
        meta[name='apple-itunes-app'], a[href^='intent:'], a[href^='itms-apps:'],
        a[href^='twitter:'], a[href^='tiktok:'], a[href^='fb:'] { display: none !important; }
      `;
      document.documentElement.appendChild(style);
      const closedRoots = ROOT_REGISTRY_FACTORY([document]);
      const inspectRoot = root => {
        if (!root || closedRoots.has(root)) return;
        closedRoots.add(root);
        if (root !== document) {
          const copy = style.cloneNode(true);
          root.appendChild(copy);
        }
        observe(root);
      };
      const nativeAttachShadow = Element.prototype.attachShadow;
      Element.prototype.attachShadow = function(...args) {
        const root = nativeAttachShadow.apply(this, args);
        inspectRoot(root);
        return root;
      };
      const elements = selector => [...closedRoots].flatMap(root => [...root.querySelectorAll(selector)]);
      const conceal = node => {
        if (node.getAttribute(marker) !== 'true') node.setAttribute(marker, 'true');
        node.querySelectorAll('video, audio').forEach(media => { media.pause(); media.muted = true; });
      };
      const blockNavigation = value => policy.route(value) === 'blocked';
      const promotion = node => {
        const label = String(node.getAttribute('aria-label') || node.textContent || '').replace(/\s+/g, ' ').trim();
        return /^(?:open(?: in)?|use|get|download|try|continue (?:in|to))(?: the)? (?:facebook|messenger|x|twitter|tiktok|reddit)?\s*(?:app)[.!]?$/i.test(label)
          || /^(?:https:\/\/(?:apps\.apple\.com|play\.google\.com)\/|intent:|itms-apps:|twitter:|tiktok:|fb:)/i.test(node.getAttribute('href') || '');
      };
      const blockedControl = element => {
        const control = element?.closest?.('a[href], button, [role="button"], [role="tab"]');
        if (!control) return null;
        if (control.matches('a[href]') && blockNavigation(control.href)) return control;
        if (promotion(control)) return control;
        // Confine label checks to global navigation; a post can mention a
        // restricted feature and a composer may upload ordinary video.
        const label = String(control.getAttribute('aria-label') || control.textContent || '').replace(/\s+/g, ' ').trim().toLowerCase();
        return control.closest('nav, [role="navigation"], [role="tablist"]')
          && configuration.controlLabels.includes(label) ? control : null;
      };
      let lastURL = '';
      let redirectedURL = '';
      const enforceRoute = () => {
        const route = policy.route(location.href);
        lastURL = location.href;
        if (route !== 'content') {
          document.documentElement.setAttribute('data-vigil-focused-route', 'blocked');
          elements('video, audio').forEach(media => { media.pause(); media.muted = true; });
          if (redirectedURL !== location.href) {
            redirectedURL = location.href;
            location.replace(route === 'authentication' ? location.href : configuration.homeURL);
          }
          return true;
        }
        redirectedURL = '';
        if (document.documentElement.getAttribute('data-vigil-focused-route') !== 'content') {
          document.documentElement.setAttribute('data-vigil-focused-route', 'content');
        }
        return false;
      };
      const itemRoute = value => {
        const url = policy.canonical(value);
        const match = url?.pathname.match(/^\/@[^/]+\/(?:video|photo)\/([0-9]+)\/?$/i);
        return service === 'tiktok' && match ? match[1] : null;
      };
      const mediaBelongsToDirectItem = media => {
        const currentDirectItem = itemRoute(location.href);
        if (!currentDirectItem) return true;
        const card = media.closest('[data-e2e="browse-video"], [data-e2e="browse-video-container"], [data-e2e="video-detail"], [data-video-id]');
        if (!card) return false;
        if (card.getAttribute('data-video-id') === currentDirectItem) return true;
        const linkedItems = [...card.querySelectorAll('a[href]')].map(link => itemRoute(link.href)).filter(Boolean);
        if (linkedItems.length) return linkedItems.every(id => id === currentDirectItem);
        return card.matches('[data-e2e="browse-video"], [data-e2e="video-detail"]')
          && !card.hasAttribute('data-video-id')
          && card.querySelectorAll('video').length === 1;
      };
      const nextDirectItem = value => {
        const currentDirectItem = itemRoute(location.href);
        const id = itemRoute(value);
        return currentDirectItem && id && currentDirectItem !== id;
      };
      const cardSelector = service === 'facebook' ? '[role="article"]'
        : service === 'x' ? 'article[data-testid="tweet"]'
        : service === 'reddit' ? 'shreddit-post, .thing.link'
        : '[data-e2e="user-post-item"], [data-e2e="search-common-link"]';
      const sponsoredOrSuggested = card => {
        if (card.matches(configuration.concealed.join(', '))) return true;
        if (card.querySelector(configuration.concealed.join(', '))) return true;
        // Use service-owned chrome, never the body of a post/comment.
        return [...card.querySelectorAll('[aria-label], [data-testid], [data-e2e], [slot="credit-bar"]')]
          .some(node => /^(sponsored|promoted|suggested for you|recommended for you|because you visited|related posts|similar to this post)$/i
            .test(String(node.getAttribute('aria-label') || (node.matches('[slot="credit-bar"]') ? node.textContent : '') || '').trim()));
      };
      const reconcile = () => {
        if (enforceRoute()) return;
        for (const root of [...closedRoots]) {
          if (root !== document && !root.host?.isConnected) continue;
          if (!root.querySelector(`#${style.id}`)) {
            (root === document ? document.documentElement : root).appendChild(style.cloneNode(true));
          }
          root.querySelectorAll('*').forEach(node => { if (node.shadowRoot) inspectRoot(node.shadowRoot); });
          root.querySelectorAll('meta[name="apple-itunes-app"]').forEach(node => node.remove());
          root.querySelectorAll('a[href], button, [role="button"], [role="tab"]').forEach(node => {
            const control = blockedControl(node);
            if (control) conceal(promotion(control) ? control.closest('[role="dialog"], [aria-modal="true"]') || control : control);
          });
          root.querySelectorAll(cardSelector).forEach(card => { if (sponsoredOrSuggested(card)) conceal(card); });
          // Media in a hidden recommendation must never continue audibly.
          root.querySelectorAll('video, audio').forEach(media => {
            if (!mediaBelongsToDirectItem(media) || media.closest(`[${marker}], ${configuration.concealed.join(', ')}`)) { media.pause(); media.muted = true; }
          });
        }
        reportReady();
      };
      let pending = false;
      const schedule = () => {
        if (pending) return;
        pending = true;
        requestAnimationFrame(() => { pending = false; reconcile(); });
      };
      const observe = root => new MutationObserver(schedule).observe(root, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ['href', 'aria-label', 'data-testid', 'data-e2e', 'nsfw', 'is-promoted', 'class']
      });
      let lastHealth = '';
      const reportReady = () => {
        if (window !== window.top || document.readyState === 'loading' || !document.body
            || !window.__vigilCommonInstalled || !window.__vigilPolicyProbeInstalled
            || typeof window.__vigilBridge !== 'function' || policy.route(location.href) !== 'content') return;
        const usable = elements('main, [role="main"], form, input, textarea, [contenteditable="true"], button, [role="button"], article, shreddit-post')
          .some(node => !node.closest(`[${marker}], ${configuration.concealed.join(', ')}`) && node.getClientRects().length);
        const health = usable ? 'ready' : 'loading';
        if (health === lastHealth) return;
        lastHealth = health;
        if (document.documentElement.hasAttribute('data-vigil-focused-safety-unavailable')) {
          window.__vigilBridge({ type: 'health', state: 'unsupported', detail: 'Required content safety controls could not be loaded.' });
        } else if (usable) window.__vigilBridge({ type: 'health', state: 'ready', detail: '' });
      };
      window.__vigilFocusedReportReady = () => { reconcile(); };
      for (const method of ['pushState', 'replaceState']) {
        const original = history[method];
        history[method] = function(...args) {
          if (args[2] && nextDirectItem(args[2])) return;
          const result = original.apply(this, args);
          if (!enforceRoute()) schedule();
          return result;
        };
      }
      document.addEventListener('click', event => {
        const link = event.target?.closest?.('a[href]');
        if (!blockedControl(event.target) && !(link && nextDirectItem(link.href))) return;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      document.addEventListener('play', event => {
        const media = event.target;
        if (!media.matches?.('video, audio')) return;
        if (blockNavigation(location.href) || !mediaBelongsToDirectItem(media) || media.closest(`[${marker}], ${configuration.concealed.join(', ')}`)) {
          media.pause(); media.muted = true;
        }
      }, true);
      for (const name of ['popstate', 'hashchange', 'pageshow', '__vigilRouteChanged']) addEventListener(name, () => { if (!enforceRoute()) schedule(); }, true);
      document.addEventListener('__vigilPageVerdictChanged', reportReady);
      observe(document);
      reconcile();
      addEventListener('DOMContentLoaded', schedule, { once: true });
      // Detect routers that saved History functions before injection. Native
      // navigation remains a second gate; conceal an unknown SPA route promptly.
      setInterval(() => { if (location.href !== lastURL && !enforceRoute()) schedule(); }, 250);
    })();
    """#

    private static let linkedin = #"""
    (() => {
      if (window.__vigilLinkedInInstalled) {
        // Document-start installs the restrictions before the message bridge
        // exists. Document-end must still complete the native ready handshake.
        window.__vigilLinkedInReportReady?.();
        return;
      }
      const hosts = ['linkedin.com', 'www.linkedin.com'];
      if (!hosts.includes(location.hostname.toLowerCase())) return;
      window.__vigilLinkedInInstalled = true;
      const homeFeed = () => /^\/(?:feed\/?)?$/.test(location.pathname);
      const postSelector = '[data-urn^="urn:li:activity:"], [data-id^="urn:li:activity:"], .feed-shared-update-v2, .occludable-update, article';
      const feedSelector = '.scaffold-finite-scroll__content, [role="feed"], .feed-container';
      const actorSelector = '.update-components-actor, .feed-shared-actor';
      const appSelector = '[class*="app-upsell" i], [class*="app-promotion" i], [class*="open-in-app" i], [class*="app-banner" i], .mobile-app-upsell';
      const acceptedPosts = new Set();
      let inFeed = false;
      let feedStatus = null;
      const setAttribute = (node, key, value) => {
        if (node.getAttribute(key) !== value) node.setAttribute(key, value);
      };
      const postIdentity = (card) => {
        for (const value of [card.getAttribute('data-urn'), card.getAttribute('data-id')]) {
          if (/^urn:li:activity:\d+$/.test(value || '')) return value;
        }
        const nestedIDs = [...card.querySelectorAll('[data-urn^="urn:li:activity:"], [data-id^="urn:li:activity:"]')]
          .flatMap(node => [node.getAttribute('data-urn'), node.getAttribute('data-id')])
          .filter(value => /^urn:li:activity:\d+$/.test(value || ''));
        if (nestedIDs.length && new Set(nestedIDs).size === 1) return nestedIDs[0];
        for (const link of card.querySelectorAll('a[href*="/feed/update/"]')) {
          try {
            const url = new URL(link.href, location.href);
            const match = decodeURIComponent(url.pathname).match(/^\/feed\/update\/(urn:li:activity:\d+)\/?$/);
            if (hosts.includes(url.hostname) && match) return match[1];
          } catch (_) {}
        }
        return null;
      };
      const connectionPost = (card) => {
        // Trust only the author's dedicated relationship badge, never post text,
        // comments, a "liked this" header, or a follower count. Unknown = hidden.
        const actors = [...card.querySelectorAll(actorSelector)];
        if (!actors.length) return false;
        if (card.querySelector('.update-components-reshared-content, .feed-shared-mini-update-v2')) return false;
        if ([...card.querySelectorAll('.update-components-header, .feed-shared-header, .update-components-actor__sub-description, .feed-shared-actor__sub-description')]
            .some(node => /\b(promoted|sponsored|suggested|recommended|reposted|shared this)\b/i.test(node.textContent || ''))) return false;
        return actors.every(actor => {
          const profile = actor.querySelector('a[href*="/in/"]');
          if (!profile) return false;
          try {
            const url = new URL(profile.href, location.href);
            if (!hosts.includes(url.hostname) || !/^\/in\/[^/]+\/?$/.test(url.pathname)) return false;
          } catch (_) { return false; }
          const badges = [...actor.querySelectorAll('.update-components-actor__supplementary-actor-info, .feed-shared-actor__supplementary-actor-info, .dist-value')];
          return badges.some(badge => /^(?:(?:[·•]\s*)?1st(?: degree connection)?\s*)+$/i.test((badge.textContent || '').replace(/\s+/g, ' ').trim()))
            && !badges.some(badge => /\b(2nd|3rd|follower|following)\b/i.test(badge.textContent || ''));
        });
      };
      const appControl = (node) => {
        const control = node?.closest?.('a[href], button, [role="button"]');
        if (!control) return null;
        const label = (control.getAttribute('aria-label') || control.textContent || '').trim();
        const href = control.getAttribute('href') || '';
        return /^(?:open(?: in)?|use|get|download|try|continue (?:in|to))(?: the)? (?:linkedin(?: app)?|app)[.!]?$/i.test(label)
          || /^(?:linkedin:|https:\/\/(?:apps\.apple\.com|play\.google\.com)\/)/i.test(href)
          ? control : null;
      };
      const suppressAppPromotions = () => {
        document.querySelectorAll('meta[name="apple-itunes-app"]').forEach(node => node.remove());
        document.querySelectorAll(appSelector).forEach(node => setAttribute(node, 'data-vigil-linkedin-hidden', 'true'));
        let hidModal = false;
        document.querySelectorAll('a[href], button, [role="button"]').forEach(node => {
          const control = appControl(node);
          if (!control) return;
          const modal = control.closest('[role="dialog"], [aria-modal="true"], .artdeco-modal, .artdeco-modal-overlay');
          const surface = modal?.closest('.artdeco-modal-overlay') || modal || control.closest(appSelector) || control;
          setAttribute(surface, 'data-vigil-linkedin-hidden', 'true');
          if (modal) hidModal = true;
        });
        if (hidModal && ![...document.querySelectorAll('[role="dialog"], [aria-modal="true"], .artdeco-modal')]
            .some(node => !node.closest('[data-vigil-linkedin-hidden]') && node.getClientRects().length)) {
          for (const node of [document.documentElement, document.body]) {
            if (node?.style.overflow === 'hidden') node.style.removeProperty('overflow');
          }
          if (document.body?.classList.contains('artdeco-modal-is-open')) {
            document.body.classList.remove('artdeco-modal-is-open');
          }
        }
      };
      const enforceFeed = () => {
        const active = homeFeed();
        document.documentElement.toggleAttribute('data-vigil-linkedin-feed', active);
        if (!active) {
          if (inFeed) acceptedPosts.clear();
          inFeed = false;
          feedStatus?.remove();
          return;
        }
        inFeed = true;
        const main = document.querySelector('main, [role="main"]');
        if (!main) return;
        if (!feedStatus) {
          feedStatus = document.createElement('p');
          feedStatus.id = 'vigil-linkedin-feed-status';
          feedStatus.setAttribute('role', 'status');
        }
        if (!feedStatus.isConnected) main.prepend(feedStatus);
        const roots = [...main.querySelectorAll(feedSelector)].filter(root => !root.parentElement?.closest(feedSelector));
        // A changed/unknown home layout must not reveal an unfiltered feed.
        if (!roots.length) roots.push(main);
        document.querySelectorAll('[data-vigil-linkedin-feed-root]').forEach(root => {
          if (!roots.includes(root)) root.removeAttribute('data-vigil-linkedin-feed-root');
        });
        const seen = new Set();
        let visible = 0;
        for (const root of roots) {
          setAttribute(root, 'data-vigil-linkedin-feed-root', 'true');
          root.querySelectorAll('[data-vigil-linkedin-post], [data-vigil-linkedin-branch]').forEach(node => {
            node.removeAttribute('data-vigil-linkedin-post');
            node.removeAttribute('data-vigil-linkedin-branch');
          });
          const cards = [...root.querySelectorAll(postSelector)].filter(card => !card.parentElement?.closest(postSelector));
          for (const card of cards) {
            const id = postIdentity(card);
            if (!id || seen.has(id) || !connectionPost(card)) continue;
            seen.add(id);
            if (!acceptedPosts.has(id) && acceptedPosts.size >= 20) continue;
            acceptedPosts.add(id);
            setAttribute(card, 'data-vigil-linkedin-post', 'allowed');
            // Keep structural wrappers only when they contain an approved post.
            for (let parent = card; parent && parent !== root; parent = parent.parentElement) {
              setAttribute(parent, 'data-vigil-linkedin-branch', 'true');
            }
            visible++;
          }
        }
        const message = acceptedPosts.size >= 20
          ? '20-post limit reached for this visit. Only confirmed connections are shown.'
          : visible ? `${acceptedPosts.size} of 20 posts this visit · Confirmed connections only`
          : 'No verified connection posts to show. Unverified and recommended posts stay hidden.';
        if (feedStatus.textContent !== message) feedStatus.textContent = message;
      };
      const restricted = (value) => {
        try {
          const url = new URL(value, location.href);
          return hosts.includes(url.hostname.toLowerCase())
            && /^\/(video|shorts|feed\/(video|immersive))(\/|$)/i.test(decodeURIComponent(url.pathname));
        } catch (_) { return true; }
      };
      const hiddenFeedMedia = video => homeFeed() && video.closest('main, [role="main"]')
        && !video.closest('[data-vigil-linkedin-post="allowed"]');
      const style = document.createElement('style');
      style.id = 'vigil-linkedin-style';
      style.textContent = `
        html[data-vigil-linkedin-restricted] body { visibility: hidden !important; }
        html[data-vigil-linkedin-feed] :is(main, [role="main"]) :is(${postSelector}):not([data-vigil-linkedin-post="allowed"]):not([data-vigil-linkedin-post="allowed"] *) { display: none !important; }
        html[data-vigil-linkedin-feed] [data-vigil-linkedin-feed-root] > :not([data-vigil-linkedin-branch]):not(#vigil-linkedin-feed-status) { display: none !important; }
        html[data-vigil-linkedin-feed] [data-vigil-linkedin-branch]:not([data-vigil-linkedin-post]) > :not([data-vigil-linkedin-branch]) { display: none !important; }
        #vigil-linkedin-feed-status { padding: 12px 16px; margin: 0; font: 14px/1.4 -apple-system, sans-serif; color: inherit; }
        ${appSelector} { display: none !important; }
        .mobile-nav, .global-nav__bottom { bottom: 0 !important; max-width: 100% !important; box-sizing: border-box !important; }
        [data-vigil-linkedin-hidden],
        a[href^="/video"], a[href^="/shorts"],
        a[href^="/feed/video"], a[href^="/feed/immersive"],
        [data-testid*="immersive-video" i],
        [class*="immersive-video" i], [class*="video-discovery" i],
        [class*="video-carousel" i] { display: none !important; }
      `;
      document.documentElement.appendChild(style);
      const blockedControl = (element) => {
        const control = element?.closest?.('a[href], button, [role="button"], [role="tab"]');
        if (!control) return null;
        if (control.matches('a[href]') && restricted(control.href)) return control;
        // Only the global Video destination; preserve the post composer,
        // ordinary video playback, uploads, and messaging attachments.
        if (control.closest('nav, [role="navigation"]')
            && /^(video|videos)$/i.test((control.getAttribute('aria-label') || control.textContent || '').trim())) return control;
        return null;
      };
      const enforceRoute = () => {
        if (!restricted(location.href)) {
          delete document.documentElement.dataset.vigilLinkedinRestricted;
          return false;
        }
        document.documentElement.dataset.vigilLinkedinRestricted = 'true';
        document.querySelectorAll('video').forEach(video => video.pause());
        location.replace('https://www.linkedin.com/feed/');
        return true;
      };
      const reconcile = () => {
        if (enforceRoute()) return;
        enforceFeed();
        suppressAppPromotions();
        document.querySelectorAll('a[href], nav button, [role="navigation"] [role="tab"]').forEach(element => {
          const control = blockedControl(element);
          if (control) control.setAttribute('data-vigil-linkedin-hidden', 'true');
          // Promotion markers belong to suppressAppPromotions; do not clear them.
        });
        document.querySelectorAll('video').forEach(video => {
          if (hiddenFeedMedia(video) || video.closest('[class*="immersive-video" i], [class*="video-discovery" i], [class*="video-carousel" i], [data-testid*="immersive-video" i]')) {
            video.pause();
            video.muted = true;
          }
        });
      };
      document.addEventListener('click', event => {
        if (!blockedControl(event.target) && !appControl(event.target)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      document.addEventListener('play', event => {
        const video = event.target;
        if (video.matches?.('video') && (restricted(location.href) || hiddenFeedMedia(video)
            || video.closest('[class*="immersive-video" i], [class*="video-discovery" i], [class*="video-carousel" i], [data-testid*="immersive-video" i]'))) {
          video.pause();
          video.muted = true;
        }
      }, true);
      let pending = false;
      const schedule = () => {
        if (pending) return;
        pending = true;
        requestAnimationFrame(() => { pending = false; reconcile(); });
      };
      for (const method of ['pushState', 'replaceState']) {
        const original = history[method];
        history[method] = function(...args) {
          const result = original.apply(this, args);
          // Conceal synchronously, before the next paint of an SPA video route.
          if (!enforceRoute()) schedule();
          return result;
        };
      }
      addEventListener('popstate', reconcile, true);
      addEventListener('hashchange', reconcile, true);
      new MutationObserver(schedule).observe(document.documentElement, {
        childList: true, subtree: true, attributes: true,
        characterData: true,
        attributeFilter: ['href', 'aria-label', 'class', 'data-testid', 'data-urn', 'data-id']
      });
      reconcile();
      const reportReady = () => {
        if (window !== window.top || document.readyState === 'loading' || !document.body
            || !window.__vigilCommonInstalled || !window.__vigilPolicyProbeInstalled
            || typeof window.__vigilBridge !== 'function') return;
        reconcile();
        if (!restricted(location.href)) window.__vigilBridge({ type: 'health', state: 'ready', detail: '' });
      };
      window.__vigilLinkedInReportReady = reportReady;
      if (document.readyState === 'loading') {
        addEventListener('DOMContentLoaded', reportReady, { once: true });
      } else { reportReady(); }
    })();
    """#

    // Snapchat's desktop breakpoint hides the chat names and search below 850px.
    // Adapt only verified chat/media shells (including client 02365173525f5f81a3c6);
    // unknown layouts retain Snapchat's original UI. Never copy messages,
    // replace React nodes, alter its
    // privacy screens, or couple this presentation layer to policy enforcement.
    private static let snapchatMobileLayout = #"""
    (() => {
      if (window !== window.top || window.__vigilSnapchatMobileInstalled
          || !['www.snapchat.com', 'web.snapchat.com', 'snapchat.com'].includes(location.hostname)
          || !/^\/web(?:\/|$)/.test(location.pathname)) return;
      window.__vigilSnapchatMobileInstalled = true;
      const style = document.createElement('style');
      style.id = 'vigil-snapchat-mobile-style';
      style.textContent = `
        @media (max-width: 600px) {
          [data-vigil-snap-layout] {
            position: fixed !important;
            inset: var(--vigil-snap-top, 0px) 0 auto !important;
            width: 100% !important;
            height: var(--vigil-snap-height, 100dvh) !important;
            min-width: 0 !important;
            grid-template-columns: minmax(0, 1fr) !important;
            grid-template-rows: minmax(0, 1fr) auto !important;
            gap: 0 !important;
            border: 0 !important;
          }
          [data-vigil-snap-layout] > .BL7do,
          [data-vigil-snap-layout] > :is(.Vbjsg, .c1qK9) {
            grid-area: 1 / 1 !important;
            min-width: 0 !important; min-height: 0 !important;
            width: 100% !important; height: 100% !important;
            box-sizing: border-box !important;
            padding: 0 !important; border: 0 !important;
          }
          [data-vigil-snap-layout="feed"] > :is(.Vbjsg, .c1qK9),
          [data-vigil-snap-layout="detail"] > .BL7do,
          [data-vigil-snap-layout="camera"] > .BL7do { display: none !important; }
          [data-vigil-snap-layout] > .bkCIM {
            grid-area: 2 / 1 !important;
            width: 100% !important; height: 56px !important;
            flex-direction: row !important; gap: 32px;
            border-top: 1px solid var(--sigDivider);
            background: var(--sigMain);
          }
          [data-vigil-snap-layout="detail"] > .bkCIM { display: none !important; }
          [data-vigil-snap-layout] > .vigil-snap-tabs {
            grid-area: 2 / 1; display: flex; align-items: center; justify-content: space-evenly;
            height: 56px; background: var(--sigMain); border-top: 1px solid var(--sigDivider);
          }
          [data-vigil-snap-layout="detail"] > .vigil-snap-tabs,
          [data-vigil-snap-layout="dialog"] > .vigil-snap-tabs { display: none; }
          /* Add Friends has no internal dismiss button. Keep the genuine
             toolbar toggles reachable above Snapchat's original floating panel. */
          [data-vigil-snap-layout="dialog"] > .BL7do { pointer-events: none; }
          [data-vigil-snap-layout="dialog"] .BL7do > .XlW_1 { pointer-events: auto; }
          [data-vigil-snap-layout="dialog"] .BL7do > nav,
          [data-vigil-snap-layout="dialog"] .BL7do .yC1EG { visibility: hidden; }
          [data-vigil-snap-layout="dialog"] .BL7do .LsbRg {
            position: static !important; box-shadow: none !important;
          }
          [data-vigil-snap-layout="dialog"] > :is(.Vbjsg, .c1qK9) {
            pointer-events: none; z-index: 4; background: transparent;
          }
          [data-vigil-snap-layout="dialog"] .ChLAv { display: none; }
          [data-vigil-snap-layout] .LtQF8 {
            inset: 64px 12px auto !important; width: calc(100% - 24px);
            max-height: calc(var(--vigil-snap-height, 100dvh) - 80px); pointer-events: auto;
          }
          [data-vigil-snap-layout] .LtQF8 :is(.zYgGl, .c9yiB) { width: 100%; max-width: 100%; }
          [data-vigil-snap-layout] .LtQF8 .c9yiB { height: calc(var(--vigil-snap-height, 100dvh) - 80px); }
          [data-vigil-snap-layout] .LtQF8 .JB8Z3 {
            max-height: calc(var(--vigil-snap-height, 100dvh) - 80px); box-sizing: border-box;
          }
          [data-vigil-snap-layout] .LtQF8 .tZiHC { min-height: 0; }
          [data-vigil-snap-layout] .LtQF8 .buksD {
            max-height: max(80px, calc(var(--vigil-snap-height, 100dvh) - 220px));
          }
          [data-vigil-snap-layout] .LtQF8 input { font-size: 16px !important; }
          [data-vigil-snap-layout] > .vigil-snap-tabs button,
          [data-vigil-snap-layout] .vigil-snap-return-chat {
            display: grid; place-items: center; min-width: 64px; height: 48px;
            border: 0; background: none; color: var(--sigIconPrimary, #2c3137);
          }
          [data-vigil-snap-layout] > .vigil-snap-tabs svg,
          [data-vigil-snap-layout] .vigil-snap-return-chat svg { width: 26px; height: 26px; }
          [data-vigil-snap-layout] > .vigil-snap-tabs button[aria-pressed="true"] {
            color: var(--sigTextPrimary);
          }
          [data-vigil-snap-layout] > .vigil-snap-tabs button[aria-pressed="true"] .vigil-snap-chat-icon { fill: currentColor; }
          [data-vigil-snap-layout] .BL7do .XlW_1 {
            position: relative; align-items: center; height: 60px !important; min-height: 60px;
            padding: 4px 12px !important; box-sizing: border-box;
            border: 0; gap: 8px; flex-shrink: 0;
          }
          [data-vigil-snap-layout] .BL7do .JM4Qm { display: none !important; }
          [data-vigil-snap-layout] .vigil-snap-chat-title {
            margin: 0; flex: 1; font: 700 20px/1.2 var(--sigFontFamilyPrimary, -apple-system), sans-serif;
            position: absolute; inset-inline: 38%; text-align: center; pointer-events: none;
            letter-spacing: -.4px; color: var(--sigTextPrimary);
          }
          [data-vigil-snap-layout] .BL7do :is(.AbUJt, .toJ1p) { flex-shrink: 0; }
          [data-vigil-snap-layout] .BL7do .KcY9t { display: block !important; }
          [data-vigil-snap-layout="feed"] .BL7do .LsbRg {
            position: fixed !important; inset: auto 18px 80px auto !important;
            z-index: 4; border-radius: 50%;
            box-shadow: 0 4px 12px #0003 !important;
          }
          [data-vigil-snap-layout="feed"] .BL7do .LsbRg button {
            width: 56px; height: 56px; background: #fffc00 !important; color: #000 !important;
          }
          [data-vigil-snap-layout="feed"] .BL7do .LsbRg svg { width: 28px; height: 28px; }
          [data-vigil-snap-layout="feed"] .BL7do .LsbRg svg path { fill: currentColor; }
          [data-vigil-snap-layout] .vigil-snap-search {
            display: grid; place-items: center; width: 40px; height: 40px;
            border: 0; border-radius: 50%; color: var(--sigIconSecondary, #656d78);
            background: var(--sigTextField, #f2f3f5); padding: 9px;
          }
          [data-vigil-snap-layout] .vigil-snap-search svg { width: 22px; height: 22px; }
          [data-vigil-snap-layout] .BL7do .XlW_1 { justify-content: space-between; }
          [data-vigil-snap-layout] .BL7do .AbUJt { gap: 8px; }
          [data-vigil-snap-layout] .BL7do .KcY9t button {
            background: #fffc00; color: #000; border-radius: 50%;
          }
          [data-vigil-snap-layout] .BL7do .KcY9t svg path { fill: currentColor; }
          [data-vigil-snap-layout]:not([data-vigil-snap-search]) .BL7do .yC1EG { display: none !important; }
          /* Zoom the entire virtualized list, not individual row heights.
             Its measured 74px rows remain internally consistent while rendering
             at the native chat list's 60px spacing, including offscreen rows. */
          [data-vigil-snap-layout] .BL7do > nav { zoom: .8108108108; }
          [data-vigil-snap-layout] .BL7do :is(.O4POs, ._AmUf, .wHvEy) { border-bottom: 0; }
          [data-vigil-snap-layout] .BL7do .BbZFb { font-size: 20.9667px; }
          [data-vigil-snap-layout] .BL7do [id^="status-"] { font-size: 15.4167px; }
          [data-vigil-snap-layout] .BL7do .yC1EG {
            display: flex !important; height: 44px; flex-shrink: 0;
            padding: 0 12px 10px; border: 0;
          }
          [data-vigil-snap-layout] [data-testid="app.feed.Search"] {
            font-size: 16px !important; min-width: 0;
          }
          [data-vigil-snap-layout] .BL7do :is(.O4POs, ._AmUf, .wHvEy) {
            width: 100% !important; padding-inline: 14px !important;
          }
          /* Keep virtualized row heights: Snapchat measures these at 74px. */
          [data-vigil-snap-layout] .BL7do :is(.BbZFb, .IHgsa, .w15C2) {
            display: flex !important;
          }
          [data-vigil-snap-layout] .BL7do .BbZFb { margin-inline-start: 12px; }
          [data-vigil-snap-layout] .BL7do .w15C2 svg { width: 32px; height: 32px; }
          [data-vigil-snap-layout] .BL7do [id^="title-"] {
            font-size: 20.9667px; line-height: 27px; letter-spacing: -.25px;
          }
          [data-vigil-snap-layout] .BL7do :is(.ZfDfb, .aejcB, .WFqUl, .XLCCn) {
            display: block !important;
          }
          [data-vigil-snap-layout] .BL7do :is(.Xv3MS, .PKqek, .BMcBA, .cJcor) {
            display: inline !important;
          }
          [data-vigil-snap-layout] :is(.XlW_1, .k1IaM) button {
            min-width: 44px; min-height: 44px; touch-action: manipulation;
          }
          [data-vigil-snap-layout] ._XMCw { padding: 0 !important; min-height: 0; max-height: 100%; }
          [data-vigil-snap-layout] :is(.ChLAv, .aXEpU, .NvRM8) { min-width: 0; min-height: 0; }
          [data-vigil-snap-layout] .k1IaM {
            height: 56px; min-height: 56px; flex-shrink: 0;
            padding: 4px 8px !important; box-sizing: border-box;
            border-bottom: 1px solid var(--sigDivider);
          }
          [data-vigil-snap-layout] .NvRM8 { border-radius: 0; border: 0; }
          /* Snapchat's away screen belongs to the message viewport. Its
             absolute desktop overlay otherwise covers the mobile header and
             composer, leaving only group member names floating in gray. */
          [data-vigil-snap-layout] .IBqK8 { position: relative; min-height: 0; }
          [data-vigil-snap-layout] .IBqK8 > .ejVI4 { inset: 0; height: auto; }
          [data-vigil-snap-layout] .sT7ta {
            padding: 8px 8px 10px; flex-shrink: 0;
            background: var(--sigSurface, #fff);
          }
          /* The native reply preview is transparent over the desktop composer.
             Give its enlarged mobile area one solid surface, keeping Snapchat's
             original message nodes, close action, and privacy detection intact. */
          [data-vigil-snap-layout] .aXEpU .Hts9j {
            background: var(--sigBackgroundPrimary, var(--sigSurface, #fff));
            max-height: min(180px, calc(var(--vigil-snap-height, 100dvh) * .28));
            overflow-y: auto; overscroll-behavior: contain;
          }
          [data-vigil-snap-layout] .Hts9j .oqVsN {
            margin: 8px; padding-inline-end: 48px;
          }
          [data-vigil-snap-layout] .Hts9j .ZvWBE {
            inset-block-start: 0; inset-inline-end: 0;
            min-width: 44px; min-height: 44px;
          }
          /* Keep the dismissal backdrop clear; the enlarged action panels and
             the space between reactions and Reply must be opaque. */
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) .MOJCa { z-index: 30; }
          html[data-vigil-snap-mobile] #portal-container > .MOJCa {
            position: fixed;
            inset: var(--vigil-snap-top, 0px) 0 auto;
            height: var(--vigil-snap-height, 100dvh);
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) .MOJCa .IxaB_ {
            width: max-content; max-width: calc(100% - 24px);
            max-height: min(calc(100% - 24px), calc(var(--vigil-snap-height, 100dvh) - 24px));
            box-sizing: border-box; padding: 8px; border-radius: 16px;
            overflow-y: auto; overscroll-behavior: contain;
            translate: var(--vigil-snap-menu-x, 0px) var(--vigil-snap-menu-y, 0px);
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) :is(.MOJCa .IxaB_, .MOJCa .DPxkw, .MOJCa .c6OV2, .gFryU) {
            background: var(--sigBackgroundPrimary, var(--sigSurface, #fff));
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) .MOJCa .lF7xe {
            min-height: 44px; box-sizing: border-box; font-size: 16px;
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) .MOJCa .DPxkw ul:first-of-type { flex-wrap: wrap; }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] #portal-container) :is(.MOJCa .DPxkw button, .gFryU .NcaQH) {
            min-width: 44px; min-height: 44px; touch-action: manipulation;
          }
          [data-vigil-snap-layout] :is(.gFryU, .gFryU .gPAXk) { height: auto; min-height: 44px; }
          [data-vigil-snap-layout] [role="textbox"][contenteditable="true"] {
            font-size: 16px !important; min-height: 44px;
          }
          [data-vigil-snap-layout] .hpge3 { max-width: 100%; max-height: 100%; }
          /* The lightbox uses a second desktop grid track, often half the
             phone's height. Give the original player the whole main panel. */
          [data-vigil-snap-media="viewer"] ._XMCw,
          [data-vigil-snap-media="call"] ._XMCw {
            grid-template-areas: "main" !important;
            grid-template-columns: minmax(0, 1fr) !important;
            grid-template-rows: minmax(0, 1fr) !important;
            gap: 0 !important; height: 100% !important;
          }
          /* Any surviving desktop secondary item would create an implicit
             track even after grid-template-rows is collapsed. This includes
             an ongoing call when the user opens a received Snap during it. */
          [data-vigil-snap-media="viewer"] ._XMCw > :is(.ChLAv, .Lxuen, .AGZZI, .Rnl06, .PvwWu, .hpge3),
          [data-vigil-snap-media="viewer"] ._XMCw > .S4e9r:not(:has(.ecBYF)) { display: none !important; }
          [data-vigil-snap-media="viewer"] ._XMCw > .S4e9r:has(.ecBYF) {
            grid-area: main !important; position: relative !important;
            inset: auto !important; width: 100% !important; height: 100% !important;
            max-width: none !important; min-height: 0; box-sizing: border-box;
            border: 0 !important; padding: 0 !important; margin: 0 !important;
            transform: none !important; animation: none !important; clip-path: none !important;
            background: #000;
          }
          [data-vigil-snap-media="viewer"] .ecBYF {
            position: relative; inset: 0; margin: 0; gap: 0; background: #000;
          }
          [data-vigil-snap-media="viewer"] .RdKti { position: relative; flex: 1; min-height: 0; }
          /* Snap's real footer is flex:1 0 auto, with another flex:content
             reply row. Leaving it in the column splits even a full-height
             lightbox in half. Media owns the viewport; the original header,
             reactions and reply composer are compact overlays, not flex tracks.
             Keep all nodes and privacy screens in their original hierarchy. */
          [data-vigil-snap-media="viewer"] .ecBYF > .RdKti {
            position: absolute !important; inset: 0 !important;
            width: 100% !important; height: 100% !important; flex: none !important;
          }
          [data-vigil-snap-media="viewer"] .ecBYF > .eox9R {
            position: absolute; inset: 0 0 auto; z-index: 2;
            width: 100%; min-height: 56px; padding: 8px; box-sizing: border-box;
            background: linear-gradient(#0009, transparent); pointer-events: none;
          }
          [data-vigil-snap-media="viewer"] .eox9R :is(.ROW7N, .PXgWb, .Hb2_Z) { pointer-events: auto; }
          [data-vigil-snap-media="viewer"] .eox9R .ROW7N { max-width: 100%; min-width: 0; }
          [data-vigil-snap-media="viewer"] .eox9R :is(.Tdvkt, .jWIsM) { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
          [data-vigil-snap-media="viewer"] .eox9R button { min-width: 44px; min-height: 44px; pointer-events: auto; }
          [data-vigil-snap-media="viewer"] .ecBYF > .P5ZpW {
            position: absolute; inset: auto 0 0; z-index: 2;
            flex: none !important; justify-content: flex-end;
            width: 100%; height: auto; min-height: 0; max-height: 40%;
            box-sizing: border-box; padding: 8px 12px; gap: 6px;
            border-radius: 0; background: linear-gradient(transparent, #000c);
          }
          [data-vigil-snap-media="viewer"] .P5ZpW > .IHkYr {
            flex: none; width: 100%; min-width: 0; margin: 0;
          }
          [data-vigil-snap-media="viewer"] .P5ZpW > .IHkYr > ul {
            display: flex; flex-wrap: nowrap; max-width: 100%; min-width: 0;
            overflow-x: auto; overscroll-behavior: contain; scrollbar-width: none;
          }
          [data-vigil-snap-media="viewer"] .P5ZpW > .IHkYr > ul > li { flex-shrink: 0; }
          [data-vigil-snap-media="viewer"] .P5ZpW > .oEzkH {
            flex: none !important; min-height: 44px; min-width: 0; width: 100%; gap: 6px;
          }
          [data-vigil-snap-media="viewer"] .P5ZpW :is(.hgQNs, .sT7ta) {
            min-width: 0; min-height: 0; padding: 0; background: transparent;
          }
          [data-vigil-snap-media="viewer"] .P5ZpW [contenteditable="true"] {
            max-height: 72px; overflow-y: auto;
          }
          [data-vigil-snap-media="viewer"] .P5ZpW button { min-width: 44px; min-height: 44px; touch-action: manipulation; }
          [data-vigil-snap-media="viewer"] .ecBYF:has(> .eox9R) .QQxLo { top: 64px; }
          [data-vigil-snap-media="viewer"] .ecBYF:has(> .eox9R) .hx3W7 { inset-block-start: 64px; }
          [data-vigil-snap-media="viewer"] .ecBYF :is(.X2xfe, .XtAfH, .nhZSs) {
            inset-block-end: calc(var(--vigil-snap-footer-height, 0px) + 12px);
          }
          [data-vigil-snap-media="viewer"] .ecBYF > .vigil-snap-export {
            bottom: calc(var(--vigil-snap-footer-height, 0px) + 60px);
          }
          /* The live privacy screens have no z-index. Keep them above every
             overlay, including the screenshot screen mounted beside ecBYF. */
          [data-vigil-snap-media="viewer"] .S4e9r:has(.ecBYF) :is(.ejVI4, .eNF_J) { z-index: 3; }
          [data-vigil-snap-media="viewer"] .vDdE2 {
            width: 100% !important; height: 100% !important;
            margin: 0 !important; padding: 0 !important; aspect-ratio: auto !important;
          }
          [data-vigil-snap-media="viewer"] .b2f4R {
            width: 100% !important; height: 100% !important; aspect-ratio: auto !important;
            max-width: 100% !important; max-height: 100% !important;
          }
          /* The real player layers carry inline desktop pixel dimensions.
             Sizing just b2f4R leaves those layers tiny inside a large black box. */
          [data-vigil-snap-media="viewer"] .b2f4R :is(.JGXlA, .dCE9D) {
            width: 100% !important; height: 100% !important;
            max-width: 100% !important; max-height: 100% !important;
          }
          [data-vigil-snap-media="viewer"] .b2f4R :is(img, video) { object-fit: contain !important; }
          [data-vigil-snap-media="viewer"] .QQxLo {
            position: absolute; top: 8px; width: 44px; height: 44px; margin: 0; z-index: 1;
          }
          [data-vigil-snap-media="viewer"] .Z8KwB { inset-inline-start: 8px; }
          [data-vigil-snap-media="viewer"] .fOsry { inset-inline-end: 8px; }
          [data-vigil-snap-media="viewer"] .hRnph { width: 44px; height: 44px; }
          /* The desktop client mounts incoming calls in a 300x528 drawer,
             active calls in either grid track, and a separate two-tile grid.
             Collapse both desktop grids, preserving every original control. */
          [data-vigil-snap-media="call"] > :is(.Vbjsg, .c1qK9),
          [data-vigil-snap-media="viewer"] > :is(.Vbjsg, .c1qK9) {
            grid-template-rows: minmax(0, 1fr) !important;
          }
          [data-vigil-snap-media="call"] ._XMCw > :is(.ChLAv, .Lxuen, .AGZZI, .S4e9r, .Rnl06, .PvwWu, .hpge3):not([data-vigil-snap-call]) {
            display: none !important;
          }
          [data-vigil-snap-media="call"] ._XMCw > [data-vigil-snap-call] {
            grid-area: main !important; position: relative !important;
            inset: auto !important; align-self: stretch !important;
            width: 100% !important; height: 100% !important;
            min-width: 0 !important; min-height: 0 !important;
            max-width: none !important; max-height: none !important;
          }
          [data-vigil-snap-media="call"] ._XMCw { grid-area: 1 / 1; }
          /* Some variants put the only Hang up action above the grid, outside
             the call. Keep that genuine header reachable over the full call;
             don't hide it to remove the desktop header's extra grid row. */
          [data-vigil-snap-media="call"] > :is(.Vbjsg, .c1qK9) { position: relative; }
          [data-vigil-snap-media="call"] > :is(.Vbjsg, .c1qK9) > .wUTRn {
            position: absolute; inset: 0 0 auto; width: 100%; height: 56px;
            box-sizing: border-box; z-index: 104;
            background: var(--sigSurface, #1e1e1e);
          }
          [data-vigil-snap-media="viewer"] > :is(.Vbjsg, .c1qK9) > .wUTRn,
          [data-vigil-snap-media="call"] > :is(.Vbjsg, .c1qK9):has([data-vigil-snap-call="incoming"]) > .wUTRn { display: none; }
          [data-vigil-snap-call] :is(.OJ_8M, .TaVJ0, .Nmv1s, .aflHs, .oZElr, .BS_OD) {
            min-width: 0 !important; min-height: 0 !important;
          }
          [data-vigil-snap-call] :is(.TaVJ0, .Nmv1s) { border-radius: 0; }
          [data-vigil-snap-call="active"] .Nmv1s { padding-inline: 0; padding-block-start: 0; }
          /* Only the verified 1:1 grid becomes a full remote tile plus a small
             self preview. Group calls and screen sharing keep Snap's grids. */
          [data-vigil-snap-call="active"] .oZElr:has(> .oKUDa) {
            width: 100% !important; height: 100% !important; aspect-ratio: auto !important;
          }
          [data-vigil-snap-call="active"] .BS_OD.oKUDa {
            width: 100% !important; height: 100% !important; aspect-ratio: auto !important;
            grid-template: "p1" minmax(0, 1fr) / minmax(0, 1fr) !important;
            position: relative; align-items: stretch;
          }
          [data-vigil-snap-call="active"] .oKUDa > :not(.XGsyQ) {
            height: 100% !important; inset: auto !important;
          }
          [data-vigil-snap-call="active"] .oKUDa > .XGsyQ {
            position: absolute !important; inset: auto 8px 8px auto !important;
            width: min(28%, 112px) !important; height: auto !important;
            aspect-ratio: 3 / 4; grid-area: auto !important;
          }
          [data-vigil-snap-call="active"] .oKUDa > .XGsyQ > div { height: 100%; }
          [data-vigil-snap-call] .qv9Ug { object-fit: contain !important; }
          [data-vigil-snap-media] > :is(.bkCIM, .vigil-snap-tabs) { display: none !important; }
          /* Reply cameras are portalled outside the chat shell. Preserve the
             complete captured frame rather than covering a narrow 9:16 box. */
          html[data-vigil-snap-mobile] .AEZEl:has(.BN1L1) {
            position: fixed; inset: var(--vigil-snap-top, 0px) 0 auto !important;
            width: 100% !important; max-width: none !important;
            height: var(--vigil-snap-height, 100dvh) !important; max-height: none !important;
            margin: 0 !important; padding: 0 !important; aspect-ratio: auto !important;
            background: #000;
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] .AEZEl) .acEGc:has(.BN1L1),
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] .AEZEl) .acEGc:has(.BN1L1) > .aTkGG {
            width: 100% !important; height: 100% !important; min-width: 0; min-height: 0;
            aspect-ratio: auto !important;
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] .AEZEl) .BN1L1 .Nuu9e {
            aspect-ratio: auto !important; background: #000;
          }
          :is([data-vigil-snap-layout], html[data-vigil-snap-mobile] .AEZEl) .BN1L1 .lnAeT {
            object-fit: contain !important; background: #000;
          }
          [data-vigil-snap-layout="camera"] :is(.G3Z4U, .L3KxA, .IiObz):has(.BN1L1) {
            width: 100% !important; height: 100% !important; max-width: none; max-height: none;
            padding: 0 !important; inset: auto; border-radius: 0; aspect-ratio: auto;
          }
          .vigil-snap-export {
            position: absolute; inset-inline-start: 12px; bottom: 60px; z-index: 2;
            max-width: calc(100% - 24px); min-height: 44px; padding: 10px 14px;
            border: 1px solid #ffffff70; border-radius: 24px;
            background: #181818; color: #fff; font: 600 14px/1.3 -apple-system, sans-serif;
            touch-action: manipulation;
          }
          .vigil-snap-export:disabled { opacity: .7; }
          .vigil-snap-group-export {
            flex: 0 0 100%; box-sizing: border-box; display: flex;
            flex-wrap: wrap; align-items: center; gap: 8px; padding: 8px 0 4px;
            color: var(--sigTextPrimary, #16191c); font: 14px/1.4 -apple-system, sans-serif;
          }
          .vigil-snap-group-export button {
            min-height: 44px; padding: 10px 14px; border-radius: 20px;
            border: 1px solid var(--sigTextSecondary, #777);
            background: var(--sigBackgroundPrimary, #fff); color: inherit;
            font: inherit; touch-action: manipulation;
          }
          .vigil-snap-group-export [hidden] { display: none; }
          .vigil-snap-group-export [role="status"] { flex-basis: 100%; }
        }
        @media (min-width: 601px) { .vigil-snap-group-export { display: none; } }
        @media (min-width: 601px) { .vigil-snap-chat-title, .vigil-snap-search, .vigil-snap-tabs, .vigil-snap-return-chat { display: none; } }
      `;
      document.documentElement.appendChild(style);
      let currentShell = null;
      let preferredPanel = 'feed';
      let scheduled = false;
      let lastChromeColor = '';
      let lastRenderState = '';
      let observedViewerFooter = null;
      const viewerFooterObserver = new ResizeObserver(() => schedule());
      const renderVisible = element => {
        if (!element) return false;
        const style = getComputedStyle(element);
        const rect = element.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0 && style.display !== 'none'
          && style.visibility !== 'hidden';
      };
      const publishRenderState = () => {
        if (typeof window.__vigilBridge !== 'function') return;
        const away = document.querySelector('.aXEpU .ejVI4');
        const bodyStyle = document.body ? getComputedStyle(document.body) : null;
        const callShells = [...document.querySelectorAll('._XMCw > :is(.hpge3, .Rnl06, .PvwWu):has(.OJ_8M)')];
        const remoteAudio = callShells.flatMap(node => [...node.querySelectorAll('audio')]);
        const state = {
          focused: document.hasFocus(), visible: document.visibilityState === 'visible',
          chatMounted: Boolean(document.querySelector('.aXEpU')),
          awayShield: renderVisible(away), reactivationPrompt: renderVisible(away?.querySelector('p')),
          screenshotShield: renderVisible(document.querySelector('.aXEpU .eNF_J')),
          headerVisible: renderVisible(document.querySelector('.aXEpU .k1IaM')),
          composerVisible: renderVisible(document.querySelector('.aXEpU [contenteditable="true"]')),
          bodyVisible: Boolean(bodyStyle && bodyStyle.visibility !== 'hidden' && bodyStyle.display !== 'none'),
          layout: currentShell?.getAttribute('data-vigil-snap-layout') || 'none',
          pageVerdict: document.documentElement.dataset.vigilPageVerdict || 'none',
          camera: window.__vigilSnapchatCameraState?.() || { phase: 'untracked', pipeline: 'untracked' },
          call: {
            presentation: currentShell?.getAttribute('data-vigil-snap-media') || 'none',
            session: navigator.audioSession?.type || 'unsupported',
            shells: callShells.length, audio: remoteAudio.length,
            playing: remoteAudio.filter(media => !media.paused && !media.ended).length,
            muted: remoteAudio.filter(media => media.muted || media.volume === 0).length,
            live: remoteAudio.filter(media => media.srcObject?.getAudioTracks?.()
              .some(track => track.readyState === 'live')).length
          }
        };
        const signature = JSON.stringify(state);
        if (signature === lastRenderState) return;
        lastRenderState = signature;
        window.__vigilBridge({ type: 'snapchatRenderState', ...state });
      };
      window.__vigilPublishSnapchatRenderState = publishRenderState;
      const set = (element, name, value) => {
        if (element.getAttribute(name) !== value) element.setAttribute(name, value);
      };
      // Export only explicitly selected, policy-approved photo attachments. Never
      // screenshot the page, capture a live camera, or remove privacy shields.
      let pendingExport = null;
      let activeGroupExport = null;
      const groupExportStates = new WeakMap();
      const stopGroupExport = () => { if (activeGroupExport) activeGroupExport.stopped = true; };
      // Photos authorization can briefly take focus without leaving this
      // document. Every write still rechecks focus; backgrounding/navigation
      // permanently stops the group, including if the user later returns.
      for (const event of ['pagehide', 'popstate']) addEventListener(event, stopGroupExport);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState !== 'visible') stopGroupExport();
      });
      document.addEventListener('__vigilRouteChanged', () => {
        if (activeGroupExport && location.href !== activeGroupExport.url) stopGroupExport();
      });
      const exportLayers = surface => [...surface.querySelectorAll(surface.matches('.ET_CR > div')
        ? 'img, video' : '.b2f4R img, .b2f4R video, .RdKti img, .RdKti video, .BN1L1 img, .BN1L1 video')]
        .filter(media => !media.srcObject && renderVisible(media) && (media.currentSrc || media.src));
      const exportMedia = surface => {
        const media = exportLayers(surface)[0];
        return media instanceof HTMLImageElement && media.dataset.vigilMediaVerdict === 'safe' ? media : null;
      };
      const exportPrivacyRoot = surface => surface.closest('.aXEpU') || surface;
      const exportAllowed = (surface, media) => surface.isConnected && document.hasFocus()
        && document.visibilityState === 'visible' && document.documentElement.dataset.vigilPageVerdict === 'safe'
        && !surface.closest('.ATeie') && !exportPrivacyRoot(surface).querySelector('.ATeie')
        && ![...exportPrivacyRoot(surface).querySelectorAll('.ejVI4, .eNF_J')].some(renderVisible)
        && exportMedia(surface) === media && exportLayers(surface).every(layer =>
          layer.dataset.vigilMediaVerdict === 'safe' && !/blur\(/.test(getComputedStyle(layer).filter));
      window.__vigilValidateSnapchatExport = id => Boolean(pendingExport?.id === id
        && (!pendingExport.groupJob || groupJobCurrent(pendingExport.groupJob))
        && exportAllowed(pendingExport.surface, pendingExport.media)
        && JSON.stringify(exportLayers(pendingExport.surface).map(layer => layer.currentSrc || layer.src)) === pendingExport.sources);
      window.__vigilCompleteSnapchatExport = (id, success, detail) => {
        if (pendingExport?.id !== id) return;
        const { button, resolve } = pendingExport;
        clearTimeout(pendingExport.timeout);
        pendingExport = null;
        button.disabled = false;
        button.textContent = success ? 'Saved to Camera Roll' : (detail || 'Could not save. Try again');
        resolve({ success, detail });
      };
      const beginPhotoExport = async (surface, button, groupJob = null) => {
          if (pendingExport) return { success: false, detail: 'Finish the current save first' };
          const media = exportMedia(surface);
          if (!media || !exportAllowed(surface, media)) {
            button.textContent = 'Open the photo to save it';
            return { success: false, detail: 'Photo unavailable or blocked' };
          }
          const id = crypto.randomUUID();
          let resolve;
          const completion = new Promise(done => { resolve = done; });
          pendingExport = { id, surface, media, button, resolve, groupJob,
            sources: JSON.stringify(exportLayers(surface).map(layer => layer.currentSrc || layer.src)),
            // A slow Photos transaction may still commit. Do not release the
            // queue or offer a duplicate retry until native completion arrives.
            timeout: setTimeout(() => {
              if (pendingExport?.id === id) button.textContent = 'Still waiting for Photos…';
            }, 60000) };
          button.disabled = true;
          button.textContent = groupJob ? `Saving ${groupJob.state.saved.size + 1} of ${groupJob.items.length}…` : 'Saving…';
          const canvas = document.createElement('canvas');
          try {
            // Chat Snaps can have separate caption/sticker image layers.
            // Compose their original pixels, including the complete frame.
            canvas.width = media.naturalWidth; canvas.height = media.naturalHeight;
            if (!canvas.width || !canvas.height || canvas.width * canvas.height > 80_000_000) throw new Error('Image unavailable');
            const context = canvas.getContext('2d');
            for (const layer of exportLayers(surface)) {
              if (!(layer instanceof HTMLImageElement) || !layer.complete || !layer.naturalWidth) throw new Error('Image unavailable');
              const scale = Math.min(canvas.width / layer.naturalWidth, canvas.height / layer.naturalHeight);
              const width = layer.naturalWidth * scale, height = layer.naturalHeight * scale;
              context.drawImage(layer, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height);
            }
            const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
            if (!blob) throw new Error('Media unavailable');
            if (blob.type !== 'image/png' || !blob.size || blob.size > 32 * 1024 * 1024) throw new Error('Unsupported media');
            const dataURL = await new Promise((resolve, reject) => {
              const reader = new FileReader(); reader.onload = () => resolve(reader.result);
              reader.onerror = reject; reader.readAsDataURL(blob);
            });
            if (!window.__vigilValidateSnapchatExport(id)) throw new Error('Media changed');
            window.__vigilBridge({ type: 'snapchatExport', requestID: id, mimeType: blob.type,
              base64: dataURL.slice(dataURL.indexOf(',') + 1) });
          } catch (_) { window.__vigilCompleteSnapchatExport(id, false, 'Could not save. Try again'); }
          finally { canvas.width = 0; canvas.height = 0; }
          return completion;
      };
      const installExport = surface => {
        const existing = surface.querySelector('.vigil-snap-export');
        const hasPhoto = exportLayers(surface)[0] instanceof HTMLImageElement;
        if (existing) { existing.hidden = !hasPhoto; return; }
        if (!hasPhoto || typeof window.__vigilBridge !== 'function') return;
        const button = document.createElement('button');
        button.type = 'button'; button.className = 'vigil-snap-export';
        button.textContent = 'Save to Camera Roll'; button.setAttribute('aria-live', 'polite');
        button.addEventListener('click', event => {
          event.preventDefault(); event.stopPropagation();
          if (!activeGroupExport) void beginPhotoExport(surface, button);
        });
        surface.appendChild(button);
      };
      // Snapchat renders one external-media message as .ET_CR, with one
      // direct div per attachment. Never merge different photos into layers,
      // traverse chat history, or invoke private messaging/download APIs.
      const groupAttachments = group => [...group.children].filter(node => node.tagName === 'DIV');
      const groupPhotos = group => groupAttachments(group).filter(item => {
        const layers = [...item.querySelectorAll('img, video')];
        return layers.length && layers.every(layer => layer instanceof HTMLImageElement);
      });
      const groupSources = items => JSON.stringify(items.map(item =>
        [...item.querySelectorAll('img, video')].map(layer => layer.currentSrc || layer.src || '')));
      const groupJobCurrent = job => !job.stopped && job.group.isConnected && location.href === job.url
        && document.hasFocus() && document.visibilityState === 'visible'
        && document.documentElement.dataset.vigilPageVerdict === 'safe'
        && !job.group.closest('.ATeie') && !exportPrivacyRoot(job.group).querySelector('.ATeie')
        && ![...exportPrivacyRoot(job.group).querySelectorAll('.ejVI4, .eNF_J')].some(renderVisible)
        && groupPhotos(job.group).length === job.items.length
        && groupPhotos(job.group).every((item, index) => item === job.items[index])
        && groupSources(job.items) === job.sources;
      const beginGroupExport = async (group, button, stop, status) => {
        if (activeGroupExport || pendingExport) return;
        const items = groupPhotos(group), sources = groupSources(items);
        let state = groupExportStates.get(group);
        if (!state || state.sources !== sources || items.some((item, index) => item !== state.items[index])) {
          state = { sources, items, saved: new Set() }; groupExportStates.set(group, state);
        }
        const job = { group, items, sources, state, url: location.href, stopped: false };
        activeGroupExport = job; button.disabled = true; stop.hidden = false; status.textContent = '';
        let detail = '';
        try {
          for (const item of items) {
            if (state.saved.has(item)) continue;
            if (!groupJobCurrent(job)) throw new Error('Save stopped');
            button.disabled = true; button.textContent = `Checking ${state.saved.size + 1} of ${items.length}…`;
            const layers = [...item.querySelectorAll('img')];
            layers.forEach(layer => layer.dispatchEvent(new Event('vigilSnapchatInspectPhoto', { bubbles: true })));
            const deadline = Date.now() + 15000;
            while (!exportMedia(item) || layers.some(layer => layer.dataset.vigilMediaVerdict !== 'safe')) {
              if (!groupJobCurrent(job)) throw new Error('Save stopped');
              if (layers.some(layer => layer.dataset.vigilMediaVerdict === 'sensitive')) throw new Error('Photo blocked');
              if (Date.now() >= deadline) throw new Error('Photo could not be checked. Try again');
              await new Promise(done => setTimeout(done, 100));
            }
            if (!groupJobCurrent(job)) throw new Error('Save stopped');
            const result = await beginPhotoExport(item, button, job);
            if (!result.success) throw new Error(result.detail || 'Could not save. Try again');
            state.saved.add(item);
          }
        } catch (error) { detail = error.message; }
        finally {
          activeGroupExport = null; button.disabled = false; stop.hidden = true;
          const saved = state.saved.size, total = items.length;
          status.textContent = `${saved} of ${total} photos saved to Camera Roll${detail ? '. ' + detail : ''}`;
          button.textContent = saved === total ? `Saved ${total} photos to Camera Roll` : `Save remaining ${total - saved} photos`;
          button.disabled = saved === total;
        }
      };
      const installGroupExport = group => {
        const items = groupPhotos(group), attachments = groupAttachments(group);
        let controls = group.querySelector(':scope > .vigil-snap-group-export');
        // Wait for Snapchat to mount every attachment, including video items.
        const available = items.length > 1 && attachments.every(item => item.querySelector('img, video'));
        if (controls) {
          controls.hidden = !available;
          if (!activeGroupExport && controls.photoSources !== groupSources(items)) {
            groupExportStates.delete(group);
            controls.photoSources = groupSources(items);
            controls.querySelector('button').textContent = `Save ${items.length} photos to Camera Roll`;
            controls.querySelector('button').disabled = false;
            controls.querySelector('[role="status"]').textContent = '';
          }
          return;
        }
        if (!available || typeof window.__vigilBridge !== 'function') return;
        controls = document.createElement('section'); controls.className = 'vigil-snap-group-export';
        controls.photoSources = groupSources(items);
        controls.setAttribute('aria-label', 'Save photo group');
        const button = document.createElement('button'); button.type = 'button';
        button.textContent = `Save ${items.length} photos to Camera Roll`;
        const stop = document.createElement('button'); stop.type = 'button'; stop.textContent = 'Stop'; stop.hidden = true;
        const status = document.createElement('span'); status.setAttribute('role', 'status');
        controls.append(button, stop, status); group.appendChild(controls);
        button.addEventListener('click', event => {
          event.preventDefault(); event.stopPropagation();
          void beginGroupExport(group, button, stop, status);
        });
        stop.addEventListener('click', event => {
          event.preventDefault(); event.stopPropagation();
          if (activeGroupExport?.group === group) activeGroupExport.stopped = true;
        });
      };
      const reconcile = () => {
        scheduled = false;
        const search = document.querySelector('[data-testid="app.feed.Search"], .BL7do .yC1EG input[role="searchbox"]');
        const feed = search?.closest('.BL7do');
        const shell = feed?.parentElement;
        const main = shell?.querySelector(':scope > .Vbjsg, :scope > .c1qK9');
        if (!shell?.matches('.Fpg8t, .svUon') || !main) {
          viewerFooterObserver.disconnect();
          observedViewerFooter = null;
          document.documentElement.removeAttribute('data-vigil-snap-mobile');
          currentShell?.removeAttribute('data-vigil-snap-layout');
          currentShell?.removeAttribute('data-vigil-snap-media');
          currentShell?.querySelectorAll('.vigil-snap-chat-title, .vigil-snap-search, .vigil-snap-tabs, .vigil-snap-return-chat').forEach(node => node.remove());
          currentShell = null;
          publishRenderState();
          return;
        }
        if (currentShell && currentShell !== shell) {
          currentShell.removeAttribute('data-vigil-snap-layout');
          currentShell.removeAttribute('data-vigil-snap-media');
        }
        currentShell = shell;
        document.documentElement.toggleAttribute('data-vigil-snap-mobile', matchMedia('(max-width: 600px)').matches);
        let viewport = document.querySelector('meta[name="viewport"]');
        if (!viewport) {
          viewport = document.createElement('meta');
          viewport.name = 'viewport';
          (document.head || document.documentElement).appendChild(viewport);
        }
        set(viewport, 'content', 'width=device-width, initial-scale=1, viewport-fit=cover');
        // Snapchat's own Close Chat, modal dismissal, and history remain in
        // charge of navigation. Never navigate to or read conversation IDs here.
        const dialog = main.querySelector('.LtQF8');
        const detail = main.querySelector('.aXEpU, .S4e9r, .Rnl06, .PvwWu, .hpge3')
          || !/^\/web\/?$/.test(location.pathname);
        set(shell, 'data-vigil-snap-layout', dialog ? 'dialog' : detail ? 'detail' : preferredPanel);
        // The outer lightbox exists while loading and on privacy/away screens.
        // Waiting for the inner player leaves these legitimate phases split.
        const viewer = main.querySelector('._XMCw > .S4e9r .ecBYF');
        const calls = [...main.querySelectorAll('._XMCw > :is(.hpge3, .Rnl06, .PvwWu):has(.OJ_8M)')];
        const call = calls.find(node => node.matches('.hpge3')) || calls[0];
        for (const node of main.querySelectorAll('[data-vigil-snap-call]')) {
          if (node !== call) node.removeAttribute('data-vigil-snap-call');
        }
        if (call) set(call, 'data-vigil-snap-call', call.matches('.hpge3') ? 'incoming' : 'active');
        // Desktop Snapchat omits playsinline. Keep remote video in the same
        // inspected WebKit surface, with its call actions, on an iPhone.
        for (const video of main.querySelectorAll('._XMCw :is(.OJ_8M, .ecBYF) video')) {
          if (!video.playsInline) video.playsInline = true;
        }
        const camera = document.querySelector('.AEZEl .BN1L1');
        if (viewer || camera || call) set(shell, 'data-vigil-snap-media', camera ? 'camera'
          : call?.matches('.hpge3') ? 'call' : viewer ? 'viewer' : 'call');
        else shell.removeAttribute('data-vigil-snap-media');
        if (viewer) installExport(viewer);
        for (const preview of document.querySelectorAll('.BN1L1:has(img)')) installExport(preview);
        for (const group of main.querySelectorAll('.aXEpU .ET_CR')) installGroupExport(group);
        if (detail) preferredPanel = 'feed';
        // Hiding the formerly focused feed can leave embedded WebKit without
        // a native responder. Ask the host to restore real focus for this chat;
        // never spoof hasFocus or remove Snapchat's privacy/screenshot screens.
        if (main.querySelector('.aXEpU') && !document.hasFocus()
            && document.visibilityState === 'visible'
            && document.documentElement.dataset.vigilPageVerdict === 'safe') {
          window.__vigilBridge?.({ type: 'snapchatFocus' });
        }
        // The older web shell has no navigation rail. Keep its existing camera
        // landing reachable without inventing unsupported Map or Stories screens.
        if (!shell.querySelector(':scope > .bkCIM, :scope > .vigil-snap-tabs')) {
          const tabs = document.createElement('nav');
          tabs.className = 'vigil-snap-tabs';
          tabs.setAttribute('aria-label', 'Snapchat');
          for (const [panel, label, drawing] of [
            ['feed', 'Chat', '<path class="vigil-snap-chat-icon" d="M5 3h14a2 2 0 0 1 2 2v16l-6-4H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z"/>'],
            ['camera', 'Camera', '<path d="M8 5 9.5 3h5L16 5h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2Z"/><circle cx="12" cy="13" r="5"/>']
          ]) {
            const button = document.createElement('button');
            button.type = 'button';
            button.dataset.panel = panel;
            button.setAttribute('aria-label', label);
            button.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" aria-hidden="true">${drawing}</svg>`;
            button.addEventListener('click', () => { preferredPanel = panel; reconcile(); });
            tabs.appendChild(button);
          }
          shell.appendChild(tabs);
        }
        const rail = shell.querySelector(':scope > .bkCIM');
        // Use Snapchat's resolved navigation color, including its own theme
        // changes, for the native status and home-indicator safe areas.
        const chrome = rail || shell.querySelector(':scope > .vigil-snap-tabs');
        const chromeColor = chrome ? getComputedStyle(chrome).backgroundColor : '';
        const rgb = chromeColor.match(/^rgba?\(\s*([\d.]+)[, ]+\s*([\d.]+)[, ]+\s*([\d.]+)(?:\s*[,/]\s*([\d.]+))?\s*\)$/i);
        if (rgb && (rgb[4] === undefined || Number(rgb[4]) === 1)
            && chromeColor !== lastChromeColor && typeof window.__vigilBridge === 'function') {
          lastChromeColor = chromeColor;
          window.__vigilBridge({ type: 'chromeColor', rgb: rgb.slice(1, 4).map(Number) });
        }
        if (rail && !rail.querySelector('.vigil-snap-return-chat')) {
          const button = document.createElement('button');
          button.className = 'vigil-snap-return-chat';
          button.type = 'button';
          button.setAttribute('aria-label', 'Chat');
          button.innerHTML = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M5 3h14a2 2 0 0 1 2 2v16l-6-4H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z"/></svg>';
          button.addEventListener('click', () => { preferredPanel = 'feed'; reconcile(); });
          rail.appendChild(button);
        }
        for (const button of shell.querySelectorAll('.vigil-snap-tabs button')) {
          set(button, 'aria-pressed', String(button.dataset.panel === preferredPanel));
        }
        const header = feed.querySelector('.XlW_1');
        if (header && !header.querySelector('.vigil-snap-chat-title')) {
          const title = document.createElement('h1');
          title.className = 'vigil-snap-chat-title';
          title.textContent = 'Chat';
          const profile = header.querySelector('.AbUJt');
          if (profile) profile.after(title);
          else header.prepend(title);
        }
        const profile = header?.querySelector('.AbUJt');
        if (profile && !profile.querySelector('.vigil-snap-search')) {
          const button = document.createElement('button');
          button.className = 'vigil-snap-search';
          button.type = 'button';
          button.setAttribute('aria-label', 'Search chats');
          button.setAttribute('aria-expanded', shell.hasAttribute('data-vigil-snap-search') ? 'true' : 'false');
          button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3" aria-hidden="true"><circle cx="10.5" cy="10.5" r="7.2"/><path d="m16 16 5 5" stroke-linecap="round"/></svg>';
          button.addEventListener('click', () => {
            const expanded = !shell.hasAttribute('data-vigil-snap-search');
            shell.toggleAttribute('data-vigil-snap-search', expanded);
            button.setAttribute('aria-expanded', String(expanded));
            if (expanded) {
              // React can replace the input without remounting the toolbar.
              const field = feed.querySelector('[data-testid="app.feed.Search"], .yC1EG input[role="searchbox"]');
              const input = field?.matches('input') ? field : field?.querySelector('input');
              input?.focus();
            }
          });
          profile.appendChild(button);
        }
        // Resize the shell above the software keyboard without disabling zoom.
        // During pinch zoom retain the layout viewport so content can be panned.
        const visual = window.visualViewport;
        const normalScale = !visual || Math.abs(visual.scale - 1) < .05;
        const height = Math.round(normalScale && visual ? visual.height : window.innerHeight);
        const top = Math.round(normalScale && visual ? visual.offsetTop : 0);
        const portal = document.getElementById('portal-container');
        for (const surface of [document.documentElement, shell, portal].filter(Boolean)) {
          for (const [name, value] of [['--vigil-snap-height', `${height}px`], ['--vigil-snap-top', `${top}px`]]) {
            if (surface.style.getPropertyValue(name) !== value) surface.style.setProperty(name, value);
          }
        }
        const footer = viewer?.querySelector(':scope > .P5ZpW') || null;
        if (footer !== observedViewerFooter) {
          viewerFooterObserver.disconnect();
          observedViewerFooter = footer;
          if (footer) viewerFooterObserver.observe(footer);
        }
        if (viewer) {
          const height = `${Math.ceil(footer?.getBoundingClientRect().height || 0)}px`;
          if (viewer.style.getPropertyValue('--vigil-snap-footer-height') !== height) {
            viewer.style.setProperty('--vigil-snap-footer-height', height);
          }
        }
        // Snapchat positions its menu once using desktop pointer coordinates.
        // Clamp the rendered panel after enlargement and keyboard/viewport
        // changes without rewriting React's inline coordinates or click actions.
        for (const menu of document.querySelectorAll('[data-vigil-snap-layout] .MOJCa .IxaB_, #portal-container > .MOJCa .IxaB_')) {
          const previous = {
            x: parseFloat(menu.style.getPropertyValue('--vigil-snap-menu-x')) || 0,
            y: parseFloat(menu.style.getPropertyValue('--vigil-snap-menu-y')) || 0
          };
          let x = 0, y = 0;
          if (normalScale && matchMedia('(max-width: 600px)').matches) {
            const rect = menu.getBoundingClientRect();
            const backdrop = menu.closest('.MOJCa').getBoundingClientRect();
            const left = Math.max(0, backdrop.left) + 12;
            const right = Math.min(innerWidth, backdrop.right) - 12;
            const bottom = Math.min(top + height, backdrop.bottom) - 12;
            const upper = Math.max(top, backdrop.top) + 12;
            const originalLeft = rect.left - previous.x;
            const originalTop = rect.top - previous.y;
            x = Math.max(left, Math.min(originalLeft, right - rect.width)) - originalLeft;
            y = Math.max(upper, Math.min(originalTop, bottom - rect.height)) - originalTop;
          }
          for (const [name, value] of [['--vigil-snap-menu-x', `${x}px`], ['--vigil-snap-menu-y', `${y}px`]]) {
            if (menu.style.getPropertyValue(name) !== value) menu.style.setProperty(name, value);
          }
        }
        publishRenderState();
      };
      const schedule = () => {
        if (scheduled) return;
        scheduled = true;
        requestAnimationFrame(reconcile);
      };
      new MutationObserver(schedule).observe(document.documentElement, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ['class', 'style', 'src', 'data-testid', 'theme', 'dir', 'data-vigil-page-verdict', 'data-vigil-media-verdict']
      });
      addEventListener('resize', schedule);
      addEventListener('popstate', schedule);
      addEventListener('pageshow', schedule);
      addEventListener('focus', schedule);
      addEventListener('blur', schedule);
      document.addEventListener('visibilitychange', schedule);
      for (const name of ['play', 'pause', 'volumechange', 'loadedmetadata', 'emptied', 'ended']) {
        document.addEventListener(name, event => {
          if (event.target instanceof HTMLMediaElement
              && event.target.closest('._XMCw > :is(.hpge3, .Rnl06, .PvwWu)')) schedule();
        }, true);
      }
      window.visualViewport?.addEventListener('resize', schedule);
      window.visualViewport?.addEventListener('scroll', schedule);
      matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change', schedule);
      // The verified feed row navigates to Chat; its enabled View child invokes
      // Snap's existing unread playlist directly (including Snap + Chat rows).
      // Forward the user's row activation to that genuine action without
      // mounting/marking a chat read, fetching messages, or touching React state.
      const openUnreadSnap = event => {
        if (event.defaultPrevented || !matchMedia('(max-width: 600px)').matches
            || currentShell?.getAttribute('data-vigil-snap-layout') !== 'feed'
            || event.type === 'click' && (event.button !== 0 || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey)
            || event.type === 'keydown' && (event.key !== 'Enter' || event.repeat)) return;
        const row = event.target.closest?.('.BL7do .O4POs');
        if (!row || row.closest('[data-vigil-snap-layout]') !== currentShell
            || event.target.closest('.LNwMF, .w15C2, input, textarea, a, button, [contenteditable]')) return;
        const view = row.querySelector(':scope > .w15C2 .HEkDJ.VKjn5');
        if (!view || !renderVisible(view) || getComputedStyle(view).pointerEvents === 'none'
            || view.closest('[hidden], [inert], [aria-disabled="true"], [data-vigil-hidden-feature]')) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        // Dispatch a normal click so the policy capture listeners still run.
        view.click();
      };
      document.addEventListener('click', openUnreadSnap, true);
      document.addEventListener('keydown', openUnreadSnap, true);
      document.addEventListener('click', event => {
        if (event.target.closest?.('.bkCIM > .uSkZ8:first-child')?.parentElement?.parentElement !== currentShell) return;
        preferredPanel = 'camera';
        schedule();
      }, true);
      // Back-swipe closes an already opened chat via Snapchat's own action.
      // Deliberately never mount a conversation to fake an unread half-swipe.
      const hasGestureOverlay = () => currentShell?.querySelector(
        '.S4e9r, .hpge3, .Rnl06, .PvwWu, .MOJCa, .gFryU, [role="dialog"], [role="menu"]'
      ) || document.querySelector('#portal-container > .MOJCa, .AEZEl .BN1L1');
      let edgeSwipe = null;
      document.addEventListener('touchstart', event => {
        edgeSwipe = null;
        if (!matchMedia('(max-width: 600px)').matches || event.touches.length !== 1
            || currentShell?.getAttribute('data-vigil-snap-layout') !== 'detail'
            || !event.target.closest?.('.aXEpU')
            || hasGestureOverlay()
            || event.target.closest?.('.Hts9j')
            || event.target.closest?.('input, textarea, [contenteditable], video, canvas, button, a, [role="dialog"]')) return;
        const touch = event.touches[0];
        const rtl = getComputedStyle(currentShell).direction === 'rtl';
        if (rtl ? touch.clientX < innerWidth - 24 : touch.clientX > 24) return;
        const close = currentShell.querySelector('.aXEpU .k1IaM .iLVEm > button.enQRR[title]');
        if (close?.getClientRects().length && getComputedStyle(close).visibility !== 'hidden') {
          edgeSwipe = { x: touch.clientX, y: touch.clientY, rtl, close };
        }
      }, { passive: true });
      document.addEventListener('touchmove', event => {
        if (!edgeSwipe) return;
        if (event.touches.length !== 1) { edgeSwipe = null; return; }
        const touch = event.touches[0];
        const dx = (touch.clientX - edgeSwipe.x) * (edgeSwipe.rtl ? -1 : 1);
        const dy = Math.abs(touch.clientY - edgeSwipe.y);
        if (dy > 24 && dy > dx) { edgeSwipe = null; return; }
        if (dx > 20 && dx > dy * 2) event.preventDefault();
      }, { passive: false });
      document.addEventListener('touchend', event => {
        const swipe = edgeSwipe;
        edgeSwipe = null;
        if (!swipe || event.changedTouches.length !== 1 || !swipe.close.isConnected
            || currentShell?.getAttribute('data-vigil-snap-layout') !== 'detail'
            || hasGestureOverlay()) return;
        const touch = event.changedTouches[0];
        const dx = (touch.clientX - swipe.x) * (swipe.rtl ? -1 : 1);
        if (dx >= 80 && dx > Math.abs(touch.clientY - swipe.y) * 2) swipe.close.click();
      }, { passive: true });
      document.addEventListener('touchcancel', () => { edgeSwipe = null; }, { passive: true });
      // The policy adapter wraps history too; preserve its wrapper in either order.
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          const result = original.apply(this, args);
          schedule();
          return result;
        };
      }
      reconcile();
    })();
    """#

    private static let snapchatStickers = #"""
    (() => {
      if (window !== window.top || window.__vigilSnapchatStickersInstalled
          || location.protocol !== 'https:' || (location.port && location.port !== '443')
          || !['www.snapchat.com', 'web.snapchat.com', 'snapchat.com'].includes(location.hostname)
          || !/^\/web(?:\/|$)/.test(location.pathname)) return;
      window.__vigilSnapchatStickersInstalled = true;
      // Verified Snapchat Web sticker renderers. Exclude avatars, reactions,
      // quotes, photo attachments, Snap viewers and live camera/call content.
      const stickerSelector = '.aXEpU .KB4Aq .p8r1z :is(img.qHVR1, .rBYFf img.pjJv3)';
      const visible = node => node?.isConnected && node.getClientRects().length
        && getComputedStyle(node).visibility === 'visible' && getComputedStyle(node).display !== 'none';
      const chatAllowed = chat => visible(chat) && document.hasFocus() && document.visibilityState === 'visible'
        && document.documentElement.dataset.vigilPageVerdict === 'safe'
        && !chat.querySelector('.ATeie') && ![...chat.querySelectorAll('.ejVI4, .eNF_J')].some(visible);
      const stickerAllowed = image => image?.matches(stickerSelector) && visible(image)
        && !image.closest('.Hts9j, .oqVsN, .PmTA8, .ET_CR, .S4e9r, .BN1L1, .ATeie')
        && image.dataset.vigilMediaVerdict === 'safe' && !/blur\(/.test(getComputedStyle(image).filter)
        && image.complete && image.naturalWidth > 0 && image.naturalHeight > 0
        && chatAllowed(image.closest('.aXEpU'));
      let pending = null, drawer = null, scheduled = false;
      const current = request => request && request.url === location.href && chatAllowed(request.chat)
        && (request.image ? stickerAllowed(request.image) && (request.image.currentSrc || request.image.src) === request.source
          : request.composer.isConnected && request.chat.contains(request.composer)
            && drawer?.isConnected && !drawer.hidden);
      window.__vigilValidateSnapchatSticker = id => Boolean(pending?.id === id && current(pending));
      window.__vigilCompleteSnapchatSticker = (id, result) => {
        if (pending?.id !== id) return;
        const request = pending; pending = null; clearTimeout(request.timeout);
        request.resolve(current(request) ? result : { error: 'Sticker unavailable or blocked' });
      };
      const request = (action, context, payload = {}) => new Promise(resolve => {
        if (pending || typeof window.__vigilBridge !== 'function') return resolve({ error: 'Try again in a moment' });
        const id = crypto.randomUUID();
        pending = { ...context, id, action, url: location.href, resolve,
          timeout: setTimeout(() => {
            if (pending?.id !== id) return;
            pending = null; resolve({ error: 'Could not load stickers. Try again' });
          }, 30000) };
        if (!current(pending)) { window.__vigilCompleteSnapchatSticker(id, { error: 'Sticker unavailable or blocked' }); return; }
        window.__vigilBridge({ type: 'snapchatSticker', action, requestID: id, ...payload });
      });
      const style = document.createElement('style'); style.id = 'vigil-snapchat-stickers-style';
      style.textContent = `
        [data-vigil-snap-sticker-image="true"] { display: block; }
        .vigil-snap-sticker-save, .vigil-snap-sticker-toggle, .vigil-snap-sticker-drawer button {
          font: 14px/1.3 -apple-system, sans-serif; color: var(--sigTextPrimary, #16191c);
          background: var(--sigBackgroundPrimary, var(--sigSurface, #fff)); border: 1px solid var(--sigDivider, #ddd);
          border-radius: 20px; min-height: 44px; padding: 8px 12px; touch-action: manipulation;
        }
        .p8r1z > .vigil-snap-sticker-save {
          display: block; position: static !important; inset: auto !important; float: none !important;
          transform: none !important; margin: 4px 0 0; inline-size: fit-content; max-inline-size: 100%;
          align-self: flex-start; color: var(--sigTextSecondary, #656d78);
        }
        .vigil-snap-sticker-toggle {
          display: inline-flex; align-items: center; justify-content: center;
          flex: 0 0 44px; inline-size: 44px; block-size: 44px; min-inline-size: 44px;
          margin: 0; padding: 8px; border: 0; background: transparent;
        }
        .vigil-snap-sticker-toggle svg { inline-size: 24px; block-size: 24px; }
        .vigil-snap-sticker-drawer { box-sizing: border-box; padding: 12px; border-block: 1px solid var(--sigDivider, #ddd);
          background: var(--sigBackgroundPrimary, var(--sigSurface, #fff)); color: var(--sigTextPrimary, #16191c);
          font: 14px/1.4 -apple-system, sans-serif; max-height: min(360px, 45dvh); overflow-y: auto; overscroll-behavior: contain; }
        .vigil-snap-sticker-drawer[hidden] { display: none !important; }
        .vigil-snap-sticker-heading { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
        .vigil-snap-sticker-drawer p { margin: 6px 0; color: var(--sigTextSecondary, #656d78); }
        .vigil-snap-sticker-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; }
        .vigil-snap-sticker-item { min-width: 0; display: flex; flex-direction: column; }
        .vigil-snap-sticker-item button { border-radius: 12px; }
        .vigil-snap-sticker-item img { display: block; width: 100%; height: 76px; object-fit: contain; }
        .vigil-snap-sticker-drawer button:disabled, .vigil-snap-sticker-save:disabled { opacity: .6; }
      `;
      document.documentElement.append(style);
      const installSave = image => {
        const host = image.closest('.p8r1z');
        if (!host || image.closest('.Hts9j, .oqVsN, .PmTA8, .ET_CR')) return;
        if (image.dataset.vigilSnapStickerImage !== 'true') image.dataset.vigilSnapStickerImage = 'true';
        // Attach to this sticker's content branch, before any later message
        // controls. Never place a save action in the composer or viewport.
        let content = image;
        while (content.parentElement && content.parentElement !== host) content = content.parentElement;
        let button = host.querySelector(':scope > .vigil-snap-sticker-save');
        const source = image.currentSrc || image.src;
        if (button) {
          if (content.nextElementSibling !== button) content.after(button);
          if (button.stickerSource !== source && !button.disabled) { button.textContent = 'Save sticker'; button.stickerSource = source; }
          return;
        }
        button = document.createElement('button'); button.type = 'button'; button.className = 'vigil-snap-sticker-save';
        button.textContent = 'Save sticker'; button.stickerSource = source; button.setAttribute('aria-live', 'polite');
        button.addEventListener('click', async event => {
          event.preventDefault(); event.stopPropagation();
          // Resolve the current node again: React may have recycled the message.
          const image = host.querySelector('img.qHVR1, .rBYFf img.pjJv3');
          if (!stickerAllowed(image)) { button.textContent = 'Sticker unavailable or blocked'; return; }
          button.disabled = true;
          const source = image.currentSrc || image.src, canvas = document.createElement('canvas');
          try {
            const scale = Math.min(1, 2048 / image.naturalWidth, 2048 / image.naturalHeight);
            canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
            canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
            canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
            // Preserve transparency. Animated stickers become a still image.
            let blob;
            try { blob = await new Promise(done => canvas.toBlob(done, 'image/png')); }
            catch (_) {
              // Snapchat's CDN images are often mounted without crossorigin.
              // Fetch that exact displayed resource using ordinary CORS, as
              // the existing media inspector does; never bypass CORS or auth.
              const response = await fetch(source, { mode: 'cors', credentials: 'omit', signal: AbortSignal.timeout(10000) });
              if (!response.ok || Number(response.headers.get('content-length')) > 4 * 1024 * 1024) throw new Error('Sticker unavailable');
              const resource = await response.blob();
              if (!resource.size || resource.size > 4 * 1024 * 1024) throw new Error('Sticker unavailable');
              const objectURL = URL.createObjectURL(resource), decoded = new Image();
              try {
                decoded.src = objectURL; await decoded.decode();
                canvas.width = canvas.width; // Reset the origin-tainted backing store.
                canvas.getContext('2d').drawImage(decoded, 0, 0, canvas.width, canvas.height);
                blob = await new Promise(done => canvas.toBlob(done, 'image/png'));
              } finally { URL.revokeObjectURL(objectURL); }
            }
            if (!blob || !blob.size || blob.size > 4 * 1024 * 1024 || !stickerAllowed(image)
                || (image.currentSrc || image.src) !== source) throw new Error('Sticker unavailable');
            const dataURL = await new Promise((resolve, reject) => {
              const reader = new FileReader(); reader.onload = () => resolve(reader.result); reader.onerror = reject; reader.readAsDataURL(blob);
            });
            // Capture the original source, including across the FileReader await.
            const result = await request('save', { chat: image.closest('.aXEpU'), image, source },
              { base64: dataURL.slice(dataURL.indexOf(',') + 1) });
            button.textContent = result.id ? 'Sticker saved' : (result.error || 'Could not save. Try again');
          } catch (_) { button.textContent = 'Could not save sticker. Try again'; }
          finally { button.disabled = false; canvas.width = 0; canvas.height = 0; }
        });
        content.after(button);
      };
      const installDrawer = composer => {
        if (composer.querySelector('.vigil-snap-sticker-toggle')) return;
        const chat = composer.closest('.aXEpU'), textbox = composer.querySelector('[role="textbox"][contenteditable="true"]');
        if (!textbox) return;
        const toggle = document.createElement('button'); toggle.type = 'button'; toggle.className = 'vigil-snap-sticker-toggle';
        toggle.setAttribute('aria-label', 'Saved stickers'); toggle.title = 'Saved stickers'; toggle.setAttribute('aria-expanded', 'false');
        toggle.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 13V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h7Z"/><path d="M13 20v-5a2 2 0 0 1 2-2h5M8 9h.01M15 9h.01M8 13c1.2 1.2 2.8 1.2 4 0"/></svg>';
        const panel = document.createElement('section'); panel.className = 'vigil-snap-sticker-drawer'; panel.hidden = true;
        panel.setAttribute('aria-label', 'Saved stickers');
        const heading = document.createElement('div'); heading.className = 'vigil-snap-sticker-heading';
        const title = document.createElement('strong'); title.textContent = 'Saved stickers';
        const close = document.createElement('button'); close.type = 'button'; close.textContent = 'Close';
        heading.append(title, close);
        const explanation = document.createElement('p');
        explanation.textContent = 'Saved on this phone. Tap to add an image to your chat, then press Send. Animated stickers save as still images.';
        const status = document.createElement('p'); status.setAttribute('role', 'status');
        const grid = document.createElement('div'); grid.className = 'vigil-snap-sticker-grid';
        panel.append(heading, explanation, status, grid); composer.prepend(panel);
        // Keep drawer access with Snapchat's normal composer tools, beside the
        // field, rather than adding a permanent text row above the composer.
        const field = textbox.closest('.shMO3') || textbox;
        field.after(toggle);
        const hide = () => { panel.hidden = true; toggle.setAttribute('aria-expanded', 'false'); if (drawer === panel) drawer = null; };
        close.addEventListener('click', event => { event.preventDefault(); event.stopPropagation(); hide(); toggle.focus(); });
        const context = { chat, composer };
        toggle.addEventListener('click', async event => {
          event.preventDefault(); event.stopPropagation();
          if (!panel.hidden) { hide(); return; }
          if (!chatAllowed(chat)) return;
          if (drawer && drawer !== panel) drawer.hidden = true;
          drawer = panel; panel.hidden = false; toggle.setAttribute('aria-expanded', 'true'); status.textContent = 'Loading…'; grid.replaceChildren();
          const result = await request('list', context);
          if (drawer !== panel || panel.hidden) return;
          const entries = Array.isArray(result.entries) ? result.entries : [];
          status.textContent = result.error || (entries.length ? '' : 'Tap Save sticker below a sticker in chat to keep it here.');
          for (const [index, entry] of entries.entries()) {
            if (!/^[a-f0-9]{64}$/.test(entry.id) || !/^data:image\/png;base64,/.test(entry.thumbnail)) continue;
            const item = document.createElement('div'); item.className = 'vigil-snap-sticker-item';
            const add = document.createElement('button'); add.type = 'button'; add.setAttribute('aria-label', `Add saved sticker ${index + 1}`);
            // Ordinary media inspection conceals each thumbnail until approved.
            const image = document.createElement('img'); image.alt = ''; image.src = entry.thumbnail; add.append(image);
            const remove = document.createElement('button'); remove.type = 'button'; remove.textContent = 'Remove';
            remove.setAttribute('aria-label', `Remove saved sticker ${index + 1}`);
            item.append(add, remove); grid.append(item);
            remove.addEventListener('click', async event => {
              event.preventDefault(); event.stopPropagation(); remove.disabled = true;
              const result = await request('remove', context, { stickerID: entry.id });
              if (result.removed) { item.remove(); if (!grid.children.length) status.textContent = 'No saved stickers yet'; }
              else status.textContent = result.error || 'Could not remove sticker';
              remove.disabled = false;
            });
            add.addEventListener('click', async event => {
              event.preventDefault(); event.stopPropagation();
              if (image.dataset.vigilMediaVerdict !== 'safe' || !visible(image) || !chatAllowed(chat)) {
                status.textContent = 'Sticker unavailable or still being checked'; return;
              }
              add.disabled = true;
              const result = await request('use', context, { stickerID: entry.id });
              add.disabled = false;
              if (!result.base64 || !chatAllowed(chat) || !textbox.isConnected || drawer !== panel || panel.hidden) {
                status.textContent = result.error || 'Could not add sticker'; return;
              }
              try {
                const bytes = Uint8Array.from(atob(result.base64), char => char.charCodeAt(0));
                const transfer = new DataTransfer();
                transfer.items.add(new File([bytes], `vigil-sticker-${entry.id}.png`, { type: 'image/png' }));
                textbox.focus();
                // Use Snapchat's existing onPaste handler. It stages an image
                // attachment; it never clicks Send or invokes messaging APIs.
                const consumed = !textbox.dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: transfer }));
                if (consumed) { hide(); }
                else status.textContent = 'Snapchat could not add this sticker. Try again';
              } catch (_) { status.textContent = 'Snapchat could not add this sticker. Try again'; }
            });
          }
        });
      };
      const reconcile = () => {
        scheduled = false;
        document.querySelectorAll(stickerSelector).forEach(installSave);
        document.querySelectorAll('.aXEpU .sT7ta').forEach(installDrawer);
        if (drawer && (!drawer.isConnected || !chatAllowed(drawer.closest('.aXEpU')))) {
          drawer.hidden = true; drawer.closest('.sT7ta')?.querySelector('.vigil-snap-sticker-toggle')?.setAttribute('aria-expanded', 'false'); drawer = null;
        }
      };
      const schedule = () => { if (!scheduled) { scheduled = true; requestAnimationFrame(reconcile); } };
      new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, attributes: true,
        attributeFilter: ['src', 'srcset', 'class', 'style', 'data-vigil-page-verdict', 'data-vigil-media-verdict'] });
      for (const name of ['popstate', 'pagehide', '__vigilRouteChanged', 'blur', 'focus']) addEventListener(name, schedule);
      document.addEventListener('visibilitychange', schedule);
      reconcile();
    })();
    """#

    private static let snapchat = #"""
    (() => {
      if (window.__vigilSnapchatInstalled) return;
      const allowedHosts = ['snapchat.com', 'www.snapchat.com', 'web.snapchat.com'];
      if (!allowedHosts.includes(String(location.hostname || '').toLowerCase())) return;
      window.__vigilSnapchatInstalled = true;

      const style = document.createElement('style');
      style.id = 'vigil-snapchat-style';
      style.textContent = `
        .bkCIM > .uSkZ8:nth-child(2), .FDMBo, .n8ZwA:has(img.NluRC),
        a[href*="/spotlight" i], a[href*="/discover" i],
        button[aria-label*="Spotlight" i], [role="button"][aria-label*="Spotlight" i],
        button[aria-label*="Discover" i], [role="button"][aria-label*="Discover" i],
        [data-testid*="spotlight" i], [data-testid*="discover" i],
        [data-page-type*="spotlight" i], [data-page-type*="discover" i] {
          display: none !important;
        }
        [data-vigil-hidden-feature] { display: none !important; }
        html[data-vigil-snapchat-restricted="true"] body {
          visibility: hidden !important;
        }
      `;
      document.documentElement.appendChild(style);

      const restrictedFeature = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!allowedHosts.includes(url.hostname.toLowerCase())) return '';
          const path = url.pathname.toLowerCase();
          if (path === '/spotlight' || path.startsWith('/spotlight/')) return 'Spotlight';
          if (path === '/discover' || path.startsWith('/discover/')) return 'Discover';
        } catch (_) {}
        return '';
      };
      // Production strips test IDs and the rail does not render its title prop.
      // These client-verified selectors distinguish Spotlight from the Camera,
      // Games, and friend-story Lightbox that share the same surrounding shell.
      const spotlightControlSelector = '.bkCIM > .uSkZ8:nth-child(2), .n8ZwA:has(img.NluRC)';
      const labelledRestrictedControl = (element) => {
        const spotlight = element?.closest?.(spotlightControlSelector);
        if (spotlight) return spotlight;
        const control = element?.closest?.('a[href], button, [role="button"], [role="tab"]');
        if (!control) return null;
        if (control instanceof HTMLAnchorElement && restrictedFeature(control.href)) return control;
        const label = String(
          control.getAttribute('aria-label')
          || control.getAttribute('data-testid')
          || control.textContent
          || ''
        ).trim().toLowerCase();
        return /^(spotlight|discover)(\s|$)/.test(label) ? control : null;
      };
      const closedSpotlightPlayers = new WeakSet();
      const hideRestrictedControls = (root = document) => {
        root.querySelectorAll?.('.FDMBo').forEach(player => {
          const close = player.querySelector('.UZxw_ > button.Rknx9');
          if (!close || closedSpotlightPlayers.has(player)) return;
          closedSpotlightPlayers.add(player);
          close.click();
        });
        root.querySelectorAll?.(
          'a[href], button[aria-label], [role="button"][aria-label], '
          + '[role="tab"], [data-testid]'
        ).forEach((element) => {
          const control = labelledRestrictedControl(element);
          if (control) control.setAttribute('data-vigil-hidden-feature', 'true');
        });
      };
      const publishUnavailable = (feature) => {
        if (window !== window.top) return;
        lastHealthReport = '';
        window.__vigilBridge?.({
          type: 'health',
          state: 'degraded',
          detail: `Snapchat ${feature} is intentionally unavailable.`
        });
      };
      const loginAttemptKey = 'vigil-snapchat-web-login-attempted';
      const webLoginURL = 'https://accounts.snapchat.com/v2/login?continue=https%3A%2F%2Fwww.snapchat.com%2Fweb%2F';
      // Cold launch and each later remount need their own deadline. The
      // document's age says nothing about a newly opened conversation.
      let missingSurfaceSince = performance.now();
      let healthDeadlineTimer = 0;
      let lastHealthReport = '';
      const visible = (element) => {
        const rect = element.getBoundingClientRect();
        const style = getComputedStyle(element);
        return rect.width > 0 && rect.height > 0
          && style.display !== 'none' && style.visibility !== 'hidden';
      };
      const hasChatSurface = () => [...document.querySelectorAll(
        '[data-testid="app.feed.Search"], [data-testid^="app.user.userProfileButton"], '
        + '.BL7do .yC1EG input[role="searchbox"], .BL7do > nav [role="list"], '
        + '[role="textbox"][contenteditable="true"], .aXEpU .sT7ta [contenteditable="true"], '
        + '.aXEpU .k1IaM button[title]'
      )].some(visible);
      // Camera switches hide the feed and conversation. A camera-local toast
      // must not replace the still-interactive camera with a whole-app failure.
      // Leave Snapchat's own error and its real close/switch controls intact.
      const hasMediaSurface = () => [...document.querySelectorAll(
        '.BN1L1 .MQv99 button, .BN1L1 .ph8Kn button, .ecBYF .QQxLo button'
      )].some(visible);
      const isMarketingShell = () => {
        if (hasChatSurface()) return false;
        const text = String(document.body?.innerText || '').toLowerCase();
        return (text.includes('download snapchat') && text.includes('open snapchat'))
          || /try (?:the new )?snapchat for web on your computer/.test(text);
      };
      let loginNavigationPending = false;
      const beginWebLoginIfNeeded = () => {
        if (loginNavigationPending) return true;
        if (!isMarketingShell()) return false;
        try {
          if (sessionStorage.getItem(loginAttemptKey) === 'true') return false;
          sessionStorage.setItem(loginAttemptKey, 'true');
        } catch (_) {}
        try {
          location.replace(webLoginURL);
          loginNavigationPending = true;
        } catch (_) { return false; }
        return true;
      };
      const enforceRoute = (notify = false) => {
        const feature = restrictedFeature();
        if (!feature) {
          delete document.documentElement.dataset.vigilSnapchatRestricted;
          return false;
        }
        document.documentElement.dataset.vigilSnapchatRestricted = 'true';
        if (notify) publishUnavailable(feature);
        try { location.replace('/web/'); } catch (_) {}
        return true;
      };

      document.addEventListener('click', (event) => {
        const control = labelledRestrictedControl(event.target);
        if (!control) return;
        const feature = restrictedFeature(control.href || '')
          || (control.matches(spotlightControlSelector) || /spotlight/i.test(control.textContent || control.getAttribute('aria-label') || '')
            ? 'Spotlight' : 'Discover');
        event.preventDefault();
        event.stopImmediatePropagation();
        publishUnavailable(feature);
      }, true);

      let reconciliationScheduled = false;
      const reconcile = () => {
        reconciliationScheduled = false;
        if (beginWebLoginIfNeeded()) return;
        if (enforceRoute(true)) return;
        hideRestrictedControls();
        reportHealth();
      };
      const scheduleReconcile = () => {
        if (reconciliationScheduled) return;
        reconciliationScheduled = true;
        requestAnimationFrame(reconcile);
      };
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          const result = original.apply(this, args);
          scheduleReconcile();
          return result;
        };
      }
      addEventListener('popstate', scheduleReconcile, true);
      addEventListener('hashchange', scheduleReconcile, true);
      // Chat may finish mounting while this service is in the background, or
      // reveal its existing shell after sign-in without inserting new nodes.
      // Recheck those transitions so a loading error cannot cover recovered UI.
      addEventListener('pageshow', scheduleReconcile);
      document.addEventListener('visibilitychange', scheduleReconcile);
      new MutationObserver(scheduleReconcile).observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
        attributes: true,
        attributeFilter: ['href', 'aria-label', 'data-testid', 'class', 'style',
          'hidden', 'aria-hidden', 'data-vigil-page-verdict', 'data-vigil-snap-layout']
      });

      const reportHealth = () => {
        if (window !== window.top) return;
        const text = String(document.body?.innerText || '').toLowerCase();
        if (loginNavigationPending) return;
        const chatReady = hasChatSurface() || hasMediaSurface();
        const marketingShell = !chatReady && isMarketingShell();
        const unsupported = !chatReady && (marketingShell
          || /browser (?:(?:isn't|is not|not) supported)|unsupported browser|try another browser|only available on desktop/.test(text));
        const failed = !chatReady && /something went wrong|unable to connect|could not connect|failed to load/.test(text);
        const usable = chatReady || (text.trim().length > 0 && [...document.querySelectorAll(
          'input:not([type="hidden"]), button, [role="button"], [role="dialog"]'
        )].some(visible));
        if (usable) {
          missingSurfaceSince = null;
          clearTimeout(healthDeadlineTimer);
          healthDeadlineTimer = 0;
        } else {
          if (missingSurfaceSince === null) missingSurfaceSince = performance.now();
          if (!healthDeadlineTimer && performance.now() - missingSurfaceSince < 15000) {
            healthDeadlineTimer = setTimeout(() => {
              healthDeadlineTimer = 0;
              reportHealth();
            }, Math.max(0, 15000 - (performance.now() - missingSurfaceSince)));
          }
        }
        const stalled = !usable && performance.now() - missingSurfaceSince >= 15000;
        const state = unsupported ? 'unsupported' : failed || stalled ? 'degraded' : usable ? 'ready' : 'loading';
        const detail = unsupported
          ? (marketingShell
            ? 'Snapchat returned its app-download page. Tap Try again to open Snapchat sign-in.'
            : 'Snapchat rejected its web client in this version of WebKit.')
          : failed ? 'Snapchat could not finish loading. Try again to reconnect.'
          : stalled ? 'Snapchat is taking too long to load chat. Try again to reconnect.' : '';
        // React mutates the conversation on typing, receipt updates and layout
        // changes. Publish health only when it changes, without remounting UI.
        const reportKey = state + ':' + detail;
        if (lastHealthReport === reportKey) return;
        lastHealthReport = reportKey;
        window.__vigilBridge?.({ type: 'health', state, detail });
      };
      reconcile();
      setTimeout(reportHealth, 1500);
      setTimeout(reportHealth, 8000);
      setTimeout(reportHealth, 15000);
    })();
    """#

    private static let youtube = #"""
    (() => {
      if (window.__vigilYouTubeInstalled) return;
      if (!['youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(String(location.hostname || '').toLowerCase())) return;
      window.__vigilYouTubeInstalled = true;

      const style = document.createElement('style');
      style.id = 'vigil-youtube-style';
      style.textContent = `
        a[href^="/shorts"], a[href*="youtube.com/shorts"],
        ytm-reel-shelf-renderer, ytd-reel-shelf-renderer,
        ytm-reel-item-renderer, ytd-reel-video-renderer,
        ytm-shorts-lockup-view-model, ytm-shorts-lockup-view-model-v2,
        [is-shorts], ytd-rich-section-renderer:has(a[href*="/shorts"]),
        ytm-pivot-bar-item-renderer:has(a[href*="/shorts"]),
        ytd-guide-entry-renderer:has(a[href*="/shorts"]),
        ytm-rich-section-renderer:has(a[href*="/shorts"]) {
          display: none !important;
        }
        html:is([data-vigil-feature-explore="blocked"], [data-vigil-feature-explore="pending"]) a[href*="/feed/explore"],
        html:is([data-vigil-feature-explore="blocked"], [data-vigil-feature-explore="pending"]) a[href*="/feed/trending"],
        html:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"]) a[href*="/feed/recommended"],
        html:is([data-vigil-feature-suggested="blocked"], [data-vigil-feature-suggested="pending"]) a[href*="/results?search_query=shorts"],
        html:is([data-vigil-feature-suggested="blocked"], [data-vigil-feature-suggested="pending"]) ytm-related-item-section-renderer,
        html:is([data-vigil-feature-suggested="blocked"], [data-vigil-feature-suggested="pending"]) ytm-watch-next-secondary-results-renderer,
        html[data-vigil-youtube-watch="true"]:is([data-vigil-feature-suggested="blocked"], [data-vigil-feature-suggested="pending"]) ytm-item-section-renderer:has(ytm-video-with-context-renderer),
        html[data-vigil-youtube-watch="true"]:is([data-vigil-feature-suggested="blocked"], [data-vigil-feature-suggested="pending"]) :is(
          ytm-video-with-context-renderer, ytm-video-renderer, ytm-compact-video-renderer,
          ytm-rich-item-renderer, yt-lockup-view-model, ytm-lockup-view-model,
          ytm-shelf-renderer, ytm-horizontal-card-list-renderer, ytm-related-chip-cloud-renderer
        ),
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-promoted-sparkles-web-renderer,
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-companion-ad-renderer,
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-display-ad-renderer,
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-promoted-video-renderer,
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-ad-slot-renderer,
        html:is([data-vigil-feature-ads="blocked"], [data-vigil-feature-ads="pending"]) ytm-in-feed-ad-layout-renderer {
          display: none !important;
        }
        html:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"])[data-vigil-youtube-home="true"] ytm-rich-grid-renderer,
        html:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"])[data-vigil-youtube-home="true"] ytm-item-section-renderer,
        html:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"])[data-vigil-youtube-home="true"] ytm-two-column-browse-results-renderer,
        html[data-vigil-youtube-route-feature="home"]:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"]) ytm-browse,
        html[data-vigil-youtube-route-feature="home"]:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"]) main,
        html[data-vigil-youtube-route-feature="home"]:is([data-vigil-feature-home="blocked"], [data-vigil-feature-home="pending"]) [role="main"],
        html[data-vigil-youtube-route-feature="explore"][data-vigil-feature-explore="pending"] body,
        html[data-vigil-youtube-route-feature="suggested"][data-vigil-feature-suggested="pending"] body {
          visibility: hidden !important;
        }
        html[data-vigil-route-policy-blocked] body {
          visibility: hidden !important;
        }
        [data-vigil-hidden-feature], [data-vigil-shorts-hidden] {
          display: none !important;
        }
        a[href^="youtube:"], a[href^="vnd.youtube:"],
        ytm-open-app-button, ytm-app-upsell-dialog-renderer,
        ytm-app-promo-renderer, [data-vigil-native-app-prompt="true"] {
          display: none !important;
        }
      `;
      document.documentElement.appendChild(style);

      const routeFeature = (value) => {
        try {
          const url = new URL(value, location.href);
          if (!['youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(url.hostname.toLowerCase())) return '';
          const path = url.pathname.toLowerCase();
          if (path === '/shorts' || path.startsWith('/shorts/')) return 'shorts';
          if (path === '/feed/explore' || path.startsWith('/feed/explore/')
              || path === '/feed/trending' || path.startsWith('/feed/trending/')) return 'explore';
          if (path === '/feed/recommended' || path.startsWith('/feed/recommended/')) return 'home';
          if (path === '/results'
              && String(url.searchParams.get('search_query') || '').toLowerCase().includes('shorts')) return 'suggested';
          if (path === '/' || path === '') return 'home';
          return '';
        } catch (_) { return ''; }
      };
      const restrictedFeature = (value) => {
        const feature = routeFeature(value);
        if (feature === 'shorts') return feature;
        return feature
          && document.documentElement.getAttribute(`data-vigil-feature-${feature}`) === 'blocked'
          ? feature
          : '';
      };
      const syncRouteFeature = () => {
        const feature = routeFeature(location.href);
        if (feature) document.documentElement.dataset.vigilYoutubeRouteFeature = feature;
        else if (location.pathname === '/' || location.pathname === '') {
          document.documentElement.dataset.vigilYoutubeRouteFeature = 'home';
        }
        else delete document.documentElement.dataset.vigilYoutubeRouteFeature;
      };
      const blockRestrictedNavigation = (event) => {
        const link = event.target?.closest?.('a[href]');
        if (!link) return;
        const feature = restrictedFeature(link.href);
        if (!feature) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (window === window.top) {
          const label = feature === 'shorts' ? 'Shorts' : feature;
          window.__vigilBridge({
            type: 'health',
            state: 'degraded',
            detail: `YouTube ${label} is intentionally unavailable.`
          });
        }
      };
      document.addEventListener('click', blockRestrictedNavigation, true);

      let redirectedPolicyURL = '';
      let lastPolicyRouteURL = location.href;
      let routePolicyCheckScheduled = false;
      let routePolicyNotificationPending = false;
      const enforceRestrictedLocation = () => {
        syncRouteFeature();
        const feature = restrictedFeature(location.href);
        if (!feature) {
          redirectedPolicyURL = '';
          delete document.documentElement.dataset.vigilRoutePolicyBlocked;
          return false;
        }
        document.documentElement.dataset.vigilRoutePolicyBlocked = feature;
        const blockedURL = location.href;
        if (redirectedPolicyURL !== blockedURL) {
          redirectedPolicyURL = blockedURL;
          if (window === window.top) {
            const label = feature === 'shorts' ? 'Shorts' : feature;
            window.__vigilBridge({
              type: 'health',
              state: 'degraded',
              detail: `YouTube ${label} is intentionally unavailable.`
            });
          }
          try { location.replace('/feed/subscriptions'); } catch (_) {}
        }
        return true;
      };
      const processRoutePolicy = (notify = false) => {
        const currentURL = location.href;
        const changed = currentURL !== lastPolicyRouteURL;
        lastPolicyRouteURL = currentURL;
        if (enforceRestrictedLocation()) return;
        if (notify || changed) document.dispatchEvent(new Event('__vigilRouteChanged'));
      };
      const scheduleRoutePolicyCheck = (notify = false) => {
        routePolicyNotificationPending = routePolicyNotificationPending || notify;
        if (routePolicyCheckScheduled) return;
        routePolicyCheckScheduled = true;
        queueMicrotask(() => {
          routePolicyCheckScheduled = false;
          const shouldNotify = routePolicyNotificationPending;
          routePolicyNotificationPending = false;
          processRoutePolicy(shouldNotify);
        });
      };
      const serviceRouteEvent = () => {
        // Navigation-start events may fire before the router updates history,
        // while finish events normally fire afterward. Check both now and once
        // the current event turn settles.
        processRoutePolicy();
        scheduleRoutePolicyCheck();
      };
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          const result = original.apply(this, args);
          scheduleRoutePolicyCheck(true);
          return result;
        };
      }
      for (const name of [
        'yt-navigate-start', 'yt-navigate-finish', 'yt-navigate-cache',
        'yt-navigate-redirect', 'yt-page-data-updated',
        'state-navigatestart', 'state-navigateend', 'state-navigatecomplete'
      ]) {
        // Window capture sees events targeted at either window or document.
        addEventListener(name, serviceRouteEvent, true);
      }
      addEventListener('popstate', serviceRouteEvent, true);
      addEventListener('hashchange', serviceRouteEvent, true);
      addEventListener('pageshow', serviceRouteEvent, true);
      window.navigation?.addEventListener?.('navigate', () => scheduleRoutePolicyCheck());
      const routePolicyWatchdog = setInterval(() => {
        if (location.href !== lastPolicyRouteURL) scheduleRoutePolicyCheck(true);
      }, 500);
      document.addEventListener('__vigilPolicyFeaturesChanged', () => processRoutePolicy());
      processRoutePolicy();

      // Subframes need the same cached-History/deep-route enforcement, but they
      // must not report page health or install main-document player controls.
      if (window !== window.top) return;

      let attachedVideo = null;
      let attachedVideoKey = '';
      let attachedVideoCleanup = null;
      let lastSavedAt = 0;
      let nextPlaybackVideoID = 1;
      const playbackVideoIDs = new WeakMap();
      const videoKey = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          const queryKey = String(url.searchParams.get('v') || '').trim();
          if (/^[A-Za-z0-9_-]{1,128}$/.test(queryKey)) return queryKey;
          const routeMatch = url.pathname.match(/^\/(?:live|embed)\/([^/?#]+)/i);
          const routeKey = routeMatch ? decodeURIComponent(routeMatch[1]) : '';
          return /^[A-Za-z0-9_-]{1,128}$/.test(routeKey) ? routeKey : '';
        } catch (_) { return ''; }
      };
      const explicitStartOffset = () => {
        try {
          const url = new URL(location.href);
          const key = ['t', 'start', 'time_continue'].find((name) => url.searchParams.has(name));
          if (!key) return null;
          const value = String(url.searchParams.get(key) || '').trim().toLowerCase();
          if (/^\d+(?:\.\d+)?$/.test(value)) return Number(value);
          const match = value.match(/^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$/);
          if (!match) return 0;
          return Number(match[1] || 0) * 3600 + Number(match[2] || 0) * 60 + Number(match[3] || 0);
        } catch (_) { return null; }
      };
      const visibleElement = (element) => {
        if (!(element instanceof Element) || !element.isConnected) return false;
        const rect = element.getBoundingClientRect();
        if (rect.width <= 1 || rect.height <= 1) return false;
        let current = element;
        let depth = 0;
        let cumulativeOpacity = 1;
        while (current && depth < 32) {
          if (current.hidden || current.getAttribute('aria-hidden') === 'true') return false;
          const style = getComputedStyle(current);
          if (style.display === 'none' || style.visibility === 'hidden'
              || style.visibility === 'collapse' || style.contentVisibility === 'hidden') return false;
          const opacity = Number.parseFloat(style.opacity || '1');
          cumulativeOpacity *= Number.isFinite(opacity) ? opacity : 1;
          if (cumulativeOpacity <= 0.01) return false;
          const root = current.getRootNode?.();
          current = current.parentElement
            || (root instanceof ShadowRoot && root.host instanceof Element ? root.host : null);
          depth += 1;
        }
        // Extremely deep or cyclic component trees are not credible health
        // evidence; keep the recovery overlay available instead of guessing.
        return !current;
      };
      const mainVideo = () => {
        const candidates = [...document.querySelectorAll('video')].filter((video) => {
          const rect = video.getBoundingClientRect();
          return visibleElement(video) && rect.width >= 120 && rect.height >= 68
            && rect.bottom > 0 && rect.top < innerHeight;
        });
        return candidates.sort((left, right) => {
          const score = (video) => {
            const rect = video.getBoundingClientRect();
            const playerBonus = video.closest(
              'ytm-player, ytd-player, #player-container-id, #player, '
              + '.html5-video-player, ytm-watch, ytd-watch-flexy, [page-subtype="watch"]'
            ) ? 10_000_000 : 0;
            return playerBonus + Math.min(rect.width, innerWidth) * Math.min(rect.height, innerHeight);
          };
          return score(right) - score(left);
        })[0] || null;
      };
      const videoHasActiveAd = (video) => Boolean(
        video?.closest('.ad-showing, .ad-interrupting')
      );
      const savePlayback = (force = false) => {
        const video = attachedVideo;
        const key = attachedVideoKey;
        if (!video || !key || !Number.isFinite(video.currentTime) || video.currentTime < 0.5) return;
        if (videoHasActiveAd(video)) return;
        if (video.dataset.vigilMediaVerdict !== 'safe'
            || document.documentElement.dataset.vigilPageVerdict !== 'safe') return;
        const now = Date.now();
        if (!force && now - lastSavedAt < 4000) return;
        lastSavedAt = now;
        window.__vigilBridge({
          type: 'playback',
          service: 'youtube',
          key,
          position: video.currentTime
        });
      };

      const attachPlayback = () => {
        const video = mainVideo();
        const key = videoKey();
        if (!video || !key) {
          savePlayback(true);
          attachedVideoCleanup?.();
          attachedVideoCleanup = null;
          attachedVideo = null;
          attachedVideoKey = '';
          return;
        }
        if (attachedVideo === video && attachedVideoKey === key) return;
        savePlayback(true);
        attachedVideoCleanup?.();
        attachedVideo = video;
        attachedVideoKey = key;
        lastSavedAt = 0;
        if (!playbackVideoIDs.has(video)) playbackVideoIDs.set(video, nextPlaybackVideoID++);
        const timeupdate = () => savePlayback(false);
        const pause = () => savePlayback(true);
        const ended = () => savePlayback(true);
        video.addEventListener('timeupdate', timeupdate);
        video.addEventListener('pause', pause);
        video.addEventListener('ended', ended);
        attachedVideoCleanup = () => {
          video.removeEventListener('timeupdate', timeupdate);
          video.removeEventListener('pause', pause);
          video.removeEventListener('ended', ended);
        };
        if (explicitStartOffset() === null) {
          window.__vigilBridge({
            type: 'playbackRequest',
            service: 'youtube',
            key,
            binding: `${key}:${playbackVideoIDs.get(video)}`
          });
        }
      };

      window.__vigilRestorePlayback = (key, position) => {
        const restore = () => {
          const video = mainVideo();
          if (!video || videoKey() !== key || explicitStartOffset() !== null
              || !Number.isFinite(position) || position < 2 || videoHasActiveAd(video)) return;
          const apply = () => {
            if (videoHasActiveAd(video)) return;
            // Preserve a position already selected by YouTube's signed-in
            // session rather than racing it with the local fallback.
            if (video.currentTime > 3) return;
            if (!Number.isFinite(video.duration) || position < video.duration - 2) video.currentTime = position;
          };
          if (video.readyState >= 1) apply();
          else video.addEventListener('loadedmetadata', apply, { once: true });
        };
        restore();
        setTimeout(restore, 500);
        setTimeout(restore, 1500);
      };
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden') savePlayback(true);
      });
      addEventListener('pagehide', () => savePlayback(true));

      const healthContentSelector = [
        'video', 'ytm-player', 'ytm-rich-item-renderer', 'ytm-video-with-context-renderer',
        'ytm-compact-video-renderer', 'ytm-playlist-video-renderer', 'ytm-channel-renderer',
        'ytm-item-section-renderer', 'ytm-single-column-watch-next-results-renderer',
        'yt-page-header-renderer', 'yt-page-header-view-model', 'ytm-c4-tabbed-header-renderer',
        'yt-lockup-view-model', 'ytd-rich-item-renderer', 'ytd-channel-video-player-renderer'
      ].join(', ');
      const youtubeTopbarSelector = 'ytm-header, ytm-mobile-topbar-renderer, ytm-masthead';
      const youtubeNavigationSelector =
        'ytm-pivot-bar-renderer, ytm-pivot-bar-item-renderer';
      const youtubeWatchSelector =
        'ytm-watch, ytd-watch-flexy, [page-subtype="watch"]';
      const youtubePlayerSelector =
        'ytm-player, ytd-player, #player-container-id, #player';
      // Mobile YouTube can render its controls in the player independently
      // of the watch container and the video awaiting a safety verdict.
      const youtubePlayerControlsSelector =
        '.html5-video-player .ytp-chrome-bottom, .html5-video-player .ytp-large-play-button, '
        + 'ytm-player-control-overlay-renderer';
      // Mobile YouTube can hide the watch shell from accessibility while the
      // comments sheet owns focus. The rendered panel is usable on its own.
      const youtubeWatchPanelSelector =
        'body[engagement-panel-open] ytm-engagement-panel-section-list-renderer';
      const healthVisibilitySelector = `${healthContentSelector}, `
        + `${youtubeTopbarSelector}, ${youtubeNavigationSelector}, `
        + `${youtubeWatchSelector}, ${youtubePlayerSelector}, ${youtubePlayerControlsSelector}, ${youtubeWatchPanelSelector}, `
        + '#vigil-youtube-finished, a[href*="accounts.google.com"], a[href*="ServiceLogin"], a[href*="/signin"]';
      const firstVisibleYouTubeElement = (selector, maximum = 96) => {
        let inspected = 0;
        for (const element of document.querySelectorAll(selector)) {
          inspected += 1;
          if (visibleElement(element)) return element;
          if (inspected >= maximum) break;
        }
        return null;
      };
      // A completed daily allowance intentionally replaces YouTube's feed.
      // It is a usable Vigil surface, not a failed YouTube page load.
      const savedVideosSurface = () =>
        document.documentElement.hasAttribute('data-vigil-saves-finished')
          && firstVisibleYouTubeElement('#vigil-youtube-finished', 1);
      const blockingModalVisible = () => [...document.querySelectorAll(
        'ytm-dialog[open], ytm-dialog[opened], tp-yt-paper-dialog[open], tp-yt-paper-dialog[opened], '
        + 'ytm-bottom-sheet-renderer, [role="dialog"]:not([aria-hidden="true"])'
      )].some(visibleElement);
      const youtubeRoute = () => {
        const path = location.pathname.toLowerCase();
        if (path === '/' || path === '') return 'home';
        if (path === '/feed/subscriptions' || path.startsWith('/feed/subscriptions/')) return 'subscriptions';
        if (path === '/results' || path.startsWith('/results/')) return 'search';
        if (path === '/watch' || path.startsWith('/watch/')
            || path.startsWith('/live/') || path.startsWith('/embed/')) return 'watch';
        if (path.startsWith('/feed/you') || path.startsWith('/feed/library')
            || path.startsWith('/feed/history') || path.startsWith('/playlist')) return 'library';
        return 'other';
      };
      let lastSurfaceState = '';
      const reportSurface = () => {
        const route = youtubeRoute();
        const blocksRefresh = route === 'watch' || Boolean(document.fullscreenElement) || blockingModalVisible() || Boolean(savedVideosSurface());
        const refreshEligible = !blocksRefresh && (route === 'home' || route === 'subscriptions');
        document.documentElement.dataset.vigilYoutubeHome = String(route === 'home');
        document.documentElement.dataset.vigilYoutubeWatch = String(route === 'watch');
        const state = JSON.stringify({ route, refreshEligible, blocksRefresh });
        if (state === lastSurfaceState) return;
        lastSurfaceState = state;
        window.__vigilBridge({
          type: 'surface',
          service: 'youtube',
          route,
          refreshEligible,
          blocksRefresh
        });
      };

      let lastHealthState = '';
      let healthTimer = 0;
      let healthRouteKey = '';
      let blankStartedAt = 0;
      const healthTextSignalPattern =
        /disallowed_useragent|this browser or app may not be secure|couldn.t sign you in/;
      const publishHealth = (state, detail = '') => {
        const next = `${state}:${detail}`;
        if (next === lastHealthState) return;
        lastHealthState = next;
        window.__vigilBridge({ type: 'health', state, detail });
      };
      const reportHealth = () => {
        healthTimer = 0;
        const route = youtubeRoute();
        const routeKey = `${route}:${location.pathname}:${location.search}`;
        const now = Date.now();
        if (routeKey !== healthRouteKey) {
          healthRouteKey = routeKey;
          blankStartedAt = now;
        }
        if (route === 'watch' && firstVisibleYouTubeElement(youtubeWatchPanelSelector)) {
          blankStartedAt = 0;
          publishHealth('ready');
          return;
        }
        const content = route === 'watch'
          ? mainVideo()
            || firstVisibleYouTubeElement(youtubePlayerSelector)
            || firstVisibleYouTubeElement(youtubeWatchSelector)
            || firstVisibleYouTubeElement(youtubePlayerControlsSelector)
          : firstVisibleYouTubeElement(healthContentSelector);
        const usableEmptyBrowseShell = (
          route === 'subscriptions'
            || (route === 'home'
              && document.documentElement.getAttribute('data-vigil-feature-home') === 'available')
        )
          && firstVisibleYouTubeElement(youtubeTopbarSelector, 32)
          && firstVisibleYouTubeElement(youtubeNavigationSelector, 48);
        const signIn = firstVisibleYouTubeElement(
          'a[href*="accounts.google.com"], a[href*="ServiceLogin"], a[href*="/signin"]',
          24
        );
        if (content || savedVideosSurface()) {
          blankStartedAt = 0;
          publishHealth('ready', '');
          return;
        }
        const text = String(document.body?.innerText || '').toLowerCase();
        if (healthTextSignalPattern.test(text)) {
          blankStartedAt = 0;
          publishHealth(
            'unsupported',
            'Google rejected embedded WebKit sign-in. This authentication path is unavailable in the YouTube companion.'
          );
          return;
        }
        if (signIn) {
          blankStartedAt = 0;
          publishHealth(
            'degraded',
            'YouTube is signed out. Google may reject embedded WebKit sign-in for this companion.'
          );
          return;
        }
        if (usableEmptyBrowseShell) {
          blankStartedAt = 0;
          publishHealth('ready', '');
          return;
        }
        if (!blankStartedAt) blankStartedAt = now;
        const graceMilliseconds = route === 'watch' ? 6000 : 4500;
        const remaining = graceMilliseconds - (now - blankStartedAt);
        if (remaining > 0) {
          scheduleHealth(Math.min(remaining + 20, 1200));
          return;
        }
        publishHealth(
          'degraded',
          `YouTube has not loaded a usable ${route} surface yet.`
        );
      };
      const scheduleHealth = (delay = 350, restart = false) => {
        if (healthTimer && !restart) return;
        if (healthTimer) clearTimeout(healthTimer);
        healthTimer = setTimeout(reportHealth, delay);
      };

      const elementsWithin = (root, selector) => {
        if (root === document) return [...document.querySelectorAll(selector)];
        if (!(root instanceof Element)) return [];
        return [...(root.matches(selector) ? [root] : []), ...root.querySelectorAll(selector)];
      };
      const reconcile = (requestedRoot = document) => {
        const root = requestedRoot instanceof Element
          ? requestedRoot.closest(
            '[data-vigil-hidden-feature], [data-vigil-shorts-hidden], [data-vigil-native-app-prompt]'
          ) || requestedRoot
          : requestedRoot;
        elementsWithin(
          root,
          '[data-vigil-hidden-feature], [data-vigil-shorts-hidden], [data-vigil-native-app-prompt]'
        )
          .forEach((node) => {
            node.removeAttribute('data-vigil-hidden-feature');
            node.removeAttribute('data-vigil-shorts-hidden');
            node.removeAttribute('data-vigil-native-app-prompt');
          });
        elementsWithin(
          root,
          'a[href^="/shorts"], a[href*="youtube.com/shorts"], ytm-reel-shelf-renderer, '
          + 'ytd-reel-shelf-renderer, ytm-reel-item-renderer, ytd-reel-video-renderer, '
          + 'ytm-shorts-lockup-view-model, ytm-shorts-lockup-view-model-v2, [is-shorts]'
        ).forEach((node) => {
          const container = node.closest(
            'ytm-pivot-bar-item-renderer, ytm-pivot-bar-item, ytd-guide-entry-renderer, [role="tab"]'
          ) || node;
          container.dataset.vigilShortsHidden = 'true';
        });
        elementsWithin(root, 'ytm-pivot-bar-item-renderer, ytm-pivot-bar-item, [role="tab"]').forEach((node) => {
          const label = String(node.textContent || node.getAttribute('aria-label') || '').trim().toLowerCase();
          if (label === 'shorts' || label.startsWith('shorts ')) node.dataset.vigilShortsHidden = 'true';
        });
        if (document.documentElement.getAttribute('data-vigil-feature-explore') !== 'available') {
          elementsWithin(root, 'a[href*="/feed/explore"], a[href*="/feed/trending"]').forEach((node) => {
            const container = node.closest(
              'ytm-pivot-bar-item-renderer, ytm-pivot-bar-item, ytd-guide-entry-renderer, [role="tab"]'
            ) || node;
            container.dataset.vigilHiddenFeature = 'explore';
          });
        }
        if (document.documentElement.getAttribute('data-vigil-feature-ads') !== 'available') {
          elementsWithin(
            root,
            'ytm-promoted-sparkles-web-renderer, ytm-companion-ad-renderer, ytm-display-ad-renderer, '
            + 'ytm-promoted-video-renderer, ytm-ad-slot-renderer, ytm-in-feed-ad-layout-renderer'
          ).forEach((node) => { node.dataset.vigilHiddenFeature = 'ads'; });
        }
        elementsWithin(root, 'button, [role="button"]').forEach((node) => {
          const label = String(node.textContent || node.getAttribute('aria-label') || '').trim().toLowerCase();
          if (label === 'open youtube app' || label === 'switch to the app' || label === 'get the youtube app') {
            const container = node.closest(
              'ytm-app-upsell-dialog-renderer, ytm-app-promo-renderer, ytm-mealbar-promo-renderer'
            ) || node;
            container.dataset.vigilNativeAppPrompt = 'true';
          }
        });
      };
      let reconcileScheduled = false;
      let fullReconcileRequested = false;
      const reconcileRoots = new Set();
      const scheduleReconcile = (root = null, full = false) => {
        if (full) fullReconcileRequested = true;
        if (root instanceof Element) reconcileRoots.add(root);
        if (reconcileScheduled) return;
        reconcileScheduled = true;
        requestAnimationFrame(() => {
          reconcileScheduled = false;
          if (fullReconcileRequested || !reconcileRoots.size) {
            reconcile(document);
          } else {
            [...reconcileRoots].forEach((candidate) => reconcile(candidate));
          }
          fullReconcileRequested = false;
          reconcileRoots.clear();
          attachPlayback();
          reportSurface();
        });
      };
      const observeYouTube = (records) => {
        // A service router can retain the native History method before this
        // adapter installs. URL comparison in the existing bounded observer is
        // the prompt fallback when that cached method bypasses our wrapper.
        if (location.href !== lastPolicyRouteURL) scheduleRoutePolicyCheck();
        let healthRelevant = false;
        let removalObserved = false;
        records.forEach((record) => {
          if (record.type === 'characterData'
              && record.target.parentElement?.closest?.('[data-vigil-instagram-reels-card="true"]')) {
            scheduleReelSurfaceNormalization();
          }
          if (record.type === 'attributes') {
            if (record.attributeName === 'engagement-panel-open') {
              healthRelevant = true;
              return;
            }
            // Safety replies can reveal a player after the blank-page grace
            // period. Recheck health without rescanning its controls for every
            // owned verdict change.
            if (!record.attributeName?.startsWith('data-vigil-')) scheduleReconcile(record.target);
            if (record.target.matches?.(healthVisibilitySelector)
                || record.target.closest?.(healthVisibilitySelector)
                || record.target.querySelector?.(healthVisibilitySelector)) healthRelevant = true;
          }
          record.addedNodes?.forEach((node) => {
            if (node instanceof Element) {
              scheduleReconcile(node);
              if (node.matches(healthVisibilitySelector)
                  || node.querySelector(healthVisibilitySelector)
                  || healthTextSignalPattern.test(
                    String(node.textContent || '').slice(0, 1024).toLowerCase()
                  )) healthRelevant = true;
            } else if (node.parentElement) {
              scheduleReconcile(node.parentElement);
              if (node.parentElement.closest(healthVisibilitySelector)
                  || healthTextSignalPattern.test(
                    String(node.nodeValue || '').slice(0, 1024).toLowerCase()
                  )) healthRelevant = true;
            }
          });
          if (record.removedNodes?.length) {
            healthRelevant = true;
            removalObserved = true;
          }
        });
        if (removalObserved) requestAnimationFrame(() => {
          attachPlayback();
          reportSurface();
        });
        if (healthRelevant) scheduleHealth(450);
      };
      reconcile(document);
      attachPlayback();
      reportSurface();
      new MutationObserver(observeYouTube).observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['href', 'aria-label', 'aria-hidden', 'open', 'hidden', 'class', 'style',
          'engagement-panel-open',
          'data-vigil-media-verdict', 'data-vigil-page-verdict',
          'data-vigil-content-subtree-pending', 'data-vigil-visual-effect-pending']
      });
      document.addEventListener('__vigilPolicyFeaturesChanged', () => {
        scheduleReconcile(null, true);
        scheduleHealth(0, true);
      });
      const routeChanged = () => {
        scheduleReconcile(null, true);
        scheduleHealth(300, true);
        setTimeout(() => scheduleHealth(0, true), 2500);
      };
      document.addEventListener('__vigilRouteChanged', routeChanged);
      document.addEventListener('__vigilPageVerdictChanged', (event) => {
        if (event.detail?.verdict !== 'safe') return;
        requestAnimationFrame(() => {
          attachPlayback();
          scheduleHealth(0, true);
        });
      });
      document.addEventListener('fullscreenchange', reportSurface);
      for (const name of ['loadedmetadata', 'loadeddata', 'canplay', 'playing', 'error', 'emptied']) {
        document.addEventListener(name, (event) => {
          if (!(event.target instanceof HTMLVideoElement)) return;
          attachPlayback();
          scheduleHealth(0, true);
        }, true);
      }
      scheduleHealth(750);
      setTimeout(() => scheduleHealth(0, true), 7000);
    })();
    """#

    private static let instagramStable = #"""
    (() => {
      if (window.__vigilInstagramInstalled) return;
      if (!['instagram.com', 'www.instagram.com'].includes(
        String(location.hostname || '').toLowerCase()
      )) return;
      window.__vigilInstagramInstalled = true;

      if (!document.getElementById('vigil-instagram-stable-start-style')) {
        const style = document.createElement('style');
        style.id = 'vigil-instagram-stable-start-style';
        style.textContent = `
          html :is(
            a[href="/reels/"], a[href="/reels"], [aria-label="Reels" i]
          ),
          html
            :is(nav, [role="navigation"]) :is(li, div):has(> :is(a[href="/reels/"], a[href="/reels"])),
          html
            div[data-visualcompletion="ignore-dynamic"] > div:has(> span > div > :is(a[href="/reels/"], a[href="/reels"])),
          html:not([data-vigil-feature-shopping="available"]) :is(
            a[href^="/shop"], a[href^="/shopping"], a[href^="/live"]
          ),
          html[data-vigil-instagram-account-search="true"] :is(main, [role="main"]) :is(
            a[href^="/p/"], a[href^="/reel/"],
            a[href^="/reels/"]:not([href="/reels/"]),
            a[href^="/explore/tags/"], a[href^="/explore/locations/"],
            a[href^="/audio/"], a[href^="/music/"], a[href^="/effects/"]
          ),
          [data-vigil-hidden-feature],
          [data-vigil-instagram-retained-home="true"],
          [data-vigil-instagram-search-discovery="true"],
          a:is([href^="https://www.threads.net/"], [href^="https://www.threads.com/"],
            [href^="https://threads.net/"], [href^="https://threads.com/"], [href^="barcelona:"]),
          [data-vigil-instagram-promotion="true"],
          [data-vigil-native-app-prompt="true"],
          a[href^="instagram:"] {
            display: none !important;
          }
          html[data-vigil-route-policy-blocked] body {
            visibility: hidden !important;
          }
          html[data-vigil-instagram-home-filter="true"] :is(article, [role="article"]):not(
            nav *, [role="navigation"] *, [role="dialog"] *, [aria-modal="true"] *
          ):not(
            [data-vigil-instagram-home-relationship="friend"]
          ):not([data-vigil-instagram-home-relationship="self"]):not(
            [data-vigil-instagram-home-relationship="refreshing"]
          ),
          [data-vigil-instagram-home-relationship]:not(
            [data-vigil-instagram-home-relationship="friend"]
          ):not([data-vigil-instagram-home-relationship="self"]):not(
            [data-vigil-instagram-home-relationship="refreshing"]
          ) {
            display: none !important;
          }
          [data-vigil-instagram-home-relationship="refreshing"] {
            visibility: hidden !important;
            pointer-events: none !important;
          }
          html[data-vigil-instagram-home-filter="true"] a[href^="/stories/"]:not(
            [data-vigil-instagram-story-relationship="friend"]
          ):not(
            [data-vigil-instagram-story-relationship="self"]
          ) {
            visibility: hidden !important;
          }
          html[data-vigil-instagram-home-filter="true"] :is(main, [role="main"])
            :is(ul, [role="list"], [aria-label="Stories" i], [data-vigil-instagram-story-rail], div:has(> [role="button"] ~ [role="button"]))
            :is(button, [role="button"]):has(img[alt*="profile picture" i]):not(
              article *, nav *, [role="navigation"] *
            ):not([aria-label="Profile" i]):not([aria-label="Your profile" i]):not(
              [data-vigil-instagram-profile-control="true"]
            ):not([aria-label="Your story" i]):not([aria-label="Add to your story" i]):not(
              [data-vigil-instagram-story-relationship="friend"]
            ):not([data-vigil-instagram-story-relationship="self"]) {
            visibility: hidden !important;
          }
          [data-vigil-instagram-story-probing="true"] [data-vigil-instagram-story-relationship]:not(
            [data-vigil-instagram-story-relationship="self"], [data-vigil-instagram-story-relationship="friend"]
          ),
          [data-vigil-instagram-story-probing="true"] [data-vigil-instagram-story-relationship]:not(
            [data-vigil-instagram-story-relationship="self"], [data-vigil-instagram-story-relationship="friend"]
          ) * {
            visibility: hidden !important;
            pointer-events: none !important;
          }
          [data-vigil-instagram-story-relationship="pending"]:not([data-vigil-instagram-story-probing="true"] *) {
            display: none !important;
          }
          [data-vigil-instagram-story-relationship="refreshing"],
          [data-vigil-instagram-story-relationship="refreshing"] * {
            visibility: hidden !important;
            pointer-events: none !important;
          }
          [data-vigil-instagram-feed-region="closed"] {
            display: none !important;
            content-visibility: hidden !important;
          }
          [data-vigil-instagram-feed-layout="true"] {
            height: auto !important;
            min-height: 0 !important;
            flex-basis: auto !important;
          }
          [data-vigil-instagram-feed-gap="true"] {
            height: 0 !important;
            min-height: 0 !important;
            max-height: 0 !important;
            margin-block: 0 !important;
            padding-block: 0 !important;
            overflow: hidden !important;
          }
          [data-vigil-instagram-feed-layout="true"][data-vigil-instagram-feed-region="refreshing"] {
            height: var(--vigil-instagram-feed-height, auto) !important;
            min-height: var(--vigil-instagram-feed-height, 0px) !important;
          }
          [data-vigil-instagram-feed-region="refreshing"],
          [data-vigil-instagram-feed-region="refreshing"] * {
            visibility: hidden !important;
            pointer-events: none !important;
          }
          [data-vigil-instagram-story-relationship="other"]:not([data-vigil-instagram-story-probing="true"] *) {
            display: none !important;
          }
          html[data-vigil-instagram-story-gate="pending"] body {
            visibility: hidden !important;
            opacity: 0 !important;
          }
          html[data-vigil-instagram-story-surface] :is(img, video, canvas, [style*="background-image"]):not([data-vigil-instagram-story-media="allowed"]) {
            visibility: hidden !important;
            opacity: 0 !important;
          }
          [data-vigil-instagram-story-panel="pending"],
          [data-vigil-instagram-story-panel="pending"] * {
            visibility: hidden !important;
            pointer-events: none !important;
          }
          [data-vigil-instagram-story-relationship="unavailable"]:not([data-vigil-instagram-story-probing="true"] *) {
            display: none !important;
          }
          [data-vigil-instagram-story-rail="true"] {
            padding-block: 4px !important;
            overscroll-behavior-x: none !important;
            scroll-behavior: auto !important;
            scroll-snap-type: none !important;
            overflow-x: auto !important;
            overflow-anchor: none !important;
          }
          [data-vigil-instagram-story-track="true"]:not([data-vigil-instagram-story-probing="true"], [data-vigil-instagram-story-probing="true"] *) {
            display: flex !important;
            flex-flow: row nowrap !important;
            justify-content: flex-start !important;
            gap: 0 !important;
            position: relative !important;
            inset: auto !important;
            transform: none !important;
            translate: none !important;
            margin: 0 !important;
            padding: 0 !important;
            transition: none !important;
          }
          [data-vigil-instagram-story-track="true"]:not([data-vigil-instagram-story-rail="true"], [data-vigil-instagram-story-probing="true"] *),
          [data-vigil-instagram-story-carrier="true"]:not([data-vigil-instagram-story-probing="true"] *) {
            width: max-content !important;
            min-width: 0 !important;
            max-width: none !important;
            transform: none !important;
            translate: none !important;
          }
          [data-vigil-instagram-story-track="true"] > :not([data-vigil-instagram-story-slot], [data-vigil-instagram-story-probing="true"] *) {
            display: none !important;
          }
          [data-vigil-instagram-story-slot]:not([data-vigil-instagram-story-probing="true"] *) {
            overflow: visible !important;
            position: relative !important;
            inset: auto !important;
            transform: none !important;
            translate: none !important;
            margin: 0 !important;
            flex: 0 0 auto !important;
            order: 0 !important;
            transition: none !important;
          }
          [data-vigil-instagram-story-slot]:is(
            [data-vigil-instagram-story-relationship="self"],
            :has([data-vigil-instagram-story-relationship="self"]),
            :has([data-vigil-instagram-profile-control="true"]),
            :has([aria-label="Your profile" i])
          ) { order: -1 !important; }
          [data-vigil-instagram-story-slot]:not([data-vigil-instagram-story-slot="visible"], [data-vigil-instagram-story-probing="true"] *) {
            display: none !important;
          }
          [data-vigil-instagram-story-slot] img { max-width: 100% !important; }
          html[data-vigil-instagram-home-filter="true"] main [role="progressbar"] {
            display: none !important;
          }
          @media (prefers-color-scheme: dark) {
            html a[href="/"] svg[aria-label="Instagram" i],
            html a[href="/"] svg[aria-label="Instagram" i] * {
              color: #f5f5f5 !important;
              fill: #f5f5f5 !important;
            }
          }
          @media (prefers-color-scheme: light) {
            html a[href="/"] svg[aria-label="Instagram" i],
            html a[href="/"] svg[aria-label="Instagram" i] * {
              color: #050505 !important;
              fill: #050505 !important;
            }
          }
          html[data-vigil-instagram-home-filter="true"] :is(main, [role="main"]):has(
            [data-vigil-instagram-story-rail="true"]
          ) {
            justify-content: flex-start !important;
          }
          video {
            max-width: 100% !important;
            object-fit: contain !important;
            object-position: center center !important;
            background-color: #000 !important;
          }
        `;
        document.documentElement.appendChild(style);
      }

      const featureForURL = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return '';
          const path = url.pathname.toLowerCase();
          if ((path === '/reels' || path.startsWith('/reels/'))
              && !/^\/reels\/[A-Za-z0-9_-]+\/?$/i.test(url.pathname)) return 'reels';
          if (path === '/explore/people/suggested'
              || path.startsWith('/explore/people/suggested/')) return 'suggested';
          if (/^\/(shop|shopping|live)(\/|$)/.test(path)) return 'shopping';
          return '';
        } catch (_) { return ''; }
      };
      const isAccountSearchRoute = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return false;
          const path = url.pathname.toLowerCase().replace(/\/+$/, '') || '/';
          return path === '/explore' || path === '/explore/search' || path.startsWith('/explore/search/');
        } catch (_) { return false; }
      };
      const isSingularReelRoute = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return false;
          const path = url.pathname.toLowerCase();
          return /^\/(?:[a-z0-9._]+\/)?reels?\/[A-Za-z0-9_-]+\/?$/i.test(url.pathname);
        } catch (_) { return false; }
      };
      const isReelsDestinationRoute = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return false;
          const path = url.pathname.toLowerCase();
          return (path === '/reels' || path.startsWith('/reels/'))
            && !/^\/reels\/[A-Za-z0-9_-]+\/?$/i.test(url.pathname);
        } catch (_) { return false; }
      };
      const isDiscoverySearchRoute = (value = location.href) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return false;
          const path = url.pathname.toLowerCase();
          return path.startsWith('/explore/tags/')
            || path.startsWith('/explore/locations/')
            || path.startsWith('/audio/')
            || path.startsWith('/music/')
            || path.startsWith('/effects/');
        } catch (_) { return false; }
      };
      const featureState = (feature) => feature
        ? document.documentElement.getAttribute(`data-vigil-feature-${feature}`) || 'pending'
        : 'available';
      const restrictedFeature = (value) => {
        const feature = featureForURL(value);
        if (feature === 'suggested'
            && featureState('explore') !== 'available') return 'explore';
        return feature && featureState(feature) !== 'available' ? feature : '';
      };
      const publishUnavailable = (feature) => {
        if (!feature || window !== window.top) return;
        window.__vigilBridge?.({
          type: 'health',
          state: 'degraded',
          detail: `That Instagram ${feature} surface is intentionally unavailable.`
        });
      };

      const instagramRoute = () => {
        const path = location.pathname.toLowerCase();
        if (path === '/' || path === '') return 'feed';
        if (path === '/stories' || path.startsWith('/stories/')) return 'story';
        if (path === '/reel' || path.startsWith('/reel/')
            || path === '/reels' || path.startsWith('/reels/')) return 'reels';
        if (path === '/direct/inbox' || path === '/direct/inbox/') return 'directInbox';
        if (path.startsWith('/direct/t/')) return 'directThread';
        if (path === '/accounts/login' || path.startsWith('/accounts/login/')) return 'login';
        if (path === '/challenge' || path.startsWith('/challenge/')
            || path.includes('/challenge/')) return 'challenge';
        if (path === '/p' || path.startsWith('/p/')) return 'post';
        if (path === '/explore' || path.startsWith('/explore/')) return 'search';
        const pieces = path.split('/').filter(Boolean);
        return pieces.length === 1 ? 'profile' : 'other';
      };
      let lastSurface = '';
      const reportSurface = () => {
        if (window !== window.top) return;
        const route = instagramRoute();
        const payload = `${route}:${location.pathname}:${location.search}`;
        if (payload === lastSurface) return;
        lastSurface = payload;
        window.__vigilBridge?.({
          type: 'surface',
          service: 'instagram',
          route,
          directThreadPath: route === 'directThread' ? location.pathname : null,
          refreshEligible: route === 'feed',
          blocksRefresh: route !== 'feed',
          fullBleedTop: false
        });
      };

      const visibleInstagramElement = (element) => {
        if (!(element instanceof Element) || !element.isConnected) return false;
        const style = getComputedStyle(element);
        return style.display !== 'none' && style.visibility !== 'hidden'
          && element.getClientRects().length > 0;
      };
      const normalizedInstagramLabel = (element) => String(
        element?.getAttribute?.('aria-label') || element?.textContent || ''
      ).replace(/\s+/g, ' ').trim().toLowerCase();
      const commentComposerSelector = [
        'textarea[placeholder*="comment" i]',
        'input[placeholder*="comment" i]',
        '[contenteditable="true"][aria-placeholder*="comment" i]',
        '[contenteditable="true"][data-placeholder*="comment" i]',
        '[aria-label*="add a comment" i]'
      ].join(', ');
      const commentDetailSelector = [
        '[data-testid*="comment" i]',
        '[aria-label="Comments" i]',
        '[aria-label^="Comment by" i]',
        '[aria-label^="Reply to" i]'
      ].join(', ');
      const largeVisibleMediaIn = (root) => {
        const viewportWidth = Math.max(1, window.visualViewport?.width || innerWidth || 1);
        const viewportHeight = Math.max(1, window.visualViewport?.height || innerHeight || 1);
        let inspected = 0;
        for (const media of root.querySelectorAll('video, img')) {
          inspected += 1;
          if (visibleInstagramElement(media)) {
            const rect = media.getBoundingClientRect();
            if (rect.width >= Math.min(220, viewportWidth * 0.55)
                && rect.height >= Math.min(280, viewportHeight * 0.34)) return media;
          }
          if (inspected >= 24) break;
        }
        return null;
      };
      const commentHeadingIn = (root, allowPlainHeading) => {
        let inspected = 0;
        for (const heading of root.querySelectorAll('h1, h2, h3, [role="heading"]')) {
          inspected += 1;
          if (visibleInstagramElement(heading) && normalizedInstagramLabel(heading) === 'comments') return heading;
          if (inspected >= 12) break;
        }
        // Mobile variants use ordinary spans/divs for the sheet title. A
        // Comments action button or caption alone is never a panel heading.
        if (!allowPlainHeading) return null;
        inspected = 0;
        for (const heading of root.querySelectorAll('span, div')) {
          if (++inspected > 256) break;
          if (heading.childElementCount || !visibleInstagramElement(heading)
              || heading.closest('button, a, [role="button"], [role="textbox"], [contenteditable="true"]')) continue;
          if (normalizedInstagramLabel(heading) === 'comments') return heading;
        }
        return null;
      };
      const commentPanelBounds = panel => {
        if (panel.matches('article, [role="article"], main, [role="main"], nav, [role="navigation"]')) return false;
        const style = getComputedStyle(panel);
        if (style.pointerEvents === 'none') return false;
        const box = panel.getBoundingClientRect();
        if (box.width < 180 || box.height < 160 || box.bottom <= 0 || box.top >= innerHeight
            || box.right <= 0 || box.left >= innerWidth) return false;
        // A transparent full-screen portal/backdrop is not the drawer. Giving
        // it an exception would also release the exposed Reel above the sheet.
        const fillsViewport = box.top <= 1 && box.left <= 1
          && box.right >= innerWidth - 1 && box.bottom >= innerHeight - 1;
        const color = style.backgroundColor;
        return !fillsViewport || /^rgb\([^/]*\)$/.test(color)
          || /(?:,|\/)\s*(?:1(?:\.0+)?|100%)\s*\)$/.test(color);
      };
      const completeCommentPanel = (candidate, boundary) => {
        let panel = commentPanelBounds(candidate) ? candidate : null;
        if (candidate === boundary) return panel;
        for (let parent = candidate.parentElement, depth = 0;
          parent && parent !== document.body && depth < 40; parent = parent.parentElement, depth++) {
          if (parent.matches('article, [role="article"], main, [role="main"], nav, [role="navigation"]')
              || largeVisibleMediaIn(parent)) break;
          const style = getComputedStyle(parent);
          if (commentPanelBounds(parent) && (/^(fixed|absolute)$/.test(style.position)
              || style.transform !== 'none' || parent.matches('[role="dialog"], [aria-modal="true"]'))) panel = parent;
          if (parent === boundary) break;
        }
        return panel;
      };
      const nestedCommentPanel = (dialog, heading, composer, largeMedia) => {
        if (!heading) return null;
        let candidate = heading.parentElement;
        let depth = 0;
        while (candidate && depth < 40) {
          if (largeMedia && candidate.contains(largeMedia)) break;
          if ((!composer || candidate.contains(composer)) && commentPanelBounds(candidate)) {
            return completeCommentPanel(candidate, dialog);
          }
          if (candidate === dialog) break;
          candidate = candidate.parentElement;
          depth += 1;
        }
        return null;
      };
      const instagramCommentComposerIn = root => root.querySelector(commentComposerSelector)
        || [...root.querySelectorAll('[contenteditable="true"]')].slice(0, 16).find(editor =>
          /^(add|write) a comment[.\u2026]*$/i.test(normalizedInstagramLabel(editor)));
      const instagramCommentSheetFor = (dialog) => {
        if (!(dialog instanceof Element) || !visibleInstagramElement(dialog)) return null;
        const ownLabel = normalizedInstagramLabel(dialog);
        const composer = instagramCommentComposerIn(dialog);
        const explicitComments = ownLabel === 'comments' || ownLabel.startsWith('comments ');
        const hasCommentDetails = Boolean(dialog.querySelector(commentDetailSelector));
        const heading = commentHeadingIn(dialog, Boolean(composer || hasCommentDetails));
        if (!explicitComments && !heading && !(composer && hasCommentDetails)) return null;

        // Mark the actual drawer, including its grip, while leaving all site
        // dimensions, transforms, flex children and scroll containers intact.
        const largeMedia = largeVisibleMediaIn(dialog);
        const panel = nestedCommentPanel(dialog, heading, composer, largeMedia);
        return panel || (!largeMedia && commentPanelBounds(dialog) ? dialog : null);
      };
      const isInstagramCommentsDialog = (dialog) => Boolean(instagramCommentSheetFor(dialog));
      let commentPlaybackSnapshot = [];
      let commentPlaybackSnapshotAt = 0;
      let commentPlaybackRestoreFor = 0;
      let commentSurfaceRequestedAt = 0;
      const commentTrigger = (target) => {
        const control = target?.closest?.('button, a, [role="button"]');
        if (!control) return null;
        const labels = [
          normalizedInstagramLabel(control),
          ...[...control.querySelectorAll('[aria-label]')].slice(0, 8)
            .map(normalizedInstagramLabel)
        ];
        return labels.some((label) => label === 'comment' || label === 'comments'
          || /^view(?: all)?(?: \d+)? comments?$/.test(label)
          || label === 'add a comment') ? control : null;
      };
      const rememberCommentPlayback = (event) => {
        if (!commentTrigger(event.target)) return;
        const now = performance.now();
        commentSurfaceRequestedAt = now;
        // React can reveal an already-mounted anonymous drawer using only a
        // class/hidden change. Recheck after the site's activation completes.
        scheduleCommentLayout();
        const playingMedia = [...document.querySelectorAll('video')].filter((media) => (
          visibleInstagramElement(media) && !media.paused && !media.ended
        ));
        // A physical tap commonly emits touchstart, pointerdown, and click. If
        // Instagram pauses between those events, keep the first event's valid
        // snapshot instead of replacing it with the later paused state.
        if (!playingMedia.length && now - commentPlaybackSnapshotAt < 1200) return;
        commentPlaybackSnapshot = playingMedia;
        commentPlaybackSnapshotAt = now;
      };
      const restoreCommentPlayback = () => {
        if (!document.querySelector('[data-vigil-instagram-comments-sheet="true"]')
            || performance.now() - commentPlaybackSnapshotAt > 1800) return;
        commentPlaybackSnapshot.forEach((media) => {
          if (!media.isConnected || !media.paused || media.ended
              || window.__vigilEarlyMediaGate?.isHeld?.(media)) return;
          try {
            const replay = media.play();
            replay?.catch?.(() => {});
          } catch (_) {}
        });
      };
      const scheduleCommentPlaybackRestore = () => {
        if (!commentPlaybackSnapshotAt
            || commentPlaybackRestoreFor === commentPlaybackSnapshotAt) return;
        commentPlaybackRestoreFor = commentPlaybackSnapshotAt;
        // Instagram variants pause either during dialog insertion or in a
        // shortly delayed React effect. Cover both without owning playback
        // beyond the opening transition.
        [0, 80, 240, 600].forEach((delay) => setTimeout(restoreCommentPlayback, delay));
      };
      const knownCommentSheets = new Set();
      const foregroundCommentPanel = panel => {
        if (!visibleInstagramElement(panel) || panel.closest('[aria-hidden="true"], [hidden], [inert]')
            || !commentPanelBounds(panel)) return false;
        const box = panel.getBoundingClientRect();
        const left = Math.max(0, box.left), right = Math.min(innerWidth, box.right);
        const top = Math.max(0, box.top), bottom = Math.min(innerHeight, box.bottom);
        return [[0.5, 0.5], [0.2, 0.1], [0.8, 0.1], [0.5, 0.85]].some(([x, y]) => {
          const hit = document.elementFromPoint(left + (right - left) * x, top + (bottom - top) * y);
          return hit && panel.contains(hit);
        });
      };
      const anonymousCommentSheetFor = composer => {
        if (!visibleInstagramElement(composer) || composer.closest('[aria-hidden="true"], [hidden], [inert]')) return null;
        const requested = commentSurfaceRequestedAt > 0 && performance.now() - commentSurfaceRequestedAt < 5000;
        const contentRoots = 'article, [role="article"], main, [role="main"], nav, [role="navigation"]';
        let candidate = composer.parentElement;
        for (let depth = 0; candidate && candidate !== document.body && depth < 40; depth++, candidate = candidate.parentElement) {
          if (candidate.matches(contentRoots) || largeVisibleMediaIn(candidate)) break;
          if (!requested && !knownCommentSheets.has(candidate)) continue;
          const box = candidate.getBoundingClientRect();
          if (box.width < 180 || box.height < 160 || box.bottom <= 0 || box.top >= innerHeight
              || box.right <= 0 || box.left >= innerWidth
              || !knownCommentSheets.has(candidate) && !commentHeadingIn(candidate, true)) continue;
          // Anonymous drawers still need an independently positioned portal.
          // A post caption/composer cannot exempt the containing media viewer.
          let portal = candidate;
          for (let level = 0; portal && portal !== document.body && level < 40; level++, portal = portal.parentElement) {
            if (portal.matches(contentRoots) || largeVisibleMediaIn(portal)) break;
            if (/^(fixed|absolute)$/.test(getComputedStyle(portal).position)) {
              return completeCommentPanel(candidate, portal);
            }
          }
        }
        return null;
      };
      // Instagram can portal its GIF search outside the comments drawer.
      // Only follow a GIF press from a recognized drawer into a bounded picker.
      let gifRequest = null;
      document.addEventListener('click', event => {
        const button = event.target.closest?.('button, [role="button"]');
        const drawer = button?.closest('[data-vigil-instagram-comments-sheet="true"]');
        if (!drawer || !drawer.querySelector(commentComposerSelector)) return;
        if (![button, ...button.querySelectorAll('[aria-label], title')].some(node =>
            /^(?:(?:add|send|search|choose) )?gifs?$/i.test(normalizedInstagramLabel(node)))) return;
        gifRequest = { drawer, url: location.href, until: performance.now() + 5000, panel: null };
        scheduleCommentLayout();
      }, true);
      const commentGifPanel = () => {
        if (!gifRequest) return null;
        const { drawer, url, until, panel } = gifRequest;
        if (drawer.isConnected && location.href === url && (panel || performance.now() < until)) {
          for (const candidate of panel ? [panel] : document.querySelectorAll('[role="dialog"], [aria-modal="true"], [role="listbox"]')) {
            if (candidate.contains(drawer) || candidate.querySelector('article, [role="article"], video, nav, a[href*="/reel/"], a[href*="/p/"]')
                || !candidate.querySelector('input[placeholder*="gif" i], input[aria-label*="gif" i], [role="searchbox"][aria-label*="gif" i]')
                || !foregroundCommentPanel(candidate)) continue;
            gifRequest.panel = candidate;
            return candidate;
          }
          if (!panel) return null;
        }
        gifRequest = null;
        return null;
      };
      const normalizeCommentSheets = () => {
        const activeSheets = new Set();
        // A lazily loaded comment image/GIF is content inside an already
        // verified drawer, not evidence that the drawer became the Reel.
        // Retain only the exact root with a live comment composer and its own
        // foreground area; fresh roots still require media-free discovery.
        for (const sheet of knownCommentSheets) {
          if (!sheet.isConnected) { knownCommentSheets.delete(sheet); continue; }
          if (!foregroundCommentPanel(sheet)) continue;
          const composer = [...sheet.querySelectorAll('textarea, input, [role="textbox"], [contenteditable="true"]')]
            .slice(0, 24).find(editor => (editor.matches(commentComposerSelector)
                || /^(add|write) a comment[.\u2026]*$/i.test(normalizedInstagramLabel(editor)))
              && visibleInstagramElement(editor) && !editor.closest('[aria-hidden="true"], [hidden], [inert]'));
          if (composer) activeSheets.add(sheet);
        }
        let inspected = 0;
        for (const dialog of document.querySelectorAll(
          '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
        )) {
          // Retained closed drawers must not consume the discovery budget
          // before the newly opened foreground sheet is inspected.
          if (!visibleInstagramElement(dialog) || dialog.closest('[aria-hidden="true"], [hidden], [inert]')) continue;
          inspected += 1;
          const sheet = instagramCommentSheetFor(dialog);
          if (sheet) activeSheets.add(sheet);
          if (inspected >= 16) break;
        }
        const composers = document.querySelectorAll(`${commentComposerSelector}, [contenteditable="true"]`);
        for (const composer of [...composers].filter(node => visibleInstagramElement(node)
          && !node.closest('[aria-hidden="true"], [hidden], [inert]')).slice(0, 24)) {
          if (!composer.matches(commentComposerSelector)
              && !/^(add|write) a comment[.\u2026]*$/i.test(normalizedInstagramLabel(composer))) continue;
          if ([...activeSheets].some(sheet => sheet.contains(composer))) continue;
          const sheet = anonymousCommentSheetFor(composer);
          if (sheet) activeSheets.add(sheet);
        }
        const gifPanel = commentGifPanel();
        if (gifPanel) activeSheets.add(gifPanel);
        // Multiple enclosing dialogs can discover the same drawer at different
        // depths. Only its complete root owns the exception, never nested boxes.
        for (const sheet of activeSheets) {
          if (!foregroundCommentPanel(sheet)
              || [...activeSheets].some(parent => parent !== sheet && parent.contains(sheet))) activeSheets.delete(sheet);
        }
        document.querySelectorAll('[data-vigil-instagram-comments-sheet]').forEach((sheet) => {
          if (!activeSheets.has(sheet)) sheet.removeAttribute('data-vigil-instagram-comments-sheet');
        });
        activeSheets.forEach((sheet) => {
          if (sheet !== gifPanel) knownCommentSheets.add(sheet);
          if (sheet.dataset.vigilInstagramCommentsSheet !== 'true') sheet.dataset.vigilInstagramCommentsSheet = 'true';
        });
        if (activeSheets.size) scheduleCommentPlaybackRestore();
      };
      let commentLayoutFrame = 0;
      let commentLayoutUntil = 0;
      let commentLayoutQueued = false;
      const updateCommentLayout = () => {
        normalizeCommentSheets();
        window.__vigilInstagramSharedItem?.synchronizeNativeGestureGuard?.(false);
      };
      const refreshCommentLayout = () => {
        commentLayoutFrame = 0;
        updateCommentLayout();
        if (performance.now() < commentLayoutUntil) commentLayoutFrame = requestAnimationFrame(refreshCommentLayout);
      };
      const scheduleCommentLayout = () => {
        // A cached drawer can become visible in a later render, and CSS
        // transitions move its handle without mutating the DOM each frame.
        // Keep its narrow native exception current through that short interval.
        commentLayoutUntil = performance.now() + 1500;
        if (!commentLayoutQueued) {
          commentLayoutQueued = true;
          queueMicrotask(() => { commentLayoutQueued = false; updateCommentLayout(); });
        }
        if (!commentLayoutFrame) commentLayoutFrame = requestAnimationFrame(refreshCommentLayout);
      };
      const commentLayoutTarget = target => target instanceof Element && (target.closest('[data-vigil-instagram-comments-sheet="true"]')
        || target.matches(`${commentComposerSelector}, [contenteditable="true"]`)
        || target.querySelector(`${commentComposerSelector}, [contenteditable="true"]`));
      new MutationObserver(records => {
        const requested = commentSurfaceRequestedAt > 0 && performance.now() - commentSurfaceRequestedAt < 5000;
        if ((requested || knownCommentSheets.size || document.querySelector('[data-vigil-instagram-comments-sheet="true"]'))
            && records.some(record => commentLayoutTarget(record.target))) scheduleCommentLayout();
      }).observe(document.documentElement, { subtree: true, attributes: true, attributeFilter: ['hidden', 'inert', 'aria-hidden', 'class', 'style'] });
      document.addEventListener('pointerdown', rememberCommentPlayback, true);
      document.addEventListener('touchstart', rememberCommentPlayback, { capture: true, passive: true });
      document.addEventListener('click', rememberCommentPlayback, true);
      for (const type of ['transitionrun', 'animationstart']) document.addEventListener(type, event => {
        if (commentLayoutTarget(event.target) && (document.querySelector('[data-vigil-instagram-comments-sheet="true"]')
            || commentSurfaceRequestedAt > 0 && performance.now() - commentSurfaceRequestedAt < 5000)) scheduleCommentLayout();
      }, true);
      for (const type of ['transitionend', 'transitioncancel', 'animationend', 'animationcancel']) {
        document.addEventListener(type, event => {
          const target = event.target;
          if (target instanceof Element && (target.matches(commentComposerSelector)
              || target.querySelector(`${commentComposerSelector}, [contenteditable="true"]`))) normalizeCommentSheets();
        }, true);
      }

      // Content-only pinch: a fixed starting rectangle and finger IDs keep
      // the same point beneath the fingers while the page itself stays still.
      let postPhotoPinch = null;
      let postPhotoPinchRelease = 0;
      let drainingPhotoTouches = false;
      const zoomablePostPhoto = image => {
        if (!(image instanceof HTMLImageElement) || !image.currentSrc
            || !image.closest('article, [role="article"], [data-vigil-single-reel-card="allowed"]')
            || image.closest('nav, [role="navigation"], [data-vigil-instagram-comments-sheet], [data-vigil-instagram-recipient-sheet]')
            || /profile picture$/i.test(image.alt || '')) return false;
        const box = image.getBoundingClientRect();
        if (box.width < 140 || box.height < 140) return false;
        for (let node = image; node; node = node.parentElement) {
          const style = getComputedStyle(node);
          if (node.hidden || node.getAttribute('aria-hidden') === 'true' || style.display === 'none'
              || style.visibility !== 'visible' || Number(style.opacity) === 0 || style.filter !== 'none') return false;
        }
        return true;
      };
      const finishPostPhotoPinch = (animate = false) => {
        const pinch = postPhotoPinch;
        if (!pinch) return;
        postPhotoPinch = null;
        postPhotoPinchRelease = performance.now() + 400;
        if (animate && pinch.image.isConnected && pinch.source === pinch.image.currentSrc && zoomablePostPhoto(pinch.image)) {
          pinch.photo.style.transition = 'transform 160ms ease-out';
          pinch.photo.style.transform = 'translate(0px,0px) scale(1)';
          pinch.layer.style.transition = 'background 160ms ease-out';
          pinch.layer.style.background = 'transparent';
          setTimeout(() => { pinch.layer.remove(); pinch.observer.disconnect(); }, 170);
        } else { pinch.layer.remove(); pinch.observer.disconnect(); }
      };
      const consumePhotoPinch = event => {
        if (event.cancelable) event.preventDefault();
        event.stopImmediatePropagation();
      };
      window.addEventListener('touchstart', event => {
        if (postPhotoPinch || drainingPhotoTouches) { consumePhotoPinch(event); return; }
        if (event.touches.length !== 2) return;
        const target = event.target, touches = [...event.touches];
        if (!(target instanceof Element) || target.closest(
          'nav, input, textarea, [contenteditable="true"], [data-vigil-instagram-comments-sheet], [data-vigil-instagram-recipient-sheet]'
        )) return;
        // Instagram can put a transparent double-tap/tag hit area over the
        // photo. Resolve the displayed image in that same post under both
        // fingers, rather than assuming the touch target is the img itself.
        const card = target.closest('article, [role="article"], [data-vigil-single-reel-card="allowed"]');
        const candidates = card ? [...card.querySelectorAll('img')].slice(0, 24) : [];
        const image = [target, ...candidates].find(candidate => {
          if (!zoomablePostPhoto(candidate)) return false;
          const box = candidate.getBoundingClientRect();
          return touches.every(touch => touch.clientX >= box.left && touch.clientX <= box.right
            && touch.clientY >= box.top && touch.clientY <= box.bottom);
        });
        if (!image) return;
        const box = image.getBoundingClientRect();
        const distance = Math.hypot(touches[1].clientX - touches[0].clientX, touches[1].clientY - touches[0].clientY);
        if (distance < 10) return;
        consumePhotoPinch(event);
        // The first finger may already have started Instagram's SwipeArea.
        // Hand that gesture back as cancelled before taking the second finger,
        // so its overflow/pressed state cannot strand the next photo swipe.
        const swipeCancel = new Event('touchcancel', { bubbles: true });
        Object.defineProperties(swipeCancel, {
          touches: { value: [] }, targetTouches: { value: [] }, changedTouches: { value: event.touches }
        });
        target.dispatchEvent(swipeCancel);
        drainingPhotoTouches = true;
        const x = (touches[0].clientX + touches[1].clientX) / 2;
        const y = (touches[0].clientY + touches[1].clientY) / 2;
        const layer = document.createElement('div');
        layer.id = 'vigil-instagram-post-zoom';
        layer.setAttribute('aria-hidden', 'true');
        layer.style.cssText = 'position:fixed;inset:0;z-index:2147483646;pointer-events:none;background:transparent';
        // The shadow keeps this presentation copy out of Instagram's carousel
        // and shared-item DOM queries. Vigil's media scanner covers shadow DOM.
        const photo = document.createElement('img'), appearance = getComputedStyle(image);
        photo.src = image.currentSrc;
        photo.alt = image.alt;
        photo.style.cssText = `position:absolute;left:${box.left}px;top:${box.top}px;width:${box.width}px;height:${box.height}px;max-width:none;max-height:none;pointer-events:none;transform-origin:${x - box.left}px ${y - box.top}px;will-change:transform`;
        photo.style.objectFit = appearance.objectFit;
        photo.style.objectPosition = appearance.objectPosition;
        layer.attachShadow({ mode: 'open' }).append(photo);
        document.body.append(layer);
        const source = image.currentSrc, url = location.href;
        const observer = new MutationObserver(() => {
          if (location.href !== url || image.currentSrc !== source || !zoomablePostPhoto(image)) {
            if (postPhotoPinch?.layer === layer) finishPostPhotoPinch();
            else { layer.remove(); observer.disconnect(); }
          }
        });
        observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true });
        postPhotoPinch = { image, source: image.currentSrc, url: location.href, layer, photo, observer,
          ids: touches.map(touch => touch.identifier), distance, x, y };
      }, { capture: true, passive: false });
      window.addEventListener('touchmove', event => {
        const pinch = postPhotoPinch;
        if (!pinch) { if (drainingPhotoTouches) consumePhotoPinch(event); return; }
        consumePhotoPinch(event);
        const touches = pinch.ids.map(id => [...event.touches].find(touch => touch.identifier === id));
        if (touches.some(touch => !touch) || location.href !== pinch.url
            || pinch.source !== pinch.image.currentSrc || !zoomablePostPhoto(pinch.image)) {
          finishPostPhotoPinch(); return;
        }
        const scale = Math.max(1, Math.min(4,
          Math.hypot(touches[1].clientX - touches[0].clientX, touches[1].clientY - touches[0].clientY) / pinch.distance));
        const dx = (touches[0].clientX + touches[1].clientX) / 2 - pinch.x;
        const dy = (touches[0].clientY + touches[1].clientY) / 2 - pinch.y;
        pinch.photo.style.transform = `translate(${dx}px,${dy}px) scale(${scale})`;
        pinch.layer.style.background = `rgba(0,0,0,${Math.min(.5, (scale - 1) * .3)})`;
      }, { capture: true, passive: false });
      for (const type of ['touchend', 'touchcancel']) window.addEventListener(type, event => {
        if (!postPhotoPinch && !drainingPhotoTouches) return;
        consumePhotoPinch(event);
        if (!event.touches.length || type === 'touchcancel') drainingPhotoTouches = false;
        if (event.touches.length < 2 || type === 'touchcancel') finishPostPhotoPinch(type === 'touchend');
      }, { capture: true, passive: false });
      document.addEventListener('click', event => {
        if (performance.now() < postPhotoPinchRelease && event.target instanceof HTMLImageElement) consumePhotoPinch(event);
      }, true);

      const dismissInstagramPhotoViewer = () => document.getElementById('vigil-instagram-profile-photo')?.remove();
      const profilePortrait = target => {
        if (instagramRoute() !== 'profile' || !(target instanceof Element)
            || target.closest('nav, article, [role="article"], [role="dialog"], [aria-modal="true"]')) return null;
        const image = target.matches('img') ? target
          : target.closest('button, [role="button"], a[href]')?.querySelector('img');
        if (!(image instanceof HTMLImageElement) || !image.closest('main, [role="main"]')
            || /change|edit/.test(normalizedInstagramLabel(image.closest('button, [role="button"]')))) return null;
        const owner = portraitOwner(image);
        return owner && owner === location.pathname.split('/')[1]?.toLowerCase() && image.currentSrc ? image : null;
      };
      const portraitOwner = image => {
        const alt = (image.alt || '').trim();
        return (alt.match(/^([a-z0-9._]{1,30})(?:'s|’s) profile picture$/i)?.[1]
          || alt.match(/^profile picture of ([a-z0-9._]{1,30})$/i)?.[1] || '').toLowerCase();
      };
      const showProfilePortrait = image => {
        dismissInstagramPhotoViewer();
        const viewer = document.createElement('div');
        viewer.id = 'vigil-instagram-profile-photo';
        viewer.dataset.profilePath = location.pathname;
        viewer.setAttribute('role', 'dialog');
        viewer.setAttribute('aria-modal', 'true');
        viewer.setAttribute('aria-label', 'Profile photo');
        viewer.tabIndex = 0;
        viewer.style.cssText = 'position:fixed;inset:0;z-index:2147483647;display:grid;place-items:center;background:rgba(0,0,0,.65);padding:24px;box-sizing:border-box;outline:none';
        const photo = document.createElement('img');
        photo.src = image.currentSrc;
        photo.alt = image.alt;
        photo.style.cssText = 'width:min(78vw,320px,70dvh);aspect-ratio:1;object-fit:cover;border-radius:50%;pointer-events:none';
        const close = document.createElement('button');
        close.textContent = 'Close';
        close.setAttribute('aria-label', 'Close profile photo');
        // Keep a screen-reader/keyboard dismissal action without visual chrome.
        close.style.cssText = 'position:absolute;width:1px;height:1px;padding:0;border:0;overflow:hidden;clip-path:inset(50%);white-space:nowrap';
        const dismiss = () => {
          dismissInstagramPhotoViewer();
          image.closest('button, a[href], [role="button"]')?.focus({ preventScroll: true });
        };
        close.addEventListener('click', dismiss);
        viewer.addEventListener('click', dismiss);
        viewer.addEventListener('keydown', (key) => {
          if (key.key === 'Escape') { key.preventDefault(); dismiss(); }
          if (key.key === 'Tab') { key.preventDefault(); close.focus(); }
        });
        viewer.append(photo, close);
        document.body.append(viewer);
        viewer.focus({ preventScroll: true });
      };
      let portraitPress = null;
      let heldPortrait = null;
      const cancelPortraitPress = () => {
        if (portraitPress) clearTimeout(portraitPress.timer);
        portraitPress = null;
      };
      document.addEventListener('pointerdown', event => {
        cancelPortraitPress();
        heldPortrait = null;
        const image = profilePortrait(event.target);
        if (!image || !event.isPrimary || event.button !== 0) return;
        const path = location.pathname;
        portraitPress = { id: event.pointerId, x: event.clientX, y: event.clientY, timer: setTimeout(() => {
          if (!image.isConnected || location.pathname !== path || profilePortrait(event.target) !== image) return;
          heldPortrait = image;
          showProfilePortrait(image);
        }, 500) };
      }, true);
      document.addEventListener('pointermove', event => {
        if (portraitPress?.id === event.pointerId
            && Math.hypot(event.clientX - portraitPress.x, event.clientY - portraitPress.y) > 10) cancelPortraitPress();
      }, true);
      for (const type of ['pointerup', 'pointercancel']) document.addEventListener(type, cancelPortraitPress, true);
      window.addEventListener('blur', cancelPortraitPress);
      document.addEventListener('contextmenu', event => {
        if (profilePortrait(event.target)) event.preventDefault();
      }, true);
      document.addEventListener('click', event => {
        if (!heldPortrait || !document.getElementById('vigil-instagram-profile-photo') || event.detail === 0) return;
        heldPortrait = null;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);

      let redirectedURL = '';
      let lastURL = location.href;
      let sharedReelPath = '';
      const enforceRoute = () => {
        if (postPhotoPinch && postPhotoPinch.url !== location.href) finishPostPhotoPinch();
        const photoViewer = document.getElementById('vigil-instagram-profile-photo');
        if (photoViewer && photoViewer.dataset.profilePath !== location.pathname) dismissInstagramPhotoViewer();
        lastURL = location.href;
        if (isReelsDestinationRoute()) {
          document.documentElement.dataset.vigilRoutePolicyBlocked = 'reels';
          if (redirectedURL !== location.href) {
            redirectedURL = location.href;
            publishUnavailable('reels');
            try { location.replace('/direct/inbox/'); } catch (_) {}
          }
          return;
        }
        if (isSingularReelRoute()) {
          const path = location.pathname.replace(/^\/(?:[a-z0-9._]+\/)?reels?\//i, '/reel/');
          if (!sharedReelPath) sharedReelPath = path;
          document.documentElement.dataset.vigilInstagramSharedReel = 'true';
          if (path !== sharedReelPath) {
            document.documentElement.dataset.vigilRoutePolicyBlocked = 'reels-containment';
            if (redirectedURL !== location.href) {
              redirectedURL = location.href;
              try { location.replace(sharedReelPath); } catch (_) {}
            }
            return;
          }
        } else {
          sharedReelPath = '';
          delete document.documentElement.dataset.vigilInstagramSharedReel;
        }
        if (isDiscoverySearchRoute()) {
          document.documentElement.dataset.vigilRoutePolicyBlocked = 'account-search';
          if (redirectedURL !== location.href) {
            redirectedURL = location.href;
            try { location.replace('/explore/'); } catch (_) {}
          }
          return;
        }
        if (isAccountSearchRoute() && !window.__vigilInstagramReferenceSearch?.hasQuery()) {
          document.documentElement.dataset.vigilInstagramAccountSearch = 'true';
        } else {
          delete document.documentElement.dataset.vigilInstagramAccountSearch;
        }
        const feature = featureForURL();
        if (!feature) {
          redirectedURL = '';
          delete document.documentElement.dataset.vigilRoutePolicyBlocked;
          reportSurface();
          return;
        }
        const state = featureState(feature === 'suggested'
          && featureState('explore') !== 'available' ? 'explore' : feature);
        if (state === 'available') {
          redirectedURL = '';
          delete document.documentElement.dataset.vigilRoutePolicyBlocked;
          reportSurface();
          return;
        }
        document.documentElement.dataset.vigilRoutePolicyBlocked = feature;
        if (state !== 'blocked' || redirectedURL === location.href) return;
        redirectedURL = location.href;
        publishUnavailable(feature);
        try { location.replace('/'); } catch (_) {}
      };
      let routeTransitionGeneration = 0;
      const prepareRouteTransition = (value = location.href, committing = false) => {
        if (window.__vigilInstagramSharedItem?.blocksDestination(value)) return;
        try {
          const url = value === undefined || value === null || value === ''
            ? new URL(location.href)
            : new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return;
          const source = new URL(lastURL || location.href, location.href);
          const routeKey = (candidate) => `${candidate.pathname}${candidate.search}`;
          // Instagram frequently calls replaceState without a URL and emits
          // Navigation API events for touches that never leave the current
          // surface. Treating those as route transitions made the entire body
          // disappear for one or two frames after ordinary taps and swipes.
          if (routeKey(url) === routeKey(source)) return;
          document.documentElement.dataset.vigilInstagramRouteTransition = 'true';
          const path = url.pathname.toLowerCase().replace(/\/+$/, '') || '/';
          const sourcePath = source.pathname.toLowerCase().replace(/\/+$/, '') || '/';
          const sourceIsStory = sourcePath === '/stories' || sourcePath.startsWith('/stories/');
          if (sourceIsStory && path !== sourcePath) {
            document.querySelectorAll('[data-vigil-instagram-story-panel]').forEach((panel) => {
              panel.dataset.vigilInstagramStoryPanel = 'pending';
            });
          }
          if (path === '/' && committing) {
            // Set the fail-closed Home marker before Instagram synchronously
            // swaps its SPA tree, not one mutation callback afterward.
            document.documentElement.dataset.vigilInstagramHomeFilter = 'true';
            if (!sourceIsStory) delete document.documentElement.dataset.vigilInstagramStoryGate;
          } else if (path === '/stories' || path.startsWith('/stories/')) {
            if (committing) document.documentElement.dataset.vigilInstagramStorySurface = 'true';
            // Conceal the Story viewer before Instagram can synchronously swap
            // in the next account during its click or History handler.
            if (!hasKnownStoryAccess(url)) {
              document.documentElement.dataset.vigilInstagramStoryGate = 'pending';
            }
          } else if (!sourceIsStory) {
            delete document.documentElement.dataset.vigilInstagramStoryGate;
          }
          const sourceURL = location.href;
          setTimeout(() => {
            // Instagram sometimes consumes an already-selected navigation link
            // without changing history. Do not strand the current safe surface
            // behind the transition gate when no route swap actually happened.
            if (location.href !== sourceURL) return;
            delete document.documentElement.dataset.vigilInstagramRouteTransition;
            reconcileFriendsFeed();
            void reconcileStoryRoute();
          }, 400);
        } catch (_) {}
      };
      const scheduleRouteCheck = () => {
        const generation = ++routeTransitionGeneration;
        prepareRouteTransition(location.href, true);
        queueMicrotask(() => {
          enforceRoute();
          reconcileFriendsFeed();
          void reconcileStoryRoute();
          requestAnimationFrame(() => requestAnimationFrame(() => {
            if (generation !== routeTransitionGeneration) return;
            delete document.documentElement.dataset.vigilInstagramRouteTransition;
            reconcileFriendsFeed();
          }));
        });
      };
      window.__vigilInstagramPrepareRoute = prepareRouteTransition;
      document.addEventListener('__vigilInstagramHistoryChanged', scheduleRouteCheck);
      // Mobile WebKit preserves CSS hover after a touch. In Direct, Instagram
      // uses that hover to reveal reactions and More, so its first tap can stop
      // at the hover state and require a second tap to activate the underlying
      // conversation or shared item. Activate a short, stationary touch on
      // release; leave a held touch entirely to Instagram's native menu.
      const directActivationSelector = [
        'a[href]',
        'button',
        '[role="button"]',
        '[role="link"]',
        '[tabindex]:not([tabindex="-1"])'
      ].join(', ');
      const directActivationTarget = (target) => {
        if (postPhotoPinch || performance.now() < postPhotoPinchRelease) return null;
        const route = instagramRoute();
        if (route !== 'directInbox' && route !== 'directThread') return null;
        if (!(target instanceof Element)
            || target.closest('input, textarea, select, option, [contenteditable="true"]')) return null;
        const dialog = target.closest('[role="dialog"], [aria-modal="true"]');
        // Direct's retained thread can itself carry dialog semantics. Preserve
        // its message taps, while foreground sheets keep real site activation.
        if (dialog && !dialog.matches('main, [role="main"]') && !dialog.querySelector('main, [role="main"]')) return null;
        const activation = target.closest(directActivationSelector);
        if (!(activation instanceof HTMLElement)
            || activation.matches(':disabled, [aria-disabled="true"]')) return null;
        if (activation.querySelector('input, textarea, select, [contenteditable="true"]')) return null;
        // Search can be a button that mounts its textbox only on activation.
        // A synthetic compatibility click can toggle that freshly focused
        // search closed and cannot reliably retain WebKit keyboard activation.
        if (/\bsearch\b/.test(normalizedInstagramLabel(activation))
            || activation.querySelector('[aria-label*="search" i]')) return null;
        return activation;
      };
      let directTouch = null;
      let directProgrammaticActivation = false;
      let suppressedDirectClick = null;
      const clearDirectTouch = (pointerId = null) => {
        if (directTouch && (pointerId === null || directTouch.pointerId === pointerId)) {
          directTouch = null;
        }
      };
      document.addEventListener('pointerdown', (event) => {
        if (!event.isPrimary || event.pointerType !== 'touch') return;
        const activation = directActivationTarget(event.target);
        directTouch = activation ? {
          activation,
          pointerId: event.pointerId,
          x: event.clientX,
          y: event.clientY,
          startedAt: performance.now()
        } : null;
      }, { capture: true, passive: true });
      document.addEventListener('pointermove', (event) => {
        if (!directTouch || directTouch.pointerId !== event.pointerId) return;
        if (Math.hypot(event.clientX - directTouch.x, event.clientY - directTouch.y) > 14) {
          directTouch = null;
        }
      }, { capture: true, passive: true });
      document.addEventListener('pointercancel', (event) => {
        clearDirectTouch(event.pointerId);
      }, true);
      document.addEventListener('pointerup', (event) => {
        const touch = directTouch;
        clearDirectTouch(event.pointerId);
        if (!touch || touch.pointerId !== event.pointerId
            || Math.hypot(event.clientX - touch.x, event.clientY - touch.y) > 14
            || !touch.activation.isConnected
            || !directActivationTarget(touch.activation)) return;
        suppressedDirectClick = {
          activation: touch.activation,
          x: event.clientX,
          y: event.clientY,
          until: performance.now() + 700
        };
        // A held release may still be followed by WebKit's compatibility
        // click. Consume that click, but do not cancel or stop pointerup: the
        // latter belongs to Instagram's long-press menu lifecycle.
        if (performance.now() - touch.startedAt > 420) return;
        if (event.cancelable) event.preventDefault();
        // Run after Instagram receives pointerup so any pressed/hold state it
        // owns is cleared before the ordinary activation is delivered.
        queueMicrotask(() => {
          if (!touch.activation.isConnected || !directActivationTarget(touch.activation)) return;
          directProgrammaticActivation = true;
          try { touch.activation.click(); } catch (_) {}
          finally { directProgrammaticActivation = false; }
        });
      }, { capture: true, passive: false });
      let storyForwardTouch = null;
      let suppressedStoryForwardClick = null;
      let deliveringStoryForwardClick = false;
      const storyForwardControl = (target, x, y) => {
        if (instagramRoute() !== 'story' || !(target instanceof Element) || !target.isConnected
            || document.documentElement.dataset.vigilInstagramStoryGate === 'pending'
            || !hasKnownStoryAccess(new URL(location.href))) return null;
        const interactive = target.closest('a[href], button, [role="button"], input, textarea, select, [contenteditable="true"]');
        const nextLabel = '[aria-label="Next" i], [aria-label="Next story" i], [aria-label="Next photo" i]';
        if (interactive && !interactive.matches(nextLabel) && !interactive.querySelector(nextLabel)) return null;
        const excluded = '[aria-hidden="true"], [data-vigil-instagram-feed-region], nav';
        const dialog = target.closest('[role="dialog"], [aria-modal="true"]');
        const viewportWidth = Math.max(1, window.visualViewport?.width || innerWidth || 1);
        const viewportHeight = Math.max(1, window.visualViewport?.height || innerHeight || 1);
        let media = null;
        // Start at the actual hit target. A Home post or adjacent preloaded
        // Story can remain in the document behind the foreground viewer.
        for (let root = target, depth = 0; root && depth < 12; root = root.parentElement, depth += 1) {
          if (!media) {
            const candidates = root.matches('video, img') ? [root] : root.querySelectorAll('video, img');
            media = [...candidates].slice(0, 24).find((candidate) => {
              if (!visibleInstagramElement(candidate) || candidate.closest(excluded)) return false;
              const rect = candidate.getBoundingClientRect();
              return rect.width >= Math.min(220, viewportWidth * 0.55)
                && rect.height >= Math.min(280, viewportHeight * 0.34)
                && x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
            });
          }
          if (media) {
            const bounds = media.getBoundingClientRect();
            if (x < bounds.left + bounds.width * 0.55 || x > bounds.right
                || y < bounds.top + Math.min(90, bounds.height * 0.18)
                || y > bounds.bottom - Math.min(110, bounds.height * 0.22)) return null;
            for (const labelled of root.querySelectorAll(nextLabel)) {
              const control = labelled.closest('button, [role="button"]') || labelled;
              if (!(control instanceof HTMLElement) || !visibleInstagramElement(control)
                  || control.matches(':disabled, [aria-disabled="true"]') || control.closest(excluded)) continue;
              const rect = control.getBoundingClientRect();
              if (rect.left + rect.width / 2 < bounds.left + bounds.width / 2
                  || rect.left > bounds.right + 60 || rect.bottom < bounds.top || rect.top > bounds.bottom) continue;
              return { control, media };
            }
          }
          if (root === dialog || root === document.body) break;
        }
        return null;
      };
      const storyFrameKey = (media) => [location.href, media?.currentSrc || '',
        media?.getAttribute('src') || '', media?.querySelector('source')?.getAttribute('src') || ''].join('|');
      document.addEventListener('pointerdown', (event) => {
        if (!event.isPrimary || event.pointerType !== 'touch') return;
        const forward = storyForwardControl(event.target, event.clientX, event.clientY);
        storyForwardTouch = forward ? {
          ...forward, pointerId: event.pointerId, target: event.target,
          x: event.clientX, y: event.clientY, startedAt: performance.now(),
          frameKey: storyFrameKey(forward.media)
        } : null;
      }, { capture: true, passive: true });
      document.addEventListener('pointermove', (event) => {
        if (storyForwardTouch?.pointerId === event.pointerId
            && Math.hypot(event.clientX - storyForwardTouch.x, event.clientY - storyForwardTouch.y) > 12) {
          storyForwardTouch = null;
        }
      }, { capture: true, passive: true });
      document.addEventListener('pointercancel', () => { storyForwardTouch = null; }, true);
      document.addEventListener('pointerup', (event) => {
        const touch = storyForwardTouch;
        storyForwardTouch = null;
        if (!touch || touch.pointerId !== event.pointerId || performance.now() - touch.startedAt > 350
            || Math.hypot(event.clientX - touch.x, event.clientY - touch.y) > 12) return;
        armStoryContinuation(touch.media);
        suppressedStoryForwardClick = { x: touch.x, y: touch.y, until: performance.now() + 700 };
        if (event.cancelable) event.preventDefault();
        // Let Instagram clear its press-to-pause state first. If pointerup
        // already advanced the viewer, never issue a second advance.
        setTimeout(() => {
          if (!touch.control.isConnected || !touch.media.isConnected
              || storyFrameKey(touch.media) !== touch.frameKey
              || storyForwardControl(touch.target, touch.x, touch.y)?.control !== touch.control) return;
          const rect = touch.control.getBoundingClientRect();
          deliveringStoryForwardClick = true;
          try {
            touch.control.dispatchEvent(new MouseEvent('click', {
              bubbles: true, cancelable: true, view: window,
              clientX: rect.left + rect.width * 0.75, clientY: rect.top + rect.height / 2
            }));
          } finally { deliveringStoryForwardClick = false; }
        }, 40);
      }, { capture: true, passive: false });
      document.addEventListener('click', (event) => {
        const suppressed = suppressedStoryForwardClick;
        if (!deliveringStoryForwardClick && !storySkipActivation && suppressed && performance.now() < suppressed.until
            && Math.hypot(event.clientX - suppressed.x, event.clientY - suppressed.y) <= 24) {
          if (event.cancelable) event.preventDefault();
          event.stopImmediatePropagation();
        }
      }, true);
      document.addEventListener('click', (event) => {
        if (suppressedDirectClick && performance.now() > suppressedDirectClick.until) {
          suppressedDirectClick = null;
        }
        if (suppressedDirectClick && !directProgrammaticActivation) {
          const target = event.target instanceof Element ? event.target : null;
          const activation = suppressedDirectClick.activation;
          const atReleasedPoint = event instanceof MouseEvent
            && Math.hypot(
              event.clientX - suppressedDirectClick.x,
              event.clientY - suppressedDirectClick.y
            ) <= 24;
          if (target && (target === activation
              || activation.contains(target)
              || target.contains(activation)
              || atReleasedPoint)) {
            suppressedDirectClick = null;
            if (event.cancelable) event.preventDefault();
            event.stopImmediatePropagation();
            return;
          }
        }
        const link = event.target?.closest?.('a[href]');
        if (!link) return;
        if (isReelsDestinationRoute(link.href)
            || (sharedReelPath && isSingularReelRoute(link.href)
              && new URL(link.href, location.href).pathname.replace(/^\/(?:[a-z0-9._]+\/)?reels?\//i, '/reel/') !== sharedReelPath)) {
          event.preventDefault();
          event.stopImmediatePropagation();
          publishUnavailable('reels');
          return;
        }
        const feature = restrictedFeature(link.href);
        if (feature) {
          event.preventDefault();
          event.stopImmediatePropagation();
          publishUnavailable(feature);
          return;
        }
        prepareRouteTransition(link.href);
      }, true);
      if (!window.__vigilInstagramEarlyHistoryInstalled) for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          prepareRouteTransition(args[2], true);
          const result = original.apply(this, args);
          scheduleRouteCheck();
          return result;
        };
      }
      const historyRouteEvent = () => {
        prepareRouteTransition();
        scheduleRouteCheck();
      };
      addEventListener('popstate', historyRouteEvent, true);
      addEventListener('hashchange', historyRouteEvent, true);
      addEventListener('pageshow', scheduleRouteCheck, true);
      window.navigation?.addEventListener?.('navigate', (event) => {
        prepareRouteTransition(event.destination?.url);
        scheduleRouteCheck();
      });

      const editorSelector = 'input, textarea, [contenteditable]:not([contenteditable="false" i]), [role="textbox"], [role="searchbox"]';
      const overlapsEditor = node => Boolean(node.closest(editorSelector) || node.querySelector(editorSelector));
      // Inspect the contents of a recommendation, since both posts and people
      // can have the same heading and Instagram mounts the cards in stages.
      const accountRecommendationGroup = (group) => {
        if (group.querySelector('article, [role="article"], video, canvas, time, img:not([alt*="profile picture" i]):not(a[href] img)')) return false;
        let profile = Boolean(group.querySelector('img[alt*="profile picture" i]'));
        for (const link of group.querySelectorAll('a[href]')) {
          let url;
          try { url = new URL(link.href, location.href); } catch (_) { return false; }
          if (url.origin !== location.origin) return false;
          if (/^\/explore\/people(?:\/suggested)?\/?$/i.test(url.pathname)) continue;
          if (!/^\/[a-z0-9._]{1,30}\/?$/i.test(url.pathname)
              || /^\/(?:p|explore|reels?|stories|accounts|direct)\/?$/i.test(url.pathname)) return false;
          profile = true;
        }
        return profile && [...group.querySelectorAll('button, [role="button"], a')].some(control =>
          [control.textContent, control.getAttribute('aria-label')].some(label =>
            /^(?:follow(?: back|ing)?|requested)$/i.test(String(label || '').trim())));
      };
      const inAccountRecommendation = (node, boundary) => {
        for (let group = node; group; group = group.parentElement) {
          if (group.matches('main, body, nav, [role="main"], [role="navigation"], [aria-label="Stories" i]')) break;
          // A post author's own Follow button and portrait also sit in its
          // header. An embedded people rail has a separate card or track.
          const postHeader = group.closest('header')?.closest('article, [role="article"]');
          if (!postHeader && accountRecommendationGroup(group)) return true;
          if (group === boundary || group.matches('article, [role="article"]')) break;
        }
        return false;
      };
      const exactLeafLabel = (root, expected, accept = () => true) => {
        const expectedLabels = new Set(expected);
        let inspected = 0;
        for (const node of root.querySelectorAll('span, div, a')) {
          if (!node.children.length) {
            const label = String(node.textContent || node.getAttribute('aria-label') || '')
              .replace(/\s+/g, ' ').trim().toLowerCase();
            if (expectedLabels.has(label) && !overlapsEditor(node) && accept(node)) return true;
          }
          if (++inspected >= 120) break;
        }
        return false;
      };
      const markFilteredCards = (root) => {
        const selector = 'article, [role="article"], [data-testid*="suggested" i], [data-testid*="sponsored" i], [data-testid*="ad-container" i]';
        const scope = root.closest?.('article, [role="article"]') || root.closest?.(selector + ', [data-vigil-hidden-feature]') || root;
        const candidates = [...(scope.matches?.(selector + ', [data-vigil-hidden-feature]') ? [scope] : []),
          ...scope.querySelectorAll(selector)];
        const cards = new Set([...candidates].map(node => node.closest('article, [role="article"]') || node));
        for (const card of cards) {
          const outsideAccounts = node => !inAccountRecommendation(node, card);
          const tagged = selector => card.matches(selector) || card.querySelector(selector);
          if (featureState('ads') !== 'available' && (tagged('[data-testid*="sponsored" i], [data-testid*="ad-container" i]')
              || exactLeafLabel(card, ['sponsored']))) {
            card.dataset.vigilHiddenFeature = 'ads';
          } else if (featureState('suggested') !== 'available' && (
              exactLeafLabel(card, ['suggested posts', 'suggested reels', 'because you watched', 'because you follow'])
              || exactLeafLabel(card, ['suggested for you', 'suggestions for you'], outsideAccounts)
              || [card, ...card.querySelectorAll('[data-testid*="suggested" i], a[href*="/explore/people/suggested"]')]
                .some(node => node.matches('[data-testid*="suggested" i], a[href*="/explore/people/suggested"]') && outsideAccounts(node)))) {
            card.dataset.vigilHiddenFeature = 'suggested';
          } else if (['ads', 'suggested'].includes(card.dataset.vigilHiddenFeature)) {
            delete card.dataset.vigilHiddenFeature;
          }
        }
      };
      // A normal follow is not proof of a social relationship. Home cards stay
      // fail-closed until Instagram's same-origin relationship data confirms
      // both directions: the viewer follows the author and the author follows
      // the viewer. This is identity-based and deliberately has no item limit.
      const homeCards = () => [...document.querySelectorAll('article, [role="article"]')]
        .filter((card) => !card.closest('nav, [role="navigation"], [role="dialog"], [aria-modal="true"]'));
      let homeScrollAnchorDepth = 0;
      const homeScrollContainer = (card) => {
        for (let node = card.parentElement; node && node !== document.body
            && node !== document.documentElement; node = node.parentElement) {
          if (/^(auto|scroll)$/.test(getComputedStyle(node).overflowY)
              && node.scrollHeight > node.clientHeight) return node;
        }
        return document.scrollingElement;
      };
      const withHomeScrollAnchor = (update) => {
        // WebKit does not retain a reading anchor when a previously concealed
        // friend post appears above it. Compensate only our synchronous filter
        // updates; never monitor ordinary scrolling or set a carousel index.
        if (homeScrollAnchorDepth || instagramRoute() !== 'feed') return update();
        const anchors = homeCards().filter((card) =>
          ['friend', 'self'].includes(card.dataset.vigilInstagramHomeRelationship)
        ).map((card) => {
          const scroller = homeScrollContainer(card);
          const bounds = card.getBoundingClientRect();
          const viewport = scroller === document.scrollingElement
            ? { top: 0, bottom: innerHeight } : scroller?.getBoundingClientRect();
          return { card, scroller, top: bounds.top, author: homeCardAuthor(card),
            visible: viewport && bounds.height > 0 && bounds.bottom > viewport.top && bounds.top < viewport.bottom };
        }).filter((anchor) => anchor.visible).slice(0, 3);
        homeScrollAnchorDepth += 1;
        try { return update(); }
        finally {
          homeScrollAnchorDepth -= 1;
          const anchor = anchors.find(({ card, scroller, author }) => card.isConnected && scroller?.isConnected
            && homeScrollContainer(card) === scroller && author && homeCardAuthor(card) === author
            && ['friend', 'self'].includes(card.dataset.vigilInstagramHomeRelationship)
            && card.getBoundingClientRect().height > 0);
          if (anchor) {
            const delta = anchor.card.getBoundingClientRect().top - anchor.top;
            if (Math.abs(delta) > 1) anchor.scroller.scrollTop += delta;
          }
        }
      };
      const homeCardIdentities = new WeakMap();
      const homeCardStableRelationships = new WeakMap();
      const homeCardRefreshTimers = new WeakMap();
      const homeFeedRegionRefreshTimers = new WeakMap();
      const friendshipCache = new Map();
      const friendshipChecks = new Map();
      const normalizedUsername = (value) => String(value || '').trim().replace(/^@/, '').toLowerCase();
      // Native settings are serialized into this closure, never read from page storage.
      // Exceptions authorize only named authors; they never become cached friendships.
      const informationalAccounts = new Set(/* VIGIL_INFORMATIONAL_ACCOUNTS */ []);
      const isInformationalAccount = (username) => informationalAccounts.has(normalizedUsername(username));
      const canViewAccount = async (username) => isInformationalAccount(username)
        || await fetchMutualFriendship(username);
      const viewerID = (() => {
        try {
          return decodeURIComponent(
            document.cookie.match(/(?:^|;\s*)ds_user_id=([^;]+)/)?.[1] || ''
          );
        } catch (_) { return ''; }
      })();
      // A viewer-scoped local cache survives relaunches. If Instagram hides the
      // viewer identity cookie, fall back to this WKWebView session so cached
      // relationships can never cross accounts.
      const friendshipStorage = viewerID ? localStorage : sessionStorage;
      const friendshipCacheKey = `vigil.instagram.mutual-friendships.v1:${viewerID || 'session'}`;
      const friendshipCacheTTL = 6 * 60 * 60 * 1000;
      let viewerUsername = '';
      const csrfToken = (() => {
        try {
          return decodeURIComponent(
            document.cookie.match(/(?:^|;\s*)csrftoken=([^;]+)/)?.[1] || ''
          );
        } catch (_) { return ''; }
      })();
      try {
        const saved = JSON.parse(friendshipStorage.getItem(friendshipCacheKey) || '{}');
        const now = Date.now();
        Object.entries(saved).forEach(([username, record]) => {
          if (typeof record?.mutual === 'boolean'
              && Number.isFinite(record?.checkedAt)
              && now - record.checkedAt < friendshipCacheTTL) {
            friendshipCache.set(username, record.mutual);
          }
        });
      } catch (_) {}
      const persistFriendship = (username, mutual, checkedAt = Date.now()) => {
        try {
          const now = Date.now();
          const saved = JSON.parse(friendshipStorage.getItem(friendshipCacheKey) || '{}');
          const fresh = Object.fromEntries(Object.entries(saved).filter(([, record]) => (
            typeof record?.mutual === 'boolean'
            && Number.isFinite(record?.checkedAt)
            && now - record.checkedAt < friendshipCacheTTL
          )));
          fresh[username] = { mutual, checkedAt };
          friendshipStorage.setItem(friendshipCacheKey, JSON.stringify(fresh));
        } catch (_) {}
      };
      const homeCardAuthor = (article) => {
        // A mention of the previous friend in a recycled card's caption is
        // not its author. Prefer the actual header, even while it is empty.
        const header = article.querySelector('header');
        const links = (header || article).querySelectorAll?.('a[href]') || [];
        for (const link of links) {
          let path = '';
          try { path = new URL(link.href, location.href).pathname; } catch (_) { continue; }
          const pieces = path.split('/').filter(Boolean);
          if (pieces.length !== 1) continue;
          const username = normalizedUsername(pieces[0]);
          if (!username || [
            'accounts', 'direct', 'explore', 'reel', 'reels', 'stories'
          ].includes(username)) continue;
          return username;
        }
        return '';
      };
      const relationshipBoolean = (...values) => {
        for (const value of values) {
          if (typeof value === 'boolean') return value;
        }
        return null;
      };
      const relationshipFromUser = (user) => {
        if (!user || typeof user !== 'object') return null;
        const status = user.friendship_status || user.friendship || user;
        const viewerFollows = relationshipBoolean(
          status.following,
          status.is_following,
          user.followed_by_viewer
        );
        const followsViewer = relationshipBoolean(
          status.followed_by,
          status.is_followed_by,
          user.follows_viewer
        );
        if (typeof viewerFollows !== 'boolean' || typeof followsViewer !== 'boolean') return null;
        return viewerFollows && followsViewer;
      };
      // Bounded local diagnostics contain schema/status counters only. Never
      // persist account names, cookies, tokens, URLs, or response bodies.
      const friendshipDiagnostics = { version: 2, startedAt: Date.now(), events: [] };
      const recordFriendshipDiagnostic = (stage, detail = {}) => {
        friendshipDiagnostics.events.push({ stage, ...detail });
        friendshipDiagnostics.events = friendshipDiagnostics.events.slice(-80);
        try { localStorage.setItem('vigil.instagram.friendship-diagnostics.v2', JSON.stringify(friendshipDiagnostics)); } catch (_) {}
      };
      recordFriendshipDiagnostic('start');
      const instagramRequestHeaders = () => ({
        Accept: '*/*',
        'X-IG-App-ID': '936619743392459',
        ...(csrfToken ? { 'X-CSRFToken': csrfToken } : {})
      });
      const instagramLookupTimeoutMilliseconds = 4000;
      const withInstagramLookupDeadline = async (task) => {
        let timeout = 0;
        const deadline = new Promise((_, reject) => {
          timeout = setTimeout(
            () => reject(new Error('Instagram lookup timed out')),
            instagramLookupTimeoutMilliseconds
          );
        });
        try { return await Promise.race([Promise.resolve().then(task), deadline]); }
        finally { clearTimeout(timeout); }
      };
      const fetchInstagramJSON = async (path) => {
        const controller = new AbortController();
        const request = (async () => {
          const response = await fetch(path, {
            credentials: 'same-origin',
            headers: instagramRequestHeaders(),
            signal: controller.signal
          });
          if (!response.ok) {
            recordFriendshipDiagnostic('rest-failed', { status: response.status });
            throw new Error(`Instagram lookup returned ${response.status}`);
          }
          return response.json();
        })();
        try {
          return await withInstagramLookupDeadline(() => request);
        } catch (error) {
          controller.abort();
          throw error;
        }
      };
      const instagramRuntimeAPI = () => {
        if (typeof window.require !== 'function') return null;
        try {
          const module = window.require('PolarisInstapi');
          return module?.default || module || null;
        } catch (_) {
          return null;
        }
      };
      const fetchInstagramRuntimeJSON = async (method, path, options) => {
        const api = instagramRuntimeAPI();
        const operation = method === 'POST' ? api?.apiPost : api?.apiGet;
        if (!api) recordFriendshipDiagnostic('batch-module-unavailable');
        if (typeof operation !== 'function') {
          throw new Error('Instagram request runtime is unavailable');
        }
        return withInstagramLookupDeadline(() => operation.call(api, path, options));
      };
      const instagramModule = (name) => {
        if (typeof window.require !== 'function') return null;
        try {
          const module = window.require(name);
          return module?.default || module;
        } catch (_) { return null; }
      };
      const instagramModuleLoads = new Map();
      const loadInstagramModule = async (name) => {
        const loaded = instagramModule(name);
        if (loaded) return loaded;
        if (!instagramModuleLoads.has(name)) {
          const bootloader = instagramModule('Bootloader');
          const promise = typeof bootloader?.loadModules === 'function'
            ? withInstagramLookupDeadline(() => new Promise((resolve) => {
              bootloader.loadModules([name], (module) => resolve(module?.default || module), 'VigilInstagramFriendship');
            })).catch(() => null)
            : Promise.resolve(null);
          instagramModuleLoads.set(name, promise);
        }
        const pending = instagramModuleLoads.get(name);
        const result = await pending;
        if (!result && instagramModuleLoads.get(name) === pending) instagramModuleLoads.delete(name);
        return result;
      };
      const exactInstagramUser = (entries, username) => {
        for (const entry of entries || []) {
          const user = entry?.user || entry;
          if (normalizedUsername(user?.username) === username) return user;
        }
        throw new Error('Instagram search omitted the requested user');
      };
      const instagramSearchUser = async (username) => {
        // Current Instagram search is a Relay query. Reuse the loaded client's
        // operation and authenticated environment rather than pinning a query
        // ID or depending on the retired REST search working first.
        const [relay, environment, query] = await Promise.all([
          loadInstagramModule('CometRelay'), loadInstagramModule('PolarisRelayEnvironment'),
          loadInstagramModule('PolarisSearchBoxRefetchableQuery.graphql')
        ]);
        recordFriendshipDiagnostic('modules', { relay: !!relay?.fetchQuery, environment: !!environment, query: !!query });
        if (relay?.fetchQuery && environment && query?.operation?.selections && query?.fragment) {
          try {
            // fetchQuery reads query.fragment, not query.operation. Instagram's
            // reader fragment contains only fragment spreads, so the ordinary
            // result is a masked reference with no `users` field. Read the
            // fields already present in the existing normalization operation;
            // keep its persisted query, network selections and variables intact.
            const readerQuery = { ...query, fragment: {
              ...query.fragment, selections: query.operation.selections
            } };
            const payload = await withInstagramLookupDeadline(() => relay.fetchQuery(environment, readerQuery, {
              data: { context: 'blended', include_reel: 'true', query: username, search_surface: 'web_top_search' },
              hasQuery: true
            }, { fetchPolicy: 'network-only' }).toPromise());
            const users = payload?.xdt_api__v1__fbsearch__topsearch_connection?.users;
            recordFriendshipDiagnostic('relay-result', { users: Array.isArray(users) ? users.length : -1 });
            return exactInstagramUser(users, username);
          } catch (error) { recordFriendshipDiagnostic('relay-failed', { error: String(error?.name || 'Error') }); }
        }
        const queryString = new URLSearchParams({
          context: 'blended', include_reel: 'true', query: username, search_surface: 'web_top_search'
        });
        const payload = await fetchInstagramJSON(`/api/v1/web/search/topsearch/?${queryString}`);
        return exactInstagramUser(payload?.users || payload?.data?.users, username);
      };
      // Relay's `id` can be an opaque node ID; friendship endpoints require pk.
      const instagramUserID = (user) => user?.pk || user?.pk_id || user?.id || '';
      const instagramFriendshipForUser = async (user) => {
        const known = relationshipFromUser(user);
        if (known !== null) return known;
        const userID = instagramUserID(user);
        if (!userID) throw new Error('Instagram omitted the user ID');
        // The current client uses this token-aware batch POST. Try it even
        // when search had no friendship fields or the old GET returns an
        // incomplete (HTTP 200) response, not only when that GET throws.
        try {
          await loadInstagramModule('PolarisInstapi');
          const payload = await fetchInstagramRuntimeJSON('POST', '/api/v1/friendships/show_many/', {
            body: { user_ids: String(userID) }
          });
          const statuses = payload?.data?.friendship_statuses || payload?.friendship_statuses || {};
          const mutual = relationshipFromUser(statuses[String(userID)]);
          recordFriendshipDiagnostic('batch-result', { complete: mutual !== null, mutual });
          if (mutual !== null) return mutual;
        } catch (error) { recordFriendshipDiagnostic('batch-failed', { error: String(error?.name || 'Error') }); }
        const payload = await fetchInstagramJSON(`/api/v1/friendships/show/${encodeURIComponent(userID)}/`);
        const mutual = relationshipFromUser(payload?.data || payload);
        if (mutual === null) throw new Error('relationship lookup omitted mutual-follow fields');
        return mutual;
      };
      const instagramProfileDocumentUser = async (username) => {
        // A profile document is a last-resort identity source when legacy
        // search/profile APIs have been retired or throttled. Parse only inert
        // server JSON and require the exact username; never execute its scripts
        // or infer friendship from a follow button, caption, or account name.
        const controller = new AbortController();
        try {
          const html = await withInstagramLookupDeadline(async () => {
            const response = await fetch(`/${encodeURIComponent(username)}/`, {
              credentials: 'same-origin', signal: controller.signal
            });
            if (!response.ok) throw new Error('Instagram profile document unavailable');
            return response.text();
          });
          const doc = new DOMParser().parseFromString(html, 'text/html');
          let identity = null;
          for (const script of doc.querySelectorAll('script[type="application/json"]')) {
            let root;
            try { root = JSON.parse(script.textContent); } catch (_) { continue; }
            const pending = [root];
            for (let inspected = 0; pending.length && inspected < 20000; inspected += 1) {
              const value = pending.pop();
              if (!value || typeof value !== 'object') continue;
              if (normalizedUsername(value.username) === username) {
                if (relationshipFromUser(value) !== null) return value;
                if (instagramUserID(value)) identity = value;
              }
              for (const child of Object.values(value)) {
                if (child && typeof child === 'object') pending.push(child);
              }
            }
          }
          if (identity) return identity;
          throw new Error('Instagram profile omitted the requested user');
        } finally { controller.abort(); }
      };
      const currentMutualFriendship = async (username) => {
        const loaders = [
          () => instagramSearchUser(username),
          async () => {
            const payload = await fetchInstagramJSON(
              `/api/v1/users/web_profile_info/?username=${encodeURIComponent(username)}`
            );
            return exactInstagramUser([payload?.data?.user || payload?.user], username);
          },
          () => instagramProfileDocumentUser(username)
        ];
        for (const loadUser of loaders) {
          try { return await instagramFriendshipForUser(await loadUser()); } catch (_) {}
        }
        throw new Error('Instagram could not verify the relationship');
      };
      const friendshipLookupQueue = [];
      const maxConcurrentFriendshipLookups = 3;
      let activeFriendshipLookups = 0;
      const friendshipRecovery = new Map();
      let friendshipRecoveryTimer = 0;
      const scheduleFriendshipRecovery = () => {
        clearTimeout(friendshipRecoveryTimer);
        friendshipRecoveryTimer = 0;
        const next = Math.min(...[...friendshipRecovery.values()]
          .filter(entry => entry.attempts <= 3).map(entry => entry.retryAt));
        if (Number.isFinite(next)) friendshipRecoveryTimer = setTimeout(
          () => retryUnavailableFriendships(), Math.max(0, next - Date.now()));
      };
      const drainFriendshipLookupQueue = () => {
        while (activeFriendshipLookups < maxConcurrentFriendshipLookups
            && friendshipLookupQueue.length) {
          const entry = friendshipLookupQueue.shift();
          activeFriendshipLookups += 1;
          void entry.task().then(entry.resolve, entry.reject).finally(() => {
            activeFriendshipLookups -= 1;
            drainFriendshipLookupQueue();
          });
        }
      };
      const withFriendshipLookupSlot = (task) => new Promise((resolve, reject) => {
        friendshipLookupQueue.push({ task, resolve, reject });
        drainFriendshipLookupQueue();
      });
      const fetchMutualFriendship = async (username) => {
        const cached = friendshipCache.get(username);
        if (typeof cached === 'boolean') return cached;
        if (friendshipChecks.has(username)) return friendshipChecks.get(username);
        const check = withFriendshipLookupSlot(async () => {
          for (let attempt = 0; attempt < 2; attempt += 1) {
            try {
              const mutual = await currentMutualFriendship(username);
              if (typeof mutual !== 'boolean') {
                throw new Error('relationship lookup omitted mutual-follow fields');
              }
              recordFriendshipDiagnostic('verified', { mutual });
              friendshipRecovery.delete(username);
              friendshipCache.set(username, mutual);
              persistFriendship(username, mutual);
              return mutual;
            } catch (_) {
              if (attempt === 0) {
                await new Promise((resolve) => setTimeout(resolve, 250));
                continue;
              }
            }
          }
          // A transport or schema failure is not evidence that two people are
          // not friends. Keep the surface concealed without poisoning the
          // viewer-scoped cache with a false negative.
          recordFriendshipDiagnostic('unavailable');
          const attempts = (friendshipRecovery.get(username)?.attempts || 0) + 1;
          friendshipRecovery.set(username, { ...friendshipRecovery.get(username), attempts,
            retryAt: Date.now() + 5000 * 3 ** Math.min(attempts - 1, 2) });
          scheduleFriendshipRecovery();
          return null;
        });
        friendshipChecks.set(username, check);
        try { return await check; }
        finally { friendshipChecks.delete(username); }
      };
      let finishEmptyFeedRecovery = null;
      const friendsStateID = 'vigil-instagram-friends-empty';
      const removeFriendsState = () => {
        finishEmptyFeedRecovery?.(true);
        document.getElementById(friendsStateID)?.remove();
      };
      const renderFriendsState = (mode) => {
        const mainSelector = 'main, [role="main"]';
        const rail = document.querySelector('[data-vigil-instagram-story-rail="true"]');
        const main = rail?.closest(mainSelector) || document.querySelector(mainSelector);
        if (!main) return;
        let state = document.getElementById(friendsStateID);
        if (!state) {
          if (!document.getElementById('vigil-instagram-friends-style')) {
            const style = document.createElement('style');
            style.id = 'vigil-instagram-friends-style';
            style.textContent = `
              html[data-vigil-instagram-home-filter="true"] :is(main, [role="main"]):has(#vigil-instagram-friends-empty) {
                justify-content: flex-start !important;
              }
              #vigil-instagram-friends-empty {
                --vigil-post-divider: rgb(128 128 128 / 18%);
                --vigil-post-shape: rgb(128 128 128 / 22%);
                box-sizing: border-box;
                width: 100%;
                max-width: 470px;
                min-width: 0;
                flex: 0 0 auto;
                margin: 0 auto;
                border-bottom: 1px solid var(--vigil-post-divider);
              }
              #vigil-instagram-friends-empty::before,
              #vigil-instagram-friends-empty::after {
                content: '';
                display: block;
              }
              #vigil-instagram-friends-empty::before {
                height: 48px;
                background:
                  radial-gradient(circle closest-side, var(--vigil-post-shape) 96%, transparent) 12px center / 30px 30px no-repeat,
                  linear-gradient(var(--vigil-post-shape), var(--vigil-post-shape)) 50px center / 78px 7px no-repeat;
              }
              #vigil-instagram-friends-empty::after {
                height: 62px;
                background:
                  radial-gradient(circle closest-side, var(--vigil-post-shape) 96%, transparent) 12px 12px / 18px 18px no-repeat,
                  radial-gradient(circle closest-side, var(--vigil-post-shape) 96%, transparent) 43px 12px / 18px 18px no-repeat,
                  radial-gradient(circle closest-side, var(--vigil-post-shape) 96%, transparent) 74px 12px / 18px 18px no-repeat,
                  radial-gradient(circle closest-side, var(--vigil-post-shape) 96%, transparent) right 12px top 12px / 18px 18px no-repeat,
                  linear-gradient(var(--vigil-post-shape), var(--vigil-post-shape)) 12px 43px / 116px 6px no-repeat;
              }
              #vigil-instagram-friends-empty > div {
                box-sizing: border-box;
                width: 100%;
                aspect-ratio: 4 / 5;
                /* Leave room for Stories, the post rows, and bottom navigation. */
                max-height: max(180px, calc(100svh - 330px));
                border-block: 1px solid var(--vigil-post-divider);
                background: rgb(128 128 128 / 9%);
              }
            `;
            document.documentElement.appendChild(style);
          }
          state = document.createElement('div');
          state.id = friendsStateID;
          state.setAttribute('aria-hidden', 'true');
          state.append(document.createElement('div'));
        }
        // The card is a sibling of the feed stream so the entire unverified
        // stream can remain closed underneath it, including recycled content.
        let slot = homeCards().find((card) => main.contains(card))
          || main.querySelector('[data-vigil-instagram-feed-region]');
        for (let parent = slot?.parentElement; parent && parent !== main; parent = parent.parentElement) {
          if (parent.hasAttribute('data-vigil-instagram-feed-region')) slot = parent;
        }
        if (slot) {
          if (state.nextElementSibling !== slot) slot.before(state);
        } else if (rail && rail !== main) {
          if (rail.nextElementSibling !== state) rail.after(state);
        } else if (!main.contains(state)) {
          main.append(state);
        }
        if (state.dataset.vigilState !== mode) state.dataset.vigilState = mode;
      };
      window.__vigilResetFriendsFeedForRefresh = () => {
        if (instagramRoute() !== 'feed' || !document.getElementById(friendsStateID)) return;
        finishEmptyFeedRecovery?.(true);
        renderFriendsState('refreshing');
      };
      // Give the current document a chance to recover its verified content
      // before asking WebKit to replace the feed and its native Story queue.
      window.__vigilRecoverEmptyFriendsFeed = async () => {
        const state = document.getElementById(friendsStateID);
        if (instagramRoute() !== 'feed' || state?.dataset.vigilState === 'refreshing') return true;
        if (!state) return false; // A populated Home uses the normal origin reload.
        renderFriendsState('refreshing');
        syncNativeStoryTray();
        const candidates = new Set([...homeCards().map(card => homeCardAuthor(card)),
          ...homeStoryControls().map(control => storyAuthor(control)),
          ...(nativeStoryTray?.owners || []).map(owner => owner.username)]);
        const viewer = discoverViewerUsername();
        const hasPending = [...candidates].some(name => name && name !== viewer
          && !friendshipCache.has(name) && !isInformationalAccount(name));
        const recovered = new Promise(resolve => {
          const timeout = setTimeout(() => finishEmptyFeedRecovery?.(false), hasPending ? instagramLookupTimeoutMilliseconds : 0);
          finishEmptyFeedRecovery = restored => {
            clearTimeout(timeout);
            finishEmptyFeedRecovery = null;
            resolve(restored);
          };
        });
        // Resume interrupted pagination at its saved cursor. A finished pass
        // can be repeated to discover friendships that have since changed.
        if (!followListBusy && !followListRetry) homeFollowLists = null;
        clearTimeout(followListRetry);
        followListRetry = 0;
        followListFailures = 0;
        void verifyHomeFollowLists();
        retryUnavailableFriendships(true);
        scheduleScan();
        if (await recovered || instagramRoute() !== 'feed' || !state.isConnected) return true;
        renderFriendsState('empty');
        if (document.hidden) return true;
        // On the origin reload, recheck old denials for accounts actually on
        // Home. The current document keeps enforcing its existing decisions.
        if (sameStoryViewer()) {
          try {
            const saved = JSON.parse(friendshipStorage.getItem(friendshipCacheKey) || '{}');
            let changed = false;
            for (const name of candidates) {
              if (saved[name]?.mutual !== false) continue;
              delete saved[name];
              changed = true;
            }
            if (changed) friendshipStorage.setItem(friendshipCacheKey, JSON.stringify(saved));
          } catch (_) {}
        }
        return false;
      };
      window.__vigilRestoreFriendsFeedAfterRefreshFailure = () => {
        if (instagramRoute() !== 'feed') return;
        if (document.getElementById(friendsStateID)?.dataset.vigilState === 'refreshing') {
          renderFriendsState('empty');
        }
        window.__vigilBridge?.({ type: 'documentReady' });
        lastSurface = '';
        reportSurface();
      };
      const reconcileFriendsEmptyState = () => {
        reconcileHomeFeedRegions();
        if (instagramRoute() !== 'feed') {
          removeFriendsState();
          return;
        }
        const articles = homeCards().filter((card) => !card.hasAttribute('data-vigil-hidden-feature'));
        const hasFriend = articles.some((article) => (
          ['friend', 'self'].includes(article.dataset.vigilInstagramHomeRelationship)
        ));
        const summary = {};
        articles.forEach((article) => {
          const state = article.dataset.vigilInstagramHomeRelationship || 'unknown';
          summary[state] = (summary[state] || 0) + 1;
        });
        if (JSON.stringify(friendshipDiagnostics.home) !== JSON.stringify(summary)) {
          friendshipDiagnostics.home = summary;
          recordFriendshipDiagnostic('home');
        }
        if (hasFriend) {
          removeFriendsState();
          return;
        }
        if (document.getElementById(friendsStateID)?.dataset.vigilState !== 'refreshing') {
          renderFriendsState('empty');
        }
      };
      const classifyHomeCard = (article, settleMissingIdentity = false) => withHomeScrollAnchor(() => {
        if (!(article instanceof Element) || article.hasAttribute('data-vigil-hidden-feature')) return;
        const previousIdentity = homeCardIdentities.get(article) || '';
        const username = homeCardAuthor(article, previousIdentity);
        const refreshTimer = homeCardRefreshTimers.get(article);
        if (username === previousIdentity && refreshTimer) {
          clearTimeout(refreshTimer);
          homeCardRefreshTimers.delete(article);
        }
        const stableRelationship = homeCardStableRelationships.get(article);
        if (!settleMissingIdentity && previousIdentity && username !== previousIdentity
            && ['friend', 'self'].includes(stableRelationship)) {
          article.dataset.vigilInstagramHomeRelationship = 'refreshing';
          if (!refreshTimer) {
            const timer = setTimeout(() => {
              homeCardRefreshTimers.delete(article);
              if (article.isConnected
                  && article.dataset.vigilInstagramHomeRelationship === 'refreshing') {
                classifyHomeCard(article, true);
                reconcileFriendsEmptyState();
              }
            }, 160);
            homeCardRefreshTimers.set(article, timer);
          }
          return;
        }
        if (username && username === discoverViewerUsername()) {
          homeCardIdentities.set(article, username);
          homeCardStableRelationships.set(article, 'self');
          article.dataset.vigilInstagramHomeAuthor = username;
          article.dataset.vigilInstagramHomeRelationship = 'self';
          return;
        }
        if (!username) {
          if (refreshTimer) clearTimeout(refreshTimer);
          homeCardRefreshTimers.delete(article);
          homeCardIdentities.delete(article);
          homeCardStableRelationships.delete(article);
          delete article.dataset.vigilInstagramHomeAuthor;
          article.dataset.vigilInstagramHomeRelationship = 'other';
          return;
        }
        if (friendshipCache.get(username) === true) {
          homeCardIdentities.set(article, username);
          homeCardStableRelationships.set(article, 'friend');
          article.dataset.vigilInstagramHomeAuthor = username;
          article.dataset.vigilInstagramHomeRelationship = 'friend';
          return;
        }
        if (previousIdentity === username
            && ['friend', 'self'].includes(homeCardStableRelationships.get(article))) {
          const stableRelationship = homeCardStableRelationships.get(article);
          article.dataset.vigilInstagramHomeAuthor = username;
          article.dataset.vigilInstagramHomeRelationship = stableRelationship;
          return;
        }
        if (homeCardIdentities.get(article) === username
            && article.dataset.vigilInstagramHomeAuthor === username
            && ['friend', 'other', 'pending', 'unavailable'].includes(
              article.dataset.vigilInstagramHomeRelationship || ''
            )) return;
        homeCardStableRelationships.delete(article);
        article.dataset.vigilInstagramHomeAuthor = username;
        homeCardIdentities.set(article, username);
        article.dataset.vigilInstagramHomeRelationship = 'pending';
        void canViewAccount(username).then((mutual) => withHomeScrollAnchor(() => {
          if (!article.isConnected || homeCardAuthor(article, username) !== username
              || article.dataset.vigilInstagramHomeAuthor !== username) return;
          const relationship = username === discoverViewerUsername()
            ? 'self'
            : (friendshipCache.get(username) ?? mutual) === true ? 'friend' : mutual === false ? 'other' : 'unavailable';
          article.dataset.vigilInstagramHomeRelationship = relationship;
          if (['friend', 'self'].includes(relationship)) {
            homeCardStableRelationships.set(article, relationship);
          } else {
            homeCardStableRelationships.delete(article);
          }
          reconcileFriendsEmptyState();
        }));
      });
      const validInstagramUsername = (value) => {
        const username = normalizedUsername(value);
        return /^[a-z0-9._]{1,30}$/.test(username) ? username : '';
      };
      const discoverViewerUsername = () => {
        if (viewerUsername) return viewerUsername;
        const controls = document.querySelectorAll([
          'nav a[href][aria-label*="profile" i]',
          '[role="navigation"] a[href][aria-label*="profile" i]',
          'a[href] svg[aria-label="Profile" i]'
        ].join(', '));
        for (const candidate of controls) {
          const link = candidate instanceof HTMLAnchorElement ? candidate : candidate.closest('a[href]');
          if (!link) continue;
          try {
            const pieces = new URL(link.href, location.href).pathname.split('/').filter(Boolean);
            if (pieces.length !== 1) continue;
            const username = validInstagramUsername(pieces[0]);
            if (username) {
              viewerUsername = username;
              return viewerUsername;
            }
          } catch (_) {}
        }
        return '';
      };
      let viewerUsernameCheck = null;
      const hydrateViewerUsername = () => {
        if (discoverViewerUsername()) return Promise.resolve(viewerUsername);
        if (viewerUsernameCheck) return viewerUsernameCheck;
        viewerUsernameCheck = fetchInstagramJSON('/api/v1/accounts/current_user/?edit=true')
          .then((payload) => {
            const username = validInstagramUsername(
              payload?.user?.username || payload?.username || payload?.data?.user?.username
            );
            if (username) viewerUsername = username;
            return viewerUsername;
          })
          .catch(() => '')
          .finally(() => { viewerUsernameCheck = null; });
        return viewerUsernameCheck;
      };
      const storyAuthor = (control) => {
        if (control instanceof HTMLAnchorElement) {
          try {
            const url = new URL(control.href, location.href);
            const pieces = url.pathname.split('/').filter(Boolean);
            if (pieces[0]?.toLowerCase() === 'stories') {
              const fromPath = validInstagramUsername(pieces[1]);
              if (fromPath) return fromPath;
            }
          } catch (_) {}
        }
        for (const image of control.querySelectorAll('img[alt]')) {
          const alt = String(image.getAttribute('alt') || '').replace(/\s+/g, ' ').trim();
          const possessive = alt.match(/^(.+?)(?:'s|’s) profile picture(?:\b|$)/i);
          if (possessive) {
            const fromPossessive = validInstagramUsername(possessive[1]);
            if (fromPossessive) return fromPossessive;
          }
          const described = alt.match(/^profile picture of ([a-z0-9._]{1,30})(?:\b|$)/i);
          if (described) return validInstagramUsername(described[1]);
        }
        const labels = [
          control.getAttribute('aria-label'),
          ...[...control.querySelectorAll('[aria-label]')].slice(0, 12)
            .map((node) => node.getAttribute('aria-label'))
        ];
        for (const value of labels) {
          const label = String(value || '').replace(/\s+/g, ' ').trim();
          const possessive = label.match(/(?:^|\s)([a-z0-9._]{1,30})(?:'s|’s) story(?:\b|$)/i);
          if (possessive) return validInstagramUsername(possessive[1]);
          const status = label.match(/^([a-z0-9._]{1,30}),? (?:unseen|seen) story(?:\b|$)/i);
          if (status) return validInstagramUsername(status[1]);
        }
        const textCandidates = [control, ...control.querySelectorAll('span, [dir="auto"]')];
        for (const node of textCandidates.slice(0, 24)) {
          const username = validInstagramUsername(
            String(node.textContent || '').replace(/\s+/g, ' ').trim()
          );
          if (username) return username;
        }
        return '';
      };
      // Filter the signed-in client's Story queue before it virtualizes the row.
      // An optimistic Relay update is replayed over fresh server data, including
      // watched Stories. Instagram still owns its portraits, item IDs and player.
      let nativeStoryTray = null;
      const sameStoryViewer = () => /^\d+$/.test(viewerID)
        && document.cookie.match(/(?:^|;\s*)ds_user_id=(\d+)(?:;|$)/)?.[1] === viewerID;
      const storyTrayPrincipals = (reels) => reels.map(reel => {
        const user = reel?.getLinkedRecord('user');
        const id = String(user?.getValue('pk') || '');
        const username = validInstagramUsername(user?.getValue('username'));
        return /^\d+$/.test(id) && username ? { id, username } : null;
      });
      const refreshNativeStoryTray = tray => {
        if (tray !== nativeStoryTray || !sameStoryViewer()) return;
        // Publishing a larger list while someone is watching can reorder
        // Instagram's active player. Apply newly proven owners on return Home.
        if (tray.update && instagramRoute() !== 'feed') { tray.dirty = true; return; }
        tray.dirty = false;
        const previous = tray.update;
        const update = { storeUpdater: store => {
          const record = store.get(tray.id);
          const reels = record?.getLinkedRecords('tray');
          if (!Array.isArray(reels)) return;
          const owners = storyTrayPrincipals(reels);
          const sameViewer = sameStoryViewer();
          const allowed = reels.filter((_, index) => {
            const owner = owners[index];
            return sameViewer && owner && (owner.id === viewerID || friendshipCache.get(owner.username) === true);
          });
          record.setLinkedRecords(allowed, 'tray');
          const next = owners.filter(Boolean);
          if (next.length !== tray.owners.length || next.some((owner, i) =>
            owner.id !== tray.owners[i].id || owner.username !== tray.owners[i].username)) {
            tray.owners = next;
            queueMicrotask(verifyHomeFollowLists);
          }
        }};
        tray.update = update;
        if (previous) tray.environment.replaceUpdate(previous, update);
        else tray.environment.applyUpdate(update);
      };
      // Keep the two directions separate. A Story in the tray, or an entry on
      // only one list, is never evidence of a mutual follow.
      const newFollowList = () => ({ users: new Map(), cursor: '', visited: new Set(), done: false });
      let homeFollowLists = null;
      let followListBusy = false;
      let followListChanged = false;
      let followListRetry = 0;
      let followListFailures = 0;
      const readFollowPage = async (kind, list) => {
        const params = new URLSearchParams({ count: '100' });
        if (list.cursor) params.set('max_id', list.cursor);
        const path = `/api/v1/friendships/${viewerID}/${kind}/?${params}`;
        let data;
        try {
          const payload = await fetchInstagramRuntimeJSON('GET', path);
          data = payload?.data || payload;
          if (!Array.isArray(data?.users)) throw new Error('Missing follow list');
        } catch (_) {
          // This authenticated GET can work before PolarisInstapi is ready.
          if (!sameStoryViewer()) return;
          data = await fetchInstagramJSON(path);
          data = data?.data || data;
          if (!Array.isArray(data?.users)) throw new Error('Missing follow list');
        }
        if (!sameStoryViewer()) return;
        for (const user of data.users) {
          const id = String(user?.pk || user?.pk_id || '');
          const name = validInstagramUsername(user?.username);
          if (/^\d+$/.test(id) && name) list.users.set(name, id);
        }
        const next = String(data.next_max_id || '');
        if ((!next && data.has_more === true) || (next && list.visited.has(next))) {
          throw new Error('Incomplete follow list pagination');
        }
        list.done = !next;
        if (next) list.visited.add(next);
        list.cursor = next;
      };
      const verifyHomeFollowLists = async () => {
        if (followListRetry || !sameStoryViewer() || instagramRoute() !== 'feed') return;
        if (followListBusy) { followListChanged = true; return; }
        const owners = new Map();
        for (const card of homeCards()) {
          const name = homeCardAuthor(card);
          if (name && !isInformationalAccount(name)) owners.set(name, '');
        }
        for (const owner of nativeStoryTray?.owners || []) {
          if (owner.id !== viewerID) owners.set(owner.username, owner.id);
        }
        for (const name of owners.keys()) {
          if (friendshipCache.has(name)) owners.delete(name);
        }
        if (!owners.size) return;
        if (!homeFollowLists || Date.now() - homeFollowLists.startedAt >= friendshipCacheTTL) {
          homeFollowLists = { startedAt: Date.now(), followers: newFollowList(), following: newFollowList(), batched: new Map() };
        }
        const lists = homeFollowLists;
        followListBusy = true;
        followListChanged = false;
        try {
          // The batch is a shortcut, not a prerequisite for using either list.
          const batch = [...owners].filter(([name, id]) => id && lists.batched.get(id) !== name);
          for (let offset = 0; offset < batch.length; offset += 50) {
            const group = batch.slice(offset, offset + 50);
            for (const [name, id] of group) lists.batched.set(id, name);
            try {
              const payload = await fetchInstagramRuntimeJSON('POST', '/api/v1/friendships/show_many/', {
                body: { user_ids: group.map(([, id]) => id).join(',') }
              });
              if (!sameStoryViewer()) return;
              const statuses = payload?.data?.friendship_statuses || payload?.friendship_statuses;
              for (const [name, id] of group) {
                const status = statuses?.[id];
                if (status?.following === false || status?.followed_by === false) {
                  friendshipCache.set(name, false);
                  persistFriendship(name, false);
                  owners.delete(name);
                  continue;
                }
                if (status?.following === true) lists.following.users.set(name, id);
                if (status?.followed_by === true) lists.followers.users.set(name, id);
              }
            } catch (_) { break; }
          }
          for (;;) {
            if (!sameStoryViewer() || Date.now() - lists.startedAt >= friendshipCacheTTL) return;
            let added = 0;
            for (const [name, trayID] of owners) {
              const id = lists.followers.users.get(name);
              if (id && (!trayID || trayID === id) && lists.following.users.get(name) === id) {
                if (!friendshipCache.has(name)) {
                  friendshipCache.set(name, true);
                  persistFriendship(name, true, lists.startedAt);
                  friendshipRecovery.delete(name);
                  added++;
                }
                owners.delete(name);
              }
            }
            if (added) {
              recordFriendshipDiagnostic('mutual-list-proof', { accounts: added });
              if (nativeStoryTray) refreshNativeStoryTray(nativeStoryTray);
              scheduleScan();
            }
            if (!owners.size || instagramRoute() !== 'feed') return;
            // Once one complete list excludes every candidate, the other
            // list cannot prove another match. Never persist absence as denial.
            const needed = ['followers', 'following'].filter(kind => {
              const other = kind === 'followers' ? lists.following : lists.followers;
              return !lists[kind].done && [...owners.keys()].some(name =>
                !lists[kind].users.has(name) && (!other.done || other.users.has(name)));
            });
            if (!needed.length) return;
            const results = await Promise.allSettled(needed.map(kind => readFollowPage(kind, lists[kind])));
            if (results.some(result => result.status === 'rejected')) throw new Error('Follow page unavailable');
            followListFailures = 0;
          }
        } catch (_) {
          recordFriendshipDiagnostic('follow-list-unavailable');
          const delay = Math.min(60000, 2000 * 2 ** Math.min(followListFailures++, 5));
          followListRetry = setTimeout(() => { followListRetry = 0; void verifyHomeFollowLists(); }, delay);
        } finally {
          followListBusy = false;
          if (followListChanged) queueMicrotask(verifyHomeFollowLists);
        }
      };
      const syncNativeStoryTray = () => {
        if (!sameStoryViewer()) return false;
        const environment = instagramModule('PolarisRelayEnvironment');
        if (typeof environment?.applyUpdate !== 'function' || typeof environment.replaceUpdate !== 'function') return false;
        try {
          const source = environment.getStore().getSource();
          const root = source.get('client:root');
          const field = Object.keys(root || {}).find(key => key.split('(')[0] === 'xdt_api__v1__feed__reels_tray');
          const id = root?.[field]?.__ref;
          const record = id && source.get(id);
          if (record?.__typename !== 'XDTMaterialTray' || !Array.isArray(record.tray?.__refs)) return false;
          if (nativeStoryTray?.id !== id || nativeStoryTray.environment !== environment) {
            const previous = nativeStoryTray;
            nativeStoryTray = { id, environment, owners: [] };
            if (previous?.update) previous.environment.revertUpdate(previous.update);
            refreshNativeStoryTray(nativeStoryTray);
          } else if (nativeStoryTray.dirty) {
            refreshNativeStoryTray(nativeStoryTray);
          }
          return true;
        } catch (_) { return false; }
      };
      const homeStoryItems = new WeakMap();
      const storyItemFor = (control) => {
        const semanticItem = control.closest('li, [role="listitem"]');
        const ownsOnlyThisControl = (candidate) => candidate
          && !candidate.matches('main, nav, header, [role="main"], [role="navigation"], [role="list"]')
          && [...candidate.querySelectorAll('a[href], button, [role="button"]')]
            .every((other) => other === control || control.contains(other));
        if (ownsOnlyThisControl(semanticItem)) return semanticItem;
        // Anonymous trays sometimes put every button directly in one div.
        // Hiding that parent hides the viewer's avatar and all its siblings.
        return ownsOnlyThisControl(control.parentElement) ? control.parentElement : control;
      };
      const clearStoryClassification = (control) => {
        const item = homeStoryItems.get(control);
        if (item) delete item.dataset.vigilInstagramStoryRelationship;
        homeStoryItems.delete(control);
        delete control.dataset.vigilInstagramStoryRelationship;
        delete control.dataset.vigilInstagramStoryAuthor;
        stagedHomeStoryRelationships.delete(control);
      };
      const isOwnStoryControl = (control) => {
        const labels = [
          control.getAttribute('aria-label'),
          control.textContent,
          // The native add-story button gives the avatar an empty alt and
          // includes its plus icon's title in the combined text content.
          ...[...control.children].filter(node => node.matches('span')).map(node => node.textContent),
          ...[...control.querySelectorAll('[aria-label]')].slice(0, 12)
            .map((node) => node.getAttribute('aria-label'))
        ].map((value) => String(value || '').replace(/\s+/g, ' ').trim().toLowerCase());
        const author = storyAuthor(control);
        const viewer = discoverViewerUsername();
        if (author && viewer && author !== viewer) return false;
        return Boolean(author && author === viewer)
          || labels.some((label) => label === 'your story'
          || label.startsWith('your story, ')
          || label === 'add to your story'
          || label === 'create story');
      };
      const isProfileControl = (control) => {
        if (control.matches('[aria-label="Profile" i], [aria-label="Your profile" i]')
            || control.querySelector('svg[aria-label="Profile" i]')) return true;
        const link = control.closest('a[href]') || control.querySelector('a[href]');
        if (!link) return false;
        try {
          const path = new URL(link.href, location.href).pathname.split('/').filter(Boolean);
          return path.length === 1 && Boolean(validInstagramUsername(path[0]))
            && !['stories', 'reels', 'reel', 'explore', 'accounts', 'direct'].includes(path[0]);
        } catch (_) { return false; }
      };
      const isRecommendationPortrait = control => {
        if (control.closest('a[href^="/stories/"], [aria-label="Stories" i]')
            || /\bstor(?:y|ies)\b/i.test(control.getAttribute('aria-label') || '')) return false;
        for (let group = control.parentElement; group; group = group.parentElement) {
          if (group.matches('main, body, nav, article, [role="main"], [role="list"], ul')
              || group.querySelectorAll('img').length !== 1) break;
          if (accountRecommendationGroup(group)) return true;
        }
        return false;
      };
      const isStoryControl = (control) => {
        if (control.querySelectorAll('img[alt*="profile picture" i]').length > 1) return false;
        if (isProfileControl(control) || isRecommendationPortrait(control)) {
          clearStoryClassification(control);
          control.dataset.vigilInstagramProfileControl = 'true';
          return false;
        }
        delete control.dataset.vigilInstagramProfileControl;
        if (control.matches('a[href^="/stories/"]') || isOwnStoryControl(control)) return true;
        if (!control.querySelector('img[alt*="profile picture" i]')) return false;
        const label = [control.getAttribute('aria-label'), control.textContent]
          .map((value) => String(value || '')).join(' ');
        if (/\bstor(?:y|ies)\b/i.test(label)) return true;
        if (control.closest('ul, [role="list"], [aria-label="Stories" i]')) return true;
        let ancestor = control.parentElement;
        for (let depth = 0; ancestor && ancestor !== document.body && depth < 6; depth += 1) {
          // A fully watched tray can start clipped instead of scrollable.
          // Its grey buttons often have only a username, without "story" in
          // the label. Recognize that compact portrait row before any gesture.
          const overflow = getComputedStyle(ancestor).overflowX;
          if ((/auto|scroll/.test(overflow) || (/hidden|clip/.test(overflow)
                && ancestor.getBoundingClientRect().height <= 200
                && !ancestor.querySelector('article, [role="article"], nav, [role="navigation"]')))
              && ancestor.querySelectorAll('img[alt*="profile picture" i]').length > 1) return true;
          ancestor = ancestor.parentElement;
        }
        return false;
      };
      const homeStoryControls = () => {
        if (instagramRoute() !== 'feed') return [];
        const controls = [...document.querySelectorAll([
          'a[href^="/stories/"]',
          ':is(main, [role="main"]) :is(button, [role="button"]):has(img)'
        ].join(', '))];
        const stories = controls.filter((control) => !control.closest('article, [role="article"], nav, [role="navigation"]')
          && isStoryControl(control));
        return stories.filter((control) => !stories.some((parent) => (
          parent !== control && parent.contains(control)
        )));
      };
      const stagedHomeStoryRelationships = new WeakMap();
      const storyRelationshipFlushDelay = 180;
      let storyRelationshipFlushTimer = 0;
      const storyRailClampFrames = new WeakMap();
      const boundStoryRails = new WeakSet();
      const movingStoryRails = new WeakSet();
      const touchingStoryRails = new WeakSet();
      const storyRailIdleTimers = new WeakMap();
      const storyRailLayouts = new WeakMap();
      const storyRailViewportStates = new WeakMap();
      let lastStoryRailViewportState = null;
      const rememberStoryRailViewport = (rail, controls = homeStoryControls()) => {
        if (!(rail instanceof HTMLElement) || !rail.isConnected) return null;
        const railRect = rail.getBoundingClientRect();
        const candidates = controls.map((control) => ({
          control,
          item: storyItemFor(control),
          username: storyAuthor(control)
        })).filter(({ item, username, control }) => username
          && ['self', 'friend'].includes(control.dataset.vigilInstagramStoryRelationship)
          && item instanceof HTMLElement)
          .map((candidate) => ({ ...candidate, rect: candidate.item.getBoundingClientRect() }))
          .filter(({ rect }) => rect.width > 0 && rect.right > railRect.left && rect.left < railRect.right)
          .sort((left, right) => Math.abs(left.rect.left - railRect.left)
            - Math.abs(right.rect.left - railRect.left));
        const anchor = candidates[0];
        // At the leading edge, preserve the edge itself, including an own
        // profile shortcut which need not have a story author/relationship.
        const atStart = Math.abs(rail.scrollLeft) <= 1;
        if (!anchor && !atStart) return null;
        const state = {
          atStart,
          username: anchor?.username || '',
          offset: anchor ? anchor.rect.left - railRect.left : 0,
          scrollLeft: rail.scrollLeft
        };
        storyRailViewportStates.set(rail, state);
        lastStoryRailViewportState = state;
        return state;
      };
      const restoreStoryRailViewport = (rail, controls, state, scrollBeforeLayout = rail.scrollLeft) => {
        if (!(rail instanceof HTMLElement) || !state) return false;
        if (state.atStart && Math.abs(scrollBeforeLayout - state.scrollLeft) <= 1) {
          rail.scrollLeft = 0;
          rememberStoryRailViewport(rail, controls);
          return true;
        }
        if (!state.username) return false;
        const control = controls.find((candidate) => storyAuthor(candidate) === state.username
          && ['self', 'friend'].includes(candidate.dataset.vigilInstagramStoryRelationship));
        const item = control ? storyItemFor(control) : null;
        if (!(item instanceof HTMLElement) || item.getBoundingClientRect().width <= 0) return false;
        const currentOffset = item.getBoundingClientRect().left - rail.getBoundingClientRect().left;
        // Scroll events can arrive after a mutation/relationship flush. Account
        // for motion since the snapshot so anchoring never undoes a swipe.
        const expectedOffset = state.offset - (scrollBeforeLayout - state.scrollLeft);
        const adjustment = currentOffset - expectedOffset;
        if (Math.abs(adjustment) > 0.5) rail.scrollLeft += adjustment;
        rememberStoryRailViewport(rail, controls);
        return true;
      };
      const storyRailResizeObserver = new ResizeObserver((entries) => {
        entries.forEach(({ target }) => {
          const rail = target.closest('[data-vigil-instagram-story-rail="true"]');
          if (rail) scheduleStoryRailClamp(rail);
        });
      });
      const storyRailFor = (controls) => {
        const existing = document.querySelector('[data-vigil-instagram-story-rail="true"]');
        if (existing && controls.every((control) => existing.contains(control))) return existing;
        if (controls.length === 0) {
          return document.querySelector('[data-vigil-instagram-story-rail="true"]');
        }
        const firstItem = controls[0] ? storyItemFor(controls[0]) : null;
        let candidate = firstItem?.parentElement || null;
        let measuredFallback = null;
        for (let depth = 0; candidate && candidate !== document.body && depth < 8; depth += 1) {
          if (!controls.every((control) => candidate.contains(control))) {
            candidate = candidate.parentElement;
            continue;
          }
          const style = getComputedStyle(candidate);
          if (/^(auto|scroll)$/.test(style.overflowX)) return candidate;
          if (!measuredFallback && candidate.clientWidth > 0
              && candidate.scrollWidth > candidate.clientWidth + 1) measuredFallback = candidate;
          candidate = candidate.parentElement;
        }
        return measuredFallback;
      };
      const clampStoryRail = (rail) => {
        if (!(rail instanceof HTMLElement) || !rail.isConnected
            || rail.dataset.vigilInstagramStoryRail !== 'true' || movingStoryRails.has(rail)) return;
        const distance = Math.max(0, rail.scrollWidth - rail.clientWidth);
        const rightToLeft = getComputedStyle(rail).direction === 'rtl';
        const minimum = rightToLeft ? -distance : 0;
        const maximum = rightToLeft ? 0 : distance;
        const clamped = Math.min(maximum, Math.max(minimum, rail.scrollLeft));
        if (Math.abs(clamped - rail.scrollLeft) > 0.5) rail.scrollLeft = clamped;
      };
      const scheduleStoryRailClamp = (rail) => {
        if (!(rail instanceof HTMLElement) || storyRailClampFrames.has(rail)) return;
        const frame = requestAnimationFrame(() => {
          storyRailClampFrames.delete(rail);
          clampStoryRail(rail);
        });
        storyRailClampFrames.set(rail, frame);
      };
      let storyRailProbes = new WeakSet();
      const finishStoryRailProbes = new WeakMap();
      const primeHomeStoryRail = (rail, controls, occupiedWidth) => {
        if (storyRailProbes.has(rail) || occupiedWidth <= 0 || occupiedWidth >= rail.clientWidth - 1
            || controls.length < 2 || Math.abs(rail.scrollLeft) > 1) return;
        const relationships = controls.map(control => control.dataset.vigilInstagramStoryRelationship);
        if (relationships.some(state => state === 'pending' || state === 'refreshing')
            && !relationships.some(state => state === 'other' || state === 'unavailable')) return;
        // One allowed unread Story can leave most of the first viewport empty.
        // Let Instagram measure its native row and request the watched batch
        // before the user needs to swipe into the unfiltered scroll range.
        rail.dataset.vigilInstagramStoryProbing = 'true';
        const distance = Math.min(rail.clientWidth, rail.scrollWidth - rail.clientWidth);
        if (distance <= 1) {
          delete rail.dataset.vigilInstagramStoryProbing;
          return;
        }
        storyRailProbes.add(rail);
        const direction = getComputedStyle(rail).direction === 'rtl' ? -1 : 1;
        const start = rail.scrollLeft;
        const finish = () => {
          clearTimeout(timeout);
          finishStoryRailProbes.delete(rail);
          rail.scrollTo({ left: start, behavior: 'instant' });
          delete rail.dataset.vigilInstagramStoryProbing;
        };
        const timeout = setTimeout(() => {
          finish();
          if (instagramRoute() === 'feed') reconcileFriendsFeed();
        }, 50);
        finishStoryRailProbes.set(rail, finish);
        rail.scrollTo({ left: start + direction * distance, behavior: 'instant' });
        // WebKit can defer scroll events for a retained or offscreen tray.
        rail.dispatchEvent(new Event('scroll'));
      };
      const normalizeHomeStoryRail = (controls = homeStoryControls()) => {
        const isFeed = instagramRoute() === 'feed';
        // Home commonly survives behind Stories; keep its compact layout and
        // leading profile slot throughout the viewer's lifetime.
        if (!isFeed) return;
        const rail = storyRailFor(controls);
        if (nativeStoryTray && rail && sameStoryViewer()) {
          // The filtered native queue already has correct virtual offsets.
          // Keep its spacers, scroll range and leading self control intact.
          rail.dataset.vigilInstagramStoryRail = 'true';
          for (const marker of ['story-track', 'story-carrier', 'story-slot']) {
            const attr = 'data-vigil-instagram-' + marker;
            if (rail.hasAttribute(attr)) rail.removeAttribute(attr);
            rail.querySelectorAll('[' + attr + ']').forEach(node => node.removeAttribute(attr));
          }
          return;
        }
        // Do not collapse/rebuild native slots under WebKit's active touch or
        // momentum. Recycled authors are concealed immediately by the classifier;
        // the existing slot geometry lasts until the rail settles.
        if (rail && (movingStoryRails.has(rail) || rail.dataset.vigilInstagramStoryProbing === 'true')) return;
        const scrollBeforeLayout = rail?.scrollLeft || 0;
        const viewportState = rail instanceof HTMLElement
          ? (Math.abs(scrollBeforeLayout) <= 1 ? { atStart: true, scrollLeft: scrollBeforeLayout }
            : storyRailViewportStates.get(rail) || lastStoryRailViewportState)
          : null;
        // Instagram's virtual row retains the width, absolute offsets and
        // spacers of accounts we have hidden. Clamp to a compact layout of
        // real visible slots, not that original (mostly empty) scrollWidth.
        let track = controls[0] ? storyItemFor(controls[0]).parentElement
          : rail?.matches('[data-vigil-instagram-story-track="true"]') ? rail
          : rail?.querySelector('[data-vigil-instagram-story-track="true"]');
        while (track && track !== rail && !controls.every((control) => track.contains(control))) {
          track = track.parentElement;
        }
        if (!(rail instanceof HTMLElement) || !track || !rail.contains(track)
            || track.matches('main, [role="main"], nav, [role="navigation"]')
            || track.querySelector('article, [role="article"]')) track = null;
        const slots = new Map();
        if (track) {
          for (const control of controls) {
            let slot = control;
            while (slot.parentElement && slot.parentElement !== track) slot = slot.parentElement;
            if (slot.parentElement !== track) continue;
            const visible = ['self', 'friend'].includes(control.dataset.vigilInstagramStoryRelationship);
            slots.set(slot, slots.get(slot) === 'visible' || visible ? 'visible' : 'hidden');
          }
          // A profile shortcut inside a tray is always kept. Never compact a
          // shared container that also owns unrelated navigation/actions.
          for (const control of track.querySelectorAll('a[href], button, [role="button"]')) {
            if (controls.some((story) => story === control || story.contains(control) || control.contains(story))) continue;
            if (!isProfileControl(control)) { track = null; break; }
            control.dataset.vigilInstagramProfileControl = 'true';
            let slot = control;
            while (slot.parentElement && slot.parentElement !== track) slot = slot.parentElement;
            slots.set(slot, 'visible');
          }
        }
        document.querySelectorAll('[data-vigil-instagram-story-track="true"]').forEach((candidate) => {
          if (candidate !== track) {
            candidate.removeAttribute('data-vigil-instagram-story-track');
            storyRailResizeObserver.unobserve(candidate);
          }
        });
        document.querySelectorAll('[data-vigil-instagram-story-slot]').forEach((candidate) => {
          if (!track || !slots.has(candidate)) candidate.removeAttribute('data-vigil-instagram-story-slot');
        });
        const carriers = new Set();
        for (let carrier = track?.parentElement; carrier && carrier !== rail && rail?.contains(carrier);
            carrier = carrier.parentElement) carriers.add(carrier);
        document.querySelectorAll('[data-vigil-instagram-story-carrier="true"]').forEach((candidate) => {
          if (!carriers.has(candidate)) candidate.removeAttribute('data-vigil-instagram-story-carrier');
        });
        carriers.forEach((carrier) => { carrier.dataset.vigilInstagramStoryCarrier = 'true'; });
        if (track) {
          slots.forEach((state, slot) => { slot.dataset.vigilInstagramStorySlot = state; });
          if (track.dataset.vigilInstagramStoryTrack !== 'true') {
            track.dataset.vigilInstagramStoryTrack = 'true';
            storyRailResizeObserver.observe(track);
          }
        }
        document.querySelectorAll('[data-vigil-instagram-story-rail="true"]')
          .forEach((candidate) => {
            if (candidate !== rail) {
              candidate.removeAttribute('data-vigil-instagram-story-rail');
              storyRailResizeObserver.unobserve(candidate);
            }
          });
        if (!(rail instanceof HTMLElement)) return;
        rail.dataset.vigilInstagramStoryRail = 'true';
        if (!boundStoryRails.has(rail)) {
          boundStoryRails.add(rail);
          const settle = () => {
            clearTimeout(storyRailIdleTimers.get(rail));
            storyRailIdleTimers.set(rail, setTimeout(() => {
              if (touchingStoryRails.has(rail)) return;
              movingStoryRails.delete(rail);
              rememberStoryRailViewport(rail);
              flushHomeStoryRelationships(true);
              scheduleStoryRailClamp(rail);
            }, 180));
          };
          rail.addEventListener('touchstart', () => {
            clearTimeout(storyRailIdleTimers.get(rail));
            touchingStoryRails.add(rail);
            movingStoryRails.add(rail);
            finishStoryRailProbes.get(rail)?.();
          }, { capture: true, passive: true });
          const release = () => { touchingStoryRails.delete(rail); settle(); };
          rail.addEventListener('touchend', release, { passive: true });
          rail.addEventListener('touchcancel', release, { passive: true });
          rail.addEventListener('scroll', () => {
            if (rail.dataset.vigilInstagramStoryProbing === 'true') return;
            rememberStoryRailViewport(rail);
            // WebKit owns momentum and bounds. Writing scrollLeft from every
            // scroll event fights its compositor at the leading edge.
            movingStoryRails.add(rail);
            settle();
          }, { passive: true });
        }
        storyRailResizeObserver.observe(rail);
        const layout = [...slots].map(([slot, state]) => ({ slot, state, width: slot.getBoundingClientRect().width }));
        const previousLayout = storyRailLayouts.get(rail);
        const changed = !previousLayout || previousLayout.length !== layout.length
          || layout.some((entry, index) => entry.slot !== previousLayout[index].slot
            || entry.state !== previousLayout[index].state || entry.width !== previousLayout[index].width);
        storyRailLayouts.set(rail, layout);
        // Keep the same account at the same viewport edge when Instagram
        // prepends or recycles slots, then trim only genuinely blank overflow.
        if (changed && !restoreStoryRailViewport(rail, controls, viewportState, scrollBeforeLayout)) {
          clampStoryRail(rail);
          rememberStoryRailViewport(rail, controls);
        }
        const occupiedWidth = layout.reduce((width, entry) => width + entry.width, 0);
        primeHomeStoryRail(rail, controls, occupiedWidth);
      };
      const flushHomeStoryRelationships = (allowPartial = false) => {
        if (instagramRoute() !== 'feed') return false;
        const controls = homeStoryControls();
        rememberHomeStoryOrder(controls);
        const unresolved = controls.some((control) => {
          const relationship = control.dataset.vigilInstagramStoryRelationship || '';
          if (['self', 'friend', 'other', 'unavailable'].includes(relationship)) return false;
          return !stagedHomeStoryRelationships.has(control);
        });
        const hasStaged = controls.some((control) => stagedHomeStoryRelationships.has(control));
        const rail = storyRailFor(controls);
        if (rail && movingStoryRails.has(rail) && hasStaged) return false;
        if (unresolved && !allowPartial) {
          if (hasStaged && !storyRelationshipFlushTimer) {
            // One slow or stalled account must not hold every already-verified
            // friend Story in the hidden pending state. Keep a short batching
            // window for stable layout, then commit only completed checks.
            storyRelationshipFlushTimer = setTimeout(() => {
              storyRelationshipFlushTimer = 0;
              flushHomeStoryRelationships(true);
            }, storyRelationshipFlushDelay);
          }
          normalizeHomeStoryRail(controls);
          return false;
        }
        clearTimeout(storyRelationshipFlushTimer);
        storyRelationshipFlushTimer = 0;
        controls.forEach((control) => {
          const staged = stagedHomeStoryRelationships.get(control);
          if (!staged || storyAuthor(control) !== staged.username) return;
          const item = storyItemFor(control);
          control.dataset.vigilInstagramStoryRelationship = staged.relationship;
          item.dataset.vigilInstagramStoryRelationship = staged.relationship;
          stagedHomeStoryRelationships.delete(control);
        });
        // Commit settled results in one task. The short batching window avoids
        // the old per-request layout churn without letting an unrelated hung
        // lookup keep a verified friend hidden indefinitely.
        normalizeHomeStoryRail(controls);
        removeStoryPlaceholders();
        return true;
      };
      const classifyHomeStory = (control) => {
        if (!(control instanceof Element) || instagramRoute() !== 'feed') return;
        const item = storyItemFor(control);
        const previousItem = homeStoryItems.get(control);
        if (previousItem && previousItem !== item) delete previousItem.dataset.vigilInstagramStoryRelationship;
        homeStoryItems.set(control, item);
        if (isOwnStoryControl(control)) {
          stagedHomeStoryRelationships.delete(control);
          control.dataset.vigilInstagramStoryAuthor = storyAuthor(control);
          control.dataset.vigilInstagramStoryRelationship = 'self';
          item.dataset.vigilInstagramStoryRelationship = 'self';
          return;
        }
        const username = storyAuthor(control);
        const cached = friendshipCache.get(username);
        const current = control.dataset.vigilInstagramStoryRelationship;
        if (control.dataset.vigilInstagramStoryAuthor === username
            && (typeof cached !== 'boolean' || current === (cached ? 'friend' : 'other')
              || stagedHomeStoryRelationships.has(control))
            && ['friend', 'other', 'pending', 'refreshing', 'unavailable'].includes(
              control.dataset.vigilInstagramStoryRelationship || ''
            )) return;
        const rail = control.closest('[data-vigil-instagram-story-rail="true"]');
        const wasVisible = ['friend', 'self', 'refreshing'].includes(
          control.dataset.vigilInstagramStoryRelationship
        );
        const pending = wasVisible && rail && movingStoryRails.has(rail) ? 'refreshing' : 'pending';
        control.dataset.vigilInstagramStoryAuthor = username;
        stagedHomeStoryRelationships.delete(control);
        if (!username) {
          control.dataset.vigilInstagramStoryRelationship = pending;
          item.dataset.vigilInstagramStoryRelationship = pending;
          stagedHomeStoryRelationships.set(control, { username: '', relationship: 'other' });
          queueMicrotask(flushHomeStoryRelationships);
          return;
        }
        if (typeof cached === 'boolean' && !(rail && movingStoryRails.has(rail))) {
          // The same viewer-scoped proof already authorizes this account. Avoid
          // concealing watched portraits again on every mount/relaunch.
          const relationship = cached ? 'friend' : 'other';
          control.dataset.vigilInstagramStoryRelationship = relationship;
          item.dataset.vigilInstagramStoryRelationship = relationship;
          return;
        }
        control.dataset.vigilInstagramStoryRelationship = pending;
        item.dataset.vigilInstagramStoryRelationship = pending;
        void fetchMutualFriendship(username).then((mutual) => {
          if (!control.isConnected || storyAuthor(control) !== username
              || control.dataset.vigilInstagramStoryAuthor !== username) return;
          const verdict = friendshipCache.get(username) ?? mutual;
          const relationship = isOwnStoryControl(control)
            ? 'self'
            : verdict === true ? 'friend' : verdict === false ? 'other' : 'unavailable';
          stagedHomeStoryRelationships.set(control, { username, relationship });
          flushHomeStoryRelationships();
        });
      };
      const retryUnavailableFriendships = (force = false) => {
        clearTimeout(friendshipRecoveryTimer);
        friendshipRecoveryTimer = 0;
        const now = Date.now();
        const ready = new Set([...friendshipRecovery].filter(([username, entry]) =>
          !friendshipChecks.has(username) && now - (entry.startedAt || 0) >= 1000
          && (force || (entry.attempts <= 3 && (entry.retryAt <= now || !Number.isFinite(entry.retryAt)))))
          .map(([username]) => username));
        // Park offscreen failures until this surface returns. Retrying never
        // grants access: unavailable nodes remain concealed during fresh proof.
        for (const username of ready) friendshipRecovery.get(username).retryAt = Infinity;
        if (instagramRoute() === 'feed') {
          const posts = homeCards().filter(card => card.dataset.vigilInstagramHomeRelationship === 'unavailable'
            && ready.has(homeCardAuthor(card)));
          const stories = homeStoryControls().filter(control => control.dataset.vigilInstagramStoryRelationship === 'unavailable'
            && ready.has(storyAuthor(control)));
          const mounted = new Set([...posts.map(homeCardAuthor), ...stories.map(storyAuthor)]);
          for (const username of mounted) friendshipRecovery.get(username).startedAt = now;
          posts.forEach(card => { delete card.dataset.vigilInstagramHomeRelationship; classifyHomeCard(card); });
          stories.forEach(control => { delete control.dataset.vigilInstagramStoryRelationship; classifyHomeStory(control); });
          if (mounted.size) {
            recordFriendshipDiagnostic('recovery', { accounts: mounted.size });
            reconcileFriendsEmptyState();
          }
        }
        scheduleFriendshipRecovery();
      };
      window.addEventListener('online', () => retryUnavailableFriendships(true));
      window.addEventListener('pageshow', () => retryUnavailableFriendships(true));
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') retryUnavailableFriendships(true);
      });
      const removeStoryPlaceholders = () => {
        document.querySelectorAll('[data-vigil-instagram-story-placeholders="true"]')
          .forEach((element) => element.remove());
      };
      const hasKnownStoryAccess = (url) => {
        // A Direct/incoming share grants only this exact story, with its
        // single-item guard active. It never changes the friendship cache.
        if (window.__vigilInstagramSharedItem?.isSharedStory(url.href)) return true;
        const parts = url.pathname.toLowerCase().split('/').filter(Boolean);
        if (parts[0] !== 'stories') return false;
        const username = validInstagramUsername(parts[1]);
        return Boolean(username) && (username === discoverViewerUsername()
          || friendshipCache.get(username) === true);
      };
      let storySkipTimer = 0;
      let storySkipActivation = false;
      const storyViewerControl = (labels) => {
        for (const label of document.querySelectorAll('[aria-label]')) {
          if (!labels.includes(label.getAttribute('aria-label').trim().toLowerCase())) continue;
          const control = label.closest('button, [role="button"], a[href]');
          if (!(control instanceof HTMLElement)
              || control.closest('nav, [aria-hidden="true"], [data-vigil-instagram-feed-region], [data-vigil-instagram-story-rail]')
              || control.matches(':disabled, [aria-disabled="true"]')) continue;
          const rect = control.getBoundingClientRect();
          // The route gate hides the whole body while checking a Story, so
          // visibility cannot tell us whether its native controls are mounted.
          if (rect.width > 0 && rect.height > 0) return control;
        }
        return null;
      };
      const activateStoryControl = (control, backwards = false) => {
        const rect = control.getBoundingClientRect();
        storySkipActivation = true;
        // Let Instagram's handler run, but suppress an anchor's default
        // document navigation if the SPA handler ignores the synthetic click.
        const cancelDefault = (event) => event.preventDefault();
        window.addEventListener('click', cancelDefault, { once: true });
        try {
          control.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window,
            clientX: rect.left + rect.width * (backwards ? 0.25 : 0.75), clientY: rect.top + rect.height / 2 }));
        } finally {
          window.removeEventListener('click', cancelDefault);
          storySkipActivation = false;
        }
      };
      const leaveFilteredStory = () => {
        cancelStoryContinuation();
        const close = storyViewerControl(['close', 'close story', 'close stories']);
        const home = document.querySelector('nav a[href="/"], a[href="/"]:has(svg[aria-label="Home" i])');
        const source = location.href;
        if (close) activateStoryControl(close);
        if (location.href !== source) return;
        // A mounted Home link can recover even if Instagram has already
        // removed the Story viewer. A cold deep link has no SPA exit to invoke.
        storySkipTimer = setTimeout(() => {
          if (location.href !== source) return;
          if (home instanceof HTMLElement && home.isConnected) home.click();
          else {
            try { location.replace('/'); } catch (_) {}
          }
        }, close ? 500 : 0);
      };
      const skipFilteredStory = (username) => {
        const sequence = readStoryOrder();
        clearTimeout(storySkipTimer);
        const source = location.href;
        const current = sequence?.order.indexOf(username) ?? -1;
        const backwards = current >= 0 && current < sequence.order.indexOf(sequence.active);
        const labels = backwards ? ['previous', 'previous story', 'previous photo'] : ['next', 'next story', 'next photo'];
        const advance = (waitForViewer) => {
          if (location.href !== source) return;
          const control = storyViewerControl(labels);
          if (!control && waitForViewer) {
            storySkipTimer = setTimeout(() => advance(false), 150);
            return;
          }
          if (!control) { leaveFilteredStory(); return; }
          activateStoryControl(control, backwards);
          // Every actual route reached by Instagram is checked independently.
          // Never construct a creator URL when the native player stalls.
          storySkipTimer = setTimeout(() => {
            if (location.href === source) leaveFilteredStory();
          }, 600);
        };
        advance(true);
      };
      const nativeStoryPlayer = (element, source) => {
        const key = Object.getOwnPropertyNames(element).find(name => name.startsWith('__reactFiber$'));
        const attached = key && element[key];
        if (!attached) return null;
        // React retains the alternate tree after a commit. Read only the branch
        // whose HostRoot is current so an old author's frame cannot grant access.
        for (const branch of [attached, attached.alternate]) {
          let host = element;
          let player = null;
          let fiber = branch;
          for (; fiber; fiber = fiber.return) {
            if (fiber.stateNode instanceof HTMLElement) host = fiber.stateNode;
            const props = fiber.memoizedProps;
            if (!player && props?.reel?.__fragments?.PolarisStoriesV3ReelPlayer_reel
                && props?.media?.__fragments?.PolarisStoriesV3ReelPlayer_media) {
              const userID = props.reel.user?.__id;
              const user = userID && source.get(userID);
              player = { panel: host, author: validInstagramUsername(user?.username), id: String(props.media.pk || '') };
            }
            if (!fiber.return && fiber.stateNode?.current === fiber && player) return player;
          }
        }
        return null;
      };
      let storyMountTimer = 0;
      let storyMountPath = '';
      let storyMountAttempts = 0;
      const reconcileStoryPanels = () => {
        const active = instagramRoute() === 'story'
          ? validInstagramUsername(location.pathname.split('/').filter(Boolean)[1]) : '';
        document.documentElement.toggleAttribute('data-vigil-instagram-story-surface', instagramRoute() === 'story');
        const path = active ? location.pathname : '';
        if (path !== storyMountPath) {
          clearTimeout(storyMountTimer);
          storyMountTimer = 0;
          storyMountAttempts = 0;
          storyMountPath = path;
        }
        if (!active) {
          document.querySelectorAll('[data-vigil-instagram-story-panel]').forEach((panel) => {
            if (instagramRoute() === 'feed' && panel.querySelector(
              'article, [role="article"], [data-vigil-instagram-story-rail]'
            )) {
              // A reused viewer now contains Home content. Its individual
              // cards have the Home prepaint filter; release only that tree.
              delete panel.dataset.vigilInstagramStoryPanel;
              return;
            }
            panel.dataset.vigilInstagramStoryPanel = 'pending';
          });
          return;
        }
        const panels = new Map();
        const visuals = 'video, img, canvas, [style*="background-image"]';
        const retained = 'nav, [data-vigil-instagram-home-relationship], [data-vigil-instagram-feed-region], [data-vigil-instagram-story-rail]';
        const largeFrame = node => {
          if (node.matches('img[alt*="profile picture" i]')) return false;
          const rect = node.getBoundingClientRect();
          return rect.width >= 160 && rect.height >= 200;
        };
        const allowed = hasKnownStoryAccess(new URL(location.href));
        const frameID = location.pathname.split('/').filter(Boolean)[2] || '';
        const source = instagramModule('PolarisRelayEnvironment')?.getStore?.()?.getSource?.();
        if (source) {
          for (const frame of document.querySelectorAll('video, img, canvas')) {
            // The first mounted image or video can still measure 0 × 0.
            // Its committed player reference identifies it before layout.
            if (frame.closest(retained)) continue;
            const player = nativeStoryPlayer(frame, source);
            if (!player) continue;
            // A portrait can open /stories/author/ before the first frame ID
            // reaches History. An exact shared item still requires its ID.
            const matches = allowed && player.author === active && /^\d+$/.test(player.id)
              && (frameID ? player.id === frameID : !window.__vigilInstagramSharedItem?.isPinnedStory());
            panels.set(player.panel, matches && panels.get(player.panel) !== 'pending' ? 'allowed' : 'pending');
          }
        }
        // Earlier players use an author link inside the Story panel.
        if (!panels.size && !nativeStoryTray) {
          for (const link of document.querySelectorAll('a[href]')) {
            if (link.closest(retained)) continue;
            let url;
            try { url = new URL(link.href, location.href); } catch (_) { continue; }
            const parts = url.pathname.split('/').filter(Boolean);
            const author = url.origin === location.origin && parts.length === 1 && validInstagramUsername(parts[0]);
            if (!author) continue;
            const portrait = link.querySelector('img[alt*="profile picture" i]');
            const header = link.closest('header, [role="banner"]');
            if (!portrait && !(header && normalizedUsername(link.textContent) === author)) continue;
            for (let panel = link.parentElement; panel && panel !== document.body; panel = panel.parentElement) {
              if (panel.matches(retained)) break;
              // Never authorize a neighbouring slide from the header in this one.
              if ([...panel.querySelectorAll(visuals)].some(largeFrame)) {
                const previous = panels.get(panel);
                panels.set(panel, allowed && author === active && previous !== 'pending' ? 'allowed' : 'pending');
                break;
              }
              if (panel.matches('section, article, [role="dialog"]')) break;
            }
          }
        }
        const verifiedMedia = new Set();
        for (const [panel, state] of panels) {
          if (state !== 'allowed') continue;
          for (const media of panel.querySelectorAll(visuals)) {
            const boundary = media.closest('section, article, [role="dialog"]');
            if (boundary && boundary !== panel && panel.contains(boundary)) continue;
            verifiedMedia.add(media);
          }
        }
        document.querySelectorAll('[data-vigil-instagram-story-media]').forEach(media => {
          if (!verifiedMedia.has(media)) delete media.dataset.vigilInstagramStoryMedia;
        });
        verifiedMedia.forEach(media => { media.dataset.vigilInstagramStoryMedia = 'allowed'; });
        document.querySelectorAll('[data-vigil-instagram-story-panel]').forEach((panel) => {
          if (panels.has(panel)) return;
          // An old shell can enclose the new player's independently bound
          // panels. Keep only the specific panel gates in that case.
          if ([...panels.keys()].some(current => panel.contains(current))) delete panel.dataset.vigilInstagramStoryPanel;
          else panel.dataset.vigilInstagramStoryPanel = 'pending';
        });
        panels.forEach((state, panel) => { panel.dataset.vigilInstagramStoryPanel = state; });
        // React can commit the initial player's fragment after inserting the
        // host nodes, without another observable DOM mutation. Recheck that
        // mount in place instead of requiring the next tap or slide transition.
        if (allowed && !verifiedMedia.size && !storyMountTimer && storyMountAttempts < 24) {
          const delay = Math.min(250, 16 * ++storyMountAttempts);
          storyMountTimer = setTimeout(() => {
            storyMountTimer = 0;
            if (instagramRoute() === 'story' && location.pathname === path) reconcileStoryPanels();
          }, delay);
        }
      };
      // Capture Next before Instagram's router can discard the viewer. The
      // compact friend tray and Instagram's original sequence are different.
      const storyContinuationKey = `${friendshipCacheKey}:story-continuation`;
      let storyContinuationGeneration = 0;
      let storyContinuationTimer = 0;
      const cancelStoryContinuation = () => {
        storyContinuationGeneration += 1;
        clearTimeout(storyContinuationTimer);
        try { sessionStorage.removeItem(storyContinuationKey); } catch (_) {}
      };
      const readStoryContinuation = () => {
        try {
          const pending = JSON.parse(sessionStorage.getItem(storyContinuationKey) || 'null');
          if (!pending || pending.viewer !== discoverViewerUsername()
              || !Number.isFinite(pending.createdAt) || Date.now() - pending.createdAt > 10000
              || !Array.isArray(pending.order)
              || !pending.order.every(name => name && validInstagramUsername(name) === name)
              || !pending.order.includes(pending.active)) return null;
          return pending;
        } catch (_) { return null; }
      };
      const resumeStoryContinuation = () => {
        if (instagramRoute() !== 'feed') return;
        const pending = readStoryContinuation();
        if (!pending) return;
        cancelStoryContinuation();
        const generation = storyContinuationGeneration;
        const upcoming = pending.order.slice(pending.order.indexOf(pending.active) + 1);
        if (!upcoming.length) return;
        // Keep Home visible while its native tray hydrates. A creator name
        // alone does not identify a playable Story or its next unread frame.
        const activateMounted = () => {
          if (generation !== storyContinuationGeneration || instagramRoute() !== 'feed') return;
          const mounted = new Map(homeStoryControls().filter(node =>
            node.dataset.vigilInstagramStoryRelationship === 'friend'
          ).map(node => [storyAuthor(node), node]));
          for (const username of upcoming) {
            const control = mounted.get(username);
            if (control instanceof HTMLElement
                && friendshipCache.get(username) === true) {
              activateStoryControl(control);
              return;
            }
          }
          if (Date.now() - pending.createdAt < 3000) storyContinuationTimer = setTimeout(activateMounted, 150);
        };
        activateMounted();
      };
      const armStoryContinuation = () => {
        if (window.__vigilInstagramSharedItem?.isPinnedStory()) return;
        if (instagramRoute() !== 'story' || !hasKnownStoryAccess(new URL(location.href))) return;
        const saved = readStoryOrder();
        const active = validInstagramUsername(location.pathname.split('/').filter(Boolean)[1]);
        if (!saved || !saved.order.includes(active)) return;
        cancelStoryContinuation();
        try {
          sessionStorage.setItem(storyContinuationKey, JSON.stringify({
            viewer: saved.viewer, order: saved.order, active,
            sourcePath: location.pathname.toLowerCase(), createdAt: Date.now()
          }));
        } catch (_) { return; }
        storyContinuationTimer = setTimeout(() => { void resumeStoryContinuation(); }, 500);
      };
      document.addEventListener('click', event => {
        if (storySkipActivation) return;
        if (instagramRoute() === 'feed') { cancelStoryContinuation(); return; }
        if (instagramRoute() !== 'story' || !(event.target instanceof Element)) return;
        const control = event.target.closest('button, [role="button"], a[href]') || event.target;
        const labels = [control, ...control.querySelectorAll('[aria-label]')]
          .map(node => String(node.getAttribute('aria-label') || '').trim().toLowerCase());
        if (labels.some(label => ['next', 'next story', 'next photo'].includes(label))) {
          armStoryContinuation();
        } else {
          clearTimeout(storySkipTimer);
          // Closing, navigating away, and other explicit controls supersede a
          // previous Next. A stale intent must never reopen a closed viewer.
          cancelStoryContinuation();
        }
      }, true);
      document.addEventListener('ended', event => {
        if (event.target instanceof HTMLVideoElement && visibleInstagramElement(event.target)
            && event.target.getBoundingClientRect().height >= 280) armStoryContinuation();
      }, true);
      const storyOrderKey = `${friendshipCacheKey}:story-order`;
      const readStoryOrder = () => {
        try {
          const saved = JSON.parse(sessionStorage.getItem(storyOrderKey) || 'null');
          if (!saved || !discoverViewerUsername() || saved.viewer !== discoverViewerUsername()
              || !Number.isFinite(saved.savedAt) || Date.now() - saved.savedAt > 30 * 60 * 1000
              || !Array.isArray(saved.order)
              || !saved.order.every((username) => username && validInstagramUsername(username) === username)) return null;
          return saved;
        } catch (_) { return null; }
      };
      const saveStoryOrder = (saved) => {
        try { sessionStorage.setItem(storyOrderKey, JSON.stringify(saved)); } catch (_) {}
      };
      const rememberHomeStoryOrder = (controls) => {
        const viewer = discoverViewerUsername();
        if (!viewer || !controls.length) return;
        const saved = readStoryOrder();
        const order = [...new Set([...(saved?.order || []), ...controls.map(storyAuthor).filter(Boolean)])];
        if (!order.length) return;
        if (saved && !saved.active && JSON.stringify(saved.order) === JSON.stringify(order)) return;
        // Keep the original account order, including filtered slots, separately
        // from its compact visual layout. A native Next tap still visits those
        // accounts; it must skip them rather than close the entire viewer.
        saveStoryOrder({ viewer, order, active: '', savedAt: Date.now() });
      };
      const rememberVerifiedStory = (path) => {
        const continuation = readStoryContinuation();
        if (continuation && continuation.sourcePath !== path) cancelStoryContinuation();
        if (!discoverViewerUsername()) {
          // A full-document Story link has no Home profile navigation from
          // which to recover the viewer. Resolve it without reblanking an
          // already-verified Story, then retain this traversal position.
          void hydrateViewerUsername().then((viewer) => {
            if (viewer && verifiedStoryPath === path && instagramRoute() === 'story') {
              rememberVerifiedStory(path);
            }
          });
          return;
        }
        const saved = readStoryOrder();
        const username = validInstagramUsername(path.split('/').filter(Boolean)[1]);
        if (!saved || !saved.order.includes(username) || saved.active === username) return;
        saved.active = username;
        saveStoryOrder(saved);
      };
      const homeFeedRegionHeights = new WeakMap();
      const homeFeedRegionMembers = new WeakMap();
      const departedHomeRegions = new WeakSet();
      const clearHomeFeedRegionLayout = (region) => {
        [...region.querySelectorAll('[data-vigil-instagram-feed-layout], [data-vigil-instagram-feed-gap]'), region]
          .forEach((node) => {
            node.removeAttribute('data-vigil-instagram-feed-layout');
            node.removeAttribute('data-vigil-instagram-feed-gap');
          });
        region.style.removeProperty('--vigil-instagram-feed-height');
        homeFeedRegionHeights.delete(region);
      };
      const compactHomeFeedRegion = (region, cards, unsettled) => {
        const previous = [...region.querySelectorAll(
          '[data-vigil-instagram-feed-layout], [data-vigil-instagram-feed-gap]'
        ), region];
        const concealed = (card) => card.hasAttribute('data-vigil-hidden-feature')
          || ['other', 'unavailable'].includes(card.dataset.vigilInstagramHomeRelationship);
        // Only correct geometry left by our filtering. Native viewports and
        // the leading spacer of a virtual window keep their scroll contract.
        if (unsettled) return;
        const layouts = new Set();
        const gaps = new Set();
        if (cards.some(concealed)) {
          cards.forEach((card) => {
            for (let node = card.parentElement; node && region.contains(node); node = node.parentElement) {
              if (node.hasAttribute('data-vigil-instagram-feed-gap')
                  || !/^(auto|scroll|hidden|clip)$/.test(getComputedStyle(node).overflowY)) layouts.add(node);
              if (node === region) break;
            }
          });
          layouts.forEach((node) => {
            const children = [...node.children];
            const lastPost = children.findLastIndex((child) => cards.some((card) =>
              (child === card || child.contains(card)) && !concealed(card)
            ));
            children.forEach((child, index) => {
              if (child.matches('article, [role="article"]')) return;
              const childCards = cards.filter((card) => child.contains(card));
              if (childCards.length) {
                if (childCards.every(concealed)) gaps.add(child);
                return;
              }
              // Leave the pagination sentinel mounted, but remove its virtual
              // height after the last post. Never trim a leading window spacer
              // or a real footer, control, media item, or dialog.
              if (lastPost >= 0 && index > lastPost && !child.textContent.trim()
                  && !child.matches('img, video, canvas, iframe, input, button, a, [role="button"], [role="dialog"]')
                  && !child.querySelector('img, video, canvas, iframe, input, button, a, [role="button"], [role="dialog"]')
                  && (child.style.height || child.style.minHeight || child.style.blockSize
                    || child.getAttribute('aria-hidden') === 'true')) gaps.add(child);
            });
          });
        }
        previous.forEach((node) => {
          if (!layouts.has(node)) node.removeAttribute('data-vigil-instagram-feed-layout');
          if (!gaps.has(node)) node.removeAttribute('data-vigil-instagram-feed-gap');
        });
        layouts.forEach((node) => { node.dataset.vigilInstagramFeedLayout = 'true'; });
        gaps.forEach((node) => { node.dataset.vigilInstagramFeedGap = 'true'; });
      };
      const reconcileHomeFeedRegions = (settleRefreshing = false) => {
        const previous = [...document.querySelectorAll('[data-vigil-instagram-feed-region]')];
        if (instagramRoute() !== 'feed') {
          previous.forEach((region) => {
            clearTimeout(homeFeedRegionRefreshTimers.get(region));
            homeFeedRegionRefreshTimers.delete(region);
            // Retained Home streams must stay fail-closed behind Stories and
            // Direct, even when recycled children lose article semantics.
            if (instagramRoute() === 'profile' && !region.hasAttribute('data-vigil-instagram-retained-home')
                && !region.querySelector('[data-vigil-instagram-home-relationship], [data-vigil-instagram-retained-home]')) {
              region.removeAttribute('data-vigil-instagram-feed-region');
              clearHomeFeedRegionLayout(region);
            } else if (region.dataset.vigilInstagramFeedRegion !== 'closed') {
              region.dataset.vigilInstagramFeedRegion = 'refreshing';
            }
          });
          return;
        }
        const cards = homeCards();
        const protectedControls = [...homeStoryControls(), ...document.querySelectorAll([
          'nav', '[role="navigation"]', 'header', 'footer', '[role="dialog"]', '[aria-modal="true"]',
          '[aria-label="Profile" i]', '[aria-label="Your profile" i]'
        ].join(', '))].filter((control) => !control.closest('article, [role="article"]'));
        const safeRegion = (region) => region instanceof HTMLElement
          && !region.matches('html, body, main, [role="main"], article, [role="article"]')
          && !protectedControls.some((control) => region === control || region.contains(control));
        // Keep the enclosing stream closed even when Instagram temporarily
        // replaces articles with divs/spacers during virtualized scrolling.
        // Hiding only the articles left a tall, composited empty scroll area.
        const regions = new Set(previous.filter(safeRegion));
        cards.forEach((card) => {
          let candidate = card.parentElement;
          let region = null;
          for (let depth = 0; candidate && depth < 8 && safeRegion(candidate); depth += 1) {
            region = candidate;
            candidate = candidate.parentElement;
          }
          if (region) regions.add(region);
        });
        previous.forEach((region) => {
          if (!regions.has(region)) {
            clearTimeout(homeFeedRegionRefreshTimers.get(region));
            homeFeedRegionRefreshTimers.delete(region);
            region.removeAttribute('data-vigil-instagram-feed-region');
            clearHomeFeedRegionLayout(region);
          }
        });
        regions.forEach((region) => {
          departedHomeRegions.delete(region);
          const members = homeFeedRegionMembers.get(region) || new WeakSet();
          [region, ...region.querySelectorAll('*')].forEach(node => members.add(node));
          homeFeedRegionMembers.set(region, members);
          const allRegionCards = cards.filter((card) => region.contains(card));
          const regionCards = allRegionCards.filter((card) => !card.hasAttribute('data-vigil-hidden-feature'));
          const hasVerifiedPost = regionCards.some((card) => {
            const identity = homeCardIdentities.get(card) || '';
            const author = homeCardAuthor(card, identity);
            const relationship = card.dataset.vigilInstagramHomeRelationship;
            if (['friend', 'self'].includes(relationship)) return identity === author;
            return relationship === 'refreshing'
              && ['friend', 'self'].includes(homeCardStableRelationships.get(card));
          });
          const hasUnsettledPost = regionCards.length === 0 || regionCards.some((card) => {
            const relationship = card.dataset.vigilInstagramHomeRelationship || '';
            return !relationship || ['pending', 'refreshing'].includes(relationship);
          });
          const previousState = region.dataset.vigilInstagramFeedRegion;
          if (hasVerifiedPost) {
            clearTimeout(homeFeedRegionRefreshTimers.get(region));
            homeFeedRegionRefreshTimers.delete(region);
            region.dataset.vigilInstagramFeedRegion = 'open';
            compactHomeFeedRegion(region, allRegionCards, hasUnsettledPost);
            const height = region.getBoundingClientRect().height;
            homeFeedRegionHeights.set(region, height);
            region.style.setProperty('--vigil-instagram-feed-height', `${height}px`);
          } else if (!settleRefreshing && hasUnsettledPost
              && ['open', 'refreshing'].includes(previousState)) {
            // Instagram temporarily removes article semantics while recycling
            // the virtual feed. Conceal the already-open region without
            // collapsing its geometry or resetting the user's scroll offset.
            const height = homeFeedRegionHeights.get(region);
            if (height > 0) region.style.setProperty('--vigil-instagram-feed-height', `${height}px`);
            region.dataset.vigilInstagramFeedRegion = 'refreshing';
            if (!homeFeedRegionRefreshTimers.has(region)) {
              const timer = setTimeout(() => {
                homeFeedRegionRefreshTimers.delete(region);
                if (region.isConnected
                    && region.dataset.vigilInstagramFeedRegion === 'refreshing') {
                  reconcileHomeFeedRegions(true);
                }
              }, 9000);
              homeFeedRegionRefreshTimers.set(region, timer);
            }
          } else {
            clearTimeout(homeFeedRegionRefreshTimers.get(region));
            homeFeedRegionRefreshTimers.delete(region);
            region.dataset.vigilInstagramFeedRegion = 'closed';
          }
        });
      };
      let verifiedStoryPath = '';
      let redirectedStoryPath = '';
      let storyAccessGeneration = 0;
      const reconcileStoryRoute = async () => {
        let path = '';
        try { path = new URL(location.href).pathname.toLowerCase(); } catch (_) {}
        if (!(path === '/stories' || path.startsWith('/stories/'))) {
          void hydrateViewerUsername().then(() => resumeStoryContinuation());
          storyAccessGeneration += 1;
          verifiedStoryPath = '';
          redirectedStoryPath = '';
          reconcileStoryPanels();
          delete document.documentElement.dataset.vigilInstagramStoryGate;
          return;
        }
        if (verifiedStoryPath === path
            && document.documentElement.dataset.vigilInstagramStoryGate !== 'pending') return;
        if (hasKnownStoryAccess(new URL(location.href))) {
          storyAccessGeneration += 1;
          redirectedStoryPath = '';
          verifiedStoryPath = path;
          rememberVerifiedStory(path);
          reconcileStoryPanels();
          delete document.documentElement.dataset.vigilInstagramStoryGate;
          return;
        }
        if (redirectedStoryPath === path) return;
        const username = validInstagramUsername(path.split('/').filter(Boolean)[1]);
        document.documentElement.dataset.vigilInstagramStoryGate = 'pending';
        const generation = ++storyAccessGeneration;
        const ownUsername = discoverViewerUsername() || await hydrateViewerUsername();
        const mutual = username && username !== ownUsername
          ? await fetchMutualFriendship(username)
          : Boolean(username && username === ownUsername);
        let currentPath = '';
        try { currentPath = new URL(location.href).pathname.toLowerCase(); } catch (_) {}
        if (generation !== storyAccessGeneration || currentPath !== path) return;
        if (mutual === true) {
          redirectedStoryPath = '';
          verifiedStoryPath = path;
          rememberVerifiedStory(path);
          reconcileStoryPanels();
          delete document.documentElement.dataset.vigilInstagramStoryGate;
          return;
        }
        redirectedStoryPath = path;
        skipFilteredStory(username);
      };
      const reconcileFriendsFeed = () => withHomeScrollAnchor(() => {
        const isFeed = instagramRoute() === 'feed';
        if (!isFeed) {
          if (document.documentElement.dataset.vigilInstagramHomeFilter === 'true') storyRailProbes = new WeakSet();
          clearTimeout(storyRelationshipFlushTimer);
          storyRelationshipFlushTimer = 0;
          // Classified Home cards remain fail-closed on the nodes themselves
          // until Instagram replaces them. Removing only the route flag used
          // to reveal the old feed during every delayed destination render.
          delete document.documentElement.dataset.vigilInstagramHomeFilter;
          if (instagramRoute() === 'profile') {
            const regions = [...document.querySelectorAll('[data-vigil-instagram-feed-region]')];
            for (const region of regions) {
              if (departedHomeRegions.has(region)) continue;
              departedHomeRegions.add(region);
              // React can reuse the stream shell for Profile while retaining
              // old Home descendants. Conceal those descendants individually
              // so a verified profile branch can release its enclosing shell.
              [region, ...region.querySelectorAll('*')].forEach(node => {
                if (homeFeedRegionMembers.get(region)?.has(node)) node.dataset.vigilInstagramRetainedHome = 'true';
              });
            }
            document.querySelectorAll('[data-vigil-instagram-story-relationship]')
              .forEach((control) => {
                if (isProfileControl(control)) clearStoryClassification(control);
              });
            const username = validInstagramUsername(location.pathname.split('/').filter(Boolean)[0]);
            const profileBranches = new Set(homeCards().filter(article => username && homeCardAuthor(article) === username));
            // Grids often have no author header. Newly mounted post links are
            // destination content; old Home links remain tagged and concealed.
            for (const region of regions) {
              for (const link of region.querySelectorAll('a[href]')) {
                if (homeFeedRegionMembers.get(region)?.has(link)) continue;
                let path = '';
                try { path = new URL(link.href, location.href).pathname; } catch (_) { continue; }
                if (/^\/(p|reels?)\/[A-Za-z0-9_-]+\/?$/.test(path)) profileBranches.add(link);
              }
            }
            profileBranches.forEach((article) => {
              delete article.dataset.vigilInstagramHomeRelationship;
              delete article.dataset.vigilInstagramHomeAuthor;
              [article, ...article.querySelectorAll('[data-vigil-instagram-retained-home]')].forEach(node => {
                delete node.dataset.vigilInstagramRetainedHome;
              });
              for (let node = article.parentElement; node && node !== document.body; node = node.parentElement) {
                delete node.dataset.vigilInstagramRetainedHome;
                if (node.hasAttribute('data-vigil-instagram-feed-region')) {
                  node.removeAttribute('data-vigil-instagram-feed-region');
                  clearHomeFeedRegionLayout(node);
                }
              }
            });
          }
          removeFriendsState();
          removeStoryPlaceholders();
          normalizeHomeStoryRail([]);
          reconcileHomeFeedRegions();
          return;
        }
        document.documentElement.dataset.vigilInstagramHomeFilter = 'true';
        document.querySelectorAll('[data-vigil-instagram-retained-home]').forEach(node => {
          delete node.dataset.vigilInstagramRetainedHome;
        });
        syncNativeStoryTray();
        void verifyHomeFollowLists();
        retryUnavailableFriendships();
        void hydrateViewerUsername().then(() => withHomeScrollAnchor(() => {
          // A slow identity request may finish after the user opens Profile.
          // Never run Home's avatar classifier against that destination tree.
          if (instagramRoute() !== 'feed') return;
          const controls = homeStoryControls();
          homeCards().forEach(classifyHomeCard);
          controls.forEach(classifyHomeStory);
          flushHomeStoryRelationships();
          reconcileFriendsEmptyState();
          removeStoryPlaceholders();
        }));
        const controls = homeStoryControls();
        homeCards().forEach(classifyHomeCard);
        controls.forEach(classifyHomeStory);
        flushHomeStoryRelationships();
        removeStoryPlaceholders();
        normalizeHomeStoryRail(controls);
        reconcileFriendsEmptyState();
      });
      const elementsWithin = (root, selector) => [
        ...(root.matches?.(selector) ? [root] : []), ...root.querySelectorAll(selector)
      ];
      const instagramPromotionKind = (node) => {
        // Editable text can match even an exact promotion label. Explicit
        // destination checks below apply independently of the editor.
        const labels = overlapsEditor(node) ? [] : [node.textContent, node.getAttribute('aria-label'),
          ...[...node.querySelectorAll('svg[aria-label], img[alt]')].map(
            (icon) => icon.getAttribute('aria-label') || icon.getAttribute('alt')
          )].map((label) => String(label || '').replace(/\s+/g, ' ').trim().toLowerCase());
        if (labels.some((label) => /^(?:use|open|get|download|install) (?:the )?(?:instagram )?app$/.test(label)
            || label === 'open instagram' || label === 'get the instagram app')) return 'app';
        if (labels.some((label) => /^(?:(?:open|join|go to|get|view on) )?threads(?:[ ,:·]*\d+(?: new)?(?: notifications?)?)?$/.test(label))) return 'threads';
        try {
          const url = new URL(node.getAttribute('href') || '', location.href);
          if (/(^|\.)threads\.(net|com)$/.test(url.hostname)
              || url.protocol === 'barcelona:') return 'threads';
          if (url.protocol === 'instagram:' || (url.hostname === 'apps.apple.com'
              && /(?:instagram|id389801252)/i.test(url.pathname))) return 'app';
        } catch (_) {}
        return null;
      };
      const hideInstagramPromotions = (root) => {
        // Re-evaluate recycled React nodes, and include a control when only its
        // icon, label, or notification count was inserted/changed.
        const scope = root instanceof Element
          ? root.closest('[data-vigil-instagram-promotion], a, button, [role="button"]') || root
          : root;
        elementsWithin(scope, '[data-vigil-instagram-promotion]').forEach(
          (node) => node.removeAttribute('data-vigil-instagram-promotion')
        );
        elementsWithin(scope, 'a, button, [role="button"]').forEach((control) => {
          const kind = instagramPromotionKind(control);
          if (!kind) return;
          let target = control;
          if (kind === 'app') {
            // Hide the compact banner including its close button, but never
            // climb into the login form, navigation, feed, or page shell.
            for (let parent = control.parentElement, depth = 0;
                parent && depth < 5; parent = parent.parentElement, depth += 1) {
              if (parent.matches('body, main, nav, article, form, [role="main"], [role="navigation"]')
                  || parent.querySelector(`${editorSelector}, video, article`)) break;
              const rect = parent.getBoundingClientRect();
              if (rect.height > 200 || rect.width < 1) break;
              const controls = [...parent.querySelectorAll('a, button, [role="button"]')];
              if (controls.some((node) => !instagramPromotionKind(node)
                  && !/^(?:close|dismiss|not now|×|✕|x)$/i.test(
                    String(node.getAttribute('aria-label') || node.textContent || '').trim()
                  ))) break;
              target = parent;
            }
          }
          target.dataset.vigilInstagramPromotion = 'true';
        });
      };
      const hideInstagramProfileDot = () => {
        let navigation = null;
        for (const direct of document.querySelectorAll('a[href^="/direct"]')) {
          for (let parent = direct.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
            const rect = parent.getBoundingClientRect();
            if (rect.height > 160) break;
            if (rect.bottom >= innerHeight - 40 && parent.querySelector('a[href="/"]')) {
              navigation = parent;
              break;
            }
          }
          if (navigation) break;
        }
        if (!navigation) return;
        for (const link of navigation.querySelectorAll('a[href]')) {
          if (!link.querySelector('img') || !/^\/[^/]+\/?$/.test(new URL(link.href, location.href).pathname)) continue;
          let item = link;
          while (item.parentElement && item.parentElement !== navigation) item = item.parentElement;
          // Instagram's aggregate profile dot includes Threads alerts. Hide only
          // the small red dot in this tab; keep its avatar and other tabs intact.
          item.querySelectorAll('[data-vigil-instagram-promotion]').forEach(
            (node) => node.removeAttribute('data-vigil-instagram-promotion')
          );
          for (const node of item.querySelectorAll('span, div')) {
            if (node.contains(link) || node.querySelector('img, svg') || node.textContent.trim()) continue;
            const rect = node.getBoundingClientRect();
            const color = getComputedStyle(node).backgroundColor.match(/^rgba?\((\d+),\s*(\d+),\s*(\d+)/);
            if (rect.width >= 3 && rect.width <= 12 && rect.height >= 3 && rect.height <= 12
                && color && Number(color[1]) > 180 && Number(color[2]) < 110 && Number(color[3]) < 140) {
              node.dataset.vigilInstagramPromotion = 'true';
            }
          }
        }
      };

      const markNativeAppPrompts = (root) => {
        hideInstagramPromotions(root);
        hideInstagramProfileDot();
      };
      const searchDiscoveryPath = (value) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return false;
          const path = url.pathname.toLowerCase();
          return path === '/p' || path.startsWith('/p/')
            || path === '/reel' || path.startsWith('/reel/')
            || (path.startsWith('/reels/') && path !== '/reels/')
            || path.startsWith('/explore/tags/')
            || path.startsWith('/explore/locations/')
            || path === '/audio' || path.startsWith('/audio/')
            || path === '/music' || path.startsWith('/music/')
            || path === '/effects' || path.startsWith('/effects/');
        } catch (_) { return false; }
      };
      const markAccountOnlySearch = (root) => {
        if (!isAccountSearchRoute()) return;
        const scope = root instanceof Element ? root : document;
        const links = [
          ...(scope.matches?.('a[href]') ? [scope] : []),
          ...scope.querySelectorAll?.('a[href]') || []
        ];
        for (const link of links.slice(0, 240)) {
          if (link.closest('nav, [role="navigation"]')) continue;
          if (window.__vigilInstagramReferenceSearch?.hasQuery()
              && window.__vigilInstagramReferenceSearch.isMediaURL(link.href)) {
            delete link.dataset.vigilInstagramSearchDiscovery;
          } else if (searchDiscoveryPath(link.href)) {
            link.dataset.vigilInstagramSearchDiscovery = 'true';
          }
        }
        const categoryLabels = new Set([
          'for you', 'top', 'posts', 'photos', 'videos', 'reels',
          'tags', 'hashtags', 'audio', 'music', 'sounds', 'places'
        ]);
        const controls = [
          ...(scope.matches?.('button, [role="tab"]') ? [scope] : []),
          ...scope.querySelectorAll?.('button, [role="tab"]') || []
        ];
        for (const control of controls.slice(0, 120)) {
          if (control.closest('nav, [role="navigation"]')) continue;
          const label = String(control.textContent || control.getAttribute('aria-label') || '')
            .replace(/\s+/g, ' ').trim().toLowerCase();
          if (window.__vigilInstagramReferenceSearch?.hasQuery()
              && ['for you', 'top', 'posts', 'photos', 'videos', 'reels'].includes(label)) {
            delete control.dataset.vigilInstagramSearchDiscovery;
          } else if (categoryLabels.has(label)) {
            control.dataset.vigilInstagramSearchDiscovery = 'true';
          }
        }
      };
      const reconcileNoteProfiles = () => {
        const direct = ['directInbox', 'directThread'].includes(instagramRoute());
        for (const sheet of document.querySelectorAll('[role="dialog"], [aria-modal="true"]')) {
          const existing = sheet.querySelector('[data-vigil-note-profile]');
          const noteLabels = [sheet, ...sheet.querySelectorAll('[aria-label], input[placeholder], textarea[placeholder], h1, h2, [role="heading"]')];
          const labels = noteLabels.map(node => (node.getAttribute('aria-label') || node.getAttribute('placeholder')
            || (node.matches('h1, h2, [role="heading"]') ? node.textContent : '') || '').trim());
          const isNote = direct && labels.some(label => /^(?:notes?$|(?:reply|respond) to (?:.* )?note\b|note (?:by|from) |.+['’]s note\b)/i.test(label));
          const owners = isNote ? new Set([...sheet.querySelectorAll('img[alt]')].map(portraitOwner).filter(Boolean)) : new Set();
          if (isNote) for (const label of labels) {
            const author = label.match(/^@?([a-z0-9._]{1,30})['’]s note$/i)?.[1]
              || label.match(/^note (?:by|from) @([a-z0-9._]{1,30})$/i)?.[1];
            // A display name can also be a valid username. Only an explicit
            // @handle supplies identity independently of the rendered portrait.
            if (author && label.includes('@')) owners.add(author.toLowerCase());
          }
          const owner = owners.size === 1 ? [...owners][0] : '';
          const path = '/' + owner + '/';
          const nativeLink = owner && [...sheet.querySelectorAll('a[href]')].some(link =>
            link !== existing && link.origin === location.origin && link.pathname.replace(/\/?$/, '/') === path);
          if (!owner || nativeLink) { existing?.remove(); continue; }
          const link = existing || document.createElement('a');
          if (link.getAttribute('href') !== path) {
            link.setAttribute('data-vigil-note-profile', '');
            link.href = path;
            link.textContent = 'View @' + owner + '’s profile';
            link.style.cssText = 'display:block;padding:10px 16px;color:inherit;text-decoration:underline';
          }
          if (!existing) sheet.append(link);
        }
      };
      let scanScheduled = false;
      const pendingRoots = new Set();
      const scheduleScan = (root = document) => {
        if (root instanceof Element) pendingRoots.add(root);
        if (scanScheduled) return;
        scanScheduled = true;
        queueMicrotask(() => {
          scanScheduled = false;
          const roots = pendingRoots.size ? [...pendingRoots] : [document];
          pendingRoots.clear();
          roots.slice(0, 24).forEach((candidate) => {
            markFilteredCards(candidate);
            markNativeAppPrompts(candidate);
            markAccountOnlySearch(candidate);
          });
          reconcileNoteProfiles();
          normalizeCommentSheets();
          reconcileFriendsFeed();
          reconcileStoryPanels();
        });
      };
      new MutationObserver((records) => {
        records.forEach((record) => {
          if (record.type === 'attributes') scheduleScan(record.target);
          if (record.type === 'characterData') scheduleScan(record.target.parentElement);
          if ([...record.removedNodes].some((node) => node instanceof Element)) scheduleScan(record.target);
          record.addedNodes.forEach((node) => {
            if (node instanceof Element) scheduleScan(node);
          });
        });
        if (location.href !== lastURL) scheduleRouteCheck();
      }).observe(document.documentElement, {
        childList: true, subtree: true, attributes: true, characterData: true,
        attributeFilter: ['href', 'aria-label', 'placeholder', 'alt', 'role', 'src', 'srcset', 'poster', 'aria-hidden', 'data-testid']
      });
      document.addEventListener('load', event => {
        if (instagramRoute() === 'story' && event.target instanceof HTMLImageElement) scheduleScan(event.target);
      }, true);
      document.addEventListener('loadedmetadata', event => {
        if (instagramRoute() === 'story' && event.target instanceof HTMLVideoElement) scheduleScan(event.target);
      }, true);
      document.addEventListener('__vigilReferenceSearchChanged', () => {
        markAccountOnlySearch(document);
        scheduleScan();
        enforceRoute();
      });
      document.addEventListener('__vigilPolicyFeaturesChanged', () => {
        document.querySelectorAll('[data-vigil-hidden-feature]').forEach((card) => {
          const feature = card.getAttribute('data-vigil-hidden-feature');
          if (feature && featureState(feature) === 'available') {
            card.removeAttribute('data-vigil-hidden-feature');
          }
        });
        scheduleScan();
        enforceRoute();
      });
      setInterval(() => {
        if (location.href !== lastURL) {
          enforceRoute();
          reconcileFriendsFeed();
        }
      }, 1000);

      reconcileNoteProfiles();
      markFilteredCards(document);
      markNativeAppPrompts(document);
      markAccountOnlySearch(document);
      normalizeCommentSheets();
      reconcileFriendsFeed();
      void reconcileStoryRoute();
      enforceRoute();
      // Reel media embedded in followed posts, profiles, and Direct threads is
      // left alone. A singular /reel/{id} shared item can open, but navigation
      // from it into another Reel is contained and the /reels destination is
      // permanently unavailable.
      if (window === window.top) {
        window.__vigilBridge?.({ type: 'health', state: 'ready', detail: '' });
      }
    })();
    """#

    // Retained temporarily as a non-production reference while the stable
    // adapter proves out on the physical phone. Production routes through
    // `instagramStable` above.
    private static let instagram = #"""
    (() => {
      if (window.__vigilInstagramInstalled) return;
      if (!['instagram.com', 'www.instagram.com'].includes(String(location.hostname || '').toLowerCase())) return;
      window.__vigilInstagramInstalled = true;

      const style = document.createElement('style');
      style.id = 'vigil-instagram-style';
      style.textContent = `
        html:is([data-vigil-feature-reels="blocked"], [data-vigil-feature-reels="pending"]) a[href^="/reel"],
        html:is([data-vigil-feature-reels="blocked"], [data-vigil-feature-reels="pending"]) a[href^="/reels"],
        html:is([data-vigil-feature-reels="blocked"], [data-vigil-feature-reels="pending"]) [aria-label="Reels" i],
        html:is([data-vigil-feature-explore="blocked"], [data-vigil-feature-explore="pending"]) a[href^="/explore"],
        html:is([data-vigil-feature-explore="blocked"], [data-vigil-feature-explore="pending"]) [aria-label="Explore" i],
        html:is([data-vigil-feature-shopping="blocked"], [data-vigil-feature-shopping="pending"]) a[href^="/shop"],
        html:is([data-vigil-feature-shopping="blocked"], [data-vigil-feature-shopping="pending"]) a[href^="/shopping"],
        html:is([data-vigil-feature-shopping="blocked"], [data-vigil-feature-shopping="pending"]) a[href^="/live"] {
          display: none !important;
        }
        html[data-vigil-instagram-route-feature="reels"][data-vigil-feature-reels="pending"] body,
        html[data-vigil-instagram-route-feature="explore"][data-vigil-feature-explore="pending"] body,
        html[data-vigil-instagram-route-feature="suggested"]:is([data-vigil-feature-explore="pending"], [data-vigil-feature-suggested="pending"]) body,
        html[data-vigil-instagram-route-feature="shopping"][data-vigil-feature-shopping="pending"] body {
          visibility: hidden !important;
        }
        html[data-vigil-route-policy-blocked] body {
          visibility: hidden !important;
        }
        [data-vigil-hidden-feature],
        [data-vigil-native-app-prompt="true"],
        a[href^="instagram:"] {
          display: none !important;
        }
        html[data-vigil-instagram-route-feature="reels"] [data-vigil-instagram-reels-metadata="true"] {
          pointer-events: auto !important;
        }
        html[data-vigil-instagram-route-feature="reels"] [data-vigil-instagram-reels-scroll="true"] {
          /* Let WebKit keep native touch momentum, but give it one unambiguous
             vertical paging contract. No JavaScript scroll correction runs
             during a gesture. */
          scroll-behavior: auto !important;
          scroll-snap-type: y mandatory !important;
          overscroll-behavior-y: contain !important;
          overflow-anchor: none !important;
          -webkit-overflow-scrolling: touch !important;
        }
        html[data-vigil-instagram-route-feature="reels"] [data-vigil-instagram-reels-card="true"] {
          scroll-snap-align: start !important;
          scroll-snap-stop: always !important;
          overflow-anchor: none !important;
        }
        html[data-vigil-instagram-route-feature="reels"] :is(
          [aria-label="Mute" i], [aria-label="Unmute" i]
        ) {
          pointer-events: auto !important;
        }
        html[data-vigil-instagram-route-feature="reels"] [data-vigil-instagram-reels-metadata-clearance="true"] {
          translate:
            var(--vigil-instagram-reels-authored-translate-x, 0px)
            calc(
              var(--vigil-instagram-reels-authored-translate-y, 0px)
              + var(--vigil-instagram-reels-metadata-offset, 0px)
            ) !important;
        }
        [data-vigil-instagram-repost-proxy="true"] {
          display: flex !important;
          flex: 0 0 auto !important;
          width: 52px !important;
          min-width: 52px !important;
          height: 62px !important;
          min-height: 62px !important;
          margin: 0 !important;
          padding: 0 !important;
          align-items: center !important;
          justify-content: center !important;
          overflow: visible !important;
          pointer-events: auto !important;
        }
        [data-vigil-instagram-repost-proxy="true"] > button {
          appearance: none !important;
          -webkit-appearance: none !important;
          display: grid !important;
          place-items: center !important;
          box-sizing: border-box !important;
          width: 48px !important;
          height: 48px !important;
          margin: 0 !important;
          padding: 10px !important;
          border: 0 !important;
          border-radius: 999px !important;
          background: transparent !important;
          color: white !important;
          filter: drop-shadow(0 1px 2px rgba(0, 0, 0, 0.52)) !important;
          pointer-events: auto !important;
        }
        [data-vigil-instagram-repost-proxy="true"] svg {
          display: block !important;
          width: 28px !important;
          height: 28px !important;
          overflow: visible !important;
          fill: none !important;
          stroke: currentColor !important;
          stroke-width: 2.15 !important;
          stroke-linecap: round !important;
          stroke-linejoin: round !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-repost-proxy="true"][data-vigil-reposted="true"] > button {
          color: rgb(0, 200, 83) !important;
        }
        [data-vigil-instagram-action-feedback="true"] {
          position: fixed !important;
          z-index: 2147483646 !important;
          left: 50% !important;
          bottom: max(calc(env(safe-area-inset-bottom) + 96px), 104px) !important;
          translate: -50% 0 !important;
          max-width: min(82vw, 340px) !important;
          padding: 9px 14px !important;
          border-radius: 999px !important;
          background: rgba(0, 0, 0, 0.72) !important;
          color: white !important;
          font: 600 14px/1.25 -apple-system, BlinkMacSystemFont, sans-serif !important;
          text-align: center !important;
          pointer-events: none !important;
        }
        [data-vigil-instagram-reels-speed-feedback="true"] {
          position: fixed !important;
          z-index: 2147483646 !important;
          bottom: var(
            --vigil-instagram-reels-speed-feedback-bottom,
            max(calc(env(safe-area-inset-bottom) + 96px), 104px)
          ) !important;
          left: 50% !important;
          translate: -50% 0 !important;
          min-width: 66px !important;
          padding: 8px 14px !important;
          border-radius: 999px !important;
          background: rgba(0, 0, 0, 0.62) !important;
          color: white !important;
          font: 700 17px/1 -apple-system, BlinkMacSystemFont, sans-serif !important;
          letter-spacing: 0.01em !important;
          text-align: center !important;
          text-shadow: 0 1px 3px rgba(0, 0, 0, 0.38) !important;
          pointer-events: none !important;
          user-select: none !important;
          -webkit-user-select: none !important;
        }
        [data-vigil-instagram-like-heart="true"] {
          position: fixed !important;
          z-index: 2147483646 !important;
          width: 112px !important;
          height: 112px !important;
          margin: -56px 0 0 -56px !important;
          display: grid !important;
          place-items: center !important;
          pointer-events: none !important;
          user-select: none !important;
          -webkit-user-select: none !important;
          filter: drop-shadow(0 2px 10px rgba(0, 0, 0, 0.38)) !important;
          animation: vigil-instagram-like-heart 780ms cubic-bezier(.2,.8,.2,1) both !important;
        }
        [data-vigil-instagram-like-heart="true"] svg {
          display: block !important;
          width: 100% !important;
          height: 100% !important;
          overflow: visible !important;
          color: #ff3040 !important;
        }
        [data-vigil-instagram-like-heart="true"] svg :is(path, circle, ellipse, polygon, polyline) {
          fill: #ff3040 !important;
          stroke: #ff3040 !important;
        }
        [data-vigil-instagram-playback-feedback="true"] {
          position: fixed !important;
          z-index: 2147483645 !important;
          width: 72px !important;
          height: 72px !important;
          margin: -36px 0 0 -36px !important;
          display: grid !important;
          place-items: center !important;
          border-radius: 50% !important;
          background: rgba(0, 0, 0, 0.5) !important;
          -webkit-backdrop-filter: blur(5px) !important;
          backdrop-filter: blur(5px) !important;
          color: white !important;
          pointer-events: none !important;
          user-select: none !important;
          -webkit-user-select: none !important;
          animation: vigil-instagram-playback-feedback-in 160ms ease-out both !important;
        }
        [data-vigil-instagram-playback-feedback="true"] svg {
          display: block !important;
          width: 34px !important;
          height: 34px !important;
          fill: currentColor !important;
        }
        [data-vigil-instagram-playback-feedback="true"][data-state="playing"] {
          animation: vigil-instagram-playback-feedback-out 480ms ease-out both !important;
        }
        @keyframes vigil-instagram-like-heart {
          0% { opacity: 0; transform: scale(.2); }
          18% { opacity: 1; transform: scale(1.16); }
          32% { opacity: 1; transform: scale(.94); }
          48% { opacity: 1; transform: scale(1); }
          78% { opacity: 1; transform: scale(1); }
          100% { opacity: 0; transform: scale(.92); }
        }
        @keyframes vigil-instagram-playback-feedback-in {
          from { opacity: 0; transform: scale(.72); }
          to { opacity: 1; transform: scale(1); }
        }
        @keyframes vigil-instagram-playback-feedback-out {
          0% { opacity: 1; transform: scale(1); }
          42% { opacity: 1; transform: scale(1); }
          100% { opacity: 0; transform: scale(.88); }
        }
        @media (prefers-reduced-motion: reduce) {
          [data-vigil-instagram-like-heart="true"] {
            animation-duration: 220ms !important;
          }
          [data-vigil-instagram-playback-feedback="true"] {
            animation-duration: 120ms !important;
          }
        }
      `;
      document.documentElement.appendChild(style);

      const normalizeBottomNavigation = () => {
        document.querySelectorAll('[data-vigil-instagram-bottom-navigation]').forEach((node) => {
          node.removeAttribute('data-vigil-instagram-bottom-navigation');
        });
        const routeLinks = (prefix) => [...document.querySelectorAll('a[href]')].filter((link) => {
          try {
            const path = new URL(link.href, location.href).pathname.toLowerCase();
            return path === prefix || path.startsWith(`${prefix}/`);
          } catch (_) { return false; }
        });
        for (const reelsLink of routeLinks('/reels')) {
          for (const directLink of routeLinks('/direct')) {
            let navigation = reelsLink.parentElement;
            while (navigation && !navigation.contains(directLink)) navigation = navigation.parentElement;
            if (!navigation) continue;
            const rect = navigation.getBoundingClientRect();
            if (rect.height > 300 || rect.bottom < innerHeight - 30 || rect.top >= innerHeight) continue;
            let reelsItem = reelsLink;
            let directItem = directLink;
            while (reelsItem.parentElement && reelsItem.parentElement !== navigation) reelsItem = reelsItem.parentElement;
            while (directItem.parentElement && directItem.parentElement !== navigation) directItem = directItem.parentElement;
            if (reelsItem.parentElement === navigation && directItem.parentElement === navigation
                && [...navigation.children].indexOf(directItem) < [...navigation.children].indexOf(reelsItem)) {
              navigation.insertBefore(reelsItem, directItem);
            }
            navigation.dataset.vigilInstagramBottomNavigation = 'true';
            return navigation;
          }
        }
        return null;
      };

      const hasExactLeafLabel = (container, expected) => [...container.querySelectorAll('span, div, a')].some((node) => {
        if (node.children.length > 0) return false;
        const label = String(node.textContent || node.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim().toLowerCase();
        return label === expected;
      });

      const isInstagramCommentsDialog = (dialog) => {
        if (!(dialog instanceof Element) || !visibleElement(dialog)) return false;
        const ownLabel = String(dialog.getAttribute('aria-label') || '')
          .replace(/\s+/g, ' ').trim().toLowerCase();
        if (ownLabel === 'comments' || ownLabel.startsWith('comments ')) return true;

        // A full-screen Reel is itself commonly exposed as a dialog and contains
        // an Add-comment composer. Treating that one weak signal as the comments
        // dialog would grant the Reel itself the comments gesture exception.
        const viewportWidth = Math.max(1, window.visualViewport?.width || innerWidth || 1);
        const viewportHeight = Math.max(1, window.visualViewport?.height || innerHeight || 1);
        let inspectedMedia = 0;
        for (const media of dialog.querySelectorAll('video, img')) {
          inspectedMedia += 1;
          if (visibleElement(media)) {
            const rect = media.getBoundingClientRect();
            if (rect.width >= Math.min(220, viewportWidth * 0.55)
                && rect.height >= Math.min(280, viewportHeight * 0.34)) return false;
          }
          if (inspectedMedia >= 24) break;
        }

        let inspected = 0;
        for (const heading of dialog.querySelectorAll('h1, h2, h3, [role="heading"]')) {
          inspected += 1;
          const label = String(heading.textContent || heading.getAttribute('aria-label') || '')
            .replace(/\s+/g, ' ').trim().toLowerCase();
          if (label === 'comments') return true;
          if (inspected >= 12) break;
        }
        const composer = dialog.querySelector(
          'textarea[placeholder*="comment" i], input[placeholder*="comment" i], '
          + '[aria-label*="add a comment" i]'
        );
        if (!composer) return false;
        // Keep a fallback for compact site variants that omit a visible heading,
        // but require an additional comment-specific semantic instead of allowing
        // the composer alone to classify its enclosing post/Reel dialog.
        return Boolean(dialog.querySelector(
          '[data-testid*="comment" i], [aria-label="Comments" i], '
          + '[aria-label^="Comment by" i], [aria-label^="Reply to" i]'
        ));
      };
      const normalizeCommentSheets = () => {
        document.querySelectorAll('[data-vigil-instagram-comments-sheet]').forEach((dialog) => {
          if (!isInstagramCommentsDialog(dialog)) {
            dialog.removeAttribute('data-vigil-instagram-comments-sheet');
          }
        });
        let inspected = 0;
        for (const dialog of document.querySelectorAll(
          '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
        )) {
          inspected += 1;
          if (isInstagramCommentsDialog(dialog)) {
            dialog.dataset.vigilInstagramCommentsSheet = 'true';
          }
          if (inspected >= 12) break;
        }
      };

      const routeFeature = (value) => {
        try {
          const url = new URL(value, location.href);
          if (!['instagram.com', 'www.instagram.com'].includes(url.hostname.toLowerCase())) return '';
          const path = url.pathname.toLowerCase();
          if (path === '/reel' || path.startsWith('/reel/') || path === '/reels' || path.startsWith('/reels/')) return 'reels';
          if (path === '/explore/people/suggested' || path.startsWith('/explore/people/suggested/')) return 'suggested';
          if (path === '/explore' || path.startsWith('/explore/')) return 'explore';
          if (/^\/(shop|shopping|live)(\/|$)/.test(path)) return 'shopping';
          return '';
        } catch (_) { return ''; }
      };
      const restrictedFeature = (value) => {
        const feature = routeFeature(value);
        const isBlocked = (key) => document.documentElement.getAttribute(`data-vigil-feature-${key}`) === 'blocked';
        if (feature === 'suggested' && isBlocked('explore')) return 'explore';
        return feature && isBlocked(feature) ? feature : '';
      };
      const syncRouteFeature = () => {
        const feature = routeFeature(location.href);
        if (feature) document.documentElement.dataset.vigilInstagramRouteFeature = feature;
        else delete document.documentElement.dataset.vigilInstagramRouteFeature;
      };
      const blockRestrictedNavigation = (event) => {
        const link = event.target?.closest?.('a[href]');
        if (!link) return;
        const feature = restrictedFeature(link.href);
        if (!feature) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (window === window.top) {
          window.__vigilBridge({
            type: 'health', state: 'degraded',
            detail: `That Instagram ${feature} surface is intentionally unavailable.`
          });
        }
      };
      let redirectedPolicyURL = '';
      let lastPolicyRouteURL = location.href;
      let routePolicyCheckScheduled = false;
      let routePolicyNotificationPending = false;
      const enforceRestrictedLocation = () => {
        syncRouteFeature();
        const feature = restrictedFeature(location.href);
        if (!feature) {
          redirectedPolicyURL = '';
          delete document.documentElement.dataset.vigilRoutePolicyBlocked;
          return false;
        }
        document.documentElement.dataset.vigilRoutePolicyBlocked = feature;
        const blockedURL = location.href;
        if (redirectedPolicyURL !== blockedURL) {
          redirectedPolicyURL = blockedURL;
          if (window === window.top) {
            window.__vigilBridge({
              type: 'health', state: 'degraded',
              detail: `That Instagram ${feature} surface is intentionally unavailable.`
            });
          }
          try { location.replace('/'); } catch (_) {}
        }
        return true;
      };
      const processRoutePolicy = (notify = false) => {
        const currentURL = location.href;
        const changed = currentURL !== lastPolicyRouteURL;
        lastPolicyRouteURL = currentURL;
        if (enforceRestrictedLocation()) return;
        if (notify || changed) document.dispatchEvent(new Event('__vigilRouteChanged'));
      };
      const scheduleRoutePolicyCheck = (notify = false) => {
        routePolicyNotificationPending = routePolicyNotificationPending || notify;
        if (routePolicyCheckScheduled) return;
        routePolicyCheckScheduled = true;
        queueMicrotask(() => {
          routePolicyCheckScheduled = false;
          const shouldNotify = routePolicyNotificationPending;
          routePolicyNotificationPending = false;
          processRoutePolicy(shouldNotify);
        });
      };
      const serviceRouteEvent = () => {
        processRoutePolicy();
        scheduleRoutePolicyCheck();
      };
      document.addEventListener('click', blockRestrictedNavigation, true);
      for (const name of ['pushState', 'replaceState']) {
        const original = history[name];
        history[name] = function(...args) {
          const result = original.apply(this, args);
          scheduleRoutePolicyCheck(true);
          return result;
        };
      }
      addEventListener('popstate', serviceRouteEvent, true);
      addEventListener('hashchange', serviceRouteEvent, true);
      addEventListener('pageshow', serviceRouteEvent, true);
      window.navigation?.addEventListener?.('navigate', () => scheduleRoutePolicyCheck());
      document.addEventListener('__vigilPolicyFeaturesChanged', () => processRoutePolicy());
      const routePolicyWatchdog = setInterval(() => {
        if (location.href !== lastPolicyRouteURL) scheduleRoutePolicyCheck(true);
      }, 500);
      processRoutePolicy();

      // Subframes need the same cached-History/deep-route enforcement, but they
      // must not report main-document health or mutate its navigation layout.
      if (window !== window.top) return;

      const elementsWithin = (root, selector) => {
        if (root === document) return [...document.querySelectorAll(selector)];
        if (!(root instanceof Element)) return [];
        return [...(root.matches(selector) ? [root] : []), ...root.querySelectorAll(selector)];
      };
      const visibleElement = (element) => {
        if (!(element instanceof Element) || !element.isConnected) return false;
        const rect = element.getBoundingClientRect();
        if (rect.width <= 1 || rect.height <= 1) return false;
        let current = element;
        let depth = 0;
        let cumulativeOpacity = 1;
        while (current && depth < 32) {
          if (current.hidden || current.getAttribute('aria-hidden') === 'true') return false;
          const style = getComputedStyle(current);
          if (style.display === 'none' || style.visibility === 'hidden'
              || style.visibility === 'collapse' || style.contentVisibility === 'hidden') return false;
          const opacity = Number.parseFloat(style.opacity || '1');
          cumulativeOpacity *= Number.isFinite(opacity) ? opacity : 1;
          if (cumulativeOpacity <= 0.01) return false;
          const root = current.getRootNode?.();
          current = current.parentElement
            || (root instanceof ShadowRoot && root.host instanceof Element ? root.host : null);
          depth += 1;
        }
        // The live Instagram Reel tree is routinely deeper than 32 elements.
        // The cap is a performance guard, not evidence that a connected,
        // non-zero element is invisible; treating it as such discarded every
        // account/caption/audio row on the real phone.
        return true;
      };

      const instagramViewport = () => {
        const viewport = window.visualViewport;
        const top = Math.max(0, Number(viewport?.offsetTop) || 0);
        const left = Math.max(0, Number(viewport?.offsetLeft) || 0);
        const width = Math.max(1, Number(viewport?.width) || innerWidth || 1);
        const height = Math.max(1, Number(viewport?.height) || innerHeight || 1);
        return { top, left, width, height, right: left + width, bottom: top + height };
      };
      const pointInsideRect = (x, y, rect, allowance = 0) => (
        x >= rect.left - allowance && x <= rect.right + allowance
          && y >= rect.top - allowance && y <= rect.bottom + allowance
      );
      const primaryInstagramMedia = (media) => {
        if (!(media instanceof HTMLImageElement || media instanceof HTMLVideoElement)
            || !visibleElement(media)) return false;
        const viewport = instagramViewport();
        const rect = media.getBoundingClientRect();
        return rect.width >= Math.min(160, viewport.width * 0.42)
          && rect.height >= Math.min(180, viewport.height * 0.24)
          && rect.width * rect.height >= 34_000;
      };
      const primaryMediaAtPoint = (target, x, y) => {
        if (!(target instanceof Element)) return null;
        if (target.closest('[data-vigil-instagram-reels-metadata="true"]')) return null;
        const interactive = target.closest(
          'button, input, textarea, select, [role="button"], [role="link"]'
        );
        if (interactive && !interactive.querySelector('video, img')) {
          const rect = interactive.getBoundingClientRect();
          if (rect.width < 120 || rect.height < 120) return null;
        }
        const candidates = [];
        const add = (candidate) => {
          if (candidate instanceof HTMLPictureElement) candidate = candidate.querySelector('img');
          if (!(candidate instanceof HTMLImageElement || candidate instanceof HTMLVideoElement)
              || candidates.includes(candidate) || !primaryInstagramMedia(candidate)) return;
          const rect = candidate.getBoundingClientRect();
          if (pointInsideRect(x, y, rect, 1)) candidates.push(candidate);
        };
        add(target.closest('video, img, picture'));
        const layers = document.elementsFromPoint?.(x, y) || [];
        for (const layer of layers.slice(0, 24)) {
          add(layer);
          add(layer.closest?.('video, img, picture'));
        }
        candidates.sort((left, right) => {
          const videoBonus = (candidate) => candidate instanceof HTMLVideoElement ? 10_000_000 : 0;
          const leftRect = left.getBoundingClientRect();
          const rightRect = right.getBoundingClientRect();
          return (videoBonus(right) + rightRect.width * rightRect.height)
            - (videoBonus(left) + leftRect.width * leftRect.height);
        });
        return candidates[0] || null;
      };

      const instagramNativeAppURL = (value) => {
        const candidate = String(value || '').trim();
        if (!candidate) return false;
        if (/^(?:instagram(?:-stories)?|x-ig|intent|itms-apps):/i.test(candidate)) return true;
        try {
          const protocol = new URL(candidate, location.href).protocol.toLowerCase();
          return ['instagram:', 'instagram-stories:', 'x-ig:', 'intent:', 'itms-apps:']
            .includes(protocol);
        } catch (_) { return false; }
      };
      const nativeWindowOpen = window.open;
      try {
        window.open = function vigilInstagramWindowOpen(value, ...argumentsList) {
          if (instagramNativeAppURL(value)) return null;
          return nativeWindowOpen.call(this, value, ...argumentsList);
        };
      } catch (_) {}
      for (const name of ['assign', 'replace']) {
        try {
          const descriptor = Object.getOwnPropertyDescriptor(Location.prototype, name);
          const nativeMethod = descriptor?.value;
          if (typeof nativeMethod !== 'function' || descriptor.configurable === false) continue;
          Object.defineProperty(Location.prototype, name, {
            ...descriptor,
            value: function vigilInstagramLocationMethod(value, ...argumentsList) {
              if (instagramNativeAppURL(value)) return;
              return nativeMethod.call(this, value, ...argumentsList);
            }
          });
        } catch (_) {}
      }
      const blockInstagramNativeAppNavigation = (event) => {
        const link = event.target?.closest?.('a[href]');
        if (!link || !instagramNativeAppURL(link.getAttribute('href') || link.href)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
      };
      document.addEventListener('click', blockInstagramNativeAppNavigation, true);
      document.addEventListener('auxclick', blockInstagramNativeAppNavigation, true);

      const reelPreconnectedOrigins = new Set();
      const reelsScrollContainers = new Set();
      const reelsCards = new Set();
      const reelsMetadata = new Set();
      const reelsMetadataByCard = new WeakMap();
      const reelsRepostProxies = new Set();
      const reelsMetadataListeners = new WeakSet();
      const reelsLayoutListeners = new WeakSet();
      let reelsNormalizationScheduled = false;
      let reelsNormalizationTimer = 0;
      let lastReelsNormalizationAt = -Infinity;
      const minimumReelsNormalizationInterval = 320;

      let reelsWarmLink = null;
      const warmReelsRoute = () => {
        if (reelsWarmLink?.isConnected
            || routeFeature(location.href) === 'reels'
            || document.documentElement.getAttribute('data-vigil-feature-reels') !== 'available') return;
        const link = document.createElement('link');
        link.rel = 'prefetch';
        link.as = 'document';
        link.href = '/reels/';
        link.setAttribute('fetchpriority', 'low');
        link.dataset.vigilInstagramReelsWarmup = 'true';
        (document.head || document.documentElement).appendChild(link);
        reelsWarmLink = link;
      };
      const scheduleReelsWarmup = () => {
        if (typeof requestIdleCallback === 'function') {
          requestIdleCallback(warmReelsRoute, { timeout: 2200 });
        } else {
          setTimeout(warmReelsRoute, 1200);
        }
      };
      document.addEventListener('pointerdown', (event) => {
        const link = event.target?.closest?.('a[href]');
        if (link && routeFeature(link.href) === 'reels') warmReelsRoute();
      }, { capture: true, passive: true });

      const markReelResourceOrigin = (value) => {
        const raw = String(value || '');
        const candidates = raw.match(/https:\/\/[^\s,]+/gi) || (raw ? [raw] : []);
        for (const candidate of candidates.slice(0, 8)) {
          let url;
          try { url = new URL(candidate, location.href); } catch (_) { continue; }
          if (url.protocol !== 'https:') continue;
          const host = url.hostname.toLowerCase();
          if (!(host === 'cdninstagram.com' || host.endsWith('.cdninstagram.com')
              || host === 'fbcdn.net' || host.endsWith('.fbcdn.net'))) continue;
          if (reelPreconnectedOrigins.has(url.origin)) continue;
          reelPreconnectedOrigins.add(url.origin);
          const hint = document.createElement('link');
          hint.rel = 'preconnect';
          hint.href = url.origin;
          hint.crossOrigin = 'anonymous';
          (document.head || document.documentElement).appendChild(hint);
        }
      };
      const primeReelMedia = (media) => {
        if (!primaryInstagramMedia(media)) return;
        const viewport = instagramViewport();
        const rect = media.getBoundingClientRect();
        const visible = rect.bottom > viewport.top && rect.top < viewport.bottom;
        const near = rect.bottom > viewport.top - viewport.height * 0.35
          && rect.top < viewport.bottom + viewport.height * 1.25;
        if (!near) return;
        if (media instanceof HTMLImageElement) {
          const desiredWidth = Math.max(rect.width, viewport.width);
          const desiredSizes = `${Math.ceil(desiredWidth)}px`;
          const picture = media.closest('picture');
          const responsiveSources = picture ? [...picture.querySelectorAll('source[srcset]')] : [];
          if ((media.srcset || responsiveSources.length) && media.getAttribute('sizes') !== desiredSizes) {
            media.setAttribute('sizes', desiredSizes);
          }
          responsiveSources.forEach((source) => {
            if (source.getAttribute('sizes') !== desiredSizes) source.setAttribute('sizes', desiredSizes);
            markReelResourceOrigin(source.getAttribute('srcset'));
          });
          if (media.loading !== 'eager') media.loading = 'eager';
          if (media.decoding !== 'async') media.decoding = 'async';
          if (visible && media.getAttribute('fetchpriority') !== 'high') {
            media.setAttribute('fetchpriority', 'high');
          }
          markReelResourceOrigin(media.currentSrc || media.src);
          markReelResourceOrigin(media.srcset);
          return;
        }
        const desiredPreload = visible || rect.top < viewport.bottom + viewport.height * 0.72
          ? 'auto'
          : 'metadata';
        if (media.preload !== desiredPreload) media.preload = desiredPreload;
        markReelResourceOrigin(media.currentSrc || media.src);
        markReelResourceOrigin(media.poster);
        media.querySelectorAll('source').forEach((source) => {
          markReelResourceOrigin(source.getAttribute('src'));
          markReelResourceOrigin(source.getAttribute('srcset'));
        });
        // Deliberately do not call load() or play(): Vigil's media gate remains
        // the sole authority over playback when content classification is active.
      };
      const reelScrollContainerFor = (media) => {
        let current = media.parentElement;
        let depth = 0;
        while (current && current !== document.body && depth < 18) {
          const style = getComputedStyle(current);
          const verticallyScrollable = /(auto|scroll)/.test(style.overflowY)
            && current.clientHeight >= 240
            && (current.scrollHeight > current.clientHeight + 4
              || style.scrollSnapType?.startsWith('y'));
          if (verticallyScrollable) return current;
          current = current.parentElement;
          depth += 1;
        }
        const scrolling = document.scrollingElement;
        return scrolling && scrolling.scrollHeight > scrolling.clientHeight + 4 ? scrolling : null;
      };
      const reelCardFor = (media, container) => {
        if (!(container instanceof Element)) return null;
        if (container === document.scrollingElement
            || container === document.documentElement || container === document.body) {
          const article = media.closest('article');
          if (article) return article;
          const viewport = instagramViewport();
          let candidate = media.parentElement;
          let best = null;
          let depth = 0;
          while (candidate && candidate !== document.body
              && candidate !== document.documentElement && depth < 14) {
            const rect = candidate.getBoundingClientRect();
            if (rect.width >= viewport.width * 0.72
                && rect.height >= viewport.height * 0.58
                && rect.height <= viewport.height * 1.35) best = candidate;
            candidate = candidate.parentElement;
            depth += 1;
          }
          return best;
        }
        let card = media;
        while (card.parentElement && card.parentElement !== container) card = card.parentElement;
        return card.parentElement === container ? card : media.closest('article');
      };
      const reelMetadataTextGeometry = (root, cardRect) => {
        const rows = [];
        let inspected = 0;
        for (const element of root.querySelectorAll(
          'a[href], [role="link"], span, [dir="auto"], [data-testid*="caption" i]'
        )) {
          inspected += 1;
          if (!visibleElement(element)) {
            if (inspected >= 180) break;
            continue;
          }
          const rect = element.getBoundingClientRect();
          const text = String(element.innerText || element.textContent || '')
            .replace(/\s+/g, ' ').trim();
          const inLeftStack = rect.width > 1 && rect.height > 1
            && rect.left < cardRect.left + cardRect.width * 0.76
            && rect.right > cardRect.left
            && rect.top >= cardRect.top + cardRect.height * 0.44
            // Instagram's live 402x874 layout lets an 874-point overlay
            // overflow its 795-point Reel card. Keep those caption/audio rows
            // eligible even though their boxes extend beneath the card.
            && rect.top < cardRect.bottom + cardRect.height * 0.2;
          if (inLeftStack && text) rows.push({ element, rect, text });
          if (inspected >= 180) break;
        }
        if (!rows.length) return null;
        return {
          rows,
          top: Math.min(...rows.map((row) => row.rect.top)),
          right: Math.max(...rows.map((row) => row.rect.right)),
          bottom: Math.max(...rows.map((row) => row.rect.bottom)),
          left: Math.min(...rows.map((row) => row.rect.left)),
          characters: Math.min(640, rows.reduce((total, row) => total + row.text.length, 0))
        };
      };
      const reelMetadataMovesRightActions = (candidate, cardRect) => {
        let inspected = 0;
        const rightActionRows = [];
        for (const control of candidate.querySelectorAll(
          'button, [role="button"], a[href], [role="link"]'
        )) {
          inspected += 1;
          const rect = control.getBoundingClientRect();
          if (visibleElement(control)
              && rect.left >= cardRect.left + cardRect.width * 0.72) {
            const centerY = rect.top + rect.height / 2;
            const duplicatesWrapper = rightActionRows.some(
              (existingY) => Math.abs(existingY - centerY) <= 16
            );
            if (!duplicatesWrapper) rightActionRows.push(centerY);
            // The live metadata overlay owns one far-right overflow/More
            // control whose nested wrappers may each be interactive. A real
            // action rail contributes several spatially distinct controls, so
            // reject the latter without discarding the complete metadata stack.
            if (rightActionRows.length >= 2) return true;
          }
          if (inspected >= 80) break;
        }
        return false;
      };
      const reelMetadataFor = (card) => {
        const cardRect = card.getBoundingClientRect();
        let best = null;
        let bestScore = -1;
        let inspected = 0;
        const metadataSignals = new Set([...card.querySelectorAll('a[href]')].filter((link) => {
          let path = '';
          try { path = new URL(link.href, location.href).pathname; } catch (_) {}
          return /^\/[^/]+\/?$/.test(path)
            && !/^\/(?:reel|reels|explore|direct|accounts)\/?$/i.test(path);
        }));
        // The current mobile rollout exposes the username as an ordinary span,
        // while unrelated profile-shaped anchors elsewhere in the card prevent
        // an anchor-only fallback from running. Seed the search from every
        // visible lower-left text row, then use row bands and right-rail
        // rejection to select the complete account/caption/audio stack.
        const cardTextGeometry = reelMetadataTextGeometry(card, cardRect);
        for (const row of cardTextGeometry?.rows || []) {
          // Instagram wraps the username and caption rows in large tap targets
          // in its current mobile markup. Excluding every descendant of a
          // role-button removes every useful seed on the live Reel. The
          // lower-left geometry filter above and candidate-level right-rail
          // rejection below already exclude the compact action controls.
          if (row.element.matches(
            'input, textarea, select, [contenteditable="true"]'
          )) continue;
          metadataSignals.add(row.element);
        }
        const verticalBands = (rows) => {
          const bands = [];
          for (const row of [...rows].sort((left, right) => left.rect.top - right.rect.top)) {
            let band = bands.find((value) => (
              row.rect.top <= value.bottom + 3 && row.rect.bottom >= value.top - 3
            ));
            if (!band) {
              band = { top: row.rect.top, bottom: row.rect.bottom };
              bands.push(band);
            } else {
              band.top = Math.min(band.top, row.rect.top);
              band.bottom = Math.max(band.bottom, row.rect.bottom);
            }
          }
          return bands;
        };
        for (const signal of metadataSignals) {
          inspected += 1;
          const signalRect = signal.getBoundingClientRect();
          let candidate = signal;
          let depth = 0;
          while (candidate && candidate !== card && depth < 12) {
            const rect = candidate.getBoundingClientRect();
            const geometry = reelMetadataTextGeometry(candidate, cardRect);
            const bands = verticalBands(geometry?.rows || []);
            const hasFollowingBand = bands.some((band) => band.top > signalRect.bottom + 3);
            const hasProfileLink = Boolean(candidate.querySelector('a[href]'))
              && [...candidate.querySelectorAll('a[href]')].some((link) => {
                let path = '';
                try { path = new URL(link.href, location.href).pathname; } catch (_) {}
                return /^\/[^/]+\/?$/.test(path)
                  && !/^\/(?:reel|reels|explore|direct|accounts)\/?$/i.test(path);
              });
            // Compact mobile layouts can put username, caption, and its More
            // button in a single wrapped band. A lower-left profile link plus
            // meaningful text is still a strong metadata signal; requiring a
            // second band made that whole caption stack disappear as soon as a
            // complete right-side action rail mounted beside it.
            const compactMetadata = hasProfileLink
              && geometry?.characters >= 12
              && rect.height >= 32
              && rect.width <= cardRect.width * 0.86;
            const movesRightActions = geometry
              ? reelMetadataMovesRightActions(candidate, cardRect)
              : false;
            const plausible = geometry
              && ((bands.length >= 2 && hasFollowingBand) || compactMetadata)
              && rect.width >= Math.min(96, cardRect.width * 0.24)
              && rect.right <= cardRect.left + cardRect.width * 0.96
              && rect.left < cardRect.left + cardRect.width * 0.72
              && geometry.bottom >= cardRect.top + cardRect.height * 0.5
              && !movesRightActions;
            const score = plausible
              ? bands.length * 120
                + (geometry.bottom - geometry.top) * 1.4
                + (geometry.bottom - cardRect.top) * 0.35
                + geometry.characters * 0.15
                - rect.width * 0.02
                - depth * 0.25
              : -1;
            if (score > bestScore) {
              best = candidate;
              bestScore = score;
            }
            candidate = candidate.parentElement;
            depth += 1;
          }
          if (inspected >= 180) break;
        }
        return best;
      };
      const initializeReelMetadataTranslate = (metadata) => {
        if (metadata.dataset.vigilInstagramReelsTranslateCaptured === 'true') return true;
        const authored = String(getComputedStyle(metadata).translate || 'none').trim();
        let authoredX = '0px';
        let authoredY = '0px';
        if (authored !== 'none') {
          const match = authored.match(
            /^(-?(?:\d+(?:\.\d+)?|\.\d+)px)(?:\s+(-?(?:\d+(?:\.\d+)?|\.\d+)px))?(?:\s+[-\d.]+px)?$/
          );
          // Do not overwrite an authored percentage/calc translation that
          // cannot be composed losslessly.
          if (!match) return false;
          authoredX = match[1];
          authoredY = match[2] || '0px';
        }
        metadata.style.setProperty('--vigil-instagram-reels-authored-translate-x', authoredX);
        metadata.style.setProperty('--vigil-instagram-reels-authored-translate-y', authoredY);
        metadata.dataset.vigilInstagramReelsTranslateCaptured = 'true';
        return true;
      };
      const setReelMetadataClearance = (metadata, lift) => {
        const normalizedLift = Math.max(0, Math.ceil(Number(lift) || 0));
        if (!normalizedLift) {
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-clearance');
          metadata.style.removeProperty('--vigil-instagram-reels-metadata-offset');
          return;
        }
        if (!initializeReelMetadataTranslate(metadata)) return;
        metadata.style.setProperty('--vigil-instagram-reels-metadata-offset', `${-normalizedLift}px`);
        metadata.dataset.vigilInstagramReelsMetadataClearance = 'true';
      };
      const reconcileReelMetadataClearance = (
        metadata, card, container, viewport, navigationRect, explicitlyExpanded
      ) => {
        if (explicitlyExpanded) {
          setReelMetadataClearance(metadata, 0);
          return;
        }
        const containerRect = container.getBoundingClientRect();
        const cardRect = card.getBoundingClientRect();
        const inferredNavigationTop = viewport.bottom - containerRect.bottom >= 36
            && containerRect.bottom > viewport.top + 240
          ? containerRect.bottom
          : null;
        // The current Instagram rollout renders a reliable 0...795 Reel
        // scroller above its 79-point nav, but the nav has no stable common
        // ancestor for our semantic marker. Prefer a detected nav; otherwise
        // the scroller's measured bottom is the usable boundary.
        const usableBottom = navigationRect?.top || inferredNavigationTop;
        if (!usableBottom) {
          setReelMetadataClearance(metadata, 0);
          return;
        }
        const visibleTop = Math.max(viewport.top, containerRect.top);
        const visibleBottom = Math.min(viewport.bottom, containerRect.bottom);
        const visibleHeight = visibleBottom - visibleTop;
        if (visibleHeight < 240) return;
        // Only alter the card crossing the native snap origin. Other cards are
        // remeasured after Instagram settles them; no scroll position changes.
        const probeY = visibleTop + Math.min(56, Math.max(12, visibleHeight * 0.08));
        if (cardRect.top > probeY || cardRect.bottom <= probeY) return;
        const geometry = reelMetadataTextGeometry(metadata, cardRect);
        if (!geometry) return;
        const currentOffset = Number.parseFloat(
          metadata.style.getPropertyValue('--vigil-instagram-reels-metadata-offset')
        );
        const currentLift = Number.isFinite(currentOffset) ? Math.max(0, -currentOffset) : 0;
        const unshiftedTop = geometry.top + currentLift;
        const unshiftedBottom = geometry.bottom + currentLift;
        const safeBottom = usableBottom - 8;
        const overlap = Math.max(0, unshiftedBottom - safeBottom);
        const maximumLift = Math.max(0, unshiftedTop - (viewport.top + 8));
        setReelMetadataClearance(metadata, Math.min(overlap, maximumLift));
      };
      const installReelMetadataListeners = (metadata) => {
        if (reelsMetadataListeners.has(metadata)) return;
        reelsMetadataListeners.add(metadata);
        let mediaState = null;
        const rememberMediaState = () => {
          const card = metadata.closest('[data-vigil-instagram-reels-card="true"]');
          const media = card?.querySelector('video');
          mediaState = media instanceof HTMLVideoElement
            ? { media, muted: media.muted, paused: media.paused }
            : null;
        };
        const restoreAfterCaptionAction = () => {
          if (!mediaState) return;
          restoreMediaTapState(mediaState.media, mediaState);
        };
        metadata.addEventListener('pointerdown', rememberMediaState, { passive: true });
        metadata.addEventListener('touchstart', rememberMediaState, { passive: true });
        metadata.addEventListener('pointerup', restoreAfterCaptionAction, { passive: true });
        metadata.addEventListener('touchend', restoreAfterCaptionAction, { passive: true });
        metadata.addEventListener('click', restoreAfterCaptionAction);
      };
      const reelControlLabel = (element) => String(
        element?.getAttribute?.('aria-label') || element?.textContent || ''
      ).replace(/\s+/g, ' ').trim().toLowerCase();
      const reelSemanticControl = (root, labels, visibleOnly = true) => {
        if (!(root instanceof Element || root instanceof Document)) return null;
        const expected = new Set(labels);
        let inspected = 0;
        for (const labeled of root.querySelectorAll('[aria-label]')) {
          inspected += 1;
          if (labeled.closest('[data-vigil-instagram-repost-proxy="true"]')
              || !expected.has(reelControlLabel(labeled))) {
            if (inspected >= 200) break;
            continue;
          }
          const control = labeled.matches('button, [role="button"]')
            ? labeled
            : labeled.closest('button, [role="button"]');
          if (control && root.contains(control) && (!visibleOnly || visibleElement(control))) {
            return control;
          }
          if (inspected >= 200) break;
        }
        return null;
      };
      const reelActionRailFor = (card) => {
        const cardRect = card.getBoundingClientRect();
        const share = reelSemanticControl(card, ['share', 'share post', 'send', 'send post']);
        const controls = [
          reelSemanticControl(card, ['like', 'unlike']),
          reelSemanticControl(card, ['comment', 'comments']),
          share
        ].filter(Boolean);
        if (!share || controls.length < 2) return null;
        let candidate = share;
        let best = null;
        let depth = 0;
        while (candidate?.parentElement && candidate !== card && depth < 12) {
          candidate = candidate.parentElement;
          if (!card.contains(candidate)) break;
          const rect = candidate.getBoundingClientRect();
          const ownedControls = controls.filter((control) => candidate.contains(control));
          if (ownedControls.length >= 2
              && rect.left >= cardRect.left + cardRect.width * 0.64
              && rect.width <= Math.max(120, cardRect.width * 0.34)
              && rect.height <= cardRect.height * 0.9) best = candidate;
          depth += 1;
        }
        return best ? { rail: best, share } : null;
      };
      const showInstagramActionFeedback = (message) => {
        document.querySelectorAll('[data-vigil-instagram-action-feedback]').forEach(
          (element) => element.remove()
        );
        const feedback = document.createElement('div');
        feedback.dataset.vigilInstagramActionFeedback = 'true';
        feedback.setAttribute('role', 'status');
        feedback.textContent = message;
        document.documentElement.appendChild(feedback);
        setTimeout(() => feedback.remove(), 1800);
      };
      const setRepostProxyState = (proxy, reposted) => {
        if (!proxy?.isConnected) return;
        if (reposted) proxy.dataset.vigilReposted = 'true';
        else delete proxy.dataset.vigilReposted;
        const button = proxy.querySelector('button');
        if (button) button.setAttribute('aria-label', reposted ? 'Remove repost' : 'Repost');
      };
      const instagramRepostState = (card) => {
        if (reelSemanticControl(card, ['remove repost', 'undo repost'], false)) return true;
        if (reelSemanticControl(card, ['repost', 'repost post'], false)) return false;
        return null;
      };
      const waitForInstagramRepostConfirmation = (card, proxy, expectedState) => {
        const startedAt = performance.now();
        const confirm = () => {
          const state = instagramRepostState(card);
          if (state === expectedState) {
            setRepostProxyState(proxy, state);
            showInstagramActionFeedback(state ? 'Reposted' : 'Repost removed');
            return;
          }
          if (performance.now() - startedAt >= 1400) {
            showInstagramActionFeedback('Instagram did not confirm the repost');
            return;
          }
          setTimeout(confirm, 80);
        };
        setTimeout(confirm, 40);
      };
      const activateInstagramRepost = (card, proxy, share) => {
        const direct = reelSemanticControl(
          card,
          ['repost', 'repost post', 'remove repost', 'undo repost'],
          false
        );
        if (direct) {
          const removing = /^(?:remove|undo) repost/.test(reelControlLabel(direct));
          direct.click();
          waitForInstagramRepostConfirmation(card, proxy, !removing);
          return;
        }
        if (!share?.isConnected) {
          showInstagramActionFeedback('Repost is not available for this item');
          return;
        }
        share.click();
        const startedAt = performance.now();
        const findShareSheetRepost = () => {
          const action = reelSemanticControl(
            document,
            ['repost', 'repost post', 'remove repost', 'undo repost']
          );
          if (action) {
            const removing = /^(?:remove|undo) repost/.test(reelControlLabel(action));
            action.click();
            waitForInstagramRepostConfirmation(card, proxy, !removing);
            return;
          }
          if (performance.now() - startedAt >= 1400) {
            showInstagramActionFeedback('Repost is not available for this item');
            return;
          }
          setTimeout(findShareSheetRepost, 80);
        };
        setTimeout(findShareSheetRepost, 40);
      };
      const reconcileRepostControl = (card) => {
        const existing = reelSemanticControl(
          card,
          ['repost', 'repost post', 'remove repost', 'undo repost']
        );
        const currentProxy = card.querySelector('[data-vigil-instagram-repost-proxy="true"]');
        if (existing) {
          currentProxy?.remove();
          if (currentProxy) reelsRepostProxies.delete(currentProxy);
          return null;
        }
        const actionRail = reelActionRailFor(card);
        if (!actionRail) return currentProxy;
        if (currentProxy?.isConnected) return currentProxy;

        const proxy = document.createElement('div');
        proxy.dataset.vigilInstagramRepostProxy = 'true';
        const button = document.createElement('button');
        button.type = 'button';
        button.setAttribute('aria-label', 'Repost');
        button.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true">'
          + '<path d="M7 7h9.5a3.5 3.5 0 0 1 3.5 3.5V12"/>'
          + '<path d="m17 4 3 3-3 3"/>'
          + '<path d="M17 17H7.5A3.5 3.5 0 0 1 4 13.5V12"/>'
          + '<path d="m7 20-3-3 3-3"/>'
          + '</svg>';
        button.addEventListener('click', (event) => {
          event.preventDefault();
          event.stopImmediatePropagation();
          activateInstagramRepost(card, proxy, actionRail.share);
        });
        proxy.appendChild(button);
        let shareItem = actionRail.share;
        while (shareItem.parentElement && shareItem.parentElement !== actionRail.rail) {
          shareItem = shareItem.parentElement;
        }
        if (shareItem.parentElement === actionRail.rail) {
          actionRail.rail.insertBefore(proxy, shareItem);
        } else {
          actionRail.rail.appendChild(proxy);
        }
        reelsRepostProxies.add(proxy);
        return proxy;
      };
      const clearReelSurfaceMarkers = () => {
        reelsScrollContainers.forEach((container) => {
          container.removeAttribute('data-vigil-instagram-reels-scroll');
          container.style.removeProperty('--vigil-instagram-reels-card-height');
        });
        reelsCards.forEach((card) => {
          card.removeAttribute('data-vigil-instagram-reels-card');
          card.style.removeProperty('--vigil-instagram-reels-card-height');
          card.style.removeProperty('--vigil-instagram-reels-bottom-clearance');
        });
        reelsMetadata.forEach((metadata) => {
          metadata.removeAttribute('data-vigil-instagram-reels-metadata');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-positioned');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-expanded');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-clearance');
          metadata.removeAttribute('data-vigil-instagram-reels-translate-captured');
          metadata.style.removeProperty('--vigil-instagram-authored-metadata-bottom');
          metadata.style.removeProperty('--vigil-instagram-reels-authored-translate-x');
          metadata.style.removeProperty('--vigil-instagram-reels-authored-translate-y');
          metadata.style.removeProperty('--vigil-instagram-reels-metadata-offset');
        });
        reelsRepostProxies.forEach((proxy) => proxy.remove());
        reelsScrollContainers.clear();
        reelsCards.clear();
        reelsMetadata.clear();
        reelsRepostProxies.clear();
      };
      const normalizeReelSurface = () => {
        reelsNormalizationScheduled = false;
        reelsNormalizationTimer = 0;
        lastReelsNormalizationAt = performance.now();
        if (routeFeature(location.href) !== 'reels') {
          clearReelSurfaceMarkers();
          return;
        }
        const nextContainers = new Set();
        const nextCards = new Set();
        const nextMetadata = new Set();
        const viewport = instagramViewport();
        const navigation = document.querySelector('[data-vigil-instagram-bottom-navigation="true"]');
        const measuredNavigationRect = navigation?.getBoundingClientRect();
        const navigationRect = measuredNavigationRect
            && measuredNavigationRect.height >= 36
            && measuredNavigationRect.top > viewport.top + viewport.height * 0.55
            && measuredNavigationRect.top < viewport.bottom
          ? measuredNavigationRect
          : null;
        let inspected = 0;
        let processedCards = 0;
        for (const media of document.querySelectorAll('video, img')) {
          inspected += 1;
          if (!primaryInstagramMedia(media)) {
            if (inspected >= 160) break;
            continue;
          }
          const mediaRect = media.getBoundingClientRect();
          const nearViewport = mediaRect.bottom > viewport.top - viewport.height * 0.4
            && mediaRect.top < viewport.bottom + viewport.height * 1.4;
          if (!nearViewport) {
            if (inspected >= 160) break;
            continue;
          }
          primeReelMedia(media);
          const container = reelScrollContainerFor(media);
          const card = container && reelCardFor(media, container);
          if (!(container instanceof Element) || !(card instanceof Element)) {
            if (inspected >= 160) break;
            continue;
          }
          if (nextCards.has(card)) continue;
          processedCards += 1;
          nextContainers.add(container);
          nextCards.add(card);
          container.dataset.vigilInstagramReelsScroll = 'true';
          // Preserve Instagram's authored card size. CSS supplies only the
          // standard paging contract; it never changes scrollTop or card height.
          container.style.removeProperty('--vigil-instagram-reels-card-height');
          card.dataset.vigilInstagramReelsCard = 'true';
          card.style.removeProperty('--vigil-instagram-reels-card-height');
          card.style.removeProperty('--vigil-instagram-reels-bottom-clearance');
          let metadata = reelsMetadataByCard.get(card);
          if (!(metadata instanceof Element)
              || !metadata.isConnected || !card.contains(metadata)) {
            metadata = reelMetadataFor(card);
            if (metadata) reelsMetadataByCard.set(card, metadata);
          }
          if (metadata) {
            nextMetadata.add(metadata);
            metadata.dataset.vigilInstagramReelsMetadata = 'true';
            metadata.removeAttribute('data-vigil-instagram-reels-metadata-positioned');
            metadata.style.removeProperty('--vigil-instagram-authored-metadata-bottom');
            const explicitlyExpanded = metadata.getAttribute('aria-expanded') === 'true'
              || Boolean(metadata.querySelector('[aria-expanded="true"]'));
            if (explicitlyExpanded) metadata.dataset.vigilInstagramReelsMetadataExpanded = 'true';
            else metadata.removeAttribute('data-vigil-instagram-reels-metadata-expanded');
            reconcileReelMetadataClearance(
              metadata, card, container, viewport, navigationRect, explicitlyExpanded
            );
            installReelMetadataListeners(metadata);
          }
          reconcileRepostControl(card);
          installReelLayoutListener(container);
          if (processedCards >= 3 || inspected >= 160) break;
        }
        reelsScrollContainers.forEach((container) => {
          if (nextContainers.has(container)) return;
          container.removeAttribute('data-vigil-instagram-reels-scroll');
          container.style.removeProperty('--vigil-instagram-reels-card-height');
        });
        reelsCards.forEach((card) => {
          if (nextCards.has(card)) return;
          card.removeAttribute('data-vigil-instagram-reels-card');
          card.style.removeProperty('--vigil-instagram-reels-card-height');
          card.style.removeProperty('--vigil-instagram-reels-bottom-clearance');
        });
        reelsMetadata.forEach((metadata) => {
          if (nextMetadata.has(metadata)) return;
          metadata.removeAttribute('data-vigil-instagram-reels-metadata');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-positioned');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-expanded');
          metadata.removeAttribute('data-vigil-instagram-reels-metadata-clearance');
          metadata.removeAttribute('data-vigil-instagram-reels-translate-captured');
          metadata.style.removeProperty('--vigil-instagram-authored-metadata-bottom');
          metadata.style.removeProperty('--vigil-instagram-reels-authored-translate-x');
          metadata.style.removeProperty('--vigil-instagram-reels-authored-translate-y');
          metadata.style.removeProperty('--vigil-instagram-reels-metadata-offset');
        });
        reelsRepostProxies.forEach((proxy) => {
          const card = proxy.closest('[data-vigil-instagram-reels-card="true"]');
          if (proxy.isConnected && card && nextCards.has(card)) return;
          proxy.remove();
          reelsRepostProxies.delete(proxy);
        });
        reelsScrollContainers.clear();
        reelsCards.clear();
        reelsMetadata.clear();
        nextContainers.forEach((value) => reelsScrollContainers.add(value));
        nextCards.forEach((value) => reelsCards.add(value));
        nextMetadata.forEach((value) => reelsMetadata.add(value));
      };
      const scheduleReelSurfaceNormalization = (immediate = false) => {
        if (routeFeature(location.href) !== 'reels') {
          if (reelsScrollContainers.size || reelsCards.size || reelsMetadata.size) {
            clearTimeout(reelsNormalizationTimer);
            reelsNormalizationTimer = 0;
            reelsNormalizationScheduled = true;
            requestAnimationFrame(normalizeReelSurface);
          }
          return;
        }
        if (reelsNormalizationScheduled) return;
        const elapsed = performance.now() - lastReelsNormalizationAt;
        const delay = immediate ? 0 : Math.max(0, minimumReelsNormalizationInterval - elapsed);
        reelsNormalizationScheduled = true;
        if (!delay) {
          requestAnimationFrame(normalizeReelSurface);
          return;
        }
        reelsNormalizationTimer = setTimeout(() => {
          reelsNormalizationTimer = 0;
          requestAnimationFrame(normalizeReelSurface);
        }, delay);
      };
      const installReelLayoutListener = (container) => {
        if (reelsLayoutListeners.has(container)) return;
        reelsLayoutListeners.add(container);
        let settleTimer = 0;
        const remeasureAfterNativeSettle = () => {
          clearTimeout(settleTimer);
          settleTimer = setTimeout(scheduleReelSurfaceNormalization, 140);
        };
        container.addEventListener('scroll', remeasureAfterNativeSettle, { passive: true });
        container.addEventListener('scrollend', () => scheduleReelSurfaceNormalization(true), {
          passive: true
        });
      };

      const normalizedAccessibilityLabel = (element) => String(
        element?.getAttribute?.('aria-label') || ''
      ).replace(/\s+/g, ' ').trim().toLowerCase();
      const semanticLikeControl = (root, expectedLabel) => {
        let inspected = 0;
        for (const labeled of root.querySelectorAll('[aria-label]')) {
          inspected += 1;
          if (normalizedAccessibilityLabel(labeled) !== expectedLabel) {
            if (inspected >= 160) break;
            continue;
          }
          const control = labeled.matches('button, [role="button"]')
            ? labeled
            : labeled.closest('button, [role="button"]');
          if (control && root.contains(control) && visibleElement(control)) return control;
          if (inspected >= 160) break;
        }
        return null;
      };
      const directSemanticLikeControl = (root) => (
        semanticLikeControl(root, 'unlike') || semanticLikeControl(root, 'like')
      );
      const semanticLikeScope = (media) => {
        if (!(media instanceof HTMLImageElement || media instanceof HTMLVideoElement)) return null;
        const authoredScope = media.closest(
          '[data-vigil-instagram-reels-card="true"], article'
        );
        // Instagram's article/Reel card is itself the stable ownership
        // boundary. Its action rail can be visually clipped or finish mounting
        // after pointer-down, so visibility of that rail must not decide
        // whether the media gesture recognizer arms.
        if (authoredScope) return authoredScope;
        // Post-detail and profile-overlay rollouts do not always retain an
        // article element. Find the smallest ancestor that contains this one
        // primary media item and its exact Like/Unlike control. Keeping the
        // search bounded and semantic avoids treating Story/DM reaction hearts
        // or profile-grid thumbnails as post likes.
        let candidate = media.parentElement;
        for (let depth = 0; candidate && depth < 14; depth += 1) {
          const primaryMedia = [...candidate.querySelectorAll('video, img')]
            .filter(primaryInstagramMedia);
          if (primaryMedia.length === 1 && primaryMedia[0] === media
              && directSemanticLikeControl(candidate)) return candidate;
          if (candidate === document.body) break;
          candidate = candidate.parentElement;
        }
        return null;
      };
      const semanticLikeState = (media) => {
        const scope = semanticLikeScope(media);
        if (!scope) return { state: 'unknown', control: null, scope: null };
        const unlike = semanticLikeControl(scope, 'unlike');
        const like = semanticLikeControl(scope, 'like');
        if (unlike) return { state: 'liked', control: unlike, scope };
        if (like) {
          const pressed = like.getAttribute('aria-pressed') === 'true'
            || like.getAttribute('aria-checked') === 'true';
          return { state: pressed ? 'liked' : 'unliked', control: like, scope };
        }
        return { state: 'unknown', control: null, scope: null };
      };
      const reelMediaIdentity = (media) => String(
        media.currentSrc || media.src || media.getAttribute('poster')
          || media.closest('a[href^="/reel"], a[href^="/reels"]')?.href
          || `${media.tagName}:${media.id || ''}`
      );
      const requestedLikeFingerprints = new WeakMap();
      const fallbackInstagramHeart = () => {
        const icon = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        icon.setAttribute('viewBox', '0 0 48 48');
        const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
        path.setAttribute(
          'd',
          'M34.6 3.1c-4.5 0-7.9 2.2-10.6 5.3-2.7-3.1-6.1-5.3-10.6-5.3C5.7 3.1 0 9.2 0 16.9c0 10.5 9.4 18.4 23.1 27.7.5.3 1.3.3 1.8 0C38.6 35.3 48 27.4 48 16.9 48 9.2 42.3 3.1 34.6 3.1Z'
        );
        icon.appendChild(path);
        return icon;
      };
      const instagramHeartFor = (media) => {
        const source = semanticLikeState(media).control?.querySelector('svg');
        if (!(source instanceof SVGElement)) return fallbackInstagramHeart();
        const icon = source.cloneNode(true);
        icon.removeAttribute('aria-label');
        icon.setAttribute('aria-hidden', 'true');
        icon.querySelectorAll('[id]').forEach((node) => node.removeAttribute('id'));
        return icon;
      };
      const showInstagramLikeHeart = (media) => {
        const restorePausedFeedback = Boolean(document.querySelector(
          '[data-vigil-instagram-playback-feedback][data-state="paused"]'
        ));
        document.querySelectorAll('[data-vigil-instagram-playback-feedback]').forEach(
          (element) => element.remove()
        );
        const rect = media.getBoundingClientRect();
        const heart = document.createElement('div');
        heart.dataset.vigilInstagramLikeHeart = 'true';
        heart.setAttribute('aria-hidden', 'true');
        heart.appendChild(instagramHeartFor(media));
        heart.style.left = `${Math.max(rect.left, Math.min(rect.right, rect.left + rect.width / 2))}px`;
        heart.style.top = `${Math.max(rect.top, Math.min(rect.bottom, rect.top + rect.height / 2))}px`;
        document.documentElement.appendChild(heart);
        let removed = false;
        const remove = () => {
          if (removed) return;
          removed = true;
          heart.remove();
          if (restorePausedFeedback && media instanceof HTMLVideoElement
              && media.isConnected && media.paused) {
            showInstagramPlaybackFeedback(media, 'paused');
          }
        };
        heart.addEventListener('animationend', remove, { once: true });
        setTimeout(remove, 900);
      };
      const requestSemanticLike = (media, expectedIdentity, expectedScope) => {
        if (!media?.isConnected) return false;
        if (reelMediaIdentity(media) !== expectedIdentity
            || semanticLikeScope(media) !== expectedScope) return false;
        const result = semanticLikeState(media);
        if (result.scope !== expectedScope) return false;
        if (result.state === 'liked') return true;
        if (result.state !== 'unliked' || !result.control
            || result.control.matches(':disabled, [aria-disabled="true"]')) return false;
        const fingerprint = reelMediaIdentity(media);
        const previousRequest = requestedLikeFingerprints.get(result.control);
        const now = performance.now();
        if (previousRequest?.fingerprint === fingerprint && now - previousRequest.time < 650) return true;
        requestedLikeFingerprints.set(result.control, { fingerprint, time: now });
        result.control.click();
        return true;
      };
      let lastHandledLikeGesture = { media: null, time: 0 };
      const restoreMediaTapState = (media, state) => {
        if (!state || !media?.isConnected) return;
        if (media.muted !== state.muted) media.muted = state.muted;
        if (typeof state.defaultMuted === 'boolean'
            && media.defaultMuted !== state.defaultMuted) media.defaultMuted = state.defaultMuted;
        if (state.paused && !media.paused) media.pause();
        if (!state.paused && media.paused
            && !window.__vigilEarlyMediaGate?.isHeld?.(media)) {
          try { media.play()?.catch?.(() => {}); } catch (_) {}
        }
      };
      const preserveMediaMuteState = (media, state) => {
        if (!state || !media?.isConnected) return;
        if (media.muted !== state.muted) media.muted = state.muted;
        if (typeof state.defaultMuted === 'boolean'
            && media.defaultMuted !== state.defaultMuted) media.defaultMuted = state.defaultMuted;
      };
      const showInstagramPlaybackFeedback = (media, state) => {
        document.querySelectorAll('[data-vigil-instagram-playback-feedback]').forEach(
          (element) => element.remove()
        );
        if (!(media instanceof HTMLVideoElement) || !media.isConnected) return;
        const rect = media.getBoundingClientRect();
        const feedback = document.createElement('div');
        feedback.dataset.vigilInstagramPlaybackFeedback = 'true';
        feedback.dataset.state = state;
        feedback.setAttribute('aria-hidden', 'true');
        const icon = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        icon.setAttribute('viewBox', '0 0 48 48');
        const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
        path.setAttribute('d', state === 'paused'
          ? 'M16 10.8v26.4c0 1.5 1.7 2.4 3 1.5l20-13.2c1.3-.8 1.3-2.7 0-3.5L19 9.3c-1.3-.9-3 .1-3 1.5Z'
          : 'M13 10h8v28h-8zm14 0h8v28h-8z');
        icon.appendChild(path);
        feedback.appendChild(icon);
        feedback.style.left = `${rect.left + rect.width / 2}px`;
        feedback.style.top = `${rect.top + rect.height / 2}px`;
        document.documentElement.appendChild(feedback);
        const remove = () => feedback.remove();
        if (state === 'playing') {
          feedback.addEventListener('animationend', remove, { once: true });
          setTimeout(remove, 650);
        } else {
          media.addEventListener('play', remove, { once: true });
        }
      };
      const performInstagramSingleTap = (event, media, originalMediaState) => {
        if (!(media instanceof HTMLVideoElement) || !originalMediaState) return;
        preserveMediaMuteState(media, originalMediaState);
        if (originalMediaState.paused) {
          if (!window.__vigilEarlyMediaGate?.isHeld?.(media)) {
            try { media.play()?.catch?.(() => {}); } catch (_) {}
            showInstagramPlaybackFeedback(media, 'playing');
          }
        } else {
          try { media.pause(); } catch (_) {}
          showInstagramPlaybackFeedback(media, 'paused');
        }
      };
      const recognizeInstagramDoubleTap = (event, media, originalMediaState = null) => {
        const now = performance.now();
        // A synthesized click/dblclick often follows the pointer pair. Consume
        // every duplicate before consulting the dedupe window so the site's own
        // handler cannot toggle mute/play or follow an app-scheme link afterward.
        if (event.cancelable) event.preventDefault();
        event.stopImmediatePropagation();
        if (lastHandledLikeGesture.media === media && now - lastHandledLikeGesture.time < 650) return;
        lastHandledLikeGesture = { media, time: now };
        // The mobile site inconsistently treats a double tap as two mute/play
        // taps and, in some builds, also follows an app-scheme link. Consume the
        // recognized second tap, restore the first tap's media state, then use
        // the existing unliked Like control rather than fabricating liked state.
        restoreMediaTapState(media, originalMediaState);
        const expectedIdentity = reelMediaIdentity(media);
        const expectedScope = semanticLikeScope(media);
        if (!expectedScope) return;
        const initialState = semanticLikeState(media).state;
        if (initialState === 'liked' || initialState === 'unliked') {
          showInstagramLikeHeart(media);
        }
        if (requestSemanticLike(media, expectedIdentity, expectedScope)) return;
        // React can mount a post's action row a frame after its media. Retry a
        // few times without ever manufacturing liked state or crossing scopes.
        let feedbackShown = initialState === 'liked' || initialState === 'unliked';
        [40, 100, 180].forEach((delay) => setTimeout(() => {
          if (!requestSemanticLike(media, expectedIdentity, expectedScope) || feedbackShown) return;
          feedbackShown = true;
          showInstagramLikeHeart(media);
        }, delay));
      };

      const reelSpeedConsumedPointers = new Set();
      const consumeReelSpeedPointer = (pointerId) => {
        if (pointerId === null || pointerId === undefined) return;
        reelSpeedConsumedPointers.add(pointerId);
        setTimeout(() => reelSpeedConsumedPointers.delete(pointerId), 900);
      };
      let reelSpeedHold = null;
      const showReelSpeedFeedback = (video) => {
        document.querySelectorAll('[data-vigil-instagram-reels-speed-feedback]').forEach(
          (element) => element.remove()
        );
        const feedback = document.createElement('div');
        feedback.dataset.vigilInstagramReelsSpeedFeedback = 'true';
        feedback.setAttribute('role', 'status');
        feedback.setAttribute('aria-label', '2 times playback speed');
        feedback.textContent = '››  2× speed  ‹‹';
        const viewport = instagramViewport();
        const container = video.closest('[data-vigil-instagram-reels-scroll="true"]');
        const card = video.closest('[data-vigil-instagram-reels-card="true"]');
        const containerRect = container?.getBoundingClientRect();
        let feedbackBottomY = containerRect?.bottom || viewport.bottom;
        const metadata = card?.querySelector('[data-vigil-instagram-reels-metadata="true"]');
        const metadataGeometry = metadata && card
          ? reelMetadataTextGeometry(metadata, card.getBoundingClientRect())
          : null;
        if (metadataGeometry) feedbackBottomY = Math.min(feedbackBottomY, metadataGeometry.top - 12);
        feedback.style.setProperty(
          '--vigil-instagram-reels-speed-feedback-bottom',
          `${Math.max(16, viewport.bottom - feedbackBottomY + 12)}px`
        );
        document.documentElement.appendChild(feedback);
        return feedback;
      };
      const restoreReelSpeedHold = (consumePointer = false) => {
        const state = reelSpeedHold;
        reelSpeedHold = null;
        if (!state) return false;
        clearTimeout(state.timer);
        if (consumePointer && state.pointerId !== null && state.pointerId !== undefined) {
          consumeReelSpeedPointer(state.pointerId);
          suppressMediaClickUntil = performance.now() + 520;
        }
        state.feedback?.remove();
        if (state.active && state.video instanceof HTMLVideoElement) {
          try { state.video.playbackRate = state.originalPlaybackRate; } catch (_) {}
        }
        return state.active;
      };
      window.__vigilRestoreReelHold = () => restoreReelSpeedHold(true);
      const instagramMediaGestureExcluded = (target, media) => {
        if (!(target instanceof Element)
            || !(media instanceof HTMLImageElement || media instanceof HTMLVideoElement)) return true;
        if (target.closest(
          '[data-vigil-instagram-reels-metadata="true"], input, textarea, select, [contenteditable="true"]'
        )) return true;
        const interactive = target.closest('button, a, [role="button"], [role="link"]');
        if (!interactive) return false;
        if (!interactive.contains(media)) return true;
        const interactiveRect = interactive.getBoundingClientRect();
        const mediaRect = media.getBoundingClientRect();
        const overlapWidth = Math.max(0,
          Math.min(interactiveRect.right, mediaRect.right) - Math.max(interactiveRect.left, mediaRect.left));
        const overlapHeight = Math.max(0,
          Math.min(interactiveRect.bottom, mediaRect.bottom) - Math.max(interactiveRect.top, mediaRect.top));
        return interactiveRect.width < 120 || interactiveRect.height < 120
          || overlapWidth * overlapHeight < mediaRect.width * mediaRect.height * 0.45;
      };
      const supportsStandardInstagramMediaGestures = (media) => {
        const path = location.pathname.toLowerCase();
        if (/^\/(?:stories|direct|accounts|challenge|checkpoint)(?:\/|$)/.test(path)) {
          return false;
        }
        if (path === '/' || path === ''
            || /^\/(?:reel|reels|p|explore)(?:\/|$)/.test(path)) return true;
        // Instagram can keep the profile URL while presenting a post in a
        // modal. Support that post surface without claiming profile-grid media.
        return Boolean(media?.closest?.(
          '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
        ));
      };
      const armReelSpeedHold = (event, pointer) => {
        if (routeFeature(location.href) !== 'reels' || reelSpeedHold) return;
        const target = event.target;
        if (!(target instanceof Element)) return;
        const video = primaryMediaAtPoint(target, pointer.clientX, pointer.clientY);
        if (!(video instanceof HTMLVideoElement)
            || instagramMediaGestureExcluded(target, video)) return;
        const rect = video.getBoundingClientRect();
        const edgeWidth = Math.min(96, Math.max(52, rect.width * 0.2));
        const atSideEdge = pointer.clientX <= rect.left + edgeWidth
          || pointer.clientX >= rect.right - edgeWidth;
        if (!atSideEdge) return;
        const state = {
          video,
          pointerId: pointer.pointerId,
          pointerType: pointer.pointerType,
          x: pointer.clientX,
          y: pointer.clientY,
          timer: 0,
          active: false,
          originalPlaybackRate: video.playbackRate,
          feedback: null
        };
        state.timer = setTimeout(() => {
          if (reelSpeedHold !== state || !video.isConnected
              || routeFeature(location.href) !== 'reels'
              || video.paused || video.ended
              || window.__vigilEarlyMediaGate?.isHeld?.(video)) {
            restoreReelSpeedHold(true);
            return;
          }
          state.originalPlaybackRate = video.playbackRate;
          try { video.playbackRate = 2; } catch (_) {
            restoreReelSpeedHold(false);
            return;
          }
          state.active = true;
          state.feedback = showReelSpeedFeedback(video);
        }, 320);
        reelSpeedHold = state;
      };
      const moveReelSpeedHold = (pointer) => {
        const state = reelSpeedHold;
        if (!state || state.pointerId !== pointer.pointerId) return;
        const distance = Math.hypot(pointer.clientX - state.x, pointer.clientY - state.y);
        if (distance > (state.active ? 18 : 12)) restoreReelSpeedHold(true);
      };
      document.addEventListener('pointerdown', (event) => {
        if (!event.isPrimary || (event.pointerType === 'mouse' && event.button !== 0)) return;
        // A route/background cancellation may never receive its matching up.
        // Clear any stale numeric ID before iOS reuses it for a new gesture.
        reelSpeedConsumedPointers.delete(event.pointerId);
        armReelSpeedHold(event, event);
      }, { capture: true, passive: true });
      document.addEventListener('pointermove', (event) => {
        moveReelSpeedHold(event);
      }, { capture: true, passive: true });
      document.addEventListener('pointerup', (event) => {
        if (reelSpeedHold?.pointerId === event.pointerId) {
          const active = reelSpeedHold.active;
          restoreReelSpeedHold(active);
          if (active) {
            reelSpeedConsumedPointers.delete(event.pointerId);
            activeMediaPointers.delete(event.pointerId);
            lastMediaTap = null;
            if (event.cancelable) event.preventDefault();
            event.stopImmediatePropagation();
          }
        }
      }, { capture: true, passive: false });
      document.addEventListener('pointercancel', (event) => {
        if (reelSpeedHold?.pointerId === event.pointerId) restoreReelSpeedHold(false);
        reelSpeedConsumedPointers.delete(event.pointerId);
      }, true);
      document.addEventListener('touchend', () => {
        if (reelSpeedHold?.pointerType === 'touch') {
          restoreReelSpeedHold(reelSpeedHold.active);
        }
      }, { capture: true, passive: true });
      document.addEventListener('touchcancel', () => {
        if (reelSpeedHold?.pointerType === 'touch') restoreReelSpeedHold(false);
      }, { capture: true, passive: true });
      document.addEventListener('contextmenu', (event) => {
        if (!reelSpeedHold?.active) return;
        if (event.cancelable) event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden') restoreReelSpeedHold(true);
      });
      addEventListener('pagehide', () => restoreReelSpeedHold(true));

      const activeMediaPointers = new Map();
      const pendingMediaTaps = new Set();
      let lastMediaTap = null;
      let suppressMediaClickUntil = 0;
      const instagramDoubleTapMilliseconds = 380;
      const instagramDoubleTapDistance = 56;
      const cancelPendingMediaTap = (tap) => {
        if (!tap) return;
        tap.canceled = true;
        clearTimeout(tap.timer);
        pendingMediaTaps.delete(tap);
        if (lastMediaTap === tap) lastMediaTap = null;
      };
      const cancelAllPendingMediaTaps = () => {
        [...pendingMediaTaps].forEach(cancelPendingMediaTap);
        activeMediaPointers.clear();
        lastMediaTap = null;
        document.querySelectorAll(
          '[data-vigil-instagram-like-heart], [data-vigil-instagram-playback-feedback]'
        ).forEach((element) => element.remove());
      };
      const scheduleInstagramSingleTap = (media, mediaState, point) => {
        const tap = {
          media,
          mediaState,
          x: point.clientX,
          y: point.clientY,
          time: performance.now(),
          identity: reelMediaIdentity(media),
          canceled: false,
          timer: 0
        };
        tap.timer = setTimeout(() => {
          pendingMediaTaps.delete(tap);
          if (lastMediaTap === tap) lastMediaTap = null;
          if (tap.canceled || !media.isConnected
              || reelMediaIdentity(media) !== tap.identity) return;
          performInstagramSingleTap(null, media, mediaState);
        }, instagramDoubleTapMilliseconds);
        pendingMediaTaps.add(tap);
        lastMediaTap = tap;
        return tap;
      };
      document.addEventListener('pointerdown', (event) => {
        if (!event.isPrimary || (event.pointerType === 'mouse' && event.button !== 0)) return;
        const media = primaryMediaAtPoint(event.target, event.clientX, event.clientY);
        if (!media || instagramMediaGestureExcluded(event.target, media)
            || !supportsStandardInstagramMediaGestures(media)
            || !semanticLikeScope(media)) return;
        activeMediaPointers.set(event.pointerId, {
          media, x: event.clientX, y: event.clientY, time: performance.now(),
          mediaState: media instanceof HTMLVideoElement
            ? { muted: media.muted, defaultMuted: media.defaultMuted, paused: media.paused }
            : null
        });
      }, { capture: true, passive: true });
      document.addEventListener('pointercancel', (event) => {
        activeMediaPointers.delete(event.pointerId);
        reelSpeedConsumedPointers.delete(event.pointerId);
      }, true);
      document.addEventListener('pointerup', (event) => {
        const start = activeMediaPointers.get(event.pointerId);
        activeMediaPointers.delete(event.pointerId);
        if (reelSpeedConsumedPointers.delete(event.pointerId)) {
          lastMediaTap = null;
          if (event.cancelable) event.preventDefault();
          event.stopImmediatePropagation();
          return;
        }
        if (!start) return;
        const elapsed = performance.now() - start.time;
        const deltaX = event.clientX - start.x;
        const deltaY = event.clientY - start.y;
        const distance = Math.hypot(deltaX, deltaY);
        if (elapsed > 420 || distance > 18) {
          cancelPendingMediaTap(lastMediaTap);
          return;
        }
        const media = primaryMediaAtPoint(event.target, event.clientX, event.clientY) || start.media;
        const now = performance.now();
        if (lastMediaTap && lastMediaTap.media === media
            && now - lastMediaTap.time >= 20
            && now - lastMediaTap.time <= instagramDoubleTapMilliseconds
            && Math.hypot(event.clientX - lastMediaTap.x, event.clientY - lastMediaTap.y)
              <= instagramDoubleTapDistance) {
          suppressMediaClickUntil = now + 520;
          const firstTapState = lastMediaTap.mediaState;
          cancelPendingMediaTap(lastMediaTap);
          recognizeInstagramDoubleTap(event, media, firstTapState);
          return;
        }
        suppressMediaClickUntil = now + 560;
        if (event.cancelable) event.preventDefault();
        event.stopImmediatePropagation();
        cancelPendingMediaTap(lastMediaTap);
        scheduleInstagramSingleTap(media, start.mediaState, event);
      }, { capture: true, passive: false });
      document.addEventListener('click', (event) => {
        const media = primaryMediaAtPoint(event.target, event.clientX, event.clientY);
        if (!media || instagramMediaGestureExcluded(event.target, media)
            || !supportsStandardInstagramMediaGestures(media)
            || !semanticLikeScope(media)) return;
        if (event.detail >= 2 || performance.now() <= suppressMediaClickUntil) {
          if (event.cancelable) event.preventDefault();
          event.stopImmediatePropagation();
          if (event.detail >= 2) recognizeInstagramDoubleTap(event, media);
        }
      }, true);
      document.addEventListener('dblclick', (event) => {
        const media = primaryMediaAtPoint(event.target, event.clientX, event.clientY);
        if (!media || instagramMediaGestureExcluded(event.target, media)
            || !supportsStandardInstagramMediaGestures(media)
            || !semanticLikeScope(media)) return;
        recognizeInstagramDoubleTap(event, media);
      }, true);
      document.addEventListener('__vigilRouteChanged', cancelAllPendingMediaTaps);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden') cancelAllPendingMediaTaps();
      });
      addEventListener('pagehide', cancelAllPendingMediaTaps);

      const instagramRoute = () => {
        const path = location.pathname.toLowerCase();
        if (path === '/' || path === '') return 'feed';
        if (path === '/reel' || path.startsWith('/reel/')
            || path === '/reels' || path.startsWith('/reels/')) return 'reels';
        if ([
          '/accounts/login', '/accounts/emailsignup', '/accounts/signup',
          '/accounts/password', '/accounts/onetap'
        ].some((prefix) => path === prefix || path.startsWith(`${prefix}/`))) return 'login';
        if ([
          '/challenge', '/checkpoint', '/accounts/challenge', '/accounts/confirm',
          '/accounts/two_factor', '/accounts/verification', '/accounts/suspended',
          '/accounts/disabled'
        ].some((prefix) => path === prefix || path.startsWith(`${prefix}/`))) return 'challenge';
        if (path === '/stories' || path.startsWith('/stories/')) return 'story';
        if (path === '/direct/t' || path.startsWith('/direct/t/')) return 'directThread';
        if (path === '/direct' || path.startsWith('/direct/')) return 'directInbox';
        if (path === '/p' || path.startsWith('/p/')) return 'post';
        if (path === '/explore' || path.startsWith('/explore/')) return 'search';
        if (/^\/[^/]+\/?$/.test(path) && !path.startsWith('/accounts')) return 'profile';
        return 'other';
      };
      const blockingModalVisible = () => [...document.querySelectorAll(
        '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
      )].some(visibleElement);
      let lastSurfaceState = '';
      const reportSurface = () => {
        const underlyingRoute = instagramRoute();
        const modal = underlyingRoute === 'reels'
          ? [...document.querySelectorAll(
              '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
            )].some((dialog) => isInstagramCommentsDialog(dialog))
          : blockingModalVisible();
        const route = modal ? 'modal' : underlyingRoute;
        const blocksRefresh = modal || underlyingRoute === 'story'
          || underlyingRoute === 'directInbox' || underlyingRoute === 'directThread'
          || underlyingRoute === 'reels';
        const refreshEligible = !blocksRefresh && underlyingRoute === 'feed';
        const fullBleedTop = underlyingRoute === 'reels' || underlyingRoute === 'story';
        const state = JSON.stringify({ route, refreshEligible, blocksRefresh, fullBleedTop });
        if (state === lastSurfaceState) return;
        lastSurfaceState = state;
        window.__vigilBridge({
          type: 'surface',
          service: 'instagram',
          route,
          refreshEligible,
          blocksRefresh,
          fullBleedTop
        });
      };

      const instagramHealthSelectors = Object.freeze({
        feed: [
          'main article', 'article', 'main a[href^="/stories/"]',
          'main a[href^="/p/"]'
        ],
        login: [
          'form[action*="/accounts/login"]', 'input[name="username"]',
          'input[name="password"]', 'button[type="submit"]',
          'a[href*="/accounts/password"]'
        ],
        challenge: [
          'form', 'input[autocomplete="one-time-code"]', 'input[name*="code" i]',
          'button[type="submit"]'
        ],
        story: [
          'video', 'img', 'main video', 'main img', 'section video', 'section img',
          '[role="dialog"] video', '[role="dialog"] img',
          'button[aria-label*="next" i]', 'button[aria-label*="previous" i]'
        ],
        reels: [
          'main video', 'article video', '[role="dialog"] video',
          'main img', 'article img', '[role="dialog"] img',
          'a[href^="/reel/"]'
        ],
        directInbox: [
          'main textarea', 'main input', 'main a[href^="/direct/t/"]',
          '[role="main"] textarea', '[role="main"] input'
        ],
        directThread: [
          'main textarea', 'main input', 'main a[href^="/direct/t/"]',
          '[role="main"] textarea', '[role="main"] input'
        ],
        post: [
          'main article', 'article', 'main video', 'main img'
        ],
        search: [
          'input[placeholder*="search" i]', 'main a[href^="/p/"]',
          'main article'
        ],
        profile: [
          'main header', 'main a[href^="/p/"]', 'main article'
        ],
        other: ['form', 'article', 'video', 'img']
      });
      const instagramHealthCandidateSelector = [
        'main', '[role="main"]', 'form', 'article', 'section', 'img', 'video',
        'input', 'textarea', 'button', '[role="button"]',
        '[role="dialog"]', '[aria-modal="true"]',
        'a[href^="/stories/"]', 'a[href^="/p/"]', 'a[href^="/direct/"]'
      ].join(', ');
      const elementHasBoundedText = (element, maximumNodes = 32, maximumCharacters = 512) => {
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
        let inspected = 0;
        let characters = 0;
        const pieces = [];
        while (inspected < maximumNodes && characters < maximumCharacters) {
          const node = walker.nextNode();
          if (!node) break;
          inspected += 1;
          const parent = node.parentElement;
          if (!parent
              || parent.closest('script, style, noscript, template, [hidden], [aria-hidden="true"]')
              || !visibleElement(parent)) continue;
          const value = String(node.nodeValue || '').replace(/\s+/g, ' ').trim();
          if (!value) continue;
          const remaining = maximumCharacters - characters;
          pieces.push(value.slice(0, remaining));
          characters += Math.min(value.length, remaining);
        }
        const text = pieces.join(' ').replace(/\s+/g, ' ').trim().toLowerCase();
        if (text.length < 2) return false;
        return !/^(?:loading|please wait|just a moment|fetching|retrying)(?:[\s.…!-].*)?$/i.test(text);
      };
      const healthElementLooksUsable = (element) => {
        if (!visibleElement(element)) return false;
        if (element.matches(
          'img, video, canvas, iframe, input, textarea, select, button, [role="button"]'
        )) return true;
        if (elementHasBoundedText(element)) return true;
        const control = element.querySelector(
          'img, video, input, textarea, select, button, a[href], [role="button"]'
        );
        return Boolean(control && visibleElement(control));
      };
      const healthElementIsActionableOrMedia = (element) => {
        if (!visibleElement(element)) return false;
        const actionableSelector = [
          'img', 'video', 'canvas', 'iframe', 'input', 'textarea', 'select',
          'button', 'a[href]', '[role="button"]'
        ].join(', ');
        if (element.matches(actionableSelector)) return true;
        let inspected = 0;
        for (const control of element.querySelectorAll(actionableSelector)) {
          inspected += 1;
          if (visibleElement(control)) return true;
          if (inspected >= 32) break;
        }
        return false;
      };
      const firstUsableHealthElement = (selectors, root = document, maximum = 64) => {
        let inspected = 0;
        for (const selector of selectors) {
          for (const element of root.querySelectorAll(selector)) {
            inspected += 1;
            if (healthElementLooksUsable(element)) return element;
            if (inspected >= maximum) return null;
          }
        }
        return null;
      };
      const firstActionableHealthElement = (selectors, root = document, maximum = 64) => {
        let inspected = 0;
        for (const selector of selectors) {
          for (const element of root.querySelectorAll(selector)) {
            inspected += 1;
            if (healthElementIsActionableOrMedia(element)) return element;
            if (inspected >= maximum) return null;
          }
        }
        return null;
      };
      const boundedPageText = (maximumNodes = 160, maximumCharacters = 16_000) => {
        if (!document.body) return '';
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        const pieces = [];
        let nodeCount = 0;
        let characterCount = 0;
        while (nodeCount < maximumNodes && characterCount < maximumCharacters) {
          const node = walker.nextNode();
          if (!node) break;
          nodeCount += 1;
          const parent = node.parentElement;
          if (!parent
              || parent.closest('script, style, noscript, template, [hidden], [aria-hidden="true"]')
              || !visibleElement(parent)) continue;
          const value = String(node.nodeValue || '').replace(/\s+/g, ' ').trim();
          if (!value) continue;
          const remaining = maximumCharacters - characterCount;
          pieces.push(value.slice(0, remaining));
          characterCount += Math.min(value.length, remaining);
        }
        return pieces.join(' ').toLowerCase();
      };
      const visibleBlockingModal = () => {
        let inspected = 0;
        for (const modal of document.querySelectorAll(
          '[role="dialog"]:not([aria-hidden="true"]), [aria-modal="true"]:not([aria-hidden="true"])'
        )) {
          inspected += 1;
          if (visibleElement(modal)) return modal;
          if (inspected >= 12) break;
        }
        return null;
      };
      const authenticationSelectors = [
        'form[action*="/accounts/login"]', 'input[name="username"]',
        'input[name="password"]', 'a[href*="/accounts/login"]'
      ];
      const challengeSignalPattern = /challenge_required|checkpoint_required|security code|confirmation code|confirm (?:it.s|it's) you|suspicious login|help us confirm/;
      const failureSignalPattern = /sorry,? something went wrong|there was a problem loading|page isn.t available|please wait a few minutes before you try again|unable to load/;
      const hasUsableChallengeControls = () => {
        const containerSelector = [
          'form', '[role="dialog"]', '[aria-modal="true"]',
          '[data-testid*="challenge" i]', '[id*="challenge" i]', '[class*="challenge" i]'
        ].join(', ');
        const codeInputSelector = [
          'input[autocomplete="one-time-code"]', 'input[name*="code" i]',
          'input[inputmode="numeric"]', 'input[type="tel"]'
        ].join(', ');
        let inspectedContainers = 0;
        for (const container of document.querySelectorAll(containerSelector)) {
          inspectedContainers += 1;
          if (!visibleElement(container)) {
            if (inspectedContainers >= 32) break;
            continue;
          }
          let inspectedInputs = 0;
          for (const input of container.querySelectorAll(codeInputSelector)) {
            inspectedInputs += 1;
            if (visibleElement(input)) return true;
            if (inspectedInputs >= 16) break;
          }
          const text = String(container.innerText || container.textContent || '')
            .replace(/\s+/g, ' ').trim().toLowerCase();
          if (!challengeSignalPattern.test(text)) {
            if (inspectedContainers >= 32) break;
            continue;
          }
          let inspectedControls = 0;
          for (const control of container.querySelectorAll(
            'button, button[type="submit"], input[type="submit"], [role="button"]'
          )) {
            inspectedControls += 1;
            const label = String(
              control.innerText || control.value || control.getAttribute('aria-label') || ''
            ).replace(/\s+/g, ' ').trim().toLowerCase();
            if (visibleElement(control)
                && /^(continue|confirm|verify|next|submit|send(?: security)? code)$/.test(label)) return true;
            if (inspectedControls >= 24) break;
          }
          if (inspectedContainers >= 32) break;
        }
        return false;
      };
      const hasStrongInstagramContent = (route, pageText) => {
        if (route === 'challenge' || challengeSignalPattern.test(pageText)) {
          return hasUsableChallengeControls();
        }
        const modal = visibleBlockingModal();
        if (modal && firstActionableHealthElement(
          ['form', 'input', 'textarea', 'select', 'button', 'a[href]', '[role="button"]'],
          modal,
          32
        )) return true;
        const routeSelectors = instagramHealthSelectors[route] || instagramHealthSelectors.other;
        if (firstActionableHealthElement(routeSelectors)) return true;
        if ((route === 'feed' || route === 'login' || route === 'other')
            && firstActionableHealthElement(authenticationSelectors)) return true;
        return false;
      };
      const hasSemanticInstagramContent = (route) => {
        const selectors = instagramHealthSelectors[route] || instagramHealthSelectors.other;
        if (route === 'feed' || route === 'post') {
          return Boolean(firstActionableHealthElement(selectors));
        }
        return Boolean(firstUsableHealthElement(selectors));
      };
      const healthRouteLabel = (route) => ({
        feed: 'feed',
        login: 'login',
        challenge: 'security-check',
        story: 'story',
        reels: 'Reels',
        directInbox: 'messages',
        directThread: 'conversation',
        post: 'post',
        search: 'search',
        profile: 'profile',
        other: 'page'
      })[route] || 'page';
      let lastHealthState = '';
      let healthTimer = 0;
      let healthRouteKey = '';
      let blankStartedAt = 0;
      const publishHealth = (state, detail = '') => {
        const next = `${state}:${detail}`;
        if (next === lastHealthState) return;
        lastHealthState = next;
        window.__vigilBridge({ type: 'health', state, detail });
      };
      const scheduleHealth = (delay = 400, restart = false) => {
        if (healthTimer && !restart) return;
        if (healthTimer) clearTimeout(healthTimer);
        healthTimer = setTimeout(reportHealth, delay);
      };
      const reportHealth = () => {
        healthTimer = 0;
        const route = instagramRoute();
        const routeKey = `${route}:${location.pathname}:${location.search}`;
        const now = Date.now();
        if (routeKey !== healthRouteKey) {
          healthRouteKey = routeKey;
          blankStartedAt = now;
        }
        const pageText = boundedPageText();
        const challengeSignaled = challengeSignalPattern.test(pageText);
        const failureSignaled = failureSignalPattern.test(pageText);
        if (hasStrongInstagramContent(route, pageText)
            || (route !== 'challenge' && !challengeSignaled && !failureSignaled
              && hasSemanticInstagramContent(route))) {
          blankStartedAt = 0;
          publishHealth('ready', '');
          return;
        }
        if (!blankStartedAt) blankStartedAt = now;
        const graceMilliseconds = route === 'login' || route === 'challenge'
          ? 6000
          : route === 'story'
            ? 5000
            : 4500;
        const remaining = graceMilliseconds - (now - blankStartedAt);
        if (remaining > 0) {
          scheduleHealth(Math.min(remaining + 20, 1200));
          return;
        }
        if (route === 'challenge' || challengeSignaled) {
          publishHealth(
            'unsupported',
            'Instagram requested a security check but did not provide usable verification controls.'
          );
          return;
        }
        if (failureSignaled) {
          publishHealth(
            'degraded',
            `Instagram reported an error instead of a usable ${healthRouteLabel(route)} surface.`
          );
          return;
        }
        publishHealth(
          'degraded',
          `Instagram has not loaded a usable ${healthRouteLabel(route)} surface yet.`
        );
      };

      const reconcile = (requestedRoot = document, normalizeNavigation = false) => {
        const root = requestedRoot instanceof Element
          ? requestedRoot.closest('[data-vigil-hidden-feature], [data-vigil-native-app-prompt]') || requestedRoot
          : requestedRoot;
        elementsWithin(root, '[data-vigil-hidden-feature], [data-vigil-native-app-prompt]')
          .forEach((node) => {
            node.removeAttribute('data-vigil-hidden-feature');
            node.removeAttribute('data-vigil-native-app-prompt');
          });

        const promptControls = elementsWithin(root, 'a, button, [role="button"]').filter((node) => {
          const label = String(node.textContent || node.getAttribute('aria-label') || '').trim().toLowerCase();
          return label === 'open instagram' || label === 'get the instagram app' || label === 'download the app';
        });
        promptControls.forEach((node) => {
          node.dataset.vigilNativeAppPrompt = 'true';
        });

        if (document.documentElement.getAttribute('data-vigil-feature-suggested') !== 'available') {
          elementsWithin(root, 'article, [data-testid*="suggested" i]').forEach((node) => {
            const container = node.closest('article') || node;
            if (hasExactLeafLabel(container, 'suggested for you') || container.querySelector?.('a[href*="/explore/people/suggested"]')
                || node.matches?.('[data-testid*="suggested" i]')) {
              container.dataset.vigilHiddenFeature = 'suggested';
            }
          });
        }
        if (document.documentElement.getAttribute('data-vigil-feature-ads') !== 'available') {
          elementsWithin(root, 'article, [data-testid*="sponsored" i], [data-testid*="ad-container" i]').forEach((node) => {
            const container = node.closest('article') || node;
            if (hasExactLeafLabel(container, 'sponsored') || node.matches?.('[data-testid*="sponsored" i], [data-testid*="ad-container" i]')) {
              container.dataset.vigilHiddenFeature = 'ads';
            }
          });
        }
        if (normalizeNavigation || elementsWithin(root, 'a[href^="/reels"], a[href^="/direct"]').length) {
          normalizeBottomNavigation();
        }
        normalizeCommentSheets();
        if (normalizeNavigation) scheduleReelSurfaceNormalization();
      };
      let reconcileScheduled = false;
      let fullReconcileRequested = false;
      const reconcileRoots = new Set();
      const scheduleReconcile = (root = null, full = false) => {
        if (full) {
          fullReconcileRequested = true;
          reconcileRoots.clear();
        }
        if (root instanceof Element && !fullReconcileRequested) {
          let covered = false;
          for (const existing of reconcileRoots) {
            if (existing.contains(root)) {
              covered = true;
              break;
            }
            if (root.contains(existing)) reconcileRoots.delete(existing);
          }
          if (!covered) reconcileRoots.add(root);
          if (reconcileRoots.size >= 24) {
            fullReconcileRequested = true;
            reconcileRoots.clear();
          }
        }
        if (reconcileScheduled) return;
        reconcileScheduled = true;
        requestAnimationFrame(() => {
          reconcileScheduled = false;
          if (fullReconcileRequested || !reconcileRoots.size) {
            reconcile(document, true);
          } else {
            [...reconcileRoots].forEach((candidate) => reconcile(candidate));
          }
          fullReconcileRequested = false;
          reconcileRoots.clear();
          reportSurface();
        });
      };
      reconcile(document, true);
      reportSurface();
      new MutationObserver((records) => {
        // React routers can call a History function captured before this
        // adapter installed. Coalesce URL enforcement into this already-bounded
        // observer rather than scanning the document for route state.
        if (location.href !== lastPolicyRouteURL) scheduleRoutePolicyCheck();
        let onlyRemoval = true;
        let healthRelevant = false;
        records.forEach((record) => {
          if (record.type === 'attributes') {
            onlyRemoval = false;
            scheduleReconcile(record.target);
            if (record.target.matches?.(instagramHealthCandidateSelector)
                || record.target.closest?.(instagramHealthCandidateSelector)) healthRelevant = true;
            if (record.target.matches?.('video, img, source, picture')
                || record.attributeName === 'aria-expanded') {
              scheduleReelSurfaceNormalization();
            }
          }
          record.addedNodes?.forEach((node) => {
            onlyRemoval = false;
            if (node instanceof Element) {
              scheduleReconcile(node);
              if (node.matches(instagramHealthCandidateSelector)
                  || node.querySelector(instagramHealthCandidateSelector)) healthRelevant = true;
              if (node.matches('video, img, source, picture')
                  || node.querySelector('video, img, source, picture')) {
                scheduleReelSurfaceNormalization();
              }
              if (routeFeature(location.href) === 'reels'
                  && node.closest?.('[data-vigil-instagram-reels-card="true"]')) {
                scheduleReelSurfaceNormalization();
              }
            } else if (node.parentElement) {
              scheduleReconcile(node.parentElement);
              if (node.parentElement.closest(instagramHealthCandidateSelector)) healthRelevant = true;
            }
          });
          record.removedNodes?.forEach((node) => {
            if (node instanceof Element
                && (node.matches(instagramHealthCandidateSelector)
                  || node.querySelector(instagramHealthCandidateSelector))) healthRelevant = true;
            if (node instanceof Element
                && (node.matches('video, img, source, picture')
                  || node.querySelector('video, img, source, picture'))) {
              scheduleReelSurfaceNormalization();
            }
          });
        });
        if (reelSpeedHold?.video && !reelSpeedHold.video.isConnected) {
          restoreReelSpeedHold(true);
        }
        if (onlyRemoval) requestAnimationFrame(reportSurface);
        if (healthRelevant) scheduleHealth(450);
      }).observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
        attributes: true,
        attributeFilter: [
          'href', 'aria-label', 'aria-hidden', 'aria-modal', 'aria-expanded',
          'open', 'hidden', 'class', 'style',
          'src', 'srcset', 'sizes', 'poster'
        ]
      });
      document.addEventListener('__vigilPolicyFeaturesChanged', () => {
        scheduleReconcile(null, true);
        scheduleHealth(450);
      });
      const instagramRouteChanged = () => {
        restoreReelSpeedHold(true);
        reportSurface();
        scheduleReconcile(null, true);
        scheduleReelSurfaceNormalization(true);
        scheduleHealth(250, true);
        setTimeout(() => scheduleHealth(0, true), 2600);
      };
      document.addEventListener('__vigilRouteChanged', instagramRouteChanged);
      document.addEventListener('__vigilPageVerdictChanged', () => scheduleHealth(0, true));
      addEventListener('pageshow', () => {
        reportSurface();
        scheduleReelSurfaceNormalization();
        scheduleHealth(100, true);
      });
      window.visualViewport?.addEventListener('resize', scheduleReelSurfaceNormalization, {
        passive: true
      });
      // A speculative Reels document competes with Instagram's initial feed
      // resources on a cold connection. Keep pointer-down warming immediate,
      // but do background warming only after the first page has fully loaded
      // and enjoyed an additional quiet window.
      const scheduleBackgroundReelsWarmup = () => {
        setTimeout(scheduleReelsWarmup, 4000);
      };
      if (document.readyState === 'complete') scheduleBackgroundReelsWarmup();
      else addEventListener('load', scheduleBackgroundReelsWarmup, { once: true });
      // The adapter and its fail-closed feature CSS are installed by this point.
      // Inspect the already-present shell immediately instead of adding a fixed
      // half-second to every cold launch.
      scheduleHealth(0);
      setTimeout(() => scheduleHealth(0, true), 3500);
      setTimeout(() => scheduleHealth(0, true), 7000);
    })();
    """#

}
