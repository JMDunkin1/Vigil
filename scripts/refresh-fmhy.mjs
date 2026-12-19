import { readFile, rename, writeFile } from "node:fs/promises";
import { fetchFmhyHosts } from "../src/fmhyDirectory.ts";

const path = new URL("../src/fmhyHosts.json", import.meta.url);
const previous = JSON.parse(await readFile(path, "utf8"));
try {
  const hosts = await fetchFmhyHosts(previous);
  if (JSON.stringify(previous) !== JSON.stringify(hosts)) {
    const staging = new URL(path.href + "." + process.pid + ".tmp");
    await writeFile(staging, JSON.stringify(hosts, null, 2) + "\n", { flag: "wx" });
    await rename(staging, path);
  }
  console.log("FMHY video directory verified, %d hosts.", hosts.length);
} catch (error) {
  if (previous.length < 500 || !process.argv.includes("--offline-ok")) throw error;
  console.warn("Keeping the last verified FMHY directory.", error.message);
}
