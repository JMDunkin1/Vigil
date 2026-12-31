export interface PhoneSuiteOptions {
  allowEditionDowngrade: boolean;
  app: "" | "instagram" | "youtube" | "snapchat" | "linkedin";
  bump: "patch" | "minor" | "major";
  device: string;
  edition: "" | "personal" | "enhanced";
  force: boolean;
  json: boolean;
  pushNotifications: "off" | "development" | "production" | null;
  noPolicy: boolean;
  refreshPolicy: boolean;
  replaceLegacy: boolean;
  verifyServices: boolean;
  server: string;
}

export function parseArguments(args: string[]): { command: string; options: PhoneSuiteOptions };
export function phoneInspectionLaunchArguments(environment?: Record<string, string | undefined>): string[];
export const COMBINED_SOCIAL_SERVICE_IDS: readonly string[];
export function socialContainerSettings(ios: unknown): Record<string, unknown>;
export function validateSocialMigrationLedger(bytes: Uint8Array): Record<string, unknown>;
export function activateSocialContainer<T extends { ok: boolean; detail?: string }>(
  server: string,
  verifyLaunch: () => Promise<T>
): Promise<{ launch: T; settingsChanged: boolean }>;
export function incrementVersion(version: string, level: "patch" | "minor" | "major"): string;
export function iosSdkSupportsDevice(iosSdk: number, deviceOsVersion: string): boolean;
export function isLiveCoreDeviceConnection(device: unknown): boolean;
export function coreDeviceConnectionLabel(device: unknown): "wired" | "wireless" | "connected";
export function isPhoneImplementationFile(path: string): boolean;
export function isSocialAppImplementationFile(path: string, appId: "instagram" | "youtube" | "snapchat" | "linkedin"): boolean;
export function isLegacyPhoneBundleIdentifier(bundleIdentifier: unknown): boolean;
export function policyFreshnessProblems(options?: {
  installedProfileName?: string;
  receiptFingerprint?: string;
  livePolicyFingerprint?: string;
}): string[];
export function preservedPolicyReceipt(receipt: unknown): { policyFingerprint: string; policyArtifactHash: string };
export function receiptPhoneEdition(receipt: unknown): "personal" | "enhanced";
interface PolicyInstallation { stableFilters: boolean; name: string; uuid: string; payloadTypes: string[] }
export function freshSafariInstallation<T extends { PayloadContent: Record<string, unknown>[]; PayloadUUID: string }>(
  profile: T, displayName: string
): { stamped: T; installation: PolicyInstallation; allowsHistory: boolean };
interface PreparedPolicy { installation: PolicyInstallation; policyFingerprint: string; allowsHistory: boolean }
export function applySafariPolicy<T extends PreparedPolicy>(options: {
  device: PolicyPhone; edition: string; previousReceipt: unknown; appChanged: boolean; wirelessTransport?: string;
  previous: unknown; prepared: T; reloadExtensions: () => Promise<boolean>; readPolicy: () => Promise<Buffer>;
  prepare: (current: Buffer) => Promise<T>; readInstalled: () => Promise<unknown>;
  install: (policy: T) => Promise<void>; verify: (previous: unknown, policy: T) => Promise<unknown>;
}): Promise<{ prepared: T; safariReady?: boolean }>;
export function policyInstallConfirmed(previous: unknown, current: unknown, fingerprint: string, installation: PolicyInstallation): boolean;
interface PolicyPhone { udid: string; identifier: string; connection: string }
export function waitForPolicyUsb(device: PolicyPhone, resolvePhone: () => Promise<PolicyPhone>, timeoutMs: number): Promise<boolean>;
export function wirelessProfileTransport(fingerprint: string, list: (transport: string) => Promise<unknown>): Promise<string>;
export function removalPasswordFromProfile(profile: unknown): string;
export interface SafariExtensionUpdateContract {
  bundleIdentifier: string;
  sha256: string;
  manifestVersion: number;
  hostPermissions: string[];
  contentScriptMatches: string[];
  permissions: string[];
}
export function safariExtensionUpdateProblems(
  previousReceipt: unknown,
  nextApps: Array<{
    bundleId: string;
    youtubeInteractionExtension?: SafariExtensionUpdateContract | null;
    signingProfile?: { profiles: Array<{ teamIdentifier: string; applicationIdentifier: string }> };
  }> | null | undefined
): string[];
export interface PhoneBlocklistReadiness {
  ready: boolean;
  path: string;
  domainCount: number;
  snapshotHash: string;
  payloadSha256: string;
  artifactSha256: string;
  bytes: number;
  generatedAt: string;
  source: { id?: string; label?: string; url?: string; homepage?: string; license?: string } | null;
  error: string;
}
export function inspectPhoneBlocklistBytes(value: Uint8Array, path?: string): PhoneBlocklistReadiness;
export function phoneBlocklistReadiness(explicitPath?: string): Promise<PhoneBlocklistReadiness>;
export function blocklistReadinessProblems(readiness: PhoneBlocklistReadiness, serverState?: unknown): string[];
export function deployedBlocklistProblems(receipt: unknown, readiness: PhoneBlocklistReadiness, requiredBundleIds?: string[]): string[];
export function signingCapabilitySummary(variant: unknown): { variant: string; mediaCapability: string };
export function signingExpirationNeedsRenewal(
  expiresAt: string | number | Date | null | undefined,
  now?: string | number | Date,
  renewalWindowMilliseconds?: number
): boolean;
export function implementationFingerprint(edition?: "personal" | "enhanced"): Promise<{
  hash: string;
  edition: "personal" | "enhanced";
  files: Array<{ path: string; bytes: number; sha256: string }>;
  blocklistPath: string;
}>;
export function socialAppImplementationFingerprint(
  appId: "instagram" | "youtube" | "snapchat" | "linkedin"
): Promise<{
  hash: string;
  appId: "instagram" | "youtube" | "snapchat" | "linkedin";
  files: Array<{ path: string; bytes: number; sha256: string }>;
}>;
export function socialAppsNeedingUpdate(
  release: { apps: Record<string, { version: string; build: number; sourceFingerprint?: string }> },
  installedApps?: Array<{ bundleIdentifier?: string; version?: string; bundleVersion?: string | number }>,
  receipt?: unknown,
  selectedAppIds?: Array<"instagram" | "youtube" | "snapchat" | "linkedin"> | null,
  now?: string | number | Date
): Array<"instagram" | "youtube" | "snapchat" | "linkedin">;

export function linkedInReplacementSettings(ios: unknown): {
  blockedAppBundleIds: string[];
  allowedAppBundleIds: string[];
  focusedSocial: Record<string, unknown>;
};
export function activateLinkedInReplacement(server: string, verifyLaunch: () => Promise<{ ok: boolean; detail?: string }>): Promise<void>;
