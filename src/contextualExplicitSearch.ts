import { containsContextualExplicitMedia, containsMultilingualExplicitText, normalizeExplicitVocabulary, normalizeAutomaticExplicitText, containsExplicitSearchAliases } from "./explicitMediaContext.js";
import { decodeSearchQueryValue, searchQueries } from "./searchQueryContext.js";
import { animeTitleKey } from "./animeCatalog.js";
import animeIndex from "./animeIndex.json" with { type: "json" };
import fmhyAnimeHosts from "./fmhyAnimeHosts.json" with { type: "json" };
import fmhyHosts from "./fmhyHosts.json" with { type: "json" };

// Search context only: these services are not whole-site bans. Inventory and
// category sources are recorded in research/2026-10-29-media-discovery-search.md.
export const MEDIA_DISCOVERY_PLATFORMS = [
  "dedigger.com", "filepursuit.com", "searchfiles.de", "filesearch.link",
  "mediafiretrend.com", "searchshared.info", "meawfy.com", "eyedex.org",
  "uvrx.com", "faganfinder.com", "searchftps.net", "mmnt.ru",
  "drive.google.com", "mega.nz", "mega.io", "mediafire.com", "4shared.com",
  "dropbox.com", "gofile.io", "archive.org",
  "images.google.com", "lens.google.com", "images.search.yahoo.com", "video.search.yahoo.com",
  "tineye.com", "pimeyes.com", "lenso.ai", "facecheck.id",
  "gettyimages.com", "istockphoto.com", "shutterstock.com", "stock.adobe.com",
  "alamy.com", "dreamstime.com", "depositphotos.com", "123rf.com",
  "pexels.com", "pixabay.com", "unsplash.com", "freepik.com",
  "giphy.com", "tenor.com", "photobucket.com", "imgur.com",
  "youtube.com", "vimeo.com", "dailymotion.com"
] as const;
export const MEDIA_DISCOVERY_NAMES = /(?:^|[^\p{L}\p{N}])(?:de[\s_-]*digger|file[\s_-]*pursuit|searchfiles|filesearch|mediafire(?:trend)?|searchshared|meawfy|eyedex|uvrx|google[\s_-]*drive|gdrive|drive\.google\.com|mega\.(?:nz|io)|4shared|dropbox|gofile|archive\.org|google[\s_-]+(?:images|videos)|(?:file|media|image|video)[\s_-]+(?:search|finder)|(?:shared|public)[\s_-]+(?:files|folders)|open[\s_-]+directories)(?:$|[^\p{L}\p{N}])/iu;
// Promote suggestive/exposure contributors to independent negative signals on
// media discovery surfaces. Neutral words (photos, files, models) stay neutral.
export const MEDIA_DISCOVERY_MARKERS = /(?:^|[^\p{L}\p{N}])(?:adult|adults|mature|explicit|spicy|steamy|sexy|sensual|seductive|sultry|raunchy|racy|risque|suggestive|provocative|revealing|intimate|uncensored|unfiltered|uncut|sensitive|leaks?|leaked|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|lingerie|underwear|bikinis?|thongs?|boudoir|pin[\s_-]*ups?|cleavage|underboob|busty|voluptuous|thicc|thirst[\s_-]*traps?)(?:$|[^\p{L}\p{N}])/iu;
export const AGE_RESTRICTED_SEARCH_MARKER = /(?:^|[^\p{L}\p{N}])(?:18\s*\+|18[\s_.-]*plus|eighteen[\s_.-]+plus)(?=$|[^\p{L}\p{N}])/iu;

export function isMediaDiscoverySearchUrl(value: unknown): boolean {
  let url: URL;
  try { url = new URL(String(value || "")); } catch { return false; }
  if (!["http:", "https:"].includes(url.protocol)) return false;
  // Explicit image/video routes also cover metasearch and self-hosted engines.
  if (/(?:^|\/)(?:images?|videos?|photos?|media)(?:\/|$)/iu.test(url.pathname)) return true;
  return [...url.searchParams].some(([name, mode]) =>
    /^(?:tbm|udm|ia|iax|category|categories|type|t)$/iu.test(name)
      && (/^(?:isch|vid|images?|videos?|photos?|media)$/iu.test(mode)
        || (name.toLowerCase() === "udm" && /^(?:2|7)$/u.test(mode))));
}

export function containsExplicitMediaLabel(value: string): boolean {
  return containsContextualExplicitMedia(value);
}

// Mixed-use platforms supply context only for search/tag/community navigation.
// Ordinary page prose, unrelated hosts, and generic searches retain their own
// policy. Existing explicit terms and permanently denied sites still apply.
export const CONTEXTUAL_SEARCH_PLATFORMS = [
  "reddit.com", "deviantart.com", "artstation.com", "pixiv.net",
  "behance.net", "newgrounds.com", "furaffinity.net", "tumblr.com",
  "artmajeur.com", "inkbunny.net", "sofurry.com", "weasyl.com",
  "saatchiart.com", "fineartamerica.com", "flickr.com", "500px.com",
  "pinterest.com", "pinterest.co.uk", "x.com", "twitter.com", "bsky.app",
  "patreon.com", "itch.io", "discord.com", "discordapp.com", ...MEDIA_DISCOVERY_PLATFORMS
];
export const CONTEXTUAL_SEARCH_NAMES = /(?:^|[^\p{L}\p{N}])(?:reddit|deviantart|artstation|pixiv|behance|newgrounds|fur[\s_-]*affinity|artmajeur|inkbunny|sofurry|weasyl|saatchi[\s_-]*art|fine[\s_-]*art[\s_-]*america|flickr|500px|tumblr|pinterest|twitter|x\.com|bluesky|bsky\.app|patreon|itch\.io|discord)(?:$|[^\p{L}\p{N}])/iu;
export const CONTEXTUAL_SEARCH_MARKERS = /(?:^|[^\p{L}\p{N}])(?:sex|sexual|nud|nuds|nude|nudes|nudity|naked|erotic|erotica|lewd|fetish|uncensored|nsfw|r[\s_-]*18g?|成人向け|成人向|(?:adult|mature|explicit)[\s_-]+content)(?:$|[^\p{L}\p{N}])/iu;

const fmhyBaseline = new Set(fmhyHosts);
const animeBaseline = new Set([...fmhyAnimeHosts, "kaa.lt", "lunarx.to", "anilist.co", "myanimelist.net", "anidb.net", "anime-planet.com", "kitsu.io"]);
// Dedicated catalogs that returned an access challenge, an empty shell or
// no inspectable listing. Never promote arbitrary weekly links to site bans.
const opaqueAnimeHosts = new Set([
  "allmanga.to", "ani.nz", "ani.pm", "ani.vg", "anigato.lol", "anime.nexus", "anime.way2movies.vip",
  "animekhor.org", "animeonsen.xyz", "animepahe.pw", "animeparadise.moe", "anipm.pk", "anisnatch.cz",
  "anivault.moe", "anixo.cfd", "anixo.live", "enma.lol", "gotaku.ch", "gotaku.li", "gotaku.to",
  "jjba.lol", "kaa.al", "kaa.lt", "kawaiianime.cc", "kuroko.cc", "miruro.cx", "miruro.to",
  "mkissa.to", "nekowatch.xyz", "pahenime.com", "tatakai.me", "tsukuyomi.tv", "watchanimez.me",
  "weebtube.cc", "yomi.to", "yumezone.live", "zen-bu.cc"
]);
let fmhyAdditional = new Set<string>(), animeAdditional = new Set<string>(), extraAnimeKeys = new Set<string>();
let animeKeys: Set<string> | undefined;
function catalogHostMatch(hostname: string, baseline: Set<string>, additional?: Set<string>): boolean {
  let host = hostname.toLowerCase().replace(/\.$/u, "");
  while (host.includes(".")) {
    if (baseline.has(host) || additional?.has(host)) return true;
    host = host.slice(host.indexOf(".") + 1);
  }
  return false;
}
export function isFmhyHost(hostname: string): boolean {
  return catalogHostMatch(hostname, fmhyBaseline, fmhyAdditional) || isAnimeHost(hostname);
}
export function isAnimeHost(hostname: string): boolean {
  return catalogHostMatch(hostname, animeBaseline, animeAdditional);
}

// Subscribe before reading local storage. Ignore stale reads per key so an
// arriving directory cannot discard a concurrent title update, or vice versa.
export function observeFmhyHosts(recheck: () => void): void {
  const api = (globalThis as { browser?: typeof chrome }).browser || globalThis.chrome;
  if (!api?.storage?.local) return;
  const keys = ["fmhyAdditionalHosts", "fmhyAnimeHosts", "animeAdditionalKeys"];
  const changed = new Set<string>();
  const apply = (key: string, values: unknown) => {
    if (!Array.isArray(values)) return;
    if (key === "animeAdditionalKeys") {
      if (values.length <= 100000) extraAnimeKeys = new Set(values.filter(v => typeof v === "string" && /^(?:[a-z0-9]{8,14}|(?:al|mal):\d+)$/u.test(v)));
    } else if (values.length <= 4000) {
      const hosts = new Set<string>(values.filter(host => typeof host === "string" && /^[a-z0-9.-]+\.[a-z]+$/u.test(host)));
      if (key === "fmhyAnimeHosts") animeAdditional = hosts;
      else fmhyAdditional = hosts;
    }
  };
  const check = () => {
    if (isFmhyHost(location.hostname || "") || /^(?:www\.|images\.)?google\./iu.test(location.hostname || "")) recheck();
  };
  api.storage.onChanged?.addListener((changes, area) => {
    if (area !== "local" || !keys.some(key => changes[key])) return;
    for (const key of keys) if (changes[key]) {
      changed.add(key);
      apply(key, changes[key].newValue);
    }
    check();
  });
  const load = async () => {
    const value = await api.storage.local.get(keys);
    for (const key of keys) if (!changed.has(key)) apply(key, value[key]);
    if (fmhyAdditional.size || animeAdditional.size || extraAnimeKeys.size) check();
  };
  void load().catch(() => {});
}

const animeMarker = /(?:^|[^\p{L}\p{N}])(?:(?:(?:reverse|male|female|mixed[\s_-]*gender)[\s_-]*)?harems?|ecchi|etchi|hentai|erotica?|smut|fan[\s._-]*service|mild[\s._-]+nudity|成人向け|ハーレム|エッチ)(?=$|[^\p{L}\p{N}])/iu;
const animeRating = /^(?:rx|r(?:\+|plus)|r[\s-]?18\+?|18\+)(?:$|[\s:-])/iu;
export function blockedAnimeKey(key: string): boolean {
  if (!key) return false;
  animeKeys ??= new Set(animeIndex.keys);
  return animeKeys.has(key) || extraAnimeKeys.has(key);
}
export function blockedAnimeTitle(value: string): boolean {
  if (!value || value.length > 700) return false;
  const title = value.normalize("NFKC").replace(/\p{Cf}/gu, "").trim();
  if (animeMarker.test(title) || blockedAnimeKey(animeTitleKey(title))) return true;
  // Separate the catalog suffix, episode controls and opaque slug ID. Do
  // not search for arbitrary title substrings inside another series' name.
  const clean = title.split(/\s+(?:\||–|—|-)\s+|[|]/u)[0]
    .replace(/^(?:watch|anime)[\s._-]+/iu, "")
    .replace(/[\s._-]+(?:\(|\[)?(?:episode|ep|season|sub(?:bed)?|dub(?:bed)?|online|uncensored|english[\s-]+(?:sub|dub)|(?:19|20)\d\d)(?=\b|\d).*$/iu, "")
    .replace(/[-_](?:\d+|(?=[a-z0-9]*\d)[a-z0-9]{5})$/iu, "");
  return clean !== title && blockedAnimeKey(animeTitleKey(clean));
}

export function blockedAnimeFilter(host: string, key: string, value: string): boolean {
  const field = decodeSearchQueryValue(key).replace(/\[\d*\]$/u, "");
  if (!value) return false;
  const data = decodeSearchQueryValue(value).normalize("NFKC");
  if (/^(?:mal|anilist)(?:_?id)?$/iu.test(field)) return blockedAnimeKey((/^mal/iu.test(field) ? "mal:" : "al:") + data);
  if (/^(?:is_?)?(?:adult|nsfw|hentai|explicit)$/iu.test(field)) return /^(?:1|true|yes|on|include|only)$/iu.test(data);
  if (!/^(?:genres?|tags?|themes?|ratings?|age[_-]?rating|categories|category|filters?|content[_-]?rating)(?:[_-]?ids?)?$/iu.test(field)) return false;
  if (blockedCatalogLabel(data) || (/rating/iu.test(field) && (animeRating.test(data) || /^r $/iu.test(data)))) return true;
  if (!/^genre/iu.test(field)) return false;
  // Verified codes differ between providers. Never apply a global numeric rule.
  const ids = data.split(/[\s,|]+/u);
  if (/(?:^|\.)animesuge\.cz$/iu.test(host)) return ids.some(id => /^(214|215|2319|2366)$/u.test(id));
  if (/(?:^|\.)2dhive\.com$/iu.test(host)) return ids.some(id => id === "10" || id === "12");
  return false;
}

// Reviewed catalog titles and IMDb IDs. Keep names scoped to media sites.
// Numeric TMDB keys can collide with unrelated sites' local IDs or TV shows.
const reviewedMovie = /(?:^|[^\p{L}\p{N}])(?:(?:9|nine)[\s._+–—-]*songs|shortbus|nymphomaniac|in[\s._+-]+the[\s._+-]+realm[\s._+-]+of[\s._+-]+the[\s._+-]+senses|ai[\s._+-]+no[\s._+-]+korida|愛のコリーダ|tt(?:0411705|0367027|1937390|2382009|0074102))(?=$|[^\p{L}\p{N}])/iu;
const reviewedTmdb = /^(?:27|1378|258216|249397|5879)$/u;
const tmdbCatalog = /(?:^|\.)(?:arrowtv\.net|cinezo\.st|1waves\.gd|cno\.to|themoviedb\.org)$/iu;
const restrictedRating = /(?:^|[^\p{L}\p{N}])(?:nc[\s._-]*17|rated[\s._-]+x|x[\s._-]*rated|adults?[\s._-]+only)(?:$|[^\p{L}\p{N}])/iu;

export function blockedCatalogLabel(value: string): boolean {
  const decoded = contextualSearchDecode(value);
  if (animeMarker.test(decoded) || reviewedMovie.test(decoded) || restrictedRating.test(decoded) || AGE_RESTRICTED_SEARCH_MARKER.test(decoded)) return true;
  if (!MEDIA_DISCOVERY_MARKERS.test(decoded) && !CONTEXTUAL_SEARCH_MARKERS.test(decoded)) return false;
  const evidence = normalizeAutomaticExplicitText(decoded);
  return MEDIA_DISCOVERY_MARKERS.test(evidence) || CONTEXTUAL_SEARCH_MARKERS.test(evidence);
}

export function blockedCatalogUrl(url: URL): boolean {
  if (!/^https?:$/u.test(url.protocol) || !isFmhyHost(url.hostname)) return false;
  const host = url.hostname.replace(/\.$/u, "");
  if (catalogHostMatch(host, opaqueAnimeHosts)) return true;
  const anime = isAnimeHost(host);
  const hash = url.hash.replace(/^#!?/u, "");
  const [route, params] = hash.split("?", 2);
  for (const path of [url.pathname, route]) {
    const decoded = contextualSearchDecode(path);
    if (reviewedMovie.test(decoded) || animeMarker.test(decoded)) return true;
    if (anime || /\/anime\//iu.test(decoded)) {
      const slugs = decoded.split("/");
      if (slugs.some(blockedAnimeTitle)) return true;
      if (/(?:^|\.)(?:animesuge\.cz|aniyan\.to|anv\.to|anikura\.club)$/iu.test(host)
        && slugs.some(slug => /-[a-z0-9]{5}(?:-episode-\d+)?$/iu.test(slug)
          && blockedAnimeTitle(slug.replace(/-[a-z0-9]{5}(?:-episode-\d+)?$/iu, "")))) return true;
      const genre = /\/(?:genres?|tags?)\/(\d+)/iu.exec(decoded)?.[1];
      if (genre && blockedAnimeFilter(host, "genre", genre)) return true;
      const id = /\/(?:anime|watch)\/(\d+)(?:[/-]|$)/iu.exec(decoded)?.[1];
      if (id && /(?:^|\.)(?:anilist\.co|anichan\.to|justanime\.to|shonen\.to|hinatatv\.site)$/iu.test(host) && blockedAnimeKey("al:" + id)) return true;
      if (id && /(?:^|\.)myanimelist\.net$/iu.test(host) && blockedAnimeKey("mal:" + id)) return true;
    }
    const id = /(?:^|\/)movies?\/(\d+)(?=[-/.]|$)/iu.exec(decoded)?.[1];
    if (id && tmdbCatalog.test(url.hostname.replace(/\.$/u, "")) && reviewedTmdb.test(id)) return true;
    const text = /(?:^|\/)(?:movies?|films?|watch|title|details?|genres?|keywords?|collections?|discover|explore|videos?|search|tags?|browse|category|stream|play)[/._-]+(.+)/iu.exec(decoded)?.[1];
    if (text && blockedCatalogLabel(text)) return true;
  }
  for (const fields of [url.searchParams, new URLSearchParams(params || (route.includes("=") ? route : ""))]) {
    for (const [key, value] of fields) {
      if (blockedAnimeFilter(host, key, value)) return true;
      if (anime && /^id$/iu.test(key) && [url.pathname, route].some(path => /\/genres?\/?$/iu.test(path)) && blockedAnimeFilter(host, "genre", value)) return true;
      if (anime && /^(?:title|name|anime|keyword|s|q|search|query)$/iu.test(key) && blockedAnimeTitle(contextualSearchDecode(value))) return true;
      if (/^(?:title|name|movie|keyword|genre|category|filter|s|q|search|query|imdb(?:_?id)?)$/iu.test(key) && blockedCatalogLabel(value)) return true;
      if (/^tmdb(?:_?id)?$/iu.test(key) && reviewedTmdb.test(value) && !/\b(?:tv|series)\b/iu.test(url.pathname + " " + fields.get("type"))) return true;
    }
  }
  return false;
}

const comicSearchBoundary = "(?:^|[^\\p{L}\\p{N}])";
const comicSearchEnd = "(?:$|[^\\p{L}\\p{N}])";
const comicSearchGenres = "(?:comics?|manga|manhwa|manhua|mawha|webtoons?|doujin(?:shi)?)";
const comicSearchMarker = "(?:adults?|mature|uncensored|lewd|erotica?|explicit|smut|ecchi|nsfw|hentai|porn|r[\\s_-]*1[89]|1[89](?:\\s*\\+|[\\s_-]*plus))";
const ageSearchMarker = "(?:18\\s*\\+|18[\\s_-]*plus)";
const ageSearchMedia = "(?:videos?|vids?|photos?|pics?|images?|gifs?|clips?|comics?|manga|manhwa|manhua|webtoons?)";
export const EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS = [
  `${comicSearchBoundary}(?:${comicSearchMarker}[\\s_.-]*${comicSearchGenres}|${comicSearchGenres}[\\s_.-]*${comicSearchMarker})${comicSearchEnd}`,
  `${comicSearchBoundary}(?:${ageSearchMarker}[\\s_-]+${ageSearchMedia}|${ageSearchMedia}[\\s_-]+${ageSearchMarker})${comicSearchEnd}`
] as const;

function containsExplicitComicOrAgeSearch(value: string): boolean {
  return EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS.some(pattern => new RegExp(pattern, "iu").test(value));
}
function contextualSearchDecode(value: string): string {
  return normalizeExplicitVocabulary(decodeSearchQueryValue(value));
}

// Bounded aliases and concatenated blocked words; never fuzzy-match arbitrary
// substrings such as Middlesex, nudging, or an alphanumeric product identifier.
export function containsExplicitSearchVariants(query: string): boolean {
  return containsExplicitSearchAliases(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}

export function containsContextualExplicitSearch(query: string, hostname = "", includeRedditShorthand = true, mediaDiscovery = false): boolean {
  const decoded = contextualSearchDecode(query);
  // Search intent is deliberately stricter than URL/page prose. Check before
  // ordinary-phrase removal: even "18+ travel insurance" is a typed age query.
  if (AGE_RESTRICTED_SEARCH_MARKER.test(decoded)) return true;
  // Consume only established ordinary phrases. Separate explicit intent in
  // the same query remains available to the media/alias checks.
  const evidence = normalizeAutomaticExplicitText(decoded);
  if (containsContextualExplicitMedia(evidence)) return true;
  if (containsExplicitSearchVariants(evidence)) return true;
  if (containsExplicitComicOrAgeSearch(evidence)) return true;
  const normalized = evidence.replace(/3/gu, "e").replace(/0/gu, "o");
  const host = hostname.toLowerCase().replace(/\.$/u, "");
  const platform = CONTEXTUAL_SEARCH_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`));
  const catalog = isFmhyHost(host);
  if (catalog && (animeMarker.test(decoded) || (isAnimeHost(host) && blockedAnimeTitle(decoded)) || reviewedMovie.test(decoded) || restrictedRating.test(decoded))) return true;
  const discovery = catalog || mediaDiscovery || MEDIA_DISCOVERY_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`))
    || MEDIA_DISCOVERY_NAMES.test(decoded);
  if (discovery && (CONTEXTUAL_SEARCH_MARKERS.test(normalized) || MEDIA_DISCOVERY_MARKERS.test(normalized))) return true;
  if ((host === "itch.io" || host.endsWith(".itch.io"))
    && /(?:^|[/#])tag-adult(?:$|[/?.#])/iu.test(decoded)) return true;
  // Bare x/xx are unsafe Reddit discovery queries, but not general keywords:
  // preserve Xbox, SpaceX, X-Men, ordinary post URLs, and in-progress typing.
  const reddit = host === "reddit.com" || host.endsWith(".reddit.com");
  if (reddit && ((includeRedditShorthand && /^\s*x{1,2}\s*$/iu.test(decoded))
    || /(?:^|[^\p{L}\p{N}])(?:(?:adult|unreviewed)[\s_-]+videos?|x{1,2}[\s_-]+(?:videos?|photos?|pics?))(?:$|[^\p{L}\p{N}])/iu.test(decoded))) return true;
  return (platform || CONTEXTUAL_SEARCH_NAMES.test(decoded)) && CONTEXTUAL_SEARCH_MARKERS.test(normalized);
}

export function matchContextualExplicitSearchUrl(value: unknown): boolean {
  if (searchQueries(value).some(({ query, hostname }) => containsContextualExplicitSearch(query, hostname, true, isMediaDiscoverySearchUrl(value)))) return true;
  try {
    const url = new URL(String(value || ""));
    return ["http:", "https:"].includes(url.protocol)
      && (blockedCatalogUrl(url) || [url.pathname, url.hash.split("?", 1)[0]].some(path => containsMultilingualExplicitText(contextualSearchDecode(path))));
  } catch { return false; }
}

// XXX occurs in document IDs, tracking values and Roman numerals. It is only
// an explicit URL signal in actual search text, never an arbitrary URL substring.
export function containsExplicitXxxSearchText(query: string): boolean {
  return /(?:^|[^\p{L}\p{N}])x{3,}(?:$|[^\p{L}\p{N}]|videos?\b|vids?\b|photos?\b|pics?\b|porn\b)/iu.test(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}

export function matchExplicitXxxSearchUrl(value: unknown): boolean {
  return searchQueries(value).some(({ query }) => containsExplicitXxxSearchText(query));
}
