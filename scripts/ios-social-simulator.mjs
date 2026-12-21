#!/usr/bin/env node

import { execFile, spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { chmod, mkdir, mkdtemp, open, readFile, rename, rm, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { COMBINED_SOCIAL_SERVICE_IDS, ensurePhoneRuntime } from "./ios-phone-update-cache.mjs";

const execute = promisify(execFile);
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const cache = join(homedir(), "Library", "Caches", "Vigil", "social-simulator");
const name = "Vigil Social Personal";
const bundle = "tech.caseline.vigil.instagram";
const routes = ["home", "instagram-login", ...COMBINED_SOCIAL_SERVICE_IDS];
const help = `npm run ios:sim -- [open|setup|update|status|health|${routes.join("|")}]
npm run ios:sim -- shot [--phone]
npm run ios:sim -- record [seconds] [--phone]
npm run ios:sim -- watch [seconds]

Open resumes the installed simulator. Setup creates it once. Update rebuilds in place.
Capture includes the whole selected display. Keep passwords and codes off screen.
Only shot, record and status support --phone. No automatic device fallback.`;

export function parseCommand(args) {
  const phone = args.at(-1) === "--phone";
  const [action = "open", ...values] = phone ? args.slice(0, -1) : args;
  if (phone && !["status", "shot", "record"].includes(action)) throw new Error(help);
  if (!["open", "setup", "update", "status", "health", "shot", "record", "watch", "--help", ...routes].includes(action)
      || values.length > (["record", "watch"].includes(action) ? 1 : 0)) throw new Error(help);
  const seconds = values[0] ?? "30";
  if (!/^[1-9]\d{0,2}$/u.test(seconds) || Number(seconds) > 300) {
    throw new Error("Choose a capture length of 1–300 whole seconds.");
  }
  return { action, phone, seconds: Number(seconds) };
}

export function selectSimulator(devices) {
  const matches = Object.entries(devices).flatMap(([runtime, list]) =>
    list.filter(device => device.name === name).map(device => ({ ...device, runtime })));
  if (matches.length > 1) throw new Error(`Multiple simulators named ${name}. Rename the extra device in Device Hub.`);
  const device = matches[0];
  if (device && (!device.isAvailable || !device.runtime.includes(".iOS-")
      || !device.deviceTypeIdentifier?.includes(".iPhone-") || !device.udid)) {
    throw new Error(`${name} is unavailable. Check its runtime in Xcode. Its data has been left intact.`);
  }
  return device;
}

export function selectPhone(devices) {
  const phones = devices.filter(device => {
    const hardware = device.properties?.hardware ?? device.hardwareProperties;
    const connection = device.properties?.connection ?? device.connectionProperties;
    return hardware?.reality === "physical" && hardware.deviceType === "iPhone"
      && connection?.pairingState === "paired";
  });
  if (phones.length !== 1 || !phones[0].identifier) throw new Error("Expected exactly one paired physical iPhone.");
  return phones[0].identifier;
}

async function xcrun(...args) {
  const { stdout } = await execute("/usr/bin/xcrun", args, { timeout: 180_000, maxBuffer: 16 * 1024 * 1024 });
  return stdout.trim();
}

async function simulator() {
  const { devices } = JSON.parse(await xcrun("simctl", "list", "devices", "-j"));
  return selectSimulator(devices);
}

async function phoneID() {
  const result = JSON.parse(await xcrun("devicectl", "list", "devices", "--json-output", "-", "--timeout", "10"));
  return selectPhone(result.result.devices);
}

async function run(command, args, stdio = "inherit") {
  await new Promise((accept, reject) => {
    const child = spawn(command, args, { cwd: root, stdio });
    child.once("error", reject);
    child.once("close", (code, signal) => {
      if (code === 0) accept();
      else reject(new Error(`${command} exited with ${signal ?? code}`));
    });
  });
}

// On these runtimes launchd_sim can't discover SafariServices' app-scoped
// loader. Use the matching runtime's actual service locally. Never put it in
// the project, the Xcode product, or an iPhone distribution.
async function installSimulatorApp({ udid, runtime }, app) {
  if (!/^com\.apple\.CoreSimulator\.SimRuntime\.iOS-27-(0|3)$/u.test(runtime)) {
    return xcrun("simctl", "install", udid, app);
  }
  const platform = await execute("/usr/bin/plutil", ["-extract", "DTPlatformName", "raw", join(app, "Info.plist")]);
  if (platform.stdout.trim() !== "iphonesimulator") throw new Error("Expected a simulator product.");
  const loader = "com.apple.SafariServices.ContentBlockerLoader";
  const relative = join("XPCServices", `${loader}.xpc`);
  const runtimeRoot = await xcrun("simctl", "getenv", udid, "SIMULATOR_ROOT");
  if (!runtimeRoot.startsWith("/")) throw new Error("Missing iOS Simulator runtime.");
  const source = join(runtimeRoot, "System/Library/Frameworks/SafariServices.framework", relative);
  const temporary = await mkdtemp(join(cache, "stage-"));
  try {
    const staged = join(temporary, "VigilSocial.app");
    await execute("/usr/bin/codesign", ["--verify", app]);
    await execute("/usr/bin/ditto", [app, staged]);
    await execute("/usr/bin/ditto", [source, join(staged, relative)]);
    await execute("/usr/bin/codesign", ["--force", "-s", "-", "--preserve-metadata=entitlements,identifier,flags,runtime", staged]);
    await execute("/usr/bin/codesign", ["--verify", staged]);
    await xcrun("simctl", "install", udid, staged);
    const installed = await xcrun("simctl", "get_app_container", udid, bundle, "app");
    const executable = join(installed, relative, loader);
    // Simulator's installer treats the nested executable as a data file.
    // Verify it byte for byte before restoring its owner execute bit.
    await execute("/usr/bin/cmp", [join(source, loader), executable]);
    await chmod(executable, (await stat(executable)).mode | 0o100);
    await execute("/usr/bin/codesign", ["--verify", installed]);
  } finally {
    await rm(temporary, { recursive: true, force: true });
  }
}

async function update(device) {
  const { udid } = device;
  const derived = join(cache, "DerivedData");
  const logPath = join(cache, "build.log");
  console.log(`Building Vigil Social for Simulator. Log at ${logPath}`);
  const log = await open(logPath, "w", 0o600);
  try {
    const stdio = ["ignore", log.fd, log.fd];
    await ensurePhoneRuntime(root, () => run("npm", ["run", "build"], stdio));
    await run(process.execPath, ["dist/runtime/scripts/build-ios-social-app.mjs", "all",
      "--configuration", "Release", "--destination", `platform=iOS Simulator,id=${udid}`,
      "--derived-data", derived], stdio);
  } finally {
    await log.close();
  }
  const app = join(derived, "Build", "Products", "Release-iphonesimulator", "VigilSocial.app");
  await installSimulatorApp(device, app);
}

async function launch(udid, route) {
  if (route === "instagram-login") route = "open?url=" + encodeURIComponent("https://www.instagram.com/accounts/login/");
  await xcrun("devicectl", "device", "process", "launch", "--device", udid,
    ...(route ? ["--payload-url", `vigilsocial://${route}`] : []), bundle);
}

async function readHealth(udid) {
  const request = randomUUID().toUpperCase();
  const data = await xcrun("simctl", "get_app_container", udid, bundle, "data");
  await launch(udid, `safari-health?request=${request}`);
  for (let attempt = 0; attempt < 40; attempt++) {
    await delay(250);
    const receipt = await readFile(join(data, "Documents", "vigil-safari-health.json"), "utf8")
      .catch(error => { if (error.code !== "ENOENT") throw error; });
    if (!receipt) continue;
    const state = JSON.parse(receipt);
    if (state.request !== request) continue;
    return state;
  }
  throw new Error("No fresh Safari health report received from Vigil.");
}

async function health(udid) {
  let state = await readHealth(udid);
  // The first extension load can be interrupted while iOS registers an update.
  if (state.shortsFilter === "unavailable") {
    await delay(1200);
    state = await readHealth(udid);
  }
  console.log(`Build ${state.build} • Safari filter ${state.shortsFilter} • Web controls ${state.webControls}`);
  if (state.shortsFilter !== "enabled" || state.webControls !== "enabled") {
    throw new Error("Check both Vigil extensions in simulator Settings → Apps → Safari → Extensions, then run npm run ios:sim -- health.");
  }
}

// A reader may sample this file throughout a reproduction. Publish complete
// frames atomically, without an HTTP listener or a growing screenshot history.
async function watch(udid, seconds) {
  const directory = await mkdtemp(join(cache, "watch-"));
  const latest = join(directory, "latest.jpg");
  const next = join(directory, "next.jpg");
  const deadline = performance.now() + seconds * 1000;
  const stop = new AbortController();
  const cancel = () => stop.abort();
  process.once("SIGINT", cancel);
  process.once("SIGTERM", cancel);
  try {
    console.log(`Previewing ${name} for ${seconds}s at ${latest}`);
    while (performance.now() < deadline && !stop.signal.aborted) {
      const start = performance.now();
      await execute("/usr/bin/xcrun", ["simctl", "io", udid, "screenshot", "--type=jpeg", next],
        { timeout: 5000, signal: stop.signal });
      await rename(next, latest);
      await delay(Math.max(0, Math.min(start + 500, deadline) - performance.now()), null, { signal: stop.signal });
    }
  } catch (error) {
    if (error.name !== "AbortError") throw error;
  } finally {
    process.off("SIGINT", cancel);
    process.off("SIGTERM", cancel);
    await rm(directory, { recursive: true, force: true });
  }
}

async function capture(id, { action, phone, seconds }) {
  const recording = action === "record";
  const directory = await mkdtemp(join(cache, phone ? "phone-" : "sim-"));
  const output = join(directory, recording ? "screen.mp4" : "screen.png");
  console.log(`Capturing the ${phone ? "paired iPhone" : name} display to ${output}`);
  await run("/usr/bin/xcrun", ["devicectl", "device", "capture", recording ? "screenrecording" : "screenshot",
    "--device", id, "--destination", output, "--timeout", String(recording ? seconds + 30 : 20),
    ...(recording ? ["--duration", String(seconds), "--codec", "h264", "--no-wake-display"] : [])]);
  if (!(await stat(output)).size) throw new Error("Empty screen capture.");
}

async function main() {
  const options = parseCommand(process.argv.slice(2));
  const { action } = options;
  if (action === "--help") return console.log(help);
  process.umask(0o077);
  await mkdir(cache, { recursive: true, mode: 0o700 });
  if (options.phone) {
    const id = await phoneID();
    if (action === "status") {
      const { result } = JSON.parse(await xcrun("devicectl", "device", "info", "details",
        "--device", id, "--timeout", "12", "--json-output", "-"));
      const connection = result.properties?.connection ?? result.connectionProperties;
      return console.log(`Paired iPhone • ${connection.transportType} • ${connection.state ?? connection.tunnelState}`);
    }
    return capture(id, options);
  }
  let device = await simulator();
  if (!device && action === "setup") {
    await xcrun("simctl", "create", name, "iPhone 17");
    device = await simulator();
  }
  if (!device) throw new Error(`${name} missing. For first use run npm run ios:sim -- setup.`);
  const { udid, state, runtime } = device;
  console.log(`${name} • ${runtime.split(".").at(-1)} • ${state} • ${udid}`);
  if (action === "status") return;
  if (["shot", "record", "watch"].includes(action)) {
    if (state !== "Booted") throw new Error("Open Vigil with npm run ios:sim first.");
    if (action === "watch") return watch(udid, options.seconds);
    return capture(udid, options);
  }
  await xcrun("simctl", "bootstatus", udid, "-b");
  const installing = action === "setup" || action === "update";
  if (installing) await update(device);
  if (action === "health") return health(udid);
  await launch(udid, routes.includes(action) ? action : undefined);
  const developer = process.env.DEVELOPER_DIR || (await execute("/usr/bin/xcode-select", ["-p"])).stdout.trim();
  await run("/usr/bin/open", [join(developer, "..", "Applications", "DeviceHub.app"), "--args", "-CurrentDeviceUDID", udid]);
  if (installing) await health(udid);
}

if (resolve(process.argv[1] ?? "") === fileURLToPath(import.meta.url)) {
  await main().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
