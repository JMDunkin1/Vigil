import { createHash } from "node:crypto";
import { lookup } from "node:dns/promises";
import { readFileSync } from "node:fs";
import { access, readdir, rm, stat } from "node:fs/promises";
import type { IncomingHttpHeaders } from "node:http";
import { request as httpsRequest } from "node:https";
import { isIP } from "node:net";
import type { LookupFunction } from "node:net";
import { basename, dirname, join, resolve } from "node:path";
import { Worker } from "node:worker_threads";
import type { FeedReport } from "./adultBlocklistFeeds.js";
import {
  buildPhoneBlocklistArtifact,
  writePhoneBlocklistArtifactAtomically,
  type PhoneBlocklistArtifact,
  type PhoneBlocklistMetadata
} from "./adultBlocklistPhoneArtifact.js";
import {
  DEFAULT_ADULT_BLOCKLIST_PRELOAD_LIMIT,
  DEFAULT_ADULT_BLOCKLIST_SOURCE_ID,
  DEFAULT_EXPLICIT_BLOCKED_SITES
} from "./defaults.js";
import { DATA_DIR, registerPersistenceRollback } from "./store.js";
import { writeFileAtomically } from "./snapshotFiles.js";
import type { AdultBlocklistSourceSnapshot, VigilState, UnknownRecord } from "./types.js";

export const ADULT_BLOCKLIST_SNAPSHOT_PATH = join(DATA_DIR, "adult-blocklist.json");
export const ADULT_BLOCKLIST_PREVIOUS_SNAPSHOT_PATH = join(DATA_DIR, "adult-blocklist.previous.json");
export const ADULT_BLOCKLIST_PHONE_ARTIFACT_PATH = join(DATA_DIR, "adult-blocklist.sdi");
const VERSIONED_SNAPSHOT_PATTERN = /^adult-blocklist\.([a-f0-9]{64})\.json$/;
export const ADULT_BLOCKLIST_CUSTOM_SOURCE_ID = "custom";
export const ADULT_BLOCKLIST_BROWSER_SITE_RULE_LIMIT = 1_000;
const SNAPSHOT_VERSION = 2;
const FETCH_TIMEOUT_MS = 45_000;
const MAX_FETCH_BYTES = 32 * 1024 * 1024;
const MAX_REDIRECTS = 3;
const MIN_REFRESH_DOMAINS = 1000;
const IANA_TLD_REGISTRY_URL = "https://data.iana.org/TLD/tlds-alpha-by-domain.txt";
const IANA_TLD_FETCH_TIMEOUT_MS = 8_000;
const IANA_TLD_MAX_BYTES = 128 * 1024;
const BUILT_IN_EXPLICIT_SOURCE_ID = "vigil-explicit";
const BUILT_IN_EXPLICIT_SOURCE_LABEL = "Vigil built-in explicit sites";
const BUILT_IN_EXPLICIT_DOMAIN_SET = new Set(
  DEFAULT_EXPLICIT_BLOCKED_SITES.map(normalizeAdultDomain).filter(Boolean)
);

export interface AdultBlocklistSource extends AdultBlocklistSourceSnapshot {
  format: "domains" | "hosts";
}

interface AdultBlocklistSnapshot {
  version: number;
  generatedAt: string;
  domainCount: number;
  hash: string;
  source: AdultBlocklistSourceSnapshot;
  audit?: AdultBlocklistQualityAudit;
  feeds?: FeedReport[];
  preloadOrder?: string[];
  domains: string[];
}

export interface AdultBlocklistQualityAudit {
  candidateLineCount: number;
  invalidLineCount: number;
  normalizedLineCount: number;
  normalizedDomainCount: number;
  exactDuplicateCount: number;
  suffixRedundantCount: number;
  compactedDomainCount: number;
  tldRegistryChecked: boolean;
  unrecognizedTldCount: number;
  unrecognizedTldExamples: string[];
}

export interface AdultBlocklistRefreshPreparation {
  attemptedAt: string;
  baseHash?: string;
  added?: number;
  feeds?: FeedReport[];
  phone?: { allowlist: string; artifact: PhoneBlocklistArtifact };
  source: AdultBlocklistSourceSnapshot;
  snapshot: AdultBlocklistSnapshot | null;
  error: Error | null;
}

export interface AdultBlocklistResolvedAddress {
  address: string;
  family: 4 | 6;
}

export interface AdultBlocklistPinnedResponse {
  statusCode: number;
  headers: IncomingHttpHeaders;
  body: AsyncIterable<unknown>;
  destroy: () => void;
}

export interface AdultBlocklistFetchTestHooks {
  resolve?: (hostname: string) => Promise<AdultBlocklistResolvedAddress[]>;
  request?: (
    url: URL,
    address: AdultBlocklistResolvedAddress,
    signal: AbortSignal
  ) => Promise<AdultBlocklistPinnedResponse>;
  timeoutMs?: number;
  maxBytes?: number;
  maxRedirects?: number;
  buildPhoneArtifact?: typeof buildPhoneBlocklistArtifact;
  ianaTldRegistryText?: string | null;
}

export interface AdultBlocklistMatch extends UnknownRecord {
  id: "adult-blocklist";
  label: string;
  hostname: string;
  domain: string;
  sourceId: string;
  sourceLabel: string;
}

export const ADULT_BLOCKLIST_SOURCES: AdultBlocklistSource[] = [
  {
    id: "blocklistproject-porn",
    label: "Vigil combined adult blocklist",
    url: "https://blocklistproject.github.io/Lists/porn.txt",
    homepage: "https://github.com/blocklistproject/Lists",
    license: "Multiple (see UPDATING.md)",
    format: "hosts"
  },
  {
    id: "hagezi-nsfw",
    label: "HaGeZi NSFW",
    url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/nsfw-onlydomains.txt",
    homepage: "https://github.com/hagezi/dns-blocklists",
    license: "GPL-3.0",
    format: "domains"
  },
  {
    id: "stevenblack-porn",
    label: "StevenBlack porn hosts",
    url: "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/porn/hosts",
    homepage: "https://github.com/StevenBlack/hosts",
    license: "MIT",
    format: "hosts"
  },
  {
    id: "shadowwhisperer-adult",
    label: "ShadowWhisperer Adult",
    url: "https://raw.githubusercontent.com/ShadowWhisperer/BlockLists/master/Lists/Adult",
    homepage: "https://github.com/ShadowWhisperer/BlockLists",
    license: "Unlicense",
    format: "domains"
  }
];

let runtimeSnapshot: AdultBlocklistSnapshot | null = null;
let runtimeSnapshotPath: string | null = null;
let runtimeDomainViewCache: {
  snapshot: AdultBlocklistSnapshot;
  allowlistKey: string;
  allowlist: string[];
  activeCount: number;
  preloads: Map<number, string[]>;
} | null = null;
const diskSnapshotCache = new Map<string, AdultBlocklistSnapshot | null>();

export function adultBlocklistEnabled(state: VigilState): boolean {
  return state.settings?.adultBlocklistEnabled !== false;
}

export function adultBlocklistSnapshotRequiredButUnavailable(state: VigilState): boolean {
  return Boolean(adultBlocklistEnabled(state)
    && (state.adultBlocklist?.hash || state.adultBlocklist?.snapshotPath)
    && !loadSelectedAdultBlocklistSnapshotSync(state));
}

export function adultBlocklistSource(state: VigilState): AdultBlocklistSource {
  const requested = String(state.settings?.adultBlocklistSourceId || DEFAULT_ADULT_BLOCKLIST_SOURCE_ID).trim();
  if (requested === ADULT_BLOCKLIST_CUSTOM_SOURCE_ID) {
    return {
      id: ADULT_BLOCKLIST_CUSTOM_SOURCE_ID,
      label: "Custom adult blocklist",
      url: String(state.settings.adultBlocklistCustomUrl || "").trim(),
      homepage: "",
      license: "Custom",
      format: "domains"
    };
  }
  return ADULT_BLOCKLIST_SOURCES.find((source) => source.id === requested)
    || ADULT_BLOCKLIST_SOURCES.find((source) => source.id === DEFAULT_ADULT_BLOCKLIST_SOURCE_ID)
    || ADULT_BLOCKLIST_SOURCES[0];
}

export function invalidateAdultBlocklistIfSourceChanged(state: VigilState, previousSource: AdultBlocklistSourceSnapshot | null): boolean {
  if (adultBlocklistSourceMatches(previousSource, adultBlocklistSource(state))) return false;
  // Selecting a source is only a request for the next refresh. The verified
  // live snapshot and its phone artifact remain authoritative until a fetched
  // replacement passes all validation and commits. Preserve provenance for
  // legacy snapshots which were loaded before their state metadata was saved.
  const retained = previousSource && loadAdultBlocklistSnapshotForSourceSync(state, previousSource);
  if (retained && (!state.adultBlocklist.hash || !state.adultBlocklist.source || !state.adultBlocklist.snapshotPath)) {
    state.adultBlocklist.domainCount = retained.domains.length;
    state.adultBlocklist.activeDomainCount = activeDomainCount(state, retained.domains);
    state.adultBlocklist.hash = retained.hash;
    state.adultBlocklist.snapshotPath = runtimeSnapshotPath || ADULT_BLOCKLIST_SNAPSHOT_PATH;
    state.adultBlocklist.lastRefreshAt = retained.generatedAt;
    state.adultBlocklist.source = retained.source;
  }
  state.adultBlocklist.lastAttemptAt = null;
  state.adultBlocklist.lastError = "";
  return true;
}

export function clearAdultBlocklistSnapshotState(state: VigilState): void {
  clearAdultBlocklistCache();
  state.adultBlocklist.domainCount = 0;
  state.adultBlocklist.activeDomainCount = 0;
  state.adultBlocklist.hash = "";
  state.adultBlocklist.snapshotPath = "";
  state.adultBlocklist.lastAttemptAt = null;
  state.adultBlocklist.lastRefreshAt = null;
  state.adultBlocklist.lastError = "";
  state.adultBlocklist.source = null;
}

// The updater has no source, exception or settings input. A pending selection
// can only be applied through the normal protected refresh route.
export function canExtendAdultBlocklist(state: VigilState): boolean {
  const selected = adultBlocklistSource(state);
  return adultBlocklistEnabled(state)
    && (state.settings.adultBlocklistSourceId || DEFAULT_ADULT_BLOCKLIST_SOURCE_ID) === DEFAULT_ADULT_BLOCKLIST_SOURCE_ID
    && (!state.adultBlocklist.source || adultBlocklistSourceMatches(state.adultBlocklist.source, selected))
    && !adultBlocklistSnapshotRequiredButUnavailable(state);
}

export async function refreshAdultBlocklist(
  state: VigilState,
  now = new Date(),
  hooks: AdultBlocklistFetchTestHooks = {}
) {
  return await commitAdultBlocklistRefresh(state, await prepareAdultBlocklistRefresh(state, now, hooks), hooks);
}

export async function prepareAdultBlocklistRefresh(
  state: VigilState,
  now = new Date(),
  hooks: AdultBlocklistFetchTestHooks = {}
): Promise<AdultBlocklistRefreshPreparation> {
  const source = adultBlocklistSource(state);
  const attemptedAt = now.toISOString();
  try {
    const previous = loadSelectedAdultBlocklistSnapshotSync(state);
    if (source.id === DEFAULT_ADULT_BLOCKLIST_SOURCE_ID) {
      if (!previous && (state.adultBlocklist.hash || state.adultBlocklist.snapshotPath || state.adultBlocklist.domainCount)) {
        throw new Error("Cannot extend a missing or unverified committed blocklist.");
      }
      const input: AdultFeedInput = {
        source: sourceSnapshot(source), attemptedAt,
        previous: previous?.domains || [], feeds: previous?.feeds || [],
        allowlist: normalizeAdultDomainList(state.adultBlocklist.allowlist),
        preloadOrder: adultBlocklistPreloadDomains(state, { limit: ADULT_BLOCKLIST_BROWSER_SITE_RULE_LIMIT })
      };
      const result = hooks.request || hooks.resolve
        ? await prepareAdultFeedUnion(input, hooks)
        : await runAdultFeedWorker(input);
      return { ...result, baseHash: previous?.hash || "" };
    }
    const text = await fetchSourceText(source.url, hooks);
    const tldRegistryText = await fetchIanaTldRegistryText(hooks);
    const analyzed = analyzeAdultBlocklistText(text, tldRegistryText);
    if (analyzed.audit.normalizedDomainCount < MIN_REFRESH_DOMAINS) {
      throw new Error(`Adult blocklist refresh returned only ${analyzed.audit.normalizedDomainCount} usable domains; ${MIN_REFRESH_DOMAINS} are required for ${source.label}.`);
    }
    // A deliberate protected source switch keeps its existing replacement semantics.
    const retain = previous && adultBlocklistSourceMatches(previous.source, source);
    const domains = retain ? uniqueDomains([...previous.domains, ...analyzed.domains]) : analyzed.domains;
    if (retain) {
      analyzed.audit.candidateLineCount += previous.domains.length;
      analyzed.audit.normalizedLineCount += previous.domains.length;
      analyzed.audit.normalizedDomainCount = domains.length + analyzed.audit.suffixRedundantCount;
      analyzed.audit.exactDuplicateCount = analyzed.audit.normalizedLineCount - analyzed.audit.normalizedDomainCount;
      analyzed.audit.compactedDomainCount = domains.length;
    }
    const hash = domainHash(domains);
    const snapshot: AdultBlocklistSnapshot = {
      version: SNAPSHOT_VERSION,
      generatedAt: attemptedAt,
      domainCount: domains.length,
      hash,
      source: sourceSnapshot(source),
      audit: analyzed.audit,
      domains
    };
    return { attemptedAt, source: sourceSnapshot(source), snapshot, error: null, baseHash: previous?.hash || "" };
  } catch (error) {
    return {
      attemptedAt,
      source: sourceSnapshot(source),
      snapshot: null,
      error: error instanceof Error ? error : new Error(String(error))
    };
  }
}

interface AdultFeedInput {
  source: AdultBlocklistSourceSnapshot;
  attemptedAt: string;
  previous: string[];
  feeds: FeedReport[];
  allowlist: string[];
  preloadOrder: string[];
}

// Parsing millions of rows and encoding the index must not stall the enforcement loop.
let feedWorkerActive = false;
async function runAdultFeedWorker(input: AdultFeedInput): Promise<AdultBlocklistRefreshPreparation> {
  if (feedWorkerActive) throw new Error("A blocklist refresh is already running.");
  feedWorkerActive = true;
  try {
    return await new Promise<AdultBlocklistRefreshPreparation>((resolve, reject) => {
      // Worker threads need a real file path in both signed Mac package layouts.
      const moduleUrl = import.meta.url.replace("/app.asar/", "/app.asar.unpacked/");
      const worker = new Worker(new URL("./adultBlocklistFeedWorker.js", moduleUrl), { workerData: input });
      worker.once("message", resolve);
      worker.once("error", reject);
      worker.once("exit", code => reject(new Error(`Blocklist worker exited without a result (${code}).`)));
    });
  } finally {
    feedWorkerActive = false;
  }
}

export async function prepareAdultFeedUnion(
  input: AdultFeedInput, hooks: AdultBlocklistFetchTestHooks = {}
): Promise<AdultBlocklistRefreshPreparation> {
  const { mergeAdultFeeds } = await import("./adultBlocklistFeeds.js");
  const { previous, source, attemptedAt, allowlist } = input;
  const { domains, reports: feeds, covered } = await mergeAdultFeeds(previous, input.feeds,
    (url, etag) => fetchSourceResponse(url, hooks, etag));
  const added = domains.length - previous.length;
  const result = { source, attemptedAt, added, feeds, error: null };
  if (!added) return { ...result, snapshot: null };
  const hash = domainHash(domains);
  const downloaded = feeds.filter(feed => !feed.error && !feed.unchanged);
  const candidateLineCount = downloaded.reduce((total, feed) => total + feed.candidates, previous.length);
  const invalidLineCount = downloaded.reduce((total, feed) => total + feed.rejected, 0);
  const normalizedLineCount = candidateLineCount - invalidLineCount;
  const snapshot = {
    version: SNAPSHOT_VERSION, generatedAt: attemptedAt, domainCount: domains.length, hash, source, domains, feeds,
    preloadOrder: input.preloadOrder.filter(host => domainCollectionHas(domains, host)),
    audit: normalizedQualityAudit({
      candidateLineCount, invalidLineCount, normalizedLineCount,
      exactDuplicateCount: normalizedLineCount - domains.length - covered,
      normalizedDomainCount: domains.length + covered,
      suffixRedundantCount: covered
    }, domains.length)
  };
  const artifact = buildPhoneBlocklistArtifact({
    domains: allowlist.length ? domains.filter(host => !allowlist.some(rule => hostMatchesDomain(host, rule))) : domains,
    sourceDomainCount: domains.length + covered, snapshotHash: hash, generatedAt: attemptedAt, source
  });
  return { ...result, snapshot, phone: { allowlist: allowlist.join("\n"), artifact } };
}

const preparedArtifacts = new WeakMap<AdultBlocklistSnapshot, NonNullable<AdultBlocklistRefreshPreparation["phone"]>>();

export async function commitAdultBlocklistRefresh(
  state: VigilState,
  preparation: AdultBlocklistRefreshPreparation,
  hooks: AdultBlocklistFetchTestHooks = {}
) {
  if (!adultBlocklistSourceMatches(preparation.source, adultBlocklistSource(state))) {
    throw Object.assign(new Error("Adult blocklist source changed while the refresh was in progress."), { status: 409 });
  }
  if (preparation.baseHash !== undefined && preparation.baseHash !== (loadSelectedAdultBlocklistSnapshotSync(state)?.hash || "")) {
    throw Object.assign(new Error("Adult blocklist changed during refresh. Retry against the current snapshot."), { status: 409 });
  }
  if (preparation.added !== undefined && preparation.snapshot) {
    const previous = loadSelectedAdultBlocklistSnapshotSync(state)?.domains || [];
    const next = preparation.snapshot.domains;
    // Both arrays use the same ASCII order as binary host lookup. Reject even
    // a single lost entry, including a child now covered by a broader parent.
    let index = 0;
    for (const domain of next) {
      if (domain === previous[index]) index++;
    }
    if (index !== previous.length || next.length !== previous.length + preparation.added) {
      throw new Error("Adult blocklist extension would lose an existing entry.");
    }
  }
  state.adultBlocklist.lastAttemptAt = preparation.attemptedAt;
  state.adultBlocklist.lastError = "";
  try {
    if (preparation.error) throw preparation.error;
    if (preparation.added === 0 && preparation.baseHash) return adultBlocklistSummary(state);
    const snapshot = preparation.snapshot;
    if (!snapshot) throw new Error("Adult blocklist refresh did not produce a snapshot.");
    const snapshotPath = adultBlocklistSnapshotPath(snapshot);
    const allowlist = normalizeAdultDomainList(state.adultBlocklist.allowlist).join("\n");
    const prepared = preparation.phone?.allowlist === allowlist && !hooks.buildPhoneArtifact
      ? preparation.phone.artifact : null;
    const artifact = prepared || (hooks.buildPhoneArtifact || buildPhoneBlocklistArtifact)({
      domains: activeAdultBlocklistDomains(state, snapshot.domains),
      sourceDomainCount: snapshot.audit?.normalizedDomainCount || snapshot.domains.length,
      snapshotHash: snapshot.hash,
      generatedAt: snapshot.generatedAt,
      source: snapshot.source
    });
    preparedArtifacts.set(snapshot, { allowlist, artifact });
    const snapshotExisted = await access(snapshotPath).then(() => true, () => false);
    await writeAdultBlocklistSnapshot(snapshot, snapshotPath);
    if (!snapshotExisted) {
      registerPersistenceRollback(async () => {
        await rm(snapshotPath, { force: true });
        clearAdultBlocklistCache();
      });
    }
    setRuntimeSnapshot(snapshot, snapshotPath);
    state.adultBlocklist.domainCount = snapshot.domains.length;
    state.adultBlocklist.activeDomainCount = activeDomainCount(state, snapshot.domains);
    state.adultBlocklist.hash = snapshot.hash;
    state.adultBlocklist.snapshotPath = snapshotPath;
    state.adultBlocklist.lastRefreshAt = preparation.attemptedAt;
    state.adultBlocklist.source = preparation.source;
    return adultBlocklistSummary(state);
  } catch (error) {
    state.adultBlocklist.lastError = simplifyError(error);
    throw error;
  }
}

export function parseAdultBlocklistDomains(text: unknown): string[] {
  const seen = new Set<string>();
  const output: string[] = [];
  for (const rawLine of String(text || "").split(/\r?\n/)) {
    const domain = normalizeAdultDomain(rawLine);
    if (!domain || seen.has(domain)) continue;
    seen.add(domain);
    output.push(domain);
  }
  return output.sort((a, b) => a.localeCompare(b));
}

export function compactAdultBlocklistDomains(values: readonly string[]): { domains: string[]; removedCount: number } {
  const domains = uniqueDomains(values.map(normalizeAdultDomain).filter(Boolean));
  const domainSet = new Set(domains);
  const compacted = domains.filter((domain) => {
    const labels = domain.split(".");
    for (let index = 1; index < labels.length - 1; index += 1) {
      if (domainSet.has(labels.slice(index).join("."))) return false;
    }
    return true;
  });
  return { domains: compacted, removedCount: domains.length - compacted.length };
}

export function analyzeAdultBlocklistText(
  text: unknown,
  ianaTldRegistryText: string | null = null
): { domains: string[]; audit: AdultBlocklistQualityAudit } {
  const seen = new Set<string>();
  let candidateLineCount = 0;
  let invalidLineCount = 0;
  let normalizedLineCount = 0;
  let exactDuplicateCount = 0;
  for (const rawLine of String(text || "").split(/\r?\n/u)) {
    const trimmed = rawLine.trim();
    if (!trimmed || trimmed.startsWith("#") || trimmed.startsWith("!") || trimmed.startsWith("[")) continue;
    candidateLineCount += 1;
    const domain = normalizeAdultDomain(rawLine);
    if (!domain) {
      invalidLineCount += 1;
      continue;
    }
    normalizedLineCount += 1;
    if (seen.has(domain)) exactDuplicateCount += 1;
    else seen.add(domain);
  }
  const normalizedDomains = [...seen].sort((left, right) => left.localeCompare(right));
  const compacted = compactAdultBlocklistDomains(normalizedDomains);
  const registry = parseIanaTldRegistry(ianaTldRegistryText);
  const unrecognizedTldDomains = registry
    ? normalizedDomains.filter((domain) => !registry.has(domain.split(".").at(-1) || ""))
    : [];
  return {
    domains: compacted.domains,
    audit: {
      candidateLineCount,
      invalidLineCount,
      normalizedLineCount,
      normalizedDomainCount: normalizedDomains.length,
      exactDuplicateCount,
      suffixRedundantCount: compacted.removedCount,
      compactedDomainCount: compacted.domains.length,
      tldRegistryChecked: Boolean(registry),
      unrecognizedTldCount: unrecognizedTldDomains.length,
      unrecognizedTldExamples: unrecognizedTldDomains.slice(0, 10)
    }
  };
}

export function normalizeAdultDomain(value: unknown): string {
  let text = String(value || "")
    .trim()
    .toLowerCase()
    .replace(/\r/g, "");
  if (!text || text.startsWith("#") || text.startsWith("!") || text.startsWith("[")) return "";
  text = text.replace(/\s+#.*$/, "").replace(/\s+!.*$/, "");
  const first = text.split(/\s+/).find((part) => part && !isHostsSink(part)) || "";
  text = first
    .replace(/^address=\//, "")
    .replace(/^server=\//, "")
    .replace(/^local=\//, "")
    .replace(/^domain:/, "")
    .replace(/^full:/, "")
    .replace(/^regexp:/, "")
    .replace(/^include:/, "")
    .replace(/^\|\|/, "")
    .replace(/^\*\./, "")
    .replace(/^@@\|\|/, "")
    .replace(/\^$/, "")
    .replace(/\/$/, "");
  if (!text || text.includes("*") || text.includes("$") || text.includes("[") || text.includes("]")) return "";
  try {
    const parsed = text.includes("://") ? new URL(text) : null;
    if (parsed) text = parsed.hostname;
  } catch {
    // Fall through to host/path stripping.
  }
  text = text
    .replace(/^https?:\/\//, "")
    .replace(/^www\./, "")
    .split("/")[0]
    .split(":")[0]
    .replace(/\.$/, "");
  if (!isPublicDomain(text)) return "";
  return text;
}

export function normalizeAdultDomainList(values: unknown): string[] {
  const source = Array.isArray(values) ? values : String(values || "").split(/\r?\n|,/);
  return [...new Set(source.map(normalizeAdultDomain).filter(Boolean))].sort((a, b) => a.localeCompare(b));
}

export function matchAdultBlocklistHost(state: VigilState, value: unknown): AdultBlocklistMatch | null {
  if (!adultBlocklistEnabled(state)) return null;
  const hostname = normalizeAdultDomain(value);
  if (!hostname || adultBlocklistAllowsHost(state, hostname)) return null;
  const builtInDomain = matchingDomain(hostname, BUILT_IN_EXPLICIT_DOMAIN_SET);
  if (builtInDomain) {
    return {
      id: "adult-blocklist",
      label: "Adult blocklist",
      hostname,
      domain: builtInDomain,
      sourceId: BUILT_IN_EXPLICIT_SOURCE_ID,
      sourceLabel: BUILT_IN_EXPLICIT_SOURCE_LABEL
    };
  }
  const snapshot = loadSelectedAdultBlocklistSnapshotSync(state);
  if (!snapshot?.domains.length) return null;
  const domain = matchingDomain(hostname, snapshot.domains);
  if (!domain) return null;
  return {
    id: "adult-blocklist",
    label: "Adult blocklist",
    hostname,
    domain,
    sourceId: snapshot.source.id,
    sourceLabel: snapshot.source.label
  };
}

export function adultBlocklistPreloadDomains(state: VigilState, options: { limit?: number } = {}): string[] {
  if (!adultBlocklistEnabled(state)) return [];
  const limit = adultBlocklistPreloadLimit(state, options.limit);
  if (limit <= 0) return [];
  const snapshot = loadSelectedAdultBlocklistSnapshotSync(state);
  const view = snapshot ? runtimeDomainView(state, snapshot) : null;
  const cached = view?.preloads.get(limit);
  if (cached) return [...cached];

  const allowlist = view?.allowlist || normalizeAdultDomainList(state.adultBlocklist?.allowlist || []);
  const output: string[] = [];
  const seen = new Set<string>();
  const append = (domain: string) => {
    if (!domain || seen.has(domain) || adultBlocklistAllowsHost(state, domain, allowlist)) return;
    seen.add(domain);
    output.push(domain);
  };
  for (const domain of DEFAULT_EXPLICIT_BLOCKED_SITES.map(normalizeAdultDomain).filter(Boolean)) {
    append(domain);
    if (output.length >= limit) break;
  }
  // Keep the existing limited browser and supervised-policy slots stable across additions.
  if (output.length < limit) {
    for (const domain of snapshot?.preloadOrder || []) {
      append(domain);
      if (output.length >= limit) break;
    }
  }
  if (output.length < limit) {
    for (const domain of snapshot?.domains || []) {
      append(domain);
      if (output.length >= limit) break;
    }
  }
  view?.preloads.set(limit, output);
  return [...output];
}

export function adultBlocklistSummary(state: VigilState) {
  const selected = adultBlocklistSource(state);
  const snapshot = loadSelectedAdultBlocklistSnapshotSync(state);
  const storedSourceMatches = adultBlocklistSourceMatches(state.adultBlocklist?.source, selected);
  const stored = state.adultBlocklist;
  const availableSnapshots = snapshot && storedSourceMatches
    ? [snapshot]
    : availableAdultBlocklistSnapshotsSync(state);
  const domains = snapshot?.domains || [];
  const domainCount = snapshot?.domainCount || stored?.domainCount || 0;
  const activeCount = snapshot ? activeDomainCount(state, domains) : stored?.activeDomainCount || 0;
  const hash = snapshot?.hash || stored?.hash || "";
  const current = Boolean(snapshot && stored?.hash && snapshot.hash === stored.hash
    && adultBlocklistSourceMatches(snapshot.source, selected));
  const selectedSourceSnapshots = availableSnapshots.filter((item) => adultBlocklistSourceMatches(item.source, selected));
  const sourceMismatch = Boolean(
    (state.adultBlocklist?.source && !storedSourceMatches)
    || (!snapshot && selectedSourceSnapshots.length && state.adultBlocklist?.hash)
    || (!selectedSourceSnapshots.length && availableSnapshots.length)
  );
  return {
    enabled: adultBlocklistEnabled(state),
    ready: adultBlocklistEnabled(state) && Boolean(snapshot) && activeCount > 0,
    current,
    stale: adultBlocklistEnabled(state) && sourceMismatch,
    selectedSourceId: selected.id,
    selectedSourceLabel: selected.label,
    selectedSourceUrl: selected.url,
    selectedSourceLicense: selected.license,
    sources: [
      ...ADULT_BLOCKLIST_SOURCES,
      {
        id: ADULT_BLOCKLIST_CUSTOM_SOURCE_ID,
        label: "Custom URL",
        url: state.settings?.adultBlocklistCustomUrl || "",
        homepage: "",
        license: "Custom",
        format: "domains"
      }
    ],
    allowlist: snapshot
      ? [...runtimeDomainView(state, snapshot).allowlist]
      : normalizeAdultDomainList(state.adultBlocklist?.allowlist || []),
    allowlistCount: snapshot
      ? runtimeDomainView(state, snapshot).allowlist.length
      : normalizeAdultDomainList(state.adultBlocklist?.allowlist || []).length,
    domainCount,
    sourceDomainCount: snapshot?.audit?.normalizedDomainCount || domainCount,
    activeDomainCount: activeCount,
    qualityAudit: snapshot?.audit || null,
    feeds: snapshot?.feeds || [],
    preloadLimit: adultBlocklistPreloadLimit(state),
    preloadedDomainCount: adultBlocklistPreloadDomains(state).length,
    hash,
    shortHash: hash ? hash.slice(0, 16) : "",
    snapshotPath: snapshot ? (runtimeSnapshotPath || stored?.snapshotPath || ADULT_BLOCKLIST_SNAPSHOT_PATH) : stored?.snapshotPath || "",
    lastAttemptAt: stored?.lastAttemptAt || null,
    lastRefreshAt: snapshot?.generatedAt || stored?.lastRefreshAt || null,
    lastError: state.adultBlocklist?.lastError || "",
    source: snapshot?.source || stored?.source || null,
    detail: adultBlocklistDetail({
      hasSnapshot: Boolean(snapshot),
      enabled: adultBlocklistEnabled(state),
      activeCount,
      error: state.adultBlocklist?.lastError || "",
      current,
      sourceMismatch
    })
  };
}

export function setAdultBlocklistDomainsForTest(domains: string[], source: Partial<AdultBlocklistSourceSnapshot> = {}): void {
  clearAdultBlocklistCache();
  setRuntimeSnapshot(testSnapshot(domains, source, "2026-01-01T00:00:00.000Z"));
}

export function setAdultBlocklistSnapshotCandidatesForTest(
  currentDomains: string[],
  previousDomains: string[],
  source: Partial<AdultBlocklistSourceSnapshot> = {}
): { currentHash: string; currentPath: string; previousHash: string; previousPath: string } {
  clearAdultBlocklistCache();
  const current = testSnapshot(currentDomains, source, "2026-01-02T00:00:00.000Z");
  const previous = testSnapshot(previousDomains, source, "2026-01-01T00:00:00.000Z");
  const currentPath = adultBlocklistSnapshotPath(current);
  const previousPath = adultBlocklistSnapshotPath(previous);
  diskSnapshotCache.set(currentPath, current);
  diskSnapshotCache.set(previousPath, previous);
  return { currentHash: current.hash, currentPath, previousHash: previous.hash, previousPath };
}

export function clearAdultBlocklistCacheForTest(): void {
  clearAdultBlocklistCache();
}

export async function finalizeAdultBlocklistSnapshot(state: VigilState): Promise<void> {
  const selectedPath = trustedAdultBlocklistSnapshotPath(state.adultBlocklist?.snapshotPath || "");
  if (!selectedPath || !VERSIONED_SNAPSHOT_PATTERN.test(basename(selectedPath))) return;
  let names: string[];
  try {
    names = await readdir(DATA_DIR);
  } catch {
    return;
  }

  const stale = await Promise.all(names
    .filter((name) => VERSIONED_SNAPSHOT_PATTERN.test(name))
    .map(async (name) => {
      const path = join(DATA_DIR, name);
      if (resolve(path) === resolve(selectedPath)) return null;
      try {
        return { path, modifiedAt: (await stat(path)).mtimeMs };
      } catch {
        return null;
      }
    }));
  const removable = stale
    .filter((item): item is { path: string; modifiedAt: number } => Boolean(item))
    .sort((left, right) => right.modifiedAt - left.modifiedAt)
    .slice(1);
  await Promise.all(removable.map(async (item) => {
    await rm(item.path, { force: true }).catch(() => {});
    diskSnapshotCache.delete(item.path);
  }));
}

export async function writeAdultBlocklistPhoneArtifact(
  state: VigilState,
  path = ADULT_BLOCKLIST_PHONE_ARTIFACT_PATH
): Promise<PhoneBlocklistMetadata> {
  const snapshot = loadSelectedAdultBlocklistSnapshotSync(state);
  if (!snapshot) throw new Error("A current adult blocklist snapshot is required before generating the phone artifact.");
  const prepared = preparedArtifacts.get(snapshot);
  const artifact = prepared && prepared.allowlist === normalizeAdultDomainList(state.adultBlocklist.allowlist).join("\n")
    ? prepared.artifact
    : buildPhoneBlocklistArtifact({
      domains: activeAdultBlocklistDomains(state, snapshot.domains),
      sourceDomainCount: snapshot.audit?.normalizedDomainCount || snapshot.domains.length,
      snapshotHash: snapshot.hash,
      generatedAt: snapshot.generatedAt,
      source: snapshot.source
    });
  await writePhoneBlocklistArtifactAtomically(path, artifact);
  preparedArtifacts.delete(snapshot);
  return artifact.metadata;
}

export async function syncAdultBlocklistPhoneArtifact(
  state: VigilState,
  path = ADULT_BLOCKLIST_PHONE_ARTIFACT_PATH
): Promise<PhoneBlocklistMetadata | null> {
  const snapshot = loadSelectedAdultBlocklistSnapshotSync(state);
  if (!snapshot && (state.adultBlocklist?.hash || state.adultBlocklist?.snapshotPath)) {
    throw new Error("The committed adult blocklist snapshot is unavailable; retaining the existing phone artifact until it can be verified.");
  }
  if (!snapshot || !activeAdultBlocklistDomains(state, snapshot.domains).length) {
    await rm(path, { force: true });
    return null;
  }
  return await writeAdultBlocklistPhoneArtifact(state, path);
}

function clearAdultBlocklistCache(): void {
  runtimeSnapshot = null;
  runtimeSnapshotPath = null;
  runtimeDomainViewCache = null;
  diskSnapshotCache.clear();
}

function loadSelectedAdultBlocklistSnapshotSync(state: VigilState): AdultBlocklistSnapshot | null {
  // State records the source of the committed snapshot separately from the
  // source selected for its next refresh. Pending selection must not suspend
  // enforcement, and hash mismatches must never adopt an uncommitted candidate.
  const activeSource = state.adultBlocklist?.hash && state.adultBlocklist.source
    ? state.adultBlocklist.source
    : adultBlocklistSource(state);
  return loadAdultBlocklistSnapshotForSourceSync(state, activeSource);
}

function loadAdultBlocklistSnapshotForSourceSync(state: VigilState, source: AdultBlocklistSourceSnapshot): AdultBlocklistSnapshot | null {
  const expectedHash = state.adultBlocklist?.hash || "";
  if (adultBlocklistSnapshotMatches(runtimeSnapshot, source, expectedHash)) return runtimeSnapshot;

  for (const path of adultBlocklistSnapshotCandidatePaths(state)) {
    const snapshot = loadAdultBlocklistSnapshotSync(path);
    if (!adultBlocklistSnapshotMatches(snapshot, source, expectedHash)) continue;
    setRuntimeSnapshot(snapshot, path);
    return snapshot;
  }
  return null;
}

function adultBlocklistPreloadLimit(state: VigilState, override?: number): number {
  const value = override ?? state.settings?.adultBlocklistPreloadLimit ?? DEFAULT_ADULT_BLOCKLIST_PRELOAD_LIMIT;
  if (!Number.isFinite(Number(value))) return DEFAULT_ADULT_BLOCKLIST_PRELOAD_LIMIT;
  const maximum = override === undefined ? 250 : ADULT_BLOCKLIST_BROWSER_SITE_RULE_LIMIT;
  return Math.max(0, Math.min(maximum, Math.trunc(Number(value))));
}

function activeDomainCount(state: VigilState, domains: string[]): number {
  const snapshot = runtimeSnapshot?.domains === domains ? runtimeSnapshot : null;
  if (snapshot) return runtimeDomainView(state, snapshot).activeCount;
  const allowlist = normalizeAdultDomainList(state.adultBlocklist?.allowlist || []);
  if (!allowlist.length) return domains.length;
  let count = 0;
  for (const domain of domains) {
    if (!adultBlocklistAllowsHost(state, domain, allowlist)) count += 1;
  }
  return count;
}

function activeAdultBlocklistDomains(state: VigilState, domains: string[]): string[] {
  const allowlist = normalizeAdultDomainList(state.adultBlocklist?.allowlist || []);
  if (!allowlist.length) return domains;
  return domains.filter((domain) => !adultBlocklistAllowsHost(state, domain, allowlist));
}

function adultBlocklistAllowsHost(state: VigilState, hostname: string, normalizedAllowlist?: string[]): boolean {
  const allowlist = normalizedAllowlist || normalizeAdultDomainList(state.adultBlocklist?.allowlist || []);
  return allowlist.some((domain) => hostMatchesDomain(hostname, domain));
}

function runtimeDomainView(state: VigilState, snapshot: AdultBlocklistSnapshot) {
  const allowlist = normalizeAdultDomainList(state.adultBlocklist?.allowlist || []);
  const allowlistKey = allowlist.join("\n");
  if (
    runtimeDomainViewCache?.snapshot === snapshot
    && runtimeDomainViewCache.allowlistKey === allowlistKey
  ) return runtimeDomainViewCache;

  let activeCount = snapshot.domains.length;
  if (allowlist.length) {
    activeCount = 0;
    for (const domain of snapshot.domains) {
      if (!adultBlocklistAllowsHost(state, domain, allowlist)) activeCount += 1;
    }
  }
  runtimeDomainViewCache = {
    snapshot,
    allowlistKey,
    allowlist,
    activeCount,
    preloads: new Map()
  };
  return runtimeDomainViewCache;
}

function matchingDomain(hostname: string, domains: ReadonlySet<string> | readonly string[]): string {
  const labels = hostname.split(".");
  for (let index = 0; index < labels.length - 1; index += 1) {
    const candidate = labels.slice(index).join(".");
    if (domainCollectionHas(domains, candidate)) return candidate;
  }
  return "";
}

function domainCollectionHas(domains: ReadonlySet<string> | readonly string[], candidate: string): boolean {
  const set = domains as ReadonlySet<string>;
  if (typeof set.has === "function") return set.has(candidate);
  const sorted = domains as readonly string[];
  let low = 0;
  let high = sorted.length - 1;
  while (low <= high) {
    const middle = (low + high) >>> 1;
    const value = sorted[middle] || "";
    if (value === candidate) return true;
    if (value < candidate) low = middle + 1;
    else high = middle - 1;
  }
  return false;
}

function hostMatchesDomain(hostname: string, domain: string): boolean {
  return hostname === domain || hostname.endsWith(`.${domain}`);
}

async function fetchSourceText(url: string, hooks: AdultBlocklistFetchTestHooks = {}): Promise<string> {
  return (await fetchSourceResponse(url, hooks)).text || "";
}

async function fetchSourceResponse(url: string, hooks: AdultBlocklistFetchTestHooks, etag?: string) {
  if (!String(url || "").trim()) throw new Error("Adult blocklist source URL is empty.");
  const timeoutMs = positiveInteger(hooks.timeoutMs, FETCH_TIMEOUT_MS);
  const maxBytes = positiveInteger(hooks.maxBytes, MAX_FETCH_BYTES);
  const maxRedirects = nonNegativeInteger(hooks.maxRedirects, MAX_REDIRECTS);
  const resolveAddresses = hooks.resolve || resolveAdultBlocklistAddresses;
  const validator = etag && /^(?:W\/)?"[!#-~]{1,200}"$/u.test(etag) ? etag : undefined;
  const requestHop = hooks.request || ((target, address, signal) =>
    requestPinnedAdultBlocklistHop(target, address, signal, target.href === url ? validator : undefined));
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(new Error("Adult blocklist refresh timed out.")), timeoutMs);
  try {
    let currentUrl = new URL(url);
    for (let redirectCount = 0; redirectCount <= maxRedirects; redirectCount += 1) {
      const addresses = await safeAdultBlocklistAddresses(currentUrl, resolveAddresses, controller.signal);
      const response = await requestPinnedAddress(currentUrl, addresses, controller.signal, requestHop);
      if (response.statusCode === 304 && validator && currentUrl.href === url) {
        response.destroy();
        return { text: null, etag: validator };
      }
      if (response.statusCode >= 300 && response.statusCode < 400) {
        const location = firstHeaderValue(response.headers.location);
        response.destroy();
        if (!location || redirectCount === maxRedirects) {
          throw new Error("Adult blocklist refresh exceeded the redirect limit.");
        }
        currentUrl = new URL(location, currentUrl);
        continue;
      }
      if (response.statusCode !== 200) {
        response.destroy();
        throw new Error(`Adult blocklist refresh failed (${response.statusCode}).`);
      }
      return {
        text: await pinnedResponseTextWithLimit(response, maxBytes),
        etag: currentUrl.href === url ? firstHeaderValue(response.headers.etag) : undefined
      };
    }
    throw new Error("Adult blocklist refresh exceeded the redirect limit.");
  } finally {
    clearTimeout(timer);
  }
}

async function fetchIanaTldRegistryText(hooks: AdultBlocklistFetchTestHooks): Promise<string | null> {
  if (hooks.ianaTldRegistryText !== undefined) return hooks.ianaTldRegistryText;
  if (hooks.resolve || hooks.request) return null;
  try {
    return await fetchSourceText(IANA_TLD_REGISTRY_URL, {
      timeoutMs: IANA_TLD_FETCH_TIMEOUT_MS,
      maxBytes: IANA_TLD_MAX_BYTES,
      maxRedirects: 1
    });
  } catch {
    return null;
  }
}

export async function fetchAdultBlocklistSourceTextForTest(
  url: string,
  hooks: AdultBlocklistFetchTestHooks
): Promise<string> {
  return await fetchSourceText(url, hooks);
}

export async function assertSafeAdultBlocklistUrl(url: URL): Promise<void> {
  await safeAdultBlocklistAddresses(url, resolveAdultBlocklistAddresses);
}

async function safeAdultBlocklistAddresses(
  url: URL,
  resolveAddresses: (hostname: string) => Promise<AdultBlocklistResolvedAddress[]>,
  signal?: AbortSignal
): Promise<AdultBlocklistResolvedAddress[]> {
  if (url.protocol !== "https:") throw new Error("Adult blocklist sources must use HTTPS.");
  const hostname = normalizedUrlHostname(url);
  if (!hostname || hostname === "localhost" || hostname.endsWith(".localhost") || hostname.endsWith(".local")) {
    throw new Error("Adult blocklist sources cannot use local network hosts.");
  }
  const literalFamily = isIP(hostname);
  const resolved = literalFamily
    ? [{ address: hostname, family: literalFamily as 4 | 6 }]
    : await abortable(resolveAddresses(hostname), signal);
  const addresses = uniqueResolvedAddresses(resolved);
  if (!addresses.length || addresses.some(({ address }) => isPrivateNetworkAddress(address))) {
    throw new Error("Adult blocklist sources cannot resolve to private network addresses.");
  }
  return addresses;
}

async function resolveAdultBlocklistAddresses(hostname: string): Promise<AdultBlocklistResolvedAddress[]> {
  const addresses = await lookup(hostname, { all: true, verbatim: true });
  return addresses.map(({ address, family }) => ({
    address,
    family: family === 6 ? 6 : 4
  }));
}

async function requestPinnedAddress(
  url: URL,
  addresses: AdultBlocklistResolvedAddress[],
  signal: AbortSignal,
  requestHop: (
    url: URL,
    address: AdultBlocklistResolvedAddress,
    signal: AbortSignal
  ) => Promise<AdultBlocklistPinnedResponse>
): Promise<AdultBlocklistPinnedResponse> {
  let lastError: unknown = null;
  for (const address of addresses) {
    try {
      return await requestHop(url, address, signal);
    } catch (error) {
      if (signal.aborted) throw abortReason(signal);
      lastError = error;
    }
  }
  throw lastError || new Error("Adult blocklist source did not provide a reachable public address.");
}

async function requestPinnedAdultBlocklistHop(
  url: URL,
  address: AdultBlocklistResolvedAddress,
  signal: AbortSignal,
  etag?: string
): Promise<AdultBlocklistPinnedResponse> {
  const hostname = normalizedUrlHostname(url);
  return await new Promise<AdultBlocklistPinnedResponse>((resolve, reject) => {
    const request = httpsRequest(url, {
      method: "GET",
      signal,
      lookup: pinnedLookup(address),
      agent: false,
      rejectUnauthorized: true,
      servername: isIP(hostname) ? undefined : hostname,
      headers: {
        ...(etag ? { "if-none-match": etag } : {}),
        accept: "text/plain,*/*;q=0.1",
        "user-agent": "Vigil adult-blocklist-refresh"
      }
    }, (response) => {
      resolve({
        statusCode: response.statusCode || 0,
        headers: response.headers,
        body: response,
        destroy: () => response.destroy()
      });
    });
    request.once("error", reject);
    request.end();
  });
}

function pinnedLookup(address: AdultBlocklistResolvedAddress): LookupFunction {
  return (_hostname, options, callback) => {
    if (options.all) {
      callback(null, [address]);
      return;
    }
    callback(null, address.address, address.family);
  };
}

function uniqueResolvedAddresses(values: AdultBlocklistResolvedAddress[]): AdultBlocklistResolvedAddress[] {
  const unique = new Map<string, AdultBlocklistResolvedAddress>();
  for (const value of values || []) {
    const address = String(value?.address || "").trim().toLowerCase();
    const family = isIP(address);
    if (!family) return [];
    unique.set(`${family}:${address}`, { address, family: family as 4 | 6 });
  }
  return [...unique.values()];
}

function normalizedUrlHostname(url: URL): string {
  return url.hostname.replace(/^\[|\]$/g, "").toLowerCase().replace(/\.$/u, "");
}

function isPrivateNetworkAddress(value: string): boolean {
  const address = value.toLowerCase();
  const family = isIP(address);
  if (family === 0) return true;
  if (family === 6) {
    if (["::", "::1"].includes(address)) return true;
    if (/^(?:fc|fd)/u.test(address) || /^fe[89ab]/u.test(address) || /^ff/u.test(address)) return true;
    const mapped = address.match(/::ffff:(\d+\.\d+\.\d+\.\d+)$/u)?.[1];
    if (mapped) return isPrivateNetworkAddress(mapped);
    const firstHextet = Number.parseInt(address.split(":", 1)[0] || "", 16);
    if (!Number.isFinite(firstHextet) || firstHextet < 0x2000 || firstHextet > 0x3fff) return true;
    return /^2001:(?:2|10|20|db8):/u.test(address);
  }
  const octets = address.split(".").map(Number);
  if (octets.length !== 4 || octets.some((part) => !Number.isInteger(part) || part < 0 || part > 255)) return true;
  const [first, second] = octets;
  return first === 0
    || first === 10
    || first === 127
    || (first === 100 && second >= 64 && second <= 127)
    || (first === 169 && second === 254)
    || (first === 172 && second >= 16 && second <= 31)
    || (first === 192 && (second === 0 || second === 2 || second === 168))
    || (first === 198 && (second === 18 || second === 19))
    || (first === 198 && second === 51 && octets[2] === 100)
    || (first === 203 && second === 0 && octets[2] === 113)
    || first >= 224;
}

async function pinnedResponseTextWithLimit(response: AdultBlocklistPinnedResponse, limit: number): Promise<string> {
  const declaredLength = Number(firstHeaderValue(response.headers["content-length"]) || 0);
  if (declaredLength > limit) {
    response.destroy();
    throw new Error("Adult blocklist source is too large.");
  }
  const decoder = new TextDecoder();
  let received = 0;
  let text = "";
  for await (const chunk of response.body) {
    const value = responseChunk(chunk);
    received += value.byteLength;
    if (received > limit) {
      response.destroy();
      throw new Error("Adult blocklist source is too large.");
    }
    text += decoder.decode(value, { stream: true });
  }
  return text + decoder.decode();
}

function responseChunk(value: unknown): Uint8Array {
  if (typeof value === "string") return Buffer.from(value);
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  throw new Error("Adult blocklist source returned an unsupported response chunk.");
}

function firstHeaderValue(value: string | string[] | undefined): string {
  return Array.isArray(value) ? String(value[0] || "") : String(value || "");
}

function positiveInteger(value: unknown, fallback: number): number {
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed > 0 ? Math.trunc(parsed) : fallback;
}

function nonNegativeInteger(value: unknown, fallback: number): number {
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed >= 0 ? Math.trunc(parsed) : fallback;
}

async function abortable<T>(promise: Promise<T>, signal?: AbortSignal): Promise<T> {
  if (!signal) return await promise;
  if (signal.aborted) throw abortReason(signal);
  return await new Promise<T>((resolve, reject) => {
    const abort = () => reject(abortReason(signal));
    signal.addEventListener("abort", abort, { once: true });
    promise.then(resolve, reject).finally(() => signal.removeEventListener("abort", abort));
  });
}

function abortReason(signal: AbortSignal): Error {
  return signal.reason instanceof Error ? signal.reason : new Error("Adult blocklist refresh was aborted.");
}

async function writeAdultBlocklistSnapshot(snapshot: AdultBlocklistSnapshot, path: string): Promise<void> {
  await writeFileAtomically(path, `${JSON.stringify(snapshot)}\n`);
  diskSnapshotCache.set(path, snapshot);
}

function loadAdultBlocklistSnapshotSync(path: string): AdultBlocklistSnapshot | null {
  if (diskSnapshotCache.has(path)) return diskSnapshotCache.get(path) || null;
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8")) as Partial<AdultBlocklistSnapshot>;
    const domains = uniqueDomains((parsed.domains || []).map(normalizeAdultDomain).filter(Boolean));
    if (!domains.length) {
      diskSnapshotCache.set(path, null);
      return null;
    }
    const actualHash = domainHash(domains);
    if (parsed.hash && parsed.hash !== actualHash) {
      diskSnapshotCache.set(path, null);
      return null;
    }
    const snapshot = {
      version: SNAPSHOT_VERSION,
      generatedAt: String(parsed.generatedAt || ""),
      domainCount: domains.length,
      hash: actualHash,
      source: {
        id: String(parsed.source?.id || "unknown"),
        label: String(parsed.source?.label || "Adult blocklist"),
        url: String(parsed.source?.url || ""),
        homepage: String(parsed.source?.homepage || ""),
        license: String(parsed.source?.license || "")
      },
      audit: normalizedQualityAudit(parsed.audit, domains.length),
      feeds: Array.isArray(parsed.feeds) ? parsed.feeds : [],
      preloadOrder: Array.isArray(parsed.preloadOrder)
        ? parsed.preloadOrder.slice(0, ADULT_BLOCKLIST_BROWSER_SITE_RULE_LIMIT).filter(host => domainCollectionHas(domains, host))
        : [],
      domains
    };
    diskSnapshotCache.set(path, snapshot);
    return snapshot;
  } catch {
    diskSnapshotCache.set(path, null);
    return null;
  }
}

function setRuntimeSnapshot(snapshot: AdultBlocklistSnapshot, path: string | null = null): void {
  runtimeSnapshot = snapshot;
  runtimeSnapshotPath = path;
  runtimeDomainViewCache = null;
}

function availableAdultBlocklistSnapshotsSync(state: VigilState): AdultBlocklistSnapshot[] {
  const candidates = [
    runtimeSnapshot,
    ...adultBlocklistSnapshotCandidatePaths(state).map(loadAdultBlocklistSnapshotSync)
  ].filter((item): item is AdultBlocklistSnapshot => Boolean(item));
  const seen = new Set<string>();
  return candidates.filter((snapshot) => {
    const key = `${snapshot.source.id}\n${snapshot.source.url}\n${snapshot.hash}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function adultBlocklistSnapshotCandidatePaths(state: VigilState): string[] {
  const storedPath = trustedAdultBlocklistSnapshotPath(state.adultBlocklist?.snapshotPath || "");
  return [...new Set([
    storedPath,
    ADULT_BLOCKLIST_SNAPSHOT_PATH,
    ADULT_BLOCKLIST_PREVIOUS_SNAPSHOT_PATH
  ].filter(Boolean))];
}

function trustedAdultBlocklistSnapshotPath(value: string): string {
  if (!value) return "";
  const path = resolve(value);
  if (dirname(path) !== resolve(DATA_DIR)) return "";
  const name = basename(path);
  return name === basename(ADULT_BLOCKLIST_SNAPSHOT_PATH)
    || name === basename(ADULT_BLOCKLIST_PREVIOUS_SNAPSHOT_PATH)
    || VERSIONED_SNAPSHOT_PATTERN.test(name)
    ? path
    : "";
}

function adultBlocklistSnapshotPath(snapshot: AdultBlocklistSnapshot): string {
  const fileHash = createHash("sha256").update(JSON.stringify(snapshot)).digest("hex");
  return join(DATA_DIR, `adult-blocklist.${fileHash}.json`);
}

function adultBlocklistSnapshotMatches(
  snapshot: AdultBlocklistSnapshot | null,
  selectedSource: AdultBlocklistSourceSnapshot,
  expectedHash: string
): snapshot is AdultBlocklistSnapshot {
  return Boolean(
    snapshot
    && adultBlocklistSourceMatches(snapshot.source, selectedSource)
    && (!expectedHash || snapshot.hash === expectedHash)
  );
}

function testSnapshot(
  domains: string[],
  source: Partial<AdultBlocklistSourceSnapshot>,
  generatedAt: string
): AdultBlocklistSnapshot {
  const normalized = uniqueDomains(domains.map(normalizeAdultDomain).filter(Boolean));
  return {
    version: SNAPSHOT_VERSION,
    generatedAt: new Date(generatedAt).toISOString(),
    domainCount: normalized.length,
    hash: domainHash(normalized),
    source: {
      id: source.id || "test",
      label: source.label || "Test adult blocklist",
      url: source.url || "memory://adult-blocklist",
      homepage: source.homepage || "",
      license: source.license || "Test"
    },
    audit: normalizedQualityAudit(undefined, normalized.length),
    domains: normalized
  };
}

function sourceSnapshot(source: AdultBlocklistSource): AdultBlocklistSourceSnapshot {
  return {
    id: source.id,
    label: source.label,
    url: source.url,
    homepage: source.homepage,
    license: source.license
  };
}

function adultBlocklistSourceMatches(
  snapshotSource: AdultBlocklistSourceSnapshot | null | undefined,
  selectedSource: AdultBlocklistSourceSnapshot | null | undefined
): boolean {
  return Boolean(
    snapshotSource
    && selectedSource
    && snapshotSource.id === selectedSource.id
    && normalizeSourceUrl(snapshotSource.url) === normalizeSourceUrl(selectedSource.url)
  );
}

function normalizeSourceUrl(value: unknown): string {
  return String(value || "").trim();
}

function domainHash(domains: string[]): string {
  return createHash("sha256").update(domains.join("\n")).digest("hex");
}

function uniqueDomains(values: string[]): string[] {
  return [...new Set(values)].sort();
}

function parseIanaTldRegistry(value: string | null): Set<string> | null {
  if (!value) return null;
  const tlds = new Set(String(value)
    .split(/\r?\n/u)
    .map((line) => line.trim().toLowerCase())
    .filter((line) => line && !line.startsWith("#") && /^[a-z0-9-]+$/u.test(line)));
  return tlds.size >= 1_000 ? tlds : null;
}

function normalizedQualityAudit(
  value: Partial<AdultBlocklistQualityAudit> | undefined,
  domainCount: number
): AdultBlocklistQualityAudit {
  const integer = (candidate: unknown, fallback = 0) => Number.isSafeInteger(candidate) && Number(candidate) >= 0
    ? Number(candidate)
    : fallback;
  const normalizedDomainCount = integer(value?.normalizedDomainCount, domainCount);
  return {
    candidateLineCount: integer(value?.candidateLineCount, normalizedDomainCount),
    invalidLineCount: integer(value?.invalidLineCount),
    normalizedLineCount: integer(value?.normalizedLineCount, normalizedDomainCount),
    normalizedDomainCount,
    exactDuplicateCount: integer(value?.exactDuplicateCount),
    suffixRedundantCount: integer(value?.suffixRedundantCount, Math.max(0, normalizedDomainCount - domainCount)),
    compactedDomainCount: domainCount,
    tldRegistryChecked: value?.tldRegistryChecked === true,
    unrecognizedTldCount: integer(value?.unrecognizedTldCount),
    unrecognizedTldExamples: Array.isArray(value?.unrecognizedTldExamples)
      ? value.unrecognizedTldExamples.map(normalizeAdultDomain).filter(Boolean).slice(0, 10)
      : []
  };
}

function isHostsSink(value: string): boolean {
  return ["0.0.0.0", "127.0.0.1", "::1", "255.255.255.255"].includes(value);
}

function isPublicDomain(value: string): boolean {
  if (!value || value.length > 253 || !value.includes(".")) return false;
  if (!/^[a-z0-9.-]+$/.test(value)) return false;
  if (value.startsWith(".") || value.endsWith(".") || value.includes("..")) return false;
  if (["localhost", "local"].includes(value)) return false;
  return value.split(".").every((label) => label && label.length <= 63 && !label.startsWith("-") && !label.endsWith("-"));
}

function adultBlocklistDetail({
  hasSnapshot,
  enabled,
  activeCount,
  error,
  current,
  sourceMismatch
}: {
  hasSnapshot: boolean;
  enabled: boolean;
  activeCount: number;
  error: string;
  current: boolean;
  sourceMismatch: boolean;
}): string {
  if (!enabled) return "Adult blocklist is disabled.";
  if (error) return `Adult blocklist refresh needs attention: ${error}`;
  if (sourceMismatch) return hasSnapshot
    ? "The previous verified adult blocklist remains active while the selected source awaits a verified refresh."
    : "Adult blocklist source changed; refresh it to load the selected source.";
  if (!hasSnapshot) return "Adult blocklist is enabled; refresh it to load the large domain snapshot.";
  if (!current) return "Adult blocklist snapshot is loaded; refresh it to mark the selected source current.";
  return `Adult blocklist loaded with ${activeCount.toLocaleString()} active domain target${activeCount === 1 ? "" : "s"}.`;
}

function simplifyError(error: unknown): string {
  const record = typeof error === "object" && error !== null ? error as { message?: unknown } : {};
  return String(record.message || error || "").trim();
}
