import { readFile, rename, writeFile } from "node:fs/promises";
import { fetchFmhyDirectory } from "../src/fmhyDirectory.ts";
import { fetchAnimeIndex } from "../src/animeCatalog.ts";

const source = name => new URL("../src/" + name + ".json", import.meta.url);
const load = async name => JSON.parse(await readFile(source(name), "utf8"));
async function save(name, previous, data) {
  if (JSON.stringify(previous) === JSON.stringify(data)) return;
  const path = source(name);
  const staging = new URL(path.href + "." + process.pid + ".tmp");
  await writeFile(staging, JSON.stringify(data, null, 2) + "\n", { flag: "wx" });
  await rename(staging, path);
}

const previous = await load("fmhyHosts");
const previousAnime = await load("fmhyAnimeHosts");
try {
  const { hosts, anime } = await fetchFmhyDirectory(previous, previousAnime);
  await save("fmhyAnimeHosts", previousAnime, anime);
  // Retired mirrors can remain reachable after the directory rotates.
  await save("fmhyHosts", previous, [...new Set([...previous, ...hosts])].sort());
  console.log("FMHY video directory verified, %d hosts including %d anime hosts.", hosts.length, anime.length);
} catch (error) {
  if (previous.length < 500 || previousAnime.length < 40 || !process.argv.includes("--offline-ok")) throw error;
  console.warn("Keeping the last verified FMHY directory.", error.message);
}
const index = await load("animeIndex");
try {
  const current = await fetchAnimeIndex(index);
  await save("animeIndex", index, current);
  console.log("Anime metadata %s verified, %d keys.", current.date, current.keys.length);
} catch (error) {
  if (index.keys.length < 25000 || !process.argv.includes("--offline-ok")) throw error;
  console.warn("Keeping the last verified anime metadata.", error.message);
}
