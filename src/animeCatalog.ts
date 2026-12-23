// Derived from the Anime Offline Database (ODbL 1.0 + DbCL 1.0).
// https://github.com/ipkpjersi/anime-offline-database/blob/master/LICENSE
// Keep a compact lookup key instead of publishing a readable adult catalog
// into every frame. Two independent 32-bit accumulators, never authorization.
export function animeTitleKey(title: string): string {
  const name = title.normalize("NFKD").toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
  if (name.length < 4 || name.length > 200 || /^\d+$/u.test(name)) return "";
  let first = 2166136261, second = 5381;
  for (let i = 0; i < name.length; ++i) {
    first = Math.imul(first ^ name.charCodeAt(i), 16777619);
    second = Math.imul(second, 33) ^ name.charCodeAt(i);
  }
  return (first >>> 0).toString(36).padStart(7, "0") + (second >>> 0).toString(36);
}

// Background only
export type AnimeIndex = { date: string; keys: string[] };
const animeSource = "https://github.com/ipkpjersi/anime-offline-database/releases/download/latest/anime-offline-database.jsonl";
const restrictedTags = new Set(["erotica", "hentai", "harem", "reverse harem", "female harem", "male harem",
  "mixed gender harem", "smut", "ecchi"]);
export async function fetchAnimeIndex(previous: AnimeIndex): Promise<AnimeIndex> {
  const response = await fetch(animeSource, {
    credentials: "omit", referrerPolicy: "no-referrer", cache: "no-store", signal: AbortSignal.timeout(120000)
  });
  if (!response.ok || !response.body || !/^https:\/\/(?:github\.com|release-assets\.githubusercontent\.com)\//u.test(response.url)) {
    throw new Error("Anime metadata unavailable");
  }
  // Stream one line at a time. Never fetch images, streams or links in the data.
  const reader = response.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  const keys = new Set<string>();
  const ordinary = new Set<string>(), canonical = new Set<string>();
  let date = "", buffer = "", bytes = 0, records = 0;
  function ingest(line: string): void {
    if (line.length > 131072) throw new Error("Oversized anime record");
    const row = JSON.parse(line);
    if (!date) {
      if (row.repository !== "https://github.com/ipkpjersi/anime-offline-database"
        || !/^\d{4}-\d{2}-\d{2}$/u.test(row.lastUpdate) || row.lastUpdate < previous.date
        || !(Date.parse(row.lastUpdate) <= Date.now() + 86400000)) throw new Error("Invalid anime release");
      date = row.lastUpdate;
      return;
    }
    if (typeof row.title !== "string" || !Array.isArray(row.tags) || !Array.isArray(row.synonyms)
      || !Array.isArray(row.sources) || ++records > 90000) throw new Error("Invalid anime record");
    if (!row.tags.some((tag: string) => restrictedTags.has(tag))) {
      ordinary.add(animeTitleKey(row.title));
      return;
    }
    canonical.add(animeTitleKey(row.title));
    for (const title of [row.title, ...row.synonyms]) {
      const key = animeTitleKey(title);
      if (key) keys.add(key);
    }
    for (const source of row.sources) {
      const id = /^https:\/\/(myanimelist\.net|anilist\.co)\/anime\/(\d+)$/u.exec(source);
      if (id) keys.add((id[1] === "anilist.co" ? "al:" : "mal:") + id[2]);
    }
    if (keys.size > 100000) throw new Error("Unexpected anime index size");
  }
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      if ((bytes += value.byteLength) > 100_000_000) throw new Error("Oversized anime release");
      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split("\n");
      buffer = lines.pop()!;
      if (buffer.length > 131072) throw new Error("Oversized anime record");
      for (const line of lines) {
        ingest(line);
        if (date === previous.date) return previous;
      }
    }
    const expected = Number(response.headers.get("content-length"));
    if (expected && !response.headers.has("content-encoding") && expected !== bytes) throw new Error("Truncated anime release");
    buffer += decoder.decode();
    if (buffer.trim()) ingest(buffer);
  } finally { await reader.cancel().catch(() => {}); }
  // An ambiguous alias alone must not suppress an unrelated canonical title.
  for (const key of ordinary) if (!canonical.has(key)) keys.delete(key);
  if (records < 39000 || keys.size < 25000 || (previous.keys.length &&
    (previous.keys.filter(key => keys.has(key)).length < previous.keys.length * 0.95
      || keys.size > previous.keys.length * 1.25))) throw new Error("Incomplete or unexpected anime release");
  return { date, keys: [...keys].sort() };
}

export function installAnimeRefresh(api: typeof chrome, bundled: AnimeIndex): void {
  let busy = false, nextCheck = 0;
  async function refresh(): Promise<void> {
    if (busy || Date.now() < nextCheck) return;
    busy = true;
    const storage = api.storage.local;
    try {
      const saved = await storage.get(["animeNextCheck", "animeDate", "animeAdditionalKeys"]);
      nextCheck = Number(saved.animeNextCheck || 0);
      if (Date.now() < nextCheck) return;
      const date = typeof saved.animeDate === "string" && saved.animeDate > bundled.date ? saved.animeDate : bundled.date;
      const extra = Array.isArray(saved.animeAdditionalKeys) ? saved.animeAdditionalKeys : [];
      const known = new Set(bundled.keys);
      const previous = { date, keys: [...known, ...extra] };
      const current = await fetchAnimeIndex(previous);
      nextCheck = Date.now() + 7 * 86400000;
      await storage.set({ animeDate: current.date, animeNextCheck: nextCheck,
        animeAdditionalKeys: current.keys.filter(key => !known.has(key)) });
    } catch {
      nextCheck = Date.now() + 6 * 3600000;
      await storage.set({ animeNextCheck: nextCheck }).catch(() => {});
    } finally { busy = false; }
  }
  api.webNavigation.onBeforeNavigate?.addListener(() => { void refresh(); });
  void refresh();
}
