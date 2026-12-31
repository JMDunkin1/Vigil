import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";
import { adDelta, adDomain, adHost, documentHost, documentOnly, installAdRefresh, parseAdDomains, type AdCondition } from "../src/adFilters.js";
import { chromeAdRules } from "../scripts/build-ad-filters.mjs";

const chromeRoot = new URL("../extension/", import.meta.url);
const safariRoot = new URL("../../../ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/", import.meta.url);
const read = (root: URL, name: string) => readFile(new URL(name, root), "utf8");
const safari = JSON.parse(await read(safariRoot, "ad-rules.json"));
const packed = JSON.parse(await read(chromeRoot, "ad-rules.json"));
assert.deepEqual(packed, chromeAdRules(safari));
assert.equal(await read(chromeRoot, "ad-cosmetics.js"), await read(safariRoot, "ad-cosmetics.js"));
for (const root of [chromeRoot, safariRoot]) {
  const manifest = JSON.parse(await read(root, "manifest.json"));
  assert.deepEqual(manifest.declarative_net_request.rule_resources.at(-1), { id: "vigil_ads_privacy", enabled: true, path: "ad-rules.json" });
  assert.equal(manifest.content_scripts.at(-1).all_frames, true);
  assert.deepEqual(manifest.content_scripts.at(-2).js, ["ad-cosmetics.js"]);
  const rules: chrome.declarativeNetRequest.Rule[] = root === chromeRoot ? packed : safari;
  assert.equal(new Set(rules.map((rule: { id: number }) => rule.id)).size, rules.length);
  for (const rule of rules) {
    assert.deepEqual(rule.action, { type: "block" });
    if (documentOnly(rule.condition as AdCondition)) {
      assert.ok(documentHost(rule.condition.urlFilter ?? ""));
    } else if (rule.condition.resourceTypes?.includes("main_frame" as chrome.declarativeNetRequest.ResourceType)) {
      assert.ok(rule.condition.requestDomains?.length || /^\|\|[a-z0-9.-]+\^$/u.test(rule.condition.urlFilter ?? ""));
    }
    assert.ok(!rule.condition.regexFilter && (rule.condition.urlFilter || rule.condition.requestDomains?.length));
  }
}
assert.ok(packed.length + JSON.parse(await read(chromeRoot, "rules.json")).length + 100 < 30000);
const redirects = new Set<string>();
for (const { condition } of packed as { condition: AdCondition }[]) {
  if (condition.resourceTypes?.includes("main_frame")) {
    for (const host of condition.requestDomains ?? []) redirects.add(host);
  }
}
assert.ok(redirects.size > 50000 && redirects.has("exoclick.com") && redirects.has("popads.net"));
assert.ok(!redirects.has("google.com") && !redirects.has("youtube.com"));
// Catch new list entries that would break a sign-in or room handoff even
// when the page guard correctly passes it. This grants no runtime exception.
const documentHosts = new Set(redirects);
for (const { condition } of packed as { condition: AdCondition }[]) {
  if (documentOnly(condition)) documentHosts.add(documentHost(condition.urlFilter!)!);
}
for (const host of ["www.wlu.edu", "wlu.okta.com", "wd5.myworkday.com", "wd5-identity.myworkday.com",
  "www.vectormarketing.com", "apex.vmcteam.com", "zoom.us", "teams.microsoft.com", "meet.google.com",
  "login.microsoftonline.com", "accounts.google.com", "checkout.stripe.com"]) {
  const labels = host.split(".");
  while (labels.length > 1) {
    assert.ok(!documentHosts.has(labels.join(".")), "review new document rule on " + host);
    labels.shift();
  }
}
const baseline = new Set<string>();
for (const { condition } of safari as { condition: AdCondition }[]) {
  const host = adHost(condition);
  if (host) baseline.add(host);
}
assert.ok(baseline.size > 80000);
for (const host of ["pagead2.googlesyndication.com", "adnxs.com", "google-analytics.com", "g.doubleclick.net"]) assert.ok(baseline.has(host));
for (const host of ["localhost", "127.0.0.1", "youtube.com", "co.uk", "google.com", "my.local", "github.io", "*.ads.com"]) {
  assert.equal(adDomain(host), false);
  assert.equal(baseline.has(host), false);
}
assert.ok(packed.some((r: { condition: AdCondition }) => r.condition.urlFilter === "||facebook.com/tr?"));
const { hosts, exceptions } = parseAdDomains(["||ad.example.net^$third-party", "||ad.example.org^", "@@||ad.example.org^$domain=example.com",
  "||ad.example.io^$script", "||ad.example.edu^$redirect=script", "||*^", "##body", "||localhost^", "||127.0.0.1^"]);
assert.deepEqual([...hosts], [["ad.example.net", true], ["ad.example.org", false]]);
assert.throws(() => adDelta(baseline, hosts, exceptions, false, []), /turnover/u);
for (const host of baseline) hosts.set(host, false);
for (const useSafari of [true, false]) {
  const delta = adDelta(baseline, hosts, exceptions, useSafari, [9100, 10000, 15019, 50000, 54500].map(id => ({ id }) as chrome.declarativeNetRequest.Rule));
  assert.deepEqual(delta.removeRuleIds, [50000]);
  assert.deepEqual(delta.addRules, [{ id: 50000, priority: 1, action: { type: "block" }, condition: {
    ...(useSafari ? { urlFilter: "||ad.example.net^" } : { requestDomains: ["ad.example.net"] }), domainType: "thirdParty"
  } }]);
}

const fresh = new Set(redirects);
fresh.add("new-pop.example.net");
const redirectDelta = adDelta(baseline, hosts, exceptions, true, [], redirects, fresh);
assert.ok(redirectDelta.addRules.some(rule => rule.condition.urlFilter === "||new-pop.example.net^" &&
  rule.condition.resourceTypes?.includes("main_frame" as chrome.declarativeNetRequest.ResourceType)));
assert.throws(() => adDelta(baseline, hosts, exceptions, true, [], redirects, new Set()), /turnover/u);

const cosmetic = await read(chromeRoot, "ad-cosmetics.js");
const { compileAds } = await import(new URL("../../../scripts/compile-ad-filters.mjs", import.meta.url).href);
const sample = await compileAds([{ name: "test", text: [
  "||disabled.example.org^", "||disabled.example.org^$badfilter",
  "||promo.example.org^$popup", "/sponsored/*/offer$popup",
  "||video.example.org^$script,domain=watch.example.org",
  "||meter.example.org^", "@@||meter.example.org/js$domain=news.example.org",
  "example.org##.ad-slot:has(> img)", "##.sponsorbox", "news.example.org#@#.sponsorbox",
  "example.org##+js(no-window-open-if, offer)", "safe.example.org#@#+js(no-window-open-if, offer)",
  "example.org##+js(nostif, popAd, 500)", "example.org##+js(nosiif, tracker)",
  "example.org##+js(nostif, /evil.*/)", "example.org##+js(unrecognized, unsafe)",
  "example.org##.unsafe:style(color:red)", "example.org##.badge:has-text(/^Sponsored$/i):upward(1)",
  "example.org##.card:has(.promo:has-text(Paid))", "example.org##.skip:has-text(/a.+b/)",
  "||other.example.org^$document", "||bad.example.org/out?$document",
  "||except.example.org^$document", "@@||except.example.org^$document",
  "||google.com^$document", "/spam.php$document"
].join("\n") }], new Set(), new Map());
assert.equal(sample.rules.length, 4);
assert.ok(sample.rules.every((r: {action: {type:string}}) => r.action.type === "block"));
const sampleCondition = (host: string) => sample.rules.find((r: {condition: AdCondition}) => adHost(r.condition) === host).condition;
assert.deepEqual(sampleCondition("video.example.org").initiatorDomains, ["watch.example.org"]);
assert.deepEqual(sampleCondition("meter.example.org").excludedInitiatorDomains, ["news.example.org"]);
assert.deepEqual(sampleCondition("other.example.org").resourceTypes, ["main_frame"]);
assert.ok(sample.rules.some((rule: {condition: AdCondition}) =>
  documentOnly(rule.condition) && rule.condition.urlFilter === "||bad.example.org/out?"));
assert.equal(sample.popup.definitions.length, 3);
assert.equal(sample.data.procedural["example.org"].length, 2);
assert.ok(packed.filter((rule: {condition: AdCondition}) => documentOnly(rule.condition)).length >= 500);
assert.throws(() => chromeAdRules([{id: 1, condition: {urlFilter: "/offer", resourceTypes: ["main_frame"]},
  action: { type: "block" }}]), /Unsafe document/u);
assert.ok(sample.popup.hosts.includes("promo.example.org"));
assert.ok(sample.popup.patterns.some((entry: { pattern:string }) => entry.pattern === "/sponsored/*/offer"));
assert.ok(sample.data.sites["example.org"].some((selector: string) => selector.includes(":has(")));
assert.deepEqual(sample.data.except["news.example.org"], [".sponsorbox"]);
assert.doesNotMatch(JSON.stringify(sample), /no-window-open-if|color:red/u);
const suppressed = JSON.parse(/^\/\/ Suppressed hosts (.+)$/mu.exec(cosmetic)![1]);
for (const script of [await read(chromeRoot, "background.js"), await read(safariRoot, "ad-refresh.js")]) {
  assert.ok(script.includes(JSON.stringify(suppressed)));
}
for (const hostname of ["news.example.com", "www.youtube.com", "localhost"]) {
  let css = "";
  runInNewContext(cosmetic, {
    location: { hostname }, requestAnimationFrame() {}, MutationObserver: class { observe() {} },
    document: { createElement: () => ({}), documentElement: { append: (style: { textContent: string }) => { css += style.textContent; } } }
  });
  assert.equal(css.includes(".ad-banner"), hostname === "news.example.com");
  assert.equal(css.includes("ytd-ad-slot-renderer"), hostname === "www.youtube.com");
  assert.doesNotMatch(css.replace("[data-vigil-ad-hidden]", ""), /url\(|@import|vigil/iu);
}

// The navigation listener is a wake signal only. A failed fetch must neither
// change dynamic rules nor trigger a network storm on subsequent navigations.
const originalFetch = globalThis.fetch;
try {
  let wake = () => {};
  let requests = 0, mutations = 0;
  const saved: Record<string, { retry: boolean; checked: number; next: number }> = {};
  globalThis.fetch = async (url, init) => {
    if (url === "extension:ad-rules.json") return Response.json(packed);
    requests++;
    if (!String(url).includes("githubusercontent")) assert.match(String(url), /^https:\/\/easylist\.to\/easylist\/easy(list|privacy)\.txt$/u);
    assert.equal(init?.credentials, "omit");
    assert.equal(init?.referrerPolicy, "no-referrer");
    assert.equal(init?.redirect, "error");
    return new Response("incomplete");
  };
  installAdRefresh({
    runtime: { getManifest: () => ({ version: "v2" }), getURL: (path: string) => "extension:" + path },
    webNavigation: { onBeforeNavigate: { addListener: (listener: () => void) => { wake = listener; } } },
    storage: { local: { get: async () => ({ adRefresh: { version: "v1", checked: 123 } }), set: async (data: object) => Object.assign(saved, data) } },
    declarativeNetRequest: { updateDynamicRules: () => { mutations++; } }
  } as unknown as typeof chrome, false);
  wake();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(saved.adRefresh.retry, true);
  assert.equal(saved.adRefresh.checked, 123);
  assert.ok(saved.adRefresh.next > Date.now());
  wake();
  assert.equal(requests, 3);
  assert.equal(mutations, 0);
} finally { globalThis.fetch = originalFetch; }
console.log("Ad filter coverage, browser parity, exceptions, refresh isolation and offline recovery passed.");

// Reject hijacks on unseen hosts without treating every origin change as an ad.
// A normal link, checkout, sign-in and browser history remain functional.
const navigation = await read(safariRoot, "ad-navigation.js");
assert.equal(navigation, await read(chromeRoot, "ad-navigation.js"));
const handlers = new Map<string, (event: object) => void>();
const on = (type: string, handler: (event: object) => void) => handlers.set(type, handler);
const win = { top: {} as object, addEventListener: on, navigation: { addEventListener: on },
  open: (...args: unknown[]) => args as unknown[] | null };
win.top = win;
const source = new URL("https://stream.example.net/watch");
runInNewContext(navigation, {
  window: win, location: source, URL, performance, getComputedStyle: (el: {transparent?:boolean}) => ({ opacity: el.transparent ? "0" : "1" })
});
const unknown = "https://one-off.example.org/redirect";
const link = "https://news.example.com/article";
function cancelled(url: string, navigationType = "push", userInitiated = false) {
  let stopped = false;
  handlers.get("navigate")!({ cancelable: true, destination: { url }, navigationType, userInitiated, preventDefault() { stopped = true; } });
  return stopped;
}
function click(type: string) {
  handlers.get("click")!({ isTrusted: true, composedPath: () => [{
    matches: (selector: string) => selector.startsWith(type), href: link,
    getBoundingClientRect: () => ({ width: 45, height: 20 })
  }] });
}
const promo = "https://unknown.example.net/start?id=31&popunder=2";
assert.equal(cancelled(unknown), false, "automatic handoffs do not need a gesture");
assert.equal(cancelled(unknown, "replace"), false);
assert.equal(cancelled("https://accounts.google.com/o/oauth2/auth"), false);
assert.equal(cancelled("https://checkout.stripe.com/pay"), false);
assert.equal(cancelled(promo), true);
assert.equal(cancelled(promo, "traverse"), false);
assert.equal(cancelled(promo, "reload"), false);
assert.equal(cancelled(promo + "/login"), true);
assert.deepEqual(win.open(unknown, "_self"), [unknown, "_self"]);
assert.equal(win.open(promo, "_self"), null);
assert.equal(cancelled(link, "push", true), false);
assert.equal(cancelled(source.origin + "/watch/2"), false);
assert.equal(cancelled("chrome-extension://vigil/blocked.html"), false);
assert.equal(cancelled("http://127.0.0.1:8787/blocked"), false);
assert.equal(win.open(unknown), null);
click("video");
assert.equal(cancelled(unknown, "push", true), true);
assert.equal(win.open(unknown), null);
click("a[");
assert.equal(cancelled(unknown), true);
assert.equal(cancelled(link), false);
assert.equal(win.open(unknown), null);
assert.deepEqual(win.open(link, "_blank"), [link, "_blank"]);
assert.equal(win.open(link), null);
assert.equal(cancelled(unknown), true, "a new window cannot also redirect its opener");
function anchor(href: string, target: string, hidden = false) {
  let prevented = false;
  const element = { href, target, matches: (q: string) => q.startsWith("a["),
    getBoundingClientRect: () => ({ width: 42, height: 20 }), parentElement: hidden ? { transparent: true } : null };
  handlers.get("click")!({ isTrusted: true, composedPath: () => [element],
    preventDefault() { prevented = true; }, stopImmediatePropagation() {} });
  return prevented;
}
assert.equal(anchor(promo, "_blank"), true);
assert.equal(anchor(promo, "_self"), false);
assert.equal(cancelled(promo), false);
assert.equal(win.open(promo), null);
assert.equal(anchor(link, "_blank"), false);
assert.equal(anchor(link, "_blank", true), true);
click("button");
assert.equal(win.open("https://unknown.example.net/?x=1&zoneid=42&ad_code=3"), null);
assert.equal(cancelled(promo), true);
console.log("Redirects, pop-unders, legitimate link targets and history passed.");

// Exercise both stages of a native form navigation, including the second
// check in the Navigation API. None of these hosts are special-cased.
for (const [from, to] of [
  ["wlu.okta.com", "wd5.myworkday.com"], ["wd5.myworkday.com", "wd5-identity.myworkday.com"],
  ["www.vectormarketing.com", "apex.vmcteam.com"], ["identity.example.org", "candidate.example.net"]
]) {
  let now = 0;
  const destination = "https://" + to + "/session";
  const submissions: string[] = [];
  class Form {
    constructor(private url: string, private context = "") {}
    ownerDocument = { querySelector: () => null };
    get target() { return this.context; }
    get action() { return this.url; }
    submit() { if (!cancelled(this.action)) submissions.push(this.action); }
  }
  const page = { ...win, HTMLFormElement: Form, open: (...args: unknown[]) => args };
  page.top = page;
  runInNewContext(navigation, { window: page, location: new URL("https://" + from), URL, performance: { now: () => now },
    document: { getElementsByName: (name: string) => name === "session" ? [{ localName: "iframe", contentWindow: {} }] : [] } });
  new Form(destination).submit();
  new Form(destination, "session").submit();
  click("button");
  now += 5000;
  new Form(destination, "_self").submit();
  assert.deepEqual(submissions, [destination, destination, destination]);
  assert.equal(cancelled(destination, "replace"), false);
  let prevented = false;
  handlers.get("click")!({ type: "click", isTrusted: false, composedPath: () => [{
    matches: (q: string) => q.startsWith("a["), href: destination, target: "_self"
  }], preventDefault() { prevented = true; }, stopImmediatePropagation() {} });
  assert.equal(prevented, false);
}

// Run a small, deterministic list through the actual packaged runtimes.
const localGuard = navigation.replace(/const popupData = .*; \/\/ Generated/u,
  () => "const popupData = " + JSON.stringify(sample.popup) + "; // Generated");
for (const host of ["example.org", "safe.example.org", "unrelated.example.net"]) {
  let fired = 0, submitted = 0;
  const timer = (callback: () => void) => { callback(); return 123; };
  class Form {
    constructor(private url: string, private context = "_self") {}
    get target() { return this.context; }
    get action() { return this.url; }
    submit() { submitted++; }
  }
  const page = { ...win, setTimeout: timer, setInterval: timer, HTMLFormElement: Form,
    open: (...args: unknown[]) => args };
  page.top = page;
  runInNewContext(localGuard, { window: page, location: new URL("https://" + host), URL, performance,
    getComputedStyle: () => ({ opacity: "1" }) });
  function popAd() { fired++; }
  function tracker() { fired++; }
  const clock = page as unknown as { setTimeout(fn: () => void, delay: number): number; setInterval(fn: () => void, delay: number): number };
  assert.equal(clock.setTimeout(popAd, 500), 123);
  clock.setTimeout(popAd, 501);
  clock.setInterval(tracker, 100);
  assert.equal(fired, host === "unrelated.example.net" ? 3 : 1);
  new Form(unknown).submit();
  new Form("https://promo.example.org/").submit();
  new Form(unknown, "_blank").submit();
  new Form("https://" + host + "/search").submit();
  assert.equal(submitted, 2, "same-tab form handoffs pass while ads and unsolicited windows stay blocked");
  click("button");
  assert.equal(page.open("https://external.example.net/offer") === null, host === "example.org");
  let prevented = false;
  const moving = { href: link, matches: (q: string) => q.startsWith("a["),
    getBoundingClientRect: () => ({ width: 12, height: 14 }) };
  const event = { isTrusted: true, composedPath: () => [moving],
    preventDefault() { prevented = true; }, stopImmediatePropagation() {} };
  handlers.get("pointerdown")!({ ...event, type: "pointerdown" });
  moving.href = unknown;
  handlers.get("click")!({ ...event, type: "click" });
  assert.equal(prevented, true);
}

const sampleCss = cosmetic.slice(0, cosmetic.lastIndexOf("})({") + 3) + JSON.stringify(sample.data) + ");";
let marked = false;
const card = { closest: () => null, querySelector: () => null,
  setAttribute() { marked = true; }, removeAttribute() { marked = false; } };
const badge = { textContent: "sponsored", parentElement: card };
let changed = () => {};
const frames: Array<() => void> = [];
const flush = () => { while (frames.length) frames.shift()!(); };
runInNewContext(sampleCss, {
  performance, location: { hostname: "news.example.org" },
  requestAnimationFrame: (callback: () => void) => frames.push(callback),
  MutationObserver: class {
    constructor(private callback: () => void) {}
    observe(_doc: object, options: { characterData?: boolean }) { if (options.characterData) changed = this.callback; }
  },
  document: { createElement: () => ({}), documentElement: { append() {} },
    querySelectorAll: (selector: string) => selector === ".badge" ? [badge] : [] }
});
flush();
assert.equal(marked, true);
badge.textContent = "Unrelated";
changed();
flush();
assert.equal(marked, false);
console.log("Document filters, scoped popup and timer rules, forms, link swaps and recycled sponsored cards passed.");
