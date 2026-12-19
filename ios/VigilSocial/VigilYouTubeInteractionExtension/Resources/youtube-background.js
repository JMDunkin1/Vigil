// BEGIN GENERATED YOUTUBE EMBED POLICY
function youtubeEmbedID(value) {
    try {
        const url = new URL(value);
        if (url.protocol !== 'https:' || url.username || url.password || (url.port && url.port !== '443')
            || !/^(www\.|m\.)?youtube(?:-nocookie)?\.com$/.test(url.hostname)
            || url.searchParams.has('list') || url.searchParams.has('playlist'))
            return null;
        return /^\/embed\/([\w-]{11})\/?$/.exec(url.pathname)?.[1] || null;
    }
    catch {
        return null;
    }
}
function createYouTubeEmbedPolicy(api) {
    const queues = new Map();
    function serial(tabId, operation) {
        const next = (queues.get(tabId) || Promise.resolve()).catch(() => { }).then(operation);
        void queues.set(tabId, next);
        const cleanup = () => { if (queues.get(tabId) === next)
            queues.delete(tabId); };
        void next.then(cleanup, cleanup);
        return next;
    }
    const key = (tabId) => `youtube-embeds:${tabId}`;
    async function inspect(sender, register) {
        const tabId = sender.tab?.id, frameId = sender.frameId;
        if (tabId === undefined || frameId === undefined || frameId <= 0)
            return null;
        return serial(tabId, async () => {
            const frames = await api.frames(tabId);
            const frame = frames?.find(item => item.frameId === frameId);
            const top = frames?.find(item => item.frameId === 0);
            if (!frame || !top || frame.url !== sender.url
                || (sender.documentId && frame.documentId && sender.documentId !== frame.documentId))
                return null;
            const topIdentity = top.documentId || top.url;
            const stored = (await api.storage.get(key(tabId)))[key(tabId)];
            const record = stored?.top === topIdentity ? stored : { top: topIdentity, frames: {} };
            const id = youtubeEmbedID(frame.url);
            let parent = frame, external = true;
            const seen = new Set([frameId]);
            while (parent.frameId !== 0) {
                const ancestor = frames.find(item => item.frameId === parent.parentFrameId);
                if (!ancestor || seen.has(ancestor.frameId)) {
                    external = false;
                    break;
                }
                seen.add(ancestor.frameId);
                const url = new URL(ancestor.url);
                if (!/^https?:$/.test(url.protocol) || /(^|\.)(youtube(?:-nocookie)?\.com|youtu\.be)$/.test(url.hostname)) {
                    external = false;
                    break;
                }
                parent = ancestor;
            }
            // Pin the first document in each frame until the containing page reloads.
            // A recommendation navigating that frame must not mint another exemption.
            if (register && !Object.hasOwn(record.frames, String(frameId))) {
                record.frames[frameId] = external ? id : null;
                await api.storage.set({ [key(tabId)]: record });
            }
            return external && id && record.frames[frameId] === id ? id : null;
        });
    }
    return {
        register: (sender) => inspect(sender, true),
        eligible: async (sender, videoId) => Boolean(videoId && await inspect(sender, false) === videoId),
        reset: (tabId) => serial(tabId, () => api.storage.set({ [key(tabId)]: null }))
    };
}
// END GENERATED YOUTUBE EMBED POLICY
const youtubeEmbeds = createYouTubeEmbedPolicy({
  storage: browser.storage.local,
  frames: tabId => browser.webNavigation.getAllFrames({ tabId })
});
const youtubeNavigationPending = new Map();
function serializeYouTubeNavigation(tabId, work) {
  const next = (youtubeNavigationPending.get(tabId) || Promise.resolve()).catch(() => {}).then(work);
  youtubeNavigationPending.set(tabId, next);
  const cleanup = () => { if (youtubeNavigationPending.get(tabId) === next) youtubeNavigationPending.delete(tabId); };
  void next.then(cleanup, cleanup);
  return next;
}
browser.webNavigation.onCommitted.addListener(details => {
  void (details.frameId === 0 ? youtubeEmbeds.reset(details.tabId)
    : youtubeEmbeds.register({ tab: { id: details.tabId }, frameId: details.frameId, url: details.url, documentId: details.documentId })).catch(() => {});
});
browser.tabs.onRemoved.addListener(tabId => { void youtubeEmbeds.reset(tabId).catch(() => {}); });

browser.runtime.onMessage.addListener((message, sender) => {
  if (message?.type === 'VIGIL_YOUTUBE_EXTERNAL_LINK') {
    return (async () => {
      // Only the external top-level document can attest to a result click.
      // YouTube pages, embeds, and page-world bridge messages cannot grant it.
      const source = new URL(sender.url || 'about:blank');
      if (sender.frameId !== 0 || sender.tab?.id === undefined || !/^https?:$/.test(source.protocol)
          || isYouTube(source.href)) return { ok: false };
      const target = new URL(message.url);
      const id = youtubeVideoID(target);
      if (!id) return { ok: false };
      const result = await browser.runtime.sendNativeMessage('tech.caseline.vigil', { action: 'external', videoId: id });
      if (result?.ok) await browser.storage.local.set({ [`youtube-handoff:${sender.tab.id}`]: { id, eligible: true } });
      return result;
    })().catch(() => ({ ok: false }));
  }
  if (message?.type !== 'VIGIL_YOUTUBE') return undefined;
  const host = new URL(sender.url || 'about:blank').hostname;
  if (!/^(www\.|m\.)?youtube(?:-nocookie)?\.com$/.test(host) || ['external', 'browser-filter-health', 'browser-navigation'].includes(message.youtube?.action)) return Promise.resolve({ ok: false });
  const reply = (async () => {
    // A document-start Play can arrive before the incoming-link grant finishes.
    if (message.youtube?.action === 'start') await youtubeNavigationPending.get(sender.tab?.id);
    if (message.youtube?.action === 'start' && await youtubeEmbeds.eligible(sender, message.youtube.videoId)) {
      const grant = await browser.runtime.sendNativeMessage('tech.caseline.vigil', { action: 'external', videoId: message.youtube.videoId });
      if (!grant?.ok) return grant;
    }
    return browser.runtime.sendNativeMessage('tech.caseline.vigil', {
      ...message.youtube, client: `safari:${sender.tab?.id}:${sender.frameId}:${message.youtube.client}`
    });
  })().catch(() => ({ ok: false, message: 'Vigil could not check the allowance. Try again.' }));
  if (message.youtube?.action === 'search') {
    return reply.then(async result => {
      if (result?.ok) await browser.storage.local.set({ [`youtube-handoff:${sender.tab?.id}`]: { id: message.youtube.videoId, eligible: true } });
      return result;
    });
  }
  return reply;
});

// Navigation provenance is kept in extension storage, outside page control.
// Direct address-bar/bookmark requests and incoming links use time only.
// Reloads and links originating in YouTube retain their existing permission.
const isYouTube = url => {
  try {
    const host = new URL(url).hostname.toLowerCase().replace(/\.$/u, '');
    return /(^|\.)youtube(?:-nocookie)?\.com$/.test(host) || host === 'youtu.be';
  }
  catch { return false; }
};
const externalGrant = async (url, source) => {
  if (source !== true) return;
  const target = new URL(url);
  if (!isYouTube(url) || /^\/shorts\//.test(target.pathname)) return;
  const id = youtubeVideoID(target);
  if (!/^[\w-]{11}$/.test(id || '')) return;
  await browser.runtime.sendNativeMessage('tech.caseline.vigil', { action: 'external', videoId: id });
};
const youtubeVideoID = target => {
  if (target.protocol !== 'https:' || target.username || target.password || (target.port && target.port !== '443')) return null;
  const parts = target.pathname.split('/').filter(Boolean);
  const id = target.hostname === 'youtu.be' && parts.length === 1 ? parts[0]
    : /^(www\.|m\.)?youtube\.com$/.test(target.hostname)
      ? /^\/watch\/?$/.test(target.pathname) ? target.searchParams.get('v')
        : parts.length === 2 && ['live', 'embed'].includes(parts[0]) ? parts[1] : null
      : null;
  return /^[\w-]{11}$/.test(id || '') ? id : null;
};
browser.webNavigation.onCommitted.addListener(details => {
  if (details.frameId !== 0) return;
  void serializeYouTubeNavigation(details.tabId, async () => {
    const key = `youtube-source:${details.tabId}`;
    const handoffKey = `youtube-handoff:${details.tabId}`;
    const stored = await browser.storage.local.get([key, handoffKey]);
    let previous = stored[key];
    // Safari omits transitionType for native-app links. A fresh top-level tab
    // without a YouTube opener is a direct entry; reused YouTube tabs and
    // recommendation tabs keep their discovery gate.
    if (previous === undefined && browser.tabs.get) {
      const tab = await browser.tabs.get(details.tabId);
      if (tab.openerTabId !== undefined) {
        const openerSource = (await browser.storage.local.get(`youtube-source:${tab.openerTabId}`))[`youtube-source:${tab.openerTabId}`];
        const opener = await browser.tabs.get(tab.openerTabId);
        previous = openerSource === true && !isYouTube(opener.url || '') ? true : false;
      }
    }
    const id = youtubeVideoID(new URL(details.url));
    const linked = details.transitionType === 'link' && !details.transitionQualifiers?.includes('forward_back');
    const direct = ['typed', 'auto_bookmark', 'start_page', 'auto_toplevel'].includes(details.transitionType)
      && !details.transitionQualifiers?.includes('forward_back');
    const incoming = !details.transitionType && previous !== false
      && !details.transitionQualifiers?.includes('forward_back');
    const eligible = Boolean(id && ((linked && previous !== false) || direct || incoming
      || (stored[handoffKey]?.id === id && stored[handoffKey]?.eligible)));
    await browser.storage.local.set({ [handoffKey]: { id, eligible } });
    await browser.storage.local.set({ [key]: /^https?:/.test(details.url) && !isYouTube(details.url) });
    if (eligible) await externalGrant(details.url, true);
  }).catch(() => {});
});
browser.webNavigation.onHistoryStateUpdated?.addListener(details => {
  if (details.frameId !== 0) return;
  void serializeYouTubeNavigation(details.tabId, async () => {
    const key = `youtube-handoff:${details.tabId}`;
    const previous = (await browser.storage.local.get(key))[key];
    const id = youtubeVideoID(new URL(details.url));
    await browser.storage.local.set({ [key]: { id, eligible: Boolean(id && previous?.id === id && previous?.eligible) } });
  }).catch(() => {});
});
// Safari does not expose this optional event on every supported release.
browser.webNavigation.onCreatedNavigationTarget?.addListener(details => {
  void serializeYouTubeNavigation(details.tabId, async () => {
    const key = `youtube-source:${details.sourceTabId}`;
    const previous = details.sourceFrameId > 0 ? false : (await browser.storage.local.get(key))[key];
    // A YouTube recommendation opened in a new tab is still discovery.
    await browser.storage.local.set({ [`youtube-source:${details.tabId}`]: previous === true });
    await externalGrant(details.url, previous);
  }).catch(() => {});
});

browser.tabs.onRemoved.addListener(tabId => {
  void browser.storage.local.remove([`youtube-source:${tabId}`, `youtube-handoff:${tabId}`]).catch(() => {});
});

// BEGIN GENERATED SEARCH BREAK
(() => {
function limitedSearchWarning(value) {
    return typeof value === "string" && value.length <= 240
        && /^(?:some\s+)?results\s+are\s+limited\s+by\s+(?:safe\s*search|search)\s*[.!]?$/iu.test(value.replace(/\s+/gu, " ").trim());
}
function limitedSearchPage(value) {
    try {
        const url = new URL(String(value));
        return url.protocol === "https:" && !url.username && !url.password && (!url.port || url.port === "443")
            && ["google.com", "www.google.com", "images.google.com"].includes(url.hostname)
            && url.pathname === "/search" && Boolean(url.searchParams.get("q"));
    }
    catch {
        return false;
    }
}

(() => {
    const api = globalThis.browser || chrome;
    const safari = api.runtime.getURL("").startsWith("safari-web-extension:");
    const page = api.runtime.getURL("search-break.html");
    const cacheKey = "vigil-search-break-until";
    let queue = Promise.resolve(undefined);
    let lastSweepUntil = 0;
    let status;
    async function action(body) {
        const now = Date.now();
        if (body.action === "search-break-status" && status && now >= status.at && now - status.at < 500)
            return status.result;
        try {
            const result = safari
                ? await api.runtime.sendNativeMessage("tech.caseline.vigil", body)
                : await (await globalThis.fetchVigil("/api/extension/youtube", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) })).json();
            if (!result?.ok)
                throw new Error("Search break authority unavailable");
            const until = result.until || 0;
            if (status?.result.until !== until)
                await api.storage.local.set({ [cacheKey]: until });
            status = { at: now, result };
            return result;
        }
        catch {
            const until = Number((await api.storage.local.get(cacheKey))[cacheKey] || 0);
            if (until > now)
                return { ok: true, blocked: true, until, remainingMs: until - now, serverTime: now };
            return { ok: false };
        }
    }
    async function sweep(result) {
        const until = Number(result.until || 0);
        if (!result.blocked || lastSweepUntil === until)
            return;
        const tabs = await api.tabs.query({});
        await Promise.allSettled(tabs.filter(tab => tab.id !== undefined && /^https?:/u.test(tab.url || ""))
            .map(tab => api.tabs.update(tab.id, { url: page })));
        lastSweepUntil = until;
    }
    api.runtime.onMessage.addListener((message, sender, reply) => {
        if (message?.type !== "VIGIL_SEARCH_BREAK" || sender.frameId && sender.frameId !== 0)
            return false;
        const work = async () => {
            if (!["search-break-warning", "search-break-status"].includes(message.action))
                return { ok: false };
            const body = { action: message.action };
            if (message.action === "search-break-warning") {
                if (!limitedSearchPage(sender.url) || !limitedSearchWarning(message.warning) || sender.tab?.id === undefined
                    || typeof message.id !== "string" || !/^[a-f0-9-]{36}$/u.test(message.id))
                    return { ok: false };
                const tab = await api.tabs.get(sender.tab.id);
                if (!tab.active || tab.url !== message.url || !limitedSearchPage(tab.url))
                    return { ok: false };
                Object.assign(body, { id: `${sender.tab.id}:${message.id}`, url: tab.url, warning: message.warning });
            }
            else if (!sender.url || (!/^https?:/u.test(sender.url) && sender.url !== page))
                return { ok: false };
            const result = await action(body);
            await sweep(result);
            return result;
        };
        const next = queue.then(work, work);
        queue = next.catch(() => { });
        void next.then(reply).catch(() => reply({ ok: false }));
        return true;
    });
    async function guard(tabId, url) {
        if (!/^https?:/u.test(url || ""))
            return;
        const work = async () => {
            const result = await action({ action: "search-break-status" });
            if (result.blocked) {
                const tab = await api.tabs.get(tabId);
                if (/^https?:/u.test(tab.url || ""))
                    await api.tabs.update(tabId, { url: page });
            }
        };
        const next = queue.then(work, work);
        queue = next.catch(() => { });
        await next;
    }
    api.webNavigation.onCommitted.addListener(details => {
        if (details.frameId === 0)
            void guard(details.tabId, details.url).catch(() => { });
    });
    api.tabs.onActivated.addListener(({ tabId }) => {
        void api.tabs.get(tabId).then(tab => guard(tabId, tab.url)).catch(() => { });
    });
})();

})();
// END GENERATED SEARCH BREAK

// BEGIN GENERATED FMHY DIRECTORY
(() => {
// Treat the public index as data only. Never visit its destinations on refresh.
const FMHY_INDEX = "https://fmhy.net/video";
const maxBytes = 2_000_000;
// Chat invitations, source repositories, app stores and other supporting links
// aren't movie catalogs. In particular, never promote a shared hosting suffix.
const auxiliary = new Set([
    "github.com", "gitlab.com", "codeberg.org", "sourceforge.net", "npmjs.com", "greasyfork.org",
    "discord.gg", "discord.com", "t.me", "telegram.dog", "telegram.me", "x.com", "twitter.com",
    "reddit.com", "redd.it", "facebook.com", "instagram.com", "rentry.co", "rentry.org", "linktr.ee",
    "beacons.ai", "notion.so", "ibb.co", "bit.ly", "tinyurl.com", "pastebin.com", "google.com",
    "apple.com", "amazon.com", "microsoft.com", "bing.com", "wikipedia.org", "fmhy-grading.pages.dev",
    "localhost", "local", "internal", "example", "invalid", "test"
]);
const shared = new Set(["github.io", "pages.dev", "vercel.app", "workers.dev", "blogspot.com",
    "wordpress.com", "netlify.app", "web.app", "notion.site", "neocities.org", "onrender.com"]);
function fmhyHosts(html) {
    const start = html.search(/<h2\b[^>]*\bid=["']streaming-sites["']/iu);
    const end = html.indexOf("</main>", start);
    const body = html.slice(start, end);
    if (start < 0 || end <= start || html.length > maxBytes ||
        !["anime-streaming", "download-sites", "torrent-sites", "tracking-databases"].every(id => body.includes('id="' + id + '"'))) {
        throw new Error("Incomplete FMHY video directory");
    }
    const hosts = new Set(["fmhy.net"]);
    for (const match of body.matchAll(/<a\s[^<>]*?\bhref\s*=\s*["'](https?:\/\/[^"'<>\s]+)["']/giu)) {
        let url;
        try {
            url = new URL(match[1]);
        }
        catch {
            continue;
        }
        const host = url.hostname.toLowerCase().replace(/^www\./u, "").replace(/\.$/u, "");
        if (url.username || url.password || url.port || host.length > 253 || shared.has(host)
            || !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/u.test(host)
            || /^(?:ac|co|com|edu|gov|net|org)\.[a-z]{2}$/u.test(host))
            continue;
        const labels = host.split(".");
        if (!labels.some((_, i) => auxiliary.has(labels.slice(i).join("."))))
            hosts.add(host);
    }
    if (hosts.size < 500 || hosts.size > 4000)
        throw new Error("Unexpected FMHY directory size");
    return [...hosts].sort();
}
async function fetchFmhyHosts(previous) {
    const response = await fetch(FMHY_INDEX, {
        credentials: "omit", referrerPolicy: "no-referrer", redirect: "error",
        cache: "no-store", signal: AbortSignal.timeout(15000)
    });
    if (!response.ok || !response.body || !response.headers.get("content-type")?.includes("text/html")) {
        throw new Error("FMHY video directory unavailable");
    }
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let html = "", bytes = 0;
    for (;;) {
        const { done, value } = await reader.read();
        if (done)
            break;
        bytes += value.byteLength;
        if (bytes > maxBytes) {
            await reader.cancel();
            throw new Error("Oversized FMHY video directory");
        }
        html += decoder.decode(value, { stream: true });
    }
    const hosts = fmhyHosts(html + decoder.decode());
    const current = new Set(hosts);
    if (previous.length && (previous.filter(host => current.has(host)).length < previous.length * 0.70
        || hosts.length > previous.length * 1.5))
        throw new Error("Unexpected FMHY directory turnover");
    return hosts;
}
// The background page may be suspended. Check the deadline on wake and on
// navigation, without polling or passing the user's URL to the directory.
function installFmhyRefresh(api, bundled) {
    let busy = false, nextCheck = 0, forcePending = false;
    const refresh = async (force = false) => {
        if (busy) {
            forcePending ||= force;
            return;
        }
        if (!force && Date.now() < nextCheck)
            return;
        busy = true;
        const storage = api.storage.local;
        try {
            const { fmhyCheckedAt, fmhyRetryAt } = await storage.get(["fmhyCheckedAt", "fmhyRetryAt"]);
            nextCheck = Math.max(Number(fmhyCheckedAt || 0) + 7 * 86400000, Number(fmhyRetryAt || 0));
            if (!force && Date.now() < nextCheck)
                return;
            forcePending = false;
            const current = await fetchFmhyHosts(bundled);
            const known = new Set(bundled);
            const now = Date.now();
            await storage.set({ fmhyAdditionalHosts: current.filter(host => !known.has(host)), fmhyCheckedAt: now, fmhyRetryAt: 0 });
            nextCheck = now + 7 * 86400000;
        }
        catch {
            // Leave both the signed baseline and the last good additions intact.
            nextCheck = Date.now() + 6 * 3600000;
            await storage.set({ fmhyRetryAt: nextCheck }).catch(() => { });
        }
        finally {
            busy = false;
            if (forcePending) {
                forcePending = false;
                void refresh(true);
            }
        }
    };
    api.runtime.onInstalled?.addListener(() => { void refresh(true); });
    api.webNavigation.onBeforeNavigate?.addListener(() => { void refresh(); });
    void refresh();
}

installFmhyRefresh(browser, ["0xdb.org","111flix.net","123moviesfree.club","123wrestling.com","1337x.to","143190.xyz","1fe84bc728af-stremio-anime-catalogs.baby-beamup.club","1flow.st","1max.top","1tube.org","1vegamovies.baby","1waves.gd","2dhive.com","2ecbbd610840-trakt.baby-beamup.club","35mm.online","3eyedraven.watch","4gray.github.io","4khdhub.one","4movie.in","720pier.ru","7movies.fyi","7movies.mn","7plus.com.au","7shows.st","90minutes.pro","9animstv.to","aaronperris.com","abibli.com","acestream.org","addic7ed.com","addon-manager.viren070.me","addonsfortheweebs.midnightignite.me","adrama.app","adultswim.com","aegisub.org","aether.cx","aether.ist","aether.st","aficatalog.afi.com","afterdusk.app","aftvnews.com","ageratingjuju.com","ahdaf-kooora.net","aiostreams.org","allecsc.github.io","allmanga.to","allmovie.com","allthebestfights.com","allwrestling24.com","aloso.vercel.app","androidtv-guide.com","ani.nz","ani.pm","ani.vg","anibase.net","anica.jp","anichan.to","anichart.net","anicine.live","aniclover.cc","anidap.lol","anidb.net","anidl.org","anidream.to","anify.to","anigato.lol","anihosts.xyz","anihq.cc","anikage.cc","anikoto.site","anikura.club","anilight.live","anilinks.neocities.org","anilist.co","animation.filmarchives.jp","anime-planet.com","anime-sharing.com","anime-skip.com","anime-stats.net","anime.ameo.dev","anime.nexus","anime.uniquestream.net","anime.way2movies.vip","anime2enjoy.com","anime7.download","animecharactersdatabase.com","animechiby.com","animecountdown.com","animedex.fun","animefillerguide.com","animefillerlist.com","animekarmalist.com","animekhor.org","animeonsen.xyz","animeout.xyz","animepahe.pw","animeparadise.moe","animesalt.cx","animeschedule.net","animesuge.bid","animesuge.cz","animetosho.net","animetoshwu5w2kapugp6y25k3qpwicxwcll6odi2ptumvnh7ybqlfqd.onion","animetvplus.xyz","animevilla.org","animex.one","animexin.dev","animey.to","animotvslash.org","anipm.pk","anipm.tv","aniraku.tech","anirena.com","anisearch.com","anisnatch.cz","anisnatch.site","anistream.one","anivault.moe","anixo.cfd","anixo.live","aniyan.to","anizone.to","anv.to","anymex.vercel.app","app-lgwebos.pluto.tv","app.asbplayer.dev","app.hashtagiptv.com","app.kosmi.io","app.trakt.tv","arc018.stream","archive.org","arrowtv.net","arrowtv.st","arte.tv","arvio.tv","asiaflix.in","asiaflix.net","asiancrush.com","at4klauncher.com","athome.fandango.com","atlantic.st","atlas.hls.lol","atlasofwonders.com","atomcentral.com","audiovault.net","aurasports.biz","aurasports.live","aurasports.xyz","aurorascreen.mov","aurorascreen.org","av1core.cyou","av1core.pages.dev","awardstreams.pages.dev","azmovies.to","azseries.org","b98.tv","backwhentv.com","baechusquad.download","bakabt.me","baked.live","banime.top","basementx.pro","basketball-video.com","basketballreplays.net","bazarr.media","bbc.co.uk","bechdeltest.com","behindthevoiceactors.com","best-moviez.ws","bestsimilar.com","beta.cno.to","beta.way2movies.live","bfi.org.uk","bikiniflix.xyz","bilibili.com","bilibili.tv","bingebang.club","bingebang.sx","bingebox.st","bingebox24.org","bingeclock.com","bingeflix.tv","bingr.st","bintv.app","bowdtv.com","boxofficemojo.com","britishpathe.com","brokensilenze.net","bstsrs.in","btorrent.xyz","byutv.org","cabernetwork.github.io","cagematch.net","candlestream.xyz","canibinge.com","catflix.mov","cclm.cl","channelstore.roku.com","channelsurfer.tv","chiaki.site","chicagofilmarchives.org","chillflix.lol","chillnight.cc","cine-nest-nine.vercel.app","cine2am.org","cinebros.net","cinebytv.com","cinefork.net","cinefy.cc","cinejoy.pk","cinelite.st","cinelove.top","cinemacity.cc","cinemaos.in","cinemaos.live","cinemaos.me","cinemaos.tech","cinemata.org","cinematheque.fr","cineruv.website","cineshine.org","cinetaro.mov","cinetimes.org","cinetrii.com","cinezo.st","classics.nascar.com","classreal.com","clipbox.mov","closet-picks.com","cmv-tv.pages.dev","cno.to","commonsensemedia.org","comvie.lol","condensedaudiocatalog.com","corporate.tubitv.com","countdown.tv","crichd.es","crimsonfansubs.com","cringemdb.com","cuebox.tv","cxtvlive.com","cyneva.space","cytu.be","d3.downloadhub.tw","daddylive.app","daddylive.li","daddylive.mov","daddylive.pk","dailycommercials.com","dailymotion.com","dailyscript.com","daoban.lol","darkroom.film","ddlbase.com","deaffestonlinecinema.eventive.org","deafmovie.org","deafvideo.tv","defenceimagery.mod.uk","developer.themoviedb.org","digitaldreamdoor.com","digitaler-lesesaal.bundesarchiv.de","digitalfilmarchive.net","diostream.cc","disneynow.com","diva.sfsu.edu","dmtalkies.com","docs.wyzie.io","docyx.github.io","donghua4k.net","donghuastream.org","donkey.to","download.duafile.com","downloads-anymovies.co","downsub.com","dpan.tv","dramacountdown.com","dramaday.me","dramafren.org","dramahood.mom","dramahq.tv","dramanice.boo","dubmorrow.com","dulo.mov","dvdeez.top","dvidshub.net","easterneuropeanmovies.com","eddvault.notion.site","ee3.me","einthusan.tv","election.run","elsubtitle.com","en.kinorium.com","en.namu.wiki","enma.lol","entertainme.fun","episodecalendar.com","episodehive.com","esp32.nontonx.com","europeanfilmgateway.eu","ev01.ws","everythingmoe.com","ext.to","extranet.torrentbay.st","eztvx.to","falconstreams.st","fameboxd.com","famelack.com","fanedit.org","fantasticsoda.com","fawanews.sc","fawesome.tv","fbstream.st","fcast.org","fctv33go.quest","ferrolho.github.io","filmdilemma.com","filmfans.org","filmgo.live","filmmuseum.at","filmo.domains","filmo.platfo.es","filmo.to","filmpolski.pl","filmportal.de","filmpreservation.org","films.waploaded.com","filmzie.com","find-movie.info","fireflix4.pages.dev","fishystream-app.pages.dev","flexget.com","fli.cx","flickchart.com","flickmetrix.com","flickystream.mov","flikhub.net","flive.st","flixer.cx","flixer.gd","flixer.su","flixfusion.cyou","flixheaven.com","flixhouse.com","flixtrz.com","flixvo.fun","flixvo.pro","flixwatch.co","flyflix.app","flystream.net","fmfau.com","fmhy.net","footballia.eu","footballia.net","footballorgin.com","foundfootagecritic.com","fprime.at","framextv.cc","framextv.fun","framextv.tech","framextv.xyz","free-movies.to","freef1.online","freegreatmovies.com","freestreams-live1k.pk","freesub.live","freetvgarden.com","freetvz.com","fsharetv.co","full90.org","fullmatchshows.com","fullraces.com","funniermoments.net","futbol-x.top","futbol-x.xyz","galaxymovies.app","ghostflix.st","ghostflix.top","globalfreetv.com","globalshakespeares.mit.edu","go.aftvnews.com","goplay.su","gotaku.ch","gotaku.li","gotaku.to","gptsubtitler.com","grand.spacedom.vip","graph.org","greyboxtv.stream","grindhousedatabase.com","guides.viren070.me","guidetv.live","gurux.sportsguru.st","hancinema.net","hayase.watch","hdclump.com","hdencode.org","hdhub4u.fr","hdplay4u.tv","hdtoday.com.tr","heartives.pages.dev","hexa.su","hi10anime.com","hianime.help","hinatatv.site","hindmoviez.cafe","historicfilms.com","hivex.stream","hkmdb.com","hollymoviehd.cc","holodex.net","homemovies100.it","hoofoot.net","hoopladigital.com","huh.xdmovies.wtf","huhu.to","huntleyarchives.com","hydrahd.app","hydrahd.com","hydrahd.info","iamscum.wordpress.com","icheckmovies.com","ifiarchiveplayer.ie","igmdb.com","igotaku.to","images.defence.gov.au","imcdb.org","imdb.com","imfdb.org","imovies.st","imsdb.com","index.fansubcar.tel","indexsubtitle.cc","indiancine.ma","instant.io","iptv-player.me","iptv-web.app","iptv.community","iptv.surf","iptvplayer.stream","isliberty.org","itasha.live","iwm.org.uk","japanesetorrents.wordpress.com","jjba.lol","jjba.site","joinpeertube.org","jubler.org","justanime.to","justindex.cc","justsubtitles.com","justwatch.com","kaa.lt","kaizoku.site","kanopy.com","kaptain.stream","kawaiianime.cc","kayoanime.com","kcnawatch.us","kdesa.app","kdesa.stream","kids-in-mind.com","kimoitv.com","kinohd.app","kinora.lol","kissasian.com.gr","kissbae.com","kisskh.club","kisskh.dk","kisskh.id","kisskh.is","kisskh.ovh","kissneo.co","kitsu.io","kitsunekko.net","kmmovies.shop","kodasusaka.com","koddo.to","kodi.tv","kofi.mov","koianime.lol","kontrast.top","kool.ws","koreandrama.org","koryo.tv","kototv.to","kuroiru.co","kuroko.cc","kyren.moe","lardbit.github.io","lecinemaclub.com","lemovie.site","letterboxd.com","levidia.ch","li-ma.nl","lightcone.org","lightflix.app","limetorrents.fun","listal.com","livechart.me","livelive24.com","livelive24.st","livepush.io","livetv.sx","livextv.hybrows.workers.dev","lmanime.com","loc.gov","locatarr.github.io","lookmovie0.to","lookmovie2.la","lookmovie2.to","lookmovie4.to","lookmovie5.to","lookmovie6.to","luciferdonghua.in","lumotv.co.uk","lunarx.to","m-zone.cc","m-zone.org","m2box.org","m3u-ip.tv","m3u4u.com","m4uhd.vip","mapple.fun","matchora.st","mdblist.com","medeberiya.net","media.tung.download","megacartoons.net","meguanime.com","meiji.filmarchives.jp","meowly.qzz.io","meowtv.ru","mgdb.himitsukichi.com","mikeyguinness.com","mikuinv.apicalshark.dedyn.io","milkbox.fyi","mirrors.futx.fs.kg","mirrors.st","miru.js.org","miruro.cx","miruro.to","mizuki.to","mkissa.to","mkvbase.site","mkvdefaulttrackchanger.pages.dev","mkvdrama.net","mlblive.net","mmareplayall.com","moanatv.lfmx.app","moanatv.live","modlist.in","moonflix.com","moonflix.website","motomundo.net","mov-cli.github.io","movi47.site","movie-censorship.com","movie-locations.com","movie-sync-app.web.app","moviebite.org","moviebox.co","movieboxonline.net","movieclip.co.uk","movielens.org","movieloci.com","moviemistakes.com","movienerds.site","movienig.ht","movieo.me","movieparadise.org","moviepire.ru","movieplex.online","moviepooper.com","moviescenemap.com","moviescountdown.com","moviesfoundonline.com","moviesnipipay.me","moviestowatch.top","movingimage.nls.uk","movy.fyi","movy.sx","mrqe.com","msearch.vercel.app","multishows.top","myanimelist.net","myasiantv.com.bz","mydramalist.com","myepisodes.com","myrunningman.com","naijavault.com","nbamonster.com","nekobt.to","nekowatch.xyz","nepu.app","nepu.io","nepu.is","netflix.com","netnaija.film","netplayz.icu","netshows.xyz","new.katmoviehd.top","nexa.mov","next-episode.net","nextpvr.com","nfb.ca","nfl-replays.com","nfl-video.com","nflixtv.cc","nfsa.gov.au","ngataonga.org.nz","nibl.co.uk","nicovideo.jp","nikse.dk","nilaoda.github.io","nls.uk","nmovies.cc","nocturne.rip","nomorflix.cc","nomorflix.com","nontonflix.com","nosmokingbandit.github.io","notebin.de","notflixtv.com","nothing-to-watch.port80.ch","notscare.me","novahd.cc","novamovie.net","noxx.gg","ntv.cx","ntv.st","ntvs.cx","ntvx.link","nukkard.com","numb3rs.stream","nuuh.lat","nuvio-plugin-library.vercel.app","nuvio.tv","nuvio.wiki","nuviohub.pages.dev","nuviosync.com","nyaa.iss.ink","nyaa.iss.one","nyaa.si","nzonscreen.com","odysee.com","officialmoviebox.com","offside.st","og.trakt.tv","oha.to","ok.ru","olamovies.dad","old.way2movies.vip","olympiclive.me","omega.gg","ondemand.st","ondemandchina.com","onhockey.tv","onionplay.ae","openculture.com","opensubtitles.com","opensubtitles.org","otcs.minuspoint.com","overtakefans.com","pahe.ink","pahenime.com","panix.com","paste.to","pawflix.foo.ng","phi-phenomenon.org","phland.org","phonofilm.cc","pikahd.co","piratexplay.cc","piratexplay.com","pitsport.st","play.history.com","play.xumo.com","play4u.org","playary.com","player.bfi.org.uk","playlists.at","pluto.tv","popcornflix.com","popcornmovies.st","powder.media","ppv.bi","ppv.ms","ppv.rw","ppv.st","ppv.tj","ppv.ug","ppvs.pk","pressplayz.top","primeshows.org","primewire.mov","primewire.nexus","primewire.pw","primewire.zip","projectjust.xyz","prowlarr.com","psarips.is","pstream.site","publicdomainmovie.net","publicdomaintorrents.info","puffer.stanford.edu","pwrestling.com","pymedusa.com","pytranscriber.github.io","qgustavor.github.io","quiz.wyzie.io","quodb.com","racinglap.net","racz.to","radarr.video","rar.to","rarbglite.github.io","raredoramas.com","rarefilmm.com","ratingraph.com","ravencentri.cc","react.tv","realfight.top","reanime.cz","reanime.wtf","redbull.tv","redflix.ac","redflix.fans","reedstreams.link","reedstreams.pk","reedstreams.st","reeflix.st","reelby.st","reelix.ac","reelscary.com","reindex.to","relatedanime.com","releases.com","replay-exc.pages.dev","replay.nontonx.com","rerace.lol","restatus.me","retroflix.org","retrostrange.com","revoldiv.com","ridomovie.to","rips.cc","rivestream.app","rivestream.cz","rivestream.pro","rivestream.st","rivo.st","rlsxtvt.icu","rmz.cr","rmzmirrors.com","rottentomatoes.com","roxiestreams.biz","roxiestreams.cc","roxiestreams.info","roxiestreams.su","rstream.app","rugby24.net","rumble.com","runpee.com","russianfilmhub.com","rutracker.org","rutube.ru","sakusaku.to","samsungtvplus.com","savesubs.com","schizoduckie.github.io","scorezonetv.cv","screenscape.me","scripts-onscreen.com","scripts.com","scriptslug.com","seadex.moe","seadex.pages.dev","seanime.app","search-ace.stream","search.extto.com","search.streamcheck.pro","serializd.com","seriesgraph.com","seriesvault.org","seriesvault.win","shanaproject.com","sharebb.me","shonen.to","shortoftheweek.com","shortverse.com","shotonwhat.com","shout-tv.com","showbox.media","showroom-live.com","showrss.info","shrooms.llc","shuttletv.me","shuttletv.pk","signonscreen.com","simkl.com","simplyscripts.com","sinya.st","siptv.eu","skystream.site","sleepy.lat","smacke.net","smarttubeapp.github.io","smashystream.xyz","snugtv.one","soccerfull.net","solidaritycinema.com","sonarr.tv","sorz.github.io","sotproxy.ext.io","sozo.azamov.me","space.olamovies.dad","spacedom.live","spacedom.vip","spaghetti-western.net","spelunkr.tv","sport-video-archive.pages.dev","sport-video.org.ua","sportarr.net","sportontv.stream","sports4u.st","sportsbite.org","sportsurges.st","sprocketschool.org","squidtv.net","srstop.link","ssrmovies.blue","stagatv.com","starringthecomputer.com","status.banime.top","status.miruro.com","status.streamea.st","stellar.rip","stiftung-imai.de","streamcorner.cloud","streamcorner.foo","streamcorner.fun","streameast.cf","streameast.ch","streameast.fi","streameast.ga","streameast.ph","streamex.hn","streamex.ws","streamfree.top","streamic.st","streaming.cineverse.com","streamingunity.day","streamsports99.is","streamsports99.website","streamtim.com","streamwatch.online","stremio-addons.net","stremio.ar0.eu","stremio.com","stremioorigin.com","strexoplayer.onrender.com","strims24.st","strmcrnr.st","strmfree.link","strmfree.pk","strmfree.st","strumyk.domains","strumyk.pk","stumfilm.dk","sub-scene.com","sub.wyzie.io","subconverter.com","subdl.com","subliminal.readthedocs.io","subs4free.info","subshifter.bitsnbites.eu","subsl.top","subslikescript.com","subsource.net","substital.com","subtitld.org","subtitlecat.com","subtitlefixer.com","subtitleone.cc","subtitletools.com","subtitlist.com","subvault.tv","suggestream.com","supercartoons.net","supernova.to","sv-archive.surge.sh","svstream.cc","sweetfox.st","syedgakbar.com","sync.coconono.org","syncler.net","taiga.moe","taizen.moe","take2tv.org","talpasearch.com","tap4sport.link","tap4sport.st","taroflix.net","taste.io","tastedive.com","tatakai.app","tatakai.me","taylor.fyi","tbeezy.github.io","teamup.com","texasarchive.org","tfpdl.se","tfpdl.to","the-classic-movies.com","the-numbers.com","thecriterioncloset.com","thedaddy.li","thedigitaltheater.com","theindex.moe","theintrodb.org","themoviedb.org","themoviespoiler.com","thenkiri.com","thepiratebay.org","therokuchannel.roku.com","theshowgrid.com","thesilentlibrary.com","thetvapp.plus","thetvdb.com","thewh1teagle.github.io","thewiki.moe","thewutangcollection.com","theyshootpictures.com","theyshootzombies.com","thugtv.cc","tiii.me","tim-streams.com","timesoccertv.com","timstreams.co.rw","titantv.com","tivimate.com","tiz-cycling.tv","tizentube.app","todaytvseries1.com","toflix.co","tokyoinsider.com","tokyotosho.info","tokyvideo.com","tom-moroney.com","tonitrus.live","tonitrus.online","tonitrus.site","tonitrus.stream","toonamiaftermath.com","toontales.net","topsrs.day","torlink.bairon.dev","torrentsurf.to","totalsport-ek.st","trace.moe","trailerpunk.com","transcripts.foreverdreaming.org","translatesubtitles.co","translatesubtitles.com","travelfilmarchive.com","troypoint.com","tsukihime.org","tsukuyomi.tv","tubitv.com","turboscribe.ai","tv.jest.one","tvark.org","tvatlas.app","tvchannellists.com","tvchart.benmiz.com","tvcharts.co","tvexplorer.live","tvids.me","tvids.net","tvids.to","tvmaze.com","tvnow.st","tvsboy.com","tvshows.ac","tvshows4mobile.org","twcclassics.com","twitch.tv","typetype.video","ubu.com","ukgameshows.com","ultimedia.com","unanimated.github.io","unogs.com","unpackerr.zip","up-next.dontwanttos.top","uptime.ibbylabs.dev","uruworks.net","v2.sportsurge.net","v2.streameast.ga","v5.gostreameast.link","vanillo.tv","vaughn.live","vaultplayer.co.uk","vavoo.to","veed.io","vegaplay.im","vflix.pages.dev","vidbox.wtf","viddsee.com","videa.hu","videodictionary.kwebpia.net","videohelp.com","vidflix.live","vidplay.to","vimeo.com","vipleague.li","vipotv.com","vivarium.cx","vivarium.st","vknext.net","vkvideo.ru","vole.wtf","vuflix.co","vumeto.live","vyla.cc","vyla.qzz.io","vysetv.cc","watch-tvseries.net","watch-wrestling.eu","watch.cinewave.qzz.io","watch.corsflix.dpdns.org","watch.corsflix.net","watch.foundtv.com","watch.plex.tv","watch.sling.com","watch.typetype.video","watch.versusmedia.com","watchanimez.me","watched.cx","watchorbit.me","watchprowrestling.store","watchreplay.net","watchseries.bar","watchseries.domains","watchseries.show","watchsports.su","watchttn.com","watchtvs.live","watchwave.pro","watchwrestling.ae","way2movies.live","way2movies.vip","wco.tv","wcoanimedub.tv","wcoanimesub.tv","wcoflix.tv","wcoforever.net","wcostatus.com","wcostream.tv","web.nxsha.app","web.stremio.com","web.watchargo.com","webosbrew.org","webtorrent.io","weebtube.cc","wetrakr.com","whatismymovie.com","whats-on-netflix.com","whatsatmovie.com","whattowatchon.tv","whenjumpscare.com","whentostream.com","wheredidtheyfilmthat.co.uk","wheresthejump.com","wheresthescares.com","whereyouwatch.com","wiki.bakabt.me","wiki.d-addicts.com","wiki.hayase.watch","wiki.servarr.com","willowmovies.com","wispydocs.pages.dev","withsubtitles.com","wiztorrent.com","wolftv.st","worldnews24.tv","worldscinema.org","wotaku.wiki","ww1.goojara.to","ww1.yesmovies.ag","www4.fusionmovies.to","xdaforums.com","xdmovies.com","xtreme-wrestling-downloads.com","yenime.net","yeshd.net","yfanefa.com","yifymovies.xyz","yifystatus.com","yifysubtitles.ch","yomi.to","youflex.top","youplex.cc","youplex.site","yourcountdown.to","youshows.org","youtube.com","yow.tv","yt.vyla.cc","ytch.tv","yts-subs.com","yts.pw","ytsproxies.com","ytsubdl.com","yukisubs.wordpress.com","yumezone.live","zangetsu.online","zanix.tr","zen-bu.cc","zenox.lol","zero1cine.com","zetmoon.live","zhangboheng.github.io","zoryva.me","zxcstream.com"]);
})();
// END GENERATED FMHY DIRECTORY
