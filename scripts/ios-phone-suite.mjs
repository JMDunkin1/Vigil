#!/usr/bin/env node

import { extendAdultBlocklist } from "./update-adult-blocklist.mjs";
import { createHash, randomUUID } from "node:crypto";
import { execFile, spawn } from "node:child_process";
import { access, chmod, mkdir, mkdtemp, readFile, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { isDeepStrictEqual, promisify } from "node:util";
import { freshSigningBuild, installPhoneRenewal, phoneRenewalSourcePath, prunePhoneRenewalSources, publishPhoneLauncherState, renewalDecision, RENEWAL_WINDOW_MS, savePhoneRenewalSource, withPhoneUpdateLock } from "./ios-phone-renewal.mjs";
import { validatePushEnvironment, verifyPushSigning, writePushEntitlements } from "./ios-notification-signing.mjs";
import { COMBINED_SOCIAL_SERVICE_IDS, ensurePhoneRuntime, phoneBuildCacheRoot, phoneUpdateIsCurrent, reusableServiceLaunchBuild, serviceLaunchReceiptMatches, withStablePhoneSources } from "./ios-phone-update-cache.mjs";

export { COMBINED_SOCIAL_SERVICE_IDS };

const execFileAsync = promisify(execFile);
const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const MAINTENANCE_ROOT = process.env.VIGIL_PHONE_RENEWAL_CHECKOUT || ROOT;
const APPLY_USB_PROFILE_SCRIPT = join(ROOT, "scripts", "apply-ios-usb-profile.mjs");
const RELEASE_PATH = join(ROOT, "ios", "phone-release.json");
const DEFAULT_SERVER = "http://127.0.0.1:8787";
const IOS_PHONE_EDITION_FILENAME = "ios-phone-edition.json";
const PHONE_EDITIONS = new Set(["personal", "enhanced"]);
const PHONE_BLOCKLIST_RESOURCE = "adult-blocklist.sdi";
const URL_FILTER_PREFILTER_RESOURCE = "url-filter-prefilter.vuf";
const URL_FILTER_SERVICE_RESOURCE = "service.json";
const URL_FILTER_MAGIC = Buffer.from("VIGILUF1", "ascii");
const URL_FILTER_HEADER_BYTES = URL_FILTER_MAGIC.byteLength + 4;
const URL_FILTER_APP = {
  id: "url-filter",
  name: "Vigil URL Filter",
  bundleId: "tech.caseline.vigil.url-filter",
  controlProviderBundleId: "tech.caseline.vigil.url-filter.control"
};
const EXPLICIT_CONTENT_POLICY_RESOURCE = "ExplicitContentPolicy.json";
const EXPLICIT_CONTENT_POLICY_PATH = join(ROOT, "ios", "VigilSocial", "VigilSocial", EXPLICIT_CONTENT_POLICY_RESOURCE);
const YOUTUBE_INTERACTION_EXTENSION = {
  productName: "VigilYouTubeInteractionExtension.appex",
  bundleIdentifierSuffix: ".youtube-controls",
  manifestName: "manifest.json",
  scriptName: "youtube-parity.js"
};
const PHONE_BLOCKLIST_MAGIC = Buffer.from("SNTLIDX1", "ascii");
const PHONE_BLOCKLIST_HEADER_BYTES = PHONE_BLOCKLIST_MAGIC.byteLength + 4;
const MAX_PHONE_BLOCKLIST_BYTES = 32 * 1024 * 1024;
const DEFAULT_ADULT_BLOCKLIST_SOURCE_ID = "blocklistproject-porn";
const MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS = 600_000;
const MINIMUM_CUSTOM_ADULT_BLOCKLIST_DOMAINS = 1_000;
const PROFILE_IDENTIFIER = "tech.caseline.vigil.ios-lock";
const LAUNCHER_PROFILE_IDENTIFIER = "tech.caseline.vigil.ios-social-launchers";
// Retained only for explicit migration from the former full-screen Web Clip.
// Keep this byte-identical to IOS_YOUTUBE_WEB_CLIP_EXPERIMENT_PROFILE_IDENTIFIER.
const YOUTUBE_WEB_CLIP_PROFILE_IDENTIFIER = "tech.caseline.vigil.youtube-webclip-experiment";
const OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS = new Set([
  LAUNCHER_PROFILE_IDENTIFIER,
  YOUTUBE_WEB_CLIP_PROFILE_IDENTIFIER
]);
const LEGACY_BUNDLE_PREFIX = "tech.caseline.sentinel.";
const OBSOLETE_VIGIL_PHONE_BUNDLE_IDS = new Set([
  "tech.caseline.vigil.browser",
  "tech.caseline.vigil.social"
]);
const OBSOLETE_APPS_PROBLEM_PREFIX = "Obsolete phone apps remain installed:";
const OBSOLETE_LAUNCHER_PROFILE_PROBLEM = "The obsolete Vigil social-launcher profile remains installed; use --replace-legacy to remove its duplicate Home Screen icons.";
const OBSOLETE_YOUTUBE_WEB_CLIP_PROFILE_PROBLEM = "The obsolete Vigil YouTube Web Clip profile remains installed; use --replace-legacy to remove its duplicate YouTube icon and Safari-opening surface.";
const PHONE_SOURCE_FILES = [
  "build/icon.png",
  "requirements-ios-tools.txt",
  "extension/google-safe-search.ts",
  "extension/reddit-review-guard.ts",
  "src/redditReview.ts",
  "src/contextualExplicitSearch.ts",
  "src/adFilters.ts",
  "scripts/build-ad-filters.mts",
  "src/fmhyDirectory.ts",
  "src/fmhyHosts.json",
  "src/fmhyAnimeHosts.json",
  "src/animeCatalog.ts",
  "src/animeIndex.json",
  "src/browserStaticProtection.ts",
  "src/browserBypassDomains.ts",
  "src/redditAlternativeDomains.ts",
  "src/browserExtensionPages.ts",
  "src/explicitComicPolicy.ts",
  "src/explicitMediaContext.ts",
  "src/safeSearchContext.ts",
  "scripts/generate-ios-safari-guard.mts",
  "scripts/copy-assets.mts",
  "scripts/apply-ios-usb-profile.mjs",
  "scripts/build-ios-social-app.mts",
  "scripts/generate-ios-content-policy.mts",
  "scripts/ios-phone-suite.mjs",
  "scripts/update-adult-blocklist.mjs",
  "scripts/ios-phone-renewal.mjs",
  "scripts/ios-phone-update-cache.mjs",
  "scripts/ios-notification-signing.mjs",
  "scripts/watch-ios-usb-profile.mjs",
  "src/adultBlocklist.ts",
  "src/adultBlocklistFeeds.ts",
  "src/sketchySites.ts",
  "public/sketchy-site-public-suffixes.dat",
  "src/adultBlocklistFeedWorker.ts",
  "src/adultBlocklistPhoneArtifact.ts",
  "src/appleContentFilterExceptions.ts",
  "src/contentFilters.ts",
  "src/defaults.ts",
  "src/explicitContentPolicy.ts",
  "src/grayscale.ts",
  "src/iosMdm.ts",
  "src/iosMdmModel.ts",
  "src/iosProfiles.ts",
  "src/plist.ts",
  "src/iosUrlFilterPrefilter.ts",
  "src/iosUrlFilterServiceConfiguration.ts",
  "src/limits.ts",
  "src/manageEngineExport.ts",
  "src/policy.ts",
  "src/presets.ts",
  "src/priorityBlockedDomains.ts",
  "src/socialFeatureFilters.ts",
  "src/socialIconAssets.ts",
  "src/store.ts",
  "src/types.ts",
  "src/youtubeConnection.ts",
  "src/youtubeSharedConnection.ts",
  "src/youtubeLimits.ts",
  "scripts/youtube-build-connection.mts"
];
const REQUIRED_SOCIAL_APPS = [
  { id: "instagram", service: "all", name: "Vigil", bundleId: "tech.caseline.vigil.instagram", appIconSet: "AppIcon", scheme: "vigilsocial", buildScheme: "VigilInstagram" },
  { id: "youtube", service: "youtube", name: "YouTube", bundleId: "tech.caseline.vigil.youtube", appIconSet: "YouTubeAppIcon", scheme: "vigil-youtube", buildScheme: "VigilSocial" },
  { id: "snapchat", service: "snapchat", name: "Snapchat", bundleId: "tech.caseline.vigil.snapchat", appIconSet: "SnapchatAppIcon", scheme: "vigil-snapchat", buildScheme: "VigilSnapchat" },
  { id: "linkedin", service: "linkedin", name: "LinkedIn", bundleId: "tech.caseline.vigil.linkedin", appIconSet: "LinkedInAppIcon", scheme: "vigil-linkedin", buildScheme: "VigilLinkedIn" }
];
// One installation, retaining the existing Instagram bundle and Safari extensions.
// Legacy targets remain available for source compatibility and simulator tests.
const DEFAULT_SOCIAL_APPS = REQUIRED_SOCIAL_APPS.filter((app) => app.id === "instagram");
const SOCIAL_APP_IDS = new Set(REQUIRED_SOCIAL_APPS.map((app) => app.id));
const PERSONAL_TEAM_RENEWAL_WINDOW_MS = RENEWAL_WINDOW_MS;
const appsForEdition = (edition) => edition === "enhanced"
  ? [...REQUIRED_SOCIAL_APPS, URL_FILTER_APP]
  : [...REQUIRED_SOCIAL_APPS];

if (resolve(process.argv[1] || "") === fileURLToPath(import.meta.url)) {
  const { command, options } = parseArguments(process.argv.slice(2));
  await main(command, options);
}

async function main(selectedCommand, selectedOptions) {
  if (MAINTENANCE_ROOT !== ROOT && selectedCommand !== "renew") {
    throw new Error("A saved phone snapshot may only renew the verified installation.");
  }
  // Every maintenance alias now updates the same combined binary. There must
  // never be a fourth install, or an old command reinstalling a retired shell.
  if (["update", "renew", "develop", "status", "check"].includes(selectedCommand)) selectedOptions.app = "instagram";
  if (selectedCommand === "help") return printHelp();
  await configureRuntimeDataDirectory();
  const edition = await selectedPhoneEdition(selectedOptions.edition);
  if (selectedCommand === "fingerprint") {
    const fingerprint = await implementationFingerprint(edition);
    console.log(selectedOptions.json ? JSON.stringify(fingerprint, null, 2) : fingerprint.hash);
    return;
  }
  if (selectedCommand === "bump") {
    const blocklist = await requireReadyPhoneBlocklist("create a phone release");
    if (edition === "enhanced") await requireReadyIosUrlFilter(blocklist, "create an Enhanced phone release");
    const release = await bumpRelease(selectedOptions.bump, selectedOptions.force, edition);
    console.log(`Vigil ${editionLabel(edition)} phone release is ${release.version} (${release.build}).`);
    return;
  }
  if (selectedCommand === "audit") {
    const blocklist = await requireReadyPhoneBlocklist("complete the phone audit");
    const urlFilter = edition === "enhanced"
      ? await requireReadyIosUrlFilter(blocklist, "complete the Enhanced phone audit")
      : await iosUrlFilterReadiness(blocklist);
    const { developerDir, toolEnvironment } = await prepareAuditToolchain();
    console.log(`Apple toolchain: ${developerDir}`);
    await buildRuntime();
    const audit = await auditFourPolicies(toolEnvironment, edition === "enhanced" ? urlFilter.service : null);
    printPolicyAudit(audit, edition);
    printBlocklistReadiness(blocklist);
    return;
  }
  if (["update", "renew"].includes(selectedCommand)) {
    await withPhoneUpdateLock(MAINTENANCE_ROOT, async () => {
      let verifiedSourceFingerprint = "";
      if (selectedCommand === "renew") {
        const receipt = await readReceipt(selectedOptions.device);
        if (MAINTENANCE_ROOT !== ROOT
          && phoneRenewalSourcePath(MAINTENANCE_ROOT, selectedOptions.device, receipt?.release?.sourceFingerprint) !== ROOT) {
          throw new Error("The phone's verified release changed before renewal. The next check will use its new receipt.");
        }
        const fingerprint = await implementationFingerprint(edition);
        const decision = renewalDecision(receipt, fingerprint.hash);
        if (decision.status === "current") return;
        if (decision.status !== "due" || edition !== "personal") {
          throw new Error("Automatic renewal requires the exact verified Personal phone sources. Run npm run agent:update:social to verify changed sources first.");
        }
        verifiedSourceFingerprint = fingerprint.hash;
      }
      await updatePhone({ ...selectedOptions, edition, verifiedSourceFingerprint });
    });
    return;
  }
  if (selectedCommand === "develop") {
    if (edition !== "personal") {
      throw new Error("YouTube development updates require the Personal edition because Enhanced app and URL Filter updates must be deployed together.");
    }
    // The native YouTube companion depends on exact BuiltIn web-filter auth
    // routes. Keep its app and supervised policy in one verified transaction.
    await withPhoneUpdateLock(ROOT, () => updatePhone({ ...selectedOptions, app: "instagram", edition, noPolicy: false }));
    return;
  }
  if (!["status", "check"].includes(selectedCommand)) throw new Error(`Unknown command: ${selectedCommand}`);
  const { device, toolEnvironment } = await preparePhoneToolchain(selectedOptions.device);
  const report = await phoneStatus(selectedOptions, device, toolEnvironment, edition);
  printStatus(report);
  if (selectedCommand === "check" && report.problems.length) process.exitCode = 1;
}

async function configureRuntimeDataDirectory() {
  if (process.env.VIGIL_DATA_DIR) return;
  const blocklistPath = await currentBlocklistPath();
  if (blocklistPath) process.env.VIGIL_DATA_DIR = dirname(blocklistPath);
}

async function selectedPhoneEdition(requested = "") {
  if (requested) return requested;
  const path = phoneEditionPath();
  try {
    const value = JSON.parse(await readFile(path, "utf8"));
    if (value?.schemaVersion !== 1 || !PHONE_EDITIONS.has(value?.edition)) {
      throw new Error(`iPhone edition configuration is invalid: ${path}`);
    }
    return value.edition;
  } catch (error) {
    if (error?.code === "ENOENT") return "personal";
    throw error;
  }
}

async function persistPhoneEdition(edition) {
  if (!PHONE_EDITIONS.has(edition)) throw new Error(`Unknown phone edition: ${edition}`);
  await atomicJsonWrite(phoneEditionPath(), { schemaVersion: 1, edition });
}

function phoneEditionPath() {
  return join(process.env.VIGIL_DATA_DIR || join(ROOT, "data"), IOS_PHONE_EDITION_FILENAME);
}

function editionLabel(edition) {
  return edition === "enhanced" ? "Enhanced" : "Personal";
}

export function parseArguments(args) {
  const values = [...args];
  const first = values[0] && !values[0].startsWith("-") ? values.shift() : "status";
  const command = ["--help", "-h"].includes(first) ? "help" : first;
  const options = {
    app: "",
    bump: "patch",
    device: "",
    edition: "",
    force: false,
    json: false,
    pushNotifications: null,
    allowEditionDowngrade: false,
    noPolicy: false,
    refreshPolicy: ["update", "renew", "develop"].includes(command),
    replaceLegacy: false,
    verifyServices: false,
    server: DEFAULT_SERVER
  };
  if (command === "bump" && values[0] && !values[0].startsWith("-")) options.bump = values.shift();
  for (let index = 0; index < values.length; index += 1) {
    const value = values[index];
    if (value === "--app") options.app = requiredValue(values, ++index, value);
    else if (value.startsWith("--app=")) options.app = value.slice("--app=".length);
    else if (value === "--device") options.device = requiredValue(values, ++index, value);
    else if (value.startsWith("--device=")) options.device = value.slice("--device=".length);
    else if (value === "--edition") options.edition = requiredValue(values, ++index, value);
    else if (value.startsWith("--edition=")) options.edition = value.slice("--edition=".length);
    else if (value === "--server") options.server = requiredValue(values, ++index, value).replace(/\/+$/, "");
    else if (value.startsWith("--server=")) options.server = value.slice("--server=".length).replace(/\/+$/, "");
    else if (value === "--no-policy") options.noPolicy = true;
    else if (value === "--push-notifications") options.pushNotifications = validatePushEnvironment(requiredValue(values, ++index, value));
    else if (value === "--refresh-policy") options.refreshPolicy = true;
    else if (value === "--replace-legacy") options.replaceLegacy = true;
    else if (value === "--allow-edition-downgrade") options.allowEditionDowngrade = true;
    else if (value === "--force") options.force = true;
    else if (value === "--verify-services") options.verifyServices = true;
    else if (value === "--json") options.json = true;
    else if (["--help", "-h"].includes(value)) return { command: "help", options };
    else throw new Error(`Unknown option: ${value}`);
  }
  if (!/^(patch|minor|major)$/.test(options.bump)) throw new Error(`Unknown release bump: ${options.bump}`);
  if (options.app === "all" || ["facebook", "x", "tiktok", "reddit"].includes(options.app)) options.app = "instagram";
  if (options.app && !SOCIAL_APP_IDS.has(options.app)) throw new Error(`Unknown social app: ${options.app}`);
  if (options.edition && !PHONE_EDITIONS.has(options.edition)) throw new Error(`Unknown phone edition: ${options.edition}`);
  return { command, options };
}

function requiredValue(values, index, option) {
  const value = values[index];
  if (!value || value.startsWith("--")) throw new Error(`Missing value for ${option}`);
  return value;
}

export async function implementationFingerprint(edition = "personal") {
  if (!PHONE_EDITIONS.has(edition)) throw new Error(`Unknown phone edition: ${edition}`);
  const files = [];
  for (const path of PHONE_SOURCE_FILES) files.push(resolve(ROOT, path));
  files.push(...await filesBelow(join(ROOT, "ios"), isPhoneImplementationFile));
  const blocklistPath = await currentBlocklistPath();
  if (blocklistPath) files.push(blocklistPath);
  if (edition === "enhanced") {
    const filterDirectory = urlFilterDirectory();
    for (const path of [
      join(filterDirectory, "manifest.json"),
      join(filterDirectory, URL_FILTER_PREFILTER_RESOURCE),
      join(filterDirectory, URL_FILTER_SERVICE_RESOURCE),
      join(filterDirectory, "pir", "input.txtpb"),
      join(filterDirectory, "pir", "url-config.json"),
      join(filterDirectory, "pir", "service-config.json"),
      join(filterDirectory, "pir", "deployment-manifest.json")
    ]) {
      if (await isFile(path)) files.push(path);
    }
    const pirDirectory = join(filterDirectory, "pir");
    if (await isFile(join(pirDirectory, "processed-manifest.json"))) {
      files.push(join(pirDirectory, "processed-manifest.json"));
      for (const entry of await readdir(pirDirectory)) {
        if (/^url-\d+\.(?:bin|params\.txtpb)$/u.test(entry)) files.push(join(pirDirectory, entry));
      }
    }
  }
  const sharedConnectionPath = join(process.env.VIGIL_DATA_DIR || join(ROOT, "data"), "youtube-shared-connection.json");
  if (await isFile(sharedConnectionPath)) files.push(sharedConnectionPath);
  const unique = [...new Set(files)].sort();
  const digest = createHash("sha256");
  digest.update(`edition:${edition}\n`);
  const entries = [];
  for (const path of unique) {
    const bytes = await readFile(path);
    const name = path.startsWith(ROOT) ? relative(ROOT, path) : path === sharedConnectionPath ? "runtime/youtube-shared-connection.json" : "runtime/adult-blocklist.sdi";
    const hash = sha256(bytes);
    entries.push({ path: name, bytes: bytes.byteLength, sha256: hash });
    digest.update(name).update("\0").update(hash).update("\n");
  }
  return { hash: digest.digest("hex"), edition, files: entries, blocklistPath };
}

export async function socialAppImplementationFingerprint(appId) {
  if (!SOCIAL_APP_IDS.has(appId)) throw new Error(`Unknown social app: ${appId}`);
  const socialRoot = join(ROOT, "ios", "VigilSocial");
  const files = await filesBelow(socialRoot, (path) => isSocialAppImplementationFile(path, appId));
  files.push(join(ROOT, "ios", "Shared", "PersonalTeam.entitlements"), join(ROOT, "build", "icon.png"));
  if (appId === "youtube" || appId === "instagram") {
    files.push(join(ROOT, "src/youtubeLimits.ts"), join(ROOT, "src/youtubeSharedConnection.ts"), join(ROOT, "scripts/youtube-build-connection.mts"));
  }
  const sharedConnectionPath = join(process.env.VIGIL_DATA_DIR || join(ROOT, "data"), "youtube-shared-connection.json");
  if (await isFile(sharedConnectionPath)) files.push(sharedConnectionPath);
  const unique = [...new Set(files)].sort();
  const digest = createHash("sha256");
  digest.update(`app:${appId}\n`);
  const entries = [];
  for (const path of unique) {
    const bytes = await readFile(path);
    const name = relative(ROOT, path);
    const hash = sha256(bytes);
    entries.push({ path: name, bytes: bytes.byteLength, sha256: hash });
    digest.update(name).update("\0").update(hash).update("\n");
  }
  return { hash: digest.digest("hex"), appId, files: entries };
}

export function isSocialAppImplementationFile(path, appId) {
  const normalized = String(path).replaceAll("\\", "/");
  if (normalized.endsWith(".md") || normalized.includes("/VigilSocialTests/")) return false;
  if (normalized.includes("/xcuserdata/") || normalized.endsWith("/.DS_Store")) return false;
  if (appId === "youtube" && normalized.includes("/VigilYouTubeInteractionExtension/")) {
    return /\/Resources\/[^/]+\.js$/.test(normalized);
  }
  return true;
}

export function isPhoneImplementationFile(path) {
  const iosRelativePath = relative(join(ROOT, "ios"), path);
  if (basename(path) === "phone-release.json" || path.endsWith(".md")) return false;
  if (String(path).replaceAll("\\", "/").includes("/ios/VigilBrowser/")) return false;
  return !iosRelativePath.split("/").some((part) => part.endsWith("Tests"));
}

async function filesBelow(root, include) {
  const output = [];
  for (const entry of await readdir(root, { withFileTypes: true })) {
    if (["DerivedData", "xcuserdata", ".DS_Store"].includes(entry.name)) continue;
    const path = join(root, entry.name);
    if (entry.isDirectory()) output.push(...await filesBelow(path, include));
    else if (entry.isFile() && include(path)) output.push(path);
  }
  return output;
}

async function currentBlocklistPath() {
  const candidates = [
    process.env.VIGIL_PHONE_BLOCKLIST,
    join(homedir(), "Library", "Application Support", "Vigil", "adult-blocklist.sdi"),
    join(ROOT, "data", "adult-blocklist.sdi")
  ].filter(Boolean);
  for (const path of candidates) if (await isFile(path)) return resolve(path);
  return "";
}

export function inspectPhoneBlocklistBytes(value, path = "") {
  const bytes = Buffer.from(value);
  const failed = (error) => ({
    ready: false,
    path,
    domainCount: 0,
    snapshotHash: "",
    payloadSha256: "",
    artifactSha256: sha256(bytes),
    bytes: bytes.byteLength,
    generatedAt: "",
    source: null,
    error
  });
  if (bytes.byteLength > MAX_PHONE_BLOCKLIST_BYTES) return failed("artifact exceeds the 32 MiB phone limit");
  if (bytes.byteLength < PHONE_BLOCKLIST_HEADER_BYTES
    || !bytes.subarray(0, PHONE_BLOCKLIST_MAGIC.byteLength).equals(PHONE_BLOCKLIST_MAGIC)) {
    return failed("artifact has an invalid format signature");
  }
  const metadataLength = bytes.readUInt32LE(PHONE_BLOCKLIST_MAGIC.byteLength);
  const bodyOffset = PHONE_BLOCKLIST_HEADER_BYTES + metadataLength;
  if (metadataLength < 1 || bodyOffset > bytes.byteLength) return failed("artifact metadata is truncated");
  let metadata;
  try {
    metadata = JSON.parse(bytes.subarray(PHONE_BLOCKLIST_HEADER_BYTES, bodyOffset).toString("utf8"));
  } catch {
    return failed("artifact metadata is invalid JSON");
  }
  const indexBytes = metadata?.formatVersion === 2 ? Number(metadata?.indexBytes) : 0;
  const payloadOffset = bodyOffset + indexBytes;
  if (!Number.isSafeInteger(indexBytes) || indexBytes < 0 || payloadOffset > bytes.byteLength) {
    return failed("artifact sparse index is truncated");
  }
  const index = bytes.subarray(bodyOffset, payloadOffset);
  const payload = bytes.subarray(payloadOffset);
  const sourceId = String(metadata?.source?.id || "");
  const minimumDomains = sourceId === DEFAULT_ADULT_BLOCKLIST_SOURCE_ID
    ? MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS
    : MINIMUM_CUSTOM_ADULT_BLOCKLIST_DOMAINS;
  const versionOne = metadata?.formatVersion === 1
    && metadata?.encoding === "blocked-reversed-domain-front-coding-v1";
  const versionTwo = metadata?.formatVersion === 2
    && metadata?.encoding === "blocked-reversed-domain-front-coding-v2";
  const expectedIndexBytes = Math.ceil(Number(metadata?.domainCount || 0) / 64) * 4;
  const sourceDomainCount = Number(metadata?.sourceDomainCount ?? metadata?.domainCount);
  const metadataValid = (versionOne || versionTwo)
    && metadata?.blockSize === 64
    && Number.isInteger(metadata?.domainCount)
    && metadata.domainCount >= minimumDomains
    && metadata.domainCount <= 2_000_000
    && Number.isSafeInteger(sourceDomainCount)
    && sourceDomainCount >= metadata.domainCount
    && sourceDomainCount <= 2_000_000
    && metadata?.payloadBytes === payload.byteLength
    && (!versionOne || index.byteLength === 0)
    && (!versionTwo || (index.byteLength === expectedIndexBytes
      && metadata?.indexBytes === expectedIndexBytes
      && /^[a-f0-9]{64}$/u.test(String(metadata?.indexSha256 || ""))
      && sha256(index) === String(metadata.indexSha256).toLowerCase()))
    && sourceId.length > 0
    && String(metadata?.source?.label || "").length > 0
    && String(metadata?.source?.license || "").length > 0
    && Number.isFinite(Date.parse(String(metadata?.generatedAt || "")))
    && /^[a-f0-9]{64}$/u.test(String(metadata?.snapshotHash || ""))
    && /^[a-f0-9]{64}$/u.test(String(metadata?.payloadSha256 || ""));
  if (!metadataValid) {
    const countDetail = Number.isInteger(metadata?.domainCount) && metadata.domainCount < minimumDomains
      ? `; ${minimumDomains} domains are required for ${sourceId || "the configured source"}`
      : "";
    return failed(`artifact metadata does not satisfy the phone format contract${countDetail}`);
  }
  const payloadSha256 = sha256(payload);
  if (payloadSha256 !== String(metadata.payloadSha256).toLowerCase()) return failed("artifact payload hash does not match its metadata");
  if (!validatePhoneBlocklistPayload(payload, metadata.domainCount, metadata.blockSize)) {
    return failed("artifact payload rows do not match the declared domain count and ordering");
  }
  if (versionTwo && !validatePhoneBlocklistOffsets(index, payload, metadata.domainCount, metadata.blockSize)) {
    return failed("artifact sparse index does not match its payload");
  }
  return {
    ready: true,
    path,
    domainCount: metadata.domainCount,
    snapshotHash: String(metadata.snapshotHash).toLowerCase(),
    payloadSha256,
    artifactSha256: sha256(bytes),
    bytes: bytes.byteLength,
    generatedAt: String(metadata.generatedAt || ""),
    source: metadata.source && typeof metadata.source === "object" ? metadata.source : null,
    error: ""
  };
}

function validatePhoneBlocklistOffsets(index, payload, expectedCount, blockSize) {
  let cursor = 0;
  let count = 0;
  let block = 0;
  while (cursor < payload.byteLength && count < expectedCount) {
    if (count % blockSize === 0) {
      if (block * 4 + 4 > index.byteLength || index.readUInt32LE(block * 4) !== cursor) return false;
      block += 1;
    }
    if (cursor + 2 > payload.byteLength) return false;
    cursor += 2 + payload[cursor + 1];
    if (cursor > payload.byteLength) return false;
    count += 1;
  }
  return cursor === payload.byteLength && count === expectedCount && block * 4 === index.byteLength;
}

function validatePhoneBlocklistPayload(payload, expectedCount, blockSize) {
  let cursor = 0;
  let count = 0;
  let previous = "";
  let globallyPrevious = "";
  while (cursor < payload.byteLength) {
    if (cursor + 2 > payload.byteLength) return false;
    const prefixLength = payload[cursor];
    const suffixLength = payload[cursor + 1];
    cursor += 2;
    if (count % blockSize === 0) previous = "";
    if ((count % blockSize === 0 && prefixLength !== 0)
      || prefixLength > previous.length
      || cursor + suffixLength > payload.byteLength) return false;
    const domain = previous.slice(0, prefixLength) + payload.subarray(cursor, cursor + suffixLength).toString("ascii");
    if (!/^[a-z0-9.-]+$/u.test(domain) || (globallyPrevious && globallyPrevious >= domain)) return false;
    cursor += suffixLength;
    count += 1;
    previous = domain;
    globallyPrevious = domain;
    if (count > expectedCount) return false;
  }
  return cursor === payload.byteLength && count === expectedCount;
}

export async function phoneBlocklistReadiness(explicitPath = "") {
  const path = explicitPath ? resolve(explicitPath) : await currentBlocklistPath();
  if (!path) {
    return {
      ready: false,
      path: "",
      domainCount: 0,
      snapshotHash: "",
      payloadSha256: "",
      artifactSha256: "",
      bytes: 0,
      generatedAt: "",
      source: null,
      error: "no current adult-blocklist.sdi artifact exists"
    };
  }
  try {
    return inspectPhoneBlocklistBytes(await readFile(path), path);
  } catch (error) {
    return {
      ready: false,
      path,
      domainCount: 0,
      snapshotHash: "",
      payloadSha256: "",
      artifactSha256: "",
      bytes: 0,
      generatedAt: "",
      source: null,
      error: `artifact could not be read: ${error?.message || error}`
    };
  }
}

function urlFilterDirectory() {
  const dataDirectory = process.env.VIGIL_DATA_DIR || join(ROOT, "data");
  return resolve(process.env.VIGIL_IOS_URL_FILTER_DIR || join(dataDirectory, "ios-url-filter"));
}

export async function iosUrlFilterReadiness(blocklist, explicitDirectory = "") {
  const directory = resolve(explicitDirectory || urlFilterDirectory());
  const failed = (error) => ({ ready: false, directory, error, service: null, prefilter: null });
  try {
    if (!blocklist?.ready) return failed("the exact phone blocklist is not ready");
    const prefilterBytes = await readFile(join(directory, URL_FILTER_PREFILTER_RESOURCE));
    if (prefilterBytes.byteLength < URL_FILTER_HEADER_BYTES
      || !prefilterBytes.subarray(0, URL_FILTER_MAGIC.byteLength).equals(URL_FILTER_MAGIC)) {
      return failed("the Bloom prefilter has an invalid format signature");
    }
    const metadataLength = prefilterBytes.readUInt32LE(URL_FILTER_MAGIC.byteLength);
    const bitsetOffset = URL_FILTER_HEADER_BYTES + metadataLength;
    if (metadataLength < 1 || bitsetOffset > prefilterBytes.byteLength) return failed("the Bloom prefilter metadata is truncated");
    const metadata = JSON.parse(prefilterBytes.subarray(URL_FILTER_HEADER_BYTES, bitsetOffset).toString("utf8"));
    const bitset = prefilterBytes.subarray(bitsetOffset);
    if (metadata?.formatVersion !== 1
      || metadata?.encoding !== "apple-neurlfilter-prefilter-bloom-v1"
      || metadata?.snapshotHash !== blocklist.snapshotHash
      || metadata?.exactIndexPayloadSha256 !== blocklist.payloadSha256
      || metadata?.exactDomainCount !== blocklist.domainCount
      || metadata?.bitsetBytes !== bitset.byteLength
      || metadata?.bitsetSha256 !== sha256(bitset)) {
      return failed("the Bloom prefilter is invalid or does not match the exact phone blocklist");
    }
    const service = JSON.parse(await readFile(join(directory, URL_FILTER_SERVICE_RESOURCE), "utf8"));
    const urls = [service?.pirServerURL, service?.privacyPassIssuerURL, service?.deploymentManifestURL]
      .map((value) => new URL(String(value || "")));
    const serviceValid = service?.schemaVersion === 1
      && urls.every((url) => url.protocol === "https:" && url.hostname && !url.username && !url.password && !url.search && !url.hash)
      && typeof service?.authenticationToken === "string" && service.authenticationToken.trim().length >= 16
      && service?.hostBundleIdentifier === URL_FILTER_APP.bundleId
      && service?.controlProviderBundleIdentifier === URL_FILTER_APP.controlProviderBundleId
      && service?.usecaseName === `${URL_FILTER_APP.bundleId}.url.filtering`
      && Number.isSafeInteger(service?.prefilterFetchIntervalSeconds)
      && service.prefilterFetchIntervalSeconds >= 45 * 60
      && service?.prefilterTag === metadata.tag
      && service?.pirDatabaseRevision === metadata.pirDatabaseRevision
      && service?.exactIndexSnapshotHash === metadata.snapshotHash
      && /^[a-f0-9]{64}$/u.test(String(service?.pirDatabaseSha256 || ""));
    if (!serviceValid) return failed("service.json is invalid or does not match the generated Bloom/PIR revision");
    const pirDatabase = await readFile(join(directory, "pir", "input.txtpb"));
    if (sha256(pirDatabase) !== service.pirDatabaseSha256) {
      return failed("the local PIR database does not match service.json");
    }
    const processed = JSON.parse(await readFile(join(directory, "pir", "processed-manifest.json"), "utf8"));
    const sourceManifest = JSON.parse(await readFile(join(directory, "manifest.json"), "utf8"));
    if (processed?.schemaVersion !== 1
      || processed?.exactIndexSnapshotHash !== metadata.snapshotHash
      || processed?.pirDatabaseRevision !== metadata.pirDatabaseRevision
      || processed?.pirDatabaseSha256 !== service.pirDatabaseSha256
      || processed?.shardCount !== sourceManifest?.shardCount
      || !Array.isArray(processed?.shards)
      || processed.shards.length !== processed.shardCount) {
      return failed("the processed PIR shard manifest is missing, stale, or mismatched");
    }
    for (const [index, shard] of processed.shards.entries()) {
      if (shard?.id !== index) return failed("the processed PIR shard manifest is not contiguous");
      for (const key of ["database", "parameters"]) {
        const entry = shard?.[key];
        if (!entry || typeof entry.file !== "string" || !/^[A-Za-z0-9._-]+$/u.test(entry.file)) {
          return failed("the processed PIR shard manifest contains an invalid filename");
        }
        const bytes = await readFile(join(directory, "pir", entry.file));
        if (entry.bytes !== bytes.byteLength || entry.sha256 !== sha256(bytes)) {
          return failed(`processed PIR shard ${entry.file} failed its integrity check`);
        }
      }
    }
    const deploymentManifest = JSON.parse(await readFile(join(directory, "pir", "deployment-manifest.json"), "utf8"));
    if (deploymentManifest?.schemaVersion !== 1
      || deploymentManifest?.exactIndexSnapshotHash !== metadata.snapshotHash
      || deploymentManifest?.prefilterTag !== metadata.tag
      || deploymentManifest?.pirDatabaseRevision !== metadata.pirDatabaseRevision
      || deploymentManifest?.pirDatabaseSha256 !== service.pirDatabaseSha256
      || deploymentManifest?.shardCount !== processed.shardCount
      || !Array.isArray(deploymentManifest?.shards)
      || JSON.stringify(deploymentManifest.shards) !== JSON.stringify(processed.shards)) {
      return failed("the public deployment manifest is stale or does not match the processed PIR shards");
    }
    return {
      ready: true,
      directory,
      error: "",
      service,
      deploymentManifest,
      prefilter: {
        path: join(directory, URL_FILTER_PREFILTER_RESOURCE),
        sha256: sha256(prefilterBytes),
        bytes: prefilterBytes.byteLength,
        tag: metadata.tag,
        pirDatabaseRevision: metadata.pirDatabaseRevision,
        pirDatabaseSha256: service.pirDatabaseSha256,
        domainCount: metadata.exactDomainCount
      }
    };
  } catch (error) {
    return failed(error?.message || String(error));
  }
}

async function requireReadyIosUrlFilter(blocklist, purpose) {
  const readiness = await iosUrlFilterReadiness(blocklist);
  if (!readiness.ready) {
    throw new Error(`Cannot ${purpose}: the required fail-closed iOS URL Filter is not deployable (${readiness.error}). Run npm run ios:url-filter:prepare with the production PIR and Privacy Pass HTTPS endpoints.`);
  }
  let published;
  try {
    const response = await fetch(readiness.service.deploymentManifestURL, {
      cache: "no-store",
      signal: AbortSignal.timeout(10_000)
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    published = await response.json();
  } catch (error) {
    throw new Error(`Cannot ${purpose}: the published URL Filter deployment manifest is unreachable (${error?.message || error}).`, { cause: error });
  }
  if (JSON.stringify(published) !== JSON.stringify(readiness.deploymentManifest)) {
    throw new Error(`Cannot ${purpose}: the published URL Filter deployment manifest does not match the exact local prefilter and processed PIR shards.`);
  }
  return readiness;
}

export function blocklistReadinessProblems(readiness, serverState = null) {
  const problems = [];
  if (!readiness?.ready) {
    problems.push(`The phone adult blocklist is unavailable: ${readiness?.error || "unknown artifact error"}.`);
    return problems;
  }
  const state = serverState?.state;
  const enabled = state?.settings?.adultBlocklistEnabled !== false;
  const live = state?.adultBlocklist;
  if (state && enabled) {
    const activeDomainCount = Number(live?.activeDomainCount || 0);
    const liveHash = String(live?.hash || "").toLowerCase();
    if (activeDomainCount < 1 || !/^[a-f0-9]{64}$/u.test(liveHash)) {
      problems.push("The live adult blocklist is enabled but has zero verified active domains.");
    } else {
      if (activeDomainCount !== readiness.domainCount) {
        problems.push(`The phone artifact contains ${readiness.domainCount} domains, but live state reports ${activeDomainCount} active domains.`);
      }
      if (liveHash !== readiness.snapshotHash) {
        problems.push("The phone adult blocklist artifact does not match the current live snapshot hash.");
      }
      const configuredSourceId = String(state?.settings?.adultBlocklistSourceId || DEFAULT_ADULT_BLOCKLIST_SOURCE_ID);
      const liveSourceId = String(live?.source?.id || "");
      const artifactSourceId = String(readiness?.source?.id || "");
      const sourceFields = ["id", "label", "url", "homepage", "license"];
      const artifactMatchesLiveSource = sourceFields.every((field) => (
        String(readiness?.source?.[field] || "") === String(live?.source?.[field] || "")
      ));
      if (liveSourceId !== configuredSourceId || artifactSourceId !== configuredSourceId || !artifactMatchesLiveSource) {
        problems.push(`The phone adult blocklist source does not match the configured source (${configuredSourceId}).`);
      }
    }
  }
  return problems;
}

export function deployedBlocklistProblems(receipt, readiness, requiredBundleIds = [URL_FILTER_APP.bundleId]) {
  if (!readiness?.ready) return [];
  if (!receipt) return ["No deployment receipt proves that the installed phone apps contain the verified adult blocklist."];
  const deployed = receipt.blocklist;
  if (!deployed?.artifactSha256 || !deployed?.snapshotHash || !Number.isInteger(deployed?.domainCount)) {
    return ["The deployment receipt predates bundled adult-blocklist verification; rebuild and redeploy the phone apps."];
  }
  const problems = [];
  if (deployed.artifactSha256 !== readiness.artifactSha256
    || deployed.snapshotHash !== readiness.snapshotHash
    || deployed.domainCount !== readiness.domainCount) {
    problems.push("The adult blocklist verified in the last phone deployment does not match the current artifact.");
  }
  const receipts = Array.isArray(receipt.apps) ? receipt.apps : [];
  const unverifiedApps = requiredBundleIds.filter((bundleId) => {
    const app = receipts.find((item) => item?.bundleId === bundleId);
    return app?.blocklistArtifactSha256 !== deployed.artifactSha256
      || app?.blocklistDomainCount !== deployed.domainCount;
  });
  if (unverifiedApps.length) {
    problems.push(`The deployment receipt does not prove the bundled blocklist for: ${unverifiedApps.join(", ")}.`);
  }
  return problems;
}

function deployedExplicitContentPolicyProblems(receipt, expected, requiredBundleIds = DEFAULT_SOCIAL_APPS.map((app) => app.bundleId)) {
  if (!receipt) return ["No deployment receipt proves that the installed phone apps contain the generated explicit-content policy."];
  if (receipt.explicitContentPolicy?.sha256 !== expected.sha256) {
    return ["The deployment receipt does not match the current generated explicit-content policy."];
  }
  const receipts = Array.isArray(receipt.apps) ? receipt.apps : [];
  const unverifiedApps = requiredBundleIds.filter((bundleId) => {
    const app = receipts.find((item) => item?.bundleId === bundleId);
    return app?.explicitContentPolicySha256 !== expected.sha256;
  });
  return unverifiedApps.length
    ? [`The deployment receipt does not prove the bundled explicit-content policy for: ${unverifiedApps.join(", ")}.`]
    : [];
}

function deployedYouTubeParityScriptProblems(receipt, expected) {
  const apps = Array.isArray(receipt?.apps) ? receipt.apps : [];
  const youtube = apps.find((app) => app?.bundleId === (receipt?.socialContainer
    ? "tech.caseline.vigil.instagram" : "tech.caseline.vigil.youtube"));
  return youtube?.youtubeParityScriptSha256 === expected.sha256
    ? []
    : ["The deployment receipt does not prove the current app-root YouTube Shorts/player-controls script."];
}

async function requireReadyPhoneBlocklist(purpose) {
  const readiness = await phoneBlocklistReadiness();
  if (!readiness.ready) {
    throw new Error(`Cannot ${purpose}: ${readiness.error}. Refresh the adult blocklist first.`);
  }
  const statePath = join(dirname(readiness.path), "state.json");
  let serverState;
  try {
    serverState = { state: JSON.parse(await readFile(statePath, "utf8")) };
  } catch (error) {
    throw new Error(`Cannot ${purpose}: ${statePath} could not be read to verify the artifact against current state (${error?.message || error}).`, { cause: error });
  }
  const problems = blocklistReadinessProblems(readiness, serverState);
  if (problems.length) throw new Error(`Cannot ${purpose}: ${problems.join(" ")}`);
  return readiness;
}

async function readReleaseManifest() {
  const release = JSON.parse(await readFile(RELEASE_PATH, "utf8"));
  const commonValid = /^\d+\.\d+\.\d+$/.test(release.version)
    && Number.isInteger(release.build)
    && release.build >= 1
    && Number.isFinite(Date.parse(String(release.releasedAt || "")));
  const fingerprintsValid = [2, 3].includes(release.schemaVersion)
    && release.sourceFingerprints
    && typeof release.sourceFingerprints === "object"
    && [...PHONE_EDITIONS].every((edition) => {
      const value = release.sourceFingerprints[edition];
      return value === "" || /^[a-f0-9]{64}$/u.test(String(value || ""));
    });
  const appsValid = release.schemaVersion !== 3 || REQUIRED_SOCIAL_APPS.every(({ id }) => {
    const app = release.apps?.[id];
    return /^\d+\.\d+\.\d+$/.test(String(app?.version || ""))
      && Number.isInteger(app?.build)
      && app.build >= 1
      && Number.isFinite(Date.parse(String(app?.releasedAt || "")))
      && /^[a-f0-9]{64}$/u.test(String(app?.sourceFingerprint || ""));
  });
  const legacyValid = release.schemaVersion === 1 && /^[a-f0-9]{64}$/u.test(String(release.sourceFingerprint || ""));
  if (!commonValid || (!legacyValid && !fingerprintsValid) || !appsValid) {
    throw new Error(`Invalid phone release manifest: ${RELEASE_PATH}`);
  }
  return release;
}

async function readRelease(edition = "personal") {
  const manifest = await readReleaseManifest();
  const sourceFingerprint = manifest.schemaVersion >= 2
    ? String(manifest.sourceFingerprints[edition] || "")
    : String(manifest.sourceFingerprint || "");
  const apps = Object.fromEntries(REQUIRED_SOCIAL_APPS.map(({ id }) => {
    const app = manifest.schemaVersion === 3 ? manifest.apps[id] : manifest;
    return [id, { ...app, sourceFingerprint: manifest.schemaVersion === 3 ? app.sourceFingerprint : sourceFingerprint }];
  }));
  return { ...manifest, edition, sourceFingerprint, apps };
}

async function bumpRelease(level = "patch", force = false, edition = "personal") {
  const manifest = await readReleaseManifest();
  const release = await readRelease(edition);
  const [fingerprint, ...appFingerprints] = await Promise.all([
    implementationFingerprint(edition),
    ...REQUIRED_SOCIAL_APPS.map((app) => socialAppImplementationFingerprint(app.id))
  ]);
  const systemChanged = force || release.sourceFingerprint !== fingerprint.hash;
  const sourceFingerprints = manifest.schemaVersion >= 2
    ? { ...manifest.sourceFingerprints }
    : { personal: "", enhanced: String(manifest.sourceFingerprint || "") };
  sourceFingerprints[edition] = fingerprint.hash;
  const releasedAt = new Date().toISOString();
  const apps = {};
  const changedAppIds = [];
  for (const [index, social] of REQUIRED_SOCIAL_APPS.entries()) {
    const current = release.apps[social.id];
    const appChanged = force || (manifest.schemaVersion === 3
      && current.sourceFingerprint !== appFingerprints[index].hash);
    if (appChanged) changedAppIds.push(social.id);
    apps[social.id] = {
      version: appChanged ? incrementVersion(current.version, level) : current.version,
      build: appChanged ? current.build + 1 : current.build,
      sourceFingerprint: appFingerprints[index].hash,
      releasedAt: appChanged ? releasedAt : current.releasedAt
    };
  }
  if (!systemChanged && changedAppIds.length === 0 && manifest.schemaVersion === 3) return release;
  const next = {
    schemaVersion: 3,
    version: systemChanged ? incrementVersion(release.version, level) : release.version,
    build: systemChanged ? release.build + 1 : release.build,
    sourceFingerprints,
    releasedAt: systemChanged ? releasedAt : release.releasedAt,
    apps
  };
  await atomicJsonWrite(RELEASE_PATH, next);
  return {
    ...next,
    edition,
    sourceFingerprint: fingerprint.hash,
    changedAppIds,
    apps: Object.fromEntries(REQUIRED_SOCIAL_APPS.map(({ id }) => [
      id,
      apps[id]
    ]))
  };
}

export function incrementVersion(version, level) {
  const parts = version.split(".").map(Number);
  if (level === "major") return `${parts[0] + 1}.0.0`;
  if (level === "minor") return `${parts[0]}.${parts[1] + 1}.0`;
  return `${parts[0]}.${parts[1]}.${parts[2] + 1}`;
}

export function isLegacyPhoneBundleIdentifier(bundleIdentifier) {
  const value = String(bundleIdentifier || "");
  return value.startsWith(LEGACY_BUNDLE_PREFIX) || OBSOLETE_VIGIL_PHONE_BUNDLE_IDS.has(value);
}

export function policyFreshnessProblems({ installedProfileName = "", receiptFingerprint = "", livePolicyFingerprint = "" } = {}) {
  const live = String(livePolicyFingerprint || "");
  if (!live) return [];
  const problems = [];
  const receipt = String(receiptFingerprint || "");
  if (receipt && receipt !== live) {
    problems.push("The last deployment receipt does not match the currently generated live policy.");
  }
  if (installedProfileName && !String(installedProfileName).includes(live.slice(0, 12))) {
    problems.push("The installed policy profile does not match the currently generated live policy.");
  }
  return problems;
}

export function preservedPolicyReceipt(receipt) {
  return {
    policyFingerprint: typeof receipt?.policyFingerprint === "string" ? receipt.policyFingerprint : "",
    policyArtifactHash: typeof receipt?.policyArtifactHash === "string" ? receipt.policyArtifactHash : ""
  };
}

export function receiptPhoneEdition(receipt) {
  if (PHONE_EDITIONS.has(receipt?.edition)) return receipt.edition;
  const apps = Array.isArray(receipt?.apps) ? receipt.apps : [];
  const hasUrlFilterApp = apps.some((app) => app?.bundleId === URL_FILTER_APP.bundleId);
  const hasVerifiedUrlFilter = receipt?.liveUrlFilterAudit?.status === "running"
    && receipt?.liveUrlFilterAudit?.enabled === true
    && receipt?.liveUrlFilterAudit?.failClosed === true;
  return hasUrlFilterApp || hasVerifiedUrlFilter ? "enhanced" : "personal";
}

export function signingExpirationNeedsRenewal(
  expiresAt,
  now = Date.now(),
  renewalWindowMilliseconds = PERSONAL_TEAM_RENEWAL_WINDOW_MS
) {
  const expiration = expiresAt instanceof Date
    ? expiresAt.getTime()
    : typeof expiresAt === "number" ? expiresAt : Date.parse(String(expiresAt || ""));
  const current = now instanceof Date
    ? now.getTime()
    : typeof now === "number" ? now : Date.parse(String(now || ""));
  return !Number.isFinite(expiration)
    || !Number.isFinite(current)
    || expiration <= current + renewalWindowMilliseconds;
}

export function socialAppsNeedingUpdate(release, installedApps = [], receipt = null, selectedAppIds = null, now = Date.now()) {
  const receiptApps = Array.isArray(receipt?.apps) ? receipt.apps : [];
  const selected = selectedAppIds ? new Set(selectedAppIds) : null;
  return REQUIRED_SOCIAL_APPS.filter((app) => selected ? selected.has(app.id) : app.id === "instagram").filter((app) => {
    const installed = installedApps.find((candidate) => candidate.bundleIdentifier === app.bundleId);
    const deployed = receiptApps.find((candidate) => candidate?.bundleId === app.bundleId);
    const expected = release.apps[app.id];
    return !installed
      || installed.version !== expected.version
      || String(installed.bundleVersion || "") !== String(expected.build)
      || deployed?.version !== expected.version
      || String(deployed?.build || "") !== String(expected.build)
      || deployed?.sourceFingerprint !== expected.sourceFingerprint
      || signingExpirationNeedsRenewal(deployed?.signingProfile?.expiresAt, now);
  }).map((app) => app.id);
}

function signingVariantForCapabilities(capabilities, fallback = "unknown") {
  const socialCapabilities = DEFAULT_SOCIAL_APPS
    .map((app) => capabilities?.[app.id])
    .filter(Boolean);
  if (socialCapabilities.length !== DEFAULT_SOCIAL_APPS.length) return fallback;
  const capableApps = socialCapabilities.filter((value) => value.sensitiveContentAnalysis).length;
  if (capableApps === socialCapabilities.length) return "full-capabilities";
  if (capableApps === 0 && socialCapabilities.every(value => ["development", "production"].includes(value.pushEnvironment))) return "push-capable-conservative";
  if (capableApps === 0) return "personal-team-conservative";
  return "mixed-capabilities";
}

async function phoneStatus(selectedOptions, device, toolEnvironment, edition, pendingReceipt = null) {
  const [release, fingerprint, blocklist, explicitContentPolicy, youtubeParityScript] = await Promise.all([
    readRelease(edition),
    implementationFingerprint(edition),
    phoneBlocklistReadiness(),
    expectedExplicitContentPolicy(),
    expectedYouTubeParityScript()
  ]);
  const urlFilter = await iosUrlFilterReadiness(blocklist);
  const [appsResult, profileVerification, serverState] = await Promise.all([
    devicectlJson(["device", "info", "apps", "--device", device.identifier], toolEnvironment),
    configurationProfileStatus(device.identifier, toolEnvironment),
    fetchServerState(selectedOptions.server)
  ]);
  const currentPolicy = await currentPolicyFingerprint(selectedOptions.server, serverState, {
    allowCurrentRuntime: release.sourceFingerprint === fingerprint.hash,
    urlFilterService: urlFilter.ready ? urlFilter.service : null
  });
  const livePolicyFingerprint = currentPolicy.fingerprint;
  const apps = appsResult.result?.apps || [];
  const profiles = profileVerification.profiles;
  const selectedAppIds = selectedOptions.app ? new Set([selectedOptions.app]) : null;
  const requiredApps = appsForEdition(edition)
    .filter((required) => selectedAppIds ? !SOCIAL_APP_IDS.has(required.id) || selectedAppIds.has(required.id) : required.id !== "linkedin")
    .map((required) => {
      const installed = apps.find((app) => app.bundleIdentifier === required.bundleId);
      const expectedRelease = release.apps[required.id] || release;
      return {
        ...required,
        release: expectedRelease,
        installed: installed ? { version: installed.version || "", build: installed.bundleVersion || "" } : null
      };
    });
  const obsoleteApps = apps.filter((app) => isLegacyPhoneBundleIdentifier(app.bundleIdentifier));
  const lockProfile = profiles.find((profile) => profile.identifier === PROFILE_IDENTIFIER);
  const obsoleteLauncherProfile = profiles.find((profile) => profile.identifier === LAUNCHER_PROFILE_IDENTIFIER);
  const obsoleteYouTubeWebClipProfile = profiles.find((profile) => profile.identifier === YOUTUBE_WEB_CLIP_PROFILE_IDENTIFIER);
  const receipt = pendingReceipt ?? await readReceipt(device.udid || device.identifier);
  const deployedEdition = receiptPhoneEdition(receipt);
  const problems = [];
  if (release.sourceFingerprint !== fingerprint.hash) problems.push("Phone-facing sources changed after the current release; bump and deploy a new phone release.");
  for (const app of requiredApps) {
    if (!app.installed) problems.push(`${app.name} is not installed.`);
    else if (app.installed.version !== app.release.version || String(app.installed.build) !== String(app.release.build)) {
      problems.push(`${app.name} is ${app.installed.version} (${app.installed.build}), expected ${app.release.version} (${app.release.build}).`);
    }
    if (SOCIAL_APP_IDS.has(app.id)) {
      const deployed = (receipt?.apps || []).find((item) => item?.bundleId === app.bundleId);
      if (deployed?.version !== app.release.version
        || String(deployed?.build || "") !== String(app.release.build)
        || deployed?.sourceFingerprint !== app.release.sourceFingerprint) {
        problems.push(`${app.name} does not have a current source-verified deployment receipt.`);
      }
      const expiration = Date.parse(String(deployed?.signingProfile?.expiresAt || ""));
      if (!Number.isFinite(expiration)) {
        problems.push(`${app.name} does not have a verified signing-expiration receipt.`);
      } else if (expiration <= Date.now()) {
        problems.push(`${app.name}'s installed signing profile expired at ${new Date(expiration).toISOString()}.`);
      } else if (signingExpirationNeedsRenewal(expiration)) {
        problems.push(`${app.name}'s installed signing profile expires at ${new Date(expiration).toISOString()} and must be renewed now.`);
      }
      if (!deployed?.launchVerifiedAt) {
        problems.push(`${app.name} does not have a successful post-install launch receipt.`);
      }
    }
  }
  if (obsoleteApps.length) problems.push(`${OBSOLETE_APPS_PROBLEM_PREFIX} ${obsoleteApps.map((app) => app.bundleIdentifier).join(", ")}.`);
  const iosEnabled = Boolean(serverState?.state?.deviceControls?.ios?.enabled);
  if (!profileVerification.available) {
    problems.push(`Configuration-profile verification is unavailable: ${profileVerification.detail}`);
  } else {
    if (iosEnabled && !lockProfile) problems.push("The live Vigil iPhone policy is enabled locally but no Vigil lock profile is installed.");
    if (lockProfile && lockProfile.removalDisallowed !== true) problems.push("The installed Vigil lock profile allows removal.");
    if (obsoleteLauncherProfile) problems.push(OBSOLETE_LAUNCHER_PROFILE_PROBLEM);
    if (obsoleteYouTubeWebClipProfile) problems.push(OBSOLETE_YOUTUBE_WEB_CLIP_PROFILE_PROBLEM);
  }
  if (!serverState) problems.push(`The Vigil server at ${selectedOptions.server} is unavailable, so live policy freshness cannot be checked.`);
  else if (!livePolicyFingerprint) problems.push("The currently generated live policy could not be resolved for a freshness check.");
  if (receipt && receipt.release?.sourceFingerprint !== release.sourceFingerprint) problems.push("The last device receipt belongs to a different implementation fingerprint.");
  if (receipt && deployedEdition !== edition) {
    problems.push(`The phone receipt is for the ${editionLabel(deployedEdition)} edition, but status selected ${editionLabel(edition)}.`);
  }
  if (receipt?.policyFingerprint && lockProfile && !profileName(lockProfile).includes(receipt.policyFingerprint.slice(0, 12))) {
    problems.push("The installed policy profile name does not match the last deployment receipt.");
  }
  if (receipt?.policyInstallation && lockProfile && !matchesPolicyInstallation(lockProfile, receipt.policyInstallation)) {
    problems.push("The locked profile does not match the installation name, UUID and payload inventory in the deployment receipt.");
  }
  problems.push(...policyFreshnessProblems({
    installedProfileName: lockProfile ? profileName(lockProfile) : "",
    receiptFingerprint: receipt?.policyFingerprint,
    livePolicyFingerprint
  }));
  problems.push(...blocklistReadinessProblems(blocklist, serverState));
  const requiredSocialBundleIds = requiredApps
    .filter((app) => SOCIAL_APP_IDS.has(app.id))
    .map((app) => app.bundleId);
  problems.push(...deployedExplicitContentPolicyProblems(receipt, explicitContentPolicy, requiredSocialBundleIds));
  if (!selectedOptions.app || ["youtube", "instagram"].includes(selectedOptions.app)) {
    problems.push(...deployedYouTubeParityScriptProblems(receipt, youtubeParityScript));
  }
  if (edition === "enhanced") {
    problems.push(...deployedBlocklistProblems(receipt, blocklist, [URL_FILTER_APP.bundleId]));
    if (!urlFilter.ready) problems.push(`The fail-closed iOS URL Filter is not deployable: ${urlFilter.error}.`);
    else if (receipt?.urlFilter?.prefilterSha256 !== urlFilter.prefilter.sha256
      || receipt?.urlFilter?.pirDatabaseSha256 !== urlFilter.prefilter.pirDatabaseSha256
      || receipt?.urlFilter?.prefilterTag !== urlFilter.prefilter.tag) {
      problems.push("The deployment receipt does not prove the current paired URL Filter prefilter and PIR database revision.");
    }
    if (receipt && (receipt?.liveUrlFilterAudit?.status !== "running"
      || receipt?.liveUrlFilterAudit?.enabled !== true
      || receipt?.liveUrlFilterAudit?.failClosed !== true)) {
      problems.push("The deployment receipt does not prove that iOS reached a running fail-closed URL Filter state.");
    }
  }
  return { app: selectedOptions.app || "", edition, release, fingerprint, blocklist, explicitContentPolicy, youtubeParityScript, urlFilter, device, requiredApps, obsoleteApps, profiles, profileVerification, lockProfile, obsoleteLauncherProfile, obsoleteYouTubeWebClipProfile, receipt, serverState, livePolicyFingerprint, policyGenerationSource: currentPolicy.source, problems };
}

function printStatus(report) {
  const scope = report.app ? ` ${REQUIRED_SOCIAL_APPS.find((app) => app.id === report.app)?.name || report.app}` : "";
  console.log(`Vigil ${editionLabel(report.edition)}${scope} phone ${report.release.version} (${report.release.build})`);
  console.log(`Implementation: ${report.release.sourceFingerprint === report.fingerprint.hash ? "released" : "CHANGED — release bump required"}`);
  console.log(`Device: ${report.device.name} • ${report.device.model} • iOS ${report.device.osVersion} • ${report.device.connection} and paired`);
  console.log("Apps:");
  for (const app of report.requiredApps) {
    const deployed = (report.receipt?.apps || []).find((item) => item?.bundleId === app.bundleId);
    const signingExpiration = deployed?.signingProfile?.expiresAt
      ? ` • signing expires ${deployed.signingProfile.expiresAt}`
      : SOCIAL_APP_IDS.has(app.id) ? " • signing expiration unverified" : "";
    const launch = SOCIAL_APP_IDS.has(app.id)
      ? ` • launch ${deployed?.launchVerifiedAt ? `verified ${deployed.launchVerifiedAt}` : "unverified"}`
      : "";
    console.log(`- ${app.name}: ${app.installed ? `${app.installed.version} (${app.installed.build})` : "missing"} • expected ${app.release.version} (${app.release.build})${signingExpiration}${launch}`);
  }
  console.log("Profiles:");
  if (report.profileVerification.available) {
    console.log(`- Live policy: ${report.lockProfile ? profileName(report.lockProfile) : "missing"}`);
    console.log(`- Retired social launchers: ${report.obsoleteLauncherProfile ? "installed — remove with --replace-legacy" : "absent"}`);
    console.log(`- Retired YouTube Web Clip: ${report.obsoleteYouTubeWebClipProfile ? "installed — remove with --replace-legacy" : "absent"}`);
  } else {
    console.log(`- Verification unavailable: ${report.profileVerification.detail}`);
  }
  if (report.receipt?.policyFingerprint) console.log(`Last deployed policy: ${report.receipt.policyFingerprint.slice(0, 12)}`);
  if (report.livePolicyFingerprint) console.log(`Current live policy: ${report.livePolicyFingerprint.slice(0, 12)} • ${report.policyGenerationSource}`);
  printBlocklistReadiness(report.blocklist);
  console.log(report.edition === "enhanced"
    ? `Enhanced system URL Filter: ${report.urlFilter.ready ? `${report.urlFilter.prefilter.domainCount.toLocaleString("en-US")} domains • ${report.urlFilter.prefilter.tag}` : `NOT READY • ${report.urlFilter.error}`}`
    : "Enhanced system URL Filter: optional paid capability • not required by Personal edition");
  console.log(`Bundled explicit-content policy: ${report.explicitContentPolicy.sha256.slice(0, 12)} • ${report.explicitContentPolicy.bytes.toLocaleString("en-US")} bytes`);
  console.log(`Bundled YouTube parity script: ${report.youtubeParityScript.sha256.slice(0, 12)} • ${report.youtubeParityScript.bytes.toLocaleString("en-US")} bytes`);
  const signing = signingCapabilitySummary(report.receipt?.signingVariant);
  console.log(`Last deployed signing: ${signing.variant} • ${signing.mediaCapability}`);
  console.log(`Native notification signing: ${report.receipt?.notificationPushEnvironment || "off (free path)"}`);
  console.log(`Live policy source: ${report.serverState ? (report.serverState.state?.deviceControls?.ios?.enabled ? "enabled" : "disabled") : "server unavailable"}`);
  if (!report.problems.length) console.log("Status: current");
  else {
    console.log("Status: attention required");
    for (const problem of report.problems) console.log(`- ${problem}`);
  }
}

async function updatePhone(selectedOptions) {
  // Unattended renewal may only reinstall the exact previously verified
  // sources. Only an explicitly requested update follows concurrent edits.
  if (selectedOptions.verifiedSourceFingerprint) return updatePhoneTransaction(selectedOptions);
  return withStablePhoneSources(() => updatePhoneTransaction(selectedOptions), () => {
    console.log("Phone sources changed during the update; retrying with the incremental build cache.");
    phoneProgress("sources", "Source changed — retrying the verified update");
  });
}

function phoneSourcesChanged() {
  const error = new Error("Phone sources changed during the update. Wait for edits to finish, then rerun the same command.");
  error.code = "VIGIL_PHONE_SOURCES_CHANGED";
  return error;
}

async function updatePhoneTransaction(selectedOptions) {
  phoneProgress("connect", "Check iPhone and installed policy");
  const edition = selectedOptions.edition;
  if (selectedOptions.noPolicy) {
    throw new Error("Vigil requires the verified app-and-policy transaction; --no-policy cannot preserve service restrictions.");
  }
  if (selectedOptions.noPolicy && edition === "enhanced") {
    throw new Error("--no-policy is incompatible with the Enhanced edition's fail-closed iOS URL Filter; the app and its exact managed configuration must be deployed together.");
  }
  const { device, developerDir, toolEnvironment } = await preparePhoneToolchain(selectedOptions.device);
  const serverState = await downloadServerState(selectedOptions.server, AbortSignal.timeout(5000));
  if (serverState.state.deviceControls?.ios?.enabled !== true) {
    throw new Error("Vigil's live iPhone policy is unavailable or disabled.");
  }
  // Renewals must reproduce the signed inputs. Enhanced has a separately
  // prepared paired URL-filter database that cannot be regenerated here.
  if (edition === "personal" && !selectedOptions.verifiedSourceFingerprint) {
    phoneProgress("blocklist", "Check adult blocklist feeds");
    const report = await extendAdultBlocklist(selectedOptions.server);
    console.log(report.message);
    phoneProgress("runtime", "Prepare policy tools", report.message);
  } else {
    phoneProgress("runtime", "Prepare policy tools");
  }
  await buildRuntime();
  const blocklist = await requireReadyPhoneBlocklist("update the phone");
  const urlFilter = edition === "enhanced"
    ? await requireReadyIosUrlFilter(blocklist, "update the Enhanced phone edition")
    : await iosUrlFilterReadiness(blocklist);
  let release = await readRelease(edition);
  const fingerprint = await implementationFingerprint(edition);
  if (selectedOptions.verifiedSourceFingerprint && selectedOptions.verifiedSourceFingerprint !== fingerprint.hash) {
    throw new Error("Automatic renewal sources changed. Run vigil update phone to verify changed sources first.");
  }
  if (selectedOptions.force || release.sourceFingerprint !== fingerprint.hash) {
    release = await bumpRelease("patch", selectedOptions.force, edition);
    console.log(`${editionLabel(edition)} phone inputs changed; created release ${release.version} (${release.build}).`);
  }
  const deviceReceiptId = device.udid || device.identifier;
  const previousReceipt = await readReceipt(deviceReceiptId);
  const pushNotifications = selectedOptions.pushNotifications ?? previousReceipt?.notificationPushEnvironment ?? "off";
  const { force, replaceLegacy, verifyServices } = selectedOptions;
  const priorSigning = renewalDecision(previousReceipt, previousReceipt?.release?.sourceFingerprint);
  const refreshPolicy = selectedOptions.refreshPolicy || (priorSigning.status === "due"
    && Date.parse(priorSigning.expiresAt) <= Date.now());
  validatePushEnvironment(pushNotifications);
  const [installedBeforeUpdate, profileBeforeUpdate] = await Promise.all([
    devicectlJson(["device", "info", "apps", "--device", device.identifier], toolEnvironment),
    configurationProfileStatus(device.identifier, toolEnvironment)
  ]);
  const installedApps = installedBeforeUpdate.result?.apps || [];
  const selectedSocialAppIds = selectedOptions.app ? [selectedOptions.app] : null;
  const targetedSocialApps = REQUIRED_SOCIAL_APPS
    .filter((app) => selectedSocialAppIds ? selectedSocialAppIds.includes(app.id) : app.id === "instagram");
  const socialAppIdSet = new Set(socialAppsNeedingUpdate(
    release,
    installedApps,
    previousReceipt,
    selectedSocialAppIds
  ));
  const launchVerifications = new Map();
  if (pushNotifications !== (previousReceipt?.notificationPushEnvironment ?? "off")) socialAppIdSet.add("instagram");
  for (const social of targetedSocialApps) {
    const installed = installedApps.find((app) => app.bundleIdentifier === social.bundleId);
    if (!installed || socialAppIdSet.has(social.id)) continue;
    console.log(`Checking ${social.name} launch health before deciding whether to reinstall…`);
    const launch = await verifySocialAppLaunch(device.identifier, social, toolEnvironment);
    if (!launch.ok) {
      console.warn(`${social.name} could not launch (${launch.detail}); forcing a fresh signed reinstall.`);
      socialAppIdSet.add(social.id);
    } else {
      launchVerifications.set(social.bundleId, launch);
    }
  }
  const socialAppIds = [...socialAppIdSet];
  const installedUrlFilter = installedApps.find((app) => app.bundleIdentifier === URL_FILTER_APP.bundleId);
  const includeUrlFilter = edition === "enhanced" && (
    !installedUrlFilter
    || installedUrlFilter.version !== release.version
    || String(installedUrlFilter.bundleVersion || "") !== String(release.build)
  );
  const previousEdition = receiptPhoneEdition(previousReceipt);
  if (previousReceipt && previousEdition === "enhanced" && edition === "personal" && !selectedOptions.allowEditionDowngrade) {
    throw new Error("Refusing to replace an Enhanced phone deployment with Personal edition without --allow-edition-downgrade.");
  }
  if (selectedOptions.noPolicy && previousReceipt && previousEdition !== edition) {
    throw new Error("An edition change must replace the matching configuration profile; --no-policy cannot be used.");
  }
  if (selectedOptions.noPolicy
    && previousReceipt?.release?.sourceFingerprint !== release.sourceFingerprint) {
    throw new Error("Refusing the app-only update because this release has new phone-facing sources and may require matching supervised allowlist routes. Run the normal update without --no-policy first.");
  }
  const socialUpdateLabel = socialAppIds.length
    ? socialAppIds.map((id) => `${REQUIRED_SOCIAL_APPS.find((app) => app.id === id).name} ${release.apps[id].version} (${release.apps[id].build})`).join(", ")
    : "no companion reinstall needed";
  console.log(`Updating ${device.name} to Vigil ${editionLabel(edition)} phone ${release.version} (${release.build}) without rebooting; ${socialUpdateLabel}.`);
  console.log(`Apple toolchain: ${developerDir}`);
  if (socialAppIds.length === 0 && !includeUrlFilter && !refreshPolicy) {
    const current = await phoneStatus(selectedOptions, device, toolEnvironment, edition);
    if (phoneUpdateIsCurrent(current, { pushNotifications, force, replaceLegacy, verifyServices })) {
      await savePhoneRenewalSource(ROOT, deviceReceiptId, release.sourceFingerprint);
      await publishPhoneLauncherState(current.receipt, ROOT);
      await installPhoneRenewal(deviceReceiptId, selectedOptions.server, ROOT);
      await prunePhoneRenewalSources(ROOT, deviceReceiptId, release.sourceFingerprint);
      const safariReady = await verifyPhoneSafariExtensions(device.identifier, release.apps.instagram.build, toolEnvironment);
      console.log("Already current — installed app, signing, source receipts, and exact live policy verified. No rebuild or reinstall needed.");
      phoneProgress("current", safariReady ? "Already current — app and policy verified, Safari extensions enabled" : "App and policy current — Safari needs attention");
      return;
    }
  }
  phoneProgress("audit", "Validate all four protection levels");
  const audit = await auditFourPolicies(toolEnvironment, edition === "enhanced" ? urlFilter.service : null);
  printPolicyAudit(audit, edition);
  phoneProgress("build", "Build and sign the changed app");
  const build = await buildPhoneApps(release, edition, urlFilter, toolEnvironment, socialAppIds, includeUrlFilter, device.udid, pushNotifications);
  if (previousReceipt?.socialContainer === true) {
    // A supervised-policy transaction does not control Safari's website
    // grants. Check the existing extension contract before replacing the app.
    const extensionProblems = safariExtensionUpdateProblems(previousReceipt, build.apps);
    if (extensionProblems.length) {
      throw new Error(`This phone build could invalidate Safari website access for Vigil Focused Web Controls. The installed app was kept:\n- ${extensionProblems.join("\n- ")}`);
    }
  }
  phoneProgress("policy", "Validate the matching supervised policy");
  const urlFilterService = edition === "enhanced" ? urlFilter.service : null;
  const preview = await buildCurrentPolicyFromLiveState(selectedOptions.server, AbortSignal.timeout(5000), null, urlFilterService, "combined");
  const previewFingerprint = sha256(preview);
  const obsoleteBeforeUpdate = installedApps
    .filter((app) => isLegacyPhoneBundleIdentifier(app.bundleIdentifier));
  const installedLockProfile = profileBeforeUpdate.profiles
    .find((profile) => profile.identifier === PROFILE_IDENTIFIER);
  const policyIsInstalled = (fingerprint) => profileBeforeUpdate.available && Boolean(installedLockProfile
    && installedLockProfile.removalDisallowed === true && profileName(installedLockProfile).includes(fingerprint.slice(0, 12)));
  let wirelessTransport;
  const requirePolicyConnection = async (fingerprint) => {
    if (MAINTENANCE_ROOT !== ROOT && !policyIsInstalled(fingerprint)) {
      throw new Error("The live supervised policy differs from the saved renewal release. Run vigil update phone to verify the current policy.");
    }
    const needsUsb = !policyIsInstalled(fingerprint) || previousReceipt?.policyFingerprint !== fingerprint
      || (refreshPolicy && device.connection !== "wireless");
    const keybag = await existingSupervisorKeybagPath();
    if (installedLockProfile?.removalDisallowed && (!keybag || !device.udid)) {
      throw new Error("Updating the locked Vigil profile requires the paired iPhone and its existing supervisor keybag.");
    }
    if (needsUsb && device.connection !== "wired" && keybag) {
      // The connection captured before the build may already have changed.
      // Never switch to a different phone or send a changed policy over Wi-Fi.
      const wait = !selectedOptions.verifiedSourceFingerprint && device.udid;
      if (wait) {
        const detail = "Connect this iPhone by USB and unlock it. Vigil will continue automatically for up to two minutes.";
        phoneProgress("policy-usb", "Waiting for USB to replace the non-removable supervised policy", detail);
        console.log(detail);
      }
      const connected = await waitForPolicyUsb(device, () => resolveDevice(device.udid, toolEnvironment), wait ? 120_000 : 0);
      if (!connected) {
        throw new Error("Connect the paired iPhone over USB for the protected supervisor-keybag transaction, then rerun the same command.");
      }
      device.connection = "wired";
    }
    if (refreshPolicy && device.connection === "wireless" && keybag) {
      wirelessTransport = await wirelessProfileTransport(fingerprint, async transport => {
        const { stdout } = await execFileAsync(mobileDeviceTool(), ["profile", "list", transport, "--udid", device.udid],
          { env: toolEnvironment, timeout: 20_000, maxBuffer: 4 * 1024 * 1024 });
        return JSON.parse(stdout);
      });
    }
  };
  await requirePolicyConnection(previewFingerprint);
  let preparedPolicy = !refreshPolicy && policyIsInstalled(previewFingerprint)
    && previousReceipt?.policyFingerprint === previewFingerprint && previousReceipt.policyArtifactHash
    ? { ...preservedPolicyReceipt(previousReceipt), lockPath: null }
    : await prepareCurrentPolicy(release, preview, toolEnvironment, edition);
  // Do not install a build whose source changed while Xcode was compiling it.
  // Retry the normal transaction, retaining all app-and-policy checks.
  if (edition === "personal" && MAINTENANCE_ROOT === ROOT) {
    await savePhoneRenewalSource(ROOT, deviceReceiptId, release.sourceFingerprint);
  }
  if ((await implementationFingerprint(edition)).hash !== release.sourceFingerprint) throw phoneSourcesChanged();
  const obsoleteProfilesBeforeUpdate = profileBeforeUpdate.profiles
    .filter((profile) => OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS.has(profile.identifier));
  let legacyProfileMigrationVerified = previousReceipt?.legacyProfileMigrationVerified === true;
  if (!profileBeforeUpdate.available && !legacyProfileMigrationVerified) {
    throw new Error(`Cannot verify that retired launcher and YouTube Web Clip profiles are absent: ${profileBeforeUpdate.detail}. The fixed YouTube app was not installed. Inspect or remove those profiles through a supported supervised-management path, then run the normal update.`);
  }
  if ((obsoleteBeforeUpdate.length || obsoleteProfilesBeforeUpdate.length) && !selectedOptions.replaceLegacy) {
    const obsoleteItems = [
      ...obsoleteBeforeUpdate.map((app) => app.bundleIdentifier),
      ...obsoleteProfilesBeforeUpdate.map((profile) => profile.identifier)
    ];
    throw new Error(`Obsolete phone apps or launcher configuration must be removed before the fixed companions can be installed. Re-run with --replace-legacy: ${obsoleteItems.join(", ")}`);
  }
  if (selectedOptions.replaceLegacy) {
    await removeObsoleteConfigurationProfiles(device.identifier, toolEnvironment);
    legacyProfileMigrationVerified = true;
  } else if (profileBeforeUpdate.available) {
    legacyProfileMigrationVerified = true;
  }
  const containerBackup = previousReceipt?.socialContainer === true
    ? null : await backupSocialContainers(device.identifier, installedApps, toolEnvironment);
  for (const obsolete of obsoleteBeforeUpdate) {
    console.log(`Removing obsolete ${obsolete.bundleIdentifier}; its app-local data cannot be recovered after uninstall…`);
    await run("xcrun", ["devicectl", "device", "uninstall", "app", "--device", device.identifier, obsolete.bundleIdentifier], { env: toolEnvironment });
  }
  for (const app of build.apps) {
    phoneProgress("install", "Install Vigil on iPhone");
    console.log(`Installing ${app.name}…`);
    await run("xcrun", ["devicectl", "device", "install", "app", "--device", device.identifier, app.path], { env: toolEnvironment });
  }

  if (containerBackup) {
    await restoreSocialContainerLedger(device.identifier, containerBackup, toolEnvironment);
  }

  phoneProgress("launch", "Verify app launch and live policy");
  const combined = DEFAULT_SOCIAL_APPS[0];
  const { launch } = await activateSocialContainer(selectedOptions.server, async () => {
    return launchVerifications.get(combined.bundleId) ?? verifySocialAppLaunch(device.identifier, combined, toolEnvironment);
  });
  launchVerifications.set(combined.bundleId, launch);
  const livePolicy = await buildCurrentPolicyFromLiveState(selectedOptions.server, AbortSignal.timeout(5000), null, urlFilterService);
  if (!livePolicy.equals(preview)) {
    await requirePolicyConnection(sha256(livePolicy));
    preparedPolicy = await prepareCurrentPolicy(release, livePolicy, toolEnvironment, edition);
  }

  const { policyFingerprint } = preparedPolicy;
  const policyAlreadyCurrent = !refreshPolicy && policyIsInstalled(policyFingerprint);
  let liveUrlFilterAudit = null;
  let safariReady;
  if (policyAlreadyCurrent) {
    console.log(`Policy ${policyFingerprint.slice(0, 12)} is already installed; leaving it in place.`);
  } else {
    phoneProgress("policy-install", "Apply supervised Safari and device settings");
    console.log(`Installing policy ${policyFingerprint.slice(0, 12)}…`);
    const refresh = await applySafariPolicy({
      device, edition, previousReceipt, appChanged: build.apps.length > 0, wirelessTransport,
      previous: installedLockProfile, prepared: preparedPolicy,
      reloadExtensions: () => verifyPhoneSafariExtensions(device.identifier, release.apps.instagram.build, toolEnvironment),
      readPolicy: () => buildCurrentPolicyFromLiveState(selectedOptions.server, AbortSignal.timeout(5000), null, urlFilterService),
      prepare: current => prepareCurrentPolicy(release, current, toolEnvironment, edition),
      readInstalled: async () => {
        const latest = await configurationProfileStatus(device.identifier, toolEnvironment);
        return latest.available && latest.profiles.find(profile => profile.identifier === PROFILE_IDENTIFIER);
      },
      install: policy => installConfigurationProfileWhenUnlocked(device, policy.lockPath, toolEnvironment, wirelessTransport),
      verify: (previous, policy) => verifyInstalledPolicy(device, toolEnvironment, previous, policy)
    });
    preparedPolicy = refresh.prepared;
    safariReady = refresh.safariReady;
  }
  if (edition === "enhanced") {
    liveUrlFilterAudit = await verifyLiveIosUrlFilter(device.identifier, urlFilter.service, toolEnvironment);
  }
  await persistPhoneEdition(edition);

  const previousServiceLaunchBuild = reusableServiceLaunchBuild(previousReceipt, { device, verifyServices });
  let serviceLaunches;
  if (previousServiceLaunchBuild !== null) {
    serviceLaunches = previousReceipt.serviceLaunches;
    console.log(`Vigil launched. Last full service check was on build ${previousServiceLaunchBuild}.`);
  } else {
    const verifiedProfiles = await configurationProfileStatus(device.identifier, toolEnvironment);
    if (!verifiedProfiles.available || !verifiedProfiles.profiles.some((profile) =>
      profile.identifier === PROFILE_IDENTIFIER && profileName(profile).includes(policyFingerprint.slice(0, 12)))) {
      throw new Error("The combined app is installed, but the exact live supervised policy is not verified; legacy companions were retained.");
    }
    if (containerBackup) {
      const completion = join(containerBackup.path, "vigil-social-migration.json");
      const preferences = await socialMigrationPreferences(containerBackup);
      await writeFile(completion, JSON.stringify({ schemaVersion: 1, id: randomUUID(), complete: true, preferences }), { mode: 0o600 });
      await runQuiet("xcrun", ["devicectl", "device", "copy", "to", "--device", device.identifier, "--source", completion, "--destination", "Documents/vigil-social-migration.json", "--domain-type", "appDataContainer", "--domain-identifier", combined.bundleId], { env: toolEnvironment });
    }
    phoneProgress("services", "Verify protected service launches");
    serviceLaunches = await verifyCombinedServiceLaunches(device.identifier, toolEnvironment);
  }

  const appReceiptRecords = new Map((previousReceipt?.apps || []).map((app) => [app.bundleId, app]));
  for (const retired of REQUIRED_SOCIAL_APPS.slice(1)) appReceiptRecords.delete(retired.bundleId);
  for (const app of build.apps) {
    appReceiptRecords.set(app.bundleId, {
      name: app.name,
      bundleId: app.bundleId,
      version: (release.apps[app.id] || release).version,
      build: (release.apps[app.id] || release).build,
      sourceFingerprint: release.apps[app.id]?.sourceFingerprint || release.sourceFingerprint,
      sha256: app.sha256,
      signingCapabilities: app.signingCapabilities,
      signingProfile: app.signingProfile || null,
      blocklistArtifactSha256: app.blocklist?.artifactSha256 || null,
      blocklistDomainCount: app.blocklist?.domainCount || null,
      explicitContentPolicySha256: app.explicitContentPolicy?.sha256 || null,
      youtubeParityScript: app.youtubeParityScript || null,
      youtubeParityScriptSha256: app.youtubeParityScript?.sha256 || null,
      youtubeInteractionExtension: app.youtubeInteractionExtension || null,
      youtubeInteractionExtensionSha256: app.youtubeInteractionExtension?.sha256 || null
    });
  }
  for (const social of targetedSocialApps) {
    const record = appReceiptRecords.get(social.bundleId);
    const launch = launchVerifications.get(social.bundleId);
    if (!record || !launch) {
      throw new Error(`${social.name} is missing the signing or launch evidence required for a deployment receipt.`);
    }
    appReceiptRecords.set(social.bundleId, {
      ...record,
      launchVerifiedAt: launch.verifiedAt
    });
  }
  const signingCapabilities = {
    ...(previousReceipt?.signingCapabilities || {}),
    ...build.signingCapabilities
  };
  const receipt = {
    schemaVersion: 3,
    socialContainer: true,
    containerBackup: containerBackup?.path || previousReceipt?.containerBackup || null,
    serviceLaunches,
    serviceLaunchBuild: previousServiceLaunchBuild ?? release.apps.instagram.build,
    edition,
    device: { identifier: device.identifier, udid: device.udid, name: device.name, model: device.model, osVersion: device.osVersion },
    release,
    policyFingerprint,
    policyArtifactHash: preparedPolicy.policyArtifactHash,
    policyInstallation: policyAlreadyCurrent ? previousReceipt?.policyInstallation : preparedPolicy.installation,
    signingVariant: signingVariantForCapabilities(signingCapabilities, previousReceipt?.signingVariant || "unknown"),
    signingCapabilities,
    notificationPushEnvironment: pushNotifications,
    blocklist: build.blocklist || previousReceipt?.blocklist || null,
    explicitContentPolicy: build.explicitContentPolicy,
    urlFilter: build.urlFilter || previousReceipt?.urlFilter || null,
    liveUrlFilterAudit: liveUrlFilterAudit || previousReceipt?.liveUrlFilterAudit || null,
    legacyProfileMigrationVerified,
    apps: [...appReceiptRecords.values()],
    deployedAt: new Date().toISOString(),
    rebooted: false
  };
  const report = await phoneStatus(selectedOptions, device, toolEnvironment, edition, receipt);
  if (report.fingerprint.hash !== release.sourceFingerprint) throw phoneSourcesChanged();
  printStatus(report);
  if (report.problems.length) {
    process.exitCode = 1;
    return;
  }
  if (containerBackup) {
    for (const original of containerBackup.apps.filter((app) => app.id !== "instagram")) {
      console.log(`Retiring the separate ${original.id} app after verified backup, service launches, and policy installation…`);
      await run("xcrun", ["devicectl", "device", "uninstall", "app", "--device", device.identifier, original.bundleId], { env: toolEnvironment });
    }
  }
  await writeReceipt(deviceReceiptId, receipt);
  if (edition === "personal") {
    await publishPhoneLauncherState(report.receipt, MAINTENANCE_ROOT);
    if (MAINTENANCE_ROOT === ROOT) {
      await installPhoneRenewal(deviceReceiptId, selectedOptions.server, ROOT);
      await prunePhoneRenewalSources(ROOT, deviceReceiptId, release.sourceFingerprint);
    }
  }
  safariReady ??= await verifyPhoneSafariExtensions(device.identifier, release.apps.instagram.build, toolEnvironment);
  phoneProgress("complete", safariReady
    ? `Updated — Vigil ${release.apps.instagram.version} (${release.apps.instagram.build})`
    : "App and policy updated — Safari needs attention");
}

// Reproduce a follow-up update of the same locked policy after Safari
// registers the extensions. Never retry an ambiguous install or change
// transports. Both writes, when needed, carry every restriction.
export async function applySafariPolicy({
  device, edition, previousReceipt, appChanged, wirelessTransport, previous, prepared,
  reloadExtensions, readPolicy, prepare, readInstalled, install, verify
}) {
  const { policyFingerprint } = prepared;
  const samePolicy = previousReceipt?.policyFingerprint === policyFingerprint;
  const personal = edition === "personal" && previousReceipt?.edition === "personal"
    && previousReceipt.socialContainer === true && Boolean(device.udid) && previousReceipt.device?.udid === device.udid;
  if (device.connection === "wireless" && (!samePolicy || !wirelessTransport)) {
    throw new Error("A wireless refresh requires the verified transport and unchanged supervised policy.");
  }
  const refresh = personal && prepared.allowsHistory && previous?.removalDisallowed === true;
  const inPlace = refresh && samePolicy && !appChanged && previousReceipt.policyInstallation?.stableFilters === true
    && matchesPolicyInstallation(previous, previousReceipt.policyInstallation);
  if (!inPlace) {
    await install(prepared);
    previous = await verify(previous, prepared);
    if (!refresh) return { prepared };
  }

  // This also reloads the Safari content blocker. Make the supervised
  // settings the last operation, even for an already-current app.
  // CoreDevice rounds installation times to the second. Keep the next
  // write distinguishable even with a fast, already-running extension.
  const earliestWrite = inPlace ? 0 : Date.now() + 1000;
  const safariReady = await reloadExtensions();
  phoneProgress("safari-policy", "Reapply the verified Safari settings in place");
  const current = await readPolicy();
  if (sha256(current) !== policyFingerprint) throw new Error("The policy changed during Safari registration. Rerun the phone update.");
  const expected = inPlace ? previousReceipt.policyInstallation : prepared.installation;
  if (!inPlace) prepared = await prepare(current);
  const remaining = earliestWrite - Date.now();
  if (remaining > 0) await new Promise(done => setTimeout(done, remaining));
  const active = await readInstalled();
  if (!policyInstallConfirmed(null, active, policyFingerprint, expected) || active.creationDate !== previous.creationDate) {
    throw new Error("The installed profile changed during Safari registration. Refusing to overwrite it.");
  }
  if (prepared.policyFingerprint !== policyFingerprint || prepared.installation.name === expected.name) {
    throw new Error("The Safari refresh must keep the same policy and carry a new installation marker.");
  }
  await install(prepared);
  await verify(active, prepared);
  return { prepared, safariReady };
}

async function verifyPhoneSafariExtensions(deviceIdentifier, build, toolEnvironment) {
  const combined = DEFAULT_SOCIAL_APPS[0];
  const request = randomUUID();
  const directory = await mkdtemp(join(tmpdir(), "vigil-phone-safari-health-"));
  const destination = join(directory, "status.json");
  let health;
  try {
    await devicectlJson(["device", "process", "launch", "--device", deviceIdentifier, "--payload-url", `vigilsocial://safari-health?request=${request}`, combined.bundleId], toolEnvironment);
    for (let attempt = 0; attempt < 6; attempt++) {
      await new Promise((done) => setTimeout(done, 400));
      try {
        await rm(destination, { force: true });
        await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", "Documents/vigil-safari-health.json", "--destination", destination, "--domain-type", "appDataContainer", "--domain-identifier", combined.bundleId], { env: toolEnvironment });
        const result = JSON.parse(await readFile(destination, "utf8"));
        if (result.request?.toLowerCase() === request && String(result.build) === String(build)) {
          health = result;
          break;
        }
      } catch { /* Allow Safari time to register the just-installed extensions. */ }
    }
  } catch { /* Report unavailable separately from the app and policy transaction. */ }
  finally { await rm(directory, { recursive: true, force: true }); }
  if (health?.webControls === "enabled" && health.shortsFilter === "enabled") {
    console.log("Safari extensions: Focused Web Controls enabled; Shorts Filter enabled and loaded. Website and Private Browsing permissions are managed by Safari.");
    return true;
  }
  const states = new Set(["enabled", "disabled", "missing", "unavailable"]);
  const state = (value) => states.has(value) ? value : "unavailable";
  const detail = `Safari extension status — Focused Web Controls: ${state(health?.webControls)}; Shorts Filter: ${state(health?.shortsFilter)}. On iPhone, check Settings → Apps → Safari → Extensions.`;
  console.warn(detail);
  phoneProgress("safari", "Check Safari extensions", detail);
  return false;
}

function printBlocklistReadiness(readiness) {
  if (!readiness?.ready) {
    console.log(`Phone adult blocklist: NOT READY • ${readiness?.error || "unknown artifact error"}`);
    return;
  }
  const source = readiness.source?.label || readiness.source?.id || "unknown source";
  console.log(`Phone adult blocklist: ${readiness.domainCount.toLocaleString("en-US")} domains • ${readiness.snapshotHash.slice(0, 12)} snapshot • ${readiness.artifactSha256.slice(0, 12)} artifact • ${source}`);
}

export function signingCapabilitySummary(variant) {
  if (variant === "push-capable-conservative") {
    return { variant, mediaCapability: "native APNs entitled; Sensitive Content Analysis unavailable (reveal unclassified media)" };
  }
  if (variant === "full-capabilities") {
    return { variant, mediaCapability: "Sensitive Content Analysis entitled (conceal unclassified media)" };
  }
  if (variant === "personal-team-conservative") {
    return { variant, mediaCapability: "Sensitive Content Analysis unavailable (reveal unclassified media)" };
  }
  if (variant === "mixed-capabilities") {
    return { variant, mediaCapability: "capabilities differ by app; inspect the deployment receipt" };
  }
  return { variant: "unknown", mediaCapability: "no verified signing-capability receipt" };
}

async function buildRuntime() {
  const result = await ensurePhoneRuntime(ROOT, async () => {
    console.log("Building current Vigil runtime for policy audit…");
    await run("npm", ["run", "build"], { cwd: ROOT });
  });
  if (result.reused) console.log("Reusing content-verified policy tools.");
}

async function auditFourPolicies(toolEnvironment, urlFilterService) {
  const defaultsModule = await importFresh(join(ROOT, "dist", "runtime", "src", "defaults.js"));
  const policyModule = await importFresh(join(ROOT, "dist", "runtime", "src", "policy.js"));
  const profilesModule = await importFresh(join(ROOT, "dist", "runtime", "src", "iosProfiles.js"));
  const now = new Date();
  const levels = [
    { id: "normal", title: "Normal", mode: "normal", lockLevel: "light" },
    { id: defaultsModule.SOFT_BLOCK_PROFILE_ID, title: "Soft Lock", mode: "focus", lockLevel: "light" },
    { id: defaultsModule.BRICK_MODE_PROFILE_ID, title: "Full Brick", mode: "brick", lockLevel: "deep" },
    { id: defaultsModule.PANIC_LOCK_PROFILE_ID, title: "Panic", mode: "panic", lockLevel: "deep", panic: true }
  ];
  const auditDir = join(ROOT, "data", "ios-phone-policy-audit");
  await mkdir(auditDir, { recursive: true });
  const output = [];
  for (const level of levels) {
    const state = defaultsModule.defaultState();
    state.deviceControls.ios.enabled = true;
    state.deviceControls.ios.hardenRemoval = false;
    if (level.id === "normal") {
      state.settings.baselineProfileId = "normal";
    } else if (level.panic) {
      state.panicLock = {
        id: "phone-audit-panic",
        title: "Panic Lockout",
        mode: "panic",
        profileId: defaultsModule.PANIC_LOCK_PROFILE_ID,
        lockLevel: "deep",
        startedAt: now.toISOString(),
        endsAt: new Date(now.getTime() + 3 * 60 * 1000).toISOString(),
        canEndEarly: false,
        commitmentLock: true,
        emergencyUnlocksAllowed: false,
        source: "panic",
        fullLockout: true,
        profileSnapshot: policyModule.panicLockProfile()
      };
    } else {
      state.activeSessions.phone = {
        id: `phone-audit-${level.id}`,
        title: level.title,
        mode: level.mode,
        profileId: level.id,
        lockLevel: level.lockLevel,
        startedAt: now.toISOString(),
        endsAt: new Date(now.getTime() + 60 * 60 * 1000).toISOString(),
        canEndEarly: level.id !== defaultsModule.BRICK_MODE_PROFILE_ID,
        source: "manual",
        deviceTargets: ["phone"],
        profileSnapshot: policyModule.profileById(state, level.id)
      };
    }
    const canonical = profilesModule.buildIosConfigurationProfile(state, now, { urlFilter: urlFilterService });
    const { stamped: profile } = await stampProfile(canonical, `Vigil iPhone Lock • Audit • ${level.title}`);
    const summary = profilesModule.iosProfileSummary(state, now);
    const path = join(auditDir, `${level.id}.mobileconfig`);
    await writeFile(path, profile, { mode: 0o600 });
    const signedPath = join(auditDir, `${level.id}.signed.mobileconfig`);
    await signProfile(profile, signedPath);
    await runQuiet("xcrun", ["devicectl", "device", "profile", "validate", "--type", "configuration", signedPath], { env: toolEnvironment });
    output.push({
      id: level.id,
      title: level.title,
      sha256: sha256(canonical),
      apps: summary.profile.appBundleCount,
      deniedUrls: summary.profile.deniedUrlCount,
      allowedUrls: summary.profile.allowedUrlCount,
      focusedSocial: summary.profile.focusedSocialEnforcementActive
    });
  }
  return output;
}

function printPolicyAudit(audit, edition) {
  console.log(`${editionLabel(edition)} four-level policy audit:`);
  for (const level of audit) {
    console.log(`- ${level.title}: ${level.apps} apps • ${level.deniedUrls} denied URLs • ${level.allowedUrls} allowed URLs • ${level.sha256.slice(0, 12)}`);
  }
}

async function buildPhoneApps(
  release,
  edition,
  urlFilter,
  toolEnvironment = process.env,
  socialAppIds = DEFAULT_SOCIAL_APPS.map((app) => app.id),
  includeUrlFilter = edition === "enhanced",
  deviceUdid = null,
  pushNotifications = "off"
) {
  const selectedSocialAppIds = new Set(socialAppIds);
  // Xcode tracks changed source/resources/settings itself. Keep DerivedData
  // between releases, outside Documents/iCloud, instead of cleaning it on every
  // update. App signatures, extensions, profiles and policy are still verified.
  const root = phoneBuildCacheRoot(ROOT, edition);
  const personalTeamEntitlements = join(ROOT, "ios", "Shared", "PersonalTeam.entitlements");
  await mkdir(root, { recursive: true });
  const blocklist = await requireReadyPhoneBlocklist("build a Release phone app");
  await runQuiet(process.execPath, [join(ROOT, "dist", "runtime", "scripts", "generate-ios-content-policy.mjs")]);
  const explicitContentPolicy = await expectedExplicitContentPolicy();
  const environment = { ...toolEnvironment, VIGIL_PHONE_BLOCKLIST: blocklist.path };
  let reducedEntitlements = edition === "personal";
  validatePushEnvironment(pushNotifications);
  const apps = [];
  for (const social of REQUIRED_SOCIAL_APPS) {
    if (!selectedSocialAppIds.has(social.id)) continue;
    const appRelease = release.apps[social.id];
    const derived = join(root, social.id);
    console.log(`Building ${social.name} companion…`);
    const socialArguments = [
      "-project", "ios/VigilSocial/VigilSocial.xcodeproj",
      "-scheme", social.buildScheme,
      "-configuration", "Release",
      // Personal Team renewal needs the paired phone as its provisioning
      // destination; a generic destination can reuse an expiring profile.
      "-destination", deviceUdid ? `platform=iOS,id=${deviceUdid}` : "generic/platform=iOS",
      "-derivedDataPath", derived,
      "-allowProvisioningUpdates",
      ...(deviceUdid ? ["-allowProvisioningDeviceRegistration"] : []),
      "build",
      `VIGIL_APP_BUNDLE_IDENTIFIER=${social.bundleId}`,
      `VIGIL_SERVICE=${social.service}`,
      `SOCIAL_APP_NAME=${social.name}`,
      `SOCIAL_APP_ICON_SET=${social.appIconSet}`,
      `SOCIAL_URL_SCHEME=${social.scheme}`,
      `SOCIAL_LEGACY_URL_SCHEME=${social.id === "instagram" ? "vigil-instagram" : social.scheme}`,
      `MARKETING_VERSION=${appRelease.version}`,
      `CURRENT_PROJECT_VERSION=${appRelease.build}`
    ];
    if (social.id === "youtube" || social.id === "instagram") {
      const { youtubeBuildConfiguration } = await import(pathToFileURL(join(ROOT, "dist/runtime/scripts/youtube-build-connection.mjs")).href);
      const youtubeConfiguration = await youtubeBuildConfiguration();
      socialArguments.push(`VIGIL_YOUTUBE_CONNECTION_FILE=${youtubeConfiguration}`);
    }
    if (reducedEntitlements) {
      socialArguments.push(
        `CODE_SIGN_ENTITLEMENTS=${personalTeamEntitlements}`,
        "VIGIL_UNCLASSIFIED_MEDIA_POLICY=reveal-unclassified"
      );
    }
    if (pushNotifications !== "off") {
      const pushEntitlements = join(root, `${social.id}-push.entitlements`);
      await writePushEntitlements({ destination: pushEntitlements,
        base: reducedEntitlements ? personalTeamEntitlements : join(ROOT, "ios/VigilSocial/VigilSocial/VigilSocial.entitlements"),
        environment: pushNotifications });
      // Host-only setting: never give Safari/content-blocker/widget extensions
      // a host app's aps-environment or silently retry without requested push.
      const personalOverride = socialArguments.indexOf(`CODE_SIGN_ENTITLEMENTS=${personalTeamEntitlements}`);
      if (personalOverride >= 0) socialArguments.splice(personalOverride, 1);
      socialArguments.push(`VIGIL_HOST_ENTITLEMENTS=${pushEntitlements}`, `VIGIL_PUSH_ENVIRONMENT=${pushNotifications}`);
    }
    const buildSocialApp = async ({ clean = false } = {}) => {
      const argumentsForBuild = clean ? ["clean", ...socialArguments] : socialArguments;
      try {
        await run("xcodebuild", argumentsForBuild, { cwd: ROOT, env: environment });
      } catch (error) {
        if (reducedEntitlements || pushNotifications !== "off") throw error;
        reducedEntitlements = true;
        console.warn("Full Apple capabilities are unavailable for the fixed social companions; retrying with the conservative Personal Team entitlement set.");
        socialArguments.push(
          `CODE_SIGN_ENTITLEMENTS=${personalTeamEntitlements}`,
          "VIGIL_UNCLASSIFIED_MEDIA_POLICY=reveal-unclassified"
        );
        await run("xcodebuild", clean ? ["clean", ...socialArguments] : socialArguments, { cwd: ROOT, env: environment });
      }
    };
    const path = join(derived, "Build", "Products", "Release-iphoneos", "VigilSocial.app");
    const profiles = await freshSigningBuild({
      build: buildSocialApp,
      readProfiles: () => signedAppProvisioningProfiles(path),
      quarantine: quarantineCachedSigningProfiles,
      ...(edition === "personal" ? {} : { window: PERSONAL_TEAM_RENEWAL_WINDOW_MS })
    });
    await runQuiet("/usr/bin/codesign", ["--verify", "--deep", "--strict", path]);
    const bundledExplicitContentPolicy = await verifyBundledExplicitContentPolicy(path, explicitContentPolicy);
    const youtubeParityScript = ["youtube", "instagram"].includes(social.id)
      ? await verifyBundledYouTubeParityScript(path)
      : null;
    const youtubeInteractionExtension = social.id === "instagram"
      ? await verifyBundledYouTubeInteractionExtension(path, social.bundleId)
      : null;
    const signingCapabilities = await signedAppCapabilities(path);
    const verifiedPush = verifyPushSigning({ requested: pushNotifications,
      signed: signingCapabilities.pushEnvironment, provisioned: profiles[0].pushEnvironment,
      bundleIdentifier: social.bundleId, applicationIdentifier: profiles[0].applicationIdentifier });
    if ((await appInfoValue(path, "VigilPushEnvironment")) !== verifiedPush) {
      throw new Error("Push runtime configuration does not match the exact signed app and provisioning profile.");
    }
    const signingProfile = {
      ...profiles[0],
      appExpiresAt: profiles[0].expiresAt,
      expiresAt: profiles.map((profile) => profile.expiresAt).sort()[0],
      profiles
    };
    if (signingExpirationNeedsRenewal(signingProfile.expiresAt)) {
      throw new Error(`${social.name} built with a provisioning profile that expires too soon (${signingProfile.expiresAt}); refusing to install a companion that cannot survive the renewal window.`);
    }
    if (!reducedEntitlements && !signingCapabilities.sensitiveContentAnalysis) {
      throw new Error(`${social.name} built without the requested Sensitive Content Analysis entitlement; refusing to label it as a full-capability build.`);
    }
    apps.push({
      ...social,
      path,
      blocklist: null,
      explicitContentPolicy: bundledExplicitContentPolicy,
      youtubeParityScript,
      youtubeInteractionExtension,
      signingCapabilities,
      signingProfile,
      sha256: await hashAppBundle(path)
    });
  }
  let filterPrefilter = null;
  if (includeUrlFilter) {
    if (!urlFilter?.ready) throw new Error("Enhanced edition requires a ready fail-closed iOS URL Filter.");
    const filterDerived = join(root, URL_FILTER_APP.id);
    console.log("Building Enhanced fail-closed URL Filter…");
    await run("xcodebuild", [
      "-project", "ios/VigilURLFilter/VigilURLFilter.xcodeproj",
      "-scheme", "VigilURLFilterHost",
      "-configuration", "Release",
      "-destination", "generic/platform=iOS",
      "-derivedDataPath", filterDerived,
      "-allowProvisioningUpdates",
      "build",
      `MARKETING_VERSION=${release.version}`,
      `CURRENT_PROJECT_VERSION=${release.build}`
    ], {
      cwd: ROOT,
      env: {
        ...environment,
        VIGIL_URL_FILTER_PREFILTER: urlFilter.prefilter.path
      }
    });
    const filterPath = join(filterDerived, "Build", "Products", "Release-iphoneos", "VigilURLFilterHost.app");
    await runQuiet("/usr/bin/codesign", ["--verify", "--deep", "--strict", filterPath]);
    const filterBlocklist = await verifyBundledPhoneBlocklist(
      join(filterPath, "Extensions", "VigilURLFilterControl.appex"),
      blocklist
    );
    filterPrefilter = await verifyBundledUrlFilterPrefilter(filterPath, urlFilter);
    const filterCapabilities = await signedUrlFilterCapabilities(filterPath);
    if (!filterCapabilities.urlFilterProvider) {
      throw new Error("Vigil URL Filter built without Apple's url-filter-provider entitlement; refusing to install an inert app.");
    }
    apps.push({
      ...URL_FILTER_APP,
      path: filterPath,
      blocklist: filterBlocklist,
      explicitContentPolicy: null,
      signingCapabilities: filterCapabilities,
      sha256: await hashAppBundle(filterPath),
      urlFilter: filterPrefilter
    });
  }
  return {
    apps,
    signingCapabilities: Object.fromEntries(apps.map((app) => [app.id, app.signingCapabilities])),
    explicitContentPolicy,
    urlFilter: includeUrlFilter ? {
      prefilterSha256: filterPrefilter.sha256,
      prefilterTag: filterPrefilter.tag,
      pirDatabaseRevision: filterPrefilter.pirDatabaseRevision,
      pirDatabaseSha256: filterPrefilter.pirDatabaseSha256,
      domainCount: filterPrefilter.domainCount,
      serviceURL: urlFilter.service.pirServerURL
    } : null,
    blocklist: {
      domainCount: blocklist.domainCount,
      snapshotHash: blocklist.snapshotHash,
      artifactSha256: blocklist.artifactSha256,
      bytes: blocklist.bytes,
      source: blocklist.source
    }
  };
}

async function expectedExplicitContentPolicy() {
  const bytes = await readFile(EXPLICIT_CONTENT_POLICY_PATH);
  let policy;
  try {
    policy = JSON.parse(bytes.toString("utf8"));
  } catch {
    throw new Error(`${EXPLICIT_CONTENT_POLICY_PATH} is not valid JSON.`);
  }
  if (policy?.schemaVersion !== 1
    || !Array.isArray(policy?.phrases)
    || !Array.isArray(policy?.terms)
    || !Array.isArray(policy?.contextualRules)) {
    throw new Error(`${EXPLICIT_CONTENT_POLICY_PATH} does not satisfy the generated classifier policy contract.`);
  }
  return { sha256: sha256(bytes), bytes: bytes.byteLength };
}

async function expectedYouTubeParityScript() {
  const path = join(
    ROOT,
    "ios", "VigilSocial", "VigilYouTubeInteractionExtension", "Resources",
    YOUTUBE_INTERACTION_EXTENSION.scriptName
  );
  const bytes = Buffer.concat([await readFile(path), await readFile(join(dirname(path), "youtube-player-response.js"))]);
  return { sha256: sha256(bytes), bytes: bytes.byteLength };
}

async function verifyBundledExplicitContentPolicy(appPath, expected) {
  const resourcePath = join(appPath, EXPLICIT_CONTENT_POLICY_RESOURCE);
  if (!await isFile(resourcePath)) {
    throw new Error(`${basename(appPath)} does not contain ${EXPLICIT_CONTENT_POLICY_RESOURCE}; refusing to ship classifier rules that are only present in the source fingerprint.`);
  }
  const bytes = await readFile(resourcePath);
  const actual = { sha256: sha256(bytes), bytes: bytes.byteLength };
  if (actual.sha256 !== expected.sha256 || actual.bytes !== expected.bytes) {
    throw new Error(`${basename(appPath)} contains a stale or substituted ${EXPLICIT_CONTENT_POLICY_RESOURCE}.`);
  }
  return actual;
}

async function verifyYouTubeLimitsResources(bundlePath, safari = false) {
  const names = safari ? ["youtube-limits.js", "youtube-background.js", "youtube-bridge.js", "status.html", "status.js", "icons/icon-16.png", "icons/icon-32.png", "icons/icon-48.png", "icons/icon-128.png", "icons/toolbar.png"] : ["youtube-limits.js"];
  for (const name of names) {
    const source = await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources", name));
    const bundled = await readFile(join(bundlePath, name));
    if (!source.equals(bundled)) throw new Error(`Refusing to install stale YouTube limits: ${name}.`);
  }
  const { youtubeLocalEngine } = await import(pathToFileURL(join(ROOT, "dist/runtime/scripts/youtube-build-connection.mjs")).href);
  const bundled = JSON.parse(await readFile(join(bundlePath, "youtube-connection.json"), "utf8"));
  const { readYouTubeSharedConnection } = await import(pathToFileURL(join(ROOT, "dist/runtime/src/youtubeSharedConnection.js")).href);
  const expectedShared = await readYouTubeSharedConnection();
  if (bundled.mode !== "local" || bundled.engine !== await youtubeLocalEngine()
      || !isDeepStrictEqual(bundled.shared || null, expectedShared)) {
    throw new Error("Refusing to install a YouTube companion with a stale local policy engine.");
  }
}

async function verifyBundledYouTubeParityScript(appPath) {
  await verifyYouTubeLimitsResources(appPath);
  const sourcePath = join(
    ROOT,
    "ios", "VigilSocial", "VigilYouTubeInteractionExtension", "Resources",
    YOUTUBE_INTERACTION_EXTENSION.scriptName
  );
  const bundledPath = join(appPath, YOUTUBE_INTERACTION_EXTENSION.scriptName);
  if (!await isFile(bundledPath)) {
    throw new Error(`${basename(appPath)} does not contain the app-root ${YOUTUBE_INTERACTION_EXTENSION.scriptName}; refusing to ship a YouTube surface without its Shorts and player-controls guard.`);
  }
  const [sourceBytes, bundledBytes] = await Promise.all([
    readFile(sourcePath),
    readFile(bundledPath)
  ]);
  if (!sourceBytes.equals(bundledBytes)) {
    throw new Error(`${basename(appPath)} contains a stale or substituted app-root ${YOUTUBE_INTERACTION_EXTENSION.scriptName}.`);
  }
  const responseBytes = await readFile(join(appPath, "youtube-player-response.js"));
  if (!responseBytes.equals(await readFile(join(dirname(sourcePath), "youtube-player-response.js")))) {
    throw new Error(`${basename(appPath)} contains a stale or substituted app-root YouTube player-response guard.`);
  }
  const bytes = Buffer.concat([bundledBytes, responseBytes]);
  return { sha256: sha256(bytes), bytes: bytes.byteLength };
}

export async function verifyBundledYouTubeInteractionExtension(appPath, parentBundleIdentifier) {
  const blockerBytes = await readFile(join(appPath, "PlugIns/VigilYouTubeShortsBlocker.appex/blockerList.json"));
  if (!blockerBytes.equals(await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeShortsBlocker/blockerList.json")))) {
    throw new Error("Stale or substituted Safari content blocker for in-app browsing.");
  }
  const extensionPath = join(appPath, "PlugIns", YOUTUBE_INTERACTION_EXTENSION.productName);
  await verifyYouTubeLimitsResources(extensionPath, true);
  const infoPath = join(extensionPath, "Info.plist");
  const manifestPath = join(extensionPath, YOUTUBE_INTERACTION_EXTENSION.manifestName);
  const scriptPath = join(extensionPath, YOUTUBE_INTERACTION_EXTENSION.scriptName);
  const blockedPageBytes = [];
  for (const name of ["blocked.html", "blocked.css", "search-break.html", "search-break-page.js"]) {
    const bytes = await readFile(join(extensionPath, name));
    const source = await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources", name));
    if (!bytes.equals(source)) throw new Error(`Stale Safari blocked-page resource: ${name}`);
    blockedPageBytes.push(bytes);
  }
  const searchBytes = await readFile(join(extensionPath, "search-guard.js"));
  const { generatedIosSafariGuard } = await import(join(ROOT, "dist/runtime/scripts/generate-ios-safari-guard.mjs"));
  if (!searchBytes.equals(Buffer.from(await generatedIosSafariGuard()))) throw new Error("Stale Safari search guard; refusing companion update.");
  const mediaBytes = await readFile(join(extensionPath, "media-child-lock.js"));
  const mediaSource = await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/media-child-lock.js"));
  if (!mediaBytes.equals(mediaSource)) throw new Error("Stale media child-lock resource; refusing companion update.");
  const redditBytes = await readFile(join(extensionPath, "reddit-child-lock.js"));
  const redditSource = await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/reddit-child-lock.js"));
  if (!redditBytes.equals(redditSource)) throw new Error("Stale Reddit child-lock resource; refusing companion update.");
  const redditReviewResources = {};
  const playerResponseBytes = await readFile(join(extensionPath, "youtube-player-response.js"));
  if (!playerResponseBytes.equals(await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/youtube-player-response.js")))) {
    throw new Error("Stale or substituted YouTube player-response guard; refusing companion update.");
  }
  const adFilterBytes = [];
  for (const name of ["ad-rules.json", "ad-cosmetics.js", "ad-refresh.js", "ad-navigation.js"]) {
    const bundled = await readFile(join(extensionPath, name));
    if (!bundled.equals(await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources", name)))) {
      throw new Error(`Stale or substituted Safari ad filter resource: ${name}.`);
    }
    adFilterBytes.push(bundled);
  }
  const redditReviewBytes = [];
  for (const name of ["reddit-review-background.js", "reddit-review-guard.js", "reddit-review-blocked.html", "reddit-navigation-rules.json"]) {
    const [bundled, iosSource, generated] = await Promise.all([
      readFile(join(extensionPath, name)),
      readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources", name)),
      readFile(join(ROOT, "dist/runtime/extension", name))
    ]);
    if (!bundled.equals(iosSource) || !bundled.equals(generated)) {
      throw new Error(`Stale or substituted Safari Reddit review resource: ${name}; refusing companion update.`);
    }
    redditReviewBytes.push(bundled);
    redditReviewResources[name] = { sha256: sha256(bundled), bytes: bundled.byteLength };
  }
  for (const path of [infoPath, manifestPath, scriptPath]) {
    if (!await isFile(path)) {
      throw new Error(`${basename(appPath)} does not contain the complete Vigil YouTube interaction extension.`);
    }
  }

  const { stdout: identifierOutput } = await execFileAsync("/usr/bin/plutil", [
    "-extract", "CFBundleIdentifier", "raw", "-o", "-", infoPath
  ], { timeout: 10_000, maxBuffer: 1024 * 1024 });
  const expectedIdentifier = `${parentBundleIdentifier}${YOUTUBE_INTERACTION_EXTENSION.bundleIdentifierSuffix}`;
  if (identifierOutput.trim() !== expectedIdentifier) {
    throw new Error(`${YOUTUBE_INTERACTION_EXTENSION.productName} is not contained by ${parentBundleIdentifier}.`);
  }

  const manifestBytes = await readFile(manifestPath);
  const scriptBytes = await readFile(scriptPath);
  for (const [name, bundled] of [[YOUTUBE_INTERACTION_EXTENSION.manifestName, manifestBytes], [YOUTUBE_INTERACTION_EXTENSION.scriptName, scriptBytes]]) {
    const source = await readFile(join(ROOT, "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources", name));
    if (!bundled.equals(source)) throw new Error(`Stale or substituted Safari interaction resource: ${name}; refusing companion update.`);
  }
  let manifest;
  try {
    manifest = JSON.parse(manifestBytes.toString("utf8"));
  } catch {
    throw new Error(`${YOUTUBE_INTERACTION_EXTENSION.manifestName} is not valid JSON.`);
  }
  const scripts = Array.isArray(manifest?.content_scripts) ? manifest.content_scripts : [];
  const source = scriptBytes.toString("utf8");
  if (!validYouTubeInteractionManifest(manifest)
    || !source.includes("enterFullscreen")
    || !source.includes("installMatureContentInterlock")
    || !source.includes("data-vigil-mature-control")
    || source.includes("youtubeMinimize")
    || source.includes("data-vigil-youtube-miniplayer")
    || !source.includes("recoverFromShorts")
    || source.includes("accounts.google.com")) {
    throw new Error("The bundled Vigil interaction extension does not satisfy its focused YouTube, Reddit, and X contract.");
  }
  return {
    bundleIdentifier: expectedIdentifier,
    sha256: sha256(Buffer.concat([manifestBytes, scriptBytes, playerResponseBytes, redditBytes, mediaBytes, searchBytes, ...blockedPageBytes, ...redditReviewBytes, ...adFilterBytes, blockerBytes])),
    contentBlockerSha256: sha256(blockerBytes),
    redditReviewResources,
    manifestVersion: manifest.manifest_version,
    hostPermissions: [...manifest.host_permissions],
    contentScriptMatches: [...scripts[0].matches],
    permissions: Array.isArray(manifest.permissions) ? [...manifest.permissions].sort() : []
  };
}

export function validYouTubeInteractionManifest(manifest) {
  const expectedHosts = [
    "https://youtube.com/*",
    "https://www.youtube.com/*",
    "https://m.youtube.com/*",
    "https://reddit.com/*",
    "https://*.reddit.com/*",
    "https://redd.it/*",
    "https://*.redd.it/*",
    "https://x.com/*",
    "https://*.x.com/*",
    "https://twitter.com/*",
    "https://*.twitter.com/*"
  ];
  const scripts = Array.isArray(manifest?.content_scripts) ? manifest.content_scripts : [];
  return manifest?.manifest_version === 3
    && JSON.stringify(manifest.host_permissions) === JSON.stringify([...expectedHosts, "http://*/*", "https://*/*"])
    && JSON.stringify(manifest.permissions) === JSON.stringify(["nativeMessaging", "webNavigation", "storage", "tabs", "declarativeNetRequest"])
    && JSON.stringify(manifest.declarative_net_request) === JSON.stringify({ rule_resources: [{ id: "vigil_reddit_navigation", enabled: true, path: "reddit-navigation-rules.json" },
      { id: "vigil_ads_privacy", enabled: true, path: "ad-rules.json" }] })
    && JSON.stringify(manifest.background) === JSON.stringify({ scripts: ["reddit-review-background.js", "youtube-background.js", "ad-refresh.js"] })
    && JSON.stringify(manifest.web_accessible_resources) === JSON.stringify([{ resources: ["blocked.html", "blocked.css", "reddit-review-blocked.html", "search-break.html"], matches: ["http://*/*", "https://*/*"] }])
    && scripts.length === 8
    && JSON.stringify(scripts[7]) === JSON.stringify({ matches: ["http://*/*", "https://*/*"], js: ["ad-navigation.js"], run_at: "document_start", all_frames: true, world: "MAIN" })
    && JSON.stringify(scripts[6]) === JSON.stringify({ matches: ["http://*/*", "https://*/*"], js: ["ad-cosmetics.js"], run_at: "document_start", all_frames: true })
    && scripts.every((script, index) => script?.run_at === "document_start" && (index === 5 || index === 7 ? script.world === "MAIN" : script.world === undefined))
    && JSON.stringify(scripts[5]?.matches) === JSON.stringify([...expectedHosts.slice(0, 3), "https://youtube-nocookie.com/*", "https://www.youtube-nocookie.com/*"])
    && JSON.stringify(scripts[5]?.js) === JSON.stringify(["youtube-player-response.js"])
    && scripts[5]?.all_frames === true
    && JSON.stringify(scripts[4]?.matches) === JSON.stringify(["http://*/*", "https://*/*"])
    && JSON.stringify(scripts[4]?.js) === JSON.stringify(["reddit-review-guard.js"])
    && scripts[4]?.all_frames === true
    && JSON.stringify(scripts[3]?.matches) === JSON.stringify(["http://*/*", "https://*/*"])
    && JSON.stringify(scripts[3]?.js) === JSON.stringify(["search-guard.js", "media-child-lock.js"])
    && scripts[3]?.run_at === "document_start"
    && scripts[3]?.all_frames === true
    && JSON.stringify(scripts[0]?.matches) === JSON.stringify(expectedHosts)
    && JSON.stringify(scripts[0]?.js) === JSON.stringify(["reddit-child-lock.js", YOUTUBE_INTERACTION_EXTENSION.scriptName])
    && scripts[0]?.all_frames === false
    && scripts[1]?.all_frames === true
    && JSON.stringify(scripts[1]?.matches) === JSON.stringify(["http://*/*", "https://*/*"])
    && JSON.stringify(scripts[1]?.js) === JSON.stringify(["youtube-bridge.js"])
    && scripts[2]?.all_frames === true
    && scripts[2]?.world === undefined
    && JSON.stringify(scripts[2]?.matches) === JSON.stringify([...expectedHosts.slice(0, 3), "https://youtube-nocookie.com/*", "https://www.youtube-nocookie.com/*"])
    && JSON.stringify(scripts[2]?.js) === JSON.stringify(["youtube-limits.js"]);
}

export function safariExtensionUpdateProblems(previousReceipt, nextApps) {
  const maintenance = "Preserve the installed Safari permission contract for routine updates.";
  const previousApp = previousReceipt?.apps?.find((app) => app.bundleId === "tech.caseline.vigil.instagram") || null;
  const nextApp = nextApps?.find((app) => app.bundleId === "tech.caseline.vigil.instagram") || null;
  const previous = previousApp?.youtubeInteractionExtension || null;
  const previousHash = previous?.sha256 || previousApp?.youtubeInteractionExtensionSha256 || "";
  if (!nextApp) return [];
  const next = nextApp?.youtubeInteractionExtension || null;

  if (!next) {
    return previousHash ? [`The installed app receipt contains Vigil YouTube Controls, but the proposed app build does not. ${maintenance}`] : [];
  }
  if (!previousHash) {
    return [`The proposed build adds Vigil YouTube Controls to a phone whose receipt does not contain it. ${maintenance}`];
  }
  if (!previous) {
    return previousHash === next.sha256
      ? []
      : [`The existing receipt predates the extension permission contract and the extension bytes changed, so an in-place update cannot be proven safe. ${maintenance}`];
  }

  const problems = [];
  for (const bundleId of [previousApp.bundleId, previous.bundleIdentifier, `${previousApp.bundleId}.shorts-blocker`]) {
    const identity = (app) => app.signingProfile?.profiles?.find(
      (profile) => profile.applicationIdentifier?.endsWith(`.${bundleId}`)
    );
    const before = identity(previousApp);
    const after = identity(nextApp);
    if (before && (before.teamIdentifier !== after?.teamIdentifier || before.applicationIdentifier !== after?.applicationIdentifier)) {
      problems.push(`The signing identity for ${bundleId} changed. ${maintenance}`);
    }
  }
  if (previous.bundleIdentifier !== next.bundleIdentifier) {
    problems.push(`The YouTube controls extension bundle identifier changed from ${previous.bundleIdentifier} to ${next.bundleIdentifier}. ${maintenance}`);
  }
  if (previous.manifestVersion !== next.manifestVersion) {
    problems.push(`The YouTube controls manifest version changed from ${previous.manifestVersion} to ${next.manifestVersion}. ${maintenance}`);
  }
  for (const [label, key] of [
    ["host permissions", "hostPermissions"],
    ["content-script matches", "contentScriptMatches"],
    ["extension permissions", "permissions"]
  ]) {
    const before = [...(previous[key] || [])].sort();
    const after = [...(next[key] || [])].sort();
    if (JSON.stringify(before) !== JSON.stringify(after)) {
      problems.push(`The YouTube controls ${label} changed (${before.join(", ") || "none"} -> ${after.join(", ") || "none"}). ${maintenance}`);
    }
  }
  return problems;
}

async function verifyBundledPhoneBlocklist(appPath, expected) {
  const resourcePath = join(appPath, PHONE_BLOCKLIST_RESOURCE);
  if (!await isFile(resourcePath)) {
    throw new Error(`${basename(appPath)} does not contain ${PHONE_BLOCKLIST_RESOURCE}; refusing to ship a release whose fingerprint promises an unused blocklist.`);
  }
  const actual = await phoneBlocklistReadiness(resourcePath);
  if (!actual.ready) throw new Error(`${basename(appPath)} contains an invalid ${PHONE_BLOCKLIST_RESOURCE}: ${actual.error}.`);
  if (actual.artifactSha256 !== expected.artifactSha256
    || actual.snapshotHash !== expected.snapshotHash
    || actual.domainCount !== expected.domainCount) {
    throw new Error(`${basename(appPath)} contains a stale or substituted ${PHONE_BLOCKLIST_RESOURCE}.`);
  }
  return actual;
}

async function verifyBundledUrlFilterPrefilter(appPath, expected) {
  const resourcePath = join(appPath, "Extensions", "VigilURLFilterControl.appex", URL_FILTER_PREFILTER_RESOURCE);
  if (!await isFile(resourcePath)) {
    throw new Error(`${basename(appPath)} does not contain the required ${URL_FILTER_PREFILTER_RESOURCE}.`);
  }
  const bytes = await readFile(resourcePath);
  if (sha256(bytes) !== expected.prefilter.sha256) {
    throw new Error(`${basename(appPath)} contains a stale or substituted URL Filter prefilter.`);
  }
  return { ...expected.prefilter };
}

async function signedUrlFilterCapabilities(appPath) {
  const extensionPath = join(appPath, "Extensions", "VigilURLFilterControl.appex");
  const { stdout, stderr } = await execFileAsync("/usr/bin/codesign", ["-d", "--entitlements", ":-", extensionPath], {
    timeout: 30_000,
    maxBuffer: 4 * 1024 * 1024
  });
  const entitlements = `${stdout || ""}\n${stderr || ""}`;
  return {
    sensitiveContentAnalysis: false,
    urlFilterProvider: /<string>url-filter-provider<\/string>/u.test(entitlements)
  };
}

async function verifyLiveIosUrlFilter(deviceIdentifier, service, toolEnvironment) {
  const directory = await mkdtemp(join(tmpdir(), "vigil-live-url-filter-"));
  const destination = join(directory, "vigil-url-filter-audit.json");
  const expectedTokenHash = sha256(Buffer.from(service.authenticationToken, "utf8"));
  let lastDetail = "the host app did not publish a status audit";
  try {
    for (let attempt = 0; attempt < 30; attempt += 1) {
      await runQuiet("xcrun", ["devicectl", "device", "process", "launch", "--device", deviceIdentifier, "--terminate-existing", URL_FILTER_APP.bundleId], { env: toolEnvironment });
      await rm(destination, { force: true });
      try {
        await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", "Documents/vigil-url-filter-audit.json", "--destination", destination, "--domain-type", "appDataContainer", "--domain-identifier", URL_FILTER_APP.bundleId], { env: toolEnvironment });
        const audit = JSON.parse(await readFile(destination, "utf8"));
        const matches = audit?.status === "running"
          && audit?.enabled === true
          && audit?.failClosed === true
          && audit?.prefilterFetchInterval === service.prefilterFetchIntervalSeconds
          && audit?.pirServerURL === service.pirServerURL
          && audit?.privacyPassIssuerURL === service.privacyPassIssuerURL
          && audit?.authenticationTokenSha256 === expectedTokenHash
          && audit?.controlProviderBundleIdentifier === service.controlProviderBundleIdentifier;
        if (matches) return audit;
        lastDetail = `status=${audit?.status || "unknown"}, enabled=${String(audit?.enabled)}, failClosed=${String(audit?.failClosed)}, lastError=${audit?.lastDisconnectError || "none"}`;
      } catch (error) {
        lastDetail = error?.message || String(error);
      }
      await new Promise((resolveWait) => setTimeout(resolveWait, 1_000));
    }
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
  throw new Error(`The installed iOS URL Filter did not reach an exact running fail-closed state: ${lastDetail}`);
}

export async function waitForPolicyUsb(device, resolvePhone, timeoutMs) {
  if (!device.udid) return false;
  const deadline = Date.now() + timeoutMs;
  do {
    const current = await resolvePhone().catch(() => null);
    if (current?.udid === device.udid && current.identifier === device.identifier && current.connection === "wired") return true;
    const remaining = deadline - Date.now();
    if (remaining <= 0) return false;
    await new Promise(done => setTimeout(done, Math.min(2000, remaining)));
  } while (Date.now() < deadline);
  return false;
}

function mobileDeviceTool() {
  return process.env.PYMOBILEDEVICE3 || join(process.env.VIGIL_DATA_DIR || join(MAINTENANCE_ROOT, "data"),
    "ios-tools", "pymobiledevice3-venv", "bin", "pymobiledevice3");
}

// Probe before replacing the app. Some paired iPhones expose MCInstall only
// through the CoreDevice tunnel. Never retry a write on a second transport.
export async function wirelessProfileTransport(fingerprint, list) {
  for (const transport of ["--mobdev2", "--native"]) {
    let result;
    try { result = await list(transport); }
    catch { continue; }
    const profile = result?.ProfileMetadata?.[PROFILE_IDENTIFIER];
    if (result?.Status !== "Acknowledged" || result.ProfileManifest?.[PROFILE_IDENTIFIER]?.IsActive !== true
      || profile?.PayloadRemovalDisallowed !== true || !/^[a-f0-9]{64}$/u.test(fingerprint)
      || !profile.PayloadDisplayName?.includes(fingerprint.slice(0, 12))) {
      throw new Error("The wireless service did not confirm the same active, non-removable supervised policy. Connect the paired iPhone over USB.");
    }
    return transport;
  }
  throw new Error("The wireless supervisor service is unavailable. Connect the paired iPhone over USB.");
}

function matchesPolicyInstallation(current, installation) {
  return Boolean(installation && profileName(current) === installation.name
    && typeof current.uuid === "string" && current.uuid.toUpperCase() === installation.uuid
    && Array.isArray(current.payloadTypes)
    && isDeepStrictEqual([...current.payloadTypes].sort(), installation.payloadTypes));
}

export function policyInstallConfirmed(previous, current, fingerprint, installation) {
  if (!current || current.identifier !== PROFILE_IDENTIFIER || current.removalDisallowed !== true
    || !/^[a-f0-9]{64}$/u.test(fingerprint) || !profileName(current).includes(fingerprint.slice(0, 12))
    || !matchesPolicyInstallation(current, installation)) return false;
  return !previous || Date.parse(current.creationDate) > Date.parse(previous.creationDate);
}

async function verifyInstalledPolicy(device, toolEnvironment, previous, { policyFingerprint: fingerprint, installation }) {
  for (let attempt = 0; attempt < 6; attempt++) {
    if (attempt) await new Promise(done => setTimeout(done, 1000));
    const { profiles } = await configurationProfileStatus(device.identifier, toolEnvironment).catch(error => {
      if (attempt === 5) throw error;
      return { profiles: [] };
    });
    const current = profiles.find(profile => profile.identifier === PROFILE_IDENTIFIER);
    if (policyInstallConfirmed(previous, current, fingerprint, installation)) {
      console.log(`Verified locked policy ${fingerprint.slice(0, 12)} installed ${current.creationDate || "on the phone"}.`);
      return current;
    }
  }
  throw new Error("iOS did not confirm the new locked Vigil profile and its complete payload inventory. The Safari settings refresh is unverified.");
}

async function installConfigurationProfileWhenUnlocked(device, profilePath, toolEnvironment, wirelessTransport, timeoutMilliseconds = 5 * 60 * 1000) {
  const deadline = Date.now() + timeoutMilliseconds;
  let announcedLocked = false;
  const supervisorKeybagPath = await existingSupervisorKeybagPath();
  // Changed policies have already passed the USB preflight. A paired wireless
  // refresh uses the same supervisor credential and silent-install service.
  const wirelessRefresh = Boolean(supervisorKeybagPath && device.udid && device.connection === "wireless");
  if (wirelessRefresh && !wirelessTransport) throw new Error("Missing wireless policy verification.");
  let useProtectedSupervisorInstall = Boolean(device.udid && supervisorKeybagPath);
  while (Date.now() < deadline) {
    try {
      let command, args;
      if (wirelessRefresh) {
        command = mobileDeviceTool();
        args = ["profile", "install", wirelessTransport, "--udid", device.udid, "--keybag", supervisorKeybagPath, profilePath];
      } else if (useProtectedSupervisorInstall) {
        command = process.execPath;
        args = [APPLY_USB_PROFILE_SCRIPT, "--profile", profilePath, "--udid", device.udid, "--supervisor-keybag", supervisorKeybagPath];
      } else {
        command = "xcrun";
        args = ["devicectl", "device", "profile", "install", "--device", device.identifier, profilePath, "--type", "configuration", "--replace-existing"];
      }
      const { stdout, stderr } = await execFileAsync(command, args, {
        cwd: ROOT,
        env: toolEnvironment,
        timeout: useProtectedSupervisorInstall ? 150_000 : 30_000,
        maxBuffer: 4 * 1024 * 1024
      });
      const detail = `${stdout || ""}${stderr || ""}`.trim();
      if (detail) console.log(detail);
      return;
    } catch (error) {
      const detail = `${error?.stdout || ""}\n${error?.stderr || ""}\n${error?.message || error}`;
      if (!wirelessRefresh && useProtectedSupervisorInstall && /paired over USB but is not supervised/iu.test(detail)) {
        useProtectedSupervisorInstall = false;
        console.log("The iPhone is not supervised, so iOS will transfer the profile for confirmation in Settings.");
        continue;
      }
      if (!/device is locked|MCInstallationErrorDomain error 4009|ProfileError: invalid response \{'Status': 'NotNow'\}/iu.test(detail)) {
        const recovery = wirelessRefresh ? " Connect the paired iPhone over USB and rerun the standard update." : "";
        throw new Error(`Configuration-profile installation failed: ${detail.trim()}${recovery}`, { cause: error });
      }
      if (!announcedLocked) {
        console.log("The iPhone is locked. Unlock it and leave its screen awake; Vigil will retry the profile without rebuilding.");
        announcedLocked = true;
      }
      await new Promise((resolveWait) => setTimeout(resolveWait, 1_000));
    }
  }
  throw new Error("Timed out waiting for the iPhone to remain unlocked long enough to install the protected Vigil profile.");
}

async function existingSupervisorKeybagPath() {
  const candidates = [
    String(process.env.VIGIL_SUPERVISOR_KEYBAG || "").trim(),
    process.env.VIGIL_DATA_DIR ? join(process.env.VIGIL_DATA_DIR, "vigil-supervisor.keybag") : "",
    join(MAINTENANCE_ROOT, "data", "vigil-supervisor.keybag")
  ].filter(Boolean);
  for (const path of [...new Set(candidates)]) {
    const details = await stat(path).catch(() => null);
    if (details?.isFile() && details.size > 0) return path;
  }
  return "";
}

async function signedAppCapabilities(appPath) {
  const { stdout, stderr } = await execFileAsync("/usr/bin/codesign", ["-d", "--entitlements", ":-", appPath], {
    timeout: 30_000,
    maxBuffer: 4 * 1024 * 1024
  });
  const entitlements = `${stdout || ""}\n${stderr || ""}`;
  return {
    sensitiveContentAnalysis: /<key>com\.apple\.developer\.sensitivecontentanalysis\.client<\/key>\s*<true\s*\/>/u.test(entitlements),
    pushEnvironment: entitlements.match(/<key>aps-environment<\/key>\s*<string>(development|production)<\/string>/u)?.[1] || ""
  };
}

async function appInfoValue(appPath, key) {
  const { stdout } = await execFileAsync("/usr/bin/plutil", ["-extract", key, "raw", "-o", "-", join(appPath, "Info.plist")], { timeout: 10000 });
  return stdout.trim();
}

async function signedAppProvisioningProfile(appPath) {
  const embeddedProfile = join(appPath, "embedded.mobileprovision");
  if (!await isFile(embeddedProfile)) {
    throw new Error(`${basename(appPath)} does not contain an embedded provisioning profile.`);
  }
  return signedProvisioningFile(embeddedProfile);
}

async function signedAppProvisioningProfiles(appPath) {
  const profiles = [await signedAppProvisioningProfile(appPath)];
  let extensions;
  try { extensions = await readdir(join(appPath, "PlugIns"), { withFileTypes: true }); }
  catch (error) { if (error.code !== "ENOENT") throw error; extensions = []; }
  for (const extension of extensions) {
    if (extension.isDirectory() && extension.name.endsWith(".appex")) {
      profiles.push(await signedAppProvisioningProfile(join(appPath, "PlugIns", extension.name)));
    }
  }
  return profiles;
}

async function quarantineCachedSigningProfiles(profiles) {
  const caches = [
    join(homedir(), "Library", "Developer", "Xcode", "UserData", "Provisioning Profiles"),
    join(homedir(), "Library", "MobileDevice", "Provisioning Profiles")
  ];
  const backup = join(ROOT, "data", "ios-provisioning-backups", `${Date.now()}-${randomUUID()}`);
  for (const cache of caches) {
    let entries;
    try { entries = await readdir(cache, { withFileTypes: true }); }
    catch (error) { if (error.code !== "ENOENT") throw error; continue; }
    for (const entry of entries) {
      if (!entry.isFile() || !entry.name.endsWith(".mobileprovision")) continue;
      const path = join(cache, entry.name);
      let cached;
      try { cached = await signedProvisioningFile(path); } catch { continue; }
      if (!profiles.some((profile) => profile.uuid === cached.uuid && profile.teamIdentifier === cached.teamIdentifier)) continue;
      // Move only the specific stale profiles used by this build. Keep a
      // recovery copy; installed device profiles and certificates stay intact.
      await mkdir(backup, { recursive: true, mode: 0o700 });
      await rename(path, join(backup, `${randomUUID()}-${entry.name}`));
      console.log(`Backed up stale Xcode signing profile ${cached.uuid}; requesting a fresh profile.`);
    }
  }
}

async function signedProvisioningFile(embeddedProfile) {
  const directory = await mkdtemp(join(tmpdir(), "vigil-provisioning-profile-"));
  const decodedProfile = join(directory, "profile.plist");
  try {
    await execFileAsync("/usr/bin/security", ["cms", "-D", "-i", embeddedProfile, "-o", decodedProfile], {
      timeout: 30_000,
      maxBuffer: 4 * 1024 * 1024
    });
    const readValue = async (key) => {
      const { stdout } = await execFileAsync("/usr/bin/plutil", ["-extract", key, "raw", "-o", "-", decodedProfile], {
        timeout: 10_000,
        maxBuffer: 1024 * 1024
      });
      return stdout.trim();
    };
    const [name, uuid, teamIdentifier, createdAtValue, expiresAtValue] = await Promise.all([
      readValue("Name"),
      readValue("UUID"),
      readValue("TeamIdentifier.0"),
      readValue("CreationDate"),
      readValue("ExpirationDate")
    ]);
    const createdAt = new Date(createdAtValue);
    const expiresAt = new Date(expiresAtValue);
    if (!Number.isFinite(createdAt.getTime()) || !Number.isFinite(expiresAt.getTime())) {
      throw new Error("The embedded provisioning profile has invalid signing dates.");
    }
    return {
      name,
      uuid,
      teamIdentifier,
      createdAt: createdAt.toISOString(),
      expiresAt: expiresAt.toISOString(),
      pushEnvironment: await readValue("Entitlements.aps-environment").catch(() => ""),
      applicationIdentifier: await readValue("Entitlements.application-identifier").catch(() => "")
    };
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}

export function phoneInspectionLaunchArguments(environment = process.env) {
  if (environment.VIGIL_WEB_INSPECT !== "1" && environment.DEVICECTL_CHILD_VIGIL_WEB_INSPECT !== "1") return [];
  // Pass this opt-in explicitly: forwarding the devicectl child environment
  // alone did not expose the installed Personal Team app during diagnostics.
  // Never forward any other host environment variables into the phone app.
  return ["--environment-variables", JSON.stringify({ VIGIL_WEB_INSPECT: "1" })];
}

async function verifySocialAppLaunch(deviceIdentifier, social, toolEnvironment, unlockWaitStartedAt = Date.now(), awaitingTrust = false) {
  try {
    const launch = await devicectlJson(["device", "process", "launch", "--device", deviceIdentifier, ...phoneInspectionLaunchArguments(toolEnvironment), social.bundleId], toolEnvironment);
    const processIdentifier = Number(launch.result?.process?.processIdentifier);
    if (!Number.isInteger(processIdentifier) || processIdentifier <= 0) {
      return { ok: false, detail: "CoreDevice did not return a launched process identifier" };
    }
    await new Promise((resolveWait) => setTimeout(resolveWait, 1_000));
    const processes = await devicectlJson(["device", "info", "processes", "--device", deviceIdentifier], toolEnvironment);
    const stillRunning = (processes.result?.runningProcesses || [])
      .some((process) => Number(process.processIdentifier) === processIdentifier);
    if (!stillRunning) {
      return { ok: false, detail: `the launched process ${processIdentifier} exited immediately` };
    }
    return {
      ok: true,
      processIdentifier,
      verifiedAt: new Date().toISOString(),
      detail: "launched and remained running"
    };
  } catch (error) {
    const detail = [error?.stderr, error?.stdout, error?.message]
      .filter(Boolean)
      .join(" ")
      .replace(/\s+/gu, " ")
      .trim();
    // A lock during packaging does not invalidate the signed install. Wait
    // for the user's ordinary unlock, then repeat every launch/process check.
    if (/Unable to launch[\s\S]*because the device was not, or could not be, unlocked/iu.test(detail)
        && Date.now() - unlockWaitStartedAt < 180_000) {
      phoneProgress("phone-access", "Waiting for iPhone screen access",
        "Keep the phone connected and follow any prompts on it. This command continues automatically when iOS permits the launch.");
      console.log("Waiting for the iPhone to be unlocked for launch verification…");
      await new Promise((resolveWait) => setTimeout(resolveWait, 3000));
      return verifySocialAppLaunch(deviceIdentifier, social, toolEnvironment, unlockWaitStartedAt, awaitingTrust);
    }
    if (/invalid code signature, inadequate entitlements or its profile has not been explicitly trusted/iu.test(detail)
        && Date.now() - unlockWaitStartedAt < 180_000) {
      if (!awaitingTrust) {
        console.log("Waiting for Apple app verification: on iPhone, open Settings → General → VPN & Device Management → your developer → Verify App.");
        phoneProgress("apple-trust", "Waiting for Apple's app verification",
          "On iPhone: Settings → General → VPN & Device Management → your developer → Verify App. If verification fails, try cellular. This command will continue automatically; no rebuild needed.");
      }
      await new Promise(resolveWait => setTimeout(resolveWait, 3000));
      return verifySocialAppLaunch(deviceIdentifier, social, toolEnvironment, unlockWaitStartedAt, true);
    }
    return { ok: false, detail: detail || String(error) };
  }
}

async function hashAppBundle(root) {
  const files = await filesBelow(root, () => true);
  const digest = createHash("sha256");
  for (const path of files.sort()) digest.update(relative(root, path)).update("\0").update(await readFile(path));
  return digest.digest("hex");
}

// Keep the child identifiers and UUIDs stable, including the filters.
// The installation marker belongs only on the parent display name.
export function freshSafariInstallation(profile, displayName) {
  const stamped = structuredClone(profile);
  const restrictions = stamped.PayloadContent.find(item => item.PayloadType === "com.apple.applicationaccess");
  const filters = stamped.PayloadContent.filter(item => item.PayloadType === "com.apple.webcontent-filter");
  const generation = randomUUID().replaceAll("-", "").slice(0, 16);
  const allowed = restrictions?.allowSafariHistoryClearing === true && restrictions.allowSafariPrivateBrowsing === true;
  if (allowed && filters.some(filter => filter.SafariHistoryRetentionEnabled !== false)) {
    throw new Error("Conflicting Safari history retention in the signed policy input.");
  }
  stamped.PayloadDisplayName = `${displayName} • ${generation}`;
  const installation = {
    name: stamped.PayloadDisplayName,
    stableFilters: true,
    uuid: stamped.PayloadUUID.toUpperCase(),
    payloadTypes: stamped.PayloadContent.map(item => item.PayloadType).sort()
  };
  const allowsHistory = allowed && filters.some(filter => filter.FilterType === "BuiltIn");
  return { stamped, installation, allowsHistory };
}

async function stampProfile(profile, displayName) {
  const { parsePlist, toPlist } = await importFresh(join(ROOT, "dist", "runtime", "src", "plist.js"));
  const canonical = profile.toString();
  const parsed = parsePlist(canonical);
  // The SHA-256 used for USB preflight and policy freshness covers the
  // unmodified generator output. Refuse a lossy plist round trip.
  if (toPlist(parsed) !== canonical) throw new Error("Cannot stamp the supervised profile without changing policy data.");
  const { stamped, ...metadata } = freshSafariInstallation(parsed, displayName);
  return { stamped: Buffer.from(toPlist(stamped)), ...metadata };
}

async function signProfile(profile, outputPath) {
  const identity = await profileSigningIdentity();
  const dir = await mkdtemp(join(tmpdir(), "vigil-profile-sign-"));
  const temporaryOutput = join(dirname(outputPath), `.${basename(outputPath)}.${process.pid}.${randomUUID()}.tmp`);
  try {
    const inputPath = join(dir, "unsigned.mobileconfig");
    await writeFile(inputPath, profile, { mode: 0o600 });
    await execFileAsync("/usr/bin/security", ["cms", "-S", "-N", identity, "-i", inputPath, "-o", temporaryOutput], {
      timeout: 30_000,
      maxBuffer: 1024 * 1024
    });
    await chmod(temporaryOutput, 0o600);
    await rename(temporaryOutput, outputPath);
  } finally {
    await rm(temporaryOutput, { force: true });
    await rm(dir, { recursive: true, force: true });
  }
}

async function profileSigningIdentity() {
  const requested = String(process.env.VIGIL_IOS_PROFILE_SIGNING_IDENTITY || "").trim();
  if (requested) return requested;
  const { stdout } = await execFileAsync("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"], {
    timeout: 10_000,
    maxBuffer: 1024 * 1024
  });
  const match = stdout.match(/^\s*\d+\)\s+[A-Fa-f0-9]+\s+"([^"]+)"/m);
  if (!match) {
    throw new Error("A signing identity is required for Xcode's configuration-profile validation. Set VIGIL_IOS_PROFILE_SIGNING_IDENTITY.");
  }
  return match[1];
}

export function linkedInReplacementSettings(ios) {
  if (ios?.enabled !== true || ios?.blockApps !== true) {
    throw new Error("LinkedIn replacement requires active iPhone app restrictions; no replacement settings were saved.");
  }
  const nativeId = "com.linkedin.LinkedIn";
  const companionId = "tech.caseline.vigil.linkedin";
  if ((ios.blockedAppBundleIds || []).some((id) => String(id).toLowerCase() === companionId)) {
    throw new Error("The LinkedIn companion is explicitly blocked by existing settings; replacement will not remove that restriction.");
  }
  const without = (values, id) => (Array.isArray(values) ? values : [])
    .filter((value) => String(value).toLowerCase() !== id.toLowerCase());
  return {
    blockedAppBundleIds: [...without(without(ios.blockedAppBundleIds, companionId), nativeId), nativeId],
    allowedAppBundleIds: [...without(without(ios.allowedAppBundleIds, nativeId), companionId), companionId],
    focusedSocial: {
      ...ios.focusedSocial,
      linkedin: { ...ios.focusedSocial?.linkedin, enabled: true, shorts: true }
    }
  };
}

export function socialContainerSettings(ios) {
  if (ios?.blockWeb !== true) throw new Error("Vigil needs the supervised web filter to retain independent service restrictions.");
  const patch = { ...linkedInReplacementSettings(ios), socialContainer: true };
  for (const [service, nativeId] of [
    ["facebook", "com.facebook.Facebook"], ["x", "com.atebits.Tweetie2"],
    ["tiktok", "com.zhiliaoapp.musically"], ["reddit", "com.reddit.Reddit"]
  ]) {
    const companionId = `tech.caseline.vigil.${service}`;
    if ((ios.blockedAppBundleIds || []).some((id) => String(id).toLowerCase() === companionId)) {
      throw new Error(`The ${service} service is explicitly blocked; the combined update will not remove that restriction.`);
    }
    patch.blockedAppBundleIds = [...patch.blockedAppBundleIds.filter((id) => String(id).toLowerCase() !== nativeId.toLowerCase()), nativeId];
    patch.allowedAppBundleIds = [...patch.allowedAppBundleIds.filter((id) => ![nativeId.toLowerCase(), companionId].includes(String(id).toLowerCase())), companionId];
    patch.focusedSocial[service] = { ...ios.focusedSocial?.[service], enabled: true, shorts: true, explore: true, suggested: true, ads: true };
  }
  return patch;
}

async function backupSocialContainers(deviceIdentifier, installedApps, toolEnvironment) {
  const path = join(ROOT, "data", "ios-social-migrations", `${Date.now()}-${randomUUID()}`);
  await mkdir(path, { recursive: true, mode: 0o700 });
  await chmod(path, 0o700);
  const apps = [];
  for (const social of REQUIRED_SOCIAL_APPS) {
    if (!installedApps.some((app) => app.bundleIdentifier === social.bundleId)) continue;
    const destination = join(path, social.id);
    console.log(`Saving the ${social.id} app data before migration…`);
    await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", ".", "--destination", destination, "--domain-type", "appDataContainer", "--domain-identifier", social.bundleId], { env: toolEnvironment });
    const files = [];
    for (const file of await filesBelow(destination, () => true)) {
      const bytes = await readFile(file);
      files.push({ path: relative(destination, file), bytes: bytes.length, sha256: sha256(bytes) });
    }
    if (!files.length) throw new Error(`The ${social.id} backup was empty; migration stopped before replacing apps.`);
    apps.push({ id: social.id, bundleId: social.bundleId, path: destination, files });
  }
  const backup = { schemaVersion: 1, path, apps };
  await writeFile(join(path, "manifest.json"), JSON.stringify(backup, null, 2), { mode: 0o600 });
  return backup;
}

export function validateSocialMigrationLedger(bytes) {
  const value = JSON.parse(Buffer.from(bytes).toString("utf8"));
  const day = value?.youtubeLimits;
  const nonnegative = (number) => typeof number === "number" && Number.isFinite(number) && number >= 0;
  if (!day || typeof day !== "object" || Array.isArray(day)
    || !/^\d{4}-\d{2}-\d{2}$/.test(day.day) || typeof day.timezone !== "string"
    || !Array.isArray(day.slots) || day.slots.length !== 4
    || !nonnegative(day.usedMs) || !day.played || typeof day.played !== "object"
    || !Object.values(day.played).every(nonnegative)
    || !day.grace || !["unused", "active", "ended"].includes(day.grace.status) || !nonnegative(day.grace.usedMs)
    || !Array.isArray(day.external) || !day.feeds || typeof day.feeds !== "object"
    || !(day.lease === null || (day.lease && nonnegative(day.lease.milliseconds)
      && nonnegative(day.lease.settledMs) && day.lease.settledMs <= day.lease.milliseconds
      && nonnegative(day.lease.expiresAt)))) {
    throw new Error("The original YouTube usage ledger is invalid; migration must not reset usage.");
  }
  new Intl.DateTimeFormat("en", { timeZone: day.timezone });
  return value;
}

async function restoreSocialContainerLedger(deviceIdentifier, backup, toolEnvironment) {
  const original = backup.apps.find((app) => app.id === "youtube");
  const relativePath = "Library/Application Support/youtube-daily-ledger.json";
  const record = original?.files.find((file) => file.path === relativePath);
  // An unused original app has no ledger; the normal seed is then appropriate.
  if (!record) return;
  const source = join(original.path, relativePath);
  const bytes = await readFile(source);
  if (sha256(bytes) !== record.sha256) throw new Error("The archived YouTube ledger changed; refusing migration.");
  validateSocialMigrationLedger(bytes);
  const existing = backup.apps.find((app) => app.id === "instagram")?.files.find((file) => file.path === relativePath);
  if (existing && existing.sha256 !== record.sha256) {
    throw new Error("Both apps contain different YouTube usage ledgers. They need a verified merge before migration can continue; neither ledger was replaced.");
  }
  await runQuiet("xcrun", ["devicectl", "device", "copy", "to", "--device", deviceIdentifier, "--source", source, "--destination", relativePath, "--domain-type", "appDataContainer", "--domain-identifier", REQUIRED_SOCIAL_APPS[0].bundleId], { env: toolEnvironment });
  const verification = join(backup.path, "verified-youtube-ledger.json");
  await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", relativePath, "--destination", verification, "--domain-type", "appDataContainer", "--domain-identifier", REQUIRED_SOCIAL_APPS[0].bundleId], { env: toolEnvironment });
  if (sha256(await readFile(verification)) !== record.sha256) throw new Error("YouTube ledger migration could not be verified; separate apps were retained.");
}

async function socialMigrationPreferences(backup) {
  const preferences = {};
  for (const app of backup.apps.filter((original) => original.id !== "instagram")) {
    const path = join(app.path, "Library", "Preferences", `${app.bundleId}.plist`);
    if (!await isFile(path)) continue;
    const { stdout } = await execFileAsync("/usr/bin/plutil", ["-convert", "json", "-o", "-", path]);
    for (const [key, value] of Object.entries(JSON.parse(stdout))) {
      if (key.startsWith(`VigilSocial.${app.id}.`)) preferences[key] = value;
    }
  }
  return preferences;
}

async function verifyCombinedServiceLaunches(deviceIdentifier, toolEnvironment) {
  const directory = await mkdtemp(join(tmpdir(), "vigil-social-launch-"));
  const launches = [];
  try {
    for (const service of COMBINED_SOCIAL_SERVICE_IDS) {
      const started = Date.now();
      await devicectlJson(["device", "process", "launch", "--device", deviceIdentifier, ...phoneInspectionLaunchArguments(toolEnvironment), "--payload-url", `vigilsocial://${service}`, REQUIRED_SOCIAL_APPS[0].bundleId], toolEnvironment);
      let verified = false;
      // A cold web session can finish its protected access probe after a minute
      // on device. Keep requiring fresh selection AND access receipts, but allow
      // that startup to finish instead of rejecting a healthy signed install.
      const deadline = Date.now() + 90_000;
      for (let attempt = 0; Date.now() < deadline && !verified; attempt += 1) {
        // Probe immediately; keep the same fresh selection AND access checks.
        // Fast warm views need no mandatory one-second delay per service.
        if (attempt) await new Promise(resolveWait => setTimeout(resolveWait, attempt < 4 ? 200 : 1000));
        const destination = join(directory, `${service}.json`);
        try {
          await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", "Documents/vigil-social-selection.json", "--destination", destination, "--domain-type", "appDataContainer", "--domain-identifier", REQUIRED_SOCIAL_APPS[0].bundleId], { env: toolEnvironment });
          const selected = JSON.parse(await readFile(destination, "utf8"));
          verified = selected.combined === true && selected.service === service && Date.parse(selected.selectedAt) >= started - 1000;
          if (verified) {
            const accessPath = join(directory, `${service}-access.json`);
            await runQuiet("xcrun", ["devicectl", "device", "copy", "from", "--device", deviceIdentifier, "--source", `Documents/vigil-social-access-${service}.json`, "--destination", accessPath, "--domain-type", "appDataContainer", "--domain-identifier", REQUIRED_SOCIAL_APPS[0].bundleId], { env: toolEnvironment });
            const access = JSON.parse(await readFile(accessPath, "utf8"));
            verified = serviceLaunchReceiptMatches(selected, access, service, started);
          }
        } catch { verified = false; /* Wait for the main scene and its protected web view. */ }
      }
      if (!verified) throw new Error(`The combined ${service} view did not verify access. Check connectivity, login, and active restrictions; legacy apps were retained.`);
      launches.push({ service, verifiedAt: new Date().toISOString() });
    }
    await devicectlJson(["device", "process", "launch", "--device", deviceIdentifier, ...phoneInspectionLaunchArguments(toolEnvironment), "--payload-url", "vigilsocial://home", REQUIRED_SOCIAL_APPS[0].bundleId], toolEnvironment);
    return launches;
  } finally { await rm(directory, { recursive: true, force: true }); }
}

export async function activateSocialContainer(server, verifyLaunch) {
  const launch = await verifyLaunch();
  if (!launch?.ok) throw new Error(`Vigil failed launch verification; migration settings were not saved: ${launch?.detail || "unknown error"}`);
  const live = await downloadServerState(server, AbortSignal.timeout(5000));
  const patch = socialContainerSettings(live.state.deviceControls?.ios);
  const settingsChanged = !socialContainerSettingsMatch(live.state.deviceControls?.ios, patch);
  // Routine updates of an already-migrated phone need no protected settings
  // edit. A real change still goes through the server's normal lock checks.
  if (settingsChanged) {
    const response = await fetch(`${server}/api/devices/ios/settings`, {
      method: "POST",
      headers: { "x-vigil-intent": "vigil-app", "content-type": "application/json" },
      body: JSON.stringify(patch), signal: AbortSignal.timeout(5000)
    });
    if (!response.ok) throw new Error(`Vigil policy persistence failed: HTTP ${response.status}; migration is incomplete.`);
  }
  const saved = (await downloadServerState(server, AbortSignal.timeout(5000))).state.deviceControls?.ios;
  if (!socialContainerSettingsMatch(saved, patch)) {
    throw new Error("Vigil settings did not persist. Update the installed Mac app before retrying the phone migration.");
  }
  return { launch, settingsChanged };
}

function socialContainerSettingsMatch(ios, patch) {
  if (ios?.enabled !== true || ios?.blockApps !== true || ios?.blockWeb !== true || ios?.socialContainer !== true) return false;
  return Object.entries(patch).every(([key, expected]) => {
    // The settings endpoint sorts bundle IDs; ordering does not change policy.
    // Keep duplicates and exact spelling significant, unlike a loose set test.
    if (key === "blockedAppBundleIds" || key === "allowedAppBundleIds") {
      return Array.isArray(ios[key]) && isDeepStrictEqual([...ios[key]].sort(), [...expected].sort());
    }
    return isDeepStrictEqual(ios[key], expected);
  });
}

export async function activateLinkedInReplacement(server, verifyLaunch) {
  const launch = await verifyLaunch();
  if (!launch?.ok) {
    throw new Error(`LinkedIn failed launch verification; the original app was not blocked: ${launch?.detail || "unknown launch failure"}`);
  }
  const live = await downloadServerState(server, AbortSignal.timeout(5000));
  const patch = linkedInReplacementSettings(live.state.deviceControls?.ios);
  const response = await fetch(`${server}/api/devices/ios/settings`, {
    method: "POST",
    headers: { "x-vigil-intent": "vigil-app", "content-type": "application/json" },
    body: JSON.stringify(patch),
    signal: AbortSignal.timeout(5000)
  });
  if (!response.ok) {
    throw new Error(`LinkedIn is installed, but saving its original-app restriction failed: HTTP ${response.status}. The replacement transaction is incomplete.`);
  }
  const saved = await downloadServerState(server, AbortSignal.timeout(5000));
  const ios = saved.state.deviceControls?.ios;
  const includes = (values, id) => Array.isArray(values)
    && values.some((value) => String(value).toLowerCase() === id.toLowerCase());
  if (ios?.enabled !== true || ios?.blockApps !== true
    || !includes(ios.blockedAppBundleIds, "com.linkedin.LinkedIn")
    || includes(ios.allowedAppBundleIds, "com.linkedin.LinkedIn")
    || includes(ios.blockedAppBundleIds, "tech.caseline.vigil.linkedin")
    || !includes(ios.allowedAppBundleIds, "tech.caseline.vigil.linkedin")) {
    throw new Error("LinkedIn replacement settings did not persist exactly; do not report the original app as blocked.");
  }
}

async function prepareCurrentPolicy(release, profile, toolEnvironment, edition) {
  const policyFingerprint = sha256(profile);
  const { stamped, installation, allowsHistory } = await stampProfile(profile, `Vigil iPhone Lock • ${editionLabel(edition)} • ${release.version} (${release.build}) • ${policyFingerprint.slice(0, 12)}`);
  const policyArtifactHash = sha256(stamped);
  const profileDir = join(ROOT, "data", "ios-phone-profiles");
  await mkdir(profileDir, { recursive: true });
  const lockPath = join(profileDir, "vigil-iphone-lock.mobileconfig");
  await signProfile(stamped, lockPath);
  await run("xcrun", ["devicectl", "device", "profile", "validate", "--type", "configuration", lockPath], { env: toolEnvironment });
  return { lockPath, policyFingerprint, policyArtifactHash, installation, allowsHistory };
}

async function buildCurrentPolicyFromLiveState(server, signal, suppliedServerState = null, urlFilterService = null, replaceLinkedIn = false) {
  const serverState = suppliedServerState || await downloadServerState(server, signal);
  const state = structuredClone(serverState.state);
  const ios = state?.deviceControls?.ios;
  if (!ios || typeof ios !== "object") throw new Error("Vigil live state does not contain iPhone policy settings.");

  if (replaceLinkedIn === "combined") Object.assign(ios, socialContainerSettings(ios));
  else if (replaceLinkedIn) Object.assign(ios, linkedInReplacementSettings(ios));

  if (ios.hardenRemoval && ios.removalPasswordSet !== true) {
    throw new Error("Vigil's hardened iPhone profile has no persisted removal password; refusing to generate an unrecoverable profile.");
  }
  if (ios.removalPasswordSet === true) {
    let removalPassword;
    try {
      const runningProfile = await downloadPolicy(server, signal);
      const plistModule = await importFresh(join(ROOT, "dist", "runtime", "src", "plist.js"));
      removalPassword = removalPasswordFromProfile(plistModule.parsePlist(runningProfile.toString("utf8")));
    } catch {
      removalPassword = await localIosRemovalPassword();
    }
    if (!removalPassword) throw new Error("The running Vigil profile did not expose its expected removal-password payload.");
    ios.removalPassword = removalPassword;
  }

  const profilesModule = await importFresh(join(ROOT, "dist", "runtime", "src", "iosProfiles.js"));
  const profile = profilesModule.buildIosConfigurationProfile(
    state,
    new Date(),
    urlFilterService ? { urlFilter: urlFilterService } : {}
  );
  const { parsePlist } = await importFresh(join(ROOT, "dist", "runtime", "src", "plist.js"));
  const payloads = parsePlist(profile).PayloadContent;
  const restrictions = payloads.find((payload) => payload.PayloadType === "com.apple.applicationaccess");
  const filters = payloads.filter((payload) => payload.PayloadType === "com.apple.webcontent-filter");
  const allowsHistoryClearing = ios.allowSafariHistoryClearing !== false;
  if (ios.enabled && ios.blockWeb && (!filters.some((filter) => filter.FilterType === "BuiltIn")
    || restrictions?.allowSafariHistoryClearing !== allowsHistoryClearing
    || restrictions?.allowSafariPrivateBrowsing !== allowsHistoryClearing
    || filters.some((filter) => filter.SafariHistoryRetentionEnabled !== !allowsHistoryClearing))) {
    throw new Error("The generated supervised policy does not carry Vigil's Safari history and Private Browsing settings across all filters.");
  }
  return Buffer.from(profile);
}

async function localIosRemovalPassword() {
  const candidates = [
    process.env.VIGIL_STATE_PATH,
    process.env.VIGIL_DATA_DIR ? join(process.env.VIGIL_DATA_DIR, "state.json") : "",
    join(homedir(), "Library", "Application Support", "Vigil", "state.json")
  ].filter(Boolean);
  for (const path of [...new Set(candidates)]) {
    try {
      const state = JSON.parse(await readFile(path, "utf8"));
      const password = state?.deviceControls?.ios?.removalPassword;
      if (typeof password === "string" && password.length >= 8) return password;
    } catch {
      // Try the next local state path without exposing protected profile data.
    }
  }
  return "";
}

export function removalPasswordFromProfile(profile) {
  const payloads = Array.isArray(profile?.PayloadContent) ? profile.PayloadContent : [];
  const removalPayload = payloads.find((payload) => payload?.PayloadType === "com.apple.profileRemovalPassword");
  return typeof removalPayload?.RemovalPassword === "string" ? removalPayload.RemovalPassword : "";
}

async function downloadPolicy(server, signal) {
  const response = await fetch(`${server}/api/devices/ios/profile.mobileconfig`, {
    headers: { "x-vigil-intent": "vigil-app" },
    signal
  });
  if (!response.ok) throw new Error(`Vigil policy download failed: HTTP ${response.status}`);
  return Buffer.from(await response.arrayBuffer());
}

async function downloadServerState(server, signal) {
  const response = await fetch(`${server}/api/state`, {
    headers: { "x-vigil-intent": "vigil-app" },
    signal
  });
  if (!response.ok) throw new Error(`Vigil state download failed: HTTP ${response.status}`);
  const payload = await response.json();
  if (!payload?.state || typeof payload.state !== "object") throw new Error("Vigil state response is missing its state object.");
  return payload;
}

async function fetchServerState(server) {
  try {
    return await downloadServerState(server, AbortSignal.timeout(3000));
  } catch {
    return null;
  }
}

async function currentPolicyFingerprint(server, serverState, { allowCurrentRuntime, urlFilterService }) {
  if (allowCurrentRuntime && serverState) {
    try {
      const profile = await buildCurrentPolicyFromLiveState(server, AbortSignal.timeout(3000), serverState, urlFilterService);
      return { fingerprint: sha256(profile), source: "current source + live state" };
    } catch {
      return { fingerprint: "", source: "exact generation failed" };
    }
  }
  return { fingerprint: "", source: "exact generation unavailable" };
}

async function prepareAuditToolchain() {
  const selected = await selectDeveloperDirectory();
  return {
    developerDir: selected.developerDir,
    toolEnvironment: { ...process.env, DEVELOPER_DIR: selected.developerDir }
  };
}

async function preparePhoneToolchain(requested) {
  const selected = await selectDeveloperDirectory();
  const toolEnvironment = { ...process.env, DEVELOPER_DIR: selected.developerDir };
  const device = await resolveDevice(requested, toolEnvironment);
  if (!iosSdkSupportsDevice(selected.iosSdk, device.osVersion)) {
    throw new Error(`The newest installed iOS SDK is ${selected.iosSdk}, but the connected phone runs iOS ${device.osVersion}. Install a matching Xcode platform.`);
  }
  return { device, developerDir: selected.developerDir, toolEnvironment };
}

export function iosSdkSupportsDevice(iosSdk, deviceOsVersion) {
  const targetMajor = Number.parseInt(String(deviceOsVersion).split(".")[0] || "0", 10);
  return !targetMajor || Math.floor(Number(iosSdk)) >= targetMajor;
}

async function resolveDevice(requested, toolEnvironment) {
  const result = await devicectlJson(["list", "devices"], toolEnvironment);
  const devices = (result.result?.devices || []).filter((device) => {
    const hardware = device.properties?.hardware || device.hardwareProperties || {};
    const connection = device.properties?.connection || device.connectionProperties || {};
    return hardware.deviceType === "iPhone"
      && hardware.reality === "physical"
      && connection.pairingState === "paired";
  });
  let device = requested
    ? devices.find((item) => [item.identifier, item.properties?.hardware?.udid, item.hardwareProperties?.udid, item.properties?.state?.name, item.deviceProperties?.name].includes(requested))
    : devices.length === 1 ? devices[0] : null;
  if (!device) {
    if (requested) throw new Error(`Paired physical iPhone not found: ${requested}`);
    if (!devices.length) throw new Error("No paired physical iPhone is visible. Unlock it, trust this Mac, and make it reachable over USB or the local network.");
    throw new Error(`More than one paired iPhone is visible; pass --device. Candidates: ${devices.map((item) => item.identifier).join(", ")}`);
  }
  if (!isLiveCoreDeviceConnection(device)) {
    try {
      // USB is not required: asking for details wakes and verifies a trusted
      // CoreDevice tunnel over either the local network or a wired connection.
      const details = await devicectlJson(["device", "info", "details", "--device", device.identifier], toolEnvironment);
      device = details.result || device;
    } catch (error) {
      const detail = [error?.stderr, error?.message].filter(Boolean).join(" ").trim();
      throw new Error(`The paired iPhone is not reachable over USB or the local network. Unlock it and ensure it is visible to Xcode.${detail ? ` ${detail}` : ""}`, { cause: error });
    }
  }
  if (!isLiveCoreDeviceConnection(device)) {
    throw new Error("The paired iPhone is not reachable over USB or the local network. Unlock it and ensure it is visible to Xcode.");
  }
  const hardware = device.properties?.hardware || device.hardwareProperties || {};
  const software = device.properties?.software || device.deviceProperties || {};
  const state = device.properties?.state || device.deviceProperties || {};
  return {
    connection: coreDeviceConnectionLabel(device),
    identifier: device.identifier,
    udid: hardware.udid || "",
    name: state.name || "iPhone",
    model: hardware.marketingName || hardware.productType || "iPhone",
    osVersion: software.osVersionNumber?.stringValue || software.osVersionNumber || "unknown"
  };
}

export function isLiveCoreDeviceConnection(device) {
  const connection = device?.properties?.connection || device?.connectionProperties || {};
  return connection.state === "connected" || connection.tunnelState === "connected";
}

export function coreDeviceConnectionLabel(device) {
  const connection = device?.properties?.connection || device?.connectionProperties || {};
  return connection.transportType === "wired" ? "wired" : connection.transportType === "localNetwork" ? "wireless" : "connected";
}

async function selectDeveloperDirectory() {
  const requested = String(process.env.DEVELOPER_DIR || "").trim();
  const candidates = [];
  if (requested) candidates.push(resolve(requested));
  try {
    const { stdout } = await execFileAsync("/usr/bin/xcode-select", ["-p"], { timeout: 5000 });
    candidates.push(stdout.trim());
  } catch {
    // Continue with installed Xcode applications.
  }
  try {
    for (const entry of await readdir("/Applications", { withFileTypes: true })) {
      if (entry.isDirectory() && /^Xcode.*\.app$/u.test(entry.name)) {
        candidates.push(join("/Applications", entry.name, "Contents", "Developer"));
      }
    }
  } catch {
    // The explicit and selected developer directories may still be usable.
  }
  const usable = [];
  for (const path of [...new Set(candidates.filter(Boolean))]) {
    const xcodebuild = join(path, "usr", "bin", "xcodebuild");
    if (!await isFile(xcodebuild)) continue;
    try {
      const { stdout } = await execFileAsync(xcodebuild, ["-showsdks"], { timeout: 15_000, maxBuffer: 1024 * 1024 });
      const versions = [...stdout.matchAll(/-sdk iphoneos(\d+(?:\.\d+)?)/gu)].map((match) => Number(match[1]));
      const iosSdk = versions.length ? Math.max(...versions) : 0;
      usable.push({ developerDir: path, iosSdk });
    } catch {
      // Ignore incomplete Xcode installations.
    }
  }
  usable.sort((left, right) => right.iosSdk - left.iosSdk);
  const selected = usable[0];
  if (!selected) throw new Error("No usable Xcode iOS SDK is installed.");
  return selected;
}

async function devicectlJson(args, toolEnvironment) {
  const { stdout } = await execFileAsync("xcrun", ["devicectl", ...args, "--json-output", "-"], {
    env: toolEnvironment,
    maxBuffer: 64 * 1024 * 1024,
    timeout: 120_000
  });
  return JSON.parse(stdout);
}

async function configurationProfileStatus(deviceIdentifier, toolEnvironment) {
  try {
    const result = await devicectlJson(["device", "profile", "list", "--device", deviceIdentifier, "--type", "configuration"], toolEnvironment);
    return {
      available: true,
      detail: "",
      profiles: result.result?.configurationProfiles || []
    };
  } catch (error) {
    const detail = [error?.message, error?.stderr, error?.stdout].filter(Boolean).join("\n");
    if (!isUnsupportedConfigurationProfileError(detail)) {
      throw error;
    }
    return {
      available: false,
      detail: "CoreDevice does not support configuration-profile inspection for this device.",
      profiles: []
    };
  }
}

async function removeObsoleteConfigurationProfiles(deviceIdentifier, toolEnvironment) {
  for (const profileIdentifier of OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS) {
    try {
      await execFileAsync("xcrun", [
        "devicectl", "device", "profile", "remove",
        "--device", deviceIdentifier,
        profileIdentifier,
        "--type", "configuration",
        "--force-removal"
      ], {
        env: toolEnvironment,
        maxBuffer: 16 * 1024 * 1024,
        timeout: 120_000
      });
      console.log(`Removed obsolete configuration profile ${profileIdentifier}.`);
    } catch (error) {
      const detail = [error?.message, error?.stderr, error?.stdout].filter(Boolean).join("\n");
      if (isMissingConfigurationProfileError(detail)) continue;
      if (isUnsupportedConfigurationProfileError(detail)) {
        throw new Error(`Cannot verify removal of ${profileIdentifier}: CoreDevice does not support configuration-profile management for this device. The fixed YouTube app was not installed; remove the retired profile through a supported supervised-management path and rerun status before updating.`, { cause: error });
      }
      throw error;
    }
  }
  const verification = await configurationProfileStatus(deviceIdentifier, toolEnvironment);
  if (!verification.available) {
    throw new Error(`Cannot verify retired-profile removal: ${verification.detail}. The fixed YouTube app was not installed.`);
  }
  const remaining = verification.profiles
    .filter((profile) => OBSOLETE_CONFIGURATION_PROFILE_IDENTIFIERS.has(profile.identifier))
    .map((profile) => profile.identifier);
  if (remaining.length) {
    throw new Error(`Retired configuration profiles remain after explicit removal: ${remaining.join(", ")}. The fixed YouTube app was not installed.`);
  }
}

function isUnsupportedConfigurationProfileError(detail) {
  return /configuration profile management[\s\S]*not supported|com\.apple\.coredevice\.feature\.configurationprofiles/iu.test(String(detail || ""));
}

function isMissingConfigurationProfileError(detail) {
  return /(?:configuration )?profile[^\n]*(?:not found|does not exist)|no (?:configuration )?profile[^\n]*(?:found|matches)/iu.test(String(detail || ""));
}

function profileName(profile) {
  return String(profile.name || profile.displayName || profile.identifier || "installed");
}

async function readReceipt(deviceId) {
  const path = receiptPath(deviceId);
  try { return JSON.parse(await readFile(path, "utf8")); }
  catch { return null; }
}

async function writeReceipt(deviceId, value) {
  const path = receiptPath(deviceId);
  await mkdir(dirname(path), { recursive: true });
  await atomicJsonWrite(path, value);
}

function receiptPath(deviceId) {
  const safe = String(deviceId).replace(/[^A-Za-z0-9._-]/g, "_");
  return join(MAINTENANCE_ROOT, "data", "ios-phone-deployments", `${safe}.json`);
}

async function atomicJsonWrite(path, value) {
  await mkdir(dirname(path), { recursive: true });
  const temporary = `${path}.${process.pid}.tmp`;
  await writeFile(temporary, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600 });
  await rename(temporary, path);
}

async function importFresh(path) {
  await access(path);
  return await import(`${pathToFileURL(path).href}?v=${Date.now()}-${Math.random()}`);
}

async function isFile(path) {
  const value = await stat(path).catch(() => null);
  return Boolean(value?.isFile());
}

function sha256(value) {
  return createHash("sha256").update(value).digest("hex");
}

function phoneProgress(stage, label, detail = "") {
  if (process.env.VIGIL_TERMINAL_UPDATE === "1") {
    console.log(`@@vigil-update ${JSON.stringify({ stage, label, detail })}`);
  }
}

async function runQuiet(command, args, options = {}) {
  await execFileAsync(command, args, { cwd: options.cwd || ROOT, env: options.env || process.env, timeout: 120_000, maxBuffer: 16 * 1024 * 1024 });
}

function run(command, args, options = {}) {
  return new Promise((resolveRun, rejectRun) => {
    const child = spawn(command, args, { cwd: options.cwd || ROOT, env: options.env || process.env, stdio: "inherit" });
    child.once("error", rejectRun);
    child.once("exit", (code, signal) => {
      if (signal) rejectRun(new Error(`${command} ended after ${signal}`));
      else if (code) rejectRun(new Error(`${command} exited with code ${code}`));
      else resolveRun();
    });
  });
}

function printHelp() {
  console.log(`Usage: node scripts/ios-phone-suite.mjs <command> [options]

Commands:
  status       Read-only source, app, profile, and policy delivery status (default)
  check        Status with a nonzero exit when drift exists
  audit        Build and validate Normal, Soft Lock, Full Brick, and Panic profiles
  update       Bump when needed, audit, build, install, sync policy, and verify
  renew        Renew due signing using only the last verified phone sources
  develop      Safely update the Personal YouTube companion and matching supervised policy
  bump [kind]  Bump patch, minor, or major only when phone inputs changed
  fingerprint  Print the current phone implementation fingerprint

Options:
  --push-notifications off|development|production  Optional paid-team push signing; default preserves the receipt, initially off
  --app NAME   Any social service alias updates the same combined Vigil Social app
  --device ID  Select a CoreDevice UUID, UDID, or device name
  --edition NAME  Select personal or enhanced (default: persisted edition, initially personal)
  --server URL Vigil server used for live state and policy (default ${DEFAULT_SERVER})
  --no-policy  Rejected; updates always verify the app and supervised policy together
  --allow-edition-downgrade  Explicitly permit Enhanced-to-Personal replacement
  --replace-legacy  Remove obsolete Sentinel/Browser/Social/Snapchat apps and retired launcher/YouTube Web Clip profiles
  --force      Bump the release and reinstall even if phone inputs are unchanged
  --refresh-policy   Reapply the current signed supervised policy
  --verify-services  Open and verify all eight services during the update
  --json       JSON output for fingerprint`);
}
