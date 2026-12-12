#!/usr/bin/env node
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
const execFileAsync = promisify(execFile);
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const adapter = await readFile(process.argv[2] ? resolve(process.argv[2]) : join(root, 'ios/VigilSocial/VigilSocial/DOMAdapters.swift'), 'utf8');
const tests = await readFile(join(root, 'ios/VigilSocial/VigilSocialTests/VigilSocialTests.swift'), 'utf8');
const extract = name => adapter.match(new RegExp(`static let ${name} = #"""([\\s\\S]*?)"""#`))?.[1];
const guard = extract('instagramSingleReelGuard'), stable = extract('instagramStable');
const audio = adapter.match(/private static func instagramStableCompatibilityScript[\s\S]*?return #"""([\s\S]*?)"""#/)?.[1].replaceAll('AUDIO_PREFERENCE', 'true');
assert.ok(audio);
const start = extract('instagramStableDocumentStartStyle');
const html = tests.match(/static let instagramCommentsInteractionHTML = #"""([\s\S]*?)"""#/)?.[1];
assert.ok(guard && stable && start && html);
const bootstrap = `window.__vigilDocumentID='comments-fixture';window.fixtureLocks=[];
  Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{vigil:{postMessage:p=>{fixtureLocks.push(p);window.fixtureObserveNative?.(p);}}}}});`;
const modes = ['external', 'hidden', 'class', 'style', 'fade'].filter(mode => !process.argv[3] || process.argv[3] === mode);
assert.ok(modes.length);
const scenarios = modes.map(mode => ({ name: `Comments interact and dismiss: ${mode}`, html, path: '/direct/t/friend/', steps: [
  { action: `fixtureMode=${JSON.stringify(mode)};document.getElementById('preview').click()`, condition: "document.documentElement.hasAttribute('data-vigil-single-reel')" },
  ...[false, true].flatMap(viaHandle => [
    { action: "document.getElementById('open-comments').click()", condition: "document.getElementById('comments').dataset.vigilInstagramCommentsSheet==='true'" },
    { condition: "fixtureNativeAllows('handle')&&fixtureNativeAllows('list')&&fixtureNativeAllows('close')" },
    { condition: "fixtureCommentsWork()&&fixtureBackgroundContained()&&(fixtureMode!=='fade'||fixtureEarlyReady)" },
    { action: viaHandle ? "fixtureFire('handle','pointerdown',360);fixtureFire('handle','pointermove',560);fixtureFire('handle','pointerup',560)"
      : "fixtureFire('close','pointerdown',320);fixtureFire('close','pointermove',330);fixtureFire('close','pointerup',330)", condition: "document.getElementById('portal').hidden" },
    { condition: "fixtureLocks.filter(p=>p.type==='reelScrollLock').at(-1)?.scrollingRegions.length===0" },
    { condition: "fixtureBackgroundContained()&&document.documentElement.hasAttribute('data-vigil-single-reel')" }
  ])
] }));
scenarios.push({
  name: 'Comment GIF portal stays interactive only while open', html, path: '/direct/t/friend/',
  steps: [
    ...scenarios[0].steps.slice(0, 3),
    { action: `document.getElementById('composer').insertAdjacentHTML('afterend','<button id="gif" aria-label="GIF">GIF</button>');
        document.getElementById('gif').onclick=()=>document.body.insertAdjacentHTML('beforeend',
          '<section id="picker" role="dialog" style="position:fixed;bottom:0;left:0;width:390px;height:420px;z-index:8;background:white"><input placeholder="Search GIFs"><button id="result">Wave</button></section>');
        document.getElementById('gif').click()`,
      condition: "fixtureNativeAllows('result')&&document.getElementById('picker').dataset.vigilInstagramCommentsSheet==='true'&&fixtureBackgroundContained()" },
    { action: "window.selected=false;document.getElementById('result').onclick=()=>window.selected=true;document.getElementById('result').click()",
      condition: 'window.selected' },
    { action: "document.getElementById('picker').hidden=true",
      condition: "!document.getElementById('picker').hasAttribute('data-vigil-instagram-comments-sheet')&&fixtureCommentsWork()&&fixtureBackgroundContained()" }
  ]
}, {
  name: 'Photo music can load on speaker press and respects mute', path: '/p/Photo123/',
  html: `<body><article><img width="320" height="240"><button id="speaker">Sound</button></article>
    <script>window.presses=0;const speaker=document.getElementById('speaker');
    speaker.onclick=()=>{window.presses++;speaker.setAttribute('aria-label',presses===1?'Mute music':'Unmute music')};</script></body>`,
  steps: [
    { action: "__vigilSetAudioPreference(false);speaker.setAttribute('aria-label','Unmute music')", delay: 180, condition: 'presses===0' },
    { action: '__vigilSetAudioPreference(true)', condition: 'presses===1' },
    { action: "speaker.click();speaker.replaceWith(speaker.cloneNode(true));document.getElementById('speaker').onclick=()=>window.presses++", delay: 200, condition: 'presses===2' }
  ]
}, {
  name: 'Only the foreground photo soundtrack resumes', path: '/p/Photo123/',
  html: `<body><article><img width="320" height="240"><audio></audio></article></body>`,
  steps: [
    { action: `window.resumes=0;const track=document.querySelector('audio');
        Object.defineProperty(track,'paused',{get:()=>false});
        track.pause=()=>{};track.play=()=>{window.resumes++};
        __vigilSuspendAllMedia();__vigilResumeSuspendedMedia()`, condition: 'resumes===1' },
    { action: "__vigilSuspendAllMedia();document.querySelector('article').hidden=true;__vigilResumeSuspendedMedia()", condition: 'resumes===1' }
  ]
});
const directory = await mkdtemp(join(tmpdir(), 'vigil-instagram-comments-'));
try {
  await Promise.all([writeFile(join(directory, 'guard.js'), bootstrap + start + guard),
    writeFile(join(directory, 'stable.js'), audio + stable), writeFile(join(directory, 'scenarios.json'), JSON.stringify(scenarios))]);
  const executable = join(directory, 'comments-test');
  await execFileAsync('xcrun', ['swiftc', join(root, 'tests/fixtures/instagram-comments-interaction.swift'), '-o', executable], { timeout: 60000 });
  const marker = 'VIGIL_INSTAGRAM_COMMENTS_WEBKIT_COMPLETE';
  const result = await execFileAsync(executable, [directory, marker], { timeout: 120000, maxBuffer: 2 * 1024 * 1024 });
  process.stdout.write(result.stdout);
  if (result.stderr) process.stderr.write(result.stderr);
  assert.ok(result.stdout.split(/\r?\n/).includes(marker), 'Comments fixture did not complete');
  await rm(directory, { recursive: true, force: true });
} catch (error) {
  if (error.stdout) process.stderr.write(error.stdout);
  if (error.stderr) process.stderr.write(error.stderr);
  process.stderr.write(`Comments artifacts retained at ${directory}\n`);
  throw error;
}
