import { pathToFileURL } from "node:url";

// Only the running runtime may commit the snapshot and enqueue its phone artifact.
// Older installations have a replacement-only refresh endpoint. Never fall back to it.
export async function extendAdultBlocklist(server) {
  try {
    const response = await fetch(new URL("/api/adult-blocklist/extend", server), {
      method: "POST", headers: { "Content-Type": "application/json", "X-Vigil-Intent": "vigil-app" },
      body: "{}", redirect: "error", signal: AbortSignal.timeout(165_000)
    });
    const report = await response.json().catch(() => ({}));
    if (response.status === 404) throw new Error("The installed Mac runtime needs the additive blocklist update.");
    if (!response.ok || !report.ok || !Number.isSafeInteger(report.added) || !Array.isArray(report.skipped)) {
      throw new Error(report.error || `Blocklist check failed (HTTP ${response.status}).`);
    }
    const skipped = report.skipped.length ? ` Skipped ${report.skipped.join(", ")}.` : "";
    return { ...report, message: `Adult blocklist added ${report.added} domains, ${report.domainCount} total.${skipped}` };
  } catch (error) {
    return { ok: false, message: `Adult blocklist refresh unconfirmed. ${error.message}` };
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const result = await extendAdultBlocklist(process.env.VIGIL_URL || `http://127.0.0.1:${process.env.VIGIL_PORT || 8787}`);
  console.log(result.message);
}
