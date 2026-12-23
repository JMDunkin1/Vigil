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
<form id="filters">
  <label for="denied">Ha<span>rem</span></label><input type="checkbox" id="denied" name="genre[]" value="215">
  <input type="checkbox" id="allowed" name="genre[]" value="220"><label for="allowed">Adventure</label>
  <select name="rating[]" id="rating"><option value="r">R - 17+</option><option value="rplus">R+ - Mild Nudity</option></select>
  <div role="option" id="splitOption"><span>Ero</span><b>tica</b></div>
  <button type="button" id="chip" aria-pressed="false">Female Harem</button>
  <button type="button" id="safeChip">Comedy</button>
</form>
<div class="anime main-card"><div class="item" id="unrated"><img alt="Prison School"><button>Play</button></div>
<div class="item" id="ordinaryAnime"><img alt="One Piece"><button>Play</button></div></div>
<div class="anime-card" id="tagged" data-genres="Drama, Ecchi"><button>Play</button></div>
<div class="anime-card" id="lateTag"><button>Play</button></div>
<div class="anime-card" id="idMatch" data-mal-id="11617"><button>Play</button></div>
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
  const location = { hostname: 'animesuge.cz', protocol: 'https:', pathname: '/', href: 'https://animesuge.cz/',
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
    for (const id of ['unrated','tagged','chip','idMatch','splitOption','denied']) check(!visible(id),id);
    for (const id of ['ordinaryAnime','safeChip','allowed','filters','rating','lateTag']) check(visible(id),id);
    const rating = document.getElementById('rating');
    check(!rating.options[0].disabled && rating.options[1].disabled, 'disable only the unsafe native option');
    const denied = document.getElementById('denied');
    check(denied.disabled && !denied.labels[0].getBoundingClientRect().height,'disable numeric checkbox and label');
    document.getElementById('lateTag').setAttribute('data-tags','Reverse Harem');
    const late = document.getElementById('late');
    late.querySelector('h2').textContent = 'Shortbus';
    await wait();
    check(!visible('lateTag'), 'late metadata');
    check(!visible('late'), 'updated heading');
    check(redirects.length === 0, 'do not block entire catalog');
    document.getElementById('grid').insertAdjacentHTML('beforeend','<article><a id="instant" href="https://arrowtv.net/movie/1378">Play</a></article>');
    const click = new MouseEvent('click', {bubbles: true, cancelable: true});
    document.getElementById('instant').dispatchEvent(click);
    check(click.defaultPrevented, 'click before observer');
    redirects.length = 0;
    document.title = 'Watch High School DxD (Dub) | Catalog';
    await wait();
    check(redirects.includes('safari-web-extension://vigil/blocked.html'), 'unrated anime detail page');
    redirects.length = 0;
    document.title = 'Original Series';
    document.querySelector('main').insertAdjacentHTML('afterbegin','<div class="anime-info"><a href="https://animesuge.cz/genre/harem">Harem</a></div>');
    await wait();
    check(redirects.includes('safari-web-extension://vigil/blocked.html'), 'primary genre metadata');
    document.querySelector('.anime-info').remove();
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
