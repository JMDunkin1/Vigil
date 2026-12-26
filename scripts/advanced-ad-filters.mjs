// Select a bounded subset of uBO's parsed data. Neither scriptlet source nor
// arbitrary regular expressions from filter lists are run on a page.
export const domain = host => host.length <= 253 && /^(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,63}$/u.test(host);
export const safeSelector = selector => selector.length <= 320 && !/[{};\\@]|\/\*|url\s*\(|vigil|^(:root|body|html|\*)$|:style\(/iu.test(selector);

function pattern(raw) {
  if (typeof raw !== "string" || raw.length > 512) return;
  const regex = /^\/(.*)\/(i?)$/u.exec(raw);
  if (!regex) return { values: [raw] };
  let source = regex[1];
  const start = source.startsWith("^");
  if (start) source = source.slice(1);
  const end = source.endsWith("$") && !source.endsWith("\\$");
  if (end) source = source.slice(0, -1);
  if (source.startsWith("(?:") && source.endsWith(")")) source = source.slice(3, -1);
  else if ((start || end) && source.includes("|")) return;
  const values = source.split("|");
  if (values.some(s => /[.*+?^{}$()[\]\\]/u.test(s.replace(/\\[./?+()$]/gu, "")))) return;
  return { start, end, insensitive: !!regex[2], values: values.map(s => s.replace(/\\(.)/gu, "$1")) };
}

const aliases = new Map([
  ["open", ["nowoif", "no-window-open-if", "window.open-defuser", "prevent-window-open"]],
  ["refresh", ["refresh-defuser", "prevent-refresh"]],
  ["navigate", ["prevent-navigation"]],
  ["timeout", ["nostif", "no-setTimeout-if", "setTimeout-defuser", "prevent-setTimeout"]],
  ["interval", ["nosiif", "no-setInterval-if", "setInterval-defuser", "prevent-setInterval"]]
].flatMap(([kind, names]) => names.map(name => [name, kind])));

export function pagePolicies(scriptlets) {
  const policies = Object.create(null), definitions = [];
  for (const { args, matches, excludeMatches = [] } of scriptlets?.values() ?? []) {
    const [name, text = "", delay = ""] = args;
    const kind = aliases.get(name);
    if (!kind || !matches || !excludeMatches.every(domain)) continue;
    const invert = text.startsWith("!");
    const needle = pattern(invert ? text.slice(1) : text);
    if (!needle || text === "debug") continue;
    const rule = { kind, needle, invert, except: excludeMatches };
    if (kind === "timeout" || kind === "interval") {
      // Skip blanket timer cancellation, negated callbacks and unknown options.
      if (invert || needle.values.some(v => v.length < 3) || args.length > 3) continue;
      if (delay !== "") {
        if (!/^\d{1,8}$/u.test(delay)) continue;
        rule.delay = Number(delay);
      }
    }
    if (kind === "navigate" && !text) continue;
    const hosts = new Set(matches.filter(domain));
    if (hosts.size === 0) continue;
    const id = definitions.push(rule) - 1;
    for (const host of hosts) (policies[host] ??= []).push(id);
  }
  return { policies, definitions };
}

// A rejected task invalidates the whole chain. Applying just the initial
// selector of a :has-text() rule could hide every item in a feed.
function procedure(input, depth = 0) {
  const { selector, tasks = [], action } = input;
  if (!selector || !safeSelector(selector) || depth > 2 || tasks.length > 5 ||
      action && action[0] !== "remove" || !tasks.length && !action) return;
  const steps = [];
  for (const [op, arg] of tasks) {
    if (op === "has-text") {
      const match = pattern(arg);
      if (!match || match.values.some(value => !value)) return;
      steps.push([op, match]);
    } else if (op === "upward" && !depth && (Number.isInteger(arg) && arg >= 1 && arg <= 8 ||
        typeof arg === "string" && safeSelector(arg))) {
      steps.push([op, arg]);
    } else if (op === "has") {
      const inner = procedure(arg, depth + 1);
      if (!inner) return;
      steps.push([op, inner]);
    } else return;
  }
  return { selector, steps };
}

export function proceduralRules(compiled) {
  const result = Object.create(null);
  for (const [raw, { matches, excludeMatches = [], rejected }] of compiled.specificCosmetic ?? []) {
    if (!raw.startsWith("{") || rejected || !matches || !excludeMatches.every(domain)) continue;
    const proc = procedure(JSON.parse(raw));
    if (!proc) continue;
    for (const host of new Set(matches.filter(domain))) {
      (result[host] ??= []).push({ ...proc, except: excludeMatches });
    }
  }
  return result;
}
