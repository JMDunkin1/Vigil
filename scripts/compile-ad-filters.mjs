import { randomUUID } from "node:crypto";
import { dnrRulesetFromRawLists } from "../third_party/ubol/src/js/static-dnr-filtering.js";
import { adDomain, documentHost, popupTypes } from "../src/adFilters.ts";
import { domain, safeSelector, pagePolicies, proceduralRules } from "./advanced-ad-filters.mjs";
const subresources = popupTypes.slice(1);
const supported = new Set(["domainType", "resourceTypes", "excludedResourceTypes", "urlFilter", "requestDomains",
  "initiatorDomains", "excludedInitiatorDomains", "isUrlFilterCaseSensitive"]);
const validPattern = pattern => pattern.length <= 240 && /^[|]{0,2}[a-zA-Z0-9_./?&=%:+~*^-]+\|?$/u.test(pattern)
  && /[a-z0-9]{3}/iu.test(pattern) && pattern.split("*").length <= 4;

export async function compileAds(inputs, popups, exceptions) {
  const compiled = await dnrRulesetFromRawLists(inputs, {
    env: ["native_css_has", "mv3", "ublock", "ubol"], secret: randomUUID()
  });
  // Carry scoped unbreak rules through as exclusions on matching ad hosts.
  // A path exception may suppress more ads on that one site, but it cannot
  // authorize a request blocked elsewhere by Vigil.
  for (const { condition: c, action, _error } of compiled.network.ruleset) {
    if (_error || action?.type !== "allow" || !c.initiatorDomains?.every(domain) ||
        c.resourceTypes?.includes("popup") || c.excludedInitiatorDomains || c.regexFilter) continue;
    const dest = /^\|\|([a-z0-9.-]+)[/^]/u.exec(c.urlFilter ?? "")?.[1];
    for (const host of c.requestDomains ?? (dest ? [dest] : [])) {
      if (!domain(host)) continue;
      const excluded = new Set(exceptions.get(host));
      for (const origin of c.initiatorDomains) excluded.add(origin);
      exceptions.set(host, excluded);
    }
  }
  const rules = [];
  function block(condition) {
    rules.push({ id: rules.length + 1, action: { type: "block" }, condition });
  }
  // Only the dedicated feed can block a host across every resource type.
  for (const host of [...popups].sort()) block({ urlFilter: "||" + host + "^", resourceTypes: popupTypes });
  const popup = { hosts: [], patterns: [], exceptions: [], ...pagePolicies(compiled.scriptlet) };
  const docExceptions = new Set();
  for (const { condition: c, action } of compiled.network.ruleset) {
    if (action?.type !== "allow" || !c?.resourceTypes?.includes("main_frame")) continue;
    for (const host of c.requestDomains ?? [documentHost(c.urlFilter ?? "")]) if (host) docExceptions.add(host);
  }
  for (const { condition: c, action, _error } of compiled.network.ruleset) {
    if (_error || !c || !["block", "allow"].includes(action?.type)) continue;
    if (Object.keys(c).some(k => c[k] != null && !supported.has(k))) continue;
    if (!!c.requestDomains === !!c.urlFilter || c.urlFilter && !validPattern(c.urlFilter)) continue;
    if (c.initiatorDomains && c.excludedInitiatorDomains ||
        ![...c.initiatorDomains ?? [], ...c.excludedInitiatorDomains ?? []].every(domain)) continue;
    if (c.resourceTypes?.includes("popup") && !c.isUrlFilterCaseSensitive && !c.domainType) {
      const { initiatorDomains: from, excludedInitiatorDomains: except } = c;
      if (c.requestDomains && !from && !except && action.type === "block") {
        popup.hosts.push(...c.requestDomains.filter(adDomain));
      } else {
        const target = action.type === "allow" ? popup.exceptions : popup.patterns;
        const patterns = c.requestDomains?.filter(adDomain).map(h => "||" + h + "^") ?? [c.urlFilter];
        for (const pattern of patterns) target.push({ pattern, from, except });
      }
    }
    if (action.type !== "block") continue;
    const types = c.resourceTypes || c.excludedResourceTypes
      ? subresources.filter(t => (!c.resourceTypes || c.resourceTypes.includes(t)) && !c.excludedResourceTypes?.includes(t))
      : undefined;
    const document = c.resourceTypes?.includes("main_frame") && !c.excludedResourceTypes?.includes("main_frame");
    if (types?.length === 0 && !document) continue;
    for (const host of c.requestDomains ?? [null]) {
      if (host && (!adDomain(host) || popups.has(host))) continue;
      const urlFilter = host ? "||" + host + "^" : c.urlFilter;
      const dest = host ?? /^\|\|([a-z0-9.-]+)[/^]/u.exec(urlFilter)?.[1];
      // Omit broad fragments that could match local services or near-arbitrary URLs.
      if (!dest && (!urlFilter.includes("/") || !/[a-z0-9]{4}/iu.test(urlFilter))) continue;
      if (dest && !domain(dest)) continue;
      const condition = { urlFilter };
      if (types) condition.resourceTypes = types;
      if (c.isUrlFilterCaseSensitive) condition.isUrlFilterCaseSensitive = true;
      if (c.domainType) condition.domainType = c.domainType;
      // Narrow only our own blocks. An extension-wide allow can undo policy.
      const excluded = new Set(c.excludedInitiatorDomains);
      for (const site of exceptions.get(dest) ?? []) excluded.add(site);
      if (excluded.has("*")) continue;
      if (c.initiatorDomains) {
        if (excluded.size) continue;
        condition.initiatorDomains = c.initiatorDomains;
      } else if (excluded.size) condition.excludedInitiatorDomains = [...excluded].sort();
      if (types?.length !== 0) block(condition);
      // Never turn an unanchored ad fragment or a popup-only filter into a
      // document ban. Preserve all supported origin and case constraints.
      const target = document && documentHost(urlFilter);
      if (target && !docExceptions.has(target)) block({ ...condition, resourceTypes: ["main_frame"] });
    }
  }
  return { rules, popup, data: cosmetics(compiled) };
}

function cosmetics(compiled) {
  const sites = Object.create(null), except = Object.create(null), keyed = Object.create(null);
  const ignored = new Set(compiled.genericCosmeticExceptions?.map(item => item.selector));
  const generic = new Set();
  const add = (table, key, selector) => (table[key] ??= []).push(selector);
  // Accept native selectors only. No style declarations, resource loads,
  // procedural JSON, scriptlets, or selectors targeting Vigil's own controls.
  const safe = selector => !ignored.has(selector) && safeSelector(selector);
  for (const [selector, detail] of compiled.specificCosmetic ?? []) {
    if (!safe(selector) || detail.rejected) continue;
    if (detail.excludeMatches?.some(host => !domain(host))) {
      ignored.add(selector);
      continue;
    }
    for (const host of detail.excludeMatches ?? []) add(except, host, selector);
    for (const host of detail.matches ?? []) if (domain(host)) add(sites, host, selector);
  }
  for (const { key, selector } of compiled.genericCosmeticFilters ?? []) {
    if (!safe(selector)) continue;
    if (key && /^[.#][\w-]+$/u.test(key)) add(keyed, key, selector);
    else generic.add(selector);
  }
  for (const selector of [".ad-banner", ".adsbygoogle", "[data-ad-slot]", "[data-ad-client]"]) {
    if (safe(selector)) generic.add(selector);
  }
  for (const selector of ["ytd-ad-slot-renderer", "ytd-display-ad-renderer", "ytd-promoted-sparkles-web-renderer", "#masthead-ad"]) {
    if (safe(selector)) add(sites, "youtube.com", selector);
  }
  return { sites, except, keyed, procedural: proceduralRules(compiled), generic: [...generic], skip: compiled.network.generichideExclusions,
    include: compiled.network.generichideInclusions };
}
