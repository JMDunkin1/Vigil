import assert from "node:assert/strict";
import { mkdtemp, readFile, readdir, rm, mkdir, utimes, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { FRESH_SIGNING_WINDOW_MS, RENEWAL_WINDOW_MS, findPhoneRenewalSource, freshSigningBuild, needsNativeTunnel, phoneRenewalSourcePath, renewalDecision, renewalFailureStatus, renewalLaunchAgent, runPhoneRenewal, savePhoneRenewalSource, signingProfilesNeedingRefresh, verifiedLauncherState, withPhoneUpdateLock } from "../scripts/ios-phone-renewal.mjs";

const now = Date.parse("2026-10-09T21:05:43.465Z");
const old = { name: "Vigil", expiresAt: "2026-10-12T21:40:57.000Z" };
const fresh = { name: "Vigil", expiresAt: "2026-10-16T21:05:43.465Z" };
assert.deepEqual(signingProfilesNeedingRefresh([old, fresh], now), [old], "the October 9 build must reject the reused October 5 profile with only three days left");
assert.deepEqual(signingProfilesNeedingRefresh([{ name: "Extension", expiresAt: "invalid" }], now).length, 1);
assert.deepEqual(signingProfilesNeedingRefresh([fresh, old], now), [old], "a short-lived extension must force signing renewal even if the app's profile is fresh");
assert.equal(FRESH_SIGNING_WINDOW_MS, 5 * 24 * 60 * 60 * 1000);

const calls: string[] = [];
let builds = 0;
const cleanBuilds: boolean[] = [];
assert.deepEqual(await freshSigningBuild({
  build: async options => { cleanBuilds.push(options?.clean === true); calls.push("build"); builds += 1; },
  readProfiles: async () => { calls.push("inspect"); return builds === 1 ? [fresh, old] : [fresh, { ...fresh, name: "Extension" }]; },
  quarantine: async (profiles) => { calls.push("quarantine"); assert.deepEqual(profiles, [old]); },
  now: () => now
}), [fresh, { ...fresh, name: "Extension" }]);
assert.deepEqual(calls, ["build", "inspect", "quarantine", "build", "inspect"]);
assert.deepEqual(cleanBuilds, [false, true], "incremental builds must still perform a clean rebuild after stale signing profiles are quarantined");
let attempts = 0;
await assert.rejects(freshSigningBuild({ build: async () => { attempts += 1; }, readProfiles: async () => [old], quarantine: async () => {}, now: () => now }), /Refusing to install/);
assert.equal(attempts, 2, "stale Xcode profiles cannot cause an unbounded rebuild loop or a short-lived install");
await assert.rejects(freshSigningBuild({ build: async () => {}, readProfiles: async () => [], quarantine: async () => {}, now: () => now }), /Refusing to install/);

const receipt = { edition: "personal", socialContainer: true, policyFingerprint: "verified-policy", device: { udid: "phone-1" }, release: { sourceFingerprint: "verified-source" }, apps: [{ bundleId: "tech.caseline.vigil.instagram", launchVerifiedAt: "verified", signingProfile: old }] };
const expires = Date.parse(old.expiresAt);
const verifiedReceipt = { ...receipt, deployedAt: new Date(now).toISOString(), serviceLaunches: ["instagram", "youtube", "snapchat", "linkedin"].map((service) => ({ service, verifiedAt: "verified" })) };
assert.deepEqual(verifiedLauncherState(verifiedReceipt, now), { schemaVersion: 1, expiresAt: old.expiresAt, updatedAt: verifiedReceipt.deployedAt });
assert.throws(() => verifiedLauncherState(verifiedReceipt, expires), /current verified/);
assert.throws(() => verifiedLauncherState({ ...verifiedReceipt, serviceLaunches: [] }, now), /current verified/);
assert.throws(() => verifiedLauncherState({ ...verifiedReceipt, policyFingerprint: "" }, now), /current verified/);
const earlyExtension = { name: "Extension", expiresAt: "2026-10-11T00:00:00.000Z" };
const earlyExtensionReceipt = { ...verifiedReceipt, apps: [{ ...receipt.apps[0], signingProfile: { ...old, profiles: [old, earlyExtension] } }] };
assert.equal(verifiedLauncherState(earlyExtensionReceipt, now).expiresAt, earlyExtension.expiresAt);
assert.equal(renewalDecision(receipt, "verified-source", now).status, "current");
assert.deepEqual(renewalDecision(earlyExtensionReceipt, "verified-source", now), {
  status: "due", device: "phone-1", expiresAt: earlyExtension.expiresAt
}, "an earlier Safari extension expiry cannot be masked by the app's signing date");
const invalidExtensionReceipt = { ...verifiedReceipt, apps: [{ ...receipt.apps[0], signingProfile: { ...old, profiles: [old, { ...earlyExtension, expiresAt: "unknown" }] } }] };
assert.equal(renewalDecision(invalidExtensionReceipt, "verified-source", now).status, "unverified");
assert.throws(() => verifiedLauncherState(invalidExtensionReceipt, now), /current verified/);
assert.equal(renewalDecision(receipt, "verified-source", expires - RENEWAL_WINDOW_MS - 1).status, "current");
assert.equal(renewalDecision(receipt, "verified-source", expires - RENEWAL_WINDOW_MS).status, "due");
assert.equal(renewalDecision(receipt, "verified-source", expires + 1).status, "due", "expired app remains repairable through the verified update path");
assert.equal(renewalDecision(receipt, "changed-source", expires).status, "sources-changed", "automatic renewal must not install unrelated local edits");
assert.equal(renewalDecision({ ...receipt, edition: "enhanced" }, "verified-source", expires).status, "unconfigured");
assert.equal(renewalDecision({ ...receipt, policyFingerprint: "" }, "verified-source", expires).status, "unverified");
assert.equal(renewalDecision({ ...receipt, apps: [] }, "verified-source", expires).status, "unverified");
let updates = 0;
const update = async (device: string) => { assert.equal(device, "phone-1"); updates += 1; };
assert.equal((await runPhoneRenewal({ receipt, fingerprint: "verified-source", now, update })).status, "current");
assert.equal((await runPhoneRenewal({ receipt, fingerprint: "changed-source", now: expires, update })).status, "sources-changed");
assert.equal(updates, 0);
assert.equal((await runPhoneRenewal({ receipt, fingerprint: "verified-source", now: expires, update })).status, "renewed");
assert.equal(updates, 1);
assert.equal((await runPhoneRenewal({ receipt, fingerprint: "verified-source", now: expires, update: async () => { throw new Error("Phone unavailable"); } })).status, "needs-connection");

const root = await mkdtemp(join(tmpdir(), "vigil-phone-renewal-test-"));
assert.equal(renewalFailureStatus("error: Build input file cannot be found: 'build/icon.png'\nError: xcodebuild exited with code 65"), "missing-input");
assert.equal(renewalFailureStatus("error: No Accounts: Add a new account in Accounts settings."), "signing-account");
assert.equal(renewalFailureStatus("Error: xcodebuild exited with code 65"), "build-failed");
assert.equal(renewalFailureStatus("The paired iPhone is not reachable over USB"), "needs-connection");
assert.equal(renewalFailureStatus("The supervised policy changed."), "update-failed");
const paired = { hardwareProperties: { udid: "phone-1", reality: "physical" }, connectionProperties: { pairingState: "paired", transportType: "localNetwork" } };
assert.equal(needsNativeTunnel([paired], "phone-1"), true);
assert.equal(needsNativeTunnel([paired], "phone-2"), false);
assert.equal(needsNativeTunnel([{ ...paired, connectionProperties: { ...paired.connectionProperties, transportType: "wired" } }], "phone-1"), false);
assert.equal(needsNativeTunnel([{ ...paired, connectionProperties: { ...paired.connectionProperties, pairingState: "unpaired" } }], "phone-1"), false);
try {
  const fingerprint = "a".repeat(64);
  const savedReceipt = { ...receipt, release: { sourceFingerprint: fingerprint } };
  const snapshot = phoneRenewalSourcePath(root, savedReceipt.device.udid, fingerprint);
  assert.equal(await findPhoneRenewalSource(root, savedReceipt, async () => fingerprint), root);
  assert.equal(await findPhoneRenewalSource(root, savedReceipt, async source =>
    source === snapshot ? fingerprint : "edited"), snapshot);
  assert.equal(await findPhoneRenewalSource(root, savedReceipt, async () => "edited"), null);
  assert.equal(await findPhoneRenewalSource(root, savedReceipt, async source => {
    if (source === root) throw new Error("Checkout cannot be fingerprinted");
    return fingerprint;
  }), snapshot);
  assert.throws(() => phoneRenewalSourcePath(root, "../other", fingerprint), /valid iPhone/);
  for (const name of ["app", "build", "extension", "ios", "public", "scripts", "src", "tests"]) await mkdir(join(root, name));
  for (const name of [".npmrc", "package.json", "package-lock.json", "requirements-ios-tools.txt", "tsconfig.json"]) await writeFile(join(root, name), "{}");
  // Stand in for the phone fingerprinter and require the resource Xcode reads from outside ios/.
  await writeFile(join(root, "scripts/ios-phone-suite.mjs"), 'import {readFileSync} from "node:fs";console.log(readFileSync("build/icon.png","utf8"))');
  await writeFile(join(root, "build/icon.png"), fingerprint);
  await savePhoneRenewalSource(root, "phone-1", fingerprint);
  assert.equal(await readFile(join(snapshot, "build/icon.png"), "utf8"), fingerprint);
  await writeFile(join(root, "build/icon.png"), "changed");
  assert.equal(await findPhoneRenewalSource(root, savedReceipt), snapshot);
  await withPhoneUpdateLock(root, async () => {
    await assert.rejects(withPhoneUpdateLock(root, async () => { throw new Error("Concurrent action ran"); }), /already running/);
  });
  await assert.rejects(withPhoneUpdateLock(root, async () => { throw new Error("Failed transaction"); }), /Failed transaction/);
  assert.equal(await withPhoneUpdateLock(root, async () => "released"), "released");
  const lock = join(root, "data", "ios-phone-update.lock");
  await mkdir(lock);
  // PID 2147483647 is outside macOS's PID range and cannot own an update.
  await writeFile(join(lock, "pid"), "2147483647");
  assert.equal(await withPhoneUpdateLock(root, async () => readFile(join(lock, "pid"), "utf8")), String(process.pid));
  const recovery = `${lock}.recovery`;
  await rm(recovery, { recursive: true, force: true });
  await mkdir(recovery);
  await mkdir(lock);
  await writeFile(join(lock, "pid"), "2147483647");
  await assert.rejects(withPhoneUpdateLock(root, async () => { throw new Error("Unowned recovery action ran"); }), /Another Vigil phone update/,
    "a newly created legacy recovery directory may still have a live owner");
  const abandonedAt = new Date(Date.now() - 60_001);
  await utimes(recovery, abandonedAt, abandonedAt);
  assert.equal(await withPhoneUpdateLock(root, async () => "recovered"), "recovered",
    "an abandoned ownerless recovery directory must not permanently prevent updates");
  assert.equal(await withPhoneUpdateLock(root, async () => "retried"), "retried");

  const liveClaim = `${process.pid}-00000000-0000-0000-0000-000000000001`;
  const deadClaim = "2147483647-00000000-0000-0000-0000-000000000002";
  await mkdir(join(recovery, liveClaim));
  await mkdir(lock);
  await writeFile(join(lock, "pid"), "2147483647");
  await assert.rejects(withPhoneUpdateLock(root, async () => { throw new Error("Concurrent recovery action ran"); }), /Another Vigil phone update/);
  assert.equal(await readFile(join(lock, "pid"), "utf8"), "2147483647", "a live recovery owner must retain the original update lock");
  assert.deepEqual((await readdir(recovery)).sort(), ["claims-v1", liveClaim].sort());
  await rm(join(recovery, liveClaim), { recursive: true });
  await mkdir(join(recovery, deadClaim));
  assert.equal(await withPhoneUpdateLock(root, async () => "dead owner recovered"), "dead owner recovered",
    "a dead recovery claim must be recoverable immediately, even when it was just created");
  assert.deepEqual(await readdir(recovery), ["claims-v1"], "each attempt must remove only its own claim and dead claims");

  await mkdir(lock);
  await writeFile(join(lock, "pid"), "2147483647");
  await mkdir(join(recovery, deadClaim));
  let running = 0;
  let peak = 0;
  await Promise.allSettled(Array.from({ length: 8 }, () => withPhoneUpdateLock(root, async () => {
    running += 1;
    peak = Math.max(peak, running);
    await new Promise((done) => setTimeout(done, 10));
    running -= 1;
  })));
  assert.ok(peak <= 1, "competing recovery attempts must never run update actions concurrently");
  assert.equal(await withPhoneUpdateLock(root, async () => "after contention"), "after contention",
    "competing recoveries must leave both locks recoverable");
  const plist = renewalLaunchAgent({ root: "/Work/Vigil & Focus", home: "/Users/test", node: "/usr/local/bin/node", device: "phone-1", server: "http://127.0.0.1:8787" });
  assert.match(plist, /Vigil &amp; Focus/);
  assert.match(plist, /<key>RunAtLoad<\/key><true\/>/);
  const calendar = plist.match(/<key>StartCalendarInterval<\/key><array>(.*?)<\/array>/u)?.[1] ?? "";
  assert.deepEqual(Array.from(calendar.matchAll(/<key>Minute<\/key><integer>(\d+)<\/integer>/gu), ([, minute]) => Number(minute)), [0, 15, 30, 45]);
  assert.match(plist, /ios-phone-renewal\.mjs/);
} finally {
  await rm(root, { recursive: true, force: true });
}
console.log("iOS phone signing renewal tests passed.");
