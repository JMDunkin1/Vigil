import assert from "node:assert/strict";
import { existsSync } from "node:fs";

// The local simulator utility is intentionally absent from the packaged Mac app.
const root = new URL("../", import.meta.url);
const source = existsSync(new URL("ios/", root)) ? root : new URL("../../", root);
const { parseCommand, selectSimulator, selectPhone } = await import(new URL("scripts/ios-social-simulator.mjs", source).href);

assert.deepEqual(parseCommand([]), { action: "open", phone: false, seconds: 30 });
assert.deepEqual(parseCommand(["record", "10", "--phone"]), { action: "record", phone: true, seconds: 10 });
assert.equal(parseCommand(["instagram"]).phone, false);
assert.equal(parseCommand(["instagram-login"]).phone, false);
assert.equal(parseCommand(["watch", "300"]).seconds, 300);
assert.equal(parseCommand(["shot"]).phone, false);
for (const args of [
  ["update", "--phone"], ["setup", "--phone"], ["instagram", "--phone"], ["--phone"],
  ["record", "0"], ["record", "-1"], ["record", "301"], ["record", "1.5"], ["record", "10", "20"],
  ["watch", "--phone"], ["watch", "0"], ["watch", "301"],
  ["shot", "booted"], ["open", "https://example.com"], ["instagram?url=example"], ["erase"]
]) assert.throws(() => parseCommand(args));

const runtime = "com.apple.CoreSimulator.SimRuntime.iOS-27-3";
const personal = {
  name: "Vigil Social Personal", isAvailable: true, udid: "personal",
  deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
};
const qa = { ...personal, name: "iPhone 17", state: "Booted", udid: "qa" };
assert.equal(selectSimulator({ [runtime]: [qa] }), undefined);
assert.equal(selectSimulator({ [runtime]: [qa, personal] }).udid, "personal");
assert.throws(() => selectSimulator({ [runtime]: [personal, { ...personal, udid: "duplicate" }] }));
assert.throws(() => selectSimulator({ [runtime]: [{ ...personal, isAvailable: false }] }));
const hardware = { deviceType: "iPhone", reality: "physical" };
const connection = { pairingState: "paired", transportType: "localNetwork" };
const phone = { identifier: "physical", hardwareProperties: hardware, connectionProperties: connection };
const sim = { ...phone, identifier: "sim", hardwareProperties: { ...hardware, reality: "simulated" } };
assert.equal(selectPhone([sim, phone]), "physical");
assert.equal(selectPhone([{ identifier: "other", properties: { hardware, connection } }]), "other");
assert.throws(() => selectPhone([sim]));
assert.throws(() => selectPhone([phone, { ...phone, identifier: "another" }]));
assert.throws(() => selectPhone([{ ...phone, connectionProperties: { pairingState: "unpaired" } }]));
