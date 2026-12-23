import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Readable } from "node:stream";

const data = await mkdtemp(join(tmpdir(), "vigil-combined-feeds-"));
process.env.VIGIL_DATA_DIR = data;
const {
  ADULT_BLOCKLIST_PHONE_ARTIFACT_PATH, adultBlocklistSource, adultBlocklistSummary, canExtendAdultBlocklist,
  clearAdultBlocklistCacheForTest, commitAdultBlocklistRefresh, matchAdultBlocklistHost, prepareAdultBlocklistRefresh,
  setAdultBlocklistDomainsForTest, writeAdultBlocklistPhoneArtifact
} = await import("../src/adultBlocklist.js");
const { defaultState, MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS } = await import("../src/defaults.js");
const { mergeAdultFeeds } = await import("../src/adultBlocklistFeeds.js");
const { decodePhoneBlocklistArtifact, phoneBlocklistMatchesHost } = await import("../src/adultBlocklistPhoneArtifact.js");

try {
  const state = defaultState();
  const source = adultBlocklistSource(state);
  const original = ["mine.example", "child.new-entry.com", "parent.com"];
  setAdultBlocklistDomainsForTest(original, source);
  state.adultBlocklist.hash = adultBlocklistSummary(state).hash;
  state.adultBlocklist.source = source;
  assert(canExtendAdultBlocklist(state));

  const seed = Array.from({ length: MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS }, (_, i) => `0.0.0.0 site-${i}.com`);
  const hosts = [
    ...seed, "0.0.0.0 pornhub.com", "0.0.0.0 xvideos.com", "0.0.0.0 WWW.NEW-entry.com",
    "0.0.0.0 new-entry.com", "0.0.0.0 child.parent.com", "0.0.0.0 grandchild.child.new-entry.com",
    "0.0.0.0 co.uk", "0.0.0.0 blogspot.com", "0.0.0.0 google.com", "0.0.0.0 127.0.0.1",
    "0.0.0.0 @@||allowed.com^", "0.0.0.0 https://unrelated.com/path", "192.0.2.2 unsafe.com"
  ].join("\n");
  const domains = ["pornhub.com", "xvideos.com", "unique-from-second.org", "new-entry.com",
    ...Array.from({ length: 100_000 }, (_, i) => `site-${i}.com`)].join("\n");
  const request = async (url: URL) => {
    assert.equal(url.protocol, "https:");
    const text = url.pathname.endsWith("/porn.txt") ? hosts : url.pathname.endsWith("/Lists/Adult") ? domains
      : url.pathname.endsWith("/hosts-VN") ? hosts.slice(0, 60_000)
      : "<html>Unavailable</html>";
    return { statusCode: 200, headers: { etag: '"verified-one"' }, body: Readable.from([text]), destroy() {} };
  };
  const resolve = async () => [{ address: "93.184.216.34", family: 4 as const }];
  const prep = await prepareAdultBlocklistRefresh(state, new Date(), { resolve, request });
  assert.ifError(prep.error);
  assert.equal(prep.feeds?.filter(feed => !feed.error).length, 2);
  assert.match(prep.feeds?.find(feed => feed.id === "hostsvn-adult")?.error || "", /Unexpected feed content/);
  assert.equal(prep.added, seed.length + 4);
  assert(prep.snapshot);
  const committed = await commitAdultBlocklistRefresh(state, prep);
  await writeAdultBlocklistPhoneArtifact(state);
  assert.equal(committed.domainCount, original.length + seed.length + 4);
  await assert.rejects(commitAdultBlocklistRefresh(state, prep), /changed during refresh/);
  clearAdultBlocklistCacheForTest();
  for (const host of [...original, "new-entry.com", "unique-from-second.org"]) {
    assert.equal(matchAdultBlocklistHost(state, host)?.domain, host);
  }
  const phone = decodePhoneBlocklistArtifact(await readFile(ADULT_BLOCKLIST_PHONE_ARTIFACT_PATH));
  assert.equal(phone.metadata.snapshotHash, committed.hash);
  assert.equal(phoneBlocklistMatchesHost(phone, "mine.example"), "mine.example");
  assert.equal(phoneBlocklistMatchesHost(phone, "child.parent.com"), "parent.com");
  assert.equal(phoneBlocklistMatchesHost(phone, "unique-from-second.org"), "unique-from-second.org");

  const repeated = await mergeAdultFeeds(prep.snapshot.domains, prep.feeds || [], async (url, etag) => {
    if (url.endsWith("porn.txt")) {
      assert.equal(etag, '"verified-one"');
      return { text: null };
    }
    if (url.endsWith("Lists/Adult")) return { text: domains.replace("unique-from-second.org", "site-0.com") };
    throw new Error("offline");
  });
  assert.deepEqual(repeated.domains, prep.snapshot.domains, "upstream removals never remove local entries");
  assert(repeated.reports[0].unchanged);
  await assert.rejects(mergeAdultFeeds([], [], async () => { throw new Error("offline"); }), /offline/);
  const failed = await prepareAdultBlocklistRefresh(state, new Date(), { resolve, request: async () => { throw new Error("offline"); } });
  await assert.rejects(commitAdultBlocklistRefresh(state, failed), /offline/);
  assert.equal(state.adultBlocklist.hash, committed.hash);
  assert.equal(state.adultBlocklist.snapshotPath, committed.snapshotPath);

  const replaced = ["only-new.com"];
  await assert.rejects(commitAdultBlocklistRefresh(state, {
    ...prep, baseHash: committed.hash, added: 1,
    snapshot: { ...prep.snapshot, domains: replaced, hash: createHash("sha256").update(replaced.join("\n")).digest("hex") }
  }), /lose an existing entry/);
  state.settings.adultBlocklistSourceId = "custom";
  assert.equal(canExtendAdultBlocklist(state), false);
  state.settings.adultBlocklistSourceId = source.id;
  state.adultBlocklist.hash = "0".repeat(64);
  assert.equal(canExtendAdultBlocklist(state), false);
  const missing = await prepareAdultBlocklistRefresh(state, new Date(), { resolve, request });
  assert.match(missing.error?.message || "", /missing or unverified/);
} finally {
  clearAdultBlocklistCacheForTest();
  await rm(data, { recursive: true, force: true });
}
