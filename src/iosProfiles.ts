import { createHash, randomBytes } from "node:crypto";
import {
  APP_NAME,
  BRICK_MODE_PROFILE_ID,
  DEFAULT_ALWAYS_BANNED_URL_PATTERNS,
  DEFAULT_EXPLICIT_BLOCKED_SITES,
  DEFAULT_EXPLICIT_SEARCH_TERMS,
  DEFAULT_EXPLICIT_URL_PATTERNS,
  DEFAULT_SHORT_FORM_URL_PATTERNS,
  DEFAULT_FILTER_BYPASS_BLOCKED_SITES,
  DEFAULT_HTTP_FILTER_BYPASS_BLOCKED_SITES,
  DEFAULT_IOS_ALLOWED_APP_BUNDLE_IDS,
  DEFAULT_IOS_BLOCKED_APP_BUNDLE_IDS,
  DEFAULT_PRIORITY_ADULT_BLOCKED_SITES,
  IOS_STEAM_MOBILE_BUNDLE_ID,
  IOS_UNGUARDED_BROWSER_BUNDLE_IDS,
  SOFT_BLOCK_PROFILE_ID,
  defaultState
} from "./defaults.js";
import { DEFAULT_ADULT_PRODUCT_BLOCKED_SITES, DEFAULT_MATURE_ART_BLOCKED_SITES, DEFAULT_MATURE_COMIC_BLOCKED_SITES, PUBLIC_FILE_BLOCKED_SITES } from "./priorityBlockedDomains.js";
import { parseBoolean } from "./booleans.js";
import { APPLE_CONTENT_FILTER_PERMITTED_URLS } from "./appleContentFilterExceptions.js";
import { adultBlocklistPreloadDomains } from "./adultBlocklist.js";
import { grayscaleDecision, IOS_GRAYSCALE_GUARD_BUNDLE_IDS } from "./grayscale.js";
import { activeLimitBlocks } from "./limits.js";
import { toPlist } from "./plist.js";
import { activePolicy, baselinePolicy, expandSiteTargets, hostMatchesSiteTargets, isFullLockoutPolicy, normalizeHost, normalizeUrlPattern, profileById } from "./policy.js";
import { IOS_SOCIAL_COMPANION_APPS, IOS_SOCIAL_COMPANION_BUNDLE_IDS, focusedSocialBlockedBundleIds, focusedSocialDeniedUrls, focusedSocialSummary, normalizeFocusedSocialSettings } from "./socialFeatureFilters.js";
import type { IosManageEngineGeneration, IosSettings, VigilState, UnknownRecord } from "./types.js";
import { configuredIosPhoneProfileOptions } from "./iosUrlFilterServiceConfiguration.js";
import type { IosUrlFilterServiceConfiguration } from "./iosUrlFilterServiceConfiguration.js";
import { IOS_GOOGLE_SAFE_SEARCH_DOMAINS, IOS_SAFE_SEARCH_DOH_URL } from "./iosSafeSearch.js";
import { ADDITIONAL_EXPLICIT_SEARCH_TERMS, MULTILINGUAL_ADULT_PRODUCT_TERMS } from "./explicitMediaContext.js";
import { isAutomaticExplicitKeywordPattern, matchGeneratedPresetUrlPattern, usesAutomaticExplicitUrlPolicy } from "./automaticExplicitUrlPolicy.js";

export const IOS_PROFILE_IDENTIFIER = "tech.caseline.vigil.ios-lock";
export const IOS_RETIRED_SOCIAL_LAUNCHER_PROFILE_IDENTIFIER = "tech.caseline.vigil.ios-social-launchers";
/** @deprecated The Web Clip launcher profile is retired; retain this alias only for removal and compatibility. */
export const IOS_SOCIAL_LAUNCHER_PROFILE_IDENTIFIER = IOS_RETIRED_SOCIAL_LAUNCHER_PROFILE_IDENTIFIER;
export const IOS_APP_STORE_BUNDLE_ID = "com.apple.AppStore";
export const IOS_MANAGED_HELPER_APP_BUNDLE_IDS = ["com.zohocorp.mdm"];
export const IOS_PANIC_ALLOWED_APP_BUNDLE_IDS = [
  "com.apple.MobileSMS",
  "com.apple.mobilephone"
];
const MAX_DENY_URLS = 500;
const MIN_BULK_ADULT_DENY_URLS = 6;
// Preserve the existing bypass-domain breadth as the adult overlay grows.
const IOS_SUPPLEMENTAL_ADULT_BLOCKED_SITES = [
  ...PUBLIC_FILE_BLOCKED_SITES,
  ...DEFAULT_MATURE_COMIC_BLOCKED_SITES,
  ...DEFAULT_MATURE_ART_BLOCKED_SITES,
  ...DEFAULT_ADULT_PRODUCT_BLOCKED_SITES
];
const IOS_SUPPLEMENTAL_ADULT_SITE_KEYS = new Set<string>(IOS_SUPPLEMENTAL_ADULT_BLOCKED_SITES);
const IOS_PRIMARY_ADULT_BLOCKED_SITES = DEFAULT_PRIORITY_ADULT_BLOCKED_SITES.filter(site => !IOS_SUPPLEMENTAL_ADULT_SITE_KEYS.has(site));
const MIN_PRIORITY_DOMAIN_BREADTH = 173 + IOS_PRIMARY_ADULT_BLOCKED_SITES.length;
const IOS_BUNDLE_ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9.-]*$/;
const IOS_ALWAYS_UNAVAILABLE_APP_KEYS = new Set([...IOS_UNGUARDED_BROWSER_BUNDLE_IDS, IOS_STEAM_MOBILE_BUNDLE_ID].map((value) => value.toLowerCase()));
const IOS_EXPLICIT_SEARCH_TERM_KEYS = new Set(DEFAULT_EXPLICIT_SEARCH_TERMS.map(normalizedExplicitSearchTerm));
// The companion filter can recognize these typo variants directly. Avoid
// spending seven scarce BuiltIn-filter URL slots per typo and displacing the
// higher-priority domain overlay from Apple's 500-entry deny list.
// The expanded labels use the shared companion matcher. Generating seven
// prefix URLs for each would displace existing protected sites/custom rules;
// Apple's prefix matching also cannot express the required word boundaries.
const IOS_COMPANION_ONLY_EXPLICIT_SEARCH_TERM_KEYS = new Set([
  "prno", "p0rn", ...ADDITIONAL_EXPLICIT_SEARCH_TERMS, ...MULTILINGUAL_ADULT_PRODUCT_TERMS
]);
// An app-owned web view may have neither Safari extension. Only export
// bounded routes here: BuiltIn cannot distinguish a search-approved thread
// from the same link in another app, or a community from its child posts.
// Keep post permalinks, sign-in and Vigil Social's inbox available.
const IOS_REDDIT_RESTRICTED_PATHS = [
  "over18", "api/over18", "search", "search.json", "subreddits", "explore",
  "popular", "all", "best", "hot", "new", "top", "controversial", "rising",
  "trending", "topics", "videos", "watch", "gallery", "r/all", "r/popular",
  "r/random", "r/randnsfw",
  ...DEFAULT_EXPLICIT_URL_PATTERNS.filter(pattern => pattern.startsWith("reddit.com/r/"))
    .map(pattern => pattern.slice("reddit.com/".length))
];
const IOS_IN_APP_BROWSER_DENIES = [
  "reddit.com", "old.reddit.com", "new.reddit.com", "m.reddit.com",
  "np.reddit.com", "sh.reddit.com", "i.reddit.com"
].flatMap(host => IOS_REDDIT_RESTRICTED_PATHS.flatMap(path => urlsFromInput(`${host}/${path}/`)));
const IOS_PRIORITY_BLOCKED_SITE_KEYS = new Set([
  ...DEFAULT_FILTER_BYPASS_BLOCKED_SITES,
  ...DEFAULT_PRIORITY_ADULT_BLOCKED_SITES
].map(normalizeHost));
const IOS_HTTP_PRIORITY_BLOCKED_SITE_KEYS = new Set(DEFAULT_HTTP_FILTER_BYPASS_BLOCKED_SITES.map(normalizeHost));
const IOS_EXPLICIT_SEARCH_URL_PREFIXES = [
  "https://www.google.com/search?q=",
  "https://www.bing.com/search?q=",
  "https://duckduckgo.com/?q=",
  "https://search.yahoo.com/search?p=",
  "https://search.brave.com/search?q=",
  "https://www.ecosia.org/search?q=",
  "https://www.youtube.com/results?search_query="
];
const IOS_ARCHIVE_EXPLICIT_SEARCH_URL_PREFIX = "https://archive.org/search?query=";
const IOS_ARCHIVE_ADVANCED_EXPLICIT_SEARCH_URL_PREFIX = "https://archive.org/advancedsearch.php?q=";
const IOS_ARCHIVE_EXPLICIT_SEARCH_TERM_KEYS = new Set(["porn", "porno", "xxx", "nsfw", "hentai"]);
const IOS_SOCIAL_COMPANION_ALLOWED_URLS = [
  "https://instagram.com/",
  "https://www.instagram.com/",
  "https://youtube.com/",
  "https://www.youtube.com/",
  "https://m.youtube.com/",
  "https://youtu.be/",
  "https://accounts.google.com/",
  "https://consent.youtube.com/",
  "https://accounts.youtube.com/accounts/SetSID",
  "https://accounts.youtube.com/accounts/CheckConnection",
  "https://accounts.youtube.com/RotateCookiesPage",
  "https://snapchat.com/",
  "https://www.snapchat.com/",
  "https://www.snapchat.com/web/",
  "https://web.snapchat.com/",
  "https://accounts.snapchat.com/",
  "https://linkedin.com/",
  "https://www.linkedin.com/"
];
const IOS_EXPANDED_SOCIAL_ALLOWED_URLS = {
  facebook: ["https://facebook.com/", "https://www.facebook.com/", "https://m.facebook.com/", "https://messenger.com/", "https://www.messenger.com/"],
  x: ["https://x.com/", "https://www.x.com/", "https://twitter.com/", "https://www.twitter.com/"],
  tiktok: ["https://tiktok.com/", "https://www.tiktok.com/"],
  reddit: ["https://reddit.com/", "https://www.reddit.com/", "https://old.reddit.com/"]
} as const;
const IOS_PANIC_ALLOWED_URLS = [
  "http://127.0.0.1/",
  "http://localhost/",
  "https://127.0.0.1/",
  "https://localhost/"
];
interface IosPolicyTargets {
  profileName: string;
  appMode: string;
  webMode: string;
  enforcementActive: boolean;
  fullLockoutActive: boolean;
  protectionActive: boolean;
  focusedSocialEnforcementActive: boolean;
  appBundleIds: string[];
  deniedUrls: string[];
  supplementalDeniedUrls: string[];
  allowedUrls: string[];
  managedHelperAppBundleIds: string[];
  focusedSocial: ReturnType<typeof focusedSocialSummary>;
  grayscale: {
    desired: boolean;
    reason: string;
    label: string;
    source: string;
    settingsGuarded: boolean;
  };
}

type MobileConfigPayload = UnknownRecord & {
  PayloadDescription: string;
  PayloadDisplayName: string;
  PayloadIdentifier: string;
  PayloadType: string;
  PayloadUUID: string;
  PayloadVersion: number;
};

export function normalizeIosSettings(body: UnknownRecord = {}, existing: Partial<IosSettings> = {}): IosSettings {
  const current = { ...defaultState().deviceControls.ios, ...existing };
  const next = {
    ...current,
    enabled: body.enabled === undefined ? Boolean(current.enabled) : parseBoolean(body.enabled, false),
    status: "supervised-profile-ready",
    mode: normalizeChoice(body.mode, ["denylist", "allowlist"], current.mode || "denylist"),
    webMode: normalizeChoice(body.webMode, ["denylist", "allowlist"], current.webMode || "denylist"),
    blockApps: body.blockApps === undefined ? current.blockApps !== false : parseBoolean(body.blockApps, true),
    blockWeb: body.blockWeb === undefined ? current.blockWeb !== false : parseBoolean(body.blockWeb, true),
    hardenRemoval: body.hardenRemoval === undefined ? current.hardenRemoval !== false : parseBoolean(body.hardenRemoval, true),
    restrictInstallAndErase: body.restrictInstallAndErase === undefined ? current.restrictInstallAndErase !== false : parseBoolean(body.restrictInstallAndErase, true),
    allowSafariHistoryClearing: body.allowSafariHistoryClearing === undefined ? current.allowSafariHistoryClearing !== false : parseBoolean(body.allowSafariHistoryClearing, true),
    // The working Vigil companion replaces the temporary native-app exception.
    // Retire saved exceptions and ignore requests to re-enable coexistence.
    allowNativeSnapchat: false,
    socialContainer: current.socialContainer === true || parseBoolean(body.socialContainer, false),
    blockedAppBundleIds: normalizeBundleIds([
      ...DEFAULT_IOS_BLOCKED_APP_BUNDLE_IDS,
      ...normalizeBundleIds(body.blockedAppBundleIds ?? body.blockedApps ?? current.blockedAppBundleIds ?? [])
    ]),
    allowedAppBundleIds: normalizeBundleIds(body.allowedAppBundleIds ?? body.allowedApps ?? current.allowedAppBundleIds ?? DEFAULT_IOS_ALLOWED_APP_BUNDLE_IDS)
      .filter((bundleId) => !IOS_ALWAYS_UNAVAILABLE_APP_KEYS.has(bundleId.toLowerCase())),
    deniedUrls: normalizeUrlList(body.deniedUrls ?? current.deniedUrls ?? []),
    allowedUrls: normalizeUrlList(body.allowedUrls ?? current.allowedUrls ?? []),
    focusedSocial: normalizeFocusedSocialSettings(body.focusedSocial ?? current.focusedSocial, current.focusedSocial),
    // Export-generation evidence is runtime-owned. Settings requests may
    // preserve it, but they cannot claim an artifact was published.
    manageEngineGeneration: normalizeIosManageEngineGeneration(current.manageEngineGeneration)
  };

  if (next.socialContainer && (!next.enabled || !next.hardenRemoval || !next.blockWeb || !next.blockApps)) {
    throw Object.assign(new Error("Vigil Social requires enabled, non-removable supervised app and web restrictions."), { status: 400 });
  }
  if (next.hardenRemoval && !next.removalPassword) next.removalPassword = randomRemovalPassword();
  if (!next.blockedAppBundleIds.length) next.blockedAppBundleIds = [...DEFAULT_IOS_BLOCKED_APP_BUNDLE_IDS];
  if (!next.allowedAppBundleIds.length) next.allowedAppBundleIds = [...DEFAULT_IOS_ALLOWED_APP_BUNDLE_IDS];
  return next;
}

export function iosProfileSummary(state: VigilState, now = new Date()) {
  const settings = currentIosSettings(state);
  const active = Boolean(settings.enabled);
  const targets = active ? iosPolicyTargets(state, now) : disabledPolicyTargets(settings);
  const companionApps = IOS_SOCIAL_COMPANION_APPS.map((app) => ({ ...app }));
  const companionLabels = companionApps.map((app) => app.label);
  const companionBundleIds = companionApps.map((app) => app.bundleId);
  const appListRestrictionEmitted = Boolean(active
    && (settings.blockApps || targets.grayscale.settingsGuarded || targets.fullLockoutActive)
    && targets.appBundleIds.length);
  const appStoreVisibleByAppList = !appListRestrictionEmitted
    || (targets.appMode === "allowlist"
      ? includesBundleId(targets.appBundleIds, IOS_APP_STORE_BUNDLE_ID)
      : !includesBundleId(targets.appBundleIds, IOS_APP_STORE_BUNDLE_ID));
  const appStoreInstallAllowed = Boolean(!active || !targets.enforcementActive || !settings.restrictInstallAndErase);
  const removalHardened = Boolean(active && settings.hardenRemoval && settings.removalPassword);
  const deliveredAdultDomains = deliveredAdultBlocklistDomainCount(state, [...targets.deniedUrls, ...targets.supplementalDeniedUrls]);
  return {
    enabled: active,
    supported: true,
    status: active ? "supervised-protection-configured" : "ready",
    note: active
      ? targets.enforcementActive
        ? "Always-on content protection plus the current timed iPhone policy are ready for managed delivery."
        : "Always-on explicit-content protection is ready for managed delivery; ordinary apps and the App Store remain available."
      : "Enable this to generate a supervised iPhone policy profile.",
    supervisedRequired: true,
    removalHardened,
    restrictInstallAndErase: Boolean(settings.restrictInstallAndErase),
    appStoreAllowedByThisProfile: Boolean(appStoreVisibleByAppList && appStoreInstallAllowed),
    appStoreVisibleByAppList,
    appStoreInstallAllowed,
    appStoreRestrictionKeysEmitted: Boolean(active && targets.enforcementActive && settings.restrictInstallAndErase),
    allowSafariHistoryClearing: settings.allowSafariHistoryClearing !== false,
    mode: settings.mode,
    webMode: settings.webMode,
    blockApps: Boolean(settings.blockApps),
    blockWeb: Boolean(settings.blockWeb),
    blockedAppBundleIds: settings.blockedAppBundleIds,
    allowedAppBundleIds: settings.allowedAppBundleIds,
    deniedUrls: settings.deniedUrls,
    allowedUrls: settings.allowedUrls,
    focusedSocial: settings.focusedSocial,
    protection: {
      knownSitesBlocked: Boolean(active && ((settings.blockWeb && targets.deniedUrls.length) || targets.fullLockoutActive)),
      knownSiteDomainCount: deliveredAdultDomains,
      explicitSearchesBlocked: Boolean(active && (targets.fullLockoutActive || hasExplicitSearchProtection(targets.deniedUrls))),
      explicitSearchTermCount: DEFAULT_EXPLICIT_SEARCH_TERMS.length,
      safeSearchEnforced: Boolean(active && settings.blockWeb),
      safeSearchMode: active && settings.blockWeb ? "filter" : "off",
      safeSearchProvider: active && settings.blockWeb ? "managed-encrypted-dns" : null,
      safeSearchDomainCount: active && settings.blockWeb ? IOS_GOOGLE_SAFE_SEARCH_DOMAINS.length : 0,
      sensitiveMediaFiltered: false,
      requiresManagedSafariExtension: false,
      systemWideManagedWebFilter: Boolean(active && settings.blockWeb),
      appWorkaroundsClosed: Boolean(active && (settings.blockApps || targets.fullLockoutActive) && targets.appBundleIds.length),
      targetedAppBundleCount: targets.appBundleIds.length,
      allAppsHidden: Boolean(targets.fullLockoutActive),
      removalLocked: removalHardened
    },
    profile: {
      identifier: IOS_PROFILE_IDENTIFIER,
      fileName: "vigil-iphone-lock.mobileconfig",
      downloadPath: "/api/devices/ios/profile.mobileconfig",
      generatedFrom: targets.profileName,
      appBundleCount: targets.appBundleIds.length,
      deniedUrlCount: targets.deniedUrls.length + targets.supplementalDeniedUrls.length,
      allowedUrlCount: targets.allowedUrls.length,
      webClipCount: 0,
      enforcementActive: targets.enforcementActive,
      protectionActive: targets.protectionActive,
      focusedSocialEnforcementActive: targets.focusedSocialEnforcementActive,
      managedHelperAppBundleIds: targets.managedHelperAppBundleIds,
      focusedSocial: targets.focusedSocial,
      grayscale: targets.grayscale,
      lastGeneratedAt: settings.lastGeneratedAt || null
    },
    companionApps: {
      appCount: companionApps.length,
      labels: companionLabels,
      bundleIds: companionBundleIds,
      apps: companionApps
    },
    launcherProfile: {
      identifier: IOS_SOCIAL_LAUNCHER_PROFILE_IDENTIFIER,
      retired: true,
      managedSeparately: false,
      webClipCount: 0,
      labels: companionLabels,
      bundleIds: companionBundleIds
    },
    manageEngine: manageEngineHandoffSummary(state, settings, active, targets, now)
  };
}

export function ensureIosRemovalPassword(state: VigilState): boolean {
  if (state.deviceControls.ios.hardenRemoval === false) return false;
  if (state.deviceControls.ios.removalPassword) return false;
  state.deviceControls.ios.removalPassword = randomRemovalPassword();
  return true;
}

export function markIosProfileGenerated(state: VigilState, at = new Date()): void {
  state.deviceControls.ios.lastGeneratedAt = at.toISOString();
}

export function publicIosSettings(ios: Partial<IosSettings> = {}) {
  const { removalPassword, ...rest } = ios || {};
  return {
    ...rest,
    removalPasswordSet: Boolean(removalPassword)
  };
}

export function buildIosConfigurationProfile(
  state: VigilState,
  now = new Date(),
  options: { urlFilter?: IosUrlFilterServiceConfiguration } = {}
): string {
  const settings = currentIosSettings(state);
  const active = Boolean(settings.enabled);
  const targets = active ? iosPolicyTargets(state, now) : disabledPolicyTargets(settings);
  const enforcementActive = Boolean(active && targets.enforcementActive);
  const payloads: MobileConfigPayload[] = [];

  const restrictions = restrictionsPayload(settings, targets);
  if (restrictions) payloads.push(restrictions);

  const urlFilter = options.urlFilter ? urlFilterPayload(settings, options.urlFilter) : null;
  if (urlFilter) payloads.push(urlFilter);

  const webFilter = webContentFilterPayload(settings, targets);
  if (webFilter) payloads.push(webFilter);
  if (active && settings.blockWeb && targets.supplementalDeniedUrls.length) {
    // Apple supports multiple web-content-filter payloads with unique UUIDs.
    // Keep the existing 500-slot filter intact; this additive filter carries
    // whole-platform comic, art, and adult-product bans over HTTP and HTTPS.
    // Retain the installed payload's identity, then carry overflow in distinct
    // additive payloads. Never truncate curated denies to fit Apple's cap.
    for (let offset = 0; offset < targets.supplementalDeniedUrls.length; offset += MAX_DENY_URLS) {
      const suffix = offset === 0 ? "mature-comics" : `mature-comics-${offset / MAX_DENY_URLS + 1}`;
      payloads.push(commonPayload("com.apple.webcontent-filter", "Adult Content Platforms", suffix, {
        FilterType: "BuiltIn",
        AutoFilterEnabled: true,
        PermittedURLs: [...APPLE_CONTENT_FILTER_PERMITTED_URLS],
        SafariHistoryRetentionEnabled: settings.allowSafariHistoryClearing === false,
        DenyListURLs: targets.supplementalDeniedUrls.slice(offset, offset + MAX_DENY_URLS)
      }));
    }
  }

  const safeSearchDns = safeSearchDnsPayload(settings);
  if (safeSearchDns) payloads.push(safeSearchDns);

  if (active && settings.hardenRemoval && settings.removalPassword) {
    payloads.push(commonPayload("com.apple.profileRemovalPassword", "Profile Removal Password", "removal-password", {
      RemovalPassword: settings.removalPassword
    }));
  }

  const profile = {
    PayloadContent: payloads,
    PayloadDescription: enforcementActive
      ? "Always-on explicit-content protection plus timed app and website restrictions generated by Vigil."
      : "Always-on managed web filtering with Safari content guards; browsers without Vigil guards and native social apps are blocked.",
    PayloadDisplayName: "Vigil iPhone Lock",
    PayloadIdentifier: IOS_PROFILE_IDENTIFIER,
    PayloadOrganization: APP_NAME,
    PayloadRemovalDisallowed: Boolean(active && settings.hardenRemoval),
    PayloadScope: "System",
    PayloadType: "Configuration",
    PayloadUUID: stableIosPayloadUuid(IOS_PROFILE_IDENTIFIER),
    PayloadVersion: 1
  };

  return toPlist(profile);
}

function urlFilterPayload(
  settings: IosSettings,
  service: IosUrlFilterServiceConfiguration
): MobileConfigPayload | null {
  if (!settings.enabled || !settings.blockWeb) return null;
  return commonPayload("com.apple.webcontent-filter", "Vigil System URL Filter", "url-filter", {
    FilterBrowsers: true,
    FilterSockets: true,
    FilterType: "Plugin",
    FilterURLs: true,
    SafariHistoryRetentionEnabled: settings.allowSafariHistoryClearing === false,
    PluginBundleID: service.hostBundleIdentifier,
    UserDefinedName: "Vigil System URL Filter",
    URLFilterParameters: {
      PIRAuthenticationToken: service.authenticationToken,
      PIRPrivacyPassIssuerURL: service.privacyPassIssuerURL,
      PIRServerURL: service.pirServerURL,
      URLFilterControlProviderBundleIdentifier: service.controlProviderBundleIdentifier,
      URLFilterFailClosed: true,
      URLPrefilterFetchFrequency: service.prefilterFetchIntervalSeconds
    }
  });
}

function manageEngineHandoffSummary(
  state: VigilState,
  settings: IosSettings,
  active: boolean,
  targets: IosPolicyTargets,
  now: Date
): UnknownRecord {
  const generation = normalizeIosManageEngineGeneration(settings.manageEngineGeneration);
  let expectedProfileHash = "";
  try {
    const options = process.env.VIGIL_DATA_DIR
      ? configuredIosPhoneProfileOptions(process.env.VIGIL_DATA_DIR)
      : {};
    expectedProfileHash = createHash("sha256")
      .update(buildIosConfigurationProfile(state, now, options))
      .digest("hex");
  } catch {
    // Summary generation remains read-only. Enhanced edition generation still
    // fails closed if its required URL Filter service configuration is absent.
  }
  const currentGeneration = Boolean(active && generation?.profileHash === expectedProfileHash);
  return {
    preferred: true,
    deliveryProvider: "manageengine",
    status: active ? "export-ready" : "policy-disabled",
    currentGeneration,
    generatedAt: generation?.generatedAt || null,
    generation: generation?.generation || null,
    profileHash: generation?.profileHash || null,
    policyPath: "data/manageengine/vigil-manageengine-policy.mobileconfig",
    summaryPath: "data/manageengine/vigil-manageengine-policy.summary.json",
    enrollmentWindowPath: "data/manageengine/vigil-manageengine-enrollment-window.mobileconfig",
    companionApps: IOS_SOCIAL_COMPANION_APPS.map((app) => ({ ...app })),
    exportCommand: "npm run ios:manageengine:export",
    enrollmentWindowCommand: "npm run ios:manageengine:apply-enrollment-window",
    generatedFrom: targets.profileName,
    appBundleCount: targets.appBundleIds.length,
    deniedUrlCount: targets.deniedUrls.length + targets.supplementalDeniedUrls.length,
    allowedUrlCount: targets.allowedUrls.length,
    enforcementActive: targets.enforcementActive,
    focusedSocialEnforcementActive: targets.focusedSocialEnforcementActive,
    managedHelperAppBundleIds: targets.managedHelperAppBundleIds,
    note: active
      ? "Normal free iPhone delivery path: Vigil exports this profile and ManageEngine owns enrollment, APNs wakeups, assignment, and removal."
      : "Enable the Vigil iPhone policy before exporting a ManageEngine custom profile."
  };
}

export function iosPolicyTargets(state: VigilState, now = new Date()): IosPolicyTargets {
  const settings = currentIosSettings(state);
  const activePhonePolicy = activePolicy(state, now, { device: "phone" });
  const baselinePhonePolicy = baselinePolicy(state, now, { device: "phone" });
  const activePhoneLimitBlocks = activeLimitBlocks(state, now, { device: "phone" });
  const limitOnly = !activePhonePolicy && activePhoneLimitBlocks.length > 0;
  const policy = activePhonePolicy || baselinePhonePolicy;
  const profile = policy?.profile
    || profileById(state, settings.profileId || state.settings.activeProfileId)
    || state.profiles?.[0]
    || null;
  const baselineProfile = baselinePhonePolicy?.profile;
  const focusedSocialEnforcementActive = Boolean(activePhonePolicy && profile?.id === SOFT_BLOCK_PROFILE_ID);
  const fullBrickActive = Boolean(activePhonePolicy && profile?.id === BRICK_MODE_PROFILE_ID);
  const fullLockoutActive = isFullLockoutPolicy(activePhonePolicy);

  const profileName = limitOnly
    ? activePhoneLimitBlocks.map((block) => block.ruleName).join(" + ")
    : policy?.session?.title || profile?.name || "Saved iPhone policy";
  const appMode = limitOnly ? "denylist" : profile?.mode === "allowlist" ? "allowlist" : settings.mode;
  const webMode = limitOnly ? "denylist" : profile?.mode === "allowlist" ? "allowlist" : settings.webMode;
  const grayscale = grayscaleDecision(state, now, { device: "phone" });
  const enforcementActive = Boolean(activePhonePolicy || limitOnly);
  const protectionActive = Boolean(settings.enabled && (settings.blockApps || settings.blockWeb));
  const settingsGuarded = Boolean(enforcementActive && grayscale.desired && state.grayscale?.preventManualChanges !== false);
  const phoneAppBlocking = profile?.phoneAppBlocking !== false;
  let appBundleIds = fullLockoutActive
    ? [...IOS_PANIC_ALLOWED_APP_BUNDLE_IDS]
    : limitOnly ? [] : phoneAppBlocking
    ? appMode === "allowlist"
      ? settings.allowedAppBundleIds
      : settings.blockedAppBundleIds
    : [];
  if (!settings.blockApps && !settingsGuarded && !fullLockoutActive) appBundleIds = [];
  if (!fullLockoutActive && !enforcementActive && settings.blockApps) {
    appBundleIds = [...settings.blockedAppBundleIds];
  } else if (!fullLockoutActive && enforcementActive && settings.blockApps && appMode !== "allowlist") {
    appBundleIds = uniqueStrings([...settings.blockedAppBundleIds, ...appBundleIds]);
  }
  if (settingsGuarded) {
    appBundleIds = appMode === "allowlist"
      ? appBundleIds.filter((bundleId) => !IOS_GRAYSCALE_GUARD_BUNDLE_IDS.includes(bundleId))
      : uniqueStrings([...appBundleIds, ...IOS_GRAYSCALE_GUARD_BUNDLE_IDS]);
  }

  const profileAllowedSites = limitOnly
    ? []
    : profile?.allowedSites || [];
  const profileBlockedSites = withoutPriorityBlockedSites(limitOnly ? [] : profile?.blockedSites || []);
  const retainedBaselineBlockedSites = activePhonePolicy || limitOnly
    ? withoutPriorityBlockedSites(baselineProfile?.blockedSites || [])
    : [];
  const activeLimitBundleIds = uniqueStrings(activePhoneLimitBlocks.flatMap((block) => block.apps || []).filter(isLikelyIosBundleId));
  const activeLimitSites = uniqueStrings(activePhoneLimitBlocks.flatMap((block) => block.sites || []));
  const profilePatterns = limitOnly ? [] : profile?.blockedUrlPatterns || [];
  const retainedBaselinePatterns = activePhonePolicy || limitOnly
    ? baselineProfile?.blockedUrlPatterns || []
    : [];
  const focusedSocialSettings = normalizeFocusedSocialSettings(settings.focusedSocial);
  const socialDeniedUrls = focusedSocialEnforcementActive
    ? focusedSocialDeniedUrls(focusedSocialSettings)
    : [];
  const includeFocusedSocialNativeApps = settings.blockApps
    && focusedSocialEnforcementActive
    && appMode !== "allowlist";
  const permanentDeniedUrls = urlsFromPatterns([
    ...DEFAULT_EXPLICIT_SEARCH_TERMS.filter((term) => (
      !IOS_COMPANION_ONLY_EXPLICIT_SEARCH_TERM_KEYS.has(normalizedExplicitSearchTerm(term))
    )),
    ...DEFAULT_ALWAYS_BANNED_URL_PATTERNS
  ], true).concat(urlsFromSiteTargets(DEFAULT_EXPLICIT_BLOCKED_SITES));
  const policyDeniedUrls = [
    ...urlsFromSiteTargets(activeLimitSites),
    ...urlsFromSiteTargets(profileBlockedSites),
    ...urlsFromPatterns(profilePatterns, usesAutomaticExplicitUrlPolicy(profile)),
    ...urlsFromPatterns(socialDeniedUrls, true, true),
    ...urlsFromSiteTargets(retainedBaselineBlockedSites),
    ...urlsFromPatterns(retainedBaselinePatterns, usesAutomaticExplicitUrlPolicy(baselineProfile))
  ];
  const priorityDeniedUrls = priorityUrlsFromSiteTargets([
    ...IOS_PRIMARY_ADULT_BLOCKED_SITES,
    ...DEFAULT_FILTER_BYPASS_BLOCKED_SITES
  ]);
  const adultDeniedUrls = urlsFromSiteTargets(adultBlocklistPreloadDomains(state));
  let deniedUrls = !settings.blockWeb && !fullLockoutActive
    ? []
    : fullLockoutActive
    ? []
    : enforcementActive && webMode === "allowlist"
    ? prioritizedDenyUrls(permanentDeniedUrls, policyDeniedUrls)
    : prioritizedDenyUrlsWithAdultReserve(
      permanentDeniedUrls,
      policyDeniedUrls,
      settings.deniedUrls,
      priorityDeniedUrls,
      adultDeniedUrls
    );
  let allowedUrls = !enforcementActive || (!settings.blockWeb && !fullLockoutActive)
    ? []
    : fullLockoutActive
    ? [...IOS_PANIC_ALLOWED_URLS]
    : webMode === "allowlist"
    ? uniqueUrls([
      ...urlsFromSiteTargets(profileAllowedSites),
      ...settings.allowedUrls,
      ...IOS_SOCIAL_COMPANION_ALLOWED_URLS,
      ...(settings.socialContainer ? Object.entries(IOS_EXPANDED_SOCIAL_ALLOWED_URLS).flatMap(([id, urls]) => {
        const service = id as keyof typeof IOS_EXPANDED_SOCIAL_ALLOWED_URLS;
        const companion = IOS_SOCIAL_COMPANION_BUNDLE_IDS[service];
        return (appMode === "allowlist" ? appBundleIds.includes(companion)
          : !appBundleIds.includes(companion) && settings.allowedAppBundleIds.includes(companion))
          || (focusedSocialEnforcementActive && focusedSocialSettings[service].enabled)
          ? [...urls] : [];
      }) : [])
    ])
    : limitOnly ? [] : uniqueUrls(settings.allowedUrls);
  if (includeFocusedSocialNativeApps) {
    appBundleIds = uniqueStrings([
      ...appBundleIds,
      ...focusedSocialBlockedBundleIds(focusedSocialSettings)
    ]);
  }
  if (settings.blockApps && fullBrickActive && appMode !== "allowlist") {
    appBundleIds = uniqueStrings([
      ...appBundleIds,
      ...Object.values(IOS_SOCIAL_COMPANION_BUNDLE_IDS)
    ]);
  }
  if (settings.blockApps && focusedSocialEnforcementActive && appMode === "allowlist") {
    appBundleIds = uniqueStrings([
      ...appBundleIds,
      IOS_APP_STORE_BUNDLE_ID,
      ...Object.values(IOS_SOCIAL_COMPANION_BUNDLE_IDS)
    ]);
  }
  if (enforcementActive && appMode === "allowlist" && activeLimitBundleIds.length) {
    appBundleIds = withoutBundleIds(appBundleIds, activeLimitBundleIds);
  }
  if (enforcementActive && webMode === "allowlist" && activeLimitSites.length) {
    allowedUrls = withoutSiteTargets(allowedUrls, activeLimitSites);
  }
  if (enforcementActive && settings.blockApps && appMode !== "allowlist" && activeLimitBundleIds.length) {
    appBundleIds = uniqueStrings([
      ...appBundleIds,
      ...activeLimitBundleIds
    ]);
  }
  const managedHelperAppBundleIds = settings.blockApps && focusedSocialEnforcementActive
    ? [...IOS_MANAGED_HELPER_APP_BUNDLE_IDS]
    : [];
  if (managedHelperAppBundleIds.length) {
    appBundleIds = appMode === "allowlist"
      ? withoutBundleIds(appBundleIds, managedHelperAppBundleIds)
      : uniqueStrings([...appBundleIds, ...managedHelperAppBundleIds]);
  }

  if (settings.socialContainer && settings.blockApps && !fullLockoutActive) {
    const containerId = IOS_SOCIAL_COMPANION_BUNDLE_IDS.instagram;
    const serviceDomains = {
      instagram: ["instagram.com"], youtube: ["youtube.com", "youtu.be"],
      snapchat: ["snapchat.com"], linkedin: ["linkedin.com"],
      facebook: ["facebook.com", "messenger.com"], x: ["x.com", "twitter.com"],
      tiktok: ["tiktok.com"], reddit: ["reddit.com"]
    };
    const services = Object.entries(IOS_SOCIAL_COMPANION_BUNDLE_IDS);
    const blockedServices = services.filter(([, id]) => appMode === "allowlist"
      ? !appBundleIds.includes(id) : appBundleIds.includes(id));
    if (fullBrickActive || blockedServices.length === services.length) {
      appBundleIds = appMode === "allowlist"
        ? withoutBundleIds(appBundleIds, [containerId])
        : uniqueStrings([...appBundleIds, containerId]);
    } else {
      // iOS sees one binary. Translate each old companion's app restriction to
      // its service domains, retaining all existing URL/content restrictions.
      // Never turn one service's exhausted limit into a block on every service.
      if (!settings.blockWeb) throw new Error("Vigil Social requires the supervised web filter to preserve per-service app restrictions.");
      const domains = blockedServices.flatMap(([id]) => serviceDomains[id as keyof typeof serviceDomains]);
      deniedUrls = prioritizedDenyUrlsWithAdultReserve(
        permanentDeniedUrls, [...urlsFromSiteTargets(domains), ...policyDeniedUrls],
        settings.deniedUrls, priorityDeniedUrls, adultDeniedUrls
      );
      allowedUrls = withoutSiteTargets(allowedUrls, domains);
      appBundleIds = appMode === "allowlist"
        ? uniqueStrings([...appBundleIds, containerId])
        : withoutBundleIds(appBundleIds, [containerId]);
    }
  }

  const supplementalDeniedUrls = settings.blockWeb && !fullLockoutActive
    ? uniqueUrls([
      ...urlsFromSiteTargets(IOS_SUPPLEMENTAL_ADULT_BLOCKED_SITES),
      // Whole-service limits consume primary slots. Carry every curated deny
      // displaced by that growth in the existing supplemental BuiltIn payload,
      // preserving both priority coverage and the primary adult reserve.
      ...priorityDeniedUrls.filter((url) => !deniedUrls.includes(url)),
      ...IOS_IN_APP_BROWSER_DENIES.filter(url => !deniedUrls.includes(url))
    ]) : [];

  return {
    profileName,
    appMode,
    webMode,
    enforcementActive,
    fullLockoutActive,
    protectionActive,
    focusedSocialEnforcementActive,
    appBundleIds,
    deniedUrls,
    supplementalDeniedUrls,
    allowedUrls,
    managedHelperAppBundleIds,
    focusedSocial: focusedSocialSummary(focusedSocialSettings, {
      includeDeniedUrls: focusedSocialEnforcementActive && settings.blockWeb && webMode !== "allowlist",
      includeNativeApps: includeFocusedSocialNativeApps,
      includeWebClips: false
    }),
    grayscale: {
      desired: grayscale.desired,
      reason: grayscale.reason,
      label: grayscale.label,
      source: grayscale.source,
      settingsGuarded
    }
  };
}

export function normalizeBundleIds(values: unknown): string[] {
  const source = Array.isArray(values) ? values : String(values || "").split(/\r?\n|,/);
  const seen = new Set<string>();
  const output: string[] = [];
  for (const raw of source) {
    const value = String(raw || "").trim();
    if (!value || !IOS_BUNDLE_ID_PATTERN.test(value)) continue;
    const key = value.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    output.push(value);
  }
  return output.sort((a, b) => a.localeCompare(b));
}

function isLikelyIosBundleId(value: unknown): value is string {
  const text = String(value || "").trim();
  return text.includes(".") && IOS_BUNDLE_ID_PATTERN.test(text);
}

export function normalizeUrlList(values: unknown): string[] {
  const source = Array.isArray(values) ? values : String(values || "").split(/\r?\n|,/);
  return uniqueUrls(source.flatMap(urlsFromInput));
}

function currentIosSettings(state: VigilState): IosSettings {
  const normalized = normalizeIosSettings({
    enabled: state.deviceControls?.ios?.enabled,
    mode: state.deviceControls?.ios?.mode,
    webMode: state.deviceControls?.ios?.webMode,
    blockApps: state.deviceControls?.ios?.blockApps,
    blockWeb: state.deviceControls?.ios?.blockWeb,
    hardenRemoval: state.deviceControls?.ios?.hardenRemoval,
    restrictInstallAndErase: state.deviceControls?.ios?.restrictInstallAndErase,
    allowSafariHistoryClearing: state.deviceControls?.ios?.allowSafariHistoryClearing,
    blockedAppBundleIds: state.deviceControls?.ios?.blockedAppBundleIds,
    allowedAppBundleIds: state.deviceControls?.ios?.allowedAppBundleIds,
    deniedUrls: state.deviceControls?.ios?.deniedUrls,
    allowedUrls: state.deviceControls?.ios?.allowedUrls,
    focusedSocial: state.deviceControls?.ios?.focusedSocial
  }, state.deviceControls?.ios || {});
  return {
    ...normalized,
    removalPassword: state.deviceControls?.ios?.removalPassword || null
  };
}

function disabledPolicyTargets(settings: IosSettings): IosPolicyTargets {
  return {
    profileName: "iPhone blocking disabled",
    appMode: settings.mode,
    webMode: settings.webMode,
    enforcementActive: false,
    fullLockoutActive: false,
    protectionActive: false,
    focusedSocialEnforcementActive: false,
    appBundleIds: [],
    deniedUrls: [],
    supplementalDeniedUrls: [],
    allowedUrls: [],
    managedHelperAppBundleIds: [],
    focusedSocial: focusedSocialSummary(settings.focusedSocial, {
      includeDeniedUrls: false,
      includeNativeApps: false,
      includeWebClips: false
    }),
    grayscale: {
      desired: false,
      reason: "ios-policy-disabled",
      label: "iPhone policy off",
      source: "normal",
      settingsGuarded: false
    }
  };
}

function restrictionsPayload(settings: IosSettings, targets: IosPolicyTargets): MobileConfigPayload | null {
  if (!settings.enabled) return null;
  const safariRestrictions = {
    allowSafariHistoryClearing: settings.allowSafariHistoryClearing !== false,
    allowSafariPrivateBrowsing: settings.allowSafariHistoryClearing !== false
  };
  if (!targets.enforcementActive) {
    return commonPayload("com.apple.applicationaccess", "Always-on Content Protection", "restrictions", {
      allowAppInstallation: true,
      allowAppRemoval: true,
      allowEraseContentAndSettings: true,
      allowHostPairing: true,
      ...safariRestrictions,
      allowUIAppInstallation: true,
      allowUIConfigurationProfileInstallation: false,
      allowVPNCreation: false,
      allowWebDistributionAppInstallation: true,
      blockedAppBundleIDs: settings.blockApps ? targets.appBundleIds : undefined,
      forceAutomaticDateAndTime: false
    });
  }
  const restrictions: UnknownRecord = { ...safariRestrictions };
  if ((settings.blockApps || targets.grayscale.settingsGuarded || targets.fullLockoutActive) && targets.appBundleIds.length) {
    if (targets.appMode === "allowlist") restrictions.allowListedAppBundleIDs = targets.appBundleIds;
    else restrictions.blockedAppBundleIDs = targets.appBundleIds;
  }

  if (targets.enforcementActive && settings.restrictInstallAndErase) {
    restrictions.allowAppInstallation = false;
    restrictions.allowAppRemoval = false;
    restrictions.allowEraseContentAndSettings = false;
    restrictions.allowHostPairing = false;
    restrictions.allowUIAppInstallation = false;
    restrictions.allowUIConfigurationProfileInstallation = false;
    restrictions.allowVPNCreation = false;
    restrictions.allowWebDistributionAppInstallation = false;
    restrictions.forceAutomaticDateAndTime = true;
  }

  if (!Object.keys(restrictions).length) return null;
  return commonPayload("com.apple.applicationaccess", "iPhone Restrictions", "restrictions", restrictions);
}

function webContentFilterPayload(settings: IosSettings, targets: IosPolicyTargets): MobileConfigPayload | null {
  if (!settings.enabled) return null;
  if (!settings.blockWeb && !targets.fullLockoutActive) return null;
  if (!targets.enforcementActive && !targets.deniedUrls.length) return null;
  const content: UnknownRecord & {
    AutoFilterEnabled: boolean;
    FilterType: string;
    AllowListBookmarks?: Array<{ Title: string; URL: string }>;
    DenyListURLs?: string[];
    SafariHistoryRetentionEnabled: boolean;
  } = {
    AutoFilterEnabled: true,
    FilterType: "BuiltIn",
    PermittedURLs: [...APPLE_CONTENT_FILTER_PERMITTED_URLS],
    SafariHistoryRetentionEnabled: settings.allowSafariHistoryClearing === false
  };

  if (targets.webMode === "allowlist") {
    content.AllowListBookmarks = targets.allowedUrls.map((url: string) => ({
      Title: bookmarkTitle(url),
      URL: url
    }));
  }
  if (targets.deniedUrls.length) {
    content.DenyListURLs = targets.deniedUrls;
  }

  if (!content.DenyListURLs?.length && !content.AllowListBookmarks?.length) return null;
  return commonPayload("com.apple.webcontent-filter", "iPhone Web Filter", "web-filter", content);
}

function safeSearchDnsPayload(settings: IosSettings): MobileConfigPayload | null {
  if (!settings.enabled || !settings.blockWeb) return null;
  return commonPayload("com.apple.dnsSettings.managed", "Google SafeSearch Filter", "safe-search-dns", {
    DNSSettings: {
      DNSProtocol: "HTTPS",
      ServerURL: IOS_SAFE_SEARCH_DOH_URL,
      SupplementalMatchDomains: [...IOS_GOOGLE_SAFE_SEARCH_DOMAINS]
    }
  });
}

function commonPayload(type: string, name: string, suffix: string, values: UnknownRecord = {}, identifierPrefix = IOS_PROFILE_IDENTIFIER): MobileConfigPayload {
  return {
    ...values,
    PayloadDescription: `${name} generated by ${APP_NAME}.`,
    PayloadDisplayName: name,
    PayloadIdentifier: `${identifierPrefix}.${suffix}`,
    PayloadType: type,
    PayloadUUID: stableIosPayloadUuid(`${identifierPrefix}.${suffix}`),
    PayloadVersion: 1
  };
}

export function stableIosPayloadUuid(seed: string): string {
  const bytes = Buffer.from(createHash("sha256").update(seed).digest().subarray(0, 16));
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = bytes.toString("hex");
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join("-").toUpperCase();
}

function urlsFromSiteTargets(values: readonly unknown[]): string[] {
  return expandSiteTargets(values).flatMap(urlsFromInput);
}

function deliveredAdultBlocklistDomainCount(state: VigilState, deniedUrls: readonly string[]): number {
  const deliveredUrls = new Set(deniedUrls.map((url) => url.toLowerCase()));
  const adultDomains = [...new Set([
    ...DEFAULT_PRIORITY_ADULT_BLOCKED_SITES,
    ...adultBlocklistPreloadDomains(state)
  ])];
  return adultDomains.filter((domain) =>
    urlsFromSiteTargets([domain]).some((url) => deliveredUrls.has(url.toLowerCase()))
      || deliveredUrls.has(`https://${normalizeHost(domain)}/`)
  ).length;
}

function urlsFromPatterns(values: readonly unknown[], automatic = false, trustedRoutes = false): string[] {
  return (values || []).flatMap((value) => {
    const explicitSearchUrls = urlsForExplicitSearchTerm(value, automatic);
    if (explicitSearchUrls.length) return explicitSearchUrls;
    if (automatic) {
      const precise = applePresetUrlPatternVariants(value, trustedRoutes);
      if (precise !== null) return precise.flatMap(urlsFromInput);
      if (IOS_EXPLICIT_SEARCH_TERM_KEYS.has(normalizedExplicitSearchTerm(value))) return [];
    }
    return urlsFromInput(value);
  });
}

const APPLE_AUTOMATIC_MEDIA_PHRASES: Record<string, readonly string[]> = {
  porn: ["porn videos", "porn photos"],
  porno: ["porno videos"],
  hentai: ["hentai comics", "hentai manga"],
  xxx: ["xxx videos"],
  "18+": ["18+ adult videos"],
  "18plus": ["18+ adult videos"],
  "18-plus": ["18+ adult videos"]
};

function appleMediaPhraseEncodings(value: unknown): string[] {
  return (APPLE_AUTOMATIC_MEDIA_PHRASES[normalizedExplicitSearchTerm(value)] || [])
    .flatMap(phrase => {
      const encoded = encodeURIComponent(phrase);
      return [encoded, encoded.replaceAll("%20", "+")];
    });
}

/**
 * Apple supports literal substrings, not query-token boundaries or regexes.
 * Keep automatic lexical checks in the runtime/companions, export conservative
 * explicit media phrases, and bound generated routes with a terminal slash.
 * Apple's schema confirms /a/ still matches /a and descendants, without /apple.
 * https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.webcontent-filter.yaml
 * Authored rules return null so their literal-prefix semantics stay intact.
 */
export function applePresetUrlPatternVariants(value: unknown, trustedRoute = false): string[] | null {
  if (isAutomaticExplicitKeywordPattern(value)) return [];
  const normalized = normalizeUrlPattern(value);
  const generated = [...DEFAULT_EXPLICIT_URL_PATTERNS, ...DEFAULT_ALWAYS_BANNED_URL_PATTERNS, ...DEFAULT_SHORT_FORM_URL_PATTERNS]
    .some(pattern => normalizeUrlPattern(pattern) === normalized);
  if ((!generated && !trustedRoute) || !normalized.includes("/")) return null;
  const absolute = /^https?:\/\//iu.test(String(value));
  let parsed: URL;
  try { parsed = new URL(absolute ? String(value) : `https://${normalized}`); } catch { return null; }
  if (!trustedRoute && matchGeneratedPresetUrlPattern(value, parsed) === null) return null;
  if (parsed.search) {
    // Companion probes are exact trusted HTTPS URLs, not explicit-search terms.
    // Keep their query so each feature remains detectable without blocking the
    // service root or adding HTTP/host variants to Apple's limited deny list.
    if (trustedRoute && absolute && parsed.protocol === "https:"
      && parsed.searchParams.size === 1 && parsed.searchParams.has("__vigil_feature")) {
      return [parsed.toString()];
    }
    return [...parsed.searchParams].flatMap(([name, term]) => appleMediaPhraseEncodings(term)
      .map(encoded => `${absolute ? `${parsed.protocol}//` : ""}${parsed.hostname}${parsed.pathname}?${name}=${encoded}`));
  }
  if (parsed.pathname !== "/" && !parsed.pathname.endsWith("/")) parsed.pathname += "/";
  return [absolute ? parsed.toString() : `${parsed.hostname}${parsed.pathname}`];
}

function priorityUrlsFromSiteTargets(values: readonly unknown[]): string[] {
  const domains = uniqueUrls(values.map((value) => normalizeHost(value)).filter(Boolean));
  const breadthUrls = domains.map((domain) => `https://${domain}/`);
  const httpProxyUrls = domains
    .filter((domain) => IOS_HTTP_PRIORITY_BLOCKED_SITE_KEYS.has(domain))
    .map((domain) => `http://${domain}/`);
  // Guarantee the requested couple-hundred-domain breadth first, then harden
  // confirmed plain-HTTP proxies before spending remaining slots on lower-risk
  // VPN distributors at the tail of the curated list.
  return uniqueUrls([
    ...breadthUrls.slice(0, MIN_PRIORITY_DOMAIN_BREADTH),
    ...httpProxyUrls,
    ...breadthUrls.slice(MIN_PRIORITY_DOMAIN_BREADTH)
  ]);
}

function urlsForExplicitSearchTerm(value: unknown, automatic = false): string[] {
  const term = normalizedExplicitSearchTerm(value);
  if (!term || !IOS_EXPLICIT_SEARCH_TERM_KEYS.has(term)) return [];
  if (IOS_COMPANION_ONLY_EXPLICIT_SEARCH_TERM_KEYS.has(term)) return [];
  const encoded = automatic ? appleMediaPhraseEncodings(term) : [encodeURIComponent(term)];
  if (!encoded.length) return [];
  const prefixes = [...IOS_EXPLICIT_SEARCH_URL_PREFIXES];
  if (IOS_ARCHIVE_EXPLICIT_SEARCH_TERM_KEYS.has(term)) prefixes.push(IOS_ARCHIVE_EXPLICIT_SEARCH_URL_PREFIX);
  if (term === "porn") prefixes.push(IOS_ARCHIVE_ADVANCED_EXPLICIT_SEARCH_URL_PREFIX);
  return prefixes.flatMap(prefix => encoded.map(query => `${prefix}${query}`));
}

function normalizedExplicitSearchTerm(value: unknown): string {
  const term = String(value || "").trim().toLowerCase();
  if (!term) return "";
  try {
    return decodeURIComponent(term).trim().toLowerCase();
  } catch {
    return term;
  }
}

function hasExplicitSearchProtection(deniedUrls: readonly string[]): boolean {
  return deniedUrls.some((url) => IOS_EXPLICIT_SEARCH_URL_PREFIXES.some((prefix) => url.startsWith(prefix)));
}

function urlsFromInput(value: unknown): string[] {
  const input = String(value || "").trim().toLowerCase();
  if (!input || input.startsWith("/") || !/[a-z0-9]/i.test(input)) return [];
  try {
    const parsed = input.includes("://") ? new URL(input) : null;
    if (parsed && ["http:", "https:"].includes(parsed.protocol)) {
      return [parsed.toString()];
    }
  } catch {
    // Fall through to host/path handling.
  }

  const stripped = input.replace(/^https?:\/\//, "").replace(/^www\./, "").replace(/\s+/g, "");
  if (!stripped || stripped.startsWith("/") || !stripped.includes(".")) return [];
  const slashIndex = stripped.indexOf("/");
  const host = slashIndex === -1 ? stripped.replace(/\/+$/, "") : stripped.slice(0, slashIndex);
  const path = slashIndex === -1 ? "/" : stripped.slice(slashIndex) || "/";
  return iosUrlHostVariants(host).flatMap((variant) => [`https://${variant}${path}`, `http://${variant}${path}`]);
}

function uniqueUrls(values: readonly unknown[]): string[] {
  const seen = new Set<string>();
  const output: string[] = [];
  for (const raw of values || []) {
    const value = String(raw || "").trim();
    if (!value) continue;
    const key = value.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    output.push(value);
  }
  return output;
}

/**
 * Apple's built-in web filter accepts at most 500 deny-list URLs. Keep the
 * small, intentional protections ahead of the bulk adult-domain preload so a
 * large source cannot evict permanent, active-policy, or user-configured URLs.
 */
function prioritizedDenyUrls(...priorityGroups: ReadonlyArray<readonly unknown[]>): string[] {
  return uniqueUrls(priorityGroups.flat()).slice(0, MAX_DENY_URLS);
}

function prioritizedDenyUrlsWithAdultReserve(
  permanentUrls: readonly unknown[],
  policyUrls: readonly unknown[],
  userUrls: readonly unknown[],
  priorityDomainUrls: readonly unknown[],
  adultUrls: readonly unknown[]
): string[] {
  const candidates = uniqueUrls([...permanentUrls, ...policyUrls, ...userUrls]);
  // Apple's BuiltIn list uses literal URL substrings (WebContentFilter docs).
  // A q=porn entry already covers q=porno, /shorts covers /shorts/,
  // and a blocked root URL covers paths and queries beneath that root.
  // Reclaim those duplicate slots without removing any covered URL or reducing
  // the reserved bulk-adult coverage when a curated domain is added.
  // Apple also treats a leading www label as equivalent to the bare host.
  const coverageKeys = candidates.map(url => url.replace(/^(https?:\/\/)www\./, "$1"));
  const higherPriority = candidates.filter((_url, index) =>
    !coverageKeys.some((other, otherIndex) => otherIndex !== index
      && coverageKeys[index].startsWith(other)
      && (other !== coverageKeys[index] || otherIndex < index)));
  const alreadyCovered = new Set([...higherPriority, ...priorityDomainUrls].map((url) => String(url).toLowerCase()));
  const novelAdultUrls = uniqueUrls(adultUrls).filter((url) => !alreadyCovered.has(url.toLowerCase()));
  const adultReserve = Math.min(MIN_BULK_ADULT_DENY_URLS, novelAdultUrls.length);
  const coveredByPolicy = new Set(higherPriority.map(url => url.toLowerCase()));
  const novelPriorityUrls = uniqueUrls(priorityDomainUrls).filter(url => !coveredByPolicy.has(url.toLowerCase()));
  const priorityDomainBudget = Math.max(0, MAX_DENY_URLS - higherPriority.length - adultReserve);
  return uniqueUrls([
    ...higherPriority,
    ...novelPriorityUrls.slice(0, priorityDomainBudget),
    ...novelAdultUrls
  ]).slice(0, MAX_DENY_URLS);
}

function iosUrlHostVariants(host: string): string[] {
  const normalized = String(host || "").trim().toLowerCase();
  if (!normalized) return [];
  // Apple's BuiltIn filter treats a leading www label as equivalent to the
  // bare host, so emitting both consumes scarce deny-list capacity without
  // increasing coverage.
  return [normalized];
}

function withoutPriorityBlockedSites(values: readonly string[]): string[] {
  return values.filter((value) => !IOS_PRIORITY_BLOCKED_SITE_KEYS.has(normalizeHost(value)));
}

function uniqueStrings(values: readonly unknown[]): string[] {
  const seen = new Set<string>();
  const output: string[] = [];
  for (const raw of values || []) {
    const value = String(raw || "").trim();
    if (!value) continue;
    const key = value.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    output.push(value);
  }
  return output.sort((a, b) => a.localeCompare(b));
}

function withoutBundleIds(values: readonly string[], bundleIdsToRemove: readonly string[]): string[] {
  const blocked = new Set(bundleIdsToRemove.map((value) => value.toLowerCase()));
  return values.filter((value) => !blocked.has(value.toLowerCase()));
}

function withoutSiteTargets(values: readonly string[], siteTargetsToRemove: readonly string[]): string[] {
  return values.filter((value) => {
    try {
      return !hostMatchesSiteTargets(new URL(value).hostname, siteTargetsToRemove);
    } catch {
      return true;
    }
  });
}

function includesBundleId(values: readonly string[], bundleId: string): boolean {
  const expected = bundleId.toLowerCase();
  return values.some((value) => value.toLowerCase() === expected);
}

function bookmarkTitle(value: string): string {
  try {
    const url = new URL(value);
    return url.hostname.replace(/^www\./, "");
  } catch {
    return String(value || "Allowed Site").slice(0, 48);
  }
}

function randomRemovalPassword(): string {
  return randomBytes(18).toString("base64url");
}

function normalizeChoice(value: unknown, allowed: string[], fallback: string): string {
  const text = String(value || "");
  return allowed.includes(text) ? text : fallback;
}

export function normalizeIosManageEngineGeneration(value: unknown): IosManageEngineGeneration | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const record = value as UnknownRecord;
  const generatedAt = String(record.generatedAt || "").trim();
  const generation = String(record.generation || "").trim();
  const profileHash = String(record.profileHash || "").trim().toLowerCase();
  if (Number(record.version) !== 1) return null;
  if (!generatedAt || !Number.isFinite(Date.parse(generatedAt))) return null;
  if (!generation || generation.length > 200) return null;
  if (!/^[a-f0-9]{64}$/u.test(profileHash)) return null;
  return { version: 1, generatedAt, generation, profileHash };
}
