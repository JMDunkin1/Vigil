import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";
import { fmhyHosts, installFmhyRefresh } from "../src/fmhyDirectory.js";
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
assert.throws(() => fmhyHosts(fixture(["bad.example"])));
assert.throws(() => fmhyHosts(fixture(hosts).slice(0, -7)));
const updated = fixture([...hosts, "www.new-stream.media", "github.com", "co.uk", "pages.dev", "127.0.0.1", "user@bad.site"]);
assert.deepEqual(fmhyHosts(updated), [...hosts, "new-stream.media"].sort());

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
  } as unknown as typeof chrome, hosts);
  await flush();
  assert.deepEqual(stored.fmhyAdditionalHosts, ["new-stream.media"]);
  navigate(); await flush(); assert.equal(calls, 1);
  install(); await flush(); assert.equal(calls, 2);
  assert.deepEqual(stored.fmhyAdditionalHosts, ["new-stream.media"]);
  navigate(); await flush(); assert.equal(calls, 2);
  const redirects: string[] = [];
  runInNewContext(source, {
    URL, URLSearchParams, addEventListener() {},
    location: { href: "https://new-stream.media/movie/9-songs", hostname: "new-stream.media", replace: (url: string) => redirects.push(url) },
    browser: { runtime: { getURL: (name: string) => "safari-web-extension://vigil/" + name }, storage: { local: { get: async () => stored } } }
  });
  await flush();
  assert.deepEqual(redirects, ["safari-web-extension://vigil/blocked.html"]);
} finally { globalThis.fetch = network; }
console.log("FMHY directory, refresh and catalog decisions passed for " + hosts.length + " hosts.");
