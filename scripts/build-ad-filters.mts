import { cp, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { adDomain, adHost, documentHost, documentOnly, popupTypes, type AdCondition } from "../src/adFilters.js";

type AdRule = { id: number; action: { type: "block" }; condition: AdCondition };

// WebKit needs the trailing ^ boundary on host filters. Chromium can group
// identical conditions with requestDomains to stay under its guaranteed quota.
export function chromeAdRules(rules: AdRule[]) {
  const result: AdRule[] = [];
  const groups: string[][] = [[], [], []];
  for (const rule of rules) {
    const { condition } = rule;
    if (rule.action.type !== "block" || !condition.urlFilter || !/[a-z0-9]{2}/iu.test(condition.urlFilter)) throw Error("Unsafe bundled ad rule");
    const host = adHost(condition);
    if (documentOnly(condition)) {
      if (!documentHost(condition.urlFilter)) throw Error("Unsafe document rule");
      result.push(rule);
    } else if (condition.resourceTypes?.includes("main_frame")) {
      if (!host || !adDomain(host) || JSON.stringify(condition.resourceTypes) !== JSON.stringify(popupTypes)) throw Error("Unsafe popup rule");
      groups[2].push(host);
    } else if (host && !condition.excludedInitiatorDomains && !condition.resourceTypes && !condition.initiatorDomains &&
        condition.domainType !== "firstParty") groups[Number(condition.domainType === "thirdParty")].push(host);
    else result.push(rule);
  }
  for (const [index, group] of groups.entries()) {
    for (let i = 0; i < group.length; i += 500) {
      const condition: AdCondition = { requestDomains: group.slice(i, i + 500) };
      if (index === 1) condition.domainType = "thirdParty";
      if (index === 2) condition.resourceTypes = popupTypes;
      result.push({ id: 0, action: { type: "block" }, condition });
    }
  }
  return result.map((rule, index) => ({ ...rule, id: index + 1 }));
}

export async function buildAdFilters(runtimeRoot: string, safari: string) {
  const chrome = join(runtimeRoot, "extension");
  const source = (await readFile(join(runtimeRoot, "src/adFilters.js"), "utf8")).replace(/^export /gmu, "");
  const cosmetics = await readFile(join(safari, "ad-cosmetics.js"), "utf8");
  const suppressed = JSON.parse(/^\/\/ Suppressed hosts (.+)$/mu.exec(cosmetics)?.[1] ?? "null");
  if (!Array.isArray(suppressed) || !suppressed.every(adDomain)) throw Error("Invalid ad exclusions");
  const updater = (api: string) => `\n(() => {\n${source}\ninstallAdRefresh(${api}, ${api === "browser"}, ${JSON.stringify(suppressed)});\n})();\n`;
  const chromeBackground = join(chrome, "background.js");
  await writeFile(chromeBackground, await readFile(chromeBackground, "utf8") + updater("chrome"));
  await writeFile(join(safari, "ad-refresh.js"), "// Generated from src/adFilters.ts" + updater("browser"));
  await cp(join(safari, "ad-navigation.js"), join(chrome, "ad-navigation.js"));
  await cp(join(safari, "ad-cosmetics.js"), join(chrome, "ad-cosmetics.js"));
  const rules: AdRule[] = JSON.parse(await readFile(join(safari, "ad-rules.json"), "utf8"));
  const packed = chromeAdRules(rules);
  if (rules.length < 80000 || rules.length > 144000 || packed.length > 25000) throw Error("Unexpected ad rule count");
  await writeFile(join(chrome, "ad-rules.json"), JSON.stringify(packed) + "\n");
}
