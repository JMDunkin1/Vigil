// Only data is downloaded. Both the release builder and the running extensions
// use this parser. Live navigation additions use the dedicated popup list.
export const adSources = ["EasyList", "EasyPrivacy"];
const domainPattern = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/u;
const reserved = /^(?:(?:co|com|org|net|ac|gov)\.[a-z]{2}|google\.com|youtube\.com|apple\.com|facebook\.com|reddit\.com|github\.com|easylist\.to|cloudfront\.net|github\.io|pages\.dev|googleapis\.com|gstatic\.com|microsoft\.com|amazonaws\.com|caseline\.tech)$|\.(?:local|localhost|test|internal|invalid|example)$/u;
export function adDomain(host: string): boolean {
  return host.length <= 253 && domainPattern.test(host) && !reserved.test(host);
}

export const popupTypes = ["main_frame", "sub_frame", "script", "image", "stylesheet", "xmlhttprequest", "media", "font", "ping", "other", "websocket"];
export async function downloadAdList(name: string): Promise<string> {
  const url = name === "popupads" ? "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/popupads.txt"
    : "https://easylist.to/easylist/" + name.toLowerCase() + ".txt";
  return downloadFilterText(url, name);
}

export async function downloadFilterText(url: string, name: string): Promise<string> {
  const res = await fetch(url, {
    credentials: "omit", referrerPolicy: "no-referrer", redirect: "error",
    cache: "no-cache", signal: AbortSignal.timeout(20000)
  });
  if (!res.ok || !res.body || !res.headers.get("content-type")?.startsWith("text/plain")) throw Error("Unavailable " + name);
  let size = 0, data = "";
  const decoder = new TextDecoder("utf-8", { fatal: true });
  const reader = res.body.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > 5_000_000) {
      await reader.cancel();
      throw Error("Oversized " + name);
    }
    data += decoder.decode(value, { stream: true });
  }
  return (data + decoder.decode()).replace(/\r\n/gu, "\n");
}

export function popupDomains(data: string) {
  const declared = Number(/^! Number of entries: (\d+)$/mu.exec(data)?.[1]);
  const rows = data.trim().split("\n").filter(line => !line.startsWith("!") && line !== "[Adblock Plus]");
  if (!data.startsWith("[Adblock Plus]\n! Title: HaGeZi's Pop-Up Ads ") || rows.length !== declared ||
      declared < 50000 || declared > 105000 || !rows.every(line => /^\|\|[a-z0-9.-]+\^$/u.test(line))) throw Error("Incomplete popup list");
  const hosts = new Set(rows.map(line => line.slice(2, -1)).filter(adDomain));
  if (hosts.size < declared * 0.98 || !["popads.net", "exoclick.com", "adsterra.com"].every(host => hosts.has(host))) {
    throw Error("Unexpected popup list coverage");
  }
  return hosts;
}

export function parseAdDomains(lines: string[]) {
  const hosts = new Map<string, boolean>();
  const exceptions = new Map<string, Set<string>>();
  for (const line of lines) {
    const match = /^\|\|([a-z0-9.-]+)\^(\$third-party)?$/u.exec(line);
    if (match && adDomain(match[1])) {
      const host = match[1];
      hosts.set(host, (hosts.get(host) ?? true) && !!match[2]);
    }
    // Narrow affected filters at compile time. Never emit a DNR allow action,
    // which could override a separate Vigil rule in the same extension.
    const exception = /^@@\|\|([a-z0-9.-]+)[/^]/u.exec(line);
    if (!exception || /\$(?:generichide|elemhide|popup)$/u.test(line)) continue;
    const scope = /[,$]domain=([^,]+)/u.exec(line)?.[1].split("|");
    const host = exception[1];
    const excluded = exceptions.get(host) ?? new Set<string>();
    if (scope?.every(value => domainPattern.test(value))) {
      for (const site of scope) excluded.add(site);
    } else if (line.includes("^$") || !line.includes("/")) excluded.add("*");
    else excluded.add(host);
    exceptions.set(host, excluded);
  }
  return { hosts, exceptions };
}

export async function fetchAdLists() {
  const lists = await Promise.all(adSources.map(downloadAdList));
  const lines = lists.flatMap((data, index) => {
    const name = adSources[index];
    const rows = data.trimEnd().split("\n");
    if (!/^\[Adblock Plus [\d.]+\]$/u.test(rows[0]) || rows[2] !== "! Title: " + name ||
        !/^! Version: \d{12}$/u.test(rows[1]) || !rows.some(row => row.startsWith("@@||")) ||
        rows.length < (index ? 45000 : 68000) || rows.length > 130000) throw Error("Incomplete " + name);
    return rows;
  });
  const { hosts, exceptions } = parseAdDomains(lines);
  if (hosts.size < 80000 || hosts.size > 125000 ||
      !["adnxs.com", "pagead2.googlesyndication.com", "googletagmanager.com"].every(host => hosts.has(host))) {
    throw Error("Unexpected filter coverage");
  }
  return { lines, hosts, exceptions };
}

export type AdCondition = {
  urlFilter?: string; requestDomains?: string[]; domainType?: "thirdParty" | "firstParty";
  excludedInitiatorDomains?: string[]; initiatorDomains?: string[]; resourceTypes?: string[];
};

export function adHost(condition: AdCondition): string | undefined {
  return /^\|\|([a-z0-9.-]+)\^$/u.exec(condition.urlFilter ?? "")?.[1];
}

// A document-only rule must identify a public host with a hard boundary.
// Keep these separate from the multi-resource HaGeZi refresh baseline.
export function documentHost(filter: string): string | undefined {
  const host = /^\|\|([a-z0-9.-]+)[/^]/u.exec(filter)?.[1];
  return host && adDomain(host) ? host : undefined;
}

export function documentOnly(condition: AdCondition): boolean {
  return condition.resourceTypes?.length === 1 && condition.resourceTypes[0] === "main_frame";
}

export function verifyAdOverlap(baseline: Set<string>, hosts: Map<string, boolean> | Set<string>, minimum = 75000) {
  let retained = 0;
  for (const host of baseline) if (hosts.has(host)) retained++;
  if (baseline.size < minimum || retained < baseline.size * 0.8 || hosts.size > baseline.size * 1.25) {
    throw Error("Unexpected ad list turnover");
  }
}

// Reserve a separate ID range. Chrome's policy transaction owns IDs 9100–15019.
// Safari has a smaller dynamic quota and needs an explicit separator after
// each hostname. New domains rotate between full signed snapshot replacements.
const adRuleStart = 50000;
export function adDelta(baseline: Set<string>, hosts: Map<string, boolean>, exceptions: Map<string, Set<string>>,
  safari: boolean, installed: chrome.declarativeNetRequest.Rule[], popupBase = new Set<string>(), popups = new Set<string>()) {
  verifyAdOverlap(baseline, hosts);
  const additions: string[][] = [[], [], []];
  if (popupBase.size || popups.size) {
    verifyAdOverlap(popupBase, popups, 50000);
    for (const host of popups) if (!popupBase.has(host)) additions[2].push(host);
  }
  for (const [host, thirdParty] of hosts) {
    if (!baseline.has(host) && !exceptions.has(host) && !popups.has(host)) additions[Number(thirdParty)].push(host);
  }
  const addRules: chrome.declarativeNetRequest.Rule[] = [];
  const length = safari ? 1 : 500;
  for (const [index, group] of additions.entries()) {
    group.sort();
    for (let i = 0; i < group.length; i += length) {
      const condition: AdCondition = safari ? { urlFilter: "||" + group[i] + "^" } : { requestDomains: group.slice(i, i + length) };
      if (index === 1) condition.domainType = "thirdParty";
      if (index === 2) condition.resourceTypes = popupTypes;
      addRules.push({ id: adRuleStart + addRules.length, priority: 1, action: { type: "block" }, condition } as chrome.declarativeNetRequest.Rule);
    }
  }
  if (addRules.length > 4500) throw Error("Filter snapshot needs refresh");
  const old = installed.filter(rule => rule.id >= adRuleStart && rule.id < adRuleStart + 4500);
  return { removeRuleIds: old.map(rule => rule.id), addRules, count: additions[0].length + additions[1].length + additions[2].length };
}

export function installAdRefresh(api: typeof chrome, safari: boolean, suppressed: string[] = []) {
  if (!api.declarativeNetRequest?.updateDynamicRules || !api.storage?.local || !api.webNavigation?.onBeforeNavigate) return;
  let next = 0, busy = false;
  const refresh = async () => {
    if (busy || Date.now() < next) return;
    busy = true;
    const storage = api.storage.local;
    const dnr = api.declarativeNetRequest;
    let adRefresh: { version: string; next: number } | undefined;
    try {
      adRefresh = (await storage.get("adRefresh")).adRefresh as typeof adRefresh;
      const version = api.runtime.getManifest().version;
      if (adRefresh?.version === version && adRefresh.next > Date.now()) {
        next = adRefresh.next;
        return;
      }
      const bundled = await fetch(api.runtime.getURL("ad-rules.json"));
      const baseline = new Set<string>(suppressed), popupBase = new Set<string>();
      for (const { condition } of await bundled.json() as { condition: AdCondition }[]) {
        if (documentOnly(condition)) {
          if (!documentHost(condition.urlFilter ?? "")) throw Error("Invalid document filter");
          continue;
        }
        const target = condition.resourceTypes?.includes("main_frame") ? popupBase : baseline;
        for (const domain of condition.requestDomains ?? []) target.add(domain);
        const host = adHost(condition);
        if (host) target.add(host);
      }
      const [{ hosts, exceptions }, popupText] = await Promise.all([fetchAdLists(), downloadAdList("popupads")]);
      const popups = popupDomains(popupText);
      // The signed snapshot merges overlapping hosts into the stronger rule.
      for (const host of popupBase) if (hosts.has(host)) baseline.add(host);
      const { addRules, removeRuleIds, count } = adDelta(baseline, hosts, exceptions, safari, await dnr.getDynamicRules(), popupBase, popups);
      if (removeRuleIds.length || addRules.length) await dnr.updateDynamicRules({ removeRuleIds, addRules });
      next = Date.now() + 8 * 3600000;
      await storage.set({ adRefresh: { version, checked: Date.now(), next, count } });
    } catch {
      next = Date.now() + 2 * 3600000;
      await storage.set({ adRefresh: { ...adRefresh, version: api.runtime.getManifest().version, next, retry: true } }).catch(() => {});
    } finally {
      busy = false;
    }
  };
  api.webNavigation.onBeforeNavigate.addListener(() => { void refresh(); });
  void refresh();
}
