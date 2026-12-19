(() => {
// URL shape is eligibility only. Permission to read a post lives in the
// extension background and is issued only for a click from an external search.
function redditReviewHost(value) {
    try {
        return /(^|\.)(reddit\.com|redd\.it|redditmedia\.com)$/iu.test(new URL(value).hostname);
    }
    catch {
        return false;
    }
}
function redditReviewPostId(value) {
    try {
        const url = new URL(value);
        if (url.protocol !== "https:" || url.username || url.password || url.port
            || !/^(www\.|old\.|new\.|np\.|m\.)?reddit\.com$/iu.test(url.hostname))
            return null;
        // JSON, galleries, media viewers, feeds, short links and user posts are
        // deliberately excluded. Comment permalinks stay inside the selected post.
        const match = url.pathname.match(/^\/(?:r\/[a-z0-9_]+\/)?comments\/([a-z0-9]+)(?:\/[^/.]+(?:\/[a-z0-9]+)?)?\/?$/iu);
        return match?.[1].toLowerCase() || null;
    }
    catch {
        return null;
    }
}
function redditReviewSearchPage(value) {
    try {
        const url = new URL(value);
        if (url.protocol !== "https:" || url.username || url.password || url.port)
            return null;
        const host = url.hostname.toLowerCase();
        const google = /^(www\.)?google\.(com|co\.uk|com\.au|ca|de|fr|co\.in)$/u.test(host) && url.pathname === "/search";
        const supported = google
            || (["www.bing.com", "bing.com", "search.brave.com", "kagi.com", "search.yahoo.com"].includes(host) && url.pathname === "/search")
            || (["duckduckgo.com", "www.duckduckgo.com", "html.duckduckgo.com"].includes(host) && ["/", "/html/", "/html"].includes(url.pathname));
        if (!supported || !(url.searchParams.get(host === "search.yahoo.com" ? "p" : "q") || "").trim())
            return null;
        // Tracking, pagination and a changed hash do not constitute a new search.
        const query = (url.searchParams.get(host === "search.yahoo.com" ? "p" : "q") || "").trim().replace(/\s+/gu, " ").toLowerCase();
        const identity = new URL(url.origin + url.pathname);
        identity.searchParams.set("q", query);
        return identity.href;
    }
    catch {
        return null;
    }
}
// Recognize wrapped Reddit links even when they point to a forbidden feed.
// Otherwise an ineligible /url link looks opaque and reaches Safari's loader.
function redditReviewTarget(value) {
    try {
        let url = new URL(value);
        if (/^(www\.)?google\.(com|co\.uk|com\.au|ca|de|fr|co\.in)$/u.test(url.hostname) && url.pathname === "/url") {
            url = new URL(url.searchParams.get("url") || url.searchParams.get("q") || "");
        }
        else if (/(^|\.)duckduckgo\.com$/u.test(url.hostname) && url.pathname === "/l/") {
            url = new URL(url.searchParams.get("uddg") || "");
        }
        else if (/^(www\.)?bing\.com$/u.test(url.hostname) && url.pathname === "/ck/a") {
            const encoded = url.searchParams.get("u") || "";
            if (!encoded.startsWith("a1"))
                return null;
            url = new URL(atob(encoded.slice(2).replace(/-/gu, "+").replace(/_/gu, "/")));
        }
        return redditReviewHost(url.href) ? url.href : null;
    }
    catch {
        return null;
    }
}
function redditReviewDestination(value) {
    const target = redditReviewTarget(value);
    return target && redditReviewPostId(target) ? target : null;
}
// Google sometimes keeps the destination opaque until its /goto redirect.
// A short-lived navigation ticket can follow this wrapper; it is not a post
// grant until the browser actually arrives at a supported Reddit permalink.
function redditReviewRedirect(value, source) {
    try {
        const url = new URL(value);
        const page = new URL(source);
        return Boolean(redditReviewSearchPage(source) && url.protocol === "https:" && !url.username && !url.password && !url.port
            && url.hostname === page.hostname && ["/goto", "/url", "/l/", "/ck/a"].includes(url.pathname));
    }
    catch {
        return false;
    }
}
function vigilReturnPage(value, extensionRoot) {
    try {
        const url = new URL(value);
        const root = new URL(extensionRoot);
        if (url.protocol === root.protocol && url.host === root.host && ["/blocked.html", "/reddit-review-blocked.html", "/search-break.html"].includes(url.pathname))
            return true;
        return url.protocol === "http:" && ["127.0.0.1", "localhost"].includes(url.hostname) && url.pathname === "/blocked";
    }
    catch {
        return false;
    }
}

// This function is also embedded in classic extension scripts and block pages.
// Keep it self-contained: every destination still runs ordinary browser guards.
function blockedPageBack(destination = "", exhausted = false) {
    const state = blockedPageBack;
    const now = Date.now();
    if ((state.busyUntil || 0) > now)
        return;
    const key = "vigil-blocked-page-back";
    if (destination && destination !== "about:blank") {
        try {
            sessionStorage.removeItem(key);
        }
        catch { /* Storage can be unavailable in private tabs. */ }
        state.attempt = undefined;
        state.busyUntil = now + 1500;
        location.replace(destination);
        return;
    }
    if (!exhausted && history.length > 1) {
        let previous = state.attempt;
        const navigation = globalThis.navigation;
        const entry = navigation?.currentEntry;
        try {
            const stored = JSON.parse(sessionStorage.getItem(key) || "null");
            const earlierEntry = stored?.entryKey && entry && navigation?.entries().some(candidate => candidate.key === stored.entryKey && candidate.index > entry.index);
            // A tab-wide timestamp cannot distinguish a denied-entry bounce from a
            // successful Back followed by Forward and reload. Reuse it only when the
            // attempted blocker remains ahead of this earlier history entry.
            if (earlierEntry)
                previous = stored || previous;
        }
        catch { /* Retain the in-document fallback when provenance is unavailable. */ }
        const retry = previous && Number.isInteger(previous.steps) && previous.steps > 0
            && Number.isInteger(previous.length) && previous.length >= history.length
            && previous.at <= now && now - previous.at < 30_000;
        const steps = retry && previous ? previous.steps + 1 : 1;
        if (steps < history.length) {
            // A denied entry can redirect back here after native Back. Remember the
            // attempt in this tab and advance past it on a retry, including reloads.
            state.attempt = { steps, length: history.length, at: now, entryKey: entry?.key };
            try {
                sessionStorage.setItem(key, JSON.stringify(state.attempt));
            }
            catch { /* The same document still remembers retries. */ }
            state.busyUntil = now + 1500;
            const source = location.href;
            const fallback = setTimeout(() => {
                if (location.href !== source)
                    return;
                // history.length includes forward entries. If the larger traversal
                // overshoots the beginning, a single step can still reach a real page.
                if (steps > 1)
                    history.back();
                state.busyUntil = 0;
                blockedPageBack("", true);
            }, 1500);
            // A timer frozen in BFCache must not navigate when this page is restored.
            addEventListener("pagehide", () => { clearTimeout(fallback); state.attempt = undefined; state.busyUntil = 0; }, { once: true });
            if (steps === 1)
                history.back();
            else
                history.go(-steps);
            return;
        }
    }
    let status = document.querySelector("#vigilBackStatus");
    if (!status) {
        status = document.createElement("p");
        status.id = "vigilBackStatus";
        status.className = "message";
        status.hidden = true;
        status.setAttribute("role", "status");
        (document.querySelector("main") || document.body).append(status);
    }
    status.textContent = "There isn’t an available previous page in this tab. Close this tab or enter another address.";
    const back = document.querySelector("#leaveBlockedPage");
    back?.setAttribute("aria-describedby", status.id);
    back?.setAttribute("title", status.textContent);
}

const reviewApi = globalThis.browser || chrome;
function reviewBlocked() {
    if (window !== window.top) {
        location.replace("about:blank");
        return;
    }
    if (returnPending)
        return;
    returnPending = true;
    let settled = false;
    const finish = (result) => {
        if (settled)
            return;
        settled = true;
        clearTimeout(fallback);
        if (result?.handled) {
            returnPending = false;
            return;
        }
        if (result?.ok && result.url && result.url !== "about:blank")
            blockedPageBack(result.url);
        else if (onReturnPage && !document.querySelector('[data-vigil-quiet-return]')) {
            returnPending = false;
            blockedPageBack("", result?.exhausted);
        }
        else
            location.replace("about:blank");
    };
    const fallback = setTimeout(finish, 4000);
    try {
        void reviewApi.runtime.sendMessage({ type: "VIGIL_REDDIT_REVIEW", action: "return", sourceUrl: location.href })
            .then(finish, () => finish());
    }
    catch {
        finish();
    }
}
let returnPending = false;
const onReturnPage = vigilReturnPage(location.href, reviewApi.runtime.getURL("/"));
if (onReturnPage) {
    addEventListener("pageshow", () => { returnPending = false; });
    addEventListener("click", event => {
        const target = event.target instanceof Element ? event.target.closest("#leaveBlockedPage") : null;
        if (!target)
            return;
        event.preventDefault();
        event.stopImmediatePropagation();
        reviewBlocked();
    }, true);
    const quietReturn = () => {
        if (document.querySelector('[data-vigil-quiet-return]'))
            reviewBlocked();
    };
    if (document.readyState === "loading")
        document.addEventListener("DOMContentLoaded", quietReturn, { once: true });
    else
        quietReturn();
}
function reviewAnchor(event) {
    for (const node of event.composedPath()) {
        if (node instanceof Element) {
            const anchor = node.closest("a[href]");
            if (anchor instanceof HTMLAnchorElement)
                return anchor;
        }
    }
    return null;
}
function reviewSocialControl(element) {
    if (reviewAppControl(element))
        return true;
    if (!element.matches("button, [role='button']"))
        return false;
    const label = [element.getAttribute("aria-label"), element.getAttribute("title"), element.textContent].filter(Boolean).join(" ").trim();
    return /^(?:upvote|downvote|reply|create post|join|follow|chat|share|award|log in|sign up)(?:\b|$)/iu.test(label);
}
function reviewAppControl(element) {
    if (!element.matches("a[href], button, [role='button']"))
        return false;
    const label = [element.getAttribute("aria-label"), element.getAttribute("title"), element.textContent].filter(Boolean).join(" ").trim();
    if (/^(?:open(?: in)?|use|get|download|install|try|continue (?:in|to))(?: the)? (?:reddit )?app(?:\b|$)/iu.test(label))
        return true;
    if (!(element instanceof HTMLAnchorElement))
        return false;
    try {
        const url = new URL(element.href);
        return ["itms-apps:", "itms:", "reddit:"].includes(url.protocol)
            || ["apps.apple.com", "itunes.apple.com", "play.google.com", "reddit.app.link"].includes(url.hostname);
    }
    catch {
        return false;
    }
}
// Only an actual result click in an external search document can ask the
// background to open Reddit. It persists the grant before doing navigation.
function reviewSearchClick(event) {
    if (!event.isTrusted || !redditReviewSearchPage(location.href) || event.button > 1)
        return;
    const anchor = reviewAnchor(event);
    if (!anchor)
        return;
    const destination = redditReviewDestination(anchor.href) || (redditReviewRedirect(anchor.href, location.href) ? anchor.href : null);
    if (!destination && !redditReviewHost(anchor.href))
        return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (!destination)
        return;
    void reviewApi.runtime.sendMessage({ type: "VIGIL_REDDIT_REVIEW", action: "open", url: destination, sourceUrl: location.href,
        newTab: event.button === 1 || event.metaKey || event.ctrlKey || event.shiftKey || anchor.target === "_blank" })
        .catch(() => { });
}
for (const eventName of ["click", "auxclick"])
    addEventListener(eventName, event => {
        if (redditReviewHost(location.href))
            return;
        const anchor = reviewAnchor(event);
        const target = anchor && redditReviewTarget(anchor.href);
        if (target && !redditReviewPostId(target)) {
            event.preventDefault();
            event.stopImmediatePropagation();
        }
    }, true);
addEventListener("click", reviewSearchClick, true);
addEventListener("auxclick", reviewSearchClick, true);
if (redditReviewHost(location.href)) {
    const initialPost = redditReviewPostId(location.href);
    let authorized = false;
    let revoked = false;
    let pendingForm = null;
    let lastURL = location.href;
    const pendingStyle = document.createElement("style");
    pendingStyle.textContent = "html { visibility:hidden !important; }";
    const concealPending = () => {
        if (!pendingStyle.isConnected && document.documentElement)
            document.documentElement.append(pendingStyle);
    };
    concealPending();
    const rootObserver = new MutationObserver(concealPending);
    rootObserver.observe(document, { childList: true, subtree: true });
    const revoke = () => {
        revoked = true;
        authorized = false;
        document.documentElement?.removeAttribute("data-vigil-review-reader");
        concealPending();
    };
    const block = () => { revoke(); reviewBlocked(); };
    const timer = setTimeout(block, 5000);
    addEventListener("pagehide", () => { clearTimeout(timer); revoke(); });
    if (window !== window.top || !initialPost)
        block();
    else
        checkPermission();
    function checkPermission() {
        if (revoked)
            return;
        void reviewApi.runtime.sendMessage({ type: "VIGIL_REDDIT_REVIEW", action: "check", sourceUrl: location.href }).then(result => {
            if (revoked)
                return;
            if (result?.retry && !result.ok) {
                setTimeout(checkPermission, 50);
                return;
            }
            clearTimeout(timer);
            if (!initialPost || !result?.ok || redditReviewPostId(location.href) !== initialPost) {
                block();
                return;
            }
            rootObserver.disconnect();
            installReviewReader(initialPost, () => {
                // Safari's declarative content blocker can run without this script.
                // This is a display signal only. Never read it to authorize navigation.
                if (!revoked && document.documentElement?.getAttribute("data-vigil-review-reader") !== ""
                    && redditReviewPostId(location.href) === initialPost) {
                    document.documentElement?.setAttribute("data-vigil-review-reader", "");
                }
            });
            authorized = true;
            pendingStyle.remove();
            // Reddit's automatic document check may submit before the tab grant check
            // resolves. Replay only a GET to this exact post after authorization.
            const form = pendingForm;
            pendingForm = null;
            if (form?.isConnected && form.method.toLowerCase() === "get" && redditReviewPostId(form.action) === initialPost)
                form.requestSubmit();
        }, block);
    }
    const guard = (event) => {
        if (event instanceof KeyboardEvent && event.key !== "Enter" && event.key !== " ")
            return;
        const anchor = reviewAnchor(event);
        const target = event.composedPath().find(node => node instanceof Element);
        if (event.type === "submit" && event.target instanceof HTMLFormElement && !authorized
            && initialPost && event.target.method.toLowerCase() === "get" && redditReviewPostId(event.target.action) === initialPost)
            pendingForm = event.target;
        const forbidden = !authorized || event.composedPath().some(node => node instanceof Element && reviewSocialControl(node))
            || target?.closest("[data-vigil-review-label], [data-vigil-review-meta]")
            || (anchor && redditReviewHost(anchor.href) && redditReviewPostId(anchor.href) !== initialPost)
            || target?.closest("textarea, [contenteditable='true'], input[type='search'], [role='searchbox'], shreddit-composer, [data-testid='post-composer']");
        if (forbidden) {
            if (event.cancelable)
                event.preventDefault();
            event.stopImmediatePropagation();
        }
        if (event.type === "submit" && event.target instanceof HTMLFormElement) {
            const action = new URL(event.target.action || location.href, location.href);
            if (event.target.method.toLowerCase() !== "get" || redditReviewPostId(action.href) !== initialPost) {
                event.preventDefault();
                event.stopImmediatePropagation();
            }
        }
    };
    for (const name of ["click", "auxclick", "keydown", "submit", "beforeinput"])
        addEventListener(name, guard, true);
    const checkNavigation = () => {
        if (location.href === lastURL)
            return;
        lastURL = location.href;
        if (redditReviewPostId(lastURL) !== initialPost)
            block();
    };
    addEventListener("popstate", checkNavigation, true);
    addEventListener("hashchange", checkNavigation, true);
    setInterval(checkNavigation, 100);
    // BFCache must re-check permission after the background revoked the tab grant.
    addEventListener("pageshow", event => { if (event.persisted) {
        concealPending();
        location.reload();
    } });
}
function installReviewReader(post, readerReady) {
    const hidden = "[data-vigil-review-hidden], header, nav, aside, footer, [role='navigation'], [role='search'], #header, #sr-header-area, .side, .footer-parent, reddit-search-large, reddit-search-small, shreddit-composer, shreddit-recommendation-feed, shreddit-related-posts, [slot='right-sidebar'], [slot='left-sidebar'], #right-sidebar-container, #left-sidebar-container, textarea, [contenteditable='true'], input[type='search'], .arrow, .reply-button, .commentarea > form";
    const roots = new Map();
    const styles = new WeakMap();
    const labels = new WeakMap();
    const metadata = new WeakMap();
    const discussion = "shreddit-post, shreddit-comment, .thing.link, .thing.comment, [data-testid='post-container'], [data-testid='comment']";
    // These are text-only mirrors. Original links and headers stay hidden and
    // the capture guard also stops site handlers on their inert replacements.
    const identityLink = (anchor) => {
        try {
            const url = new URL(anchor.href);
            return /^(?:www\.|old\.|new\.|np\.|m\.)?reddit\.com$/iu.test(url.hostname)
                && /^\/(?:u|user|r)\/[^/]+\/?$/iu.test(url.pathname);
        }
        catch {
            return false;
        }
    };
    const updateText = (element, value) => {
        if (element.textContent !== value)
            element.textContent = value;
    };
    const hide = (element) => {
        if (!element.hasAttribute("data-vigil-review-hidden"))
            element.setAttribute("data-vigil-review-hidden", "");
    };
    let queued = false;
    const scan = () => {
        queued = false;
        observe(document);
        for (const [root, observer] of roots) {
            if (root instanceof ShadowRoot && !root.host.isConnected) {
                observer.disconnect();
                roots.delete(root);
                continue;
            }
            observe(root);
            for (const element of root.querySelectorAll("*"))
                if (element.shadowRoot)
                    observe(element.shadowRoot);
            for (const anchor of root.querySelectorAll("a[href]")) {
                const appControl = reviewAppControl(anchor);
                if (appControl || (redditReviewHost(anchor.href) && redditReviewPostId(anchor.href) !== post))
                    hide(anchor);
                let label = labels.get(anchor);
                if (!appControl && identityLink(anchor) && anchor.textContent?.trim()) {
                    if (!label) {
                        label = document.createElement("span");
                        label.setAttribute("data-vigil-review-label", "");
                        labels.set(anchor, label);
                    }
                    updateText(label, anchor.textContent.trim());
                    const slot = anchor.getAttribute("slot");
                    if (slot !== label.getAttribute("slot")) {
                        if (slot === null)
                            label.removeAttribute("slot");
                        else
                            label.setAttribute("slot", slot);
                    }
                    if (anchor.nextSibling !== label)
                        anchor.after(label);
                }
                else
                    label?.remove();
            }
            for (const label of root.querySelectorAll("[data-vigil-review-label]")) {
                const anchor = label.previousSibling;
                if (!(anchor instanceof HTMLAnchorElement) || labels.get(anchor) !== label)
                    label.remove();
            }
            // Modern Reddit puts author names inside <header>, which remains
            // concealed with the navigation. Recreate only its author/time text,
            // inside the original post/comment so safety-hidden parents stay hidden.
            for (const card of root.querySelectorAll(discussion)) {
                const content = card.shadowRoot || card;
                const own = (element) => element.closest(discussion) === card
                    || (element.getRootNode() === card.shadowRoot && !element.closest(discussion));
                const header = Array.from(content.querySelectorAll("header")).find(own);
                const authorLink = header && Array.from(header.querySelectorAll("a[href]"))
                    .find(anchor => identityLink(anchor) && /^\/(?:u|user)\//iu.test(new URL(anchor.href).pathname));
                const author = authorLink?.textContent?.trim() || card.getAttribute("author") || card.getAttribute("data-author");
                const community = header && Array.from(header.querySelectorAll("a[href]"))
                    .find(anchor => identityLink(anchor) && /^\/r\//iu.test(new URL(anchor.href).pathname))?.textContent?.trim();
                const time = header?.querySelector("time");
                let row = metadata.get(card);
                const inlineAuthor = Array.from(card.querySelectorAll(".author, [slot='authorName'], [data-testid='comment_author_link']"))
                    .concat(content === card ? [] : Array.from(content.querySelectorAll(".author, [slot='authorName'], [data-testid='comment_author_link']"))).some(own);
                if (author && (header || !inlineAuthor)) {
                    if (!row) {
                        row = document.createElement("div");
                        row.setAttribute("data-vigil-review-meta", "");
                        metadata.set(card, row);
                    }
                    updateText(row, `${community ? `${community} · ` : ""}${author}${time?.textContent?.trim() ? ` · ${time.textContent.trim()}` : ""}`);
                    if (row.parentNode !== content)
                        content.prepend(row);
                }
                else
                    row?.remove();
            }
            for (const card of root.querySelectorAll("shreddit-post, shreddit-search-result, article, .thing.link, [data-testid='post-container']")) {
                const candidate = card.getAttribute("permalink") || card.getAttribute("content-href") || card.querySelector("a[href*='/comments/']")?.href;
                const id = (card.getAttribute("data-fullname") || card.getAttribute("id") || "").match(/^t3_([a-z0-9]+)$/iu)?.[1];
                if (id ? id !== post : candidate && redditReviewPostId(new URL(candidate, location.href).href) !== post)
                    hide(card);
            }
            for (const button of root.querySelectorAll("button, [role='button']")) {
                if (reviewSocialControl(button))
                    hide(button);
            }
        }
        readerReady();
    };
    const schedule = () => { if (!queued) {
        queued = true;
        queueMicrotask(scan);
    } };
    const observe = (root) => {
        if (root === document && !document.documentElement)
            return;
        let style = styles.get(root);
        if (!style) {
            style = document.createElement("style");
            style.textContent = `${reviewReaderAppearance}\n${hidden} { display:none !important; visibility:hidden !important; }`;
            styles.set(root, style);
        }
        if (!style.isConnected)
            (root === document ? document.documentElement : root).append(style);
        if (roots.has(root))
            return;
        const observer = new MutationObserver(schedule);
        roots.set(root, observer);
        observer.observe(root, { childList: true, subtree: true, attributes: true,
            attributeFilter: ["href", "permalink", "content-href", "id", "data-fullname", "aria-label", "title", "author", "data-author", "slot"], characterData: true });
    };
    scan();
    setInterval(scan, 1000);
}
// Presentation never overrides display/visibility on Reddit content: the
// independent mature-content guards retain authority over every element.
const reviewReaderAppearance = `
  :root, :host {
    --vigil-reader-bg: #f6f7f8; --vigil-reader-surface: #fff;
    --vigil-reader-text: #1a282d; --vigil-reader-muted: #576f76;
    --vigil-reader-line: #dce1e3; --vigil-reader-accent: #d93900;
  }
  @media (prefers-color-scheme: dark) {
    :root, :host {
      --vigil-reader-bg: #0e1113; --vigil-reader-surface: #181c1f;
      --vigil-reader-text: #eef1f3; --vigil-reader-muted: #a8b5ba;
      --vigil-reader-line: #343e42; --vigil-reader-accent: #ff6b35;
    }
  }
  html { background: var(--vigil-reader-bg) !important; color-scheme: light dark; }
  body {
    margin: 0 !important; padding: 0 24px 48px !important;
    background: var(--vigil-reader-bg) !important; color: var(--vigil-reader-text) !important;
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif !important;
    font-size: 15px; line-height: 1.55;
  }
  body::before {
    content: 'reddit'; display: block; box-sizing: border-box;
    max-width: 850px; margin: 0 auto 24px; padding: 18px 0 14px;
    border-bottom: 1px solid var(--vigil-reader-line);
    color: var(--vigil-reader-accent); font-size: 30px; font-weight: 800; letter-spacing: -1.2px;
  }
  main, body > .content, .main-container, #main-content {
    box-sizing: border-box; width: 100% !important; max-width: 850px !important;
    margin-inline: auto !important; min-width: 0 !important;
  }
  .grid-container { grid-template-columns: minmax(0, 850px) !important; justify-content: center; }
  shreddit-post, .thing.link, [data-testid='post-container'] {
    box-sizing: border-box; background: var(--vigil-reader-surface) !important;
    color: var(--vigil-reader-text) !important; border: 1px solid var(--vigil-reader-line) !important;
    border-radius: 16px !important; padding: 24px !important; margin-bottom: 24px !important;
  }
  h1, [slot='title'], .thing.link .title {
    color: var(--vigil-reader-text) !important; font-size: clamp(23px, 3vw, 30px) !important;
    font-weight: 700 !important; line-height: 1.25 !important; letter-spacing: -.5px;
  }
  [data-vigil-review-label], [data-vigil-review-meta] {
    color: var(--vigil-reader-muted); font-size: 12px; font-weight: 600; line-height: 1.5;
    cursor: text; overflow-wrap: anywhere;
  }
  [data-vigil-review-meta] { margin-bottom: 10px; }
  shreddit-comment, .thing.comment, [data-testid='comment'] {
    color: var(--vigil-reader-text); padding-block: 12px;
  }
  .thing.comment > .child, shreddit-comment > [slot='children'], [data-testid='comment'] > .replies {
    border-left: 1px solid var(--vigil-reader-line) !important;
    margin-left: 10px !important; padding-left: 20px !important;
  }
  .md, [slot='text-body'], [data-testid='comment'] p { color: var(--vigil-reader-text); line-height: 1.65; overflow-wrap: anywhere; }
  .md p, [slot='text-body'] p { margin-block: 8px 12px; }
  blockquote { border-left: 3px solid var(--vigil-reader-line); margin-inline: 0; padding-left: 16px; }
  pre { max-width: 100%; overflow-x: auto; border-radius: 8px; padding: 12px; }
  @media (max-width: 600px) {
    body { padding-inline: 14px !important; }
    body::before { margin-bottom: 16px; padding-top: 12px; font-size: 27px; }
    shreddit-post, .thing.link, [data-testid='post-container'] { padding: 18px !important; border-radius: 12px !important; }
    .thing.comment > .child, shreddit-comment > [slot='children'], [data-testid='comment'] > .replies {
      margin-left: 6px !important; padding-left: 12px !important;
    }
  }
`;

})();
