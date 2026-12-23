import { registrableAsciiDomain } from "./sketchySites.js";
import { MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS } from "./defaults.js";

interface Feed {
  id: string;
  url: string;
  hosts?: boolean;
  minimum: number;
}

const adultFeeds: readonly Feed[] = [
  { id: "blocklistproject-porn", url: "https://blocklistproject.github.io/Lists/porn.txt", hosts: true, minimum: MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS },
  { id: "shadowwhisperer-adult", url: "https://raw.githubusercontent.com/ShadowWhisperer/BlockLists/master/Lists/Adult", minimum: 100_000 },
  { id: "hagezi-nsfw", url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/nsfw-onlydomains.txt", minimum: 50_000 },
  // The plain "porn" variant also includes the unrelated unified hosts file.
  { id: "stevenblack-porn-only", url: "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/porn-only/hosts", hosts: true, minimum: 30_000 },
  { id: "netapi-adult-strict", url: "https://netapi.com/api2/netapi-adult-strict.txt", minimum: 40_000 },
  { id: "oisd-nsfw", url: "https://nsfw.oisd.nl/domainswild2", minimum: 200_000 },
  { id: "hostsvn-adult", url: "https://raw.githubusercontent.com/bigdargon/hostsVN/master/extensions/adult/hosts-VN", hosts: true, minimum: 1_000 },
  { id: "zachlagden-nsfw", url: "https://media.githubusercontent.com/media/zachlagden/Pi-hole-Optimized-Blocklists/main/lists/nsfw.txt", hosts: true, minimum: 200_000 }
];

export interface FeedReport {
  id: string;
  count: number;
  rejected: number;
  candidates: number;
  error?: string;
  unchanged?: boolean;
  etag?: string;
}

type Download = (url: string, etag?: string) => Promise<{ text: string | null; etag?: string }>;

// Only governs new imports. Never override an existing block or an explicit local rule.
const sharedRoots = new Set([
  "apple.com", "icloud.com", "google.com", "googleapis.com", "googleusercontent.com",
  "microsoft.com", "live.com", "amazon.com", "github.com", "githubusercontent.com",
  "cloudflare.com", "openai.com", "chatgpt.com", "wikipedia.org", "archive.org",
  "youtube.com", "youtu.be", "instagram.com", "facebook.com", "linkedin.com", "snapchat.com",
  "tiktok.com", "x.com", "twitter.com", "reddit.com", "discord.com", "tumblr.com",
  "wordpress.com", "medium.com", "pinterest.com", "webtoons.com", "linktr.ee",
  "discord.gg", "telegram.org", "t.me", "redd.it", "bing.com", "yandex.by", "ask.com", "163.com",
  "b-cdn.net", "sslip.io", "rdtcdn.com", "nease.net", "meituan.net", "msstatic.com", "fc2.com",
  "booth.pm", "blogspot.ru", "56.com", "vkvideo.ru", "jalbum.net", "transip.me", "postimage.org",
  "ekstrabladet.dk", "kinopoisk.ru", "refinery29.com", "zimbio.com", "startpagina.nl", "gmpg.org"
]);

function parseFeed(feed: Feed, text: string) {
  const domains = new Set<string>();
  let rejected = 0;
  let candidates = 0;
  for (const row of text.split("\n")) {
    const line = row.trim();
    if (!line || line.startsWith("#") || line.startsWith("!")) continue;
    candidates++;
    // No exceptions, URL paths, redirects, regexes, or arbitrary address mappings.
    const match = feed.hosts
      ? /^(?:0\.0\.0\.0|127\.0\.0\.1|::1)\s+([a-z0-9.-]+)(?:\s+#.*)?$/iu.exec(line)
      : /^([a-z0-9.-]+)(?:\s+#.*)?$/iu.exec(line);
    const host = match?.[1].toLowerCase().replace(/^www\./u, "").replace(/\.$/u, "");
    if (!host || host.startsWith("www.") || sharedRoots.has(host) || host.length > 253
      || !registrableAsciiDomain(host, true)) {
      rejected++;
      continue;
    }
    domains.add(host);
    if (domains.size > 1_500_000) throw new Error("Unexpectedly large feed.");
  }
  const expectedCategory = feed.id === "hostsvn-adult"
    ? text.startsWith("# Title: hostsVN Adult VN")
    : domains.has("pornhub.com") && domains.has("xvideos.com");
  if (domains.size < feed.minimum || rejected > candidates / 20 || !expectedCategory) {
    throw new Error(`Unexpected feed content (${domains.size} usable domains, ${feed.minimum} are required).`);
  }
  return { domains, rejected, candidates };
}

async function readFeed(feed: Feed, download: Download, prior?: FeedReport) {
  const { text, etag } = await download(feed.url, prior?.etag);
  if (text === null && prior?.etag) return { report: { ...prior, unchanged: true } };
  const { domains, rejected, candidates } = parseFeed(feed, text || "");
  return { domains, report: { id: feed.id, count: domains.size, rejected, candidates, etag } };
}

function parentListed(host: string, existing: Set<string>, additions: Set<string>): boolean {
  for (let dot = host.indexOf("."); dot >= 0; dot = host.indexOf(".", dot + 1)) {
    const suffix = host.slice(dot + 1);
    if (existing.has(suffix) || additions.has(suffix)) return true;
  }
  return false;
}

export async function mergeAdultFeeds(previous: string[], reports: FeedReport[], download: Download) {
  const existing = new Set(previous);
  const additions = new Set<string>();
  const results: FeedReport[] = [];
  // Bound in-flight response bodies and release each parsed set after merging.
  let next = 0;
  async function consume() {
    while (next < adultFeeds.length) {
      const index = next++;
      const feed = adultFeeds[index];
      try {
        const prior = reports.find(item => item.id === feed.id && !item.error);
        const { domains, report } = await readFeed(feed, download, prior);
        results[index] = report;
        if (!domains) continue;
        for (const host of domains) {
          if (!existing.has(host)) additions.add(host);
        }
      } catch (error) {
        results[index] = { id: feed.id, count: 0, rejected: 0, candidates: 0, error: error instanceof Error ? error.message : String(error) };
      }
    }
  }
  await Promise.all(Array.from({ length: 4 }, consume));
  if (!results.some(item => !item.error)) throw new Error("No adult blocklist feed passed validation. " + results[0].error);
  // Compact only new children. Preserve even redundant historical entries verbatim.
  const domains = previous.slice();
  let covered = 0;
  for (const host of additions) {
    if (parentListed(host, existing, additions)) covered++;
    else domains.push(host);
  }
  if (domains.length < MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS) {
    throw new Error(`Adult blocklist refresh returned only ${domains.length} usable domains. ${MINIMUM_DEFAULT_ADULT_BLOCKLIST_DOMAINS} are required.`);
  }
  if (domains.length > previous.length) domains.sort();
  return { domains, reports: results, covered };
}
