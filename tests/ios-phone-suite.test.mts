import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";

import {
  activateSocialContainer,
  incrementVersion,
  inspectPhoneBlocklistBytes,
  blocklistReadinessProblems,
  coreDeviceConnectionLabel,
  deployedBlocklistProblems,
  iosSdkSupportsDevice,
  isLiveCoreDeviceConnection,
  isLegacyPhoneBundleIdentifier,
  isPhoneImplementationFile,
  isSocialAppImplementationFile,
  parseArguments,
  phoneInspectionLaunchArguments,
  policyFreshnessProblems,
  freshSafariInstallation,
  applySafariPolicy,
  policyInstallConfirmed,
  waitForPolicyUsb,
  wirelessProfileTransport,
  preservedPolicyReceipt,
  receiptPhoneEdition,
  removalPasswordFromProfile,
  safariExtensionUpdateProblems,
  signingExpirationNeedsRenewal,
  socialAppsNeedingUpdate
} from "../scripts/ios-phone-suite.mjs";
import { buildPhoneBlocklistArtifact } from "../src/adultBlocklistPhoneArtifact.js";

const projectRoot = existsSync(join(process.cwd(), "scripts", "ios-phone-suite.mjs"))
  ? process.cwd()
  : resolve(process.cwd(), "..", "..");
const phoneSuiteSource = await readFile(join(projectRoot, "scripts", "ios-phone-suite.mjs"), "utf8");
const packageManifest = JSON.parse(await readFile(join(projectRoot, "package.json"), "utf8"));

assert.deepEqual(phoneInspectionLaunchArguments({}), [], "ordinary updates must not enable page inspection");
assert.deepEqual(phoneInspectionLaunchArguments({ VIGIL_WEB_INSPECT: "0", UNRELATED_SECRET: "private" }), []);
const inspectionArguments = ["--environment-variables", '{"VIGIL_WEB_INSPECT":"1"}'];
assert.deepEqual(phoneInspectionLaunchArguments({ VIGIL_WEB_INSPECT: "1", UNRELATED_SECRET: "private" }), inspectionArguments);
assert.deepEqual(phoneInspectionLaunchArguments({ DEVICECTL_CHILD_VIGIL_WEB_INSPECT: "1" }), inspectionArguments);

assert.equal(
  packageManifest.scripts["agent:update:phone"],
  "node scripts/ios-phone-suite.mjs update --edition personal",
  "the agent-facing phone updater must keep both Personal companions and their supervised policy in one verified transaction"
);
assert.equal(
  packageManifest.scripts["agent:update:instagram"],
  "node scripts/ios-phone-suite.mjs update --edition personal --app instagram"
);
assert.equal(
  packageManifest.scripts["agent:update:youtube"],
  "node scripts/ios-phone-suite.mjs update --edition personal --app youtube"
);
assert.equal(
  packageManifest.scripts["agent:update:snapchat"],
  "node scripts/ios-phone-suite.mjs update --edition personal --app snapchat"
);

assert.deepEqual(parseArguments([]), {
  command: "status",
  options: { allowEditionDowngrade: false, app: "", bump: "patch", device: "", edition: "", force: false, json: false, pushNotifications: null, noPolicy: false, refreshPolicy: false, replaceLegacy: false, verifyServices: false, server: "http://127.0.0.1:8787" }
});
assert.deepEqual(parseArguments(["update", "--device", "phone-1", "--no-policy", "--replace-legacy"]), {
  command: "update",
  options: { allowEditionDowngrade: false, app: "", bump: "patch", device: "phone-1", edition: "", force: false, json: false, pushNotifications: null, noPolicy: true, refreshPolicy: true, replaceLegacy: true, verifyServices: false, server: "http://127.0.0.1:8787" }
});
for (const command of ["update", "renew", "develop"]) {
  assert.equal(parseArguments([command]).options.refreshPolicy, true, "ordinary updates must reapply the Safari policy");
}
assert.equal(parseArguments(["update", "--refresh-policy"]).options.refreshPolicy, true);
const policyBytes = Buffer.from("complete locked policy");
const policyHash = createHash("sha256").update(policyBytes).digest("hex");
const identifier = "tech.caseline.vigil.ios-lock";
const original = { identifier, name: "Vigil • " + policyHash.slice(0, 12), removalDisallowed: true, creationDate: "2026-12-19T21:32:54Z" };
const builtIn = {
  PayloadType: "com.apple.webcontent-filter", FilterType: "BuiltIn", AutoFilterEnabled: true,
  SafariHistoryRetentionEnabled: false, DenyListURLs: ["https://blocked.example/"], PermittedURLs: ["https://allowed.example/"]
};
const policy = {
  PayloadIdentifier: identifier, PayloadUUID: "ABCD", PayloadRemovalDisallowed: true, PayloadDisplayName: "Vigil",
  PayloadContent: [
    { PayloadType: "com.apple.applicationaccess", allowSafariPrivateBrowsing: true, allowSafariHistoryClearing: true, blockedAppBundleIDs: ["blocked"] },
    ...Array.from({ length: 8 }, (_, i) => ({ ...builtIn, PayloadIdentifier: identifier + ".filter-" + i, PayloadUUID: String(i) })),
    { PayloadType: builtIn.PayloadType, FilterType: "Plugin", SafariHistoryRetentionEnabled: false, PluginBundleID: "filter" },
    { PayloadType: "com.apple.profileRemovalPassword", RemovalPassword: "fixture" },
    { PayloadType: "com.apple.dnsSettings.managed", DNSSettings: { DNSProtocol: "HTTPS" } }
  ] as Record<string, unknown>[]
};
const untouched = structuredClone(policy);
const { stamped, installation } = freshSafariInstallation(policy, original.name);
const next = freshSafariInstallation(policy, original.name);
assert.deepEqual(policy, untouched, "installation metadata must never mutate the canonical input to policy freshness or USB checks");
assert.notEqual(stamped.PayloadDisplayName, next.stamped.PayloadDisplayName);
assert.deepEqual({ ...stamped, PayloadDisplayName: policy.PayloadDisplayName }, policy);
assert.deepEqual(next.stamped.PayloadContent, policy.PayloadContent, "a second install must update each filter in place");
assert.equal(next.allowsHistory, true);
const restricted = structuredClone(policy);
restricted.PayloadContent[1].SafariHistoryRetentionEnabled = true;
assert.throws(() => freshSafariInstallation(restricted, original.name), /Conflicting Safari/);
restricted.PayloadContent[0].allowSafariHistoryClearing = restricted.PayloadContent[0].allowSafariPrivateBrowsing = false;
for (const child of restricted.PayloadContent) if (child.FilterType) child.SafariHistoryRetentionEnabled = true;
assert.deepEqual(freshSafariInstallation(restricted, original.name).stamped.PayloadContent, restricted.PayloadContent);
assert.equal(freshSafariInstallation(restricted, original.name).allowsHistory, false);
const refreshed = { ...original, name: stamped.PayloadDisplayName, uuid: "abcd", payloadTypes: [...installation.payloadTypes].reverse(), creationDate: "2026-12-21T02:20:23Z" };
assert.equal(policyInstallConfirmed(original, refreshed, policyHash, installation), true);
assert.equal(policyInstallConfirmed(original, refreshed, policyHash, next.installation), false, "a different refresh of the same policy must fail");
assert.equal(policyInstallConfirmed(original, refreshed, "b".repeat(64), installation), false);
for (const mismatch of [{ creationDate: original.creationDate }, { removalDisallowed: false }, { creationDate: undefined },
  { name: original.name }, { uuid: "other" }, { payloadTypes: refreshed.payloadTypes.slice(1) }, { payloadTypes: undefined }]) {
  assert.equal(policyInstallConfirmed(original, { ...refreshed, ...mismatch }, policyHash, installation), false);
}
const wireless = { udid: "phone", identifier: "core-device", connection: "wireless" };
const wired = { ...wireless, connection: "wired" };
// Model CoreDevice readback, including separate installation dates for
// the two writes. A name change alone cannot verify the second one.
const first = { policyFingerprint: policyHash, installation, allowsHistory: true };
const final = { ...first, installation: next.installation };
const events: string[] = [];
const receipt = { device: wired, edition: "personal", socialContainer: true, policyFingerprint: policyHash, policyInstallation: installation };
const scenario = {
  device: wireless, wirelessTransport: "--native", edition: "personal", appChanged: true,
  previous: original, previousReceipt: receipt, prepared: first,
  reloadExtensions: async () => { events.push("reload"); return true; },
  readPolicy: async () => { events.push("live"); return policyBytes; },
  prepare: async (bytes: Buffer) => { assert.deepEqual(bytes, policyBytes); events.push("sign"); return final; },
  readInstalled: async () => { events.push("read"); return refreshed; },
  install: async (policy: typeof first) => { events.push(policy.installation.name === installation.name ? "install" : "refresh"); },
  verify: async (before: unknown, policy: typeof first) => {
    const after = policy.installation.name === installation.name ? refreshed : { ...refreshed, name: next.installation.name, creationDate: "2026-12-21T02:20:29Z" };
    assert.equal(policyInstallConfirmed(before, after, policyHash, policy.installation), true);
    events.push("verify");
    return after;
  }
};
for (const changes of [{}, { device: wired, previousReceipt: { ...receipt, policyFingerprint: "old" } },
  { appChanged: false, previousReceipt: { ...receipt, policyInstallation: {} } }]) {
  events.length = 0;
  assert.deepEqual(await applySafariPolicy({ ...scenario, ...changes }), { prepared: final, safariReady: true });
  assert.deepEqual(events, ["install", "verify", "reload", "live", "sign", "read", "refresh", "verify"]);
}
events.length = 0;
assert.deepEqual(await applySafariPolicy({ ...scenario, appChanged: false, previous: refreshed, prepared: final }),
  { prepared: final, safariReady: true });
assert.deepEqual(events, ["reload", "live", "read", "refresh", "verify"]);
for (const changes of [{ edition: "enhanced" }, { prepared: { ...first, allowsHistory: false } },
  { device: wired, previousReceipt: null }, { previousReceipt: { ...receipt, socialContainer: false } }]) {
  events.length = 0;
  await applySafariPolicy({ ...scenario, ...changes });
  assert.deepEqual(events, ["install", "verify"]);
}
for (const changes of [{ wirelessTransport: undefined }, { previousReceipt: { ...receipt, policyFingerprint: "changed" } }]) {
  events.length = 0;
  await assert.rejects(applySafariPolicy({ ...scenario, ...changes }), /wireless refresh/);
  assert.deepEqual(events, []);
}
for (const changes of [{ readPolicy: async () => Buffer.from("changed") }, { readInstalled: async () => original },
  { readInstalled: async () => ({ ...refreshed, removalDisallowed: false }) }, { prepare: async () => first },
  { verify: async () => { throw new Error("unverified"); } }]) {
  events.length = 0;
  await assert.rejects(applySafariPolicy({ ...scenario, ...changes }), /changed during|new installation marker|unverified/);
  assert.equal(events.includes("refresh"), false, "never overwrite a changed or unverified policy");
}
await assert.rejects(applySafariPolicy({ ...scenario, verify: async (before, policy) => {
  if (policy === final) throw new Error("final installation unverified");
  return scenario.verify(before, policy);
} }), /final installation unverified/);
assert.equal(await waitForPolicyUsb(wireless, async () => wired, 0), true, "detect USB connected during the build");
assert.equal(await waitForPolicyUsb(wireless, async () => wireless, 0), false);
assert.equal(await waitForPolicyUsb(wireless, async () => ({ ...wired, udid: "other" }), 0), false);
assert.equal(await waitForPolicyUsb(wireless, async () => { throw new Error("unreachable"); }, 0), false);
const active = {
  Status: "Acknowledged",
  ProfileManifest: { [identifier]: { IsActive: true } },
  ProfileMetadata: { [identifier]: { PayloadDisplayName: original.name, PayloadRemovalDisallowed: true } }
};
const probes: string[] = [];
assert.equal(await wirelessProfileTransport(policyHash, async transport => {
  probes.push(transport);
  if (transport === "--mobdev2") throw new Error("Device is not connected.");
  return active;
}), "--native");
assert.deepEqual(probes, ["--mobdev2", "--native"]);
assert.equal(await wirelessProfileTransport(policyHash, async () => active), "--mobdev2");
await assert.rejects(wirelessProfileTransport("b".repeat(64), async () => active), /same active/);
await assert.rejects(wirelessProfileTransport(policyHash, async () => ({ ...active, ProfileManifest: {} })), /same active/);
await assert.rejects(wirelessProfileTransport(policyHash, async () => { throw new Error("offline"); }), /over USB/);
assert.equal(parseArguments(["update", "--app", "instagram"]).options.app, "instagram");
assert.equal(parseArguments(["update", "--app=youtube"]).options.app, "youtube");
assert.equal(parseArguments(["update", "--app=snapchat"]).options.app, "snapchat");
assert.equal(parseArguments(["update", "--edition", "personal"]).options.edition, "personal");
assert.equal(parseArguments(["update", "--edition=enhanced"]).options.edition, "enhanced");
assert.equal(parseArguments(["update", "--allow-edition-downgrade"]).options.allowEditionDowngrade, true);
assert.equal(parseArguments(["develop"]).command, "develop");
assert.match(
  phoneSuiteSource,
  /selectedCommand === "develop"[\s\S]*?withPhoneUpdateLock\(ROOT, \(\) => updatePhone\(\{ \.\.\.selectedOptions, app: "instagram", edition, noPolicy: false \}\)\)/u,
  "YouTube development updates must keep the native app and its exact supervised auth allowlist in one transaction"
);
assert.match(
  phoneSuiteSource,
  /selectedOptions\.noPolicy[\s\S]*?previousReceipt\?\.release\?\.sourceFingerprint !== release\.sourceFingerprint[\s\S]*?normal update without --no-policy first/u,
  "an explicit app-only update must fail before installation when phone-facing sources changed"
);
assert.match(
  phoneSuiteSource,
  /profileName\(installedLockProfile\)\.includes\(fingerprint\.slice\(0, 12\)\)[\s\S]*?const policyAlreadyCurrent = !refreshPolicy && policyIsInstalled\(policyFingerprint\);[\s\S]*?if \(policyAlreadyCurrent\)[\s\S]*?already installed; leaving it in place/u,
  "frequent phone updates must preserve an already-matching supervised policy instead of replacing it"
);
const disconnectedWirelessPhone = {
  properties: { connection: { pairingState: "paired", state: "disconnected", transportType: "localNetwork" } }
};
assert.equal(isLiveCoreDeviceConnection(disconnectedWirelessPhone), false);
assert.equal(coreDeviceConnectionLabel(disconnectedWirelessPhone), "wireless");
assert.equal(isLiveCoreDeviceConnection({ properties: { connection: { state: "connected" } } }), true);
assert.equal(isLiveCoreDeviceConnection({ connectionProperties: { tunnelState: "connected" } }), true);
assert.equal(coreDeviceConnectionLabel({ connectionProperties: { transportType: "wired" } }), "wired");
assert.match(
  phoneSuiteSource,
  /USB is not required:[\s\S]*?devicectlJson\(\["device", "info", "details", "--device", device\.identifier\]/u,
  "phone discovery must wake and verify a paired wireless CoreDevice tunnel before rejecting the device"
);
assert.match(
  phoneSuiteSource,
  /const needsUsb = !policyIsInstalled\(fingerprint\)[\s\S]*?needsUsb && device\.connection !== "wired"[\s\S]*?non-removable supervised policy[\s\S]*?protected supervisor-keybag transaction[\s\S]*?await requirePolicyConnection\(previewFingerprint\);[\s\S]*?"device", "install", "app"/u,
  "a wireless update must fail before app installation when a changed supervised policy still requires USB"
);
assert.equal(parseArguments(["bump", "minor"]).options.bump, "minor");
assert.throws(() => parseArguments(["update", "--wat"]), /Unknown option/);
for (const service of ["facebook", "x", "tiktok", "reddit"]) {
  assert.equal(parseArguments(["update", "--app", service]).options.app, "instagram",
    "Expanded service aliases must use the combined installation and its retained Instagram bundle identity");
}
assert.throws(() => parseArguments(["update", "--app", "unknown-service"]), /Unknown social app/);
assert.throws(() => parseArguments(["bump", "wat"]), /Unknown release bump/);
assert.throws(() => parseArguments(["update", "--edition", "enterprise"]), /Unknown phone edition/);

assert.equal(incrementVersion("1.2.3", "patch"), "1.2.4");
assert.equal(incrementVersion("1.2.3", "minor"), "1.3.0");
assert.equal(incrementVersion("1.2.3", "major"), "2.0.0");

const splitRelease = {
  apps: {
    instagram: { version: "1.2.3", build: 7, sourceFingerprint: "instagram-source" },
    youtube: { version: "2.0.1", build: 11, sourceFingerprint: "youtube-source" },
    snapchat: { version: "0.1.0", build: 1, sourceFingerprint: "snapchat-source" }
  }
};
const splitReceipt = {
  apps: [
    { bundleId: "tech.caseline.vigil.instagram", version: "1.2.3", build: 7, sourceFingerprint: "instagram-source", signingProfile: { expiresAt: "2099-01-08T00:00:00.000Z" } },
    { bundleId: "tech.caseline.vigil.youtube", version: "2.0.1", build: 11, sourceFingerprint: "youtube-source", signingProfile: { expiresAt: "2099-01-08T00:00:00.000Z" } },
    { bundleId: "tech.caseline.vigil.snapchat", version: "0.1.0", build: 1, sourceFingerprint: "snapchat-source", signingProfile: { expiresAt: "2099-01-08T00:00:00.000Z" } }
  ]
};
assert.equal(signingExpirationNeedsRenewal("2099-01-08T00:00:00.000Z", "2099-01-04T23:59:59.999Z"), false);
assert.equal(signingExpirationNeedsRenewal("2099-01-08T00:00:00.000Z", "2099-01-05T00:00:00.000Z"), true);
assert.equal(signingExpirationNeedsRenewal("not-a-date", "2099-01-01T00:00:00.000Z"), true);
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.0", bundleVersion: "10" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], splitReceipt), [], "default maintenance updates only the combined binary");
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.1", bundleVersion: "11" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], splitReceipt), []);
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.1", bundleVersion: "11" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
]), ["instagram"], "matching versions without a deployment receipt must be reinstalled and verified");
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.1", bundleVersion: "11" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], {
  apps: [
    splitReceipt.apps[0],
    { ...splitReceipt.apps[1], sourceFingerprint: "stale-youtube-source" },
    splitReceipt.apps[2]
  ]
}), [], "an obsolete standalone receipt must not schedule a second install; a stale app receipt must trigger a verified reinstall even when the installed version matches");
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.0", bundleVersion: "10" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], splitReceipt, ["instagram"]), [], "an Instagram-only update must ignore pending YouTube work");
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.0", bundleVersion: "10" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], splitReceipt, ["youtube"]), ["youtube"], "a YouTube-only update must select only YouTube");
assert.deepEqual(socialAppsNeedingUpdate(splitRelease, [
  { bundleIdentifier: "tech.caseline.vigil.instagram", version: "1.2.3", bundleVersion: "7" },
  { bundleIdentifier: "tech.caseline.vigil.youtube", version: "2.0.1", bundleVersion: "11" },
  { bundleIdentifier: "tech.caseline.vigil.snapchat", version: "0.1.0", bundleVersion: "1" }
], {
  apps: [
    splitReceipt.apps[0],
    { ...splitReceipt.apps[1], signingProfile: { expiresAt: "2099-01-06T12:00:00.000Z" } },
    splitReceipt.apps[2]
  ]
}, ["youtube"], "2099-01-05T00:00:00.000Z"), ["youtube"], "a companion inside the 48-hour signing window must be re-signed even when its version matches");

assert.match(
  phoneSuiteSource,
  /signingExpirationNeedsRenewal\(deployed\?\.signingProfile\?\.expiresAt, now\)/u,
  "the update decision must use each companion's own signing expiration"
);
assert.match(
  phoneSuiteSource,
  /"-allowProvisioningUpdates",[\s\S]*?"clean",[\s\S]*?"build"/u,
  "expiration renewal must clean stale derived output so Xcode actually re-signs the app"
);
assert.match(
  phoneSuiteSource,
  /Checking \$\{social\.name\} launch health[\s\S]*?verifySocialAppLaunch[\s\S]*?forcing a fresh signed reinstall/u,
  "a matching app that cannot launch must be repaired instead of accepted as current"
);
assert.match(
  phoneSuiteSource,
  /await activateSocialContainer[\s\S]*?verifySocialAppLaunch\(device.identifier, combined[\s\S]*?launchVerifications.set\(combined.bundleId, launch\)[\s\S]*?await writeReceipt/u,
  "the updater must verify launch survival before publishing its success receipt"
);

assert.equal(iosSdkSupportsDevice(18.5, "18.6.2"), true);
assert.equal(iosSdkSupportsDevice(17.5, "18.0"), false);
assert.equal(iosSdkSupportsDevice(18, "unknown"), true);

assert.match(phoneSuiteSource,
  /edition === "personal" && !selectedOptions\.verifiedSourceFingerprint[\s\S]*?await extendAdultBlocklist\(selectedOptions\.server\)[\s\S]*?requireReadyPhoneBlocklist\("update the phone"\)[\s\S]*?await implementationFingerprint\(edition\)/u,
  "interactive Personal updates refresh the blocklist before validating and fingerprinting the release");

const phoneSourceFilesStart = phoneSuiteSource.indexOf("const PHONE_SOURCE_FILES = [");
const phoneSourceFilesEnd = phoneSuiteSource.indexOf("];", phoneSourceFilesStart);
assert.match(
  phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd),
  /"scripts\/ios-phone-suite\.mjs"/u,
  "the phone suite must fingerprint its own deployment behavior"
);
assert.match(
  phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd),
  /"src\/iosProfiles\.ts"/u,
  "the phone suite must fingerprint the profile generator it deploys and audits"
);
assert.match(phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd), /"scripts\/generate-ios-content-policy\.mts"/u);
assert.match(phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd), /"scripts\/ios-phone-update-cache\.mjs"/u,
  "cache and retry behavior must invalidate verified phone-source receipts when changed");
assert.match(phoneSuiteSource, /if \(selectedOptions\.verifiedSourceFingerprint\) return updatePhoneTransaction\(selectedOptions\)/u,
  "unattended renewal must never follow concurrent source edits through the interactive retry path");
assert.match(phoneSuiteSource, /selectedOptions\.verifiedSourceFingerprint !== fingerprint\.hash[\s\S]*?Automatic renewal sources changed[\s\S]*?bumpRelease/u,
  "unattended renewal must recheck exact verified sources before preparing a new release");
assert.match(phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd), /"src\/explicitContentPolicy\.ts"/u);
assert.match(phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd), /"src\/browserBypassDomains\.ts"/u,
  "changes to the browser-bypass inventory must invalidate phone policy renewal receipts");
assert.match(phoneSuiteSource.slice(phoneSourceFilesStart, phoneSourceFilesEnd), /"src\/redditAlternativeDomains\.ts"/u,
  "changes to the alternative-community inventory must invalidate phone policy renewal receipts");

const preparePhoneStart = phoneSuiteSource.indexOf("async function preparePhoneToolchain(requested)");
const preparePhoneEnd = phoneSuiteSource.indexOf("export function iosSdkSupportsDevice", preparePhoneStart);
const preparePhoneSource = phoneSuiteSource.slice(preparePhoneStart, preparePhoneEnd);
const selectionIndex = preparePhoneSource.indexOf("await selectDeveloperDirectory()");
const environmentIndex = preparePhoneSource.indexOf("DEVELOPER_DIR: selected.developerDir");
const discoveryIndex = preparePhoneSource.indexOf("await resolveDevice(requested, toolEnvironment)");
const compatibilityIndex = preparePhoneSource.indexOf("iosSdkSupportsDevice(selected.iosSdk, device.osVersion)");
assert.ok(
  selectionIndex >= 0
    && selectionIndex < environmentIndex
    && environmentIndex < discoveryIndex
    && discoveryIndex < compatibilityIndex,
  "the newest usable Xcode must be selected and applied before device discovery, then checked against the discovered iOS version"
);
assert.match(
  phoneSuiteSource,
  /if \(selectedCommand === "audit"\) \{[\s\S]*?edition === "enhanced"[\s\S]*?requireReadyIosUrlFilter[\s\S]*?prepareAuditToolchain\(\)[\s\S]*?auditFourPolicies\(toolEnvironment, edition === "enhanced" \? urlFilter\.service : null\)/u,
  "standalone four-level policy audits must select and use an Xcode tool environment"
);
assert.match(phoneSuiteSource, /PANIC_LOCK_PROFILE_ID[\s\S]*?title: "Panic"/u, "the phone audit must include Panic");
assert.match(phoneSuiteSource, /console\.log\(`\$\{editionLabel\(edition\)\} four-level policy audit:`\)/u);
assert.equal(
  (phoneSuiteSource.match(/await phoneStatus\(selectedOptions, device, toolEnvironment, edition(?:, receipt)?\)/gu) || []).length,
  3,
  "initial, no-op verification, and post-update status must reuse the selected Xcode tool environment"
);
assert.match(phoneSuiteSource,
  /serviceLaunches = await verifyCombinedServiceLaunches[\s\S]*?const report = await phoneStatus\(selectedOptions, device, toolEnvironment, edition, receipt\)[\s\S]*?if \(report\.problems\.length\) \{\s*process\.exitCode = 1;\s*return;\s*\}[\s\S]*?Retiring the separate[\s\S]*?await writeReceipt\(deviceReceiptId, receipt\)/u,
  "the exact live policy and full migration service checks must succeed before separate apps are retired or a receipt is written"
);
const deviceControlCalls = phoneSuiteSource
  .split("\n")
  .filter((line) => line.includes("devicectlJson(["));
assert.ok(deviceControlCalls.length >= 4);
for (const call of deviceControlCalls) {
  assert.match(call, /, toolEnvironment\)[,;]?$/u, `devicectl JSON call must receive DEVELOPER_DIR: ${call.trim()}`);
}
const streamedXcrunCalls = phoneSuiteSource
  .split("\n")
  .filter((line) => /(?:run|runQuiet)\("xcrun"/u.test(line));
assert.ok(streamedXcrunCalls.length >= 5);
for (const call of streamedXcrunCalls) {
  assert.match(call, /\{ env: toolEnvironment \}\);$/u, `xcrun call must receive DEVELOPER_DIR: ${call.trim()}`);
}
assert.match(
  phoneSuiteSource,
  /execFileAsync\("xcrun", \["devicectl", \.\.\.args, "--json-output", "-"\], \{\s*env: toolEnvironment,/u,
  "captured devicectl calls must receive the selected Xcode environment"
);

assert.equal(isPhoneImplementationFile("/repo/ios/VigilBrowser/VigilBrowser/BrowserStore.swift"), false);
assert.equal(isPhoneImplementationFile("/repo/ios/VigilSocial/VigilSocial/SocialWebViewStore.swift"), true);
assert.equal(isPhoneImplementationFile("/repo/ios/VigilBrowser/VigilBrowserTests/VigilBrowserTests.swift"), false);
assert.equal(isPhoneImplementationFile("/repo/ios/PHONE_MAINTENANCE.md"), false);
assert.equal(isPhoneImplementationFile("/repo/ios/phone-release.json"), false);
assert.equal(isSocialAppImplementationFile(
  "/repo/ios/VigilSocial/VigilYouTubeInteractionExtension/Info.plist",
  "instagram"
), true);
assert.equal(isSocialAppImplementationFile(
  "/repo/ios/VigilSocial/VigilYouTubeInteractionExtension/Info.plist",
  "youtube"
), false);
assert.equal(isSocialAppImplementationFile(
  "/repo/ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/youtube-parity.js",
  "youtube"
), true);

for (const bundleIdentifier of [
  "tech.caseline.sentinel.instagram",
  "tech.caseline.sentinel.youtube",
  "tech.caseline.vigil.browser",
  "tech.caseline.vigil.social"
]) {
  assert.equal(isLegacyPhoneBundleIdentifier(bundleIdentifier), true, `${bundleIdentifier} should be treated as obsolete`);
}
assert.equal(isLegacyPhoneBundleIdentifier("tech.caseline.vigil.instagram"), false);
assert.equal(isLegacyPhoneBundleIdentifier("tech.caseline.vigil.youtube"), false);
assert.equal(isLegacyPhoneBundleIdentifier("tech.caseline.vigil.snapchat"), false);

const requiredAppsStart = phoneSuiteSource.indexOf("const REQUIRED_SOCIAL_APPS = [");
const requiredAppsEnd = phoneSuiteSource.indexOf("];", requiredAppsStart);
const requiredAppsSource = phoneSuiteSource.slice(requiredAppsStart, requiredAppsEnd);
assert.match(requiredAppsSource, /tech\.caseline\.vigil\.instagram/u);
assert.match(requiredAppsSource, /service: "all"[\s\S]*?appIconSet: "AppIcon"/u);
assert.match(requiredAppsSource, /tech\.caseline\.vigil\.youtube/u);
assert.match(requiredAppsSource, /service: "youtube"[\s\S]*?appIconSet: "YouTubeAppIcon"[\s\S]*?buildScheme: "VigilSocial"/u);
assert.match(requiredAppsSource, /tech\.caseline\.vigil\.snapchat/u);
assert.match(requiredAppsSource, /service: "snapchat"[\s\S]*?appIconSet: "SnapchatAppIcon"[\s\S]*?buildScheme: "VigilSnapchat"/u);
assert.doesNotMatch(requiredAppsSource, /tech\.caseline\.vigil\.(?:browser|social)["']/u);
assert.match(phoneSuiteSource, /const appsForEdition = \(edition\) => edition === "enhanced"[\s\S]*?REQUIRED_SOCIAL_APPS, URL_FILTER_APP/u);
assert.match(phoneSuiteSource, /bundleId: "tech\.caseline\.vigil\.url-filter"/u);

const buildPhoneAppsStart = phoneSuiteSource.indexOf("async function buildPhoneApps");
const buildPhoneAppsEnd = phoneSuiteSource.indexOf("async function hashAppBundle", buildPhoneAppsStart);
const buildPhoneAppsSource = phoneSuiteSource.slice(buildPhoneAppsStart, buildPhoneAppsEnd);
assert.match(buildPhoneAppsSource, /for \(const social of REQUIRED_SOCIAL_APPS\)/u);
assert.match(buildPhoneAppsSource, /"-scheme", social\.buildScheme/u);
assert.match(buildPhoneAppsSource, /VIGIL_APP_BUNDLE_IDENTIFIER=\$\{social\.bundleId\}/u);
assert.match(buildPhoneAppsSource, /VIGIL_SERVICE=\$\{social\.service\}/u);
assert.match(buildPhoneAppsSource, /SOCIAL_APP_ICON_SET=\$\{social\.appIconSet\}/u);
assert.doesNotMatch(buildPhoneAppsSource, /VigilBrowser|browserDerived|VIGIL_SERVICE=combined/u);
assert.match(buildPhoneAppsSource, /VigilURLFilter\/VigilURLFilter\.xcodeproj[\s\S]*?VigilURLFilterHost/u);
assert.match(buildPhoneAppsSource, /includeUrlFilter = edition === "enhanced"/u);
assert.match(buildPhoneAppsSource, /if \(includeUrlFilter\)/u);
assert.match(buildPhoneAppsSource, /signedUrlFilterCapabilities[\s\S]*?urlFilterProvider/u);
assert.match(
  buildPhoneAppsSource,
  /CODE_SIGN_ENTITLEMENTS=\$\{personalTeamEntitlements\}[\s\S]*?VIGIL_UNCLASSIFIED_MEDIA_POLICY=reveal-unclassified/u,
  "Personal Team fallback builds must explicitly reveal media that SCA cannot classify"
);
assert.match(
  buildPhoneAppsSource,
  /const bundledExplicitContentPolicy = await verifyBundledExplicitContentPolicy\(path, explicitContentPolicy\)/u,
  "Release social builds must verify the generated classifier policy"
);
assert.match(
  buildPhoneAppsSource,
  /social\.id === "youtube"[\s\S]*?verifyBundledYouTubeParityScript\(path\)[\s\S]*?youtubeParityScript,/u,
  "the Release YouTube app must verify its app-root parity script before installation"
);
assert.match(
  phoneSuiteSource,
  /verifyBundledYouTubeParityScript[\s\S]*?YOUTUBE_INTERACTION_EXTENSION\.scriptName[\s\S]*?sourceBytes\.equals\(bundledBytes\)[\s\S]*?responseBytes\.equals\([\s\S]*?const bytes = Buffer\.concat\(\[bundledBytes, responseBytes\]\)[\s\S]*?sha256: sha256\(bytes\)/u,
  "both app-root YouTube player resources must be byte-identical to their shared sources and covered by the deployment hash"
);
assert.match(phoneSuiteSource, /youtubeParityScriptSha256: app\.youtubeParityScript\?\.sha256 \|\| null/u,
  "the deployment receipt must retain proof of the bundled YouTube parity script");
assert.match(
  phoneSuiteSource,
  /deployedYouTubeParityScriptProblems[\s\S]*?youtubeParityScriptSha256 === expected\.sha256[\s\S]*?app-root YouTube Shorts\/player-controls script/u,
  "read-only status must reject a receipt that lacks the current bundled YouTube parity hash"
);
assert.doesNotMatch(
  buildPhoneAppsSource,
  /verifyBundledPhoneBlocklist\(path, blocklist\)/u,
  "The narrow Instagram companion must not bundle or validate the general adult-domain index"
);
assert.match(phoneSuiteSource, /app\.blocklist\?\.artifactSha256/u);
assert.match(phoneSuiteSource, /app\.explicitContentPolicy\?\.sha256/u);
assert.match(
  phoneSuiteSource,
  /YOUTUBE_WEB_CLIP_PROFILE_IDENTIFIER = "tech\.caseline\.vigil\.youtube-webclip-experiment"/u,
  "the former full-screen YouTube Web Clip must remain explicitly detectable for migration"
);
assert.match(
  phoneSuiteSource,
  /OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS = new Set\(\[[\s\S]*?LAUNCHER_PROFILE_IDENTIFIER,[\s\S]*?YOUTUBE_WEB_CLIP_PROFILE_IDENTIFIER[\s\S]*?\]\)/u,
  "legacy replacement must cover both retired Web Clip profile families"
);
assert.match(
  phoneSuiteSource,
  /obsoleteProfilesBeforeUpdate = profileBeforeUpdate\.profiles[\s\S]*?OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS\.has[\s\S]*?if \(\(obsoleteBeforeUpdate\.length \|\| obsoleteProfilesBeforeUpdate\.length\) && !selectedOptions\.replaceLegacy\)[\s\S]*?Re-run with --replace-legacy/u,
  "obsolete bundles, launchers, and the old YouTube Web Clip must require the explicit replacement flag before removal"
);
assert.match(
  phoneSuiteSource,
  /configurationProfileStatus\(device\.identifier, toolEnvironment\)[\s\S]*?Configuration-profile verification is unavailable/u,
  "read-only status must report unsupported configuration-profile inspection instead of crashing"
);
assert.match(
  phoneSuiteSource,
  /configuration profile management[\s\S]*not supported/iu,
  "only CoreDevice's unsupported profile-management capability should be downgraded"
);
assert.match(phoneSuiteSource, /com\\\.apple\\\.coredevice\\\.feature\\\.configurationprofiles/u);
assert.doesNotMatch(phoneSuiteSource, /stable Vigil social-launcher profile is not installed/u);
assert.doesNotMatch(phoneSuiteSource, /buildIosSocialLauncherProfile|buildStampedLauncherProfile/u);
assert.match(
  phoneSuiteSource,
  /if \(selectedOptions\.replaceLegacy\) \{\s*await removeObsoleteConfigurationProfiles\(device\.identifier, toolEnvironment\);\s*legacyProfileMigrationVerified = true;\s*\}/u,
  "explicit legacy replacement must remove the retired launcher and YouTube Web Clip profiles"
);
assert.match(
  phoneSuiteSource,
  /for \(const profileIdentifier of OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS\)[\s\S]*?"devicectl", "device", "profile", "remove",[\s\S]*?profileIdentifier,[\s\S]*?"--type", "configuration",[\s\S]*?"--force-removal"/u
);
assert.match(phoneSuiteSource, /Retired YouTube Web Clip:[\s\S]*?--replace-legacy/u,
  "status must report the stale YouTube Web Clip without silently removing it");
assert.match(
  phoneSuiteSource,
  /!profileBeforeUpdate\.available && !legacyProfileMigrationVerified[\s\S]*?fixed YouTube app was not installed[\s\S]*?supported supervised-management path/u,
  "a first native YouTube install must not proceed when legacy-profile absence cannot be inspected"
);
assert.match(phoneSuiteSource, /legacyProfileMigrationVerified,/u,
  "the deployment receipt must preserve verified legacy-profile migration for later CoreDevice-limited updates");
assert.match(phoneSuiteSource, /isMissingConfigurationProfileError\(detail\)/u);
assert.match(phoneSuiteSource, /isUnsupportedConfigurationProfileError\(detail\)/u);
assert.match(
  phoneSuiteSource,
  /Cannot verify removal of \$\{profileIdentifier\}[\s\S]*?fixed YouTube app was not installed/u,
  "explicit Web Clip migration must fail closed when CoreDevice cannot remove profiles"
);
assert.match(
  phoneSuiteSource,
  /const verification = await configurationProfileStatus\(deviceIdentifier, toolEnvironment\)[\s\S]*?Retired configuration profiles remain after explicit removal[\s\S]*?fixed YouTube app was not installed/u,
  "the legacy profile migration must verify absence before any app installation can follow"
);
assert.match(
  phoneSuiteSource,
  /installConfigurationProfileWhenUnlocked\(device, policy\.lockPath, toolEnvironment, wirelessTransport\)[\s\S]*?verifyInstalledPolicy\(device, toolEnvironment, previous, policy\)/u
);
assert.match(
  phoneSuiteSource,
  /async function installConfigurationProfileWhenUnlocked[\s\S]*?APPLY_USB_PROFILE_SCRIPT[\s\S]*?ProfileError: invalid response \\\{'Status': 'NotNow'\\\}[\s\S]*?setTimeout\(resolveWait, 1_000\)/u,
  "a locked phone should pause at the protected profile boundary without rebuilding or downgrading"
);
assert.match(
  phoneSuiteSource,
  /paired over USB but is not supervised[\s\S]*?iOS will transfer the profile for confirmation in Settings/u,
  "an unsupervised personal phone may fall back to Apple's user-confirmed profile transfer"
);
assert.match(
  phoneSuiteSource,
  /existingSupervisorKeybagPath\(\)[\s\S]*?VIGIL_SUPERVISOR_KEYBAG[\s\S]*?join\(MAINTENANCE_ROOT, "data", "vigil-supervisor\.keybag"\)/u,
  "a supervised update must locate the persistent key independently of the live-state directory"
);
assert.match(
  phoneSuiteSource,
  /buildCurrentPolicyFromLiveState\(server,[\s\S]*?urlFilterService \? \{ urlFilter: urlFilterService \} : \{\}/u,
  "updates must generate edition-matched policy bytes with the freshly built profile code and current live state"
);
assert.match(phoneSuiteSource, /--no-policy is incompatible with the Enhanced edition's fail-closed iOS URL Filter/u);
assert.match(phoneSuiteSource, /Refusing to replace an Enhanced phone deployment with Personal edition/u);
assert.match(phoneSuiteSource, /await persistPhoneEdition\(edition\)/u);
assert.doesNotMatch(phoneSuiteSource, /fetchLivePolicyFingerprint/u, "policy freshness must not fall back to potentially stale server bytes");
assert.match(
  phoneSuiteSource,
  /const runningProfile = await downloadPolicy\(server, signal\)[\s\S]*?removalPasswordFromProfile/u,
  "fresh generation may reuse only the hidden removal password from the running profile"
);
assert.doesNotMatch(
  phoneSuiteSource.slice(phoneSuiteSource.indexOf("export function freshSafariInstallation"), phoneSuiteSource.indexOf("async function signProfile")),
  /writeFile|execFile/u,
  "stamping must keep the unsigned profile and removal password in memory"
);
assert.match(
  phoneSuiteSource,
  /async function signProfile[\s\S]*?writeFile\(inputPath, profile, \{ mode: 0o600 \}\)[\s\S]*?await chmod\(temporaryOutput, 0o600\)[\s\S]*?await rename\(temporaryOutput, outputPath\)[\s\S]*?finally \{\s*await rm\(temporaryOutput, \{ force: true \}\);\s*await rm\(dir, \{ recursive: true, force: true \}\);/u,
  "profile signing must atomically publish an owner-only output and remove all temporary material"
);
assert.doesNotMatch(
  phoneSuiteSource,
  /if \(!selectedOptions\.noPolicy\) \{\s*const profile = await downloadPolicy/u,
  "the updater must never install the running server's potentially stale profile bytes"
);

assert.equal(removalPasswordFromProfile({
  PayloadContent: [
    { PayloadType: "com.apple.webcontent-filter", DenyListURLs: ["https://example.test/"] },
    { PayloadType: "com.apple.profileRemovalPassword", RemovalPassword: "preserved-secret" }
  ]
}), "preserved-secret");
assert.equal(removalPasswordFromProfile({ PayloadContent: [] }), "");
assert.equal(removalPasswordFromProfile(null), "");

assert.deepEqual(policyFreshnessProblems({
  installedProfileName: "Vigil iPhone Lock • 1.2.3 (4) • aaaaaaaaaaaa",
  receiptFingerprint: "a".repeat(64),
  livePolicyFingerprint: "b".repeat(64)
}), [
  "The last deployment receipt does not match the currently generated live policy.",
  "The installed policy profile does not match the currently generated live policy."
]);
assert.deepEqual(policyFreshnessProblems({
  installedProfileName: "Vigil iPhone Lock • 1.2.3 (4) • aaaaaaaaaaaa",
  receiptFingerprint: "a".repeat(64),
  livePolicyFingerprint: "a".repeat(64)
}), []);
assert.deepEqual(policyFreshnessProblems({
  installedProfileName: "Vigil iPhone Lock • 1.2.3 (4) • aaaaaaaaaaaa",
  receiptFingerprint: "",
  livePolicyFingerprint: ""
}), []);

assert.deepEqual(preservedPolicyReceipt({
  policyFingerprint: "prior-policy",
  policyArtifactHash: "prior-artifact"
}), {
  policyFingerprint: "prior-policy",
  policyArtifactHash: "prior-artifact"
});
assert.deepEqual(preservedPolicyReceipt(null), { policyFingerprint: "", policyArtifactHash: "" });
assert.equal(receiptPhoneEdition(null), "personal");
assert.equal(receiptPhoneEdition({ edition: "personal" }), "personal");
assert.equal(receiptPhoneEdition({ edition: "enhanced" }), "enhanced");
assert.equal(receiptPhoneEdition({ apps: [{ bundleId: "tech.caseline.vigil.url-filter" }] }), "enhanced");

const youtubeExtension = {
  bundleIdentifier: "tech.caseline.vigil.instagram.youtube-controls",
  sha256: "new-extension-bytes",
  manifestVersion: 3,
  hostPermissions: ["https://youtube.com/*", "https://www.youtube.com/*", "https://m.youtube.com/*"],
  contentScriptMatches: ["https://youtube.com/*", "https://www.youtube.com/*", "https://m.youtube.com/*"],
  permissions: []
};
const nextInstagramApps = [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: youtubeExtension }];
assert.match(phoneSuiteSource,
  /if \(previousReceipt\?\.socialContainer === true\) \{[\s\S]*?safariExtensionUpdateProblems\(previousReceipt, build\.apps\)[\s\S]*?could invalidate Safari website access[\s\S]*?prepareCurrentPolicy\(/u,
  "the verified updater must check the installed Safari permission contract before changing the app or policy");
assert.deepEqual(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: youtubeExtension }]
}, [{ bundleId: "tech.caseline.vigil.youtube" }]), []);
assert.match(safariExtensionUpdateProblems(null, nextInstagramApps).join("\n"), /adds Vigil YouTube Controls/u);
assert.deepEqual(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtensionSha256: "new-extension-bytes" }]
}, nextInstagramApps), []);
assert.match(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtensionSha256: "old-extension-bytes" }]
}, nextInstagramApps).join("\n"), /cannot be proven safe/u);
assert.deepEqual(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: { ...youtubeExtension, sha256: "old-extension-bytes" } }]
}, nextInstagramApps), []);
assert.match(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: youtubeExtension }]
}, [{
  bundleId: "tech.caseline.vigil.instagram",
  youtubeInteractionExtension: { ...youtubeExtension, hostPermissions: [...youtubeExtension.hostPermissions, "https://accounts.google.com/*"] }
}]).join("\n"), /host permissions changed/u);
assert.match(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: youtubeExtension }]
}, [{
  bundleId: "tech.caseline.vigil.instagram",
  youtubeInteractionExtension: { ...youtubeExtension, bundleIdentifier: "tech.caseline.vigil.instagram.youtube-controls-v2" }
}]).join("\n"), /bundle identifier changed/u);
assert.match(safariExtensionUpdateProblems({
  apps: [{ bundleId: "tech.caseline.vigil.instagram", youtubeInteractionExtension: youtubeExtension }]
}, [{
  bundleId: "tech.caseline.vigil.instagram",
  youtubeInteractionExtension: { ...youtubeExtension, permissions: ["tabs"] }
}]).join("\n"), /extension permissions changed/u);
const extensionProfile = { teamIdentifier: "TEAM1", applicationIdentifier: `TEAM1.${youtubeExtension.bundleIdentifier}` };
const signedApp = { ...nextInstagramApps[0], signingProfile: { profiles: [extensionProfile] } };
assert.deepEqual(safariExtensionUpdateProblems({ apps: [signedApp] }, [signedApp]), []);
assert.match(safariExtensionUpdateProblems({ apps: [signedApp] }, [{
  ...signedApp,
  signingProfile: { profiles: [{ teamIdentifier: "TEAM2", applicationIdentifier: `TEAM2.${youtubeExtension.bundleIdentifier}` }] }
}]).join("\n"), /signing identity.*changed/u);

const testSource = {
  id: "custom-test",
  label: "Custom test source",
  url: "https://example.test/list.txt",
  homepage: "https://example.test/",
  license: "test-only"
};
const testBlocklist = buildPhoneBlocklistArtifact({
  domains: Array.from({ length: 1_000 }, (_, index) => `blocked-${index}.example.test`),
  snapshotHash: "c".repeat(64),
  generatedAt: "2026-08-01T00:00:00.000Z",
  source: testSource
});
const readyBlocklist = inspectPhoneBlocklistBytes(testBlocklist.bytes, "/tmp/adult-blocklist.sdi");
assert.equal(readyBlocklist.ready, true);
assert.equal(readyBlocklist.domainCount, 1_000);
assert.equal(readyBlocklist.snapshotHash, "c".repeat(64));
assert.equal(readyBlocklist.source?.id, "custom-test");
const tamperedSparseIndex = Buffer.from(testBlocklist.bytes);
const sparseIndexOffset = 12 + tamperedSparseIndex.readUInt32LE(8);
tamperedSparseIndex[sparseIndexOffset] ^= 0xff;
assert.equal(inspectPhoneBlocklistBytes(tamperedSparseIndex).ready, false);

const undersizedDefaultBlocklist = buildPhoneBlocklistArtifact({
  domains: ["blocked.example.test"],
  snapshotHash: "d".repeat(64),
  generatedAt: "2026-08-01T00:00:00.000Z",
  source: { ...testSource, id: "blocklistproject-porn" }
});
const undersizedDefaultReadiness = inspectPhoneBlocklistBytes(undersizedDefaultBlocklist.bytes);
assert.equal(undersizedDefaultReadiness.ready, false);
assert.match(undersizedDefaultReadiness.error, /600000 domains are required/u);
assert.equal(inspectPhoneBlocklistBytes(Buffer.from("not-an-index")).ready, false);

const matchingLiveState = {
  state: {
    settings: { adultBlocklistEnabled: true, adultBlocklistSourceId: "custom-test" },
    adultBlocklist: {
      activeDomainCount: 1_000,
      hash: "c".repeat(64),
      source: testSource
    }
  }
};
assert.deepEqual(blocklistReadinessProblems(readyBlocklist, matchingLiveState), []);
assert.match(
  blocklistReadinessProblems(readyBlocklist, {
    state: { settings: { adultBlocklistEnabled: true }, adultBlocklist: { activeDomainCount: 0, hash: "", source: null } }
  }).join("\n"),
  /zero verified active domains/u
);
assert.deepEqual(deployedBlocklistProblems(null, readyBlocklist, ["app.one"]), [
  "No deployment receipt proves that the installed phone apps contain the verified adult blocklist."
]);
assert.deepEqual(deployedBlocklistProblems({
  blocklist: {
    artifactSha256: readyBlocklist.artifactSha256,
    snapshotHash: readyBlocklist.snapshotHash,
    domainCount: readyBlocklist.domainCount
  },
  apps: [{
    bundleId: "app.one",
    blocklistArtifactSha256: readyBlocklist.artifactSha256,
    blocklistDomainCount: readyBlocklist.domainCount
  }]
}, readyBlocklist, ["app.one"]), []);

assert.equal(isSocialAppImplementationFile(
  "/repo/ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/youtube-limits.js", "youtube"
), true, "YouTube limits must participate in the independent companion update fingerprint");

// Already-migrated updates must remain read-only even while protected edits
// are locked. Real migration changes must still use the protected endpoint.
const activeContainer = {
  enabled: true, blockApps: true, blockWeb: true, socialContainer: true,
  blockedAppBundleIds: ["com.linkedin.LinkedIn", "example.blocked", "com.facebook.Facebook", "com.atebits.Tweetie2", "com.zhiliaoapp.musically", "com.reddit.Reddit"],
  allowedAppBundleIds: ["tech.caseline.vigil.linkedin", "example.allowed", "tech.caseline.vigil.facebook", "tech.caseline.vigil.x", "tech.caseline.vigil.tiktok", "tech.caseline.vigil.reddit"],
  focusedSocial: {
    snapchat: { enabled: true, spotlight: true },
    linkedin: { enabled: true, shorts: true, suggested: false },
    facebook: { enabled: true, shorts: true, explore: true, suggested: true, ads: true },
    x: { enabled: true, shorts: true, explore: true, suggested: true, ads: true },
    tiktok: { enabled: true, shorts: true, explore: true, suggested: true, ads: true },
    reddit: { enabled: true, shorts: true, explore: true, suggested: true, ads: true }
  }
};
const originalFetch = globalThis.fetch;
let containerState = structuredClone(activeContainer);
let denySettings = true;
let loseShortsOnReadback = false;
const activationCalls: string[] = [];
try {
  globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (init?.method === "POST") {
      assert.ok(url.endsWith("/api/devices/ios/settings"));
      activationCalls.push("save");
      if (denySettings) return Response.json({ error: "Protected edits are locked" }, { status: 423 });
      containerState = { ...containerState, ...JSON.parse(String(init.body)) };
      containerState.blockedAppBundleIds.sort();
      containerState.allowedAppBundleIds.sort();
      return Response.json({ ok: true });
    }
    assert.ok(url.endsWith("/api/state"));
    activationCalls.push("read");
    const returned = structuredClone(containerState);
    if (loseShortsOnReadback && activationCalls.filter(call => call === "read").length > 1) returned.focusedSocial.linkedin.shorts = false;
    return Response.json({ state: { deviceControls: { ios: returned } } });
  };
  await assert.rejects(activateSocialContainer("http://localhost", async () => ({ ok: false })), /launch verification/u);
  assert.deepEqual(activationCalls, [], "failed launch does not touch settings");
  const launch = { ok: true, verifiedAt: "2026-11-01T19:00:00Z" };
  assert.deepEqual(await activateSocialContainer("http://localhost", async () => launch), { launch, settingsChanged: false });
  assert.deepEqual(activationCalls, ["read", "read"], "already active container needs only reads under a settings lock");
  assert.deepEqual(containerState, activeContainer, "no-op keeps every policy field unchanged");

  for (const missing of ["container", "native-block", "companion-allow", "shorts"] as const) {
    activationCalls.length = 0;
    containerState = structuredClone(activeContainer);
    if (missing === "container") containerState.socialContainer = false;
    if (missing === "native-block") containerState.blockedAppBundleIds = ["example.blocked"];
    if (missing === "companion-allow") containerState.allowedAppBundleIds = ["example.allowed"];
    if (missing === "shorts") containerState.focusedSocial.linkedin.shorts = false;
    const before = structuredClone(containerState);
    await assert.rejects(activateSocialContainer("http://localhost", async () => ({ ok: true })), /HTTP 423/u, `required ${missing} change respects protection lock`);
    assert.deepEqual(activationCalls, ["read", "save"]);
    assert.deepEqual(containerState, before, "rejected settings remain unchanged");
  }

  denySettings = false;
  containerState = { ...structuredClone(activeContainer), socialContainer: false };
  activationCalls.length = 0;
  assert.deepEqual(await activateSocialContainer("http://localhost", async () => launch), { launch, settingsChanged: true });
  assert.deepEqual(activationCalls, ["read", "save", "read"], "initial migration still persists and verifies");
  assert.equal(containerState.socialContainer, true);
  assert.equal(containerState.focusedSocial.snapchat.spotlight, true);

  loseShortsOnReadback = true;
  activationCalls.length = 0;
  await assert.rejects(activateSocialContainer("http://localhost", async () => ({ ok: true })), /did not persist/u, "no-op must reject changed protection on readback");
  assert.deepEqual(activationCalls, ["read", "read"]);
  containerState.socialContainer = false;
  activationCalls.length = 0;
  await assert.rejects(activateSocialContainer("http://localhost", async () => ({ ok: true })), /did not persist/u, "successful POST must still verify exact settings");
  assert.deepEqual(activationCalls, ["read", "save", "read"]);
} finally {
  globalThis.fetch = originalFetch;
}
