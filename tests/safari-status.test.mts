import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { test } from 'node:test';
const runtimeRoot = dirname(dirname(fileURLToPath(import.meta.url)));
const root = existsSync(join(runtimeRoot, 'ios')) ? runtimeRoot : resolve(runtimeRoot, '..', '..');
const resources = join(root, 'ios/VigilSocial/VigilYouTubeInteractionExtension/Resources');
const [source, markup] = await Promise.all([
  readFile(join(resources, 'status.js'), 'utf8'),
  readFile(join(resources, 'status.html'), 'utf8')
]);
for (const scenario of [
  { granted:false, health:null, expected:'needs permission' },
  { granted:true, health:null, expected:'has not started' },
  { granted:true, health:{loaded:true,allowanceLoaded:false}, expected:'allowance is unavailable' },
  { granted:true, health:{loaded:true,allowanceLoaded:true}, expected:'is running' }
]) test(`Safari status: ${scenario.expected}`, async () => {
  const nodes = Object.fromEntries(Array.from(markup.matchAll(/\bid="([\w-]+)"/gu), ([, id]) => [id, {
    textContent: '', hidden: false, style: { display: '' }, addEventListener() {}
  }]));
  vm.runInNewContext(source, {
    document:{getElementById:(id:string)=>nodes[id]}, setTimeout, clearTimeout,
    navigator:{userAgent:'Macintosh',platform:'MacIntel',maxTouchPoints:0},
    browser:{
      permissions:{contains:async()=>scenario.granted},
      tabs:{query:async()=>[{id:1,url:'https://m.youtube.com/'}],sendMessage:async()=>{if(!scenario.health)throw Error('No receiver');return scenario.health;}}
    }
  });
  await new Promise(resolve=>setTimeout(resolve,10));
  assert.ok(nodes.status.textContent.includes(scenario.expected),nodes.status.textContent);
});

test('iPhone Safari status distinguishes a site grant from all websites and Private Browsing', async () => {
  const nodes = Object.fromEntries(Array.from(markup.matchAll(/\bid="([\w-]+)"/gu), ([, id]) => [id, {
    textContent: '', hidden: false, style: { display: '' }, addEventListener() {}
  }]));
  vm.runInNewContext(source, {
    document: { getElementById: (id: string) => nodes[id] }, setTimeout, clearTimeout, URL,
    navigator: { userAgent: 'iPhone', platform: 'iPhone', maxTouchPoints: 5 },
    browser: {
      permissions: { contains: async ({ origins }: { origins: string[] }) => !origins.includes('http://*/*') },
      extension: { isAllowedIncognitoAccess: async () => false },
      tabs: { query: async () => [{ id: 1, url: 'https://example.com/' }] }
    }
  });
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.match(nodes['safari-permissions'].textContent, /Other Websites.*Allow in Private Browsing/u);
  assert.equal(nodes['allow-sites'].hidden, false);
});
