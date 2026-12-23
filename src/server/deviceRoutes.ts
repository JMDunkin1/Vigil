import type { IncomingMessage, ServerResponse } from "node:http";
import { deviceUsageSyncAuthorization } from "../apiSecurity.js";
import { DEVICE_TARGETS } from "../defaults.js";
import { iosMdmDeviceUsageTokens } from "../iosMdm.js";
import { buildIosConfigurationProfile, ensureIosRemovalPassword, markIosProfileGenerated, normalizeIosSettings } from "../iosProfiles.js";
import { evaluateDeviceLimitBlocks } from "../limits.js";
import { assertProtectedEditAllowed } from "../protection.js";
import { DATA_DIR, addEvent, saveState, saveUsage } from "../store.js";
import { configuredIosPhoneProfileOptions } from "../iosUrlFilterServiceConfiguration.js";
import type { VigilState, UnknownRecord, UsageState } from "../types.js";
import { syncDeviceUsageSnapshot, usageSummary } from "../usage.js";
import { readBody, sendDownload, sendJson } from "./http.js";
import { publicIosState } from "./statePayload.js";

interface GuardResult {
  ok: boolean;
  status?: number;
  error?: string;
  kind?: string;
  deviceId?: string;
}

export interface IosMdmPushResult extends UnknownRecord {
  pushed?: number | boolean;
  failed?: number | boolean;
  queued?: boolean;
}

interface DeviceApiContext {
  state: VigilState;
  usage: UsageState;
  recordIosMdmPolicyQueue: (reason: string) => IosMdmPushResult;
}

export async function handleDeviceApiRoute(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  { state, usage, recordIosMdmPolicyQueue }: DeviceApiContext
): Promise<boolean> {
  const method = request.method || "GET";
  const path = url.pathname;

  if (method === "POST" && path === "/api/devices/ios/settings") {
    const body = await readBody(request);
    assertProtectedEditAllowed(state, { kind: "settings" });
    state.deviceControls.ios = normalizeIosSettings(body, state.deviceControls.ios) as VigilState["deviceControls"]["ios"];
    addEvent(state, "ios_settings_updated", {
      enabled: state.deviceControls.ios.enabled,
      mode: state.deviceControls.ios.mode,
      webMode: state.deviceControls.ios.webMode,
      blockedApps: state.deviceControls.ios.blockedAppBundleIds.length,
      allowedApps: state.deviceControls.ios.allowedAppBundleIds.length
    });
    recordIosMdmPolicyQueue("ios-settings");
    await saveState(state);
    sendJson(response, 200, { ok: true, ios: publicIosState(state.deviceControls.ios) });
    return true;
  }

  if (method === "POST" && path === "/api/devices/ios/usb-profile-apply") {
    const current = state.deviceControls.ios;
    state.deviceControls.ios = normalizeIosSettings({
      enabled: true,
      mode: current.mode || "denylist",
      webMode: current.webMode || "denylist",
      blockApps: current.blockApps !== false,
      blockWeb: current.blockWeb !== false,
      hardenRemoval: current.hardenRemoval !== false,
      restrictInstallAndErase: current.restrictInstallAndErase !== false,
      allowSafariHistoryClearing: current.allowSafariHistoryClearing !== false,
      blockedAppBundleIds: current.blockedAppBundleIds || [],
      allowedAppBundleIds: current.allowedAppBundleIds || [],
      deniedUrls: current.deniedUrls || [],
      allowedUrls: current.allowedUrls || [],
      focusedSocial: current.focusedSocial
    }, current) as VigilState["deviceControls"]["ios"];
    addEvent(state, "ios_usb_profile_apply_prepared", {
      enabled: state.deviceControls.ios.enabled,
      mode: state.deviceControls.ios.mode,
      webMode: state.deviceControls.ios.webMode,
      blockedApps: state.deviceControls.ios.blockedAppBundleIds.length,
      allowedApps: state.deviceControls.ios.allowedAppBundleIds.length
    });
    recordIosMdmPolicyQueue("ios-usb-profile-apply");
    await saveState(state);
    sendJson(response, 200, { ok: true, ios: publicIosState(state.deviceControls.ios) });
    return true;
  }

  if (method === "GET" && path === "/api/devices/ios/profile.mobileconfig") {
    ensureIosRemovalPassword(state);
    const profile = buildIosConfigurationProfile(state, new Date(), configuredIosPhoneProfileOptions(DATA_DIR));
    markIosProfileGenerated(state);
    addEvent(state, "ios_profile_generated", { bytes: Buffer.byteLength(profile) });
    await saveState(state);
    sendDownload(response, 200, profile, "vigil-iphone-lock.mobileconfig", "application/x-apple-aspen-config");
    return true;
  }

  if (method === "POST" && path === "/api/devices/usage") {
    const body = await readBody(request);
    const authorization = deviceUsageSyncAuthorization({
      headers: request.headers,
      url,
      body,
      deviceTokens: iosMdmDeviceUsageTokens(state),
      remoteAddress: request.socket?.remoteAddress || null
    }) as GuardResult;
    if (!authorization.ok) {
      sendJson(response, authorization.status || 403, { error: authorization.error || "Forbidden" });
      return true;
    }

    const now = new Date();
    const result = syncDeviceUsageSnapshot(usage, body, now, {
      allowedDevices: authorization.kind === "device-token" ? ["phone"] : DEVICE_TARGETS
    });
    const newLimitBlocks = evaluateDeviceLimitBlocks(state, usage, result, now);
    if (newLimitBlocks.length) recordIosMdmPolicyQueue("device-usage-limit-block");
    addEvent(state, "device_usage_synced", {
      device: result.device,
      dayKey: result.dayKey,
      totalSeconds: result.deviceTotalSeconds,
      limitBlocks: newLimitBlocks.length
    });
    await saveUsage(usage);
    await saveState(state);
    sendJson(response, 200, { ok: true, result, usage: usageSummary(usage, state, now) });
    return true;
  }

  return false;
}
