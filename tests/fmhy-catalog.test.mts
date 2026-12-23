import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";
import { fmhyDirectory, installFmhyRefresh } from "../src/fmhyDirectory.js";
import { animeTitleKey, fetchAnimeIndex, installAnimeRefresh } from "../src/animeCatalog.js";
import animeIndex from "../src/animeIndex.json" with { type: "json" };
import animeHosts from "../src/fmhyAnimeHosts.json" with { type: "json" };
import hosts from "../src/fmhyHosts.json" with { type: "json" };
import { containsContextualExplicitSearch, isFmhyHost, matchContextualExplicitSearchUrl } from "../src/contextualExplicitSearch.js";

assert.ok(hosts.length >= 500);
for (const host of hosts) {
  assert.ok(isFmhyHost("beta." + host + "."), host);
  assert.ok(containsContextualExplicitSearch("suggestive", host), host);
  assert.ok(containsContextualExplicitSearch("9 Songs", host), host);
  assert.ok(!containsContextualExplicitSearch("family films", host), host);
}
const source = await readFile(new URL("../extension/google-safe-search.js", import.meta.url), "utf8");
const decide = runInNewContext(source + "\nexplicitSearchBlockRedirect;", {
  URL, URLSearchParams, location: { href: "https://ordinary.example/" }, addEventListener() {},
  browser: { runtime: { getURL: (name: string) => "safari-web-extension://vigil/" + name } }
}) as (url: string) => string | null;
for (const [deny, urls] of [
  [true, [
    "https://animesuge.cz/filter?genre%5B%5D=215", "https://animesuge.cz/filter?genre[]=1&genre[]=2319",
    "https://animesuge.cz/filter?genre[]=214", "https://animesuge.cz/filter?genres=4,2366",
    "https://animesuge.cz/filter?rating[]=r%2B", "https://animesuge.cz/filter?rating[]=rx",
    "https://2dhive.com/genre?id=12", "https://2dhive.com/genre?id=10",
    "https://anichan.to/search?tags=Female+Harem", "https://9animstv.to/genres/reverse-harem",
    "https://9animstv.to/?genre[]=erotica", "https://anify.to/search?rating=rplus",
    "https://animesuge.cz/anime/high-school-dxd-abcde/ep-3", "https://9animstv.to/watch/prison-school",
    "https://anichan.to/anime/11617", "https://anilist.co/anime/20807", "https://myanimelist.net/anime/11617",
    "https://anichan.to/#/search?genres%5B0%5D=ecchi", "https://anichan.to/search?q=The+Quintessential+Quintuplets",
    "https://anichan.to/search?q=High%2520School%2520DxD", "https://anichan.to/anime/redo-of-healer-episode-4",
    "https://animepahe.pw/", "https://www.miruro.to./watch/opaque", "https://9animstv.to/genre/fan-service",
    "https://arrowtv.net/movie/27", "https://www.cinezo.st/watch/movie/27?lang=en",
    "https://cno.to/movie/27-9-songs", "https://1waves.gd/movies/27-9-songs",
    "https://arrowtv.net/movie/1378", "https://arrowtv.net/movie/5879",
    "https://arrowtv.net/movie/249397", "https://arrowtv.net/movie/258216",
    "https://watch.plex.tv/en-GB/movie/9-songs-2004", "https://www.justwatch.com/us/movie/in-the-realm-of-the-senses",
    "https://www.imdb.com/title/tt0411705/", "https://tubitv.com/movie/6666/shortbus",
    "https://cinezo.st/#/search?q=９%2520Songs", "https://arrowtv.net/#/watch/movie/27",
    "https://www.cinezo.st/genre/steamy", "https://fmhy.net/video?q=uncensored",
    "https://watch.plex.tv/?s=Nine+Songs", "https://arrowtv.net/?genre=NC-17",
    "https://cinezo.st/?title=nymphomaniac-vol-ii", "https://tubitv.com/search/9%25E2%2580%258Bsongs"
  ]],
  [false, [
    "https://animesuge.cz/filter?genre[]=210&rating[]=r", "https://animesuge.cz/filter?year=215",
    "https://anichan.to/filter?genre=215", "https://animesuge.cz/watch/11617", "https://2dhive.com/watch?id=12",
    "https://animesuge.cz/anime/one-piece-odmau", "https://9animstv.to/watch/attack-on-titan",
    "https://anichan.to/search?q=One+Piece", "https://anichan.to/?genres=Adventure&adult=false",
    "https://arrowtv.net/movie/prison-school", "https://animesuge.cz.example.org/filter?genre[]=215",
    "https://miruro.to.example.org/", "https://example.org/search?q=harem", "https://example.org/watch/high-school-dxd",
    "https://fmhy.net/video", "https://arrowtv.net/movie/270", "https://arrowtv.net/movie/47039",
    "https://cinezo.st/watch/tv/27", "https://cinezo.st/movie/1977?tracking=9-songs",
    "https://tubitv.com/movie/27", "https://cinezo.st/search?q=19+songs",
    "https://www.justwatch.com/search?q=adult+education", "https://cinezo.st/movie/the-naked-gun",
    "https://cinezo.st.example.org/search?q=suggestive", "https://github.com/search?q=spicy",
    "https://calendar.example/search?q=9+songs", "https://cinezo.st/?q=mature+trees",
    "https://ordinary.example/movie/27", "https://arrowtv.net/search?q=family+shows"
  ]]
] as const) {
  for (const url of urls) {
    assert.equal(matchContextualExplicitSearchUrl(url), deny, url);
    assert.equal(Boolean(decide(url)), deny, "bundled guard " + url);
  }
}

const fixture = (names: string[]) => '<h2 id="streaming-sites"></h2>' +
  ["anime-streaming", "download-sites", "torrent-sites", "tracking-databases"].map(id => '<h2 id="' + id + '"></h2>').join("") +
  names.map(name => '<a target="_blank" href="https://' + name + '/">link</a>').join("") + "</main>";
assert.throws(() => fmhyDirectory(fixture(["bad.example"])));
assert.throws(() => fmhyDirectory(fixture(hosts).slice(0, -7)));
const updated = fixture([...hosts, "www.new-stream.media", "github.com", "co.uk", "pages.dev", "127.0.0.1", "user@bad.site"])
  .replace('<h2 id="download-sites">', [...animeHosts, "new-stream.media", "github.com"].map(name =>
    '<a href="https://' + name + '/">index</a>').join("") + '<h2 id="download-sites">');
assert.deepEqual(fmhyDirectory(updated).anime, [...animeHosts, "new-stream.media"].sort());
assert.deepEqual(fmhyDirectory(updated).hosts, [...hosts, "new-stream.media"].sort());

const stored: Record<string, unknown> = {};
let navigate = () => {}, install = () => {}, calls = 0;
const network = globalThis.fetch;
const flush = () => new Promise(resolve => setImmediate(resolve));
try {
  globalThis.fetch = async (url, options) => {
    calls++;
    assert.equal(url, "https://fmhy.net/video");
    assert.equal(options?.credentials, "omit");
    return new Response(calls === 1 ? updated : "<main>maintenance</main>", { headers: { "content-type": "text/html" } });
  };
  installFmhyRefresh({
    storage: { local: { get: async () => stored, set: async (data: object) => Object.assign(stored, data) } },
    runtime: { onInstalled: { addListener: (cb: () => void) => { install = cb; } } },
    webNavigation: { onBeforeNavigate: { addListener: (cb: () => void) => { navigate = cb; } } }
  } as unknown as typeof chrome, hosts, animeHosts);
  await flush();
  assert.deepEqual(stored.fmhyAdditionalHosts, ["new-stream.media"]);
  navigate(); await flush(); assert.equal(calls, 1);
  install(); await flush(); assert.equal(calls, 2);
  assert.deepEqual(stored.fmhyAdditionalHosts, ["new-stream.media"]);
  navigate(); await flush(); assert.equal(calls, 2);
  const redirects: string[] = [];
  runInNewContext(source, {
    URL, URLSearchParams, addEventListener() {},
    location: { href: "https://new-stream.media/anime/prison-school", hostname: "new-stream.media", replace: (url: string) => redirects.push(url) },
    browser: { runtime: { getURL: (name: string) => "safari-web-extension://vigil/" + name }, storage: { local: { get: async () => stored } } }
  });
  await flush();
  assert.deepEqual(redirects, ["safari-web-extension://vigil/blocked.html"]);
  let downloads = 0;
  const response = (body: string) => Object.defineProperty(new Response(body), "url",
    { value: "https://release-assets.githubusercontent.com/example" });
  const header = JSON.stringify({ repository: "https://github.com/ipkpjersi/anime-offline-database", lastUpdate: animeIndex.date });
  globalThis.fetch = async (url, options) => {
    assert.equal(options?.credentials, "omit");
    assert.equal(options?.referrerPolicy, "no-referrer");
    assert.match(String(url), /^https:\/\/github\.com\/ipkpjersi\/anime-offline-database\//u);
    downloads++;
    return response(header + "\n" + JSON.stringify({ title: "Invalid" }));
  };
  assert.equal(await fetchAnimeIndex(animeIndex), animeIndex, "stop after an unchanged release header");
  await assert.rejects(fetchAnimeIndex({ date: "", keys: [] }), /Invalid anime record/u);
  const extra = animeTitleKey("Another Catalog Series");
  const next: Record<string, unknown> = { animeAdditionalKeys: [extra] };
  const api = {
    storage: { local: { get: async () => next, set: async (data: object) => Object.assign(next, data) } },
    webNavigation: { onBeforeNavigate: { addListener: (cb: () => void) => { navigate = cb; } } }
  } as unknown as typeof chrome;
  installAnimeRefresh(api, animeIndex);
  await flush();
  assert.ok(Number(next.animeNextCheck) > Date.now() + 6 * 86400000);
  navigate(); await flush(); assert.equal(downloads, 3);
  next.animeNextCheck = 0;
  globalThis.fetch = async () => response("unavailable");
  installAnimeRefresh(api, animeIndex);
  await flush();
  assert.deepEqual(next.animeAdditionalKeys, [extra]);
  assert.ok(Number(next.animeNextCheck) > Date.now() && Number(next.animeNextCheck) < Date.now() + 7 * 3600000);
  redirects.length = 0;
  runInNewContext(source, {
    URL, URLSearchParams, addEventListener() {},
    location: { href: "https://anichan.to/anime/another-catalog-series", hostname: "anichan.to", replace: (url: string) => redirects.push(url) },
    chrome: { runtime: { getURL: (name: string) => "chrome-extension://vigil/" + name }, storage: api.storage }
  });
  await flush();
  assert.deepEqual(redirects, ["chrome-extension://vigil/blocked.html"]);
} finally { globalThis.fetch = network; }
console.log("FMHY directory, refresh and catalog decisions passed for " + hosts.length + " hosts.");
