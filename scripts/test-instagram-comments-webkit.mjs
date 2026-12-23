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
const audio = adapter.match(/private static func instagramStableCompatibilityScript[\s\S]*?return #"""([\s\S]*?)"""#/)?.[1]
  .replaceAll('AUDIO_PREFERENCE', 'true')
  .replaceAll('ROOT_REGISTRY_FACTORY', extract('rootRegistryFactory'));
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
    // Navigation can finish before WebKit marks the new page foreground.
    { condition: "document.visibilityState === 'visible'" },
    { action: "__vigilSetAudioPreference(false);speaker.setAttribute('aria-label','Unmute music')", delay: 180, condition: 'presses===0' },
    { action: '__vigilSetAudioPreference(true)', condition: 'presses===1' },
    { action: "speaker.click();speaker.replaceWith(speaker.cloneNode(true));document.getElementById('speaker').onclick=()=>window.presses++", delay: 200, condition: 'presses===2' }
  ]
}, {
  name: 'Only the foreground photo soundtrack resumes', path: '/p/Photo123/',
  html: `<body><article><img width="320" height="240"><audio></audio></article></body>`,
  steps: [
    { condition: "document.visibilityState === 'visible'" },
    { action: `window.resumes=0;const track=document.querySelector('audio');
        Object.defineProperty(track,'paused',{get:()=>false});
        track.pause=()=>{};track.play=()=>{window.resumes++};
        __vigilSuspendAllMedia();__vigilResumeSuspendedMedia()`, condition: 'resumes===1' },
    { action: "__vigilSuspendAllMedia();document.querySelector('article').hidden=true;__vigilResumeSuspendedMedia()", condition: 'resumes===1' }
  ]
});
for (const mode of ['licensed', 'muted', 'wrong-post', 'untrusted', 'silent', 'late']) {
  scenarios.push({
    name: 'Photo post detail playback: ' + mode, path: '/p/Photo123/',
    html: `<body><article><a href="/p/Photo123/">Post</a><img width="350" height="360" src="data:image/gif;base64,R0lGODlhAQABAAAAACw="></article>
    <script>
    const mode='${mode}',pk='1234567890123456789';
    window.require=()=>({getStore:()=>({getSource:()=>({getRecordIDs:()=>['item'],get:()=>({code:'Photo123',pk})})})});
    window.requests=0;window.plays=0;window.stops=0;
    window.fetch=async (path,options)=>{
      if(path!='/api/v1/media/'+pk+'/info/'||options.credentials!=='same-origin')throw Error('bad request');
      requests++;
      if(mode==='late')await new Promise(r=>setTimeout(r,300));
      return {ok:true,json:async()=>({items:[{pk,code:mode==='wrong-post'?'Other':'Photo123',media_type:8,
        music_metadata:mode==='silent'?null:{audio_type:'licensed_music',music_info:{
          music_asset_info:{title:'Test',display_artist:'Artist',progressive_download_url:mode==='untrusted'?'https://cdninstagram.com.example.org/a':'https://test.cdninstagram.com/a'},
          music_consumption_info:{audio_asset_start_time_in_ms:70000,overlap_duration_in_ms:15000,should_mute_audio:mode==='muted'}
        }}}]})};
    };
    const proto=HTMLAudioElement.prototype;
    Object.defineProperties(proto,{
      src:{set(){queueMicrotask(()=>this.onloadedmetadata())}},
      currentTime:{get(){return this.t||0},set(value){this.t=value}},
      paused:{get(){return !this.running}},
      play:{value(){this.running=true;plays++;return Promise.resolve()}},
      pause:{value(){this.running=false;stops++}},load:{value(){}}
    });
    window.song=()=>document.querySelector('[data-vigil-photo-song]');
    </script></body>`,
    steps: [
      {condition:'requests===1'},
      ...(mode==='licensed' ? [
        {condition:'plays===1 && song()?.currentTime===70'},
        {action:'song().currentTime=86;song().ontimeupdate()',condition:'song().currentTime===70'},
        {action:"document.querySelector('[data-vigil-song-button]').click()",condition:'song().paused'},
        {action:"document.querySelector('[data-vigil-song-button]').click()",condition:'!song().paused'},
        {action:'__vigilSetAudioPreference(false)',condition:'song().paused'},
        {action:'__vigilSetAudioPreference(true)',condition:'!song().paused'},
        {action:'__vigilSuspendAllMedia()',condition:'!song()'},
        {action:'__vigilResumeSuspendedMedia()',condition:'!!song() && requests===1'},
        {action:"document.querySelector('article').remove()",condition:'!song() && stops>=4'}
      ] : [{action:mode==='late'?"document.querySelector('article').remove()":'void 0',delay:450,condition:'!song() && plays===0'}])
    ]
  });
}
const licensed = scenarios.find(test => test.name === 'Photo post detail playback: licensed');
scenarios.push({
  name: 'Home speaker stays on a partially visible post during a scroll reversal',
  path: '/',
  html: licensed.html.replace('<body>', `<body style="margin:0"><nav><a aria-label="Profile" href="/viewer/">Profile</a></nav>
    <script>sessionStorage.setItem('vigil.instagram.mutual-friendships.v1:session',
      JSON.stringify({friend:{mutual:true,checkedAt:Date.now()}}))</script>`)
    .replace('<article>', '<main><article style="position:relative"><a href="/friend/">Friend</a>')
    .replace('</article>', '</article><div style="height:1600px"></div></main>'),
  steps: [
    {condition:'plays===1'},
    {action:`window.speaker=document.querySelector('[data-vigil-song-button]');
      window.aligned=()=>speaker.isConnected && Math.abs(document.querySelector('img').getBoundingClientRect().bottom
        -speaker.getBoundingClientRect().bottom-14)<=1;
      scrollTo(0,250);window.immediate=aligned()`,delay:220,
      condition:'scrollY===250 && immediate && aligned() && song()?.paused'},
    {action:'scrollTo(0,0)',delay:220,condition:'aligned() && !song().paused && requests===1'}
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
