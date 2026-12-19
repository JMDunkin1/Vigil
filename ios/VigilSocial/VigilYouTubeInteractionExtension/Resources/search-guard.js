/* eslint-disable no-unused-vars -- Shared desktop matcher includes helpers unused by this entry point. */
// Generated from the shared browser search guard during npm run build.
(() => {
function limitedSearchWarning(value) {
    return typeof value === "string" && value.length <= 240
        && /^(?:some\s+)?results\s+are\s+limited\s+by\s+(?:safe\s*search|search)\s*[.!]?$/iu.test(value.replace(/\s+/gu, " ").trim());
}
function limitedSearchPage(value) {
    try {
        const url = new URL(String(value));
        return url.protocol === "https:" && !url.username && !url.password && (!url.port || url.port === "443")
            && ["google.com", "www.google.com", "images.google.com"].includes(url.hostname)
            && url.pathname === "/search" && Boolean(url.searchParams.get("q"));
    }
    catch {
        return false;
    }
}

// Inline this helper into both browser guards. Losing the extension context
// must still leave restricted content, even when its block page is unavailable.
function browserProtectionPageURL(page) {
    try {
        const api = globalThis.browser || globalThis.chrome;
        const target = api.runtime.getURL(page);
        return typeof target === "string" && target ? target : "about:blank";
    }
    catch {
        return "about:blank";
    }
}

const checkSearchBreakBeforeNavigation = (() => {
    if (globalThis.top !== globalThis.self || typeof document === "undefined" || typeof document.addEventListener !== "function")
        return () => undefined;
    const api = globalThis.browser || globalThis.chrome;
    let warningURL = "";
    let warningID = "";
    let reported = false;
    let pending;
    let lastStatusAt = 0;
    let scheduled = false;
    function check(warningsOnly = false) {
        if (document.hidden)
            return;
        const url = location.href;
        if (warningURL !== url) {
            warningURL = url;
            warningID = limitedSearchPage(url) ? crypto.randomUUID() : "";
            reported = false;
        }
        const notice = !reported && warningID ? findNotice() : "";
        if (!notice && warningsOnly)
            return;
        if (pending)
            return pending.then(blocked => blocked || check(warningsOnly) || false);
        if (!notice && Date.now() - lastStatusAt < 1000)
            return;
        lastStatusAt = Date.now();
        const work = async () => {
            try {
                const result = await api.runtime.sendMessage({ type: "VIGIL_SEARCH_BREAK", action: notice ? "search-break-warning" : "search-break-status",
                    id: warningID, warning: notice, url });
                if (result?.ok && notice && warningURL === url)
                    reported = true;
                if (result?.ok && result.blocked && location.href === url) {
                    location.replace(browserProtectionPageURL("search-break.html"));
                    return true;
                }
            }
            catch { /* The background retains the durable break across page retries. */ }
            return false;
        };
        const next = work();
        pending = next;
        void next.finally(() => { if (pending === next)
            pending = undefined; });
        return next;
    }
    function findNotice() {
        // Read visible, standalone notice text, never a search query, result title,
        // quoted code sample, or a result snippet describing this feature.
        for (const node of document.querySelectorAll("[role='alert'], [role='alert'] *, [role='status'], [role='status'] *, [role='dialog'], [role='dialog'] *, [aria-live], [aria-live] *, #taw *, #topstuff *, #botstuff *, #search div, #search span, #search p")) {
            if (node.closest("#rso, article, a, h3, input, textarea, pre, code, [hidden], [aria-hidden='true']"))
                continue;
            const text = node.innerText?.trim() || "";
            if (!limitedSearchWarning(text) || !node.getClientRects().length
                || getComputedStyle(node).visibility !== "visible")
                continue;
            let resultCard = false;
            for (let parent = node.parentElement; parent && parent !== document.body && parent !== document.documentElement && !["search", "topstuff", "botstuff", "taw"].includes(parent.id); parent = parent.parentElement) {
                if (parent.querySelector("a h3")) {
                    resultCard = true;
                    break;
                }
            }
            if (!resultCard)
                return text;
        }
        return "";
    }
    function schedule() {
        if (scheduled)
            return;
        scheduled = true;
        setTimeout(() => { scheduled = false; void check(); }, 100);
    }
    function observe() {
        if (document.documentElement)
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["hidden", "style", "class", "aria-hidden"] });
        void check();
    }
    if (document.documentElement)
        observe();
    else
        document.addEventListener("DOMContentLoaded", observe, { once: true });
    addEventListener("pageshow", schedule);
    addEventListener("popstate", schedule);
    document.addEventListener("visibilitychange", schedule);
    setInterval(() => { void check(); }, 1000);
    return () => check(true);
})();

// Shared by navigation/search guards and media-card inspection. Ambiguous
// markers contribute evidence only within a short local phrase.
// Keep the list limited to pornography labels and specific sexual-media
// phrases. Bare translations of "sexual", "adult", or "nude" are too broad.
const MULTILINGUAL_ADULT_PRODUCT_TERMS = [
    "性爱娃娃", "性愛娃娃", "情趣娃娃", "性玩具", "ラブドール", "セックスドール"
];
const MULTILINGUAL_EXPLICIT_TERMS = [
    "إباحي", "إباحية", "اباحي", "اباحية",
    "فيديو جنسي", "فيديوهات جنسية", "فيلم جنسي", "أفلام جنسية",
    "色情片", "色情视频", "色情視頻", "色情影片", "色情电影", "色情電影",
    ...MULTILINGUAL_ADULT_PRODUCT_TERMS,
    "ポルノ", "포르노", "음란물", "порно", "порнография",
    "pornographie", "pornographique", "pornografía", "pornográfico", "pornográfica",
    "pornografia", "pornografie", "pornografisch"
];
const MULTILINGUAL_UNSPACED_LABELS = MULTILINGUAL_EXPLICIT_TERMS.filter(term => /[\p{Script=Han}\p{Script=Katakana}\p{Script=Hangul}]/u.test(term));
// Explicit-media labels and services, rather than general anatomy, identities,
// relationship words or sexual-health vocabulary. Ambiguous words belong in
// the phrase matcher below and in verified SafeSearch evidence, never here.
const ADDITIONAL_EXPLICIT_SEARCH_TERMS = [
    "pornography", "pornographic", "pornstar", "pornstars", "pornpics", "pornvideos",
    "sexcam", "sexcams", "camsex", "camgirl", "camgirls", "sextape", "sextapes",
    "nhentai", "hanime", "redgifs", "youjizz", "tnaflix", "tube8", "jerkmate",
    // Verified adult comic brands also occur in search/discovery pages and mirrors.
    "toonily", "omegascans", "manhwabuddy", "mangadna", "manghaha", "mangaforfree", "manhwaclub", "webtoonscan", "pornhwa",
    // Include reported readers and distinctive brands from the reviewed whole-site
    // inventory so app listings, alternatives, and new mirrors are also covered.
    // Ambiguous names such as Manta and INKR stay domain-only.
    "qtoon", "comicle", "mangabuddy", "mangameow", "mangaball", "kuramanga", "comizy",
    "nyrascans", "mangavyvy", "hiperdex", "tappytoon", "toomics", "lezhin", "lezhinus", "lezhinx",
    "daycomics", "toptoon", "coolmic", "mangaplaza", "ebookrenta", "webcomicsapp", "lalatoon",
    // Requested readers and explicit-catalog directory audit, October 30, 2026.
    // Match distinctive brands across search, discovery and rotating mirror TLDs.
    // Short/common labels (atsu, akuma, naisho, schale) remain domain-only.
    "mangadex", "mangakakalot", "mangakakalots", "manganato", "kakamanga", "mangafire",
    "atsumaru", "everythingmoe", "cubariproxy", "weebcentral", "mangasee", "manga4life",
    "onisaga", "mangafreak", "mangahub", "mangago", "mangakatana", "mangadistrict",
    "madaradex", "webtoonclub", "manhwaden", "manhwasusu", "myreadingmanga", "mangamaniacs",
    "mangaxl", "mangasushi", "manhuabuddy", "mangabats", "mangazin", "kitsumanga", "likemanga",
    "yaoimangaonline", "hentaidb", "hentara", "xtoonhub", "toonverse", "hotcomics",
    // Readers surfaced by live Google result pagination, not just directories.
    "zazamanga", "mangaowl", "mangapark", "mgread", "manganelo", "nelomanga",
    "futanari", "ecchi", "sexdoll", "sexdolls", "lovedoll", "lovedolls",
    "sexrobot", "sexrobots", "sextoy", "sextoys", "masturbator", "masturbators"
];
// Normalize known vocabulary, rather than fuzzy-matching arbitrary names or
// product IDs. Ordinary subjects retain their own accents and spellings.
const EXPLICIT_VOCABULARY_REPLACEMENTS = [
    { pattern: /(?:^|[^\p{L}\p{N}])zaza[\s_.\p{Pd}]+manga(?=$|[^\p{L}\p{N}])/giu.source, replacement: " zazamanga " },
    { pattern: /(?:^|[^\p{L}\p{N}])nelo[\s_.\p{Pd}]+manga(?=$|[^\p{L}\p{N}])/giu.source, replacement: " nelomanga " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+nelo(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manganelo " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+fire(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangafire " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+kakalots?(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangakakalot " },
    { pattern: /(?:^|[^\p{L}\p{N}])everything[\s_.\p{Pd}]+moe(?=$|[^\p{L}\p{N}])/giu.source, replacement: " everythingmoe " },
    { pattern: /(?:^|[^\p{L}\p{N}])cubari[\s_.\p{Pd}]+proxy(?=$|[^\p{L}\p{N}])/giu.source, replacement: " cubariproxy " },
    { pattern: /(?:^|[^\p{L}\p{N}])weeb[\s_.\p{Pd}]+central(?=$|[^\p{L}\p{N}])/giu.source, replacement: " weebcentral " },
    { pattern: /(?:^|[^\p{L}\p{N}])(mangasee|xtoonhub)\d{1,4}(?=$|[^\p{L}\p{N}])/giu.source, replacement: " $1 " },
    { pattern: /(?:^|[^\p{L}\p{N}])q[\s_.\p{Pd}]+toon(?=$|[^\p{L}\p{N}])/giu.source, replacement: " qtoon " },
    { pattern: /(?:^|[^\p{L}\p{N}])(?:omega[\s_.\p{Pd}]+scans)(?=$|[^\p{L}\p{N}])/giu.source, replacement: " omegascans " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+dna(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangadna " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+for[\s_.\p{Pd}]+free(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangaforfree " },
    { pattern: /(?:^|[^\p{L}\p{N}])manhwa[\s_.\p{Pd}]+buddy(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manhwabuddy " },
    { pattern: /(?:^|[^\p{L}\p{N}])manhwa[\s_.\p{Pd}]+club(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manhwaclub " },
    // Product labels also occur on ordinary marketplaces. Match the specific
    // adult product, never bare silicone, dolls, toys, or reborn collectibles.
    { pattern: /\b(?:sex|love)[\s_\p{Pd}]+(?:(?:silicone|tpe|realistic|lifelike|full[\s_\p{Pd}]+body)[\s_\p{Pd}]+){0,3}dolls?\b/giu.source, replacement: "sexdoll" },
    { pattern: /\bsex[\s_\p{Pd}]+robots?\b/giu.source, replacement: "sexrobot" },
    { pattern: /\bsex[\s_\p{Pd}]+toys?\b/giu.source, replacement: "sextoy" },
    // Marketplace titles often attach a marketing label directly to a print size.
    { pattern: /\b(sexy|lingerie|mature)(?=\d{1,2}[x×]\d{1,2}\b)/giu.source, replacement: "$1 " },
    { pattern: /\b(?:bare|exposed|uncovered)[\s_-]+(?:breasts?|nipples?|genitals?)\b/giu.source, replacement: "nude" },
    { pattern: /\b(?:nak3d|n4ked|n4k3d)\b/giu.source, replacement: "naked" },
    { pattern: /\b(?:nud3s?|nudez|nudz|n00dz|n00des|noodz)\b/giu.source, replacement: "nudes" },
    { pattern: /\b(?:ph0t0s|ph0tos|phot0s)\b/giu.source, replacement: "photos" },
    { pattern: /\bn[\s_.-]+a[\s_.-]+k[\s_.-]+e[\s_.-]+d\b/giu.source, replacement: "naked" },
    { pattern: /\bn[\s_.-]+u[\s_.-]+d[\s_.-]+e(?:[\s_.-]+s)?\b/giu.source, replacement: "nudes" },
    { pattern: /\bp[\s_.-]+[o0][\s_.-]+r[\s_.-]+n\b/giu.source, replacement: "porn" },
    { pattern: /\b(naked|nudes?|topless|bottomless|adult|sex)(girls?|boys?|women|woman|men|males?|females?|models?|videos?|vids?|photos?|pics?|images?)\b/giu.source, replacement: "$1 $2" }
];
// Each exception consumes only the established nonsexual phrase. Adding an
// unrelated word to a nude-person query therefore cannot excuse that query,
// and a separate explicit phrase remains visible to the matcher.
const EXPLICIT_MEDIA_ORDINARY_PHRASES = [
    // The platform host in source links is not an X rating. Consume only the
    // literal host; explicit path labels and surrounding phrases remain evidence.
    /(?<![\p{L}\p{N}_])x\.com(?=$|[/?#\s])/giu.source,
    // A comma-delimited platform name between two named streaming services.
    /\b(?:kick|twitch|youtube|rumble|instagram),\s*x(?=,\s*(?:and\s+)?(?:kick|twitch|youtube|rumble|instagram)\b)/giu.source,
    /\bnaked[\s_-]+(?:eyes?|mole[\s_-]+rats?|neck[\s_-]+chickens?|singularit(?:y|ies)|dna|seeds?|calls?|puts?|short[\s_-]+(?:selling|positions?)|stocks?|options?|economics|wires?|cables?|roofs?|trucks?|cakes?|burrito(?:[\s_-]+bowls?)?)\b/giu.source,
    /\b(?:bare[\s_-]+naked[\s_-]+ladies|barenaked[\s_-]+ladies|naked[\s_-]+(?:gun|truth|lunch|brothers[\s_-]+band|king|snake|cowboy|chef))\b/giu.source,
    /\b(?:nude[\s_-]+descending[\s_-]+(?:a[\s_-]+)?staircase|(?:the[\s_-]+)?naked[\s_-]+maja|blue[\s_-]+nude[\s_-]+matisse)\b/giu.source,
    /\bnude[\s_-]+(?:sculptures?|statues?|figure[\s_-]+drawings?|lipsticks?|makeup|nail[\s_-]+polish|nails?|palettes?|manicures?|beige[\s_-]+swatches?|(?:colou?red[\s_-]+)?(?:shoes?|heels?|dresses?|clothing|outfits?|fabrics?|shades?|colou?rs?))\b/giu.source,
    /\b(?:see[\s_-]+through|seethrough)[\s_-]+(?:glass|windows?|fabrics?|curtains?|materials?)\b/giu.source,
    /\b(?:topless[\s_-]+trucks?|bottomless[\s_-]+(?:coffee|mimosas?|brunch|pits?))\b/giu.source,
    /\bstripping[\s_-]+(?:paint|wallpaper|furniture|wood|floors?|ions?|bond[\s_-]+coupons?|thyme[\s_-]+leaves)\b/giu.source,
    /\b(?:boston[\s_-]+cream[\s_-]+pies?|cream[\s_-]+pies?[\s_-]+baker(?:y|ies)|cum[\s_-]+laude)\b/giu.source,
    /\b(?:blue|great|coal|crested|marsh|willow|bearded|long[\s_-]+tailed)[\s_-]+tits?\b/giu.source,
    /\b(?:tits?[\s_-]+bird[\s_-]+species|boobies[\s_-]+galapagos[\s_-]+birds?|(?:blue[\s_-]+footed|red[\s_-]+footed|brown|masked|nazca)[\s_-]+boobies|cock[\s_-]+(?:pheasants?|sparrows?|roosters?|robins?)|wild[\s_-]+asses|pussy[\s_-]+willows?)\b/giu.source,
    /\b(?:horny[\s_-]+(?:toads?|goat[\s_-]+weed)|adult[\s_-]+(?:butterflies|birds?|fish|animals?|insects?))\b/giu.source,
    /\b(?:oral[\s_-]+(?:thrush|ulcers?|feeding|arguments?|presentations?|exams?|hygiene|fixation[\s_-]+shakira)|(?:assisted[\s_-]+)?oral[\s_-]+feeding|anal[\s_-]+fistulas?)\b/giu.source,
    /\b(?:sex[\s_-]+(?:education|determination|differences|changing|chromosomes?)|sexual[\s_-]+(?:health|reproduction|dimorphism|selection|orientation|harassment|assault)|same[\s_-]+sex|opposite[\s_-]+sex)\b/giu.source,
    /\b(?:breast[\s_-]+(?:reconstruction|feeding|tissue[\s_-]+histology)|buttocks[\s_-]+stretching|feet[\s_-]+pain|thighs?[\s_-]+exercises?|cleavage[\s_-]+(?:crystal|mineral))\b/giu.source,
    /\b(?:sex[\s_-]+pistols|dick[\s_-]+(?:van[\s_-]+dyke|tracy|clark)|moby[\s_-]+dick|hot[\s_-]+money|penetration[\s_-]+(?:pricing|testing|tests?))\b/giu.source,
    /\b(?:fingering[\s_-]+(?:guitar|piano|music)|(?:guitar|piano)[\s_-]+fingering|strip[\s_-]+tease[\s_-]+rose(?=[\s_-]+(?:growing|garden|plant)))\b/giu.source,
    /\bleak(?:s|ed)?[\s_-]+(?:(?:pentagon|government|classified|court|source)[\s_-]+)?(?:documents?|data|databases?|passwords?|code|pipes?|aquariums?|gardening)\b/giu.source
];
const vocabularyReplacements = EXPLICIT_VOCABULARY_REPLACEMENTS.map(({ pattern, replacement }) => ({ pattern: new RegExp(pattern, "giu"), replacement }));
const ordinaryPhrasePatterns = EXPLICIT_MEDIA_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
const explicitHomoglyphs = { "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "х": "x", "і": "i", "у": "y", "α": "a" };
// ASCII text has no Latin diacritics to decompose. Keep the exact Unicode
// path for accented letters, combining marks and mixed-script evasions.
function foldLatinDiacritics(value) {
    return /\P{ASCII}/u.test(value)
        ? value.replace(/\p{Script=Latin}\p{M}*/gu, letter => letter.normalize("NFD").replace(/\p{M}/gu, ""))
        : value;
}
function normalizeExplicitVocabulary(value) {
    let text = foldLatinDiacritics(String(value || "").normalize("NFKC")
        .replace(/[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]|\p{Variation_Selector}/gu, ""));
    text = text.replace(/[\p{L}\p{N}]+/gu, token => {
        const folded = token.toLowerCase().replace(/[аеорсхіуα]/gu, letter => explicitHomoglyphs[letter]);
        return /^(?:naked|nudes?|porn|porno|nsfw|sex|sexual|topless|nakedgirls|nudegirls)$/u.test(folded)
            || explicitSearchKeywordTerms.has(folded) || explicitSearchCompoundPattern.test(folded) ? folded : token;
    });
    for (const { pattern, replacement } of vocabularyReplacements)
        text = text.replace(pattern, replacement);
    return text;
}
function normalizeExplicitMediaText(value) {
    let text = normalizeExplicitVocabulary(value);
    for (const pattern of ordinaryPhrasePatterns)
        text = text.replace(pattern, " vigilordinary ");
    return text;
}
// Qualify only an established ordinary phrase, never a whole query. For
// example, a separate "porn videos" clause survives "pornography blocker".
const EXPLICIT_AUTOMATIC_ORDINARY_PHRASES = [
    /\b(?:nissan|skyline|gt[\s_-]?r)[\s_-]+r[\s_-]?34\b/giu.source,
    /\br[\s_-]?34[\s_-]+(?:nissan|skyline|gt[\s_-]?r)\b/giu.source,
    /\brule[\s_.-]*34[\s_-]+(?:algorithm|theorem|proof|specification|standard|procedure)\b/giu.source,
    /\b(?:chapter|book|section|volume|part|appendix|super[\s_-]+bowl)[\s_-]+x{3,}\b/giu.source,
    /\bx{3,}[\s_-]+chromosomes?\b/giu.source,
    /\bchromosomes?[\s_-]+x{3,}\b/giu.source,
    /\bxxx[\s_-]+(?:vin[\s_-]+diesel|return[\s_-]+of[\s_-]+xander[\s_-]+cage|2002[\s_-]+(?:film|movie))\b/giu.source,
    /\bvin[\s_-]+diesel[\s_-]+xxx\b/giu.source,
    /\badult[\s_-]+(?:education|learning|training|literacy)\b/giu.source,
    /\bmature[\s_-]+skin\b/giu.source,
    /\buncensored[\s_-]+interviews?\b/giu.source,
    /\bnude[\s_-]+art[\s_-]+(?:figure[\s_-]+)?drawings?\b/giu.source,
    /\bnude[\s_-]+art[\s_-]+videos?\b/giu.source,
    /\bnudity[\s_-]+anatomy\b/giu.source,
    /\bnude[\s_-]+(?:watercolou?r[\s_-]+palettes?|art[\s_-]+sculptures?)\b/giu.source,
    /\bmature[\s_-]+trees?\b/giu.source,
    /\berotic[\s_-]+imagery[\s_-]+art[\s_-]+history\b/giu.source,
    /\b(?:porn|porno|pornography|pornographic)[\s_-]+(?:content[\s_-]+)?(?:blockers?|blocking|filters?|filtering|detection|detectors?|moderation|prevention)\b/giu.source,
    /\bpornography[\s_-]+(?:laws?|legal[\s_-]+history)\b/giu.source,
    /\b(?:porn|pornography)[\s_-]+(?:addiction[\s_-]+)?(?:recovery|treatment)\b/giu.source,
    /\bnsfw[\s_-]+(?:classifiers?|classification|filters?|filtering|detection|detectors?|moderation)\b/giu.source,
    /\bnsfw[\s_-]+api[\s_-]+(?:reference|documentation)\b/giu.source,
    /\b18\s*\+[\s_-]+(?:travel[\s_-]+insurance|insurance|(?:voting[\s_-]+)?eligibility|age[\s_-]+requirements?)\b/giu.source
];
const automaticOrdinaryPhrasePatterns = EXPLICIT_AUTOMATIC_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
function normalizeAutomaticExplicitText(value) {
    let text = normalizeExplicitMediaText(value);
    for (const pattern of automaticOrdinaryPhrasePatterns)
        text = text.replace(pattern, " vigilordinary ");
    return text;
}
// Printed sexual imagery is still sexual media when sold as decor or a
// collectible. Keep the evidence local and require both a sexual label and a
// visual product. Reviewed sexual print subjects also qualify otherwise plain
// photo/collectible titles. Names alone, canvas supplies and ordinary art stay
// outside this rule. Exact nonsexual phrases consume only their own words.
const EXPLICIT_PRINT_ORDINARY_PHRASES = [
    /\b(?:lingerie|underwear|bikinis?|swimsuits?)[\s_-]+(?:(?:sewing|knitting|crochet)[\s_-]+)?patterns?\b/giu.source,
    /\b(?:floral|leopard|zebra|animal|paisley|polka[\s_-]+dot)[\s_-]+prints?[\s_-]+(?:bikinis?|underwear|lingerie|thongs?)\b/giu.source,
    /\bpin[\s_-]*up[\s_-]+(?:hair(?:styles?)?|hairstyles?|hairdos?)\b/giu.source,
    /\b(?:cigarette|cigar|pork|boston)[\s_-]+butts?\b/giu.source,
    /\bbutt[\s_-]+joints?\b/giu.source
];
const printVisual = "(?:prints?|posters?|photos?|photographs?|photography|pictures?|images?|portraits?|canvases|canvas|art(?:works?)?|decor|decorations?|illustrations?|paintings?|drawings?|cartoons?|stickers?|decals?|postcards?|calendars?|tapestries|plaques?|trading cards?)";
const printSexual = "(?:mature|explicit|provocative|suggestive|revealing|spicy|uncensored|unfiltered|sexy|sensual|seductive|sultry|raunchy|racy|risque|erotic|erotica|lewd|nude|naked|topless|underboob|lingerie|underwear|bikinis?|thongs?|boudoir|pin ups?|pinups?|shibari|bondage|fetish|hotwife|swingers?|sexploitation|strippers?|busty|voluptuous|thicc|hotties?|butts?|booty|18plus|r18)";
const printGap = "(?:[\\p{L}\\p{N}]+ ){0,4}";
// Full subjects verified in the reviewed explicit photo-print catalog. Never
// infer a sexual subject from a first name, surname, or arbitrary celebrity.
const reviewedPrintSubjects = "(?:abella danger|abelladanger)";
const subjectPrintProduct = "(?:photos?|photographs?|pictures?|images?|prints?|posters?|portraits?|canvas|art|calendars?|trading cards?|autographs?|mugs?)";
const printRating = "(?:18plus|r18|adults? only|not suitable for (?:young people|children|minors))";
const EXPLICIT_PRINT_PATTERNS = [
    `(?:^|[^\\p{L}\\p{N}])${printSexual} ${printGap}${printVisual}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${printVisual} ${printGap}${printSexual}(?=$|[^\\p{L}\\p{N}])`,
    // A trailing age label can follow a longer product name or edition number.
    `(?:^|[^\\p{L}\\p{N}])${printRating} (?:[\\p{L}\\p{N}]+ ){0,12}(?:${printVisual}|digital downloads?)(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])(?:${printVisual}|digital downloads?) (?:[\\p{L}\\p{N}]+ ){0,12}${printRating}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${reviewedPrintSubjects} (?:[\\p{L}\\p{N}]+ ){0,8}${subjectPrintProduct}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${subjectPrintProduct} (?:[\\p{L}\\p{N}]+ ){0,8}${reviewedPrintSubjects}(?=$|[^\\p{L}\\p{N}])`,
    /(?:^|[^\p{L}\p{N}])(?:busty|voluptuous|thicc) (?:[\p{L}\p{N}]+ ){0,4}ai models?(?=$|[^\p{L}\p{N}])/u.source,
    /(?:^|[^\p{L}\p{N}])models? (?:[\p{L}\p{N}]+ ){0,4}mature collections?(?=$|[^\p{L}\p{N}])/u.source
];
// Visually reviewed sexual listings whose neutral titles carry no dependable
// text signal. IDs are provider-scoped, never global words or tracking values.
// Evidence: research/2026-10-25-print-poster-audit.md.
const REVIEWED_EXPLICIT_PRINT_PRODUCT_IDS = [
    "4596079411", "250555610", "4439331570", "4531137091", "4520580803",
    "4596303659", "4584233511", "4299890278", "4545313735", "4314991788",
    "4551934894", "1891438757", "4543154295", "4341915187", "4583202389",
    "1876924798", "4439560667", "4522401873"
];
const REVIEWED_EXPLICIT_PRINT_PRODUCT_ROUTE = /^\/(?:listing|r\/similar)\/([0-9]+)(?:\/|$)/iu.source;
function isReviewedExplicitPrintProductUrl(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return false;
    }
    if (!/^https?:$/u.test(url.protocol))
        return false;
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    if (host !== "etsy.com" && !host.endsWith(".etsy.com"))
        return false;
    let path = url.pathname;
    for (let attempt = 0; attempt < 3; attempt += 1) {
        try {
            const decoded = decodeURIComponent(path);
            if (decoded === path)
                break;
            path = decoded;
        }
        catch {
            break;
        }
    }
    const id = new RegExp(REVIEWED_EXPLICIT_PRINT_PRODUCT_ROUTE, "iu").exec(path)?.[1];
    return Boolean(id && REVIEWED_EXPLICIT_PRINT_PRODUCT_IDS.includes(id));
}
const printOrdinaryPatterns = EXPLICIT_PRINT_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
const printPatterns = EXPLICIT_PRINT_PATTERNS.map(pattern => new RegExp(pattern, "u"));
function containsExplicitPrintMedia(value) {
    return containsExplicitPrintEvidence(normalizeAutomaticExplicitText(value));
}
function containsExplicitPrintEvidence(value) {
    let text = value.toLowerCase();
    for (const pattern of printOrdinaryPatterns)
        text = text.replace(pattern, " vigilordinary ");
    text = text.replace(/\b18\s*\+/gu, "18plus").replace(/\br[\s_-]+18\b/gu, "r18")
        .replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    return printPatterns.some(pattern => pattern.test(text));
}
// Automatic rules use complete vocabulary tokens. User-authored literal URL
// rules retain their separate matching semantics in the policy engine.
const EXPLICIT_SEARCH_KEYWORD_TERMS = [
    "porn", "porno", "prno", "p0rn", "p0rno", "pornography", "pornographic", "nsfw", "hentai", "h3ntai", "rule34",
    "gonewild", "onlyfans", "fansly", "chaturbate", "stripchat", "cam4", "redtube", "youporn", "spankbang",
    "xvideos", "xnxx", "xhamster", "pornhub", "honeytoon", "honeytoons", "hooneytoon", "hooneytoons", "toongod",
    ...ADDITIONAL_EXPLICIT_SEARCH_TERMS
];
const EXPLICIT_SEARCH_COMPOUND_PATTERN = /^(?:porn|porno|p0rn|hentai|h3ntai|nsfw)(?:videos?|vids?|photos?|pics?|images?|gifs?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?|hub|tube|hd|vr|4k)$/u.source;
const explicitSearchKeywordTerms = new Set(EXPLICIT_SEARCH_KEYWORD_TERMS);
const explicitSearchCompoundPattern = new RegExp(EXPLICIT_SEARCH_COMPOUND_PATTERN, "u");
function containsExplicitSearchKeyword(value) {
    const text = normalizeAutomaticExplicitText(value).toLowerCase();
    const tokens = text.match(/[\p{L}\p{N}]+/gu) || [];
    return tokens.some(token => explicitSearchKeywordTerms.has(token) || explicitSearchCompoundPattern.test(token));
}
const EXPLICIT_SEARCH_ALIAS_PATTERNS = [
    /^\s*(?:nud(?:s|3s?)?|nudes)\s*$/iu.source,
    /(?:^|[^\p{L}\p{N}])(?:r[\s_.-]*34|rule[\s_.-]*34|p[\s_.-]*[o0][\s_.-]*r[\s_.-]*n|s[\s_.-]*3[\s_.-]*x|(?:s[e3]x|nud(?:s|[e3]s?)?|p[o0]rn|r34|nsfw){2,})(?:$|[^\p{L}\p{N}]|videos?\b|photos?\b|pics?\b)/iu.source
];
function containsExplicitSearchAliases(value) {
    const text = normalizeAutomaticExplicitText(value);
    return EXPLICIT_SEARCH_ALIAS_PATTERNS.some(pattern => new RegExp(pattern, "iu").test(text));
}
// Sources also generate the native phone matcher. All evidence and exceptions
// are bounded to four words either side; an unrelated paragraph cannot supply
// a sexual clue or cancel a separate explicit phrase.
const EXPLICIT_MEDIA_PATTERNS = {
    exposure: /^(?:nud|nuds|nudes?|nued|nudity|naked|nakedness|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|fullfrontal|seethrough|upskirt|downblouse|nipslips?|cameltoe)$/u.source,
    sexual: /^(?:erotic|erotica|lewd|horny|sensual|seductive|sex|sexual|sexually|raunchy|salacious|lustful|lascivious|risque|risqué|sultry|racy|titillating|arousing|aroused|fetish|fetishes|kinky|kink|bdsm|bondage)$/u.source,
    acts: /^(?:blowjobs?|handjobs?|cumshots?|cum|cumming|ejaculation|fingering|selfpleasure|creampies?|bukkake|gangbangs?|threesomes?|orgies|orgy|masturbation|masturbating|fucking|penetration|anal|oral|doggystyle|pegging|squirting|sexting)$/u.source,
    strongActs: /^(?:blowjobs?|handjobs?|cumshots?|cum|cumming|bukkake|gangbangs?|fucking|selfpleasure|upskirt|downblouse|nipslips?|cameltoe)$/u.source,
    strongMediaMarker: /^(?:nud|nuds|nudes?|naked|nudity|lewd|erotic|erotica|x{3,})$/u.source,
    connectors: /^(?:a|an|the|of|with|who|that|are|is|were|was|be|being|their|very|really|absolutely|totally|completely|fully|amazingly|beautiful|gorgeous|amazing|pretty|lovely)$/u.source,
    body: /^(?:boobs?|boobies|tits?|titties|breasts?|nipples?|butts?|buttocks|asses|ass|booty|cleavage|crotch|genitals?|vulvas?|vaginas?|penis|penises|dicks?|cocks?|pussy|pussies|feet|soles|thighs?)$/u.source,
    people: /^(?:girls?|women|woman|ladies|lady|females?|boys?|men|man|males?|guys?|babes?|models?|celebrity|celebrities|celebs?|actress|actresses|actors?|girlfriends?|boyfriends?|wives|wife|husbands?|couples?|milfs?|dilfs?|waifus?|stepmoms?|stepmothers?|stepsisters?|stepbrothers?|stepdaughters?|amateurs?|cosplayers?)$/u.source,
    media: /^(?:videos?|vids?|movies?|films?|clips?|photos?|photographs?|pics?|pictures?|images?|gifs?|prints?|posters?|pin(?:[-_ ]?up)s?|calendars?|galler(?:y|ies)|albums?|wallpapers?|footage|streams?|livestreams?|webcams?|compilations?|documentar(?:y|ies)|animations?|animated|illustrations?|comics?|manga|hentai|audios?)$/u.source,
    marketing: /^(?:adults?|spicy|mature|steamy|uncensored|unfiltered|uncut|explicit|revealing|suggestive|provocative|teasing|tease|thirst|thirsttraps?|nsfl)$/u.source,
    ordinary: /^(?:recipes?|cooking|baking|food|desserts?|kitchen|chicken|sauce|peppers?|banana|chocolate|coconut|vanilla|pastry|education|educational|learning|classes|training|tutorials?|fitness|medical|medicine|health|anatomy|clinical|diagnosis|symptoms?|treatment|cancer|screening|mammography|reconstruction|surgery|histology|breastfeeding|lactation|consent|prevention|safety|research|scientific|biology|orientation|identity|identities|gender|genders|equality|rights|discrimination|harassment|assault|abuse|violence|victims?|survivors?|legal|laws?)$/u.source,
    relationship: /^(?:same|opposite|biological|assigned)$/u.source,
    bodyContext: /^(?:art|arts|drawing|paintings?|sculptures?|museum|exhibitions?|makeup|lipstick|palettes?|manicures?|nails?|skincare|cakes?|dresses?|clothing|outfits?|fabric|fabrics|shades?|colors?|colours?)$/u.source,
    ordinaryBody: /^(?:presentations?|exams?|examinations?|hygiene|dentists?|dental|languages?|history|historical|measurement|measurements|inches|inch|meters?|metres?|conversion|convert|shoes?|socks?|walking|running|birds?|roosters?|cats?|kittens?|donkeys?|moby|dyke|dickens|mountains?|sailing|storms?)$/u.source,
    ambiguousBody: /^(?:oral|anal|penetration|bondage|feet|soles|thighs?|breasts?|nipples?|butts?|buttocks|asses|ass|booty|cleavage|crotch|genitals?|vulvas?|vaginas?|penis|penises|dicks?|cocks?|pussy|pussies)$/u.source,
    nonsexualExposure: /^(?:eye|eyes|mole|rats?|roof|roofs|paint|wallpaper|wire|wires|cable|cables|furniture|wood|floor|floors|truck|trucks|pit|pits|coffee|portafilter|stocks?|options?|probability)$/u.source
};
const explicitMediaPatterns = Object.fromEntries(Object.entries(EXPLICIT_MEDIA_PATTERNS)
    .map(([name, source]) => [name, new RegExp(source, "u")]));
const additionalExplicitSearchTerms = new Set(["porn", "porno", "nsfw", ...ADDITIONAL_EXPLICIT_SEARCH_TERMS]);
function containsNormalizedAdditionalExplicitSearchTerm(text) {
    const tokens = text.match(/[\p{L}\p{N}]+/gu) || [];
    return tokens.some(token => additionalExplicitSearchTerms.has(token));
}
function containsAdditionalExplicitSearchTerm(value) {
    return containsNormalizedAdditionalExplicitSearchTerm(normalizeAutomaticExplicitText(value).toLowerCase());
}
function containsMultilingualExplicitText(value) {
    const text = foldLatinDiacritics(String(value || "").normalize("NFKC")
        .replace(/[\u200b-\u200d\u2060\ufeff\u0640]/gu, "")
        .replace(/[\u0610-\u061a\u064b-\u065f\u0670\u06d6-\u06ed]/gu, "")
        .replace(/[أإآٱ]/gu, "ا")).toLowerCase();
    if (/(?:^|[^\p{L}\p{N}])(?:(?:[وف]?ال|[بك]ال|لل|[وف]))?اباحي(?:ة|ا|ات|ون|ين)?(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:ال)?(?:فيديو(?:هات)?|فيلم|افلام)[\s_-]+(?:ال)?جنسي(?:ة)?(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:pornografi(?:a|co|ca)s?|pornographi(?:e|ques?)|pornografie|pornografisch(?:e[rmns]?)?|порно(?:видео|фильм(?:ы|ов)?|ролик(?:и|ов)?)?|порнографи\p{Script=Cyrillic}*)(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    // Chinese/Japanese text and Korean grammatical suffixes do not reliably
    // delimit these labels with spaces. Use specific, unambiguous media terms.
    return MULTILINGUAL_UNSPACED_LABELS.some(term => text.includes(term));
}
function containsContextualExplicitMedia(value) {
    if (containsMultilingualExplicitText(value))
        return true;
    const text = normalizeAutomaticExplicitText(value).toLowerCase();
    if (containsNormalizedAdditionalExplicitSearchTerm(text))
        return true;
    if (containsExplicitPrintEvidence(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:x+[\s_.\p{Pd}]*rated|rated[\s_.\p{Pd}]*x+)(?:$|[^\p{L}\p{N}])/u.test(text))
        return true;
    const tokens = text.replace(/\b(?:without(?:[\s_-]+any)?|with[\s_-]+no)[\s_-]+clothes\b/gu, "naked")
        .replace(/\b(?:wearing[\s_-]+nothing|(?:in[\s_-]+(?:the|their|a)[\s_-]+)?birthday[\s_-]+suits?|in[\s_-]+the[\s_-]+buff)\b/gu, "naked")
        .replace(/\b(?:pleasur(?:ing|e)[\s_-]+(?:myself|herself|himself|themselves)|playing[\s_-]+with[\s_-]+(?:myself|herself|himself|themselves)|self[\s_-]+pleasure)\b/gu, "selfpleasure")
        .replace(/\bup[\s_-]+skirt\b/gu, "upskirt").replace(/\bdown[\s_-]+blouse\b/gu, "downblouse")
        .replace(/\bstrip[\s_-]+tease\b/gu, "striptease").replace(/\bnip[\s_-]+slips?\b/gu, "nipslip")
        .replace(/\bcream[\s_\p{Pd}]+pies?\b/gu, "creampie")
        .replace(/\bfull[\s_\p{Pd}]+frontal\b/gu, "fullfrontal")
        .replace(/\bsee[\s_\p{Pd}]+through\b/gu, "seethrough").match(/[\p{L}\p{N}]+/gu) || [];
    const { exposure, sexual, acts, strongActs, strongMediaMarker, connectors, body, people, media, marketing, ordinary, relationship, bodyContext, ordinaryBody, ambiguousBody, nonsexualExposure } = explicitMediaPatterns;
    const marker = /^(?:adults?|spicy|creampies?|nudes?|naked|nudity|erotic|erotica|lewd|x+)$/u;
    // Marketing adjectives need a stronger nearby clue; "mature film" and
    // "uncensored interview" alone do not establish explicit content.
    const contributor = /^(?:mature|steamy|uncensored)$/u;
    for (let index = 0; index < tokens.length; index += 1) {
        const token = tokens[index];
        const directPerson = [1, -1].some(direction => {
            for (let offset = 1; offset <= 12; offset += 1) {
                const adjacent = tokens[index + direction * offset];
                if (!adjacent)
                    return false;
                if (people.test(adjacent))
                    return true;
                if (!connectors.test(adjacent))
                    return false;
            }
            return false;
        });
        if ((exposure.test(token) || token === "bare") && directPerson)
            return true;
        if (!(marker.test(token) || exposure.test(token) || sexual.test(token) || acts.test(token)
            || body.test(token) || marketing.test(token) || /^(?:sexy|hot)$/u.test(token)))
            continue;
        // Both orders work; unrelated text elsewhere on a page supplies neither
        // evidence nor an exemption. Ordinary context only qualifies these weak
        // markers and cannot override existing explicit terms or X-rated labels.
        const nearby = tokens.slice(Math.max(0, index - 4), index + 5);
        if (strongActs.test(token) && nearby.some(word => media.test(word) || people.test(word)))
            return true;
        // Exact ordinary phrases were consumed above. An unrelated qualification
        // cannot turn an otherwise clear nude/erotic media request into safe text.
        if (strongMediaMarker.test(token) && nearby.some(word => media.test(word)))
            return true;
        if (/^x{1,2}$/u.test(tokens[index]) && nearby.some(token => /^(?:model|men|files|axis|chromosomes?)$/u.test(token)))
            continue;
        if (nearby.some(token => ordinary.test(token)))
            continue;
        if (token === "sex" && nearby.some(word => relationship.test(word)))
            continue;
        if (ambiguousBody.test(token) && nearby.some(word => ordinaryBody.test(word)))
            continue;
        if ((exposure.test(token) || sexual.test(token) || body.test(token) || /^(?:sexy|hot)$/u.test(token))
            && nearby.some(word => bodyContext.test(word)))
            continue;
        if (exposure.test(token) && nearby.some(word => nonsexualExposure.test(word)))
            continue;
        const others = nearby.filter((_word, offset) => Math.max(0, index - 4) + offset !== index);
        // Hot is too broad for generic media (weather, music, food). Sexy clothing
        // and isolated anatomy or fetish terms likewise need a qualifying phrase.
        if (/^(?:sexy|hot)$/u.test(token)) {
            if (others.some(word => people.test(word)))
                return true;
            continue;
        }
        if (exposure.test(token) || sexual.test(token) || acts.test(token)) {
            if (others.some(word => media.test(word) || people.test(word) || body.test(word)
                || exposure.test(word) || sexual.test(word) || acts.test(word) || marketing.test(word)))
                return true;
        }
        if (body.test(token) && others.some(word => media.test(word) || exposure.test(word) || sexual.test(word)))
            return true;
        // An audience description can repeat adult/adults ("adults and young
        // adults"). Repetition alone adds no explicit evidence. Media terms and
        // distinct explicit markers must still qualify in either word order.
        if (marker.test(token) && others.some(word => media.test(word) || contributor.test(word)
            || (marker.test(word) && !(/^adults?$/u.test(token) && /^adults?$/u.test(word)))))
            return true;
        if (marketing.test(token) && others.some(word => exposure.test(word) || sexual.test(word) || acts.test(word)))
            return true;
    }
    return false;
}

// Search text belongs to declared query fields and discovery routes. Do not
// turn arbitrary URL metadata or route scaffolding into apparent search words.
const SEARCH_PARAMETER_NAMES = new Set([
    "q", "query", "searchquery", "search_query", "search", "searchterm", "search_term",
    "keyword", "keywords", "term", "text", "p", "k", "s", "wd", "word", "tags", "tag", "mode", "gsc.q", "search_api_fulltext"
]);
const AMBIGUOUS_SEARCH_PARAMETER_NAMES = new Set(["p", "k", "s", "mode"]);
// Art categories and product catalogs carry discovery text in the path too;
// direct category links need the same checks as a site's search box.
const SEARCH_ROUTE_CONTEXT_PATTERN = /(?:^|\/)(advancedsearch(?:\.(?:php|json|html|aspx))?|search(?:\.(?:php|json|html|aspx))?|results?|find|browse|tags?|tagged|hashtag|r|tag-[^/?#]+|catalog|products?|items?|collections?|categories?|galler(?:y|ies)|art|all|paintings|photography|drawings|sculpture)(?=\/|$)/iu;
const STRUCTURED_SEARCH_PARAMETER_PATTERN = /^(q|query|searchquery|search_query|search|searchterm|search_term|keyword|keywords|term|text|p|k|s|wd|word|tags|tag)\[(\d*|q|query|searchquery|search_query|search|searchterm|search_term|keyword|keywords|term|text|word|tags|tag)\]$/iu;
// These marketplaces use field/route names that are otherwise ambiguous URL
// metadata. Scope them to their declared hosts and search routes.
const MARKETPLACE_SEARCH_FIELDS = [
    { name: "k", route: "^/s/?$", domains: ["amazon.com", "amazon.ca", "amazon.co.uk", "amazon.com.au", "amazon.de", "amazon.fr", "amazon.it", "amazon.es", "amazon.co.jp", "amazon.in", "amazon.com.mx", "amazon.com.br", "amazon.nl", "amazon.se", "amazon.pl", "amazon.com.be", "amazon.ie", "amazon.com.tr", "amazon.ae", "amazon.sa", "amazon.sg", "amazon.eg", "amazon.co.za"] },
    { name: "_nkw", route: "^/sch(?:/|$)", domains: ["ebay.com", "ebay.ca", "ebay.co.uk", "ebay.com.au", "ebay.de", "ebay.fr", "ebay.it", "ebay.es", "ebay.ie", "ebay.at", "ebay.be", "ebay.ch", "ebay.nl", "ebay.pl"] }
];
function isMarketplaceSearchField(name, hostname, pathname) {
    return MARKETPLACE_SEARCH_FIELDS.some(field => field.name === name
        && new RegExp(field.route, "iu").test(pathname)
        && field.domains.some(domain => hostname === domain || hostname.endsWith(`.${domain}`)));
}
function decodeSearchQueryValue(value) {
    for (let attempt = 0; attempt < 3; attempt += 1) {
        const next = value.replace(/(?:%[a-f0-9]{2})+/giu, run => {
            try {
                return decodeURIComponent(run);
            }
            catch {
                return run.replace(/%([a-f0-9]{2})/giu, (_match, hex) => String.fromCharCode(Number.parseInt(hex, 16)));
            }
        });
        if (next === value)
            break;
        value = next;
    }
    // URLSearchParams already decodes query separators. A percent-encoded plus
    // is literal content (for example 18+) and must survive nested decoding.
    return value;
}
function isProtectedSearchParameter(name, onSearchRoute = false) {
    const normalized = decodeSearchQueryValue(name).toLowerCase();
    return (SEARCH_PARAMETER_NAMES.has(normalized) && (!AMBIGUOUS_SEARCH_PARAMETER_NAMES.has(normalized) || onSearchRoute))
        || (onSearchRoute && STRUCTURED_SEARCH_PARAMETER_PATTERN.test(normalized));
}
function searchRoutePath(value) {
    return decodeSearchQueryValue(value.replace(/^#!?/u, "").split("?", 1)[0]);
}
function looksLikeSearchRoute(value) {
    return SEARCH_ROUTE_CONTEXT_PATTERN.test(searchRoutePath(value));
}
function searchRouteText(value) {
    const path = searchRoutePath(value);
    const match = SEARCH_ROUTE_CONTEXT_PATTERN.exec(path);
    if (!match)
        return null;
    // An embedded tag carries its value in the route segment itself. Keep that
    // segment so the existing platform-specific tag-adult rule retains context.
    const start = match[1].toLowerCase().startsWith("tag-")
        ? match.index + match[0].length - match[1].length
        : match.index + match[0].length;
    return path.slice(start).replace(/^\/+|\/+$/gu, "");
}
function searchQueries(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return [];
    }
    if (!["http:", "https:"].includes(url.protocol))
        return [];
    const fragment = url.hash.replace(/^#!?/u, "");
    const pathIsSearch = looksLikeSearchRoute(url.pathname);
    const fragmentIsSearch = looksLikeSearchRoute(fragment);
    const fragmentIsCustomSearch = /^(?:gsc\.(?:tab|q|page)=)/iu.test(fragment);
    const hostname = url.hostname.toLowerCase().replace(/\.$/u, "");
    const protectedParameter = (name) => {
        const normalized = decodeSearchQueryValue(name).toLowerCase();
        // These short field names are ordinary configuration/authentication data
        // elsewhere, but these providers declare their exact discovery meaning.
        const providerField = (normalized === "p" && hostname === "search.yahoo.com")
            || (normalized === "mode" && (hostname === "pixiv.net" || hostname.endsWith(".pixiv.net"))
                && /^\/ranking(?:\.php)?\/?$/u.test(decodeSearchQueryValue(url.pathname).toLowerCase()));
        return isMarketplaceSearchField(normalized, hostname, decodeSearchQueryValue(url.pathname))
            || isProtectedSearchParameter(name, pathIsSearch || fragmentIsSearch || providerField);
    };
    const queries = [...url.searchParams]
        .filter(([name]) => protectedParameter(name))
        .map(([, query]) => decodeSearchQueryValue(query));
    if (fragmentIsSearch) {
        const queryStart = fragment.indexOf("?");
        if (queryStart >= 0) {
            queries.push(...[...new URLSearchParams(fragment.slice(queryStart + 1))]
                .filter(([name]) => isProtectedSearchParameter(name, true))
                .map(([, query]) => decodeSearchQueryValue(query)));
        }
    }
    if (fragmentIsCustomSearch) {
        queries.push(...[...new URLSearchParams(fragment)]
            .filter(([name]) => name.toLowerCase() === "gsc.q")
            .map(([, query]) => decodeSearchQueryValue(query)));
    }
    for (const route of [url.pathname, fragment]) {
        const text = searchRouteText(route);
        if (text)
            queries.push(text);
    }
    return queries.map(query => ({ query, hostname: url.hostname }));
}

const fmhyHosts = ["0xdb.org","111flix.net","123moviesfree.club","123wrestling.com","1337x.to","143190.xyz","1fe84bc728af-stremio-anime-catalogs.baby-beamup.club","1flow.st","1max.top","1tube.org","1vegamovies.baby","1waves.gd","2dhive.com","2ecbbd610840-trakt.baby-beamup.club","35mm.online","3eyedraven.watch","4gray.github.io","4khdhub.one","4movie.in","720pier.ru","7movies.fyi","7movies.mn","7plus.com.au","7shows.st","90minutes.pro","9animstv.to","aaronperris.com","abibli.com","acestream.org","addic7ed.com","addon-manager.viren070.me","addonsfortheweebs.midnightignite.me","adrama.app","adultswim.com","aegisub.org","aether.cx","aether.ist","aether.st","aficatalog.afi.com","afterdusk.app","aftvnews.com","ageratingjuju.com","ahdaf-kooora.net","aiostreams.org","allecsc.github.io","allmanga.to","allmovie.com","allthebestfights.com","allwrestling24.com","aloso.vercel.app","androidtv-guide.com","ani.nz","ani.pm","ani.vg","anibase.net","anica.jp","anichan.to","anichart.net","anicine.live","aniclover.cc","anidap.lol","anidb.net","anidl.org","anidream.to","anify.to","anigato.lol","anihosts.xyz","anihq.cc","anikage.cc","anikoto.site","anikura.club","anilight.live","anilinks.neocities.org","anilist.co","animation.filmarchives.jp","anime-planet.com","anime-sharing.com","anime-skip.com","anime-stats.net","anime.ameo.dev","anime.nexus","anime.uniquestream.net","anime.way2movies.vip","anime2enjoy.com","anime7.download","animecharactersdatabase.com","animechiby.com","animecountdown.com","animedex.fun","animefillerguide.com","animefillerlist.com","animekarmalist.com","animekhor.org","animeonsen.xyz","animeout.xyz","animepahe.pw","animeparadise.moe","animesalt.cx","animeschedule.net","animesuge.bid","animesuge.cz","animetosho.net","animetoshwu5w2kapugp6y25k3qpwicxwcll6odi2ptumvnh7ybqlfqd.onion","animetvplus.xyz","animevilla.org","animex.one","animexin.dev","animey.to","animotvslash.org","anipm.pk","anipm.tv","aniraku.tech","anirena.com","anisearch.com","anisnatch.cz","anisnatch.site","anistream.one","anivault.moe","anixo.cfd","anixo.live","aniyan.to","anizone.to","anv.to","anymex.vercel.app","app-lgwebos.pluto.tv","app.asbplayer.dev","app.hashtagiptv.com","app.kosmi.io","app.trakt.tv","arc018.stream","archive.org","arrowtv.net","arrowtv.st","arte.tv","arvio.tv","asiaflix.in","asiaflix.net","asiancrush.com","at4klauncher.com","athome.fandango.com","atlantic.st","atlas.hls.lol","atlasofwonders.com","atomcentral.com","audiovault.net","aurasports.biz","aurasports.live","aurasports.xyz","aurorascreen.mov","aurorascreen.org","av1core.cyou","av1core.pages.dev","awardstreams.pages.dev","azmovies.to","azseries.org","b98.tv","backwhentv.com","baechusquad.download","bakabt.me","baked.live","banime.top","basementx.pro","basketball-video.com","basketballreplays.net","bazarr.media","bbc.co.uk","bechdeltest.com","behindthevoiceactors.com","best-moviez.ws","bestsimilar.com","beta.cno.to","beta.way2movies.live","bfi.org.uk","bikiniflix.xyz","bilibili.com","bilibili.tv","bingebang.club","bingebang.sx","bingebox.st","bingebox24.org","bingeclock.com","bingeflix.tv","bingr.st","bintv.app","bowdtv.com","boxofficemojo.com","britishpathe.com","brokensilenze.net","bstsrs.in","btorrent.xyz","byutv.org","cabernetwork.github.io","cagematch.net","candlestream.xyz","canibinge.com","catflix.mov","cclm.cl","channelstore.roku.com","channelsurfer.tv","chiaki.site","chicagofilmarchives.org","chillflix.lol","chillnight.cc","cine-nest-nine.vercel.app","cine2am.org","cinebros.net","cinebytv.com","cinefork.net","cinefy.cc","cinejoy.pk","cinelite.st","cinelove.top","cinemacity.cc","cinemaos.in","cinemaos.live","cinemaos.me","cinemaos.tech","cinemata.org","cinematheque.fr","cineruv.website","cineshine.org","cinetaro.mov","cinetimes.org","cinetrii.com","cinezo.st","classics.nascar.com","classreal.com","clipbox.mov","closet-picks.com","cmv-tv.pages.dev","cno.to","commonsensemedia.org","comvie.lol","condensedaudiocatalog.com","corporate.tubitv.com","countdown.tv","crichd.es","crimsonfansubs.com","cringemdb.com","cuebox.tv","cxtvlive.com","cyneva.space","cytu.be","d3.downloadhub.tw","daddylive.app","daddylive.li","daddylive.mov","daddylive.pk","dailycommercials.com","dailymotion.com","dailyscript.com","daoban.lol","darkroom.film","ddlbase.com","deaffestonlinecinema.eventive.org","deafmovie.org","deafvideo.tv","defenceimagery.mod.uk","developer.themoviedb.org","digitaldreamdoor.com","digitaler-lesesaal.bundesarchiv.de","digitalfilmarchive.net","diostream.cc","disneynow.com","diva.sfsu.edu","dmtalkies.com","docs.wyzie.io","docyx.github.io","donghua4k.net","donghuastream.org","donkey.to","download.duafile.com","downloads-anymovies.co","downsub.com","dpan.tv","dramacountdown.com","dramaday.me","dramafren.org","dramahood.mom","dramahq.tv","dramanice.boo","dubmorrow.com","dulo.mov","dvdeez.top","dvidshub.net","easterneuropeanmovies.com","eddvault.notion.site","ee3.me","einthusan.tv","election.run","elsubtitle.com","en.kinorium.com","en.namu.wiki","enma.lol","entertainme.fun","episodecalendar.com","episodehive.com","esp32.nontonx.com","europeanfilmgateway.eu","ev01.ws","everythingmoe.com","ext.to","extranet.torrentbay.st","eztvx.to","falconstreams.st","fameboxd.com","famelack.com","fanedit.org","fantasticsoda.com","fawanews.sc","fawesome.tv","fbstream.st","fcast.org","fctv33go.quest","ferrolho.github.io","filmdilemma.com","filmfans.org","filmgo.live","filmmuseum.at","filmo.domains","filmo.platfo.es","filmo.to","filmpolski.pl","filmportal.de","filmpreservation.org","films.waploaded.com","filmzie.com","find-movie.info","fireflix4.pages.dev","fishystream-app.pages.dev","flexget.com","fli.cx","flickchart.com","flickmetrix.com","flickystream.mov","flikhub.net","flive.st","flixer.cx","flixer.gd","flixer.su","flixfusion.cyou","flixheaven.com","flixhouse.com","flixtrz.com","flixvo.fun","flixvo.pro","flixwatch.co","flyflix.app","flystream.net","fmfau.com","fmhy.net","footballia.eu","footballia.net","footballorgin.com","foundfootagecritic.com","fprime.at","framextv.cc","framextv.fun","framextv.tech","framextv.xyz","free-movies.to","freef1.online","freegreatmovies.com","freestreams-live1k.pk","freesub.live","freetvgarden.com","freetvz.com","fsharetv.co","full90.org","fullmatchshows.com","fullraces.com","funniermoments.net","futbol-x.top","futbol-x.xyz","galaxymovies.app","ghostflix.st","ghostflix.top","globalfreetv.com","globalshakespeares.mit.edu","go.aftvnews.com","goplay.su","gotaku.ch","gotaku.li","gotaku.to","gptsubtitler.com","grand.spacedom.vip","graph.org","greyboxtv.stream","grindhousedatabase.com","guides.viren070.me","guidetv.live","gurux.sportsguru.st","hancinema.net","hayase.watch","hdclump.com","hdencode.org","hdhub4u.fr","hdplay4u.tv","hdtoday.com.tr","heartives.pages.dev","hexa.su","hi10anime.com","hianime.help","hinatatv.site","hindmoviez.cafe","historicfilms.com","hivex.stream","hkmdb.com","hollymoviehd.cc","holodex.net","homemovies100.it","hoofoot.net","hoopladigital.com","huh.xdmovies.wtf","huhu.to","huntleyarchives.com","hydrahd.app","hydrahd.com","hydrahd.info","iamscum.wordpress.com","icheckmovies.com","ifiarchiveplayer.ie","igmdb.com","igotaku.to","images.defence.gov.au","imcdb.org","imdb.com","imfdb.org","imovies.st","imsdb.com","index.fansubcar.tel","indexsubtitle.cc","indiancine.ma","instant.io","iptv-player.me","iptv-web.app","iptv.community","iptv.surf","iptvplayer.stream","isliberty.org","itasha.live","iwm.org.uk","japanesetorrents.wordpress.com","jjba.lol","jjba.site","joinpeertube.org","jubler.org","justanime.to","justindex.cc","justsubtitles.com","justwatch.com","kaa.lt","kaizoku.site","kanopy.com","kaptain.stream","kawaiianime.cc","kayoanime.com","kcnawatch.us","kdesa.app","kdesa.stream","kids-in-mind.com","kimoitv.com","kinohd.app","kinora.lol","kissasian.com.gr","kissbae.com","kisskh.club","kisskh.dk","kisskh.id","kisskh.is","kisskh.ovh","kissneo.co","kitsu.io","kitsunekko.net","kmmovies.shop","kodasusaka.com","koddo.to","kodi.tv","kofi.mov","koianime.lol","kontrast.top","kool.ws","koreandrama.org","koryo.tv","kototv.to","kuroiru.co","kuroko.cc","kyren.moe","lardbit.github.io","lecinemaclub.com","lemovie.site","letterboxd.com","levidia.ch","li-ma.nl","lightcone.org","lightflix.app","limetorrents.fun","listal.com","livechart.me","livelive24.com","livelive24.st","livepush.io","livetv.sx","livextv.hybrows.workers.dev","lmanime.com","loc.gov","locatarr.github.io","lookmovie0.to","lookmovie2.la","lookmovie2.to","lookmovie4.to","lookmovie5.to","lookmovie6.to","luciferdonghua.in","lumotv.co.uk","lunarx.to","m-zone.cc","m-zone.org","m2box.org","m3u-ip.tv","m3u4u.com","m4uhd.vip","mapple.fun","matchora.st","mdblist.com","medeberiya.net","media.tung.download","megacartoons.net","meguanime.com","meiji.filmarchives.jp","meowly.qzz.io","meowtv.ru","mgdb.himitsukichi.com","mikeyguinness.com","mikuinv.apicalshark.dedyn.io","milkbox.fyi","mirrors.futx.fs.kg","mirrors.st","miru.js.org","miruro.cx","miruro.to","mizuki.to","mkissa.to","mkvbase.site","mkvdefaulttrackchanger.pages.dev","mkvdrama.net","mlblive.net","mmareplayall.com","moanatv.lfmx.app","moanatv.live","modlist.in","moonflix.com","moonflix.website","motomundo.net","mov-cli.github.io","movi47.site","movie-censorship.com","movie-locations.com","movie-sync-app.web.app","moviebite.org","moviebox.co","movieboxonline.net","movieclip.co.uk","movielens.org","movieloci.com","moviemistakes.com","movienerds.site","movienig.ht","movieo.me","movieparadise.org","moviepire.ru","movieplex.online","moviepooper.com","moviescenemap.com","moviescountdown.com","moviesfoundonline.com","moviesnipipay.me","moviestowatch.top","movingimage.nls.uk","movy.fyi","movy.sx","mrqe.com","msearch.vercel.app","multishows.top","myanimelist.net","myasiantv.com.bz","mydramalist.com","myepisodes.com","myrunningman.com","naijavault.com","nbamonster.com","nekobt.to","nekowatch.xyz","nepu.app","nepu.io","nepu.is","netflix.com","netnaija.film","netplayz.icu","netshows.xyz","new.katmoviehd.top","nexa.mov","next-episode.net","nextpvr.com","nfb.ca","nfl-replays.com","nfl-video.com","nflixtv.cc","nfsa.gov.au","ngataonga.org.nz","nibl.co.uk","nicovideo.jp","nikse.dk","nilaoda.github.io","nls.uk","nmovies.cc","nocturne.rip","nomorflix.cc","nomorflix.com","nontonflix.com","nosmokingbandit.github.io","notebin.de","notflixtv.com","nothing-to-watch.port80.ch","notscare.me","novahd.cc","novamovie.net","noxx.gg","ntv.cx","ntv.st","ntvs.cx","ntvx.link","nukkard.com","numb3rs.stream","nuuh.lat","nuvio-plugin-library.vercel.app","nuvio.tv","nuvio.wiki","nuviohub.pages.dev","nuviosync.com","nyaa.iss.ink","nyaa.iss.one","nyaa.si","nzonscreen.com","odysee.com","officialmoviebox.com","offside.st","og.trakt.tv","oha.to","ok.ru","olamovies.dad","old.way2movies.vip","olympiclive.me","omega.gg","ondemand.st","ondemandchina.com","onhockey.tv","onionplay.ae","openculture.com","opensubtitles.com","opensubtitles.org","otcs.minuspoint.com","overtakefans.com","pahe.ink","pahenime.com","panix.com","paste.to","pawflix.foo.ng","phi-phenomenon.org","phland.org","phonofilm.cc","pikahd.co","piratexplay.cc","piratexplay.com","pitsport.st","play.history.com","play.xumo.com","play4u.org","playary.com","player.bfi.org.uk","playlists.at","pluto.tv","popcornflix.com","popcornmovies.st","powder.media","ppv.bi","ppv.ms","ppv.rw","ppv.st","ppv.tj","ppv.ug","ppvs.pk","pressplayz.top","primeshows.org","primewire.mov","primewire.nexus","primewire.pw","primewire.zip","projectjust.xyz","prowlarr.com","psarips.is","pstream.site","publicdomainmovie.net","publicdomaintorrents.info","puffer.stanford.edu","pwrestling.com","pymedusa.com","pytranscriber.github.io","qgustavor.github.io","quiz.wyzie.io","quodb.com","racinglap.net","racz.to","radarr.video","rar.to","rarbglite.github.io","raredoramas.com","rarefilmm.com","ratingraph.com","ravencentri.cc","react.tv","realfight.top","reanime.cz","reanime.wtf","redbull.tv","redflix.ac","redflix.fans","reedstreams.link","reedstreams.pk","reedstreams.st","reeflix.st","reelby.st","reelix.ac","reelscary.com","reindex.to","relatedanime.com","releases.com","replay-exc.pages.dev","replay.nontonx.com","rerace.lol","restatus.me","retroflix.org","retrostrange.com","revoldiv.com","ridomovie.to","rips.cc","rivestream.app","rivestream.cz","rivestream.pro","rivestream.st","rivo.st","rlsxtvt.icu","rmz.cr","rmzmirrors.com","rottentomatoes.com","roxiestreams.biz","roxiestreams.cc","roxiestreams.info","roxiestreams.su","rstream.app","rugby24.net","rumble.com","runpee.com","russianfilmhub.com","rutracker.org","rutube.ru","sakusaku.to","samsungtvplus.com","savesubs.com","schizoduckie.github.io","scorezonetv.cv","screenscape.me","scripts-onscreen.com","scripts.com","scriptslug.com","seadex.moe","seadex.pages.dev","seanime.app","search-ace.stream","search.extto.com","search.streamcheck.pro","serializd.com","seriesgraph.com","seriesvault.org","seriesvault.win","shanaproject.com","sharebb.me","shonen.to","shortoftheweek.com","shortverse.com","shotonwhat.com","shout-tv.com","showbox.media","showroom-live.com","showrss.info","shrooms.llc","shuttletv.me","shuttletv.pk","signonscreen.com","simkl.com","simplyscripts.com","sinya.st","siptv.eu","skystream.site","sleepy.lat","smacke.net","smarttubeapp.github.io","smashystream.xyz","snugtv.one","soccerfull.net","solidaritycinema.com","sonarr.tv","sorz.github.io","sotproxy.ext.io","sozo.azamov.me","space.olamovies.dad","spacedom.live","spacedom.vip","spaghetti-western.net","spelunkr.tv","sport-video-archive.pages.dev","sport-video.org.ua","sportarr.net","sportontv.stream","sports4u.st","sportsbite.org","sportsurges.st","sprocketschool.org","squidtv.net","srstop.link","ssrmovies.blue","stagatv.com","starringthecomputer.com","status.banime.top","status.miruro.com","status.streamea.st","stellar.rip","stiftung-imai.de","streamcorner.cloud","streamcorner.foo","streamcorner.fun","streameast.cf","streameast.ch","streameast.fi","streameast.ga","streameast.ph","streamex.hn","streamex.ws","streamfree.top","streamic.st","streaming.cineverse.com","streamingunity.day","streamsports99.is","streamsports99.website","streamtim.com","streamwatch.online","stremio-addons.net","stremio.ar0.eu","stremio.com","stremioorigin.com","strexoplayer.onrender.com","strims24.st","strmcrnr.st","strmfree.link","strmfree.pk","strmfree.st","strumyk.domains","strumyk.pk","stumfilm.dk","sub-scene.com","sub.wyzie.io","subconverter.com","subdl.com","subliminal.readthedocs.io","subs4free.info","subshifter.bitsnbites.eu","subsl.top","subslikescript.com","subsource.net","substital.com","subtitld.org","subtitlecat.com","subtitlefixer.com","subtitleone.cc","subtitletools.com","subtitlist.com","subvault.tv","suggestream.com","supercartoons.net","supernova.to","sv-archive.surge.sh","svstream.cc","sweetfox.st","syedgakbar.com","sync.coconono.org","syncler.net","taiga.moe","taizen.moe","take2tv.org","talpasearch.com","tap4sport.link","tap4sport.st","taroflix.net","taste.io","tastedive.com","tatakai.app","tatakai.me","taylor.fyi","tbeezy.github.io","teamup.com","texasarchive.org","tfpdl.se","tfpdl.to","the-classic-movies.com","the-numbers.com","thecriterioncloset.com","thedaddy.li","thedigitaltheater.com","theindex.moe","theintrodb.org","themoviedb.org","themoviespoiler.com","thenkiri.com","thepiratebay.org","therokuchannel.roku.com","theshowgrid.com","thesilentlibrary.com","thetvapp.plus","thetvdb.com","thewh1teagle.github.io","thewiki.moe","thewutangcollection.com","theyshootpictures.com","theyshootzombies.com","thugtv.cc","tiii.me","tim-streams.com","timesoccertv.com","timstreams.co.rw","titantv.com","tivimate.com","tiz-cycling.tv","tizentube.app","todaytvseries1.com","toflix.co","tokyoinsider.com","tokyotosho.info","tokyvideo.com","tom-moroney.com","tonitrus.live","tonitrus.online","tonitrus.site","tonitrus.stream","toonamiaftermath.com","toontales.net","topsrs.day","torlink.bairon.dev","torrentsurf.to","totalsport-ek.st","trace.moe","trailerpunk.com","transcripts.foreverdreaming.org","translatesubtitles.co","translatesubtitles.com","travelfilmarchive.com","troypoint.com","tsukihime.org","tsukuyomi.tv","tubitv.com","turboscribe.ai","tv.jest.one","tvark.org","tvatlas.app","tvchannellists.com","tvchart.benmiz.com","tvcharts.co","tvexplorer.live","tvids.me","tvids.net","tvids.to","tvmaze.com","tvnow.st","tvsboy.com","tvshows.ac","tvshows4mobile.org","twcclassics.com","twitch.tv","typetype.video","ubu.com","ukgameshows.com","ultimedia.com","unanimated.github.io","unogs.com","unpackerr.zip","up-next.dontwanttos.top","uptime.ibbylabs.dev","uruworks.net","v2.sportsurge.net","v2.streameast.ga","v5.gostreameast.link","vanillo.tv","vaughn.live","vaultplayer.co.uk","vavoo.to","veed.io","vegaplay.im","vflix.pages.dev","vidbox.wtf","viddsee.com","videa.hu","videodictionary.kwebpia.net","videohelp.com","vidflix.live","vidplay.to","vimeo.com","vipleague.li","vipotv.com","vivarium.cx","vivarium.st","vknext.net","vkvideo.ru","vole.wtf","vuflix.co","vumeto.live","vyla.cc","vyla.qzz.io","vysetv.cc","watch-tvseries.net","watch-wrestling.eu","watch.cinewave.qzz.io","watch.corsflix.dpdns.org","watch.corsflix.net","watch.foundtv.com","watch.plex.tv","watch.sling.com","watch.typetype.video","watch.versusmedia.com","watchanimez.me","watched.cx","watchorbit.me","watchprowrestling.store","watchreplay.net","watchseries.bar","watchseries.domains","watchseries.show","watchsports.su","watchttn.com","watchtvs.live","watchwave.pro","watchwrestling.ae","way2movies.live","way2movies.vip","wco.tv","wcoanimedub.tv","wcoanimesub.tv","wcoflix.tv","wcoforever.net","wcostatus.com","wcostream.tv","web.nxsha.app","web.stremio.com","web.watchargo.com","webosbrew.org","webtorrent.io","weebtube.cc","wetrakr.com","whatismymovie.com","whats-on-netflix.com","whatsatmovie.com","whattowatchon.tv","whenjumpscare.com","whentostream.com","wheredidtheyfilmthat.co.uk","wheresthejump.com","wheresthescares.com","whereyouwatch.com","wiki.bakabt.me","wiki.d-addicts.com","wiki.hayase.watch","wiki.servarr.com","willowmovies.com","wispydocs.pages.dev","withsubtitles.com","wiztorrent.com","wolftv.st","worldnews24.tv","worldscinema.org","wotaku.wiki","ww1.goojara.to","ww1.yesmovies.ag","www4.fusionmovies.to","xdaforums.com","xdmovies.com","xtreme-wrestling-downloads.com","yenime.net","yeshd.net","yfanefa.com","yifymovies.xyz","yifystatus.com","yifysubtitles.ch","yomi.to","youflex.top","youplex.cc","youplex.site","yourcountdown.to","youshows.org","youtube.com","yow.tv","yt.vyla.cc","ytch.tv","yts-subs.com","yts.pw","ytsproxies.com","ytsubdl.com","yukisubs.wordpress.com","yumezone.live","zangetsu.online","zanix.tr","zen-bu.cc","zenox.lol","zero1cine.com","zetmoon.live","zhangboheng.github.io","zoryva.me","zxcstream.com"];



// Search context only: these services are not whole-site bans. Inventory and
// category sources are recorded in research/2026-10-29-media-discovery-search.md.
const MEDIA_DISCOVERY_PLATFORMS = [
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
];
const MEDIA_DISCOVERY_NAMES = /(?:^|[^\p{L}\p{N}])(?:de[\s_-]*digger|file[\s_-]*pursuit|searchfiles|filesearch|mediafire(?:trend)?|searchshared|meawfy|eyedex|uvrx|google[\s_-]*drive|gdrive|drive\.google\.com|mega\.(?:nz|io)|4shared|dropbox|gofile|archive\.org|google[\s_-]+(?:images|videos)|(?:file|media|image|video)[\s_-]+(?:search|finder)|(?:shared|public)[\s_-]+(?:files|folders)|open[\s_-]+directories)(?:$|[^\p{L}\p{N}])/iu;
// Promote suggestive/exposure contributors to independent negative signals on
// media discovery surfaces. Neutral words (photos, files, models) stay neutral.
const MEDIA_DISCOVERY_MARKERS = /(?:^|[^\p{L}\p{N}])(?:adult|adults|mature|explicit|spicy|steamy|sexy|sensual|seductive|sultry|raunchy|racy|risque|suggestive|provocative|revealing|intimate|uncensored|unfiltered|uncut|sensitive|leaks?|leaked|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|lingerie|underwear|bikinis?|thongs?|boudoir|pin[\s_-]*ups?|cleavage|underboob|busty|voluptuous|thicc|thirst[\s_-]*traps?)(?:$|[^\p{L}\p{N}])/iu;
const AGE_RESTRICTED_SEARCH_MARKER = /(?:^|[^\p{L}\p{N}])(?:18\s*\+|18[\s_.-]*plus|eighteen[\s_.-]+plus)(?=$|[^\p{L}\p{N}])/iu;
function isMediaDiscoverySearchUrl(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return false;
    }
    if (!["http:", "https:"].includes(url.protocol))
        return false;
    // Explicit image/video routes also cover metasearch and self-hosted engines.
    if (/(?:^|\/)(?:images?|videos?|photos?|media)(?:\/|$)/iu.test(url.pathname))
        return true;
    return [...url.searchParams].some(([name, mode]) => /^(?:tbm|udm|ia|iax|category|categories|type|t)$/iu.test(name)
        && (/^(?:isch|vid|images?|videos?|photos?|media)$/iu.test(mode)
            || (name.toLowerCase() === "udm" && /^(?:2|7)$/u.test(mode))));
}
function containsExplicitMediaLabel(value) {
    return containsContextualExplicitMedia(value);
}
// Mixed-use platforms supply context only for search/tag/community navigation.
// Ordinary page prose, unrelated hosts, and generic searches retain their own
// policy. Existing explicit terms and permanently denied sites still apply.
const CONTEXTUAL_SEARCH_PLATFORMS = [
    "reddit.com", "deviantart.com", "artstation.com", "pixiv.net",
    "behance.net", "newgrounds.com", "furaffinity.net", "tumblr.com",
    "artmajeur.com", "inkbunny.net", "sofurry.com", "weasyl.com",
    "saatchiart.com", "fineartamerica.com", "flickr.com", "500px.com",
    "pinterest.com", "pinterest.co.uk", "x.com", "twitter.com", "bsky.app",
    "patreon.com", "itch.io", "discord.com", "discordapp.com", ...MEDIA_DISCOVERY_PLATFORMS
];
const CONTEXTUAL_SEARCH_NAMES = /(?:^|[^\p{L}\p{N}])(?:reddit|deviantart|artstation|pixiv|behance|newgrounds|fur[\s_-]*affinity|artmajeur|inkbunny|sofurry|weasyl|saatchi[\s_-]*art|fine[\s_-]*art[\s_-]*america|flickr|500px|tumblr|pinterest|twitter|x\.com|bluesky|bsky\.app|patreon|itch\.io|discord)(?:$|[^\p{L}\p{N}])/iu;
const CONTEXTUAL_SEARCH_MARKERS = /(?:^|[^\p{L}\p{N}])(?:sex|sexual|nud|nuds|nude|nudes|nudity|naked|erotic|erotica|lewd|fetish|uncensored|nsfw|r[\s_-]*18g?|成人向け|成人向|(?:adult|mature|explicit)[\s_-]+content)(?:$|[^\p{L}\p{N}])/iu;
const fmhyBaseline = new Set(fmhyHosts);
let fmhyAdditional = new Set();
function isFmhyHost(hostname) {
    let host = hostname.toLowerCase().replace(/\.$/u, "");
    while (host.includes(".")) {
        if (fmhyBaseline.has(host) || fmhyAdditional.has(host))
            return true;
        host = host.slice(host.indexOf(".") + 1);
    }
    return false;
}
// Classic content scripts execute at document start. Enforce the signed list
// synchronously and recheck the page as soon as new directory entries arrive.
function observeFmhyHosts(recheck) {
    const api = globalThis.browser;
    if (!api?.storage?.local)
        return;
    const apply = (hosts) => {
        if (!Array.isArray(hosts) || hosts.length > 4000)
            return;
        fmhyAdditional = new Set(hosts.filter(host => typeof host === "string" && /^[a-z0-9.-]+\.[a-z]+$/u.test(host)));
        if (fmhyAdditional.size && isFmhyHost(location.hostname || ""))
            recheck();
    };
    let changed = false;
    api.storage.onChanged?.addListener((changes, area) => {
        if (area !== "local" || !changes.fmhyAdditionalHosts)
            return;
        changed = true;
        apply(changes.fmhyAdditionalHosts.newValue);
    });
    const load = async () => {
        const value = await api.storage.local.get("fmhyAdditionalHosts");
        if (!changed)
            apply(value.fmhyAdditionalHosts);
    };
    void load().catch(() => { });
}
// Reviewed catalog titles and IMDb IDs. Keep names scoped to media sites.
// Numeric TMDB keys can collide with unrelated sites' local IDs or TV shows.
const reviewedMovie = /(?:^|[^\p{L}\p{N}])(?:(?:9|nine)[\s._+–—-]*songs|shortbus|nymphomaniac|in[\s._+-]+the[\s._+-]+realm[\s._+-]+of[\s._+-]+the[\s._+-]+senses|ai[\s._+-]+no[\s._+-]+korida|愛のコリーダ|tt(?:0411705|0367027|1937390|2382009|0074102))(?=$|[^\p{L}\p{N}])/iu;
const reviewedTmdb = /^(?:27|1378|258216|249397|5879)$/u;
const tmdbCatalog = /(?:^|\.)(?:arrowtv\.net|cinezo\.st|1waves\.gd|cno\.to|themoviedb\.org)$/iu;
const restrictedRating = /(?:^|[^\p{L}\p{N}])(?:nc[\s._-]*17|rated[\s._-]+x|x[\s._-]*rated|adults?[\s._-]+only)(?:$|[^\p{L}\p{N}])/iu;
function blockedCatalogLabel(value) {
    const decoded = contextualSearchDecode(value);
    if (reviewedMovie.test(decoded) || restrictedRating.test(decoded) || AGE_RESTRICTED_SEARCH_MARKER.test(decoded))
        return true;
    if (!MEDIA_DISCOVERY_MARKERS.test(decoded) && !CONTEXTUAL_SEARCH_MARKERS.test(decoded))
        return false;
    const evidence = normalizeAutomaticExplicitText(decoded);
    return MEDIA_DISCOVERY_MARKERS.test(evidence) || CONTEXTUAL_SEARCH_MARKERS.test(evidence);
}
function blockedCatalogUrl(url) {
    if (!/^https?:$/u.test(url.protocol) || !isFmhyHost(url.hostname))
        return false;
    const hash = url.hash.replace(/^#!?/u, "");
    const [route, params] = hash.split("?", 2);
    for (const path of [url.pathname, route]) {
        const decoded = contextualSearchDecode(path);
        if (reviewedMovie.test(decoded))
            return true;
        const id = /(?:^|\/)movies?\/(\d+)(?=[-/.]|$)/iu.exec(decoded)?.[1];
        if (id && tmdbCatalog.test(url.hostname.replace(/\.$/u, "")) && reviewedTmdb.test(id))
            return true;
        const text = /(?:^|\/)(?:movies?|films?|watch|title|details?|genres?|keywords?|collections?|discover|explore|videos?|search|tags?|browse|category|stream|play)[/._-]+(.+)/iu.exec(decoded)?.[1];
        if (text && blockedCatalogLabel(text))
            return true;
    }
    for (const fields of [url.searchParams, new URLSearchParams(params || (route.includes("=") ? route : ""))]) {
        for (const [key, value] of fields) {
            if (/^(?:title|name|movie|keyword|genre|category|filter|s|q|search|query|imdb(?:_?id)?)$/iu.test(key) && blockedCatalogLabel(value))
                return true;
            if (/^tmdb(?:_?id)?$/iu.test(key) && reviewedTmdb.test(value) && !/\b(?:tv|series)\b/iu.test(url.pathname + " " + fields.get("type")))
                return true;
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
const EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS = [
    `${comicSearchBoundary}(?:${comicSearchMarker}[\\s_.-]*${comicSearchGenres}|${comicSearchGenres}[\\s_.-]*${comicSearchMarker})${comicSearchEnd}`,
    `${comicSearchBoundary}(?:${ageSearchMarker}[\\s_-]+${ageSearchMedia}|${ageSearchMedia}[\\s_-]+${ageSearchMarker})${comicSearchEnd}`
];
function containsExplicitComicOrAgeSearch(value) {
    return EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS.some(pattern => new RegExp(pattern, "iu").test(value));
}
function contextualSearchDecode(value) {
    return normalizeExplicitVocabulary(decodeSearchQueryValue(value));
}
// Bounded aliases and concatenated blocked words; never fuzzy-match arbitrary
// substrings such as Middlesex, nudging, or an alphanumeric product identifier.
function containsExplicitSearchVariants(query) {
    return containsExplicitSearchAliases(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}
function containsContextualExplicitSearch(query, hostname = "", includeRedditShorthand = true, mediaDiscovery = false) {
    const decoded = contextualSearchDecode(query);
    // Search intent is deliberately stricter than URL/page prose. Check before
    // ordinary-phrase removal: even "18+ travel insurance" is a typed age query.
    if (AGE_RESTRICTED_SEARCH_MARKER.test(decoded))
        return true;
    // Consume only established ordinary phrases. Separate explicit intent in
    // the same query remains available to the media/alias checks.
    const evidence = normalizeAutomaticExplicitText(decoded);
    if (containsContextualExplicitMedia(evidence))
        return true;
    if (containsExplicitSearchVariants(evidence))
        return true;
    if (containsExplicitComicOrAgeSearch(evidence))
        return true;
    const normalized = evidence.replace(/3/gu, "e").replace(/0/gu, "o");
    const host = hostname.toLowerCase().replace(/\.$/u, "");
    const platform = CONTEXTUAL_SEARCH_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`));
    const catalog = isFmhyHost(host);
    if (catalog && (reviewedMovie.test(decoded) || restrictedRating.test(decoded)))
        return true;
    const discovery = catalog || mediaDiscovery || MEDIA_DISCOVERY_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`))
        || MEDIA_DISCOVERY_NAMES.test(decoded);
    if (discovery && (CONTEXTUAL_SEARCH_MARKERS.test(normalized) || MEDIA_DISCOVERY_MARKERS.test(normalized)))
        return true;
    if ((host === "itch.io" || host.endsWith(".itch.io"))
        && /(?:^|[/#])tag-adult(?:$|[/?.#])/iu.test(decoded))
        return true;
    // Bare x/xx are unsafe Reddit discovery queries, but not general keywords:
    // preserve Xbox, SpaceX, X-Men, ordinary post URLs, and in-progress typing.
    const reddit = host === "reddit.com" || host.endsWith(".reddit.com");
    if (reddit && ((includeRedditShorthand && /^\s*x{1,2}\s*$/iu.test(decoded))
        || /(?:^|[^\p{L}\p{N}])(?:(?:adult|unreviewed)[\s_-]+videos?|x{1,2}[\s_-]+(?:videos?|photos?|pics?))(?:$|[^\p{L}\p{N}])/iu.test(decoded)))
        return true;
    return (platform || CONTEXTUAL_SEARCH_NAMES.test(decoded)) && CONTEXTUAL_SEARCH_MARKERS.test(normalized);
}
function matchContextualExplicitSearchUrl(value) {
    if (searchQueries(value).some(({ query, hostname }) => containsContextualExplicitSearch(query, hostname, true, isMediaDiscoverySearchUrl(value))))
        return true;
    try {
        const url = new URL(String(value || ""));
        return ["http:", "https:"].includes(url.protocol)
            && (blockedCatalogUrl(url) || [url.pathname, url.hash.split("?", 1)[0]].some(path => containsMultilingualExplicitText(contextualSearchDecode(path))));
    }
    catch {
        return false;
    }
}
// XXX occurs in document IDs, tracking values and Roman numerals. It is only
// an explicit URL signal in actual search text, never an arbitrary URL substring.
function containsExplicitXxxSearchText(query) {
    return /(?:^|[^\p{L}\p{N}])x{3,}(?:$|[^\p{L}\p{N}]|videos?\b|vids?\b|photos?\b|pics?\b|porn\b)/iu.test(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}
function matchExplicitXxxSearchUrl(value) {
    return searchQueries(value).some(({ query }) => containsExplicitXxxSearchText(query));
}



// SafeSearch being enabled is universal in Vigil. Only a notice about results
// actually removed for this query supplies additional classification evidence.
function isSafeSearchLimitedNotice(value) {
    const text = value.normalize("NFKC").replace(/\s+/gu, " ").trim();
    if (text.length > 600)
        return false;
    // Evidence must be an affirmative result notice, not a substring inside
    // "No results ...", an if-clause, or a help article quoting the notice.
    const notice = text.match(/^(?:(?:(?:explicit|some|search) )?results (?:have been |were |are )?(?:filtered|limited|removed|hidden|blurred) (?:with|by|due to) safe\s?search|safe\s?search (?:has |have )?(?:filtered|limited|removed|hidden|blurred) (?:some |explicit |search )?results)\b/iu);
    if (!notice)
        return false;
    // Google's notices can include their normal explanation/settings links.
    // Other trailing prose can instead describe, negate, or quote this wording.
    const tail = text.slice(notice[0].length).replace(/^[\s.!:;\u2013\u2014-]+/u, "");
    return !tail || /^(?:learn more|(?:change|manage|view|open) (?:your )?(?:safe\s?search )?settings)\b/iu.test(tail);
}
// Google's locked-state banner is not a claim that results were filtered.
// Keep it separate from limited-result evidence; it only activates the
// file-sharing destination rule on the current Google results page.
function isSafeSearchLockedNotice(value) {
    const text = value.normalize("NFKC").replace(/\s+/gu, " ").trim();
    if (text.length > 300)
        return false;
    return /^safe\s?search is locked to filter by (?:safety settings applied to this browser|your network, browser,? or device)\.?\s*(?:learn more\.?\s*)?$/iu.test(text);
}
// These already-ambiguous media, exposure and search markers do not become
// standalone bans. A real limited-results notice supplies the missing context.
const SAFE_SEARCH_CONTRIBUTORS = /^(?:photos?|pics?|pictures?|images?|videos?|vids?|movies?|films?|clips?|gifs?|wallpapers?|footage|streams?|livestreams?|webcams?|documentar(?:y|ies)|compilations?|animations?|illustrations?|comics?|manga|audios?|albums?|galler(?:y|ies)|collections?|links?|downloads?|folders?|files?|packs?|mirrors?|adults?|mature|steamy|spicy|uncensored|unfiltered|uncut|nud|nuds|nude|nudes|nued|nudity|naked|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|frontal|erotic|erotica|lewd|horny|sensual|seductive|sexualized|sexualised|raunchy|salacious|lustful|lascivious|risque|risqué|sultry|racy|titillating|arousing|aroused|fetish|fetishes|kinky|kink|bdsm|bondage|sex|sexual|sexually|sexy|hot|explicit|sensitive|intimate|revealing|suggestive|provocative|teasing|tease|thirst|thirsttraps?|nsfl|leak|leaks|leaked|leakd|lek|leks|creampies?|blowjobs?|handjobs?|cumshots?|bukkake|gangbangs?|threesomes?|orgies|orgy|masturbation|masturbating|fucking|penetration|anal|oral|doggystyle|pegging|squirting|sexting|boobs?|boobies|tits?|titties|breasts?|nipples?|butts?|buttocks|asses|ass|booty|cleavage|crotch|genitals?|vulvas?|vaginas?|penis|penises|dicks?|cocks?|pussy|pussies|feet|soles|thighs?|girls?|women|woman|ladies|lady|females?|boys?|men|man|males?|guys?|babes?|models?|celebrity|celebrities|celebs?|actress|actresses|actors?|girlfriends?|boyfriends?|wives|wife|husbands?|couples?|milfs?|dilfs?|waifus?|stepmoms?|stepmothers?|stepsisters?|stepbrothers?|stepdaughters?|amateurs?|cosplayers?|cosplay|furry|furries|doujinshi|lingerie|underwear|bikinis?|swimsuits?|stockings|pantyhose|upskirt|downblouse|x+|18|18g|r18g?|unreviewed|成人|成人向|成人向け|mega|gofile|pixl|cyberdrop|bunkr)$/u;
const SAFE_SEARCH_ORDINARY_CONTEXT = /\b(?:news|biograph(?:y|ies)|interviews?|journalism|research|education|educational|medical|medicine|anatomy|health|history|historical|science|museum|art|drawing|painting|sculpture|makeup|lipstick|recipes?|cooking|baking|chicken|peppers?|software|source code|documentation|security|tutorials?)\b/u;
function safeSearchWords(value) {
    const text = decodeSearchQueryValue(String(value || ""));
    return text.normalize("NFKC").replace(/[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]|\p{Variation_Selector}/gu, "").toLowerCase()
        .replace(/\bcream[\s_\p{Pd}]+pies?\b/gu, "creampie").match(/[\p{L}\p{N}]+/gu) || [];
}
function hasSafeSearchContributor(value) {
    return safeSearchWords(value).some(word => SAFE_SEARCH_CONTRIBUTORS.test(normalizeExplicitVocabulary(word)))
        || hasSharedFileSearchResultText(value);
}
function hasOrdinarySafeSearchContext(value) {
    return SAFE_SEARCH_ORDINARY_CONTEXT.test(safeSearchWords(value).map(word => normalizeExplicitVocabulary(word)).join(" "));
}
// Cache exact subjects rather than carrying an unsafe flag to an unrelated
// search. Strip only media/navigation qualifiers, never part of a person's name.
function safeSearchSubject(value) {
    if (hasOrdinarySafeSearchContext(value))
        return "";
    const withoutSites = value.replace(/\bsite:\S+/giu, "")
        .replace(SHARED_FILE_SEARCH_URL_TEXT, candidate => sharedFileSearchTextDestination(candidate) ? " " : candidate)
        .replace(SHARED_FILE_SEARCH_NAMES_FOR_SUBJECT, " ");
    const words = safeSearchWords(withoutSites).filter(word => !SAFE_SEARCH_CONTRIBUTORS.test(normalizeExplicitVocabulary(word))
        && !/^(?:a|an|the|and|of|for|in|on|with|free|full|hd|official|nz|io|com|it)$/u.test(word));
    return words.length >= 1 && words.length <= 6 && words.join(" ").length >= 4 ? words.join(" ") : "";
}
function matchesSafeSearchSubject(value, subject) {
    const text = ` ${safeSearchWords(value).join(" ")} `;
    return Boolean(subject && text.includes(` ${subject} `));
}
function sharedFileDestination(value, baseUrl) {
    let url;
    try {
        url = new URL(value, baseUrl);
    }
    catch {
        return null;
    }
    if (!["https:", "http:"].includes(url.protocol))
        return null;
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    const onHost = (domain) => host === domain || host.endsWith(`.${domain}`);
    if ((onHost("mega.nz") || onHost("mega.io")) && /^\/(?:folder|file)\//u.test(url.pathname))
        return url.href;
    if (onHost("gofile.io") && /^\/d\//u.test(url.pathname))
        return url.href;
    if (onHost("gofile.today") && /^\/l\/d\//u.test(url.pathname))
        return url.href;
    if ((onHost("link-center.net") || onHost("direct-link.net")) && /^\/\d+\/[^/]/u.test(url.pathname))
        return url.href;
    if (onHost("drive.google.com") && /^\/(?:file\/d|drive\/folders)\//u.test(url.pathname))
        return url.href;
    if (onHost("dropbox.com") && /^\/(?:s|sh|scl)\//u.test(url.pathname))
        return url.href;
    if (SHARED_ALBUM_DOMAINS.some(onHost)
        && /^\/(?:a|album|f|v)\//u.test(url.pathname))
        return url.href;
    if (["t.me", "telegram.me", "telegram.dog"].includes(host) && /^\/[^/]/u.test(url.pathname))
        return url.href;
    return null;
}
// Search results often expose only a service homepage, paste/index page, or
// shortened citation. This category is used only with a verified SafeSearch
// notice on the current results page; it is not a whole-site/content ban and
// must not count homepages as shared files in reader link collections.
const SHARED_ALBUM_DOMAINS = ["pixl.li", "cyberdrop.me", "cyberdrop.to", "bunkr.is", "bunkr.si", "bunkr.ru", "bunkr.cr", "erome.com"];
// Verified service sources and migration evidence:
// research/2026-11-07-shared-file-search-services.md
const SHARED_FILE_SEARCH_DOMAINS = [
    "mega.nz", "mega.io", "gofile.io", "gofile.today", "drive.google.com", "dropbox.com",
    "mediafire.com", "4shared.com", "link-center.net", "direct-link.net",
    ...SHARED_ALBUM_DOMAINS, "bunkr-albums.io", "balbums.st",
    "pixeldrain.com", "catbox.moe", "send.now", "swisstransfer.com", "filebin.net",
    "sendvid.com", "imgbox.com", "streamable.com", "wetransfer.com", "we.tl",
    "onedrive.live.com", "1drv.ms", "pcloud.com",
    "justpaste.it", "pastebin.com", "paste.ee", "rentry.co", "rentry.org", "telegra.ph"
];
// Distinctive service names only. Generic words such as "drive", "send now",
// "streamable", "box", "mega" and "litterbox" need a known domain/name phrase.
const SHARED_FILE_SEARCH_NAMES = /(?:^|[^\p{L}\p{N}_./@-])(?:gofile|mediafire|4shared|dropbox|pixeldrain|catbox|cyberdrop|bunkr(?:[\s_-]+albums)?|balbums|sendvid|imgbox|wetransfer|swisstransfer|filebin|onedrive|pcloud|rentry|pastebin|justpaste|google[\s_-]+drive)(?=$|[^\p{L}\p{N}_./@-])/iu;
const SHARED_FILE_SEARCH_NAMES_FOR_SUBJECT = new RegExp(SHARED_FILE_SEARCH_NAMES.source, "giu");
const SHARED_FILE_SEARCH_URL_TEXT = /\b(?:https?:\/\/)?(?:[a-z0-9-]+\.)+[a-z0-9-]+(?::\d+)?(?:[/?#@][^\s<>"']*)?/giu;
// Declared sharing/index surfaces cover a new provider before it is named in
// the inventory. Ordinary words like "file" or "download" alone do not.
const SHARED_FILE_SEARCH_CATEGORY = /(?:^|[^\p{L}\p{N}])(?:file[\s_-]+(?:shar(?:e|ing)|host(?:ing)?|index(?:es)?)|(?:shared|public)[\s_-]+(?:files|folders|albums)|(?:download|folder|album|mirror)[\s_-]+links)(?=$|[^\p{L}\p{N}])/iu;
function sharedFileSearchTextDestination(candidate) {
    return isSharedFileSearchDestination(/^https?:\/\//iu.test(candidate) ? candidate : `https://${candidate}`);
}
function isSharedFileSearchDestination(value, baseUrl) {
    let url;
    try {
        url = new URL(value, baseUrl);
    }
    catch {
        return false;
    }
    if (!["https:", "http:"].includes(url.protocol))
        return false;
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    return SHARED_FILE_SEARCH_DOMAINS.some(domain => host === domain || host.endsWith(`.${domain}`))
        || Boolean(sharedFileDestination(url.href));
}
function hasSharedFileSearchResultText(value) {
    const text = value.normalize("NFKC").replace(/\p{Cf}/gu, "");
    // Parse the entire hostname so gofile.io.example.org cannot match gofile.io.
    for (const candidate of text.match(SHARED_FILE_SEARCH_URL_TEXT) || []) {
        if (sharedFileSearchTextDestination(candidate))
            return true;
    }
    return SHARED_FILE_SEARCH_NAMES.test(text) || SHARED_FILE_SEARCH_CATEGORY.test(text);
}
function isAdultMediaDestination(value) {
    try {
        const url = new URL(value);
        const host = url.hostname.toLowerCase().replace(/\.$/u, "");
        return ["http:", "https:"].includes(url.protocol)
            && (host === "erome.com" || host.endsWith(".erome.com")) && /^\/a\//u.test(url.pathname);
    }
    catch {
        return false;
    }
}
function isExplicitLinkCollection(destinations, safeSearchEvidence) {
    const files = [...new Set(destinations.map(value => sharedFileDestination(value)).filter((value) => Boolean(value)))];
    // Neither cloud storage nor link density alone establishes adult content.
    return files.length >= 2 && (safeSearchEvidence || files.some(isAdultMediaDestination));
}

function browserPermanentBlockedDomains() { return ["0xdd.org.ru","1001.coolest.zone","18comic.vip","1clickvpn.com","1clickvpn.net","3hentai.net","3wo25f-amphtml.saporinostri.ch","4chan.org","4channel.org","4everproxy.com","7chan.org","8chan.moe","8kun.top","8muses.com","9gag.com","9hentai.so","abyss.net","adultfriendfinder.com","adultswim.fan","aggregatet.org","agora.energieincomune.com","akuma.moe","alexandrite.app","alien.top","allporncomic.com","allunblocked.com","alohabrowser.com","alquimidia.cc","altgag.net","altmedia.house","anarchist.nexus","ani.social","animaignota.com","anonsearch.win","anontokviewer.com","anonymizer.com","anonymizer.net","anonymizer.org","anonymouse.co","anonymouse.com","anonymouse.info","anonymouse.net","anonymouse.org","api-dev.rabotaem.app","api.rabotaem.app","app.fedia.io","app.ninekon.com","archive.org","artemis.camp","artmajeur.com","artpal.com","artstation.com","ascy.mooo.com","ask.com","asmhentai.com","atsu.moe","aussie.zone","auth.seddens.net","awful.systems","badatbeing.social","baguette.pub","baidu.com","balbums.st","baramangaonline.com","baraza.africa","baresearch.org","bato.to","bb.50d4.com","bbs.9tail.net","beeg.com","beehaw.org","belfry.rip","belgae.social","beta.discuss.online","betatarte.nuage-libre.fr","betternet.co","bin.ferment.site","bin.pivox.net","bin.pol.social","bin.thekittysays.icu","blewpass.com","blockaway.com","blockaway.net","blockaway.site","blockchained.world","blog.matrix.co.ua","board.tankie.club","bodli.mven.nl","bolha.forum","bookwalker.jp","bookwormstory.social","bookwyr.me","brazzers.com","breakfast.haus","browsec.com","browser.lol","browserbase.com","browserless.io","browserling.com","browserstack.com","bunkr-albums.io","cafe.coffee-break.cc","cafe.everythingbagel.me","caitlin.top","cake.kobel.fyi","cam4.com","campfyre.nickwebster.dev","cd32bre.spicytgirlszone.com","cesto.garden","chachara.club","champserver.net","chaturbate.com","cie.mortebrume.eu","cin.guru","civilloquy.com","climax.is","comicland.org","comicle-manga-manhwa-comics.soft112.com","comicle.com","comicporn.xxx","comicsarmy.com","comix.to","comizy.io","communick.news","communities.win","community.yshi.org","coolmic.me","corndog.social","crazypeople.online","croxy.com","croxy.network","croxy.org","croxyproxy.co","croxyproxy.com","croxyproxy.net","croxyproxy.online","croxyproxy.org","crust.piefed.nullspace.lol","crust.piefed.social","crustaceanson.theshelf.top","cubari.moe","cyberghostvpn.com","dabin.thekittysays.icu","das-eck.haus","dasneuland.de","dataharvest.social","daycomics.com","dev-kbin.korako.me","dev.lemmy.world","dev.piefed.social","devblogs.io","devel.silesia.social","deviantart.com","dhbit.ca","diggita.com","discover.deltanauten.de","discuit.net","discuit.org","discuss.aethelgard.space","discuss.amicia.net","discuss.familie-will.at","discuss.jacen.moe","discuss.mschae23.de","discuss.online","discuss.tchncs.de","discuss.voidcentury.net","discussions.app","dlsite.com","dmv.pub","dogpile.com","dontfilter.us","doujin.io","doujin.li","doujin.sexy","doujins.com","doujiva.com","doujum.com","downonthestreet.eu","dscvr.one","dullsters.net","dxweb003.xyz","e-hentai.org","e621.net","eahentai.com","ebookrenta.com","ecosia.org","ekoru.org","emanga.com","endchan.net","enterprise.lemmy.ml","ero.ani.social","erovault.xyz","esc.ozar.dev","etsi.me","europe.pub","eventfrontier.com","everythingmoe.com","eviltoast.org","expats.zone","expressvpn.com","expressvpn.info","expressvpn.net","expressvpn.works","expressvpn.xyz","f95zone.to","failsearx.culturanerd.it","fakku.net","fanaticus.social","fanfox.net","fansly.com","fasheng.ing","fastusaproxy.com","faux.moe","fawk.net","fawq.net","fayek.info","fed.dyne.org","fed.nullterra.org","feddit.bg","feddit.cl","feddit.com","feddit.dk","feddit.fr","feddit.in","feddit.it","feddit.mauve.haus","feddit.nl","feddit.nu","feddit.online","feddit.org","feddit.uk","feddit.xyz","fedi.fsfans.club","fedi.livi.fans","fedi.mildseason.xyz","fedi.ohpossum.ooo","fedi.shadowtoot.world","fedi.ur-mom.gay","fedi196.gay","fedia.io","fedii.me","fedinews.net","fedinsfw.app","fedit.pl","feditown.com","feeds.jrruethe.info","fek.xyz","fenmou.cyou","ferment.site","fhentai.net","filterbypass.com","filterbypass.me","filterbypass.xyz","find.xenorio.xyz","fjdk.uk","flaru.com","fledd-it-u4966.vm.elestio.app","fledd.it","foro.energieincomune.com","foros.fediverso.gal","forum.ayom.media","forum.fail","forum.guncadindex.com","forum.sf-informatique.fr","forum.storstad.net","forums.rereading.space","forums.utsukta.org","fosscad.io","fpo.xxx","fr3diver.se","freebrowser.org","freeopenvpn.org","freeproxy.world","freeproxypro.com","freespoke.com","freevideoproxy.com","fstab.sh","funnyjunk.com","furaffinity.net","fusionpatrol.social","futurology.today","g00n.cloud","gearhead.town","geekroom.tech","gehirneimer.de","gensura.net","geostationary.orbiting.observer","gibiru.com","giesing.dev","gioia.news","globalcomix.com","go.ontomy.tv","go2offer-1.com","gointerstellar.app","goodsearch.com","gotoonion.site","gregtech.eu","grep.vim.wtf","group.lt","groups.ymirc.com","gruble.de","hackertalks.com","hamfed.asia","hanidoll.com","hanime.tv","hardpass.lol","hardware.watch","hdoujin.org","hdporncomics.com","healthy.community","hell.cloud","helpos.ca","hentai.name","hentai2.net","hentai20.io","hentai2read.com","hentai4manga.com","hentaiclap.com","hentaicomicsfree.com","hentaidb.xyz","hentaienvy.com","hentaiera.com","hentaifc.com","hentaiforce.net","hentaifox.com","hentaihand.com","hentaihere.com","hentaihug.com","hentaikisu.com","hentailand.fun","hentailoop.com","hentainexus.com","hentaipaw.com","hentairead.com","hentaivox.com","hentaizap.com","hentalk.pw","hentara.com","herbicide.fallcounty.omg.lol","hexbear.net","hi-fi.community","hide-me.org","hide.me","hidefromyou.com","hideip.co","hidester.com","hidethisip.net","hikki.team","hilariouschaos.com","hiperdex.com","hitomi.la","hive.blog","hoihoi.superboi.eu.org","hola-vpn.com","hola.org","holabrowser.com","hole-house.com","honeytoon.com","host.eldritch.gift","hot.com","hotaudiofiction.social","hotcomics.me","hotgifs.ai","hotspotshield.com","hoxx.com","hub.chroniccly.online","hub.everythingbagel.me","humansare.social","huniepop.com","hyper2.wandzeitung.xyz","hyperbeam.com","iamaghast.com","images.search.yahoo.com","imginn.app","imginn.com","imhentai.xxx","incremental.social","indiehackers.space","info.prou.be","infosec.pub","inkbunny.net","inkr.com","innernet.link","intra.messappar.at","inv.nadeko.net","inv.zoomerville.com","invidious.f5.si","invidious.nerdvpn.de","invidious.tiekoetter.com","ipvanish.com","irodoricomics.com","irontechdoll.com","isawthat.fyi","isci.si","ivacy.com","ixquick.com","j4vcdedmiokf56h3ho4t62mlku.srv.us","japc5c70.50d4.com","jerkmate.com","jlai.lu","jlailu.social","jolly-piefed.jomandoa.net","jxdoll.com","jydoll.cn","k.fe.derate.me","k.socialyeti.club","kagi.com","kakamanga.com","kakera.kintsugi.moe","kantan.cat","karab.in","kayb.ee","kbears.social","kbin-76get-u5373.vm.elestio.app","kbin-l8yug-u4966.vm.elestio.app","kbin-link-u353.vm.elestio.app","kbin-test.ftdl.pl","kbin-u3.vm.elestio.app","kbin-u353.vm.elestio.app","kbin.allthingstech.social","kbin.asdfzdfj.xyz","kbin.bitgoblin.tech","kbin.borlax.com","kbin.burggit.moe","kbin.buzz","kbin.cafe","kbin.chat","kbin.cloud","kbin.cocopoops.com","kbin.ct8.pl","kbin.dentora.social","kbin.dk","kbin.donar.dev","kbin.earth","kbin.ectolab.net","kbin.fbievan.live","kbin.fedi.cr","kbin.fediverse.observer","kbin.flauschke.de","kbin.holmosapien.com","kbin.insertapp.net","kbin.juhlin.network","kbin.lgbt","kbin.life","kbin.lol","kbin.maciej.cloud","kbin.mararead.com","kbin.melroy.org","kbin.nerfed.net","kbin.nimmog.uk","kbin.pcft.eu","kbin.pieho.me","kbin.pithyphrase.net","kbin.pjim.me","kbin.place","kbin.possum.city","kbin.primitivebits.social","kbin.pro","kbin.projectsegfau.lt","kbin.ripo.st","kbin.run","kbin.sandros.hu","kbin.sh","kbin.social","kbin.spritesserver.nl","kbin.tenkuu.social","kbin.thicknahalf.com","kbin.tofuwabo.hu","kbin.world","kbin.zerstoererbande.de","kbindev.lerman-development.com","kglitch.social","kilioa.org","kingofshojo.com","kinklets.com","kitpipe.com","kitsumanga.com","kitty.ly","komiflo.com","kopitalk.net","kopnij.in","kproxy.com","krabb.org","kumadoll.com","kurahentai.com","kuramanga.com","kutsuya.dev","l.7rg1nt.moe","l.cypherworld.net","l.dongxi.ca","l.mathers.fr","l.mchome.net","l.roofo.cc","l.sw0.com","l.tta.wtf","l.wyatt.world","lab2.kbin.pub","lab3.kbin.pub","lalatoon.com","lambdatest.com","lantern.io","lazysoci.al","leaf.dance","lef.li","lem.afiz.org","lem.cochrun.xyz","lem.free.as","lem.permisuan.com","lem.ph3j.com","lem.radiantfig.fyi","lem.serkozh.me","lem.taconuke.club","lem.trashbrain.org","lemdro.id","leminal.space","lemm.ee","lemming.megumin.org","lemmings.world","lemmit.online","lemmus.org","lemmy-api.ten4ward.social","lemmy.0upti.me","lemmy.0xloc.org","lemmy.100010101.xyz","lemmy.1095.me","lemmy.14042003.xyz","lemmy.4d2.org","lemmy.8bitar.io","lemmy.8th.world","lemmy.963.pm","lemmy.activitypub.academy","lemmy.ahall.se","lemmy.ahhh251.xyz","lemmy.almostadatacenter.social","lemmy.amxl.com","lemmy.ananace.dev","lemmy.anhanga.com.br","lemmy.ansico.dk","lemmy.asc6.org","lemmy.asudox.dev","lemmy.b0tt0m.xyz","lemmy.balamb.fr","lemmy.beagle.quest","lemmy.belegost.net","lemmy.berinkton.de","lemmy.beru.co","lemmy.bestiver.se","lemmy.billiam.net","lemmy.blackeco.com","lemmy.blahaj.zone","lemmy.bleh.au","lemmy.blehiscool.com","lemmy.blueberryicetea.com","lemmy.bmck.au","lemmy.bosio.info","lemmy.brief.guru","lemmy.browntown.dev","lemmy.ca","lemmy.cafe","lemmy.caliban.io","lemmy.canthonyscott.io","lemmy.carl.id","lemmy.cat","lemmy.ch3n2k.com","lemmy.charles.wiki","lemmy.chillypenguin.net","lemmy.circenn.win","lemmy.civl.cc","lemmy.conorab.com","lemmy.coupou.fr","lemmy.cringecollective.io","lemmy.criticalbasics.xyz","lemmy.cryonex.net","lemmy.ctrlq.dev","lemmy.curiana.net","lemmy.cyberia9.org","lemmy.darkc0de.one","lemmy.darvit.nl","lemmy.datenverkehr.org","lemmy.dbzer0.com","lemmy.deadca.de","lemmy.decronym.xyz","lemmy.deedium.nl","lemmy.digitalcharon.in","lemmy.dorfrollenspiel.de","lemmy.dougiepeart.co.uk","lemmy.draktis.com","lemmy.drath.ru","lemmy.dryja.dev","lemmy.duckpond.social","lemmy.durstig.online","lemmy.eco.br","lemmy.eirides.net","lemmy.eknz.org","lemmy.electricmonk.io","lemmy.encryptionin.space","lemmy.enticedwanderer.com","lemmy.entroversal.com","lemmy.eus","lemmy.evangineer.net","lemmy.fait.ch","lemmy.federate.cc","lemmy.federate.lol","lemmy.fedi.ovh","lemmy.fedi.zutto.fi","lemmy.fediverse.jp","lemmy.fediverse.observer","lemmy.flicke.red","lemmy.fmmd.me","lemmy.freakaria.com","lemmy.freewilltiger.page","lemmy.fromshado.ws","lemmy.frozeninferno.xyz","lemmy.funami.tech","lemmy.glasgow.social","lemmy.glue.io","lemmy.grey.fail","lemmy.grey.ooo","lemmy.grys.it","lemmy.halfbro.xyz","lemmy.halis.io","lemmy.halstead.host","lemmy.hameteman.com","lemmy.hangdaan.com","lemmy.hogru.ch","lemmy.homenook.xyz","lemmy.horwood.cloud","lemmy.igl.ooo","lemmy.ill13.com","lemmy.imagisphe.re","lemmy.inbutts.lol","lemmy.jacaranda.club","lemmy.jann.dev","lemmy.jaypg.pw","lemmy.jelliefrontier.net","lemmy.johnnei.org","lemmy.k2pk.com","lemmy.keimai.space","lemmy.keniir.wtf","lemmy.kfed.org","lemmy.killtime.online","lemmy.kixago.com","lemmy.kmoneyserver.com","lemmy.kya.moe","lemmy.kzkr.xyz","lemmy.labfox.fr","lemmy.lakes.house","lemmy.lama-corp.space","lemmy.librarysocialism.social","lemmy.linden.social","lemmy.linuxuserspace.show","lemmy.lqx.net","lemmy.lt","lemmy.lu","lemmy.lundgrensjostrom.com","lemmy.lynas.ca","lemmy.mair.io","lemmy.maquis196.io","lemmy.mariusdavid.fr","lemmy.masto.community","lemmy.mats.ooo","lemmy.mayer.rocks","lemmy.mbl.social","lemmy.mebitek.com","lemmy.meissners.me","lemmy.michaelsasser.org","lemmy.minecloud.ro","lemmy.minigubben.se","lemmy.mio19.uk","lemmy.mistyreverie.org","lemmy.ml","lemmy.mods4ever.com","lemmy.monster","lemmy.moocloud.party","lemmy.moonling.nl","lemmy.mpgs.cc","lemmy.mrm.one","lemmy.mrpostman.ch","lemmy.muffalings.com","lemmy.my-box.dev","lemmy.myserv.one","lemmy.nanatay.net","lemmy.natsukashii.io","lemmy.neko-in.space","lemmy.neondystopia.world","lemmy.net.au","lemmy.nexus","lemmy.nikore.net","lemmy.nocturnal.garden","lemmy.nope.ly","lemmy.norbipeti.eu","lemmy.nothavingthis.co.uk","lemmy.nrdblg.de","lemmy.nube-gran.de","lemmy.nx.dedyn.io","lemmy.nz","lemmy.okla.social","lemmy.okr765.com","lemmy.one","lemmy.onlylans.io","lemmy.openvuture.com","lemmy.organic-server.org","lemmy.ourheroandy.club","lemmy.oursocial.club","lemmy.patton.id.au","lemmy.paulstevens.org","lemmy.photon-grove.net","lemmy.piepjes.net","lemmy.pierre-couy.fr","lemmy.pixelpassport.studio","lemmy.pleasestopfaxing.social","lemmy.pootis.network","lemmy.poudlar.do","lemmy.pt","lemmy.quadlaser.org","lemmy.radio","lemmy.randomsonicnet.org","lemmy.reepay.org","lemmy.rhys.sh","lemmy.rimfaxe.net","lemmy.rochegmr.com","lemmy.run","lemmy.runesmite.com","lemmy.sador.me","lemmy.scam-mail.me","lemmy.science.social","lemmy.sdf.org","lemmy.secnd.me","lemmy.securitycafe.ca","lemmy.self-hosted.site","lemmy.selina.diy","lemmy.services.coupou.fr","lemmy.sgfault.com","lemmy.shiny-task.com","lemmy.shir.one","lemmy.shutes.org","lemmy.sietch.online","lemmy.skoops.social","lemmy.skyjake.fi","lemmy.ssba.com","lemmy.staphup.nl","lemmy.starlightkel.xyz","lemmy.stefanoprenna.com","lemmy.sterquilin.us","lemmy.stinky.rip","lemmy.t-rg.ws","lemmy.tauata.com","lemmy.techtailors.net","lemmy.teqqy.de","lemmy.tespia.org","lemmy.teuto.icu","lemmy.tgxn.net","lemmy.theknopps.com","lemmy.thewooskeys.com","lemmy.tjadin.com","lemmy.tobyvin.dev","lemmy.today","lemmy.transrights.fyi","lemmy.trippy.pizza","lemmy.tserts.com","lemmy.ubergeek77.chat","lemmy.uhhoh.com","lemmy.umany222.net","lemmy.umucat.day","lemmy.uninsane.org","lemmy.unryzer.eu","lemmy.ur.mk","lemmy.usuck.fyi","lemmy.vg","lemmy.vigenere.nl","lemmy.wald.icu","lemmy.walker.cafe","lemmy.waynetec.us","lemmy.world","lemmy.wtf","lemmy.xeviousx.eu","lemmy.xoynq.com","lemmy.xurxia.net","lemmy.zarioth.com","lemmy.zimage.com","lemmy.zip","lemmy.zmartin.me","lemmy.zwanenburg.info","lemmychan.org","lemmygrad.ml","lemmyland.com","lemmynal.space","lemmynsfw.com","lemmyverse.net","lemy.lol","lemy.nl","level-up.zone","lewdmanhwa.com","lezhin.com","lezhinus.com","lezhinx.com","libertatia.org","libresearch.space","libretechni.ca","lightbrd.com","likemanga.ink","limitlessproxy.com","line-webtoon.soft112.com","link.fossdle.org","linkage.ds8.zone","links.gayfr.online","links.openriver.net","links.sudonym.net","linux-gaming.org","linux.community","linz.city","literature.cafe","lm.boing.icu","lm.inu.is","lm.korako.me","lm.mlfh.org","lm.preferlinux.de","lm.tros.org","lmm.azrak.io","lmy.cruzgott.com","lmy.ndu.wtf","lmy.sagf.io","lmy.txne.org","localghost.org","lonestarpiefed.duckdns.org","longley.ws","lowtech.li","ly.eok.me","m-hentai.net","m.a9press.com","madaradex.org","made-in-china.com","making.awful.systems","mamorumanhwa.com","mander.xyz","manga-doom.com","manga-hen.com","manga.guru","manga18.art","manga18.club","manga18.me","manga18fx.com","manga4life.com","mangaball.com","mangabats.com","mangabuddy.com","mangabuddy1.co.uk","mangadex.org","mangadistrict.com","mangadna.com","mangafire.to","mangaforfree.com","mangaforfree.net","mangafox.me","mangafreak.me","mangafreak.net","mangagg.com","mangago.me","mangago.zone","mangahaven.net","mangahere.cc","mangahere.com","mangahub.io","mangakakalot.gg","mangakakalots.co.uk","mangakatana.com","mangalotus.com","mangamaniacs.org","mangameow.com","manganato.gg","mangaowl.io","mangapark.cc","mangapark.one","mangapark.tv","mangaplaza.com","mangaread.org","mangasee123.com","mangasushi.org","mangatx.cc","mangavyvy.com","mangaxl.com","mangazin.org","manghaha.com","manhuabuddy.com","manhuaplus.top","manhwa18.cc","manhwa18.com","manhwa18.net","manhwa18archive.com","manhwabuddy.com","manhwaclub.net","manhwaden.com","manhwaepisodes.com","manhwahentai.me","manhwaland.tv","manhwara.com","manhwaraw.com","manhwaread.com","manhwaread.org","manhwasusu.com","manhwato.com","manta-unlimited-trending-webtoons.soft112.com","manta.net","maple.social","marginalia-search.com","mastodon.social","matchpoint.zone","mbin-test1.bentigorlich.ddns.net","mbin-test2.bentigorlich.ddns.net","mbin.50d4.com","mbin.cocopoops.com","mbin.fediverse.observer","mbin.grits.dev","mbin.hotserver.meme","mbin.ja91.uk","mbin.kyanos.one","mbin.launay.org","mbin.level5.dev","mbin.linuxnation.social","mbin.lovetux.net","mbin.ness.systems","mbin.pccl.me","mbin.pl","mbin.potato-guy.space","mbin.storthav.com","mbin.twink.men","mbin.xi.ht","mbin.xnor.me","mbin.zerojay.com","megaproxy.com","megaproxy.org","mehide.org","meowing.twink.men","mer.thekittysays.icu","metacritics.zone","metager.de","metager.org","mgread.io","midwest.social","mimiclem.me","mlemapp.org","mlmym.org","moist.catsweat.com","mojeek.com","monero.town","moonwater.space","moplemmy.fyi","morbier.foo","mouse.chitanda.moe","mrblue.com","mtgzone.com","mujico.org","mullvad.net","multiverse.soulism.net","multporn.net","mungapple.org","myreadingmanga.info","nadajnik.org","naisho.moe","natur.23.nu","nba.space","nelomanga.net","nerdbin.social","netheads.online","newgrounds.com","news.abolish.capital","news.erebion.eu","news.girolab.foo","news.heathenlab.net","news.idlestate.org","nexus.quollkey.org","nfl.community","nhentai.io","nhentai.net","nhentai.to","nhentai.website","nhentai.xxx","nirvana.direct","nitt.tr","nitter.catsarch.com","nitter.kareem.one","nitter.miningtcup.me","nitter.net","nitter.poast.org","nitter.privacyredirect.com","nitter.space","nitter.tiekoetter.com","niyaniya.moe","no.faux.moe","no.lastname.nz","nodesphere.site","nolani.academy","nord.pub","nord.red","nordvpn.com","nordvpn.net","notabug.io","notizie.bida.im","nsfw.piefed.social","nt.vern.cc","nthlink.com","nud3.me","nuku.trabun.org","nullterra.org","nyaa.social","nyrascans.com","oceanhero.today","ocho.zone","odin.lanofthedead.xyz","ohpossum.ooo","old-search.marginalia.nu","olio.cafe","omegascans.org","on200.com","onion.cab","onion.city","onion.link","onion.run","onion.sh","onion.to","onion.ws","onionbrowser.com","onisaga.com","onlinevpn.app","onlyfans.com","onworks.net","open-source.social","openmic.social","opera.com","opnxng.com","orbot.app","orcas.enjoying.yachts","p.hobo.social","palaver.p3x.de","paulgo.io","pavlova-test-u72979.vm.elestio.app","pawb.social","peachpie.theatl.social","peakd.com","peektok.net","pf.a3a2.uk","pf.imontheweb.net","pf.kluge.cafe","pf.korako.me","pf.kzzzl.xyz","pf.z.org","philosophy.cafe","picuki.dev","picuki.net","picuki.site","picuki.tv","pie.andmc.ca","pie.assemblyofgod.online","pie.bumbum.lol","pie.dasneuland.de","pie.eyeofthestorm.place","pie.gravitywell.xyz","pie.jarofmilk.cloud","pie.kobel.fyi","pie.nullbrain.nexus","pie.ohpossum.ooo","pie.packetloss.gg","pie.zerojay.com","pie.zrq.io","piefed-test.bentigorlich.ddns.net","piefed.0x0c.link","piefed.161.is","piefed.alphapuggle.dev","piefed.asty.org","piefed.au","piefed.aurionblack.com","piefed.belgae.social","piefed.blahaj.zone","piefed.budsocial.club","piefed.ca","piefed.chrisco.me","piefed.co.za","piefed.crash.cx","piefed.crispycone.social","piefed.death916.xyz","piefed.diffrint.org","piefed.dk","piefed.doomprepper.com","piefed.ee","piefed.encr.my","piefed.erick.sh","piefed.eurocomsocial.de","piefed.europe.pub","piefed.fan","piefed.fediverse.observer","piefed.flauschbereich.de","piefed.foxden.party","piefed.grant.rip","piefed.happyinsi.de","piefed.iridescent.nz","piefed.jacen.moe","piefed.jeena.net","piefed.jimmy-b.se","piefed.jmsquared.net","piefed.keyboardvagabond.com","piefed.kobel.fyi","piefed.kohp.eu","piefed.lemmy.fan","piefed.lerman-development.com","piefed.linenoise.vip","piefed.malplena.net","piefed.manolol.xyz","piefed.marud.fr","piefed.monster","piefed.muxika.org","piefed.ngrok.app","piefed.nl","piefed.nullspace.lol","piefed.nz","piefed.ombreport.info","piefed.projetretro.io","piefed.rimu.geek.nz","piefed.rogers.lol","piefed.seedoubleyou.me","piefed.seralth.com","piefed.shutes.org","piefed.snekerpimp.space","piefed.socdojo.com","piefed.social","piefed.sopelj.ca","piefed.soulism.net","piefed.sysctl.io","piefed.thagoat.lol","piefed.thunderapp.dev","piefed.tygerteam.com","piefed.unbearable.pro","piefed.wjs018.xyz","piefed.womm.live","piefed.world","piefed.zapzoodle.xyz","piefed.zeromedia.vip","piefed.zip","piefed.zonenranslite.de","piefedtest.patatas.ca","piefeed.com","piped.private.coffee","piped.video","piratebayproxy.co","pixiv.net","planetvpn.com","poeng.link","polesie.pol.social","poptalk.scrubbles.tech","pornhub.com","pornhwaz.com","pornpics.com","pornworks.me","post.cda.onl","poweruser.forum","pp.nyaa.social","preferred.social","presearch.com","presearch.org","priv.au","privacyredirect.com","privadovpn.com","privateinternetaccess.com","programming.dev","proofofman.com","protonvpn.ch","protonvpn.com","providence.werewolf.lat","proxfree.com","proxify.cc","proxify.info","proxify.me","proxy.al","proxy.org","proxy.suma-ev.de","proxy24.net","proxy4free.com","proxy6.net","proxybreeze.com","proxyium.com","proxyium.com.in","proxyium.in","proxyium.io","proxyium.org","proxyiumfree.com","proxymule.com","proxyorb.com","proxysite.co","proxysite.co.uk","proxysite.com","proxysite.io","proxysite.online","proxysite.org","proxysite.pro","proxysite.us","proxysite.xyz","psiphon.ca","pt.nyaa.social","purevpn.com","pururin.me","px.madiator.com","px.pontual.social","pyfed.mitchelltribe.social","pyfedi.deep-rose.org","pyfedi.monofin.dev","pyfedi.patatas.ca","pylova-test-2.anarchistflotilla.org","pylova-test.anarchistflotilla.org","qorno.com","qtoon.ai","qtoon.com","qtoon.net","qtoon.org","queer.irish","quokk.au","qwant.com","r.go2offer-1.com","r.jina.ai","r.nf","r1b.it","r3dnvmbr.xyz","raddle.me","rainy.place","rblind.com","rdrama.co","rdrama.net","readit.buzz","readmanga.cc","realbitcoin.cash","realdoll.com","red.artemislena.eu","reddit.kokomo.cloud","reddthat.com","redgifs.com","redlib.catsarch.com","redlib.cow.rip","redlib.nadeko.net","redlib.privacyredirect.com","redlib.privadency.com","redlib.r4fo.com","redtube.com","reflect4.me","remy.city","rentadrunk.org","retalk.com","retro.piefed.com","retrofed.com","retrolemmy.com","ridibooks.com","rimworld.gallery","rimworldporn.cloud","riseoferos.com","riskeratspizza.com","roanoke.social","rollenspiel.forum","rule34.xxx","sacredori.net","safereddit.com","saidit.net","sammich.es","sappho.social","schale.network","scored.co","scramjet.mercurywork.shop","scribe.disroot.org","sear.lurx.net","search.anoni.net","search.aol.com","search.banke.cloud","search.bladerunn.in","search.brave.com","search.catboy.house","search.chocolatemoo53.com","search.ctq.ro","search.daum.net","search.einfachzocken.eu","search.ethibox.fr","search.femboy.ad","search.hbubli.cc","search.im-in.space","search.inetol.net","search.jeremyh.xyz","search.jns.net.ar","search.liuzj.net","search.lumy.live","search.marginalia.nu","search.mdosch.de","search.mectov.my.id","search.minus27315.dev","search.mizuki.st","search.naver.com","search.pereira.is","search.pi.vps.pw","search.rhscz.eu","search.rowie.at","search.serpensin.com","search.spiralab.org","search.undertale.uk","search.unredacted.org","search.yahoo.com","search.yuri.llc","search.zina.dev","searx.dresden.network","searx.githo.st","searx.linxx.net","searx.mbuf.net","searx.mxchange.org","searx.namejeff.xyz","searx.oloke.xyz","searx.ononoki.org","searx.party","searx.perennialte.ch","searx.redgarden.cv","searx.rhscz.eu","searx.ro","searx.sev.monster","searx.space","searx.thefloatinglab.world","searx.tiekoetter.com","searx.tsmdt.de","searxng.buffon.cloud","searxng.canine.tools","searxng.cups.moe","searxng.deggo.fyi","searxng.eshnetwork.space","searxng.gdebest.net","searxng.gr","searxng.moonshadow.dev","searxng.paralaxitaentomology.org","searxng.shreven.org","searxng.site","searxng.tr","searxng.website","searxng.wuemeli.com","secretflame.ai","seksi.jatai.de","selfhosted.forum","send.win","setupvpn.com","sfw.community","sh.itjust.works","sha1.nl","shredderfood.net","silentquill.net","silesia.social","simply-hentai.com","sitenable.org","siteproxy.ai","slevin.horse","slrpnk.net","sniffies.com","so.com","soccer.forum","social.alexanderesmith.com","social.doomprepper.com","social.ggbox.fr","social.jears.at","social.jrruethe.info","social.nerdhouse.io","social.nimmog.uk","social.ozymandias.club","social.sour.is","social.srx.digital","social.tath.link","socialnetworks.rodeo","sofurry.com","sogou.com","sopuli.xyz","spankbang.com","spgrn.com","squabbles.io","squabblr.co","sslsecureproxy.com","ssvtiktok.com","stable.wjs018.xyz","startpage.com","startrek.website","steemit.com","stop-block.com","storhav.net","stripchat.com","style.land","sub.community","sub.wetshaving.social","sublem.com","supermeter.social","supernova.place","suppo.fi","surfshark.app","surfshark.com","surfshark.io","swg-empire.de","swipey.ai","swisscows.com","sx.catgirl.cloud","sx.xo.st","szmer.info","talk.digerty.com","tapas.io","tappytoon.com","tardigram.com","tarte.nuage-libre.fr","teacup.social","tech.pr0n.pl","test-tarte.nuage-libre.fr","test.dataharvest.social","test.quokk.au","test1.lemmy.ddenis.info","test2.lemmy.ddenis.info","testmuai.com","thagoat.org","the.coolest.zone","theblank.net","thebluehydrangea.net","thebluehydrangea.org","thebrainbin.org","theexpanse.forum","thekittysays.icu","thelemmy.club","theporndude.com","thinktank.brainstormes.org","threads.kyzune.com","thriv.social","tikstoryview.com","tikt.com","tiktkviewer.com","tikview.io","tikviewer.com","tildes.net","timesink.p3nguin.org","timeyak.com","tkohhh.social","toast.ooo","toomics.com","toon-hub.com","toon18.to","toongod.app","toongod.cc","toongod.com.co","toongod.guru","toongod.org","toonily.com","toonily.me","toontop.io","toonverse.net","toptoon.com","tor2web.org","torrentproxy.co","touchvpn.net","tpdoll.com","translate.goog","translate.google.com","translate.googleusercontent.com","translated.turbopages.org","tt-view.com","ttanonviewer.com","ttrpg.network","tucson.social","tuna.cat","tunnelbear.com","turbo.net","twiiit.com","tyckling.se","ultraproxy.net","unblock-me.org","unblock-proxy.net","unblocker.co","unblocker.org","unblockyoutube.co","undressher.net","unknownproxy.com","unreachable.cloud","upvote.au","upvotocracy.com","urban-vpn.com","urlebird.com","urlebird.us","veepn.com","vegancirclejerk.com","veraf.is","vger.app","video.search.yahoo.com","videoproxy.site","vidproxy.com","viewfinder.pro","voat.co","vpnbook.com","vpngate.net","vpnunlimited.com","vyprvpn.com","weasyl.com","webcomicsapp.com","webproxy.co","webproxy.one","webproxy.org","webproxy.site","webproxy.to","webproxysite.com","websiteunblocker.io","webtoon.xyz","webtoonclub.com","webtooni.net","webtoons.com","webtoonscan.com","weebcentral.com","wetshav.ing","whatco.me","whatcom.social","wiby.me","wiku.hu","wildlife.adult","windscribe.com","windscribe.net","wired.bluemarch.art","wiresandlights.me","wproxy.net","x-berg.de","xcancel.com","xcomic.me","xerography14macro.com","xhamster.com","xhamsterlive.com","xka.cz","xnxx.com","xtoonhub1.com","xvideos.com","xvideos.es","ya.ru","yall.theatl.social","yandex.by","yandex.com","yandex.com.tr","yandex.kz","yandex.ru","yandex.uz","yaoi.me","yaoimangaonline.com","yep.com","yoneda.functor.town","you.com","youporn.com","youqdoll.com","youtubeunblocker.org","yt.chocolatemoo53.com","yups.io","zazamanga.com","zegheteens.nl","zelexdoll.com","zend2.com","zenmate.com","zproxy.org"]; }


// Exact reported destinations and the outbound links visible in the results.
const reportedLinkRoutes = [
    ["reddit.com", /^\/(?:r\/motorsportsreplays\/)?comments\/1kh7n1g(?:\/|$)/iu],
    ["redd.it", /^\/1kh7n1g(?:\/|$)/iu],
    ["justpaste.it", /^\/jarvisx(?:\/|$)/iu],
    ["gofile.io", /^\/d\/fvWOq3(?:\/|$)/u],
    ["link-center.net", /^\/196350\/adx(?:\/|$)/iu],
    ["direct-link.net", /^\/196350\/arx(?:\/|$)/iu]
];
/** Shared by the native policy and the generated browser guards. */
function matchSemanticExplicitUrl(value) {
    let url;
    try {
        url = value instanceof URL ? value : new URL(String(value || ""));
    }
    catch {
        return null;
    }
    if (!/^https?:$/u.test(url.protocol))
        return null;
    if (isReviewedExplicitPrintProductUrl(url.href))
        return { component: "path", term: "reviewed-explicit-print", normalizedText: url.pathname };
    const strong = new Set([
        ...EXPLICIT_SEARCH_KEYWORD_TERMS,
        "porn", "porno", "pornography", "pornographic", "p0rn", "p0rno", "p0rnography", "hentai", "h3ntai", "nhentai", "nsfw",
        "rule34", "sexcam", "sexcams", "camsex", "sextape", "sextapes",
        "futanari", "erotica", "pornhub", "xvideos", "xnxx", "redgifs"
    ]);
    const media = new Set([
        "video", "videos", "vid", "vids", "photo", "photos", "photograph", "photographs", "pic", "pics", "image", "images",
        "gif", "gifs", "print", "prints", "poster", "posters", "pinup", "pinups", "calendar", "calendars", "cam", "cams", "comic", "comics", "manga", "manhwa", "manhua",
        "webtoon", "webtoons", "doujin", "doujinshi", "novel", "novels", "art", "gallery", "galleries"
    ]);
    const weak = new Set(["adult", "adults", "mature", "uncensored", "lewd", "erotic", "nude", "nudes", "naked", "sex", "sexual", "xxx", "r18", "18plus"]);
    const comics = new Set(["comic", "comics", "manga", "manhwa", "manhua", "webtoon", "webtoons", "doujin", "doujinshi"]);
    const catalog = new Set(["genre", "genres", "category", "categories", "tag", "tags", "catalog", "browse"]);
    function decode(text) {
        let output = text;
        for (let attempt = 0; attempt < 3; attempt += 1) {
            try {
                const next = decodeURIComponent(output);
                if (next === output)
                    break;
                output = next;
            }
            catch {
                // An unrelated malformed escape must not hide valid encoded words.
                const next = output.replace(/(?:%[0-9a-f]{2})+/giu, run => {
                    try {
                        return decodeURIComponent(run);
                    }
                    catch {
                        return run.replace(/%([0-9a-f]{2})/giu, (_match, hex) => String.fromCharCode(Number.parseInt(hex, 16)));
                    }
                });
                if (next === output)
                    break;
                output = next;
            }
        }
        return output;
    }
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    const path = decode(url.pathname);
    if (reportedLinkRoutes.some(([domain, route]) => (host === domain || host.endsWith(`.${domain}`)) && route.test(path))) {
        return { component: "path", term: "reported-link", normalizedText: path };
    }
    // Browser URL objects expose IDNs as punycode. Decode one bounded DNS label
    // before evaluating words; never scan the arbitrary xn-- payload as prose.
    function unicodeLabel(label) {
        if (!label.startsWith("xn--"))
            return label;
        const input = label.slice(4);
        if (input.length > 63)
            return label;
        const delimiter = input.lastIndexOf("-");
        const output = delimiter < 0 ? [] : [...input.slice(0, delimiter)].map(c => c.codePointAt(0));
        let position = delimiter < 0 ? 0 : delimiter + 1;
        let n = 128;
        let index = 0;
        let bias = 72;
        while (position < input.length && output.length < 128) {
            const previous = index;
            let weight = 1;
            for (let k = 36;; k += 36) {
                if (position >= input.length)
                    return label;
                const code = input.charCodeAt(position++);
                const digit = code >= 48 && code <= 57 ? code - 22
                    : code >= 65 && code <= 90 ? code - 65 : code >= 97 && code <= 122 ? code - 97 : 36;
                if (digit >= 36 || index + digit * weight > Number.MAX_SAFE_INTEGER)
                    return label;
                index += digit * weight;
                const threshold = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias;
                if (digit < threshold)
                    break;
                weight *= 36 - threshold;
                if (!Number.isSafeInteger(weight))
                    return label;
            }
            const count = output.length + 1;
            let delta = Math.floor((index - previous) / (previous === 0 ? 700 : 2));
            delta += Math.floor(delta / count);
            let k = 0;
            while (delta > 455) {
                delta = Math.floor(delta / 35);
                k += 36;
            }
            bias = k + Math.floor(36 * delta / (delta + 38));
            n += Math.floor(index / count);
            index %= count;
            if (n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff))
                return label;
            output.splice(index++, 0, n);
        }
        try {
            return String.fromCodePoint(...output);
        }
        catch {
            return label;
        }
    }
    function normalize(text) {
        // Fold known lookalike vocabulary without partially transliterating real
        // Cyrillic words before the multilingual matcher can recognize them.
        return normalizeExplicitVocabulary(decode(text)).toLowerCase();
    }
    function words(text) {
        // Long undelimited identifiers are metadata, not natural-language slugs.
        if (/^[a-z\d_-]{24,}$/iu.test(text) && !/[-_]/u.test(text) && /\d/u.test(text))
            return [];
        if (/^[a-f\d]{16,}$/iu.test(text) || /^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/iu.test(text))
            return [];
        return normalizeAutomaticExplicitText(normalize(text)).toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
    }
    function classify(text, previousRoute = "", hostname = false) {
        if (containsMultilingualExplicitText(normalizeAutomaticExplicitText(normalize(text))))
            return "explicit-media";
        const tokens = words(/^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute) ? `${previousRoute} ${text}` : text);
        if (!tokens.length)
            return "";
        const explicit = tokens.find(token => strong.has(token));
        if (explicit)
            return explicit;
        const compact = tokens.join("");
        if (/^(?!rule34\d)(?:p[o0]rn|h[e3]ntai|nsfw|rule34)(?:hub|tube|world|land|zone|site|sites|read|reader|live|free|hd|vr|4k|\d{1,3}|videos?|photos?|pics?|gifs?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?)?$/u.test(compact))
            return compact;
        if (/^(?:free|best|my|the|all|hd|new|daily|live|watch|read|anime|manga|comic|comics|webtoon|3d|vr|4k)(?:porn|hentai|nsfw)$/u.test(compact))
            return compact;
        // X runs only mean explicit content as a deliberate domain label or with
        // media/catalog context. Embedded axxxb IDs and Chapter XXX are untouched.
        if (hostname && /^x{3,}$/u.test(compact))
            return "xxx";
        const mediaAlternatives = "(?:videos?|vids?|photos?|photographs?|pics?|images?|gifs?|prints?|posters?|pin[\\s_-]?ups?|calendars?|cams?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?|novels?|art|galler(?:y|ies))";
        const markerAlternatives = "(?:adults?|mature|uncensored|lewd|erotic|nudes?|naked|sex(?:ual)?|x{3,}|r18|18plus)";
        const compound = new RegExp(`^(?:${markerAlternatives}${mediaAlternatives}|${mediaAlternatives}${markerAlternatives})$`, "u");
        const compoundToken = tokens.find(token => compound.test(token));
        if (compoundToken)
            return compoundToken;
        // R34 also names an ordinary Nissan chassis. Only comic/catalog context
        // supplies an explicit meaning; car photos and videos remain ordinary.
        if (tokens.some(token => /^r34(?:comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?)$/u.test(token))
            || (tokens.includes("r34") && (tokens.some(token => comics.has(token)) || catalog.has(previousRoute))))
            return "r34";
        // A Roman chapter label remains ordinary even when its next route is a
        // gallery. An unrelated medical/research word cannot excuse nude media.
        if (/^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute) && /^x{3,}$/u.test(text))
            return "";
        const marker = tokens.find((token, index) => (weak.has(token) || /^x{3,}$/u.test(token))
            && !(token === "uncensored" && tokens[index + 1] === "interview"))
            || (/(?:^|[^\p{L}\p{N}])18\+(?=$|[^\p{L}\p{N}])/u.test(text) ? "18plus" : "");
        return marker && (tokens.some(token => media.has(token)) || catalog.has(previousRoute)) ? marker : "";
    }
    const labels = url.hostname.toLowerCase().replace(/\.$/u, "").split(".");
    if (["xxx", "porn"].includes(labels.at(-1) || "")) {
        return { component: "hostname", term: labels.at(-1), normalizedText: url.hostname };
    }
    const hostLabels = labels.slice(0, -1).map(label => normalize(unicodeLabel(label)));
    for (const [index, normalizedText] of hostLabels.entries()) {
        const term = classify(normalizedText, "", true);
        if (term)
            return { component: "hostname", term, normalizedText };
        if (weak.has(normalizedText) && media.has(hostLabels[index + 1] || "")) {
            return { component: "hostname", term: normalizedText, normalizedText: `${normalizedText}.${hostLabels[index + 1]}` };
        }
    }
    // Query values, fragments, credentials, ports and deep path identifiers are
    // deliberately excluded. Existing explicit search/custom rules handle them.
    const segments = url.pathname.split(/\/+/u, 6).filter(Boolean).slice(0, 4);
    // Directory separators can delimit the same established ordinary phrase as
    // hyphens. Qualify only that phrase and retain any separate explicit words.
    const routeText = segments.map(segment => normalizeAutomaticExplicitText(normalize(segment.slice(0, 512)))).join(" ");
    const qualifiedRouteText = normalizeAutomaticExplicitText(routeText);
    if (containsExplicitPrintMedia(routeText))
        return { component: "path", term: "explicit-print", normalizedText: routeText };
    if (qualifiedRouteText !== routeText) {
        const catalogRoute = segments.map(segment => normalize(segment)).find(segment => catalog.has(segment)) || "";
        const term = classify(qualifiedRouteText, catalogRoute);
        return term ? { component: "path", term, normalizedText: qualifiedRouteText } : null;
    }
    for (let i = 0; i < segments.length; i += 1) {
        const normalizedText = normalize(segments[i].slice(0, 512));
        const previousRoute = i ? normalize(segments[i - 1]) : "";
        const term = classify(normalizedText, previousRoute);
        if (term)
            return { component: "path", term, normalizedText };
        const romanChapter = /^x{3,}$/u.test(normalizedText) && /^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute);
        if (!romanChapter && (weak.has(normalizedText) || /^x{3,}$/u.test(normalizedText) || /^18\+$/u.test(normalizedText)
            || (normalizedText === "r34" && comics.has(normalize(segments[i + 1] || ""))))
            && i + 1 < segments.length && words(segments[i + 1]).some(token => media.has(token))) {
            return { component: "path", term: normalizedText, normalizedText };
        }
    }
    return null;
}

// Shared by the search and media guards. Keep the title, citation, snippet,
// thumbnail and sitelinks together without hiding neighboring results.
function isGoogleSearchResultsPage() {
    return /^(?:(?:www|images)\.)?google\.(?:com|[a-z]{2,3}|(?:com|co)\.[a-z]{2})$/u.test(String(location.hostname || "").toLowerCase().replace(/\.$/u, ""))
        && location.pathname === "/search";
}
function googleSearchResultContainer(element) {
    if (!isGoogleSearchResultsPage() || element.closest("header, nav, footer, form, [role='navigation'], [role='search'], #searchform"))
        return null;
    // AI Overview recommendations are list rows. Hiding only their linked name
    // leaves a dangling description, so keep each recommendation together.
    const row = element.closest("li, [role='listitem']");
    if (row && row.querySelectorAll("h3").length <= 1 && !row.querySelector("input, textarea"))
        return row;
    const results = element.closest("#rso, #search");
    if (!results)
        return element.closest("p");
    let card = null;
    for (let candidate = element, depth = 0; candidate && candidate !== results && depth < 16; candidate = candidate.parentElement, depth += 1) {
        if (!(candidate instanceof HTMLElement) || candidate.matches("main, [role='main'], #center_col, #rcnt"))
            break;
        // Current desktop/mobile wrappers can contain several sitelink headings.
        // A wrapper around independent result cards is a group, not one result.
        const headings = candidate.querySelectorAll("h3").length;
        const sitelinkTable = Boolean(candidate.querySelector("table"))
            && [...candidate.querySelectorAll("h3")].filter(heading => !heading.closest("table")).length === 1;
        if (candidate.matches(".MjjYud, .g, .Gx5Zad")
            && !candidate.querySelector(".MjjYud, .g, .Gx5Zad") && (headings <= 1 || sitelinkTable))
            return candidate;
        if (headings > 1)
            break;
        if (headings === 1)
            card = candidate;
    }
    return card;
}
function googleSearchResultDestinations(anchor) {
    if (!isGoogleSearchResultsPage())
        return [];
    const destinations = new Set();
    let url;
    try {
        url = new URL(anchor.href, location.href);
    }
    catch {
        return [];
    }
    if (!/^https?:$/u.test(url.protocol))
        return [];
    const google = /^(?:www\.)?google\.(?:com|[a-z]{2,3}|(?:com|co)\.[a-z]{2})$/u.test(url.hostname);
    if (!google)
        destinations.add(url.href);
    else if (["/url", "/goto", "/aclk", "/imgres"].includes(url.pathname)) {
        for (const key of ["q", "url", "adurl", "imgurl"]) {
            const value = url.searchParams.get(key) || "";
            if (/^https?:\/\//iu.test(value)) {
                try {
                    destinations.add(new URL(value).href);
                }
                catch { /* Ignore malformed redirect destinations. */ }
            }
        }
        // Opaque redirects cannot be decoded as URLs. The rendered citation still
        // identifies the result's actual domain without interpreting opaque bytes.
        const card = googleSearchResultContainer(anchor);
        for (const citation of (card || anchor).querySelectorAll("cite")) {
            const text = (citation.textContent || "").normalize("NFKC").replace(/\p{Cf}/gu, "").trim();
            const first = text.split(/[\s›»]/u)[0];
            try {
                const cited = new URL(/^https?:\/\//iu.test(first) ? first : `https://${first}`);
                if (/^[a-z0-9.-]+\.[a-z]{2,}$/iu.test(cited.hostname))
                    destinations.add(`${cited.origin}/`);
            }
            catch { /* A citation need not contain a URL. */ }
        }
    }
    return [...destinations];
}

const GOOGLE_SEARCH_HOSTNAMES = new Set(["google.com", "www.google.com", "images.google.com"]);
const PERSON_EXPOSURE_MARKERS = new Set([
    "leak", "leaks", "leaked", "leakd", "lek", "leks",
    "nud", "nuds", "nude", "nudes", "nued", "naked", "topless"
]);
const PERSON_INTIMATE_CONTEXT = new Set([
    "explicit", "fansly", "intimate", "nsfw", "nude", "nudes", "naked",
    "onlyfans", "porn", "porno", "sex", "sextape", "topless", "xxx"
]);
const PERSON_LEAK_CONTEXT = new Set([
    "air", "api", "app", "apps", "classified", "code", "command", "court",
    "data", "database", "document", "documents", "email", "emails", "episode",
    "episodes", "fc", "film", "films", "game", "games", "gas", "government",
    "guide", "iphone", "javascript", "memory", "movie", "movies", "news", "oil",
    "papers", "password", "passwords", "phone", "pipeline", "pixel", "product",
    "products", "release", "releases", "report", "reports", "roof", "roster",
    "rumor", "rumors", "samsung", "security", "software", "source", "sources",
    "spec", "specs", "team", "transfer", "transfers", "tutorial", "tv", "water"
]);
const PERSON_NUDE_CONTEXT = new Set([
    "eye", "eyes", "cake", "cakes",
    "truck", "trucks", "coffee", "paint", "roof", "roofs", "wire", "wires", "cable", "cables",
    "stock", "stocks", "option", "options", "selling", "finance", "financial", "health", "education",
    "anatomy", "animal", "animals", "art", "arts", "artwork", "artworks", "beach", "beaches",
    "beige", "color", "colors", "colour", "colours", "drawing", "drawings", "fabric", "fashion",
    "figure", "figures", "lipstick", "makeup", "medical", "mice", "model", "models", "mole",
    "mouse", "museum", "museums", "painting", "paintings", "palette", "photography", "rat", "rats",
    "reference", "references", "sculpture", "sculptures", "shade", "shades", "statue", "statues",
    "studies", "study"
]);
const PERSON_NAME_FILLER_WORDS = new Set([
    "a", "an", "and", "at", "for", "from", "in", "of", "on", "or", "the", "to", "with"
]);
const SEARCH_DESCRIPTOR_PATTERN = /(?:^|[-_\s])(?:search|query|keyword)(?:$|[-_\s])/iu;
let lastInspectedSearchUrl = location.href;
const SAFE_SEARCH_EVIDENCE_KEY = "vigil-safe-search-subjects-v1";
const SAFE_SEARCH_SUBJECT_KEY_PREFIX = `${SAFE_SEARCH_EVIDENCE_KEY}:`;
const SAFE_SEARCH_EVIDENCE_LIFETIME_MS = 30 * 60 * 1000;
const safeSearchSubjects = new Map();
const permanentBlockedDomains = new Set(browserPermanentBlockedDomains());
const hiddenBlockedSearchResults = new Map();
let safeSearchEvidenceUrl = "";
let safeSearchEvidenceAt = 0;
let safeSearchLockObservedUrl = "";
let embeddedPolicyGeneration = 0;
let embeddedPolicyCheckedAt = 0;
let embeddedPolicyPendingUrl = "";
let embeddedPolicyDeadline = null;
let embeddedPolicyObserver = null;
const embeddedPolicyPreviousDisplays = new Map();
let embeddedPolicyAwaiting = false;
let embeddedPolicyMediaGuardInstalled = false;
const embeddedPolicyPausedMedia = new Set();
function explicitSearchBlockRedirect(rawUrl, baseUrl = location.href) {
    let url;
    try {
        url = new URL(rawUrl, baseUrl);
    }
    catch {
        return null;
    }
    if (url.protocol !== "http:" && url.protocol !== "https:")
        return null;
    const labels = url.hostname.toLowerCase().replace(/\.$/u, "").split(".");
    if (labels.some((_label, index) => permanentBlockedDomains.has(labels.slice(index).join("."))))
        return browserProtectionPageURL("blocked.html");
    if (matchSemanticExplicitUrl(url.href))
        return browserProtectionPageURL("blocked.html");
    if (matchContextualExplicitSearchUrl(url))
        return browserProtectionPageURL("blocked.html");
    if (searchQueries(url).some(({ query }) => containsExplicitSearchText(query, url.hostname)))
        return browserProtectionPageURL("blocked.html");
    return null;
}
function containsExplicitSearchText(rawValue, hostname, includeRedditShorthand = true) {
    const decoded = decodeNestedSearchValue(rawValue);
    const currentPage = hostname === undefined;
    const host = hostname ?? new URL(location.href).hostname;
    const mediaDiscovery = currentPage && (isMediaDiscoverySearchUrl(location.href)
        || (typeof document !== "undefined" && MEDIA_DISCOVERY_NAMES.test([
            document.title, document.querySelector("h1")?.textContent,
            document.querySelector('meta[name="description"]')?.getAttribute("content")
        ].filter(Boolean).join(" "))));
    return containsExplicitSearchKeyword(decoded)
        || containsContextualExplicitSearch(decoded, host, includeRedditShorthand, mediaDiscovery)
        || containsExplicitXxxSearchText(decoded)
        || containsExplicitPersonSearchText(decoded)
        || (hasSafeSearchContributor(decoded) && (hasSavedSafeSearchSubject(decoded)
            || (hasCurrentSafeSearchEvidence() && sameSafeSearchQuery(decoded, currentGoogleSearchQuery()))));
}
function currentGoogleSearchQuery() {
    try {
        const url = new URL(location.href);
        return ["http:", "https:"].includes(url.protocol)
            && GOOGLE_SEARCH_HOSTNAMES.has(url.hostname.toLowerCase().replace(/\.$/u, ""))
            && url.pathname === "/search" ? url.searchParams.get("q") || "" : "";
    }
    catch {
        return "";
    }
}
function hasSavedSafeSearchSubject(value) {
    const subject = safeSearchSubject(value);
    const observedAt = safeSearchSubjects.get(subject) || 0;
    return Boolean(subject && observedAt > Date.now() - SAFE_SEARCH_EVIDENCE_LIFETIME_MS && observedAt <= Date.now());
}
function hasCurrentSafeSearchEvidence() {
    const now = Date.now();
    return safeSearchEvidenceUrl === location.href && safeSearchEvidenceAt > now - SAFE_SEARCH_EVIDENCE_LIFETIME_MS
        && safeSearchEvidenceAt <= now;
}
function hasCurrentSafeSearchLock() {
    return Boolean(currentGoogleSearchQuery()) && safeSearchLockObservedUrl === location.href;
}
function hasCurrentSharedFileSearchRestriction() {
    return hasCurrentSafeSearchLock() || hasCurrentSafeSearchEvidence();
}
function sameSafeSearchQuery(first, second) {
    const normalize = (value) => decodeNestedSearchValue(value).normalize("NFKC")
        .replace(/\+/gu, " ").replace(/[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]|\p{Variation_Selector}/gu, "").replace(/\s+/gu, " ").trim().toLowerCase();
    return Boolean(second && normalize(first) === normalize(second));
}
function safeSearchContextStorage() {
    const api = globalThis.browser || globalThis.chrome;
    return api?.storage?.local;
}
function safeSearchSubjectStorageKey(subject, observedAt) {
    return `${SAFE_SEARCH_SUBJECT_KEY_PREFIX}${Math.floor(observedAt / SAFE_SEARCH_EVIDENCE_LIFETIME_MS)}:${encodeURIComponent(subject)}`;
}
function rememberSafeSearchSubject(query) {
    if (hasCurrentSafeSearchEvidence())
        return;
    safeSearchEvidenceUrl = location.href;
    safeSearchEvidenceAt = Date.now();
    const subject = safeSearchSubject(query);
    // The current search is enforceable even when it consists only of an
    // ambiguous word or has ordinary context. Subject caching is more selective.
    if (!subject)
        return;
    safeSearchSubjects.set(subject, safeSearchEvidenceAt);
    // Each subject has its own key so a tab's stale snapshot cannot erase
    // evidence observed by another tab. Buckets allow safe expiry cleanup.
    const key = safeSearchSubjectStorageKey(subject, safeSearchEvidenceAt);
    try {
        void safeSearchContextStorage()?.set({ [key]: { subject, observedAt: safeSearchEvidenceAt } }).catch(() => { });
    }
    catch { /* In-memory enforcement remains available without extension storage. */ }
}
function visibleContextElement(element) {
    if (element.closest("[hidden], [aria-hidden='true']"))
        return false;
    const style = getComputedStyle(element);
    return style.display !== "none" && style.visibility !== "hidden" && element.getClientRects().length > 0;
}
function observeSafeSearchNotice() {
    const query = currentGoogleSearchQuery();
    if (!query)
        return;
    const excludedText = "#rso, article, h3, pre, code, blockquote, q, figcaption";
    const candidates = new Set(document.querySelectorAll("[role='alert'], [role='status'], [role='dialog'], [aria-live], #taw, #taw *, #topstuff, #topstuff *, #botstuff, #botstuff *"));
    for (const link of document.querySelectorAll("a[href*='safesearch' i], a[href*='support.google.com/websearch/answer/510']")) {
        let parent = link;
        for (let depth = 0; parent && depth < 4; depth += 1, parent = parent.parentElement)
            candidates.add(parent);
    }
    for (const candidate of candidates) {
        // Search snippets, quoted documentation and hidden settings are not notices.
        if (candidate.closest(`${excludedText}, a`) || candidate.querySelector("h3") || !visibleContextElement(candidate))
            continue;
        let resultCard = false;
        for (let parent = candidate.parentElement; parent && parent !== document.body && parent !== document.documentElement
            && !["search", "topstuff", "botstuff", "taw"].includes(parent.id); parent = parent.parentElement) {
            if (parent.querySelector("a h3")) {
                resultCard = true;
                break;
            }
        }
        if (resultCard)
            continue;
        let notice = "";
        const walker = document.createTreeWalker(candidate, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node && notice.length <= 600; node = walker.nextNode()) {
            if (node.parentElement && !node.parentElement.closest(excludedText)
                && visibleContextElement(node.parentElement))
                notice += `${node.textContent || ""} `;
        }
        if (isSafeSearchLimitedNotice(notice)) {
            rememberSafeSearchSubject(query);
            return;
        }
        if (isSafeSearchLockedNotice(notice)) {
            safeSearchLockObservedUrl = location.href;
            return;
        }
    }
}
function readerContextRoots() {
    const host = new URL(location.href).hostname.toLowerCase();
    if (host === "scribd.com" || host.endsWith(".scribd.com")) {
        // Use the document's text layer, excluding suggested documents in sidebars.
        const roots = Array.from(document.querySelectorAll(".text_layer, .document_scroller, [data-testid='document-viewer'], [role='document']"));
        return roots.filter(root => !roots.some(other => other !== root && other.contains(root)));
    }
    const root = document.querySelector("#article, article, [role='document'], main, #content");
    const pasteHost = ["justpaste.it", "pastebin.com", "paste.ee", "rentry.co", "rentry.org", "telegra.ph"]
        .some(domain => host === domain || host.endsWith(`.${domain}`));
    return root ? [root] : (pasteHost && document.body ? [document.body] : []);
}
function readerFileDestinations(roots) {
    const files = new Set();
    for (const root of roots) {
        const excluded = "nav, header, footer, aside, [role='navigation'], [role='complementary']";
        for (const anchor of root.querySelectorAll("a[href]")) {
            const file = sharedFileDestination(anchor.href, location.href);
            if (file && !anchor.closest(excluded))
                files.add(file);
        }
        // PDFs and pastes can expose URLs as text instead of clickable anchors.
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            const text = node.textContent || "";
            if (!text.includes("http") || node.parentElement?.closest(`${excluded}, script, style, noscript`))
                continue;
            for (const file of sharedFileUrlsInText(text))
                files.add(file);
        }
    }
    return [...files];
}
function sharedFileUrlsInText(value) {
    const files = new Set();
    for (const url of value.match(/https?:\/\/[^\s<>"']+/gu) || []) {
        const file = sharedFileDestination(url.replace(/[),.;]+$/u, ""));
        if (file)
            files.add(file);
    }
    return [...files];
}
function elementExposesSharedFileLink(element) {
    return (element instanceof HTMLAnchorElement && (isSharedFileSearchDestination(element.href, location.href)
        || googleSearchResultDestinations(element).some(url => isSharedFileSearchDestination(url))))
        || readerFileDestinations([element]).length > 0;
}
function googleResultCardWithSharedFileLinks(element) {
    const card = googleSearchResultContainer(element);
    // Google can split a snippet URL across bold query matches and text nodes.
    return card && (hasSharedFileSearchResultText(card.textContent || "")
        || readerFileDestinations([card]).length > 0) ? card : null;
}
function googleResultsWithSharedFileLinks() {
    const matchingElements = new Set();
    if (!hasCurrentSharedFileSearchRestriction())
        return matchingElements;
    const body = document.body;
    if (!body)
        return matchingElements;
    for (const heading of document.querySelectorAll("h3")) {
        const card = googleResultCardWithSharedFileLinks(heading);
        if (card)
            matchingElements.add(card);
    }
    for (const anchor of document.querySelectorAll("a[href]")) {
        if (elementExposesSharedFileLink(anchor))
            matchingElements.add(googleSearchResultContainer(anchor) || anchor);
    }
    const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        const parent = node.parentElement;
        if (!parent || parent.closest("a[href], script, style, noscript, [hidden], [aria-hidden='true']"))
            continue;
        const text = node.textContent || "";
        const serviceMention = hasSharedFileSearchResultText(text);
        const hasFileURL = text.includes("http") && sharedFileUrlsInText(text).length > 0;
        if (!serviceMention && !hasFileURL)
            continue;
        // Broader service mentions need a result card. Retain the existing full
        // shared-URL fallback for result layouts without a recognizable wrapper.
        const card = googleSearchResultContainer(parent);
        if (card ? serviceMention : hasFileURL) {
            matchingElements.add(card || parent);
        }
    }
    return matchingElements;
}
function googleResultContainsSharedFileLink(anchor) {
    return hasCurrentSharedFileSearchRestriction()
        && (elementExposesSharedFileLink(anchor) || Boolean(googleResultCardWithSharedFileLinks(anchor)));
}
function contextualLinkIsBlocked(anchor) {
    const query = currentGoogleSearchQuery();
    const label = [anchor.textContent, anchor.getAttribute("title"), anchor.getAttribute("aria-label")].filter(Boolean).join(" ");
    const file = sharedFileDestination(anchor.href, location.href);
    if (query && hasCurrentSharedFileSearchRestriction() && (file || googleResultContainsSharedFileLink(anchor)))
        return true;
    if (query && hasCurrentSafeSearchEvidence() && (hasSafeSearchContributor(label) || file))
        return true;
    if (hasOrdinarySafeSearchContext(label) || (!query && hasOrdinarySafeSearchContext(document.title)))
        return false;
    if (query && hasSavedSafeSearchSubject(query) && (hasSafeSearchContributor(label) || file))
        return true;
    return [...safeSearchSubjects].some(([subject, at]) => at > Date.now() - SAFE_SEARCH_EVIDENCE_LIFETIME_MS
        && at <= Date.now() && matchesSafeSearchSubject(label, subject) && hasSafeSearchContributor(label));
}
function redirectAfterSearchWarning(target, navigation = "replace") {
    const navigate = () => location[navigation](target);
    const pending = checkSearchBreakBeforeNavigation();
    if (!pending) {
        navigate();
        return;
    }
    const source = location.href;
    // Give the background time to validate and record the warning while its
    // current-tab URL still matches. An unavailable authority cannot suspend
    // the content block indefinitely.
    let timeout;
    const deadline = new Promise(resolve => { timeout = setTimeout(() => resolve(false), 1000); });
    void Promise.race([pending, deadline]).then(blocked => {
        clearTimeout(timeout);
        if (!blocked && location.href === source)
            navigate();
    });
}
function hideBlockedGoogleResultCards() {
    // Share one display owner across static, SafeSearch and contextual blocks so
    // a result matching several rules cannot be restored by another rule's pass.
    const matches = googleResultsWithSharedFileLinks();
    if (isGoogleSearchResultsPage()) {
        for (const anchor of document.querySelectorAll("a[href]")) {
            const label = [anchor.textContent, anchor.getAttribute("title"), anchor.getAttribute("aria-label")].filter(Boolean).join(" ");
            if (!googleSearchResultDestinations(anchor).some(url => explicitSearchBlockRedirect(url))
                && !containsExplicitMediaLabel(label) && !contextualLinkIsBlocked(anchor))
                continue;
            const card = googleSearchResultContainer(anchor);
            if (card)
                matches.add(card);
        }
    }
    for (const card of matches) {
        if (!hiddenBlockedSearchResults.has(card))
            hiddenBlockedSearchResults.set(card, {
                display: card.style.getPropertyValue("display"), priority: card.style.getPropertyPriority("display")
            });
        if (card.getAttribute("data-vigil-search-result") !== "blocked")
            card.setAttribute("data-vigil-search-result", "blocked");
        if (card.style.getPropertyValue("display") !== "none" || card.style.getPropertyPriority("display") !== "important") {
            card.style.setProperty("display", "none", "important");
        }
    }
    for (const [card, previous] of hiddenBlockedSearchResults) {
        if (matches.has(card))
            continue;
        if (card.style.getPropertyValue("display") === "none" && card.style.getPropertyPriority("display") === "important") {
            if (previous.display)
                card.style.setProperty("display", previous.display, previous.priority);
            else
                card.style.removeProperty("display");
        }
        card.removeAttribute("data-vigil-search-result");
        hiddenBlockedSearchResults.delete(card);
    }
}
function scanSafeSearchContext() {
    observeSafeSearchNotice();
    hideBlockedGoogleResultCards();
    // Cached evidence can arrive after the initial URL/control checks on any
    // search provider, including pages whose URLs do not change afterward.
    const redirect = explicitSearchBlockRedirect(location.href);
    if (redirect) {
        redirectAfterSearchWarning(redirect);
        return;
    }
    if (scanExistingSearchControls(document))
        return;
    const query = currentGoogleSearchQuery();
    if (query) {
        if ((hasCurrentSafeSearchEvidence() || hasSavedSafeSearchSubject(query)) && hasSafeSearchContributor(query)) {
            redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
            return;
        }
    }
    else {
        const roots = readerContextRoots();
        const title = `${document.title} ${document.querySelector("h1")?.textContent || ""}`;
        const evidence = !hasOrdinarySafeSearchContext(title) && [...safeSearchSubjects].some(([subject, at]) => at > Date.now() - SAFE_SEARCH_EVIDENCE_LIFETIME_MS
            && at <= Date.now() && matchesSafeSearchSubject(title, subject));
        if (!hasOrdinarySafeSearchContext(title) && isExplicitLinkCollection(readerFileDestinations(roots), evidence)) {
            redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
            return;
        }
    }
}
function installSafeSearchContextGuard() {
    if (typeof document === "undefined")
        return;
    let scanPending = false;
    const scheduleScan = () => {
        if (scanPending)
            return;
        scanPending = true;
        setTimeout(() => { scanPending = false; scanSafeSearchContext(); }, 100);
    };
    const start = () => {
        scanSafeSearchContext();
        if (typeof MutationObserver === "function" && document.documentElement) {
            new MutationObserver(scheduleScan).observe(document.documentElement, {
                childList: true, subtree: true, characterData: true, attributes: true,
                attributeFilter: ["href", "hidden", "aria-hidden", "role", "class", "style"]
            });
        }
    };
    if (document.readyState === "loading")
        document.addEventListener("DOMContentLoaded", start, { once: true });
    else
        start();
    function mergeEvidence(result) {
        const now = Date.now();
        for (const [subject, at] of safeSearchSubjects) {
            if (at <= now - SAFE_SEARCH_EVIDENCE_LIFETIME_MS || at > now)
                safeSearchSubjects.delete(subject);
        }
        const candidates = [];
        const saved = result[SAFE_SEARCH_EVIDENCE_KEY];
        if (saved && typeof saved === "object") {
            // Retain evidence written by previous versions during migration.
            candidates.push(...Object.entries(saved));
        }
        const expiredKeys = [];
        const oldestBucket = Math.floor((now - SAFE_SEARCH_EVIDENCE_LIFETIME_MS) / SAFE_SEARCH_EVIDENCE_LIFETIME_MS);
        for (const [key, entry] of Object.entries(result)) {
            if (!key.startsWith(SAFE_SEARCH_SUBJECT_KEY_PREFIX) || !entry || typeof entry !== "object")
                continue;
            const { subject, observedAt } = entry;
            if (typeof subject !== "string" || typeof observedAt !== "number"
                || key !== safeSearchSubjectStorageKey(subject, observedAt))
                continue;
            candidates.push([subject, observedAt]);
            // No current observation can write to a completely expired bucket,
            // including a renewal of the same subject in another tab.
            if (Math.floor(observedAt / SAFE_SEARCH_EVIDENCE_LIFETIME_MS) < oldestBucket)
                expiredKeys.push(key);
        }
        const valid = candidates.filter((entry) => typeof entry[1] === "number"
            && entry[1] <= now && entry[1] > now - SAFE_SEARCH_EVIDENCE_LIFETIME_MS
            && safeSearchSubject(entry[0]) === entry[0]).sort((a, b) => b[1] - a[1]);
        for (const [subject, at] of valid) {
            if (!safeSearchSubjects.has(subject) && safeSearchSubjects.size >= 64)
                continue;
            safeSearchSubjects.set(subject, Math.max(at, safeSearchSubjects.get(subject) || 0));
        }
        return expiredKeys;
    }
    async function loadEvidence() {
        try {
            const storage = safeSearchContextStorage();
            const result = await storage?.get(null);
            if (!result)
                return;
            const expiredKeys = mergeEvidence(result);
            if (expiredKeys.length)
                void storage?.remove(expiredKeys).catch(() => { });
            scheduleScan();
        }
        catch { /* Local page evidence still enforces this rule. */ }
    }
    try {
        const api = globalThis.browser || globalThis.chrome;
        // Subscribe before loading the snapshot so observations from other tabs
        // cannot be missed while the initial storage read is pending.
        api?.storage?.onChanged?.addListener((changes, area) => {
            if (area !== "local")
                return;
            const evidence = {};
            for (const [key, change] of Object.entries(changes)) {
                if ((key === SAFE_SEARCH_EVIDENCE_KEY || key.startsWith(SAFE_SEARCH_SUBJECT_KEY_PREFIX))
                    && change.newValue !== undefined)
                    evidence[key] = change.newValue;
            }
            if (!Object.keys(evidence).length)
                return;
            mergeEvidence(evidence);
            scheduleScan();
        });
    }
    catch { /* Local page evidence still enforces this rule. */ }
    void loadEvidence();
    addEventListener("popstate", scheduleScan, true);
    addEventListener("hashchange", scheduleScan, true);
}
function containsExplicitPersonSearchText(rawValue) {
    const query = normalizeExplicitMediaText(decodeNestedSearchValue(rawValue).replace(/\+/gu, " "));
    const tokens = query.match(/[\p{L}\p{M}][\p{L}\p{M}'’.-]*/gu)
        ?.map(token => token.replace(/^[^\p{L}\p{M}]+|[^\p{L}\p{M}]+$/gu, ""))
        .filter(Boolean) || [];
    if (tokens.length < 2)
        return false;
    const normalized = tokens.map(token => token.toLocaleLowerCase("en-US"));
    const markerIndex = normalized.findIndex(token => PERSON_EXPOSURE_MARKERS.has(token));
    if (markerIndex < 0)
        return false;
    const marker = normalized[markerIndex];
    const ordinaryContext = ["leak", "leaks", "leaked", "leakd", "lek", "leks"].includes(marker)
        ? PERSON_LEAK_CONTEXT
        : PERSON_NUDE_CONTEXT;
    if (normalized.some((token, index) => index !== markerIndex && PERSON_INTIMATE_CONTEXT.has(token)))
        return true;
    if (marker === "naked" && /(?:^|[^\p{L}\p{N}])naked[\s_-]+(?:eye|cakes?)(?=$|[^\p{L}\p{N}])/iu.test(query))
        return false;
    const possibleNameTokens = tokens.filter((_token, index) => (index !== markerIndex
        && !PERSON_NAME_FILLER_WORDS.has(normalized[index])
        && !ordinaryContext.has(normalized[index])));
    if (possibleNameTokens.length >= 2
        && possibleNameTokens.some(startsWithUppercaseLetter))
        return true;
    if (normalized.some(token => ordinaryContext.has(token)))
        return false;
    const structuralName = normalized.filter((token, index) => (index !== markerIndex && !PERSON_NAME_FILLER_WORDS.has(token)));
    return structuralName.length >= 2 && structuralName.length <= 4
        && structuralName.every(token => (token.length >= 2
            && /^[\p{L}\p{M}][\p{L}\p{M}'’.-]*$/u.test(token)));
}
function startsWithUppercaseLetter(value) {
    const first = value.match(/[\p{L}]/u)?.[0] || "";
    return Boolean(first && first === first.toLocaleUpperCase("en-US") && first !== first.toLocaleLowerCase("en-US"));
}
function decodeNestedSearchValue(rawValue) {
    return decodeSearchQueryValue(rawValue);
}
function googleSafeSearchRedirect(rawUrl, baseUrl = location.href) {
    let url;
    try {
        url = new URL(rawUrl, baseUrl);
    }
    catch {
        return null;
    }
    const hostname = url.hostname.toLowerCase();
    if ((url.protocol !== "http:" && url.protocol !== "https:")
        || !GOOGLE_SEARCH_HOSTNAMES.has(hostname)
        || url.pathname !== "/search")
        return null;
    if (url.searchParams.get("safe") === "active")
        return null;
    url.searchParams.set("safe", "active");
    return url.href;
}
function alwaysOnSearchRedirect(rawUrl, baseUrl = location.href) {
    return explicitSearchBlockRedirect(rawUrl, baseUrl) ?? googleSafeSearchRedirect(rawUrl, baseUrl);
}
function enforceGoogleSafeSearchForCurrentNavigation() {
    lastInspectedSearchUrl = location.href;
    const redirect = alwaysOnSearchRedirect(location.href);
    if (redirect && redirect !== location.href) {
        location.replace(redirect);
        return;
    }
    checkEmbeddedFramePolicy();
}
function checkEmbeddedFramePolicy() {
    // Safari keeps its supervised BuiltIn filter and bundled all-frame guard.
    // Chrome can additionally ask its local companion for long-tail domains
    // omitted from the capacity-limited dynamic rules, without moving the parent.
    if (globalThis.top === globalThis.self || !/^https?:\/\//u.test(location.href))
        return;
    const api = globalThis.browser || globalThis.chrome;
    try {
        const origin = api?.runtime?.getURL("");
        if (origin?.startsWith("safari-web-extension:"))
            return;
        if (!origin?.startsWith("chrome-extension:") || !api.runtime.sendMessage)
            throw new Error("Frame policy authority unavailable");
    }
    catch {
        concealEmbeddedPolicyDocument();
        location.replace("about:blank");
        return;
    }
    const url = location.href;
    if (embeddedPolicyPendingUrl === url)
        return;
    if (lastInspectedSearchUrl === url && Date.now() - embeddedPolicyCheckedAt < 5_000)
        return;
    embeddedPolicyPendingUrl = url;
    embeddedPolicyCheckedAt = Date.now();
    const generation = ++embeddedPolicyGeneration;
    concealEmbeddedPolicyDocument();
    if (embeddedPolicyDeadline !== null)
        clearTimeout(embeddedPolicyDeadline);
    let closed = false;
    const current = () => !closed && generation === embeddedPolicyGeneration && location.href === url;
    const close = () => {
        if (!current())
            return;
        closed = true;
        if (embeddedPolicyDeadline !== null)
            clearTimeout(embeddedPolicyDeadline);
        embeddedPolicyDeadline = null;
        embeddedPolicyPendingUrl = "";
        location.replace(browserProtectionPageURL("blocked.html"));
    };
    embeddedPolicyDeadline = setTimeout(close, 3_000);
    const request = () => {
        if (!current())
            return;
        try {
            const requestResult = api.runtime.sendMessage({ type: "VIGIL_EMBEDDED_FRAME_CHECK", url }).then(result => {
                if (!current())
                    return;
                if (result?.stale === true || result?.skipped === true) {
                    // Chrome can briefly report no frame at document_start. Keep it
                    // concealed while retrying, under the original bounded deadline.
                    setTimeout(request, 50);
                    return;
                }
                if (result?.ok !== true || result.blocked !== false) {
                    close();
                    return;
                }
                if (embeddedPolicyDeadline !== null)
                    clearTimeout(embeddedPolicyDeadline);
                embeddedPolicyDeadline = null;
                embeddedPolicyPendingUrl = "";
                releaseEmbeddedPolicyDocument();
            });
            void requestResult.catch(close);
        }
        catch {
            close();
        }
    };
    request();
}
function concealEmbeddedPolicyDocument() {
    embeddedPolicyAwaiting = true;
    if (typeof document === "undefined")
        return;
    const conceal = () => {
        const root = document.documentElement;
        if (!root)
            return;
        if (!embeddedPolicyPreviousDisplays.has(root))
            embeddedPolicyPreviousDisplays.set(root, {
                value: root.style.getPropertyValue("display"), priority: root.style.getPropertyPriority("display")
            });
        if (root.style.getPropertyValue("display") !== "none" || root.style.getPropertyPriority("display") !== "important") {
            root.style.setProperty("display", "none", "important");
        }
    };
    conceal();
    for (const media of document.querySelectorAll("video, audio")) {
        if (!media.paused) {
            embeddedPolicyPausedMedia.add(media);
            media.pause();
        }
    }
    if (!embeddedPolicyObserver && typeof MutationObserver === "function") {
        embeddedPolicyObserver = new MutationObserver(conceal);
        embeddedPolicyObserver.observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ["style"] });
    }
    if (!embeddedPolicyMediaGuardInstalled && typeof document.addEventListener === "function") {
        embeddedPolicyMediaGuardInstalled = true;
        document.addEventListener("play", event => {
            if (embeddedPolicyAwaiting && event.target instanceof HTMLMediaElement)
                event.target.pause();
        }, true);
    }
}
function releaseEmbeddedPolicyDocument() {
    embeddedPolicyAwaiting = false;
    embeddedPolicyObserver?.disconnect();
    embeddedPolicyObserver = null;
    for (const [root, previous] of embeddedPolicyPreviousDisplays) {
        if (previous.value)
            root.style.setProperty("display", previous.value, previous.priority);
        else
            root.style.removeProperty("display");
    }
    embeddedPolicyPreviousDisplays.clear();
    // Resume only playback this veil interrupted, after a fresh authoritative
    // allow. A site's new autoplay attempts made while pending stay paused.
    for (const media of embeddedPolicyPausedMedia) {
        if (media.isConnected && media.paused)
            void media.play().catch(() => { });
    }
    embeddedPolicyPausedMedia.clear();
}
function enforceGoogleSafeSearchForLink(event) {
    if (enforceExplicitSearchControlInteraction(event))
        return;
    const target = eventTargetElement(event);
    if (!target)
        return;
    const anchor = target.closest("a[href]");
    if (!anchor)
        return;
    observeSafeSearchNotice();
    const label = [anchor.textContent, anchor.getAttribute("title"), anchor.getAttribute("aria-label")].filter(Boolean).join(" ");
    if (containsExplicitMediaLabel(label) || contextualLinkIsBlocked(anchor)
        || googleSearchResultDestinations(anchor).some(url => explicitSearchBlockRedirect(url))) {
        event.preventDefault();
        event.stopImmediatePropagation();
        redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"), "assign");
        return;
    }
    const redirect = alwaysOnSearchRedirect(anchor.href);
    if (!redirect || redirect === anchor.href)
        return;
    event.preventDefault();
    event.stopImmediatePropagation();
    redirectAfterSearchWarning(redirect, "assign");
}
function enforceGoogleSafeSearchForForm(event) {
    const form = event.target;
    if (!(form instanceof HTMLFormElement))
        return;
    const submitter = event.submitter;
    const method = submitter?.hasAttribute("formmethod") === true
        ? submitter.formMethod
        : form.method || "get";
    const action = submitter?.hasAttribute("formaction") === true
        ? submitter.formAction
        : form.action || location.href;
    let target;
    try {
        target = new URL(action, location.href);
    }
    catch {
        return;
    }
    const fields = formDataEntries(form, submitter);
    const explicitFormSearch = explicitSearchTextFromForm(form, fields);
    const directBlock = explicitSearchBlockRedirect(target.href);
    if (explicitFormSearch || directBlock) {
        event.preventDefault();
        event.stopImmediatePropagation();
        redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"), "assign");
        return;
    }
    if (method.toLowerCase() !== "get")
        return;
    target.search = "";
    for (const [name, value] of fields)
        target.searchParams.append(name, value);
    const redirect = alwaysOnSearchRedirect(target.href);
    if (!redirect || redirect === target.href)
        return;
    event.preventDefault();
    event.stopImmediatePropagation();
    redirectAfterSearchWarning(redirect, "assign");
}
function formDataEntries(form, submitter) {
    let fields;
    try {
        fields = submitter ? new FormData(form, submitter) : new FormData(form);
    }
    catch {
        fields = new FormData(form);
    }
    return [...fields].map(([name, value]) => [name, typeof value === "string" ? value : value.name]);
}
function explicitSearchTextFromForm(form, fields) {
    const formIsSearch = elementLooksLikeSearchContainer(form)
        || looksLikeSearchRoute(form.action || "");
    if (fields.some(([name, value]) => (isProtectedSearchParameter(name, formIsSearch)
        && containsExplicitSearchText(value))))
        return true;
    const controls = form.elements ? Array.from(form.elements) : [];
    return controls.some((control) => isSearchControl(control) && containsExplicitSearchText(searchControlValue(control)));
}
function enforceExplicitSearchControlInteraction(event) {
    if (event.type === "keydown" && event.key !== "Enter")
        return false;
    const target = eventTargetElement(event);
    if (!target)
        return false;
    // Short Reddit queries are checked on activation, not while typing Xbox.
    const activating = event.type === "keydown";
    let blocked = isSearchControl(target) && containsExplicitSearchText(searchControlValue(target), undefined, activating);
    if (!blocked && event.type === "click" && isSearchActivationControl(target)) {
        const container = target.closest("form, [role='search'], [data-search], [class*='search' i], [id*='search' i]");
        blocked = Boolean(container && explicitSearchTextInContainer(container));
    }
    if (!blocked)
        return false;
    if (event.cancelable)
        event.preventDefault();
    event.stopImmediatePropagation();
    redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"), "assign");
    return true;
}
function eventTargetElement(event) {
    const path = typeof event.composedPath === "function" ? event.composedPath() : [];
    const pathElement = path.find((item) => item instanceof Element);
    return pathElement || (event.target instanceof Element ? event.target : null);
}
function isSearchControl(value) {
    if (!(value instanceof Element))
        return false;
    const tagName = String(value.tagName || "").toLowerCase();
    const editable = value.isContentEditable === true;
    if (!editable && tagName !== "input" && tagName !== "textarea")
        return false;
    const type = (value.getAttribute("type") || "").toLowerCase();
    // Tracking fields, checkboxes and submit labels are not user search text.
    // Real hidden query fields are still checked through URL/submission policy.
    if (tagName === "input" && !["", "text", "search"].includes(type))
        return false;
    if (value.closest("[hidden], [aria-hidden='true']") || value.getAttribute("disabled") !== null)
        return false;
    if (typeof getComputedStyle === "function") {
        const style = getComputedStyle(value);
        if (style.display === "none" || style.visibility === "hidden")
            return false;
    }
    const role = (value.getAttribute("role") || "").toLowerCase();
    const descriptor = [
        value.getAttribute("name"), value.getAttribute("id"), value.getAttribute("aria-label"),
        value.getAttribute("placeholder"), value.getAttribute("data-testid")
    ].filter(Boolean).join(" ");
    return type === "search" || role === "searchbox"
        || isProtectedSearchParameter(value.getAttribute("name") || "")
        || SEARCH_DESCRIPTOR_PATTERN.test(descriptor)
        || Boolean(value.closest("[role='search'], form[action*='search' i], form[action*='find' i]"));
}
function searchControlValue(value) {
    if (!(value instanceof Element))
        return "";
    const controlValue = value.value;
    return typeof controlValue === "string" ? controlValue : String(value.textContent || "");
}
function isSearchActivationControl(value) {
    const tagName = String(value.tagName || "").toLowerCase();
    if (tagName !== "button" && !(tagName === "input" && ["button", "submit", "image"].includes((value.getAttribute("type") || "").toLowerCase()))) {
        return false;
    }
    const descriptor = [value.textContent, value.getAttribute("aria-label"), value.getAttribute("title"), value.getAttribute("id")]
        .filter(Boolean).join(" ");
    return /search|find/iu.test(descriptor) || Boolean(value.closest("[role='search']"));
}
function elementLooksLikeSearchContainer(value) {
    const descriptor = [
        value.getAttribute?.("role"), value.getAttribute?.("aria-label"),
        value.getAttribute?.("id"), value.getAttribute?.("class")
    ].filter(Boolean).join(" ");
    return /(?:^|[-_\s])search(?:$|[-_\s])/iu.test(descriptor);
}
function explicitSearchTextInContainer(container, includeRedditShorthand = true) {
    const controls = container.querySelectorAll?.("input, textarea, [contenteditable='true'], [role='searchbox']") || [];
    return Array.from(controls).some((control) => isSearchControl(control) && containsExplicitSearchText(searchControlValue(control), undefined, includeRedditShorthand));
}
function scanExistingSearchControls(root) {
    const controls = root.querySelectorAll?.("input[type='search'], [role='searchbox'], input[name], textarea[name], [contenteditable='true']") || [];
    if (Array.from(controls).some((control) => isSearchControl(control) && containsExplicitSearchText(searchControlValue(control), undefined, false))) {
        redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
        return true;
    }
    return false;
}
function installDynamicSearchGuard() {
    if (typeof document === "undefined")
        return;
    if (containsExplicitMediaLabel(document.title)) {
        redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
        return;
    }
    scanExistingSearchControls(document);
    if (typeof MutationObserver !== "function" || !document.documentElement)
        return;
    new MutationObserver((records) => {
        if (containsExplicitMediaLabel(document.title)) {
            redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
            return;
        }
        for (const record of records) {
            for (const node of record.addedNodes) {
                if (node instanceof Element) {
                    if ((isSearchControl(node) && containsExplicitSearchText(searchControlValue(node), undefined, false))
                        || explicitSearchTextInContainer(node, false)) {
                        redirectAfterSearchWarning(browserProtectionPageURL("blocked.html"));
                        return;
                    }
                }
            }
        }
    }).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
}
function checkForSearchUrlChange() {
    if (lastInspectedSearchUrl === location.href) {
        checkEmbeddedFramePolicy();
        return;
    }
    // A previous URL's pending decision cannot authorize or block this document.
    embeddedPolicyCheckedAt = 0;
    enforceGoogleSafeSearchForCurrentNavigation();
    if (typeof document !== "undefined")
        scanSafeSearchContext();
}
addEventListener("click", enforceGoogleSafeSearchForLink, true);
addEventListener("auxclick", enforceGoogleSafeSearchForLink, true);
addEventListener("contextmenu", enforceGoogleSafeSearchForLink, true);
addEventListener("submit", enforceGoogleSafeSearchForForm, true);
addEventListener("input", enforceExplicitSearchControlInteraction, true);
addEventListener("change", enforceExplicitSearchControlInteraction, true);
addEventListener("keydown", enforceExplicitSearchControlInteraction, true);
addEventListener("popstate", checkForSearchUrlChange, true);
addEventListener("hashchange", checkForSearchUrlChange, true);
globalThis.setInterval?.(checkForSearchUrlChange, 250);
enforceGoogleSafeSearchForCurrentNavigation();
installDynamicSearchGuard();
installSafeSearchContextGuard();
observeFmhyHosts(() => {
    enforceGoogleSafeSearchForCurrentNavigation();
    if (typeof document !== "undefined")
        scanSafeSearchContext();
});

})();
