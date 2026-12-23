// Treat the public index as data only. Never visit its destinations on refresh.
export const FMHY_INDEX = "https://fmhy.net/video";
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

export function fmhyDirectory(html: string): { hosts: string[]; anime: string[] } {
  const start = html.search(/<h2\b[^>]*\bid=["']streaming-sites["']/iu);
  const end = html.indexOf("</main>", start);
  const body = html.slice(start, end);
  if (start < 0 || end <= start || html.length > maxBytes ||
    !["anime-streaming", "download-sites", "torrent-sites", "tracking-databases"].every(id => body.includes('id="' + id + '"'))) {
    throw new Error("Incomplete FMHY video directory");
  }
  const animeStart = body.indexOf('id="anime-streaming"');
  const nextHeading = /<h[23]\b/giu;
  nextHeading.lastIndex = animeStart;
  const animeEnd = nextHeading.exec(body)?.index ?? -1;
  if (animeEnd < 0) throw new Error("Incomplete FMHY anime section");
  const anime = new Set<string>();
  const hosts = new Set<string>(["fmhy.net"]);
  for (const match of body.matchAll(/<a\s[^<>]*?\bhref\s*=\s*["'](https?:\/\/[^"'<>\s]+)["']/giu)) {
    let url: URL;
    try { url = new URL(match[1]); } catch { continue; }
    const host = url.hostname.toLowerCase().replace(/^www\./u, "").replace(/\.$/u, "");
    if (url.username || url.password || url.port || host.length > 253 || shared.has(host)
      || !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/u.test(host)
      || /^(?:ac|co|com|edu|gov|net|org)\.[a-z]{2}$/u.test(host)) continue;
    const labels = host.split(".");
    if (labels.some((_, i) => auxiliary.has(labels.slice(i).join(".")))) continue;
    hosts.add(host);
    if (match.index > animeStart && match.index < animeEnd) anime.add(host);
  }
  if (hosts.size < 500 || hosts.size > 4000) throw new Error("Unexpected FMHY directory size");
  return { hosts: [...hosts].sort(), anime: [...anime].sort() };
}

export async function fetchFmhyDirectory(previous: string[], previousAnime: string[]) {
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
    if (done) break;
    bytes += value.byteLength;
    if (bytes > maxBytes) {
      await reader.cancel();
      throw new Error("Oversized FMHY video directory");
    }
    html += decoder.decode(value, { stream: true });
  }
  const { hosts, anime } = fmhyDirectory(html + decoder.decode());
  if (previousAnime.length && (anime.length < 40 || anime.length > 250 ||
    previousAnime.filter(host => anime.includes(host)).length < previousAnime.length * 0.7)) {
    throw new Error("Unexpected FMHY anime directory turnover");
  }
  const current = new Set(hosts);
  if (previous.length && (previous.filter(host => current.has(host)).length < previous.length * 0.70
    || hosts.length > previous.length * 1.5)) throw new Error("Unexpected FMHY directory turnover");
  return { hosts, anime };
}

// The background page may be suspended. Check the deadline on wake and on
// navigation, without polling or passing the user's URL to the directory.
export function installFmhyRefresh(api: typeof chrome, bundled: string[], bundledAnime: string[] = []): void {
  let busy = false, nextCheck = 0, forcePending = false;
  const refresh = async (force = false) => {
    if (busy) { forcePending ||= force; return; }
    if (!force && Date.now() < nextCheck) return;
    busy = true;
    const storage = api.storage.local;
    try {
      const { fmhyCheckedAt, fmhyRetryAt } = await storage.get(["fmhyCheckedAt", "fmhyRetryAt"]);
      nextCheck = Math.max(Number(fmhyCheckedAt || 0) + 7 * 86400000, Number(fmhyRetryAt || 0));
      if (!force && Date.now() < nextCheck) return;
      forcePending = false;
      const { hosts: current, anime } = await fetchFmhyDirectory(bundled, bundledAnime);
      const known = new Set(bundled);
      const now = Date.now();
      await storage.set({ fmhyAnimeHosts: anime, fmhyAdditionalHosts: current.filter(host => !known.has(host)), fmhyCheckedAt: now, fmhyRetryAt: 0 });
      nextCheck = now + 7 * 86400000;
    } catch {
      // Leave both the signed baseline and the last good additions intact.
      nextCheck = Date.now() + 6 * 3600000;
      await storage.set({ fmhyRetryAt: nextCheck }).catch(() => {});
    } finally {
      busy = false;
      if (forcePending) { forcePending = false; void refresh(true); }
    }
  };
  api.runtime.onInstalled?.addListener(() => { void refresh(true); });
  api.webNavigation.onBeforeNavigate?.addListener(() => { void refresh(); });
  void refresh();
}
