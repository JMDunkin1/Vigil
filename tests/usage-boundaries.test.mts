import assert from "node:assert/strict";
import test from "node:test";
import { defaultState } from "../src/defaults.js";
import { evaluateExtensionCheck } from "../src/extensionPolicy.js";
import { dateKey } from "../src/time.js";
import type { UsageState } from "../src/types.js";
import { recordOpen, recordUsage, syncDeviceUsageSnapshot, usageSummary, UsageSnapshotError } from "../src/usage.js";

const now = new Date(2026, 8, 17, 12);
const at = (ms: number) => new Date(now.getTime() - 60_000 + ms);
const dayKey = dateKey(now);

test("same-app samples retain gaps, backward samples and overlap without double counting", () => {
  const usage: UsageState = {};
  for (const [start, end] of [[5, 7], [10, 12], [9, 11], [1, 2]]) {
    recordUsage(usage, { app: "Editor" }, end - start, now, {
      segment: { startedAt: at(start * 1000), endedAt: at(end * 1000) }
    });
  }
  assert.equal(usageSummary(usage, defaultState(), now).totalSeconds, 6);
  assert.equal(usage[dayKey].devices.computer.totalSeconds, 7);
});

test("overlap boundaries do not compound rounding error", () => {
  const usage: UsageState = {};
  recordUsage(usage, { app: "Editor" }, 10, now, { segment: { startedAt: at(0), endedAt: at(10_000) } });
  syncDeviceUsageSnapshot(usage, {
    device: "phone", totalSeconds: 4, apps: { Phone: 4 }, segmentTimelineComplete: true,
    segments: Array.from({ length: 100 }, (_, i) => ({
      app: "Phone", startedAt: at(i * 100 + 30).toISOString(), endedAt: at(i * 100 + 70).toISOString()
    }))
  }, now);
  const summary = usageSummary(usage, defaultState(), now);
  assert.equal(summary.totalSeconds, 10);
  assert.equal(summary.devices.phone.totalSeconds, 4);
  assert.deepEqual(summary.topApps, [{ name: "Editor", seconds: 6 }, { name: "Phone", seconds: 4 }]);
});

test("invalid snapshots leave no partial day or device in storage", () => {
  for (const updatedAt of ["invalid", new Date(now.getTime() + 600_000).toISOString()]) {
    const usage: UsageState = {};
    assert.throws(() => syncDeviceUsageSnapshot(usage, { device: "phone", dayKey, updatedAt, totalSeconds: 10 }, now), UsageSnapshotError);
    assert.deepEqual(usage, {});
  }
});

test("app and site names are counted as data, including names found on Object.prototype", () => {
  const usage: UsageState = {};
  const sample = { app: "constructor", hostname: "__proto__" };
  recordOpen(usage, sample, null, now);
  recordUsage(usage, sample, 5, now, { segment: { startedAt: at(0), endedAt: at(5000) } });
  const summary = usageSummary(JSON.parse(JSON.stringify(usage)), defaultState(), now);
  assert.deepEqual(summary.topApps, [{ name: sample.app, seconds: 5 }]);
  assert.deepEqual(summary.topSites, [{ name: sample.hostname, seconds: 5 }]);
  assert.equal(summary.openPressure, 1);
  assert.equal(summary.appOpenCount, 1);
  assert.equal(summary.siteOpenCount, 1);
});

test("extension heartbeats split at midnight without creating another foreground timeline", () => {
  const usage: UsageState = {};
  const midnight = new Date(2026, 8, 18, 0, 0, 2);
  evaluateExtensionCheck(defaultState(), usage, {
    url: "https://example.com/", event: "heartbeat", seconds: 5
  }, midnight);
  assert.equal(usage[dayKey].sites["example.com"], 3);
  assert.equal(usage[dateKey(midnight)].sites["example.com"], 2);
  for (const day of Object.values(usage)) assert.equal(day.devices.computer.segments?.length ?? 0, 0);
});
