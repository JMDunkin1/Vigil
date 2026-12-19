// Exercise the Safari resources in a nonpersistent WebKit page, offline.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { promisify } from "node:util";
const execute = promisify(execFile);
const root = resolve(import.meta.dirname, "..");
const resources = join(root, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources");
const fixture = `<!doctype html><meta charset="utf-8"><title>Movies</title>
<main><h1>New releases</h1><div id="grid">
<article id="named"><img alt="9 Songs"><button>Play</button></article>
<article id="split"><h3><span>Nine</span> <em>Songs</em></h3><button>Play</button></article>
<article id="opaque"><a href="https://arrowtv.net/watch/movie/27">Play</a></article>
<article id="rated" data-rating="X"><button>Watch</button></article>
<article id="marked" data-rating="NC-17"><a href="#play">Play</a></article>
<article id="mature"><a href="#category">Steamy</a></article>
<article id="safe"><img alt="Family Films"><a href="https://arrowtv.net/tv/27">Watch</a></article>
<article id="ordinary"><a href="#education">Adult education</a></article>
<article id="late"><h2>New release</h2></article>
</div></main>`;
const script = `(()=>{
  const location = { hostname: 'arrowtv.net', protocol: 'https:', pathname: '/', href: 'https://arrowtv.net/',
    replace(url) { redirects.push(url); }, assign(url) { redirects.push(url); } };
  const redirects = [];
  globalThis.browser = {runtime:{ getURL: path => 'safari-web-extension://vigil/' + path }};
  ${await readFile(join(resources, "search-guard.js"), "utf8")}
  ${await readFile(join(resources, "media-child-lock.js"), "utf8")}
  (async () => {
    const results = [];
    const check = (passed, label) => results.push({passed, label});
    const wait = () => new Promise(resolve => setTimeout(resolve, 170));
    const visible = id => document.getElementById(id).getBoundingClientRect().height > 0;
    await wait();
    for (const id of ['named','split','opaque','rated','marked','mature']) check(!visible(id), id);
    for (const id of ['grid','safe','ordinary','late']) check(visible(id), id);
    const late = document.getElementById('late');
    late.querySelector('h2').textContent = 'Shortbus';
    await wait();
    check(!visible('late'), 'updated heading');
    check(redirects.length === 0, 'do not block entire catalog');
    document.getElementById('grid').insertAdjacentHTML('beforeend','<article><a id="instant" href="https://arrowtv.net/movie/1378">Play</a></article>');
    const click = new MouseEvent('click', {bubbles: true, cancelable: true});
    document.getElementById('instant').dispatchEvent(click);
    check(click.defaultPrevented, 'click before observer');
    redirects.length = 0;
    document.title = '9 Songs (2004) | Watch';
    await wait();
    check(redirects.includes('safari-web-extension://vigil/blocked.html'), 'opaque detail page');
    window.webkit.messageHandlers.results.postMessage(results);
  })().catch(error => window.webkit.messageHandlers.results.postMessage([{passed:false, label:String(error)}]));
})();`;
const directory = await mkdtemp(join(tmpdir(), "vigil-fmhy-"));
try {
  await writeFile(join(directory, "fixture.html"), fixture);
  await writeFile(join(directory, "guard.js"), script);
  const runner = join(directory, "webkit");
  await execute("xcrun", ["swiftc", join(root, "tests/fixtures/google-result-cards.swift"), "-o", runner], { timeout: 60000 });
  const { stdout } = await execute(runner, [directory], { timeout: 45000 });
  assert.ok(stdout.includes("VIGIL_GOOGLE_RESULT_CARDS_COMPLETE"));
  console.log(stdout.split("\n")[0].replace("Google result", "FMHY"));
} catch (error) {
  if (error.stdout) process.stderr.write(error.stdout);
  throw error;
} finally { await rm(directory, { recursive: true, force: true }); }
