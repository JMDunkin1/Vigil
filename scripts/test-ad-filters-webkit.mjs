#!/usr/bin/env node
// Run the production WebExtension resources in nonpersistent WebKit. Only
// loopback requests reach a server. Nothing is installed in the user's Safari.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { copyFile, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { compileAds } from "./compile-ad-filters.mjs";

const exec = promisify(execFile);
const root = new URL("../ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/", import.meta.url);
const read = name => readFile(new URL(name, root), "utf8");
const fixture = await mkdtemp(join(tmpdir(), "vigil-ad-test-"));
const requests = [];
const server = createServer((req, res) => {
  requests.push(req.url);
  if (req.url === "/go") {
    res.writeHead(302, { Location: "/redirect-target" });
    res.end();
  } else if (req.url === "/") {
    res.writeHead(200, { "Content-Type": "text/html" });
    res.end('<!doctype html><script src="/known-ad.js"></script><script src="/normal.js"></script>' +
      '<script>document.title=[!!window.bad,!!window.good].join(",")</script>');
  } else {
    res.writeHead(200, { "Content-Type": "text/javascript" });
    res.end(req.url === "/normal.js" ? "window.good=true" : "window.bad=true");
  }
});
try {
  const manifest = JSON.parse(await read("manifest.json"));
  for (const key of ["background", "action", "icons", "web_accessible_resources"]) delete manifest[key];
  manifest.permissions = ["declarativeNetRequest"];
  manifest.content_scripts = manifest.content_scripts.filter(entry => entry.js.some(name => name.startsWith("ad-")));
  for (const name of ["reddit-navigation-rules.json", "ad-cosmetics.js", "ad-navigation.js"]) {
    await copyFile(new URL(name, root), join(fixture, name));
  }
  await writeFile(join(fixture, "manifest.json"), JSON.stringify(manifest));
  const rules = JSON.parse(await read("ad-rules.json"));
  const sample = await compileAds([{ name: "fixture", text:
    "||ads.example.org/known-ad.js$script\n||ads.example.org/redirect-target$document" }], new Set(), new Map());
  assert.equal(sample.rules.length, 2);
  for (const rule of sample.rules) {
    rule.id += 200000;
    rule.condition.urlFilter = rule.condition.urlFilter.replace("||ads.example.org/", "||127.0.0.1^*/");
    rules.push(rule);
  }
  await writeFile(join(fixture, "ad-rules.json"), JSON.stringify(rules));
  await writeFile(join(fixture, "main.swift"), swiftSource());
  const binary = join(fixture, "check");
  await exec("swiftc", [join(fixture, "main.swift"), "-o", binary], { timeout: 90000 });
  await new Promise((resolve, reject) => server.once("error", reject).listen(0, "127.0.0.1", resolve));
  const { stdout } = await exec(binary, [fixture, String(server.address().port)], { timeout: 60000 });
  assert.match(stdout, /scripts false,true/u);
  assert.match(stdout, /controls none,block,true,true/u);
  assert.match(stdout, /errors 0 0/u);
  assert.ok(requests.includes("/normal.js") && requests.includes("/go"));
  assert.ok(!requests.includes("/known-ad.js") && !requests.includes("/redirect-target"));
  console.log("WebKit blocked the ad script, popup, scripted navigation and 302 target. Ordinary content loaded.");
} finally {
  server.close();
  await rm(fixture, { recursive: true, force: true });
}

function swiftSource() {
  return `
import AppKit
import WebKit

@MainActor func run() async throws {
    let url = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let base = "http://127.0.0.1:" + CommandLine.arguments[2]
    let ext = try await WKWebExtension(resourceBaseURL: url)
    let ctx = WKWebExtensionContext(for: ext)
    ctx.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequest)
    ctx.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.MatchPattern.allURLs())
    ctx.hasAccessToPrivateData = true
    let controller = WKWebExtensionController(configuration: .nonPersistent())
    try controller.load(ctx)
    // WebKit compiles the static ruleset asynchronously after load().
    try await Task.sleep(for: .seconds(8))
    let config = WKWebViewConfiguration()
    config.webExtensionController = controller
    config.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: .zero, configuration: config)
    view.load(URLRequest(url: URL(string: base + "/")!))
    for _ in 0..<100 {
        if view.title?.contains(",") == true { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    print("scripts", view.title ?? "-")
    view.loadHTMLString("""
    <!doctype html><div class="ad-banner">advert</div><div id="ok">news</div>
    <script>
    navigation.addEventListener("navigate", event => {
      window.stopped = event.defaultPrevented;
      event.preventDefault();
    });
    setTimeout(() => location.assign("https://redirect.invalid/"), 100);
    const a = document.createElement("a");
    a.href = "https://promo.invalid/?id=1&popunder=1";
    a.target = "_blank";
    document.body.append(a);
    let reached = false;
    a.addEventListener("click", e => { reached = true; e.preventDefault(); });
    const click = new MouseEvent("click", { cancelable: true, bubbles: true });
    a.dispatchEvent(click);
    window.popupBlocked = click.defaultPrevented && !reached;
    </script>
    """, baseURL: URL(string: "https://fixture.test/"))
    try await Task.sleep(for: .seconds(1))
    let result = try await view.evaluateJavaScript("""
    [getComputedStyle(document.querySelector(".ad-banner")).display,
     getComputedStyle(document.getElementById("ok")).display,window.popupBlocked,window.stopped].join(",")
    """)
    print("controls", result as? String ?? "-")
    view.load(URLRequest(url: URL(string: base + "/go")!))
    try await Task.sleep(for: .seconds(2))
    print("errors", ext.errors.count, ctx.errors.count)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        do { try await run(); exit(0) }
        catch { print(error); exit(1) }
    }
    app.run()
}
`;
}
